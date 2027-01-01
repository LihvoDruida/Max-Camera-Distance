local addonName, ns = ...
local LibStub = _G.LibStub
ns.Core = ns.Core or {}
local Core = ns.Core
local frame = CreateFrame("Frame")
local Compat = ns.Compat or {}
local L = setmetatable({}, {
    __index = function(_, key)
        if ns.Locale and ns.Locale.Get then
            return ns.Locale:Get(key)
        end
        local aceLocale = (LibStub and LibStub("AceLocale-3.0", true))
        local tbl = aceLocale and aceLocale:GetLocale(addonName, true)
        local value = tbl and tbl[key]
        if value ~= nil then
            return value
        end
        return key
    end,
})

-- Static Bindings.xml labels. Using _G[...] keeps the intentional binding
-- globals explicit without introducing accidental Lua globals in this file.
_G["BINDING_HEADER_MAXCAMDISTANCE"] = L["BINDING_HEADER_MAXCAMDISTANCE"] or "Max Camera Distance"
_G["BINDING_NAME_MAXCAMDIST_TOGGLE_SHOULDER"] = L["BINDING_TOGGLE_SHOULDER"] or "Toggle shoulder camera (current context)"
_G["BINDING_NAME_MAXCAMDIST_SWAP_SHOULDER"] = L["BINDING_SWAP_SHOULDER"] or "Swap shoulder side"
_G["BINDING_NAME_MAXCAMDIST_CENTER_SHOULDER"] = L["BINDING_CENTER_SHOULDER"] or "Center shoulder camera"
_G["BINDING_NAME_MAXCAMDIST_OPEN_CAMERA_SETTINGS"] = L["BINDING_OPEN_CAMERA_SETTINGS"] or "Open camera settings"
_G["BINDING_NAME_MAXCAMDIST_PEEK"] = L["BINDING_PEEK"] or "Look out to max distance (hold)"
_G["BINDING_NAME_MAXCAMDIST_TOGGLE_COMBAT_ZOOM"] = L["BINDING_TOGGLE_COMBAT_ZOOM"] or "Toggle combat zoom"
_G["BINDING_NAME_MAXCAMDIST_TOGGLE_MOUNT_ZOOM"] = L["BINDING_TOGGLE_MOUNT_ZOOM"] or "Toggle mount zoom"
_G["BINDING_NAME_MAXCAMDIST_NEXT_PRESET"] = L["BINDING_NEXT_PRESET"] or "Next distance preset"
_G["BINDING_NAME_MAXCAMDIST_PREV_PRESET"] = L["BINDING_PREV_PRESET"] or "Previous distance preset"

local USES_MODERN_API = Compat.USES_MODERN_API and true or false

-- Cached globals
local UnitExists = UnitExists
local UnitIsDeadOrGhost = UnitIsDeadOrGhost
local UnitIsDead = UnitIsDead
local UnitIsGhost = UnitIsGhost
local C_Timer = ns.Timer or C_Timer
local GetTime = GetTime
local pcall = pcall

-- Minimap libs
-- Resolved lazily: a provider addon can finish loading after this file, in which
-- case a one-shot LibStub lookup at load time would leave these nil forever.
local LDB, LDBIcon

local function ResolveOptionalLibs()
    if not LibStub then return end
    LDB = LDB or LibStub("LibDataBroker-1.1", true)
    LDBIcon = LDBIcon or LibStub("LibDBIcon-1.0", true)
end

ResolveOptionalLibs()

local ENABLE_LOGGING = false
local minimapInited = false

local function SafeCall(func, name, ...)
    if type(func) ~= "function" then return end
    local ok, err = pcall(func, ...)
    if not ok then
        print(string.format("|cffff0000%s Error in %s:|r %s", addonName, name, tostring(err)))
    end
end

local function IsDeadOrGhostSafe(unit)
    local truthy = Compat.IsTruthy or function(value) return value and true or false end
    if type(UnitIsDeadOrGhost) == "function" then
        local ok, result = pcall(UnitIsDeadOrGhost, unit)
        if ok then return truthy(result) end
    end
    if type(UnitIsDead) == "function" then
        local ok, result = pcall(UnitIsDead, unit)
        if ok and truthy(result) then return true end
    end
    if type(UnitIsGhost) == "function" then
        local ok, result = pcall(UnitIsGhost, unit)
        if ok and truthy(result) then return true end
    end
    return false
end

local function IsPlayerReady()
    if type(UnitExists) ~= "function" then return false end
    local ok, exists = pcall(UnitExists, "player")
    local truthy = Compat.IsTruthy or function(value) return value and true or false end
    return ok and truthy(exists) and not IsDeadOrGhostSafe("player")
end

-- Events that only ever matter for the player. Registering them globally means
-- the handler is invoked for EVERY unit in the group: in a 40-man raid
-- UNIT_AURA and other unit-scoped events can fire at high frequency in groups.
-- RegisterUnitEvent lets the client discard non-player traffic before Lua sees it.
-- RegisterUnitEvent makes the client filter them for us.
local PLAYER_ONLY_EVENTS = {
    UNIT_AURA = true,
    UNIT_THREAT_SITUATION_UPDATE = true,
    UNIT_MODEL_CHANGED = true,
    UNIT_ENTERING_VEHICLE = true,
    UNIT_ENTERED_VEHICLE = true,
    UNIT_EXITING_VEHICLE = true,
    UNIT_EXITED_VEHICLE = true,
    UNIT_SPELLCAST_START = true,
    UNIT_SPELLCAST_STOP = true,
    UNIT_SPELLCAST_FAILED = true,
    UNIT_SPELLCAST_INTERRUPTED = true,
    UNIT_SPELLCAST_SUCCEEDED = true,
    UNIT_SPELLCAST_CHANNEL_START = true,
    UNIT_SPELLCAST_CHANNEL_STOP = true,
    PLAYER_SPECIALIZATION_CHANGED = true,
}

