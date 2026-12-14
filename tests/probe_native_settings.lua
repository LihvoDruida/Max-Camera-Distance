-- Native schema + UI controls, with no AceConfig/AceGUI registered anywhere.
local stub = dofile("tests/ui_stub.lua")
_G.CreateFrame = stub.CreateFrame
_G.UIParent = CreateFrame("Frame", "UIParent"); UIParent:SetSize(1920, 1080)
_G.UISpecialFrames = {}
_G.GetTime = function() return 0 end
_G.GetLocale = function() return arg[5] or "enUS" end
local cases = {
    retail = { "12.1.7", 120107, 1 }, ptr = { "12.2.0", 120200, 1 },
    era = { "1.15.9", 11509, 2 }, tbc = { "2.5.6", 20506, 5 },
    wrath = { "3.4.5", 30405, 11 }, titan = { "3.80.2", 38002, 11 },
    cata = { "4.4.2", 40402, 14 }, mists = { "5.5.4", 50504, 19 },
    forever = { "1.60.1", 16001, 1 },
    wod = { "6.2.4", 60200, 1 }, legion = { "7.3.5", 70300, 1 },
    bfa = { "8.3.7", 80300, 1 }, shadowlands = { "9.2.7", 90207, 1 },
    dragonflight = { "10.2.7", 100207, 1 }, tww = { "11.2.0", 110200, 1 },
}
_G.BackdropTemplateMixin = arg[3] ~= "legacy" and {} or nil
stub.legacyFonts = arg[3] == "legacy"
stub.legacyWidgets = arg[3] == "legacy"
local selected = cases[arg[1] or "retail"]
assert(selected, "unknown test flavor")
_G.GetBuildInfo = function() return selected[1], "69933", "2026", selected[2] end
_G.UnitName = function() return "Tester" end
_G.GetRealmName = function() return "Realm" end
_G.UnitClass = function() return "Druid", "DRUID" end
_G.UnitRace = function() return "Night Elf", "NightElf" end
_G.GetCameraZoom = function() return 18 end
_G.WOW_PROJECT_ID, _G.WOW_PROJECT_MAINLINE = selected[3], 1
_G.UnitNameUnmodified = UnitName
_G.UnitFactionGroup = function() return "Alliance" end
_G.GetCurrentRegionName = function() return arg[6] or (arg[1] == "titan" and "CN" or "EU") end
_G.GetCurrentRegion = function() return ({ US = 1, KR = 2, EU = 3, TW = 4, CN = 5 })[GetCurrentRegionName()] end
_G.strlenutf8 = function(s) return #s end
_G.securecallfunction = selected[2] >= 90000 and function(fn, ...) return fn(...) end or nil
local cvars = { cameraDistanceMaxZoomFactor = "2.6", cameraYawMoveSpeed = "180", cameraPitchMoveSpeed = "90",
    test_cameraOverShoulder = "0", test_cameraDynamicPitch = "0", CameraKeepCharacterCentered = "1",
    cameraZoomSpeed = "20", cameraReduceUnexpectedMovement = "0", SoftTargetIconGameObject = "1" }
_G.GetCVar = function(name) return cvars[name] end
_G.GetCVarDefault = GetCVar
_G.SetCVar = function(name, value) cvars[name] = tostring(value); return true end
_G.InCombatLockdown = function() return false end
_G.ReloadUI = function() end
_G.C_MountJournal = { GetMountIDs = function() return {} end, GetMountInfoByID = function() end, GetMountInfoExtraByID = function() end }
_G.C_AddOns = { GetAddOnMetadata = function() return "v11.0.0" end }
local registrations, categoryPanel = 0, nil
local function exposeSettings()
    if arg[3] == "legacy" then
        _G.InterfaceOptions_AddCategory = function(panel) registrations = registrations + 1; categoryPanel = panel end
    else
        _G.Settings = {
            RegisterCanvasLayoutCategory = function(panel, name)
                categoryPanel = panel
                assert(name == "Max Camera Distance")
                return { GetID = function() return 123 end }
            end,
            RegisterAddOnCategory = function() registrations = registrations + 1 end,
        }
    end
