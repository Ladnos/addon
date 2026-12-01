-- Perekup: учёт реального дохода от перекупа.
-- Записывает по отслеживаемым товарам: покупки на аукционе, депозиты при выставлении и продажи (письма с почты).
-- Товар начинает отслеживаться, когда вы покупаете его, пока он открыт в окне Перекупа,
-- или по кнопке «Отслеживать» на вкладке «Доход».
local ADDON, ns = ...
local Data, Model = ns.Data, ns.Model
local Ledger = {}
ns.Ledger = Ledger

local GetItemInfo = (C_Item and C_Item.GetItemInfo) or GetItemInfo

local function db()
  PerekupDB.ledger = PerekupDB.ledger or {}
  PerekupDB.tracked = PerekupDB.tracked or {}
  PerekupDB.mailSeen = PerekupDB.mailSeen or {}
  return PerekupDB
end

local function nameOf(itemID)
  return (GetItemInfo(itemID)) or db().tracked[itemID] or ("item:" .. itemID)
end

function Ledger.IsTracked(itemID) return itemID and db().tracked[itemID] ~= nil end

function Ledger.Track(itemID, on)
  if not itemID then return end
  if on == false then db().tracked[itemID] = nil
  else db().tracked[itemID] = (GetItemInfo(itemID)) or db().tracked[itemID] or ("item:" .. itemID) end
  if ns.UI then ns.UI.Refresh() end
end

local function add(kind, itemID, qty, amount)
  if not (itemID and amount and amount >= 0) then return end
  local e = { t = time(), kind = kind, itemID = itemID, name = nameOf(itemID), qty = qty or 0, amount = math.floor(amount + 0.5) }
  table.insert(db().ledger, e)
  if ns.UI then ns.UI.Refresh() end
end

-- покупка: отслеживаемый товар или тот, что сейчас открыт в Перекупе
-- Запомнить прогноз в момент выкупа, чтобы потом сравнить с реальными продажами.
local function rememberForecast(itemID, qty)
  if itemID ~= Model.state.itemID then return end
  local ok, r = pcall(Model.Compute)
  if not (ok and r and r.status == "ok" and r.l and r.l.forecast) then return end
  local cut = PerekupDB.cut or 0.05
  db().forecasts = db().forecasts or {}
  local list = db().forecasts[itemID] or {}
  list[#list + 1] = {
    t = time(), qty = (r.s and r.s.sellQty) or qty, sell = r.sell,
    predUnitNet = math.floor(r.l.avgPrice * (1 - cut) + 0.5),
    predPerDay = r.l.ownSalesPerDay or (r.l.days and r.l.days > 0 and r.s.sellQty / r.l.days) or nil,
    predProfit = r.l.profit, predDays = r.l.days, salesFactor = r.salesFactor,
  }
  while #list > 10 do table.remove(list, 1) end
  db().forecasts[itemID] = list
end