local function SafeRegisterEvent(targetFrame, eventName)
    local ok = false

    if PLAYER_ONLY_EVENTS[eventName] and type(targetFrame.RegisterUnitEvent) == "function" then
        ok = pcall(targetFrame.RegisterUnitEvent, targetFrame, eventName, "player")
    end

    if not ok then
        ok = pcall(targetFrame.RegisterEvent, targetFrame, eventName)
    end

    if not ok and ENABLE_LOGGING then
        print(string.format("%s: skipped unsupported event %s", addonName, tostring(eventName)))
    end
end

-- One-liner updater for many events
local function RequestSmartUpdate()
    if ns.Functions and ns.Functions.RequestUpdate then
        ns.Functions:RequestUpdate()
    end
end

local function InvalidateRuntimeCaches(scope)
    if ns.Functions and ns.Functions.InvalidateRuntimeCaches then
        SafeCall(ns.Functions.InvalidateRuntimeCaches, "InvalidateRuntimeCaches", ns.Functions, scope)
    end
end

local function AuraAffectsSmartZoom()
    local db = ns.Database and ns.Database.db and ns.Database.db.profile
    return db and (db.autoMountZoom or db.dragonRacingRaceFirstPerson) and true or false
end

local function RefreshAfkRelevantState()
    if ns.Functions and ns.Functions.OnAfkRelevantStateChanged then
        SafeCall(ns.Functions.OnAfkRelevantStateChanged, "OnAfkRelevantStateChanged", ns.Functions)
    end
end

-- `reason` nil = "manual_update": re-apply the target distance even when the
-- state did not change. Only the first login pass does that; every other
-- automatic pass is a "world_refresh" that keeps the player's own zoom.
local function ForceSmartUpdate(reason)
    InvalidateRuntimeCaches()
    if ns.Functions and ns.Functions.AdjustCamera then
        SafeCall(ns.Functions.AdjustCamera, "AdjustCamera", ns.Functions, true, reason)
    end
end

-- World changes re-read the situation now without acting like a settings
-- change (no snap back to the preset, pending return delays keep running).
local function WorldRefresh(event)
    InvalidateRuntimeCaches()
    if ns.Functions and ns.Functions.RefreshWorldState then
        SafeCall(ns.Functions.RefreshWorldState, "RefreshWorldState", ns.Functions, event)
    end
end

local function RequestShoulderRefresh()
    if ns.Functions and ns.Functions.RequestShoulderRefresh then
        SafeCall(ns.Functions.RequestShoulderRefresh, "RequestShoulderRefresh", ns.Functions)
    end
end

local function InvalidateMountCache()
    if ns.Functions and ns.Functions.InvalidateMountCache then
        SafeCall(ns.Functions.InvalidateMountCache, "InvalidateMountCache", ns.Functions)
    end
end

local startupRefreshToken = 0
local cameraViewHooksInstalled = false

local function InstallCameraViewHooks()
    if cameraViewHooksInstalled then return end
    cameraViewHooksInstalled = true

    if type(hooksecurefunc) ~= "function" then return end

    local function ScheduleViewRestoreRefresh()
        -- SetView / ResetView teleport the camera. Reactive Zoom's accumulated
        -- target refers to the old position and must go.
        if ns.Functions and ns.Functions.ReleaseCameraTransition then
            SafeCall(ns.Functions.ReleaseCameraTransition, "ReleaseCameraTransition", ns.Functions)
        end

        if ns.Functions and ns.Functions.ScheduleStabilizedUpdate then
            -- A view key moves the camera on purpose: re-read the situation,
            -- do not drag the camera back to the state distance.
            SafeCall(ns.Functions.ScheduleStabilizedUpdate, "ScheduleStabilizedUpdate", ns.Functions, { 0, 0.10, 0.35, 0.75 }, true, "world_refresh")
        elseif ns.Functions and ns.Functions.RequestUpdate then
            SafeCall(ns.Functions.RequestUpdate, "RequestUpdate", ns.Functions)
        end
    end

    if type(_G.SetView) == "function" then
        pcall(hooksecurefunc, "SetView", ScheduleViewRestoreRefresh)
    end
    if type(_G.ResetView) == "function" then
        pcall(hooksecurefunc, "ResetView", ScheduleViewRestoreRefresh)
    end
    -- SaveView records a position without changing it. Leave active moves alone.
end

local function ScheduleStartupCameraRefresh()
    if not C_Timer or not C_Timer.After then
        ForceSmartUpdate()
        return
    end

    startupRefreshToken = startupRefreshToken + 1
    local myToken = startupRefreshToken

    -- Login/load can briefly report stale combat, mount, zone or CVar state.
    -- Re-apply Smart Zoom a few times so the final state settles to the
    -- correct Normal/Mount/Combat target instead of sometimes staying at max.
    -- Only the first pass that finds the player ready applies the starting
    -- distance; the later ones just re-read the situation, so scrolling the
    -- wheel in the first seconds after login is no longer undone up to 8 times.
    local delays = { 0, 0.10, 0.35, 0.75, 1.50, 3.0, 6.0, 9.0 }
    local applied = false
    for _, delay in ipairs(delays) do
        C_Timer.After(delay, function()
            if myToken ~= startupRefreshToken then return end
            if not IsPlayerReady() then return end
            ForceSmartUpdate(applied and "world_refresh" or nil)
            applied = true
        end)
    end
