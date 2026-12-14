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
local function stateOf()
    return ns.CameraStateController:GetState()
end
local function reset()
    for k in pairs(world) do world[k] = false end
    db.indoorZoom, db.indoorZoomInInstances = false, false
    db.houseZoom, db.cityZoom = false, false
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

-- 12. Housing: own calm distance inside a house, combat returns to it, and
--     the house editor pauses Smart Zoom entirely.
assert(db.houseZoom == false and db.houseZoomFactor == 10, "housing defaults changed")
assert(f:SupportsHousing(), "housing API not detected")
reset()
world.house = true
assert(evaluate("house_off") == 15, "house distance applied while the option is off")
db.houseZoom = true
assert(evaluate("house") == 10 and stateOf() == "house", "house distance not applied")
world.indoors, db.indoorZoom = true, true
assert(evaluate("house_indoor") == 10, "indoor beat the house distance")
world.combat = true
assert(evaluate("house_combat") == 39, "combat did not win inside the house")
world.combat = false
assert(evaluate("house_combat_end", 20) == 10, "leaving combat did not return to the house distance")
world.editor = true
world.combat = true
assert(evaluate("editor") == 10 and f:IsHouseEditorActive(), "Smart Zoom moved the camera while the house editor was open")
world.editor, world.combat = false, false
world.house, world.indoors = false, false
assert(evaluate("editor_closed", 20) == 15, "Smart Zoom did not catch up after the editor closed")
-- The house editor owns its camera: no peek while it is open.
world.editor = true
assert(not f:BeginPeek() and not f:IsPeekActive(), "peek moved the house editor camera")
world.editor = false
world.editor = false
assert(f:BeginPeek()); advance(0)
world.editor, zoom = true, 23
assert(f:EndPeek()); advance(1)
assert(zoom == 23 and not f:IsPeekActive(), "peek release moved the editor camera")
world.editor = false
f:AdjustCamera(true); advance(1)
-- A peek held through a loading screen does not leave Smart Zoom paused.
f:BeginPeek(); advance(0)
f:EndPeek(); advance(0)
assert(not f:IsPeekActive(), "peek still active after release")
-- The house interior has no enter/leave event: with only the house option
-- on, the place poller must still run and see the house.
reset()
db.houseZoom = true
f:RefreshIndoorWatch(db)
assert(f._indoorWatch:IsShown(), "place poller not running for the house alone")
assert(f:GetPlaceKey(db) == "--", "place key wrong outside")
world.house = true
assert(f:GetPlaceKey(db) == "-h", "place poller did not see the house")
-- A delayed combat return must not move the camera once the editor is open.
assert(evaluate("house_again") == 10, "house distance not applied")
world.combat = true
evaluate("house_pull2")
world.combat = false
evaluate("house_drop2", 0)
world.editor = true
zoom = 27 -- the editor camera
advance(20)
assert(zoom == 27, "a delayed combat return moved the house editor camera")
world.editor = false
f:AdjustCamera(true); advance(0.5) -- what HOUSE_EDITOR_MODE_CHANGED schedules
assert(zoom == 10 and stateOf() == "house", "house distance not re-applied after the editor (" .. tostring(zoom) .. ")")
db.houseZoom = false
reset()

-- 13. Cities and inns: own calm distance while resting; indoor and house win,
--     combat wins and returns to it, mount wins, leaving the city returns.
assert(db.cityZoom == false and db.cityZoomFactor == 20, "city defaults changed")
reset()
world.resting = true
assert(evaluate("city_off") == 15, "city distance applied while the option is off")
db.cityZoom = true
assert(evaluate("city") == 20 and stateOf() == "city", "city distance not applied")
world.indoors, db.indoorZoom = true, true
assert(evaluate("inn") == 12, "indoor distance did not win inside the inn")
world.indoors = false
assert(evaluate("inn_left", 20) == 20, "leaving the inn did not return to the city distance")
world.mounted = true
assert(evaluate("city_mount") == 35, "mount did not win in the city")
world.mounted = false
assert(evaluate("city_dismount", 20) == 20, "dismount did not return to the city distance")
world.combat = true
assert(evaluate("city_combat") == 39, "combat did not win in the city")
world.combat = false
assert(evaluate("city_combat_end", 20) == 20, "leaving combat did not return to the city distance")
world.resting = false
assert(evaluate("city_left", 20) == 15, "leaving the city did not return to the normal distance")
-- Leaving the city waits for its return delay; walking back cancels it;
-- a rested area inside an instance is ignored.
assert(db.cityReturnDelay == 2, "city return delay default changed")
world.resting = true
evaluate("city2", 20)
world.resting = false
assert(evaluate("city_exit", 1) == 20, "leaving the city did not wait for the return delay")
world.resting = true
evaluate("city_back", 3)
assert(zoom == 20 and stateOf() == "city", "a stale city return fired after walking back in")
world.instance = true
assert(evaluate("city_instance", 20) == 15, "a rested area inside an instance used the city distance")
db.cityZoom = false
reset()

-- 13b. Preset cycle: steps the preset of the current situation only.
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
local said = {}
local send = f.SendMessage
f.SendMessage = function(_, text) said[#said + 1] = text end
assert(f:RunPresetCommand("next") == "close", "/mcd preset next failed")
assert(#said == 1, "/mcd preset next did not report the new preset")
assert(f:RunPresetCommand("bogus") == nil and #said == 2, "/mcd preset bogus did not print usage")
for command, key in pairs({ autozoom = "autoCombatZoom", automount = "autoMountZoom" }) do
    f:SlashCmdHandler(command .. " OFF ")
    assert(db[key] == false)
    f:SlashCmdHandler(command .. " off")
    f:SlashCmdHandler(command .. " of")
    assert(db[key] == false, "repeated or invalid command toggled zoom")
    f:SlashCmdHandler(command)
    assert(db[key] == true, "key binding no longer toggles zoom")
    zoom = 19
    f:SlashCmdHandler(command .. " on")
    assert(db[key] and zoom == 19, "repeated on moved the camera")
end
f:SlashCmdHandler("peek typo")
assert(not f:IsPeekActive())
f.SendMessage = send
f:CyclePreset("manual")
reset()

-- 14. Slash command, bindings and events are wired.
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
assert(core:find("SafeCall(ns.Functions.EndPeek", 1, true), "loading screen does not end a held peek")
assert(functions:find("Functions._peek = nil", 1, true), "AFK does not clear a held peek")
for _, event in ipairs({ "ZONE_CHANGED", "ZONE_CHANGED_INDOORS",
    "PLAYER_INTERACTION_MANAGER_FRAME_SHOW", "PLAYER_INTERACTION_MANAGER_FRAME_HIDE",
    "HOUSE_PLOT_ENTERED", "HOUSE_PLOT_EXITED", "HOUSE_EDITOR_MODE_CHANGED", "PLAYER_UPDATE_RESTING" }) do
    assert(core:find("eventHandlers." .. event .. " =", 1, true), "Core does not handle " .. event)
end

print("probe_situations: PASS (taxi, vehicle opt-in, indoor distance + doorway delay, combat return indoors, instances, poller, peek, NPC interaction, housing + interior poller + editor, cities + return delay, preset cycle)")
