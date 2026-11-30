-- Perekup: инициализация, слэш-команды, перехват ссылок на предметы.
local ADDON, ns = ...
local UI = ns.UI

local defaults = { cut = 0.05, minRoi = 0, horizon = 7, elasticity = 1, durationHours = 48, autoScan = true, ahPanel = true, followAuction = true, ideasAfterScan = true }

local function print_(msg) print("|cff33ff99Перекуп:|r " .. msg) end

local loader = CreateFrame("Frame")
loader:RegisterEvent("ADDON_LOADED")
loader:SetScript("OnEvent", function(self, _, name)
  if name ~= ADDON then return end
  self:UnregisterEvent("ADDON_LOADED")
  PerekupDB = PerekupDB or {}
  for k, v in pairs(defaults) do
    if PerekupDB[k] == nil then PerekupDB[k] = v end
  end
  UI.Init()

  -- Shift+клик по предмету при фокусе в поле аддона
  for _, fn in ipairs({ "ChatEdit_InsertLink" }) do
    if type(_G[fn]) == "function" then hooksecurefunc(fn, function(link) UI.HandleInsertLink(link) end) end
  end
  if ChatFrameUtil and type(ChatFrameUtil.InsertLink) == "function" then
    hooksecurefunc(ChatFrameUtil, "InsertLink", function(link) UI.HandleInsertLink(link) end)
  end
end)

ns.OnAuctionShow = function()
  if PerekupFrame and PerekupFrame:IsShown() and PerekupDB.autoScan and ns.Model.state.itemID then UI.Scan() end
end

ns.OnAuctionResults = function(itemID, lots)
  if PerekupDB then UI.OnAuctionResults(itemID, lots) end
end

SLASH_PEREKUP1 = "/perekup"
SLASH_PEREKUP2 = "/pk"
SlashCmdList.PEREKUP = function(msg)
  msg = (msg or ""):gsub("^%s+", ""):gsub("%s+$", "")
  local lower = msg:lower()
  if msg == "" then
    UI.Toggle()
  elseif lower == "scan" or lower == "скан" then
    UI.Show(); UI.Scan()
  elseif lower == "ideas" or lower == "идеи" then
    UI.ShowTab("ideas")
    if #ns.Ideas.list == 0 then ns.Ideas.Run() end
  elseif lower == "auto" then
    PerekupDB.autoScan = not PerekupDB.autoScan
    print_("автоскан при открытии аукциона: " .. (PerekupDB.autoScan and "вкл" or "выкл"))
  elseif lower == "help" or lower == "помощь" then
    print_("/pk — окно, /pk <ссылка или ID> — выбрать предмет, /pk scan — скан аукциона, /pk ideas — перспективные товары, /pk auto — автоскан вкл/выкл")
  else
    UI.Show(); UI.SetItem(msg)
  end
end
