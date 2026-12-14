-- Native, lazy-created settings window. Uses basic frame APIs shared by the
-- current Retail, Classic and Forever clients; no AceGUI/SettingsPanel internals.
local addonName, ns = ...
local UI = {}
ns.SettingsWindow = UI
local Compat = ns.Compat
local unpack = unpack
local floor, min, max = math.floor, math.min, math.max
local GOLD = { 0.86, 0.69, 0.40 }
local TEXT = { 0.88, 0.83, 0.72 }
local BG = "Interface\\Tooltips\\UI-Tooltip-Background"
local EDGE = "Interface\\Tooltips\\UI-Tooltip-Border"
local L = setmetatable({}, { __index = function(_, key) return ns.Locale:Get(key) end })
local CONTROL_NAMES = { "check", "slider", "number", "control", "input", "labelHit", "open" }
local BANDS = {
    header = { 0.43, 0.34, 0.20, 0.22 },
    notice = { 0.55, 0.33, 0.10, 0.30 },
}
local SECTION_GAP = 12
-- Keep the landing page deliberately short; every entry reuses the original
-- option get/set/availability handlers and profile storage.
local OVERVIEW_SECTIONS = {
    { "generalSettings", { "manualMaxPreset", "maxZoomFactor" } },
    { "zoomSettings", { "reactiveZoom" } },
    { "smartSettings", { "autoCombatZoom", "zoomTransition" } },
    { "mountSettings", { "autoMountZoom" } },
    { "afkSettings", { "enableAFK" } },
    { "reloadGroup", { "quickStartHealer", "quickStartMelee", "quickStartGatherer", "quickStartMinimal",
        "minimapButton", "languageOverride" } },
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
    f:SetBackdrop({ bgFile = BG, edgeFile = EDGE, tile = true, tileSize = 16, edgeSize = 12,
        insets = { left = 3, right = 3, top = 3, bottom = 3 } })
    f:SetBackdropColor(unpack(color or { 0.07, 0.055, 0.045, 0.98 }))
    f:SetBackdropBorderColor(0.43, 0.34, 0.20, 1)
end
local function label(parent, text, size, color)
    local fs = parent:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    -- SetFont(file) discards the FontFamily alphabet fallbacks. Keep the
    -- inherited game font object so Cyrillic and Chinese work on English clients.
    if type(fs.SetFontHeight) == "function" then
        fs:SetFontHeight(size or 13)
    else
        fs:SetFontObject((size or 13) >= 16 and "GameFontNormalLarge" or
            ((size or 13) <= 12 and "GameFontNormalSmall" or "GameFontNormal"))
    end
    fs:SetTextColor(unpack(color or TEXT))
    fs:SetJustifyH("LEFT")
    fs:SetText(text or "")
    return fs
end
local function button(parent, text, width, height)
    local b = frame("Button", nil, parent)
    b:SetSize(width or 160, height or 28)
    backdrop(b, { 0.12, 0.10, 0.075, 1 })
    b.text = label(b, text)
    b.text:SetPoint("LEFT", 10, 0)
    b.text:SetPoint("RIGHT", -10, 0)
    b.text:SetJustifyH("CENTER")
    b:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")
    return b
end
local function edit(parent, width)
    local e = frame("EditBox", nil, parent)
    e:SetSize(width, 28)
    backdrop(e, { 0.025, 0.02, 0.015, 1 })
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
local function fold(text)
    text = clean(text):lower()
    for i, value in ipairs(upper) do text = text:gsub(value, lower[i]) end
    return text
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
        rows[#rows + 1] = { option = { type = "description" }, name = L.UI_OVERVIEW_DESC .. " " .. L.UI_WHEEL_HINT, info = {} }
        if ns.Config and ns.Config.BuildCameraSummaryText then
            local function summary() return ns.Config:BuildCameraSummaryText() end
            rows[#rows + 1] = { option = { type = "description" }, name = summary(), info = {}, dynamicName = summary }
        end
        for _, section in ipairs(OVERVIEW_SECTIONS) do
            local group = root.args[section[1]]
            if group and not self:Evaluate(group, "hidden", { section[1] }, false) then
                local sectionRows = {}
                for _, key in ipairs(section[2]) do
                    local option = group.args and group.args[key]
                    local info = { section[1], key }
                    if option and not self:Evaluate(option, "hidden", info, false) then
                        sectionRows[#sectionRows + 1] = {
                            option = option, info = info,
                            name = self:Evaluate(option, "name", info, ""),
                            desc = self:Evaluate(option, "desc", info, ""),
                            disabled = self:Evaluate(group, "disabled", { section[1] }, false)
                                or self:Evaluate(option, "disabled", info, false),
                            trail = (section[1] == "reloadGroup") and L.UI_QUICK_ACTIONS
                                or self:Evaluate(group, "name", { section[1] }, ""),
                        }
                    end
                end
                if #sectionRows > 0 then
                    rows[#rows + 1] = { option = { type = "header", mcdPage = section[1] ~= "reloadGroup" and section[1] or nil },
                        info = { section[1] }, name = (section[1] == "reloadGroup") and L.UI_QUICK_ACTIONS
                            or self:Evaluate(group, "name", { section[1] }, "") }
                    for _, row in ipairs(sectionRows) do rows[#rows + 1] = row end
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
            if not UI:Evaluate(o, "hidden", info, false) then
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
            walk(group, { pageKey }, self:Evaluate(group, "disabled", { pageKey }, false), group.name)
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
    self.measure:SetWidth((kind == "toggle" or kind == "multiselect") and 451 or 485)
    self.measure:SetText(text)
    local textHeight = self.measure:GetStringHeight()
    if kind == "description" then return max(38, textHeight + 23) end
    if kind == "header" then return max(36, textHeight + 22) + (gap or 0) end
    if kind == "range" then return max(88, textHeight + 61) end
    if kind == "select" or kind == "input" then return max(80, textHeight + 54) end
    return max(46, textHeight + 23)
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
    local text = row and row.desc or L.UI_HELP_DESC
    if row and row.disabled then text = text .. "\n\n|cffcda86c" .. L.UI_DISABLED .. "|r" end
    if row and row.trail then text = text .. "\n\n|cff9b8769" .. clean(row.trail) .. "|r" end
    self.detailText:SetText(text ~= "" and text or L.UI_HELP_DESC)
    self.detailChild:SetHeight(max(200, self.detailText:GetStringHeight() + self.detailTitle:GetStringHeight() + 25))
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
        overlay.text = label(panel, "", 15, GOLD)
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
        popup.title = label(popup, L.UI_SELECT, 14, GOLD)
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
    popup:SetPoint("TOPRIGHT", self.body, "TOPRIGHT", -16, -52)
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
    for i, key in ipairs(keys) do
        local selectedKey = key
        local b = popup.buttons[i]
        if not b then b = button(popup.child, "", 230, 29); popup.buttons[i] = b end
        b:ClearAllPoints(); b:SetPoint("TOPLEFT", 0, -(i - 1) * 31)
        b.choiceKey = selectedKey
        b.text:SetText(values[selectedKey]); b.text:SetJustifyH("LEFT")
        b:SetScript("OnClick", function() self:CloseChoices(); self:Apply(row, selectedKey) end)
        b:Show()
    end
    for i = #keys + 1, #popup.buttons do popup.buttons[i]:Hide() end
    popup.child:SetHeight(max(1, #keys * 31)); popup.scroll:SetVerticalScroll(0)
    popup:Show()
    for _, b in ipairs(popup.buttons) do if b:IsShown() then self:ClipControl(b, popup.scroll, true) end end
end

function UI:CreateRow(kind)
    local f = frame("Frame", nil, self.content)
    f.kind = kind
    f:EnableMouse(false)
    f.title = label(f, "", 13)
    -- Section bands and notices.
    f.band = f:CreateTexture(nil, "BACKGROUND")
    f.band:SetPoint("TOPLEFT", 4, 0); f.band:SetPoint("BOTTOMRIGHT", -4, 0)
    f.band:Hide()
    if kind ~= "header" and kind ~= "description" then
        f.surface = f:CreateTexture(nil, "BACKGROUND")
        f.surface:SetAllPoints()
        solid(f.surface, 0.11, 0.095, 0.072, 0.50)
    end
    local function focus()
        UI:ShowDetails(f.row)
        if f.surface then solid(f.surface, 0.18, 0.145, 0.10, 0.78) end
    end
    local function unfocus()
        if f.surface then solid(f.surface, 0.11, 0.095, 0.072, 0.50) end
    end
    f.title:SetPoint("TOPLEFT", 12, -11)
    f.title:SetWidth(485)
    f.title:SetJustifyV("TOP")
    if kind == "toggle" or kind == "multiselect" then
        local check = CreateFrame("CheckButton", nil, f)
        check:SetSize(25, 25); check:SetPoint("LEFT", 10, 0)
        check:SetNormalTexture("Interface\\Buttons\\UI-CheckBox-Up")
        check:SetPushedTexture("Interface\\Buttons\\UI-CheckBox-Down")
        check:SetHighlightTexture("Interface\\Buttons\\UI-CheckBox-Highlight", "ADD")
        check:SetCheckedTexture("Interface\\Buttons\\UI-CheckBox-Check")
        f.title:ClearAllPoints(); f.title:SetPoint("LEFT", 43, 0); f.title:SetWidth(451)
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
        hit:SetPoint("TOPLEFT", 40, 0); hit:SetPoint("BOTTOMRIGHT", 0, 0)
        hit:SetScript("OnClick", function() if f.row and not f.row.disabled then apply() end end)
        hit:SetScript("OnEnter", focus)
        hit:SetScript("OnLeave", unfocus)
        f.labelHit = hit
    elseif kind == "range" then
        local slider = frame("Slider", nil, f)
        slider:SetOrientation("HORIZONTAL"); slider:SetSize(376, 18)
        slider:SetPoint("BOTTOMLEFT", 13, 13)
        backdrop(slider, { 0.015, 0.012, 0.01, 1 })
        slider:SetThumbTexture("Interface\\Buttons\\UI-SliderBar-Button-Horizontal")
        if type(slider.SetObeyStepOnDrag) == "function" then slider:SetObeyStepOnDrag(true) end
        slider.low = label(f, "", 10, GOLD); slider.low:SetPoint("BOTTOMLEFT", 14, 0)
        slider.high = label(f, "", 10, GOLD); slider.high:SetPoint("BOTTOMRIGHT", -130, 0)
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
        local arrow = f.control:CreateTexture(nil, "ARTWORK")
        arrow:SetSize(20, 20); arrow:SetPoint("RIGHT", -6, 0)
        arrow:SetTexture("Interface\\Buttons\\UI-ScrollBar-ScrollDownButton-Up")
        f.control:SetScript("OnClick", function(self) UI:ShowDetails(f.row); UI:ShowChoices(f.row, self) end)
        f.control:SetScript("OnEnter", focus)
        f.control:SetScript("OnLeave", unfocus)
    elseif kind == "input" then
        f.input = edit(f, 362); f.input:SetPoint("BOTTOMLEFT", 12, 6)
        f.input:SetScript("OnEditFocusGained", function() UI.interacting = true; UI:ShowDetails(f.row) end)
        f.input:SetScript("OnEnter", focus)
        f.input:SetScript("OnLeave", unfocus)
        f.input:SetScript("OnEditFocusLost", function() UI.interacting = false; UI:RequestRefresh() end)
        f.control = button(f, L.UI_CREATE, 112, 28); f.control:SetPoint("BOTTOMRIGHT", -12, 6)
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
        f.title:SetTextColor(unpack(GOLD))
        f.title:ClearAllPoints(); f.title:SetPoint("BOTTOMLEFT", 14, 10); f.title:SetWidth(479)
        local line = f:CreateTexture(nil, "BORDER")
        line:SetHeight(1); line:SetPoint("BOTTOMLEFT", 4, 0); line:SetPoint("BOTTOMRIGHT", -4, 0)
        solid(line, 0.46, 0.34, 0.17, 0.85)
        f.mark = f:CreateTexture(nil, "BORDER")
        f.mark:SetWidth(3); f.mark:SetPoint("BOTTOMLEFT", 4, 1)
        solid(f.mark, unpack(GOLD))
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
    f:SetAlpha(row.disabled and 0.55 or 1)
    if f.surface then solid(f.surface, 0.11, 0.095, 0.072, 0.50) end
    f:EnableMouse(false)
    local o = row.option
    if f.check then
        f.check:SetChecked(self:Evaluate(o, "get", row.info, false, row.choice))
        enabled(f.check, not row.disabled)
    elseif f.slider then
        f.slider:SetMinMaxValues(o.min, o.max)
        f.slider:SetValueStep(o.step or 1)
        local value = self:Evaluate(o, "get", row.info, o.min)
        value = tonumber(value) or o.min
        f.slider:SetValue(value); enabled(f.slider, not row.disabled)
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
            local caption = self.navCaptions[captionIndex]
            if not caption then
                caption = label(self.navChild, "", 11, { 0.62, 0.53, 0.38 })
                caption:SetWidth(181)
                self.navCaptions[captionIndex] = caption
            end
            navY = navY + (captionIndex == 1 and 2 or 8)
            caption:ClearAllPoints(); caption:SetPoint("TOPLEFT", 6, -navY)
            caption:SetText(category); caption:Show()
            navY = navY + max(13, caption:GetStringHeight()) + 3
        end
        local b = self.navButtons[i]
        if not b then
            b = button(self.navChild, "", 191, 32); self.navButtons[i] = b
            b.dot = b:CreateTexture(nil, "OVERLAY")
            b.dot:SetSize(8, 8); b.dot:SetPoint("RIGHT", -10, 0)
            b.text:ClearAllPoints(); b.text:SetPoint("LEFT", 12, 0); b.text:SetPoint("RIGHT", -24, 0)
        end
        b.text:SetText(page.name); b.text:SetJustifyH("LEFT")
        -- Long translated names wrap instead of overflowing the button.
        self.navMeasure:SetText(page.name)
        local height = max(30, self.navMeasure:GetStringHeight() + 12)
        b:ClearAllPoints(); b:SetPoint("TOPLEFT", 0, -navY); b:SetHeight(height)
        navY = navY + height + 3
        if not b.selectedMarker then
            b.selectedMarker = b:CreateTexture(nil, "ARTWORK")
            b.selectedMarker:SetPoint("TOPLEFT", 3, -4)
            b.selectedMarker:SetPoint("BOTTOMLEFT", 3, 4)
            b.selectedMarker:SetWidth(3)
            solid(b.selectedMarker, unpack(GOLD))
        end
        shown(b.selectedMarker, self.pageKey == page.key)
        b.text:SetTextColor(unpack(self.pageKey == page.key and GOLD or TEXT))
        b:SetBackdropColor(self.pageKey == page.key and 0.23 or 0.08, 0.14, 0.08, 0.8)
        -- Green: the page's feature is on. Grey: switched off. None: no switch.
        local state = self:PageEnabled(page)
        if state == nil then
            b.dot:Hide()
        else
            if state then solid(b.dot, 0.40, 0.82, 0.45, 1) else solid(b.dot, 0.42, 0.40, 0.37, 1) end
            b.dot:Show()
        end
        b:SetScript("OnClick", function() self:SelectPage(item.key) end); b:Show()
        self:ClipControl(b, self.nav, true)
    end
    for i = captionIndex + 1, #self.navCaptions do self.navCaptions[i]:Hide() end
    for i = #self.pages + 1, #self.navButtons do self.navButtons[i]:Hide() end
    self.navChild:SetHeight(max(1, navY))
    for _, b in ipairs(self.navButtons) do
        if b:IsShown() then self:ClipControl(b, self.nav, true) end
    end
    local query = self.search:GetText()
    self.rows = self:CollectRows(self.pageKey, query)
    local y = 0
    for index, row in ipairs(self.rows) do
        local kind = row.option.type
        row.gap = (kind == "header" and index > 1) and SECTION_GAP or nil
        row.band = (kind == "header" and "header") or (row.option.mcdNotice and "notice") or nil
        local height = self:RowHeightFor(kind, row.name, row.gap)
        row.y, row.height = y, height
        y = y + height
    end
    self.content:SetHeight(max(1, y))
    if resetScroll then self.scroll:SetVerticalScroll(0)
    else self.scroll:SetVerticalScroll(min(self.scroll:GetVerticalScroll(), max(0, y - self.scroll:GetHeight()))) end
    self.scrollbar:SetMinMaxValues(0, max(0, y - self.scroll:GetHeight()))
    self.scrollbar:SetValue(self.scroll:GetVerticalScroll())
    shown(self.scrollbar, y > self.scroll:GetHeight())
    local title = L.UI_SEARCH_RESULTS
    if self.search:GetText() == "" then
        for _, page in ipairs(self.pages) do if page.key == self.pageKey then title = page.name end end
    end
    self.pageTitle:SetText(title)
    local count = 0
    for _, row in ipairs(self.rows) do
        if row.option.type ~= "header" and row.option.type ~= "description" then count = count + 1 end
    end
    self.resultCount:SetText(string.format(L.UI_RESULT_COUNT, count))
    shown(self.resultCount, query ~= "" or self.pageKey == "overview")
    shown(self.empty, #self.rows == 0)
    self.dirty = false
    self:RenderVisible()
end

function UI:SelectPage(key)
    self.pageKey = key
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
    if type(zoom) == "number" then text = text .. "  |  " .. L.UI_DISTANCE .. ": " .. string.format("%.1f / %g", zoom, Compat.MAX_CAMERA_YARDS) end
    self.status:SetText(text)
    self.profile:SetText(L.UI_CURRENT_PROFILE .. ": " .. db:GetCurrentProfile())
end

function UI:FitScreen()
    local host = self.embeddedHost or UIParent
    local width, height = host:GetWidth(), host:GetHeight()
    if width <= 0 or height <= 0 then return end
    local margin = self.embeddedHost and 0 or 24
    self.window:SetScale(max(0.1, min(1, (width - margin) / self.window:GetWidth(), (height - margin) / 670)))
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
    self.closeButton.text:SetText("X")
    self.doneButton.text:SetText(L.UI_CLOSE)
    if self.choices then self.choices.title:SetText(L.UI_SELECT) end
end

function UI:ConfigureLayout(embedded)
    self.window:SetSize(embedded and 790 or 1060, 670)
    self.body:SetHeight(embedded and 350 or 533)
    self.scroll:SetHeight(embedded and 284 or 467)
    self.scrollbar:SetHeight(embedded and 279 or 462)
    self.inspector:ClearAllPoints()
    if embedded then
        self.inspector:SetPoint("TOPLEFT", 225, -438)
        self.inspector:SetSize(538, 171)
    else
        self.inspector:SetPoint("TOPLEFT", 776, -76)
        self.inspector:SetSize(266, 533)
    end
    local width = embedded and 506 or 234
    self.detailScroll:SetSize(width, embedded and 135 or 496)
    self.detailChild:SetWidth(width - 2)
    self.detailTitle:SetWidth(width - 2); self.detailText:SetWidth(width - 2)
    self.profile:ClearAllPoints(); self.profile:SetPoint("TOPRIGHT", embedded and -20 or -60, -25)
    self.profile:SetWidth(embedded and 300 or 430)
    self.status:SetWidth(embedded and 740 or 810)
    shown(self.closeButton, not embedded); shown(self.doneButton, not embedded)
    self:ShowDetails(nil)
end

function UI:Create()
    local w = frame("Frame", "MaxCameraDistanceSettingsWindow", UIParent)
    self.window = w; w:SetSize(1060, 670); w:SetPoint("CENTER")
    w:SetFrameStrata("DIALOG"); backdrop(w)
    w:EnableMouse(true); w:SetMovable(true); w:SetClampedToScreen(true)
    local titleBar = CreateFrame("Frame", nil, w)
    titleBar:SetPoint("TOPLEFT", 0, 0); titleBar:SetPoint("TOPRIGHT", 0, 0); titleBar:SetHeight(68)
    titleBar:EnableMouse(true); titleBar:RegisterForDrag("LeftButton")
    titleBar:SetScript("OnDragStart", function() if not self.embeddedHost then w:StartMoving() end end)
    titleBar:SetScript("OnDragStop", function() w:StopMovingOrSizing() end)
    if UISpecialFrames then table.insert(UISpecialFrames, w:GetName()) end
    local icon = w:CreateTexture(nil, "ARTWORK"); icon:SetSize(32, 32)
    icon:SetPoint("TOPLEFT", 20, -17); icon:SetTexture("Interface\\AddOns\\" .. addonName .. "\\assets\\icon")
    local title = label(w, "Max Camera Distance", 21, GOLD); title:SetPoint("TOPLEFT", 62, -19)
    local version = label(w, Compat.GetAddonVersion(), 12); version:SetPoint("TOPLEFT", 63, -45)
    local close = button(w, "X", 28, 28); self.closeButton = close; close:SetPoint("TOPRIGHT", -15, -15)
    close:SetScript("OnClick", function() w:Hide() end)
    self.profile = label(w, "", 12); self.profile:SetPoint("TOPRIGHT", -60, -25); self.profile:SetWidth(430); self.profile:SetJustifyH("RIGHT")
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
    self.searchHint = label(w, L.UI_SEARCH, 12, { 0.50, 0.46, 0.39 })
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
    self.pageTitle = label(body, "", 17, GOLD); self.pageTitle:SetPoint("TOPLEFT", 18, -16); self.pageTitle:SetWidth(330)
    self.resultCount = label(body, "", 11)
    self.resultCount:SetPoint("TOPRIGHT", -18, -20)
    self.resultCount:SetWidth(150); self.resultCount:SetJustifyH("RIGHT")
    self.scroll = CreateFrame("ScrollFrame", nil, body)
    self.scroll:SetPoint("TOPLEFT", 10, -52); self.scroll:SetSize(507, 467)
    self.content = CreateFrame("Frame", nil, self.scroll); self.content:SetSize(507, 1); self.scroll:SetScrollChild(self.content)
    self.measure = label(w, "", 13); self.measure:SetWidth(485); self.measure:Hide()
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
    local inspector = frame("Frame", nil, w); self.inspector = inspector; inspector:SetPoint("TOPLEFT", 776, -76); inspector:SetSize(266, 533); backdrop(inspector)
    self.detailScroll = CreateFrame("ScrollFrame", nil, inspector); self.detailScroll:SetPoint("TOPLEFT", 16, -18); self.detailScroll:SetSize(234, 496)
    self.detailChild = CreateFrame("Frame", nil, self.detailScroll); self.detailChild:SetSize(232, 500); self.detailScroll:SetScrollChild(self.detailChild)
    self.detailTitle = label(self.detailChild, "", 16, GOLD); self.detailTitle:SetPoint("TOPLEFT", 0, 0); self.detailTitle:SetWidth(232)
    self.detailText = label(self.detailChild, "", 13); self.detailText:SetPoint("TOPLEFT", self.detailTitle, "BOTTOMLEFT", 0, -18); self.detailText:SetWidth(232)
    self.detailScroll:EnableMouseWheel(true)
    self.detailScroll:SetScript("OnMouseWheel", function(f, d) f:SetVerticalScroll(max(0, min(f:GetVerticalScrollRange(), f:GetVerticalScroll() - d * 50))) end)
    self.status = label(w, "", 11); self.status:SetPoint("BOTTOMLEFT", 22, 27); self.status:SetWidth(810)
    local done = button(w, L.UI_CLOSE, 172, 30); self.doneButton = done; done:SetPoint("BOTTOMRIGHT", -19, 18)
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
