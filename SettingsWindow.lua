-- Native, lazy-created settings window. Uses basic frame APIs shared by the
-- current Retail, Classic and Forever clients; no AceGUI/SettingsPanel internals.
local addonName, ns = ...
local UI = {}
ns.SettingsWindow = UI
local Compat = ns.Compat
local unpack = unpack
local floor, min, max = math.floor, math.min, math.max
-- 60/30/10 is a visual hierarchy: quiet base, raised surfaces, limited
-- accents. Palette selection follows product identity, not the API family.
local function rgb(hex)
    return { floor(hex / 65536) / 255, floor(hex / 256) % 256 / 255, hex % 256 / 255, 1 }
end
local themes = {
    retail = { base = 0x101620, panel = 0x192331, raised = 0x243346, line = 0x3C5067,
        accent = 0xFFCB71, text = 0xF3F1E9, muted = 0xB1C1D3, selected = 0x393329 },
    forever = { base = 0x151914, panel = 0x222B22, raised = 0x303D31, line = 0x52604B,
        accent = 0xFFB66C, text = 0xFCF2DE, muted = 0xC0CBB2, selected = 0x443526 },
    wrath = { base = 0x081321, panel = 0x102539, raised = 0x193950, line = 0x315B78,
        accent = 0x7ADFFF, text = 0xEAF8FF, muted = 0xA6C6DD, selected = 0x16465F },
}
UI.themeKey = Compat.IS_FOREVER and "forever"
    or ((Compat.IS_WRATH_CLASSIC or Compat.IS_TITAN_REFORGED) and "wrath") or "retail"
local T = {}
for key, value in pairs(themes[UI.themeKey]) do T[key] = rgb(value) end
UI.theme = T
local ACCENT, TEXT = T.accent, T.text
local BG = "Interface\\Buttons\\WHITE8X8"
local L = setmetatable({}, { __index = function(_, key) return ns.Locale:Get(key) end })
local CONTROL_NAMES = { "check", "slider", "number", "control", "input", "labelHit", "open" }
local BANDS = {
    header = T.panel,
    notice = { 0.55, 0.33, 0.10, 0.30 },
}
local SECTION_GAP = 18
-- Keep the landing page deliberately short; every entry reuses the original
-- option get/set/availability handlers and profile storage.
local OVERVIEW_SECTIONS = {
    { title = "UI_CAT_CAMERA", page = "generalSettings",
        { "generalSettings", "manualMaxPreset" }, { "generalSettings", "maxZoomFactor" } },
    { title = "UI_CAT_AUTOMATION",
        { "zoomSettings", "reactiveZoom" }, { "smartSettings", "autoCombatZoom" },
        { "mountSettings", "autoMountZoom" }, { "afkSettings", "enableAFK" } },
}

-- Widget methods were added in different patches. Use the older equivalents
-- only on our own controls; do not modify FrameXML or shared widget metatables.
local function shown(widget, value)
    if type(widget.SetShown) == "function" then widget:SetShown(value)
    elseif value then widget:Show() else widget:Hide() end
end
local function enabled(widget, value)
    if type(widget.SetEnabled) == "function" then widget:SetEnabled(value)
    elseif value and type(widget.Enable) == "function" then widget:Enable()
    elseif not value and type(widget.Disable) == "function" then widget:Disable()
    else
        widget:EnableMouse(value)
        if not value and type(widget.ClearFocus) == "function" then widget:ClearFocus() end
    end
end
local function solid(texture, ...)
    if type(texture.SetColorTexture) == "function" then texture:SetColorTexture(...)
    else texture:SetTexture(...) end
end

local function frame(kind, name, parent)
    return CreateFrame(kind or "Frame", name, parent, BackdropTemplateMixin and "BackdropTemplate" or nil)
end
local function backdrop(f, color)
    f:SetBackdrop({ bgFile = BG, edgeFile = BG, edgeSize = 1 })
    f:SetBackdropColor(unpack(color or T.panel))
    f:SetBackdropBorderColor(unpack(T.line))
end
-- Textures of one layer have no guaranteed order. Anything drawn on top of a
-- bar (a fill, a switch knob) needs a higher layer, or it can disappear.
local function bar(parent, color, width, height, point, x, y, layer)
    local t = parent:CreateTexture(nil, layer or "ARTWORK")
    solid(t, unpack(color))
    t:SetSize(width, height)
    t:SetPoint(point, x, y)
    return t
end
-- SetFont(file) discards the FontFamily alphabet fallbacks, and SetFontHeight
-- resizes only the Latin member: on an English client every Cyrillic heading
-- stayed at 12 next to a 21 point title. Use the game's own sized families.
local FONTS = { { 11, "GameFontNormalSmall" }, { 13, "GameFontNormal" }, { 15, "GameFontNormalMed3" },
    { 17, "GameFontNormalLarge" }, { 19, "GameFontNormalLarge2" }, { 22, "GameFontNormalHuge" }, { 99, "GameFontNormalHuge2" } }
local function label(parent, text, size, color)
    local fs = parent:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    local chosen = "GameFontNormal"
    for _, entry in ipairs(FONTS) do
        if _G[entry[2]] then chosen = entry[2] end
        if (size or 13) <= entry[1] then break end
    end
    fs:SetFontObject(chosen)
    fs:SetTextColor(unpack(color or TEXT))
    fs:SetJustifyH("LEFT")
    fs:SetText(text or "")
    return fs
end
local function button(parent, text, width, height)
    local b = frame("Button", nil, parent)
    b:SetSize(width or 160, height or 28)
    backdrop(b, T.raised)
    b.text = label(b, text)
    -- Square one-letter buttons need nearly all of their width: with the normal
    -- margin 5 pixels were left for the "X" and the client shows "..." instead.
    local margin = (width or 160) < 40 and 2 or 10
    b.text:SetPoint("LEFT", margin, 0)
    b.text:SetPoint("RIGHT", -margin, 0)
    b.text:SetJustifyH("CENTER")
    local highlight = b:CreateTexture(nil, "HIGHLIGHT")
    highlight:SetAllPoints()
    solid(highlight, ACCENT[1], ACCENT[2], ACCENT[3], 0.12)
    return b
end
local function dropArrow(parent)
    local arrow = parent:CreateTexture(nil, "ARTWORK")
    arrow:SetSize(16, 16); arrow:SetPoint("RIGHT", -8, 0)
    arrow:SetTexture("Interface\\ChatFrame\\ChatFrameExpandArrow") -- points right
    if type(arrow.SetRotation) == "function" then arrow:SetRotation(-math.pi / 2) end
end
local function edit(parent, width)
    local e = frame("EditBox", nil, parent)
    e:SetSize(width, 28)
    backdrop(e, T.base)
    e:SetFontObject("GameFontHighlightSmall")
    e:SetTextInsets(9, 9, 0, 0)
    e:SetAutoFocus(false)
    e:SetMaxLetters(200)
    e:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
    return e
