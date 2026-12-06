-- Perekup: расчёт для текущего товара. Собирает данные (скан, Auctionator, TSM, золото) и настройки
-- из PerekupDB, возвращает одну таблицу-итог, которую рисуют окно и панель в аукционе.
local ADDON, ns = ...
local Calc, Data = ns.Calc, ns.Data
local Model = {}
ns.Model = Model

-- Текущий товар и его лоты.
Model.state = { itemID = nil, link = nil, lots = nil, lotsSource = nil, scanTime = nil, manualSell = nil, ownQty = 0, ownMin = nil }
local state = Model.state

function Model.SetItem(itemID, link)
  if itemID ~= state.itemID then
    state.lots, state.lotsSource, state.scanTime, state.manualSell = nil, nil, nil, nil
    state.ownQty, state.ownMin = 0, nil
    state.vendorFlip = nil
  end
  state.itemID, state.link = itemID, link or state.link
end

function Model.SetLots(itemID, lots, source)
  if itemID ~= state.itemID then return end
  state.lots, state.lotsSource, state.scanTime = lots, source or "scan", time()
  state.ownQty, state.ownMin = lots.ownQty or 0, lots.ownMin
  Data.RecordScan(itemID, lots)
end

-- Посчитать другой товар по свежему скану, не сбивая товар, открытый в окне (для «Проверить все»).
function Model.ComputeFor(itemID, lots)
  local saved = {}
  for k, v in pairs(state) do saved[k] = v end
  for k in pairs(state) do state[k] = nil end
  state.itemID, state.ownQty = itemID, 0
  state.lots, state.lotsSource, state.scanTime = lots, "scan", time()
  state.ownQty, state.ownMin = lots.ownQty or 0, lots.ownMin
  Data.RecordScan(itemID, lots)
  local ok, r = pcall(Model.Compute)
  for k in pairs(state) do state[k] = nil end
  for k, v in pairs(saved) do state[k] = v end
  if ok then return r end
  return nil, r
end

-- Срок выставления 12/24/48 ч -> индекс API и дни.
-- Режим «Сдать торговцу»: только расчёт по текущему скану, без прогнозов.
-- Возвращает { vendor, qty, cost, payout, profit, best, lots } или nil, если режим не включён.
-- Лот берётся, только если его цена за штуку строго ниже цены торговца.
function Model.VendorView()
  local v = state.vendorFlip
  if not v then return nil end
  local out = { vendor = v, qty = 0, cost = 0, payout = 0, profit = 0, lots = 0, scanned = state.lots ~= nil and state.lotsSource ~= "manual" }
  for _, lot in ipairs(out.scanned and state.lots or {}) do
    if lot.price < v then
      out.qty, out.cost, out.lots = out.qty + lot.qty, out.cost + lot.price * lot.qty, out.lots + 1
      if not out.best or lot.price < out.best then out.best = lot.price end
    end
  end
  out.cost = math.floor(out.cost + 0.5)
  out.payout = v * out.qty
  out.profit = out.payout - out.cost
  return out
end

function Model.Duration()
  local h = PerekupDB.durationHours or 48
  if h <= 12 then return 1, 0.5 elseif h <= 24 then return 2, 1 end
  return 3, 2
end

function Model.DepositPerUnit()
  local db = PerekupDB
  if db.depositManual then return db.depositManual, true end
  if not state.itemID then return 0, false end
  return Data.DepositPerUnit(state.itemID, (Model.Duration()))
end

