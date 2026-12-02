-- Issue #13: Smart Zoom must move the CURRENT camera distance, not hijack the
-- maximum-distance cap, and an interrupted cameraZoomSpeed override must be
-- repaired instead of leaving the plain wheel zoom broken in Config.wtf.
local stub = dofile("tests/wow_stub.lua")
_G.CreateFrame = stub.CreateFrame
_G.UIParent = CreateFrame()
_G.WOW_PROJECT_MAINLINE = 1
_G.UnitName = function() return "Tester" end
_G.GetRealmName = function() return "Realm" end
_G.UnitClass = function() return "Druid", "DRUID" end
_G.GetTime = function() return 100 end
local mounted, combat, zoom = false, false, 18
_G.UnitIsAFK = function() return false end
_G.IsMounted = function() return mounted end
_G.UnitAffectingCombat = function() return combat end
_G.GetCameraZoom = function() return zoom end
_G.IsInInstance = function() return false, "none" end
local timers, calls = {}, {}
_G.C_Timer = {
    After = function(_, callback) timers[#timers + 1] = callback end,
    NewTimer = function(_, callback)
        local timer = { cancelled = false }
        function timer:Cancel() self.cancelled = true end
        timers[#timers + 1] = function() if not timer.cancelled then callback() end end
        return timer
    end,
}
local function flush()
    for _ = 1, 4 do
        local queue = timers; timers = {}
        for _, callback in ipairs(queue) do callback() end
    end
end
local pendingSpeed
local camera = {
    StopZooming = function() end,
    SetZoomUsingCVar = function(_, target) calls[#calls + 1] = target; zoom = target end,
    SetZoomSpeedStore = function(self, store) self.store = store end,
    GetPendingZoomSpeed = function() return pendingSpeed end,
}
_G.LibStub = function(name)
    if name == "MaxCameraDistance-LibCamera-1.0" then return camera end
end

local messages = {}
for _, case in ipairs({ { "Retail", "12.1.7", 120107, 1 }, { "Era", "1.15.9", 11509, 2 },
    { "Mists", "5.5.4", 50504, 19 }, { "Forever", "1.60.1", 16001, 1 } }) do
    mounted, combat, zoom, timers, calls = false, false, 18, {}, {}
    _G.WOW_PROJECT_ID = case[4]
    _G.GetBuildInfo = function() return case[2], "1", "2026", case[3] end
    local cvars = stub.InstallCVars({ cameraDistanceMaxZoomFactor = 1, cameraDistanceMax = 15, cameraZoomSpeed = 20 })
    _G.MaxCameraDistanceDB = { global = {} }
    local ns = {}
    for _, file in ipairs({ "Compat.lua", "Contexts.lua", "Database.lua", "CameraStateController.lua", "Functions.lua" }) do
        assert(loadfile(file))("Max_Camera_Distance", ns)
    end
    local f, db = ns.Functions, ns.Database:GetDefaultProfile()
    ns.Database.db = { profile = db }
    f.SendMessage = function(_, msg) messages[#messages + 1] = msg end
    local ratio = ns.Compat.CONVERSION_RATIO
    local maxPossible = ns.Compat.MAX_CAMERA_YARDS
    local function capYards() return cvars:Number("cameraDistanceMaxZoomFactor") * ratio end
    local function near(a, b) return math.abs(a - b) < 0.05 end
    local label = case[1] .. ": "

    -- Default: Smart Zoom moves the camera, the cap stays at Max Distance.
    db.autoCombatZoom, db.autoMountZoom = true, true
    db.maxZoomFactor, db.minZoomFactor, db.mountZoomFactor = 30, 15, 25
    db.zoomRestoreSetting = "never" -- assert configured targets, not restored history
    assert(db.smartZoomLimitsMaxDistance == false, label .. "legacy cap mode must be opt-in")
    f:AdjustCamera(true); flush()
    assert(near(zoom, 15), label .. "normal state did not move the camera to the normal distance")
    assert(near(capYards(), 30), label .. "normal state lowered the cap below Max Distance: " .. capYards())
    mounted = true; f:InvalidateRuntimeCaches(); f:UpdateSmartZoomState("mount"); flush()
    assert(near(zoom, 25) and near(capYards(), 30), label .. "mount zoom hijacked the cap")
    mounted = false; f:InvalidateRuntimeCaches(); f:UpdateSmartZoomState("dismount"); flush()
    assert(near(capYards(), 30), label .. "dismount lowered the cap")

    -- An activity configured beyond Max Distance still raises the cap for it.
    db.mountZoomFactor = math.min(maxPossible, 35)
    mounted = true; f:InvalidateRuntimeCaches(); f:UpdateSmartZoomState("mount"); flush()
    assert(near(zoom, db.mountZoomFactor) and near(capYards(), db.mountZoomFactor),
        label .. "an activity distance above Max Distance became unreachable")
    mounted = false; f:InvalidateRuntimeCaches(); f:UpdateSmartZoomState("dismount"); flush()
    assert(near(capYards(), 30), label .. "cap was not returned to Max Distance")

    -- Another addon / the game's own setting may change the cap; MCD follows it.
    cvars:Set("cameraDistanceMaxZoomFactor", 20 / ratio)
    f:OnCVarUpdate("CVAR_UPDATE", "cameraDistanceMaxZoomFactor", tostring(20 / ratio))
    assert(near(capYards(), 20), label .. "an external cap change was forced back")
    assert(near(db.maxZoomFactor, 20), label .. "Max Distance was not synced from the external change")
    f:UpdateSmartZoomState("queued_event"); flush()
    assert(near(capYards(), 20), label .. "a queued Smart Zoom pass overwrote the external cap")
    assert(f:ShouldApplyOptionImmediately("maxZoomFactor"), label .. "Max Distance slider is inert in Smart Zoom")

    -- Legacy opt-in keeps the old ownership: cap follows the activity.
    db.smartZoomLimitsMaxDistance = true
    f:AdjustCamera(true); flush()
    assert(near(capYards(), 15), label .. "legacy mode no longer limits the cap")
    cvars:Set("cameraDistanceMaxZoomFactor", 2)
    f:OnCVarUpdate("CVAR_UPDATE", "cameraDistanceMaxZoomFactor", "2")
    assert(near(capYards(), 15), label .. "legacy mode stopped owning the cap")
    assert(not f:ShouldApplyOptionImmediately("maxZoomFactor"), label .. "legacy mode applied the locked slider")
    db.smartZoomLimitsMaxDistance = false

    -- cameraZoomSpeed repair on login.
    local store = MaxCameraDistanceDB.global
    cvars:Set("cameraZoomSpeed", 0.002778) -- left behind by an interrupted transition
    assert(f:RepairCameraZoomSpeed() == true, label .. "broken zoom speed was not repaired")
    assert(cvars:Number("cameraZoomSpeed") == 20, label .. "zoom speed not restored to the client default")
    assert(camera.store == store, label .. "LibCamera did not receive the persistent store")
    store.pendingZoomSpeed = 35; cvars:Set("cameraZoomSpeed", 4)
    assert(f:RepairCameraZoomSpeed() == true and cvars:Number("cameraZoomSpeed") == 35,
        label .. "persisted original speed was not restored after a reload/crash")
    assert(store.pendingZoomSpeed == nil, label .. "pending speed not cleared")
    cvars:Set("cameraZoomSpeed", 12)
    assert(f:RepairCameraZoomSpeed() == false and cvars:Number("cameraZoomSpeed") == 12,
        label .. "a deliberate custom speed was changed")
    pendingSpeed = 20; cvars:Set("cameraZoomSpeed", 0.5)
    assert(f:RepairCameraZoomSpeed() == false and cvars:Number("cameraZoomSpeed") == 0.5,
        label .. "repair fought a transition that is still running")
    pendingSpeed = nil
end
assert(#messages >= 1, "repair was silent")
print("probe_smart_zoom_cap: PASS (cap kept at Max Distance, activity above max, external owners, legacy opt-in, zoom-speed repair)")