end
local function clean(text)
    return tostring(text or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
end
local upper = { "А", "Б", "В", "Г", "Ґ", "Д", "Е", "Є", "Ж", "З", "И", "І", "Ї", "Й", "К", "Л", "М", "Н", "О", "П", "Р", "С", "Т", "У", "Ф", "Х", "Ц", "Ч", "Ш", "Щ", "Ь", "Ю", "Я" }
local lower = { "а", "б", "в", "г", "ґ", "д", "е", "є", "ж", "з", "и", "і", "ї", "й", "к", "л", "м", "н", "о", "п", "р", "с", "т", "у", "ф", "х", "ц", "ч", "ш", "щ", "ь", "ю", "я" }
local foldMap = {}
for i, value in ipairs(upper) do foldMap[value] = lower[i] end
-- German and French capitals: U+00C0-U+00DE lie 32 below their small letters.
for byte = 128, 158 do
    if byte ~= 151 then foldMap["\195" .. string.char(byte)] = "\195" .. string.char(byte + 32) end
end
foldMap["Œ"], foldMap["Ÿ"] = "œ", "ÿ"
-- One pass over the two-byte letters instead of one pass per letter.
local function fold(text)
    return (clean(text):lower():gsub("[\195-\210][\128-\191]", foldMap))
end

-- Every callback receives the option path just like the previous schema did.
-- A failed availability test hides/disables its setting rather than displaying
-- a clickable control that is unsupported on this client.
function UI:Evaluate(option, field, info, fallback, ...)
    local value = option[field]
    if type(value) ~= "function" then
        if value == nil then return fallback end
        return value
    end
    local ok, result = pcall(value, info, ...)
    if not ok or Compat.IsSecret(result) then
        if field == "hidden" or field == "disabled" then return true end
        return fallback
    end
    if result == nil then return fallback end
    return result
end

local function ordered(args)
    local result = {}
    for key, option in pairs(args or {}) do
        result[#result + 1] = { key = key, option = option }
    end
    table.sort(result, function(a, b)
        local x, y = tonumber(a.option.order) or 100, tonumber(b.option.order) or 100
        return x == y and tostring(a.key) < tostring(b.key) or x < y
    end)
    return result
end

function UI:GetPages()
    local root = ns.Config.options
    local pages = { { key = "overview", name = L.UI_OVERVIEW, option = root } }
    for _, item in ipairs(ordered(root.args)) do
        local o = item.option
        if o.type == "group" and not o.inline and not self:Evaluate(o, "hidden", { item.key }, false) then
            pages[#pages + 1] = { key = item.key, name = self:Evaluate(o, "name", { item.key }, ""), option = o,
                category = o.mcdCategory }
        end
    end
    return pages
end

-- nil when the page has no on/off switch, otherwise whether it is on.
function UI:PageEnabled(page)
    local option = page and page.option
    if not option or type(option.mcdMaster) ~= "function" then return nil end
    local ok, value = pcall(option.mcdMaster)
    if not ok or value == nil or Compat.IsSecret(value) then return nil end
    return value and true or false
end

function UI:CollectRows(pageKey, query)
    local rows, root = {}, ns.Config.options
    query = fold(query)
    local searching = query ~= ""
    if pageKey == "overview" and not searching then
        for _, section in ipairs(OVERVIEW_SECTIONS) do
            local start = #rows
            for _, entry in ipairs(section) do
                local page, key = entry[1], entry[2]
                local group, info = root.args[page], { page, key }
                local option = group and group.args and group.args[key]
                if option and not self:Evaluate(group, "hidden", { page }, false)
                    and not self:Evaluate(option, "hidden", info, false) then
                    if #rows == start then
                        rows[#rows + 1] = { option = { type = "header", mcdPage = section.page },
                            info = {}, name = L[section.title] }
                    end
                    rows[#rows + 1] = {
                        option = option, info = info, name = self:Evaluate(option, "name", info, ""),
                        desc = self:Evaluate(option, "desc", info, ""),
                        disabled = self:Evaluate(group, "disabled", { page }, false)
                            or self:Evaluate(option, "disabled", info, false),
                        trail = self:Evaluate(group, "name", { page }, ""),
                    }
                end
            end
        end
        return rows
    end
    local function walk(group, path, inheritedDisabled, trail)
        for _, item in ipairs(ordered(group.args)) do
            local o, info = item.option, {}
            for i, key in ipairs(path) do info[i] = key end
            info[#info + 1] = item.key
            -- The language has its own control in the title bar; the search
            -- still finds it.
            if not (o.mcdTitleBar and not searching) and not UI:Evaluate(o, "hidden", info, false) then
                local disabled = inheritedDisabled or UI:Evaluate(o, "disabled", info, false)
                local name = UI:Evaluate(o, "name", info, "")
                local desc = UI:Evaluate(o, "desc", info, "")
                if o.type == "group" then
                    if searching or o.inline or pageKey == item.key then
                        local nextTrail = clean(name):match("%S")
                            and (trail and (trail .. " / " .. clean(name)) or clean(name)) or trail
                        if not searching and clean(name):match("%S") then
                            rows[#rows + 1] = { option = { type = "header", name = name }, info = info, name = name }
                        end
                        walk(o, info, disabled, nextTrail)
                    end
                else
                    local match = not searching or fold(name .. " " .. desc .. " " .. (trail or "")):find(query, 1, true)
                    if (match or o.type == "multiselect") and name ~= "" then
                        if o.type == "multiselect" then
                            for _, choice in ipairs(ordered(UI:ChoiceOptions(o, info))) do
                                if match or fold(choice.option.name):find(query, 1, true) then
                                    rows[#rows + 1] = { option = o, info = info, name = choice.option.name,
                                        desc = desc, choice = choice.key, disabled = disabled, trail = trail }
                                end
                            end
                        elseif o.type ~= "header" or not searching then
                            local dynamicName
                            if o.type == "description" and type(o.name) == "function" then
                                dynamicName = function() return UI:Evaluate(o, "name", info, "") end
                            end
                            rows[#rows + 1] = { option = o, info = info, name = name,
                                desc = desc, disabled = disabled, trail = trail, dynamicName = dynamicName }
                        end
                    end
                end
            end
        end
    end
    if searching or pageKey == "overview" then
        walk(root, {}, false, nil)
    else
        local group = root.args[pageKey]
        if group and not self:Evaluate(group, "hidden", { pageKey }, false) then
            if group.mcdMasterNotice and self:PageEnabled({ option = group }) == false then
                rows[#rows + 1] = { option = { type = "description", mcdNotice = true }, info = { pageKey },
                    name = "|cffe0a050" .. L.UI_FEATURE_OFF .. "|r", desc = "" }
            end
            local first = #rows + 1
            walk(group, { pageKey }, self:Evaluate(group, "disabled", { pageKey }, false), group.name)
            if rows[first] and rows[first].option.type == "header"
                and clean(rows[first].name) == clean(group.name) then table.remove(rows, first) end
        end
    end
    return rows
end

function UI:ChoiceOptions(option, info)
    local choices, result = self:Evaluate(option, "values", info, {}), {}
    for key, value in pairs(choices) do result[key] = { name = value } end
    return result
end

function UI:RequestRefresh()
    self.dirty = true
end

-- Periodic live text (status, diagnostics) only rewrites labels. A full
-- Rebuild re-sorts pages and re-measures every row; it is requested only when
-- a changed text no longer fits its measured row height.
function UI:RowHeightFor(kind, text, gap)
    self.measure:SetWidth((kind == "toggle" or kind == "multiselect") and 425 or (kind == "header" and 380 or 485))
    self.measure:SetText(text)
    local textHeight = self.measure:GetStringHeight()
    local compact = self.embeddedHost or self.pageKey ~= "overview" or self.search:GetText() ~= ""
    if kind == "description" then return max(38, textHeight + 23) end
    if kind == "header" then return max(36, textHeight + 22) + (gap or 0) end
    if kind == "range" then return max(compact and 80 or 88, textHeight + 61) end
    if kind == "select" or kind == "input" then return max(compact and 70 or 80, textHeight + 54) end
    if compact then return max(self.embeddedHost and 36 or 42, textHeight + 18) end
    return max(50, textHeight + 26)
end

function UI:RefreshDynamicRows()
    if not self.rows then return false end
    local needsRebuild = false
    for _, row in ipairs(self.rows) do
        if row.dynamicName then
            local ok, text = pcall(row.dynamicName)
            text = ok and tostring(text or "") or row.name
            if text ~= row.name then
                if self:RowHeightFor(row.option.type, text, row.gap) ~= row.height then
                    needsRebuild = true
                else
                    row.name = text
                    for _, pool in pairs(self.pools) do
                        for _, f in ipairs(pool) do
                            if f.row == row and f.title then f.title:SetText(text) end
                        end
                    end
                end
            end
        end
    end
    if needsRebuild then self:RequestRefresh() end
    return needsRebuild
end

function UI:ShowDetails(row)
    if not self.window then return end
    if row and row == self.detailRow then return end
    self.detailRow = row
    self.detailTitle:SetText(row and clean(row.name) or L.UI_HELP_TITLE)
    local text = row and row.desc or (self.embeddedHost and L.UI_HELP_DESC or L.UI_HELP_DESC .. "\n\n" .. L.UI_WHEEL_HINT)
    if not row and self.pageKey == "overview" and self.search:GetText() == "" and self.summary then
        text = self.embeddedHost and self.summary or self.summary .. "\n\n" .. text
    end
    if row and row.disabled then text = text .. "\n\n" .. L.UI_DISABLED end
    if row and row.trail and (self.search:GetText() ~= "" or self.pageKey == "overview") then
        text = text .. "\n\n" .. clean(row.trail)
    end
    self.detailText:SetText(text ~= "" and text or L.UI_HELP_DESC)
    self.detailChild:SetHeight(max(self.detailScroll:GetHeight(), self.detailText:GetStringHeight() + self.detailTitle:GetStringHeight() + 25))
    self.detailScroll:SetVerticalScroll(0)
end

function UI:Apply(row, ...)
    if row.disabled or self:Evaluate(row.option, "disabled", row.info, false) then return end
    local values = { ... }
    local handler = row.option.type == "execute" and row.option.func or row.option.set
    if type(handler) ~= "function" then return end
    if type(row.option.validate) == "function" then
        local ok, valid = pcall(row.option.validate, row.info, unpack(values))
        if not ok or valid ~= true then
            self:ShowDetails({ name = row.name, desc = type(valid) == "string" and valid or L.UI_INVALID })
            return
        end
    end
    local function commit()
        local ok, err = pcall(handler, row.info, unpack(values))
        if not ok then
            UI:ShowDetails({ name = row.name, desc = L.UI_APPLY_FAILED })
            print("|cffff6060MCD:|r " .. tostring(err))
            return
        end
        -- Profiles may change language or client-specific defaults.
        if row.info[1] == "profiles" then ns.Config.options = nil; ns.Config:SetupOptions() end
        UI:RequestRefresh()
    end
    if self:Evaluate(row.option, "confirm", row.info, false) then
        local text = row.name
        if row.option.type == "select" then
            local choices = self:Evaluate(row.option, "values", row.info, {})
            if choices[values[1]] then text = text .. "\n" .. clean(choices[values[1]]) end
        end
        local profile = ns.Database.db.profile
        self:Confirm(text, function()
            -- A spec change can replace the destination while this dialog is open.
            if profile ~= ns.Database.db.profile then
                UI:ShowDetails({ name = row.name, desc = L.UI_PROFILE_CHANGED })
                UI:RequestRefresh()
                return
            end
            commit()
        end)
    else
        commit()
    end
end

function UI:Confirm(text, callback)
    self:CloseChoices()
    if not self.confirm then
        local overlay = frame("Frame", nil, self.window)
        overlay:SetAllPoints()
        overlay:SetFrameLevel(self.window:GetFrameLevel() + 40)
        overlay:EnableMouse(true)
        local tint = overlay:CreateTexture(nil, "BACKGROUND")
        tint:SetAllPoints(); solid(tint, 0, 0, 0, 0.75)
        local panel = frame("Frame", nil, overlay)
        panel:SetSize(430, 155); panel:SetPoint("CENTER"); backdrop(panel)
        overlay.text = label(panel, "", 15, ACCENT)
        overlay.text:SetPoint("TOPLEFT", 24, -23); overlay.text:SetWidth(382)
        local yes = button(panel, L.UI_CONFIRM, 180)
        yes:SetPoint("BOTTOMLEFT", 23, 22)
        yes:SetScript("OnClick", function() local fn = overlay.callback; overlay.callback = nil; overlay:Hide(); if fn then fn() end end)
        local no = button(panel, L.UI_CANCEL, 180)
        no:SetPoint("BOTTOMRIGHT", -23, 22)
        no:SetScript("OnClick", function() overlay.callback = nil; overlay:Hide() end)
        self.confirm = overlay
    end
    text = clean(text)
    -- Labels such as "Reset This Page" need a question mark; ones that already
    -- end in punctuation must not get a second one.
    if not text:match("[%?%!%.]%s*$") and not text:find("\n", 1, true) then text = text .. "?" end
    self.confirm.text:SetText(text .. "\n\n" .. L.UI_CONFIRM_DESC)
    self.confirm.callback = callback
    self.confirm:Show()
end

-- A structural Rebuild closes the choice popup and rebinds rows, so it waits
-- while the player is typing, dragging, picking from a list or confirming.
-- Combat events and status ticks no longer close an open dropdown.
function UI:IsBusy()
    return self.interacting
        or (self.choices ~= nil and self.choices:IsShown())
        or (self.confirm ~= nil and self.confirm:IsShown())
        or false
end

function UI:CloseChoices()
    if self.choices then self.choices:Hide() end
end

function UI:ShowChoices(row, anchor)
    if self.choices and self.choices:IsShown() and self.choices.row == row then self:CloseChoices(); return end
    if not self.choices then
        local popup = frame("Frame", nil, self.window)
        popup:SetSize(250, 320); backdrop(popup)
        popup:SetFrameLevel(self.window:GetFrameLevel() + 30)
        popup:EnableMouse(true)
        local close = button(popup, "X", 25, 25); close:SetPoint("TOPRIGHT", -7, -7)
        close:SetScript("OnClick", function() self:CloseChoices() end)
        popup.title = label(popup, L.UI_SELECT, 14, ACCENT)
        popup.title:SetPoint("TOPLEFT", 13, -14); popup.title:SetWidth(196)
        popup.scroll = CreateFrame("ScrollFrame", nil, popup)
        popup.scroll:SetPoint("TOPLEFT", 10, -45); popup.scroll:SetPoint("BOTTOMRIGHT", -10, 12)
        popup.child = CreateFrame("Frame", nil, popup.scroll)
        popup.child:SetWidth(230); popup.scroll:SetScrollChild(popup.child)
        popup.buttons = {}
        popup.scroll:SetScript("OnVerticalScroll", function()
            for _, b in ipairs(popup.buttons) do if b:IsShown() then UI:ClipControl(b, popup.scroll, true) end end
        end)
        popup.scroll:EnableMouseWheel(true)
        popup.scroll:SetScript("OnMouseWheel", function(f, delta)
            f:SetVerticalScroll(max(0, min(f:GetVerticalScrollRange(), f:GetVerticalScroll() - delta * 48)))
        end)
        self.choices = popup
    end
    local popup = self.choices
    popup.row = row
    popup:ClearAllPoints()
    -- Fixed in the inspector column: even a bottom-of-list control cannot put
    -- the choices below the screen, and the current control stays visible.
    if row.below then
        popup:SetPoint("TOPRIGHT", row.below, "BOTTOMRIGHT", 0, -4)
    elseif self.embeddedHost then
        popup:SetPoint("TOPRIGHT", self.body, "TOPRIGHT", -16, -52)
    else
        popup:SetPoint("TOP", self.inspector, "TOP", 0, -8)
    end
    local values = self:Evaluate(row.option, "values", row.info, {})
    local keys, used, remainder = {}, {}, {}
    local sorting = self:Evaluate(row.option, "sorting", row.info, {})
    if type(sorting) == "table" then
        for _, key in ipairs(sorting) do
            if values[key] ~= nil and not used[key] then keys[#keys + 1] = key; used[key] = true end
        end
    end
    for key in pairs(values) do if not used[key] then remainder[#remainder + 1] = key end end
    table.sort(remainder, function(a, b)
        local x, y = fold(values[a]), fold(values[b])
        return x == y and tostring(a) < tostring(b) or x < y
    end)
    for _, key in ipairs(remainder) do keys[#keys + 1] = key end
    local selected = self:Evaluate(row.option, "get", row.info, nil)
    local y, selectedY = 0, 0
    for i, key in ipairs(keys) do
        local selectedKey = key
        local b = popup.buttons[i]
        if not b then b = button(popup.child, "", 230, 29); popup.buttons[i] = b end
        b:ClearAllPoints(); b:SetPoint("TOPLEFT", 0, -y)
        b.choiceKey = selectedKey
        b.text:SetText(values[selectedKey]); b.text:SetJustifyH("LEFT")
        local current = selectedKey == selected
        if current then selectedY = y end
        self.measure:SetWidth(208)
        self.measure:SetText(values[selectedKey])
        local height = max(29, self.measure:GetStringHeight() + 10)
        b:SetHeight(height)
        y = y + height + 2
        b.text:SetTextColor(unpack(current and ACCENT or TEXT))
        b:SetBackdropBorderColor(unpack(current and ACCENT or T.line))
        b:SetScript("OnClick", function() self:CloseChoices(); self:Apply(row, selectedKey) end)
        b:Show()
    end
    for i = #keys + 1, #popup.buttons do popup.buttons[i]:Hide() end
    popup.child:SetHeight(max(1, y))
    popup.scroll:SetVerticalScroll(min(selectedY, max(0, y - popup.scroll:GetHeight())))
    popup:Show()
    for _, b in ipairs(popup.buttons) do if b:IsShown() then self:ClipControl(b, popup.scroll, true) end end
end

function UI:CreateRow(kind)
    local f = frame("Frame", nil, self.content)
    f.kind = kind
    f:EnableMouse(false)
    f.title = label(f, "", 14, kind == "description" and T.muted or TEXT)
    -- Section bands and notices.
    f.band = f:CreateTexture(nil, "BACKGROUND")
    f.band:SetPoint("TOPLEFT", 4, 0); f.band:SetPoint("BOTTOMRIGHT", -4, 0)
    f.band:Hide()
    if kind ~= "header" and kind ~= "description" then
        f.surface = f:CreateTexture(nil, "BACKGROUND")
        f.surface:SetAllPoints()
        solid(f.surface, unpack(T.base))
    end
    local function focus()
        UI:ShowDetails(f.row)
        if f.surface then solid(f.surface, unpack(T.raised)) end
    end
    local function unfocus()
        if f.surface then solid(f.surface, unpack(T.base)) end
    end
    f.title:SetPoint("TOPLEFT", 12, -11)
    f.title:SetWidth(485)
    f.title:SetJustifyV("TOP")
    if kind == "toggle" or kind == "multiselect" then
        local check = CreateFrame("CheckButton", nil, f)
        check:SetSize(46, 32); check:SetPoint("RIGHT", -10, 0)
        f.track = bar(check, T.line, 38, 18, "CENTER", 0, 0)
        f.knob = bar(check, TEXT, 12, 12, "LEFT", 7, 0, "OVERLAY")
        f.title:ClearAllPoints(); f.title:SetPoint("LEFT", 14, 0); f.title:SetWidth(425)
        f.check = check
        local function apply()
            local row = f.row
            local checked = not UI:Evaluate(row.option, "get", row.info, false, row.choice)
            if row.choice then UI:Apply(row, row.choice, checked) else UI:Apply(row, checked) end
        end
        check:SetScript("OnClick", apply)
        check:SetScript("OnEnter", focus)
        check:SetScript("OnLeave", unfocus)
        -- The label is part of the click target, not only the small box.
        local hit = CreateFrame("Button", nil, f)
        hit:SetPoint("TOPLEFT", 0, 0); hit:SetPoint("BOTTOMRIGHT", -56, 0)
        hit:SetScript("OnClick", function() if f.row and not f.row.disabled then apply() end end)
        hit:SetScript("OnEnter", focus)
        hit:SetScript("OnLeave", unfocus)
        f.labelHit = hit
    elseif kind == "range" then
        local slider = frame("Slider", nil, f)
        slider:SetOrientation("HORIZONTAL"); slider:SetSize(376, 18)
        slider:SetPoint("BOTTOMLEFT", 13, 17)
        bar(slider, T.line, 376, 4, "LEFT", 0, 0)
        local fill = bar(slider, ACCENT, 1, 4, "LEFT", 0, 0, "OVERLAY")
        local thumb = slider:CreateTexture(nil, "OVERLAY", nil, 2)
        thumb:SetSize(10, 16); solid(thumb, unpack(ACCENT))
        slider:SetThumbTexture(thumb)
        function f:UpdateFill(value)
            local lo, hi = slider:GetMinMaxValues()
            local fraction = hi > lo and (value - lo) / (hi - lo) or 0
            fill:SetWidth(max(1, min(376, 376 * fraction)))
            shown(fill, fraction > 0)
        end
        if type(slider.SetObeyStepOnDrag) == "function" then slider:SetObeyStepOnDrag(true) end
        slider.low = label(f, "", 11, T.muted); slider.low:SetPoint("BOTTOMLEFT", 14, 2)
        slider.high = label(f, "", 11, T.muted); slider.high:SetPoint("BOTTOMRIGHT", -119, 2)
        local number = edit(f, 91); number:SetPoint("BOTTOMRIGHT", -14, 9)
        number:SetScript("OnEditFocusGained", function() UI.interacting = true; UI:ShowDetails(f.row) end)
        number:SetScript("OnEnter", focus)
        number:SetScript("OnLeave", unfocus)
        f.slider, f.number = slider, number
        local function normal(value)
            local o = f.row.option
            local step = o.step or 1
            value = min(o.max, max(o.min, value))
            return min(o.max, max(o.min, o.min + floor((value - o.min) / step + 0.5) * step))
        end
        local function commit(value)
            if f.row.disabled then return end
            UI:Apply(f.row, normal(value))
        end
        slider:SetScript("OnValueChanged", function(_, value)
            if f.syncing then return end
            f.pendingValue = normal(value)
            f:UpdateFill(f.pendingValue)
            number:SetText(string.format("%g", f.pendingValue))
        end)
        slider:SetScript("OnMouseDown", function() UI.interacting = true end)
        slider:SetScript("OnMouseUp", function()
            UI.interacting = false
            if f.pendingValue then commit(f.pendingValue); f.pendingValue = nil end
            UI:RequestRefresh()
        end)
        slider:EnableMouseWheel(true)
        slider:SetScript("OnMouseWheel", function(_, delta)
            -- Plain wheel keeps scrolling the page, so moving through the list
            -- never changes a value by accident. Shift + wheel adjusts it.
            if not (type(IsShiftKeyDown) == "function" and IsShiftKeyDown()) then
                local handler = UI.scroll:GetScript("OnMouseWheel")
                if handler then handler(UI.scroll, delta) end
                return
            end
            local step = f.row.option.step or 1
            -- Read the committed value: immediate successive wheel ticks must
            -- accumulate even before the next deferred window refresh.
            local current = UI:Evaluate(f.row.option, "get", f.row.info, slider:GetValue())
            local nextValue = normal((tonumber(current) or slider:GetValue()) + delta * step)
            f.syncing = true; slider:SetValue(nextValue); f.syncing = false
            f:UpdateFill(nextValue)
            number:SetText(string.format("%g", nextValue))
            commit(nextValue)
        end)
        slider:SetScript("OnEnter", focus)
        slider:SetScript("OnLeave", unfocus)
        -- A typed number used to be dropped silently when focus moved away
        -- (click elsewhere, Tab). Enter and leaving the field both save it;
        -- Esc restores the stored value.
        local function commitTyped(self)
            if f.canceling or not f.row then return end
            local text = self:GetText() or ""
            local current = tonumber(UI:Evaluate(f.row.option, "get", f.row.info, nil))
            local value = tonumber((text:gsub(",", ".")))
            if value and current and value == current then return end
            if value and value == value and value ~= math.huge and value ~= -math.huge then
                commit(value)
            elseif text ~= "" then
                UI:ShowDetails({ name = f.row.name, desc = L.UI_INVALID })
            end
        end
        number:SetScript("OnEnterPressed", function(self)
            commitTyped(self)
            f.committed = true
            self:ClearFocus()
            f.committed = nil
        end)
        number:SetScript("OnEditFocusLost", function(self)
            if not f.committed then commitTyped(self) end
            UI.interacting = false; UI:RequestRefresh()
        end)
        number:SetScript("OnEscapePressed", function(self)
            f.canceling = true
            if f.row then
                local current = tonumber(UI:Evaluate(f.row.option, "get", f.row.info, nil))
                if current then self:SetText(string.format("%g", current)) end
            end
            self:ClearFocus()
            f.canceling = nil
        end)
    elseif kind == "select" then
        f.control = button(f, "", 483, 29); f.control:SetPoint("BOTTOMLEFT", 12, 6)
        f.control.text:SetJustifyH("LEFT")
        f.control.text:ClearAllPoints()
        f.control.text:SetPoint("LEFT", 10, 0); f.control.text:SetPoint("RIGHT", -32, 0)
        dropArrow(f.control)
        f.control:SetScript("OnClick", function(self) UI:ShowDetails(f.row); UI:ShowChoices(f.row, self) end)
        f.control:SetScript("OnEnter", focus)
        f.control:SetScript("OnLeave", unfocus)
    elseif kind == "input" then
        f.input = edit(f, 330); f.input:SetPoint("BOTTOMLEFT", 12, 6)
        f.input:SetScript("OnEditFocusGained", function() UI.interacting = true; UI:ShowDetails(f.row) end)
        f.input:SetScript("OnEnter", focus)
        f.input:SetScript("OnLeave", unfocus)
        f.input:SetScript("OnEditFocusLost", function() UI.interacting = false; UI:RequestRefresh() end)
        f.control = button(f, L.UI_CREATE, 144, 28); f.control:SetPoint("BOTTOMRIGHT", -12, 6)
        local function commit() UI:Apply(f.row, f.input:GetText()); f.input:ClearFocus() end
        f.control:SetScript("OnClick", commit); f.input:SetScript("OnEnterPressed", commit)
        f.control:SetScript("OnEnter", focus); f.control:SetScript("OnLeave", unfocus)
    elseif kind == "execute" then
        f.control = button(f, "", 483, 30); f.control:SetPoint("LEFT", 12, 0)
        f.control:SetScript("OnClick", function() UI:ShowDetails(f.row); UI:Apply(f.row) end)
        f.control:SetScript("OnEnter", focus)
        f.control:SetScript("OnLeave", unfocus)
        f.title:Hide()
    elseif kind == "header" then
        f.title:SetTextColor(unpack(ACCENT))
        f.title:ClearAllPoints(); f.title:SetPoint("BOTTOMLEFT", 14, 10); f.title:SetWidth(479)
        local line = f:CreateTexture(nil, "BORDER")
        line:SetHeight(1); line:SetPoint("BOTTOMLEFT", 4, 0); line:SetPoint("BOTTOMRIGHT", -4, 0)
        solid(line, unpack(T.line))
        f.mark = f:CreateTexture(nil, "BORDER")
        f.mark:SetWidth(3); f.mark:SetPoint("BOTTOMLEFT", 4, 1)
        solid(f.mark, unpack(ACCENT))
        -- Overview sections link to their full page.
        f.open = button(f, L.UI_OPEN, 96, 24)
        f.open:SetPoint("BOTTOMRIGHT", -10, 6)
        f.open:SetScript("OnClick", function() if f.row and f.row.option.mcdPage then UI:SelectPage(f.row.option.mcdPage) end end)
        f.open:Hide()
    end
    return f
end

function UI:BindRow(f, row)
    f.row, f.syncing, f.pendingValue = row, true, nil
    f.title:SetText(row.name)
    local band = BANDS[row.band or ""]
    if band then
        solid(f.band, unpack(band))
        f.band:SetPoint("TOPLEFT", 4, -(row.gap or 0))
        f.band:Show()
    else
        f.band:Hide()
    end
    if f.mark then f.mark:SetPoint("TOPLEFT", 4, -((row.gap or 0) + 8)) end
    if f.open then
        shown(f.open, row.option.mcdPage ~= nil)
        f.open.text:SetText(L.UI_OPEN)
        f.title:SetWidth(row.option.mcdPage and 380 or 479)
    end
    f:SetAlpha(row.disabled and 0.68 or 1)
    if f.surface then solid(f.surface, unpack(T.base)) end
    f:EnableMouse(false)
    local o = row.option
    if f.check then
        local checked = self:Evaluate(o, "get", row.info, false, row.choice)
        f.check:SetChecked(checked)
        solid(f.track, unpack(checked and ACCENT or T.line))
        solid(f.knob, unpack(checked and T.base or TEXT))
        f.knob:ClearAllPoints()
        f.knob:SetPoint(checked and "RIGHT" or "LEFT", checked and -7 or 7, 0)
        enabled(f.check, not row.disabled)
    elseif f.slider then
        f.slider:SetMinMaxValues(o.min, o.max)
        f.slider:SetValueStep(o.step or 1)
        local value = self:Evaluate(o, "get", row.info, o.min)
        value = tonumber(value) or o.min
        f.slider:SetValue(value); f:UpdateFill(value); enabled(f.slider, not row.disabled)
        f.number:SetText(string.format("%g", value)); f.number:EnableMouse(not row.disabled)
        enabled(f.number, not row.disabled)
        f.slider.low:SetText(string.format("%g", o.min)); f.slider.high:SetText(string.format("%g", o.max))
    elseif o.type == "select" then
        local values = self:Evaluate(o, "values", row.info, {})
        local selected = self:Evaluate(o, "get", row.info, nil)
        f.control.text:SetText(values[selected] or L.UI_SELECT)
        enabled(f.control, not row.disabled and next(values) ~= nil)
    elseif o.type == "input" then
        f.input:SetText(self:Evaluate(o, "get", row.info, ""))
        enabled(f.input, not row.disabled); enabled(f.control, not row.disabled)
    elseif o.type == "execute" then
        f.control:SetHeight(max(30, row.height - 12))
        f.control.text:SetText(row.name); enabled(f.control, not row.disabled)
        self:BindSecureMacro(f, o.secureMacro)
    end
    f.syncing = false
end

-- ScrollFrame rendering clips its child, but input bounds must also be clipped.
function UI:ClipControl(control, scroll, enabled)
    if not control then return end
    local top, bottom = control:GetTop(), control:GetBottom()
    local viewTop, viewBottom = scroll:GetTop(), scroll:GetBottom()
    if top and bottom and viewTop and viewBottom then
        control:SetHitRectInsets(0, 0, max(0, top - viewTop), max(0, viewBottom - bottom))
        enabled = enabled and bottom < viewTop and top > viewBottom
    end
    if type(control.IsEnabled) == "function" then enabled = enabled and control:IsEnabled() end
    control:EnableMouse(enabled and true or false)
end

function UI:RenderVisible()
    if not self.rows or self.interacting then return end
    local used, counts = {}, {}
    local top = self.scroll:GetVerticalScroll()
    local bottom = top + self.scroll:GetHeight()
    for _, row in ipairs(self.rows) do
        if row.y + row.height >= top and row.y <= bottom then
            local kind = row.option.type
            counts[kind] = (counts[kind] or 0) + 1
            local pool = self.pools[kind] or {}; self.pools[kind] = pool
            local f = pool[counts[kind]]
            if not f then f = self:CreateRow(kind); pool[counts[kind]] = f end
            if f.renderY ~= row.y or f.renderHeight ~= row.height then
                f:ClearAllPoints(); f:SetPoint("TOPLEFT", 0, -row.y)
                f:SetSize(507, row.height - 3)
                f.renderY, f.renderHeight = row.y, row.height
            end
            -- Scrolling the same visible rows does not re-evaluate their
            -- getters, reset edit-box text or rewrite slider values.
            if f.row ~= row then self:BindRow(f, row) end
            used[f] = true
            f:Show()
            for _, key in ipairs(CONTROL_NAMES) do
                self:ClipControl(f[key], self.scroll, key == "open" or not row.disabled)
            end
        end
    end
    for _, pool in pairs(self.pools) do
        for _, f in ipairs(pool) do if not used[f] then f:Hide() end end
    end
end

function UI:Rebuild(resetScroll)
    if ns.Functions and ns.Functions.PerfCount then ns.Functions:PerfCount("uiRebuilds") end
    self:CloseChoices()
    self.pages = self:GetPages()
    local selectedVisible = false
    for _, page in ipairs(self.pages) do if page.key == self.pageKey then selectedVisible = true end end
    if not selectedVisible then self.pageKey = "overview" end
    local navY, category, captionIndex = 0, nil, 0
    self.navCaptions = self.navCaptions or {}
    for i, page in ipairs(self.pages) do
        local item = page
        -- Non-clickable category captions group related pages.
        if page.category and page.category ~= category then
            category = page.category
            captionIndex = captionIndex + 1
            -- A category is a heading, not a page: a filled strip in the accent
            -- colour. Its pages sit indented below it on a guide line.
            local caption = self.navCaptions[captionIndex]
            if not caption then
                caption = CreateFrame("Frame", nil, self.navChild)
                caption.strip = caption:CreateTexture(nil, "BACKGROUND")
                caption.strip:SetAllPoints(); solid(caption.strip, unpack(T.raised))
                caption.text = label(caption, "", 13, ACCENT)
                caption.text:SetPoint("LEFT", 8, 0); caption.text:SetWidth(177)
                caption.guide = caption:CreateTexture(nil, "BORDER")
                solid(caption.guide, unpack(T.line)); caption.guide:SetWidth(1)
                self.navCaptions[captionIndex] = caption
            end
            navY = navY + 5
            caption.text:SetText(category)
            caption:ClearAllPoints(); caption:SetPoint("TOPLEFT", 0, -navY)
            caption:SetSize(191, max(22, caption.text:GetStringHeight() + 8)); caption:Show()
            caption.navY = navY
            navY = navY + caption:GetHeight() + 2
        end
        local indent = page.category and 14 or 0
        local b = self.navButtons[i]
        if not b then
            b = button(self.navChild, "", 191, 32); self.navButtons[i] = b
            b.dot = b:CreateTexture(nil, "OVERLAY")
            b.dot:SetSize(6, 6); b.dot:SetPoint("RIGHT", -10, 0)
            b.text:ClearAllPoints(); b.text:SetPoint("LEFT", 12, 0); b.text:SetPoint("RIGHT", -24, 0)
        end
        b:SetBackdropBorderColor(unpack(T.base))
        b.text:SetText(page.name); b.text:SetJustifyH("LEFT")
        -- Long translated names wrap instead of overflowing the button.
        self.navMeasure:SetWidth(155 - indent)
        self.navMeasure:SetText(page.name)
        local height = max(22, self.navMeasure:GetStringHeight() + 7)
        b.pageKey, b.navY = page.key, navY
        b:ClearAllPoints(); b:SetPoint("TOPLEFT", indent, -navY); b:SetSize(191 - indent, height)
        navY = navY + height + 1
        local owner = page.category and self.navCaptions[captionIndex]
        if owner then
            owner.guide:ClearAllPoints()
            owner.guide:SetPoint("TOPLEFT", 6, -owner:GetHeight() - 2)
            owner.guide:SetHeight(max(1, navY - owner.navY - owner:GetHeight() - 3))
        end
        if not b.selectedMarker then
            b.selectedMarker = b:CreateTexture(nil, "ARTWORK")
            b.selectedMarker:SetPoint("TOPLEFT", 3, -4)
            b.selectedMarker:SetPoint("BOTTOMLEFT", 3, 4)
            b.selectedMarker:SetWidth(3)
            solid(b.selectedMarker, unpack(ACCENT))
        end
        shown(b.selectedMarker, self.pageKey == page.key)
        b.text:SetTextColor(unpack(self.pageKey == page.key and ACCENT or TEXT))
        b:SetBackdropColor(unpack(self.pageKey == page.key and T.selected or T.base))
        -- Green: the page's feature is on. Grey: switched off. None: no switch.
        local state = self:PageEnabled(page)
        if state == nil then
            b.dot:Hide()
        else
            if state then solid(b.dot, unpack(ACCENT)) else solid(b.dot, unpack(T.line)) end
            b.dot:Show()
        end
        b:SetScript("OnClick", function() self:SelectPage(item.key) end); b:Show()
        self:ClipControl(b, self.nav, true)
    end
    for i = captionIndex + 1, #self.navCaptions do self.navCaptions[i]:Hide() end
    for i = #self.pages + 1, #self.navButtons do self.navButtons[i]:Hide() end
    self.navChild:SetHeight(max(1, navY))
    self.nav:SetVerticalScroll(min(self.nav:GetVerticalScroll(), max(0, navY - self.nav:GetHeight())))
    for _, b in ipairs(self.navButtons) do
        if b:IsShown() then self:ClipControl(b, self.nav, true) end
    end
    local query = self.search:GetText()
    if resetScroll then self:ShowDetails(nil) end
    self.rows = self:CollectRows(self.pageKey, query)
    local y = 0
    for index, row in ipairs(self.rows) do
        local kind = row.option.type
        row.gap = (kind == "header" and index > 1) and (self.embeddedHost and 8 or SECTION_GAP) or nil
        row.band = (kind == "header" and "header") or (row.option.mcdNotice and "notice") or nil
        local height = self:RowHeightFor(kind, row.name, row.gap)
        row.y, row.height = y, height
        y = y + height
    end
    local title = L.UI_SEARCH_RESULTS
    if self.search:GetText() == "" then
        for _, page in ipairs(self.pages) do if page.key == self.pageKey then title = page.name end end
    end
    self.pageTitle:SetText(title)
    self.pageTitle:SetWidth(query == "" and 500 or 330)
    local offset = max(52, self.pageTitle:GetStringHeight() + 28)
    self.scroll:ClearAllPoints()
    self.scroll:SetPoint("TOPLEFT", 10, -offset)
    self.scroll:SetHeight(max(1, self.body:GetHeight() - offset - 14))
    self.scrollbar:ClearAllPoints()
    self.scrollbar:SetPoint("TOPRIGHT", -8, -offset - 3)
    self.scrollbar:SetHeight(max(1, self.scroll:GetHeight() - 5))
    self.content:SetHeight(max(1, y))
    if resetScroll then self.scroll:SetVerticalScroll(0)
    else self.scroll:SetVerticalScroll(min(self.scroll:GetVerticalScroll(), max(0, y - self.scroll:GetHeight()))) end
    self.scrollbar:SetMinMaxValues(0, max(0, y - self.scroll:GetHeight()))
    self.scrollbar:SetValue(self.scroll:GetVerticalScroll())
    shown(self.scrollbar, y > self.scroll:GetHeight())
    local count = 0
    for _, row in ipairs(self.rows) do
        if row.option.type ~= "header" and row.option.type ~= "description" then count = count + 1 end
    end
    self.resultCount:SetText(string.format(L.UI_RESULT_COUNT, count))
    shown(self.resultCount, query ~= "")
    shown(self.empty, #self.rows == 0)
    if not self.detailRow then self:ShowDetails(nil) end
    self.dirty = false
    self:RenderVisible()
end

function UI:SelectPage(key)
    self.pageKey = key
    -- A search or a previous visit can leave the new selection off screen.
    for _, b in ipairs(self.navButtons or {}) do
        if b.pageKey == key then
            local top = self.nav:GetVerticalScroll()
            local bottom = b.navY + b:GetHeight()
            if b.navY < top then self.nav:SetVerticalScroll(b.navY)
            elseif bottom > top + self.nav:GetHeight() then
                self.nav:SetVerticalScroll(bottom - self.nav:GetHeight())
            end
            break
        end
    end
    if self.search then
        if self.search:GetText() ~= "" then self.search:SetText("") end
        self.searchDelay = nil
        self:Rebuild(true); self:ShowDetails(nil)
    end
end

function UI:UpdateStatus()
    if ns.Functions and ns.Functions.PerfCount then ns.Functions:PerfCount("uiStatusUpdates") end
    local zoom
    if type(GetCameraZoom) == "function" then
        local ok, value = pcall(GetCameraZoom)
        if ok then zoom = Compat.Plain(value) end
    end
    local db = ns.Database.db
    local text = Compat.CLIENT_TAG .. "  •  " .. Compat.VERSION .. "  •  " .. tostring(Compat.INTERFACE)
    local valid = type(zoom) == "number" and zoom >= 0 and zoom < math.huge
    local distance = valid and string.format("%.1f / %g", zoom, Compat.MAX_CAMERA_YARDS) or "—"
    if self.embeddedHost then
        text = text .. "  |  " .. L.UI_DISTANCE .. ": " .. distance
    else
        self.distanceValue:SetText(distance)
        self.distanceFill:SetWidth(valid and max(1, min(230, 230 * zoom / Compat.MAX_CAMERA_YARDS)) or 1)
        shown(self.distanceFill, valid and zoom > 0)
    end
    if self.pageKey == "overview" and self.search:GetText() == "" and not self.detailRow then
        local summary = ns.Config:BuildCameraSummaryText()
        if summary ~= self.summary then
            self.summary = summary
            local scroll = self.detailScroll:GetVerticalScroll()
            self:ShowDetails(nil)
            self.detailScroll:SetVerticalScroll(min(scroll, self.detailScroll:GetVerticalScrollRange()))
        end
    end
    self.status:SetText(text)
    self.profile:SetText(L.UI_CURRENT_PROFILE .. ": " .. db:GetCurrentProfile())
end

function UI:FitScreen()
    local host = self.embeddedHost or UIParent
    local width, height = host:GetWidth(), host:GetHeight()
    if width <= 0 or height <= 0 then return end
    local margin = self.embeddedHost and 0 or 24
    self.window:SetScale(max(0.1, min(1, (width - margin) / self.window:GetWidth(), (height - margin) / self.window:GetHeight())))
end

function UI:SetStandaloneEscape(enabled)
    if not UISpecialFrames then return end
    local name = self.window:GetName()
    for i = #UISpecialFrames, 1, -1 do
        if UISpecialFrames[i] == name then table.remove(UISpecialFrames, i) end
    end
    if enabled then table.insert(UISpecialFrames, name) end
end

-- Reloading the UI is a protected action on current clients: C_UI.Reload() and
-- ReloadUI() called from addon code raise ADDON_ACTION_BLOCKED. A secure
-- macro button lying over our button runs /reload from the player's own
-- click instead.
--
-- A protected child makes every ancestor implicitly protected. While the
-- overlay sits inside a row, the row pool, this window and (when embedded) the
-- game's own SettingsPanel could no longer be shown, hidden, moved or scrolled
-- in combat, and every such call was an ADDON_ACTION_BLOCKED blamed on us.
-- So the overlay is attached only outside combat and detached (re-parented to
-- UIParent, which is protected anyway) just before combat lockdown starts:
-- PLAYER_REGEN_DISABLED handlers still run with full rights.
function UI:DetachSecureOverlay(f)
    local secure = f and f.secure
    if not secure or secure.mcdDetached then return end
    if InCombatLockdown and InCombatLockdown() then return end
    secure:Hide()
    secure:ClearAllPoints()
    secure:SetParent(UIParent)
    secure.mcdDetached = true
end

function UI:DetachSecureOverlays()
    for _, f in ipairs(self.secureRows or {}) do self:DetachSecureOverlay(f) end
end

function UI:BindSecureMacro(f, macro)
    if InCombatLockdown and InCombatLockdown() then
        -- Overlays are detached before lockdown, so a pooled row rebound in
        -- combat never keeps another option's /reload click.
        return
    end
    if not macro then
        self:DetachSecureOverlay(f)
        return
    end
    local secure = f.secure
    if not secure then
        local ok, created = pcall(CreateFrame, "Button", nil, UIParent, "SecureActionButtonTemplate")
        if not ok or not created then return end
        secure = created
        secure.mcdDetached = true
        if secure.RegisterForClicks then secure:RegisterForClicks("AnyUp", "AnyDown") end
        secure:SetScript("OnEnter", function() UI:ShowDetails(f.row) end)
        f.secure = secure
        self.secureRows = self.secureRows or {}
        self.secureRows[#self.secureRows + 1] = f
    end
    if secure.mcdDetached then
        secure:SetParent(f.control)
        secure:ClearAllPoints()
        secure:SetAllPoints(f.control)
        secure.mcdDetached = false
    end
    secure:SetAttribute("type", "macro")
    secure:SetAttribute("macrotext", macro)
    secure:Show()
end

function UI:UpdateLabels()
    self.searchHint:SetText(L.UI_SEARCH)
    self.empty:SetText(L.UI_NO_RESULTS)
    self.closeButton.text:SetText("×")
    self.doneButton.text:SetText(L.UI_CLOSE)
    self.languageButton.text:SetText(ns.Locale.nativeNames[ns.Locale:GetActiveLocale()] or "English")
    if self.choices then self.choices.title:SetText(L.UI_SELECT) end
end

function UI:ConfigureLayout(embedded)
    self.window:SetSize(embedded and 790 or 1060, 720)
    self.nav:SetHeight(542)
    shown(self.live, not embedded)
    self.body:SetHeight(embedded and 464 or 583)
    self.inspector:ClearAllPoints()
    if embedded then
        self.inspector:SetPoint("TOPLEFT", 225, -552)
        self.inspector:SetSize(538, 107)
    else
        self.inspector:SetPoint("TOPLEFT", 776, -220)
        self.inspector:SetSize(266, 439)
    end
    self.detailScroll:ClearAllPoints()
    self.detailScroll:SetPoint("TOPLEFT", 16, embedded and -12 or -18)
    self.detailText:ClearAllPoints()
    self.detailText:SetPoint("TOPLEFT", self.detailTitle, "BOTTOMLEFT", 0, embedded and -8 or -18)
    local width = embedded and 506 or 234
    self.detailScroll:SetSize(width, embedded and 79 or 402)
    self.detailChild:SetWidth(width - 2)
    self.detailTitle:SetWidth(width - 2); self.detailText:SetWidth(width - 2)
    self.profile:ClearAllPoints(); self.profile:SetPoint("TOPRIGHT", embedded and -172 or -208, -23)
    self.profile:SetWidth(embedded and 270 or 400)
    self.languageButton:ClearAllPoints()
    self.languageButton:SetPoint("TOPRIGHT", embedded and -15 or -51, -15)
    self.status:SetWidth(embedded and 740 or 810)
    shown(self.closeButton, not embedded); shown(self.doneButton, not embedded)
    self:ShowDetails(nil)
end

function UI:Create()
    local w = frame("Frame", "MaxCameraDistanceSettingsWindow", UIParent)
    self.window = w; w:SetSize(1060, 670); w:SetPoint("CENTER")
    w:SetFrameStrata("DIALOG"); backdrop(w, T.base)
    w:EnableMouse(true); w:SetMovable(true); w:SetClampedToScreen(true)
    bar(w, ACCENT, 3, 36, "TOPLEFT", 9, -16)
    local titleBar = CreateFrame("Frame", nil, w)
    titleBar:SetPoint("TOPLEFT", 0, 0); titleBar:SetPoint("TOPRIGHT", 0, 0); titleBar:SetHeight(68)
    titleBar:EnableMouse(true); titleBar:RegisterForDrag("LeftButton")
    titleBar:SetScript("OnDragStart", function() if not self.embeddedHost then w:StartMoving() end end)
    titleBar:SetScript("OnDragStop", function() w:StopMovingOrSizing() end)
    if UISpecialFrames then table.insert(UISpecialFrames, w:GetName()) end
    local icon = w:CreateTexture(nil, "ARTWORK"); icon:SetSize(32, 32)
    icon:SetPoint("TOPLEFT", 20, -17); icon:SetTexture("Interface\\AddOns\\" .. addonName .. "\\assets\\icon")
    local title = label(w, "Max Camera Distance", 21, ACCENT); title:SetPoint("TOPLEFT", 62, -19)
    local version = label(w, Compat.GetAddonVersion(), 12, T.muted); version:SetPoint("TOPLEFT", 63, -45)
    local close = button(w, "X", 28, 28); self.closeButton = close; close:SetPoint("TOPRIGHT", -15, -15)
    close:SetScript("OnClick", function() w:Hide() end)
    local language = button(w, "", 145, 28); self.languageButton = language
    language:SetPoint("TOPRIGHT", -51, -15)
    language.text:SetJustifyH("LEFT")
    language.text:ClearAllPoints(); language.text:SetPoint("LEFT", 10, 0); language.text:SetPoint("RIGHT", -28, 0)
    dropArrow(language)
    local function languageRow()
        local info = { "reloadGroup", "languageOverride" }
        local option = ns.Config.options.args.reloadGroup.args.languageOverride
        return { option = option, info = info, name = self:Evaluate(option, "name", info, ""),
            desc = self:Evaluate(option, "desc", info, ""), below = language }
    end
    language:SetScript("OnClick", function()
        if self.choices and self.choices:IsShown() then self:CloseChoices() else self:ShowChoices(languageRow()) end
    end)
    language:SetScript("OnEnter", function() self:ShowDetails(languageRow()) end)
    -- The drag strip covers the whole title bar. On the same level it could
    -- take the clicks meant for these two buttons.
    close:SetFrameLevel(titleBar:GetFrameLevel() + 5)
    language:SetFrameLevel(titleBar:GetFrameLevel() + 5)
    self.profile = label(w, "", 13, T.muted); self.profile:SetPoint("TOPRIGHT", -60, -25); self.profile:SetWidth(430); self.profile:SetJustifyH("RIGHT")
    self.search = edit(w, 194); self.search:SetPoint("TOPLEFT", 18, -76)
    self.search:SetTextInsets(9, 35, 0, 0)
    self.clearSearch = button(w, "X", 25, 24)
    self.clearSearch:SetPoint("RIGHT", self.search, "RIGHT", -3, 0)
    self.clearSearch:SetScript("OnClick", function()
        if self.search:GetText() ~= "" then self.search:SetText("") end
        self.search:ClearFocus(); self.searchDelay = nil
        self:Rebuild(true); self:ShowDetails(nil)
    end)
    self.search:SetScript("OnTextChanged", function() self.searchDelay = 0.14; self.dirty = true end)
    self.search:SetScript("OnEscapePressed", function(e) e:SetText(""); e:ClearFocus() end)
    self.search:SetScript("OnEnterPressed", function(e) e:ClearFocus() end)
    self.searchHint = label(self.search, L.UI_SEARCH, 12, T.muted)
    self.searchHint:SetPoint("LEFT", self.search, "LEFT", 10, 0)
    self.nav = CreateFrame("ScrollFrame", nil, w)
    self.nav:SetPoint("TOPLEFT", 19, -117); self.nav:SetSize(194, 490)
    self.navChild = CreateFrame("Frame", nil, self.nav); self.navChild:SetSize(191, 1); self.nav:SetScrollChild(self.navChild)
    self.nav:EnableMouseWheel(true)
    self.nav:SetScript("OnVerticalScroll", function()
        for _, b in ipairs(self.navButtons) do if b:IsShown() then self:ClipControl(b, self.nav, true) end end
    end)
    self.nav:SetScript("OnMouseWheel", function(f, d) f:SetVerticalScroll(max(0, min(f:GetVerticalScrollRange(), f:GetVerticalScroll() - d * 40))) end)
    self.navButtons, self.pools = {}, {}
    local body = frame("Frame", nil, w); self.body = body; body:SetPoint("TOPLEFT", 225, -76); body:SetSize(538, 533); backdrop(body)
    self.pageTitle = label(body, "", 19, TEXT); self.pageTitle:SetPoint("TOPLEFT", 18, -16); self.pageTitle:SetWidth(330)
    self.resultCount = label(body, "", 11)
    self.resultCount:SetPoint("TOPRIGHT", -18, -20)
    self.resultCount:SetWidth(150); self.resultCount:SetJustifyH("RIGHT")
    self.scroll = CreateFrame("ScrollFrame", nil, body)
    self.scroll:SetPoint("TOPLEFT", 10, -52); self.scroll:SetSize(507, 467)
    self.content = CreateFrame("Frame", nil, self.scroll); self.content:SetSize(507, 1); self.scroll:SetScrollChild(self.content)
    self.measure = label(w, "", 14); self.measure:SetWidth(485); self.measure:Hide()
    self.navMeasure = label(w, "", 13); self.navMeasure:SetWidth(155); self.navMeasure:Hide()
    self.scroll:EnableMouseWheel(true)
    self.scroll:SetScript("OnMouseWheel", function(f, d)
        self:CloseChoices(); f:SetVerticalScroll(max(0, min(f:GetVerticalScrollRange(), f:GetVerticalScroll() - d * 64)))
    end)
    self.scroll:SetScript("OnVerticalScroll", function(_, value)
        self.scrollbar:SetValue(value); self:RenderVisible()
    end)
    self.scrollbar = CreateFrame("Slider", nil, body)
    self.scrollbar:SetOrientation("VERTICAL"); self.scrollbar:SetSize(12, 462); self.scrollbar:SetPoint("TOPRIGHT", -8, -55)
    self.scrollbar:SetThumbTexture("Interface\\Buttons\\UI-SliderBar-Button-Vertical")
    self.scrollbar:SetValueStep(1)
    self.scrollbar:SetScript("OnValueChanged", function(_, value)
        if math.abs(self.scroll:GetVerticalScroll() - value) > 0.1 then self.scroll:SetVerticalScroll(value) end
    end)
    self.empty = label(body, L.UI_NO_RESULTS, 14); self.empty:SetPoint("TOPLEFT", 24, -73); self.empty:SetWidth(480)
    local live = frame("Frame", nil, w)
    self.live = live
    live:SetSize(266, 132); live:SetPoint("TOPLEFT", 776, -76); backdrop(live)
    local caption = label(live, L.UI_DISTANCE .. " (" .. L.UI_YARDS .. ")", 13, T.muted)
    caption:SetPoint("TOPLEFT", 18, -18); caption:SetWidth(230)
    self.distanceValue = label(live, "", 28, ACCENT)
    self.distanceValue:SetPoint("TOPLEFT", 18, -48)
    bar(live, T.line, 230, 5, "BOTTOMLEFT", 18, 25)
    self.distanceFill = bar(live, ACCENT, 1, 5, "BOTTOMLEFT", 18, 25, "OVERLAY")
    local inspector = frame("Frame", nil, w); self.inspector = inspector; inspector:SetPoint("TOPLEFT", 776, -76); inspector:SetSize(266, 533); backdrop(inspector)
    self.detailScroll = CreateFrame("ScrollFrame", nil, inspector); self.detailScroll:SetPoint("TOPLEFT", 16, -18); self.detailScroll:SetSize(234, 496)
    self.detailChild = CreateFrame("Frame", nil, self.detailScroll); self.detailChild:SetSize(232, 500); self.detailScroll:SetScrollChild(self.detailChild)
    self.detailTitle = label(self.detailChild, "", 16, ACCENT); self.detailTitle:SetPoint("TOPLEFT", 0, 0); self.detailTitle:SetWidth(232)
    self.detailText = label(self.detailChild, "", 14); self.detailText:SetPoint("TOPLEFT", self.detailTitle, "BOTTOMLEFT", 0, -18); self.detailText:SetWidth(232)
    if self.detailText.SetSpacing then self.detailText:SetSpacing(4) end
    self.detailScroll:EnableMouseWheel(true)
    self.detailScroll:SetScript("OnMouseWheel", function(f, d) f:SetVerticalScroll(max(0, min(f:GetVerticalScrollRange(), f:GetVerticalScroll() - d * 50))) end)
    self.status = label(w, "", 12, T.muted); self.status:SetPoint("BOTTOMLEFT", 22, 27); self.status:SetWidth(810)
    local done = button(w, L.UI_CLOSE, 172, 30); self.doneButton = done; done:SetPoint("BOTTOMRIGHT", -19, 18)
    done:SetBackdropBorderColor(unpack(ACCENT)); done.text:SetTextColor(unpack(ACCENT))
    done:SetScript("OnClick", function() w:Hide() end)
    w:SetScript("OnHide", function()
        self.interacting = false
        self:CloseChoices(); if self.confirm then self.confirm.callback = nil; self.confirm:Hide() end
        self.search:ClearFocus()
        for _, pool in pairs(self.pools) do
            for _, f in ipairs(pool) do
                if f.number then f.number:ClearFocus() end
                if f.input then f.input:ClearFocus() end
            end
        end
    end)
    local tick, statusTick = 0, 0
    w:SetScript("OnUpdate", function(_, elapsed)
        tick, statusTick = tick + elapsed, statusTick + elapsed
        if tick < 0.05 then return end
        if self.searchDelay then self.searchDelay = self.searchDelay - tick end
        tick = 0
        if self.dirty and not self:IsBusy() and (not self.searchDelay or self.searchDelay <= 0) then
            local reset = self.searchDelay ~= nil; self.searchDelay = nil; self:Rebuild(reset)
        end
        shown(self.searchHint, self.search:GetText() == "")
        shown(self.clearSearch, self.search:GetText() ~= "")
        if statusTick >= 1 then
            statusTick = 0; self:UpdateStatus()
            -- Live texts depend on camera state. Update labels in place; a
            -- structural Rebuild still goes through the interaction guard.
            if not self.interacting then self:RefreshDynamicRows() end
        end
    end)
    w:RegisterEvent("DISPLAY_SIZE_CHANGED"); w:RegisterEvent("UI_SCALE_CHANGED")
    w:RegisterEvent("PLAYER_REGEN_DISABLED"); w:RegisterEvent("PLAYER_REGEN_ENABLED")
    w:SetScript("OnEvent", function(_, event)
        if event == "PLAYER_REGEN_DISABLED" then self:DetachSecureOverlays() end
        if event == "DISPLAY_SIZE_CHANGED" or event == "UI_SCALE_CHANGED" then self:FitScreen() end
        self:RequestRefresh()
    end)
    self:FitScreen(); self:ShowDetails(nil)
    self.clearSearch:Hide()
    w:Hide()
end

function UI:OpenEmbedded(host)
    if not self.window then self:Create() end
    self.window:Hide()
    self.embeddedHost = host
    self.window:SetParent(host); self.window:ClearAllPoints(); self.window:SetPoint("CENTER", host, "CENTER")
    self.window:SetFrameStrata(host:GetFrameStrata())
    self.window:SetFrameLevel(host:GetFrameLevel() + 1)
    self:SetStandaloneEscape(false); self:ConfigureLayout(true)
    self.window:Show(); self:FitScreen(); self:UpdateLabels()
    self.pageKey = self.pageKey or "overview"
    self:Rebuild(false); self:UpdateStatus()
    return true
end

function UI:Open()
    if not self.window then self:Create() end
    self.window:Hide()
    self.embeddedHost = nil
    self.window:SetParent(UIParent); self.window:ClearAllPoints(); self.window:SetPoint("CENTER")
    self.window:SetFrameStrata("DIALOG")
    self:SetStandaloneEscape(true); self:ConfigureLayout(false)
    self.window:Show(); self:FitScreen(); self:UpdateLabels()
    self.pageKey = self.pageKey or "overview"
    self:Rebuild(false); self:UpdateStatus()
    return true
end
