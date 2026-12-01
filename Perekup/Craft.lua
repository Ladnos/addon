-- Perekup: выгода крафта. Себестоимость — сумма цен реагентов (Auctionator, для покупаемых у торговца —
-- цена торговца, если Auctionator её знает), продажа — цена результата минус комиссия аукциона.
-- Рецепты читаются, когда открыто окно профессии, и запоминаются, так что список можно смотреть и потом.
local ADDON, ns = ...
local Calc, Data = ns.Calc, ns.Data
local Craft = { list = {}, time = nil }
ns.Craft = Craft

local GetItemInfo = (C_Item and C_Item.GetItemInfo) or GetItemInfo

local function recipes()
  PerekupDB.recipes = PerekupDB.recipes or {}
  return PerekupDB.recipes
end

-- Цена реагента или результата: Auctionator, иначе цена у торговца (если Auctionator её знает).
function Craft.Price(itemID)
  local p = Data.AuctionatorPrice(itemID)
  if p and p > 0 then return p end
  local api = Auctionator and Auctionator.API and Auctionator.API.v1
  if api and api.GetVendorPriceByItemID then
    local ok, v = pcall(api.GetVendorPriceByItemID, "Perekup", itemID)
    if ok and v and v > 0 then return v end
  end
  return nil
end

-- Прочитать рецепты из открытого окна профессии.
function Craft.ReadRecipes()
  local T = C_TradeSkillUI
  if not (T and T.GetAllRecipeIDs and T.GetRecipeSchematic) then return 0 end
  local prof
  if T.GetBaseProfessionInfo then
    local ok, info = pcall(T.GetBaseProfessionInfo)
    if ok and info then prof = info.professionName end
  end
  local okIds, ids = pcall(T.GetAllRecipeIDs)
  if not okIds or type(ids) ~= "table" then return 0 end
  local n = 0
  for _, id in ipairs(ids) do
    local info = T.GetRecipeInfo and T.GetRecipeInfo(id)
    if not info or info.learned ~= false then
      local ok, sch = pcall(T.GetRecipeSchematic, id, false)
      if ok and sch and sch.outputItemID then
        local reagents = {}
        for _, slot in ipairs(sch.reagentSlotSchematics or {}) do
          -- только обязательные реагенты (необязательные и улучшающие пропускаем)
          local basic = slot.reagentType == nil or (Enum and Enum.CraftingReagentType and slot.reagentType == Enum.CraftingReagentType.Basic) or slot.reagentType == 1
          local r1 = slot.reagents and slot.reagents[1]
          if basic and r1 and r1.itemID and (slot.quantityRequired or 0) > 0 then
            reagents[#reagents + 1] = { itemID = r1.itemID, qty = slot.quantityRequired }
          end
        end
        local qty = ((sch.quantityMin or 1) + (sch.quantityMax or sch.quantityMin or 1)) / 2
        recipes()[id] = { name = sch.name or (info and info.name), output = sch.outputItemID, qty = qty, reagents = reagents, prof = prof }
        n = n + 1
      end
    end
  end
  Craft.Update()
  return n
end

-- Пересчитать выгоду по запомненным рецептам.
function Craft.Update()
  local db = PerekupDB
  local list = {}
  for id, rc in pairs(recipes()) do
    local dep = Data.DepositPerUnit and (Data.DepositPerUnit(rc.output, 3)) or 0
    local res = Calc.CraftProfit(rc, Craft.Price, { cut = db.cut or 0.05, deposit = dep })
    if res then
      local V = ns.Calc.SalesFromAvailability(Data.AuctionatorAvailabilitySeries(rc.output))
      res.recipeID, res.name, res.output, res.prof, res.salesPerDay = id, rc.name, rc.output, rc.prof, V
      list[#list + 1] = res
    end
  end
  -- сначала рецепты, где известны все реагенты, потом по прибыли
  table.sort(list, function(a, b)
    local ma, mb = #a.missing == 0, #b.missing == 0
    if ma ~= mb then return ma end
    return a.profit > b.profit
  end)
  Craft.list, Craft.time = list, time()
  if ns.UI then ns.UI.Refresh() end
end

local ev = CreateFrame("Frame")
ev:RegisterEvent("TRADE_SKILL_SHOW")
ev:RegisterEvent("TRADE_SKILL_LIST_UPDATE")
ev:RegisterEvent("PLAYER_LOGIN")
local pendingRead = false
ev:SetScript("OnEvent", function(_, event)
  if event == "PLAYER_LOGIN" then
    C_Timer.After(5, function() if PerekupDB and next(recipes()) then pcall(Craft.Update) end end)
    -- после полного скана Auctionator цены обновились — пересчитать
    Data.HookAuctionatorScan(function() C_Timer.After(3, function() pcall(Craft.Update) end) end)
    return
  end
  -- список рецептов приходит пачками: читаем один раз через секунду
  if pendingRead then return end
  pendingRead = true
  C_Timer.After(1, function() pendingRead = false; pcall(Craft.ReadRecipes) end)
end)
