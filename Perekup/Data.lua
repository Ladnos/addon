-- Perekup: получение данных — цены Auctionator, скан лотов аукциона, депозит.
local ADDON, ns = ...
local Data = {}
ns.Data = Data

local CALLER = "Perekup"

-- ---------- предметы ----------

local GetItemInfo = (C_Item and C_Item.GetItemInfo) or GetItemInfo
local GetItemInfoInstant = (C_Item and C_Item.GetItemInfoInstant) or GetItemInfoInstant

-- Разобрать ввод игрока: ссылка, ID или название (название работает, если предмет в кэше клиента).
-- Возвращает itemID, itemLink (link может быть nil, если предмет ещё не загружен).
function Data.ResolveItem(text)
  if type(text) ~= "string" then return nil end
  text = text:gsub("^%s+", ""):gsub("%s+$", "")
  if text == "" then return nil end
  local id = tonumber(text:match("|Hitem:(%d+)")) or tonumber(text)
  if text:find("|Hitem:") then
    return id, text:match("(|c.-|h|r)") or text
  end
  if not id and GetItemInfoInstant then
    id = GetItemInfoInstant(text)
  end
  if not id then return nil end
  local _, link = GetItemInfo(id)
  return id, link
end

function Data.ItemName(itemID, link)
  local name = GetItemInfo(link or itemID)
  return name or ("item:" .. tostring(itemID))
end

function Data.VendorPrice(itemID)
  local sell = select(11, GetItemInfo(itemID))
  return sell or 0
end

-- ---------- Auctionator ----------

function Data.HasAuctionator()
  return Auctionator and Auctionator.API and Auctionator.API.v1 and true or false
end

-- Последняя минимальная цена из базы Auctionator (медь за штуку) или nil.
function Data.AuctionatorPrice(itemID, link)
  if not Data.HasAuctionator() then return nil end
  local api = Auctionator.API.v1
  local ok, price
  if link and api.GetAuctionPriceByItemLink then
    ok, price = pcall(api.GetAuctionPriceByItemLink, CALLER, link)
    if ok and price then return price end
  end
  if itemID and api.GetAuctionPriceByItemID then
    ok, price = pcall(api.GetAuctionPriceByItemID, CALLER, itemID)
    if ok and price then return price end
  end
  return nil
end

-- Сколько дней назад Auctionator видел цену (0 = сегодня) или nil.
function Data.AuctionatorAge(link)
  if not (Data.HasAuctionator() and link and Auctionator.API.v1.GetAuctionAgeByItemLink) then return nil end
  local ok, age = pcall(Auctionator.API.v1.GetAuctionAgeByItemLink, CALLER, link)
  if ok then return age end
  return nil
end

