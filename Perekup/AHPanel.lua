-- Perekup: краткий вердикт рядом с окном аукциона для выбранного товара.
local ADDON, ns = ...
local Calc, Model = ns.Calc, ns.Model
local AHPanel = {}
ns.AHPanel = AHPanel

local M = Calc.FormatMoney
local panel

local function Build()
  if not AuctionHouseFrame then return nil end
  local p = CreateFrame("Frame", "PerekupAHPanel", AuctionHouseFrame, "BackdropTemplate")
  p:SetSize(230, 262)
  p:SetPoint("TOPLEFT", AuctionHouseFrame, "TOPRIGHT", 4, -24)
  if p.SetBackdrop then
    p:SetBackdrop({
      bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
      edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
      edgeSize = 16, insets = { left = 4, right = 4, top = 4, bottom = 4 },
    })
    p:SetBackdropColor(0, 0, 0, 0.9)
  end

  local title = p:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  title:SetPoint("TOPLEFT", 12, -10)
  title:SetText("Перекуп")

  p.item = p:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  p.item:SetPoint("TOPLEFT", 12, -28)
  p.item:SetWidth(206)
  p.item:SetJustifyH("LEFT")
  p.item:SetWordWrap(false)

  p.verdict = p:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
  p.verdict:SetPoint("TOPLEFT", 12, -46)

  p.price = p:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
  p.price:SetPoint("TOPLEFT", 12, -70)
  p.price:SetJustifyH("LEFT")

  p.lines = {}
  for i = 1, 4 do
    local l = p:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    l:SetPoint("TOPLEFT", 12, -92 - (i - 1) * 16)
    l:SetWidth(206)
    l:SetJustifyH("LEFT")
    p.lines[i] = l
  end

  p.reason = p:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
  p.reason:SetPoint("TOPLEFT", 12, -160)
  p.reason:SetWidth(206)
  p.reason:SetHeight(40)
  p.reason:SetJustifyH("LEFT")
  p.reason:SetJustifyV("TOP")

  local open = CreateFrame("Button", nil, p, "UIPanelButtonTemplate")
  open:SetSize(206, 22)
  open:SetPoint("BOTTOMLEFT", 12, 10)
  open:SetText("Подробно")
  open:SetScript("OnClick", function() ns.UI.ShowTab("details") end)
  -- покупка по плану: один клик — один шаг (запрос цены / подтверждение / лот)
  p.buy = CreateFrame("Button", nil, p, "UIPanelButtonTemplate")
  p.buy:SetSize(206, 22)
  p.buy:SetPoint("BOTTOMLEFT", open, "TOPLEFT", 0, 4)
  p.buy:SetText("Выкупить по плану")
  p.buy:SetScript("OnClick", function() if ns.Buy then ns.Buy.Click() end; AHPanel.Refresh() end)
  return p
end

function AHPanel.Refresh()
  if not panel then return end
  if PerekupDB.ahPanel == false or not (AuctionHouseFrame and AuctionHouseFrame:IsShown()) then
    panel:Hide()
    return
  end
  panel:Show()
  local r = Model.Compute()
  for _, l in ipairs(panel.lines) do l:SetText("") end
  panel.item:SetText(r.link or r.name or "")
  local vv = Model.VendorView()
  if vv then
    -- «Сдать торговцу»: только расчёт по скану, без вердикта перепродажи
    local yes = vv.scanned and vv.qty > 0
    panel.verdict:SetText(not vv.scanned and "Нужен скан" or (yes and "СДАТЬ ТОРГОВЦУ" or "Дешевле торговца нет"))
    if yes then panel.verdict:SetTextColor(0.2, 1, 0.2) else panel.verdict:SetTextColor(1, 0.82, 0) end
    panel.price:SetText("Торговец платит: |cffffffff" .. M(vv.vendor) .. "|r за шт")
    if yes then
      panel.lines[1]:SetText(string.format("Дешевле торговца: %d шт", vv.qty))
      panel.lines[2]:SetText("Выкупить за: " .. M(vv.cost))
      panel.lines[3]:SetText("Торговец заплатит: " .. M(vv.payout))
      panel.lines[4]:SetText("Выгода: |cff33ff33" .. M(vv.profit) .. "|r")
    end
    panel.reason:SetText(yes and "Покупаются только лоты строго дешевле цены торговца." or "")
    if ns.Buy then
      panel.buy:SetText(ns.Buy.ButtonText(r))
      panel.buy:SetEnabled(yes and ns.Buy.stage ~= "waiting" and ns.Buy.stage ~= "buying")
    end
    return
  end
  if r.status ~= "ok" then
    panel.verdict:SetText(r.status == "empty" and "Лотов нет" or "Выберите товар")
    panel.verdict:SetTextColor(1, 0.82, 0)
    panel.price:SetText("")
    panel.reason:SetText(r.status == "empty" and "На аукционе нет чужих лотов." or "Кликните товар в списке аукциона — вердикт появится здесь.")
    panel.buy:SetEnabled(false)
    return
  end
  local code = r.v and r.v.code or "no"
  panel.verdict:SetText(Model.VerdictText[code])
  panel.verdict:SetTextColor(unpack(Model.VerdictColor[code]))
  if r.s then
    panel.price:SetText("Цена: |cffffffff" .. M(r.sell) .. "|r" .. (r.suggested and " (подбор)" or ""))
    panel.lines[1]:SetText(string.format("Выкуп: %d шт за %s", r.s.qty, M(r.s.cost)))
    if r.l and r.l.forecast then
      panel.lines[2]:SetText("Ср. цена продажи: " .. M(r.l.avgPrice))
    else
      panel.lines[2]:SetText("Удержание: " .. (r.v.dailyDefend and (M(r.v.dailyDefend) .. "/день") or "—"))
    end
    panel.lines[3]:SetText("Прибыль: " .. ((r.l and r.l.fails and not r.l.forecast) and "—" or M(r.profit)) ..
      (r.days and string.format(" за %.1f дн.", r.days) or ""))
    panel.lines[4]:SetText("Нужно всего: " .. M(r.v.cashNeeded or r.s.investment) ..
      (r.ownQty > 0 and string.format(", ваших %d шт", r.ownQty) or ""))
  else
    panel.price:SetText("")
  end
  panel.reason:SetText(Model.ShortReason(r))
  if ns.Buy then
    panel.buy:SetText(ns.Buy.ButtonText(r))
    panel.buy:SetEnabled(r.status == "ok" and ns.Buy.stage ~= "waiting" and ns.Buy.stage ~= "buying")
  end
end

local events = CreateFrame("Frame")
events:RegisterEvent("AUCTION_HOUSE_SHOW")
events:RegisterEvent("AUCTION_HOUSE_CLOSED")
events:SetScript("OnEvent", function(_, event)
  if event == "AUCTION_HOUSE_SHOW" then
    panel = panel or Build()
    AHPanel.Refresh()
  elseif panel then
    panel:Hide()
  end
end)
