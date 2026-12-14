-- PROBE: Ace3 that loads AFTER this addon must still produce a registered
-- options table.
--
-- Regression guarded: the addon captured AceConfig-3.0 / AceDB-3.0 into file
-- locals at file-load time. WoW loads addons in alphabetical folder order and
-- stores the enabled-addon list PER CHARACTER, so on a character whose Ace3
-- provider sorted after "Max_Camera_Distance" those locals stayed nil for the
-- whole session, SetupOptions returned early in silence, and the only symptom
-- was AceConfigDialog:Open() reporting
--   "Max_Camera_Distance isn't registered with AceConfigRegistry".

package.path = "./tests/?.lua;" .. package.path
local stub = require("wow_stub")

local failures = 0
local function check(label, ok, detail)
    if ok then
        print("  ok   " .. label)
    else
        failures = failures + 1
        print("  FAIL " .. label .. (detail and ("  -> " .. tostring(detail)) or ""))
    end
end

-- ------------------------------------------------------------- WoW globals
_G.CreateFrame = stub.CreateFrame
_G.UnitName = function() return "Hiddenscar" end
_G.GetRealmName = function() return "Tichondrius" end
_G.UnitExists = function() return true end
_G.UnitIsDeadOrGhost = function() return false end
_G.UnitClass = function() return "Monk", "MONK", 10 end
_G.UnitRace = function() return "Pandaren", "Pandaren", 24 end
_G.UnitFactionGroup = function() return "Horde", "Horde" end
_G.GetLocale = function() return "enUS" end
-- Files capture GetTime at load; phase 7 advances this clock.
local probeClock = 0
_G.GetTime = function() return probeClock end
local cvars = {
    test_cameraOverShoulder = "0",
    test_cameraDynamicPitch = "0",
    CameraKeepCharacterCentered = "1",
    cameraReduceUnexpectedMovement = "0",
}
local cvarDefaults = {
    test_cameraOverShoulder = "0",
    test_cameraDynamicPitch = "0",
    CameraKeepCharacterCentered = "1",
    cameraReduceUnexpectedMovement = "0",
}
_G.GetCVar = function(name) return cvars[name] end
_G.GetCVarDefault = function(name) return cvarDefaults[name] end
_G.SetCVar = function(name, value) if cvars[name] ~= nil then cvars[name] = tostring(value) end return true end
_G.GetCVarBool = function(name) return tonumber(cvars[name] or 0) == 1 end
_G.C_CVar = {
    GetCVar = function(name) return cvars[name] end,
    GetCVarDefault = function(name) return cvarDefaults[name] end,
    SetCVar = function(name, value) return _G.SetCVar(name, value) end,
}
_G.hooksecurefunc = function() end
_G.CopyTable = nil
_G.C_Timer = { After = function(_, fn) end, NewTicker = function() return { Cancel = function() end } end }
_G.SlashCmdList = {}
_G.GetBuildInfo = function() return "12.0.0", "60000", "Sep 1 2026", 120007 end
_G.C_AddOns = {
    GetAddOnMetadata = function(_, key) return key == "Version" and "v7.5.1" or nil end,
    IsAddOnLoaded = function() return false end,
}
_G.print = print
_G.GameTooltip = setmetatable({}, { __index = function() return function() end end })
_G.InCombatLockdown = function() return false end
_G.IsInInstance = function() return false, "none" end
_G.IsInGroup = function() return false end
_G.IsInRaid = function() return false end
_G.UnitAffectingCombat = function() return false end
_G.IsMounted = function() return false end
_G.GetShapeshiftFormID = function() return nil end
_G.C_QuestLog = { GetNumQuestWatches = function() return 0 end }
_G.C_PetBattles = { IsInBattle = function() return false end }
_G.C_Map = { GetBestMapForUnit = function() return nil end }
_G.UIParent = stub.CreateFrame()
_G.WorldFrame = stub.CreateFrame()
_G.ReloadUI = function() end
_G.MaxCameraDistanceDB = nil

stub.InstallLibStub()

-- ------------------------------------------------------------- load the addon
-- NOTE: Ace3 is deliberately NOT installed yet. This is the broken-character
-- case: a provider whose folder sorts after "Max_Camera_Distance".
local ns = {}
local function LoadFile(path)
    local chunk, err = loadfile(path)
    if not chunk then error("could not load " .. path .. ": " .. tostring(err)) end
    local ok, loadErr = pcall(chunk, "Max_Camera_Distance", ns)
    if not ok then error("error while loading " .. path .. ": " .. tostring(loadErr)) end
end

-- LibCamera indexes LibStub at file scope with no nil guard; LibStub is present
-- here because the new libs/_manifest.xml loads it before LibCamera.
LoadFile("libs/LibCamera/LibCamera.lua")

