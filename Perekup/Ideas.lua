-- Perekup: список перспективных товаров по полной базе Auctionator.
-- Считается по частям, чтобы игра не подвисала, и автоматически после полного скана Auctionator.
local ADDON, ns = ...
local Calc, Data, Model = ns.Calc, ns.Data, ns.Model
local Ideas = { list = {}, running = false, checked = 0, total = 0, time = nil }
ns.Ideas = Ideas

local BATCH = 300
local KEEP = 40

local function finish(found)
  Calc.RankIdeas(found)
  local list = {}
  -- проверки сканом из прошлого списка сохраняем
  local old = {}
  for _, it in ipairs(Ideas.list) do if it.checked then old[it.itemID] = it.checked end end
  for i = 1, math.min(KEEP, #found) do list[i] = found[i]; list[i].checked = old[found[i].itemID] end
  Ideas.list, Ideas.running, Ideas.time = list, false, time()
  local good = 0
  for _, it in ipairs(list) do if it.verdict == "go" or it.verdict == "check" then good = good + 1 end end
  print(string.format("|cff33ff99Перекуп:|r проверено %d товаров, перспективных: %d. Список: /pk ideas", Ideas.checked, good))
  if ns.UI then ns.UI.Refresh() end
end

function Ideas.Run()
  if Ideas.running then return end
  if not Data.HasAuctionator() then
    print("|cff33ff99Перекуп:|r для списка идей нужен Auctionator с полным сканом аукциона.")
    return
  end
  local ids = Data.AuctionatorItemIDs()
  Ideas.running, Ideas.checked, Ideas.total = true, 0, #ids
  local opts = Model.IdeaOptions()
  local found, i = {}, 0
  local function step()
    local stop = math.min(i + BATCH, #ids)
    for k = i + 1, stop do
      local id = ids[k]
      -- если товар уже сканировали несколько раз, считаем по сканам — как в подробном расчёте
      local snaps = Data.Snapshots(id)
      opts.flow = nil
      if #snaps >= 2 then
        opts.flow = Calc.EstimateFlow(snaps)
      end
      local ok, idea = pcall(Calc.Idea, Data.AuctionatorDays(id), opts)
      if ok and idea and idea.profit > 0 and idea.verdict ~= "no" then
        idea.itemID = id
        found[#found + 1] = idea
      end
    end
    i = stop
    Ideas.checked = i
    if ns.UI then ns.UI.Refresh() end
    if i < #ids then C_Timer.After(0.05, step) else finish(found) end
  end
  step()
end

-- После скана товара в подробном расчёте: запомнить настоящий вердикт в строке «Идей».
function Ideas.Checked(r)
  if not (r and r.itemID and r.v and (r.lotsSource == "scan" or r.lotsSource == "auction")) then return end
  for _, it in ipairs(Ideas.list) do
    if it.itemID == r.itemID then
      -- все цифры строки — из подробного расчёта, чтобы «Идеи» и «Подробно» совпадали
      it.checked = { verdict = r.v.code, profit = r.profit, price = r.sell, time = r.scanTime,
        current = r.levels and r.levels[1] and r.levels[1].price, median = r.refPrice, salesPerDay = r.V0,
        qty = r.s and r.s.qty, cost = r.s and r.s.cost, roi = r.roi, days = r.days, reason = r.v.reasons and r.v.reasons[1] }
      return
    end
  end
end

-- ---------- «Проверить все»: скан каждого товара из списка при открытом аукционе ----------
-- Поиск на аукционе не требует клика, только покупка. Запросы идут по одному, с паузой и ожиданием
-- готовности сервера (лимит запросов). Каждый скан пишется в историю сканов товара, поэтому при повторных
-- проверках появляется точная скорость продаж и подрезки.
Ideas.check = { running = false, done = 0, total = 0, queue = nil, nextRun = nil }
local check = Ideas.check
local REPEAT = 15 * 60
local PAUSE = 1.5

-- Отсортировать с учётом проверок: проверенные сканом — по их вердикту и прибыли.
function Ideas.Resort()
  local eff = {}
  for _, it in ipairs(Ideas.list) do
    local c = it.checked
    eff[#eff + 1] = { verdict = c and c.verdict or it.verdict, profit = (c and c.profit) or it.profit or 0, it = it }
  end
  Calc.RankIdeas(eff)
  for i, e in ipairs(eff) do Ideas.list[i] = e.it end
end

local function say(t) print("|cff33ff99Перекуп:|r " .. t) end

local function stopCheck(msg)
  check.running, check.queue = false, nil
  if msg then say(msg) end
  if ns.UI then ns.UI.Refresh() end
end

local step
local function scheduleRepeat()
  if PerekupDB.ideasRecheck and Data.IsAuctionOpen() then
    check.nextRun = time() + REPEAT
    C_Timer.After(REPEAT, function()
      if check.nextRun and time() >= check.nextRun - 1 and not check.running and Data.IsAuctionOpen() then
        Ideas.CheckAll()
      end
    end)
  else
    check.nextRun = nil
  end
end

step = function()
  if not check.running then return end
  if not Data.IsAuctionOpen() then stopCheck("проверка остановлена: аукцион закрыт."); return end
  if Data.IsScanning() or not Data.AuctionReady() then C_Timer.After(0.5, step); return end
  local id = table.remove(check.queue, 1)
  if not id then
    Ideas.Resort()
    local good = 0
    for _, it in ipairs(Ideas.list) do if it.checked and it.checked.verdict == "go" then good = good + 1 end end
    stopCheck(string.format("проверено сканом %d товаров, «стоит»: %d.", check.done, good))
    scheduleRepeat()
    return
  end
  Data.ScanAuction(id, function(lots, err)
    if lots then
      local r = Model.ComputeFor(id, lots)
      if r and r.status ~= "ok" then
        -- лотов нет: отметим, чтобы строка не висела «проверить»
        for _, it in ipairs(Ideas.list) do
          if it.itemID == id then it.checked = { verdict = "no", profit = 0, time = time(), reason = "на аукционе нет лотов" } end
        end
        if ns.Watch and ns.Watch.Get(id) then ns.Watch.Get(id).last = { t = time(), min = nil, ownQty = lots.ownQty or 0 } end
      end
    end
    check.done = check.done + 1
    if ns.UI then ns.UI.Refresh() end
    C_Timer.After(PAUSE, step)
  end)
end

-- ids — свой список товаров (например, только наблюдение); по умолчанию идеи и список наблюдения.
function Ideas.CheckAll(ids)
  if check.running then stopCheck("проверка остановлена."); return end
  if not Data.IsAuctionOpen() then say("откройте аукцион, чтобы проверить товары сканом."); return end
  check.queue = {}
  local seen = {}
  local function push(id) if id and not seen[id] then seen[id] = true; check.queue[#check.queue + 1] = id end end
  if type(ids) == "table" then
    for _, id in ipairs(ids) do push(id) end
  else
    for _, it in ipairs(Ideas.list) do push(it.itemID) end
    if ns.Watch then for _, id in ipairs(ns.Watch.IDs()) do push(id) end end
  end
  if #check.queue == 0 then say("проверять нечего: список идей и наблюдения пуст."); check.queue = nil; return end
  check.running, check.done, check.total, check.nextRun = true, 0, #check.queue, nil
  if ns.UI then ns.UI.Refresh() end
  step()
end

-- автозапуск после полного скана Auctionator
local loader = CreateFrame("Frame")
loader:RegisterEvent("PLAYER_LOGIN")
loader:SetScript("OnEvent", function()
  Data.HookAuctionatorScan(function()
    if PerekupDB and PerekupDB.ideasAfterScan ~= false then C_Timer.After(2, Ideas.Run) end
  end)
end)