end

function Core:InitBasicMinimapButton()
    if not _G.Minimap then return false end
    local button = self.basicMinimapButton
    if not button then
        button = CreateFrame("Button", nil, Minimap)
        self.basicMinimapButton = button
        button:SetSize(24, 24)
        button:SetPoint("CENTER", Minimap, "CENTER", -56, -56)
        button:RegisterForClicks("LeftButtonUp", "RightButtonUp")
        local icon = button:CreateTexture(nil, "ARTWORK")
        icon:SetAllPoints(button)
        icon:SetTexture("Interface\\AddOns\\" .. addonName .. "\\assets\\icon")
        button:SetScript("OnClick", function()
            if ns.Config and ns.Config.Open then ns.Config:Open() end
        end)
        button:SetScript("OnEnter", function()
            if not GameTooltip then return end
            GameTooltip:SetOwner(button, "ANCHOR_LEFT")
            GameTooltip:AddLine(L["ADDON_TITLE"] or "Max Camera Distance")
            GameTooltip:AddLine(L["MINIMAP_TOOLTIP_OPEN_SETTINGS"] or "Click to open settings")
            GameTooltip:Show()
        end)
        button:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
    end
    self:RefreshMinimapButton()
    return true
end

function Core:RefreshMinimapButton()
    if self.basicMinimapButton then
        local db = ns.Database and ns.Database.db and ns.Database.db.profile
        if db and db.minimap and db.minimap.hide then self.basicMinimapButton:Hide()
        else self.basicMinimapButton:Show() end
        return
    end
    if not LDBIcon or not ns.Database or not ns.Database.db or not ns.Database.db.profile then return end

    ns.Database.db.profile.minimap = ns.Database.db.profile.minimap or { hide = false }

    if LDBIcon.Refresh then
        LDBIcon:Refresh(addonName, ns.Database.db.profile.minimap)
    end

    if ns.Database.db.profile.minimap.hide then
        LDBIcon:Hide(addonName)
    else
        LDBIcon:Show(addonName)
    end
end

local function InitMinimapButton()
    if minimapInited then return end
    if Compat.CanUseCallbackLibraries and not Compat.CanUseCallbackLibraries() then
        minimapInited = Core:InitBasicMinimapButton()
        return
    end

    ResolveOptionalLibs()
    if not LDB or not LDBIcon then return end
    if not ns.Database or not ns.Database.db or not ns.Database.db.profile then return end

    minimapInited = true

    ns.Database.db.profile.minimap = ns.Database.db.profile.minimap or { hide = false }

    local myIcon = "Interface\\AddOns\\" .. addonName .. "\\assets\\icon"
    local minimapDataObj = LDB:NewDataObject(addonName, {
        type = "launcher",
        icon = myIcon,
        label = L["ADDON_TITLE"] or "Max Camera Distance",

        OnClick = function(_, button)
            if ns.Config and ns.Config.Open then
                ns.Config:Open()
                return
            end


        end,

        OnTooltipShow = function(tooltip)
            tooltip:AddLine("|cFF87CEFA" .. (L["ADDON_TITLE"] or "Max Camera Distance") .. "|r")
            tooltip:AddLine(L["MINIMAP_TOOLTIP_OPEN_SETTINGS"] or "Click to open settings")
        end,
    })

    if minimapDataObj then
        LDBIcon:Register(addonName, minimapDataObj, ns.Database.db.profile.minimap)
        Core:RefreshMinimapButton()
    end
end

-- Matched case-insensitively below: the client registers several of these with
-- different capitalisation than the addon uses (e.g. "ResampleAlwaysSharpen"),
-- and CVAR_UPDATE reports the CLIENT's spelling.
local watchedCVars = {
    cameraDistanceMaxZoomFactor = true,
    cameraDistanceMax = true,
    cameraDistanceMoveSpeed = true,
    cameraYawMoveSpeed = true,
    cameraPitchMoveSpeed = true,
    CameraKeepCharacterCentered = true,
    cameraReduceUnexpectedMovement = true,
    CameraReduceUnexpectedMovement = true,
    cameraIndirectVisibility = true,
    cameraIndirectOffset = true,
    cameraView = true,

    -- These used to be added only after a HasCVar() probe at file-load time.
    -- That probe runs before the addon is fully loaded, and 12.1's new
    -- C_CVar.AreCVarsLoaded exists precisely because CVars are not guaranteed to
    -- be readable that early: a false negative silently dropped the CVar from
    -- the watch list for the whole session. CVAR_UPDATE only ever fires for
    -- CVars the client actually has, so listing them unconditionally is both
    -- cheaper and correct on every flavor.
    test_cameraOverShoulder = true,
    test_cameraDynamicPitch = true,
    occludedSilhouettePlayer = true,
    resampleAlwaysSharpen = true,
    SoftTargetIconGameObject = true,
}