for _, file in ipairs({
    "Compatibility.lua",
    "locale/enUS.lua", "locale/deDE.lua", "locale/frFR.lua", "locale/zhCN.lua", "locale/ukUA.lua",
    "Locales.lua",
    "Compat.lua",
    "Contexts.lua",
    "Database.lua",
    "CVarGuard.lua",
    "GamePad.lua",
    "CameraStateController.lua",
    "ShoulderCompensation.lua",
    "Functions.lua",
    "ReactiveZoom.lua",
    "OptionsLayout.lua", "Config.lua",
    "Core.lua",
}) do
    LoadFile(file)
end

print("PROBE late-Ace3 registration")

-- ------------------------------------------------- phase 1: no Ace3 anywhere
stub.Fire("ADDON_LOADED", "Max_Camera_Distance")

check("phase 1: addon still initialises a profile without Ace3",
    ns.Database and ns.Database.db and ns.Database.db.profile ~= nil)
check("phase 1: fallback store is flagged as such",
    ns.Database and ns.Database.usingFallbackDB == true,
    ns.Database and tostring(ns.Database.usingFallbackDB))
check("phase 1: native settings schema is ready without Ace3",
    ns.Config and ns.Config:IsRegistered() == true)

-- The fallback store must still be a real, writable profile so the camera keeps
-- working on a character with no Ace3 at all.
ns.Database.db.profile.maxZoomFactor = 33
check("phase 1: settings written to the fallback survive in SavedVariables",
    _G.MaxCameraDistanceDB
        and _G.MaxCameraDistanceDB.profiles["Hiddenscar - Tichondrius"]
        and _G.MaxCameraDistanceDB.profiles["Hiddenscar - Tichondrius"].maxZoomFactor == 33)

-- ------------------------------ phase 2: a later addon finally supplies Ace3
local ace = stub.InstallAce3()
stub.Fire("PLAYER_LOGIN")

check("phase 2: native options schema remains available",
    ns.Config:IsRegistered() == true)
check("phase 2: profile store upgraded off the fallback",
    ns.Database.usingFallbackDB == false and ns.Database.db.__isAceDB == true,
    "fallback=" .. tostring(ns.Database.usingFallbackDB))
check("phase 2: the value set while on the fallback survived the upgrade",
    ns.Database.db.profile.maxZoomFactor == 33,
    tostring(ns.Database.db.profile.maxZoomFactor))
