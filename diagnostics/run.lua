-- Max Camera Distance: auto-zoom and settings-conflict diagnostics.
--   lua5.1 diagnostics/run.lua [flavor ...]
-- Every scenario starts from a fresh simulated client and a fresh profile.
-- Exit with a nonzero status on any failure.
local print = print
local Sim = dofile("diagnostics/sim.lua")

local flavors = { ... }
if #flavors == 0 then flavors = { "retail", "era", "tbc", "titan", "mists", "forever" } end

local failures, passes = 0, dofile("diagnostics/motion.lua")
local currentFlavor
local function check(name, ok, detail)
    if ok then
        passes = passes + 1
    else
        failures = failures + 1
        print(string.format("  FAIL [%s] %s%s", currentFlavor, name, detail and ("  -> " .. detail) or ""))
    end
end
local function near(a, b) return a and b and math.abs(a - b) < 0.3 end
local function fmt(v) return v and string.format("%.1f", v) or "nil" end

-- Baseline profile used by most scenarios.
local BASE = {
    autoCombatZoom = true, autoMountZoom = true,
    minZoomFactor = 15, mountZoomFactor = 30, worldCombatZoomFactor = 25,
    dungeonCombatZoomFactor = 28, raidCombatZoomFactor = 33,
    maxZoomFactor = 39, zoomTransitionTime = 0.3, dismountDelay = 0,
    worldCombatReturnDelay = 0.4, adaptiveCombatReturn = false,
}