-- The gamepad module owns these; listing them here is what turns a change made
-- in Blizzard's own gamepad panel into something the addon can react to.
local gamePadWatchedLower = {}
if ns.GamePad and ns.GamePad.IS_SUPPORTED_FLAVOR and ns.GamePad.WATCHED_CVARS then
    for _, name in ipairs(ns.GamePad.WATCHED_CVARS) do
        watchedCVars[name] = true
        gamePadWatchedLower[name:lower()] = true
    end
end

if Compat.IS_FOREVER then
    watchedCVars.volumeFog = true
    watchedCVars.volumeFogInterior = true
    watchedCVars.volumeFogLevel = true
    watchedCVars.groundEffectDensity = true
    watchedCVars.groundEffectDist = true
    watchedCVars.groundEffectFade = true
end

local watchedCVarsLower = {}
for name in pairs(watchedCVars) do
    watchedCVarsLower[name:lower()] = true
end

-- Event handlers
local eventHandlers = {}

eventHandlers.ADDON_LOADED = function(event, loadedAddon)
    if loadedAddon ~= addonName then return end

    if ns.Database and ns.Database.InitDB then
        SafeCall(ns.Database.InitDB, "InitDB", ns.Database)
    end

    if ns.Config and ns.Config.SetupOptions then
        SafeCall(ns.Config.SetupOptions, "SetupOptions", ns.Config)
    end

    local guard = ns.CVarGuard or ns.CVarMonitor
    if guard and guard.Init then
        SafeCall(guard.Init, "CVarGuard.Init", guard)
    end

    SafeCall(InstallCameraViewHooks, "InstallCameraViewHooks")
    SafeCall(InitMinimapButton, "InitMinimapButton")

    -- Disabled profiles must leave Blizzard's CameraZoomIn/Out untouched.
    -- Refresh installs wrappers only when the player enabled Reactive Zoom.
    if ns.ReactiveZoom and ns.ReactiveZoom.Refresh then
        SafeCall(ns.ReactiveZoom.Refresh, "ReactiveZoom.Refresh", ns.ReactiveZoom)
    end

    frame:UnregisterEvent("ADDON_LOADED")
end

-- Every addon has finished loading by the time PLAYER_LOGIN fires, so this is
-- the first moment at which a library provider that sorts AFTER
-- "Max_Camera_Distance" alphabetically is guaranteed to be visible in LibStub.
-- ADDON_LOADED is too early for that, and because WoW stores the enabled addon
-- list per character, whether it was early enough differed from character to
-- character - which is what made this look like a per-toon bug.
local function MarkRuntimeVariablesReady()
    -- Forever 1.60.x and older Classic branches do not expose
    -- C_CVar.AreCVarsLoaded. Mark the event explicitly so capability probes can
    -- cache negative answers safely from this point onward. PLAYER_LOGIN calls
    -- this too as a defensive fallback for unusual on-demand/load-order cases
    -- where an addon may have missed VARIABLES_LOADED. Both callees are
    -- idempotent.
    if Compat.MarkCVarsLoaded then
        SafeCall(Compat.MarkCVarsLoaded, "Compat.MarkCVarsLoaded")
    elseif Compat.InvalidateCVarCaches then
        SafeCall(Compat.InvalidateCVarCaches, "Compat.InvalidateCVarCaches")
    end
    if ns.GamePad and ns.GamePad.IS_SUPPORTED_FLAVOR and ns.GamePad.OnVariablesLoaded then
        SafeCall(ns.GamePad.OnVariablesLoaded, "GamePad.OnVariablesLoaded", ns.GamePad)
    end
end

eventHandlers.VARIABLES_LOADED = MarkRuntimeVariablesReady

eventHandlers.PLAYER_LOGIN = function()
    MarkRuntimeVariablesReady()
    ResolveOptionalLibs()

    if ns.Database and not ns.Database.db and ns.Database.InitDB then
        SafeCall(ns.Database.InitDB, "InitDB", ns.Database)
    end
    -- Before anything writes a CVar: a new profile adopts the game's settings.
    if ns.Database and ns.Database.AdoptClientSettings then
        SafeCall(ns.Database.AdoptClientSettings, "AdoptClientSettings", ns.Database)
    end

    if ns.Database and ns.Database.UpgradeFallbackDB then
        SafeCall(ns.Database.UpgradeFallbackDB, "UpgradeFallbackDB", ns.Database)
    end

    if ns.Config and ns.Config.EnsureRegistered then
        SafeCall(ns.Config.EnsureRegistered, "EnsureRegistered", ns.Config)
    end

    SafeCall(InitMinimapButton, "InitMinimapButton")

    if ns.ReactiveZoom and ns.ReactiveZoom.Refresh then
        SafeCall(ns.ReactiveZoom.Refresh, "ReactiveZoom.Refresh", ns.ReactiveZoom)
    end

    if ns.Functions and ns.Functions.RepairCameraZoomSpeed then
        SafeCall(ns.Functions.RepairCameraZoomSpeed, "RepairCameraZoomSpeed", ns.Functions)
    end
end

local function SetPlayerCombatEvent(inCombat)
    if ns.Functions and ns.Functions.SetPlayerCombatEvent then
        ns.Functions:SetPlayerCombatEvent(inCombat)
    end
end

-- Profile per specialization / talent group (opt-in, per character).
local function ApplySpecProfile()
    local database = ns.Database
    if not (database and database.ApplySpecProfile and database.db) then return end
    local ok, switched = pcall(database.ApplySpecProfile, database)
    if ok and switched and ns.Functions and ns.Functions.SendMessage then
        ns.Functions:SendMessage(string.format(L["MSG_SPEC_PROFILE"] or "Profile: %s", switched))
    end
