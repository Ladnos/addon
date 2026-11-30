-- Perekup: окно аддона.
local ADDON, ns = ...
local Calc, Data = ns.Calc, ns.Data
local UI = {}
ns.UI = UI

local M = Calc.FormatMoney
local frame
local state = { itemID = nil, link = nil, lots = nil, lotsSource = nil }

local function db() return PerekupDB end

-- ---------- мелкие конструкторы ----------

local function Label(parent, text, x, y, template)
  local fs = parent:CreateFontString(nil, "OVERLAY", template or "GameFontNormalSmall")
  fs:SetPoint("TOPLEFT", x, y)
  fs:SetText(text)
  return fs
end

local function Input(parent, x, y, width, tooltip)
  local eb = CreateFrame("EditBox", nil, parent, "InputBoxTemplate")
  eb:SetSize(width, 20)
  eb:SetPoint("TOPLEFT", x + 6, y)
  eb:SetAutoFocus(false)
  eb:SetScript("OnEnterPressed", function(self) self:ClearFocus(); UI.Recalc() end)
  eb:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
  eb:SetScript("OnEditFocusLost", function() UI.Recalc() end)
  if tooltip then
    eb:SetScript("OnEnter", function(self)
      GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
      GameTooltip:SetText(tooltip, 1, 1, 1, 1, true)
      GameTooltip:Show()
    end)
    eb:SetScript("OnLeave", function() GameTooltip:Hide() end)
  end
  return eb
end

local function Button(parent, text, width, onClick)
  local b = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
  b:SetSize(width, 22)
  b:SetText(text)
  b:SetScript("OnClick", onClick)
  return b
end

local function Percent(eb, default)
  local v = tonumber((((eb:GetText() or ""):gsub(",", ".")):gsub("[%%%s]", "")))
  if not v then return default end
  return v / 100
end

local function Num(eb)
  return tonumber(((eb:GetText() or ""):gsub("%s", "")))
end

-- Срок выставления: 12/24/48 часов -> индекс для API (1/2/3) и дни.
function UI.DurationIndex()
  local h = frame and Num(frame.duration) or 48
  if h and h <= 12 then return 1, 0.5 elseif h and h <= 24 then return 2, 1 end
  return 3, 2
end

-- ---------- предмет ----------

function UI.SetItem(text)
  local id, link = Data.ResolveItem(text)
  if not id then
    UI.Status("|cffff5555Не удалось найти предмет. Вставьте ссылку (Shift+клик), перетащите предмет или введите ID.|r")
    return
  end
  if id ~= state.itemID then
    state.lots, state.lotsSource = nil, nil
    frame.sell.auto = true
  end
  state.itemID, state.link = id, link
  db().lastItem = link or tostring(id)
  frame.item:SetText(link or tostring(id))
  local icon = (C_Item and C_Item.GetItemIconByID or GetItemIcon)(id)
  frame.icon:SetTexture(icon or 134400)

  local dep, exact = Data.DepositPerUnit(id, UI.DurationIndex())
  if frame.deposit:GetText() == "" or not frame.deposit.manual then
    frame.deposit:SetText(dep > 0 and M(dep) or "")
    frame.deposit.exact = exact
  end
  UI.Recalc()
  if Data.IsAuctionOpen() and db().autoScan then UI.Scan() end
end

-- ---------- скан ----------

function UI.Scan()
  if not state.itemID then UI.Status("Сначала выберите предмет"); return end
  UI.Status("Сканирую лоты на аукционе...")
  local id = state.itemID
  Data.ScanAuction(id, function(lots, err)
    if id ~= state.itemID then return end
    if not lots then UI.Status("|cffff5555" .. err .. "|r"); return end
    state.lots, state.lotsSource = lots, "scan"
    state.scanTime = time()
    Data.RecordScan(id, lots)
    UI.Recalc()
  end)
end

-- ---------- расчёт и вывод ----------

-- Вывод: строка — обычный текст, таблица { cols = {...}, color = } — строка таблицы с колонками.
local COLS = { 0, 78, 118, 196, 274, 352, 404, 446 }
local LINE_H = 15

local function fontString(i)
  local fs = frame.pool[i]
  if not fs then
    fs = frame.scrollChild:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    fs:SetJustifyH("LEFT")
    frame.pool[i] = fs
  end
  fs:Show()
  return fs
