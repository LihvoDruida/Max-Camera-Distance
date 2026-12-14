-- Situational zoom: flight paths / vehicles use the mount distance, indoors
-- has its own calm state with a doorway return delay, and the held "peek"
-- binding looks out to the maximum and restores the previous zoom.
local stub = dofile("tests/wow_stub.lua")
_G.CreateFrame = stub.CreateFrame
_G.UIParent = CreateFrame()
_G.WOW_PROJECT_MAINLINE = 1
_G.UnitName = function() return "Tester" end
_G.GetRealmName = function() return "Realm" end
_G.UnitClass = function() return "Warrior", "WARRIOR" end
local now = 100
_G.GetTime = function() return now end
local world = { mounted = false, taxi = false, vehicle = false, indoors = false, instance = false, combat = false,
    house = false, editor = false, resting = false }
local zoom = 15
_G.UnitIsAFK = function() return false end
_G.IsMounted = function() return world.mounted end
_G.UnitOnTaxi = function() return world.taxi end
_G.UnitInVehicle = function() return world.vehicle end
_G.IsIndoors = function() return world.indoors end
_G.IsResting = function() return world.resting end
_G.C_Housing = { IsInsideHouse = function() return world.house end }
_G.C_HouseEditor = { IsHouseEditorActive = function() return world.editor end }
_G.UnitAffectingCombat = function() return world.combat end
_G.InCombatLockdown = function() return world.combat end
_G.GetCameraZoom = function() return zoom end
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
local function stateOf()
    return ns.CameraStateController:GetState()
end
local function reset()
    for k in pairs(world) do world[k] = false end
    db.indoorZoom, db.indoorZoomInInstances = false, false
    db.housingZoom, db.restingZoom = false, false
    f._houseEditor = nil
    db.mountZoomOnTaxi, db.mountZoomInVehicle = true, false
    evaluate("reset", 20)
    assert(zoom == 15, "reset did not return to the normal distance (" .. tostring(zoom) .. ")")
end

-- 1. Flight path uses the mount distance and returns on landing.
reset()
world.taxi = true
assert(evaluate("taxi") == 35 and stateOf() == "mount", "flight path did not use the mount distance")
world.taxi = false
assert(evaluate("land") == 15, "landing did not return to normal")

-- 2. Taxi option off, or Mount Zoom off: no change.
reset()
db.mountZoomOnTaxi = false
world.taxi = true
assert(evaluate("taxi_off") == 15, "disabled taxi option still zoomed")
db.mountZoomOnTaxi = true
db.autoMountZoom = false
assert(evaluate("mount_off") == 15, "taxi zoom ignored the Mount Zoom master switch")
db.autoMountZoom = true

-- 3. Vehicles are opt-in.
reset()
world.vehicle = true
assert(evaluate("vehicle_default") == 15, "vehicle zoom is not opt-in")
db.mountZoomInVehicle = true
assert(evaluate("vehicle_on") == 35, "vehicle option did not use the mount distance")

-- 4. Indoors: own distance, instant in, delayed out (doorway hysteresis).
reset()
db.indoorZoom = true
world.indoors = true
assert(evaluate("enter") == 12 and stateOf() == "indoor", "indoor distance did not apply on entry")
world.indoors = false
assert(evaluate("exit_now", 0.5) == 12, "leaving indoors did not wait for the return delay")
advance(1.2)
assert(zoom == 15 and stateOf() == "normal", "indoor return did not finish after the delay")

-- 5. Walking back in during the delay cancels the pending return.
world.indoors = true
evaluate("enter_again")
world.indoors = false
evaluate("exit_again", 0.5)
world.indoors = true
evaluate("back_in", 3)
assert(zoom == 12 and stateOf() == "indoor", "a stale indoor return fired after walking back in")

-- 6. Combat indoors: combat wins, and leaving combat returns to the indoor
--    distance after the combat return delay, not instantly.
reset()
db.indoorZoom = true
world.indoors = true
evaluate("indoor_pre")
world.combat = true
local combatYards = evaluate("pull")
assert(stateOf() == "combat" and combatYards ~= 12, "combat did not take priority indoors")
world.combat = false
local delay = tonumber(db.worldCombatReturnDelay) or 0
if delay > 0 then
    assert(evaluate("drop", 0) == combatYards, "combat return skipped its delay because the target was indoor")
    advance(delay + 0.2)