end
eventHandlers.PLAYER_ENTERING_WORLD = function(event, isLogin, isReload)
    ns.CameraModes:Refresh(event)
    -- Seed the personal combat fallback (a /reload can happen mid-fight).
    if type(InCombatLockdown) == "function" then
        local ok, locked = pcall(InCombatLockdown)
        SetPlayerCombatEvent(ok and locked and true or false)
    end
    InvalidateMountCache()
    InvalidateRuntimeCaches()

    if isLogin or isReload then
        SafeCall(InitMinimapButton, "InitMinimapButton")
        -- A spec changed on another device, or while the option was off here.
        ApplySpecProfile()
    end

    -- Forever sequencing only: ActionCam is the base controller-camera layer
    -- and must publish its intent before GamePad:Refresh reconciles face
    -- movement / keep-centered CVars. Do not change Retail/Classic world-entry
    -- ordering just to satisfy a Forever-specific controller requirement.
    if Compat.IS_FOREVER and ns.Functions and ns.Functions.UpdateActionCam then
        SafeCall(ns.Functions.UpdateActionCam, "UpdateActionCamBeforeManagedCVars", ns.Functions)
    end

    -- Turning/pitch speed and the other non-zoom CVars must be restored on EVERY
    -- world entry, including logins where the player is dead or a ghost and the
    -- Smart Zoom path below bails out.
    if ns.Functions and ns.Functions.ApplyManagedCVars then
        SafeCall(ns.Functions.ApplyManagedCVars, "ApplyManagedCVars", ns.Functions)
    end

    if not IsPlayerReady() then return end
    if not (ns.Functions and ns.Functions.AdjustCamera) then return end

    if isLogin or isReload then
        ScheduleStartupCameraRefresh()
    else
        -- Zoning keeps the client's zoom; only a changed situation moves it.
        if C_Timer and C_Timer.After then
            C_Timer.After(0, function()
                if not IsPlayerReady() then return end
                ForceSmartUpdate("world_refresh")
            end)
        else
            ForceSmartUpdate("world_refresh")
        end
    end

    RefreshAfkRelevantState()
end

eventHandlers.PLAYER_LOGOUT = function()
    if ns.Functions and ns.Functions.PrepareForLogout then
        SafeCall(ns.Functions.PrepareForLogout, "PrepareForLogout", ns.Functions)
    end
end

eventHandlers.PLAYER_REGEN_DISABLED = function(event)
    SetPlayerCombatEvent(true)
    RequestSmartUpdate(event)
    RefreshAfkRelevantState()
end
eventHandlers.PLAYER_REGEN_ENABLED = function(event)
    -- CVarGuard may have deferred restoring a secure CVar while combat was
    -- locked down. Force reconciliation here, but do NOT blindly re-apply every
    -- managed CVar: doing so would briefly re-enable motion-sickness CVars while
    -- an in-combat shoulder mode is still transitioning out.
    SetPlayerCombatEvent(false)
    -- A spec change during combat waited for this moment.
    if ns.Database and ns.Database.pendingSpecProfile then
        ApplySpecProfile()
    end
    local guard = ns.CVarGuard or ns.CVarMonitor
    if guard and guard.Refresh then
        SafeCall(guard.Refresh, "CVarGuard.RefreshAfterCombat", guard, true)
    end
    RequestSmartUpdate(event)
    RefreshAfkRelevantState()
end
eventHandlers.PLAYER_DEAD = function(event)
    RequestSmartUpdate(event)
    RefreshAfkRelevantState()
end
eventHandlers.PLAYER_ALIVE = function(event)
    RequestSmartUpdate(event)
    RefreshAfkRelevantState()
end
eventHandlers.PLAYER_UNGHOST = function(event)
    RequestSmartUpdate(event)
    RefreshAfkRelevantState()
end
eventHandlers.PLAYER_MOUNT_DISPLAY_CHANGED = function(event)
    InvalidateMountCache()
    InvalidateRuntimeCaches()
    RequestSmartUpdate(event)
    RefreshAfkRelevantState()
end
-- Skyriding capability changes after the mount event (takeoff, landing, flight
-- style switch, entering a zone that forbids skyriding). Without these the
-- "Skyriding only" mount mode waited for an unrelated event to notice.
-- Both events are no-ops on clients without skyriding.
local function OnGlideStateChanged(event)
    local db = ns.Database and ns.Database.db and ns.Database.db.profile
    if not (db and db.autoMountZoom) then return end
    InvalidateRuntimeCaches()
    RequestSmartUpdate(event)
end
eventHandlers.PLAYER_CAN_GLIDE_CHANGED = OnGlideStateChanged
eventHandlers.PLAYER_IS_GLIDING_CHANGED = OnGlideStateChanged

eventHandlers.UPDATE_SHAPESHIFT_FORM = function(event)
    InvalidateMountCache()
    InvalidateRuntimeCaches()
    RequestSmartUpdate(event)
    RefreshAfkRelevantState()
end
eventHandlers.UNIT_MODEL_CHANGED = function(event, unit)
    if unit ~= "player" then return end
    RequestShoulderRefresh()
end

-- UNIT_AURA on the player still fires constantly in combat, and each one used to
-- wipe the runtime caches and queue a full mount/aura/group rescan. Auras only
-- matter here for travel-form and race detection, which cannot change faster
-- than this throttle.
local UNIT_AURA_THROTTLE = 0.1
local lastAuraHandledAt = 0
local auraTrailingQueued = false

