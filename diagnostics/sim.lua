-- Camera/world simulator for Max Camera Distance diagnostics.
--
-- Loads the real addon files on top of a small model of the client:
--   * a camera with a zoom value, a wheel and a maximum-distance cap
--     (cameraDistanceMaxZoomFactor), animations finish after their duration;
--   * a world whose state (combat, mount, group, indoors, AFK, ...) the
--     scenario changes and then announces with the matching client event;
--   * a clock that drives C_Timer callbacks and OnUpdate scripts.
--
-- What it cannot model: taint/secure execution, secret values, real
-- rendering, the client's own camera logic. Results are about the addon's
-- decisions (when it moves the camera and to which distance), not about how
-- the client executes them.
--
-- Usage: local sim = dofile("diagnostics/sim.lua").New({ flavor = "retail" })

local Sim = {}

local FLAVORS = {
    retail  = { version = "12.1.7", interface = 120107, project = 1 },
    era     = { version = "1.15.9", interface = 11509,  project = 2 },
    tbc     = { version = "2.5.6",  interface = 20506,  project = 5 },
    titan   = { version = "3.80.2", interface = 38002,  project = 11 },
    mists   = { version = "5.5.4",  interface = 50504,  project = 19 },
    forever = { version = "1.60.1", interface = 16001,  project = 1, forever = true },
}
Sim.FLAVORS = FLAVORS

local ADDON_FILES = {
    "Compatibility.lua", "locale/enUS.lua", "Locales.lua", "ClientSupport.lua", "Compat.lua",
    "Timer.lua", "Contexts.lua", "Database.lua", "CVarGuard.lua", "GamePad.lua",
    "CameraStateController.lua", "ShoulderCompensation.lua", "Functions.lua", "ReactiveZoom.lua",
    "OptionsLayout.lua", "Config.lua", "SettingsWindow.lua", "SettingsIntegration.lua", "Core.lua",
}

-- ------------------------------------------------------------------ frames
local function noop() end

