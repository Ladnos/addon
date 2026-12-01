-- Perekup: список наблюдения и уведомления.
-- Наблюдение: ваши товары с целевой ценой («сообщить, если появится дешевле»). Товары списка сканируются
-- кнопкой «Проверить список» и вместе с «Проверить все» на вкладке «Идеи».
-- Уведомления (по любому скану товара — ручному, при клике на аукционе или при проверке):
--   * на аукционе появилось дешевле целевой цены из наблюдения;
--   * товар из «Идей» резко подешевел (самая низкая цена ниже обычной на ideaDropPct, по умолчанию 20%);
--   * ваши лоты подрезали (чужой лот дешевле ваших).
local ADDON, ns = ...
local Calc, Data = ns.Calc, ns.Data
local Watch = {}
ns.Watch = Watch

local GetItemInfo = (C_Item and C_Item.GetItemInfo) or GetItemInfo
local M = function(c) return Calc.FormatMoney(c) end

local function list()
  PerekupDB.watch = PerekupDB.watch or {}
  return PerekupDB.watch
end

function Watch.Get(itemID) return itemID and list()[itemID] end

function Watch.Add(itemID, target)
  if not itemID then return end
  local w = list()[itemID] or { added = time() }
  w.target = target or w.target
  w.name = (GetItemInfo(itemID)) or w.name
  list()[itemID] = w
  if ns.UI then ns.UI.Refresh() end
end

function Watch.Remove(itemID)
  if itemID then list()[itemID] = nil end
  if ns.UI then ns.UI.Refresh() end
end

-- Список для показа: { {itemID=, target=, last=..., name=}, ... } по имени.
function Watch.Items()
  local out = {}
  for id, w in pairs(list()) do
    out[#out + 1] = { itemID = id, target = w.target, last = w.last, name = (GetItemInfo(id)) or w.name or ("item:" .. id) }
  end
  table.sort(out, function(a, b) return a.name < b.name end)
  return out
end

function Watch.IDs()
  local ids = {}
  for id in pairs(list()) do ids[#ids + 1] = id end
  table.sort(ids)
  return ids
end

-- ---------- уведомления ----------
local recent = {}   -- [itemID .. kind] = { t =, price = }
local QUIET = 10 * 60

local function alert(itemID, kind, price, text)
  local key = itemID .. ":" .. kind
  local prev = recent[key]
  -- одно и то же не повторяем 10 минут, если цена не стала ещё ниже
  if prev and time() - prev.t < QUIET and price >= prev.price then return end
  recent[key] = { t = time(), price = price }
  local name = (select(2, GetItemInfo(itemID))) or (GetItemInfo(itemID)) or ("item:" .. itemID)
  local msg = "|cff33ff99Перекуп:|r " .. name .. " — " .. text
  print(msg)
  if PerekupDB.alertScreen ~= false and UIErrorsFrame and UIErrorsFrame.AddMessage then
    pcall(UIErrorsFrame.AddMessage, UIErrorsFrame, "Перекуп: " .. text, 1, 0.82, 0)
  end
  if PerekupDB.alertSound ~= false and PlaySound and SOUNDKIT then
    pcall(PlaySound, SOUNDKIT.RAID_WARNING or SOUNDKIT.TELL_MESSAGE)
  end
  Watch.lastAlert = { itemID = itemID, kind = kind, text = text, t = time() }
end

-- Проверить свежий скан. lots — как из Data.ScanAuction (без своих лотов, ownQty/ownMin отдельно).
function Watch.Check(itemID, lots)
  if not (PerekupDB and itemID and lots) then return end
  local min, below = nil, 0
  for _, lot in ipairs(lots) do if not min or lot.price < min then min = lot.price end end
  local w = list()[itemID]
  if w then
    w.last = { t = time(), min = min, ownQty = lots.ownQty or 0, ownMin = lots.ownMin }
    if w.target and min and min < w.target then
      for _, lot in ipairs(lots) do if lot.price < w.target then below = below + lot.qty end end
      alert(itemID, "target", min, string.format("на аукционе по %s, дешевле вашей цели %s: %d шт", M(min), M(w.target), below))
    end
  end
  if min and lots.ownMin and (lots.ownQty or 0) > 0 and min < lots.ownMin then
    alert(itemID, "undercut", min, string.format("ваши лоты подрезали: самая дешёвая %s, ваши по %s (%d шт)", M(min), M(lots.ownMin), lots.ownQty))
  end
  if min and ns.Ideas then
    for _, it in ipairs(ns.Ideas.list) do
      if it.itemID == itemID and it.median and it.median > 0 then
        local drop = PerekupDB.ideaDropPct or 0.2
        if min < it.median * (1 - drop) then
          alert(itemID, "drop", min, string.format("резко подешевел: %s при обычной %s (на %.0f%% ниже)", M(min), M(it.median),
            100 * (it.median - min) / it.median))
        end
        break
      end
    end
  end
end

-- Сканировать только список наблюдения.
function Watch.CheckList()
  if ns.Ideas then ns.Ideas.CheckAll(Watch.IDs()) end
end