-- Most UNIT_AURA events only refresh a duration or a stack count. Every client
-- says so in updateInfo; the camera cares only about auras coming and going.
-- Anything unreadable (secret while auras are restricted) counts as a change.
local function OnlyRefreshesAuras(info)
    if Compat.IsSecret(info) or type(info) ~= "table" or not Compat.CanAccessTable(info) then return false end
    local full, added, removed = info.isFullUpdate, info.addedAuras, info.removedAuraInstanceIDs
    if Compat.IsSecret(full) or Compat.IsSecret(added) or Compat.IsSecret(removed) then return false end
    return full == false and added == nil and removed == nil
end

eventHandlers.UNIT_AURA = function(event, unit, updateInfo)
    if unit ~= "player" or OnlyRefreshesAuras(updateInfo) then return end

    local now = (GetTime and GetTime()) or 0
    if now > 0 and (now - lastAuraHandledAt) < UNIT_AURA_THROTTLE then
        -- Throttled, not dropped: the last change of a burst (leaving travel
        -- form right after entering it) must still be seen. One trailing pass
        -- runs when the window closes.
        if not auraTrailingQueued and C_Timer and C_Timer.After then
            auraTrailingQueued = true
            C_Timer.After(UNIT_AURA_THROTTLE - (now - lastAuraHandledAt), function()
                auraTrailingQueued = false
                lastAuraHandledAt = 0
                eventHandlers.UNIT_AURA(event, "player")
            end)
        end
        return
    end
    lastAuraHandledAt = now

    -- Deliberately NOT InvalidateMountCache(). Which mount journal entry is
    -- active cannot change because of an aura - that needs
    -- PLAYER_MOUNT_DISPLAY_CHANGED, a vehicle event or a shapeshift, all of
    -- which invalidate it below. Clearing it here meant that skyriding, where
    -- vigor churns UNIT_AURA constantly, forced a full journal rescan up to ten
    -- times a second. Aura-derived signals are still dropped, so travel-form
    -- detection stays as responsive as before.
    local affectsSmartZoom = AuraAffectsSmartZoom()

    RequestShoulderRefresh()

    -- Combat-only and plain-distance profiles consume no aura-derived state.
    -- Aura changes invalidate travel/race-derived signals, but they do not
    -- change which group members are in combat. Pass the scope through the
    -- queue: the old RequestUpdate() wiped the group cache it meant to keep.
    if affectsSmartZoom and ns.Functions and ns.Functions.RequestUpdate then
        ns.Functions:RequestUpdate("combat-only")
    end
end

local function OnPlayerVehicleStateChanged(event, unit, showUI, controlSeat, indicator, guid, mayExit, hasPitch)
    if unit ~= "player" then return end
    ns.CameraModes:Refresh(event, hasPitch, showUI, controlSeat)
    InvalidateMountCache()
    InvalidateRuntimeCaches()
    RequestShoulderRefresh()
    RequestSmartUpdate(event)
    RefreshAfkRelevantState()
end

eventHandlers.UNIT_ENTERING_VEHICLE = OnPlayerVehicleStateChanged
eventHandlers.UNIT_ENTERED_VEHICLE = OnPlayerVehicleStateChanged
eventHandlers.UNIT_EXITING_VEHICLE = OnPlayerVehicleStateChanged
eventHandlers.UNIT_EXITED_VEHICLE = OnPlayerVehicleStateChanged

eventHandlers.LOADING_SCREEN_DISABLED = function()
    if ns.Functions and ns.Functions.ClearInteractions then
        SafeCall(ns.Functions.ClearInteractions, "ClearInteractions", ns.Functions)
    end
    -- The key release of a peek held through a loading screen can be lost.
    if ns.Functions and ns.Functions.EndPeek then
        SafeCall(ns.Functions.EndPeek, "EndPeek", ns.Functions)
    end
    InvalidateMountCache()
    RequestShoulderRefresh()
    if ns.Functions and ns.Functions.ScheduleStabilizedUpdate then
        SafeCall(ns.Functions.ScheduleStabilizedUpdate, "ScheduleStabilizedUpdate", ns.Functions, { 0, 0.10, 0.35, 0.75 }, true, "world_refresh")
    end
end
local function OnControlChanged(event)
    ns.CameraModes:Refresh(event)
    WorldRefresh(event)
end
eventHandlers.PLAYER_CONTROL_GAINED = OnControlChanged
eventHandlers.PLAYER_CONTROL_LOST = OnControlChanged
local function CheckCameraMode(event, value)
    ns.CameraModes:Refresh(event, value)
end
eventHandlers.CINEMATIC_START = CheckCameraMode
eventHandlers.CINEMATIC_STOP = CheckCameraMode
eventHandlers.PLAY_MOVIE = CheckCameraMode
eventHandlers.STOP_MOVIE = CheckCameraMode
eventHandlers.UPDATE_VEHICLE_ACTIONBAR = CheckCameraMode
eventHandlers.UPDATE_OVERRIDE_ACTIONBAR = CheckCameraMode
eventHandlers.UPDATE_POSSESS_BAR = CheckCameraMode
eventHandlers.VEHICLE_UPDATE = CheckCameraMode
eventHandlers.VEHICLE_ANGLE_SHOW = CheckCameraMode
-- The threat trigger used to be re-read only when some other event queued a
-- camera pass. Threat does not touch the group cache.
eventHandlers.UNIT_THREAT_SITUATION_UPDATE = function(event, unit)
    if unit ~= nil and unit ~= "player" then return end
    local db = ns.Database and ns.Database.db and ns.Database.db.profile
    if not (db and db.autoCombatZoom and db.combatZoomOnThreat ~= false) then return end
    if ns.Functions and ns.Functions.RequestUpdate then
        ns.Functions:RequestUpdate("combat-only")
    end