-- Главный расчёт. Возвращает таблицу r; r.status: "noitem" | "nodata" | "empty" | "ok".
function Model.Compute()
  local db = PerekupDB
  local r = { itemID = state.itemID, link = state.link }
  if not state.itemID then r.status = "noitem"; return r end
  r.name = Data.ItemName(state.itemID, state.link)

  local cut = db.cut or 0.05
  local deposit = Model.DepositPerUnit()
  r.cut, r.deposit = cut, deposit
  r.money = Data.PlayerMoney()
  r.cap = db.spendCap
  r.budget = Calc.Budget(r.money, r.cap)

  -- Auctionator
  r.hasAuctionator = Data.HasAuctionator()
  r.aPrice = Data.AuctionatorPrice(state.itemID, state.link)
  local history = Data.AuctionatorHistory(state.itemID, state.link)
  r.historyDays = #history
  r.median = Calc.Median(history)
  r.age = Data.AuctionatorAge(state.link)
  r.avail = Data.AuctionatorAvailable(state.itemID, state.link)

  -- лоты: скан или ручной режим
  local lots = state.lots
  r.lotsSource = state.lotsSource
  r.scanTime = state.scanTime
  if not lots then
    local price = db.manualBuyPrice or r.aPrice
    if db.manualQty and db.manualQty > 0 and price then
      lots = { { price = price, qty = db.manualQty } }
      r.lotsSource = "manual"
    else
      r.status = "nodata"
      return r
    end
  end
  local levels = Calc.Levels(lots)
  r.levels = levels
  if #levels == 0 then r.status = "empty"; return r end
  r.total = 0
  for _, lv in ipairs(levels) do r.total = r.total + lv.qty end

  -- ликвидность
  local estV, estW, srcV, srcW, flow = Data.SalesEstimate(state.itemID, state.link)
  r.flow = flow
  r.V0 = db.salesPerDay or estV
  -- поправка по вашим реальным сделкам: если продавалось медленнее/быстрее прогноза
  if not db.salesPerDay and r.V0 and db.calibrate ~= false and ns.Ledger and ns.Ledger.Calibration then
    local cal = ns.Ledger.Calibration()
    if cal.salesFactor then r.salesFactor, r.salesN = cal.salesFactor, cal.salesN; r.V0 = r.V0 * cal.salesFactor end
  end
  r.W = db.inflowPerDay or estW
  r.inflowUnknown = r.W == nil
  r.W = r.W or 0
  r.salesSource = db.salesPerDay and "вручную" or srcV
  r.inflowSource = db.inflowPerDay and "вручную" or srcW
  -- вставшие рядом с самой дешёвой ценой: по сканам. Без сканов (история Auctionator) они уже внутри W.
  r.M = db.matchPerDay or (flow and flow.match) or 0
  r.matchKnown = db.matchPerDay ~= nil or flow ~= nil
  r.depth = flow and flow.depth or 0
  r.refPrice = r.median or r.aPrice or levels[1].price
  -- свои лоты: не выкупаем, продаём вместе с выкупленными. Их стоимость — сколько вы выручили бы
  -- по обычной цене (можно задать свою в настройках).
  r.ownQty, r.ownMin = state.ownQty or 0, state.ownMin
  r.ownCost = db.ownCost or math.floor(r.refPrice * (1 - cut) + 0.5)
  r.ownCostManual = db.ownCost ~= nil
  local own = { ownQty = r.ownQty, ownCost = r.ownCost }
  r.buyEqual = db.buyEqual == true
  local _, durDays = Model.Duration()
  local liqParams = {
    salesPerDay = r.V0, refPrice = r.refPrice, elasticity = db.elasticity or 1, inflowPerDay = r.W,
    durationDays = durDays, depositPerUnit = deposit, horizonDays = db.horizon or 7, cut = cut,
    matchPerDay = r.M, undercutDepth = r.depth, buyEqual = db.buyEqual == true,
  }
  local verdictOpts = {
    budget = r.budget, minRoi = db.minRoi or 0, cut = cut,
    salesPerDay = r.V0, inflowPerDay = r.W, refPrice = r.refPrice, elasticity = db.elasticity or 1,
    inflowUnknown = r.inflowUnknown, matchPerDay = r.M, buyEqual = db.buyEqual == true,
  }

  -- Режим по умолчанию — прогноз: выкупили, выставили по высшей цене, цену подрезают, она сползает.
  -- Старый расчёт с удержанием цены — галкой в настройках.
  r.holdMode = db.holdMode == true
  if db.decayPerDay then
    r.decay, r.decaySource = db.decayPerDay, "вручную"
  elseif flow then
    r.decay, r.decaySource = flow.decay, string.format("по вашим сканам за %.0f ч", flow.hours)
  else
    local hp = {}
    for _, d in ipairs(Data.AuctionatorDays(state.itemID)) do hp[#hp + 1] = d.price end
    r.decay = Calc.DecayFromHistory(hp)
    r.decaySource = r.decay and string.format("по истории Auctionator за %d дн.", #hp) or nil
  end
  r.decayUnknown = r.decay == nil
  r.newPerDay = r.W + (flow and r.M or 0)
  if not r.holdMode then
    liqParams.decayPerDay = r.decay or 0
    liqParams.newPerDay = r.newPerDay
    -- после выкупа цена сползает обратно туда, где рынок стоял до вас: к самой дешёвой цене сейчас
    -- (или к обычной, если она ниже)
    liqParams.floorPrice = math.min(r.refPrice, levels[1].price)
    r.floorPrice = liqParams.floorPrice
    verdictOpts = { budget = r.budget, minRoi = db.minRoi or 0, decayUnknown = r.decayUnknown }
  end
  local liqFn = r.holdMode and Calc.Liquidity or Calc.Forecast
  local verdictFn = r.holdMode and Calc.Verdict or Calc.ForecastVerdict

  -- варианты цены (на 1м ниже следующего лота)
  r.scenarios = Calc.AllScenarios(levels, { cut = cut, depositPerUnit = deposit, budget = r.budget,
    ownQty = own.ownQty, ownCost = own.ownCost })
  for _, s in ipairs(r.scenarios) do
    s.liq = liqFn(s, liqParams)
    if s.sellSource ~= "none" then s.verdict = verdictFn(s, s.liq, verdictOpts) end
  end

  -- подбор цены
  r.sug = Calc.SuggestPrice(levels, {
    cut = cut, depositPerUnit = deposit, budget = r.budget, liq = liqParams, verdict = verdictOpts,
    ownQty = own.ownQty, ownCost = own.ownCost, buyEqual = r.buyEqual, forecast = not r.holdMode,
  })
  if state.manualSell then
    r.sell, r.suggested = state.manualSell, false
  elseif r.sug then
    r.sell, r.suggested = r.sug.price, true
  end

  if r.sell then
    r.s = Calc.ForPrice(levels, r.sell, { cut = cut, depositPerUnit = deposit, budget = r.budget,
      ownQty = own.ownQty, ownCost = own.ownCost, buyEqual = r.buyEqual })
    r.l = liqFn(r.s, liqParams)
    r.v = verdictFn(r.s, r.l, verdictOpts)
    -- прибыль для показа: с удержанием, если его можно посчитать
    if r.l and r.l.forecast then
      -- прогноз: прибыль уже с учётом сползания цены (и слива остатка, если за 60 дней не продастся)
      r.profit, r.days, r.roi, r.dumped = r.l.profit, r.l.days, r.l.roi, r.l.fails
    elseif r.l and not r.l.fails then
      r.profit, r.days, r.roi = r.l.profit, r.l.days, r.l.roi
    elseif r.l and r.l.fails then
      -- удержать нельзя: показываем, что будет, если держать горизонт и слить остаток
      r.profit, r.dumped = r.l.stressProfit, true
      local base = r.s.investment + (r.s.ownValue or 0)
      r.roi = base > 0 and r.profit / base or 0
    else
      r.profit, r.roi = r.s.profit, r.s.roi
    end
  end
  r.status = "ok"
  if ns.Ideas and ns.Ideas.Checked then ns.Ideas.Checked(r) end
  return r
end

Model.VerdictText = {
  go = "СТОИТ", risky = "РИСКОВАННО", no = "НЕ СТОИТ", unknown = "НЕЛЬЗЯ ОЦЕНИТЬ",
}
Model.VerdictColor = {
  go = { 0.2, 1, 0.2 }, risky = { 1, 0.67, 0 }, no = { 1, 0.27, 0.27 }, unknown = { 0.67, 0.67, 0.67 },
}

-- Короткое пояснение вердикта в одну-две строки (для панели и шапки окна).
function Model.ShortReason(r)
  if not r.v then
    return "Аддон не нашёл цену, при которой выкуп окупается. Впишите свою цену, чтобы проверить её."
  end
  if r.v.code == "go" or r.v.code == "risky" then
    if r.suggested and r.sug and r.l and r.l.forecast then
      local why = string.format("Самая прибыльная цена по прогнозу: средняя продажа %s, %s",
        Calc.FormatMoney(r.l.avgPrice), r.l.days and string.format("распродажа ~%.1f дн.", r.l.days) or "за 60 дней не продастся")
      if r.v.code == "risky" and r.v.reasons[1] then why = why .. ". Риск: " .. r.v.reasons[1] end
      return why
    end
    if r.suggested and r.sug then
      local why = r.l and not r.l.fails
        and string.format("Самая прибыльная удерживаемая цена: продаж %.1f/день против %.1f новых лотов", r.l.salesPerDay, r.l.inflowPerDay)
        or "Максимальная прибыль без учёта удержания"
      if r.v.code == "risky" and r.v.reasons[1] then why = why .. ". Риск: " .. r.v.reasons[1] end
      return why
    end
    return r.v.reasons[1] and ("Риск: " .. r.v.reasons[1]) or "Цену можно удержать, денег хватает"
  end
  return r.v.reasons[1] or ""
end

-- Параметры для списка идей из настроек.
function Model.IdeaOptions()
  local db = PerekupDB
  local _, durDays = Model.Duration()
  return {
    cut = db.cut or 0.05, budget = Calc.Budget(Data.PlayerMoney(), db.spendCap), minRoi = db.minRoi or 0,
    elasticity = db.elasticity or 1, horizonDays = db.horizon or 7, durationDays = durDays,
    minSales = db.ideaMinSales or 2, minQty = db.ideaMinQty or 3, minProfit = db.ideaMinProfit,
    maxCost = db.ideaMaxCost, maxDays = db.ideaMaxDays, onlyGo = db.ideaOnlyGo == true, holdMode = db.holdMode == true,
  }
end
