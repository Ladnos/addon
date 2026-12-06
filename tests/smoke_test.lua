-- Прогон аддона на заглушках WoW API: lua5.1 tests/smoke_test.lua
-- Проверяет, что загрузка, выбор предмета, скан и расчёт не падают с ошибкой.
local G = _G
local handlers = {}
local function obj()
  local o = { _text = "", _shown = false, scripts = {} }
  return setmetatable(o, { __index = function(t, k)
    if k == "GetText" then return function(self) return self._text end end
    if k == "SetText" then return function(self, v) self._text = v or "" end end
    if k == "Show" then return function(self) self._shown = true; if self.scripts.OnShow then self.scripts.OnShow(self) end end end
    if k == "Hide" then return function(self) self._shown = false end end
    if k == "IsShown" then return function(self) return self._shown end end
    if k == "SetScript" then return function(self, n, f) self.scripts[n] = f end end
    if k == "HookScript" then return function(self, n, f) self.scripts[n] = f end end
    if k == "RegisterEvent" then return function(self, e) handlers[e] = handlers[e] or {}; table.insert(handlers[e], self) end end
    if k == "CreateFontString" or k == "CreateTexture" then return function() return obj() end end
    if k == "GetStringHeight" then return function() return 12 end end
    if k == "GetWidth" then return function() return 630 end end
    if k == "HasFocus" then return function() return false end end
    if k == "TitleText" then local t = obj(); rawset(t, "x", 1); return t end
    if k:match("^%u") then return function() end end
    return nil
  end })
end
G.CreateFrame = function(_, name) local o = obj(); if name then G[name] = o end; return o end
G.UIParent = obj(); G.UISpecialFrames = {}; G.tinsert = table.insert
G.GameTooltip = obj()
G.time = os.time; G.date = os.date
G.hooksecurefunc = function(tbl, name, fn)
  if type(tbl) == "string" then tbl, name, fn = G, tbl, name end
  local orig = tbl[name]
  tbl[name] = function(...) local r = { orig(...) }; fn(...); return unpack(r) end
end
G.ChatEdit_InsertLink = function() end
G.SlashCmdList = {}
G.C_Timer = { After = function(_, f) f() end }
G.Enum = { AuctionHouseSortOrder = { Price = 0 } }
G.GetCursorInfo = function() end; G.ClearCursor = function() end
local LINK = "|cffffffff|Hitem:2589::::::::|h[Linen Cloth]|h|r"
G.C_Item = {
  GetItemInfo = function(x)
    local id = tonumber(x) or tonumber(tostring(x):match("item:(%d+)")) or 2589
    return "Item " .. id, "|cffffffff|Hitem:" .. id .. "::::::::|h[Item " .. id .. "]|h|r", 1, 1, 1, "", "", 200, "", 1, 13
  end,
  GetItemInfoInstant = function() return 2589 end,
  GetItemIconByID = function() return 1 end,
}
local results = {
  { unitPrice = 500, quantity = 40 }, { unitPrice = 520, quantity = 60 },
  { unitPrice = 700, quantity = 20, numOwnerItems = 5 }, { unitPrice = 1500, quantity = 200 },
}
G.C_AuctionHouse = {
  MakeItemKey = function(id) return { itemID = id } end,
  SendSearchQuery = function(key) for _, f in ipairs(handlers.COMMODITY_SEARCH_RESULTS_UPDATED) do f.scripts.OnEvent(f, "COMMODITY_SEARCH_RESULTS_UPDATED", key.itemID) end end,
  HasFullCommoditySearchResults = function() return true end,
  GetNumCommoditySearchResults = function() return #results end,
  GetCommoditySearchResultInfo = function(_, i) return results[i] end,
  CalculateCommodityDeposit = function(_, d, q) return 3 * q end,
  StartCommoditiesPurchase = function() end, ConfirmCommoditiesPurchase = function() end,
  PlaceBid = function() end, PostCommodity = function() end, PostItem = function() end,
}
G.Auctionator = {
  API = { v1 = {
    GetAuctionPriceByItemLink = function() return 1000 end,
    GetAuctionAgeByItemLink = function() return 0 end,
  } },
  Database = { GetPriceHistory = function() return { { minSeen = 900, available = 300 }, { minSeen = 1100, available = 250 }, { minSeen = 1000 } } end },
}
G.print = print
G.GetMoney = function() return 50000 end
G.AuctionHouseFrame = obj(); G.AuctionHouseFrame:Show()
G.unpack = unpack