end

-- Combat flag changes of party/raid members. Fires for every unit token
-- (target, nameplates, ...), so filter by prefix and enabled consumers first.
eventHandlers.UNIT_FLAGS = function(event, unit)
    if type(unit) ~= "string" or unit == "player" then return end
    if ns.Functions and ns.Functions.PerfCount then ns.Functions:PerfCount("unitFlags") end
    -- Only real group members: partypetN / raidpetN / *target tokens share the
    -- prefix but are not part of the group-combat decision and only caused
    -- extra polls for every pet swing.
    if not (unit:match("^party%d+$") or unit:match("^raid%d+$")) then return end
    local functions = ns.Functions
    if not (functions and functions.NeedsGroupCombatWatch and functions.OnGroupUnitFlags) then return end
    if not functions:NeedsGroupCombatWatch() then return end
    SafeCall(functions.OnGroupUnitFlags, "OnGroupUnitFlags", functions, unit)
end

eventHandlers.GROUP_ROSTER_UPDATE = RequestSmartUpdate
-- PARTY_MEMBERS_CHANGED is gone from every supported client (they all fire
-- GROUP_ROSTER_UPDATE); registering it only produced a swallowed error.
-- RAID_ROSTER_UPDATE is still documented on all of them.
eventHandlers.RAID_ROSTER_UPDATE = RequestSmartUpdate
eventHandlers.ENCOUNTER_START = WorldRefresh
eventHandlers.ENCOUNTER_END = WorldRefresh
eventHandlers.ZONE_CHANGED_NEW_AREA = WorldRefresh
-- Sub-zone changes are where indoor/outdoor usually flips. The Indoor Distance
-- poller catches the rest; without that option these events do nothing.
local function OnSubZoneChanged(event)
    local db = ns.Database and ns.Database.db and ns.Database.db.profile
    if db and (db.indoorZoom or db.houseZoom) then RequestSmartUpdate(event) end
end
eventHandlers.ZONE_CHANGED = OnSubZoneChanged

-- Player housing: entering/leaving a plot, and the editor opening or closing
-- (Smart Zoom pauses while it is open and catches up afterwards).
local function OnHousingChanged(event)
    local db = ns.Database and ns.Database.db and ns.Database.db.profile
    if not db then return end
    if event == "HOUSE_EDITOR_MODE_CHANGED" then
        if ns.Functions and ns.Functions.ReleaseCameraTransition and ns.Functions:IsHouseEditorActive() then
            SafeCall(ns.Functions.ReleaseCameraTransition, "ReleaseCameraTransition", ns.Functions)
        end
        RefreshAfkRelevantState()
        if ns.Functions and ns.Functions.ScheduleStabilizedUpdate then
            SafeCall(ns.Functions.ScheduleStabilizedUpdate, "ScheduleStabilizedUpdate", ns.Functions, { 0, 0.25 }, true)
        end
    elseif db.houseZoom then
        RequestSmartUpdate(event)
    end
end
-- The barbershop drives its own camera: MCD pauses and restores the zoom
-- from before the chair once it closes.
eventHandlers.BARBER_SHOP_OPEN = function()
    if ns.Functions and ns.Functions.OnBarberShopOpen then
        SafeCall(ns.Functions.OnBarberShopOpen, "OnBarberShopOpen", ns.Functions)
    end
    RefreshAfkRelevantState()
end
eventHandlers.BARBER_SHOP_CLOSE = function()
    if ns.Functions and ns.Functions.OnBarberShopClose then
        SafeCall(ns.Functions.OnBarberShopClose, "OnBarberShopClose", ns.Functions, "event")
    end
    RefreshAfkRelevantState()
end
eventHandlers.HOUSE_PLOT_ENTERED = OnHousingChanged
eventHandlers.HOUSE_PLOT_EXITED = OnHousingChanged
eventHandlers.HOUSE_EDITOR_MODE_CHANGED = OnHousingChanged

eventHandlers.ACTIVE_PLAYER_SPECIALIZATION_CHANGED = ApplySpecProfile
eventHandlers.ACTIVE_TALENT_GROUP_CHANGED = ApplySpecProfile
-- Mists Classic: picking another specialization within the same talent group
-- only fires PLAYER_SPECIALIZATION_CHANGED (its UI never uses the ACTIVE_ one).
eventHandlers.PLAYER_SPECIALIZATION_CHANGED = ApplySpecProfile

-- Entering or leaving a city / inn (rested area).
eventHandlers.PLAYER_UPDATE_RESTING = function(event)
    local db = ns.Database and ns.Database.db and ns.Database.db.profile
    if db and db.cityZoom then RequestSmartUpdate(event) end
end

-- NPC windows (merchant, quest giver, bank, mail...). The type filter lives in
-- Functions so the same list drives the event and the tests.
eventHandlers.PLAYER_INTERACTION_MANAGER_FRAME_SHOW = function(event, interactionType)
    if ns.Functions and ns.Functions.OnInteractionFrame then
        ns.Functions:OnInteractionFrame(true, interactionType)
    end
