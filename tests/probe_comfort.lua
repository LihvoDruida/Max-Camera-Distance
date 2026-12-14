-- Comfort Mode: a one-shot motion-sickness preset that saves what it changes
-- and restores exactly that, never leaving shake/skyriding CVars managed.
local stub = dofile("tests/wow_stub.lua")
_G.CreateFrame = stub.CreateFrame
_G.UIParent = CreateFrame()
_G.WOW_PROJECT_MAINLINE = 1
_G.WOW_PROJECT_ID = 1
_G.UnitName = function() return "Tester" end
_G.GetRealmName = function() return "Realm" end
_G.UnitClass = function() return "Warrior", "WARRIOR" end
_G.GetTime = function() return 100 end
_G.UnitIsAFK = function() return false end
_G.IsMounted = function() return false end
_G.UnitAffectingCombat = function() return false end
_G.GetCameraZoom = function() return 15 end
_G.IsInInstance = function() return false, "none" end
_G.C_Timer = { After = function(_, cb) cb() end }
_G.LibStub = function(name)
    if name == "MaxCameraDistance-LibCamera-1.0" then
        return { StopZooming = function() end, SetZoomUsingCVar = function() end }
    end
end
_G.GetBuildInfo = function() return "12.1.7", "71423", "2026", 120107 end

local function load(cvarValues)
    local cvars = stub.InstallCVars(cvarValues)
    _G.MaxCameraDistanceDB = { global = {} }
    local ns = {}
    for _, file in ipairs({ "Compat.lua", "Contexts.lua", "Database.lua", "CameraStateController.lua", "Functions.lua" }) do
        assert(loadfile(file))("Max_Camera_Distance", ns)
    end
    if ns.Compat.MarkCVarsLoaded then ns.Compat.MarkCVarsLoaded() end
    local db = ns.Database:GetDefaultProfile()
    ns.Database.db = { profile = db }
    return ns, ns.Functions, db, cvars
end

-- 1. Retail: every comfort CVar exists.
local ns, f, db, cvars = load({
    cameraDistanceMaxZoomFactor = 2.6, cameraDistanceMax = 39,
    cameraReduceUnexpectedMovement = 0,
    ShakeStrengthCamera = 1, ShakeStrengthUI = 0.25,
    DisableAdvancedFlyingFullScreenEffects = 0, DisableAdvancedFlyingVelocityVFX = 0,
})
db.reduceUnexpectedMovement = false
db.actionCamShoulderInCombat, db.actionCamShoulderOutOfCombat, db.actionCamPitch = true, true, true
assert(not f:IsComfortModeApplied(), "comfort mode reported active before applying")

local applied, skipped = f:ApplyComfortMode()
assert(applied == 8 and skipped == 0, "unexpected counts " .. applied .. "/" .. skipped)
assert(cvars:Number("ShakeStrengthCamera") == 0 and cvars:Number("ShakeStrengthUI") == 0, "shake not removed")
assert(cvars:Number("DisableAdvancedFlyingFullScreenEffects") == 1, "skyriding full-screen effects not disabled")
assert(cvars:Number("DisableAdvancedFlyingVelocityVFX") == 1, "skyriding velocity effects not disabled")
assert(db.reduceUnexpectedMovement == true, "reduce unexpected movement not enabled")
assert(cvars:Number("cameraReduceUnexpectedMovement") == 1, "reduce unexpected movement CVar not applied")
assert(not db.actionCamShoulderInCombat and not db.actionCamShoulderOutOfCombat and not db.actionCamPitch,
    "shoulder camera / dynamic pitch left on")
assert(f:IsComfortModeApplied(), "comfort mode not reported active")

-- 2. Applying twice must not overwrite the ORIGINAL saved values.
f:ApplyComfortMode()
local cvarStore = _G.MaxCameraDistanceDB.global.comfortCVars
assert(cvarStore.ShakeStrengthCamera == "1", "second apply overwrote the saved shake value")
assert(db.comfortSaved.cvars == nil, "CVar snapshot stored in the profile")
assert(db.comfortSaved.options.actionCamPitch == true, "second apply overwrote the saved option")

-- 3. Restore puts exactly the previous values back and clears the marker.
assert(f:RestoreComfortMode(), "restore failed")
assert(cvars:Number("ShakeStrengthCamera") == 1 and cvars:Number("ShakeStrengthUI") == 0.25, "shake not restored")
assert(cvars:Number("DisableAdvancedFlyingFullScreenEffects") == 0, "skyriding effects not restored")
assert(db.reduceUnexpectedMovement == false and db.actionCamPitch == true and db.actionCamShoulderInCombat == true,
    "options not restored")
