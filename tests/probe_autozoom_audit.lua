-- Auto-zoom audit: state history and restore rules, world refreshes that
-- must not cut a return delay short or undo a manual zoom, and a peek that
-- interrupts a pending return.
local stub = dofile("tests/wow_stub.lua")
_G.CreateFrame = stub.CreateFrame
_G.UIParent = CreateFrame()
_G.WOW_PROJECT_MAINLINE = 1
_G.UnitName = function() return "Tester" end
_G.GetRealmName = function() return "Realm" end
_G.UnitClass = function() return "Warrior", "WARRIOR" end
local now = 100
_G.GetTime = function() return now end
local world = { mounted = false, taxi = false, vehicle = false, indoors = false, instance = false, combat = false, house = false, editor = false, resting = false }
local zoom = 15
_G.UnitIsAFK = function() return false end
_G.IsMounted = function() return world.mounted end
_G.UnitOnTaxi = function() return world.taxi end
_G.UnitInVehicle = function() return world.vehicle end
_G.IsIndoors = function() return world.indoors end
_G.IsResting = function() return world.resting end
_G.UnitAffectingCombat = function() return world.combat end
_G.InCombatLockdown = function() return world.combat end
_G.GetCameraZoom = function() return zoom end
_G.C_Housing = { IsInsideHouse = function() return world.house end }
_G.C_HouseEditor = { IsHouseEditorActive = function() return world.editor end }
_G.IsInInstance = function()
    if world.instance then return true, "party" end
    return false, "none"
end