end
if arg[4] ~= "late" then exposeSettings() end
local ns = {}
local function load(path) assert(loadfile(path))("Max_Camera_Distance", ns) end
if arg[2] == "embedded" then
    -- Externals exist only in the built release directory, not in source.
    local packageRoot = os.getenv("MCD_PACKAGED_ROOT")
    assert(packageRoot and #packageRoot > 0, "embedded test requires MCD_PACKAGED_ROOT")
    load("Compatibility.lua")
    for _, path in ipairs({ "libs/LibStub/LibStub.lua",
        "libs/CallbackHandler-1.0/CallbackHandler-1.0.lua", "libs/AceDB-3.0/AceDB-3.0.lua" }) do
        load(packageRoot .. "/" .. path)
    end
end
for _, path in ipairs({ "Compatibility.lua", "locale/enUS.lua", "locale/ukUA.lua", "locale/zhCN.lua", "locale/deDE.lua", "locale/frFR.lua", "Locales.lua", "Compat.lua",
    "Contexts.lua", "Database.lua", "OptionsLayout.lua", "Config.lua", "SettingsWindow.lua", "SettingsIntegration.lua" }) do load(path) end
ns.Database:InitDB()
assert(ns.Config:SetupOptions())
assert(ns.Config:Open(), "standalone native UI does not open")
local ui = ns.SettingsWindow
assert(#ui:GetPages() >= 7, "visible pages were lost")
assert(LibStub("AceConfigDialog-3.0", true) == nil, "test must not borrow AceGUI")
assert(ui.window:GetName() == UISpecialFrames[1])
-- The landing page must be a usable quick-settings dashboard, not empty.
local quickRows = ui:CollectRows("overview", "")
assert(#quickRows >= 7, "overview has no actionable controls")
local quickKeys, quickCount = {}, 0
for _, row in ipairs(quickRows) do
    if row.info and row.info[2] then
        quickKeys[row.info[2]] = true; quickCount = quickCount + 1
        assert(row.option.type ~= "group", "overview renders nested group as a control")
    end
end
assert(quickKeys.maxZoomFactor and quickKeys.reactiveZoom and quickKeys.autoCombatZoom
    and quickKeys.autoMountZoom and quickKeys.minimapButton,
    "quick dashboard lost a primary camera control")
assert(ui.resultCount:GetText():match(tostring(quickCount)), "quick-setting count incorrect")
-- Search can be cleared without switching pages or leaving focus behind.
ui.search:SetText(ns.Locale:Get("MAX_ZOOM_FACTOR"))
ui:Rebuild(true)
assert(ui.resultCount:IsShown() and ui.pageTitle:GetText() == ns.Locale:Get("UI_SEARCH_RESULTS"))
assert(#ui.rows > 0 and #ui:CollectRows("overview", "no-match-xyz-2026") == 0, "search filter ineffective")
stub.Click(ui.clearSearch)
assert(ui.search:GetText() == "" and ui.pageTitle:GetText() == ns.Locale:Get("UI_OVERVIEW"),
    "clear-search button failed to restore overview")
assert(#ui.rows == #quickRows, "clear-search did not recover dashboard")
-- A visible row must not re-read its getter on every scroll/render pass.
ui:SelectPage("generalSettings")
local readProbe
for _, row in ipairs(ui.rows) do
    if row.option.type == "range" and not row.disabled then readProbe = row; break end
end
assert(readProbe)
local originalGet = readProbe.option.get
local readCount = 0
readProbe.option.get = function(...)
    readCount = readCount + 1
    return originalGet(...)
end
ui:Rebuild(false)
local afterBind = readCount
ui:RenderVisible(); ui:RenderVisible()
assert(readCount == afterBind, "visible scrolling unnecessarily rebinds unchanged controls")
readProbe.option.get = originalGet

assert(not ns.Config.options.args.presetSettings, "old preset page still duplicates activities")
-- Stage 4 layout: combat rules and activity distances on separate pages, no
-- one-button page, and the full reset next to the profiles.
local smartArgs = ns.Config.options.args.smartSettings.args
assert(smartArgs.combatZoomOnPlayer and smartArgs.zoomTransition and not smartArgs.activities_pve,
    "combat page still carries the activity distances")
assert(ns.Config.options.args.activitySettings.args.combatMinZoom, "normal distance missing from activity page")
assert(not ns.Config.options.args.extraFeatures, "one-button Extra Features page is back")
assert(ns.Config.options.args.profiles.args.resetBtn and not ns.Config.options.args.reloadGroup.args.resetBtn,
    "full reset still sits next to Reload UI")
-- Renamed options stay findable by the names players already know.
if GetLocale() == "enUS" and ns.Locale:GetActiveLocale() == "enUS" then
    for _, case in ipairs({
        { "soft target", ns.Compat.SupportsSoftTargetIcons() },
        { "reduce unexpected movement", ns.Compat.HasCVar("cameraReduceUnexpectedMovement") },
        { "client zoom speed", ns.Compat.HasCVar("cameraZoomSpeed") },
    }) do
        if case[2] then
            assert(#ui:CollectRows("overview", case[1]) > 0, "search lost the old name " .. case[1])
        end
    end
end
for _, page in ipairs(ui:GetPages()) do
    ui:SelectPage(page.key)
    local controls = 0
    for _, row in ipairs(ui.rows) do
        local kind = row.option.type
        if kind ~= "description" and kind ~= "header" then controls = controls + 1 end
    end
    assert(page.key == "gamePadSettings" or controls <= 20,
        page.key .. " shows " .. controls .. " controls; split the page")
end
assert(ns.Config.options.args.mountSettings.args.mountZoomPreset, "mount preset separated from mount settings")
assert(ns.Config.options.args.zoomSettings.args.reactiveZoom, "wheel settings not grouped")
assert(ns.Config.options.args.afkSettings.args.enableAFK, "AFK settings missing")
local afkOptions = ns.Config.options.args.afkSettings.args
assert(afkOptions.afkZoomDistance.max == ns.Compat.MAX_CAMERA_YARDS, "wrong AFK slider range")
local profile = ns.Database.db.profile
profile.afkMode, profile.afkZoomOut = true, true
assert(not afkOptions.afkZoomDistance.disabled(), "AFK slider disabled")
afkOptions.afkZoomDistance.set(nil, 5.5)
assert(afkOptions.afkZoomDistance.get() == 5.5, "AFK slider did not save distance")
profile.afkZoomOut = false
assert(afkOptions.afkZoomDistance.disabled(), "AFK slider enabled after opt-out")
profile.afkMode = false

if stub.legacyWidgets then
    assert((stub.legacyColorWrites or 0) > 0, "legacy texture color fallback was not used")
end
local groups = setmetatable({}, { __index = function(_, key)
    return ns.Config.options.args.activitySettings.args[key]
        or (ns.Config.options.args.pvpActivitySettings and ns.Config.options.args.pvpActivitySettings.args[key])
end })
for _, id in ipairs(ns.Contexts.ORDER) do
    local def = ns.Contexts.DEFINITIONS[id]
    local group = groups["activities_" .. def.kind]
    local activity = group and group.args[id]
    assert((activity ~= nil) == ns.Contexts:IsSupported(id), "wrong client activity " .. id)
    if activity then
        assert(activity.args["ctxPreset_" .. id] and activity.args["ctxSlider_" .. id]
            and activity.args["ctxDelay_" .. id], "activity controls split across pages")
    end
end
local modes = ns.Config.options.args.mountSettings.args.mountZoomMode.values()
assert((modes.flying ~= nil) == (arg[1] ~= "era"), "Era exposes flying-only mount mode")
assert((modes.skyriding ~= nil) == ns.Compat.SupportsSkyriding())

-- Every page and all scrollbar positions exercise actual row creation/binding.
for _, page in ipairs(ui:GetPages()) do
    ui:SelectPage(page.key)
    local range = ui.scroll:GetVerticalScrollRange()
    for offset = 0, range + 467, 220 do ui.scroll:SetVerticalScroll(offset) end
    for kind, pool in pairs(ui.pools) do
        assert(#pool < 30, "virtualization creates too many " .. kind .. " widgets")
    end
end
local search = ui:CollectRows("overview", ns.Locale:Get("MAX_ZOOM_FACTOR"):upper())
assert(#search > 0, "global search does not find non-overview settings")
-- The language is account-wide: an old per-profile choice is adopted once,
-- and later profile switches no longer change it.
_G.MaxCameraDistanceDB.global = nil
rawset(ns.Database.db.profile, "language", "ukUA")
assert(ns.Locale:GetOverride() == "ukUA", "legacy per-profile language was not migrated")
assert(_G.MaxCameraDistanceDB.global.language == "ukUA", "migrated language was not stored globally")
local languageProfile = ns.Database.db.profile
ns.Database.db.profile = setmetatable({ language = "deDE" }, { __index = languageProfile })
assert(ns.Locale:GetOverride() == "ukUA", "switching profile changed the addon language")
ns.Database.db.profile = languageProfile
ns.Config.options = nil; ns.Config:SetupOptions()
assert(#ui:CollectRows("overview", "МАКСИМАЛЬНА") > 0, "uppercase Ukrainian search fails")
assert(#ui:CollectRows("overview", "impossible-search-no-match") == 0)
ui:SelectPage("generalSettings")
local sliderRow
for _, row in ipairs(ui.rows) do if row.option.type == "range" and not row.disabled then sliderRow = row; break end end
assert(sliderRow)
ui:Apply(sliderRow, sliderRow.option.min)
assert(sliderRow.option.get(sliderRow.info) == sliderRow.option.min, "range setter disconnected")
local before = sliderRow.option.get(sliderRow.info)
sliderRow.disabled = true; ui:Apply(sliderRow, sliderRow.option.max)
assert(sliderRow.option.get(sliderRow.info) == before, "disabled setting still writes")

ui:SelectPage("profiles")
local p = ns.Config.options.args.profiles.args
local create = { option = p.create, info = { "profiles", "create" }, name = "Create", desc = "" }
ui:Apply(create, "My test profile")
assert(ns.Database.db:GetCurrentProfile() == "My test profile")
ns.Database.db.profile.maxZoomFactor = 31
local original = "Tester - Realm"
ns.Database.db:SetProfile(original)
local copy = { option = p.copy, info = { "profiles", "copy" }, name = "Copy", desc = "" }
ui:Apply(copy, "My test profile")
assert(ui.confirm:IsShown(), "destructive profile copy lacks confirmation")
assert(ns.Database.db.profile.maxZoomFactor ~= 31, "copy runs before confirmation")
local commit = ui.confirm.callback; ui.confirm:Hide(); commit()
assert(ns.Database.db.profile.maxZoomFactor == 31)
ns.Database.db.profile.maxZoomFactor = 25
assert(ns.Database.db.profiles["My test profile"].maxZoomFactor == 31, "copy aliases source data")
assert(p.reset == nil, "profiles page shows two reset buttons")
local reset = { option = p.resetBtn, info = { "profiles", "resetBtn" }, name = "Reset", desc = "" }
-- A specialization can switch profiles while confirmation is open.
ui:Apply(reset)
ns.Database.db:SetProfile("My test profile")
commit = ui.confirm.callback; ui.confirm:Hide(); commit()
assert(ns.Database.db.profile.maxZoomFactor == 31, "stale confirmation reset a different profile")
ns.Database.db:SetProfile(original)
ui:Apply(reset); assert(ui.confirm:IsShown())
commit = ui.confirm.callback; ui.confirm:Hide(); commit()
assert(ns.Database.db.profile.maxZoomFactor == ns.Database:GetDefaultProfile().maxZoomFactor)
local choose = { option = p.choose, info = { "profiles", "choose" }, name = "Choose", desc = "" }
ui:ShowChoices(choose)
assert(ui.choices:IsShown() and #ui.choices.buttons >= 2)
ui:CloseChoices()

-- Defined choice ordering beats translated alphabetic order.
local sorted = { option = { type = "select", values = { a = "Z", b = "A", c = "C" },
    sorting = function() return { "a", "a", "missing", "b" } end }, info = {}, name = "Ordering", desc = "" }
ui:ShowChoices(sorted)
assert(ui.choices.buttons[1].choiceKey == "a" and ui.choices.buttons[2].choiceKey == "b"
    and ui.choices.buttons[3].choiceKey == "c")
ui:CloseChoices()
-- Scrolling during a drag must not rebind the slider to a different setting.
ui:SelectPage("generalSettings")
local dragging
for _, f in ipairs(ui.pools.range) do if f:IsShown() and not f.row.disabled then dragging = f; break end end
assert(dragging)
local originalRow = dragging.row
stub.Script(dragging.slider, "OnMouseDown")
dragging.slider:SetValue(originalRow.option.max)
ui.scroll:SetVerticalScroll(180)
assert(dragging.row == originalRow, "dragged slider writes to a recycled option")
stub.Script(dragging.slider, "OnMouseUp")
assert(originalRow.option.get(originalRow.info) == originalRow.option.max)
-- Repeated wheel ticks on a numeric slider must not discard the first tick
-- while a deferred UI repaint is pending.
ui:SelectPage("generalSettings")
local wheelControl
for _, f in ipairs(ui.pools.range) do
    if f:IsShown() and not f.row.disabled and f.row.option.max - f.row.option.min >= 3 * (f.row.option.step or 1) then
        wheelControl = f; break
    end
end
assert(wheelControl)
local wheelRow = wheelControl.row
local step = wheelRow.option.step or 1
ui:Apply(wheelRow, wheelRow.option.min)
ui:Rebuild(false)
-- Pool controls may rebind after the preceding application.
for _, f in ipairs(ui.pools.range) do
    if f:IsShown() and f.row.option == wheelRow.option then wheelControl = f; break end
end
-- A plain wheel over a slider scrolls the page and never changes the value.
_G.IsShiftKeyDown = function() return false end
stub.Script(wheelControl.slider, "OnMouseWheel", 1)
assert(math.abs(wheelRow.option.get(wheelRow.info) - wheelRow.option.min) < 0.0001,
    "plain wheel over a slider changed its value")
_G.IsShiftKeyDown = function() return true end
stub.Script(wheelControl.slider, "OnMouseWheel", 1)
stub.Script(wheelControl.slider, "OnMouseWheel", 1)
_G.IsShiftKeyDown = nil
assert(math.abs(wheelRow.option.get(wheelRow.info) - (wheelRow.option.min + 2 * step)) < 0.0001,
    "two immediate wheel ticks were lost or merged")
local safeZoom = GetCameraZoom
_G.GetCameraZoom = function() error("camera unavailable") end
assert(pcall(function() ui:UpdateStatus() end), "status panel crashes on camera API error")
_G.GetCameraZoom = safeZoom
-- The diagnostic snapshot changes while the page remains open.
local liveValue = "Before"
ns.Config.options.args.debugSettings.args.statusSnapshot.name = function() return liveValue end
ui:SelectPage("debugSettings")
liveValue = "After"
stub.Script(ui.window, "OnUpdate", 1.1); stub.Script(ui.window, "OnUpdate", 0.1)
local liveUpdated = false
for _, row in ipairs(ui.rows) do if row.name == "After" then liveUpdated = true end end
assert(liveUpdated, "diagnostic snapshot stays stale until reopening")

-- 10 s idle on the diagnostics page and on the overview: labels refresh, but
-- the structure (page sort, row measuring) must not be rebuilt every second.
local realRebuild, rebuilds = ui.Rebuild, 0
ui.Rebuild = function(...) rebuilds = rebuilds + 1; return realRebuild(...) end
for _, pageKey in ipairs({ "debugSettings", "overview" }) do
    ui:SelectPage(pageKey)
    stub.Script(ui.window, "OnUpdate", 0.1)
    rebuilds = 0
    for i = 1, 200 do
        liveValue = (i % 40 == 0) and ("Tick " .. i) or liveValue
        stub.Script(ui.window, "OnUpdate", 0.05)
    end
    assert(rebuilds == 0, pageKey .. ": idle page rebuilt " .. rebuilds .. " times in 10 s")
end
ui:SelectPage("debugSettings")
stub.Script(ui.window, "OnUpdate", 1.1)
local tickUpdated = false
for _, row in ipairs(ui.rows) do if row.name == liveValue then tickUpdated = true end end
assert(tickUpdated, "in-place label refresh lost the latest diagnostic text")
ui:SelectPage("overview")
local summaryRow = false
for _, row in ipairs(ui.rows) do if row.dynamicName then summaryRow = true end end
assert(summaryRow, "overview has no live camera decision summary")
ui.Rebuild = realRebuild

-- Stage 6: an event-driven rebuild must not close an open list or drop a
-- number the player is typing.
ui:SelectPage("generalSettings")
stub.Script(ui.window, "OnUpdate", 0.1)
local selectRow
for _, row in ipairs(ui.rows) do if row.option.type == "select" and not row.disabled then selectRow = row; break end end
assert(selectRow, "no select row to open")
ui:ShowChoices(selectRow)
local busyRebuilds = 0
local plainRebuild = ui.Rebuild
ui.Rebuild = function(...) busyRebuilds = busyRebuilds + 1; return plainRebuild(...) end
ns.Config:NotifyChange()
stub.Script(ui.window, "OnUpdate", 0.1)
assert(ui.choices:IsShown() and busyRebuilds == 0, "a refresh closed the open choice list")
ui:CloseChoices()
stub.Script(ui.window, "OnUpdate", 0.1)
assert(busyRebuilds == 1, "deferred rebuild did not run after the list closed")
local numberFrame
for _, f in ipairs(ui.pools.range or {}) do if f:IsShown() and not f.row.disabled then numberFrame = f; break end end
assert(numberFrame and numberFrame.number, "no numeric input to edit")
stub.Script(numberFrame.number, "OnEditFocusGained")
numberFrame.number:SetText("12.5")
ns.Config:NotifyChange()
stub.Script(ui.window, "OnUpdate", 0.1); stub.Script(ui.window, "OnUpdate", 1.1)
assert(numberFrame.number:GetText() == "12.5" and busyRebuilds == 1, "a refresh replaced the number being typed")
stub.Script(numberFrame.number, "OnEditFocusLost")
ui.Rebuild = plainRebuild
-- Standalone window on a 900 x 600 screen: scaled to fit, not clipped.
do
    local parent = ui.window:GetParent()
    local w, h = UIParent:GetWidth(), UIParent:GetHeight()
    UIParent:SetSize(900, 600)
    ui:FitScreen()
    assert(ui.window.scale * ui.window:GetWidth() <= 900 and ui.window.scale * 670 <= 600,
        "standalone window does not fit 900 x 600")
    UIParent:SetSize(w, h); ui:FitScreen()
end

-- Language switch applies live and never calls the protected reload API.
do
    local reloads = 0
    local savedC_UI, savedReloadUI = _G.C_UI, _G.ReloadUI
    _G.C_UI = { Reload = function() reloads = reloads + 1 end }
    _G.ReloadUI = function() reloads = reloads + 1 end
    local languageRow
    for _, row in ipairs(ui:CollectRows("overview", "")) do
        if row.info[2] == "languageOverride" then languageRow = row end
    end
    assert(languageRow, "language selector missing from Overview")
    ui:Apply(languageRow, "deDE")
    assert(reloads == 0, "changing the language called the protected reload API")
    assert(ns.Locale:GetActiveLocale() == "deDE", "language did not switch")
    stub.Script(ui.window, "OnUpdate", 0.1)
    assert(ui.pageTitle:GetText() == ns.Config.options.args[ui.pageKey].name
        and ui.doneButton.text:GetText() == ns.LocaleData.deDE.UI_CLOSE, "open window kept the old language")
    local smartName = ns.Config.options.args.smartSettings.name
    assert(smartName == ns.LocaleData.deDE.COMBAT_SETTINGS, "option tree kept the old language: " .. tostring(smartName))
    -- The Reload UI button is covered by a secure /reload macro button.
    ui:SelectPage("overview")
    local reloadOption = ns.Config.options.args.reloadGroup.args.reloadBtn
    assert(reloadOption.secureMacro == "/reload", "reload button has no secure macro")
    local fake = { control = stub.CreateFrame("Button") }
    ui:BindSecureMacro(fake, "/reload")
    assert(fake.secure and fake.secure:GetAttribute("type") == "macro"
        and fake.secure:GetAttribute("macrotext") == "/reload", "secure reload overlay not configured")
    reloadOption.func()
    assert(reloads == 0, "reload button fallback called the protected reload API")
    ns.Locale:SetOverride("client"); ns.Config.options = nil; ns.Config:SetupOptions()
    local expected = ({ zhTW = "zhCN", enGB = "enUS" })[GetLocale()]
        or (ns.Locale:IsSupported(GetLocale()) and GetLocale()) or "enUS"
    assert(ns.Locale:GetActiveLocale() == expected,
        "client locale " .. GetLocale() .. " resolved to " .. ns.Locale:GetActiveLocale() .. ", expected " .. expected)
    _G.C_UI, _G.ReloadUI = savedC_UI, savedReloadUI
end

-- The game AddOns category embeds the complete renderer, without AceGUI.
local integration = ns.SettingsIntegration
if arg[4] == "late" then
    assert(not integration.registered and registrations == 0)
    exposeSettings()
    stub.Script(integration.events, "OnEvent", "ADDON_LOADED", "Blizzard_Settings")
end
assert(integration.registered and registrations == 1 and categoryPanel == integration.panel)
for i = 1, 3 do integration:Register() end
assert(registrations == 1, "game category registered twice")
local host = integration.panel
host:SetSize(760, 590); host:Show()
assert(ui.embeddedHost == host and ui.window:GetParent() == host and ui.window:IsShown())
assert(ui.window.scale * ui.window:GetWidth() <= host:GetWidth())
assert(ui.window.scale * ui.window:GetHeight() <= host:GetHeight())
assert(not ui.closeButton:IsShown() and not ui.doneButton:IsShown())
assert(#UISpecialFrames == 0, "embedded renderer captures Escape from the game settings window")
ui:SelectPage("generalSettings")
assert(#ui.rows > 0, "embedded settings only show a launcher")
assert(ui.body:GetHeight() == 350 and ui.inspector:GetWidth() == 538)
host:Hide(); assert(not ui.window:IsShown())
ui:Open()
assert(ui.window:GetParent() == UIParent and not ui.embeddedHost)
assert(ui.window:GetWidth() == 1060 and ui.scroll:GetHeight() == 467)
assert(ui.doneButton:IsShown() and #UISpecialFrames == 1)
local embeddedCount = #stub.objects
for i = 1, 3 do
    host:Show(); host:Hide(); ui:Open()
end
assert(#stub.objects == embeddedCount, "switching embedded/standalone duplicates controls")

-- Rows are layout frames: only actual controls receive clicks/highlights.
for _, pool in pairs(ui.pools) do
    for _, rowFrame in ipairs(pool) do
        assert(not rowFrame.highlightTexture, "layout row still has a duplicate highlight")
        assert(not rowFrame.mouseEnabled, "layout row intercepts clicks")
        assert(not rowFrame:GetScript("OnClick"), "layout row duplicates a control action")
    end
end
-- Keep the game FontFamily; SetFont(file) would flatten alphabet fallback.
for _, o in ipairs(stub.objects) do
    if o.kind == "FontString" then assert(o.fontFamily, "font alphabet fallback was discarded") end
end
for _, locale in ipairs({ "ukUA", "zhCN", "deDE", "frFR" }) do
    for key in pairs(ns.LocaleData.enUS) do
        if key:match("^UI_") then assert(ns.LocaleData[locale][key], locale .. " lacks " .. key) end
    end
    ns.Locale:SetOverride(locale)
    ns.Config.options = nil; ns.Config:SetupOptions()
    assert(ns.Locale:Get("UI_OVERVIEW") == ns.LocaleData[locale].UI_OVERVIEW)
    ui:SelectPage("overview")
    assert(ui.pageTitle:GetText() == ns.LocaleData[locale].UI_OVERVIEW)
end
-- Rebalanced navigation: categories, status dots, off notices, Overview links.
local pages = ui:GetPages()
assert(pages[1].key == "overview" and pages[1].category == nil, "overview must stay first and uncategorised")
for i = 2, #pages do assert(pages[i].category, "page without navigation category: " .. pages[i].key) end
local profile = ns.Database.db.profile
local function pageEntry(key)
    for _, entry in ipairs(ui:GetPages()) do if entry.key == key then return entry end end
end
local savedMount = profile.autoMountZoom
profile.autoMountZoom = false
assert(ui:PageEnabled(pageEntry("mountSettings")) == false, "status dot ignores the page switch")
assert(ui:CollectRows("mountSettings", "")[1].option.mcdNotice, "switched-off page lacks a notice")
profile.autoMountZoom = true
assert(ui:PageEnabled(pageEntry("mountSettings")) == true)
assert(not ui:CollectRows("mountSettings", "")[1].option.mcdNotice, "enabled page still shows the notice")
assert(not ui:CollectRows("smartSettings", "")[1].option.mcdNotice, "partially independent page shows a notice")
profile.autoMountZoom = savedMount
local links = 0
for _, row in ipairs(ui:CollectRows("overview", "")) do
    if row.option.mcdPage then
        links = links + 1
        assert(ns.Config.options.args[row.option.mcdPage], "overview links a missing page")
    end
end
assert(links >= 3, "overview sections lack page links")
ui:Rebuild(true)

-- Number fields save when focus leaves them; Esc restores the stored value.
ui:SelectPage("generalSettings"); ui:Rebuild(true)
local numberRow
for _, f in ipairs(ui.pools.range or {}) do
    if f:IsShown() and not f.row.disabled then numberRow = f; break end
end
assert(numberRow, "no editable slider on the general page")
local option, info = numberRow.row.option, numberRow.row.info
local target = option.get(info) == option.max and option.min or option.max
numberRow.number:SetText(string.format("%g", target))
stub.Script(numberRow.number, "OnEditFocusLost")
assert(math.abs(option.get(info) - target) < 0.0001, "typed value lost when focus moved away")
numberRow.number:SetText("abc")
stub.Script(numberRow.number, "OnEscapePressed")
assert(numberRow.number:GetText() == string.format("%g", target), "Esc does not restore the stored value")
assert(math.abs(option.get(info) - target) < 0.0001, "Esc changed the stored value")

-- A toggle's label is clickable.
ui:SelectPage("mountSettings"); ui:Rebuild(true)
local toggleRow
for _, f in ipairs(ui.pools.toggle or {}) do
    if f:IsShown() and not f.row.disabled then toggleRow = f; break end
end
assert(toggleRow and toggleRow.labelHit, "toggle has no label click target")
local beforeToggle = toggleRow.row.option.get(toggleRow.row.info) and true or false
stub.Script(toggleRow.labelHit, "OnClick")
assert((toggleRow.row.option.get(toggleRow.row.info) and true or false) == not beforeToggle, "label click did not toggle")
stub.Script(toggleRow.labelHit, "OnClick")

-- Confirmation texts get exactly one question mark.
ui:Confirm("Reset This Page", function() end)
assert(ui.confirm.text:GetText():find("Reset This Page?\n", 1, true), "confirmation lacks its question mark")
ui:Confirm("Really?", function() end)
assert(not ui.confirm.text:GetText():find("??", 1, true), "confirmation doubles the question mark")
ui.confirm.callback = nil; ui.confirm:Hide()
ui:SelectPage("overview")

local control = stub.CreateFrame("Button")
ui.scroll.testTop, ui.scroll.testBottom = 100, 20
control.testTop, control.testBottom = 110, 80
ui:ClipControl(control, ui.scroll, true)
assert(control.hitInsets[3] == 10 and control.mouseEnabled, "top partial row input not clipped")
control.testTop, control.testBottom = 40, 10
ui:ClipControl(control, ui.scroll, true)
assert(control.hitInsets[4] == 10 and control.mouseEnabled, "bottom partial row input not clipped")
control.testTop, control.testBottom = 130, 110
ui:ClipControl(control, ui.scroll, true)
assert(not control.mouseEnabled, "offscreen control still clickable")
control.testTop, control.testBottom = 80, 60
ui:ClipControl(control, ui.scroll, true)
assert(control.mouseEnabled and control.hitInsets[3] == 0 and control.hitInsets[4] == 0,
    "pooled control retains old clipping after scrolling")
ui.scroll.testTop, ui.scroll.testBottom = nil, nil

-- Small screens keep the entire window inside the available UI rectangle.
UIParent:SetSize(900, 600); ui:FitScreen()
assert(ui.window.scale * 1060 <= 900 and ui.window.scale * 670 <= 600)
local count = #stub.objects
for i = 1, 12 do ns.Config:Open(); ui.window:Hide() end
assert(#stub.objects == count, "reopening grows frame count")
print("probe_native_settings: PASS " .. (arg[1] or "retail") .. "/" .. (arg[2] or "fallback") .. " locale=" .. GetLocale() .. " region=" .. GetCurrentRegionName() .. " (strict controls, pages, search, profiles, pooling)")