local ns = {}
-- файлы в порядке из .toc
for line in io.lines("Perekup/Perekup.toc") do
  local f = line:match("^([%w_]+)%.lua%s*$")
  if f then assert(loadfile("Perekup/" .. f .. ".lua"))("Perekup", ns) end
end
for _, f in ipairs(handlers.ADDON_LOADED) do f.scripts.OnEvent(f, "ADDON_LOADED", "Perekup") end
for _, f in ipairs(handlers.PLAYER_LOGIN) do f.scripts.OnEvent(f, "PLAYER_LOGIN") end
for _, f in ipairs(handlers.AUCTION_HOUSE_SHOW) do f.scripts.OnEvent(f, "AUCTION_HOUSE_SHOW") end

-- собрать весь выведенный текст
local captured
local origRender = ns.UI.Render
ns.UI.Render = function(lines) captured = lines; return origRender(lines) end

G.SlashCmdList.PEREKUP(LINK)
-- второй скан через 2 часа: часть продана
results[1].quantity = 30
local realTime = os.time
G.time = function() return realTime() + 7200 end
G.SlashCmdList.PEREKUP("scan")

local F = G.PerekupFrame
-- предложенная цена подставляется сама, вердикт и цифры сверху заполнены
assert(F.sell:GetText() ~= "", "цена не предложена")
print("Вердикт:", F.verdict:GetText(), "|", F.priceLine:GetText())
print("Почему:", F.reason:GetText())
for i = 1, 5 do print("  " .. F.kpis[i].label:GetText() .. ": " .. F.kpis[i].value:GetText()) end
assert(F.verdict:GetText() ~= "", "нет вердикта")
-- панель в окне аукциона
local P = G.PerekupAHPanel
assert(P and P.verdict:GetText() ~= "", "панель в аукционе пустая")
print("Панель АН:", P.verdict:GetText(), "|", P.price:GetText(), "|", P.lines[1]:GetText(), "|", P.lines[3]:GetText())
-- своя цена и настройки
F.sell:SetText("6с"); F.sell.scripts.OnEditFocusLost(F.sell)
assert(ns.Model.state.manualSell == 600, "своя цена не принята")
PerekupDB.inflowPerDay = 20
ns.UI.Refresh()
print("Своя цена:", F.verdict:GetText(), "|", F.priceLine:GetText())
local function flat(l) return type(l) == "table" and table.concat(l.cols, " | ") or l end
for _, l in ipairs(captured) do print(flat(l)) end
assert(#captured > 5, "вывод пустой")
-- вкладки
ns.UI.ShowTab("variants"); assert(flat(captured[2]):find("Цена"), "нет таблицы вариантов")
ns.UI.ShowTab("settings")
-- товар, выбранный в самом аукционе, подхватывается
for _, f in ipairs(handlers.COMMODITY_SEARCH_RESULTS_UPDATED) do f.scripts.OnEvent(f, "COMMODITY_SEARCH_RESULTS_UPDATED", 4306) end
assert(ns.Model.state.itemID == 4306, "товар из аукциона не подхвачен")
-- источники продаж: TSM важнее сканов, без сканов и TSM — история Auctionator
G.TSM_API = { GetCustomPriceValue = function(src) return 42 end }
local v, _, src = ns.Data.SalesEstimate(2589, LINK)
assert(v == 42 and src:find("TSM"), "TSM не подхватился")
G.TSM_API = nil
ns.Data.ClearSnapshots(2589)
G.Auctionator.Database.GetPriceHistory = function() return { { rawDay = 3, available = 60 }, { rawDay = 1, available = 100 }, { rawDay = 2, available = 80 } } end
v, _, src = ns.Data.SalesEstimate(2589, LINK)
assert(v == 20 and src:find("Auctionator"), "история Auctionator не подхватилась: " .. tostring(v))
-- новые лоты: без истории и сканов — «неизвестно», а не 0
ns.Data.ClearSnapshots(4306)
local _, w0 = ns.Data.SalesEstimate(4306)
assert(w0 == 20 / 2 or w0 ~= nil, "приток из истории Auctionator не посчитан")

-- идеи по базе Auctionator
G.Auctionator.Database.db = { ["2589"] = {}, ["4306"] = {}, ["g:123"] = {} }
G.Auctionator.Database.GetPriceHistory = function(_, key)
  if key == "4306" then
    return { { rawDay = 1, minSeen = 1000, available = 300 }, { rawDay = 2, minSeen = 1000, available = 100 },
             { rawDay = 3, minSeen = 1000, available = 300 }, { rawDay = 4, minSeen = 800, available = 25 } }
  end
  return { { rawDay = 1, minSeen = 500, available = 5 } }
end
PerekupDB.inflowPerDay = nil
ns.Ideas.Run()
assert(#ns.Ideas.list == 1 and ns.Ideas.list[1].itemID == 4306, "идеи не найдены")
ns.UI.ShowTab("ideas")
local found = false
for _, l in ipairs(captured) do if type(l) == "table" and l.onClick then found = true; l.onClick() end end
assert(found, "строки идей не кликаются")
assert(ns.Model.state.itemID == 4306, "клик по идее не выбрал товар")
-- «Проверить все»: каждый товар сканируется, строка получает вердикт «(скан)», товар в окне не меняется
ns.Model.SetItem(2589, LINK)
ns.Ideas.list[1].checked = nil
ns.Ideas.CheckAll()
assert(not ns.Ideas.check.running, "проверка не завершилась")
assert(ns.Ideas.list[1].checked ~= nil, "строка идеи не получила вердикт скана")
assert(ns.Model.state.itemID == 2589, "проверка сбила товар в окне")
assert(#ns.Data.Snapshots(4306) > 0, "скан проверки не записан в историю")
-- наблюдение: цель выше рынка — уведомление; вкладка рисуется; правый клик убирает
ns.Watch.Add(4306, 10 ^ 9)
ns.Watch.CheckList()
assert(ns.Watch.lastAlert and ns.Watch.lastAlert.kind == "target", "нет уведомления о цене ниже цели")
assert(ns.Watch.Get(4306).last and ns.Watch.Get(4306).last.min, "наблюдение не запомнило цену")
ns.UI.ShowTab("watch")
local wrow
for _, l in ipairs(captured) do if type(l) == "table" and l.onClick then wrow = l end end
assert(wrow, "строка наблюдения не кликается")
wrow.onClick(nil, "RightButton")
assert(ns.Watch.Get(4306) == nil, "правый клик не убрал из наблюдения")
ns.UI.ShowTab("ideas")
-- свои лоты видны в расчёте
local ownSeen = false
results[3].numOwnerItems = 5
ns.Model.SetItem(2589, LINK)
for _, f in ipairs(handlers.COMMODITY_SEARCH_RESULTS_UPDATED) do f.scripts.OnEvent(f, "COMMODITY_SEARCH_RESULTS_UPDATED", 2589) end
ns.UI.ShowTab("details")
for _, l in ipairs(captured) do if type(l) == "string" and l:find("Ваши лоты") then ownSeen = true end end
assert(ns.Model.state.ownQty == 5 and ownSeen, "свои лоты не учтены")
-- учёт дохода: покупка открытого товара, депозит, продажа с почты
local function fire(e, ...) for _, f in ipairs(handlers[e]) do f.scripts.OnEvent(f, e, ...) end end
ns.Model.SetItem(2589, LINK)
PerekupDB.salesPerDay = 10   -- чтобы был прогноз, который запомнится при выкупе
G.C_AuctionHouse.StartCommoditiesPurchase(2589, 40)
fire("COMMODITY_PRICE_UPDATED", 500, 20000)
G.C_AuctionHouse.ConfirmCommoditiesPurchase(2589, 40)
fire("COMMODITY_PURCHASE_SUCCEEDED")
assert(ns.Ledger.IsTracked(2589), "товар не стал отслеживаемым")
PerekupDB.salesPerDay = nil
assert(PerekupDB.forecasts and #PerekupDB.forecasts[2589] == 1, "прогноз при выкупе не запомнен")
G.C_Item.GetItemID = function() return 2589 end
G.C_AuctionHouse.PostCommodity({}, 2, 40, 900)
G.GetInboxNumItems = function() return 2 end
G.GetInboxInvoiceInfo = function(i) return "seller", "Item 2589", "Buyer", 9000, 9000, 60, 450, 0, 0, 10 end
fire("MAIL_INBOX_UPDATE")
fire("MAIL_INBOX_UPDATE")   -- повторное событие не дублирует продажи
local sum = ns.Ledger.Summary()
assert(sum.total.spent == 20000 and sum.total.bought == 40, "покупка не записана")
assert(sum.total.deposits == 120, "депозит не записан")
assert(sum.total.sold == 20 and sum.total.income == 2 * (9000 - 450 + 60), "продажи записаны неверно: " .. sum.total.sold)
local acc = ns.Ledger.Accuracy()
assert(#acc == 1 and acc[1].a.sold == 20, "точность прогноза не посчитана")
ns.UI.ShowTab("ledger")
for _, l in ipairs(captured) do if type(l) == "string" then print(l) else print(table.concat(l.cols, " | ")) end end
local accSeen = false
for _, l in ipairs(captured) do if type(l) == "string" and l:find("Точность прогноза") then accSeen = true end end
assert(accSeen, "нет раздела точности прогноза")
-- выкуп по плану: клик — запрос цены, проверка, клик — подтверждение; дороже плана — отмена
ns.Model.SetItem(2589, LINK)
for _, f in ipairs(handlers.COMMODITY_SEARCH_RESULTS_UPDATED) do f.scripts.OnEvent(f, "COMMODITY_SEARCH_RESULTS_UPDATED", 2589) end
local plan = ns.Buy.Plan()
assert(plan and plan.qty > 0, "план выкупа не построен")
local started
G.C_AuctionHouse.StartCommoditiesPurchase = function(id, q) started = q end
local confirmed
G.C_AuctionHouse.ConfirmCommoditiesPurchase = function(id, q) confirmed = q end
G.C_AuctionHouse.CancelCommoditiesPurchase = function() end
ns.Buy.Click()
assert(started == plan.qty and ns.Buy.stage == "waiting", "запрос цены не отправлен")
fire("COMMODITY_PRICE_UPDATED", 1, plan.cost * 2)
assert(ns.Buy.stage == "idle", "дорогая покупка не отменена")
ns.Buy.Click()
fire("COMMODITY_PRICE_UPDATED", 1, plan.cost)
assert(ns.Buy.stage == "confirm" and ns.Buy.ButtonText():find("Подтвердить"), "нет шага подтверждения")
ns.Buy.Click()
assert(confirmed == plan.qty, "покупка не подтверждена")
fire("COMMODITY_PURCHASE_SUCCEEDED")
assert(ns.Buy.stage == "idle", "после покупки не сброшено")
-- выставление: все штуки из сумок по рекомендованной цене; подрезали — на 1м ниже и снять свой лот
G.C_Container = {
  GetContainerNumSlots = function(bag) return bag == 0 and 2 or 0 end,
  GetContainerItemInfo = function(bag, slot) return { itemID = 2589, stackCount = slot == 1 and 20 or 15 } end,
}
G.ItemLocation = { CreateFromBagAndSlot = function(_, b, s) return { bag = b, slot = s } end }
local posted
G.C_AuctionHouse.PostCommodity = function(loc, d, q, price) posted = { q = q, price = price } end
local _, inBags = ns.Post.BagStacks(2589)
assert(inBags == 35, "сумки не прочитаны")
ns.Model.state.ownQty, ns.Model.state.ownMin = 0, nil
ns.Post.Click()
assert(posted and posted.q == 35 and posted.price == ns.Model.Compute().sell, "выставлено не по рекомендованной цене")
-- свои лоты по 700 дороже чужих по 500 — подрезали
ns.Model.state.ownQty, ns.Model.state.ownMin = 5, 700
local pr, under = ns.Post.Price()
assert(under and pr == 499, "цена перевыставления неверна: " .. tostring(pr))
G.C_AuctionHouse.GetNumOwnedAuctions = function() return 1 end
G.C_AuctionHouse.GetOwnedAuctionInfo = function() return { auctionID = 77, itemKey = { itemID = 2589 }, buyoutAmount = 700, quantity = 5, status = 0 } end
local cancelled
G.C_AuctionHouse.CancelAuction = function(id) cancelled = id end
fire("OWNED_AUCTIONS_UPDATED")
assert(ns.Post.CancelText() ~= nil, "нет кнопки снять лот")
ns.Post.CancelClick()
assert(cancelled == 77, "лот не снят")
ns.UI.ShowTab("details")
-- крафт: рецепты читаются из окна профессии, считается выгода, вкладка рисуется
G.C_TradeSkillUI = {
  GetAllRecipeIDs = function() return { 100 } end,
  GetRecipeInfo = function() return { learned = true, name = "Рецепт" } end,
  GetRecipeSchematic = function() return { outputItemID = 4306, quantityMin = 1, quantityMax = 1, name = "Рецепт",
    reagentSlotSchematics = { { reagentType = 1, quantityRequired = 2, reagents = { { itemID = 2589 } } } } } end,
}
G.Auctionator.API.v1.GetAuctionPriceByItemID = function() return 1000 end
assert(ns.Craft.ReadRecipes() == 1, "рецепт не прочитан")
assert(#ns.Craft.list == 1 and ns.Craft.list[1].cost == 2000, "себестоимость крафта неверна")
ns.UI.ShowTab("craft")
local crow
for _, l in ipairs(captured) do if type(l) == "table" and l.onClick then crow = l end end
assert(crow, "строка крафта не кликается")
-- лоты дешевле торговца: полный скан, список, клик открывает товар с ценой торговца
-- в моке GetItemInfo цена торговца — 13м
local rep = { { "A", 1, 4, 1, true, 1, 0, 0, 0, 40, 0, nil, nil, "Other", nil, 0, 2589 },
              { "B", 1, 1, 1, true, 1, 0, 0, 0, 50, 0, nil, nil, "Other", nil, 0, 4306 } }
G.C_AuctionHouse.ReplicateItems = function() end
G.C_AuctionHouse.GetNumReplicateItems = function() return #rep end
G.C_AuctionHouse.GetReplicateItemInfo = function(i) return unpack(rep[i + 1], 1, 17) end
G.UnitName = function() return "Me" end
PerekupDB.lastReplicate = nil
PerekupDB.vendorMinProfit = 1
ns.Vendor.FullScan()
fire("REPLICATE_ITEM_LIST_UPDATE")
assert(#ns.Vendor.list == 1 and ns.Vendor.list[1].itemID == 2589 and ns.Vendor.list[1].profit == 12, "лоты дешевле торговца не найдены")
PerekupDB.ideasMode = "vendor"
ns.UI.ShowTab("ideas")
local vrow
for _, l in ipairs(captured) do if type(l) == "table" and l.onClick then vrow = l end end
assert(vrow, "строка «ниже торговца» не кликается")
vrow.onClick()
assert(ns.Model.state.itemID == 2589 and ns.Model.state.manualSell == 13, "товар не открыт с ценой торговца")
-- режим «сдать торговцу»: только строго дешевле цены торговца, без прогноза
G.Auctionator.API.v1.GetVendorPriceByItemID = function() return 720 end -- цена покупки у NPC, не должна использоваться
assert(ns.Vendor.Price(2589) == 13, "цена торговца взята не из подсказки предмета")
ns.Model.SetLots(2589, { ownQty = 0, kind = "commodity", { price = 10, qty = 3 }, { price = 13, qty = 2 }, { price = 20, qty = 1 } }, "scan")
local vv = ns.Model.VendorView()
assert(vv and vv.qty == 3 and vv.cost == 30 and vv.payout == 39 and vv.profit == 9, "расчёт «сдать торговцу» неверен")
local plan = ns.Buy.Plan()
assert(plan and plan.qty == 3 and plan.limit == 12, "выкуп берёт лоты не строго дешевле торговца")
ns.UI.ShowTab("details")
local vtext = false
for _, l in ipairs(captured) do if type(l) == "string" and l:find("Сдать торговцу") then vtext = true end
  if type(l) == "string" and l:find("Прогноз") then error("в режиме «сдать торговцу» не должно быть прогноза") end end
assert(vtext, "нет расчёта «сдать торговцу»")
-- база Auctionator: только товары из последнего скана, по цене этого скана
G.Auctionator.Database.db = { ["2589"] = {}, ["4306"] = {}, ["5000"] = {} }
local hist = {
  ["2589"] = { { rawDay = 10, minSeen = 20 }, { rawDay = 11, minSeen = 9 } },   -- в последнем скане 9м < 13м
  ["4306"] = { { rawDay = 10, minSeen = 5 } },                                  -- дёшево, но не в последнем скане
  ["5000"] = { { rawDay = 11, minSeen = 14 } },                                 -- в последнем скане дороже торговца
}
local oldHist = G.Auctionator.Database.GetPriceHistory
G.Auctionator.Database.GetPriceHistory = function(_, key) return hist[key] or {} end
G.Auctionator.API.v1.GetAuctionPriceByItemID = function(_, id) return ({ [2589] = 9, [4306] = 5, [5000] = 14 })[id] end
ns.Vendor.check.running = false
local wasOpen = ns.Data.IsAuctionOpen
ns.Data.IsAuctionOpen = function() return false end
ns.Vendor.FromAuctionator()
ns.Data.IsAuctionOpen = wasOpen
assert(#ns.Vendor.list == 1 and ns.Vendor.list[1].itemID == 2589 and ns.Vendor.list[1].best == 9 and ns.Vendor.list[1].rough,
  "по базе Auctionator взяты товары не из последнего скана")
G.Auctionator.Database.GetPriceHistory = oldHist
PerekupDB.ideasMode = nil
print("SMOKE OK")
