-- Perekup: лоты на аукционе дешевле, чем товар покупает торговец (купить и сразу сдать NPC).
-- Три способа найти:
--   * по базе Auctionator (после его полного скана): быстро, но цена может быть устаревшей, а количество примерным;
--   * «Полный скан АН» (C_AuctionHouse.ReplicateItems): все лоты аукциона разом, сервер разрешает раз в ~15 минут;
--   * «Проверить сканом»: точный скан каждого найденного товара — какие лоты дешевле торговца прямо сейчас.
-- Клик по строке открывает товар с ценой продажи = цене торговца, и «Выкупить по плану» покупает все лоты дешевле.
local ADDON, ns = ...
local Calc, Data, Model = ns.Calc, ns.Data, ns.Model
local Vendor = { list = {}, time = nil, source = nil, running = false, progress = nil, check = { running = false } }
ns.Vendor = Vendor

local GetItemInfo = (C_Item and C_Item.GetItemInfo) or GetItemInfo
local function say(t) print("|cff33ff99Перекуп:|r " .. t) end
local function refresh() if ns.UI then (ns.UI.RefreshSoon or ns.UI.Refresh)() end end

-- Сколько торговец платит за штуку (цена продажи из подсказки предмета), false — не покупает,
-- nil — предмет ещё не загружен (тогда запрашиваем загрузку).
-- Только из GetItemInfo: Auctionator хранит цену, по которой торговец ПРОДАЁТ предмет, она другая.
local requested = {}
function Vendor.Price(itemID)
  local sell = select(11, GetItemInfo(itemID))
  if sell then return sell > 0 and sell or false end
  if not requested[itemID] and C_Item and C_Item.RequestLoadItemDataByID then
    requested[itemID] = true
    pcall(C_Item.RequestLoadItemDataByID, itemID)
  end
  return nil
end

local function vendorFn(unknown)
  return function(id)
    local v = Vendor.Price(id)
    if v == nil then unknown[id] = true end
    return v or nil
  end
end

local function minProfit() return PerekupDB.vendorMinProfit or 100 end