else
    evaluate("drop", 0.2)
end
assert(zoom == 12 and stateOf() == "indoor", "combat did not return to the indoor distance")

-- 7. Instances are excluded unless enabled.
reset()
db.indoorZoom = true
world.indoors, world.instance = true, true
assert(evaluate("dungeon") == 15, "indoor distance applied in an instance by default")
db.indoorZoomInInstances = true
assert(evaluate("dungeon_on") == 12, "indoor distance ignored the instance option")

-- 8. Indoor needs Smart Zoom; the poller is shown only while it can matter.
reset()
db.indoorZoom = true
f:RefreshIndoorWatch(db)
assert(f._indoorWatch and f._indoorWatch:IsShown(), "indoor poller not running with the option on")
db.indoorZoom = false
f:RefreshIndoorWatch(db)
assert(not f._indoorWatch:IsShown(), "indoor poller kept running with the option off")

-- 9. Peek: hold to max, Smart Zoom paused, release restores the zoom.
reset()
zoom = 15
assert(f:BeginPeek(), "peek did not start")
advance(0)
assert(zoom == 39 and f:IsPeekActive(), "peek did not look out to the maximum")
world.mounted = true
evaluate("event_during_peek")
assert(zoom == 39, "Smart Zoom moved the camera during a peek")
world.mounted = false
assert(f:EndPeek(), "peek did not end")
advance(0.2)
assert(zoom == 15 and not f:IsPeekActive(), "peek release did not restore the previous zoom")

-- 10. A state change during the peek wins after release.
zoom = 15
f:BeginPeek(); advance(0)
world.mounted = true
f:EndPeek(); advance(0)
f:InvalidateMountCache(); f:InvalidateRuntimeCaches()
f:UpdateSmartZoomState("after_peek"); advance(0.2)
assert(zoom == 35, "the mount that started during a peek was not applied after release")

-- 11. NPC interaction: closer while a conversation window is open, previous
--     zoom back afterwards, combat wins, unrelated windows are ignored.
assert(db.interactionZoom == false and db.interactionZoomFactor == 8, "interaction defaults changed")
reset()
db.interactionZoom = true
db.zoomRestoreSetting = "adaptive"
evaluate("before_npc")
zoom = 13 -- the player had scrolled in a little
f:OnInteractionFrame(true, 5) -- Merchant
assert(evaluate("merchant") == 8 and stateOf() == "interaction", "merchant window did not zoom in")
f:OnInteractionFrame(false, 5)
assert(evaluate("merchant_closed") == 13, "closing the window did not restore the previous zoom (" .. tostring(zoom) .. ")")
assert(not f:OnInteractionFrame(true, 62), "barber shop (own camera) was treated as an NPC conversation")
assert(not f:IsInteractionActive(), "ignored window left an interaction open")
f:OnInteractionFrame(true, 4) -- QuestGiver
world.combat = true
evaluate("ambush")
assert(stateOf() == "combat", "NPC interaction beat combat")
world.combat = false
f:OnInteractionFrame(false, 4)
-- Mounted vendor (e.g. a vendor mount): interaction wins, then mount resumes.
db.zoomRestoreSetting = "never"
reset()
db.interactionZoom = true
world.mounted = true
evaluate("mounted")
f:OnInteractionFrame(true, 5)
assert(evaluate("mount_vendor") == 8, "mounted NPC interaction did not zoom in")
f:OnInteractionFrame(false, 5)
assert(evaluate("mount_vendor_closed") == 35, "mount distance did not resume after the window closed")
-- A missed HIDE is cleared by a loading screen.
f:OnInteractionFrame(true, 17)
assert(f:ClearInteractions() and not f:IsInteractionActive(), "loading screen did not clear a stuck interaction")
db.interactionZoom = false
db.zoomRestoreSetting = "never"

