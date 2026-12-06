-- Perekup: главное окно. Сверху вердикт и главные цифры, ниже вкладки «Подробно», «Варианты цены», «Настройки».
local ADDON, ns = ...
local Calc, Data, Model = ns.Calc, ns.Data, ns.Model
local UI = {}
ns.UI = UI

local M = Calc.FormatMoney
local state = Model.state
local frame
local activeTab = "details"
local ledgerDays = 7

local function db() return PerekupDB end
local function pct(x) return string.format("%.0f%%", (x or 0) * 100) end

-- ---------- мелкие конструкторы ----------

local function Label(parent, text, x, y, template)
  local fs = parent:CreateFontString(nil, "OVERLAY", template or "GameFontNormalSmall")
  fs:SetPoint("TOPLEFT", x, y)
  fs:SetJustifyH("LEFT")
  fs:SetText(text)
  return fs
end

local function Tooltip(widget, text)
  widget:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    GameTooltip:SetText(text, 1, 1, 1, 1, true)
    GameTooltip:Show()
  end)
  widget:SetScript("OnLeave", function() GameTooltip:Hide() end)
end

local function Input(parent, x, y, width, tooltip, onCommit)
  local eb = CreateFrame("EditBox", nil, parent, "InputBoxTemplate")
  eb:SetSize(width, 20)
  eb:SetPoint("TOPLEFT", x + 6, y)
  eb:SetAutoFocus(false)
  eb:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
  eb:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
  eb:SetScript("OnEditFocusLost", function(self)
    if onCommit then onCommit(self:GetText()) end
    UI.Refresh()
  end)
  if tooltip then Tooltip(eb, tooltip) end
  return eb
end

local function Button(parent, text, width, onClick)
  local b = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
  b:SetSize(width, 22)
  b:SetText(text)
  b:SetScript("OnClick", onClick)
  return b
end

local function num(text)
  return tonumber((((text or ""):gsub(",", ".")):gsub("[%%%s]", "")))
end

-- ---------- товар и скан ----------

function UI.SetItem(text)
  local id, link = Data.ResolveItem(text)
  if not id then
    UI.Status("|cffff5555Не удалось найти предмет. Вставьте ссылку (Shift+клик), перетащите предмет или введите ID.|r")
    return
  end
  Model.SetItem(id, link)
  db().lastItem = link or tostring(id)
  UI.Refresh()
  if Data.IsAuctionOpen() and db().autoScan ~= false and not state.lots then UI.Scan() end
end

function UI.Scan()
  if not state.itemID then UI.Status("Сначала выберите предмет"); return end
  UI.Status("Сканирую лоты на аукционе...")
  local id = state.itemID
  Data.ScanAuction(id, function(lots, err)
    if id ~= state.itemID then return end
    if not lots then UI.Status("|cffff5555" .. err .. "|r"); return end
    Model.SetLots(id, lots, "scan")
    UI.Refresh()
  end)
end

-- Результаты поиска, которые аукцион получил сам (игрок выбрал товар в окне аукциона).
function UI.OnAuctionResults(itemID, lots)
  if db().followAuction ~= false and itemID ~= state.itemID then
    local _, link = ((C_Item and C_Item.GetItemInfo) or GetItemInfo)(itemID)
    Model.SetItem(itemID, link)
    db().lastItem = link or tostring(itemID)
  end
  if itemID == state.itemID then
    Model.SetLots(itemID, lots, "auction")
    UI.Refresh()
  end
end

-- Обновить окно не чаще раза в полсекунды (для прогресса долгих задач: полный пересчёт окна дорогой).
local refreshPending = false
function UI.RefreshSoon()
  if refreshPending then return end
  refreshPending = true
  C_Timer.After(0.5, function() refreshPending = false; UI.Refresh() end)
end

function UI.Status(text)
  if frame then frame.status:SetText(text or "") end
end

-- ---------- вывод строк (вкладки «Подробно» и «Варианты») ----------

local COLS = { 0, 84, 150, 228, 314, 400, 448, 496 }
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

local function rowButton(i)
  local b = frame.rowPool[i]
  if not b then
    b = CreateFrame("Button", nil, frame.scrollChild)
    b:SetHeight(LINE_H)
    local hl = b:CreateTexture(nil, "HIGHLIGHT")
    hl:SetAllPoints()
    hl:SetColorTexture(1, 1, 1, 0.12)
    if b.RegisterForClicks then b:RegisterForClicks("LeftButtonUp", "RightButtonUp") end
    frame.rowPool[i] = b
  end
  b:Show()
  return b
end

function UI.Render(lines)
  local used, usedRows, y = 0, 0, -2
  local width = frame.scrollChild:GetWidth() - 4
  for _, line in ipairs(lines) do
    if type(line) == "table" then
      local xs = line.x or COLS
      for c, text in ipairs(line.cols) do
        used = used + 1
        local fs = fontString(used)
        fs:ClearAllPoints()
        fs:SetPoint("TOPLEFT", 2 + xs[c], y)
        fs:SetWidth(0)
        fs:SetText((line.color or "") .. text .. "|r")
      end
      if line.onClick then
        usedRows = usedRows + 1
        local b = rowButton(usedRows)
        b:ClearAllPoints()
        b:SetPoint("TOPLEFT", 0, y + 1)
        b:SetPoint("RIGHT", frame.scrollChild, "RIGHT", 0, 0)
        b:SetScript("OnClick", line.onClick)
        b:SetScript("OnEnter", line.tooltip and function(self)
          GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
          GameTooltip:SetText(line.tooltip, 1, 1, 1, 1, true)
          GameTooltip:Show()
        end or nil)
        b:SetScript("OnLeave", function() GameTooltip:Hide() end)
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
  for i = usedRows + 1, #frame.rowPool do frame.rowPool[i]:Hide() end
  frame.scrollChild:SetHeight(-y + 10)
end