local function NewFrameFactory(sim)
    local proto = {}
    function proto:RegisterEvent(e) self._events[e] = true end
    function proto:RegisterUnitEvent(e, u) self._events[e] = u or true end
    function proto:UnregisterEvent(e) self._events[e] = nil end
    function proto:UnregisterAllEvents() self._events = {} end
    function proto:SetScript(k, fn) self._scripts[k] = fn end
    function proto:GetScript(k) return self._scripts[k] end
    function proto:Show() self._shown = true end
    function proto:Hide() self._shown = false end
    function proto:IsShown() return self._shown end
    function proto:IsVisible() return self._shown end
    function proto:GetName() return self._name end
    function proto:GetWidth() return 800 end
    function proto:GetHeight() return 600 end
    function proto:GetScale() return 1 end
    function proto:GetStringHeight() return 12 end
    function proto:GetText() return self._text or "" end
    function proto:SetText(t) self._text = t end
    local meta = { __index = function(self, key)
        local v = proto[key]
        if v ~= nil then return v end
        if type(key) == "string" and key:match("^[A-Z]") then
            -- Unknown widget methods: a permissive object so UI code can run.
            if key:match("^Create") then
                return function() return sim.CreateFrame() end
            end
            return noop
        end
        return nil
    end }
    return function(_, name)
        local f = setmetatable({ _events = {}, _scripts = {}, _shown = true, _name = name }, meta)
        sim.frames[#sim.frames + 1] = f
        if name then _G[name] = f end
        return f
    end
end

-- ------------------------------------------------------------------ sim
function Sim.New(opts)
    opts = opts or {}
    local flavor = FLAVORS[opts.flavor or "retail"]
    assert(flavor, "unknown flavor " .. tostring(opts.flavor))
    local sim = {
        frames = {}, timers = {}, clock = 1000, log = {}, moves = {},
        errors = {}, flavor = opts.flavor or "retail",
        world = {
            combat = false, mounted = false, flyingMount = false, taxi = false, vehicle = false,
            raid = false, party = false, partyCombat = false, partyInRange = true,
            indoors = false, resting = false, instance = nil, afk = false, dead = false,
            threat = 0, encounter = false, warMode = false, pvpFlag = false, form = 0,
            house = false, houseEditor = false, canGlide = false, gliding = false,
        },
        camera = { zoom = 15, anim = nil },
    }
    local W, C = sim.world, sim.camera

    sim.CreateFrame = NewFrameFactory(sim)
    _G.CreateFrame = sim.CreateFrame

    local function report(where, err)
        sim.errors[#sim.errors + 1] = where .. ": " .. tostring(err)
    end
    sim.report = report

    -- wipe globals a previous sim may have left
    _G.MaxCameraDistanceDB = opts.savedVariables
    _G.SlashCmdList = {}
    _G.SLASH_MAXCAMDIST1 = nil
    _G.UISpecialFrames = {}
    _G.UIParent = sim.CreateFrame(nil, "UIParent")
    _G.WorldFrame = sim.CreateFrame(nil, "WorldFrame")
    _G.Minimap = sim.CreateFrame(nil, "Minimap")
    _G.GameTooltip = sim.CreateFrame(nil, "GameTooltip")
    _G.DEFAULT_CHAT_FRAME = { AddMessage = function(_, msg) sim.log[#sim.log + 1] = msg end }
    _G.print = function(...)
        local parts = {}
        for i = 1, select("#", ...) do parts[#parts + 1] = tostring((select(i, ...))) end
        local msg = table.concat(parts, " ")
        sim.log[#sim.log + 1] = msg
        if msg:find("Error") then report("print", msg) end
    end
    _G.geterrorhandler = function() return function(e) report("errorhandler", e) end end
    _G.tinsert, _G.strlower = table.insert, string.lower
    _G.strsplit = function(sep, s) local out = {} for p in (s .. sep):gmatch("(.-)" .. sep) do out[#out + 1] = p end return unpack(out) end
    _G.wipe = function(t) for k in pairs(t) do t[k] = nil end return t end
    _G.CopyTable = function(t) local c = {} for k, v in pairs(t) do c[k] = type(v) == "table" and _G.CopyTable(v) or v end return c end
    _G.hooksecurefunc = function(name, fn)
        local orig = _G[name]
        if type(orig) == "function" then _G[name] = function(...) local r = { orig(...) }; fn(...); return unpack(r) end end
    end

    -- client identity
    _G.GetBuildInfo = function() return flavor.version, "71423", "2026", flavor.interface end
    _G.WOW_PROJECT_ID, _G.WOW_PROJECT_MAINLINE = flavor.project, 1
    _G.GetLocale = function() return "enUS" end
    _G.GetTime = function() return sim.clock end
    _G.GetFramerate = function() return 60 end
    _G.UnitName = function() return "Tester" end
    _G.GetRealmName = function() return "Realm" end
    _G.UnitClass = function() return "Druid", "DRUID" end
    _G.UnitRace = function() return "Night Elf", "NightElf" end
    _G.UnitSex = function() return 2 end
    _G.UnitGUID = function() return "Player-1-1" end
    _G.C_AddOns = { GetAddOnMetadata = function() return "v-sim" end }
    _G.ReloadUI = noop
    _G.StaticPopupDialogs = {}
    _G.StaticPopup_Show, _G.StaticPopup_Hide = noop, noop
    _G.CloseAllWindows = noop

    -- CVars
    local cvars = {}
    local maxYards = (flavor.interface >= 70000 or flavor.forever) and 39 or 50
    local ratio = (flavor.interface >= 70000 or flavor.forever) and 15 or 12.5
    sim.maxYards, sim.ratio = maxYards, ratio
    local initial = {
        cameraDistanceMaxZoomFactor = maxYards / ratio, cameraDistanceMoveSpeed = 20,
        cameraYawMoveSpeed = 180, cameraPitchMoveSpeed = 90, cameraZoomSpeed = 20, cameraView = 1,
        cameraIndirectVisibility = 0, cameraIndirectOffset = 6, CameraKeepCharacterCentered = 1,
        cameraReduceUnexpectedMovement = 0, test_cameraOverShoulder = 0, test_cameraDynamicPitch = 0,
        occludedSilhouettePlayer = 0, resampleAlwaysSharpen = 0, SoftTargetIconGameObject = 1,
    }
    if flavor.interface < 70000 and not flavor.forever then initial.cameraDistanceMax = 50 end
    for k, v in pairs(initial) do cvars[k:lower()] = tostring(v) end
    sim.cvars = cvars
    local function Fire(event, ...) return sim.Fire(event, ...) end
    _G.GetCVar = function(n) return cvars[tostring(n):lower()] end
    _G.GetCVarDefault = function(n) local v = initial[n]; return v and tostring(v) or nil end
    _G.SetCVar = function(n, v)
        local k = tostring(n):lower()
        if cvars[k] == nil then return false end
        cvars[k] = tostring(v)
        Fire("CVAR_UPDATE", n, tostring(v))
        return true
    end
    _G.GetCVarBool = function(n) return (tonumber(cvars[tostring(n):lower()]) or 0) ~= 0 end
    _G.C_CVar = { GetCVar = _G.GetCVar, GetCVarDefault = _G.GetCVarDefault, SetCVar = _G.SetCVar }

    function sim:Cap()
        return (tonumber(cvars.cameradistancemaxzoomfactor) or 0) * ratio
    end

    -- camera
    _G.GetCameraZoom = function()
        return math.min(C.zoom, sim:Cap())
    end
    local function MoveTo(target, duration, cause)
        target = math.max(0, math.min(target, maxYards))
        -- The real LibCamera does nothing for a zero-length transition.
        if math.abs(target - math.min(C.zoom, sim:Cap())) <= 0.05 then return end
        sim.moves[#sim.moves + 1] = { at = sim.clock, from = C.zoom, to = target, cause = cause or "addon" }
        C.anim = { target = target, done = sim.clock + (duration or 0) }
    end
    sim.MoveTo = MoveTo
    function sim:Wheel(delta)
        C.anim = nil
        C.zoom = math.max(0, math.min(C.zoom + delta, sim:Cap()))
        self.lastWheelAt = self.clock
    end
    function sim:Zoom() return _G.GetCameraZoom() end
    _G.CameraZoomIn = function(n) sim:Wheel(-(tonumber(n) or 1)) end
    _G.CameraZoomOut = function(n) sim:Wheel(tonumber(n) or 1) end
    _G.MoveViewLeftStart, _G.MoveViewRightStart, _G.MoveViewLeftStop, _G.MoveViewRightStop = noop, noop, noop, noop
    _G.SetView = function() end
    _G.ResetView = function() end
    _G.SaveView = function() end

    -- LibStub + LibCamera model
    local libs = {}
    local LibStub = setmetatable({ libs = libs }, { __call = function(_, name, silent)
        if not libs[name] and not silent then error("no lib " .. tostring(name)) end
        return libs[name]
    end })
    function LibStub:NewLibrary(name) libs[name] = libs[name] or {}; return libs[name], 0 end
    function LibStub:GetLibrary(name, silent) return LibStub(name, silent) end
    _G.LibStub = LibStub
    local LibCamera = {}
    function LibCamera:SetZoomUsingCVar(target, duration) MoveTo(target, duration, "addon") end
    function LibCamera:SetZoom(target, duration) MoveTo(target, duration, "reactive") end
    function LibCamera:StopZooming() C.anim = nil end
    function LibCamera:IsZooming() return C.anim ~= nil end
    function LibCamera:GetPendingZoomSpeed() return nil end
    function LibCamera:SetZoomSpeedStore() end
    libs["MaxCameraDistance-LibCamera-1.0"] = LibCamera

    -- world model
    local function B(v) return v and true or false end
    _G.UnitExists = function(u) return u == "player" or (W.party and u:match("^party")) or (W.raid and u:match("^raid")) or false end
    _G.UnitIsAFK = function() return W.afk end
    _G.UnitAffectingCombat = function(u)
        if u == "player" then return W.combat end
        return W.partyCombat
    end
    _G.InCombatLockdown = function() return W.combat end
    _G.UnitInRange = function(u) if u == "player" then return true, false end return W.partyInRange, true end
    _G.UnitIsUnit = function(a, b) return a == b end
    _G.UnitIsDeadOrGhost = function() return W.dead end
    _G.UnitIsDead = function() return W.dead end
    _G.UnitIsGhost = function() return false end
    _G.UnitOnTaxi = function() return W.taxi end
    -- World.interacting = nil: the client cannot tell (old clients); a table
    -- lists the interaction types the client reports as open.
    _G.C_PlayerInteractionManager = {
        IsInteractingWithNpcOfType = function(t)
            if W.interacting == nil then return nil end
            return W.interacting[t] == true
        end,
    }
    _G.UnitInVehicle = function() return W.vehicle end
    _G.UnitThreatSituation = function() return W.threat end
    _G.UnitIsPVP = function() return W.pvpFlag end
    _G.C_PvP = { IsWarModeActive = function() return W.warMode end }
    _G.IsEncounterInProgress = function() return W.encounter end
    _G.IsMounted = function() return W.mounted end
    _G.IsFlying = function() return W.mounted and W.flyingMount end
    _G.IsFalling = function() return false end
    _G.IsSwimming = function() return false end
    _G.IsSubmerged = function() return false end
    _G.IsIndoors = function() return W.indoors end
    _G.IsResting = function() return W.resting end
    _G.IsInRaid = function() return W.raid end
    _G.IsInGroup = function() return W.party or W.raid end
    _G.GetNumGroupMembers = function() return W.raid and 10 or (W.party and 5 or 0) end
    _G.GetNumSubgroupMembers = function() return W.party and 4 or 0 end
    _G.IsInInstance = function() return W.instance ~= nil, W.instance or "none" end
    _G.GetInstanceInfo = function() return "Zone", W.instance or "none", W.instance == "party" and 1 or 0 end
    _G.GetShapeshiftForm = function() return W.form end
    _G.GetShapeshiftFormInfo = function(i) if i == 3 then return 132144, true, true, 783 end end
    _G.C_MountJournal = {
        GetMountIDs = function() return { 10, 20 } end,
        GetMountInfoByID = function(id)
            local active = W.mounted and ((W.flyingMount and id == 20) or (not W.flyingMount and id == 10))
            return "Mount" .. id, id, 1, active
        end,
        GetMountInfoExtraByID = function(id) return nil, nil, nil, nil, id == 20 and 424 or 230 end,
    }
    _G.C_UnitAuras = { GetPlayerAuraBySpellID = function() return nil end }
    _G.C_PlayerInfo = { GetGlidingInfo = function() return W.gliding, W.canGlide, 0 end }
    if flavor.interface >= 120000 then
        _G.C_Housing = { IsInsideHouse = function() return W.house end }
        _G.C_HouseEditor = { IsHouseEditorActive = function() return W.houseEditor end }
    else
        _G.C_Housing, _G.C_HouseEditor = nil, nil
    end
    _G.Enum = { PlayerInteractionType = { Merchant = 5, Gossip = 3 } }

    -- timers
    _G.C_Timer = {
        After = function(d, cb) sim.timers[#sim.timers + 1] = { at = sim.clock + (tonumber(d) or 0), cb = cb } end,
        NewTimer = function(d, cb)
            local t = { cancelled = false }
            function t:Cancel() self.cancelled = true end
            sim.timers[#sim.timers + 1] = { at = sim.clock + (tonumber(d) or 0), cb = function() if not t.cancelled then cb() end end }
            return t
        end,
    }

    function sim.Fire(event, ...)
        for _, f in ipairs(sim.frames) do
            local reg = f._events[event]
            local handler = f._scripts.OnEvent
            if reg and handler then
                local unit = ...
                if reg == true or reg == unit then
                    local ok, err = pcall(handler, f, event, ...)
                    if not ok then report("event " .. event, err) end
                end
            end
        end
    end

    -- Advance time in 50 ms frames: timers, OnUpdate scripts, animations.
    function sim:Advance(seconds)
        local steps = math.max(1, math.floor((seconds or 0) / 0.05 + 0.5))
        for _ = 1, steps do
            self.clock = self.clock + 0.05
            local due, keep = {}, {}
            for _, t in ipairs(self.timers) do
                if t.at <= self.clock then due[#due + 1] = t else keep[#keep + 1] = t end
            end
            self.timers = keep
            table.sort(due, function(a, b) return a.at < b.at end)
            for _, t in ipairs(due) do
                local ok, err = pcall(t.cb)
                if not ok then report("timer", err) end
            end
            for _, f in ipairs(self.frames) do
                local s = f._scripts.OnUpdate
                if s and f._shown then
                    local ok, err = pcall(s, f, 0.05)
                    if not ok then report("OnUpdate", err) end
                end
            end
            if C.anim and C.anim.done <= self.clock then
                C.zoom = math.min(C.anim.target, sim:Cap())
                C.anim = nil
            end
        end
    end

    -- load the addon
    local ns = flavor.forever and { ClientFlavor = { FOREVER = true, SOURCE = "sim" } } or {}
    for _, file in ipairs(ADDON_FILES) do
        local chunk, err = loadfile(file)
        if not chunk then error(err) end
        local ok, runErr = pcall(chunk, "Max_Camera_Distance", ns)
        if not ok then report("load " .. file, runErr) end
    end
    sim.ns = ns

    function sim:Login()
        self.Fire("ADDON_LOADED", "Max_Camera_Distance")
        self.Fire("VARIABLES_LOADED")
        self.Fire("PLAYER_LOGIN")
        self.Fire("PLAYER_ENTERING_WORLD", true, false)
        self:Advance(10)
    end

    function sim:DB() return ns.Database and ns.Database.db and ns.Database.db.profile end
    function sim:Set(key, value)
        -- through the real options path (Config's SetOption via an option's set)
        local opt = self:FindOption(key)
        if opt and opt.set then
            local ok, err = pcall(opt.set, { key }, value)
            if not ok then report("set " .. key, err) end
        else
            self:DB()[key] = value
        end
    end
    function sim:FindOption(key)
        local function walk(group)
            for k, o in pairs(group.args or {}) do
                if k == key and o.set then return o end
                if o.type == "group" then local r = walk(o); if r then return r end end
            end
        end
        return ns.Config and ns.Config.options and walk(ns.Config.options)
    end
    function sim:Slash(msg)
        local ok, err = pcall(_G.SlashCmdList.MAXCAMDIST, msg)
        if not ok then report("slash " .. msg, err) end
    end
    function sim:State()
        return ns.CameraStateController and ns.CameraStateController:GetState()
    end
    function sim:MarkMoves() self.moveMark = #self.moves end
    function sim:MovesSinceMark()
        local out = {}
        for i = (self.moveMark or 0) + 1, #self.moves do out[#out + 1] = self.moves[i] end
        return out
    end

    return sim
end

return Sim