end

function UI.Render(lines)
  local used, y = 0, -2
  local width = frame.scrollChild:GetWidth() - 4
  for _, line in ipairs(lines) do
    if type(line) == "table" then
      for c, text in ipairs(line.cols) do
        used = used + 1
        local fs = fontString(used)
        fs:ClearAllPoints()
        fs:SetPoint("TOPLEFT", 2 + COLS[c], y)
        fs:SetWidth(0)
        fs:SetText((line.color or "") .. text .. "|r")
      end
      y = y - LINE_H
    else
      used = used + 1
      local fs = fontString(used)
      fs:ClearAllPoints()
      fs:SetPoint("TOPLEFT", 2, y)
      fs:SetWidth(width)
      fs:SetText(line == "" and " " or line)
      y = y - math.max(LINE_H, fs:GetStringHeight() + 3)
    end
  end
  for i = used + 1, #frame.pool do frame.pool[i]:Hide() end
  frame.scrollChild:SetHeight(-y + 10)
end

local function pct(x) return string.format("%.0f%%", x * 100) end

function UI.Status(text)
  if frame then frame.status:SetText(text or "") end
end

function UI.Recalc()
  if not frame or not frame:IsShown() then return end
  local cut = Percent(frame.cut, 0.05)
  db().cut = cut
  local deposit = Calc.ParseMoney(frame.deposit:GetText()) or 0
  local sell = Calc.ParseMoney(frame.sell:GetText())
  local cap = Calc.ParseMoney(frame.budget:GetText())
  db().spendCap = cap
  local money = Data.PlayerMoney()
  local budget = Calc.Budget(money, cap)
  local minRoi = Percent(frame.minRoi, 0)
  db().minRoi = minRoi

  local lines = {}
  local function add(s) lines[#lines + 1] = s end

  if not state.itemID then
    UI.Render({ "Выберите предмет: Shift+клик по ссылке в это поле, перетащите предмет на иконку или введите ID." })
    return
  end

  -- справка по ценам Auctionator
  local aPrice = Data.AuctionatorPrice(state.itemID, state.link)
  local history = Data.AuctionatorHistory(state.itemID, state.link)
  local median = Calc.Median(history)
  if Data.HasAuctionator() then
    local age = Data.AuctionatorAge(state.link)
    add(string.format("Auctionator: мин. цена |cffffffff%s|r%s, медиана за %d дн. |cffffffff%s|r",
      aPrice and M(aPrice) or "нет данных",
      age and (" (" .. (age == 0 and "сегодня" or (age .. " дн. назад")) .. ")") or "",
      #history, median and M(median) or "—"))
  else
    add("|cffaaaaaaAuctionator не найден: цены только из скана аукциона или вручную.|r")
  end

  -- лоты: скан аукциона, иначе ручной режим по цене Auctionator
  local lots = state.lots
  if not lots then
    local qty = Num(frame.qty)
    local price = Calc.ParseMoney(frame.buy:GetText()) or aPrice
    if qty and qty > 0 and price then
      lots = { { price = price, qty = qty } }
      add(string.format("Ручной режим: %d шт по %s (откройте аукцион и нажмите «Скан», чтобы увидеть все лоты)", qty, M(price)))
    else
      add("")
      add("Откройте аукцион и нажмите «Скан» — аддон получит все лоты и посчитает выкуп.")
      add("Без аукциона: укажите «Купить шт» и «по цене» (или цена возьмётся из Auctionator).")
      UI.Render(lines)
      return
    end
  end

  local levels = Calc.Levels(lots)
  if #levels == 0 then
    add("На аукционе нет лотов этого товара (кроме ваших).")
    UI.Render(lines)
    return
  end
  local total = 0
  for _, lv in ipairs(levels) do total = total + lv.qty end
  if state.lotsSource == "scan" then
    add(string.format("Скан: %d шт на %d ценовых уровнях, от %s до %s", total, #levels,
      M(levels[1].price), M(levels[#levels].price)))
  end

  -- ликвидность: ручной ввод важнее автоматической оценки
  local estV, estW, estSource = Data.SalesEstimate(state.itemID, state.link)
  local V0 = Num(frame.sales) or estV
  local W = Num(frame.inflow) or estW or 0
  local _, durDays = UI.DurationIndex()
  local horizon = Num(frame.horizon) or 7
  db().horizon = horizon
  local elasticity = Num(frame.elasticity) or 1
  db().elasticity = elasticity
  local refPrice = median or aPrice or levels[1].price
  local liqParams = {
    salesPerDay = V0, refPrice = refPrice, elasticity = elasticity, inflowPerDay = W,
    durationDays = durDays, depositPerUnit = deposit, horizonDays = horizon, cut = cut,
  }
  local verdictOpts = {
    budget = budget, minRoi = minRoi, cut = cut,
    salesPerDay = V0, inflowPerDay = W, refPrice = refPrice, elasticity = elasticity,
  }

  add("")
  if V0 then
    add(string.format("Рынок: продаётся %.1f шт/день по %s, конкуренты выставляют %.1f шт/день%s",
      V0, M(refPrice), W,
      (Num(frame.sales) and " (вручную)") or (estSource and (" (" .. estSource .. ")")) or ""))
  else
    add("|cffffaa00Продажи в день неизвестны:|r укажите «Продаж/день» или сканируйте товар несколько раз с перерывом — без этого удержание цены не оценить.")
  end
  add(string.format("Бюджет: %s%s", budget and M(budget) or "без ограничения",
    (money and cap and cap > 0 and cap < money) and (" (лимит трат; у персонажа " .. M(money) .. ")")
    or (money and " (всё золото персонажа)" or "")))
  local avail = Data.AuctionatorAvailable(state.itemID, state.link)
  if avail then add(string.format("Обычно на аукционе висит ~%d шт (по истории Auctionator)", avail)) end

  -- подбор цены: для каждого уровня цена = следующий лот минус 1 медь
  local scenarios = Calc.AllScenarios(levels, { cut = cut, depositPerUnit = deposit, budget = budget })
  for _, s in ipairs(scenarios) do
    s.liq = Calc.Liquidity(s, liqParams)
    if s.sellSource ~= "none" then
      s.verdict = Calc.Verdict(s, s.liq, verdictOpts)
    end
  end
  local best = Calc.BestLiquid(scenarios, minRoi)

  -- аддон сам предлагает цену, пока игрок не ввёл свою
  local sug = Calc.SuggestPrice(levels, {
    cut = cut, depositPerUnit = deposit, budget = budget, liq = liqParams, verdict = verdictOpts,
  })
  local suggested = false
  if sug and (frame.sell.auto or not sell) then
    sell = sug.price
    frame.sell:SetText(M(sell))
    frame.sell.auto = true
    suggested = true
  end

  -- ===== основной режим: своя цена =====
  add("")
  if sell then
    local s = Calc.ForPrice(levels, sell, { cut = cut, depositPerUnit = deposit, budget = budget })
    local l = Calc.Liquidity(s, liqParams)
    local v = Calc.Verdict(s, l, verdictOpts)
    local head = ({
      go = "|cff33ff33СТОИТ|r",
      risky = "|cffffaa00РИСКОВАННО|r",
      no = "|cffff4444НЕ СТОИТ|r",
      unknown = "|cffaaaaaaНЕЛЬЗЯ ОЦЕНИТЬ|r",
    })[v.code]
    add(string.format("|cffffd100%s %s:|r %s", suggested and "Предложенная цена" or "Ваша цена", M(sell), head))
    if suggested then
      add("  Почему: " .. sug.reason)
      add("  |cffaaaaaaВпишите в «Моя цена» свою, чтобы проверить её; кнопка «Предложить цену» вернёт подбор.|r")
    elseif sug and sug.price ~= sell then
      add(string.format("  |cffaaaaaaАддон предложил бы %s (%s).|r", M(sug.price), sug.reason))
    end
    for _, r in ipairs(v.reasons) do add("  • " .. r) end
    add("")
    add(string.format("Выкупить сейчас: %d шт дешевле %s на %s (средняя %s)", s.qty, M(sell), M(s.cost), M(s.avgBuy)))
    add(string.format("Депозит за выставление: %s (вернётся при продаже)", M(s.deposit)))
    if s.equalQty > 0 then
      add(string.format("По вашей же цене уже висит %d шт конкурентов — они продаются наравне с вами", s.equalQty))
    end
    if l and not l.fails then
      add(string.format("Удержание цены: ~%s в день на откуп новых лотов (≈%.1f шт/день), за %.1f дн. — %s",
        M(v.dailyDefend), l.inflowPerDay, l.days, M(l.defendCost)))
      add(string.format("Продажи по вашей цене: ~%.1f шт/день, приход ~%s в день", l.salesPerDay, M(v.dailyIncome)))
      add(string.format("Нужно денег всего: |cffffffff%s|r", M(v.cashNeeded)))
      add(string.format("Ожидаемая прибыль: |cffffffff%s|r за ~%.1f дн. (%s в день), ROI %s",
        M(l.profit), l.days, M(l.profitPerDay), pct(l.roi)))
      add(string.format("Если через %d дн. сдаться и слить остаток по %s: %s. Если сразу слить всё по медиане: %s",
        l.horizon, M(refPrice), M(l.stressProfit), M(l.crashProfit)))
    elseif l and l.fails then
      add(string.format("Если всё же держать %d дн. и потом слить остаток: %s", l.horizon, M(l.stressProfit)))
    else
      add(string.format("Без учёта удержания: выручка %s − комиссия %s, прибыль %s, ROI %s",
        M(s.gross), M(s.fee), M(s.profit), pct(s.roi)))
    end
    add(string.format("Безубыточность выкупа: %s за шт", M(s.breakEven)))

    -- что сделать, чтобы стало реально
    if v.code ~= "go" then
      if v.maxHoldPrice and v.maxHoldPrice > 0 then
        add(string.format("|cffffd100Чтобы удержание было реальным:|r цена не выше ~%s (выше продажи не успевают за новыми лотами)", M(v.maxHoldPrice)))
      elseif v.maxHoldPrice == 0 then
        add("|cffffd100Удержание нереально при любой цене:|r конкуренты выставляют больше, чем рынок покупает.")
      end
      if v.cashNeeded and budget and v.cashNeeded > budget then
        add(string.format("|cffffd100Нужен бюджет:|r %s (не хватает %s)", M(v.cashNeeded), M(v.cashNeeded - budget)))
      end
      if best then
        add(string.format("|cffffd100Лучшая цена по расчёту:|r %s — прибыль %s", M(best.sell),
          M(best.liq and best.liq.profit or best.profit)))
      end
    end
  else
    add("|cffff6666Аддон не нашёл цену, при которой выкуп окупается|r (с учётом бюджета, удержания и мин. ROI). Можно ввести свою цену в «Моя цена» и проверить.")
    if best then
      add(string.format("Подсказка: лучшая цена по расчёту |cff33ff33%s|r — выкуп до %s, прибыль %s",
        M(best.sell), M(best.maxBuy), M(best.liq and best.liq.profit or best.profit)))
    end
  end

  -- ===== таблица вариантов цены =====
  add("")
  add("|cffaaaaaaВарианты цены (выкупаем всё дешевле, ставим на 1м ниже следующего лота):|r")
  add({ color = "|cffffd100", cols = { "Цена", "Выкуп, шт", "Вложения", "Удерж./день", "Прибыль", "ROI", "Дней", "Вердикт" } })
  local shown = 0
  for i, s in ipairs(scenarios) do
    if s.sellSource ~= "none" then
      if shown >= 12 then
        add(string.format("|cffaaaaaa... ещё %d вариантов|r", #scenarios - i + 1))
        break
      end
      local v = s.verdict
      local color = ({ go = "|cffffffff", risky = "|cffffaa00", no = "|cffff6666", unknown = "|cffaaaaaa" })[v.code]
      if s == best then color = "|cff33ff33" end
      local l = s.liq
      local profit = l and not l.fails and l.profit or s.profit
      local roi = l and not l.fails and l.roi or s.roi
      add({ color = color, cols = {
        M(s.sell), tostring(s.qty), M(v.cashNeeded or s.investment),
        v.dailyDefend and M(v.dailyDefend) or "—",
        (l and l.fails) and "—" or M(profit), (l and l.fails) and "—" or pct(roi),
        (l and not l.fails) and string.format("%.1f", l.days) or "—",
        ({ go = "стоит", risky = "риск", no = "нет", unknown = "?" })[v.code],
      } })
      shown = shown + 1
    end
  end
  UI.Render(lines)
  UI.Status(state.lotsSource == "scan" and ("Скан от " .. date("%H:%M:%S", state.scanTime)) or "")
end

-- ---------- окно ----------

local function Build()
  local f = CreateFrame("Frame", "PerekupFrame", UIParent, "BasicFrameTemplateWithInset")
  f:SetSize(680, 600)
  f:SetPoint("CENTER")
  f:SetMovable(true)
  f:EnableMouse(true)
  f:RegisterForDrag("LeftButton")
  f:SetScript("OnDragStart", f.StartMoving)
  f:SetScript("OnDragStop", f.StopMovingOrSizing)
  f:SetClampedToScreen(true)
  f:SetFrameStrata("HIGH")
  tinsert(UISpecialFrames, "PerekupFrame")
  if f.TitleText then f.TitleText:SetText("Перекуп — расчёт выкупа и прибыли") end

  -- иконка-приёмник предмета
  local slot = CreateFrame("Button", nil, f)
  slot:SetSize(36, 36)
  slot:SetPoint("TOPLEFT", 14, -32)
  f.icon = slot:CreateTexture(nil, "ARTWORK")
  f.icon:SetAllPoints()
  f.icon:SetTexture(134400)
  local function takeCursor()
    local kind, id, link = GetCursorInfo()
    if kind == "item" then
      ClearCursor()
      UI.SetItem(link or tostring(id))
    end
  end
  slot:SetScript("OnReceiveDrag", takeCursor)
  slot:SetScript("OnClick", takeCursor)
  slot:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    if state.link then GameTooltip:SetHyperlink(state.link)
    else GameTooltip:SetText("Перетащите сюда предмет") end
    GameTooltip:Show()
  end)
  slot:SetScript("OnLeave", function() GameTooltip:Hide() end)

  Label(f, "Предмет (Shift+клик / ID / название)", 58, -30)
  f.item = Input(f, 58, -44, 300)
  f.item:SetScript("OnEnterPressed", function(self) self:ClearFocus(); UI.SetItem(self:GetText()) end)
  f.item:SetScript("OnEditFocusLost", nil)

  local scanBtn = Button(f, "Скан", 80, function() UI.Scan() end)
  scanBtn:SetPoint("TOPLEFT", 380, -42)
  local pickBtn = Button(f, "Обновить", 90, function()
    if state.itemID then UI.SetItem(state.link or tostring(state.itemID)) else UI.SetItem(f.item:GetText()) end
  end)
  pickBtn:SetPoint("LEFT", scanBtn, "RIGHT", 6, 0)

  -- настройки, ряд 1
  Label(f, "Комиссия АН, %", 14, -74)
  f.cut = Input(f, 14, -88, 70, "Доля, которую аукцион забирает с продажи. Обычно 5%.")
  Label(f, "Депозит за шт", 110, -74)
  f.deposit = Input(f, 110, -88, 100, "Депозит за выставление одной штуки. Возвращается при продаже. Заполняется автоматически, можно поправить.")
  f.deposit:SetScript("OnTextChanged", function(self, user) if user then self.manual = true end end)
  Label(f, "Лимит трат", 236, -74)
  f.budget = Input(f, 236, -88, 100, "Сколько максимум готовы потратить на выкуп. Пусто — всё золото персонажа. Формат: 1500 или 1500з 20с.")
  Label(f, "Мин. ROI, %", 362, -74)
  f.minRoi = Input(f, 362, -88, 60, "Не рекомендовать сделки с доходностью ниже этого процента.")
  Label(f, "Моя цена", 448, -74)
  f.sell = Input(f, 448, -88, 140, "Цена продажи за штуку. После скана аддон подставляет лучшую удерживаемую цену. Впишите свою, чтобы проверить её: аддон выкупит все чужие лоты дешевле и посчитает, сможете ли вы её удержать.")
  f.sell.auto = true
  f.sell:HookScript("OnTextChanged", function(self, user) if user then self.auto = false end end)

  -- ручной режим, ряд 2
  Label(f, "Купить шт (без скана)", 14, -114)
  f.qty = Input(f, 14, -128, 110, "Сколько штук купить, если аукцион не сканировали.")
  Label(f, "по цене (без скана)", 150, -114)
  f.buy = Input(f, 150, -128, 140, "Цена закупки за штуку. Пусто — мин. цена из Auctionator.")
  local suggestBtn = Button(f, "Предложить цену", 130, function()
    f.sell.auto = true
    f.sell:SetText("")
    UI.Recalc()
  end)
  suggestBtn:SetPoint("TOPLEFT", 450, -126)
  local clearBtn = Button(f, "Сбросить скан", 120, function()
    state.lots, state.lotsSource = nil, nil
    UI.Recalc()
  end)
  clearBtn:SetPoint("TOPLEFT", 320, -126)

  -- ликвидность, ряд 3
  Label(f, "Продаж/день", 14, -154)
  f.sales = Input(f, 14, -168, 80, "Сколько штук в день продаётся по обычной цене. Пусто — берётся из TSM (если установлен), ваших сканов или истории Auctionator.")
  Label(f, "Новых лотов/день", 120, -154)
  f.inflow = Input(f, 120, -168, 90, "Сколько штук в день выставляют конкуренты. Их придётся откупать, чтобы держать цену. Пусто — оценка по сканам.")
  Label(f, "Эластичность", 236, -154)
  f.elasticity = Input(f, 236, -168, 70, "Насколько падают продажи при росте цены. 1 — цена x2, продаж /2. 0 — спрос не зависит от цены. 2 — цена x2, продаж /4.")
  Label(f, "Горизонт, дней", 332, -154)
  f.horizon = Input(f, 332, -168, 70, "За сколько дней готовы распродать. Дольше — сценарий не рекомендуется. По нему же стресс-тест.")
  Label(f, "Срок лота, ч", 428, -154)
  f.duration = Input(f, 428, -168, 60, "12, 24 или 48 часов. Влияет на депозит и сколько раз придётся перевыставлять.")
  local resetHist = Button(f, "Сбросить историю", 130, function()
    if state.itemID then Data.ClearSnapshots(state.itemID) end
    UI.Recalc()
  end)
  resetHist:SetPoint("TOPLEFT", 514, -166)

  -- вывод
  local scroll = CreateFrame("ScrollFrame", nil, f, "UIPanelScrollFrameTemplate")
  scroll:SetPoint("TOPLEFT", 14, -200)
  scroll:SetPoint("BOTTOMRIGHT", -32, 30)
  local child = CreateFrame("Frame", nil, scroll)
  child:SetSize(630, 400)
  scroll:SetScrollChild(child)
  f.scrollChild = child
  f.pool = {}

  f.status = f:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
  f.status:SetPoint("BOTTOMLEFT", 16, 10)

  f:SetScript("OnShow", function() UI.Recalc() end)
  f:Hide()
  return f
end

function UI.Init()
  frame = Build()
  frame.cut:SetText(string.format("%g", (db().cut or 0.05) * 100))
  frame.minRoi:SetText(string.format("%g", (db().minRoi or 0) * 100))
  frame.horizon:SetText(tostring(db().horizon or 7))
  if db().spendCap and db().spendCap > 0 then frame.budget:SetText(M(db().spendCap)) end
  local moneyWatch = CreateFrame("Frame")
  moneyWatch:RegisterEvent("PLAYER_MONEY")
  moneyWatch:SetScript("OnEvent", function() UI.Recalc() end)
  frame.elasticity:SetText(tostring(db().elasticity or 1))
  frame.duration:SetText(tostring(db().durationHours or 48))
  frame.duration:HookScript("OnEditFocusLost", function(self)
    db().durationHours = tonumber(self:GetText()) or 48
    if state.itemID and not frame.deposit.manual then
      local dep = Data.DepositPerUnit(state.itemID, UI.DurationIndex())
      frame.deposit:SetText(dep > 0 and M(dep) or "")
      UI.Recalc()
    end
  end)
  if db().lastItem then
    C_Timer.After(1, function() UI.SetItem(db().lastItem) end)
  end
end

function UI.Toggle()
  if frame:IsShown() then frame:Hide() else frame:Show() end
end

function UI.Show() frame:Show() end

-- Shift+клик по предмету, когда поле ввода в фокусе, вставляет ссылку в него.
function UI.HandleInsertLink(link)
  if frame and frame:IsShown() and link and link:find("|Hitem:") then
    for _, eb in ipairs({ frame.item }) do
      if eb:HasFocus() then
        eb:ClearFocus()
        UI.SetItem(link)
        return true
      end
    end
  end
  return false
end
