-- Perekup: выставление купленного по рекомендованной цене и перевыставление, если вас подрезали.
-- Выставлять и снимать лоты можно только по клику игрока: один клик — одно действие.
--   «Выставить N шт по X»: товары — все штуки из сумок одним лотом (PostCommodity), предметы — по одной пачке за клик.
--   Если на аукционе есть чужой лот дешевле ваших, аддон предлагает цену на 1м ниже самой дешёвой
--   и кнопку «Снять мой лот»: снимает по одному вашему лоту дороже этой цены (депозит за него сгорает).
local ADDON, ns = ...
local Calc, Data, Model = ns.Calc, ns.Data, ns.Model
local Post = { owned = {} }
ns.Post = Post

local M = function(c) return Calc.FormatMoney(c or 0) end
local function say(t) print("|cff33ff99Перекуп:|r " .. t) end
local function refresh() if ns.UI then ns.UI.Refresh() end end

local function container() return C_Container or {} end

-- Все пачки товара в сумках: { {bag=, slot=, count=}, ... }, всего штук.
function Post.BagStacks(itemID)
  local C = container()
  local stacks, total = {}, 0
  if not (C.GetContainerNumSlots and C.GetContainerItemInfo) then return stacks, 0 end
  for bag = 0, (NUM_BAG_SLOTS or 4) do
    for slot = 1, (C.GetContainerNumSlots(bag) or 0) do
      local info = C.GetContainerItemInfo(bag, slot)
      if info and info.itemID == itemID and not info.isLocked then
        local n = info.stackCount or 1
        stacks[#stacks + 1] = { bag = bag, slot = slot, count = n }
        total = total + n
      end
    end
  end
  return stacks, total
end

-- Какую цену ставить: рекомендованную, а если вас подрезали — на 1м ниже самой дешёвой чужой.
function Post.Price(r)
  r = r or Model.Compute()
  if r.status ~= "ok" or not r.sell then return nil end
  local lots = Model.state.lots or {}
  local min
  for _, lot in ipairs(lots) do if not min or lot.price < min then min = lot.price end end
  local undercut = min and Model.state.ownQty and Model.state.ownQty > 0 and Model.state.ownMin and min < Model.state.ownMin
  if undercut then return math.max(1, min - 1), true, min end
  return r.sell, false, min
end

function Post.ButtonText(r)
  if not Model.state.itemID then return "Выставить" end
  local _, total = Post.BagStacks(Model.state.itemID)
  local price, undercut = Post.Price(r)
  if total == 0 or not price then return "Выставить: в сумках нет" end
  if Model.state.lots and Model.state.lots.kind == "item" then
    return string.format("Выставить пачку по %s", M(price))
  end
  return string.format("%s %d шт по %s", undercut and "Перевыставить" or "Выставить", total, M(price))
end

local function location(st)
  if ItemLocation and ItemLocation.CreateFromBagAndSlot then return ItemLocation:CreateFromBagAndSlot(st.bag, st.slot) end
  return nil
end

function Post.Click(r)
  if not Data.IsAuctionOpen() then say("откройте аукцион"); return end
  local itemID = Model.state.itemID
  if not itemID then say("выберите товар"); return end
  local stacks, total = Post.BagStacks(itemID)
  if total == 0 then say("этого товара нет в сумках"); return end
  local price = Post.Price(r)
  if not price then say("нет цены: просканируйте товар"); return end
  local duration = (Model.Duration())
  local AH = C_AuctionHouse
  local loc = location(stacks[1])
  if not loc then say("клиент не дал доступ к сумкам"); return end
  local ok, err
  if Model.state.lots and Model.state.lots.kind == "item" then
    -- предмет: пачка целиком, цена за всю пачку
    ok, err = pcall(AH.PostItem, loc, duration, stacks[1].count, nil, price * stacks[1].count)
    if ok then say(string.format("выставлено %d шт по %s", stacks[1].count, M(price))) end
  else
    ok, err = pcall(AH.PostCommodity, loc, duration, total, price)
    if ok then say(string.format("выставлено %d шт по %s", total, M(price))) end
  end
  if not ok then say("не удалось выставить: " .. tostring(err)) end
  C_Timer.After(1.5, function() if Model.state.itemID == itemID and ns.UI then ns.UI.Scan() end end)
  refresh()
end

-- ---------- ваши лоты: снять подрезанный ----------
function Post.QueryOwned()
  if C_AuctionHouse.QueryOwnedAuctions then pcall(C_AuctionHouse.QueryOwnedAuctions, {}) end
end

-- Ваш лот этого товара дороже цены перевыставления (снимаем самый дорогой первым).
function Post.NextToCancel(r)
  local price, undercut = Post.Price(r)
  if not undercut then return nil end
  local best
  for _, a in ipairs(Post.owned) do
    if a.itemID == Model.state.itemID and a.unit > price and (not best or a.unit > best.unit) then best = a end
  end
  return best
end

function Post.CancelText(r)
  local a = Post.NextToCancel(r)
  if not a then return nil end
  return string.format("Снять мой лот: %d шт по %s", a.qty, M(a.unit))
end

function Post.CancelClick(r)
  local a = Post.NextToCancel(r)
  if not a then return end
  local ok, err = pcall(C_AuctionHouse.CancelAuction, a.auctionID)
  if ok then say(string.format("снят лот %d шт по %s (депозит сгорел)", a.qty, M(a.unit)))
  else say("не удалось снять: " .. tostring(err)) end
  C_Timer.After(1, Post.QueryOwned)
end

local ev = CreateFrame("Frame")
ev:RegisterEvent("OWNED_AUCTIONS_UPDATED")
ev:RegisterEvent("AUCTION_HOUSE_SHOW")
ev:RegisterEvent("AUCTION_CANCELED")
ev:RegisterEvent("AUCTION_HOUSE_AUCTION_CREATED")
ev:SetScript("OnEvent", function(_, event)
  if event == "OWNED_AUCTIONS_UPDATED" then
    local list = {}
    local n = C_AuctionHouse.GetNumOwnedAuctions and C_AuctionHouse.GetNumOwnedAuctions() or 0
    for i = 1, n do
      local a = C_AuctionHouse.GetOwnedAuctionInfo(i)
      -- status 0 — висит на аукционе (1 — продан, ждёт почты)
      if a and a.auctionID and a.itemKey and (a.status == nil or a.status == 0) and a.buyoutAmount then
        local q = math.max(1, a.quantity or 1)
        -- у товаров buyoutAmount — цена за штуку, у предметов — за весь лот
        local unit = a.buyoutAmount
        local isCommodity = Model.state.lots and Model.state.lots.kind == "commodity"
        if not isCommodity then unit = math.floor(a.buyoutAmount / q + 0.5) end
        list[#list + 1] = { auctionID = a.auctionID, itemID = a.itemKey.itemID, qty = q, unit = unit }
      end
    end
    Post.owned = list
    refresh()
  else
    C_Timer.After(0.5, Post.QueryOwned)
  end
end)