check("phase 2: old Blizzard/Ace categories are not created",
    #ace.dialog.blizCategories == 0,
    "categories=" .. #ace.dialog.blizCategories)

-- ---------------------------------------------- phase 3: opening the window
local opened = 0
ns.SettingsWindow = { Open = function() opened = opened + 1; return true end }
local ok, err = pcall(function() return ns.Config:Open() end)
check("phase 3: Config:Open() no longer raises the AceConfigRegistry error",
    ok and opened == 1 and #ace.dialog.opened == 0, err)

-- ------------------------- phase 4: a second PLAYER_LOGIN must be idempotent
stub.Fire("PLAYER_LOGIN")
check("phase 4: re-running init does not duplicate Blizzard categories",
    #ace.dialog.blizCategories == 0,
    "categories=" .. #ace.dialog.blizCategories)

-- ------------------- phase 5: gamepad handling stays out of non-Forever builds
-- This probe runs as Retail (interface 120007, no Forever.lua marker), which
-- makes it the negative control for the Forever-only gamepad scope.
check("phase 5: this probe is NOT a Forever client",
    ns.Compat.IS_FOREVER == false,
    tostring(ns.Compat.IS_FOREVER))
check("phase 5: the gamepad module reports no support off Forever",
    ns.GamePad and ns.GamePad.IsSupported() == false)
check("phase 5: no gamepad keys leak into a non-Forever profile",
    ns.Database.db.profile.gamePadManageCameraSpeed == nil
        and ns.Database.db.profile.gamePadAutoOpenConfig == nil,
    tostring(ns.Database.db.profile.gamePadManageCameraSpeed))
-- Read the options table the addon actually registered, so this cannot pass by
-- accident if the group is renamed or moved.
local registered = ns.Config.options
local gamePadGroup = registered and registered.args and registered.args.gamePadSettings
check("phase 5: the gamepad options group exists in the table",
    gamePadGroup ~= nil)
check("phase 5: the gamepad options tab is hidden off Forever",
    gamePadGroup ~= nil and type(gamePadGroup.hidden) == "function" and gamePadGroup.hidden() == true,
    gamePadGroup and tostring(gamePadGroup.hidden) or "no group")

local extraFeatures = registered and registered.args and registered.args.actionCamSettings
local retailActionCam = extraFeatures and extraFeatures.args and extraFeatures.args.actionCamHeader
check("phase 5: ActionCam has its own settings page on Retail",
    retailActionCam ~= nil and type(retailActionCam.hidden) == "function" and retailActionCam.hidden() == false,
    retailActionCam and tostring(retailActionCam.hidden and retailActionCam.hidden()) or "no ActionCam")
local retailShoulder = extraFeatures and extraFeatures.args and extraFeatures.args.shoulderOffset
ns.Database.db.profile.actionCamShoulderInCombat = true
check("phase 5: Retail shoulder slider is not gated by Forever Gamepad UI",
    retailShoulder ~= nil
        and retailShoulder.min == -15 and retailShoulder.max == 15
        and type(retailShoulder.disabled) == "function" and retailShoulder.disabled() == false,
    retailShoulder and (tostring(retailShoulder.min) .. "/" .. tostring(retailShoulder.max)) or "missing")

local retailPreSyncCalls = 0
local originalRetailUpdateActionCam = ns.Functions.UpdateActionCam
ns.Functions.UpdateActionCam = function(self, ...)
    retailPreSyncCalls = retailPreSyncCalls + 1
    return originalRetailUpdateActionCam(self, ...)
end
stub.Fire("PLAYER_ENTERING_WORLD", true, false)
ns.Functions.UpdateActionCam = originalRetailUpdateActionCam
check("phase 5: Forever ActionCam pre-sync does not alter Retail world-entry ordering",
    retailPreSyncCalls == 0, tostring(retailPreSyncCalls))

-- ------------------------- phase 6: quest tracker API on Retail and Classic
-- Retail/Forever remove by questID through C_QuestLog. Every Classic client
-- only has the global quest-log-index API; the option used to be hidden there.
local questMessages = {}
local originalSend = ns.Functions.SendMessage
ns.Functions.SendMessage = function(_, msg) questMessages[#questMessages + 1] = tostring(msg) end

local savedQuestLog = _G.C_QuestLog
local retailWatches = { 101, 202, 303 }
_G.C_QuestLog = {
    GetNumQuestWatches = function() return #retailWatches end,
    GetQuestIDForQuestWatchIndex = function(i) return retailWatches[i] end,
    RemoveQuestWatch = function(id)
        for i, v in ipairs(retailWatches) do if v == id then table.remove(retailWatches, i); return true end end
        return false
    end,
}
check("phase 6: Retail quest watch API is detected", ns.Functions:HasQuestWatchAPI() == true)
ns.Functions:ClearAllQuestTracking()
check("phase 6: Retail clears every watched quest", #retailWatches == 0, tostring(#retailWatches))

-- Classic: C_QuestLog exists but has no watch functions; globals do the work.
_G.C_QuestLog = { IsQuestFlaggedCompleted = function() return false end }
local classicWatches = { 4, 7, 9 } -- quest-log indices, shifted on removal
local classicRedraws = 0
_G.GetNumQuestWatches = function() return #classicWatches end
_G.GetQuestIndexForWatch = function(i) return classicWatches[i] end
_G.RemoveQuestWatch = function(questIndex)
    for i, v in ipairs(classicWatches) do if v == questIndex then table.remove(classicWatches, i); return end end
    error("removed a quest that was not watched: " .. tostring(questIndex))
end
_G.QuestWatch_Update = function() classicRedraws = classicRedraws + 1 end
check("phase 6: Classic quest watch API is detected", ns.Functions:HasQuestWatchAPI() == true)
ns.Functions:ClearAllQuestTracking()
check("phase 6: Classic clears every watched quest by log index", #classicWatches == 0, tostring(#classicWatches))
check("phase 6: Classic watch frame is redrawn", classicRedraws == 1, tostring(classicRedraws))
check("phase 6: Classic reports the removed count",
    questMessages[#questMessages] and questMessages[#questMessages]:find("3", 1, true) ~= nil,
    questMessages[#questMessages])

-- Neither API: the option reports it instead of erroring.
_G.GetNumQuestWatches, _G.GetQuestIndexForWatch, _G.RemoveQuestWatch, _G.QuestWatch_Update = nil, nil, nil, nil
check("phase 6: missing quest watch API is reported", ns.Functions:HasQuestWatchAPI() == false)
_G.C_QuestLog = savedQuestLog
ns.Functions.SendMessage = originalSend

-- ---------------------------- phase 7: UNIT_AURA throttle keeps the last change
-- A burst of aura events is throttled, but the final one must still trigger a
-- pass; otherwise leaving travel form right after entering it was missed.
local auraQueued, auraRequests = nil, 0
probeClock = 200
local originalAfter = _G.C_Timer.After
_G.C_Timer.After = function(_, fn) auraQueued = fn end
local originalRequest = ns.Functions.RequestUpdate
ns.Functions.RequestUpdate = function() auraRequests = auraRequests + 1 end
ns.Database.db.profile.autoMountZoom = true
stub.Fire("UNIT_AURA", "player")
probeClock = 200.05
stub.Fire("UNIT_AURA", "player")
check("phase 7: second aura event inside the window is deferred, not run", auraRequests == 1, tostring(auraRequests))
check("phase 7: a trailing pass is scheduled", type(auraQueued) == "function")
probeClock = 200.1
if auraQueued then auraQueued() end
check("phase 7: the trailing pass handles the last change", auraRequests == 2, tostring(auraRequests))
_G.C_Timer.After, ns.Functions.RequestUpdate = originalAfter, originalRequest

print(failures == 0 and "PROBE PASSED" or ("PROBE FAILED (" .. failures .. ")"))
os.exit(failures == 0 and 0 or 1)