-- 12. Housing: own distance inside a house, above indoor, below combat and
--     the NPC window; the house editor pauses Smart Zoom until it closes.
assert(db.housingZoom == false and db.housingZoomFactor == 10, "housing defaults changed")
reset()
world.house, world.indoors = true, true
assert(evaluate("house_off") == 15, "house distance is not opt-in")
db.housingZoom, db.indoorZoom = true, true
assert(evaluate("house_in") == 10 and stateOf() == "housing", "house distance did not beat indoor")
f:RefreshIndoorWatch(db)
assert(f._indoorWatch:IsShown(), "place poller not running for the house")
world.house = false
assert(evaluate("house_out") == 12 and stateOf() == "indoor", "leaving the house did not fall back to indoor")
world.house = true
evaluate("house_back")
world.combat = true
evaluate("house_pull")
assert(stateOf() == "combat", "combat did not beat the house distance")
world.combat = false
evaluate("house_drop", 20)
assert(zoom == 10 and stateOf() == "housing", "combat in the house did not return to the house distance")
f:OnInteractionFrame(true, 5)
db.interactionZoom = true
assert(evaluate("house_vendor") == 8, "NPC window in the house did not win")
f:OnInteractionFrame(false, 5)
db.interactionZoom = false
evaluate("house_vendor_closed")
-- The editor: the game owns the camera, Smart Zoom must not move it.
world.editor = true
assert(f:OnHouseEditorChanged(), "editor open was not noticed")
zoom = 25 -- the editor camera moved
world.house = false
evaluate("editor_event")
assert(zoom == 25, "Smart Zoom moved the camera while the house editor was open")
world.house = true
world.editor = false
assert(f:OnHouseEditorChanged(), "editor close was not noticed")
advance(0.2)
assert(zoom == 10 and stateOf() == "housing", "closing the editor did not re-apply the house distance")
assert(not f:OnHouseEditorChanged(), "unchanged editor state triggered an update")
-- A client without the housing API: no state, no poller for it.
local housing, editor = _G.C_Housing, _G.C_HouseEditor
_G.C_Housing, _G.C_HouseEditor = nil, nil
db.indoorZoom = false
world.indoors = false
assert(evaluate("no_housing_api", 20) == 15 and stateOf() == "normal", "house state without the housing API")
assert(not ns.Compat.SupportsHousing() and not f:IsHouseEditorActive(), "missing housing API read as present")
f:RefreshIndoorWatch(db)
assert(not f._indoorWatch:IsShown(), "place poller ran without any place API")
_G.C_Housing, _G.C_HouseEditor = housing, editor
reset()

-- 13. Cities and inns: IsResting() gives its own calm distance with a
--     delayed return, below indoor, ignored inside instances.
assert(db.restingZoom == false and db.restingZoomFactor == 15 and db.restingReturnDelay == 2, "resting defaults changed")
reset()
db.restingZoomFactor = 25 -- the default equals the normal distance here
world.resting = true
assert(evaluate("city_off") == 15, "city distance is not opt-in")
db.restingZoom = true
assert(evaluate("city") == 25 and stateOf() == "resting", "city distance did not apply")
world.resting = false
assert(evaluate("city_exit", 1) == 25, "leaving the city did not wait for the return delay")
world.resting = true
evaluate("city_back", 3)
assert(zoom == 25 and stateOf() == "resting", "a stale city return fired after walking back in")
world.resting = false
evaluate("city_exit_again", 2.5)
assert(zoom == 15 and stateOf() == "normal", "city return did not finish after the delay")
-- An inn in the city takes the indoor distance; leaving it goes back to the city.
world.resting = true
db.indoorZoom = true
world.indoors = true
assert(evaluate("inn") == 12 and stateOf() == "indoor", "indoor did not beat the city distance")
world.indoors = false
evaluate("inn_exit", 2)
assert(zoom == 25 and stateOf() == "resting", "leaving the inn did not return to the city distance")
-- Combat in the city wins; instances ignore rested areas.
world.combat = true
evaluate("city_pull")
assert(stateOf() == "combat", "combat did not beat the city distance")
world.combat = false
evaluate("city_drop", 20)
assert(stateOf() == "resting", "combat in the city did not return to the city distance")
world.instance = true
assert(evaluate("instance_rest", 20) == 15 and stateOf() == "normal", "a rested area inside an instance used the city distance")
db.restingZoomFactor = 15
reset()

