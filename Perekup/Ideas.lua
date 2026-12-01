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
  for i = 1, math.min(KEEP, #found) do list[i] = found[i] end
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

-- автозапуск после полного скана Auctionator
local loader = CreateFrame("Frame")
loader:RegisterEvent("PLAYER_LOGIN")
loader:SetScript("OnEvent", function()
  Data.HookAuctionatorScan(function()
    if PerekupDB and PerekupDB.ideasAfterScan ~= false then C_Timer.After(2, Ideas.Run) end
  end)
end)
