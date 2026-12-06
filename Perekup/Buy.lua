-- Perekup: «Выкупить по плану» — покупка лотов дешевле выбранной цены продажи.
-- Покупка в WoW возможна только по клику игрока, поэтому одна кнопка — один шаг:
--   товары (commodities): клик 1 — запросить цену за N шт (StartCommoditiesPurchase), аддон сверяет её с планом;
--                         клик 2 — подтвердить (ConfirmCommoditiesPurchase). Дороже плана больше чем на 2% — отмена.
--   предметы: каждый клик выкупает следующий лот дешевле цены (PlaceBid на полную цену).
-- После покупки товар сканируется заново, план пересчитывается.
local ADDON, ns = ...
local Calc, Data, Model = ns.Calc, ns.Data, ns.Model
local Buy = { stage = "idle", pending = nil, message = nil }
ns.Buy = Buy

local M = function(c) return Calc.FormatMoney(c or 0) end
local TOLERANCE = 1.02

local function say(t) Buy.message = t; print("|cff33ff99Перекуп:|r " .. t) end
local function refresh() if ns.UI then ns.UI.Refresh() end end

-- План для товара в окне: что и почём покупать.
function Buy.Plan(r)
  r = r or Model.Compute()
  if r.status ~= "ok" or not ((r.s and r.sell) or Model.state.vendorFlip) then return nil, "нет расчёта: выберите товар и просканируйте его" end
  if r.lotsSource == "manual" then return nil, "ручной режим: сначала просканируйте лоты на аукционе" end
  local lots = Model.state.lots
  local vf = Model.state.vendorFlip
  -- «Сдать торговцу»: строго дешевле цены торговца, без учёта настроек перепродажи
  local limit = vf and (vf - 1) or (r.buyEqual and r.sell or (r.sell - 1))
  local qty, cost, items = 0, 0, {}
  for _, lot in ipairs(lots or {}) do
    if lot.price <= limit then
      qty, cost = qty + lot.qty, cost + lot.price * lot.qty
      if lot.auctionID then items[#items + 1] = lot end
    end
  end
  table.sort(items, function(a, b) return a.price < b.price end)
  if qty == 0 then return nil, "дешевле " .. M(vf or r.sell) .. " лотов нет" end
  if r.budget and r.budget > 0 and cost > r.budget then
    return nil, "не хватает бюджета: нужно " .. M(cost) .. ", доступно " .. M(r.budget)
  end
  return { itemID = r.itemID, qty = qty, cost = cost, limit = limit, sell = vf or r.sell, kind = lots.kind, items = items, r = r }
end

function Buy.ButtonText(r)
  if Buy.stage == "waiting" then return "Жду цену..." end
  if Buy.stage == "confirm" and Buy.pending then
    return string.format("Подтвердить %d шт за %s", Buy.pending.qty, M(Buy.pending.total))
  end
  local plan = Buy.Plan(r)
  if not plan then return "Выкупить по плану" end
  if plan.kind == "item" then
    local lot = plan.items[1]
    return lot and string.format("Купить лот: %s", M(lot.buyout or lot.price * lot.qty)) or "Выкупить по плану"
  end
  return string.format("Выкупить %d шт (~%s)", plan.qty, M(plan.cost))
end

local function rescan(itemID)
  C_Timer.After(1, function()
    if Model.state.itemID == itemID and ns.UI and ns.UI.Scan then ns.UI.Scan() end
  end)
end

function Buy.Cancel(msg)
  if Buy.stage ~= "idle" and C_AuctionHouse.CancelCommoditiesPurchase then pcall(C_AuctionHouse.CancelCommoditiesPurchase) end
  Buy.stage, Buy.pending = "idle", nil
  if msg then say(msg) end
  refresh()
end

-- Обработчик клика (вызывается только из OnClick кнопки — аппаратное событие).
function Buy.Click()
  if not Data.IsAuctionOpen() then say("откройте аукцион"); return end
  local AH = C_AuctionHouse
  if Buy.stage == "confirm" and Buy.pending then
    local p = Buy.pending
    Buy.stage = "buying"
    local ok, err = pcall(AH.ConfirmCommoditiesPurchase, p.itemID, p.qty)
    if not ok then Buy.Cancel("ошибка покупки: " .. tostring(err)) end
    refresh()
    return
  end
  if Buy.stage ~= "idle" then return end
  local plan, why = Buy.Plan()
  if not plan then say(why); return end
  if plan.kind == "item" then
    local lot = plan.items[1]
    if not lot then say("лотов для покупки нет"); return end
    local amount = lot.buyout or lot.price * lot.qty
    Buy.pending = { itemID = plan.itemID, auctionID = lot.auctionID, total = amount, qty = lot.qty }
    Buy.stage = "buying"
    local ok, err = pcall(AH.PlaceBid, lot.auctionID, amount)
    if not ok then Buy.Cancel("ошибка покупки: " .. tostring(err)) end
    refresh()
    return
  end
  Buy.pending = { itemID = plan.itemID, qty = plan.qty, expected = plan.cost, budget = plan.r.budget, vendor = Model.state.vendorFlip }
  Buy.stage = "waiting"
  local ok, err = pcall(AH.StartCommoditiesPurchase, plan.itemID, plan.qty)
  if not ok then Buy.Cancel("ошибка запроса цены: " .. tostring(err)) end
  -- если сервер не ответил, сбрасываемся через 10 секунд
  local p = Buy.pending
  p.startedAt = time()
  C_Timer.After(10, function()
    if Buy.stage == "waiting" and Buy.pending == p and time() - p.startedAt >= 9 then
      Buy.Cancel("аукцион не прислал цену, попробуйте ещё раз")
    end
  end)
  refresh()
end

local ev = CreateFrame("Frame")
ev:RegisterEvent("COMMODITY_PRICE_UPDATED")
ev:RegisterEvent("COMMODITY_PRICE_UNAVAILABLE")
ev:RegisterEvent("COMMODITY_PURCHASE_SUCCEEDED")
ev:RegisterEvent("COMMODITY_PURCHASE_FAILED")
ev:RegisterEvent("AUCTION_HOUSE_PURCHASE_COMPLETED")
ev:RegisterEvent("AUCTION_HOUSE_CLOSED")
ev:SetScript("OnEvent", function(_, event, a1, a2)
  local p = Buy.pending
  if event == "AUCTION_HOUSE_CLOSED" then
    if Buy.stage ~= "idle" then Buy.Cancel() end
  elseif event == "COMMODITY_PRICE_UPDATED" and Buy.stage == "waiting" and p then
    local unit, total = a1, a2
    p.unit, p.total = unit, total
    -- «Сдать торговцу»: без запаса — дороже плана значит часть лотов уже дороже торговца
    if total > (p.vendor and p.expected or p.expected * TOLERANCE) then
      Buy.Cancel(string.format("цена выросла: %s вместо %s по плану — покупка отменена, пересканируйте", M(total), M(p.expected)))
    elseif p.budget and p.budget > 0 and total > p.budget then
      Buy.Cancel("не хватает бюджета: " .. M(total))
    else
      Buy.stage = "confirm"
      refresh()
    end
  elseif event == "COMMODITY_PRICE_UNAVAILABLE" and Buy.stage == "waiting" then
    Buy.Cancel("этих лотов уже нет — пересканируйте")
  elseif event == "COMMODITY_PURCHASE_SUCCEEDED" and p then
    say(string.format("куплено %d шт за %s", p.qty, M(p.total)))
    Buy.stage, Buy.pending = "idle", nil
    rescan(p.itemID)
    refresh()
  elseif event == "COMMODITY_PURCHASE_FAILED" and p then
    Buy.Cancel("покупка не прошла — пересканируйте")
  elseif event == "AUCTION_HOUSE_PURCHASE_COMPLETED" and p and p.auctionID == a1 then
    say("лот куплен за " .. M(p.total))
    -- убрать купленный лот из плана, чтобы следующий клик купил следующий
    local lots = Model.state.lots or {}
    for i, lot in ipairs(lots) do if lot.auctionID == a1 then table.remove(lots, i); break end end
    Buy.stage, Buy.pending = "idle", nil
    refresh()
  end
end)