-- 14. Preset cycle: steps the preset of the current situation only.
reset()
assert(f:GetCycleDistanceKey(db) == "minZoomFactor", "normal state did not cycle the normal preset")
db.normalZoomPreset = "manual" -- 15 yd manual: the next preset beyond it is Balanced (21 yd)
assert(f:CyclePreset(1) == "balanced" and zoom == 21, "next preset from manual 15 yd was not Balanced")
assert(f:CyclePreset(1) == "far" and f:CyclePreset(1) == "max" and f:CyclePreset(1) == "close", "preset cycle did not wrap")
assert(f:CyclePreset(-1) == "max", "previous preset did not wrap backwards")
assert(db.mountZoomPreset == "manual", "cycling the normal preset changed the mount preset")
world.mounted = true
evaluate("cycle_mount")
assert(f:GetCycleDistanceKey(db) == "mountZoomFactor", "mounted state did not cycle the mount preset")
assert(f:CyclePreset("close") == "close" and db.mountZoomPreset == "close" and zoom == 14, "named mount preset was not applied")
assert(f:CyclePreset("manual") == "manual" and zoom == 35, "manual did not return to the slider distance")
assert(f:CyclePreset("nonsense") == nil, "an unknown preset name was accepted")
world.mounted = false
db.indoorZoom, world.indoors = true, true
evaluate("cycle_indoor")
local none, noneState = f:CyclePreset(1)
assert(none == nil and noneState == "indoor", "indoor state (no presets) changed a preset")
db.indoorZoom, world.indoors = false, false
db.autoCombatZoom, db.autoMountZoom = false, false
assert(f:GetCycleDistanceKey(db) == "maxZoomFactor", "Smart Zoom off did not cycle the manual maximum")
db.autoCombatZoom, db.autoMountZoom = true, true
db.normalZoomPreset, db.manualMaxPreset = "manual", "manual"
local said = {}
local send = f.SendMessage
f.SendMessage = function(_, text) said[#said + 1] = text end
assert(f:RunPresetCommand("next") == "balanced", "/mcd preset next failed")
assert(#said == 1, "/mcd preset next did not report the new preset")
assert(f:RunPresetCommand("bogus") == nil and #said == 2, "/mcd preset bogus did not print usage")
f.SendMessage = send
f:CyclePreset("manual")
reset()

-- 15. Slash command, bindings and events are wired.
local core = assert(io.open("Core.lua")):read("*a")
local bindings = assert(io.open("Bindings.xml")):read("*a")
local functions = assert(io.open("Functions.lua")):read("*a")
for _, name in ipairs({ "MAXCAMDIST_NEXT_PRESET", "MAXCAMDIST_PREV_PRESET", "MAXCAMDIST_PEEK", "MAXCAMDIST_TOGGLE_COMBAT_ZOOM", "MAXCAMDIST_TOGGLE_MOUNT_ZOOM" }) do
    assert(bindings:find('name="' .. name .. '"', 1, true), "binding missing: " .. name)
    assert(core:find("BINDING_NAME_" .. name, 1, true), "binding label missing: " .. name)
end
assert(bindings:find('runOnUp="true"', 1, true), "peek binding does not see key release")
assert(functions:find('command == "peek"', 1, true), "slash command peek missing")
assert(functions:find('command == "preset"', 1, true), "slash command preset missing")
for _, event in ipairs({ "ZONE_CHANGED", "ZONE_CHANGED_INDOORS",
    "PLAYER_INTERACTION_MANAGER_FRAME_SHOW", "PLAYER_INTERACTION_MANAGER_FRAME_HIDE",
    "PLAYER_UPDATE_RESTING", "HOUSE_PLOT_ENTERED", "HOUSE_PLOT_EXITED", "HOUSE_EDITOR_MODE_CHANGED" }) do
    assert(core:find("eventHandlers." .. event .. " =", 1, true), "Core does not handle " .. event)
end

print("probe_situations: PASS (taxi, vehicle opt-in, indoor distance + doorway delay, combat return indoors, instances, poller, peek, NPC interaction, housing + editor, city, preset cycle)")