-- Timers run only when flushed with a clock: a return delay must really wait.
local timers = {}
_G.C_Timer = {
    After = function(delay, callback) timers[#timers + 1] = { at = now + (delay or 0), fn = callback } end,
    NewTimer = function(delay, callback)
        local timer = { cancelled = false }
        function timer:Cancel() self.cancelled = true end
        timers[#timers + 1] = { at = now + (delay or 0), fn = function() if not timer.cancelled then callback() end end }
        return timer
    end,
}
local function advance(seconds)
    now = now + (seconds or 0)
    for _ = 1, 6 do
        local due, rest = {}, {}
        for _, t in ipairs(timers) do
            if t.at <= now then due[#due + 1] = t else rest[#rest + 1] = t end
        end
        timers = rest
        if #due == 0 then break end
        for _, t in ipairs(due) do t.fn() end
    end
end

local camera = {
    StopZooming = function() end,
    SetZoomUsingCVar = function(_, target) zoom = target end,
}
_G.LibStub = function(name)
    if name == "MaxCameraDistance-LibCamera-1.0" then return camera end
end
_G.C_MountJournal = {
    GetMountIDs = function() return { 1 } end,
    GetMountInfoByID = function() return "Test Mount", 1, nil, world.mounted end,
    GetMountInfoExtraByID = function() return nil, nil, nil, nil, 230 end,
}
_G.C_UnitAuras = { GetPlayerAuraBySpellID = function() return nil end }

_G.WOW_PROJECT_ID = 1
_G.GetBuildInfo = function() return "12.1.7", "71423", "2026", 120107 end
stub.InstallCVars({ cameraDistanceMaxZoomFactor = 2.6, cameraDistanceMax = 39, cameraZoomSpeed = 20 })
_G.MaxCameraDistanceDB = { global = {} }
local ns = {}
for _, file in ipairs({ "Compat.lua", "Contexts.lua", "Database.lua", "CameraStateController.lua", "Functions.lua" }) do
    assert(loadfile(file))("Max_Camera_Distance", ns)
end
local f, db = ns.Functions, ns.Database:GetDefaultProfile()
ns.Database.db = { profile = db }

-- Defaults: taxi on, vehicle and indoor off (opt-in), sane distances.
assert(db.mountZoomOnTaxi == true and db.mountZoomInVehicle == false, "taxi/vehicle defaults changed")
assert(db.indoorZoom == false and db.indoorZoomInInstances == false, "indoor must be opt-in")
assert(db.indoorZoomFactor == 12 and db.indoorReturnDelay == 1.5, "indoor defaults changed")

db.autoCombatZoom, db.autoMountZoom = true, true
db.minZoomFactor, db.mountZoomFactor, db.maxZoomFactor = 15, 35, 39
db.zoomRestoreSetting = "never"
db.zoomTransitionTime = 0
db.dismountDelay = 0
f:AdjustCamera(true); advance(0)

local function evaluate(label, seconds)
    f:InvalidateMountCache(); f:InvalidateRuntimeCaches()
    f:UpdateSmartZoomState(label); advance(seconds or 0)
    return zoom
end
local function stateOf() return ns.CameraStateController:GetState() end
local function reset(restore)
    for k in pairs(world) do world[k] = false end
    db.indoorZoom, db.houseZoom, db.cityZoom, db.interactionZoom = false, false, false, false
    db.zoomRestoreSetting = "never"
    evaluate("reset", 20)
    assert(zoom == 15, "reset did not return to the normal distance (" .. tostring(zoom) .. ")")
    db.zoomRestoreSetting = restore or "adaptive"
end

-- 1. Doorway: stepping out and back in during the indoor return delay must
--    not record the indoor distance as the player's normal zoom.
reset("adaptive")
db.indoorZoom = true
world.indoors = true
assert(evaluate("in") == 12, "indoor distance not applied")
world.indoors = false
evaluate("out", 0.5)
world.indoors = true
evaluate("back_in", 0.5)
world.indoors = false
evaluate("out_for_good", 3)
assert(zoom == 15 and stateOf() == "normal",
    "brushing a doorway saved the indoor distance as the normal zoom (" .. tostring(zoom) .. ")")

-- 2. Adaptive restore only returns to a zoom when coming back to the state the
--    camera came from: normal -> combat -> mount must use the mount distance,
--    not the zoom of an earlier, unrelated ride.
reset("adaptive")
world.mounted = true
evaluate("ride")
zoom = 20 -- the player scrolled in while riding
world.mounted = false
evaluate("dismount", 3)
assert(zoom == 15, "dismount did not return to normal")
world.combat = true
evaluate("pull", 0)
world.combat, world.mounted = false, true
evaluate("mount_after_fight", 5)
assert(zoom == 35 and stateOf() == "mount",
    "adaptive restore revived a stale mount zoom after combat (" .. tostring(zoom) .. ")")
-- ...but mount -> combat -> mount does bring the ride's zoom back.
zoom = 22
world.combat = true
evaluate("ambush", 0)
world.combat = false
evaluate("ambush_over", 5)
assert(zoom == 22 and stateOf() == "mount", "adaptive restore lost the zoom of the interrupted ride (" .. tostring(zoom) .. ")")
-- "always" keeps restoring regardless of where the camera came from.
reset("always")
world.mounted = true
evaluate("ride2")
zoom = 20
world.mounted = false
evaluate("dismount2", 3)
world.combat = true
evaluate("pull2", 0)
world.combat, world.mounted = false, true
evaluate("mount_after_fight2", 5)
assert(zoom == 20, "always-restore did not restore the mount zoom")

-- 3. A world refresh (zone border, boss kill, flight path control) re-reads the
--    situation but must not cut a pending return short.
reset("never")
db.worldCombatReturnDelay = 3
db.adaptiveCombatReturn = false
world.combat = true
local combatYards = evaluate("fight", 0)
assert(combatYards ~= 15, "combat distance not applied")
world.combat = false
evaluate("fight_over", 0.5)
f:RefreshWorldState("ENCOUNTER_END"); advance(0.5)
assert(zoom == combatYards, "a world refresh cut the combat return delay short")
advance(3)
assert(zoom == 15, "combat return did not finish after the delay")

-- 4. ...and must not undo a zoom the player chose in a calm state.
reset("never")
zoom = 27
f:RefreshWorldState("ZONE_CHANGED_NEW_AREA"); advance(0.5)
assert(zoom == 27, "crossing a zone border reset the player's zoom (" .. tostring(zoom) .. ")")
-- A real change of situation is still applied by it.
world.mounted = true
f:RefreshWorldState("PLAYER_CONTROL_GAINED"); advance(0.5)
assert(zoom == 35 and stateOf() == "mount", "a world refresh missed a new situation")
world.mounted = false
evaluate("unmount", 3)

-- 5. A peek during a pending return: after release the return still happens.
reset("never")
db.worldCombatReturnDelay = 3
world.combat = true
evaluate("fight2", 0)
world.combat = false
evaluate("fight2_over", 0.5)
assert(f:BeginPeek(), "peek did not start")
advance(0.2)
f:EndPeek(); advance(0.2)
advance(4)
assert(zoom == 15 and stateOf() == "normal", "a peek swallowed the pending combat return (" .. tostring(zoom) .. ")")

-- 6. A delayed return whose situation changed silently is re-evaluated
--    instead of being dropped.
reset("never")
db.cityZoom = true
world.resting = true
assert(evaluate("city") == 20, "city distance not applied")
world.resting = false
evaluate("leave_city", 0.5)
world.resting = true -- no event: the next pass must still see the city
advance(3)
advance(0.1)
assert(zoom == 20 and stateOf() == "city", "a dropped delayed return left the camera out of step (" .. tostring(zoom) .. ", " .. tostring(stateOf()) .. ")")

print("autozoom audit probe: OK")