local liveSims = {}
local function NewSim(flavor, profile)
    local sim = Sim.New({ flavor = flavor })
    liveSims[#liveSims + 1] = sim
    sim:Login()
    local db = sim:DB()
    for k, v in pairs(BASE) do db[k] = v end
    if sim.maxYards < 39 then db.maxZoomFactor = sim.maxYards end
    for k, v in pairs(profile or {}) do db[k] = v end
    sim.ns.Functions:AdjustCamera(true)
    sim:Advance(2)
    return sim
end

-- The player scrolls the wheel to `yards` (absolute).
local function WheelTo(sim, yards)
    sim:Wheel(yards - sim:Zoom())
    sim:Advance(0.5)
end

local function Change(sim, field, value, event, ...)
    sim.world[field] = value
    if event then sim.Fire(event, ...) end
end

local scenarios = {}
local function scenario(name, fn) scenarios[#scenarios + 1] = { name = name, fn = fn } end

-- ---------------------------------------------------------------------------
-- 1. Ambient world events must not undo the player's own zoom in a calm state.
scenario("ambient events keep the player's zoom", function(flavor)
    local events = {
        { "ZONE_CHANGED_NEW_AREA" }, { "ZONE_CHANGED" }, { "GROUP_ROSTER_UPDATE" },
        { "UNIT_AURA", "player" }, { "PLAYER_UPDATE_RESTING" }, { "ENCOUNTER_END" },
        { "PLAYER_CONTROL_GAINED" }, { "PLAYER_DIFFICULTY_CHANGED" }, { "UPDATE_SHAPESHIFT_FORM" },
        { "PLAYER_MOUNT_DISPLAY_CHANGED" }, { "UNIT_FLAGS", "party1" }, { "PLAYER_FLAGS_CHANGED" },
        { "LOADING_SCREEN_DISABLED" }, { "CVAR_UPDATE", "cameraView", "2" },
        { "PLAYER_ENTERING_WORLD", false, false }, { "TRAIT_CONFIG_UPDATED" },
        { "ACTIVE_TALENT_GROUP_CHANGED" },
    }
    for _, ev in ipairs(events) do
        local sim = NewSim(flavor)
        WheelTo(sim, 22)
        sim:MarkMoves()
        sim.Fire(unpack(ev))
        sim:Advance(3)
        check("event " .. ev[1] .. " keeps wheel zoom 22", near(sim:Zoom(), 22),
            "zoom=" .. fmt(sim:Zoom()) .. " moves=" .. #sim:MovesSinceMark())
    end
    -- Camera view keys (SetView hook).
    local sim = NewSim(flavor)
    WheelTo(sim, 22)
    _G.SetView(2)
    sim:Advance(3)
    check("SetView keeps wheel zoom 22", near(sim:Zoom(), 22), "zoom=" .. fmt(sim:Zoom()))
end)

-- 2. Changing a setting that does not affect the current state's distance
--    must not move the camera.
scenario("unrelated settings do not move the camera", function(flavor)
    local probe = NewSim(flavor)
    local Config = probe.ns.Config
    local keys = {}
    local function walk(group)
        for k, o in pairs(group.args or {}) do
            if o.type == "group" then walk(o)
            elseif o.set and (o.type == "toggle" or o.type == "select" or o.type == "range") then
                keys[#keys + 1] = k
            end
        end
    end
    walk(Config.options)
    table.sort(keys)
    -- Settings whose change legitimately moves the camera in the normal state.
    local affectsNormal = { minZoomFactor = true, normalZoomPreset = true, combatMinZoom = true,
        autoCombatZoom = true, autoMountZoom = true, smartZoomLimitsMaxDistance = true,
        resetBtn = true,
        indoorZoom = false, cityZoom = false, houseZoom = false, interactionZoom = false }
    for _, key in ipairs(keys) do
        local sim = NewSim(flavor)
        local opt = sim:FindOption(key)
        local hidden = opt.hidden and select(2, pcall(opt.hidden, { key }))
        if not hidden and not affectsNormal[key] then
            local cur = opt.get and select(2, pcall(opt.get, { key }))
            local new
            if opt.type == "toggle" then new = not cur
            elseif opt.type == "range" then
                new = (cur ~= opt.max) and opt.max or opt.min
            else
                local vals = type(opt.values) == "function" and select(2, pcall(opt.values, { key })) or opt.values
                for v in pairs(type(vals) == "table" and vals or {}) do if v ~= cur then new = v break end end
            end
            if new ~= nil then
                WheelTo(sim, 22)
                sim:MarkMoves()
                local ok, err = pcall(opt.set, { key }, new)
                if not ok then sim.report("set " .. key, err) end
                sim:Advance(3)
                -- A lower wheel limit legitimately clamps the camera.
                check("setting " .. key .. " keeps wheel zoom 22", near(sim:Zoom(), math.min(22, sim:Cap())),
                    "zoom=" .. fmt(sim:Zoom()) .. " (" .. tostring(cur) .. " -> " .. tostring(new) .. ")")
            end
        end
        for _, e in ipairs(sim.errors) do check("no Lua error changing " .. key, false, e) end
    end
end)

-- 3. Mount cycle and zoom restore.
scenario("mount cycle", function(flavor)
    for _, restore in ipairs({ "adaptive", "always", "never" }) do
        local sim = NewSim(flavor, { zoomRestoreSetting = restore })
        WheelTo(sim, 12)
        Change(sim, "mounted", true, "PLAYER_MOUNT_DISPLAY_CHANGED"); sim:Advance(2)
        check("mount -> mount distance (" .. restore .. ")", near(sim:Zoom(), 30), "zoom=" .. fmt(sim:Zoom()))
        Change(sim, "mounted", false, "PLAYER_MOUNT_DISPLAY_CHANGED"); sim:Advance(2)
        local expected = restore == "never" and 15 or 12
        check("dismount -> " .. expected .. " (" .. restore .. ")", near(sim:Zoom(), expected), "zoom=" .. fmt(sim:Zoom()))
    end
    -- Mount Zoom only: the documented baseline is "the distance the camera
    -- returns to when you are neither in combat nor mounted".
    local sim = NewSim(flavor, { autoCombatZoom = false, zoomRestoreSetting = "never" })
    WheelTo(sim, 22)
    Change(sim, "mounted", true, "PLAYER_MOUNT_DISPLAY_CHANGED"); sim:Advance(2)
    Change(sim, "mounted", false, "PLAYER_MOUNT_DISPLAY_CHANGED"); sim:Advance(2)
    check("mount-only dismount goes to Normal Distance 15, not max", near(sim:Zoom(), 15), "zoom=" .. fmt(sim:Zoom()))
    -- Player zoom while mounted is respected by later events.
    sim = NewSim(flavor)
    Change(sim, "mounted", true, "PLAYER_MOUNT_DISPLAY_CHANGED"); sim:Advance(2)
    WheelTo(sim, 35)
    for _ = 1, 3 do sim.Fire("UNIT_AURA", "player"); sim.Fire("ZONE_CHANGED_NEW_AREA"); sim:Advance(1) end
    check("wheel while mounted is kept", near(sim:Zoom(), math.min(35, sim.maxYards)), "zoom=" .. fmt(sim:Zoom()))
end)

-- Flight paths: UnitOnTaxi can flip a moment after PLAYER_CONTROL_LOST /
-- PLAYER_CONTROL_GAINED, with no event of its own.
scenario("flight path", function(flavor)
    for _, lag in ipairs({ 0, 0.5 }) do
        local sim = NewSim(flavor, { mountZoomOnTaxi = true, zoomRestoreSetting = "never" })
        sim.Fire("PLAYER_CONTROL_LOST"); sim:Advance(lag)
        sim.world.taxi = true; sim:Advance(2)
        check("taxi (lag " .. lag .. ") -> mount distance 30", near(sim:Zoom(), 30) and sim:State() == "mount",
            "zoom=" .. fmt(sim:Zoom()) .. " state=" .. tostring(sim:State()))
        sim:Advance(20)
        sim.Fire("PLAYER_CONTROL_GAINED"); sim:Advance(lag)
        sim.world.taxi = false; sim:Advance(2)
        check("landing (lag " .. lag .. ") -> normal 15", near(sim:Zoom(), 15) and sim:State() == "normal",
            "zoom=" .. fmt(sim:Zoom()) .. " state=" .. tostring(sim:State()))
        Change(sim, "mounted", true, "PLAYER_MOUNT_DISPLAY_CHANGED"); sim:Advance(2)
        check("mount after landing (lag " .. lag .. ") -> 30", near(sim:Zoom(), 30) and sim:State() == "mount",
            "zoom=" .. fmt(sim:Zoom()) .. " state=" .. tostring(sim:State()))
        Change(sim, "mounted", false, "PLAYER_MOUNT_DISPLAY_CHANGED"); sim:Advance(2)
        check("dismount after landing (lag " .. lag .. ") -> 15", near(sim:Zoom(), 15),
            "zoom=" .. fmt(sim:Zoom()))
    end
    -- Option off: the ride is ignored and nothing is polled for it.
    local sim = NewSim(flavor, { mountZoomOnTaxi = false, zoomRestoreSetting = "never" })
    sim.Fire("PLAYER_CONTROL_LOST"); sim.world.taxi = true; sim:Advance(2)
    check("taxi option off keeps 15", near(sim:Zoom(), 15), "zoom=" .. fmt(sim:Zoom()))
end)

-- 4. Combat cycle, return delay, flicker.
scenario("combat cycle", function(flavor)
    local sim = NewSim(flavor)
    WheelTo(sim, 12)
    Change(sim, "combat", true, "PLAYER_REGEN_DISABLED"); sim:Advance(1)
    check("combat -> world combat distance 25", near(sim:Zoom(), 25), "zoom=" .. fmt(sim:Zoom()))
    Change(sim, "combat", false, "PLAYER_REGEN_ENABLED"); sim:Advance(0.2)
    check("return delay holds the combat distance", near(sim:Zoom(), 25), "zoom=" .. fmt(sim:Zoom()))
    sim:Advance(2)
    check("leaving combat restores the pre-combat zoom 12", near(sim:Zoom(), 12), "zoom=" .. fmt(sim:Zoom()))

    -- Combat drop shorter than the return delay must not pump the camera.
    sim = NewSim(flavor)
    Change(sim, "combat", true, "PLAYER_REGEN_DISABLED"); sim:Advance(1)
    sim:MarkMoves()
    Change(sim, "combat", false, "PLAYER_REGEN_ENABLED"); sim:Advance(0.2)
    Change(sim, "combat", true, "PLAYER_REGEN_DISABLED"); sim:Advance(1)
    check("short combat drop does not move the camera", #sim:MovesSinceMark() == 0,
        #sim:MovesSinceMark() .. " moves")

    -- Smart Zoom off entirely: nothing ever animates the camera.
    sim = NewSim(flavor, { autoCombatZoom = false, autoMountZoom = false,
        indoorZoom = true, cityZoom = true, interactionZoom = true })
    WheelTo(sim, 20)
    sim:MarkMoves()
    Change(sim, "combat", true, "PLAYER_REGEN_DISABLED"); sim:Advance(1)
    Change(sim, "combat", false, "PLAYER_REGEN_ENABLED"); sim:Advance(1)
    Change(sim, "mounted", true, "PLAYER_MOUNT_DISPLAY_CHANGED"); sim:Advance(1)
    Change(sim, "mounted", false, "PLAYER_MOUNT_DISPLAY_CHANGED"); sim:Advance(1)
    Change(sim, "indoors", true, "ZONE_CHANGED_INDOORS"); sim:Advance(1)
    Change(sim, "resting", true, "PLAYER_UPDATE_RESTING"); sim:Advance(1)
    sim.Fire("PLAYER_INTERACTION_MANAGER_FRAME_SHOW", 5); sim:Advance(1)
    sim.Fire("LOADING_SCREEN_DISABLED"); sim:Advance(2)
    check("Smart Zoom off: camera never moved", #sim:MovesSinceMark() == 0 and near(sim:Zoom(), 20),
        #sim:MovesSinceMark() .. " moves, zoom=" .. fmt(sim:Zoom()))
end)

-- 5. Group combat triggers.
scenario("group combat", function(flavor)
    local sim = NewSim(flavor)
    Change(sim, "party", true, "GROUP_ROSTER_UPDATE"); sim:Advance(1)
    WheelTo(sim, 18)
    sim.world.partyInRange = false
    Change(sim, "partyCombat", true, "UNIT_FLAGS", "party1"); sim:Advance(2)
    check("party member fighting out of range does not trigger combat zoom",
        near(sim:Zoom(), 18) and sim:State() ~= "combat", "state=" .. tostring(sim:State()) .. " zoom=" .. fmt(sim:Zoom()))
    sim.world.partyInRange = true
    sim.Fire("UNIT_FLAGS", "party1"); sim:Advance(2)
    check("party member fighting nearby triggers combat zoom", sim:State() == "combat", "state=" .. tostring(sim:State()))

    -- Out-of-combat party in the open world: a pull uses the open-world
    -- distance, not the dungeon one.
    sim = NewSim(flavor)
    Change(sim, "party", true, "GROUP_ROSTER_UPDATE"); sim:Advance(1)
    Change(sim, "combat", true, "PLAYER_REGEN_DISABLED"); sim:Advance(1)
    check("open-world party combat uses the world distance 25", near(sim:Zoom(), 25), "zoom=" .. fmt(sim:Zoom()))

    -- Combat triggers switched off do not fire.
    sim = NewSim(flavor, { combatZoomOnGroup = false })
    Change(sim, "party", true, "GROUP_ROSTER_UPDATE"); sim:Advance(1)
    WheelTo(sim, 18)
    Change(sim, "partyCombat", true, "UNIT_FLAGS", "party1"); sim:Advance(2)
    check("group trigger off: party combat ignored", near(sim:Zoom(), 18), "zoom=" .. fmt(sim:Zoom()))
    sim = NewSim(flavor, { combatZoomOnPlayer = false, combatZoomOnThreat = false })
    WheelTo(sim, 18)
    Change(sim, "combat", true, "PLAYER_REGEN_DISABLED"); sim:Advance(2)
    check("player trigger off: own combat ignored", near(sim:Zoom(), 18), "zoom=" .. fmt(sim:Zoom()))
end)

-- 6. Place distances (indoor / city / interaction).
scenario("place distances", function(flavor)
    local sim = NewSim(flavor)
    WheelTo(sim, 22)
    Change(sim, "indoors", true, "ZONE_CHANGED_INDOORS"); sim:Advance(2)
    check("indoor option off: going indoors keeps 22", near(sim:Zoom(), 22), "zoom=" .. fmt(sim:Zoom()))

    sim = NewSim(flavor, { indoorZoom = true, indoorZoomFactor = 10 })
    WheelTo(sim, 13)
    Change(sim, "indoors", true); sim:Advance(1)
    check("indoors -> 10", near(sim:Zoom(), 10), "zoom=" .. fmt(sim:Zoom()))
    Change(sim, "indoors", false); sim:Advance(0.5)
    check("doorway delay holds 10", near(sim:Zoom(), 10), "zoom=" .. fmt(sim:Zoom()))
    sim:Advance(2)
    check("outdoors again -> back to 13", near(sim:Zoom(), 13), "zoom=" .. fmt(sim:Zoom()))

    sim = NewSim(flavor, { cityZoom = true, cityZoomFactor = 20 })
    WheelTo(sim, 22)
    Change(sim, "resting", true, "PLAYER_UPDATE_RESTING"); sim:Advance(1)
    check("city -> 20", near(sim:Zoom(), 20), "zoom=" .. fmt(sim:Zoom()))
    WheelTo(sim, 26)
    sim.Fire("ZONE_CHANGED"); sim.Fire("GROUP_ROSTER_UPDATE"); sim:Advance(2)
    check("wheel inside the city is kept", near(sim:Zoom(), 26), "zoom=" .. fmt(sim:Zoom()))

    sim = NewSim(flavor, { interactionZoom = true })
    WheelTo(sim, 13)
    sim.Fire("PLAYER_INTERACTION_MANAGER_FRAME_SHOW", 5); sim:Advance(1)
    check("merchant -> 8", near(sim:Zoom(), 8), "zoom=" .. fmt(sim:Zoom()))
    sim.Fire("PLAYER_INTERACTION_MANAGER_FRAME_HIDE", 5); sim:Advance(1)
    check("merchant closed -> back to 13", near(sim:Zoom(), 13), "zoom=" .. fmt(sim:Zoom()))
end)

-- 7. Login / reload.
scenario("login", function(flavor)
    local sim = NewSim(flavor, { autoCombatZoom = false, autoMountZoom = true })
    -- Fresh session: zoom 15 from the client, Mount Zoom on.
    sim.camera.zoom = 15
    sim:MarkMoves()
    sim.Fire("PLAYER_ENTERING_WORLD", false, true); sim:Advance(10)
    check("reload with Mount Zoom only does not zoom out to max", not near(sim:Zoom(), sim.maxYards),
        "zoom=" .. fmt(sim:Zoom()))
end)

-- 8. AFK round trip.
scenario("afk", function(flavor)
    local sim = NewSim(flavor, { afkMode = true, afkDelay = 0, afkHideUI = false })
    WheelTo(sim, 22)
    Change(sim, "afk", true, "PLAYER_FLAGS_CHANGED"); sim:Advance(2)
    check("AFK zooms out", near(sim:Zoom(), sim.maxYards), "zoom=" .. fmt(sim:Zoom()))
    Change(sim, "afk", false, "PLAYER_FLAGS_CHANGED"); sim:Advance(2)
    check("AFK end restores 22", near(sim:Zoom(), 22), "zoom=" .. fmt(sim:Zoom()))
end)

-- 9. Overlapping options: the priority ladder must give one clear answer.
scenario("overlapping options", function(flavor)
    local function S(p) local sim = NewSim(flavor, p); WheelTo(sim, 13); return sim end
    local function expect(sim, label, yards)
        check(label, near(sim:Zoom(), yards), "zoom=" .. fmt(sim:Zoom()) .. " state=" .. tostring(sim:State()))
    end

    -- NPC window while mounted, then dismount with the window still open.
    local sim = S({ interactionZoom = true })
    Change(sim, "mounted", true, "PLAYER_MOUNT_DISPLAY_CHANGED"); sim:Advance(1)
    sim.Fire("PLAYER_INTERACTION_MANAGER_FRAME_SHOW", 5); sim:Advance(1)
    expect(sim, "NPC window beats mount", 8)
    Change(sim, "mounted", false, "PLAYER_MOUNT_DISPLAY_CHANGED"); sim:Advance(1)
    expect(sim, "dismount with NPC window open stays at 8", 8)
    sim.Fire("PLAYER_INTERACTION_MANAGER_FRAME_HIDE", 5); sim:Advance(2)
    expect(sim, "NPC window closed -> normal 13 restored", 13)

    -- Combat beats the NPC window; after combat the window distance returns.
    sim = S({ interactionZoom = true })
    sim.Fire("PLAYER_INTERACTION_MANAGER_FRAME_SHOW", 5); sim:Advance(1)
    Change(sim, "combat", true, "PLAYER_REGEN_DISABLED"); sim:Advance(1)
    expect(sim, "combat beats NPC window", 25)
    Change(sim, "combat", false, "PLAYER_REGEN_ENABLED"); sim:Advance(2)
    expect(sim, "after combat the open NPC window applies again", 8)

    -- Mount indoors: mount wins; dismount indoors -> indoor distance.
    sim = S({ indoorZoom = true, indoorZoomFactor = 10 })
    Change(sim, "indoors", true); sim:Advance(1)
    Change(sim, "mounted", true, "PLAYER_MOUNT_DISPLAY_CHANGED"); sim:Advance(1)
    expect(sim, "mounted indoors uses the mount distance", 30)
    Change(sim, "mounted", false, "PLAYER_MOUNT_DISPLAY_CHANGED"); sim:Advance(1)
    expect(sim, "dismount indoors -> indoor 10", 10)

    -- Indoor beats city (an inn).
    sim = S({ indoorZoom = true, indoorZoomFactor = 10, cityZoom = true, cityZoomFactor = 14 })
    Change(sim, "resting", true, "PLAYER_UPDATE_RESTING"); sim:Advance(1)
    expect(sim, "rested area -> city 14", 14)
    Change(sim, "indoors", true); sim:Advance(1)
    expect(sim, "inside the inn -> indoor 10", 10)
    Change(sim, "indoors", false); sim:Advance(3)
    expect(sim, "out of the inn, still rested -> city 14", 14)

    -- Mount mode "flying": ground mount does not trigger the mount distance.
    if sim.ns.Compat.USES_MODERN_API or flavor == "mists" or flavor == "titan" or flavor == "tbc" then
        sim = S({ mountZoomMode = "flying" })
        sim.world.flyingMount = false
        Change(sim, "mounted", true, "PLAYER_MOUNT_DISPLAY_CHANGED"); sim:Advance(1)
        expect(sim, "flying mode: ground mount keeps 13", 13)
        Change(sim, "mounted", false, "PLAYER_MOUNT_DISPLAY_CHANGED"); sim:Advance(1)
        sim.world.flyingMount = true
        Change(sim, "mounted", true, "PLAYER_MOUNT_DISPLAY_CHANGED"); sim:Advance(1)
        expect(sim, "flying mode: flying mount -> 30", 30)
    end

    -- Dismount delay: quick remount does not pump the camera.
    sim = S({ dismountDelay = 2 })
    Change(sim, "mounted", true, "PLAYER_MOUNT_DISPLAY_CHANGED"); sim:Advance(1)
    sim:MarkMoves()
    Change(sim, "mounted", false, "PLAYER_MOUNT_DISPLAY_CHANGED"); sim:Advance(0.5)
    Change(sim, "mounted", true, "PLAYER_MOUNT_DISPLAY_CHANGED"); sim:Advance(1)
    check("remount inside the dismount delay does not move the camera", #sim:MovesSinceMark() == 0,
        #sim:MovesSinceMark() .. " moves")

    -- Combat while mounted (combat wins), dismount in combat, leave combat.
    sim = S({})
    Change(sim, "mounted", true, "PLAYER_MOUNT_DISPLAY_CHANGED"); sim:Advance(1)
    Change(sim, "combat", true, "PLAYER_REGEN_DISABLED"); sim:Advance(1)
    expect(sim, "combat beats mount", 25)
    Change(sim, "mounted", false, "PLAYER_MOUNT_DISPLAY_CHANGED"); sim:Advance(1)
    Change(sim, "combat", false, "PLAYER_REGEN_ENABLED"); sim:Advance(2)
    expect(sim, "after combat on foot -> normal (<= 15)", math.min(13, 15))

    -- Legacy cap mode: the wheel limit follows the state distance.
    sim = NewSim(flavor, { smartZoomLimitsMaxDistance = true })
    expect(sim, "limit mode: normal 15", 15)
    sim:Wheel(10); sim:Advance(0.5)
    check("limit mode: wheel cannot pass the normal distance", sim:Zoom() <= 15.3, "zoom=" .. fmt(sim:Zoom()))
    Change(sim, "combat", true, "PLAYER_REGEN_DISABLED"); sim:Advance(1)
    expect(sim, "limit mode: combat 25", 25)
    Change(sim, "combat", false, "PLAYER_REGEN_ENABLED"); sim:Advance(2)
    expect(sim, "limit mode: back to 15", 15)

    -- Flight path uses the mount distance only with Mount Zoom on.
    sim = S({ autoMountZoom = false })
    Change(sim, "taxi", true, "PLAYER_CONTROL_LOST"); sim:Advance(1)
    expect(sim, "taxi without Mount Zoom keeps 13", 13)
    sim = S({})
    Change(sim, "taxi", true, "PLAYER_CONTROL_LOST"); sim:Advance(1)
    expect(sim, "taxi with Mount Zoom -> 30", 30)
    Change(sim, "taxi", false, "PLAYER_CONTROL_GAINED"); sim:Advance(2)
    expect(sim, "landing -> 13", 13)

    -- Raid outdoors: world distance; world boss (encounter) -> raid distance.
    sim = S({})
    Change(sim, "raid", true, "GROUP_ROSTER_UPDATE"); sim:Advance(1)
    Change(sim, "combat", true, "PLAYER_REGEN_DISABLED"); sim:Advance(1)
    expect(sim, "outdoor raid group, no boss -> world 25", 25)
    Change(sim, "encounter", true, "ENCOUNTER_START"); sim:Advance(1)
    expect(sim, "world boss -> raid 33", math.min(33, sim.maxYards))

    -- Inside a dungeon the dungeon distance applies.
    sim = S({})
    sim.world.instance = "party"; sim.world.party = true
    sim.Fire("ZONE_CHANGED_NEW_AREA"); sim:Advance(1)
    Change(sim, "combat", true, "PLAYER_REGEN_DISABLED"); sim:Advance(1)
    expect(sim, "dungeon combat -> 28", 28)

    -- Peek: hold to max, release back.
    sim = S({})
    sim:Slash("peek down"); sim:Advance(1)
    expect(sim, "peek -> max", sim.maxYards)
    sim.Fire("UNIT_AURA", "player"); sim.Fire("ZONE_CHANGED_NEW_AREA"); sim:Advance(1)
    expect(sim, "events during peek keep max", sim.maxYards)
    sim:Slash("peek up"); sim:Advance(1)
    expect(sim, "peek released -> 13", 13)
end)

-- 10. Random world: Lua errors, and the state always matches the world once
--     it settles.
scenario("random world", function(flavor)
    math.randomseed(1234)
    local fields = { "combat", "mounted", "party", "partyCombat", "indoors", "resting", "taxi", "afk" }
    local events = { combat = "PLAYER_REGEN_DISABLED", mounted = "PLAYER_MOUNT_DISPLAY_CHANGED",
        party = "GROUP_ROSTER_UPDATE", partyCombat = "UNIT_FLAGS", indoors = "ZONE_CHANGED_INDOORS",
        resting = "PLAYER_UPDATE_RESTING", taxi = "PLAYER_CONTROL_LOST", afk = "PLAYER_FLAGS_CHANGED" }
    for run = 1, 3 do
        local sim = NewSim(flavor, { indoorZoom = run ~= 2, cityZoom = run ~= 3, interactionZoom = true,
            afkMode = run == 1, afkDelay = 0, afkHideUI = false, adaptiveCombatReturn = run == 3,
            zoomRestoreSetting = ({ "adaptive", "always", "never" })[run] })
        for _ = 1, 100 do
            local field = fields[math.random(#fields)]
            sim.world[field] = not sim.world[field]
            if field == "combat" and not sim.world.combat then sim.Fire("PLAYER_REGEN_ENABLED")
            else sim.Fire(events[field], field == "partyCombat" and "party1" or nil) end
            if math.random() < 0.3 then sim:Wheel(math.random(-5, 5)) end
            if math.random() < 0.1 then sim.Fire("PLAYER_INTERACTION_MANAGER_FRAME_SHOW", 5) end
            if math.random() < 0.1 then sim.Fire("PLAYER_INTERACTION_MANAGER_FRAME_HIDE", 5) end
            sim:Advance(math.random() * 2)
        end
        -- Settle: end every situation and wait out every delay.
        for _, field in ipairs(fields) do sim.world[field] = false end
        sim.Fire("PLAYER_REGEN_ENABLED"); sim.Fire("PLAYER_MOUNT_DISPLAY_CHANGED"); sim.Fire("PLAYER_FLAGS_CHANGED")
        sim.Fire("PLAYER_INTERACTION_MANAGER_FRAME_HIDE", 5); sim.Fire("PLAYER_CONTROL_GAINED")
        sim:Advance(12)
        check("random run " .. run .. " settles in the normal state", sim:State() == "normal",
            "state=" .. tostring(sim:State()))
        check("random run " .. run .. " settles within the normal distance", sim:Zoom() <= 15.3,
            "zoom=" .. fmt(sim:Zoom()))
    end
end)

-- ---------------------------------------------------------------------------
scenario("camera ownership during transitions", function(flavor)
    local sim = NewSim(flavor, { zoomTransitionTime = 1 })
    Change(sim, "mounted", true, "PLAYER_MOUNT_DISPLAY_CHANGED"); sim:Advance(0.2)
    sim:DB().autoMountZoom, sim:DB().autoCombatZoom = false, false
    sim.ns.Functions:AdjustCamera(true)
    sim:Advance(2)
    check("manual mode cancels the previous animation", near(sim:Zoom(), 15), fmt(sim:Zoom()))

    sim = NewSim(flavor, { worldCombatReturnDelay = 2, afkMode = true, afkDelay = 0, afkHideUI = false })
    WheelTo(sim, 12)
    Change(sim, "combat", true, "PLAYER_REGEN_DISABLED"); sim:Advance(1)
    Change(sim, "combat", false, "PLAYER_REGEN_ENABLED"); sim:Advance(0.3)
    sim:Slash("peek down"); sim:Advance(3); sim:Slash("peek up"); sim:Advance(1)
    check("peek retains the adaptive return destination", near(sim:Zoom(), 12), fmt(sim:Zoom()))
    WheelTo(sim, 11)
    Change(sim, "combat", true, "PLAYER_REGEN_DISABLED"); sim:Advance(1)
    Change(sim, "combat", false, "PLAYER_REGEN_ENABLED"); sim:Advance(0.3)
    Change(sim, "afk", true, "PLAYER_FLAGS_CHANGED"); sim:Advance(3)
    Change(sim, "afk", false, "PLAYER_FLAGS_CHANGED"); sim:Advance(1)
    check("AFK during pending return keeps pre-combat zoom", near(sim:Zoom(), 11), fmt(sim:Zoom()))

    sim = NewSim(flavor, { reactiveZoom = true })
    sim.ns.ReactiveZoom:Refresh()
    CameraZoomOut(); CameraZoomIn()
    sim:Advance(1)
    check("wheel reversal drops acceleration", near(sim:Zoom(), 13), fmt(sim:Zoom()))
    WheelTo(sim, 15)
    CameraZoomOut(); CameraZoomOut(4)
    check("external zoom clears reactive target", sim.ns.ReactiveZoom:GetStatus().target == nil)
    WheelTo(sim, 15)
    Change(sim, "mounted", true, "PLAYER_MOUNT_DISPLAY_CHANGED"); sim:Advance(0.15)
    sim:DB().reactiveZoom = false
    sim.ns.ReactiveZoom:Refresh()
    sim:Advance(1)
    check("uninstalling wheel easing preserves mount transition", near(sim:Zoom(), 30), fmt(sim:Zoom()))

    if flavor == "retail" then
        sim = NewSim(flavor, { zoomTransitionTime = 1, smartZoomLimitsMaxDistance = true })
        Change(sim, "mounted", true, "PLAYER_MOUNT_DISPLAY_CHANGED"); sim:Advance(2)
        Change(sim, "mounted", false, "PLAYER_MOUNT_DISPLAY_CHANGED"); sim:Advance(0.2)
        Change(sim, "houseEditor", true, "HOUSE_EDITOR_MODE_CHANGED"); sim:Advance(2)
        check("editor cancels running zoom and delayed cap", near(sim:Zoom(), 30) and near(sim:Cap(), 30), fmt(sim:Zoom()))
        Change(sim, "houseEditor", false, "HOUSE_EDITOR_MODE_CHANGED"); sim:Advance(2)
        check("editor close restores target", near(sim:Zoom(), 15))
    end
end)

scenario("optional mount provider disagrees with the client", function(flavor)
    local sim = NewSim(flavor)
    LibStub.libs["LibMountInfo-1.1"] = { IsMounted = function() return false end }
    sim.world.mounted = true
    sim.ns.Functions:AdjustCamera(true); sim:Advance(1)
    check("native mount wins over stale library", near(sim:Zoom(), 30))
    sim.world.form = 3
    check("mounted player is not a travel form", not sim.ns.Functions:IsTravelFormOnlyActive())
end)

scenario("saved views and temporary states", function(flavor)
    local sim = NewSim(flavor, { worldCombatReturnDelay = 2 })
    Change(sim, "combat", true, "PLAYER_REGEN_DISABLED"); sim:Advance(1)
    Change(sim, "combat", false, "PLAYER_REGEN_ENABLED"); sim:Advance(0.2)
    sim.camera.zoom = 19
    SetView(2); sim:Advance(3)
    check("SetView supersedes delayed combat return", near(sim:Zoom(), 19), fmt(sim:Zoom()))
    Change(sim, "mounted", true, "PLAYER_MOUNT_DISPLAY_CHANGED"); sim:Advance(0.15)
    sim.camera.zoom = 21
    ResetView(2); sim:Advance(2)
    check("ResetView supersedes active transition", near(sim:Zoom(), 21), fmt(sim:Zoom()))

    sim = NewSim(flavor, { worldCombatReturnDelay = 3 })
    WheelTo(sim, 12)
    Change(sim, "combat", true, "PLAYER_REGEN_DISABLED"); sim:Advance(1)
    Change(sim, "combat", false, "PLAYER_REGEN_ENABLED"); sim:Advance(0.2)
    for i = 1, 2 do
        sim:Slash("peek down"); sim:Advance(0.4); sim:Slash("peek up"); sim:Advance(0.4)
    end
    sim:Advance(3)
    check("repeated peeks keep original deadline and zoom", near(sim:Zoom(), 12), fmt(sim:Zoom()))

    if flavor == "retail" then
        sim = NewSim(flavor, { dragonRacingRaceFirstPerson = true, actionCamShoulderOutOfCombat = true })
        local f = sim.ns.Functions
        f.IsDragonRacingRaceActive = function() return true end
        f.IsFlyingTravelContext = function() return true end
        f:AdjustCamera(true); sim:Advance(1)
        check("first person means zero zoom", near(sim:Zoom(), 0), fmt(sim:Zoom()))
        sim:Slash("peek down"); sim:Advance(1)
        f:RequestUpdate(); sim:Advance(1)
        check("race shoulder update respects peek", near(sim:Zoom(), sim.maxYards), fmt(sim:Zoom()))
        sim:Slash("peek up"); sim:Advance(1)
        sim:DB().autoMountZoom = false
        f:AdjustCamera(true); sim:Advance(1)
        check("disabled Mount Zoom disables race mode", near(sim:Zoom(), 15), fmt(sim:Zoom()))
    end
end)

for _, flavor in ipairs(flavors) do
    currentFlavor = flavor
    for _, s in ipairs(scenarios) do
        local ok, err = pcall(s.fn, flavor)
        if not ok then check("scenario '" .. s.name .. "' crashed", false, tostring(err)) end
        local seen = {}
        for _, sim in ipairs(liveSims) do
            for _, e in ipairs(sim.errors) do
                if not seen[e] then
                    seen[e] = true
                    check("no Lua error in '" .. s.name .. "'", false, e)
                end
            end
        end
        liveSims = {}
    end
end
print(string.format("\n%d checks passed, %d failed", passes, failures))
os.exit(failures == 0 and 0 or 1)
