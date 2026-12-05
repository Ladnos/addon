-- Запуск: lua5.1 tests/calc_test.lua (из корня репозитория)
package.path = "./?.lua;" .. package.path
local chunk = assert(loadfile("Perekup/Calc.lua"))
local ns = {}
local Calc = chunk("Perekup", ns)

local failed, passed = 0, 0
local function eq(a, b, msg)
  if a == b then passed = passed + 1
  else failed = failed + 1; print("FAIL: " .. msg .. " — ожидалось " .. tostring(b) .. ", получено " .. tostring(a)) end
end
local G, S = 10000, 100

-- деньги
eq(Calc.ParseMoney("12.5"), 125000, "дробное золото")
eq(Calc.ParseMoney("12g 34s 5c"), 123405, "g s c")
eq(Calc.ParseMoney("12з 34с 5м"), 123405, "з с м")
eq(Calc.ParseMoney("3З"), 30000, "заглавная З")
eq(Calc.ParseMoney("abc"), nil, "мусор")
eq(Calc.ParseMoney("12x"), nil, "мусор с числом")
eq(Calc.ParseMoney(""), nil, "пусто")
eq(Calc.FormatMoney(123405), "12з 34с 5м", "формат")
eq(Calc.FormatMoney(0), "0м", "ноль")
eq(Calc.FormatMoney(-50000), "-5з", "минус")

