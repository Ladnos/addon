-- Perekup: чистая математика перекупа (без вызовов WoW API, тестируется в обычном Lua 5.1).
-- Все суммы в меди (copper), 1 золото = 10000 меди.

local _, ns = ...
ns = ns or {}
local Calc = {}
ns.Calc = Calc

local floor = math.floor

-- Сгруппировать лоты по цене за штуку и отсортировать по возрастанию.
-- lots: { {price = <медь за штуку>, qty = <штук>}, ... }
-- Возвращает уровни: { {price=, qty=}, ... } с уникальными ценами.
function Calc.Levels(lots)
  local byPrice = {}
  for _, lot in ipairs(lots or {}) do
    local p, q = floor(tonumber(lot.price) or 0), floor(tonumber(lot.qty) or 0)
    if p > 0 and q > 0 then
      byPrice[p] = (byPrice[p] or 0) + q
    end
  end
  local levels = {}
  for p, q in pairs(byPrice) do
    levels[#levels + 1] = { price = p, qty = q }
  end
  table.sort(levels, function(a, b) return a.price < b.price end)
  return levels
end

-- Чистая выручка с продажи qty штук по цене sell с комиссией cut (0.05 = 5%).
-- Комиссия аукциона берётся с суммы сделки и округляется вниз до меди.
function Calc.NetRevenue(sell, qty, cut)
  local gross = sell * qty
  return gross - floor(gross * cut)
end

-- Минимальная цена продажи за штуку, при которой выкуп окупается (с учётом комиссии).
function Calc.BreakEven(cost, qty, cut)
  if qty <= 0 then return 0 end
  local p = math.ceil(cost / (qty * (1 - cut)))
  -- из-за округления комиссии проверяем и подтягиваем на медь
  while Calc.NetRevenue(p, qty, cut) < cost do p = p + 1 end
  return p
end

-- Полный расчёт одного сценария.
-- opts:
--   levels     — уровни цен (Calc.Levels)
--   buyUpTo    — выкупаем все лоты с ценой <= buyUpTo
--   sell       — цена перевыставления за штуку (если nil — ставим на 1 медь ниже первого оставшегося лота)
--   cut        — комиссия аукциона (по умолчанию 0.05)
--   depositPerUnit — депозит за штуку при выставлении (возвращается при продаже)
function Calc.Scenario(opts)
  local levels = opts.levels or {}
  local cut = opts.cut or 0.05
  local buyUpTo = opts.buyUpTo or 0
  local depositPerUnit = opts.depositPerUnit or 0

  local cost, qty, lastBought = 0, 0, nil
  local nextPrice, remainingQty = nil, 0
  for _, lv in ipairs(levels) do
    if lv.price <= buyUpTo then
      cost = cost + lv.price * lv.qty
      qty = qty + lv.qty
      lastBought = lv.price
    else
      nextPrice = nextPrice or lv.price
      remainingQty = remainingQty + lv.qty
    end
  end

  local sell = opts.sell
  local sellSource = "manual"
  if not sell or sell <= 0 then
    if nextPrice then
      sell = nextPrice - 1          -- подрезаем первый оставшийся лот на 1 медь
      sellSource = "undercut"
    else
      sell = lastBought or 0        -- рынок выкуплен целиком: цену задаёт игрок
      sellSource = "none"
    end
  end

  -- свои штуки уже на аукционе: не выкупаем, но продаём вместе с выкупленными.
  -- Их стоимость (ownCost за шт) — сколько они стоят вам: по умолчанию 0, Model передаёт рыночную оценку.
  local own = opts.ownQty or 0
  local ownValue = own * (opts.ownCost or 0)
  local sellQty = qty + own
  local net = Calc.NetRevenue(sell, sellQty, cut)
  local fee = sell * sellQty - net
  local deposit = depositPerUnit * qty
  local profit = net - cost - ownValue
  local base = cost + ownValue
  return {
    qty = qty,
    ownQty = own,
    ownValue = ownValue,
    sellQty = sellQty,
    cost = cost,
    avgBuy = qty > 0 and floor(cost / qty + 0.5) or 0,
    maxBuy = lastBought or 0,
    sell = sell,
    sellSource = sellSource,
    nextPrice = nextPrice,
    remainingQty = remainingQty,
    gross = sell * sellQty,
    fee = fee,
    net = net,
    deposit = deposit,
    investment = cost + deposit,          -- сколько золота нужно на руках
    profit = profit,
    roi = base > 0 and profit / base or 0,
    breakEven = Calc.BreakEven(cost, qty, cut),
    -- если не продастся и лот сгорит, депозит пропадает
    lossIfExpired = deposit,
  }
end

-- Основной режим: игрок задаёт свою цену P (минимальная цена на рынке после выкупа).
-- Выкупаем все чужие лоты дешевле P и выставляем свои по P.
-- Лоты ровно по P не выкупаем: они стоят по той же цене и продаются наравне с нашими (equalQty).
function Calc.ForPrice(levels, P, opts)
  opts = opts or {}
  local s = Calc.Scenario({
    levels = levels, buyUpTo = opts.buyEqual and P or (P - 1), sell = P,
    cut = opts.cut, depositPerUnit = opts.depositPerUnit, ownQty = opts.ownQty, ownCost = opts.ownCost,
  })
  local equal, above, nextAbove = 0, 0, nil
  for _, lv in ipairs(levels) do
    if lv.price == P then
      if not opts.buyEqual then equal = equal + lv.qty end
    elseif lv.price > P then
      above = above + lv.qty
      nextAbove = nextAbove or lv.price
    end
  end
  s.equalQty = equal
  s.aboveQty = above
  s.nextAbove = nextAbove
  s.affordable = not opts.budget or opts.budget <= 0 or s.investment <= opts.budget
  return s
end

-- Перебрать все пороги выкупа (каждый уровень цены) и посчитать сценарии.
-- Если sell не задан, цена продажи = следующий уровень минус 1 медь.
-- budget (необязательно) — ограничение на вложения.
function Calc.AllScenarios(levels, opts)
  opts = opts or {}
  local out = {}
  for i, lv in ipairs(levels) do
    local s = Calc.Scenario({
      levels = levels,
      buyUpTo = lv.price,
      sell = opts.sell,
      cut = opts.cut,
      depositPerUnit = opts.depositPerUnit,
      ownQty = opts.ownQty,
      ownCost = opts.ownCost,
    })
    s.level = i
    s.affordable = not opts.budget or opts.budget <= 0 or s.investment <= opts.budget
    out[#out + 1] = s
  end
  return out
end

-- Лучший сценарий: максимальная прибыль среди доступных по бюджету и с положительной прибылью.
-- minRoi (необязательно) — отсечь сценарии с ROI ниже порога (например 0.1 = 10%).
function Calc.Best(scenarios, minRoi)
  local best
  for _, s in ipairs(scenarios) do
    if s.affordable and s.sellSource ~= "none" and s.profit > 0 and s.roi >= (minRoi or 0) then
      if not best or s.profit > best.profit then best = s end
    end
  end
  return best
end

-- ---------- ликвидность и удержание цены ----------
--
-- Модель (упрощённый "корнеринг" рынка):
--   V(S) = V0 * (S / P0)^(-e)  — продажи в день по нашей цене S. V0 — продажи в день по обычной
--                                цене P0 (медиана), e — эластичность спроса (1 = поднял цену вдвое,
--                                продаж стало вдвое меньше).
--   W                         — сколько новых штук в день выставляют конкуренты. Чтобы удержать цену,
--                                их приходится откупать (по умолчанию за S - 1 медь: конкуренты подрезают
--                                нашу цену) и продавать вместе со своими.
--   Чистый спрос D = V - W. Если D <= 0, удержать цену нельзя: рынок наполняется быстрее, чем продаётся.
--   Время распродажи T = Q / D дней.
--   За это время откупаем W*T штук, продаём V*T штук.
--   Сгоревшие депозиты: каждая штука висит в среднем T/2 дней и переставляется каждые d дней.
--   Прибыль = выручка - закупка - откуп конкурентов - сгоревшие депозиты.
--   Стресс-тест: на день H сдаёмся и сливаем остаток по P0.
--
-- p: salesPerDay (V0), refPrice (P0), elasticity (e, по умолчанию 1), inflowPerDay (W, по умолчанию 0),
--    inflowPrice (по умолчанию S - 1), durationDays (d, по умолчанию 2),
--    depositPerUnit, horizonDays (H, по умолчанию 7), cut,
--    matchPerDay (M): сколько штук в день конкуренты выставляют ровно по вашей цене. Их не выкупаем:
--    они встают в очередь рядом с вашими и забирают часть покупателей. buyEqual — выкупать и их.
function Calc.Liquidity(s, p)
  local V0 = tonumber(p.salesPerDay)
  local Q = s.sellQty or s.qty
  local ownValue = s.ownValue or 0
  if not V0 or V0 <= 0 or Q <= 0 or s.sellSource == "none" then return nil end
  local cut = p.cut or 0.05
  local P0 = p.refPrice
  local e = p.elasticity or 1
  local S = s.sell
  local V = V0
  if P0 and P0 > 0 and S > 0 then V = V0 * (S / P0) ^ (-e) end
  local W = p.inflowPerDay or 0
  local M = p.matchPerDay or 0
  -- подрезающие ставят чуть ниже вашей цены (в среднем на undercutDepth): откупаем их по этой цене
  local inflowPrice = p.inflowPrice or math.min(S - 1, floor(S * (1 - (p.undercutDepth or 0)) + 0.5))
  if p.buyEqual then
    -- вставших рядом тоже выкупаем, по вашей цене
    if W + M > 0 then inflowPrice = floor((W * inflowPrice + M * S) / (W + M) + 0.5) end
    W, M = W + M, 0
  end
  local d = p.durationDays or 2
  local dep = p.depositPerUnit or 0
  local H = p.horizonDays or 7
  local dumpPrice = P0 or s.avgBuy
  -- лоты конкурентов ровно по нашей цене (не выкупаем): продаются наравне с нашими и делят покупателей
  local E = s.equalQty or 0
  -- ваша доля в очереди по цене S за h дней: ваши + откупленные против конкурентов по той же цене
  local function share(h)
    local mine, all = Q + W * h, Q + E + (W + M) * h
    return all > 0 and mine / all or 1
  end

  local r = { equalQty = E, salesPerDay = V, inflowPerDay = W, matchPerDay = M, netDemand = V - W - M, horizon = H,
    inflowPrice = inflowPrice }
  if V - W - M <= 0 then
    r.fails = true
    r.matchFails = M > 0 and V - W > 0
    -- что будет, если всё же держать цену H дней и потом слить
    local defend = W * H
    local sold = math.min(V * H * share(H), Q + defend)
    local left = Q + defend - sold
    r.stressProfit = Calc.NetRevenue(S, floor(sold), cut) + Calc.NetRevenue(dumpPrice, floor(left), cut)
      - s.cost - ownValue - floor(defend * inflowPrice) - floor(dep * sold * H / (2 * d))
    return r
  end

  -- очередь по цене S: стартует с Q + E, пополняется на W (ваши откупленные) и M (чужие), уходит со скоростью V
  local T = (Q + E) / (V - W - M)
  local defendUnits = W * T
  local sold = V * T - E - M * T
  r.days = T
  r.ownSalesPerDay = T > 0 and sold / T or V
  r.matchSold = M * T
  r.defendUnits = floor(defendUnits + 0.5)
  r.defendCost = floor(defendUnits * inflowPrice + 0.5)
  r.lostDeposit = floor(dep * sold * T / (2 * d) + 0.5)
  r.revenue = Calc.NetRevenue(S, floor(sold + 0.5), cut)
  r.profit = r.revenue - s.cost - ownValue - r.defendCost - r.lostDeposit
  r.profitPerDay = T > 0 and r.profit / T or r.profit
  r.peakCapital = s.investment + r.defendCost
  r.roi = (r.peakCapital + ownValue) > 0 and r.profit / (r.peakCapital + ownValue) or 0

  -- стресс: на день H (если не успели) сдаёмся и сливаем остаток по P0
  local h = math.min(T, H)
  local soldH = math.min(V * h * share(h), Q + W * h)
  local defendH = W * h
  local leftH = Q + defendH - soldH
  r.stressProfit = Calc.NetRevenue(S, floor(soldH + 0.5), cut) + Calc.NetRevenue(dumpPrice, floor(leftH + 0.5), cut)
    - s.cost - ownValue - floor(defendH * inflowPrice + 0.5) - floor(dep * soldH * h / (2 * d) + 0.5)
  -- мгновенный обвал: сразу сливаем всё по P0
  r.crashProfit = Calc.NetRevenue(dumpPrice, Q, cut) - s.cost - ownValue
  return r
end

-- Оценить поток продаж и новых лотов по последовательным сканам.
-- snaps: { {t = <секунды>, levels = { [price] = qty }, own =, ownMin =}, ... } по возрастанию времени.
-- Уменьшение количества = продажи (или снятия), увеличение = новые лоты.
-- Пары с резким падением (>40% рынка менее чем за час) считаем собственным выкупом и пропускаем.
--
-- Новые лоты продавцы ставят не по абсолютной цене, а относительно самой дешёвой на момент выставления:
-- ровно по ней (встают рядом) или чуть ниже (подрезают). Поэтому делим их относительно самой низкой цены
-- предыдущего снимка (с учётом ваших лотов):
--   undercut — дешевле неё: удерживая свою цену, их придётся откупать (в среднем на depth дешевле);
--   match    — ровно по ней: не выкупаем, делят с вами покупателей;
--   above    — дороже: пока висят ваши, не продаются.
-- Когда вы выкупили всё дешёвое и стоите первым, те же продавцы встанут на вашу цену или чуть ниже.
-- Возвращает { sales =, added =, hours =, undercut =, match =, above =, depth =, decay = } (штук в день) или nil.
function Calc.EstimateFlow(snaps)
  local sold, added, seconds, cancelled = 0, 0, 0, 0
  local under, matched, above, depthSum, drop = 0, 0, 0, 0, 0
  for i = 2, #(snaps or {}) do
    local a, b = snaps[i - 1], snaps[i]
    local dt = (b.t or 0) - (a.t or 0)
    if dt >= 300 and dt <= 3 * 86400 then
      local down, up, totalA = 0, 0, 0
      local prices = {}
      local floorA = a.ownMin
      for p, q in pairs(a.levels) do
        prices[p] = true; totalA = totalA + q
        if not floorA or p < floorA then floorA = p end
      end
      for p in pairs(b.levels) do prices[p] = true end
      local u, m, ab, dsum = 0, 0, 0, 0
      local minNew
      -- Покупатели берут самое дешёвое. Если на какой-то цене лоты остались, всё, что пропало дороже неё,
      -- не продано, а снято или истекло (перевыставления, лоты по 12/24/48 ч). Продажами считаем только
      -- уменьшение на ценах не выше самой дешёвой уцелевшей.
      local survivor
      for p, q in pairs(a.levels) do
        if (b.levels[p] or 0) > 0 and (not survivor or p < survivor) then survivor = p end
      end
      local soldPair, cancelPair = 0, 0
      for p in pairs(prices) do
        local diff = (b.levels[p] or 0) - (a.levels[p] or 0)
        if diff < 0 then
          down = down - diff
          if not survivor or p <= survivor then soldPair = soldPair - diff else cancelPair = cancelPair - diff end
        elseif diff > 0 then
          up = up + diff
          if not floorA or p == floorA then m = m + diff
          elseif p < floorA then
            u = u + diff; dsum = dsum + diff * (floorA - p) / floorA
            if not minNew or p < minNew then minNew = p end
          else ab = ab + diff end
        end
      end
      local selfBuyout = dt < 3600 and totalA > 0 and down > 0.4 * totalA
      if not selfBuyout then
        under, matched, above, depthSum = under + u, matched + m, above + ab, depthSum + dsum
        -- насколько опустилась самая низкая цена из-за подрезки
        if minNew and floorA then drop = drop + math.log(floorA / minNew) end
        -- ваши проданные штуки — тоже продажи рынка; ваши новые лоты — не конкуренты
        local ownDown = math.max(0, (a.own or 0) - (b.own or 0))
        sold, added, seconds = sold + soldPair + ownDown, added + up, seconds + dt
        cancelled = cancelled + cancelPair
      end
    end
  end
  if seconds <= 0 then return nil end
  local days = seconds / 86400
  return {
    sales = sold / days, added = added / days, hours = seconds / 3600, cancelled = cancelled / days,
    undercut = under / days, match = matched / days, above = above / days,
    depth = under > 0 and depthSum / under or 0,
    decay = drop / days,  -- скорость сползания самой низкой цены из-за подрезки, доля в день
  }
end

-- Лучший сценарий с учётом ликвидности (s.liq заполнен Calc.Liquidity):
-- исключаем сценарии, где цену не удержать или распродажа дольше горизонта, выбираем макс. прибыль.
-- Если ликвидность не задана ни для одного сценария — обычный Calc.Best.
function Calc.BestLiquid(scenarios, minRoi)
  local any = false
  local best
  for _, s in ipairs(scenarios) do
    local l = s.liq
    if l then
      any = true
      if s.affordable and s.sellSource ~= "none" and not l.fails and l.days <= l.horizon and l.profit > 0 and l.roi >= (minRoi or 0) then
        if not best or l.profit > best.liq.profit then best = s end
      end
    end
  end
  if not any then return Calc.Best(scenarios, minRoi) end
  return best
end

-- Оценка продаж в день по дневным остаткам на аукционе (история Auctionator, поле available).
-- series — количество штук на аукционе по дням, от старых к новым.
-- Уменьшение за день считаем продажами (это нижняя граница: новые лоты за тот же день его маскируют).
-- Возвращает продаж/день и число дней или nil.
-- Третьим значением — новые лоты в день: рост количества за день (тоже нижняя оценка).
function Calc.SalesFromAvailability(series)
  local drops, rises, days = 0, 0, 0
  for i = 2, #(series or {}) do
    local a, b = series[i - 1], series[i]
    if type(a) == "number" and type(b) == "number" then
      days = days + 1
      if b < a then drops = drops + (a - b) else rises = rises + (b - a) end
    end
  end
  if days == 0 then return nil end
  return drops / days, days, rises / days
end

-- Сколько можно потратить: золото персонажа, ограниченное лимитом трат (cap). Любое из двух может быть nil.
function Calc.Budget(money, cap)
  if cap and cap > 0 then
    if money then return math.min(money, cap) end
    return cap
  end
  return money
end

-- Максимальная цена, при которой продажи ещё обгоняют новые лоты конкурентов: V0*(P/P0)^(-e) > W.
-- Выше неё удержать цену нельзя. nil — если ограничения нет (W = 0) или данных мало.
function Calc.MaxHoldPrice(V0, W, P0, e)
  if not (V0 and V0 > 0 and W and W > 0 and P0 and P0 > 0) then return nil end
  if V0 <= W then return 0 end
  if not e or e <= 0 then return nil end      -- спрос не зависит от цены: держится при любой
  return floor(P0 * (V0 / W) ^ (1 / e))
end

-- Вердикт по сценарию своей цены.
-- s — Calc.ForPrice, l — Calc.Liquidity (может быть nil), opts: budget, minRoi, horizonDays, cut,
-- salesPerDay, inflowPerDay, refPrice, elasticity.
-- Возвращает { code = "go"|"risky"|"no"|"unknown", reasons = {...}, ... }.
function Calc.Verdict(s, l, opts)
  opts = opts or {}
  local cut = opts.cut or 0.05
  local v = { reasons = {} }
  local function why(t) v.reasons[#v.reasons + 1] = t end
  local no, risky = false, false

  -- подрезающие и вставшие рядом идут за вашей ценой, поэтому их поток от неё почти не зависит:
  -- держать можно, пока продаж по цене больше, чем их вместе
  local Wp = opts.inflowPerDay
  if Wp then Wp = Wp + (opts.matchPerDay or 0) end
  v.maxHoldPrice = Calc.MaxHoldPrice(opts.salesPerDay, Wp, opts.refPrice, opts.elasticity)

  if s.qty == 0 and (s.ownQty or 0) == 0 then why("дешевле этой цены лотов нет — выкупать нечего") end
  if l and opts.inflowUnknown then
    risky = true
    why("неизвестно, сколько лотов выставляют конкуренты: удержание посчитано без них")
  end

  if l then
    if l.fails then
      no = true
      if l.matchFails then
        why(string.format("конкуренты встают по вашей цене (%.1f шт/день) и вместе с откупом новых лотов это не меньше продаж (%.1f/день): ваши почти не продаются",
          l.matchPerDay, l.salesPerDay))
      else
        why("подрезающих конкурентов больше, чем продаётся по этой цене: удержать нельзя")
      end
    else
      -- деньги в день во время удержания: + продажи, - откуп новых лотов
      v.dailyDefend = floor(l.inflowPerDay * (l.inflowPrice or (s.sell - 1)) + 0.5)
      v.dailyIncome = floor((l.ownSalesPerDay or l.salesPerDay) * s.sell * (1 - cut) + 0.5)
      v.dailyFlow = v.dailyIncome - v.dailyDefend
      local deficit = v.dailyFlow < 0 and -v.dailyFlow * l.days or 0
      v.cashNeeded = s.investment + floor(deficit + 0.5)
      if l.profit <= 0 then no = true; why("удержание съедает всю прибыль") end
      if l.roi < (opts.minRoi or 0) then no = true; why("доходность ниже заданного минимума") end
      if (l.matchPerDay or 0) > 0 and l.matchPerDay >= 0.3 * l.salesPerDay then
        risky = true
        why(string.format("по вашей цене встают конкуренты: ~%.1f шт/день, вам достаётся ~%.0f%% покупателей",
          l.matchPerDay, 100 * (l.ownSalesPerDay or 0) / l.salesPerDay))
      end
      if l.days > l.horizon then
        risky = true
        why(string.format("распродажа займёт ~%.0f дн., дольше горизонта %d дн.", l.days, l.horizon))
      end
      if l.stressProfit and l.stressProfit < 0 then
        risky = true
        why("если цена не удержится и придётся слить остаток — будет убыток")
      end
    end
  else
    v.cashNeeded = s.investment
  end

  if opts.budget and opts.budget > 0 and v.cashNeeded and v.cashNeeded > opts.budget then
    no = true
    why("не хватает денег: нужно " .. Calc.FormatMoney(v.cashNeeded) .. ", доступно " .. Calc.FormatMoney(opts.budget))
  end
  if not l and s.profit <= 0 then no = true; why("продажа по этой цене не окупает выкуп") end

  if no then v.code = "no"
  elseif not l then v.code = "unknown"; why("нет данных о продажах в день — удержание не оценить")
  elseif risky then v.code = "risky"
  else v.code = "go" end
  return v
end

-- ---------- прогноз: выкупили, выставили по высшей цене, цену подрезают ----------
--
-- Сценарий: выкупаем всё дешевле S и выставляем по S. Цену никто не держит: продавцы ставят новые лоты
-- от самой дешёвой цены, чаще чуть ниже, и самая низкая цена на аукционе сползает к обычной.
-- Мы раз в repriceDays перевыставляем свои лоты по самой низкой цене (сгорает депозит).
-- Покупатели берут самое дешёвое; по одной цене продажи делятся пропорционально количеству.
--
-- Модель цены: market(t) = max(floor, S * exp(-decay * t)), floor — обычная цена P0 (ниже неё подрезать
-- продавцам невыгодно, и до выкупа рынок стоял там). decay — скорость сползания (доля в день, по сканам
-- или по истории Auctionator). Конкуренты добавляют newPerDay штук в день по market(t).
-- Продажи в день по цене p: V0 * (P0 / p)^e.
--
-- p: salesPerDay (V0), refPrice (P0), elasticity, cut, depositPerUnit, durationDays, horizonDays (H),
--    decayPerDay, newPerDay (подрезают + встают рядом), floorPrice (по умолчанию P0),
--    repriceDays (0.5), maxDays (60).
-- Возвращает таблицу в тех же полях, что Calc.Liquidity (days, profit, roi, stressProfit, crashProfit,
-- fails, salesPerDay, ...), плюс avgPrice, endPrice, path = { {day, price, left}, ... }, soldByH.
function Calc.Forecast(s, p)
  local V0 = tonumber(p.salesPerDay)
  local Q = s.sellQty or s.qty
  if not V0 or V0 <= 0 or not Q or Q <= 0 or s.sellSource == "none" then return nil end
  local cut = p.cut or 0.05
  local S = s.sell
  local P0 = p.refPrice or S
  local e = p.elasticity or 1
  local floorP = math.min(p.floorPrice or P0, S)
  local decay = p.decayPerDay or 0
  local N = p.newPerDay or 0
  local dep = p.depositPerUnit or 0
  local H = p.horizonDays or 7
  local rd = p.repriceDays or 0.5
  local d = p.durationDays or 2
  local maxDays = p.maxDays or 60
  local ownValue = s.ownValue or 0

  local function market(t) return math.max(floorP, S * math.exp(-decay * t)) end
  local function demand(price) return V0 * (P0 / price) ^ e end

  -- шаг по времени: мелкий в первые дни (там решается почти всё), дальше крупнее — так в десятки раз быстрее
  local function stepAt(tt) if tt < 2 then return 0.05 elseif tt < 10 then return 0.25 end return 1 end
  local dt
  local t, price = 0, S
  local ours, comp = Q, s.equalQty or 0
  local revenue, lost, sold, compSold = 0, 0, 0, 0
  local nextReprice, nextExpire = rd, d
  local soldByH, revenueByH, leftH, priceH
  local path = { { day = 0, price = S, left = Q } }
  local marks = { 1, 3, 7, 14, 30 }
  local mi = 1
  while ours > 1e-6 and t < maxDays do
    dt = stepAt(t)
    local m = market(t)
    -- раз в repriceDays опускаем свои лоты до самой низкой цены (депозит за них сгорает)
    if t >= nextReprice then
      nextReprice = nextReprice + rd
      if m < price - 0.5 then
        price = floor(m + 0.5)
        lost = lost + dep * ours
        nextExpire = t + d
      end
    end
    if t >= nextExpire then lost = lost + dep * ours; nextExpire = t + d end
    comp = comp + N * dt
    local low = math.min(m, price)
    local buy = demand(low) * dt
    -- конкуренты по цене ниже нашей продаются первыми
    if m < price - 0.5 then
      local c = math.min(comp, buy); comp = comp - c; compSold = compSold + c; buy = buy - c
      if buy > 0 then buy = buy * (demand(price) / demand(low)) end
    end
    local frac = 1
    if buy > 0 then
      local share = (ours + comp) > 0 and ours / (ours + comp) or 1
      local want = buy * share
      local mine = math.min(ours, want)
      -- распродали внутри шага: время — только его доля, чтобы срок не зависел от размера шага
      if want > ours and want > 0 then frac = ours / want end
      local theirs = math.min(comp, buy - mine)
      ours, comp = ours - mine, comp - theirs
      sold, compSold = sold + mine, compSold + theirs
      revenue = revenue + mine * price * (1 - cut)
    end
    t = t + dt * frac
    if not soldByH and t >= H then soldByH, revenueByH, leftH, priceH = sold, revenue, ours, market(t) end
    if marks[mi] and t >= marks[mi] then
      path[#path + 1] = { day = marks[mi], price = price, left = ours }
      mi = mi + 1
    end
  end

  local r = { forecast = true, horizon = H, salesPerDay = demand(S), inflowPerDay = N, matchPerDay = 0,
    decayPerDay = decay, path = path, lostDeposit = floor(lost + 0.5), defendCost = 0, defendUnits = 0,
    equalQty = s.equalQty or 0 }
  r.revenue = floor(revenue + 0.5)
  r.avgPrice = sold > 0 and floor(revenue / (1 - cut) / sold + 0.5) or S
  r.endPrice = price
  r.peakCapital = s.investment
  r.crashProfit = Calc.NetRevenue(P0, Q, cut) - s.cost - ownValue
  if ours > 1e-6 then
    -- за maxDays не продали: остаток сливаем по обычной цене
    r.fails = true
    r.left = floor(ours + 0.5)
    r.days = nil
    r.profit = r.revenue + Calc.NetRevenue(floorP, r.left, cut) - s.cost - ownValue - r.lostDeposit
  else
    r.days = t
    r.profit = r.revenue - s.cost - ownValue - r.lostDeposit
  end
  r.ownSalesPerDay = (r.days and r.days > 0) and Q / r.days or nil
  r.profitPerDay = (r.days and r.days > 0) and r.profit / r.days or nil
  local base = s.investment + ownValue
  r.roi = base > 0 and r.profit / base or 0
  -- стресс: на день H остаток сливаем по рыночной цене того дня
  if soldByH and leftH > 1e-6 then
    r.soldByH = floor(soldByH + 0.5)
    r.stressProfit = floor(revenueByH + leftH * priceH * (1 - cut) + 0.5) - s.cost - ownValue - r.lostDeposit
  else
    r.soldByH = Q
    r.stressProfit = r.profit
  end
  return r
end

-- Вердикт по прогнозу. opts: budget, minRoi, decayUnknown, newUnknown.
function Calc.ForecastVerdict(s, l, opts)
  opts = opts or {}
  local v = { reasons = {} }
  local function why(t) v.reasons[#v.reasons + 1] = t end
  local no, risky = false, false
  v.cashNeeded = s.investment
  if s.qty == 0 and (s.ownQty or 0) == 0 then why("дешевле этой цены лотов нет — выкупать нечего") end
  if l then
    if l.profit <= 0 then
      no = true
      why(string.format("цена сползёт раньше, чем продастся: средняя цена продажи ~%s, выкуп в среднем %s",
        Calc.FormatMoney(l.avgPrice), Calc.FormatMoney(s.avgBuy or 0)))
    elseif l.roi < (opts.minRoi or 0) then
      no = true; why("доходность ниже заданного минимума")
    end
    if l.fails then
      risky = true; why("за 60 дней всё не продастся — остаток придётся слить")
    elseif l.days > l.horizon then
      risky = true
      why(string.format("распродажа займёт ~%.0f дн., дольше горизонта %d дн.", l.days, l.horizon))
    end
    if not no and l.stressProfit < 0 then
      risky = true; why("если через горизонт слить остаток по рынку — будет убыток")
    end
    if opts.decayUnknown then
      risky = true; why("неизвестно, как быстро подрезают: нет сканов и истории цен")
    end
  elseif s.profit <= 0 then
    no = true; why("продажа по этой цене не окупает выкуп")
  end
  if opts.budget and opts.budget > 0 and v.cashNeeded > opts.budget then
    no = true
    why("не хватает денег: нужно " .. Calc.FormatMoney(v.cashNeeded) .. ", доступно " .. Calc.FormatMoney(opts.budget))
  end
  if no then v.code = "no"
  elseif not l then v.code = "unknown"; why("нет данных о продажах в день — прогноз не построить")
  elseif risky then v.code = "risky"
  else v.code = "go" end
  return v
end

-- Скорость сползания самой низкой цены по дневной истории Auctionator (доля в день):
-- среднее по дням падения минимальной цены (рост не считаем — его дают выкупы и пустой рынок).
function Calc.DecayFromHistory(prices)
  local sum, n = 0, 0
  for i = 2, #(prices or {}) do
    local a, b = prices[i - 1], prices[i]
    if type(a) == "number" and type(b) == "number" and a > 0 and b > 0 then
      n = n + 1
      if b < a then sum = sum + math.log(a / b) end
    end
  end
  if n == 0 then return nil end
  return sum / n
end

-- Округлить цену до "человеческой": от 1з — до серебра, от 100з — до золота.
local function nicePrice(p)
  if p >= 1000000 then return floor(p / 10000) * 10000 end
  if p >= 10000 then return floor(p / 100) * 100 end
  return floor(p)
end

-- Подобрать цену продажи P для режима «выкупить всё дешевле P».
-- Кандидаты: на 1 медь ниже каждого уровня цены (дешевле вас никого) и сетка цен между самым дешёвым
-- лотом и пределом удержания. Для каждого — Calc.ForPrice + Calc.Liquidity + Calc.Verdict.
-- Выбор: сначала вердикт «стоит», потом «рискованно», внутри — максимальная прибыль с удержанием.
-- Без данных о продажах — максимальная прибыль без удержания (вердикт «нельзя оценить»).
-- o: cut, depositPerUnit, budget, liq (параметры Calc.Liquidity), verdict (параметры Calc.Verdict).
-- Возвращает { price, scenario, liq, verdict, reason } или nil.
function Calc.SuggestPrice(levels, o)
  if not levels or #levels == 0 then return nil end
  o = o or {}
  local lp, vp = o.liq or {}, o.verdict or {}
  -- o.forecast: считать по прогнозу сползания цены (Calc.Forecast), иначе по удержанию (Calc.Liquidity)
  local liqFn = o.forecast and Calc.Forecast or Calc.Liquidity
  local verdictFn = o.forecast and Calc.ForecastVerdict or Calc.Verdict
  local low = levels[1].price + 1
  local high = math.max(levels[#levels].price, lp.refPrice or 0)
  local holdW = lp.inflowPerDay and (lp.inflowPerDay + (lp.buyEqual and 0 or (lp.matchPerDay or 0)))
  local maxHold = not o.forecast and Calc.MaxHoldPrice(lp.salesPerDay, holdW, lp.refPrice, lp.elasticity) or nil
  if maxHold and maxHold > 0 then high = math.max(high, math.min(maxHold, high * 2))
  elseif maxHold ~= 0 then high = high * 2 end
  if o.maxPrice and o.maxPrice >= low then high = math.min(high, o.maxPrice) end

  local seen, cands = {}, {}
  local function addCand(p)
    p = floor(p)
    if p >= low and (not o.maxPrice or p <= o.maxPrice or o.maxPrice < low) and not seen[p] then
      seen[p] = true; cands[#cands + 1] = p
    end
  end
  for i = 2, #levels do addCand(levels[i].price - 1) end
  if lp.refPrice then addCand(lp.refPrice) end
  local steps = o.steps or 40
  for i = 0, steps do addCand(nicePrice(low + (high - low) * i / steps)) end
  if #cands == 0 then addCand(high) end

  local rank = { go = 3, risky = 2, unknown = 1, no = 0 }
  local best, fallback
  for _, P in ipairs(cands) do
    local sc = Calc.ForPrice(levels, P, { cut = o.cut, depositPerUnit = o.depositPerUnit, budget = o.budget,
      ownQty = o.ownQty, ownCost = o.ownCost, buyEqual = o.buyEqual })
    if sc.qty > 0 or (sc.ownQty or 0) > 0 then
      local l = liqFn(sc, lp)
      local v = verdictFn(sc, l, vp)
      local profit = (l and not l.fails) and l.profit or sc.profit
      local r = rank[v.code]
      -- запасной вариант: наименее плохая цена, чтобы всегда показать цифры
      local fp = (l and l.fails) and l.stressProfit or profit
      if sc.affordable and (not fallback or fp > fallback.profit) then
        fallback = { price = P, scenario = sc, liq = l, verdict = v, rank = r, profit = fp, noGood = true }
      end
      if r > 0 and profit > 0 then
        local better = not best or r > best.rank or (r == best.rank and profit > best.profit)
        if better then
          best = { price = P, scenario = sc, liq = l, verdict = v, rank = r, profit = profit }
        end
      end
    end
  end
  if not best then
    if not fallback then return nil end
    local f = fallback
    if f.profit > 0 and f.verdict.reasons[1] then
      f.reason = "прибыль есть, но ни одна цена не проходит ваши условия (" .. f.verdict.reasons[1] ..
        "). Показана самая прибыльная. Условия — в «Настройках»: мин. ROI, лимит трат, горизонт"
    elseif o.forecast then
      f.reason = "выгодной цены нет: при любой цене она сползёт раньше, чем товар продастся. Показана наименее убыточная"
    elseif f.liq and f.liq.fails then
      f.reason = string.format("выгодной цены нет: подрезающих и встающих рядом (%.1f/день) не меньше, чем продаётся по любой цене (%.1f/день). " ..
        "Показана наименее убыточная цена: держать %d дн. и слить остаток", f.liq.inflowPerDay + (f.liq.matchPerDay or 0), f.liq.salesPerDay, f.liq.horizon)
    else
      f.reason = "выгодной цены нет: показана наименее убыточная. Причина — в списке выше"
    end
    return f
  end

  local s, l = best.scenario, best.liq
  local parts = {}
  if l and l.forecast then
    parts[#parts + 1] = string.format("самая прибыльная по прогнозу: продастся за ~%s, средняя цена продажи %s",
      l.days and string.format("%.1f дн.", l.days) or "60+ дн.", Calc.FormatMoney(l.avgPrice))
  elseif l and not l.fails then
    parts[#parts + 1] = string.format("самая прибыльная цена, которую можно удержать: продажи %.1f шт/день, подрезают %.1f, встают рядом %.1f",
      l.salesPerDay, l.inflowPerDay, l.matchPerDay or 0)
    if best.verdict.maxHoldPrice and best.verdict.maxHoldPrice > 0 then
      parts[#parts + 1] = "предел удержания " .. Calc.FormatMoney(best.verdict.maxHoldPrice)
    end
    if l.days > 0 then parts[#parts + 1] = string.format("распродажа ~%.1f дн.", l.days) end
  else
    parts[#parts + 1] = "максимальная прибыль без учёта удержания (нет данных о продажах в день)"
  end
  if s.nextAbove and best.price == s.nextAbove - 1 then
    parts[#parts + 1] = "на 1м ниже следующего лота " .. Calc.FormatMoney(s.nextAbove)
  end
  best.reason = table.concat(parts, "; ")
  return best
end

-- Грубая оценка товара для списка идей — только по дневной истории Auctionator, без списка лотов.
-- days: { {price = мин. цена дня, available = штук на аукционе}, ... } от старых к новым.
-- Считаем, что весь текущий объём выкупается по средней между текущей ценой и медианой,
-- и подбираем цену продажи так же, как Calc.SuggestPrice.
-- o: cut, budget, minRoi, elasticity, horizonDays, depositPerUnit, durationDays, minDays (по умолчанию 3),
--    фильтры из настроек: minSales (2), minQty (3), minProfit, maxCost (макс. вложение в товар),
--    maxDays (распродать не дольше), onlyGo (только «стоит»),
--    flow — Calc.EstimateFlow по вашим сканам этого товара: продажи, подрезающие и встающие рядом.
-- Без сканов вердикт «стоит» заменяется на «check» (проверить сканом).
function Calc.Idea(days, o)
  o = o or {}
  local prices, avail, maxSeen = {}, {}, 0
  local Q
  for _, d in ipairs(days or {}) do
    if type(d.price) == "number" and d.price > 0 then
      prices[#prices + 1] = d.price
      if d.price > maxSeen then maxSeen = d.price end
    end
    -- дни без данных об остатке оставляем пропуском (false), чтобы не сбить порядок дней
    avail[#avail + 1] = type(d.available) == "number" and d.available or false
    if type(d.available) == "number" then Q = d.available end
  end
  if #prices < (o.minDays or 3) then return nil end
  local P0 = Calc.Median(prices)
  local cur = o.current or prices[#prices]
  local V, nDays, W = Calc.SalesFromAvailability(avail)
  if not V or V <= 0 then return nil end
  if type(Q) ~= "number" or Q <= 0 then return nil end
  -- История Auctionator видит только чистое изменение остатка за день: сколько выставили и сколько купили
  -- по отдельности, и сколько встаёт ровно по вашей цене, она не знает. Если товар вы уже сканировали
  -- несколько раз, берём продажи и новые лоты из сканов — так же, как подробный расчёт.
  local flow = o.flow
  local M, depth = 0, 0
  local rough = true
  if flow and flow.sales and flow.sales > 0 then
    V, W, M, depth, rough = flow.sales, flow.undercut or 0, flow.match or 0, flow.depth or 0, false
  end
  -- штучные и редкие товары не для перекупа: мало продаж и мало лотов, оценка по истории ненадёжна
  if V < (o.minSales or 2) or Q < (o.minQty or 3) then return nil end
  local buy = floor((math.min(cur, P0) + math.max(cur, P0)) / 2 + 0.5)
  local levels = { { price = buy, qty = Q } }
  local liq = {
    salesPerDay = V, refPrice = P0, elasticity = o.elasticity or 1, inflowPerDay = W,
    durationDays = o.durationDays or 2, depositPerUnit = o.depositPerUnit or 0,
    horizonDays = o.horizonDays or 7, cut = o.cut or 0.05, matchPerDay = M, undercutDepth = depth,
    -- для прогноза: как быстро сползает цена и сколько лотов добавляют конкуренты
    decayPerDay = (flow and flow.decay) or Calc.DecayFromHistory(prices) or 0, newPerDay = W + M, floorPrice = math.min(P0, cur),
  }
  local ver = {
    budget = o.budget, minRoi = o.minRoi or 0, cut = o.cut or 0.05,
    salesPerDay = V, inflowPerDay = W, refPrice = P0, elasticity = o.elasticity or 1,
    matchPerDay = M,
  }
  -- дороже, чем товар когда-либо стоил за историю, не предлагаем: такую цену рынок не проверял
  local sug = Calc.SuggestPrice(levels, { cut = o.cut, depositPerUnit = o.depositPerUnit, budget = o.budget, liq = liq, verdict = ver,
    maxPrice = math.max(maxSeen, cur), forecast = not o.holdMode, steps = o.steps or 12 })
  if not sug or sug.noGood then return nil end
  local cost = sug.scenario.cost
  local sellDays = sug.liq and sug.liq.days
  local roi = (sug.liq and not sug.liq.fails and sug.liq.roi) or sug.scenario.roi
  if o.minProfit and sug.profit < o.minProfit then return nil end
  if o.maxCost and o.maxCost > 0 and cost > o.maxCost then return nil end
  if o.maxDays and o.maxDays > 0 and sellDays and sellDays > o.maxDays then return nil end
  if o.onlyGo and sug.verdict.code ~= "go" then return nil end
  -- без сканов «стоит» не ставим: по истории не видно, сколько конкурентов встанет рядом
  local verdict = sug.verdict.code
  if rough and verdict == "go" then verdict = "check" end
  return {
    roi = roi, rough = rough, rawVerdict = sug.verdict.code, matchPerDay = M,
    median = P0, current = cur, salesPerDay = V, inflowPerDay = W, days = nDays, qty = Q,
    cost = cost, price = sug.price, profit = sug.profit, verdict = verdict,
    sellDays = sellDays, discount = P0 > 0 and (P0 - cur) / P0 or 0,
  }
end

-- ---------- крафт ----------
-- recipe: { output = itemID, qty = штук за крафт (среднее), reagents = { {itemID =, qty =}, ... } }
-- price(itemID) -> цена за штуку или nil (нет данных). o: cut, deposit (за штуку результата).
-- Возвращает { cost, sale, profit, margin, missing = {itemID...} } или nil, если нет цены результата.
function Calc.CraftProfit(recipe, price, o)
  o = o or {}
  local outPrice = price(recipe.output)
  if not outPrice or outPrice <= 0 then return nil end
  local cost, missing = 0, {}
  for _, rg in ipairs(recipe.reagents or {}) do
    local p = price(rg.itemID)
    if p and p > 0 then cost = cost + p * rg.qty else missing[#missing + 1] = rg.itemID end
  end
  local qty = recipe.qty or 1
  local sale = floor(outPrice * qty * (1 - (o.cut or 0.05)) - (o.deposit or 0) * qty * (o.lostDepositShare or 0) + 0.5)
  local profit = sale - cost
  return { cost = cost, sale = sale, outPrice = outPrice, profit = profit, margin = cost > 0 and profit / cost or nil,
    missing = missing, qty = qty }
end

-- ---------- точность прогноза ----------
-- f: прогноз в момент выкупа { t, qty, predUnitNet (чистыми за штуку), predPerDay (своих продаж в день), predProfit }
-- entries: записи «Дохода» по этому товару. Считаем продажи после f.t.
-- Возвращает { sold, income, days, unitNet, perDay, priceRatio, speedRatio, done } или nil, если продаж мало.
function Calc.ForecastAccuracy(f, entries, now)
  local sold, income, last = 0, 0, nil
  for _, e in ipairs(entries or {}) do
    if e.kind == "sale" and e.t >= f.t then
      sold, income = sold + (e.qty or 0), income + (e.amount or 0)
      if not last or e.t > last then last = e.t end
    end
  end
  if sold <= 0 then return nil end
  local done = sold >= 0.9 * (f.qty or sold)
  -- пока продаём, считаем до сейчас; продали — до последней продажи
  local endT = done and last or (now or last)
  local days = math.max((endT - f.t) / 86400, 1 / 24)
  local r = { sold = sold, income = income, days = days, done = done }
  r.unitNet = income / sold
  r.perDay = sold / days
  if f.predUnitNet and f.predUnitNet > 0 then r.priceRatio = r.unitNet / f.predUnitNet end
  if f.predPerDay and f.predPerDay > 0 then r.speedRatio = r.perDay / f.predPerDay end
  -- мало данных: меньше 5 штук или меньше 20% партии
  r.enough = sold >= math.max(5, 0.2 * (f.qty or 0))
  return r
end

-- Поправка по нескольким сделкам: медиана отношений «факт / прогноз», в пределах [0.25, 2].
-- Возвращает поправку и число сделок, или nil, если сделок меньше minN.
function Calc.Calibration(ratios, minN)
  local vals = {}
  for _, x in ipairs(ratios or {}) do if type(x) == "number" and x > 0 then vals[#vals + 1] = x end end
  if #vals < (minN or 3) then return nil, #vals end
  local m = Calc.Median(vals)
  return math.max(0.25, math.min(2, m)), #vals
end

-- ---------- лоты дешевле цены у торговца ----------
-- entries: { {itemID =, unit = цена за штуку, qty =}, ... } — лоты аукциона (из полного скана или скана товара).
-- vendor(itemID) -> цена продажи торговцу за штуку или nil. o: minProfit (за товар, по умолчанию 1).
-- Сдача торговцу без комиссии и депозита: выгода лота = (торговец - цена) * штук.
-- Возвращает список по товарам, отсортированный по выгоде:
--   { {itemID, vendor, qty, cost, profit, best (самая низкая цена), lots}, ... }
function Calc.VendorDeals(entries, vendor, o)
  o = o or {}
  local byItem, vcache = {}, {}
  for _, e in ipairs(entries or {}) do
    local id, unit, qty = e.itemID, e.unit, e.qty or 1
    if id and unit and unit > 0 and qty > 0 then
      local v = vcache[id]
      if v == nil then v = vendor(id) or false; vcache[id] = v end
      if v and unit < v then
        local d = byItem[id]
        if not d then d = { itemID = id, vendor = v, qty = 0, cost = 0, profit = 0, lots = 0 }; byItem[id] = d end
        d.qty, d.cost, d.lots = d.qty + qty, d.cost + unit * qty, d.lots + 1
        d.profit = d.profit + (v - unit) * qty
        if not d.best or unit < d.best then d.best = unit end
      end
    end
  end
  local out = {}
  for _, d in pairs(byItem) do
    d.cost, d.profit = floor(d.cost + 0.5), floor(d.profit + 0.5)
    if d.profit >= (o.minProfit or 1) then out[#out + 1] = d end
  end
  table.sort(out, function(a, b) return a.profit > b.profit end)
  return out
end

-- Отсортировать идеи: сначала «стоит», потом «рискованно», внутри — по прибыли.
function Calc.RankIdeas(ideas)
  local rank = { go = 4, check = 3, risky = 2, unknown = 1, no = 0 }
  table.sort(ideas, function(a, b)
    local ra, rb = rank[a.verdict] or 0, rank[b.verdict] or 0
    if ra ~= rb then return ra > rb end
    return a.profit > b.profit
  end)
  return ideas
end

-- ---------- учёт дохода ----------
-- entries: { {t=, kind="buy"|"deposit"|"sale", itemID=, name=, qty=, amount=}, ... }, amount всегда >= 0.
-- buy — потрачено на выкуп, deposit — уплачен депозит при выставлении,
-- sale — получено с почты за продажу (выручка минус комиссия плюс возвращённый депозит).
-- Возвращает { items = { [itemID] = {...} }, order = {...}, total = {...} } за период с since (или за всё время).
function Calc.LedgerSummary(entries, since)
  local items, order = {}, {}
  local total = { spent = 0, income = 0, deposits = 0, profit = 0, bought = 0, sold = 0 }
  for _, e in ipairs(entries or {}) do
    if not since or (e.t or 0) >= since then
      local it = items[e.itemID]
      if not it then
        it = { itemID = e.itemID, name = e.name, bought = 0, spent = 0, sold = 0, income = 0, deposits = 0 }
        items[e.itemID] = it
        order[#order + 1] = it
      end
      it.name = it.name or e.name
      local amount, qty = e.amount or 0, e.qty or 0
      if e.kind == "buy" then
        it.bought, it.spent = it.bought + qty, it.spent + amount
        total.bought, total.spent = total.bought + qty, total.spent + amount
      elseif e.kind == "deposit" then
        it.deposits = it.deposits + amount
        total.deposits = total.deposits + amount
      elseif e.kind == "sale" then
        it.sold, it.income = it.sold + qty, it.income + amount
        total.sold, total.income = total.sold + qty, total.income + amount
      end
    end
  end
  total.realized, total.stockValue = 0, 0
  for _, it in ipairs(order) do
    it.profit = it.income - it.spent - it.deposits          -- деньги: пришло минус ушло
    it.stock = math.max(0, it.bought - it.sold)
    it.avgBuy = it.bought > 0 and floor(it.spent / it.bought + 0.5) or 0
    -- прибыль по проданному: выручка минус закупка проданных штук (по средней) минус депозиты
    local soldCost = it.bought > 0 and math.min(it.sold, it.bought) * it.avgBuy or 0
    it.realized = it.income - soldCost - it.deposits
    it.stockValue = it.stock * it.avgBuy
    total.realized = total.realized + it.realized
    total.stockValue = total.stockValue + it.stockValue
  end
  total.profit = total.income - total.spent - total.deposits
  table.sort(order, function(a, b) return a.realized > b.realized end)
  return { items = items, order = order, total = total }
end

-- Медиана списка чисел.
function Calc.Median(values)
  local t = {}
  for _, v in ipairs(values or {}) do
    if type(v) == "number" and v > 0 then t[#t + 1] = v end
  end
  if #t == 0 then return nil end
  table.sort(t)
  local n = #t
  if n % 2 == 1 then return t[(n + 1) / 2] end
  return floor((t[n / 2] + t[n / 2 + 1]) / 2 + 0.5)
end

-- ---------- деньги ----------

-- Разобрать строку с ценой в медь.
-- Понимает: "12.5" (золото), "12g 34s 5c", "12з 34с 5м", "12 34 05" не поддерживается.
function Calc.ParseMoney(text)
  if type(text) == "number" then return floor(text * 10000 + 0.5) end
  if type(text) ~= "string" then return nil end
  local s = text:lower():gsub(",", "."):gsub("%s+", "")
  if s == "" then return nil end
  local plain = tonumber(s)
  if plain then return floor(plain * 10000 + 0.5) end

  -- русские буквы в UTF-8: з = \208\183, с = \209\129, м = \208\188 (и заглавные)
  s = s:gsub("\208\151", "g"):gsub("\208\183", "g")   -- З з
       :gsub("\208\161", "s"):gsub("\209\129", "s")   -- С с
       :gsub("\208\156", "c"):gsub("\208\188", "c")   -- М м
  local total, matched = 0, false
  for num, unit in s:gmatch("(%d+%.?%d*)([gsc])") do
    local n = tonumber(num)
    if unit == "g" then total = total + n * 10000
    elseif unit == "s" then total = total + n * 100
    else total = total + n end
    matched = true
  end
  if not matched then return nil end
  -- в строке не должно остаться мусора
  if s:gsub("%d+%.?%d*[gsc]", "") ~= "" then return nil end
  return floor(total + 0.5)
end

-- Короткая запись денег без иконок: "12з 34с 5м".
function Calc.FormatMoney(copper)
  copper = floor(tonumber(copper) or 0)
  local sign = ""
  if copper < 0 then sign, copper = "-", -copper end
  local g = floor(copper / 10000)
  local s = floor(copper / 100) % 100
  local c = copper % 100
  local parts = {}
  if g > 0 then parts[#parts + 1] = g .. "з" end
  if s > 0 then parts[#parts + 1] = s .. "с" end
  if c > 0 or #parts == 0 then parts[#parts + 1] = c .. "м" end
  return sign .. table.concat(parts, " ")
end

return Calc