assert(not f:IsComfortModeApplied() and not f:RestoreComfortMode(), "restore left comfort mode marked active")

-- 4. The shake/skyriding CVars are never managed: a later game change sticks.
f:ApplyComfortMode()
cvars:Set("ShakeStrengthCamera", 0.25) -- the player changes it in Blizzard's Accessibility panel
f:AdjustCamera(true)
f:ApplyManagedCVars()
assert(cvars:Number("ShakeStrengthCamera") == 0.25, "comfort mode fought the game's own shake setting")
f:RestoreComfortMode()

-- 5. Classic-style client without skyriding effects: those are skipped silently.
ns, f, db, cvars = load({
    cameraDistanceMaxZoomFactor = 3.4, cameraDistanceMax = 50,
    cameraReduceUnexpectedMovement = 0, ShakeStrengthCamera = 1, ShakeStrengthUI = 1,
})
applied, skipped = f:ApplyComfortMode()
assert(applied == 6 and skipped == 0, "missing CVars were counted (" .. applied .. "/" .. skipped .. ")")
assert(_G.MaxCameraDistanceDB.global.comfortCVars.DisableAdvancedFlyingVelocityVFX == nil, "a missing CVar was saved for restore")
assert(f:RestoreComfortMode() and cvars:Number("ShakeStrengthCamera") == 1, "restore failed without skyriding CVars")

-- 6. Profile switch (by hand or per specialization) after applying: the
--    account-wide CVars are restored from any profile, and applying again in
--    the new profile does not save the comfort values as the "originals".
ns, f, db, cvars = load({
    cameraDistanceMaxZoomFactor = 2.6, cameraDistanceMax = 39,
    cameraReduceUnexpectedMovement = 0, ShakeStrengthCamera = 1, ShakeStrengthUI = 1,
})
db.actionCamPitch = true
f:ApplyComfortMode()
local other = ns.Database:GetDefaultProfile()
other.actionCamPitch = true
ns.Database.db.profile = other
assert(f:IsComfortModeApplied(), "comfort mode not seen from the other profile")
f:ApplyComfortMode()
assert(_G.MaxCameraDistanceDB.global.comfortCVars.ShakeStrengthCamera == "1", "second profile overwrote the original shake value")
assert(f:RestoreComfortMode(), "restore from the other profile failed")
assert(cvars:Number("ShakeStrengthCamera") == 1, "shake not restored from the other profile")
assert(other.actionCamPitch == true, "other profile options not restored")
assert(db.actionCamPitch == false and type(db.comfortSaved) == "table", "first profile options touched by another profile")
ns.Database.db.profile = db
assert(f:RestoreComfortMode() and db.actionCamPitch == true, "first profile options not restorable afterwards")
assert(not f:IsComfortModeApplied(), "comfort mode still marked after both restores")
-- An old profile that kept the CVars inside comfortSaved is migrated.
db.comfortSaved = { cvars = { ShakeStrengthCamera = "0.5" }, options = { actionCamPitch = true } }
cvars:Set("ShakeStrengthCamera", 0)
assert(f:RestoreComfortMode() and cvars:Number("ShakeStrengthCamera") == 0.5, "legacy saved CVars were not restored")

-- Failed writes retain only the outstanding originals for a later retry.
f:ApplyComfortMode()
local setter = ns.Compat.SafeSetCVar
ns.Compat.SafeSetCVar = function(name, value)
    if name == "ShakeStrengthCamera" then return false end
    return setter(name, value)
end
local ok, remaining = f:RestoreComfortMode()
assert(not ok and remaining == 1 and f:IsComfortModeApplied(), "blocked restore reported success")
assert(f:GetComfortCVarStore(false).ShakeStrengthUI == nil, "successful restore kept for retry")
ns.Compat.SafeSetCVar = setter
cvars:Set("ShakeStrengthUI", 0.75)
assert(f:RestoreComfortMode() and cvars:Number("ShakeStrengthCamera") == 0.5, "retry lost original")
assert(cvars:Number("ShakeStrengthUI") == 0.75, "retry overwrote a new preference")
f.SendMessage = function() end
f:SlashCmdHandler("comfort of")
assert(not f:IsComfortModeApplied(), "typo applied comfort mode")
-- 7. Wired into the settings and the slash command.
local config = assert(io.open("Config.lua")):read("*a")
local functions = assert(io.open("Functions.lua")):read("*a")
assert(config:find("comfortApply = {", 1, true) and config:find("comfortRestore = {", 1, true), "settings buttons missing")
assert(functions:find('command == "comfort"', 1, true), "slash command comfort missing")

print("probe_comfort: PASS (apply, idempotent save, exact restore, unmanaged game CVars, missing CVars, wiring)")