-- уровни
local lv = Calc.Levels({ {price=10*G, qty=5}, {price=8*G, qty=3}, {price=10*G, qty=2}, {price=20*G, qty=10}, {price=0, qty=1} })
eq(#lv, 3, "число уровней")
eq(lv[1].price, 8*G, "сортировка"); eq(lv[2].qty, 7, "склейка одинаковых цен")

-- сценарий: выкупаем до 10з, продаём на 1м ниже 20з
local s = Calc.Scenario({ levels = lv, buyUpTo = 10*G, cut = 0.05, depositPerUnit = 50*S })
eq(s.qty, 10, "штук куплено")
eq(s.cost, 3*8*G + 7*10*G, "затраты")
eq(s.sell, 20*G - 1, "подрезка следующего лота")
eq(s.sellSource, "undercut", "источник цены")
eq(s.deposit, 10*50*S, "депозит")
eq(s.investment, s.cost + s.deposit, "вложения")
local gross = (20*G - 1) * 10
eq(s.net, gross - math.floor(gross * 0.05), "чистая выручка")
eq(s.profit, s.net - s.cost, "прибыль")
eq(s.remainingQty, 10, "остаток рынка")
-- безубыточность: продажа по ней окупает, на медь ниже — нет
eq(Calc.NetRevenue(s.breakEven, 10, 0.05) >= s.cost, true, "безубыточность окупает")
eq(Calc.NetRevenue(s.breakEven - 1, 10, 0.05) < s.cost, true, "безубыточность минимальна")

-- выкуп всего рынка: цены продажи нет
local all = Calc.Scenario({ levels = lv, buyUpTo = 20*G })
eq(all.sellSource, "none", "рынок выкуплен целиком")
eq(Calc.Best({ all }), nil, "без цены продажи не рекомендуем")

-- перебор и выбор лучшего
local sc = Calc.AllScenarios(lv, { cut = 0.05 })
eq(#sc, 3, "сценариев по числу уровней")
local best = Calc.Best(sc)
eq(best.maxBuy, 10*G, "лучший порог — до 10з")
local poor = Calc.AllScenarios(lv, { cut = 0.05, budget = 30*G })
eq(Calc.Best(poor).maxBuy, 8*G, "бюджет ограничивает выбор")
eq(Calc.Best(sc, 5.0), nil, "мин. ROI отсекает всё")

-- медиана
eq(Calc.Median({ 3, 1, 2 }), 2, "медиана нечётная")
eq(Calc.Median({ 1, 2, 3, 4 }), 3, "медиана чётная (2.5 округляется)")
eq(Calc.Median({}), nil, "медиана пустая")

-- ликвидность: 10 шт, продаётся 4/день по 10з (P0), продаём по 20з с эластичностью 1 -> 2/день
local l = Calc.Liquidity(s, { salesPerDay = 4, refPrice = 10*G, elasticity = 1, inflowPerDay = 0, cut = 0.05, horizonDays = 7 })
eq(math.floor(l.salesPerDay * 1000 + 0.5), math.floor(4 * (10*G) / (20*G - 1) * 1000 + 0.5), "эластичность")
eq(math.floor(l.days + 0.5), 5, "время распродажи ~5 дней")
eq(l.defendCost, 0, "без конкурентов откупа нет")
-- с притоком 1 шт/день: чистый спрос ~1/день, 10 дней, откупаем ~10 шт по 10з
local l2 = Calc.Liquidity(s, { salesPerDay = 4, refPrice = 10*G, elasticity = 1, inflowPerDay = 1, cut = 0.05, horizonDays = 7 })
eq(l2.days > 9.9 and l2.days < 10.1, true, "приток удлиняет распродажу")
eq(l2.defendUnits, 10, "откуп конкурентов")
eq(l2.stressProfit < l2.profit, true, "стресс хуже базового")
-- приток больше спроса: удержать нельзя
local l3 = Calc.Liquidity(s, { salesPerDay = 4, refPrice = 10*G, elasticity = 1, inflowPerDay = 3, horizonDays = 7 })
eq(l3.fails, true, "корнер проваливается")
-- без данных о продажах ликвидность не считается
eq(Calc.Liquidity(s, {}), nil, "нет данных — нет расчёта")

-- лучший с ликвидностью: порог 10з держится 10 дней > 7 горизонта -> отсекается
for _, x in ipairs(sc) do
  x.liq = Calc.Liquidity(x, { salesPerDay = 4, refPrice = 10*G, elasticity = 1, inflowPerDay = 1, cut = 0.05, horizonDays = 7 })
end
local bl = Calc.BestLiquid(sc)
eq(bl and bl.maxBuy, 8*G, "ликвидность меняет рекомендацию")

-- поток по сканам
local snaps = {
  { t = 0,     levels = { [10] = 10, [12] = 5 } },
  { t = 43200, levels = { [10] = 8,  [12] = 5, [11] = 1 } },   -- продано 2, добавлено 1 за 12ч
  { t = 86400, levels = { [10] = 6,  [12] = 5, [11] = 1 } },   -- продано 2 за 12ч
}
local fl = Calc.EstimateFlow(snaps)
eq(fl.sales, 4, "продаж в день по сканам")
eq(fl.added, 1, "новых лотов в день по сканам")
eq(fl.hours, 24, "часов наблюдения")
eq(fl.above, 1, "лот по 11 при самой дешёвой 10 — дороже")
-- собственный выкуп пропускается
local v2 = Calc.EstimateFlow({ { t = 0, levels = { [10] = 10 } }, { t = 600, levels = { [10] = 1 } } })
eq(v2, nil, "свой выкуп не считается продажами")

-- продажи по дневным остаткам
local sv, sd = Calc.SalesFromAvailability({ 100, 80, 90, 60 })
eq(sv, 50 / 3, "продажи по остаткам")
eq(sd, 3, "дней в истории")
eq(Calc.SalesFromAvailability({ 100 }), nil, "одного дня мало")

-- бюджет
eq(Calc.Budget(5000, nil), 5000, "без лимита — всё золото")
eq(Calc.Budget(5000, 2000), 2000, "лимит меньше золота")
eq(Calc.Budget(1000, 2000), 1000, "золота меньше лимита")
eq(Calc.Budget(nil, 2000), 2000, "только лимит")

-- основной режим: своя цена P = 12з; уровни 8з(3), 10з(7), 20з(10) + добавим 12з(4)
local lvP = Calc.Levels({ {price=8*G, qty=3}, {price=10*G, qty=7}, {price=12*G, qty=4}, {price=20*G, qty=10} })
local fp = Calc.ForPrice(lvP, 12*G, { cut = 0.05, budget = 1000*G })
eq(fp.qty, 10, "выкупаем всё дешевле P")
eq(fp.cost, 3*8*G + 7*10*G, "затраты до P")
eq(fp.sell, 12*G, "продаём по P")
eq(fp.equalQty, 4, "лоты ровно по P не выкупаем")
eq(fp.aboveQty, 10, "лоты дороже P")
eq(fp.affordable, true, "в бюджете")
eq(Calc.ForPrice(lvP, 12*G, { budget = 10*G }).affordable, false, "вне бюджета")
-- откуп новых лотов по умолчанию за P - 1
local lfp = Calc.Liquidity(fp, { salesPerDay = 4, refPrice = 10*G, elasticity = 0, inflowPerDay = 1, horizonDays = 30 })
eq(math.abs(lfp.defendCost - lfp.defendUnits * (12*G - 1)) < 12*G, true, "откуп по P - 1")

-- вердикты
eq(Calc.MaxHoldPrice(4, 1, 10*G, 1), 40*G, "макс. цена удержания при e=1")
eq(Calc.MaxHoldPrice(4, 0, 10*G, 1), nil, "без конкурентов ограничения нет")
eq(Calc.MaxHoldPrice(1, 2, 10*G, 1), 0, "продаж меньше притока — не удержать никак")
local vp = { salesPerDay = 4, inflowPerDay = 1, refPrice = 10*G, elasticity = 1, cut = 0.05 }
local function liqFor(P, extra)
  local sc = Calc.ForPrice(lvP, P, { cut = 0.05, budget = extra and extra.budget })
  local lp = Calc.Liquidity(sc, { salesPerDay = 4, refPrice = 10*G, elasticity = 1, inflowPerDay = 1, horizonDays = (extra and extra.h) or 30 })
  local o = { budget = extra and extra.budget, cut = 0.05, salesPerDay = 4, inflowPerDay = 1, refPrice = 10*G, elasticity = 1 }
  return Calc.Verdict(sc, lp, o), sc, lp
end
local v1 = liqFor(12*G)
eq(v1.code, "go", "нормальная цена — стоит")
eq(v1.dailyDefend, 12*G - 1, "удержание в день = приток x (P-1)")
local v2 = liqFor(50*G)
eq(v2.code, "no", "цена выше макс. удержания — не стоит")
local v3 = liqFor(12*G, { budget = 10*G })
eq(v3.code, "no", "не хватает бюджета")
local v4 = liqFor(12*G, { h = 1 })
eq(v4.code, "risky", "долгая распродажа — рискованно")
local sNo = Calc.ForPrice(lvP, 12*G, {})
eq(Calc.Verdict(sNo, nil, {}).code, "unknown", "без данных о продажах")

-- подбор цены
local liqP = { salesPerDay = 4, refPrice = 12*G, elasticity = 1, inflowPerDay = 1, horizonDays = 7, cut = 0.05 }
local verP = { cut = 0.05, budget = 300*G, salesPerDay = 4, inflowPerDay = 1, refPrice = 12*G, elasticity = 1 }
local sug = Calc.SuggestPrice(lvP, { cut = 0.05, budget = 300*G, liq = liqP, verdict = verP })
eq(sug ~= nil, true, "цена предложена")
eq(sug.verdict.code, "go", "предложенная цена удерживается")
eq(sug.price > 12*G, true, "дороже последнего выкупаемого уровня")
-- ни одна другая цена-кандидат с вердиктом «стоит» не прибыльнее
for P = 12*G + 100, 48*G, 100 do
  local sc = Calc.ForPrice(lvP, P, { cut = 0.05, budget = 300*G })
  local l = Calc.Liquidity(sc, liqP)
  local v = Calc.Verdict(sc, l, verP)
  if v.code == "go" and l.profit > sug.profit + 2*G then
    eq(P, sug.price, "есть заметно более прибыльная цена"); break
  end
end
eq(type(sug.reason), "string", "есть объяснение")
-- без данных о продажах — всё равно предлагаем
local sug2 = Calc.SuggestPrice(lvP, { cut = 0.05 })
eq(sug2 and sug2.verdict.code, "unknown", "без данных — нельзя оценить, но цена есть")
eq(Calc.SuggestPrice({}, {}), nil, "пустой рынок")

-- новые лоты по истории
local _, _, rise = Calc.SalesFromAvailability({ 100, 80, 90, 60 })
eq(rise, 10 / 3, "новые лоты по росту остатков")
-- неизвестный приток делает вердикт рискованным
local scU = Calc.ForPrice(lvP, 12*G, { cut = 0.05 })
local lU = Calc.Liquidity(scU, { salesPerDay = 4, refPrice = 10*G, elasticity = 1, horizonDays = 30 })
eq(Calc.Verdict(scU, lU, { inflowUnknown = true }).code, "risky", "приток неизвестен — риск")

-- идеи по истории Auctionator
local hist = {}
local av = { 300, 100, 300, 100, 300, 100, 25 }
for i = 1, 7 do hist[i] = { price = (i == 7) and 8*G or 10*G, available = av[i] } end
local idea = Calc.Idea(hist, { cut = 0.05, budget = 1000*G, horizonDays = 14 })
eq(idea ~= nil, true, "идея посчитана")
eq(idea.median, 10*G, "медиана цены")
eq(idea.qty, 25, "объём сейчас")
eq(idea.current, 8*G, "текущая цена")
eq(idea.price > 9*G, true, "цена продажи выше закупки")
eq(Calc.Idea({ { price = G, available = 1 } }, {}), nil, "мало истории")
local ranked = Calc.RankIdeas({ { verdict = "risky", profit = 100 }, { verdict = "go", profit = 5 }, { verdict = "go", profit = 50 } })
eq(ranked[1].profit, 50, "сначала «стоит» с большей прибылью")
eq(ranked[3].verdict, "risky", "рискованные в конце")

-- свои лоты
local so = Calc.ForPrice(lvP, 12*G, { cut = 0.05, ownQty = 5, ownCost = 9*G })
eq(so.qty, 10, "свои не выкупаем")
eq(so.sellQty, 15, "продаём выкупленные + свои")
eq(so.ownValue, 45*G, "стоимость своих")
eq(so.profit, Calc.NetRevenue(12*G, 15, 0.05) - so.cost - 45*G, "прибыль с учётом своих")
local lo = Calc.Liquidity(so, { salesPerDay = 4, refPrice = 10*G, elasticity = 0, horizonDays = 30 })
eq(math.floor(lo.days * 100 + 0.5), 475, "свои и чужие по той же цене удлиняют распродажу ((15+4)/4)")
local onlyOwn = Calc.ForPrice(Calc.Levels({ {price=20*G, qty=3} }), 12*G, { ownQty = 5, ownCost = 9*G })
eq(Calc.Verdict(onlyOwn, nil, {}).reasons[1] ~= "дешевле этой цены лотов нет — выкупать нечего", true, "только свои — есть что продавать")
local so2 = Calc.SuggestPrice(Calc.Levels({ {price=20*G, qty=3} }), { cut = 0.05, ownQty = 5, ownCost = 9*G,
  liq = { salesPerDay = 4, refPrice = 10*G, elasticity = 1, horizonDays = 30 }, verdict = { salesPerDay = 4, refPrice = 10*G, elasticity = 1 } })
eq(so2 ~= nil, true, "цена предлагается и без выкупа, если есть свои лоты")
-- поток: свои проданные — продажи, свои выставленные — не конкуренты
local flo = Calc.EstimateFlow({
  { t = 0, levels = { [10] = 10 }, own = 5 },
  { t = 86400, levels = { [10] = 10 }, own = 2 },
  { t = 172800, levels = { [10] = 10 }, own = 8 },
})
eq(flo.sales, 1.5, "свои продажи учитываются")
eq(flo.added, 0, "свои новые лоты не считаются конкурентами")

-- учёт дохода
local led = Calc.LedgerSummary({
  { t = 100, kind = "buy", itemID = 1, name = "A", qty = 10, amount = 100*G },
  { t = 110, kind = "deposit", itemID = 1, qty = 10, amount = 2*G },
  { t = 200, kind = "sale", itemID = 1, qty = 6, amount = 90*G },
  { t = 300, kind = "buy", itemID = 2, name = "B", qty = 1, amount = 5*G },
})
eq(led.items[1].profit, 90*G - 100*G - 2*G, "прибыль по товару")
eq(led.items[1].stock, 4, "остаток в запасе")
eq(led.items[1].avgBuy, 10*G, "средняя закупка")
eq(led.total.profit, 90*G - 105*G - 2*G, "итог")
eq(led.items[1].realized, 90*G - 6*10*G - 2*G, "прибыль по проданному")
eq(led.items[1].stockValue, 4*10*G, "деньги в запасе")
eq(led.order[1].itemID, 1, "сортировка по прибыли по проданному")
eq(Calc.LedgerSummary({ { t = 1, kind = "sale", itemID = 1, qty = 1, amount = G } }, 10).total.income, 0, "фильтр по периоду")

-- лоты конкурентов ровно по нашей цене
local lvE = Calc.Levels({ {price=10*G, qty=6}, {price=12*G, qty=4}, {price=20*G, qty=10} })
local sE = Calc.ForPrice(lvE, 12*G, { cut = 0.05 })
eq(sE.qty, 6, "по нашей цене не выкупаем по умолчанию")
eq(sE.equalQty, 4, "по нашей цене — конкуренты")
local lE = Calc.Liquidity(sE, { salesPerDay = 2, refPrice = 12*G, elasticity = 0, horizonDays = 30 })
eq(lE.days, 5, "их продажи удлиняют нашу распродажу: (6+4)/2")
eq(lE.revenue, Calc.NetRevenue(12*G, 6, 0.05), "их выручка не наша")
local sB = Calc.ForPrice(lvE, 12*G, { cut = 0.05, buyEqual = true })
eq(sB.qty, 10, "с настройкой — выкупаем и по нашей цене")
eq(sB.equalQty, 0, "после выкупа конкурентов по нашей цене нет")

-- штучные товары не попадают в идеи
local rare = {}
for i = 1, 7 do rare[i] = { price = 100*G, available = (i % 2 == 0) and 1 or 2 } end
eq(Calc.Idea(rare, {}), nil, "штучный дорогой товар отсеян")

-- новые лоты по цене: перевыставления у рынка не мешают держать цену выше
local snapsP = {
  { t = 0,     levels = { [100] = 50, [105] = 20 } },
  { t = 43200, levels = { [100] = 30, [104] = 20, [105] = 20 } },  -- продано 20 по 100, кто-то выставил 20 по 104
  { t = 86400, levels = { [100] = 10, [104] = 20, [105] = 20, [300] = 5 } },
}
local flP = Calc.EstimateFlow(snapsP)
eq(flP.sales, 40, "продажи по сканам")
eq(flP.added, 25, "все новые лоты")
eq(flP.above, 25, "все выставлены дороже самой дешёвой")
eq(flP.undercut, 0, "никто не подрезал")
-- удержание: выставленные дороже самой дешёвой не мешают
local lvX = Calc.Levels({ { price = 100, qty = 10 }, { price = 104, qty = 20 }, { price = 105, qty = 20 } })
local sX = Calc.ForPrice(lvX, 104, { cut = 0.05 })
local lX = Calc.Liquidity(sX, { salesPerDay = 40, refPrice = 100, elasticity = 1, inflowPerDay = flP.undercut })
eq(lX.fails, nil, "новые лоты дороже нашей цены не мешают")
eq(lX.inflowPerDay, 0, "откупать нечего")
-- если удержать нельзя, всё равно есть цифры
local sF = Calc.SuggestPrice(lvX, { cut = 0.05, liq = { salesPerDay = 1, refPrice = 100, elasticity = 1, inflowPerDay = 5 },
  verdict = { salesPerDay = 1, refPrice = 100, elasticity = 1, inflowPerDay = 5 } })
eq(sF and sF.noGood, true, "наименее убыточная цена вместо пустоты")
eq(type(sF.profit), "number", "у неё есть прибыль/убыток")


-- конкуренты встают ровно по нашей цене
local snapsM = {
  { t = 0, levels = { [105] = 20 }, own = 10, ownMin = 104 },
  { t = 86400, levels = { [104] = 6, [105] = 20 }, own = 4, ownMin = 104 },
}
eq(Calc.EstimateFlow(snapsM).match, 6, "6 чужих лотов в день по нашей цене")
local snapsN = {
  { t = 0, levels = { [100] = 5, [110] = 3 } },
  { t = 43200, levels = { [100] = 7, [110] = 3 } },
}
eq(Calc.EstimateFlow(snapsN).match, 4, "без своих лотов — по самой низкой цене")
local sM = Calc.ForPrice(Calc.Levels({ { price = 90, qty = 20 } }), 100, { cut = 0.05 })
local l0 = Calc.Liquidity(sM, { salesPerDay = 10, refPrice = 100, elasticity = 0, inflowPerDay = 0 })
local lM = Calc.Liquidity(sM, { salesPerDay = 10, refPrice = 100, elasticity = 0, inflowPerDay = 0, matchPerDay = 5 })
eq(l0.days, 2, "без конкурентов 20 шт за 2 дня")
eq(lM.days, 4, "с 5 шт/день по нашей цене — 4 дня")
eq(lM.ownSalesPerDay, 5, "нам достаётся половина покупателей")
eq(lM.matchSold, 20, "конкуренты продали 20")
eq(lM.revenue, l0.revenue, "свои 20 шт всё равно проданы")
local vM = Calc.Verdict(sM, lM, { salesPerDay = 10, inflowPerDay = 0, refPrice = 100, elasticity = 0, matchPerDay = 5 })
eq(vM.code, "risky", "много конкурентов по нашей цене — рискованно")
local lMf = Calc.Liquidity(sM, { salesPerDay = 10, refPrice = 100, elasticity = 0, inflowPerDay = 4, matchPerDay = 6 })
eq(lMf.fails, true, "откуп + встающие рядом >= продаж — не удержать")
eq(lMf.matchFails, true, "причина — встающие по нашей цене")
local vMf = Calc.Verdict(sM, lMf, { salesPerDay = 10, inflowPerDay = 4, refPrice = 100, elasticity = 0, matchPerDay = 6 })
eq(vMf.code, "no", "вердикт нет")
local lMb = Calc.Liquidity(sM, { salesPerDay = 10, refPrice = 100, elasticity = 0, inflowPerDay = 0, matchPerDay = 5, buyEqual = true })
eq(lMb.inflowPerDay, 5, "с выкупом по своей цене они идут в откуп")
eq(lMb.matchPerDay, 0, "и не делят покупателей")
eq(Calc.MaxHoldPrice(10, 5, 100, 1), 200, "предел удержания")

-- фильтры идей
local base = { cut = 0.05, budget = 1000*G, horizonDays = 14 }
local function with(extra) local t = {} for k, v in pairs(base) do t[k] = v end for k, v in pairs(extra) do t[k] = v end return t end
local ideaA = Calc.Idea(hist, base)
eq(ideaA ~= nil, true, "идея без фильтров есть")
eq(type(ideaA.roi), "number", "у идеи есть ROI")
eq(Calc.Idea(hist, with({ minProfit = ideaA.profit + 1 })), nil, "фильтр по прибыли")
eq(Calc.Idea(hist, with({ maxCost = ideaA.cost - 1 })) , nil, "фильтр по вложению")
eq(Calc.Idea(hist, with({ minSales = ideaA.salesPerDay + 1 })), nil, "фильтр по продажам")
eq(Calc.Idea(hist, with({ minQty = ideaA.qty + 1 })), nil, "фильтр по количеству")
eq(Calc.Idea(hist, with({ minProfit = ideaA.profit - 1, maxCost = ideaA.cost + 1 })) ~= nil, true, "мягкие фильтры пропускают")
if ideaA.sellDays then eq(Calc.Idea(hist, with({ maxDays = ideaA.sellDays / 2 })), nil, "фильтр по сроку") end
if ideaA.rawVerdict ~= "go" then eq(Calc.Idea(hist, with({ onlyGo = true })), nil, "только стоит") end
eq(ideaA.rough, true, "без сканов идея грубая")
eq(ideaA.verdict ~= "go", true, "без сканов не ставим «стоит»")
eq(ideaA.price <= 10*G, true, "цена не выше той, что была за историю")
-- со сканами: тот же движок, конкуренты по цене видны
local ideaS = Calc.Idea(hist, with({ flow = { sales = 10, undercut = 0, match = 0 } }))
eq(ideaS and ideaS.rough, false, "со сканами идея точная")
eq(ideaS and ideaS.verdict, "go", "со сканами может быть «стоит»")
eq(Calc.Idea(hist, with({ holdMode = true, flow = { sales = 10, undercut = 0, match = 12 } })), nil,
  "все встают по цене — идеи нет")
-- новые лоты делятся относительно самой дешёвой цены
local flN = Calc.EstimateFlow({
  { t = 0, levels = { [100] = 5, [110] = 3 } },
  { t = 86400, levels = { [99] = 2, [100] = 9, [105] = 2, [110] = 3 } },
})
eq(flN.match, 4, "встали по самой низкой цене")
eq(flN.undercut, 2, "подрезали на 1м")
eq(flN.above, 2, "лот по 105 — дороже самой дешёвой")
eq(flN.depth, 0.01, "подрезали на 1%")
-- после выкупа: вы стоите первым, продавцы встают на вашу цену или чуть ниже
local flB = Calc.EstimateFlow({
  { t = 0, levels = { [130] = 10 }, own = 50, ownMin = 120 },
  { t = 86400, levels = { [119] = 3, [120] = 5, [130] = 10 }, own = 40, ownMin = 120 },
})
eq(flB.undercut, 3, "подрезали вашу цену")
eq(flB.match, 5, "встали на вашу цену")
eq(flB.sales, 10, "ваши продажи")
-- подрезающих откупаем по их цене, а не по P-1
local sD = Calc.ForPrice(Calc.Levels({ { price = 90, qty = 20 } }), 1000, { cut = 0.05 })
local lD = Calc.Liquidity(sD, { salesPerDay = 10, refPrice = 1000, elasticity = 0, inflowPerDay = 2, undercutDepth = 0.05 })
eq(lD.inflowPrice, 950, "подрезают на 5% — откупаем по 950")
eq(lD.defendCost, math.floor(2 * lD.days * 950 + 0.5), "стоимость удержания")
local vD = Calc.Verdict(sD, lD, { salesPerDay = 10, inflowPerDay = 2, matchPerDay = 3, refPrice = 1000, elasticity = 1 })
eq(vD.maxHoldPrice, 2000, "предел удержания: продаж по цене не меньше подрезающих и вставших рядом")


-- прогноз: выкупили, выставили по высшей цене, цену подрезают
local function near(a, b, tol, msg) eq(a and math.abs(a - b) <= tol, true, msg .. " (" .. tostring(a) .. " ~ " .. tostring(b) .. ")") end
local lvF = Calc.Levels({ { price = 100, qty = 50 }, { price = 150, qty = 100 } })
local sF0 = Calc.ForPrice(lvF, 149, { cut = 0.05 })
local f0 = Calc.Forecast(sF0, { salesPerDay = 10, refPrice = 149, elasticity = 1, decayPerDay = 0, newPerDay = 0, horizonDays = 7 })
near(f0.days, 5, 0.06, "без подрезки 50 шт по 10/день — 5 дней")
eq(f0.avgPrice, 149, "без подрезки продаём по своей цене")
near(f0.profit, Calc.NetRevenue(149, 50, 0.05) - 5000, 2, "прибыль без подрезки")
local fD = Calc.Forecast(sF0, { salesPerDay = 10, refPrice = 100, elasticity = 1, decayPerDay = 0.2, newPerDay = 5, horizonDays = 7 })
eq(fD.avgPrice < 149 and fD.avgPrice >= 100, true, "с подрезкой средняя цена между обычной и своей")
eq(fD.endPrice < 149, true, "цена опустилась")
eq(fD.path[2].day, 1, "есть путь цены по дням")
local fFast = Calc.Forecast(sF0, { salesPerDay = 10, refPrice = 100, elasticity = 1, decayPerDay = 3, newPerDay = 20, horizonDays = 7 })
eq(Calc.ForecastVerdict(sF0, fFast, {}).code, "no", "цена падает мгновенно — выкуп по 100 не окупается")
local fSlow = Calc.Forecast(sF0, { salesPerDay = 20, refPrice = 100, elasticity = 1, decayPerDay = 0.02, newPerDay = 2, horizonDays = 7 })
eq(Calc.ForecastVerdict(sF0, fSlow, {}).code, "go", "медленная подрезка — стоит")
eq(Calc.ForecastVerdict(sF0, fSlow, { budget = 1000 }).code, "no", "не хватает денег")
eq(Calc.ForecastVerdict(sF0, fSlow, { decayUnknown = true }).code, "risky", "скорость падения неизвестна — риск")
local fNever = Calc.Forecast(sF0, { salesPerDay = 0.1, refPrice = 100, elasticity = 1, decayPerDay = 0, newPerDay = 0, horizonDays = 7 })
eq(fNever.fails, true, "за 60 дней не продать")
eq(fNever.left > 0, true, "остаток посчитан")
near(Calc.DecayFromHistory({ 100, 90, 95, 90 }), (math.log(100 / 90) + math.log(95 / 90)) / 3, 1e-9, "сползание по истории")
eq(Calc.DecayFromHistory({ 100 }), nil, "мало истории")
near(flN.decay, math.log(100 / 99), 1e-9, "сползание по сканам")
local sgF = Calc.SuggestPrice(lvF, { forecast = true, cut = 0.05,
  liq = { salesPerDay = 20, refPrice = 100, elasticity = 1, decayPerDay = 0.02, newPerDay = 2 }, verdict = {} })
eq(sgF and sgF.price, 149, "по прогнозу выгодно выставить на 1м ниже следующего лота")
eq(sgF and sgF.liq.forecast, true, "подбор по прогнозу")


-- снятые и истёкшие лоты дороже самой дешёвой уцелевшей — не продажи
local flC = Calc.EstimateFlow({
  { t = 0, levels = { [100] = 10, [120] = 50, [150] = 30 } },
  { t = 86400, levels = { [100] = 4, [150] = 30 } },
})
eq(flC.sales, 6, "продано только снизу")
eq(flC.cancelled, 50, "лоты по 120 сняты, а не проданы")
local flS = Calc.EstimateFlow({
  { t = 0, levels = { [100] = 10, [120] = 50 } },
  { t = 86400, levels = { [120] = 40 } },
})
eq(flS.sales, 20, "нижний уровень раскуплен и ещё 10 со следующего")
local sgR = Calc.SuggestPrice(lvF, { forecast = true, cut = 0.05,
  liq = { salesPerDay = 20, refPrice = 100, elasticity = 1, decayPerDay = 0.02, newPerDay = 2 }, verdict = { minRoi = 5 } })
eq(sgR.noGood and sgR.profit > 0, true, "прибыль есть, но ROI ниже минимума")
eq(sgR.reason:find("не проходит") ~= nil, true, "причина — условия, а не убыток")


-- крафт
local prices = { [1] = 1000, [2] = 50, [3] = 20 }
local cr = Calc.CraftProfit({ output = 1, qty = 1, reagents = { { itemID = 2, qty = 4 }, { itemID = 3, qty = 5 } } },
  function(id) return prices[id] end, { cut = 0.05 })
eq(cr.cost, 300, "себестоимость")
eq(cr.sale, 950, "продажа минус комиссия")
eq(cr.profit, 650, "прибыль крафта")
local cr2 = Calc.CraftProfit({ output = 1, reagents = { { itemID = 9, qty = 1 } } }, function(id) return prices[id] end, {})
eq(#cr2.missing, 1, "нет цены реагента — отмечено")
eq(Calc.CraftProfit({ output = 9, reagents = {} }, function(id) return prices[id] end, {}), nil, "нет цены результата")


-- точность прогноза и поправка
local fA = { t = 0, qty = 100, predUnitNet = 100, predPerDay = 50 }
local aA = Calc.ForecastAccuracy(fA, {
  { t = 3600, kind = "sale", qty = 20, amount = 1800 },
  { t = 43200, kind = "sale", qty = 30, amount = 2700 },
  { t = -5, kind = "sale", qty = 99, amount = 1 },   -- до выкупа — не считается
}, 86400)
eq(aA.sold, 50, "продано после выкупа")
eq(aA.unitNet, 90, "чистыми за штуку")
eq(aA.days, 1, "идёт продажа — до сейчас")
eq(aA.speedRatio, 1, "скорость как в прогнозе")
eq(aA.priceRatio, 0.9, "цена 90% от прогноза")
eq(aA.enough, true, "данных достаточно")
eq(Calc.ForecastAccuracy(fA, {}, 100), nil, "продаж нет")
eq(Calc.Calibration({ 0.5, 0.6, 0.4 }, 3), 0.5, "поправка — медиана")
eq(Calc.Calibration({ 0.1, 0.1, 0.1 }, 3), 0.25, "поправка не меньше 0.25")
eq(Calc.Calibration({ 0.5 }, 3), nil, "мало сделок — без поправки")


-- лоты дешевле торговца
local vd = Calc.VendorDeals({
  { itemID = 1, unit = 40, qty = 10 }, { itemID = 1, unit = 60, qty = 5 }, { itemID = 1, unit = 100, qty = 3 },
  { itemID = 2, unit = 5, qty = 1 }, { itemID = 3, unit = 1, qty = 100 },
}, function(id) return ({ [1] = 50, [2] = 10, [3] = nil })[id] end, { minProfit = 6 })
eq(#vd, 1, "товар без цены торговца и с маленькой выгодой отброшены")
eq(vd[1].qty, 10, "только лоты дешевле торговца")
eq(vd[1].profit, 100, "выгода (50-40)*10")
eq(vd[1].cost, 400, "вложение")
eq(vd[1].best, 40, "самая низкая цена")

print(string.format("%d passed, %d failed", passed, failed))
os.exit(failed == 0 and 0 or 1)