-- Посчитать список по набору лотов; предметы, которые ещё не загрузились, досчитать через 3 секунды.
local function finish(entries, source, tries)
  tries = tries or 0
  local unknown = {}
  -- из базы Auctionator известна только мин. цена, но не количество: берём всё, что дешевле, и уточняем сканом
  local rough = source == "auctionator"
  local list = Calc.VendorDeals(entries, vendorFn(unknown), { minProfit = rough and 1 or minProfit() })
  if next(unknown) and tries < 3 then
    Vendor.progress = "дозагружаю цены торговца..."
    refresh()
    C_Timer.After(2, function() finish(entries, source, tries + 1) end)
    return
  end
  for _, d in ipairs(list) do d.source, d.rough = source, rough or nil end
  Vendor.list, Vendor.time, Vendor.source, Vendor.running, Vendor.progress = list, time(), source, false, nil
  local total = 0
  for _, d in ipairs(list) do total = total + d.profit end
  if rough then
    say(string.format("в последнем скане Auctionator дешевле торговца: %d товаров. Количество уточню сканом аукциона.", #list))
  else
    say(string.format("лоты дешевле торговца: %d товаров, выгода до %s. Вкладка «Идеи» → «Ниже торговца».",
      #list, Calc.FormatMoney(total)))
  end
  refresh()
  if rough and #list > 0 and Data.IsAuctionOpen() and not Vendor.check.running then Vendor.CheckAll() end
end

-- ---------- по базе Auctionator ----------
function Vendor.FromAuctionator()
  if Vendor.running then return end
  if not Data.HasAuctionator() then say("нужен Auctionator с полным сканом или кнопка «Полный скан АН»."); return end
  local ids = Data.AuctionatorItemIDs()
  local cands, latest = {}, nil
  Vendor.running = true
  Data.Chunked(#ids, function(k)
    local id = ids[k]
    local price = Data.AuctionatorPrice(id)
    -- историю (дорого) читаем только для лотов дешевле торговца
    local v = price and price > 0 and Vendor.Price(id)
    if v == nil or (v and price < v) then
      local days = Data.AuctionatorDays(id)
      local last = days[#days]
      if last and last.price and last.price > 0 then
        cands[#cands + 1] = { itemID = id, unit = last.price, day = last.order,
          avail = (type(last.available) == "number" and last.available > 0) and last.available or nil }
        if not latest or last.order > latest then latest = last.order end
      end
    end
  end, function(k)
    Vendor.progress = string.format("проверяю базу Auctionator: %d из %d...", k, #ids)
    refresh()
  end, function()
    -- только товары, которые были в последнем скане Auctionator, по их цене из этого скана
    local entries = {}
    for _, c in ipairs(cands) do
      if c.day == latest then entries[#entries + 1] = { itemID = c.itemID, unit = c.unit, qty = 1, avail = c.avail } end
    end
    finish(entries, "auctionator")
  end)
end

-- ---------- полный скан аукциона ----------
local replicate = { waiting = false }
function Vendor.FullScan()
  local AH = C_AuctionHouse
  if not (AH and AH.ReplicateItems and AH.GetNumReplicateItems) then
    say("в этом клиенте нет полного скана — ищу по базе Auctionator.")
    Vendor.FromAuctionator()
    return
  end
  if not Data.IsAuctionOpen() then say("откройте аукцион для полного скана."); return end
  if Vendor.running then return end
  local last = PerekupDB.lastReplicate
  if last and time() - last < 15 * 60 then
    say(string.format("полный скан можно раз в 15 минут, следующий в %s. Пока — по базе Auctionator.", date("%H:%M", last + 15 * 60)))
    Vendor.FromAuctionator()
    return
  end
  Vendor.running, replicate.waiting, replicate.lastEvent = true, true, time()
  Vendor.progress = "полный скан: жду ответ аукциона (до минуты)..."
  PerekupDB.lastReplicate = time()
  local ok, err = pcall(AH.ReplicateItems)
  if not ok then
    Vendor.running, replicate.waiting = false, false
    say("полный скан не удался: " .. tostring(err))
  end
  refresh()
  -- если события не будет — через 90 секунд читаем что есть
  C_Timer.After(90, function() if replicate.waiting then Vendor.ReadReplicate() end end)
end

function Vendor.ReadReplicate()
  replicate.waiting = false
  local AH = C_AuctionHouse
  local n = AH.GetNumReplicateItems() or 0
  if n == 0 then
    Vendor.running, Vendor.progress = false, nil
    say("полный скан вернул 0 лотов — попробуйте позже или ищите по базе Auctionator.")
    refresh()
    return
  end
  local me = UnitName and UnitName("player")
  local entries = {}
  -- индексы полного скана начинаются с 0
  Data.Chunked(n, function(k)
    local _, _, count, _, _, _, _, _, _, buyout, _, _, _, owner, _, _, itemID = AH.GetReplicateItemInfo(k - 1)
    count = count or 1
    if itemID and buyout and buyout > 0 and count > 0 and (not me or owner ~= me) then
      entries[#entries + 1] = { itemID = itemID, unit = buyout / count, qty = count }
    end
  end, function(k)
    Vendor.progress = string.format("полный скан: разбираю лоты %d из %d...", k, n)
    refresh()
  end, function() finish(entries, "full") end)
end

-- ---------- точная проверка найденных товаров ----------
local check = Vendor.check
local function checkStep()
  if not check.running then return end
  if not Data.IsAuctionOpen() then check.running = false; say("проверка остановлена: аукцион закрыт."); refresh(); return end
  if Data.IsScanning() or not Data.AuctionReady() then C_Timer.After(0.5, checkStep); return end
  local d = table.remove(check.queue, 1)
  if not d then
    check.running = false
    local keep = {}
    for _, x in ipairs(Vendor.list) do if not x.gone then keep[#keep + 1] = x end end
    table.sort(keep, function(a, b) return a.profit > b.profit end)
    Vendor.list = keep
    say(string.format("проверено сканом, выгодных сейчас: %d.", #keep))
    refresh()
    return
  end
  Data.ScanAuction(d.itemID, function(lots)
    if lots then
      local res = Calc.VendorDeals(lots and (function()
        local e = {}
        for _, lot in ipairs(lots) do e[#e + 1] = { itemID = d.itemID, unit = lot.price, qty = lot.qty } end
        return e
      end)() or {}, function() return d.vendor end, { minProfit = 1 })[1]
      if res then
        d.qty, d.cost, d.profit, d.best, d.lots, d.checked, d.rough = res.qty, res.cost, res.profit, res.best, res.lots, time(), nil
      else
        d.gone = true
      end
    end
    check.done = check.done + 1
    refresh()
    C_Timer.After(1.5, checkStep)
  end)
end

function Vendor.CheckAll()
  if check.running then check.running = false; say("проверка остановлена."); refresh(); return end
  if not Data.IsAuctionOpen() then say("откройте аукцион, чтобы проверить сканом."); return end
  if #Vendor.list == 0 then say("список пуст: сначала «Полный скан АН»."); return end
  check.queue = {}
  for i, d in ipairs(Vendor.list) do if i <= 60 then check.queue[#check.queue + 1] = d end end
  check.running, check.done, check.total = true, 0, #check.queue
  refresh()
  checkStep()
end

-- Открыть товар: цена продажи = цена торговца, «Выкупить по плану» купит все лоты дешевле.
function Vendor.Open(d)
  local _, link = GetItemInfo(d.itemID)
  Model.SetItem(d.itemID, link)
  local v = Vendor.Price(d.itemID) or d.vendor
  Model.state.manualSell = v
  Model.state.vendorFlip = v
  if ns.UI then ns.UI.ShowTab("details") end
  if Data.IsAuctionOpen() and ns.UI then ns.UI.Scan() end
end

local ev = CreateFrame("Frame")
ev:RegisterEvent("REPLICATE_ITEM_LIST_UPDATE")
ev:RegisterEvent("PLAYER_LOGIN")
ev:SetScript("OnEvent", function(_, event)
  if event == "PLAYER_LOGIN" then
    Data.HookAuctionatorScan(function()
      if PerekupDB and PerekupDB.vendorAfterScan ~= false then C_Timer.After(8, Vendor.FromAuctionator) end
    end)
    return
  end
  -- список приходит пачками: читаем, когда 2 секунды не было новых событий
  if not replicate.waiting then return end
  replicate.lastEvent = GetTime and GetTime() or time()
  local mark = replicate.lastEvent
  C_Timer.After(2, function()
    if replicate.waiting and replicate.lastEvent == mark then Vendor.ReadReplicate() end
  end)
end)