-- История минимальных цен из внутренней базы Auctionator (не публичный API, поэтому всё под pcall).
-- Возвращает массив цен (медь) по дням, может быть пустым.
function Data.AuctionatorHistory(itemID, link)
  local prices = {}
  if not (Auctionator and Auctionator.Database and Auctionator.Database.GetPriceHistory) then return prices end
  local keys = {}
  if link and Auctionator.Utilities then
    for _, fn in ipairs({ "BasicDBKeyFromLink", "ItemKeyFromLink" }) do
      local f = Auctionator.Utilities[fn]
      if type(f) == "function" then
        local ok, key = pcall(f, link)
        if ok and type(key) == "string" then keys[#keys + 1] = key end
      end
    end
  end
  keys[#keys + 1] = tostring(itemID)
  for _, key in ipairs(keys) do
    local ok, history = pcall(Auctionator.Database.GetPriceHistory, Auctionator.Database, key)
    if ok and type(history) == "table" and #history > 0 then
      for _, day in ipairs(history) do
        local p = type(day) == "table" and (day.minSeen or day.price)
        if type(p) == "number" and p > 0 then prices[#prices + 1] = p end
      end
      if #prices > 0 then break end
    end
  end
  return prices
end

-- ---------- депозит ----------

-- duration: 1 = 12ч, 2 = 24ч, 3 = 48ч. Возвращает депозит за штуку и флаг "точно/оценка".
function Data.DepositPerUnit(itemID, duration)
  duration = duration or 1
  if C_AuctionHouse and C_AuctionHouse.CalculateCommodityDeposit then
    local ok, total = pcall(C_AuctionHouse.CalculateCommodityDeposit, itemID, duration, 100)
    if ok and type(total) == "number" and total > 0 then
      return math.floor(total / 100 + 0.5), true
    end
  end
  -- Оценка: 15% цены продажи торговцу за 12 часов, x2 за 24ч, x4 за 48ч.
  local mult = ({ 1, 2, 4 })[duration] or 1
  return math.floor(Data.VendorPrice(itemID) * 0.15 * mult + 0.5), false
end

-- ---------- скан аукциона ----------

local scan = { itemID = nil, itemKey = nil, callback = nil, kind = nil }
local auctionOpen = false

-- ---------- работа порциями, без лагов ----------
-- Обработать n элементов (fn(k) для k = 1..n) порциями: в каждом кадре не дольше budgetMs (по умолчанию 6 мс),
-- между порциями отдаём кадр игре. onProgress(k) — после каждой порции, onDone() — в конце.
local now = debugprofilestop or (GetTimePreciseSec and function() return GetTimePreciseSec() * 1000 end)
function Data.Chunked(n, fn, onProgress, onDone, budgetMs)
  budgetMs = budgetMs or 6
  local k = 0
  local function step()
    local start = now and now()
    local count = 0
    while k < n do
      k = k + 1
      fn(k)
      count = count + 1
      if now then
        if now() - start >= budgetMs then break end
      elseif count >= 50 then
        break
      end
    end
    if onProgress then onProgress(k) end
    if k < n then C_Timer.After(0, step) elseif onDone then onDone() end
  end
  step()
end

function Data.IsScanning()
  return scan.callback ~= nil
end

-- Готов ли сервер принять следующий запрос (лимит запросов аукциона).
function Data.AuctionReady()
  if C_AuctionHouse and C_AuctionHouse.IsThrottledMessageSystemReady then
    local ok, ready = pcall(C_AuctionHouse.IsThrottledMessageSystemReady)
    if ok then return ready and true or false end
  end
  return true
end

function Data.IsAuctionOpen()
  return auctionOpen or (AuctionHouseFrame and AuctionHouseFrame:IsShown()) or false
end

local function finishCommodity(itemID)
  local lots = { ownQty = 0, kind = "commodity" }
  local n = C_AuctionHouse.GetNumCommoditySearchResults(itemID) or 0
  for i = 1, n do
    local r = C_AuctionHouse.GetCommoditySearchResultInfo(itemID, i)
    if r and r.unitPrice and r.quantity then
      -- свои лоты не выкупаем
      local mine = r.numOwnerItems or 0
      local q = r.quantity - mine
      if q > 0 then lots[#lots + 1] = { price = r.unitPrice, qty = q } end
      if mine > 0 then
        lots.ownQty = lots.ownQty + mine
        lots.ownMin = math.min(lots.ownMin or r.unitPrice, r.unitPrice)
      end
    end
  end
  return lots
end

local function finishItem(itemKey)
  local lots = { ownQty = 0, kind = "item" }
  local n = C_AuctionHouse.GetNumItemSearchResults(itemKey) or 0
  for i = 1, n do
    local r = C_AuctionHouse.GetItemSearchResultInfo(itemKey, i)
    if r and r.buyoutAmount then
      local q = r.quantity or 1
      if q < 1 then q = 1 end
      -- buyoutAmount у предметов (не товаров) — цена всего лота
      local unit = math.floor(r.buyoutAmount / q + 0.5)
      if r.auctionID then
        Data.auctionIndex = Data.auctionIndex or {}
        Data.auctionIndex[r.auctionID] = { itemID = itemKey.itemID, qty = q }
      end
      if r.containsOwnerItem then
        lots.ownQty = lots.ownQty + q
        lots.ownMin = math.min(lots.ownMin or unit, unit)
      else
        lots[#lots + 1] = { price = unit, qty = q, auctionID = r.auctionID, buyout = r.buyoutAmount }
      end
    end
  end
  return lots
end

local function deliver(lots, err)
  local cb = scan.callback
  scan.itemID, scan.itemKey, scan.callback, scan.kind = nil, nil, nil, nil
  if cb then cb(lots, err) end
end

local events = CreateFrame("Frame")
events:RegisterEvent("AUCTION_HOUSE_SHOW")
events:RegisterEvent("AUCTION_HOUSE_CLOSED")
events:RegisterEvent("COMMODITY_SEARCH_RESULTS_UPDATED")
events:RegisterEvent("ITEM_SEARCH_RESULTS_UPDATED")
events:SetScript("OnEvent", function(_, event, arg1)
  if event == "AUCTION_HOUSE_SHOW" then
    auctionOpen = true
    if ns.OnAuctionShow then ns.OnAuctionShow() end
  elseif event == "AUCTION_HOUSE_CLOSED" then
    auctionOpen = false
    if scan.callback then deliver(nil, "Аукцион закрыт до окончания скана") end
  elseif event == "COMMODITY_SEARCH_RESULTS_UPDATED" then
    if not arg1 then return end
    if not C_AuctionHouse.HasFullCommoditySearchResults(arg1) then
      C_AuctionHouse.RequestMoreCommoditySearchResults(arg1)
      return
    end
    local lots = finishCommodity(arg1)
    if scan.itemID and arg1 == scan.itemID then
      deliver(lots)
    elseif ns.OnAuctionResults then
      -- игрок сам выбрал товар в окне аукциона
      ns.OnAuctionResults(arg1, lots)
    end
  elseif event == "ITEM_SEARCH_RESULTS_UPDATED" then
    if not (arg1 and arg1.itemID) then return end
    if not C_AuctionHouse.HasFullItemSearchResults(arg1) then
      C_AuctionHouse.RequestMoreItemSearchResults(arg1)
      return
    end
    local lots = finishItem(arg1)
    if scan.itemKey and arg1.itemID == scan.itemID then
      deliver(lots)
    elseif ns.OnAuctionResults then
      ns.OnAuctionResults(arg1.itemID, lots)
    end
  end
end)

-- Запросить все лоты товара на аукционе. callback(lots, err).
function Data.ScanAuction(itemID, callback)
  if not (C_AuctionHouse and C_AuctionHouse.SendSearchQuery) then
    callback(nil, "В этом клиенте нет C_AuctionHouse")
    return
  end
  if not Data.IsAuctionOpen() then
    callback(nil, "Откройте аукцион, чтобы просканировать лоты")
    return
  end
  local itemKey = C_AuctionHouse.MakeItemKey(itemID)
  scan.itemID, scan.itemKey, scan.callback = itemID, itemKey, callback
  local sorts = { { sortOrder = Enum.AuctionHouseSortOrder.Price, reverseSort = false } }
  local ok, err = pcall(C_AuctionHouse.SendSearchQuery, itemKey, sorts, true)
  if not ok then
    deliver(nil, "Ошибка запроса: " .. tostring(err))
    return
  end
  -- если ответ не пришёл (троттлинг сервера), сообщаем через 10 секунд
  C_Timer.After(10, function()
    if scan.callback == callback then
      deliver(nil, "Аукцион не ответил, попробуйте ещё раз через пару секунд")
    end
  end)
end

-- ---------- история сканов (для оценки ликвидности) ----------

local MAX_SNAPS = 60

-- Сохранить снимок рынка: { [цена] = штук }.
function Data.RecordScan(itemID, lots)
  if not (PerekupDB and itemID and lots) then return end
  -- уведомления (наблюдение, подрезка, резкое падение) — по каждому скану
  if ns.Watch then pcall(ns.Watch.Check, itemID, lots) end
  PerekupDB.snaps = PerekupDB.snaps or {}
  local key = tostring(itemID)
  local list = PerekupDB.snaps[key] or {}
  local levels = {}
  for _, lot in ipairs(lots) do
    levels[lot.price] = (levels[lot.price] or 0) + lot.qty
  end
  -- снимки чаще раза в 5 минут не сохраняем: для оценки продаж нужен промежуток
  local now = time()
  if #list > 0 and now - (list[#list].t or 0) < 300 then return end
  list[#list + 1] = { t = now, levels = levels, own = lots.ownQty or 0, ownMin = lots.ownMin }
  while #list > MAX_SNAPS do table.remove(list, 1) end
  PerekupDB.snaps[key] = list
end

function Data.Snapshots(itemID)
  return PerekupDB and PerekupDB.snaps and PerekupDB.snaps[tostring(itemID)] or {}
end

function Data.ClearSnapshots(itemID)
  if PerekupDB and PerekupDB.snaps then PerekupDB.snaps[tostring(itemID)] = nil end
end

-- Сколько штук обычно висит на аукционе по данным Auctionator (поле available в истории), или nil.
function Data.AuctionatorAvailable(itemID, link)
  if not (Auctionator and Auctionator.Database and Auctionator.Database.GetPriceHistory) then return nil end
  local keys = { tostring(itemID) }
  if link and Auctionator.Utilities and Auctionator.Utilities.BasicDBKeyFromLink then
    local ok, key = pcall(Auctionator.Utilities.BasicDBKeyFromLink, link)
    if ok and type(key) == "string" then table.insert(keys, 1, key) end
  end
  for _, key in ipairs(keys) do
    local ok, history = pcall(Auctionator.Database.GetPriceHistory, Auctionator.Database, key)
    if ok and type(history) == "table" then
      local vals = {}
      for _, day in ipairs(history) do
        if type(day) == "table" and type(day.available) == "number" then vals[#vals + 1] = day.available end
      end
      if #vals > 0 then return ns.Calc.Median(vals) end
    end
  end
  return nil
end

-- Дневные остатки на аукционе из истории Auctionator, от старых к новым.
function Data.AuctionatorAvailabilitySeries(itemID, link)
  if not (Auctionator and Auctionator.Database and Auctionator.Database.GetPriceHistory) then return {} end
  local keys = { tostring(itemID) }
  if link and Auctionator.Utilities and Auctionator.Utilities.BasicDBKeyFromLink then
    local ok, key = pcall(Auctionator.Utilities.BasicDBKeyFromLink, link)
    if ok and type(key) == "string" then table.insert(keys, 1, key) end
  end
  for _, key in ipairs(keys) do
    local ok, history = pcall(Auctionator.Database.GetPriceHistory, Auctionator.Database, key)
    if ok and type(history) == "table" then
      local days = {}
      for i, day in ipairs(history) do
        if type(day) == "table" and type(day.available) == "number" then
          days[#days + 1] = { order = tonumber(day.rawDay) or -i, available = day.available }
        end
      end
      if #days > 1 then
        table.sort(days, function(a, b) return a.order < b.order end)
        local series = {}
        for _, d in ipairs(days) do series[#series + 1] = d.available end
        return series
      end
    end
  end
  return {}
end

-- Продажи в день из TradeSkillMaster, если он установлен и у него есть данные по региону.
-- Возвращает число или nil.
function Data.TSMSales(itemID)
  if not (TSM_API and TSM_API.GetCustomPriceValue) then return nil end
  local itemString = "i:" .. tostring(itemID)
  for _, src in ipairs({ "DBRegionSoldPerDay", "dbregionsoldperday" }) do
    local ok, v = pcall(TSM_API.GetCustomPriceValue, src, itemString)
    if ok and type(v) == "number" and v > 0 then return v end
  end
  return nil
end

-- Лучшая доступная оценка продаж и новых лотов в день.
-- Продажи: TSM -> ваши сканы -> история Auctionator. Новые лоты: ваши сканы -> история Auctionator.
-- Возвращает продаж/день, подрезающих/день (nil, если неизвестно), источник продаж, источник новых лотов,
-- flow — разбор новых лотов по сканам (Calc.EstimateFlow) или nil, если сканов мало.
-- Без сканов история видит только рост остатка, без разбора по ценам: весь он считается подрезающими.
function Data.SalesEstimate(itemID, link)
  local flow = ns.Calc.EstimateFlow(Data.Snapshots(itemID))
  local histV, histDays, histW = ns.Calc.SalesFromAvailability(Data.AuctionatorAvailabilitySeries(itemID, link))
  local snapSrc = flow and string.format("по вашим сканам за %.0f ч", flow.hours)
  local histSrc = histDays and string.format("по истории Auctionator за %d дн., может быть завышено: снятые и истёкшие лоты не отличить от проданных", histDays)
  local V, srcV
  local tsm = Data.TSMSales(itemID)
  if tsm then V, srcV = tsm, "TSM, регион"
  elseif flow then V, srcV = flow.sales, snapSrc
  elseif histV then V, srcV = histV, histSrc end
  local W, srcW
  if flow then W, srcW = flow.undercut, snapSrc
  elseif histW then W, srcW = histW, histSrc end
  return V, W, srcV, srcW, flow
end

-- ---------- полная база Auctionator (для списка идей) ----------

-- Все itemID, по которым у Auctionator есть данные (только обычные ключи-числа: товары и простые предметы).
function Data.AuctionatorItemIDs()
  local ids = {}
  local dbObj = Auctionator and Auctionator.Database
  local raw = dbObj and (dbObj.db or dbObj.database)
  if type(raw) ~= "table" then return ids end
  for key in pairs(raw) do
    local id = tonumber(key)
    if id then ids[#ids + 1] = id end
  end
  return ids
end

-- Дневная история товара: { {price=, available=}, ... } от старых к новым.
function Data.AuctionatorDays(itemID)
  if not (Auctionator and Auctionator.Database and Auctionator.Database.GetPriceHistory) then return {} end
  local ok, history = pcall(Auctionator.Database.GetPriceHistory, Auctionator.Database, tostring(itemID))
  if not ok or type(history) ~= "table" then return {} end
  local days = {}
  for i, day in ipairs(history) do
    if type(day) == "table" then
      days[#days + 1] = { order = tonumber(day.rawDay) or -i, price = day.minSeen or day.price, available = day.available }
    end
  end
  table.sort(days, function(a, b) return a.order < b.order end)
  return days
end

-- Вызвать fn после полного скана Auctionator (если удаётся подцепиться к его базе).
function Data.HookAuctionatorScan(fn)
  local dbObj = Auctionator and Auctionator.Database
  if not dbObj then return false end
  local hooked = false
  for _, method in ipairs({ "ProcessScan", "ProcessFullScan" }) do
    if type(dbObj[method]) == "function" then
      hooksecurefunc(dbObj, method, function() fn() end)
      hooked = true
    end
  end
  return hooked
end

function Data.PlayerMoney()
  if type(GetMoney) == "function" then return GetMoney() end
  return nil
end