local function onBuy(itemID, qty, amount)
  if not Ledger.IsTracked(itemID) then
    if itemID ~= Model.state.itemID then return end
    Ledger.Track(itemID, true)
  end
  -- одна партия — один прогноз: повторные покупки в течение часа к ней же
  local fl = db().forecasts and db().forecasts[itemID]
  local lastF = fl and fl[#fl]
  if not lastF or time() - lastF.t > 3600 then rememberForecast(itemID, qty) end
  add("buy", itemID, qty, amount)
end

-- ---------- покупки товаров (commodities) ----------
local pending = nil
local function hook(tbl, name, fn)
  if tbl and type(tbl[name]) == "function" then hooksecurefunc(tbl, name, fn) end
end

-- ---------- события ----------
local ev = CreateFrame("Frame")
ev:RegisterEvent("PLAYER_LOGIN")
ev:RegisterEvent("COMMODITY_PRICE_UPDATED")
ev:RegisterEvent("COMMODITY_PURCHASE_SUCCEEDED")
ev:RegisterEvent("COMMODITY_PURCHASE_FAILED")
ev:RegisterEvent("AUCTION_HOUSE_PURCHASE_COMPLETED")
ev:RegisterEvent("MAIL_INBOX_UPDATE")

local bids = {}

ev:SetScript("OnEvent", function(_, event, a1, a2)
  if event == "PLAYER_LOGIN" then
    local AH = C_AuctionHouse
    hook(AH, "StartCommoditiesPurchase", function(itemID, quantity)
      pending = { itemID = itemID, qty = quantity }
    end)
    hook(AH, "ConfirmCommoditiesPurchase", function(itemID, quantity)
      if pending and pending.itemID == itemID then pending.qty = quantity or pending.qty end
    end)
    -- предметы (не товары): выкуп через ставку на полную цену
    hook(AH, "PlaceBid", function(auctionID, amount) bids[auctionID] = amount end)
    -- депозиты при выставлении
    hook(AH, "PostCommodity", function(itemLocation, duration, quantity)
      local ok, itemID = pcall(C_Item.GetItemID, itemLocation)
      if ok and itemID and Ledger.IsTracked(itemID) then
        local ok2, dep = pcall(AH.CalculateCommodityDeposit, itemID, duration, quantity)
        if not (ok2 and dep) then dep = (Data.DepositPerUnit(itemID, duration)) * (quantity or 1) end
        add("deposit", itemID, quantity, dep)
      end
    end)
    hook(AH, "PostItem", function(itemLocation, duration, quantity)
      local ok, itemID = pcall(C_Item.GetItemID, itemLocation)
      if ok and itemID and Ledger.IsTracked(itemID) then
        add("deposit", itemID, quantity or 1, (Data.DepositPerUnit(itemID, duration)) * (quantity or 1))
      end
    end)
  elseif event == "COMMODITY_PRICE_UPDATED" then
    if pending then pending.unit, pending.total = a1, a2 end
  elseif event == "COMMODITY_PURCHASE_SUCCEEDED" then
    if pending and pending.total then onBuy(pending.itemID, pending.qty, pending.total) end
    pending = nil
  elseif event == "COMMODITY_PURCHASE_FAILED" then
    pending = nil
  elseif event == "AUCTION_HOUSE_PURCHASE_COMPLETED" then
    local info = Data.auctionIndex and Data.auctionIndex[a1]
    local amount = bids[a1]
    if info and amount then onBuy(info.itemID, info.qty, amount) end
    bids[a1] = nil
  elseif event == "MAIL_INBOX_UPDATE" then
    Ledger.ScanMail()
  end
end)

-- ---------- продажи с почты ----------
-- Письмо «Аукцион: продано» читается через GetInboxInvoiceInfo. Одинаковые письма различаем по количеству:
-- запоминаем, сколько писем с такой подписью уже записано, и записываем только новые.
function Ledger.ScanMail()
  if not (GetInboxNumItems and GetInboxInvoiceInfo) then return end
  local d = db()
  local byName = {}
  for id, name in pairs(d.tracked) do byName[name] = id end
  local cur, info = {}, {}
  for i = 1, GetInboxNumItems() do
    local kind, itemName, _, bid, _, deposit, consignment, _, _, count = GetInboxInvoiceInfo(i)
    if kind == "seller" and itemName and byName[itemName] then
      local sig = table.concat({ itemName, bid or 0, count or 1, deposit or 0, consignment or 0 }, "|")
      cur[sig] = (cur[sig] or 0) + 1
      info[sig] = { itemID = byName[itemName], qty = count or 1, amount = (bid or 0) - (consignment or 0) + (deposit or 0) }
    end
  end
  for sig, n in pairs(cur) do
    local seen = d.mailSeen[sig] or 0
    for _ = seen + 1, n do add("sale", info[sig].itemID, info[sig].qty, info[sig].amount) end
    d.mailSeen[sig] = n
  end
  -- письма, которые уже забрали, больше не держим
  for sig in pairs(d.mailSeen) do if not cur[sig] then d.mailSeen[sig] = nil end end
end

-- Точность прогнозов: { {itemID, name, f = прогноз, a = факт}, ... } и поправки продаж/цены.
function Ledger.Accuracy()
  local Calc = ns.Calc
  local byItem = {}
  for _, e in ipairs(db().ledger) do
    byItem[e.itemID] = byItem[e.itemID] or {}
    table.insert(byItem[e.itemID], e)
  end
  local out, speeds, prices = {}, {}, {}
  for itemID, list in pairs(db().forecasts or {}) do
    for i, f in ipairs(list) do
      -- продажи этой партии — до следующего прогноза
      local nextT = list[i + 1] and list[i + 1].t or math.huge
      local entries = {}
      for _, e in ipairs(byItem[itemID] or {}) do if e.t < nextT then entries[#entries + 1] = e end end
      local a = Calc.ForecastAccuracy(f, entries, time())
      if a then
        out[#out + 1] = { itemID = itemID, name = nameOf(itemID), f = f, a = a }
        if a.enough then
          -- отношение к прогнозу без поправки, иначе поправка «съест» сама себя
          if a.speedRatio then speeds[#speeds + 1] = a.speedRatio * (f.salesFactor or 1) end
          if a.priceRatio then prices[#prices + 1] = a.priceRatio end
        end
      end
    end
  end
  table.sort(out, function(x, y) return x.f.t > y.f.t end)
  local sf, sn = Calc.Calibration(speeds, 3)
  local pf, pn = Calc.Calibration(prices, 3)
  return out, { salesFactor = sf, salesN = sn, priceFactor = pf, priceN = pn }
end

-- Поправка продаж по вашим сделкам (кешируется на минуту).
local calCache, calTime = nil, 0
function Ledger.Calibration()
  if calCache and time() - calTime < 60 then return calCache end
  local ok, _, cal = pcall(Ledger.Accuracy)
  calCache, calTime = ok and cal or {}, time()
  return calCache
end

function Ledger.Summary(days)
  local since = days and (time() - days * 86400) or nil
  return ns.Calc.LedgerSummary(db().ledger, since)
end

function Ledger.Clear(itemID)
  local keep = {}
  for _, e in ipairs(db().ledger) do if itemID and e.itemID ~= itemID then keep[#keep + 1] = e end end
  db().ledger = keep
  if ns.UI then ns.UI.Refresh() end
end