local function detailLines(r)
  local lines = {}
  local function add(s) lines[#lines + 1] = s end
  -- открыт из списка «Ниже торговца»: только расчёт по скану, без прогнозов перепродажи
  local vv = Model.VendorView()
  if vv then
    add(string.format("|cffffd100Сдать торговцу.|r Торговец платит |cffffffff%s|r за шт (цена продажи из подсказки предмета).", M(vv.vendor)))
    if not vv.scanned then
      add("Просканируйте товар на аукционе, чтобы увидеть лоты дешевле.")
    elseif vv.qty > 0 then
      add(string.format("Дешевле торговца сейчас: |cffffffff%d шт|r в %d лот(ах), самый дешёвый по %s.", vv.qty, vv.lots, M(vv.best)))
      add(string.format("Выкупить: |cffffffff%s|r", M(vv.cost)))
      add(string.format("Торговец заплатит: |cffffffff%s|r", M(vv.payout)))
      add(string.format("Выгода: |cff33ff33%s|r", M(vv.profit)))
      add("Купите кнопкой «Выкупить» (берутся только лоты строго дешевле цены торговца) и продайте всё NPC.")
    else
      add(string.format("|cffffaa00Лотов дешевле %s на аукционе сейчас нет.|r Самая дешёвая цена: %s.", M(vv.vendor),
        (state.lots and state.lots[1]) and M(state.lots[1].price) or "—"))
    end
    if r.ownQty and r.ownQty > 0 then add(string.format("Ваши лоты (%d шт) не считаются.", r.ownQty)) end
    if state.scanTime then add(string.format("|cffaaaaaaСкан в %s.|r", date("%H:%M:%S", state.scanTime))) end
    return lines
  end
  if r.hasAuctionator then
    add(string.format("Auctionator: мин. цена |cffffffff%s|r%s, медиана за %d дн. |cffffffff%s|r",
      r.aPrice and M(r.aPrice) or "нет данных",
      r.age and (" (" .. (r.age == 0 and "сегодня" or (r.age .. " дн. назад")) .. ")") or "",
      r.historyDays, r.median and M(r.median) or "—"))
  else
    add("|cffaaaaaaAuctionator не найден: цены только из скана аукциона или вручную.|r")
  end
  if r.lotsSource == "manual" then
    add("Ручной режим (без скана): количество и цена из «Настроек».")
  else
    add(string.format("Лоты: %d шт на %d ценовых уровнях, от %s до %s", r.total, #r.levels,
      M(r.levels[1].price), M(r.levels[#r.levels].price)))
  end
  if r.V0 then
    add(string.format("Продаётся: %.1f шт/день по %s%s%s", r.V0, M(r.refPrice),
      r.salesSource and (" (" .. r.salesSource .. ")") or "",
      r.salesFactor and string.format(", с поправкой x%.2f по вашим %d сделкам", r.salesFactor, r.salesN) or ""))
    if r.inflowUnknown then
      add("|cffffaa00Новые лоты конкурентов: неизвестно.|r Кликните товар на аукционе ещё раз минут через 5-10 (лучше через несколько часов) или сделайте полный скан Auctionator на следующий день.")
    else
      local fl = r.flow
      if fl and not PerekupDB.inflowPerDay then
        add(string.format("Конкуренты выставляют: %.1f шт/день (%s). Относительно самой дешёвой цены на тот момент:", fl.added, r.inflowSource or ""))
        add(string.format("  подрезают (ниже неё, при удержании их откупать): %.1f шт/день, в среднем на %.1f%% дешевле", r.W, r.depth * 100))
        add(string.format("  встают рядом (ровно по ней, делят с вами покупателей): %.1f шт/день%s", r.M,
          PerekupDB.matchPerDay and " (вручную)" or ""))
        add(string.format("  дороже (не мешают, пока висят ваши): %.1f шт/день", fl.above))
      else
        add(string.format("Подрезают (при удержании их откупать): %.1f шт/день%s", r.W, r.inflowSource and (" (" .. r.inflowSource .. ")") or ""))
        if r.matchKnown then
          add(string.format("  встают рядом с вашей ценой: %.1f шт/день%s", r.M, PerekupDB.matchPerDay and " (вручную)" or ""))
        end
      end
    end
  else
    add("|cffffaa00Продажи в день неизвестны:|r впишите их в «Настройках» или сканируйте товар несколько раз с перерывом.")
  end
  add(string.format("Бюджет: %s%s", r.budget and M(r.budget) or "без ограничения",
    (r.money and r.cap and r.cap > 0 and r.cap < r.money) and (" (лимит трат; у персонажа " .. M(r.money) .. ")")
    or (r.money and " (всё золото персонажа)" or "")))
  if r.avail then add(string.format("Обычно на аукционе висит ~%d шт (по истории Auctionator)", r.avail)) end
  if r.ownQty > 0 and r.ownMin and r.levels[1] and r.levels[1].price < r.ownMin then
    add(string.format("|cffff8800Вас подрезали:|r самая дешёвая чужая %s, ваши по %s. Кнопки внизу: «Снять мой лот» и «Перевыставить» по %s.",
      M(r.levels[1].price), M(r.ownMin), M(math.max(1, r.levels[1].price - 1))))
  end
  if r.ownQty > 0 then
    add(string.format("|cff66ccffВаши лоты на аукционе: %d шт%s.|r Их не выкупаем, они продаются вместе с выкупленными по выбранной цене. " ..
      "Их стоимость: %s за шт (%s).", r.ownQty, r.ownMin and (", от " .. M(r.ownMin)) or "", M(r.ownCost),
      r.ownCostManual and "из настроек" or "сколько выручили бы по обычной цене; свою можно задать в «Настройках»"))
  end

  if r.s then
    local s, l, v = r.s, r.l, r.v
    if #v.reasons > 0 or (r.suggested and r.sug) then
      add("")
      add("|cffffd100Почему такой вердикт:|r")
      for _, reason in ipairs(v.reasons) do add("  - " .. reason) end
      if r.suggested and r.sug then add("  - цена подобрана: " .. r.sug.reason) end
    end
    add("")
    add(string.format("Выкупить сейчас: %d шт дешевле %s на %s (средняя %s)", s.qty, M(r.sell), M(s.cost), M(s.avgBuy)))
    if s.ownQty > 0 then
      add(string.format("Продавать всего: %d шт (%d выкупленных + %d ваших)%s", s.sellQty, s.qty, s.ownQty,
        (r.ownMin and r.ownMin ~= r.sell) and (" — переставьте свои лоты на " .. M(r.sell)) or ""))
    end
    add(string.format("Депозит за выставление: %s (вернётся при продаже)", M(s.deposit)))
    if s.equalQty > 0 then
      add(string.format("По этой же цене висит %d шт конкурентов: не выкупаем, они делят с вами покупателей, распродажа из-за них дольше. " ..
        "Забрать их можно, включив в «Настройках» «Выкупать и лоты по моей цене» (минус 5%% комиссии на каждой).", s.equalQty))
    end
    if l and l.forecast then
      add(string.format("Прогноз: выставляете по %s, самую низкую цену подрезают ~%.1f%% в день%s%s; " ..
        "конкуренты добавляют ~%.1f шт/день; свои лоты перевыставляете по самой низкой цене раз в 12 ч.",
        M(r.sell), (l.decayPerDay or 0) * 100, r.decaySource and (" (" .. r.decaySource .. ")") or "",
        (r.floorPrice and r.sell > r.floorPrice) and (", пока не вернётся к цене до выкупа " .. M(r.floorPrice)) or ", но ниже неё не опустится", l.inflowPerDay))
      if r.decayUnknown then
        add("|cffffaa00Скорость падения цены неизвестна:|r нет сканов и истории цен. Впишите её в «Настройках» («Падение, %/день») или кликните товар на аукционе несколько раз с перерывом.")
      end
      local parts = {}
      for _, pt in ipairs(l.path) do
        if pt.day > 0 then parts[#parts + 1] = string.format("%d дн.: %s, осталось %d шт", pt.day, M(pt.price), math.floor(pt.left + 0.5)) end
      end
      if #parts > 0 then add("Цена ваших лотов и остаток: " .. table.concat(parts, "; ")) end
      if l.fails then
        add(string.format("|cffffaa00За 60 дней всё не продастся:|r останется ~%d шт, в прибыли они слиты по %s.", l.left, M(r.refPrice)))
      else
        add(string.format("Продастся за ~%.1f дн. (~%.1f шт/день), средняя цена продажи %s", l.days, l.ownSalesPerDay or 0, M(l.avgPrice)))
      end
      add(string.format("Сгорит депозитов на перевыставлениях: ~%s", M(l.lostDeposit)))
      add(string.format("Прибыль: %s%s, ROI %s", M(l.profit),
        l.profitPerDay and string.format(" (%s в день)", M(l.profitPerDay)) or "", pct(l.roi)))
      add(string.format("Если через %d дн. слить остаток по рынку того дня: %s", l.horizon, M(l.stressProfit)))
      add(string.format("Если сразу слить всё по %s: %s", M(r.refPrice), M(l.crashProfit)))
    elseif l and not l.fails then
      add(string.format("Удержание цены: ~%s в день (~%.1f шт/день), за %.1f дн. — %s",
        M(v.dailyDefend), l.inflowPerDay, l.days, M(l.defendCost)))
      if (l.matchPerDay or 0) > 0 or s.equalQty > 0 then
        add(string.format("Продажи по этой цене: ~%.1f шт/день, из них ваших ~%.1f (остальное забирают конкуренты по той же цене), приход ~%s в день",
          l.salesPerDay, l.ownSalesPerDay or l.salesPerDay, M(v.dailyIncome)))
      else
        add(string.format("Продажи по этой цене: ~%.1f шт/день, приход ~%s в день", l.salesPerDay, M(v.dailyIncome)))
      end
      add(string.format("Сгорит депозитов на перевыставлениях: ~%s", M(l.lostDeposit)))
      add(string.format("Прибыль: %s за ~%.1f дн. (%s в день), ROI %s", M(l.profit), l.days, M(l.profitPerDay), pct(l.roi)))
      add(string.format("Если через %d дн. сдаться и слить остаток по %s: %s", l.horizon, M(r.refPrice), M(l.stressProfit)))
      add(string.format("Если сразу слить всё по %s: %s", M(r.refPrice), M(l.crashProfit)))
    elseif l and l.fails then
      add(string.format("Если всё же держать %d дн. и потом слить остаток: %s", l.horizon, M(l.stressProfit)))
    else
      add(string.format("Без учёта удержания: выручка %s - комиссия %s, прибыль %s, ROI %s",
        M(s.gross), M(s.fee), M(s.profit), pct(s.roi)))
    end
    add(string.format("Безубыточность выкупа: %s за шт", M(s.breakEven)))
    if v.code ~= "go" then
      if v.maxHoldPrice and v.maxHoldPrice > 0 then
        add(string.format("|cffffd100Удержание реально при цене не выше ~%s|r", M(v.maxHoldPrice)))
      elseif v.maxHoldPrice == 0 then
        add("|cffffd100Удержание нереально при любой цене:|r конкуренты выставляют больше, чем рынок покупает.")
      end
      if v.cashNeeded and r.budget and v.cashNeeded > r.budget then
        add(string.format("|cffffd100Нужен бюджет:|r %s (не хватает %s)", M(v.cashNeeded), M(v.cashNeeded - r.budget)))
      end
      if not r.suggested and r.sug then
        add(string.format("|cffffd100Аддон предложил бы:|r %s — %s", M(r.sug.price), r.sug.reason))
      end
    end
  end
  return lines
end

local function variantLines(r)
  local lines = {}
  local function add(s) lines[#lines + 1] = s end
  add("|cffaaaaaaВыкупаем всё дешевле и ставим на 1м ниже следующего лота. Любую цену можно проверить в поле «Моя цена».|r")
  local fc = not r.holdMode
  add({ color = "|cffffd100", cols = { "Цена", "Выкуп, шт", "Вложения", fc and "Ср. продажа" or "Удерж./день", "Прибыль", "ROI", "Дней", "Вердикт" } })
  local shown = 0
  for i, s in ipairs(r.scenarios or {}) do
    if s.sellSource ~= "none" then
      if shown >= 30 then add(string.format("|cffaaaaaa... ещё %d вариантов|r", #r.scenarios - i + 1)); break end
      local v, l = s.verdict, s.liq
      local color = ({ go = "|cffffffff", risky = "|cffffaa00", no = "|cffff6666", unknown = "|cffaaaaaa" })[v.code]
      local held = l and not l.fails
      local fcl = l and l.forecast
      add({ color = color, cols = {
        M(s.sell), tostring(s.qty), M(v.cashNeeded or s.investment),
        fcl and M(l.avgPrice) or (v.dailyDefend and M(v.dailyDefend) or "—"),
        fcl and M(l.profit) or ((l and l.fails) and (M(l.stressProfit) .. "*") or M(held and l.profit or s.profit)),
        fcl and pct(l.roi) or ((l and l.fails) and "—" or pct(held and l.roi or s.roi)),
        fcl and (l.days and string.format("%.1f", l.days) or "60+") or (held and string.format("%.1f", l.days) or "—"),
        ({ go = "стоит", risky = "риск", no = "нет", unknown = "?" })[v.code],
      } })
      shown = shown + 1
    end
  end
  if shown == 0 then add("Вариантов нет: на рынке один ценовой уровень.") end
  add("")
  if fc then
    add("|cffaaaaaaПрибыль по прогнозу: цену подрезают, вы раз в 12 ч опускаетесь до самой низкой. «Ср. продажа» — средняя цена, " ..
      "по которой реально уйдёт товар. «60+» — за 60 дней не продастся, остаток слит по обычной цене.|r")
  else
    add("|cffaaaaaa* цену не удержать (новых лотов дешевле неё приходит не меньше, чем продаётся): прибыль, если держать " ..
      (PerekupDB.horizon or 7) .. " дн. и слить остаток по обычной цене.|r")
  end
  return lines
end

local IDEA_X = { 0, 190, 262, 334, 392, 464, 550 }
local requested = {}

local VENDOR_X = { 0, 210, 290, 370, 430, 520, 590 }

local function vendorLines()
  local lines = {}
  local function add(s) lines[#lines + 1] = s end
  local V = ns.Vendor
  add("|cffaaaaaaТолько товары, у которых в последнем скане цена выкупа на аукционе строго ниже цены, по которой их покупает торговец " ..
    "(цена продажи из подсказки предмета). Купить и сразу сдать NPC: без комиссии и депозита. " ..
    "«Полный скан АН» смотрит все лоты аукциона (сервер разрешает раз в 15 мин). Без него берётся последний скан Auctionator: " ..
    "там известна только минимальная цена, поэтому количество уточняется сканом каждого товара. Клик по строке — открыть товар и выкупить. " ..
    string.format("После полного скана показываются товары с выгодой от %s.|r", M(PerekupDB.vendorMinProfit or 100)))
  if V.running or V.progress then add(V.progress or "Ищу..."); return lines end
  if V.check.running then add(string.format("|cff66ccffПроверяю сканом: %d из %d...|r", V.check.done, V.check.total)) end
  if #V.list == 0 then
    add(V.time and "Лотов дешевле торговца не нашлось." or "Нажмите «Полный скан АН» при открытом аукционе (или сделайте полный скан в Auctionator).")
    return lines
  end
  add(string.format("|cffaaaaaaОбновлено в %s (%s).|r", date("%H:%M", V.time),
    ({ full = "полный скан аукциона", auctionator = "последний скан Auctionator" })[V.source] or ""))
  add({ color = "|cffffd100", x = VENDOR_X, cols = { "Товар", "Торговец", "Дешевле от", "Шт", "Выкуп", "Выгода", "" } })
  for i, d in ipairs(V.list) do
    if i > 80 then add(string.format("|cffaaaaaa... ещё %d товаров|r", #V.list - 80)); break end
    local name = ((C_Item and C_Item.GetItemInfo) or GetItemInfo)(d.itemID)
    add({ color = d.checked and "|cff33ff33" or (d.rough and "|cffaaaaaa" or "|cffffffff"), x = VENDOR_X, cols = {
      name or ("item:" .. d.itemID), M(d.vendor), M(d.best), d.rough and "?" or tostring(d.qty), d.rough and "?" or M(d.cost),
      d.rough and (M(d.vendor - d.best) .. "/шт") or M(d.profit), d.checked and "скан" or "",
    },
      tooltip = d.rough and string.format("В последнем скане Auctionator самая дешёвая цена %s, торговец платит %s. Сколько штук дешевле — " ..
        "покажет «Проверить сканом» или клик по строке.", M(d.best), M(d.vendor))
        or string.format("%d лотов дешевле %s. %s Клик — открыть товар и выкупить.", d.lots, M(d.vendor),
        d.checked and ("Проверено сканом в " .. date("%H:%M", d.checked) .. ".") or "Из полного скана: лоты могли уже купить."),
      onClick = function() ns.Vendor.Open(d) end,
    })
  end
  return lines
end

local function ideaLines()
  if PerekupDB.ideasMode == "vendor" then return vendorLines() end
  local lines = {}
  local function add(s) lines[#lines + 1] = s end
  local I = ns.Ideas
  add("|cffaaaaaaОтбор по дневной истории Auctionator. Она не видит, сколько конкурентов встаёт по вашей цене, поэтому такие товары " ..
    "помечены «проверить», а не «стоит». Клик по строке и скан на аукционе — точный расчёт, строка получит вердикт «(скан)». " ..
    "Товары, которые вы сканировали несколько раз, считаются по сканам и могут получить «стоит». " ..
    string.format("Фильтры (вкладка «Настройки», раздел «Идеи»): продаж от %s шт/день, лежит от %d шт%s%s%s%s, мин. ROI %s.|r",
      tostring(PerekupDB.ideaMinSales or 2), PerekupDB.ideaMinQty or 3,
      PerekupDB.ideaMinProfit and (", прибыль от " .. M(PerekupDB.ideaMinProfit)) or "",
      PerekupDB.ideaMaxCost and (", вложение до " .. M(PerekupDB.ideaMaxCost)) or "",
      PerekupDB.ideaMaxDays and (", распродать за " .. PerekupDB.ideaMaxDays .. " дн.") or "",
      PerekupDB.ideaOnlyGo and ", только «стоит»" or "", pct(PerekupDB.minRoi or 0)))
  if I.running then
    add(string.format("Проверяю базу Auctionator: %d из %d...", I.checked, I.total))
    return lines
  end
  if #I.list == 0 then
    add(I.time and "Перспективных товаров не нашлось при текущих фильтрах. Ослабьте их в «Настройках» и нажмите «Найти идеи»."
      or "Сделайте полный скан в Auctionator — список появится сам. Или нажмите «Найти идеи».")
    return lines
  end
  add(string.format("|cffaaaaaaОбновлено в %s, проверено %d товаров.|r", date("%H:%M", I.time), I.checked))
  local ck = I.check
  if ck.running then
    add(string.format("|cff66ccffПроверяю сканом: %d из %d...|r", ck.done, ck.total))
  elseif ck.nextRun then
    add(string.format("|cffaaaaaaСледующая проверка сканом в %s.|r", date("%H:%M", ck.nextRun)))
  else
    add("|cffaaaaaaОткройте аукцион и нажмите «Проверить все»: каждый товар будет просканирован, строки получат точный вердикт.|r")
  end
  add({ color = "|cffffd100", x = IDEA_X, cols = { "Товар", "Сейчас", "Обычно", "Прод./д", "Продавать", "Прибыль~", "Вердикт" } })
  for _, it in ipairs(I.list) do
    local name, link = ((C_Item and C_Item.GetItemInfo) or GetItemInfo)(it.itemID)
    if not name and not requested[it.itemID] and C_Item and C_Item.RequestLoadItemDataByID then
      requested[it.itemID] = true
      C_Item.RequestLoadItemDataByID(it.itemID)
    end
    local c = it.checked
    local verdict = c and c.verdict or it.verdict
    local color = ({ go = "|cffffffff", check = "|cffdddddd", risky = "|cffffaa00" })[verdict] or "|cffaaaaaa"
    local vtext = ({ go = "стоит", check = "проверить", risky = "риск", unknown = "?", no = "нет" })[verdict] or ""
    if c then vtext = vtext .. " (скан)" end
    add({ color = color, x = IDEA_X, cols = {
      name or ("item:" .. it.itemID), M(c and c.current or it.current), M(c and c.median or it.median),
      string.format("%.1f", c and c.salesPerDay or it.salesPerDay),
      M(c and c.price or it.price), M(c and c.profit or it.profit), vtext,
    },
      tooltip = (c and string.format("Проверено сканом в %s: все цифры строки — из «Подробно» (выкуп %d шт за %s, ROI %s%s). %s",
        c.time and date("%H:%M", c.time) or "?", c.qty or 0, M(c.cost or 0), pct(c.roi or 0),
        c.days and string.format(", распродажа ~%.1f дн.", c.days) or "", c.reason and ("Причина: " .. c.reason .. ". ") or "") or "") ..
        (it.rough and not c and "Оценка только по истории Auctionator: не видно, сколько конкурентов встаёт по вашей цене. Нажмите, чтобы проверить сканом. " or "") ..
        string.format("Сейчас на аукционе ~%d шт, выкуп ~ %s. Продаж %.1f/день, новых лотов ~ %.1f/день%s. Клик — открыть подробный расчёт.",
        it.qty, M(it.cost), it.salesPerDay, it.inflowPerDay or 0,
        (it.matchPerDay or 0) > 0 and string.format(", по вашей цене ~ %.1f/день", it.matchPerDay) or ""),
      onClick = function()
        activeTab = "details"
        UI.SetItem(link or tostring(it.itemID))
      end,
    })
  end
  return lines
end

local WATCH_X = { 0, 200, 290, 380, 470, 550 }

local function watchLines()
  local lines = {}
  local function add(s) lines[#lines + 1] = s end
  add("|cffaaaaaaВаши товары с целевой ценой. Аддон сообщит в чат, на экран и звуком, если на аукционе появится дешевле цели, " ..
    "если подрежут ваши лоты или товар из «Идей» резко подешевеет. Товары проверяются при каждом скане, кнопкой «Проверить список» " ..
    "и вместе с «Проверить все» в «Идеях» (в том числе каждые 15 мин). Добавить: откройте товар, впишите цель внизу и нажмите " ..
    "«Добавить текущий». Клик по строке — открыть товар, правый клик — убрать.|r")
  local items = ns.Watch.Items()
  if #items == 0 then add("Список пуст."); return lines end
  add({ color = "|cffffd100", x = WATCH_X, cols = { "Товар", "Цель", "Мин. сейчас", "Ваши лоты", "Проверено", "" } })
  for _, w in ipairs(items) do
    local l = w.last
    local hit = l and l.min and w.target and l.min < w.target
    local cut = l and l.min and l.ownMin and (l.ownQty or 0) > 0 and l.min < l.ownMin
    local color = hit and "|cff33ff33" or (cut and "|cffffaa00" or "|cffffffff")
    add({ color = color, x = WATCH_X, cols = {
      w.name, w.target and M(w.target) or "—", (l and l.min) and M(l.min) or "—",
      (l and (l.ownQty or 0) > 0) and string.format("%d по %s", l.ownQty, M(l.ownMin or 0)) or "—",
      l and date("%H:%M", l.t) or "—", hit and "дешевле цели" or (cut and "подрезали" or ""),
    },
      tooltip = "Клик — открыть в «Подробно». Правый клик — убрать из наблюдения.",
      onClick = function(_, button)
        if button == "RightButton" then ns.Watch.Remove(w.itemID); return end
        activeTab = "details"
        UI.SetItem(tostring(w.itemID))
      end,
    })
  end
  return lines
end

local CRAFT_X = { 0, 220, 300, 380, 460, 520, 580 }

local function craftLines()
  local lines = {}
  local function add(s) lines[#lines + 1] = s end
  local C = ns.Craft
  add("|cffaaaaaaВыгода крафта: себестоимость — цены реагентов в Auctionator (покупаемых у торговца — цена торговца, если известна), " ..
    "продажа — цена результата минус комиссия. Откройте окно профессии — рецепты прочитаются и запомнятся. Цены обновляются " ..
    "после скана Auctionator или кнопкой «Пересчитать». Клик по строке — открыть результат в «Подробно».|r")
  if #C.list == 0 then add("Рецептов пока нет: откройте окно профессии."); return lines end
  add({ color = "|cffffd100", x = CRAFT_X, cols = { "Рецепт", "Себест.", "Продажа", "Прибыль", "Маржа", "Прод./д", "" } })
  for i, c in ipairs(C.list) do
    if i > 60 then add(string.format("|cffaaaaaa... ещё %d рецептов|r", #C.list - 60)); break end
    local partial = #c.missing > 0
    local color = partial and "|cffaaaaaa" or (c.profit > 0 and "|cff33ff33" or "|cffff6666")
    add({ color = color, x = CRAFT_X, cols = {
      (c.name or ("item:" .. c.output)) .. ((c.qty or 1) ~= 1 and string.format(" x%g", c.qty) or ""),
      M(c.cost) .. (partial and "+?" or ""), M(c.sale), M(c.profit),
      c.margin and pct(c.margin) or "—", c.salesPerDay and string.format("%.1f", c.salesPerDay) or "—", partial and "нет цен" or "",
    },
      tooltip = partial and string.format("Нет цены для %d реагентов — себестоимость неполная (покупаются у торговца или нет в базе Auctionator).", #c.missing)
        or string.format("Цена результата %s за шт. Клик — открыть в «Подробно».", M(c.outPrice)),
      onClick = function() activeTab = "details"; UI.SetItem(tostring(c.output)) end,
    })
  end
  return lines
end

local LEDGER_X = { 0, 170, 236, 316, 382, 462, 546 }
local ACC_X = { 0, 190, 280, 370, 470, 540 }

local function ledgerLines()
  local lines = {}
  local function add(s) lines[#lines + 1] = s end
  local sum = ns.Ledger.Summary(ledgerDays or nil)
  local t = sum.total
  local period = ({ [1] = "за сутки", [7] = "за 7 дней", [30] = "за 30 дней" })[ledgerDays] or "за всё время"
  add(string.format("|cffffd100Прибыль по проданному %s:|r %s%s|r", period,
    t.realized >= 0 and "|cff33ff33" or "|cffff6666", M(t.realized)))
  add(string.format("Потрачено на выкуп %s (%d шт), депозиты %s, получено с продаж %s (%d шт)",
    M(t.spent), t.bought, M(t.deposits), M(t.income), t.sold))
  add(string.format("Ещё не продано: %d шт на %s по закупке. Деньги сейчас: %s",
    t.bought - t.sold > 0 and (t.bought - t.sold) or 0, M(t.stockValue), M(t.profit)))
  add("")
  if #sum.order == 0 then
    add("Пока пусто. Аддон записывает покупки товара, открытого в окне Перекупа, и всё по отслеживаемым товарам: " ..
      "выкуп, депозиты при выставлении и продажи. Продажи записываются, когда вы открываете почту с письмами «Аукцион: продано».")
  else
    add({ color = "|cffffd100", x = LEDGER_X, cols = { "Товар", "Куплено", "Потрачено", "Продано", "Получено", "В запасе", "Прибыль" } })
    for _, it in ipairs(sum.order) do
      add({ color = it.realized >= 0 and "|cffffffff" or "|cffff8888", x = LEDGER_X, cols = {
        it.name or ("item:" .. it.itemID), tostring(it.bought), M(it.spent), tostring(it.sold), M(it.income),
        it.stock .. " шт", M(it.realized),
      },
        tooltip = string.format("Средняя закупка %s, депозиты %s. В запасе на %s. Клик — открыть товар.",
          M(it.avgBuy), M(it.deposits), M(it.stockValue)),
        onClick = function() activeTab = "details"; UI.SetItem(tostring(it.itemID)) end,
      })
    end
  end
  -- точность прогноза: сравнение с реальными продажами
  local acc, cal = ns.Ledger.Accuracy()
  if #acc > 0 then
    add("")
    add("|cffffd100Точность прогноза|r (прогноз в момент выкупа против продаж с почты):")
    add({ color = "|cffffd100", x = ACC_X, cols = { "Товар", "Цена: прогноз", "факт", "Шт/день: прогноз", "факт", "Продано" } })
    for i, x in ipairs(acc) do
      if i > 15 then break end
      local f, a = x.f, x.a
      add({ color = a.enough and "|cffffffff" or "|cffaaaaaa", x = ACC_X, cols = {
        x.name, M(f.predUnitNet or 0), M(math.floor(a.unitNet + 0.5)),
        f.predPerDay and string.format("%.1f", f.predPerDay) or "—", string.format("%.1f", a.perDay),
        string.format("%d из %d%s", a.sold, f.qty or 0, a.done and "" or "…"),
      },
        tooltip = string.format("Выкуп %s. Прогноз прибыли %s. Цена — чистыми за штуку (после комиссии).%s",
          date("%d.%m %H:%M", f.t), M(f.predProfit or 0), a.enough and "" or " Пока мало продаж для поправки."),
        onClick = function() activeTab = "details"; UI.SetItem(tostring(x.itemID)) end,
      })
    end
    if cal.salesFactor then
      add(string.format("Продажи по вашим %d сделкам идут в %.2f раза от прогноза — аддон %s оценку продаж на эту поправку%s.",
        cal.salesN, cal.salesFactor, PerekupDB.calibrate ~= false and "умножает" or "мог бы умножать (выключено в «Настройках»)",
        cal.priceFactor and string.format("; цена продажи — %.0f%% от прогноза", cal.priceFactor * 100) or ""))
    else
      add(string.format("|cffaaaaaaДля поправки нужно хотя бы 3 партии, где продано от 5 шт (сейчас %d).|r", cal.salesN or 0))
    end
  end
  add("")
  add("|cffaaaaaaПрибыль по проданному = получено с почты - закупка проданных штук по средней цене - депозиты. " ..
    "«Деньги сейчас» = получено - всё потраченное: станет плюсом, когда распродадите запас. " ..
    "Продажи записываются, когда вы открываете почту в игре.|r")
  return lines
end

-- ---------- обновление окна ----------

local function setKpi(i, label, value)
  local k = frame.kpis[i]
  k.label:SetText(label)
  k.value:SetText(value or "—")
end

function UI.Refresh()
  if ns.AHPanel then ns.AHPanel.Refresh() end
  if not frame or not frame:IsShown() then return end
  local r = Model.Compute()

  frame.item:SetText(state.link or (state.itemID and tostring(state.itemID)) or "")
  local icon = state.itemID and ((C_Item and C_Item.GetItemIconByID) or GetItemIcon)(state.itemID)
  frame.icon:SetTexture(icon or 134400)
  if not frame.sell:HasFocus() then frame.sell:SetText(r.sell and M(r.sell) or "") end

  -- вердикт
  local code = r.v and r.v.code
  if r.status == "noitem" then
    frame.verdict:SetText("Выберите товар")
    frame.verdict:SetTextColor(1, 0.82, 0)
    frame.priceLine:SetText("Перетащите предмет на иконку, вставьте ссылку или выберите товар в аукционе.")
    frame.reason:SetText("")
  elseif r.status == "nodata" then
    frame.verdict:SetText("Нужен скан")
    frame.verdict:SetTextColor(1, 0.82, 0)
    frame.priceLine:SetText("Откройте аукцион и нажмите «Скан» или выберите товар в окне аукциона.")
    frame.reason:SetText("Без аукциона: впишите количество и цену закупки в «Настройках».")
  elseif r.status == "empty" then
    frame.verdict:SetText("Лотов нет")
    frame.verdict:SetTextColor(0.67, 0.67, 0.67)
    frame.priceLine:SetText("На аукционе нет чужих лотов этого товара.")
    frame.reason:SetText("")
  elseif not code then
    frame.verdict:SetText(Model.VerdictText.no)
    frame.verdict:SetTextColor(unpack(Model.VerdictColor.no))
    frame.priceLine:SetText("Выгодной цены не найдено")
    frame.reason:SetText(Model.ShortReason(r))
  else
    frame.verdict:SetText(Model.VerdictText[code])
    frame.verdict:SetTextColor(unpack(Model.VerdictColor[code]))
    frame.priceLine:SetText(string.format("Цена |cffffffff%s|r — %s", M(r.sell),
      (r.suggested and r.sug and r.sug.noGood) and ((r.sug.profit or 0) > 0 and "прибыльная, но не проходит ваши условия" or "наименее убыточная, выгодной нет")
      or (r.suggested and "предложена аддоном" or "ваша")))
    frame.reason:SetText(Model.ShortReason(r))
  end
  frame.suggestBtn:SetEnabled(state.manualSell ~= nil)
  if ns.Buy then
    frame.buyBtn:SetText(ns.Buy.ButtonText(r))
    frame.buyBtn:SetEnabled(Data.IsAuctionOpen() and ns.Buy.stage ~= "waiting" and ns.Buy.stage ~= "buying")
  end

  -- главные цифры
  local vv = Model.VendorView()
  if vv then
    if not vv.scanned then
      frame.verdict:SetText("Нужен скан")
      frame.verdict:SetTextColor(1, 0.82, 0)
    elseif vv.qty > 0 then
      frame.verdict:SetText("СДАТЬ ТОРГОВЦУ")
      frame.verdict:SetTextColor(0.2, 1, 0.2)
    else
      frame.verdict:SetText("Дешевле торговца нет")
      frame.verdict:SetTextColor(0.67, 0.67, 0.67)
    end
    frame.priceLine:SetText(string.format("Торговец платит |cffffffff%s|r за шт", M(vv.vendor)))
    frame.reason:SetText(vv.scanned and vv.qty > 0 and "Покупаются только лоты строго дешевле цены торговца." or "")
    setKpi(1, "Дешевле торговца", vv.scanned and (vv.qty .. " шт") or nil)
    setKpi(2, "Торговец за шт", M(vv.vendor))
    setKpi(3, "Выкупить за", vv.scanned and M(vv.cost) or nil)
    setKpi(4, "Торговец заплатит", vv.scanned and M(vv.payout) or nil)
    setKpi(5, "Выгода", vv.scanned and M(vv.profit) or nil)
  elseif r.s then
    setKpi(1, "Выкупить сейчас", string.format("%d шт за %s", r.s.qty, M(r.s.cost)))
    if r.l and r.l.forecast then
      setKpi(2, "Ср. цена продажи", M(r.l.avgPrice))
    else
      setKpi(2, "Удержание в день", r.v.dailyDefend and M(r.v.dailyDefend) or "—")
    end
    setKpi(3, "Нужно всего", M(r.v.cashNeeded or r.s.investment))
    setKpi(4, r.dumped and "Прибыль, если слить" or "Прибыль", M(r.profit))
    setKpi(5, "Срок и ROI", r.days and string.format("%.1f дн, %s", r.days, pct(r.roi))
      or ((r.l and r.l.forecast) and ("60+ дн, " .. pct(r.roi)) or pct(r.roi)))
  else
    setKpi(1, "Выкупить сейчас"); setKpi(2, r.holdMode and "Удержание в день" or "Ср. цена продажи"); setKpi(3, "Нужно всего")
    setKpi(4, "Прибыль"); setKpi(5, "Срок и ROI")
  end

  -- вкладки
  for name, b in pairs(frame.tabs) do
    if name == activeTab then b:LockHighlight() else b:UnlockHighlight() end
  end
  frame.settings:SetShown(activeTab == "settings")
  frame.scroll:SetShown(activeTab ~= "settings")
  if activeTab == "details" then
    UI.Render((r.status == "ok" or vv) and detailLines(r) or { "Здесь появится разбор расчёта после скана." })
  elseif activeTab == "variants" then
    UI.Render(r.status == "ok" and variantLines(r) or { "Здесь появятся варианты цены после скана." })
  elseif activeTab == "ideas" then
    UI.Render(ideaLines())
  elseif activeTab == "watch" then
    UI.Render(watchLines())
  elseif activeTab == "craft" then
    UI.Render(craftLines())
  elseif activeTab == "ledger" then
    UI.Render(ledgerLines())
  end
  frame.watchBar:SetShown(activeTab == "watch")
  local showPost = activeTab == "details" and ns.Post and Data.IsAuctionOpen() and r.status == "ok" and not vv
  frame.postBtn:SetShown(showPost)
  frame.cancelBtn:SetShown(false)
  if showPost then
    frame.postBtn:SetText(ns.Post.ButtonText(r))
    local ct = ns.Post.CancelText(r)
    if ct then frame.cancelBtn:SetText(ct); frame.cancelBtn:SetShown(true) end
  end
  frame.watchSound:SetChecked(PerekupDB.alertSound ~= false)
  local vmode = PerekupDB.ideasMode == "vendor"
  frame.ideasBtn:SetShown(activeTab == "ideas")
  frame.modeBtn:SetShown(activeTab == "ideas")
  frame.modeBtn:SetText(vmode and "Идеи перекупа" or "Ниже торговца")
  frame.checkAllBtn:SetShown(activeTab == "ideas")
  frame.recheck:SetShown(activeTab == "ideas" and not vmode)
  frame.recheck:SetChecked(PerekupDB.ideasRecheck == true)
  if vmode then
    frame.ideasBtn:SetText("Полный скан АН")
    frame.checkAllBtn:SetText(ns.Vendor.check.running and "Стоп" or "Проверить сканом")
  else
    frame.ideasBtn:SetText("Найти идеи")
    frame.checkAllBtn:SetText(ns.Ideas.check.running and "Стоп" or "Проверить все")
  end
  frame.ledgerBar:SetShown(activeTab == "ledger")
  frame.status:SetShown(activeTab ~= "ledger" and activeTab ~= "ideas" and activeTab ~= "watch" and activeTab ~= "craft")
  frame.craftBtn:SetShown(activeTab == "craft")
  if activeTab == "ledger" then
    for _, b in ipairs(frame.periodBtns) do
      if b.days == ledgerDays then b:LockHighlight() else b:UnlockHighlight() end
    end
    frame.trackBtn:SetEnabled(state.itemID ~= nil)
    frame.trackBtn:SetText(ns.Ledger.IsTracked(state.itemID) and "Не отслеживать товар" or "Отслеживать товар")
  end

  local src = ({ scan = "Скан", auction = "Данные аукциона", manual = "Ручной режим" })[r.lotsSource or ""]
  UI.Status(src and r.scanTime and (src .. " от " .. date("%H:%M:%S", r.scanTime)) or (src or ""))
end

UI.Recalc = UI.Refresh

-- ---------- построение окна ----------

local function BuildSettings(parent)
  local p = CreateFrame("Frame", nil, parent)
  p:SetPoint("TOPLEFT", 14, -252)
  p:SetPoint("BOTTOMRIGHT", -14, 30)
  local fields = {}
  local function field(key, label, x, y, w, tip, parse, format)
    Label(p, label, x, y)
    local eb = Input(p, x, y - 14, w, tip, function(text) db()[key] = parse(text) end)
    eb.load = function() local v = db()[key]; eb:SetText(v ~= nil and format(v) or "") end
    fields[#fields + 1] = eb
    return eb
  end
  local function money(t) return Calc.ParseMoney(t) end
  local function percent(t) local v = num(t); return v and v / 100 end
  local function fmtPct(v) return string.format("%g", v * 100) end
  local function fmt(v) return tostring(v) end

  Label(p, "Деньги и аукцион", 0, 0, "GameFontNormal")
  field("cut", "Комиссия АН, %", 0, -22, 70, "Доля, которую аукцион забирает с продажи. Обычно 5%.", percent, fmtPct)
  field("depositManual", "Депозит за шт", 110, -22, 100, "Пусто — аддон считает сам (через API аукциона или 15% цены торговца). Возвращается при продаже.", money, M)
  field("spendCap", "Лимит трат", 236, -22, 100, "Сколько максимум готовы потратить. Пусто — всё золото персонажа.", money, M)
  field("minRoi", "Мин. ROI, %", 362, -22, 60, "Не рекомендовать цены с доходностью ниже.", percent, fmtPct)
  field("durationHours", "Срок лота, ч", 448, -22, 60, "12, 24 или 48. Влияет на депозит и число перевыставлений.", num, fmt)

  Label(p, "Рынок", 0, -70, "GameFontNormal")
  field("salesPerDay", "Продаж/день", 0, -92, 80, "Сколько штук в день продаётся по обычной цене. Пусто — из TSM, ваших сканов или истории Auctionator.", num, fmt)
  field("inflowPerDay", "Подрезают/день", 100, -92, 90, "Сколько штук в день конкуренты выставляют дешевле самой низкой цены. Удерживая цену, их придётся откупать. Пусто — оценка по сканам.", num, fmt)
  field("matchPerDay", "По моей цене/день", 210, -92, 100, "Сколько штук в день конкуренты выставляют ровно по вашей цене. Их не выкупаем, они делят с вами покупателей. Пусто — оценка по сканам.", num, fmt)
  field("elasticity", "Эластичность", 330, -92, 70, "1 — цена x2, продаж /2. 0 — спрос не зависит от цены. 2 — цена x2, продаж /4.", num, fmt)
  field("horizon", "Горизонт, дней", 420, -92, 70, "За сколько дней готовы распродать. Дольше — вердикт «рискованно».", num, fmt)
  local reset = Button(p, "Сбросить сканы", 120, function()
    if state.itemID then Data.ClearSnapshots(state.itemID) end
    UI.Refresh()
  end)
  reset:SetPoint("TOPLEFT", 512, -104)

  Label(p, "Без скана (ручной режим)", 0, -140, "GameFontNormal")
  field("ownCost", "Мои лоты стоят мне", 362, -162, 100, "Во сколько вам обошлась одна штука, которую вы уже выставили. Пусто — сколько вы выручили бы по обычной цене.", money, M)
  field("manualQty", "Купить шт", 0, -162, 80, "Сколько штук купить, если аукцион не сканировали.", num, fmt)
  field("manualBuyPrice", "по цене", 110, -162, 100, "Цена закупки за штуку. Пусто — мин. цена Auctionator.", money, M)
  field("decayPerDay", "Падение, %/день", 480, -162, 60, "Как быстро после выкупа подрезают самую низкую цену, % в день. Пусто — по вашим сканам или по истории Auctionator.", percent, fmtPct)
  local clear = Button(p, "Забыть скан", 120, function()
    state.lots, state.lotsSource = nil, nil
    UI.Refresh()
  end)
  clear:SetPoint("TOPLEFT", 236, -174)

  local function check(key, text, x, y, defaultOff)
    local cb = CreateFrame("CheckButton", nil, p, "UICheckButtonTemplate")
    cb:SetSize(24, 24)
    cb:SetPoint("TOPLEFT", x, y)
    Label(p, text, x + 28, y - 6, "GameFontHighlightSmall")
    if defaultOff then
      cb.load = function() cb:SetChecked(db()[key] == true) end
    else
      cb.load = function() cb:SetChecked(db()[key] ~= false) end
    end
    cb:SetScript("OnClick", function(self) db()[key] = self:GetChecked() and true or false; UI.Refresh() end)
    fields[#fields + 1] = cb
    return cb
  end

  Label(p, "Идеи (фильтры списка; ещё действуют лимит трат, мин. ROI и горизонт)", 0, -210, "GameFontNormal")
  field("ideaMinSales", "Продаж/день от", 0, -232, 80, "Не показывать товары, которых продаётся меньше. Пусто — 2.", num, fmt)
  field("ideaMinQty", "Лежит шт от", 100, -232, 80, "Не показывать товары, которых на аукционе меньше (штучные). Пусто — 3.", num, fmt)
  field("ideaMinProfit", "Прибыль от", 210, -232, 100, "Не показывать товары с меньшей ожидаемой прибылью.", money, M)
  field("ideaMaxCost", "Вложение до", 330, -232, 100, "Не показывать товары, выкуп которых дороже.", money, M)
  field("ideaMaxDays", "Продать за, дн.", 450, -232, 60, "Не показывать товары, распродажа которых дольше.", num, fmt)
  check("ideaOnlyGo", "Только «стоит»", 0, -258, true)
  field("vendorMinProfit", "Торговец: выгода от", 480, -250, 90, "Список «Ниже торговца»: не показывать товары с меньшей выгодой. Пусто — 1с.", money, M)
  check("ideasAfterScan", "Искать идеи после полного скана Auctionator", 170, -258)

  Label(p, "Окно аукциона", 0, -292, "GameFontNormal")
  check("ahPanel", "Показывать краткий вердикт рядом с окном аукциона", 0, -310)
  check("followAuction", "Брать товар, выбранный в окне аукциона", 0, -334)
  check("autoScan", "Сканировать сразу при выборе товара (аукцион открыт)", 0, -358)
  local cbC = check("calibrate", "Подстраивать по моим сделкам", 400, -358)
  Tooltip(cbC, "Сравнивать прогноз с реальными продажами из «Дохода» и поправлять оценку продаж в день " ..
    "(медиана по партиям, от 3 партий, в пределах x0.25-x2).")
  Label(p, "Выкуп", 400, -292, "GameFontNormal")
  local cbE = CreateFrame("CheckButton", nil, p, "UICheckButtonTemplate")
  cbE:SetSize(24, 24)
  cbE:SetPoint("TOPLEFT", 400, -310)
  Label(p, "Выкупать и лоты по моей цене", 428, -316, "GameFontHighlightSmall")
  cbE.load = function() cbE:SetChecked(db().buyEqual == true) end
  cbE:SetScript("OnClick", function(self) db().buyEqual = self:GetChecked() and true or false; UI.Refresh() end)
  Tooltip(cbE, "Выключено: лоты конкурентов ровно по вашей цене не выкупаются, они продаются вместе с вашими и удлиняют распродажу. " ..
    "Включено: выкупаются, но вы платите за них вашу цену и теряете 5% комиссии при перепродаже.")
  fields[#fields + 1] = cbE
  local cbH = check("holdMode", "Старый расчёт: держать цену", 400, -334, true)
  Tooltip(cbH, "Выключено (по умолчанию): прогноз — цену подрезают, она сползает к обычной, вы раз в 12 ч опускаетесь до самой низкой. " ..
    "Включено: вы держите цену и откупаете всех, кто ставит дешевле.")

  p.load = function() for _, f in ipairs(fields) do f.load() end end
  p:SetScript("OnShow", p.load)
  return p
end

local function Build()
  local f = CreateFrame("Frame", "PerekupFrame", UIParent, "BasicFrameTemplateWithInset")
  f:SetSize(680, 670)
  f:SetPoint("CENTER")
  f:SetMovable(true)
  f:EnableMouse(true)
  f:RegisterForDrag("LeftButton")
  f:SetScript("OnDragStart", f.StartMoving)
  f:SetScript("OnDragStop", f.StopMovingOrSizing)
  f:SetClampedToScreen(true)
  f:SetFrameStrata("HIGH")
  tinsert(UISpecialFrames, "PerekupFrame")
  if f.TitleText then f.TitleText:SetText("Перекуп") end

  -- товар
  local slot = CreateFrame("Button", nil, f)
  slot:SetSize(36, 36)
  slot:SetPoint("TOPLEFT", 14, -32)
  f.icon = slot:CreateTexture(nil, "ARTWORK")
  f.icon:SetAllPoints()
  f.icon:SetTexture(134400)
  local function takeCursor()
    local kind, id, link = GetCursorInfo()
    if kind == "item" then ClearCursor(); UI.SetItem(link or tostring(id)) end
  end
  slot:SetScript("OnReceiveDrag", takeCursor)
  slot:SetScript("OnClick", takeCursor)
  slot:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    if state.link then GameTooltip:SetHyperlink(state.link) else GameTooltip:SetText("Перетащите сюда предмет") end
    GameTooltip:Show()
  end)
  slot:SetScript("OnLeave", function() GameTooltip:Hide() end)

  f.item = CreateFrame("EditBox", nil, f, "InputBoxTemplate")
  f.item:SetSize(330, 20)
  f.item:SetPoint("TOPLEFT", 64, -40)
  f.item:SetAutoFocus(false)
  f.item:SetScript("OnEnterPressed", function(self) self:ClearFocus(); UI.SetItem(self:GetText()) end)
  f.item:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
  Tooltip(f.item, "Shift+клик по предмету, ID или название")
  local scanBtn = Button(f, "Скан", 90, function() UI.Scan() end)
  scanBtn:SetPoint("TOPLEFT", 410, -39)

  -- вердикт
  f.verdict = f:CreateFontString(nil, "OVERLAY", "GameFontNormalHuge")
  f.verdict:SetPoint("TOPLEFT", 16, -80)
  f.priceLine = f:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
  f.priceLine:SetPoint("TOPLEFT", 16, -110)
  f.priceLine:SetWidth(440)
  f.priceLine:SetJustifyH("LEFT")
  f.reason = f:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
  f.reason:SetPoint("TOPLEFT", 16, -130)
  f.reason:SetWidth(440)
  f.reason:SetJustifyH("LEFT")

  -- своя цена
  Label(f, "Моя цена", 480, -78)
  f.sell = CreateFrame("EditBox", nil, f, "InputBoxTemplate")
  f.sell:SetSize(170, 22)
  f.sell:SetPoint("TOPLEFT", 486, -92)
  f.sell:SetAutoFocus(false)
  f.sell:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
  f.sell:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
  f.sell:SetScript("OnEditFocusLost", function(self)
    local text = self:GetText() or ""
    local v = Calc.ParseMoney(text)
    if v and v > 0 then state.manualSell = v elseif text == "" then state.manualSell = nil end
    UI.Refresh()
  end)
  Tooltip(f.sell, "Цена продажи за штуку. Аддон подставляет лучшую удерживаемую. Впишите свою, чтобы проверить: аддон выкупит все чужие лоты дешевле неё и посчитает, удержите ли вы её.")
  f.suggestBtn = Button(f, "Предложить цену", 176, function()
    state.manualSell = nil
    UI.Refresh()
  end)
  f.suggestBtn:SetPoint("TOPLEFT", 482, -120)
  f.buyBtn = Button(f, "Выкупить по плану", 176, function() ns.Buy.Click(); UI.Refresh() end)
  f.buyBtn:SetHeight(20)
  f.buyBtn:SetPoint("TOPLEFT", 482, -142)
  Tooltip(f.buyBtn, "Купить все лоты дешевле выбранной цены продажи. Товары: первый клик запрашивает цену у аукциона, " ..
    "второй подтверждает (если цена выросла больше чем на 2% — покупка отменяется). Предметы: каждый клик покупает следующий лот. " ..
    "Нужен открытый аукцион и свежий скан.")

  -- главные цифры
  f.kpis = {}
  for i = 1, 5 do
    local k = CreateFrame("Frame", nil, f, "BackdropTemplate")
    k:SetSize(126, 46)
    k:SetPoint("TOPLEFT", 14 + (i - 1) * 130, -164)
    if k.SetBackdrop then
      k:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8X8", edgeFile = "Interface\\Buttons\\WHITE8X8", edgeSize = 1 })
      k:SetBackdropColor(1, 1, 1, 0.05)
      k:SetBackdropBorderColor(1, 1, 1, 0.15)
    end
    k.label = k:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    k.label:SetPoint("TOPLEFT", 6, -6)
    k.value = k:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    k.value:SetPoint("TOPLEFT", 6, -24)
    k.value:SetWidth(116)
    k.value:SetJustifyH("LEFT")
    f.kpis[i] = k
  end

  -- вкладки
  f.tabs = {}
  local tabDefs = { { "details", "Подробно" }, { "variants", "Варианты" }, { "ideas", "Идеи" },
    { "watch", "Наблюдение" }, { "craft", "Крафт" }, { "ledger", "Доход" }, { "settings", "Настройки" } }
  local tabW = math.floor((652 - (#tabDefs - 1) * 4) / #tabDefs)
  for i, t in ipairs(tabDefs) do
    local b = Button(f, t[2], tabW, function() activeTab = t[1]; UI.Refresh() end)
    b:SetPoint("TOPLEFT", 14 + (i - 1) * (tabW + 4), -220)
    f.tabs[t[1]] = b
  end

  -- содержимое вкладок
  local scroll = CreateFrame("ScrollFrame", nil, f, "UIPanelScrollFrameTemplate")
  scroll:SetPoint("TOPLEFT", 14, -252)
  scroll:SetPoint("BOTTOMRIGHT", -32, 30)
  local child = CreateFrame("Frame", nil, scroll)
  child:SetSize(630, 300)
  scroll:SetScrollChild(child)
  f.scroll, f.scrollChild, f.pool, f.rowPool = scroll, child, {}, {}
  f.ideasBtn = Button(f, "Найти идеи", 120, function()
    if db().ideasMode == "vendor" then ns.Vendor.FullScan() else ns.Ideas.Run() end
  end)
  -- переключатель: идеи перекупа / лоты дешевле торговца
  f.modeBtn = Button(f, "Ниже торговца", 120, function()
    db().ideasMode = db().ideasMode == "vendor" and nil or "vendor"
    UI.Refresh()
  end)
  f.modeBtn:SetPoint("BOTTOMLEFT", 14, 6)
  Tooltip(f.modeBtn, "Переключить список: идеи перекупа или лоты на аукционе дешевле цены у торговца.")
  f.ideasBtn:SetPoint("BOTTOMRIGHT", -14, 6)
  -- проверка всех идей сканом при открытом аукционе
  f.checkAllBtn = Button(f, "Проверить все", 130, function()
    if db().ideasMode == "vendor" then ns.Vendor.CheckAll() else ns.Ideas.CheckAll() end
  end)
  f.checkAllBtn:SetPoint("RIGHT", f.ideasBtn, "LEFT", -6, 0)
  Tooltip(f.checkAllBtn, "При открытом аукционе по очереди сканирует все товары из списка (с паузами под лимит запросов) " ..
    "и ставит каждой строке точный вердикт «(скан)». Нажмите ещё раз, чтобы остановить.")
  f.recheck = CreateFrame("CheckButton", nil, f, "UICheckButtonTemplate")
  f.recheck:SetSize(22, 22)
  f.recheck:SetPoint("RIGHT", f.checkAllBtn, "LEFT", -170, 0)
  local rl = f.recheck:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  rl:SetPoint("LEFT", f.recheck, "RIGHT", 2, 0)
  rl:SetText("повторять каждые 15 мин")
  f.recheck:SetScript("OnClick", function(self) db().ideasRecheck = self:GetChecked() and true or false end)
  Tooltip(f.recheck, "Пока открыт аукцион, повторять проверку всех идей каждые 15 минут. " ..
    "По нескольким сканам аддон видит, сколько реально продаётся и как быстро подрезают, и прогноз становится точным.")
  f.craftBtn = Button(f, "Пересчитать", 120, function() ns.Craft.Update() end)
  f.craftBtn:SetPoint("BOTTOMRIGHT", -14, 6)

  -- панель вкладки «Наблюдение»: цель для текущего товара, добавить/убрать, проверить
  f.watchBar = CreateFrame("Frame", nil, f)
  f.watchBar:SetSize(652, 22)
  f.watchBar:SetPoint("BOTTOMLEFT", 14, 6)
  local wl = f.watchBar:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
  wl:SetPoint("LEFT", 0, 0)
  wl:SetText("Цель:")
  f.watchTarget = Input(f.watchBar, 0, 0, 90, "Сообщить, если на аукционе появится дешевле этой цены. Пусто — 80% обычной цены.", function() end)
  f.watchTarget:ClearAllPoints()
  f.watchTarget:SetPoint("LEFT", wl, "RIGHT", 8, 0)
  f.watchAdd = Button(f.watchBar, "Добавить текущий", 130, function()
    if not state.itemID then UI.Status("Сначала выберите товар"); return end
    local t = Calc.ParseMoney(f.watchTarget:GetText() or "")
    if not t then
      local r = Model.Compute()
      t = r.refPrice and math.floor(r.refPrice * 0.8) or nil
    end
    ns.Watch.Add(state.itemID, t)
  end)
  f.watchAdd:SetPoint("LEFT", f.watchTarget, "RIGHT", 8, 0)
  f.watchDel = Button(f.watchBar, "Убрать текущий", 120, function() ns.Watch.Remove(state.itemID) end)
  f.watchDel:SetPoint("LEFT", f.watchAdd, "RIGHT", 4, 0)
  f.watchCheck = Button(f.watchBar, "Проверить список", 130, function() ns.Watch.CheckList() end)
  f.watchCheck:SetPoint("LEFT", f.watchDel, "RIGHT", 4, 0)
  f.watchSound = CreateFrame("CheckButton", nil, f.watchBar, "UICheckButtonTemplate")
  f.watchSound:SetSize(22, 22)
  f.watchSound:SetPoint("LEFT", f.watchCheck, "RIGHT", 6, 0)
  local ws = f.watchSound:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  ws:SetPoint("LEFT", f.watchSound, "RIGHT", 0, 0)
  ws:SetText("звук")
  f.watchSound:SetScript("OnClick", function(self) db().alertSound = self:GetChecked() and true or false end)
  Tooltip(f.watchSound, "Звук при уведомлении (подешевело ниже цели, подрезали ваши лоты, товар из идей резко подешевел).")

  -- панель вкладки «Доход»: период и отслеживание текущего товара
  f.ledgerBar = CreateFrame("Frame", nil, f)
  f.ledgerBar:SetSize(440, 22)
  f.ledgerBar:SetPoint("BOTTOMRIGHT", -14, 6)
  local periods = { { 1, "День" }, { 7, "Неделя" }, { 30, "Месяц" }, { false, "Всё" } }
  f.periodBtns = {}
  for i, pdef in ipairs(periods) do
    local b = Button(f.ledgerBar, pdef[2], 64, function() ledgerDays = pdef[1]; UI.Refresh() end)
    b:SetPoint("LEFT", (i - 1) * 66, 0)
    b.days = pdef[1]
    f.periodBtns[i] = b
  end
  f.trackBtn = Button(f.ledgerBar, "Отслеживать товар", 170, function()
    if state.itemID then ns.Ledger.Track(state.itemID, not ns.Ledger.IsTracked(state.itemID)) end
  end)
  f.trackBtn:SetPoint("RIGHT", 0, 0)
  f.settings = BuildSettings(f)

  -- выставление (вкладка «Подробно»): выставить / перевыставить и снять подрезанный лот
  f.postBtn = Button(f, "Выставить", 220, function() ns.Post.Click(); UI.Refresh() end)
  f.postBtn:SetPoint("BOTTOMRIGHT", -14, 6)
  Tooltip(f.postBtn, "Выставить этот товар из сумок по рекомендованной цене (товары — всё одним лотом, предметы — по пачке за клик). " ..
    "Если вас подрезали, цена — на 1м ниже самой дешёвой чужой. Нужен открытый аукцион.")
  f.cancelBtn = Button(f, "Снять мой лот", 220, function() ns.Post.CancelClick(); UI.Refresh() end)
  f.cancelBtn:SetPoint("RIGHT", f.postBtn, "LEFT", -6, 0)
  Tooltip(f.cancelBtn, "Вас подрезали: снимает по одному вашему лоту дороже новой цены (депозит за него сгорает), " ..
    "чтобы перевыставить кнопкой справа.")
  f.status = f:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
  f.status:SetPoint("BOTTOMLEFT", 16, 10)

  f:SetScript("OnShow", function() UI.Refresh() end)
  f:Hide()
  return f
end

function UI.Init()
  frame = Build()
  local moneyWatch = CreateFrame("Frame")
  moneyWatch:RegisterEvent("PLAYER_MONEY")
  moneyWatch:RegisterEvent("GET_ITEM_INFO_RECEIVED")
  local pending = false
  moneyWatch:SetScript("OnEvent", function(_, event)
    if event == "GET_ITEM_INFO_RECEIVED" then
      if activeTab ~= "ideas" or pending or not frame:IsShown() then return end
      pending = true
      C_Timer.After(0.5, function() pending = false; UI.Refresh() end)
      return
    end
    UI.Refresh()
  end)
  if db().lastItem then
    C_Timer.After(1, function()
      local id, link = Data.ResolveItem(db().lastItem)
      if id then Model.SetItem(id, link); UI.Refresh() end
    end)
  end
end

function UI.Toggle()
  if frame:IsShown() then frame:Hide() else frame:Show() end
end

function UI.Show() frame:Show() end
function UI.ShowTab(tab) activeTab = tab or activeTab; frame:Show(); UI.Refresh() end

-- Shift+клик по предмету, когда поле предмета в фокусе, выбирает этот предмет.
function UI.HandleInsertLink(link)
  if frame and frame:IsShown() and link and link:find("|Hitem:") and frame.item:HasFocus() then
    frame.item:ClearFocus()
    UI.SetItem(link)
    return true
  end
  return false
end
