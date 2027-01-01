-- =====================================================================
-- Max Camera Distance - diagnostics runner (v2)
-- =====================================================================
-- Usage (from the repository root):
--   lua5.1 diagnostics/run.lua                 all suites
--   lua5.1 diagnostics/run.lua --quick         fewer fuzz runs
--   lua5.1 diagnostics/run.lua --report        also write diagnostics/REPORT.md
--   lua5.1 diagnostics/run.lua --seed 1234     reproduce a fuzz run
--   lua5.1 diagnostics/run.lua --verbose       list every passing check
-- Exit code 0 only when every check passes.

local SCRIPT_DIR = (arg and arg[0] and arg[0]:match("^(.*)/[^/]*$")) or "diagnostics"
package.path = SCRIPT_DIR .. "/?.lua;" .. package.path
local Emu = require("emu")
local Static = require("static")
local ROOT = Emu.ROOT

local opts = { quick = false, report = false, verbose = false, seed = nil, only = nil }
do
    local i = 1
    while arg and arg[i] do
        local a = arg[i]
        if a == "--quick" then opts.quick = true
        elseif a == "--report" then opts.report = true
        elseif a == "--verbose" then opts.verbose = true
        elseif a == "--seed" then i = i + 1; opts.seed = tonumber(arg[i])
        elseif a == "--only" then i = i + 1; opts.only = arg[i]
        end
        i = i + 1
    end
end