end
eventHandlers.PLAYER_INTERACTION_MANAGER_FRAME_HIDE = function(event, interactionType)
    if ns.Functions and ns.Functions.OnInteractionFrame then
        ns.Functions:OnInteractionFrame(false, interactionType)
    end
end
eventHandlers.ZONE_CHANGED_INDOORS = OnSubZoneChanged

-- Hearthstone/teleport casts and Fishing (Teleport and Fishing distances).
local function OnPlayerCast(event, unit, _, spellID)
    if unit ~= "player" then return end
    if ns.Functions and ns.Functions.OnPlayerCastEvent then
        SafeCall(ns.Functions.OnPlayerCastEvent, "OnPlayerCastEvent", ns.Functions, event, spellID)
    end
end
for _, castEvent in ipairs({ "UNIT_SPELLCAST_START", "UNIT_SPELLCAST_STOP", "UNIT_SPELLCAST_FAILED",
    "UNIT_SPELLCAST_INTERRUPTED", "UNIT_SPELLCAST_SUCCEEDED",
    "UNIT_SPELLCAST_CHANNEL_START", "UNIT_SPELLCAST_CHANNEL_STOP" }) do
    eventHandlers[castEvent] = OnPlayerCast
end
eventHandlers.PLAYER_DIFFICULTY_CHANGED = WorldRefresh

if USES_MODERN_API then
    eventHandlers.TRAIT_CONFIG_UPDATED = RequestSmartUpdate
end

eventHandlers.PLAYER_FLAGS_CHANGED = function(event)
    if ns.Functions and ns.Functions.OnPlayerFlagsChanged then
        SafeCall(ns.Functions.OnPlayerFlagsChanged, "OnPlayerFlagsChanged", ns.Functions)
    end
end

eventHandlers.CVAR_UPDATE = function(event, cvarName, value)
    if type(cvarName) ~= "string" then return end

    local lowered = cvarName:lower()

    -- The Forever Gamepad UI master CVar is discovered at runtime, so it cannot
    -- be present in a static watch table. Forward every Forever CVar update to
    -- the module first; it performs cheap name checks and reports whether it
    -- handled the event. This is the only reliable way to react to an alpha CVar
    -- whose spelling can change between beta builds.
    if ns.GamePad and ns.GamePad.IS_SUPPORTED_FLAVOR and ns.GamePad.OnCVarUpdate then
        local ok, handled = pcall(ns.GamePad.OnCVarUpdate, ns.GamePad, cvarName, value)
        if not ok then
            print(string.format("|cffff0000%s Error in GamePad.OnCVarUpdate:|r %s", addonName, tostring(handled)))
        elseif handled then
            return
        end
    elseif gamePadWatchedLower[lowered] then
        return
    end

    -- Internal SetCVar calls can synchronously emit CVAR_UPDATE on Forever. Do
    -- not feed those events back into the generic reconciliation path.
    if ns.CVarGuard and ns.CVarGuard.IsInternalWrite and ns.CVarGuard:IsInternalWrite() then
        return
    end

    if not (ns.Functions and ns.Functions.OnCVarUpdate) then return end
    if watchedCVarsLower[lowered] then
        SafeCall(ns.Functions.OnCVarUpdate, "OnCVarUpdate", ns.Functions, event, cvarName, value)
    end
end

-- GAME_PAD_ACTIVE_CHANGED / CONNECTED / DISCONNECTED / CONFIGS_CHANGED.
-- Registered from the module's own list so the set cannot drift between files,
-- and only on the flavour the module supports (Forever). SafeRegisterEvent
-- would also skip them on a client that has no gamepad support at all.
local function OnGamePadEvent(event, ...)
    if ns.GamePad and ns.GamePad.OnGamePadEvent then
        SafeCall(ns.GamePad.OnGamePadEvent, "GamePad.OnGamePadEvent", ns.GamePad, event, ...)
    elseif ns.GamePad and ns.GamePad.Refresh then
        SafeCall(ns.GamePad.Refresh, "GamePad.Refresh", ns.GamePad, true)
    end
    -- GamePad.lua performs the ActionCam pre-sync before applying controller
    -- compatibility, so there is deliberately no second post-refresh ActionCam
    -- write here. Keeping one ordering point avoids CVar ping-pong on Forever.
end

if ns.GamePad and ns.GamePad.IS_SUPPORTED_FLAVOR and ns.GamePad.EVENTS then
    for _, eventName in ipairs(ns.GamePad.EVENTS) do
        eventHandlers[eventName] = OnGamePadEvent
    end
end

frame:SetScript("OnEvent", function(self, event, ...)
    local handler = eventHandlers[event]
    if handler then
        if ns.Functions and ns.Functions.PerfCount then ns.Functions:PerfCount("events") end
        local ok, err = pcall(handler, event, ...)
        if not ok then
            print(string.format("|cffff0000%s Error in event %s:|r %s", addonName, tostring(event), tostring(err)))
        end
    end
end)

for event in pairs(eventHandlers) do
    SafeRegisterEvent(frame, event)
end

SLASH_MAXCAMDIST1 = "/mcd"
SlashCmdList["MAXCAMDIST"] = function(msg)
    if ns.Functions and ns.Functions.SlashCmdHandler then
        SafeCall(ns.Functions.SlashCmdHandler, "SlashCmd", ns.Functions, msg)
    else
        print(addonName .. ": Handler not found.")
    end
end