-- ---------------------------------------------------------------------
-- result bookkeeping
-- ---------------------------------------------------------------------
local suites, current = {}, nil
local function Suite(name, title)
    current = { name = name, title = title, passed = 0, failed = 0, failures = {} }
    suites[#suites + 1] = current
    return current
end
local function Check(ok, name, detail)
    if ok then
        current.passed = current.passed + 1
        if opts.verbose then print("  ok   " .. name) end
    else
        current.failed = current.failed + 1
        current.failures[#current.failures + 1] = { name = name, detail = detail }
        print("  FAIL " .. name .. (detail and detail ~= "" and ("\n       " .. tostring(detail):gsub("\n", "\n       ")) or ""))
    end
    return ok
end
local function near(a, b, eps) return type(a) == "number" and type(b) == "number" and math.abs(a - b) <= (eps or 0.05) end

-- Summaries of what went wrong inside a simulation.
local function describeErrors(sim, limit)
    local out = {}
    for i, e in ipairs(sim.errors) do
        if i > (limit or 3) then break end
        out[#out + 1] = "[" .. tostring(e.where) .. "] " .. e.msg
    end
    return table.concat(out, "\n")
end
local function describeBlocked(sim, limit)
    local seen, out = {}, {}
    for _, b in ipairs(sim.blocked) do
        if not seen[b.call] then
            seen[b.call] = true
            out[#out + 1] = b.call .. " on " .. tostring(b.frame)
            if #out == 1 then out[#out + 1] = (b.trace or ""):match("\n%s*([^\n]*%.lua:%d+:[^\n]*)") or "" end
            if #out >= (limit or 5) then break end
        end
    end
    return table.concat(out, "\n")
end
local function describeViolations(sim)
    local out = {}
    for i, v in ipairs(sim.violations) do
        if i > 3 then break end
        out[#out + 1] = v.kind .. ": " .. tostring(v.detail)
    end
    return table.concat(out, "\n")
end

-- Invariants that must hold after any sequence of player actions once the
-- client has had time to settle.
local function CheckClean(sim, label)
    Check(#sim.errors == 0, label .. ": no Lua errors", describeErrors(sim))
    Check(#sim.blocked == 0, label .. ": no ADDON_ACTION_BLOCKED", describeBlocked(sim))
    Check(#sim.violations == 0, label .. ": no API misuse", describeViolations(sim))
end

local function SettledInvariants(sim, label, expect)
    expect = expect or {}
    local F = sim.ns.Functions
    local zoom, cap = sim:Zoom(), sim:CapYards()
    Check(zoom >= -0.001 and zoom <= cap + 0.01, label .. ": zoom within [0, cap]", ("zoom=%.2f cap=%.2f"):format(zoom, cap))
    Check(cap >= 0.9 and cap <= sim.maxYards + 0.01, label .. ": cap within client range",
        ("cap=%.2f max=%d"):format(cap, sim.maxYards))
    local speed = sim:GetCVarNumber("cameraZoomSpeed")
    Check(near(speed, expect.zoomSpeed or 20, 0.001), label .. ": cameraZoomSpeed restored after motion",
        "cameraZoomSpeed=" .. tostring(speed))
    local afk = F and F.IsAfkModeActive and F:IsAfkModeActive()
    if not afk then
        Check(sim.env.UIParent:IsShown(), label .. ": UIParent visible when not AFK")
    end
    -- Polling the addon does on purpose while a feature that needs it is on:
    -- the indoor/taxi/vehicle watch (no client event exists for those) and the
    -- shoulder offset fade that follows the live zoom. Anything else running
    -- per frame after the camera settled is a leak.
    local db = sim:Profile() or {}
    local allowed = {}
    for k, v in pairs(expect.allowOnUpdate or {}) do allowed[k] = v end
    local function allowFrame(frame, reason)
        if frame then allowed[frame._name or (frame._type .. "@" .. tostring(frame._origin))] = reason end
    end
    if F and F._indoorWatch then allowFrame(F._indoorWatch, "indoor/travel watch") end
    if db.actionCamShoulderOutOfCombat or db.actionCamShoulderInCombat or db.actionCamPitch then
        for _, f in ipairs(sim.frames) do
            if f._origin and f._origin:match("^Functions%.lua:3%d%d$") and f._scripts.OnUpdate then allowFrame(f, "shoulder") end
        end
    end
    local upd = {}
    for _, name in ipairs(sim:ActiveOnUpdates()) do
        if not allowed[name] then upd[#upd + 1] = name end
    end
    if not expect.motionAllowed then
        Check(#upd == 0, label .. ": no idle OnUpdate work left running", table.concat(upd, ", "))
    end
    Check(#sim.timers < 60, label .. ": timer queue bounded", tostring(#sim.timers) .. " pending timers")
    if expect.maxZoomFactor then
        Check(near(db.maxZoomFactor, expect.maxZoomFactor, 0.1), label .. ": saved Max Distance untouched by the addon",
            ("db.maxZoomFactor=%s expected=%s"):format(tostring(db.maxZoomFactor), tostring(expect.maxZoomFactor)))
    end
    CheckClean(sim, label)
end

local function NewSim(flavor, extra)
    local o = { flavor = flavor }
    for k, v in pairs(extra or {}) do o[k] = v end
    local sim = Emu.New(o)
    sim:Login(o.login)
    return sim
end

local DELIVERY = { "sync", "deferred" }

-- =====================================================================
-- 1. static analysis
-- =====================================================================
local function RunStatic()
    Suite("static", "Статичний аналіз (компіляція Lua 5.1, ліміти байткоду, глобали, локалізація, TOC/XML)")
    for _, r in ipairs(Static.Run(ROOT)) do Check(r.ok, r.name, r.detail) end
    current.note = ("Пік активних локальних змінних: %d із 200 (%s)"):format(Static.peakLocals or -1,
        tostring(Static.peakLocalsWhere):gsub(ROOT .. "/", ""))
end

-- =====================================================================
-- 2. load / login on every client
-- =====================================================================
local function RunLoad()
    Suite("load", "Завантаження та вхід у гру на всіх клієнтах (sync/deferred CVAR_UPDATE, secret values)")
    for _, fl in ipairs(Emu.FLAVOR_ORDER) do
        for _, mode in ipairs(DELIVERY) do
            for _, restricted in ipairs({ false, true }) do
                if not restricted or Emu.FLAVORS[fl].modern then
                    local label = ("%s/%s%s"):format(fl, mode, restricted and "/secret" or "")
                    local sim = NewSim(fl, { cvarDelivery = mode, restricted = restricted })
                    Check(#sim.loadProblems == 0, label .. ": TOC resolves", table.concat(sim.loadProblems, "; "))
                    Check(sim.ns.Functions ~= nil and sim.ns.Database ~= nil and sim.ns.Core ~= nil,
                        label .. ": modules initialised")
                    local db = sim:Profile()
                    Check(db ~= nil, label .. ": profile available")
                    if db then
                        Check(near(sim:CapYards(), db.maxZoomFactor, 0.2), label .. ": distance cap applied at login",
                            ("cap=%.2f db=%.2f"):format(sim:CapYards(), db.maxZoomFactor))
                    end
                    SettledInvariants(sim, label, { maxZoomFactor = db and db.maxZoomFactor })
                    -- login while already in combat (/reload in combat)
                    local sim2 = Emu.New({ flavor = fl, cvarDelivery = mode, restricted = restricted })
                    sim2:Login({ combat = true, settle = 3 })
                    sim2:LeaveCombat(); sim2:Advance(8)
                    SettledInvariants(sim2, label .. " combat-reload")
                end
            end
        end
        -- saved variables survive a logout/login round trip
        local sim = NewSim(fl)
        sim:SetOption("maxZoomFactor", 24)
        local saved = sim:Logout()
        local sim2 = NewSim(fl, { savedVariables = saved })
        Check(near(sim2:Profile().maxZoomFactor, 24, 0.01), fl .. ": Max Distance persists across sessions",
            tostring(sim2:Profile().maxZoomFactor))
        Check(near(sim2:CapYards(), 24, 0.2), fl .. ": persisted cap applied at next login", tostring(sim2:CapYards()))
        CheckClean(sim2, fl .. " relog")
    end
end

-- =====================================================================
-- 3. scenarios: interaction with the game
-- =====================================================================
local scenarios = {}
local function Scenario(name, fn) scenarios[#scenarios + 1] = { name = name, fn = fn } end
Scenario("client theme, compact overview and utility navigation", function(sim, label)
    local ui = sim.ns.SettingsWindow
    local expected = ({ forever = "forever", titan = "wrath" })[sim.flavorKey] or "retail"
    Check(ui.themeKey == expected, label .. ": palette follows product")
    sim:Slash("config"); sim:Advance(0.5)
    ui:SelectPage("overview")
    local controls, visited, previous = 0, {}, nil
    for _, row in ipairs(ui.rows) do
        if row.option.type ~= "header" then controls = controls + 1 end
    end
    Check(controls == 6 and ui.content:GetHeight() <= ui.scroll:GetHeight(), label .. ": overview fits standalone")
    for _, page in ipairs(ui.pages) do
        if page.category and page.category ~= previous then
            Check(not visited[page.category], label .. ": contiguous " .. page.category)
            visited[page.category], previous = true, page.category
        end
    end
    ui:SelectPage("reloadGroup")
    local actions = {}
    for _, row in ipairs(ui.rows) do actions[row.info[2] or "header"] = true end
    Check(actions.quickStartHealer and actions.minimapButton and not actions.languageOverride, label .. ": quick actions available")
    ui.window:Hide()
    sim.env.Settings.OpenToCategory(1); sim:Advance(0.25)
    Check(not ui.live:IsShown() and ui.window:GetWidth() == 790, label .. ": embedded layout")
    ui:SelectPage("overview")
    Check(ui.content:GetHeight() <= ui.scroll:GetHeight(), label .. ": embedded overview fits")
    Check(ui.searchHint:GetParent() == ui.search, label .. ": hint is above the field backdrop")
    sim.env.SettingsPanel:Hide(); sim:Slash("config"); sim:Advance(0.25)
    Check(ui.live:IsShown() and ui.window:GetWidth() == 1060, label .. ": restore standalone layout")
    ui.window:Hide(); sim:Advance(2)
    SettledInvariants(sim, label)
end)


Scenario("max distance slider and external changes", function(sim, label)
    sim:SetOption("maxZoomFactor", 20); sim:Advance(1)
    Check(near(sim:CapYards(), 20, 0.2), label .. ": slider writes the cap", tostring(sim:CapYards()))
    sim:SetOption("maxZoomFactor", sim.maxYards); sim:Advance(1)
    Check(near(sim:CapYards(), sim.maxYards, 0.2), label .. ": slider to maximum", tostring(sim:CapYards()))
    -- The game's own slider / another addon / the console changes the cap.
    sim:ExternalSetCVar("cameraDistanceMaxZoomFactor", 1.2); sim:Advance(1)
    local yards = 1.2 * sim.ratio
    Check(near(sim:Profile().maxZoomFactor, yards, 0.2), label .. ": external cap change adopted as Max Distance",
        tostring(sim:Profile().maxZoomFactor))
    Check(near(sim:CapYards(), yards, 0.2), label .. ": external cap not fought", tostring(sim:CapYards()))
    SettledInvariants(sim, label, { maxZoomFactor = yards })
end)

Scenario("mount zoom does not change saved Max Distance", function(sim, label)
    sim:SetOption("maxZoomFactor", 20)
    sim:SetOption("autoMountZoom", true)
    sim:SetOption("mountZoomFactor", 35)
    sim:Advance(2)
    sim:Mount(1); sim:Advance(5)
    Check(near(sim:Zoom(), 35, 0.3), label .. ": camera moves to mount distance", ("zoom=%.2f"):format(sim:Zoom()))
    sim:Dismount(); sim:Advance(8)
    -- Back to the Normal Distance (minZoomFactor, 50 yd by default on Classic).
    local normal = math.min(sim:Profile().minZoomFactor or 0, sim:CapYards())
    Check(not near(sim:Zoom(), 35, 0.3) and near(sim:Zoom(), normal, 0.6), label .. ": camera returns after dismount",
        ("zoom=%.2f normal=%.2f"):format(sim:Zoom(), normal))
    SettledInvariants(sim, label, { maxZoomFactor = 20 })
end)

Scenario("Dracthyr Soar counts as a flying travel form", function(sim, label)
    sim:SetOption("autoMountZoom", true)
    sim:SetOption("mountZoomFactor", 33)
    sim:Advance(4)
    local base = sim:Zoom()
    for _, mode in ipairs({ "all", "flying", "forms" }) do
        for _, aura in ipairs({ 369536, 430747 }) do
            sim:SetOption("mountZoomMode", mode); sim:Advance(1)
            local l = ("%s: Soar %d, mode %s"):format(label, aura, sim.ns.Database.db.profile.mountZoomMode)
            sim.world.auras[aura] = true; sim:Fire("UNIT_AURA", "player"); sim:Advance(4)
            Check(near(sim:Zoom(), 33, 0.6), l .. ": mount distance while soaring", ("zoom=%.2f"):format(sim:Zoom()))
            sim.world.auras[aura] = nil; sim:Fire("UNIT_AURA", "player"); sim:Advance(8)
            Check(near(sim:Zoom(), base, 0.6), l .. ": back after landing", ("zoom=%.2f"):format(sim:Zoom()))
        end
    end
    SettledInvariants(sim, label)
end)

Scenario("combat zoom in and out", function(sim, label)
    sim:SetOption("maxZoomFactor", sim.maxYards)
    sim:SetOption("autoCombatZoom", true)
    sim:SetOption("ctxSlider_world", 30)
    sim:Advance(2)
    local before = sim:Zoom()
    sim:EnterCombat(); sim:Advance(3)
    Check(near(sim:Zoom(), 30, 0.3), label .. ": combat distance reached", ("zoom=%.2f"):format(sim:Zoom()))
    sim:LeaveCombat(); sim:Advance(10)
    Check(not near(sim:Zoom(), 30, 0.3) or near(before, 30, 0.3), label .. ": camera leaves combat distance",
        ("zoom=%.2f before=%.2f"):format(sim:Zoom(), before))
    SettledInvariants(sim, label, { maxZoomFactor = sim.maxYards })
end)

Scenario("group combat with secret unit data", function(sim, label)
    sim:SetOption("autoCombatZoom", true)
    sim:Party(4)
    sim:Advance(1)
    sim:MemberCombat(2, true); sim:Advance(2)
    sim:Fire("UNIT_FLAGS", "partypet2"); sim:Fire("UNIT_FLAGS", "raidpet1"); sim:Fire("UNIT_FLAGS", "target")
    sim:MemberCombat(2, false); sim:Advance(6)
    sim:Raid(20); sim:Advance(1)
    sim:MemberCombat(7, true); sim:Advance(2)
    sim:MemberCombat(7, false); sim:Advance(6)
    sim:Party(0); sim:Advance(3)
    SettledInvariants(sim, label)
end)

Scenario("instances and zones", function(sim, label)
    sim:SetOption("autoCombatZoom", true)
    sim:SetOption("indoorZoom", true)
    sim:EnterInstance("party", 23); sim:Advance(2)
    sim:EnterCombat(); sim:Advance(2); sim:LeaveCombat(); sim:Advance(4)
    sim:EnterInstance("raid", 16); sim:Advance(2)
    sim.world.encounter = true; sim:Fire("ENCOUNTER_START", 1, "Boss", 16, 20); sim:Advance(2)
    sim.world.encounter = false; sim:Fire("ENCOUNTER_END", 1, "Boss", 16, 20, 1); sim:Advance(2)
    sim:LeaveInstance(); sim:Advance(2)
    sim:SetIndoors(true); sim:Advance(3); sim:SetIndoors(false); sim:Advance(4)
    sim:SetResting(true); sim:Advance(1); sim:SetResting(false); sim:Advance(6)
    SettledInvariants(sim, label)
end)

-- =====================================================================
-- Camera state transitions: Normal Distance <-> every module, chains, timing
-- =====================================================================
local TD = { normal = 15, combat = 30, mount = 35, interaction = 8, indoor = 12, city = 20, house = 10, taxi = 35 }
local TSTATES = {
    combat = { on = function(s) s:EnterCombat() end, off = function(s) s:LeaveCombat() end },
    mount = { on = function(s) s:Mount(1) end, off = function(s) s:Dismount() end },
    interaction = { on = function(s) s:OpenInteraction(5) end, off = function(s) s:CloseInteraction(5) end },
    indoor = { on = function(s) s:SetIndoors(true) end, off = function(s) s:SetIndoors(false) end },
    city = { on = function(s) s:SetResting(true) end, off = function(s) s:SetResting(false) end },
    taxi = { on = function(s) s.world.taxi = true; s:Fire("PLAYER_CONTROL_LOST") end,
        off = function(s) s.world.taxi = false; s:Fire("PLAYER_CONTROL_GAINED") end },
    house = { housing = true, on = function(s) s.world.insideHouse = true end, off = function(s) s.world.insideHouse = false end },
}
local TORDER = { "combat", "mount", "interaction", "indoor", "city", "taxi", "house" }
local TPRIORITY = { combat = 6, interaction = 5, mount = 4, taxi = 4, house = 3, indoor = 2, city = 1 }

local function TransitionSim(fl, mode, extra)
    local sim = NewSim(fl, { cvarDelivery = mode, restricted = Emu.FLAVORS[fl].modern })
    local o = { maxZoomFactor = sim.maxYards, autoCombatZoom = true, autoMountZoom = true, combatMinZoom = TD.normal,
        ctxSlider_world = TD.combat, mountZoomFactor = TD.mount, interactionZoom = true, interactionZoomFactor = TD.interaction,
        indoorZoom = true, indoorZoomFactor = TD.indoor, cityZoom = true, cityZoomFactor = TD.city, houseZoom = true,
        houseZoomFactor = TD.house, mountZoomOnTaxi = true }
    for k, v in pairs(extra or {}) do o[k] = v end
    for k, v in pairs(o) do sim:SetOption(k, v) end
    sim:Advance(10)
    -- A frame in which the camera moves faster than the client can (50 yd/s)
    -- is a snap: a cap cut the zoom instead of the camera travelling.
    sim.snaps = {}
    local last = sim:Zoom()
    sim.onStep = function(s, dt)
        local z = s:Zoom()
        if math.abs(z - last) > 50 * dt + 0.05 and not s.wheeling then
            s.snaps[#s.snaps + 1] = ("%.1f->%.1f"):format(last, z)
        end
        last = z
    end
    local wheel = sim.Wheel
    sim.Wheel = function(s, n) s.wheeling = true; wheel(s, n); s:Advance(1); s.wheeling = false end
    return sim
end

local function TransitionClean(sim, label)
    Check(#sim.snaps == 0, label .. ": camera travels, never snaps", table.concat(sim.snaps, " ", 1, math.min(3, #sim.snaps)))
    Check(sim:Zoom() <= sim:CapYards() + 0.01, label .. ": zoom within cap", ("zoom=%.2f cap=%.2f"):format(sim:Zoom(), sim:CapYards()))
    Check(near(sim:GetCVarNumber("cameraZoomSpeed"), 20, 0.01), label .. ": cameraZoomSpeed restored")
    CheckClean(sim, label)
end

-- Each case returns the expected final zoom (or nil to skip that check).
local TCASES = {
    { "fast combat toggles", function(s)
        for _ = 1, 6 do s:EnterCombat(); s:Advance(0.15); s:LeaveCombat(); s:Advance(0.15) end
        s:Advance(8); return TD.normal end },
    { "combat starts while the camera still moves to Normal", function(s)
        -- A mount distance closer than Normal: the halfway point of the
        -- dismount move is below Normal and used to be restored after combat.
        s:SetOption("mountZoomFactor", 8); s:SetOption("zoomTransition", 1)
        s:Mount(1); s:Advance(4); s:Dismount(); s:Advance(0.2); s:EnterCombat(); s:Advance(4)
        s:LeaveCombat(); s:Advance(8); return TD.normal end },
    { "combat return interrupted by mounting", function(s)
        s:EnterCombat(); s:Advance(3); s:LeaveCombat(); s:Advance(0.1); s:Mount(1); s:Advance(4)
        s:Dismount(); s:Advance(8); return TD.normal end },
    { "wheel in combat is kept until combat ends", function(s)
        s:EnterCombat(); s:Advance(3); s:Wheel(-8); local z = s:Zoom()
        s:Fire("UNIT_AURA", "player"); s:Advance(2)
        Check(near(s:Zoom(), z, 0.6), "wheel zoom in combat survives routine updates", ("%.2f vs %.2f"):format(s:Zoom(), z))
        s:LeaveCombat(); s:Advance(8); return TD.normal end },
    { "adaptive restore of the player's Normal zoom", function(s)
        s:Wheel(-6); local z = s:Zoom(); s:EnterCombat(); s:Advance(3); s:LeaveCombat(); s:Advance(8); return z end },
    { "restore never", function(s)
        s:SetOption("zoomRestoreSetting", "never"); s:Wheel(-6); s:EnterCombat(); s:Advance(3); s:LeaveCombat(); s:Advance(8)
        return TD.normal end },
    { "restore always (also first person)", function(s)
        s:SetOption("zoomRestoreSetting", "always"); s:Wheel(-20); local z = s:Zoom()
        s:Mount(1); s:Advance(3); s:Dismount(); s:Advance(3); s:EnterCombat(); s:Advance(3); s:LeaveCombat(); s:Advance(8)
        return z end },
    { "chain Normal -> mount -> combat -> dismount -> Normal", function(s)
        s:Wheel(-6); local z = s:Zoom(); s:Mount(1); s:Advance(3); s:EnterCombat(); s:Advance(3); s:Dismount(); s:Advance(1)
        s:LeaveCombat(); s:Advance(8); return z end },
    { "Normal Distance changed during combat", function(s)
        s:EnterCombat(); s:Advance(3); s:SetOption("combatMinZoom", 22); s:Advance(2); s:LeaveCombat(); s:Advance(8); return 22 end },
    { "Normal Distance changed while mounted", function(s)
        s:Mount(1); s:Advance(3); s:SetOption("combatMinZoom", 22); s:Advance(2); s:Dismount(); s:Advance(8); return 22 end },
    { "Normal Distance changed in Normal", function(s) s:SetOption("combatMinZoom", 22); s:Advance(3); return 22 end },
    { "combat distance changed during combat", function(s)
        s:EnterCombat(); s:Advance(3); s:SetOption("ctxSlider_world", 25); s:Advance(3)
        Check(near(s:Zoom(), 25, 0.6), "new combat distance applies at once", ("%.2f"):format(s:Zoom()))
        s:LeaveCombat(); s:Advance(8); return TD.normal end },
    { "mount distance changed in combat on a mount", function(s)
        s:Mount(1); s:Advance(3); s:EnterCombat(); s:Advance(3); s:SetOption("mountZoomFactor", 25); s:Advance(1)
        s:LeaveCombat(); s:Advance(8); return 25 end },
    { "player zooms during the combat return delay", function(s)
        s:SetOption("ctxDelay_world", 2); s:EnterCombat(); s:Advance(3); s:LeaveCombat(); s:Advance(0.5)
        s:Wheel(-4); local z = s:Zoom(); s:Advance(6)
        -- With "Limit Max Distance" the cap is part of the state and still moves.
        if s:Profile().smartZoomLimitsMaxDistance then return TD.normal end
        return z end },
    { "peek in Normal", function(s)
        s:Wheel(-6); local z = s:Zoom(); s:Binding("MAXCAMDIST_PEEK", "down"); s:Advance(3)
        s:Binding("MAXCAMDIST_PEEK", "up"); s:Advance(6); return z end },
    { "peek held across the end of combat", function(s)
        s:EnterCombat(); s:Advance(3); s:Binding("MAXCAMDIST_PEEK", "down"); s:Advance(1); s:LeaveCombat(); s:Advance(2)
        s:Binding("MAXCAMDIST_PEEK", "up"); s:Advance(8); return TD.normal end },
    { "peek during the combat return delay", function(s)
        s:SetOption("ctxDelay_world", 2); s:EnterCombat(); s:Advance(3); s:LeaveCombat(); s:Advance(0.5)
        s:Binding("MAXCAMDIST_PEEK", "down"); s:Advance(3); s:Binding("MAXCAMDIST_PEEK", "up"); s:Advance(6); return TD.normal end },
    { "AFK in Normal returns to the player's zoom", function(s)
        s:SetOption("enableAFK", true); s:Wheel(-6); local z = s:Zoom(); s:SetAFK(true); s:Advance(8); s:SetAFK(false)
        s:Advance(6); return z end },
    { "AFK interrupted by combat", function(s)
        s:SetOption("enableAFK", true); s:SetAFK(true); s:Advance(8); s:EnterCombat(); s:Advance(3)
        Check(near(s:Zoom(), TD.combat, 0.6), "combat distance after AFK", ("%.2f"):format(s:Zoom()))
        s:LeaveCombat(); s:SetAFK(false); s:Advance(8); return TD.normal end },
    { "indoor doorway hysteresis", function(s)
        s:SetIndoors(true); s:Advance(3); s:SetIndoors(false); s:Advance(0.5); s:SetIndoors(true); s:Advance(3)
        s:SetIndoors(false); s:Advance(6); return TD.normal end },
    { "loading screen during the combat return", function(s)
        s:EnterCombat(); s:Advance(3); s:LeaveCombat(); s:Advance(0.1); s:EnterInstance("party", 1); s:Advance(4)
        s:LeaveInstance(); s:Advance(8); return TD.normal end },
    { "death in combat", function(s)
        s:EnterCombat(); s:Advance(3); s.world.dead = true; s:Fire("PLAYER_DEAD"); s:LeaveCombat(); s:Advance(4)
        s.world.dead = false; s:Fire("PLAYER_ALIVE"); s:Advance(8); return TD.normal end },
    { "Smart Zoom off keeps the camera, cap = Max Distance", function(s)
        s:SetOption("autoCombatZoom", false); s:SetOption("autoMountZoom", false); s:Advance(3)
        Check(near(s:CapYards(), s.maxYards, 0.2), "manual mode cap", tostring(s:CapYards())); return TD.normal end },
    { "Smart Zoom back on returns to Normal", function(s)
        s:SetOption("autoCombatZoom", false); s:SetOption("autoMountZoom", false); s:Advance(2); s:Wheel(8)
        s:SetOption("autoCombatZoom", true); s:Advance(4); return TD.normal end },
    { "/mcd automount off while mounted", function(s)
        s:Mount(1); s:Advance(3); s:Slash("automount off"); s:Advance(4); return TD.normal end },
    { "vehicle uses the mount distance", function(s)
        s:SetOption("mountZoomInVehicle", true); s.world.vehicle = true; s:Fire("UNIT_ENTERED_VEHICLE", "player"); s:Advance(4)
        Check(near(s:Zoom(), TD.mount, 0.6), "vehicle distance", ("%.2f"):format(s:Zoom()))
        s.world.vehicle = false; s:Fire("UNIT_EXITED_VEHICLE", "player"); s:Advance(6); return TD.normal end },
    { "boss encounter in a raid group", function(s)
        s:SetOption("ctxSlider_raid", 33); s:Raid(10); s:EnterInstance("raid", 16); s:Advance(3)
        s.world.encounter = true; s:Fire("ENCOUNTER_START", 1, "Boss", 16, 10); s:Advance(3)
        Check(near(s:Zoom(), 33, 0.6), "raid encounter distance", ("%.2f"):format(s:Zoom()))
        s.world.encounter = false; s:Fire("ENCOUNTER_END", 1, "Boss", 16, 10, 1); s:Advance(8); return TD.normal end },
    { "shoulder ActionCam through transitions", function(s)
        s:SetOption("enableShoulderOutOfCombat", true); s:SetOption("enableShoulderInCombat", true)
        s:Mount(1); s:Advance(3); s:Dismount(); s:Advance(3); s:EnterCombat(); s:Advance(3); s:LeaveCombat(); s:Advance(6)
        return TD.normal end },
}
local TVARIANTS = {
    { name = "default", o = {} },
    { name = "limit-max", o = { smartZoomLimitsMaxDistance = true } },
    { name = "reactive", o = { reactiveZoom = true } },
    { name = "slow-2s", o = { zoomTransition = 2 } },
    { name = "dismount-delay", o = { dismountDelay = 1 } },
}

local function RunTransitions()
    Suite("transitions", "Переходи камери: Звичайна дистанція ↔ кожен модуль, ланцюжки, затримки, ручний зум")
    local flavors = opts.quick and { "retail", "era" } or { "retail", "era", "titan", "forever" }
    for _, fl in ipairs(flavors) do
        local housing = Emu.FLAVORS[fl].modern and not Emu.FLAVORS[fl].forever
        for _, mode in ipairs(DELIVERY) do
            -- 1) Normal <-> each state, and every pair of states
            for _, a in ipairs(TORDER) do
                if not TSTATES[a].housing or housing then
                    local label = ("[%s] %s/%s"):format(a, fl, mode)
                    local sim = TransitionSim(fl, mode)
                    Check(near(sim:Zoom(), TD.normal, 0.6), label .. ": starts at Normal", ("%.2f"):format(sim:Zoom()))
                    TSTATES[a].on(sim); sim:Advance(4)
                    Check(near(sim:Zoom(), TD[a], 0.6), label .. ": Normal -> " .. a, ("%.2f"):format(sim:Zoom()))
                    TSTATES[a].off(sim); sim:Advance(6)
                    Check(near(sim:Zoom(), TD.normal, 0.6), label .. ": " .. a .. " -> Normal", ("%.2f"):format(sim:Zoom()))
                    sim:Wheel(-5); local z = sim:Zoom()
                    TSTATES[a].on(sim); sim:Advance(4); TSTATES[a].off(sim); sim:Advance(6)
                    Check(near(sim:Zoom(), z, 0.6), label .. ": returns to the player's Normal zoom", ("%.2f vs %.2f"):format(sim:Zoom(), z))
                    TransitionClean(sim, label)
                    for _, b in ipairs(TORDER) do
                        if b ~= a and (not TSTATES[b].housing or housing)
                            and not ((a == "taxi" and b == "mount") or (a == "mount" and b == "taxi")) then
                            local l2 = ("[%s+%s] %s/%s"):format(a, b, fl, mode)
                            local s2 = TransitionSim(fl, mode)
                            TSTATES[a].on(s2); s2:Advance(4); TSTATES[b].on(s2); s2:Advance(6)
                            local top = TPRIORITY[b] > TPRIORITY[a] and b or a
                            Check(near(s2:Zoom(), TD[top], 0.6), l2 .. ": higher priority wins (" .. top .. ")", ("%.2f"):format(s2:Zoom()))
                            TSTATES[b].off(s2); s2:Advance(6)
                            Check(near(s2:Zoom(), TD[a], 0.6), l2 .. ": back to " .. a, ("%.2f"):format(s2:Zoom()))
                            TSTATES[a].off(s2); s2:Advance(6)
                            Check(near(s2:Zoom(), TD.normal, 0.6), l2 .. ": back to Normal", ("%.2f"):format(s2:Zoom()))
                            TransitionClean(s2, l2)
                        end
                    end
                end
            end
            -- 2) timing, manual zoom, restore modes, other modules
            for _, v in ipairs(TVARIANTS) do
                for _, c in ipairs(TCASES) do
                    local label = ("[%s] %s/%s/%s"):format(c[1], fl, mode, v.name)
                    local ok, err = pcall(function()
                        local sim = TransitionSim(fl, mode, v.o)
                        local want = c[2](sim)
                        if want then
                            Check(near(sim:Zoom(), want, 0.6), label .. ": final distance", ("zoom=%.2f want=%.2f"):format(sim:Zoom(), want))
                        end
                        TransitionClean(sim, label)
                    end)
                    Check(ok, label .. ": case ran to completion", err)
                end
            end
        end
    end
end

-- NPC windows: the client closes them on its own and the HIDE event can be
-- lost, carry another type, or a nil/secret payload. The camera must come back
-- and later states (mount, combat return) must keep working.
local INTERACTION_CASES = {
    { "normal open/close", function(s) s:OpenInteraction(5); s:Advance(3); s:CloseInteraction(5) end },
    { "HIDE lost", function(s) s:OpenInteraction(5); s:Advance(3); s:CloseInteraction(5, { event = false }) end },
    { "HIDE with another bank type", function(s) s:OpenInteraction(8); s:Advance(3); s:CloseInteraction(8, { reportType = 68 }) end },
    { "HIDE with nil type", function(s) s:OpenInteraction(5); s:Advance(3); s:CloseInteraction(5, { nilType = true }) end },
    { "HIDE with secret type", function(s) s:OpenInteraction(5); s:Advance(3); s:CloseInteraction(5, { secret = true }) end },
    { "gossip -> merchant", function(s)
        s:OpenInteraction(3); s:Advance(2); s:CloseInteraction(3); s:OpenInteraction(5); s:Advance(2); s:CloseInteraction(5) end },
    { "gossip -> quest without gossip HIDE", function(s)
        s:OpenInteraction(3); s:Advance(2); s:CloseInteraction(3, { event = false }); s:OpenInteraction(4); s:Advance(2)
        s:CloseInteraction(4) end },
    { "closed by combat", function(s)
        s:OpenInteraction(5); s:Advance(2); s:EnterCombat(); s:CloseInteraction(5, { event = false }); s:Advance(2); s:LeaveCombat() end },
    { "closed by mounting", function(s)
        s:OpenInteraction(3); s:Advance(2); s:Mount(1); s:CloseInteraction(3, { event = false }); s:Advance(3); s:Dismount() end },
    { "flight master -> taxi", function(s)
        s:OpenInteraction(3); s:Advance(1); s:CloseInteraction(3); s:OpenInteraction(6); s:Advance(1); s:CloseInteraction(6) end },
    { "mailbox and bank together", function(s)
        s:OpenInteraction(17); s:OpenInteraction(8); s:Advance(2); s:CloseInteraction(17); s:Advance(1); s:CloseInteraction(8) end },
    { "mailbox HIDE lost", function(s) s:OpenInteraction(17); s:Advance(2); s:CloseInteraction(17, { event = false }) end },
    { "same window reopened", function(s)
        s:OpenInteraction(5); s:Advance(1); s:CloseInteraction(5, { event = false }); s:OpenInteraction(5); s:Advance(1)
        s:CloseInteraction(5) end },
    { "peek while talking", function(s)
        s:OpenInteraction(5); s:Advance(2); s:Binding("MAXCAMDIST_PEEK", "down"); s:Advance(1)
        s:CloseInteraction(5, { event = false }); s:Binding("MAXCAMDIST_PEEK", "up") end },
    { "death while talking", function(s)
        s:OpenInteraction(5); s:Advance(2); s.world.dead = true; s:CloseInteraction(5, { event = false })
        s:Fire("PLAYER_DEAD"); s:Advance(2); s.world.dead = false; s:Fire("PLAYER_ALIVE") end },
    -- A window replaced without its HIDE empties the open set inside the
    -- re-check; the watchdog used to die there, and the next lost HIDE kept
    -- the camera close for good.
    { "gossip -> quest, both HIDEs lost", function(s)
        s:OpenInteraction(3); s:Advance(2); s:CloseInteraction(3, { event = false }); s:OpenInteraction(4); s:Advance(2)
        s:CloseInteraction(4, { event = false }) end },
    { "window reopened, then HIDE lost", function(s)
        s:OpenInteraction(5); s:Advance(1); s:CloseInteraction(5, { event = false }); s:OpenInteraction(5); s:Advance(2)
        s:CloseInteraction(5, { event = false }) end },
    -- The status snapshot (options panel, /mcd status) re-checks the windows
    -- too. A close it found used to be dropped without a camera pass.
    { "status read right after a lost HIDE", function(s)
        s:OpenInteraction(5); s:Advance(2); s:CloseInteraction(5, { event = false })
        for _ = 1, 12 do s:Step(0.05); s.ns.Functions:GetStatusSnapshot() end end },
    { "walking away closes two windows with one HIDE", function(s)
        s:OpenInteraction(3); s:OpenInteraction(5); s:Advance(2); s:CloseInteraction(3, { event = false })
        s:CloseInteraction(5) end },
    { "loading screen while talking", function(s)
        s:OpenInteraction(5); s:Advance(2); s:CloseInteraction(5, { event = false }); s:EnterInstance("party", 1)
        s:Advance(2); s:LeaveInstance() end },
}

-- One window handing over to the next (gossip -> merchant/quest) after a
-- server round trip: the camera must not pump out and back in.
local function CheckInteractionHandOver(fl, mode, extra)
    for _, gap in ipairs({ 0.05, 0.3, 0.5 }) do
        local label = ("[hand-over after %.2fs] %s/%s"):format(gap, fl, mode)
        local ok, err = pcall(function()
            local o = { cvarDelivery = mode, restricted = Emu.FLAVORS[fl].modern }
            for k, x in pairs(extra or {}) do o[k] = x end
            local sim = NewSim(fl, o)
            sim:SetOption("autoCombatZoom", true)
            sim:SetOption("autoMountZoom", true)
            sim:SetOption("interactionZoom", true)
            sim:SetOption("interactionZoomFactor", 8)
            sim:Advance(6)
            local base = sim:Zoom()
            sim:OpenInteraction(3); sim:Advance(3)
            sim:CloseInteraction(3)
            local peak = sim:Zoom()
            for _ = 1, math.floor(gap / 0.05 + 0.5) do sim:Step(0.05); peak = math.max(peak, sim:Zoom()) end
            sim:OpenInteraction(5)
            for _ = 1, 40 do sim:Step(0.05); peak = math.max(peak, sim:Zoom()) end
            Check(near(peak, 8, 0.3), label .. ": camera holds still between the windows", ("peak=%.2f"):format(peak))
            sim:CloseInteraction(5); sim:Advance(6)
            Check(near(sim:Zoom(), base, 0.6), label .. ": camera returns after the last window",
                ("zoom=%.2f base=%.2f"):format(sim:Zoom(), base))
            SettledInvariants(sim, label)
        end)
        Check(ok, label .. ": case ran to completion", err)
    end
end

-- Vendors and mailboxes that ride on the player's own mount (yak, brutosaur):
-- the camera keeps the mount distance instead of diving into the model.
local function CheckMountServiceNpc(fl, mode)
    local cases = {
        { "own yak vendor from the saddle", 460, 5, 62822, false, 33 },
        { "own brutosaur mailbox from the saddle", 2265, 17, 231086, false, 33 },
        { "own brutosaur auctioneer from the saddle", 2265, 21, 231085, false, 33 },
        { "another player's yak vendor", 1, 5, 62822, false, 8 },
        { "yak vendor on foot", nil, 5, 62822, false, 8 },
        { "ordinary vendor from the yak", 460, 5, 12345, false, 8 },
        { "own yak vendor, secret GUID", 460, 5, 62822, true, 8 },
    }
    for _, c in ipairs(cases) do
        local label = ("[mount NPC: %s] %s/%s"):format(c[1], fl, mode)
        if not c[5] or Emu.FLAVORS[fl].modern then
            local ok, err = pcall(function()
                local sim = NewSim(fl, { cvarDelivery = mode, restricted = Emu.FLAVORS[fl].modern })
                sim:SetOption("autoCombatZoom", true)
                sim:SetOption("autoMountZoom", true)
                sim:SetOption("mountZoomFactor", 33)
                sim:SetOption("interactionZoom", true)
                sim:SetOption("interactionZoomFactor", 8)
                sim:Advance(6)
                local base = sim:Zoom()
                if c[2] then sim:Mount(c[2]); sim:Advance(5) end
                local before = sim:Zoom()
                local want = c[6]
                -- Without a mount journal the mount cannot be compared, so any
                -- mount counts (those mounts do not exist on such clients).
                if c[2] == 1 and not (sim.env.C_MountJournal and sim.env.C_MountJournal.GetMountInfoByID) then want = 33 end
                sim.world.secretNpcGUID = c[5]
                sim:OpenInteraction(c[3], { npcID = c[4], npcUnit = true }); sim:Advance(3)
                Check(near(sim:Zoom(), want, 0.4), label .. ": distance while the window is open",
                    ("zoom=%.2f want=%.2f"):format(sim:Zoom(), want))
                sim:CloseInteraction(c[3]); sim:Advance(6)
                Check(near(sim:Zoom(), before, 0.6), label .. ": distance after the window closed",
                    ("zoom=%.2f want=%.2f"):format(sim:Zoom(), before))
                if c[2] then sim:Dismount(); sim:Advance(8) end
                Check(near(sim:Zoom(), base, 0.6), label .. ": back to Normal Distance", ("zoom=%.2f"):format(sim:Zoom()))
                SettledInvariants(sim, label)
            end)
            Check(ok, label .. ": case ran to completion", err)
        end
    end
end

-- Teleport (hearthstone) casts and Fishing, the two DynamicCam situations.
local CAST_CASES = {
    { "hearthstone arrives as the cast ends", function(sim, base)
        sim:CastSpell(8690, 10); sim:Advance(5)
        local mid = sim:Zoom()
        Check(mid < base - 0.5 and mid > 6.5, "camera still on its way at half the cast",
            ("zoom=%.2f base=%.2f"):format(mid, base))
        sim:Advance(4.95)
        Check(near(sim:Zoom(), 6, 0.6), "camera at the teleport distance when the cast ends", ("zoom=%.2f"):format(sim:Zoom()))
        sim:Advance(0.6)
        Check(near(sim:Zoom(), 6, 0.3), "held through the teleport moment", ("zoom=%.2f"):format(sim:Zoom()))
        sim:Advance(6)
        return base
    end },
    { "interrupted hearthstone returns the camera", function(sim, base)
        sim:CastSpell(8690, 10); sim:Advance(3)
        sim:InterruptCast(); sim:Advance(6)
        return base
    end },
    { "a teleport whose end event is lost", function(sim, base)
        sim:CastSpell(556, 3, { endEvent = false }); sim:Advance(3.2)
        sim:Advance(6)
        return base
    end },
    { "another spell does not move the camera", function(sim, base)
        sim:CastSpell(133, 2); sim:Advance(1)
        Check(near(sim:Zoom(), base, 0.3), "no zoom for a fireball", ("zoom=%.2f"):format(sim:Zoom()))
        sim:Advance(3)
        return base
    end },
    { "combat during a hearthstone wins", function(sim, base)
        sim:CastSpell(8690, 10); sim:Advance(2)
        sim:EnterCombat(); sim:InterruptCast(); sim:Advance(3)
        Check(near(sim:Zoom(), 30, 0.6), "combat distance", ("zoom=%.2f"):format(sim:Zoom()))
        sim:LeaveCombat(); sim:Advance(10)
        return base
    end },
    { "fishing holds its distance", function(sim, base)
        sim:StartChannel(131476); sim:Advance(3)
        Check(near(sim:Zoom(), 12, 0.6), "fishing distance", ("zoom=%.2f"):format(sim:Zoom()))
        sim:StopChannel(); sim:Advance(0.5)
        Check(near(sim:Zoom(), 12, 0.3), "still there during the return delay", ("zoom=%.2f"):format(sim:Zoom()))
        sim:StartChannel(131476); sim:Advance(2)
        Check(near(sim:Zoom(), 12, 0.3), "recast keeps the camera still", ("zoom=%.2f"):format(sim:Zoom()))
        sim:StopChannel(); sim:Advance(5)
        return base
    end },
    { "fishing by spell name (Classic rank)", function(sim, base)
        sim:StartChannel(18248, 21, { name = "Fishing" }); sim:Advance(3)
        Check(near(sim:Zoom(), 12, 0.6), "fishing distance", ("zoom=%.2f"):format(sim:Zoom()))
        sim:StopChannel(); sim:Advance(5)
        return base
    end },
    { "fishing with a lost CHANNEL_STOP", function(sim, base)
        sim:StartChannel(131476); sim:Advance(3)
        sim:StopChannel({ event = false }); sim:Advance(6)
        return base
    end },
    { "the player zooms while fishing", function(sim, base)
        sim:StartChannel(131476); sim:Advance(3)
        sim:Wheel(4); sim:Advance(2)
        sim:StopChannel(); sim:Advance(5)
        return base
    end },
    { "teleport and fishing switched off", function(sim, base)
        sim:SetOption("teleportZoom", false); sim:SetOption("fishingZoom", false); sim:Advance(1)
        sim:CastSpell(8690, 3); sim:Advance(1)
        Check(near(sim:Zoom(), base, 0.3), "no teleport zoom", ("zoom=%.2f"):format(sim:Zoom()))
        sim:Advance(3)
        sim:StartChannel(131476); sim:Advance(2)
        Check(near(sim:Zoom(), base, 0.3), "no fishing zoom", ("zoom=%.2f"):format(sim:Zoom()))
        sim:StopChannel(); sim:Advance(3)
        return base
    end },
    { "swimming holds its distance", function(sim, base)
        sim:SetSwimming(true); sim:Advance(2)
        Check(near(sim:Zoom(), 14, 0.6), "swimming distance", ("zoom=%.2f"):format(sim:Zoom()))
        sim:SetSwimming(false); sim:Advance(0.5)
        Check(near(sim:Zoom(), 14, 0.3), "still there during the return delay", ("zoom=%.2f"):format(sim:Zoom()))
        sim:Advance(5)
        return base
    end },
    { "bobbing at the surface does not pump the camera", function(sim, base)
        sim:SetSwimming(true); sim:Advance(2)
        local worst = 0
        for _ = 1, 8 do
            sim:SetSwimming(false); sim:Advance(0.4)
            worst = math.max(worst, math.abs(sim:Zoom() - 14))
            sim:SetSwimming(true); sim:Advance(0.4)
            worst = math.max(worst, math.abs(sim:Zoom() - 14))
        end
        Check(worst < 0.5, "camera stays at the swimming distance", ("worst drift=%.2f"):format(worst))
        sim:SetSwimming(false); sim:Advance(6)
        return base
    end },
    { "swimming mount: water, then dry land still mounted", function(sim, base)
        sim:Mount(1); sim:Advance(4)
        Check(near(sim:Zoom(), 33, 0.6), "mount distance on land", ("zoom=%.2f"):format(sim:Zoom()))
        sim:SetSwimming(true); sim:Advance(3)
        Check(near(sim:Zoom(), 14, 0.6), "swimming wins over the mount", ("zoom=%.2f"):format(sim:Zoom()))
        sim:SetSwimming(false); sim:Advance(4)
        Check(near(sim:Zoom(), 33, 0.6), "back to the mount distance", ("zoom=%.2f"):format(sim:Zoom()))
        sim:Dismount(); sim:Advance(8)
        return base
    end },
    { "combat in the water", function(sim, base)
        sim:SetSwimming(true); sim:Advance(2)
        sim:EnterCombat(); sim:Advance(3)
        Check(near(sim:Zoom(), 30, 0.6), "combat distance", ("zoom=%.2f"):format(sim:Zoom()))
        sim:LeaveCombat(); sim:Advance(10)
        Check(near(sim:Zoom(), 14, 0.6), "back to the swimming distance", ("zoom=%.2f"):format(sim:Zoom()))
        sim:SetSwimming(false); sim:Advance(6)
        return base
    end },
    { "swimming switched off", function(sim, base)
        sim:SetOption("swimZoom", false); sim:Advance(1)
        sim:SetSwimming(true); sim:Advance(2)
        Check(near(sim:Zoom(), base, 0.3), "no swimming zoom", ("zoom=%.2f"):format(sim:Zoom()))
        sim:SetSwimming(false); sim:Advance(2)
        return base
    end },
    { "secret cast data is ignored", function(sim, base)
        sim.world.secretCasts = true
        sim:CastSpell(8690, 3); sim:Advance(1)
        Check(near(sim:Zoom(), base, 0.3), "no zoom from unreadable data", ("zoom=%.2f"):format(sim:Zoom()))
        sim:Advance(3)
        sim.world.secretCasts = false
        return base
    end, modernOnly = true },
}

local function RunCasts()
    Suite("casts", "Телепорт (камінь повернення), рибалка і плавання: дистанція, час касту, затримки, втрачені події")
    for _, fl in ipairs(Emu.FLAVOR_ORDER) do
        for _, mode in ipairs(DELIVERY) do
            for _, c in ipairs(CAST_CASES) do
                if not c.modernOnly or Emu.FLAVORS[fl].modern then
                    local label = ("[cast: %s] %s/%s"):format(c[1], fl, mode)
                    local ok, err = pcall(function()
                        local sim = NewSim(fl, { cvarDelivery = mode, restricted = Emu.FLAVORS[fl].modern })
                        sim:SetOption("autoCombatZoom", true)
                        sim:SetOption("ctxSlider_world", 30)
                        sim:SetOption("combatMinZoom", 20)
                        sim:SetOption("teleportZoom", true)
                        sim:SetOption("teleportZoomFactor", 6)
                        sim:SetOption("fishingZoom", true)
                        sim:SetOption("fishingZoomFactor", 12)
                        sim:SetOption("fishingReturnDelay", 1)
                        sim:SetOption("autoMountZoom", true)
                        sim:SetOption("mountZoomFactor", 33)
                        sim:SetOption("swimZoom", true)
                        sim:SetOption("swimZoomFactor", 14)
                        sim:SetOption("swimReturnDelay", 1)
                        sim:Advance(6)
                        local base = sim:Zoom()
                        local saved = Check
                        Check = function(cond, name, detail) return saved(cond, label .. ": " .. name, detail) end
                        local okCase, want = pcall(c[2], sim, base)
                        Check = saved
                        if not okCase then error(want, 0) end
                        if c[1] ~= "the player zooms while fishing" then
                            Check(near(sim:Zoom(), want, 0.6), label .. ": back to Normal Distance",
                                ("zoom=%.2f want=%.2f"):format(sim:Zoom(), want))
                        end
                        local state = sim.ns.CameraStateController:GetState()
                        Check(state ~= "teleport" and state ~= "fishing" and state ~= "swimming",
                            label .. ": state left the activity", tostring(state))
                        SettledInvariants(sim, label)
                    end)
                    Check(ok, label .. ": case ran to completion", err)
                end
            end
        end
    end
end

-- The barbershop drives its own camera: MCD must not touch it while it is
-- open, and must put the zoom back where it was once it closes.
local function BarberWritesDuring(sim, from)
    local list = {}
    for _, w in ipairs(sim.writes) do
        if w.at >= from and (w.name == "cameraDistanceMaxZoomFactor" or w.name:sub(1, 5) == "test_") then
            list[#list + 1] = w.name .. "=" .. w.value
        end
    end
    return list
end

local function RunCameraModes()
    Suite("modes", "Гармати, керування істотами, сюжетні сцени та повернення камери")
    for _, fl in ipairs(Emu.FLAVOR_ORDER) do
        for _, mode in ipairs(DELIVERY) do
            local label = fl .. "/" .. mode .. ": "
            local s = NewSim(fl, { cvarDelivery = mode, restricted = Emu.FLAVORS[fl].modern })
            local F, env = s.ns.Functions, s.env
            s:SetOption("maxZoomFactor", s.maxYards)
            s:SetOption("autoCombatZoom", true)
            s:SetOption("autoMountZoom", true)
            s:SetOption("combatMinZoom", 15)
            s:SetOption("ctxSlider_world", 30)
            s:SetOption("mountZoomInVehicle", true)
            s:SetOption("reactiveZoom", true)
            s:SetOption("enableShoulderOutOfCombat", true)
            s:Advance(5)
            s:Wheel(-3); s:Advance(2)
            local want = s:Zoom()
            local function resumed(name)
                s:Advance(3)
                Check(not F:IsGameCameraActive(), label .. name .. " released")
                Check(near(s:Zoom(), want, 0.55), label .. name .. " restored", s:Zoom() .. " vs " .. want)
            end
            local aim, movie, possess = false, false, false
            env.IsVehicleAimAngleAdjustable = function() return aim end
            env.MovieFrame = { IsShown = function() return movie end }
            env.C_ActionBar = {
                HasOverrideActionBar = function() return true end,
                IsPossessBarVisible = function() return possess end,
            }
            s:Fire("UPDATE_OVERRIDE_ACTIONBAR")
            s:Fire("UNIT_ENTERING_VEHICLE", "party1")
            Check(not F:IsGameCameraActive(), label .. "quest bar and other units ignored")
            s:Fire("UNIT_ENTERING_VEHICLE", "player")
            Check(F:IsGameCameraActive(), label .. "boarding before UI appears")
            s.camera.zoom = 2
            aim, s.world.vehicle = true, true
            s:Fire("UNIT_ENTERED_VEHICLE", "player")
            s:Advance(1)
            Check(s.ns.CameraModes.reason == "aim", label .. "aim overrides mount setting")
            Check(not F:BeginPeek(), label .. "no peek while aiming")
            local start = s.now
            s:Fire("UNIT_MODEL_CHANGED", "player")
            s:Fire("ZONE_CHANGED_NEW_AREA")
            s:Advance(2)
            Check(#BarberWritesDuring(s, start) == 0, label .. "no shoulder or cap writes")
            Check(near(s:Zoom(), 2, 0.01), label .. "gun zoom untouched")
            s:Fire("CINEMATIC_START")
            aim, s.world.vehicle = false, false
            s:Fire("UNIT_EXITED_VEHICLE", "player")
            s:Advance(1.5)
            Check(F:IsGameCameraActive(), label .. "scene outlives vehicle")
            s:Fire("CINEMATIC_STOP")
            s:Advance(0.05)
            movie = true
            s:Fire("PLAY_MOVIE")
            s:Advance(2)
            Check(near(s:Zoom(), 2, 0.01), label .. "movie cancels stale return")
            movie = false
            resumed("movie hidden without stop")
            possess = true
            s:Fire("UPDATE_POSSESS_BAR")
            s.camera.zoom = 1
            s:ExternalSetCVar("cameraDistanceMaxZoomFactor", 1)
            s:Advance(1)
            Check(s:Profile().maxZoomFactor == s.maxYards, label .. "temporary cap not saved")
            possess = false
            resumed("lost possession event")
            env.C_ActionBar = nil
            s.world.vehicle = true
            s:Fire("UNIT_ENTERED_VEHICLE", "player", false, false, 0, nil, true, true)
            s:Advance(1)
            Check(s.ns.CameraModes.reason == "control_seat", label .. "pitch from seat payload")
            s.world.vehicle = false
            resumed("missing seat exit")
            env.IsVehicleAimAngleAdjustable = function() error("unavailable") end
            env.HasVehicleActionBar = function() return true end
            s:Fire("VEHICLE_UPDATE")
            Check(F:IsGameCameraActive(), label .. "legacy bar despite unavailable aim API")
            s.camera.zoom = 3
            s:EnterCombat(); s:Advance(1)
            env.HasVehicleActionBar = nil
            s:Fire("VEHICLE_UPDATE"); s:Advance(3)
            Check(near(s:Zoom(), 30, 0.55), label .. "combat started inside vehicle", s:Zoom())
            s:LeaveCombat(); s:Advance(8)
            resumed("combat return ignores gun position")
            env.CinematicFrame = { IsShown = function() return false end }
            s:Fire("CINEMATIC_START")
            s.camera.zoom = 4
            resumed("lost cinematic stop")
            s:SetOption("ctxDelay_world", 2)
            s:EnterCombat(); s:Advance(3); s:LeaveCombat(); s:Advance(0.2)
            s:Fire("CINEMATIC_START"); s.camera.zoom = 1
            s:Advance(0.4); s:Fire("CINEMATIC_STOP")
            resumed("pending wheel destination")
            s:Profile().afkDelay = 0
            s:SetOption("enableAFK", true)
            s:SetAFK(true); s:Advance(2)
            Check(F:IsAfkModeActive(), label .. "AFK entered")
            s:Fire("CINEMATIC_START"); s.camera.zoom = 2
            s:Advance(0.5)
            Check(not F:IsAfkModeActive(), label .. "AFK interrupted")
            s:Fire("CINEMATIC_STOP"); s:Advance(2)
            Check(F:IsAfkModeActive(), label .. "AFK resumed")
            s:SetAFK(false)
            resumed("AFK across cinematic")
            s:SetOption("autoCombatZoom", false)
            s:SetOption("autoMountZoom", false)
            s:Advance(2)
            s.camera.zoom, want = 0, 0
            F:BeginPeek(); s:Advance(1)
            s:Fire("CINEMATIC_START"); s.camera.zoom = 4
            F:EndPeek(); s:Fire("CINEMATIC_STOP")
            resumed("manual first person before peek")
            env.IsVehicleAimAngleAdjustable = function() return aim end
            s.world.vehicle = true
            s:Fire("UNIT_ENTERED_VEHICLE", "player")
            s.camera.zoom = 5
            s:Advance(1)
            Check(F:IsGameCameraActive(), label .. "vehicle without action bar")
            s.world.vehicle = false
            s:Fire("UNIT_EXITED_VEHICLE", "player")
            aim = true
            s:Advance(1)
            Check(near(s:Zoom(), 5, 0.01), label .. "late aim caught before returning")
            aim = false
            resumed("late aim without exit event")
            s:Fire("VEHICLE_ANGLE_SHOW", true)
            Check(F:IsGameCameraActive(), label .. "aim event without API")
            s:Fire("VEHICLE_ANGLE_SHOW", false)
            Check(not s.ns.CameraModes.reason, label .. "angle hidden by boolean payload")
            resumed("aim hide")
            SettledInvariants(s, label, { maxZoomFactor = s.maxYards })
        end
    end
end

local BARBER_CASES = {
    { "the player's own zoom comes back", function(sim)
        sim:Wheel(3); sim:Advance(2)
        return sim:Zoom()
    end },
    { "the client leaves the camera somewhere else", function(sim)
        return sim:Zoom()
    end, exitZoom = 9 },
    { "sitting down while mounted (mount customisation)", function(sim)
        sim:Mount(1); sim:Advance(5)
        return sim:Zoom()
    end, after = function(sim) sim:Dismount(); sim:Advance(8) end },
    { "a combat return was still waiting", function(sim)
        sim:EnterCombat(); sim:Advance(3); sim:LeaveCombat(); sim:Advance(0.3)
        return nil -- the return finishes: Normal Distance
    end },
    { "previews, auras and a city during the visit", function(sim)
        return sim:Zoom()
    end, during = function(sim)
        for _ = 1, 6 do sim:BarberPreview(); sim:Advance(0.4) end
        sim:SetResting(true); sim:Advance(1); sim:SetResting(false); sim:Advance(1)
    end },
    { "AFK and the peek key while seated", function(sim)
        return sim:Zoom()
    end, during = function(sim)
        sim:SetAFK(true); sim:Advance(6)
        Check(not sim.ns.Functions:IsAfkModeActive(), "AFK mode stays off in the barbershop")
        sim:Binding("MAXCAMDIST_PEEK", "down"); sim:Advance(1)
        sim:Binding("MAXCAMDIST_PEEK", "up"); sim:Advance(1)
        sim:SetAFK(false); sim:Advance(1)
    end },
    { "the close event is lost", function(sim)
        return sim:Zoom()
    end, noCloseEvent = true },
}

-- Smart Zoom switched off while something held the camera (a held peek,
-- the barbershop): the switch to manual mode must still happen afterwards.
local function CheckSmartOffWhilePaused(fl, mode)
    for _, holder in ipairs({ "peek", "barbershop" }) do
        local label = ("[smart zoom off while %s] %s/%s"):format(holder, fl, mode)
        local ok, err = pcall(function()
            local sim = NewSim(fl, { cvarDelivery = mode, restricted = Emu.FLAVORS[fl].modern })
            sim:SetOption("autoCombatZoom", true)
            sim:SetOption("autoMountZoom", true)
            sim:SetOption("mountZoomFactor", 33)
            sim:SetOption("swimZoom", true)
            sim:Advance(6)
            sim:SetSwimming(true); sim:Advance(3)
            Check(sim.ns.CameraStateController:GetState() == "swimming", label .. ": swimming first")
            if holder == "peek" then sim:Binding("MAXCAMDIST_PEEK", "down") else sim:OpenBarberShop() end
            sim:Advance(1)
            sim:SetOption("autoCombatZoom", false)
            sim:SetOption("autoMountZoom", false)
            sim:Advance(1)
            sim:SetSwimming(false)
            if holder == "peek" then sim:Binding("MAXCAMDIST_PEEK", "up") else sim:CloseBarberShop() end
            sim:Advance(5)
            local st = sim.ns.CameraStateController:GetState()
            Check(st == "manual", label .. ": manual mode once the camera is free", tostring(st))
            SettledInvariants(sim, label)
        end)
        Check(ok, label .. ": case ran to completion", err)
    end
end

local function RunBarbershop()
    Suite("barbershop", "Перукарня: камера гри без втручання, відновлення позиції після виходу")
    for _, fl in ipairs(Emu.FLAVOR_ORDER) do
        for _, mode in ipairs(DELIVERY) do CheckSmartOffWhilePaused(fl, mode) end
    end
    local variants = {
        { name = "default" },
        { name = "reactive+shoulder", opts = { reactiveZoom = true, enableShoulderOutOfCombat = true, enableDynamicPitch = true } },
    }
    for _, fl in ipairs(Emu.FLAVOR_ORDER) do
        for _, mode in ipairs(DELIVERY) do
            for _, v in ipairs(variants) do
                for _, c in ipairs(BARBER_CASES) do
                    local label = ("[barber: %s] %s/%s/%s"):format(c[1], fl, mode, v.name)
                    local ok, err = pcall(function()
                        local sim = NewSim(fl, { cvarDelivery = mode, restricted = Emu.FLAVORS[fl].modern })
                        sim:SetOption("maxZoomFactor", sim.maxYards)
                        sim:SetOption("autoCombatZoom", true)
                        sim:SetOption("autoMountZoom", true)
                        sim:SetOption("combatMinZoom", 15)
                        sim:SetOption("ctxSlider_world", 30)
                        sim:SetOption("mountZoomFactor", 33)
                        sim:SetOption("enableAFK", true)
                        for k, x in pairs(v.opts or {}) do sim:SetOption(k, x) end
                        sim:Advance(6)
                        local saved = Check
                        Check = function(cond, name, detail) return saved(cond, label .. ": " .. name, detail) end
                        local okCase, caseErr = pcall(function()
                            local want = c[2](sim) or 15
                            local openedAt = sim.now
                            sim:OpenBarberShop(); sim:Advance(0.5)
                            if c.during then c.during(sim) end
                            sim:Advance(6)
                            Check(near(sim:Zoom(), 2.5, 0.01), "the barber camera is left alone", ("zoom=%.2f"):format(sim:Zoom()))
                            local writes = BarberWritesDuring(sim, openedAt)
                            Check(#writes == 0, "no camera CVar written while seated", table.concat(writes, ", "))
                            sim:CloseBarberShop({ exitZoom = c.exitZoom, event = not c.noCloseEvent })
                            sim:Advance(c.noCloseEvent and 4 or 2.5)
                            Check(near(sim:Zoom(), want, 0.6), "zoom back to where it was before the chair",
                                ("zoom=%.2f want=%.2f"):format(sim:Zoom(), want))
                            Check(not sim.ns.Functions:IsBarberShopActive(), "addon knows the shop closed")
                            if c.after then c.after(sim) end
                            -- Everything works afterwards.
                            sim:Mount(1); sim:Advance(5)
                            Check(near(sim:Zoom(), 33, 0.6), "mount zoom works afterwards", ("zoom=%.2f"):format(sim:Zoom()))
                            sim:Dismount(); sim:Advance(8)
                        end)
                        Check = saved
                        if not okCase then error(caseErr, 0) end
                        SettledInvariants(sim, label)
                    end)
                    Check(ok, label .. ": case ran to completion", err)
                end
            end
        end
    end
end

local function RunInteractions()
    Suite("interactions", "Вікна NPC: відкриття, автоматичне закриття, втрачені/чужі/secret події HIDE")
    for _, fl in ipairs(Emu.FLAVOR_ORDER) do
        for _, mode in ipairs(DELIVERY) do
            CheckInteractionHandOver(fl, mode)
            CheckInteractionHandOver(fl, mode, { noInteractionManager = true })
            CheckMountServiceNpc(fl, mode)
        end
    end
    local variants = {
        { name = "api", extra = {} },
        { name = "no-api", extra = { noInteractionManager = true } },
        { name = "secret-api", extra = { secretInteraction = true }, modernOnly = true },
    }
    for _, fl in ipairs(Emu.FLAVOR_ORDER) do
        for _, mode in ipairs(DELIVERY) do
            for _, v in ipairs(variants) do
                if not v.modernOnly or Emu.FLAVORS[fl].modern then
                    for _, c in ipairs(INTERACTION_CASES) do
                        local label = ("[%s] %s/%s/%s"):format(c[1], fl, mode, v.name)
                        local ok, err = pcall(function()
                            local o = { cvarDelivery = mode, restricted = Emu.FLAVORS[fl].modern }
                            for k, x in pairs(v.extra) do o[k] = x end
                            local sim = NewSim(fl, o)
                            sim:SetOption("autoCombatZoom", true)
                            sim:SetOption("autoMountZoom", true)
                            sim:SetOption("mountZoomFactor", 33)
                            sim:SetOption("interactionZoom", true)
                            sim:SetOption("interactionZoomFactor", 8)
                            sim:Advance(6)
                            local base = sim:Zoom()
                            sim:OpenInteraction(5); sim:Advance(3)
                            Check(near(sim:Zoom(), 8, 0.3), label .. ": camera moves in while talking", ("zoom=%.2f"):format(sim:Zoom()))
                            sim:CloseInteraction(5); sim:Advance(5)
                            c[2](sim)
                            sim:Advance(8)
                            local F = sim.ns.Functions
                            Check(not F:IsInteractionActive(), label .. ": addon knows every window closed")
                            Check(near(sim:Zoom(), base, 0.6), label .. ": camera back to the previous distance",
                                ("zoom=%.2f base=%.2f"):format(sim:Zoom(), base))
                            -- later states must still work
                            sim:Mount(1); sim:Advance(5)
                            Check(near(sim:Zoom(), 33, 0.6), label .. ": mount zoom works afterwards", ("zoom=%.2f"):format(sim:Zoom()))
                            sim:Dismount(); sim:Advance(8)
                            Check(near(sim:Zoom(), base, 0.6), label .. ": dismount returns afterwards", ("zoom=%.2f"):format(sim:Zoom()))
                            SettledInvariants(sim, label)
                        end)
                        Check(ok, label .. ": case ran to completion", err)
                    end
                end
            end
        end
    end
end

Scenario("AFK mode hides and restores the UI, combat exits it before lockdown", function(sim, label)
    sim:SetOption("enableAFK", true)
    sim:SetAFK(true); sim:Advance(6)
    Check(sim.ns.Functions:IsAfkModeActive(), label .. ": AFK mode entered")
    Check(not sim.env.UIParent:IsShown(), label .. ": UI hidden while AFK")
    sim:EnterCombat(); sim:Advance(1)
    Check(sim.env.UIParent:IsShown(), label .. ": UI back as soon as combat starts")
    sim:LeaveCombat(); sim:Advance(6)
    sim:SetAFK(false); sim:Advance(4)
    Check(not sim.ns.Functions:IsAfkModeActive(), label .. ": AFK mode left")
    -- AFK again, leave with Escape on the safe-exit frame
    sim:SetAFK(true); sim:Advance(6)
    local exit = sim.env.MCD_SafeExitFrame
    if exit and exit._scripts.OnKeyDown then sim:Call(exit._scripts.OnKeyDown, exit, "W"); sim:Call(exit._scripts.OnKeyDown, exit, "ESCAPE") end
    sim:Advance(3)
    Check(sim.env.UIParent:IsShown(), label .. ": Escape restores the UI")
    sim:SetAFK(false); sim:Advance(4)
    SettledInvariants(sim, label)
end)

Scenario("peek key", function(sim, label)
    sim:SetOption("autoCombatZoom", true)
    local before = sim:Zoom()
    sim:Binding("MAXCAMDIST_PEEK", "down"); sim:Advance(2)
    sim:Binding("MAXCAMDIST_PEEK", "up"); sim:Advance(4)
    Check(near(sim:Zoom(), before, 0.6), label .. ": camera back after peek", ("zoom=%.2f before=%.2f"):format(sim:Zoom(), before))
    -- peek held while combat starts and ends
    sim:Binding("MAXCAMDIST_PEEK", "down"); sim:Advance(1)
    sim:EnterCombat(); sim:Advance(1)
    sim:Binding("MAXCAMDIST_PEEK", "up"); sim:Advance(1)
    sim:LeaveCombat(); sim:Advance(8)
    SettledInvariants(sim, label)
end)

Scenario("reactive zoom wheel", function(sim, label)
    sim:SetOption("reactiveZoom", true); sim:Advance(1)
    local z0 = sim:Zoom()
    sim:Wheel(-3); sim:Advance(2)
    Check(sim:Zoom() < z0 - 0.5, label .. ": wheel zooms in", ("%.2f -> %.2f"):format(z0, sim:Zoom()))
    local z1 = sim:Zoom()
    sim:Wheel(6); sim:Advance(2)
    Check(sim:Zoom() > z1 + 0.5, label .. ": wheel zooms out", ("%.2f -> %.2f"):format(z1, sim:Zoom()))
    -- wheel during combat and during a smart-zoom transition
    sim:SetOption("autoCombatZoom", true)
    sim:EnterCombat(); sim:Wheel(-2); sim:Advance(0.2); sim:Wheel(2); sim:LeaveCombat(); sim:Advance(8)
    sim:SetOption("reactiveZoom", false); sim:Advance(1)
    sim:Wheel(-2); sim:Advance(2)
    SettledInvariants(sim, label)
end)

Scenario("reactive zoom ignores the client's zero steps after a notch", function(sim, label)
    sim:SetOption("reactiveZoom", true); sim:Advance(1)
    sim:SetOption("maxZoomFactor", sim.maxYards); sim:Advance(1)
    local function spin(zero, notches)
        sim:Wheel(-30); sim:Advance(4)           -- into first person
        sim:Wheel(1); sim:Advance(3)              -- closest third person
        local z0 = sim:Zoom()
        sim:Wheel(notches, zero); sim:Advance(4)
        return sim:Zoom() - z0
    end
    local plain = spin(false, 6)
    local zero = spin(true, 6)
    Check(plain > 1, label .. ": a fast spin travels", ("%.2f"):format(plain))
    Check(near(zero, plain, 0.5), label .. ": zero steps do not cut the spin short",
        ("with=%.2f without=%.2f"):format(zero, plain))
    SettledInvariants(sim, label)
end)

Scenario("shoulder offset ActionCam is restored on logout", function(sim, label)
    local before = {
        over = sim.env.GetCVar("test_cameraOverShoulder"),
        pitch = sim.env.GetCVar("test_cameraDynamicPitch"),
        centered = sim.env.GetCVar("CameraKeepCharacterCentered"),
    }
    sim:SetOption("enableShoulderOutOfCombat", true)
    sim:SetOption("enableDynamicPitch", true)
    sim:Advance(3)
    sim:Binding("MAXCAMDIST_SWAP_SHOULDER"); sim:Advance(1)
    sim:Binding("MAXCAMDIST_CENTER_SHOULDER"); sim:Advance(1)
    sim:Binding("MAXCAMDIST_TOGGLE_SHOULDER"); sim:Advance(1)
    sim:Binding("MAXCAMDIST_TOGGLE_SHOULDER"); sim:Advance(1)
    sim:Mount(2); sim:Advance(2); sim:Dismount(); sim:Advance(2)
    sim:EnterCombat(); sim:Advance(1); sim:LeaveCombat(); sim:Advance(3)
    sim:Wheel(-4); sim:Advance(3)
    CheckClean(sim, label .. " in use")
    sim:Logout()
    Check(sim.env.GetCVar("test_cameraOverShoulder") == before.over, label .. ": test_cameraOverShoulder restored",
        tostring(sim.env.GetCVar("test_cameraOverShoulder")) .. " vs " .. tostring(before.over))
    Check(sim.env.GetCVar("test_cameraDynamicPitch") == before.pitch, label .. ": test_cameraDynamicPitch restored",
        tostring(sim.env.GetCVar("test_cameraDynamicPitch")) .. " vs " .. tostring(before.pitch))
    Check(near(sim:GetCVarNumber("cameraZoomSpeed"), 20, 0.001), label .. ": cameraZoomSpeed saved clean")
    CheckClean(sim, label)
end)

Scenario("experimental camera warning after the addon's own ActionCam writes", function(sim, label)
    if not sim.env.GetCVar("test_cameraOverShoulder") then return end
    -- A change the player makes in the console (MCD not managing the CVar)
    -- still gets the warning.
    sim:Advance(2)
    sim.env.SetCVar("test_cameraDynamicPitch", "1"); sim:Advance(1)
    Check(sim.popups.EXPERIMENTAL_CVAR_WARNING == true, label .. ": the player's own change still shows the warning")
    sim.env.StaticPopup_Hide("EXPERIMENTAL_CVAR_WARNING")
    sim.env.SetCVar("test_cameraDynamicPitch", "0"); sim:Advance(1)
    sim:SetOption("enableShoulderOutOfCombat", true)
    sim:SetOption("enableDynamicPitch", true)
    sim:Advance(3)
    sim:Binding("MAXCAMDIST_SWAP_SHOULDER"); sim:Advance(1)
    sim:Mount(2); sim:Advance(2); sim:Dismount(); sim:Advance(2)
    Check(not sim.popups.EXPERIMENTAL_CVAR_WARNING, label .. ": no Blizzard warning (its Disable button resets the shoulder camera)")
    SettledInvariants(sim, label)
end)

Scenario("logout in the middle of a camera transition", function(sim, label)
    sim:SetOption("autoCombatZoom", true)
    sim:SetOption("ctxSlider_world", 8)
    sim:SetOption("zoomTransition", 3)
    sim:EnterCombat(); sim:Advance(0.3)
    sim:Logout()
    Check(near(sim:GetCVarNumber("cameraZoomSpeed"), 20, 0.001), label .. ": cameraZoomSpeed restored before Config.wtf is saved",
        tostring(sim:GetCVarNumber("cameraZoomSpeed")))
    CheckClean(sim, label)
end)

Scenario("settings window in combat (standalone and inside the game's Settings)", function(sim, label)
    for _, how in ipairs({ "standalone", "embedded" }) do
        local l = label .. " " .. how
        if how == "standalone" then sim:Slash("config") else sim.env.Settings.OpenToCategory(1) end
        sim:Advance(0.5)
        local UI = sim.ns.SettingsWindow
        local w = sim.env.MaxCameraDistanceSettingsWindow
        Check(w and w:IsVisible(), l .. ": window opens")
        UI.search:SetText("reload"); sim:Advance(0.5)
        local overlay
        for _, f in ipairs(UI.pools.execute or {}) do
            if f.row and f.row.option.secureMacro and f.secure and f.secure:IsVisible() then overlay = f.secure end
        end
        Check(overlay ~= nil, l .. ": secure /reload button available out of combat")
        sim:EnterCombat(); sim:Advance(0.5)
        Check(not sim.IsProtected(w), l .. ": window is not protected during combat")
        Check(not sim.IsProtected(sim.env.SettingsPanel), l .. ": game SettingsPanel is not made protected")
        UI.search:SetText(""); sim:Advance(0.5)
        UI:SelectPage("profiles"); sim:Advance(0.3)
        for _, f in ipairs(UI.pools.execute or {}) do
            if f.row and not f.row.option.secureMacro then
                Check(not (f.secure and f.secure:IsVisible()), l .. ": pooled row '" .. tostring(f.row.name) .. "' has no stale /reload overlay")
            end
        end
        UI.scroll:SetVerticalScroll(300); sim:Advance(0.3)
        if how == "standalone" then w:Hide() else sim.env.SettingsPanel:Hide() end
        sim:Advance(0.5)
        Check(not w:IsVisible(), l .. ": window closes in combat")
        sim:LeaveCombat(); sim:Advance(1)
        if how == "standalone" then sim:Slash("config") else sim.env.Settings.OpenToCategory(1) end
        UI.search:SetText("reload"); sim:Advance(0.5)
        local back
        for _, f in ipairs(UI.pools.execute or {}) do
            if f.row and f.row.option.secureMacro and f.secure and f.secure:IsVisible() then back = true end
        end
        Check(back, l .. ": /reload overlay re-attached after combat")
        UI.search:SetText(""); sim:Advance(0.3)
        if how == "standalone" then w:Hide() else sim.env.SettingsPanel:Hide() end
        sim:Advance(0.3)
    end
    SettledInvariants(sim, label)
end)

Scenario("every settings control (UI sweep)", function(sim, label)
    -- Switch every feature on first so their pages are not greyed out.
    for _, key in ipairs({ "autoCombatZoom", "autoMountZoom", "enableAFK", "reactiveZoom", "indoorZoom",
        "interactionZoom", "cityZoom", "enableShoulderOutOfCombat", "enableDebug" }) do
        if sim:FindOption(key) then sim:SetOption(key, true) end
    end
    sim:Advance(0.1) -- deliberately read the slider while transitions run
    local zoomSpeed = sim:GetOption("reactiveZoomSpeed") or 20
    sim:Slash("config"); sim:Advance(0.3)
    local UI = sim.ns.SettingsWindow
    local controls = 0
    for _, page in ipairs(UI:GetPages()) do
        UI:SelectPage(page.key); sim:Advance(0.1)
        for _, row in ipairs(UI.rows or {}) do
            local o = row.option
            if not row.disabled and o.set and (o.type == "toggle" or o.type == "range" or o.type == "select") then
                local info = row.info
                local ok, err = pcall(function()
                    if o.type == "toggle" then
                        local v = UI:Evaluate(o, "get", info, false)
                        o.set(info, not v); o.set(info, v and true or false)
                    elseif o.type == "range" then
                        local cur = UI:Evaluate(o, "get", info, o.min) or o.min
                        o.set(info, o.max); o.set(info, o.min); o.set(info, cur)
                    elseif o.type == "select" and o.mcdPage == nil then
                        local values = UI:Evaluate(o, "values", info, {})
                        local cur = UI:Evaluate(o, "get", info, nil)
                        for key in pairs(values) do
                            if info[#info] ~= "delete" and info[#info] ~= "copy" and info[#info] ~= "choose" then o.set(info, key) end
                        end
                        if cur ~= nil and values[cur] and info[#info] ~= "delete" then o.set(info, cur) end
                    end
                end)
                controls = controls + 1
                Check(ok, label .. ": control " .. table.concat(info, ".") .. " works", err)
                sim:Advance(0.05)
            end
        end
    end
    Check(controls > 60, label .. ": sweep reached the controls", tostring(controls))
    for _, key in ipairs({ "quickStartHealer", "quickStartMelee", "quickStartGatherer", "quickStartMinimal",
        "comfortApply", "comfortRestore", "perfReset", "shoulderOffsetSwap", "shoulderOffsetCenter", "shoulderOffsetReset" }) do
        if sim:FindOption(key) or true then sim:RunOption(key) end
        sim:Advance(0.3)
    end
    sim:Advance(10)
    SettledInvariants(sim, label, { allowOnUpdate = { MaxCameraDistanceSettingsWindow = true }, zoomSpeed = zoomSpeed })
end)

Scenario("slash commands and key bindings", function(sim, label)
    for _, cmd in ipairs({ "", "help", "status", "perf", "perf reset", "deps", "gamepad", "gamepad cvars",
        "autozoom", "autozoom", "automount on", "automount off", "preset next", "preset prev", "peek",
        "comfort on", "comfort off", "shoulder toggle", "shoulder swap", "shoulder center", "fastzoom", "slowzoom",
        "debug on", "debug off", "unknowncommand", "config" }) do
        sim:Slash(cmd); sim:Advance(0.2)
    end
    for name in pairs(sim.bindings) do
        sim:Binding(name, "down"); sim:Advance(0.1)
        sim:Binding(name, "up"); sim:Advance(0.1)
    end
    local w = sim.env.MaxCameraDistanceSettingsWindow
    if w then w:Hide() end
    sim.env.SettingsPanel:Hide()
    sim:Advance(10)
    SettledInvariants(sim, label)
end)

Scenario("every interface language", function(sim, label)
    local opt = sim:FindOption("languageOverride")
    local values = opt and opt.node.values
    if type(values) == "function" then values = values({ "languageOverride" }) end
    local n = 0
    for code in pairs(values or {}) do
        sim:SetOption("languageOverride", code); n = n + 1
        sim:Slash("status"); sim:Slash("config"); sim:Advance(0.2)
    end
    Check(n >= 5, label .. ": all languages offered", tostring(n))
    sim:SetOption("languageOverride", "client")
    local w = sim.env.MaxCameraDistanceSettingsWindow
    if w then w:Hide() end
    sim:Advance(6)
    SettledInvariants(sim, label)
end)

Scenario("profile reset and spec switch", function(sim, label)
    sim:SetOption("autoCombatZoom", true)
    sim:SetOption("maxZoomFactor", 22)
    sim:RunOption("resetBtn"); sim:Advance(3)
    local db = sim:Profile()
    Check(db.autoCombatZoom == false, label .. ": profile reset restores defaults")
    Check(near(sim:CapYards(), db.maxZoomFactor, 0.2), label .. ": cap follows reset profile",
        ("cap=%.2f db=%.2f"):format(sim:CapYards(), db.maxZoomFactor))
    sim.world.spec = 2
    sim:Fire("ACTIVE_TALENT_GROUP_CHANGED", 2, 1)
    if sim.modern then sim:Fire("ACTIVE_PLAYER_SPECIALIZATION_CHANGED") end
    sim:Advance(4)
    SettledInvariants(sim, label)
end)

-- Profile per specialization: every client's own way of changing spec.
-- Mists picks another specialization within a talent group with only
-- PLAYER_SPECIALIZATION_CHANGED; the others swap talent groups.
Scenario("profile per specialization follows the client's events", function(sim, label)
    local database = sim.ns.Database
    local db = database.db
    db:SetProfile("Spec2"); db:SetProfile("Default"); sim:Advance(1)
    local store = database:GetSpecProfileStore(true)
    Check(store ~= nil, label .. ": per-character store")
    store.enabled = true
    store[1], store[2] = "Default", "Spec2"
    local fl = sim.flavorKey
    local ways = (fl == "retail" or fl == "mists") and { "group", "spec" } or { "group" }
    for _, how in ipairs(ways) do
        sim:ChangeSpec(2, how); sim:Advance(1)
        Check(db:GetCurrentProfile() == "Spec2", label .. ": " .. how .. " change switches the profile",
            "profile=" .. tostring(db:GetCurrentProfile()))
        sim:ChangeSpec(1, how); sim:Advance(1)
        Check(db:GetCurrentProfile() == "Default", label .. ": " .. how .. " change switches it back",
            "profile=" .. tostring(db:GetCurrentProfile()))
    end
    SettledInvariants(sim, label)
end)

-- Housing is a Retail system; the API exists on every engine.
Scenario("house distance only where houses exist", function(sim, label)
    local F = sim.ns.Functions
    local retail = sim.flavorKey == "retail"
    Check(F:SupportsHousing() == retail, label .. ": housing supported only on Retail", tostring(F:SupportsHousing()))
    local opt = sim:FindOption("houseZoom")
    if opt and type(opt.node.hidden) == "function" then
        Check(opt.node.hidden() == not retail, label .. ": house options shown only on Retail")
    end
    sim:SetOption("autoCombatZoom", true)
    sim:SetOption("houseZoom", true)
    sim:SetOption("houseZoomFactor", 10)
    sim:Advance(3)
    local before = sim:Zoom()
    sim.world.insideHouse = true
    sim:Advance(3)
    if retail then
        Check(near(sim:Zoom(), 10, 0.6), label .. ": house distance inside a house", ("zoom=%.2f"):format(sim:Zoom()))
    else
        Check(near(sim:Zoom(), before, 0.6), label .. ": an inert housing API does not move the camera",
            ("zoom=%.2f before=%.2f"):format(sim:Zoom(), before))
    end
    sim.world.insideHouse = false
    sim:Advance(5)
    SettledInvariants(sim, label)
end)

local function RunScenarios()
    Suite("scenarios", "Сценарії взаємодії з грою (усі клієнти × синхронна/відкладена доставка CVAR_UPDATE)")
    for _, sc in ipairs(scenarios) do
        for _, fl in ipairs(Emu.FLAVOR_ORDER) do
            for _, mode in ipairs(DELIVERY) do
                local label = ("[%s] %s/%s"):format(sc.name, fl, mode)
                local ok, err = pcall(function()
                    local sim = NewSim(fl, { cvarDelivery = mode, restricted = Emu.FLAVORS[fl].modern })
                    sc.fn(sim, label)
                end)
                Check(ok, label .. ": scenario ran to completion", err)
            end
        end
    end
end

-- =====================================================================
-- compatibility with what the client and the packaged libraries really do
-- =====================================================================
local compatCases = {}
local function CompatCase(name, fn) compatCases[#compatCases + 1] = { name = name, fn = fn } end

-- The client's own accessibility checkbox turned on while the shoulder camera
-- holds these CVars at 0: a late CVAR_UPDATE of the guard's own 0 must not be
-- taken for the player's wish.
CompatCase("blocked motion settings come back after the shoulder camera", function(fl, mode, label)
    if Emu.FLAVORS[fl].forever then return end -- the shoulder follows the gamepad mode there
    for _, name in ipairs({ "CameraKeepCharacterCentered", "CameraReduceUnexpectedMovement" }) do
        local sim = NewSim(fl, { cvarDelivery = mode, cvars = { [name] = "1" } })
        sim:Advance(1)
        sim:Slash("shoulder toggle"); sim:Advance(2)
        Check(sim:GetCVarNumber(name) == 0, label .. ": " .. name .. " cleared for the shoulder camera")
        sim:Slash("shoulder toggle"); sim:Advance(2)
        Check(sim:GetCVarNumber(name) == 1, label .. ": " .. name .. " restored", tostring(sim:GetCVarNumber(name)))
        CheckClean(sim, label)
    end
end)

CompatCase("profiles of older versions migrate under AceDB", function(fl, mode, label)
    for _, ace in ipairs({ true, false }) do
        local l = label .. (ace and " AceDB" or " built-in")
        local function saved(profile)
            return { profileKeys = { ["Tester - Realm"] = "Tester - Realm" }, profiles = { ["Tester - Realm"] = profile } }
        end
        local sim = NewSim(fl, { cvarDelivery = mode, aceDB = ace, savedVariables = saved({
            partyCombatZoomFactor = 21, partyCombatPreset = "close", partyCombatReturnDelay = 3,
            pvpCombatZoomFactor = 17 }) })
        local db = sim:Profile()
        Check(db.dungeonCombatZoomFactor == 21 and db.dungeonCombatPreset == "close" and db.dungeonCombatReturnDelay == 3,
            l .. ": dungeon settings taken from the old group ones",
            ("%s %s %s"):format(tostring(db.dungeonCombatZoomFactor), tostring(db.dungeonCombatPreset), tostring(db.dungeonCombatReturnDelay)))
        Check(db.arenaCombatZoomFactor == 17 and db.battlegroundCombatZoomFactor == 17, l .. ": PvP distances migrated",
            tostring(db.arenaCombatZoomFactor))
        -- The migration runs once: later choices, defaults included, win.
        db.dungeonCombatZoomFactor, db.dungeonCombatPreset = sim.maxYards, "manual"
        local sim2 = NewSim(fl, { cvarDelivery = mode, aceDB = ace, savedVariables = sim:Logout() })
        db = sim2:Profile()
        Check(db.dungeonCombatZoomFactor == sim.maxYards and db.dungeonCombatPreset == "manual", l .. ": later choices survive the next login")
        Check(db.arenaCombatZoomFactor == 17, l .. ": migrated value is saved", tostring(db.arenaCombatZoomFactor))
        CheckClean(sim, l); CheckClean(sim2, l .. " relog")
        -- The oldest split: one distance for every group, raids included.
        db = NewSim(fl, { cvarDelivery = mode, aceDB = ace, savedVariables = saved({ groupCombatZoomFactor = 26 }) }):Profile()
        Check(db.raidCombatZoomFactor == 26 and db.dungeonCombatZoomFactor == 26 and db.worldCombatZoomFactor == sim.maxYards,
            l .. ": single group distance", tostring(db.raidCombatZoomFactor))
    end
end)

CompatCase("a new character keeps the player's game settings", function(fl, mode, label)
    local mine = { cameraYawMoveSpeed = 230, cameraPitchMoveSpeed = 115, CameraReduceUnexpectedMovement = 1,
        occludedSilhouettePlayer = 1, cameraIndirectOffset = 3 }
    for _, ace in ipairs({ true, false }) do
        local sim = NewSim(fl, { cvarDelivery = mode, aceDB = ace, cvars = mine })
        for name, value in pairs(mine) do
            Check(near(sim:GetCVarNumber(name), value, 0.01), ("%s: first install leaves %s alone"):format(label, name),
                tostring(sim:GetCVarNumber(name)))
        end
        -- From then on the profile decides, e.g. after Config.wtf was lost.
        local sim2 = NewSim(fl, { cvarDelivery = mode, aceDB = ace, savedVariables = sim:Logout() })
        Check(near(sim2:GetCVarNumber("cameraYawMoveSpeed"), 230, 0.01), label .. ": the adopted value is saved")
        CheckClean(sim, label); CheckClean(sim2, label)
    end
end)

CompatCase("settings round trip with AceDB", function(fl, mode, label)
    local sim = NewSim(fl, { cvarDelivery = mode, aceDB = true })
    Check(not sim.ns.Database.usingFallbackDB, label .. ": AceDB in use")
    sim:SetOption("maxZoomFactor", 24); sim:SetOption("autoCombatZoom", true); sim:SetOption("ctxSlider_world", 28)
    sim.ns.Database.db:SetProfile("Other"); sim:Advance(1)
    Check(sim:Profile().maxZoomFactor == sim.maxYards, label .. ": new profile starts from defaults")
    sim.ns.Database.db:SetProfile("Tester - Realm"); sim:Advance(1)
    local sim2 = NewSim(fl, { cvarDelivery = mode, aceDB = true, savedVariables = sim:Logout() })
    local db = sim2:Profile()
    Check(db.maxZoomFactor == 24 and db.autoCombatZoom and db.worldCombatZoomFactor == 28, label .. ": values persist")
    sim2:RunOption("resetBtn"); sim2:Advance(2)
    Check(sim2:Profile().maxZoomFactor == sim2.maxYards, label .. ": reset restores defaults")
    SettledInvariants(sim2, label)
end)

CompatCase("the player's gamepad movement angle survives logout", function(fl, mode, label)
    for _, settings in ipairs({ true, false }) do
        local sim = NewSim(fl, { cvarDelivery = mode, noGamepadSettings = not settings,
            cvars = { GamePadFaceMovementMaxAngle = "60", GamePadFaceMovementMaxAngleCombat = "90" } })
        sim:Logout()
        Check(sim:GetCVarNumber("GamePadFaceMovementMaxAngle") == 60 and sim:GetCVarNumber("GamePadFaceMovementMaxAngleCombat") == 90,
            label .. ": values the addon never changed are left alone", tostring(sim:GetCVarNumber("GamePadFaceMovementMaxAngle")))
    end
end)

CompatCase("Forever gamepad mode follows Enable Gamepad UI", function(fl, mode, label)
    if not Emu.FLAVORS[fl].forever then return end
    local sim = NewSim(fl, { cvarDelivery = mode })
    local pad = sim.ns.GamePad
    Check(pad:GetUICVarName() == "InputDeviceInterfaceStyle", label .. ": master switch found", tostring(pad:GetUICVarName()))
    -- A controller alone (GamePadEnable) is not the gamepad interface.
    sim:ExternalSetCVar("GamePadEnable", 1); sim:Advance(1)
    Check(not pad:IsActive(), label .. ": inactive with the keyboard interface")
    sim:Profile().gamePadAutoOpenConfig = false
    sim:ExternalSetCVar("InputDeviceInterfaceStyle", 1); sim:Advance(1)
    Check(pad:IsActive(), label .. ": active with the gamepad interface")
    sim:SetOption("gamePadEnableShoulderOutOfCombat", true); sim:SetOption("gamePadEnableShoulderInCombat", true); sim:Advance(1)
    Check((sim:GetCVarNumber("test_cameraOverShoulder") or 0) ~= 0, label .. ": shoulder camera runs")
    -- The game pins this one with a temporary value; the saved one stays.
    local centered = sim.cvars.CameraKeepCharacterCentered
    Check(sim:GetCVarNumber("CameraKeepCharacterCentered") == 0 and centered.value == "1", label .. ": only the temporary value is replaced",
        tostring(centered.temp) .. " / " .. tostring(centered.value))
    sim:ExternalSetCVar("InputDeviceInterfaceStyle", 0); sim:Advance(1)
    Check(sim:GetCVarNumber("CameraKeepCharacterCentered") == 1, label .. ": the player's centering is back")
    Check(not pad:IsActive() and sim:GetCVarNumber("test_cameraOverShoulder") == 0, label .. ": all off again")
    CheckClean(sim, label)
end)

-- Public test builds, and Forever picking the Mainline TOC (Blizzard's own
-- addons have no _Camelot.toc there).
CompatCase("test builds and alternative TOC files", function(fl, mode, label)
    local variants = ({
        retail = { { version = "12.2.0", interface = 120200 } },
        forever = { { version = "1.60.2", interface = 16002 }, { toc = "Max_Camera_Distance_Mainline.toc" },
            { version = "1.60.2", interface = 16002, toc = "Max_Camera_Distance.toc" } },
    })[fl] or { { toc = "Max_Camera_Distance_Classic.toc" } }
    for _, client in ipairs(variants) do
        local l = ("%s %s %s"):format(label, client.version or "", client.toc or "")
        local sim = NewSim(fl, { cvarDelivery = mode, client = client, restricted = Emu.FLAVORS[fl].modern })
        local C = sim.ns.Compat
        Check((C.IS_FOREVER and true or false) == (fl == "forever") and (C.IS_RETAIL and true or false) == (fl == "retail"), l .. ": product recognised", C.CLIENT_TAG)
        local toc = Emu.ReadFile(ROOT .. "/" .. sim.flavor.toc):match("## Interface: ([^\r\n]+)")
        Check((", " .. toc .. ","):find(", " .. sim.flavor.interface .. ",", 1, true) ~= nil, l .. ": not out of date", toc)
        Check((C.GetRegionSupport().interfaceStatus or ""):find("^official") ~= nil, l .. ": build is listed", C.GetRegionSupport().status)
        sim:SetOption("autoCombatZoom", true); sim:SetOption("ctxSlider_world", 30); sim:SetOption("combatMinZoom", 15); sim:Advance(2)
        sim:EnterCombat(); sim:Advance(3)
        Check(near(sim:Zoom(), 30, 0.3), l .. ": combat zoom works")
        sim:LeaveCombat(); sim:Advance(8); SettledInvariants(sim, l)
    end
end)

CompatCase("the cap saved by the last session is not a new Max Distance", function(fl, mode, label)
    local saved = NewSim(fl, { cvarDelivery = mode })
    saved:SetOption("maxZoomFactor", 32)
    local sim = Emu.New({ flavor = fl, cvarDelivery = mode, savedVariables = saved:Logout() })
    local fire = sim.Fire
    sim.Fire = function(self, event, ...)
        -- The client reports its saved CVars while loading.
        if event == "VARIABLES_LOADED" or event == "PLAYER_LOGIN" then fire(self, "CVAR_UPDATE", "cameraDistanceMaxZoomFactor", tostring(10 / self.ratio)) end
        fire(self, event, ...)
    end
    sim:Login()
    Check(near(sim:Profile().maxZoomFactor, 32, 0.1), label .. ": Max Distance kept", tostring(sim:Profile().maxZoomFactor))
    sim:ExternalSetCVar("cameraDistanceMaxZoomFactor", 1.2); sim:Advance(1)
    Check(near(sim:Profile().maxZoomFactor, 1.2 * sim.ratio, 0.1), label .. ": a later change in the game is adopted")
    SettledInvariants(sim, label)
end)

CompatCase("an addon insisting on its own value does not start a write war", function(fl, mode, label)
    for name, want in pairs({ cameraYawMoveSpeed = 230, cameraIndirectOffset = 2, occludedSilhouettePlayer = 1,
        cameraDistanceMaxZoomFactor = 1.5, CameraKeepCharacterCentered = 1, CameraReduceUnexpectedMovement = 1,
        test_cameraOverShoulder = 2 }) do
        local sim = NewSim(fl, { cvarDelivery = mode })
        local db, l = sim:Profile(), label .. " " .. name
        db.autoCombatZoom, db.smartZoomLimitsMaxDistance = true, true
        db.actionCamShoulderInCombat, db.actionCamShoulderOutOfCombat = true, true
        sim.ns.Functions:AdjustCamera(true); sim:Advance(2)
        local rival = sim.env.CreateFrame("Frame")
        rival:RegisterEvent("CVAR_UPDATE")
        rival:SetScript("OnEvent", function(_, _, cvar, value)
            if cvar == name and math.abs((tonumber(value) or 0) - want) > 0.001 then sim.env.C_CVar.SetCVar(name, want) end
        end)
        local before = #sim.writes
        sim:ExternalSetCVar(name, want); sim:Advance(20)
        Check(#sim.writes - before < 80, l .. ": writes stop", tostring(#sim.writes - before) .. " in 20 s")
        CheckClean(sim, l)
    end
end)

CompatCase("a change in the game's own options is kept", function(fl, mode, label)
    local sim = NewSim(fl, { cvarDelivery = mode })
    -- Blizzard's Mouse Look Speed slider writes both.
    sim:ExternalSetCVar("cameraYawMoveSpeed", 240); sim:ExternalSetCVar("cameraPitchMoveSpeed", 120)
    sim:ExternalSetCVar("occludedSilhouettePlayer", 1); sim:Advance(1)
    sim:EnterCombat(); sim:Advance(1); sim:LeaveCombat(); sim:EnterInstance("party", 1); sim:Advance(2)
    Check(sim:GetCVarNumber("cameraYawMoveSpeed") == 240 and sim:GetCVarNumber("cameraPitchMoveSpeed") == 120
        and sim:GetCVarNumber("occludedSilhouettePlayer") == 1, label .. ": not reverted", tostring(sim:GetCVarNumber("cameraYawMoveSpeed")))
    local sim2 = NewSim(fl, { cvarDelivery = mode, savedVariables = sim:Logout() })
    Check(sim2:GetCVarNumber("cameraYawMoveSpeed") == 240, label .. ": and saved")
    CheckClean(sim, label)
end)

CompatCase("the gamepad interface leaves the motion option alone", function(fl, mode, label)
    if not Emu.FLAVORS[fl].modern then return end
    local sim = NewSim(fl, { cvarDelivery = mode })
    sim:SetOption("reduceMovement", true); sim:Advance(1)
    sim:ExternalSetCVar("InputDeviceInterfaceStyle", 1); sim:Advance(2)
    sim:EnterCombat(); sim:Advance(1); sim:LeaveCombat(); sim:Advance(1)
    Check(sim:Profile().reduceUnexpectedMovement == true, label .. ": option kept in gamepad mode")
    sim:ExternalSetCVar("InputDeviceInterfaceStyle", 0); sim:Advance(2)
    Check(sim:Profile().reduceUnexpectedMovement == true and sim:GetCVarNumber("CameraReduceUnexpectedMovement") == 1,
        label .. ": and effective again afterwards")
    CheckClean(sim, label)
end)

CompatCase("the camera never jumps at 12 or 200 frames per second", function(fl, mode, label)
    for _, fps in ipairs({ 12, 200 }) do
        for _, pause in ipairs({ 0.2, 0.35, 0.4, 0.45 }) do
            local sim = NewSim(fl, { cvarDelivery = mode, frameTime = 1 / fps })
            local db, l = sim:Profile(), ("%s %d fps %.2f s"):format(label, fps, pause)
            db.autoCombatZoom, db.smartZoomLimitsMaxDistance, db.minZoomFactor, db.worldCombatZoomFactor = true, true, 15, 30
            sim.ns.Functions:AdjustCamera(true); sim:Advance(4)
            sim:EnterCombat(); sim:Advance(3); sim:LeaveCombat()
            local last, worst = sim:Zoom(), 0
            sim.onStep = function(s, dt) worst = math.max(worst, math.abs(s:Zoom() - last) - 50 * dt); last = s:Zoom() end
            sim:Advance(pause); sim:Fire("LOADING_SCREEN_DISABLED"); sim:Advance(5)
            Check(worst < 0.05 and near(sim:Zoom(), 15, 0.3), l .. ": smooth return", ("jump %.1f, zoom %.1f"):format(worst, sim:Zoom()))
            CheckClean(sim, l)
        end
    end
end)

CompatCase("title bar: close button and language menu", function(fl, mode, label)
    local sim = NewSim(fl, { cvarDelivery = mode })
    sim:Slash("config"); sim:Advance(0.3)
    local ui = sim.ns.SettingsWindow
    ui.languageButton:Click(); sim:Advance(0.1)
    Check(ui.choices and ui.choices:IsShown(), label .. ": language list opens")
    for _, b in ipairs(ui.choices.buttons) do if b:IsShown() and b.choiceKey == "deDE" then b:Click() break end end
    sim:Advance(0.3)
    Check(sim.ns.Locale:GetActiveLocale() == "deDE" and ui.languageButton.text:GetText() == "Deutsch", label .. ": language applied at once",
        ui.languageButton.text:GetText())
    Check(not ui.choices:IsShown(), label .. ": list closes")
    -- Every state names its distance, never a raw profile key.
    sim:SetOption("autoCombatZoom", true); sim:SetOption("indoorZoom", true); sim:SetIndoors(true); sim:Advance(1)
    Check(not sim.ns.Config:BuildCameraSummaryText():find("ZoomFactor"), label .. ": summary is readable", sim.ns.Config:BuildCameraSummaryText())
    ui.closeButton:Click(); sim:Advance(0.1)
    Check(not ui.window:IsShown(), label .. ": X closes the window")
    sim:SetIndoors(false); sim:Advance(8); SettledInvariants(sim, label)
end)

CompatCase("every slider can hold its default", function(fl, mode, label)
    local sim = NewSim(fl, { cvarDelivery = mode })
    sim:FindOption("maxZoomFactor")
    local bad = {}
    local function walk(group)
        for key, o in pairs(group.args or {}) do
            -- The Normal Distance starts at the client's own 28.5 yards.
            if o.type == "range" and key ~= "combatMinZoom" then
                local ok, value = pcall(o.get, { key })
                local steps = ok and type(value) == "number" and (value - o.min) / o.step
                if steps and (math.abs(steps - math.floor(steps + 0.5)) > 0.001 or value < o.min or value > o.max) then
                    bad[#bad + 1] = ("%s=%s (min %s step %s)"):format(key, value, o.min, o.step)
                end
            end
            walk(o)
        end
    end
    walk(sim.ns.Config.options)
    table.sort(bad)
    Check(#bad == 0, label .. ": defaults lie on the slider's steps", table.concat(bad, "; "))
end)

CompatCase("controls of the game's Gamepad page are left to it", function(fl, mode, label)
    if not Emu.FLAVORS[fl].forever then return end
    local sim = NewSim(fl, { cvarDelivery = mode, cvars = { InputDeviceInterfaceStyle = "1", GamePadCameraYawSpeed = "2.5" } })
    local pad = sim.ns.GamePad
    for _, name in ipairs({ "GamePadCameraYawSpeed", "GamePadCameraPitchSpeed", "GamePadFaceMovementMaxAngle",
        "GamePadFaceMovementMaxAngleCombat" }) do
        Check(pad:IsExposedInGameUI(name) and not pad:CanManage(name), label .. ": " .. name .. " belongs to the game")
    end
    Check(pad:CanManage("GamePadCursorPushCamera"), label .. ": a CVar without a control stays manageable")
    sim:Profile().gamePadManageCameraSpeed = true
    sim:Slash("gamepad"); sim:Advance(1)
    Check(sim:GetCVarNumber("GamePadCameraYawSpeed") == 2.5, label .. ": the player's speed is not overwritten",
        tostring(sim:GetCVarNumber("GamePadCameraYawSpeed")))
    CheckClean(sim, label)
end)

-- Only builds without that page still let the addon relax the angles.
CompatCase("relaxed gamepad face movement is undone", function(fl, mode, label)
    if not Emu.FLAVORS[fl].forever then return end
    local sim = NewSim(fl, { cvarDelivery = mode, noGamepadSettings = true,
        cvars = { InputDeviceInterfaceStyle = "1", GamePadFaceMovementMaxAngle = "60" } })
    sim:SetOption("gamePadRelaxFaceMovement", true)
    sim:SetOption("gamePadEnableShoulderOutOfCombat", true); sim:SetOption("gamePadEnableShoulderInCombat", true); sim:Advance(1)
    Check(sim:GetCVarNumber("GamePadFaceMovementMaxAngle") == 180, label .. ": relaxed with the shoulder camera")
    sim:SetOption("gamePadEnableShoulderOutOfCombat", false); sim:SetOption("gamePadEnableShoulderInCombat", false); sim:Advance(1)
    Check(sim:GetCVarNumber("GamePadFaceMovementMaxAngle") == 60, label .. ": the player's angle is back",
        tostring(sim:GetCVarNumber("GamePadFaceMovementMaxAngle")))
    CheckClean(sim, label)
end)

CompatCase("resetting a page releases the client settings it managed", function(fl, mode, label)
    if not Emu.FLAVORS[fl].forever then return end
    local sim = NewSim(fl, { cvarDelivery = mode, cvars = { InputDeviceInterfaceStyle = "1" } })
    sim:SetOption("gamePadAdvancedOverride", true); sim:SetOption("gamePadTankTurnSpeed", 90)
    sim:SetOption("foreverGroundEffectsOverride", true); sim:SetOption("groundEffectDensity", 200); sim:Advance(1)
    Check(sim:GetCVarNumber("GamePadTankTurnSpeed") == 90 and sim:GetCVarNumber("groundEffectDensity") == 200, label .. ": managed")
    sim.ns.Config:ResetPage("gamePadSettings"); sim.ns.Config:ResetPage("foreverGraphics"); sim:Advance(1)
    Check(sim:GetCVarNumber("GamePadTankTurnSpeed") == 0, label .. ": gamepad CVar back at its default",
        tostring(sim:GetCVarNumber("GamePadTankTurnSpeed")))
    Check(sim:GetCVarNumber("groundEffectDensity") == 16, label .. ": ground effects back at their default",
        tostring(sim:GetCVarNumber("groundEffectDensity")))
    CheckClean(sim, label)
end)

CompatCase("AFK mode never interrupts crafting", function(fl, mode, label)
    for _, window in ipairs(Emu.FLAVORS[fl].modern and { "ProfessionsFrame" } or { "TradeSkillFrame", "CraftFrame" }) do
        local sim = NewSim(fl, { cvarDelivery = mode })
        sim:SetOption("enableAFK", true); sim:SetOption("afkDelay", 1)
        sim:OpenProfession(window, 20); sim:SetAFK(true); sim:Advance(4)
        Check(sim.world.crafting == 20 and not sim.ns.Functions:IsAfkModeActive(), label .. ": " .. window .. " keeps its queue",
            tostring(sim.world.crafting))
        if sim.modern then
            -- The queue goes on with the window closed.
            sim.env[window]._shown = false; sim:Fire("PLAYER_FLAGS_CHANGED", "player"); sim:Advance(4)
            Check(not sim.ns.Functions:IsAfkModeActive(), label .. ": queue without its window")
        end
        sim.world.crafting = 0
        sim.env[window]:Hide(); sim:Fire("PLAYER_FLAGS_CHANGED", "player"); sim:Advance(4)
        Check(sim.ns.Functions:IsAfkModeActive(), label .. ": AFK mode starts once crafting is over")
        sim:SetAFK(false); sim:Advance(6)
        SettledInvariants(sim, label)
    end
end)

CompatCase("wheel during a return delay a peek interrupted", function(fl, mode, label)
    local sim = NewSim(fl, { cvarDelivery = mode, restricted = Emu.FLAVORS[fl].modern })
    sim:SetOption("autoCombatZoom", true); sim:SetOption("combatMinZoom", 15)
    sim:SetOption("ctxSlider_world", 30); sim:SetOption("ctxDelay_world", 5); sim:Advance(3)
    sim:EnterCombat(); sim:Advance(3); sim:LeaveCombat(); sim:Advance(0.5)
    sim:Slash("peek down"); sim:Advance(1); sim:Slash("peek up"); sim:Advance(1)
    sim:Wheel(-5); sim:Advance(1)
    local chosen = sim:Zoom()
    sim:Advance(8)
    Check(near(sim:Zoom(), chosen, 0.3), label .. ": the player's zoom stays", ("%.1f -> %.1f"):format(chosen, sim:Zoom()))
    SettledInvariants(sim, label)
end)

CompatCase("reactive zoom treats the client's rounding residue as first person", function(fl, mode, label)
    local sim = NewSim(fl, { cvarDelivery = mode })
    sim:SetOption("reactiveZoom", true)
    sim.camera.zoom = 3e-15
    sim:Wheel(1); sim:Advance(1)
    Check(near(sim:Zoom(), 0.05, 0.01), label .. ": leaves first person like the client", ("%.3f"):format(sim:Zoom()))
    sim.camera.zoom = 3e-15
    sim.env.CameraZoomIn(1)
    Check(sim.ns.ReactiveZoom:GetStatus().target == nil, label .. ": nothing to animate at the near end")
    sim:Advance(1); SettledInvariants(sim, label)
end)

CompatCase("aura refreshes cost no camera work, real changes do", function(fl, mode, label)
    local sim = NewSim(fl, { cvarDelivery = mode, restricted = Emu.FLAVORS[fl].modern })
    sim:SetOption("autoMountZoom", true); sim:SetOption("mountZoomFactor", 33); sim:Advance(6)
    local perf = sim.ns.Functions.perf
    local before = perf.counts.cameraPasses or 0
    for _ = 1, 30 do
        sim:Fire("UNIT_AURA", "player", { isFullUpdate = false, updatedAuraInstanceIDs = { 7 } }); sim:Advance(0.2)
    end
    Check((perf.counts.cameraPasses or 0) == before, label .. ": duration refreshes are ignored",
        tostring((perf.counts.cameraPasses or 0) - before))
    -- The travel form aura appears and goes.
    sim.world.auras[783] = true
    sim:Fire("UNIT_AURA", "player", { isFullUpdate = false, addedAuras = { { spellId = 783 } } }); sim:Advance(4)
    Check(near(sim:Zoom(), 33, 0.5), label .. ": a new aura counts", ("%.1f"):format(sim:Zoom()))
    sim.world.auras[783] = nil
    local payload = { isFullUpdate = false, removedAuraInstanceIDs = { 7 } }
    if sim.modern then payload = Emu.Secret(payload) end
    sim:Fire("UNIT_AURA", "player", payload); sim:Advance(6)
    Check(not near(sim:Zoom(), 33, 0.5), label .. ": a removed aura counts, also with a secret payload", ("%.1f"):format(sim:Zoom()))
    SettledInvariants(sim, label)
end)

CompatCase("settings search ignores letter case in every language", function(fl, mode, label)
    if mode ~= "sync" then return end
    for _, case in ipairs({ { "deDE", "ü", "Ü" }, { "frFR", "é", "É" }, { "ukUA", "камера", "КАМЕРА" } }) do
        local sim = NewSim(fl, { locale = case[1] })
        sim:Slash("config"); sim:Advance(0.2)
        local ui = sim.ns.SettingsWindow
        local a, b = #ui:CollectRows("overview", case[2]), #ui:CollectRows("overview", case[3])
        Check(a > 0 and a == b, ("%s %s: %s = %s"):format(label, case[1], case[2], case[3]), a .. " vs " .. b)
    end
end)

local function RunCompat()
    Suite("compat", "Сумісність із клієнтом і бібліотеками пакета (AceDB, Gamepad UI, професії, відлуння CVar)")
    for _, case in ipairs(compatCases) do
        for _, fl in ipairs(Emu.FLAVOR_ORDER) do
            for _, mode in ipairs(DELIVERY) do
                local label = ("[%s] %s/%s"):format(case.name, fl, mode)
                local ok, err = pcall(case.fn, fl, mode, label)
                Check(ok, label .. ": ran to completion", err)
            end
        end
    end
end

-- =====================================================================
-- settings window geometry: every page, language, client and layout
-- =====================================================================
local Layout = require("layout")
local function LayoutProblems(layout, ui)
    local found, seen = {}, {}
    local function report(kind, f, detail)
        local text = tostring(f._text or f._type):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):sub(1, 60)
        local key = kind .. text
        if not seen[key] then seen[key] = true; found[#found + 1] = ("%s: %q %s"):format(kind, text, detail or "") end
    end
    local texts = {}
    for _, item in ipairs(layout:Collect(ui.window)) do
        local f, r = item.f, item.rect
        if item.kind == "text" and (f._text or "") ~= "" and not r.unplaced then
            local size, widest = layout:FontSize(f), 0
            for _, line in ipairs((layout:Lines(f))) do widest = math.max(widest, Layout.TextWidth(line, size)) end
            if widest > r.r - r.l + 0.5 then report("wider than its column", f, ("%.0f > %.0f"):format(widest, r.r - r.l)) end
            local p = layout:Rect(f._parent)
            local height = layout:TextHeight(f)
            local top = f._args.SetJustifyV and f._args.SetJustifyV[1] == "TOP" and r.t or (r.t + r.b - height) / 2
            if r.l < p.l - 0.5 or r.r > p.r + 0.5 then report("sticks out sideways", f, ("%.0f..%.0f of %.0f..%.0f"):format(r.l, r.r, p.l, p.r)) end
            if top < p.t - 0.5 or top + height > p.b + 0.5 then
                report("sticks out vertically", f, ("%.0f..%.0f of %.0f..%.0f"):format(top, top + height, p.t, p.b))
            end
            texts[f._parent] = texts[f._parent] or {}
            local list = texts[f._parent]
            local mine = { f = f, l = r.l, r = math.min(r.r, r.l + widest), t = top, b = top + height }
            if f._args.SetJustifyH and f._args.SetJustifyH[1] ~= "LEFT" then mine.l, mine.r = r.r - widest, r.r end
            for _, o in ipairs(list) do
                if mine.l < o.r - 1 and o.l < mine.r - 1 and mine.t < o.b - 1 and o.t < mine.b - 1 then
                    report("overlaps another text", f, ("%q"):format(tostring(o.f._text):sub(1, 40)))
                end
            end
            -- A title must not run under the row's own control.
            for c in pairs(f._parent._children) do
                if c._shown and (c._type == "Slider" or c._type == "EditBox" or c._type == "CheckButton" or c._args.SetBackdrop) then
                    local q = layout:Rect(c)
                    if mine.l < q.r - 1 and q.l < mine.r - 1 and mine.t < q.b - 1 and q.t < mine.b - 1 then
                        report("runs under a control", f, c._type)
                    end
                end
            end
            list[#list + 1] = mine
        end
    end
    for _, text in ipairs(layout:Ambiguities(ui.window)) do
        if not seen[text] then seen[text] = true; found[#found + 1] = text end
    end
    return found
end

local function RunLayout()
    Suite("layout", "Верстка вікна налаштувань: кожна сторінка × мова × клієнт × окреме вікно й панель гри")
    -- Characters the game's Latin and Cyrillic fonts draw as an empty box.
    for _, file in ipairs({ "Config.lua", "Functions.lua", "SettingsWindow.lua", "locale/enUS.lua", "locale/ukUA.lua", "locale/deDE.lua", "locale/frFR.lua" }) do
        local code = Static.StripComments and Emu.ReadFile(ROOT .. "/" .. file):gsub("%-%-[^\n]*", "")
        Check(not code:find("\194\183"), file .. ": no middle dot (missing in the game's fonts)")
    end
    for _, fl in ipairs(Emu.FLAVOR_ORDER) do
        for _, language in ipairs({ "enUS", "ukUA", "deDE", "frFR", "zhCN" }) do
            for _, mode in ipairs({ "standalone", "embedded" }) do
                local sim = Emu.New({ flavor = fl, locale = language, cvars = { InputDeviceInterfaceStyle = "1" } })
                local layout = Layout.New(sim, mode == "embedded" and 680 or 1365, mode == "embedded" and 580 or 768)
                sim:Login({ settle = 1 })
                local db = sim:Profile()
                db.autoCombatZoom, db.autoMountZoom, db.normalZoomPreset, db.mountZoomPreset = true, true, "balanced", "far"
                db.dungeonCombatPreset, db.manualMaxPreset = "close", "client_default"
                local ui = sim.ns.SettingsWindow
                if mode == "embedded" then sim.env.Settings.OpenToCategory(1) else sim:Slash("config") end
                sim:Advance(0.2)
                Check(ui.navChild:GetHeight() <= ui.nav:GetHeight(), ("%s/%s/%s: the whole menu is visible"):format(fl, language, mode),
                    ("%d > %d"):format(ui.navChild:GetHeight(), ui.nav:GetHeight()))
                for _, page in ipairs(ui.pages) do
                    ui:SelectPage(page.key); sim:Advance(1.1)
                    local problems, guard = {}, 0
                    repeat -- a whole page, screen by screen
                        for _, text in ipairs(LayoutProblems(layout, ui)) do problems[#problems + 1] = text end
                        local at = ui.scroll:GetVerticalScroll()
                        ui.scroll:SetVerticalScroll(math.min(at + ui.scroll:GetHeight() * 0.9, ui.scroll:GetVerticalScrollRange()))
                        guard = guard + 1
                    until ui.scroll:GetVerticalScroll() <= at + 0.5 or guard > 30
                    Check(#problems == 0, ("%s/%s/%s: page %s"):format(fl, language, mode, page.key),
                        table.concat(problems, "\n", 1, math.min(4, #problems)))
                end
                Check(#sim.errors == 0, ("%s/%s/%s: no Lua errors"):format(fl, language, mode), describeErrors(sim))
            end
        end
    end
end

-- =====================================================================
-- 4. random fuzzing of event/action sequences
-- =====================================================================
local ACTIONS = {
    function(sim) sim:EnterCombat() end,
    function(sim) sim:LeaveCombat() end,
    function(sim) sim:Mount(math.random(1, 3)) end,
    function(sim) sim:Dismount() end,
    function(sim) sim.world.flying = not sim.world.flying; sim:Fire("PLAYER_IS_GLIDING_CHANGED", sim.world.flying) end,
    function(sim) sim:SetAFK(not sim.world.afk) end,
    function(sim) sim:SetIndoors(not sim.world.indoors) end,
    function(sim) sim:SetResting(not sim.world.resting) end,
    function(sim) sim:Party(math.random(0, 4)) end,
    function(sim) sim:Raid(math.random(0, 25)) end,
    function(sim) if #sim.world.members > 0 then sim:MemberCombat(math.random(1, #sim.world.members), math.random() < 0.5) end end,
    function(sim) sim:EnterInstance(({ "party", "raid", "pvp", "arena", "scenario" })[math.random(1, 5)], math.random(1, 23)) end,
    function(sim) sim:LeaveInstance() end,
    function(sim) sim:Wheel(math.random(-4, 4)) end,
    function(sim) sim:Binding("MAXCAMDIST_PEEK", "down") end,
    function(sim) sim:Binding("MAXCAMDIST_PEEK", "up") end,
    function(sim) sim:Binding("MAXCAMDIST_TOGGLE_SHOULDER") end,
    function(sim) sim:Binding("MAXCAMDIST_NEXT_PRESET") end,
    function(sim) sim:Binding("MAXCAMDIST_TOGGLE_COMBAT_ZOOM") end,
    function(sim) sim:Binding("MAXCAMDIST_TOGGLE_MOUNT_ZOOM") end,
    function(sim)
        local v = math.random(5, sim.maxYards)
        sim:SetOption("maxZoomFactor", v)
        sim.expectedMax = sim:Profile().maxZoomFactor -- whatever the slider stored
    end,
    function(sim) sim:SetOption("ctxSlider_world", math.random(5, sim.maxYards)) end,
    function(sim) sim:SetOption("mountZoomFactor", math.random(5, sim.maxYards)) end,
    function(sim) sim:SetOption("reactiveZoom", math.random() < 0.5) end,
    function(sim) sim:SetOption("enableShoulderOutOfCombat", math.random() < 0.5) end,
    function(sim) sim:SetOption("enableAFK", math.random() < 0.5) end,
    function(sim) sim:SetOption("smartZoomLimitsMaxDistance", math.random() < 0.5) end,
    function(sim) sim:SetOption("zoomRestoreSetting", ({ "never", "adaptive", "always" })[math.random(1, 3)]) end,
    function(sim)
        local before = sim:Profile().maxZoomFactor
        sim:ExternalSetCVar("cameraDistanceMaxZoomFactor", math.random(10, 26) / 10)
        sim:Advance(0.1) -- let a deferred CVAR_UPDATE arrive
        -- An external change may legitimately become the new Max Distance; the
        -- addon's own temporary caps never may. Accept the value the event set.
        if sim:Profile().maxZoomFactor ~= before then sim.expectedMax = sim:Profile().maxZoomFactor end
    end,
    function(sim) sim:ExternalSetCVar("cameraZoomSpeed", 20) end,
    function(sim) sim:ExternalSetCVar("test_cameraOverShoulder", math.random(-2, 2)) end,
    function(sim) sim:ExternalSetCVar("CameraKeepCharacterCentered", math.random(0, 1)) end,
    -- A stray event the client can really send: a repeated SHOW for an open
    -- window, a HIDE for one that is already closed.
    function(sim)
        local open = sim.world.interactions[5] and true or false
        sim:Fire(open and "PLAYER_INTERACTION_MANAGER_FRAME_SHOW" or "PLAYER_INTERACTION_MANAGER_FRAME_HIDE", 5)
    end,
    function(sim) sim.world.dead = not sim.world.dead; sim:Fire(sim.world.dead and "PLAYER_DEAD" or "PLAYER_ALIVE") end,
    function(sim) sim.world.taxi = not sim.world.taxi; sim:Fire("PLAYER_CONTROL_LOST"); sim:Fire("PLAYER_CONTROL_GAINED") end,
    function(sim)
        local w = sim.env.MaxCameraDistanceSettingsWindow
        if w and w:IsShown() then w:Hide() else sim:Slash("config") end
    end,
    function(sim) sim:Fire("CVAR_UPDATE", "cameraView", "2") end,
    function(sim) sim:SetOption("interactionZoom", math.random() < 0.7) end,
    function(sim) sim:OpenInteraction(({ 3, 4, 5, 6, 8, 17, 21, 68 })[math.random(1, 8)]) end,
    function(sim)
        local open = {}
        for t in pairs(sim.world.interactions) do open[#open + 1] = t end
        if #open == 0 then return end
        local t = open[math.random(1, #open)]
        local r = math.random(1, 4)
        sim:CloseInteraction(t, ({ {}, { event = false }, { nilType = true }, { secret = true } })[r])
    end,
    function(sim) sim:Advance(math.random() * 4) end,
    -- Teleport, fishing, swimming and the barbershop.
    function(sim) sim:CastSpell(8690, math.random(5, 100) / 10, { endEvent = math.random() < 0.8 }) end,
    function(sim) sim:InterruptCast() end,
    function(sim) sim:StartChannel(7620, math.random(2, 21)) end,
    function(sim) sim:StopChannel({ event = math.random() < 0.8 }) end,
    function(sim) sim:SetSwimming(not sim.world.swimming) end,
    function(sim) sim:SetOption(({ "teleportZoom", "fishingZoom", "swimZoom" })[math.random(1, 3)], math.random() < 0.7) end,
    function(sim)
        if sim.world.barber then
            sim:CloseBarberShop({ event = math.random() < 0.85, exitZoom = math.random() < 0.3 and math.random(2, 20) or nil })
        else
            sim:OpenBarberShop()
        end
    end,
    function(sim) if sim.world.barber then sim:BarberPreview() end end,
}

local function RunFuzz()
    Suite("fuzz", "Фазинг: випадкові послідовності подій та дій гравця з перевіркою інваріантів")
    local runs = opts.quick and 3 or 12
    local steps = opts.quick and 60 or 160
    local baseSeed = opts.seed or 20261214
    for _, fl in ipairs(Emu.FLAVOR_ORDER) do
        for _, mode in ipairs(DELIVERY) do
            for r = 1, runs do
                local seed = baseSeed + r * 7919 + #fl * 131 + (mode == "sync" and 0 or 17)
                math.randomseed(seed)
                local label = ("%s/%s seed=%d"):format(fl, mode, seed)
                local ok, err = pcall(function()
                    local sim = NewSim(fl, { cvarDelivery = mode, restricted = Emu.FLAVORS[fl].modern and r % 2 == 0 })
                    sim.expectedMax = sim:Profile().maxZoomFactor
                    local trail = {}
                    for i = 1, steps do
                        local idx = math.random(1, #ACTIONS)
                        trail[#trail + 1] = idx
                        ACTIONS[idx](sim)
                        sim:Advance(math.random() * 0.5)
                        local db = sim:Profile()
                        if not near(db.maxZoomFactor, sim.expectedMax, 0.1) then
                            Check(false, label .. ": saved Max Distance changed only by the player (step " .. i .. ")",
                                ("db=%s expected=%s actions=%s"):format(tostring(db.maxZoomFactor), tostring(sim.expectedMax),
                                    table.concat(trail, ",")))
                            return
                        end
                        if #sim.errors > 0 or #sim.blocked > 0 then
                            Check(false, label .. ": clean after step " .. i,
                                "actions=" .. table.concat(trail, ",") .. "\n" .. describeErrors(sim) .. describeBlocked(sim))
                            return
                        end
                    end
                    -- the addon's view of NPC windows must match the client's
                    sim:Advance(1)
                    local clientOpen = false
                    for t in pairs(sim.world.interactions) do
                        if sim.ns.Functions:IsZoomInteractionType(t) then clientOpen = true end
                    end
                    Check(sim.ns.Functions:IsInteractionActive() == clientOpen, label .. ": NPC window state matches the client",
                        "addon=" .. tostring(sim.ns.Functions:IsInteractionActive()) .. " client=" .. tostring(clientOpen) .. " actions=" .. table.concat(trail, ","))
                    for t in pairs(sim.world.interactions) do sim:CloseInteraction(t, { event = math.random() < 0.5 }) end
                    -- settle: out of combat, not AFK, no keys held, window closed
                    sim:Binding("MAXCAMDIST_PEEK", "up")
                    sim:InterruptCast(); sim:StopChannel()
                    if sim.world.swimming then sim:SetSwimming(false) end
                    if sim.world.barber then sim:CloseBarberShop() end
                    if sim.world.inCombat then sim:LeaveCombat() end
                    if sim.world.afk then sim:SetAFK(false) end
                    local w = sim.env.MaxCameraDistanceSettingsWindow
                    if w then w:Hide() end
                    sim:Advance(20)
                    SettledInvariants(sim, label)
                    local F = sim.ns.Functions
                    Check(not F:IsBarberShopActive(), label .. ": addon knows the barbershop closed")
                    local st = sim.ns.CameraStateController:GetState()
                    Check(st ~= "teleport" and st ~= "fishing" and st ~= "swimming" and st ~= "interaction",
                        label .. ": no activity state left behind", tostring(st) .. " actions=" .. table.concat(trail, ","))
                    local saved = sim:Logout()
                    Check(near(sim:GetCVarNumber("cameraZoomSpeed"), 20, 0.001), label .. ": clean cameraZoomSpeed at logout")
                    local relog = NewSim(fl, { cvarDelivery = mode, savedVariables = saved })
                    CheckClean(relog, label .. " relog")
                end)
                Check(ok, label .. ": fuzz run completed", err)
            end
        end
    end
end

-- =====================================================================
-- main
-- =====================================================================
local started = os.clock()
local plan = {
    { "static", RunStatic }, { "modes", RunCameraModes }, { "load", RunLoad }, { "scenarios", RunScenarios }, { "compat", RunCompat }, { "layout", RunLayout },
    { "interactions", RunInteractions }, { "casts", RunCasts }, { "barbershop", RunBarbershop }, { "transitions", RunTransitions }, { "fuzz", RunFuzz },
}
for _, step in ipairs(plan) do
    if not opts.only or opts.only == step[1] then
        print("== " .. step[1])
        step[2]()
        print(("   %d passed, %d failed"):format(current.passed, current.failed))
    end
end

local totalPassed, totalFailed = 0, 0
for _, s in ipairs(suites) do totalPassed, totalFailed = totalPassed + s.passed, totalFailed + s.failed end
local elapsed = os.clock() - started
print(("\nTOTAL: %d checks passed, %d failed (%.1fs)"):format(totalPassed, totalFailed, elapsed))

if opts.report then
    local lines = {
        "# Звіт діагностики Max Camera Distance",
        "",
        "Згенеровано `lua5.1 diagnostics/run.lua --report`. Система перевірок нова: статичний аналізатор",
        "(`diagnostics/static.lua`) і суворий емулятор клієнта WoW (`diagnostics/emu.lua`), який завантажує",
        "справжні файли аддона в порядку TOC/XML і моделює combat lockdown, захищені фрейми, secret values",
        "та синхронну й відкладену доставку `CVAR_UPDATE` на клієнтах Retail, Classic Era, TBC, Titan, Mists і Forever.",
        "",
        ("**Разом: %d перевірок пройдено, %d провалено.**"):format(totalPassed, totalFailed),
        "",
        "| Набір | Опис | Пройдено | Провалено |",
        "|---|---|---:|---:|",
    }
    for _, s in ipairs(suites) do
        lines[#lines + 1] = ("| %s | %s | %d | %d |"):format(s.name, s.title, s.passed, s.failed)
    end
    for _, s in ipairs(suites) do
        if s.note then lines[#lines + 1] = ""; lines[#lines + 1] = "- " .. s.note end
        for _, f in ipairs(s.failures) do
            lines[#lines + 1] = "- ❌ " .. f.name .. (f.detail and (": `" .. tostring(f.detail):gsub("\n", " / ") .. "`") or "")
        end
    end
    local notes = Emu.ReadFile(ROOT .. "/diagnostics/FINDINGS.md")
    if notes then lines[#lines + 1] = ""; lines[#lines + 1] = notes end
    local f = io.open(ROOT .. "/diagnostics/REPORT.md", "wb")
    f:write(table.concat(lines, "\n"), "\n")
    f:close()
    print("report written to diagnostics/REPORT.md")
end

os.exit(totalFailed == 0 and 0 or 1)
