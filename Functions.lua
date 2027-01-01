local addonName, ns = ...
local LibStub = _G.LibStub
ns.Functions = ns.Functions or {}
local Functions = ns.Functions

-- ---------------------------------------------------------------------
-- Performance counters (/mcd perf). Plain integer increments on paths that
-- already do real work; no timers, no per-frame cost. Lets players report
-- what the addon actually does in a Mythic+ key or a raid.
-- ---------------------------------------------------------------------
Functions.perf = { startedAt = (type(GetTime) == "function" and GetTime()) or nil, counts = {} }
Functions.PERF_KEYS = {
    "events", "unitFlags", "cameraPasses", "cameraAnimations", "rosterScans",
    "memberReads", "secretReads", "groupPolls", "cvarWrites", "uiRebuilds", "uiStatusUpdates",
}

function Functions:PerfCount(key, amount)
    local counts = self.perf.counts
    counts[key] = (counts[key] or 0) + (amount or 1)
end

function Functions:PerfReset()
    self.perf.counts = {}
    self.perf.startedAt = (type(GetTime) == "function" and GetTime()) or 0
end

function Functions:GetPerfSnapshot()
    local now = (type(GetTime) == "function" and GetTime()) or 0
    local started = self.perf.startedAt or now
    local elapsed = math.max(0, now - started)
    local result = { elapsed = elapsed, counts = {}, perMinute = {} }
    for _, key in ipairs(self.PERF_KEYS) do
        local value = self.perf.counts[key] or 0
        result.counts[key] = value
        result.perMinute[key] = elapsed > 0 and (value * 60 / elapsed) or 0
    end
    return result
end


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
local Compat = ns.Compat or {}
local ShoulderCompensation = ns.ShoulderCompensation or {}
local CameraStateController = ns.CameraStateController

-- Optional libraries are resolved lazily: a standalone provider addon (or an
-- addon that embeds Ace3 / LibMountInfo) can finish loading AFTER this file, and
-- capturing the LibStub result once at load time left them nil forever.
local LibCamera, LibMountInfo

local function ResolveOptionalLibs()
    if not LibStub then return end
    LibCamera    = LibCamera or LibStub("MaxCameraDistance-LibCamera-1.0", true)
    LibMountInfo = LibMountInfo or LibStub("LibMountInfo-1.1", true) or LibStub("LibMountInfo-1.0", true)
end

ResolveOptionalLibs()

-- =====================================================================
-- 1) FAST LOCALS / API
-- =====================================================================
local C_Timer     = ns.Timer or C_Timer
local C_UnitAuras = C_UnitAuras
local C_MountJournal = _G.C_MountJournal
local AuraUtil = _G.AuraUtil

local pcall    = pcall
local tonumber = tonumber
local tostring = tostring
local type     = type
local pairs    = pairs
local print    = print

local math_abs = math.abs
local math_floor = math.floor
local strlower = string.lower

-- The main chunk is close to Lua 5.1's limit of 200 active locals (a file
-- over it does not compile at all). Single-use APIs (MoveView*, GetCameraZoom,
-- CloseAllWindows, UnitThreatSituation) are read from _G at the call site
-- instead of taking a local slot; diagnostics/static.lua guards the headroom.
local UnitAffectingCombat   = UnitAffectingCombat
local IsInInstance          = IsInInstance
local IsMounted             = IsMounted
local GetShapeshiftForm     = GetShapeshiftForm
local GetShapeshiftFormInfo = GetShapeshiftFormInfo
local UnitIsAFK             = UnitIsAFK
local UnitIsUnit            = UnitIsUnit
local IsEncounterInProgress = IsEncounterInProgress
local GetTime = GetTime
local UnitIsDead = UnitIsDead
local UnitIsGhost = UnitIsGhost
local UnitOnTaxi = UnitOnTaxi
local IsFlying = IsFlying

local IsInRaid             = Compat.IsInRaid or IsInRaid
local IsInGroup            = Compat.IsInGroup or IsInGroup
local GetNumGroupMembers   = Compat.GetNumGroupMembers or GetNumGroupMembers
local GetNumSubgroupMembers= Compat.GetNumSubgroupMembers or GetNumSubgroupMembers

local IS_FOREVER = Compat.IS_FOREVER and true or false
local USES_MODERN_API = Compat.USES_MODERN_API and true or false
local CONVERSION_RATIO = Compat.CONVERSION_RATIO or (USES_MODERN_API and 15 or 12.5)

local CVAR_ALIASES = {
    cameraReduceUnexpectedMovement = { "cameraReduceUnexpectedMovement", "CameraReduceUnexpectedMovement" },
    CameraReduceUnexpectedMovement = { "cameraReduceUnexpectedMovement", "CameraReduceUnexpectedMovement" },
}

-- The client's own spelling of a CVar is not always the spelling this addon
-- uses. GetCVar/SetCVar are case-insensitive so writes always worked, but the
-- CVAR_UPDATE event delivers the CLIENT's canonical name, and every dispatch
-- below compares it with ==. The 12.1 CVar table registers, among others,
-- "ResampleAlwaysSharpen" and "CameraReduceUnexpectedMovement" with capitals
-- the addon does not use, so those updates silently fell through and the addon
-- never re-applied the setting when something else changed it. Matching on a
-- lowercased key makes the dispatch immune to this and to any future drift.
local MANAGED_CVAR_NAMES = {
    "cameraDistanceMaxZoomFactor",
    "cameraDistanceMax",
    "cameraDistanceMoveSpeed",
    "cameraYawMoveSpeed",
    "cameraPitchMoveSpeed",
    "cameraZoomSpeed",
    "cameraView",
    "cameraIndirectVisibility",
    "cameraIndirectOffset",
    "CameraKeepCharacterCentered",
    "cameraReduceUnexpectedMovement",
    "test_cameraOverShoulder",
    "test_cameraDynamicPitch",
    "occludedSilhouettePlayer",
    "resampleAlwaysSharpen",
    "SoftTargetIconGameObject",
}

if IS_FOREVER then
    MANAGED_CVAR_NAMES[#MANAGED_CVAR_NAMES + 1] = "volumeFog"
    MANAGED_CVAR_NAMES[#MANAGED_CVAR_NAMES + 1] = "volumeFogInterior"
    MANAGED_CVAR_NAMES[#MANAGED_CVAR_NAMES + 1] = "volumeFogLevel"
    MANAGED_CVAR_NAMES[#MANAGED_CVAR_NAMES + 1] = "groundEffectDensity"
    MANAGED_CVAR_NAMES[#MANAGED_CVAR_NAMES + 1] = "groundEffectDist"
    MANAGED_CVAR_NAMES[#MANAGED_CVAR_NAMES + 1] = "groundEffectFade"
end

local CVAR_CANONICAL = {}
for _, name in ipairs(MANAGED_CVAR_NAMES) do
    CVAR_CANONICAL[name:lower()] = name
end

local function CanonicalCVarName(cvarName)
    if type(cvarName) ~= "string" then
        return cvarName
    end
    return CVAR_CANONICAL[cvarName:lower()] or cvarName
end

ns.MANAGED_CVAR_NAMES = MANAGED_CVAR_NAMES

-- Patch 12.1 made AuraData structs fully secret while auras are secret (combat,
-- encounters, M+, PvP). The spellID-based lookups below are still legal to CALL
-- there, but the table that comes back may be a secret, and `if aura then` on a
-- secret is an immediate Lua error - the pcall around the API call does not
-- cover the truthiness test in the caller. So the presence check happens here,
-- once, and every call site gets a plain boolean.
local IsTruthySafe = Compat.IsTruthy or function(value) return value and true or false end

Functions._auraCache = { expiresAt = 0, spells = {} }
local function HasPlayerAura(spellID)
    if C_UnitAuras and type(C_UnitAuras.GetPlayerAuraBySpellID) == "function" then
        local ok, aura = pcall(C_UnitAuras.GetPlayerAuraBySpellID, spellID)
        if ok then return IsTruthySafe(aura) end
    end
    -- Modern Classic and older branches may expose only indexed aura data.
    -- Reuse one short-lived set instead of rescanning 40 buffs for every ID.
    local getter = C_UnitAuras and C_UnitAuras.GetAuraDataByIndex
    local UnitBuff = _G.UnitBuff
    if type(getter) ~= "function" and type(UnitBuff) ~= "function" then return false end
    local now = GetTime and GetTime() or 0
    if now >= Functions._auraCache.expiresAt then
        for id in pairs(Functions._auraCache.spells) do Functions._auraCache.spells[id] = nil end
        for i = 1, 40 do
            local auraID
            if type(getter) == "function" then
                local ok, aura = pcall(getter, "player", i, "HELPFUL")
                if not ok or not IsTruthySafe(aura) then break end
                if Compat.CanAccessTable(aura) then auraID = Compat.Plain(aura.spellId) end
            else
                local ok, name, _, _, _, _, _, _, _, _, id, legacyID = pcall(UnitBuff, "player", i)
                if not ok or not IsTruthySafe(name) then break end
                auraID = Compat.Plain(id)
                if type(auraID) ~= "number" then auraID = Compat.Plain(legacyID) end
            end
            if type(auraID) == "number" then Functions._auraCache.spells[auraID] = true end
        end
        Functions._auraCache.expiresAt = now + (GetTime and 0.05 or 0)
    end
    return Functions._auraCache.spells[spellID] == true
end
Functions.HasPlayerAura = HasPlayerAura -- shared with ShoulderCompensation

-- =====================================================================
-- 2) STATE
-- =====================================================================
local ZOOM_STATE_AFK = "afk"
local ZOOM_STATE_DRAGON_RACE_FIRST_PERSON = "dragonrace_first_person"
local ZOOM_STATE_COMBAT = "combat"
local ZOOM_STATE_MOUNT = "mount"
local ZOOM_STATE_NORMAL = "normal"
local ZOOM_STATE_MANUAL = "manual"
-- Backward-compatible name used by older internal logic for the non-combat/non-mount state.
local ZOOM_STATE_NONE = ZOOM_STATE_NORMAL
-- Indoor is a calm state like Normal: leaving combat or a mount into it keeps
-- the normal return delays. Stored as fields: this chunk is at the local limit.
Functions.ZOOM_STATE_INDOOR = "indoor"
Functions.ZOOM_STATE_INTERACTION = "interaction"
Functions.ZOOM_STATE_HOUSE = "house"
Functions.ZOOM_STATE_CITY = "city"
-- Leaving a calm place for a lower-priority one (indoor -> city -> normal)
-- waits for that place's return delay; stepping up is immediate.
function Functions.IsCalmStepDown(fromState, toState)
    local priority = CameraStateController and CameraStateController.priority
    if type(priority) ~= "table" then return true end
    local from, to = tonumber(priority[fromState]), tonumber(priority[toState])
    if not (from and to) then return true end
    return to < from
end
function Functions.IsCalmState(state)
    return state == ZOOM_STATE_NORMAL or state == Functions.ZOOM_STATE_INDOOR
        or state == Functions.ZOOM_STATE_HOUSE or state == Functions.ZOOM_STATE_CITY
end

local currentZoomState = (CameraStateController and CameraStateController.GetState and CameraStateController:GetState()) or ZOOM_STATE_NORMAL

local transitionTimer = nil
local isInternalUpdate = false
local pendingReturnInfo = nil
local lastCombatContext = "world"
local lastAutoAppliedZoomYards = nil
local lastAutoAppliedAt = 0
local stateManualOverride = {
    [ZOOM_STATE_MOUNT] = false,
    [ZOOM_STATE_COMBAT] = false,
}
local lastZoomByState = {}
local lastStateSource = {}

-- token that invalidates old delayed transitions (fixes “sticky states”)
local stateToken = 0
local refreshBurstToken = 0

-- Throttling (no permanent OnUpdate)
local updatePending = false
local updateFrame = CreateFrame("Frame")
updateFrame:Hide()

-- Runtime caches are deliberately short lived. They let one camera pass reuse
-- expensive state checks (raid combat scan, mount/aura probes, context resolve)
-- without making mount/combat reactions feel delayed.
local RUNTIME_SIGNAL_CACHE_SECONDS = 0.05
local GROUP_COMBAT_CACHE_SECONDS = 0.25
local CVAR_GUARD_REFRESH_SECONDS = 0.12
-- Grouped in one table rather than as separate file-level locals on purpose:
-- Lua 5.1 allows at most 200 locals in a chunk and this file is close to that
-- ceiling, so every new tuning knob would otherwise cost a slot.
local SHOULDER = {
    -- Per-frame polling while the camera is actually moving.
    UPDATE_INTERVAL = 0.033,
    -- While the camera is parked - standing in a city, reading quest text,
    -- waiting for a pull - the offset cannot change, so polling it every frame
    -- is pure overhead. Back off after IDLE_AFTER seconds of a completely
    -- static camera and snap back the instant it moves again. 0.10 rather than
    -- something larger on purpose: the backoff can only ever delay NOTICING
    -- that movement resumed, and 100 ms after a full second of stillness is not
    -- perceptible, whereas 250 ms would be.
    IDLE_INTERVAL = 0.10,
    IDLE_AFTER = 1.00,
    ZOOM_EPSILON = 0.01,
    OFFSET_EPSILON = 0.002,
    OFFSET_DEFAULT = 1.0,
    -- DynamicCam and the current Blizzard CVar range both allow the full
    -- test_cameraOverShoulder interval. Keep our UI/profile clamp aligned with
    -- the engine instead of silently truncating valid Forever values.
    OFFSET_MIN = -15.0,
    OFFSET_MAX = 15.0,
    FADE_START_DEFAULT = 5.0,
    FADE_END_DEFAULT = 2.0,
    FADE_MAX = 25.0,
}
local RAID_UNITS, PARTY_UNITS = {}, {}
for i = 1, 40 do RAID_UNITS[i] = "raid" .. i end
for i = 1, 4 do PARTY_UNITS[i] = "party" .. i end

local runtimeCache = {
    combatSignals = nil,
    combatSignalsExpiresAt = 0,
    combatSignalsDb = nil,
    groupCombat = nil,
    groupCombatExpiresAt = 0,
    groupCombatKey = nil,
    cvarGuardRefreshAt = 0,
    cvarGuardPending = false,
}

-- AFK
local afkActive = false
local afkCamera = {} -- transient pre-AFK zoom; never stored in the profile
local afkUIHidden = false
local afkPendingToken = 0
local afkSuppressUntilClear = false
local afkResumeAfterCombat = false
local AFK_DEFAULT_DELAY = 3
local AFK_DEFAULT_SPEED = 0.5

-- Frames
local safeExitFrame = CreateFrame("Frame", "MCD_SafeExitFrame", WorldFrame)
local shoulderHandlerFrame = CreateFrame("Frame")

-- =====================================================================
-- 3) FALLBACK DATA (travel forms / buffs)
-- =====================================================================
local TRAVEL_FORM_IDS = {
    [783]=true, [1066]=true, [276012]=true, [33943]=true, [40120]=true,
    [165962]=true, [210053]=true, [232323]=true, [29166]=true,
    [2645]=true, [292651]=true, [125565]=true, [310143]=true, [311648]=true
}

local TRAVEL_BUFF_IDS = {
    [369536]=true, [359618]=true, [375087]=true, [375088]=true, [462245]=true,
    [221883]=true, [254471]=true, [254472]=true, [254473]=true, [254474]=true,
    [221885]=true, [221886]=true, [221887]=true, [87840]=true, [392376]=true,
    [783]=true, [165962]=true, [276029]=true, [232323]=true, [2645]=true, [292651]=true,
    -- Dracthyr Soar since The War Within (369536 above is the old aura).
    [430747]=true,
}

local FLYCAM_FLYING_MOUNT_TYPES = {
    [242] = true,
    [247] = true,
    [248] = true,
    [306] = true,
    [398] = true,
    [402] = true,
    [407] = true,
    [424] = true,
    [436] = true,
    [444] = true,
}

local DRAGONRACING_RACE_AURAS = {
    [439239] = true,
    [369968] = true,
}

local FLYING_TRAVEL_FORM_IDS = {
    [33943] = true,
    [40120] = true,
    [165962] = true,
}

local FLYING_TRAVEL_BUFF_IDS = {
    [276029] = true,
    [165962] = true,
    [369536] = true, [430747] = true, -- Dracthyr Soar
}

local MOUNT_ZOOM_MODE_ALL = "all"
local MOUNT_ZOOM_MODE_FLYING = "flying"
local MOUNT_ZOOM_MODE_SKYRIDING = "skyriding"
local MOUNT_ZOOM_MODE_FORMS = "forms"
local RACE_FIRST_PERSON_YARDS = 0

local IsInTravelForm

-- =====================================================================
-- 4) DB helper
-- =====================================================================
local function DB()
    return (ns.Database and ns.Database.db and ns.Database.db.profile) or nil
end

-- =====================================================================
-- 5) LOG
-- =====================================================================
function Functions:logMessage(level, message)
    local db = DB()
    if not (db and db.enableDebugLogging) then return end
    if not (db.debugLevel and db.debugLevel[level]) then return end

    local color = "|cffffffff"
    local prefix = "[D]"
    if level == "error" then color, prefix = "|cffff0000", "[E]"
    elseif level == "warning" then color, prefix = "|cffffff00", "[W]"
    elseif level == "info" then color, prefix = "|cff00ff00", "[I]"
    end

    local line = string.format("|cff0070deMCD|r %s: %s%s|r", prefix, color, tostring(message))
    if DEFAULT_CHAT_FRAME and DEFAULT_CHAT_FRAME.AddMessage then
        DEFAULT_CHAT_FRAME:AddMessage(line)
    else
        print(line)
    end
end

function Functions:SendMessage(message)
    print("|cff0070deMax Camera Distance|r: " .. tostring(message))
end

-- Config:NotifyChange requests a native UI refresh. UpdateSmartZoomState called
-- this unconditionally, including on the two "nothing changed, bail out" early
-- returns - so with the panel open it re-rendered on every queued camera pass.
--
-- The status panel only shows the state and the target distance, so notifying
-- when neither moved is pure waste. A short floor also collapses the bursts that
-- ScheduleStabilizedUpdate fires during login and zoning into a single refresh.
local CONFIG_NOTIFY_MIN_INTERVAL = 0.2
local lastNotifiedState, lastNotifiedTarget, lastNotifiedAt = nil, nil, 0

local function NotifyConfigChanged(state, targetYards)
    if not (ns.Config and ns.Config.NotifyChange) then return end

    if state ~= nil then
        local now = (GetTime and GetTime()) or 0
        local unchanged = (state == lastNotifiedState) and (targetYards == lastNotifiedTarget)

        if unchanged and now > 0 and (now - lastNotifiedAt) < CONFIG_NOTIFY_MIN_INTERVAL then
            return
        end

        lastNotifiedState = state
        lastNotifiedTarget = targetYards
        lastNotifiedAt = now
    end

    ns.Config:NotifyChange()
end

function Functions:InvalidateRuntimeCaches(scope)
    Functions._auraCache.expiresAt = 0
    runtimeCache.combatSignals = nil
    runtimeCache.combatSignalsExpiresAt = 0
    runtimeCache.combatSignalsDb = nil

    if scope ~= "combat-only" then
        runtimeCache.groupCombat = nil
        runtimeCache.groupCombatExpiresAt = 0
        runtimeCache.groupCombatKey = nil
        runtimeCache.groupCombatIncomplete = nil
        runtimeCache.groupCombatUnavailable = nil
    end
end

local function RequestCVarGuardRefresh(force)
    local guard = ns.CVarGuard
    if not (guard and guard.Refresh) then return end

    if force then
        runtimeCache.cvarGuardPending = false
        runtimeCache.cvarGuardRefreshAt = GetTime and GetTime() or 0
        guard:Refresh(true)
        return
    end

    local now = GetTime and GetTime() or 0
    if now == 0 or (now - (runtimeCache.cvarGuardRefreshAt or 0)) >= CVAR_GUARD_REFRESH_SECONDS then
        runtimeCache.cvarGuardRefreshAt = now
        guard:Refresh(false)
        return
    end

    if runtimeCache.cvarGuardPending then return end
    if not (C_Timer and C_Timer.After) then return end

    runtimeCache.cvarGuardPending = true
    C_Timer.After(CVAR_GUARD_REFRESH_SECONDS, function()
        runtimeCache.cvarGuardPending = false
        runtimeCache.cvarGuardRefreshAt = GetTime and GetTime() or runtimeCache.cvarGuardRefreshAt
        if ns.CVarGuard and ns.CVarGuard.Refresh then
            ns.CVarGuard:Refresh(false)
        end
    end)
end

-- =====================================================================
-- 6) SAFE CVAR HELPERS (fix SafeGetCVar nil + cross-client)
-- =====================================================================
local function GetCVarLookupNames(name)
    return CVAR_ALIASES[name] or name
end

local function SafeGetCVar(name)
    if Compat.SafeGetCVarNumberAny then
        local value = Compat.SafeGetCVarNumberAny(GetCVarLookupNames(name))
        return value
    elseif Compat.SafeGetCVarNumber then
        return Compat.SafeGetCVarNumber(name)
    end
    return nil
end


local function SafeSetCVar(name, value)
    if Compat.SafeSetCVarAny then
        return Compat.SafeSetCVarAny(GetCVarLookupNames(name), value)
    elseif Compat.SafeSetCVar then
        return Compat.SafeSetCVar(name, value)
    end
    return false
end

local function SafeLibCall(object, methodName, ...)
    if not object or type(object[methodName]) ~= "function" then
        return false
    end

    -- Every LibCamera call routed through here drives the camera on the addon's
    -- behalf. Reactive Zoom's wheel target describes where the PLAYER last
    -- pointed the camera, so it is meaningless afterwards; leaving it in place
    -- made the next wheel notch ease back to the pre-transition distance.
    -- Catching it centrally covers all four call sites at once.
    if ns.ReactiveZoom and ns.ReactiveZoom.ResetTarget then
        ns.ReactiveZoom:ResetTarget()
    end

    local ok, err = pcall(object[methodName], object, ...)
    if not ok then
        Functions:logMessage("error", tostring(methodName) .. " failed: " .. tostring(err))
        return false
    end

    return true
end

local function SafeFunctionCall(func, ...)
    if type(func) ~= "function" then return false end
    local ok, err = pcall(func, ...)
    if not ok then
        Functions:logMessage("error", "Camera helper failed: " .. tostring(err))
        return false
    end
    return true
end

local function ClampNumber(value, minValue, maxValue)
    local num = tonumber(value)
    if not num or num ~= num then return nil end
    if num < minValue then return minValue end
    if num > maxValue then return maxValue end
    return num
end

-- The pcall only protects the CALL. Coercing the result with `and result and
-- true` happens back in tainted context, so a secret return value (12.0+ marks
-- plenty of unit APIs as conditionally secret) would error here rather than at
-- the API. IsTruthySafe screens the value before it is ever used in a condition.
local function SafeBoolCall(func, ...)
    if type(func) ~= "function" then return false end
    local ok, result = pcall(func, ...)
    if not ok then return false end
    return IsTruthySafe(result)
end

local function SafeValueCall(func, ...)
    if type(func) ~= "function" then return nil end
    local ok, a, b, c = pcall(func, ...)
    if ok then
        return a, b, c
    end
    return nil
end

-- GetShapeshiftFormInfo does not return the same tuple on every branch: modern
-- clients give (icon, active, castable, spellID) while older ones insert a name
-- as the second value. Blindly taking the 4th return gave a boolean on those
-- clients, so druid travel forms were never detected. Pick the first numeric
-- return that actually looks like a spell ID instead.
-- The FIRST return is always the icon, never a spell ID. Modern icons are
-- numeric file IDs, so scanning it too turned a form without a spell ID into
-- a bogus "spell" (the icon's file ID) for the travel-form tables.
local function GetShapeshiftFormSpellID(formIndex)
    if type(GetShapeshiftFormInfo) ~= "function" then return nil end

    local ok, _, b, c, d = pcall(GetShapeshiftFormInfo, formIndex)
    if not ok then return nil end

    -- Avoid allocating a temporary { d, c, b } table on every form check;
    -- this path is hit by shapeshift/aura-driven camera updates.
    for i = 1, 3 do
        local value
        if i == 1 then value = d
        elseif i == 2 then value = c
        else value = b end

        local plainValue = value
        if Compat.Plain then plainValue = Compat.Plain(value) end
        if plainValue ~= nil then
            local num = tonumber(plainValue)
            if num and num > 0 and type(plainValue) ~= "boolean" then
                return num
            end
        end
    end

    return nil
end

local function SafeIsInInstance()
    if type(IsInInstance) ~= "function" then
        return false, nil
    end
    local ok, inInstance, instanceType = pcall(IsInInstance)
    if ok then
        local plainInstanceType
        if Compat.Plain then
            plainInstanceType = Compat.Plain(instanceType)
        else
            plainInstanceType = instanceType
        end
        return IsTruthySafe(inInstance), plainInstanceType
    end
    return false, nil
end

local function GetIndirectOffsetDefault()
    local defaults = ns.Database and ns.Database.DEFAULTS
    return (defaults and tonumber(defaults.CAMERA_INDIRECT_OFFSET_DEFAULT)) or 6.0
end


local function NormalizeManagedCVarValue(cvarName, value, db)
    cvarName = CanonicalCVarName(cvarName)
    local defaults = ns.Database and ns.Database.DEFAULTS
    local maxYards = (defaults and defaults.MAX_POSSIBLE_DISTANCE) or (Compat.MAX_CAMERA_YARDS or (USES_MODERN_API and 39 or 50))
    local maxFactor = maxYards / CONVERSION_RATIO

    if cvarName == "cameraDistanceMoveSpeed" then
        return ClampNumber(value, 20, 50)
    elseif cvarName == "cameraYawMoveSpeed" then
        return ClampNumber(value, 1, 360) or (db and ClampNumber(db.cameraYawMoveSpeed, 1, 360)) or 180
    elseif cvarName == "cameraPitchMoveSpeed" then
        return ClampNumber(value, 1, 360) or (db and ClampNumber(db.cameraPitchMoveSpeed, 1, 360)) or 90
    elseif cvarName == "cameraDistanceMaxZoomFactor" then
        return ClampNumber(value, 1 / CONVERSION_RATIO, maxFactor)
    elseif cvarName == "cameraDistanceMax" then
        return ClampNumber(value, 1, maxYards)
    elseif cvarName == "cameraReduceUnexpectedMovement"
        or cvarName == "cameraIndirectVisibility"
        or cvarName == "occludedSilhouettePlayer"
        or cvarName == "resampleAlwaysSharpen"
        or cvarName == "SoftTargetIconGameObject"
        or cvarName == "CameraKeepCharacterCentered"
        or cvarName == "test_cameraDynamicPitch"
        or cvarName == "volumeFog"
        or cvarName == "volumeFogInterior" then
        local num = tonumber(value)
        if value == true or value == "true" or num == 1 then
            return 1
        end
        return 0
    elseif cvarName == "volumeFogLevel" then
        local level = ClampNumber(value, 0, 3)
        if level == nil and db then
            level = ClampNumber(db.volumeFogLevel, 0, 3)
        end
        return math_floor((level or 2) + 0.5)
    elseif cvarName == "groundEffectDensity" then
        local density = ClampNumber(value, 16, 256)
        if density == nil and db then density = ClampNumber(db.groundEffectDensity, 16, 256) end
        return math_floor((density or 16) + 0.5)
    elseif cvarName == "groundEffectDist" then
        local distance = ClampNumber(value, 32, 600)
        if distance == nil and db then distance = ClampNumber(db.groundEffectDist, 32, 600) end
        return math_floor((distance or 70) + 0.5)
    elseif cvarName == "groundEffectFade" then
        local fade = ClampNumber(value, 0, 600)
        if fade == nil and db then fade = ClampNumber(db.groundEffectFade, 0, 600) end
        return math_floor((fade or 70) + 0.5)
    elseif cvarName == "cameraIndirectOffset" then
        return ClampNumber(value, 0, 10) or ((db and ClampNumber(db.cameraIndirectOffset, 0, 10)) or GetIndirectOffsetDefault())
    elseif cvarName == "test_cameraOverShoulder" then
        return ClampNumber(value, -15, 15) or 0
    elseif cvarName == "cameraView" then
        local view = tonumber(value)
        if view == 1 or view == 2 or view == 3 or view == 4 or view == 5 then
            return view
        end
        if Compat.SafeGetCVarDefault then
            return tonumber(Compat.SafeGetCVarDefault("cameraView")) or 1
        end
        return 1
    end

    local num = tonumber(value)
    return num ~= nil and num or value
end

local function SanitizeRuntimeProfile(db)
    if not db then return end

    local defaults = ns.Database and ns.Database.DEFAULTS
    local maxYards = (defaults and defaults.MAX_POSSIBLE_DISTANCE) or (Compat.MAX_CAMERA_YARDS or (USES_MODERN_API and 39 or 50))
    local defaultNormal = (defaults and defaults.BLIZZARD_DEFAULT_YARDS) or 20

    db.maxZoomFactor = ClampNumber(db.maxZoomFactor, 1, maxYards) or maxYards
    db.minZoomFactor = ClampNumber(db.minZoomFactor, 1, maxYards) or defaultNormal
    db.mountZoomFactor = ClampNumber(db.mountZoomFactor, 1, maxYards) or db.maxZoomFactor
    db.worldCombatZoomFactor = ClampNumber(db.worldCombatZoomFactor, 1, maxYards) or db.maxZoomFactor

    -- Clamp every activity's distance and return delay from the taxonomy. Note
    -- ns.Contexts is read here rather than through an upvalue: this function is
    -- defined above the file-level Contexts local.
    local contexts = ns.Contexts
    if contexts and contexts.DEFINITIONS then
        for _, def in pairs(contexts.DEFINITIONS) do
            db[def.distanceKey] = ClampNumber(db[def.distanceKey], 1, maxYards)
                or db.worldCombatZoomFactor
            db[def.delayKey] = ClampNumber(db[def.delayKey], 0, 10)
                or def.defaultDelay or 0.4
        end
    end

    db.groupCombatZoomFactor = nil
    db.moveViewDistance = ClampNumber(db.moveViewDistance, 20, 50) or 50
    db.cameraYawMoveSpeed = ClampNumber(db.cameraYawMoveSpeed, 1, 360) or (ClampNumber(SafeGetCVar("cameraYawMoveSpeed"), 1, 360) or 180)
    db.cameraPitchMoveSpeed = ClampNumber(db.cameraPitchMoveSpeed, 1, 360) or (ClampNumber(SafeGetCVar("cameraPitchMoveSpeed"), 1, 360) or 90)
    db.zoomTransitionTime = ClampNumber(db.zoomTransitionTime, 0, 2) or 0.5
    db.dismountDelay = ClampNumber(db.dismountDelay, 0, 10) or 0
    db.indoorZoomFactor = ClampNumber(db.indoorZoomFactor, 1, maxYards) or 12
    db.indoorReturnDelay = ClampNumber(db.indoorReturnDelay, 0, 10) or 1.5
    db.interactionZoomFactor = ClampNumber(db.interactionZoomFactor, 1, maxYards) or 8
    db.teleportZoomFactor = ClampNumber(db.teleportZoomFactor, 1, maxYards) or 6
    db.fishingZoomFactor = ClampNumber(db.fishingZoomFactor, 1, maxYards) or 12
    db.fishingReturnDelay = ClampNumber(db.fishingReturnDelay, 0, 10) or 1
    db.swimZoomFactor = ClampNumber(db.swimZoomFactor, 1, maxYards) or 12
    db.swimReturnDelay = ClampNumber(db.swimReturnDelay, 0, 10) or 1
    db.houseZoomFactor = ClampNumber(db.houseZoomFactor, 1, maxYards) or 10
    db.cityZoomFactor = ClampNumber(db.cityZoomFactor, 1, maxYards) or 20
    db.cityReturnDelay = ClampNumber(db.cityReturnDelay, 0, 10) or 2
    db.cameraIndirectOffset = ClampNumber(db.cameraIndirectOffset, 0, 10) or GetIndirectOffsetDefault()
    if IS_FOREVER then
        local envDefaults = defaults and defaults.FOREVER_ENVIRONMENT
        local densityDefault = envDefaults and tonumber(envDefaults.groundEffectDensity) or 16
        local distDefault = envDefaults and tonumber(envDefaults.groundEffectDist) or 70
        local fadeDefault = envDefaults and tonumber(envDefaults.groundEffectFade) or 70
        db.groundEffectDensity = math_floor((ClampNumber(db.groundEffectDensity, 16, 256) or densityDefault) + 0.5)
        db.groundEffectDist = math_floor((ClampNumber(db.groundEffectDist, 32, 600) or distDefault) + 0.5)
        db.groundEffectFade = math_floor((ClampNumber(db.groundEffectFade, 0, 600) or fadeDefault) + 0.5)
    end
end


local Contexts = ns.Contexts

local DISTANCE_PRESET_BINDINGS = {
    maxZoomFactor = "manualMaxPreset",
    minZoomFactor = "normalZoomPreset",
    mountZoomFactor = "mountZoomPreset",
}

-- One binding per activity, generated from ns.Contexts so the two lists cannot
-- disagree about which preset key belongs to which distance.
local COMBAT_CONTEXT_BY_DISTANCE_KEY = {}
local DELAY_KEYS = {}

if Contexts and Contexts.DEFINITIONS then
    for id, def in pairs(Contexts.DEFINITIONS) do
        DISTANCE_PRESET_BINDINGS[def.distanceKey] = def.presetKey
        COMBAT_CONTEXT_BY_DISTANCE_KEY[def.distanceKey] = id
        DELAY_KEYS[def.delayKey] = true
    end
end

local PRESET_ORDER = { "manual", "client_default", "close", "balanced", "far", "max" }

local function RoundHalfUp(value)
    if not value then return 0 end
    return math.floor(value + 0.5)
end

local function GetPresetDistanceValue(presetId, db, distanceKey)
    if presetId == nil or presetId == "manual" then
        return nil
    end

    local defaults = ns.Database and ns.Database.DEFAULTS
    local maxYards = (defaults and defaults.MAX_POSSIBLE_DISTANCE) or (Compat.MAX_CAMERA_YARDS or (USES_MODERN_API and 39 or 50))
    local defaultNormal = (defaults and defaults.BLIZZARD_DEFAULT_YARDS) or 20

    if presetId == "client_default" then
        if distanceKey == "maxZoomFactor" then
            return maxYards
        end
        return ClampNumber(defaultNormal, 1, maxYards) or defaultNormal
    elseif presetId == "close" then
        return ClampNumber(RoundHalfUp(maxYards * 0.35), 1, maxYards) or maxYards
    elseif presetId == "balanced" then
        return ClampNumber(RoundHalfUp(maxYards * 0.55), 1, maxYards) or maxYards
    elseif presetId == "far" then
        return ClampNumber(RoundHalfUp(maxYards * 0.75), 1, maxYards) or maxYards
    elseif presetId == "max" then
        return maxYards
    end

    return nil
end

local function GetDistancePresetId(db, distanceKey)
    if not db or not distanceKey then return "manual" end
    local presetKey = DISTANCE_PRESET_BINDINGS[distanceKey]
    if not presetKey then return "manual" end
    local presetId = db[presetKey]
    for _, validId in ipairs(PRESET_ORDER) do
        if presetId == validId then
            return presetId
        end
    end
    return "manual"
end

local function GetDistanceValue(db, distanceKey)
    if not db or not distanceKey then return nil, "manual", "manual" end

    local presetId = GetDistancePresetId(db, distanceKey)
    local manualValue = db[distanceKey]

    if presetId ~= "manual" then
        local presetValue = GetPresetDistanceValue(presetId, db, distanceKey)
        if presetValue ~= nil then
            return presetValue, "preset", presetId
        end
    end

    return manualValue, "manual", "manual"
end

local function GetContextDistanceKey(context)
    if Contexts and Contexts.GetDistanceKey then
        return Contexts:GetDistanceKey(context)
    end
    return "worldCombatZoomFactor"
end

function Functions:GetPresetChoices(distanceKey)
    local db = DB()
    local choices = {}
    for _, presetId in ipairs(PRESET_ORDER) do
        local yards = GetPresetDistanceValue(presetId, db, distanceKey)
        local label
        if presetId == "manual" then
            label = L["PRESET_MANUAL"] or "Manual"
        elseif presetId == "client_default" then
            label = string.format("%s (%.1f %s)", L["PRESET_CLIENT_DEFAULT"] or "Game Default", yards or 0, L["UI_YARDS_SHORT"])
        elseif presetId == "close" then
            label = string.format("%s (%.1f %s)", L["PRESET_CLOSE"] or "Close", yards or 0, L["UI_YARDS_SHORT"])
        elseif presetId == "balanced" then
            label = string.format("%s (%.1f %s)", L["PRESET_BALANCED"] or "Balanced", yards or 0, L["UI_YARDS_SHORT"])
        elseif presetId == "far" then
            label = string.format("%s (%.1f %s)", L["PRESET_FAR"] or "Far", yards or 0, L["UI_YARDS_SHORT"])
        elseif presetId == "max" then
            label = string.format("%s (%.1f %s)", L["PRESET_MAX"] or "Maximum", yards or 0, L["UI_YARDS_SHORT"])
        end
        choices[presetId] = label or presetId
    end
    return choices
end

function Functions:GetDistanceControlSnapshot(distanceKey)
    local db = DB()
    if not db then return nil end
    SanitizeRuntimeProfile(db)
    local effectiveValue, sourceType, presetId = GetDistanceValue(db, distanceKey)
    local manualValue = db[distanceKey]
    return {
        distanceKey = distanceKey,
        manualValue = manualValue,
        effectiveValue = effectiveValue or manualValue,
        sourceType = sourceType,
        presetId = presetId,
        isManual = (sourceType == "manual"),
    }
end


function Functions:GetPresetBindingKey(distanceKey)
    return DISTANCE_PRESET_BINDINGS[distanceKey]
end

function Functions:GetDistancePresetId(distanceKey)
    local db = DB()
    if not db then return "manual" end
    return GetDistancePresetId(db, distanceKey)
end

-- SoftTargetIconGameObject is a global client setting that gathering addons
-- (NodeSight Sparkles) also require. nil means "leave it to the game".
-- Stored on the module table: the main chunk is already at Lua 5.1's
-- 200-local limit.
function Functions.GetSoftTargetIconsDesired(db)
    local mode = db and db.softTargetIconsMode
    if mode == "on" then return 1 end
    if mode == "off" then return 0 end
    return nil
end

-- resampleAlwaysSharpen is a global graphics CVar. nil means "leave it to the
-- game" (the default), so graphics presets and other addons keep control.
function Functions.GetSharpenDesired(db)
    local mode = db and db.resampleAlwaysSharpenMode
    if mode == "on" then return 1 end
    if mode == "off" then return 0 end
    return nil
end

function Functions:GetSoftTargetIconsState()
    local db = DB()
    return {
        mode = (db and db.softTargetIconsMode) or "game",
        desired = Functions.GetSoftTargetIconsDesired(db),
        live = SafeGetCVar("SoftTargetIconGameObject"),
        supported = Compat.SupportsSoftTargetIcons and Compat.SupportsSoftTargetIcons() or false,
    }
end

local function UpdateCVar(key, value)
    key = CanonicalCVarName(key)

    local db = DB()
    local normalizedValue = NormalizeManagedCVarValue(key, value, db)
    if normalizedValue == nil then return end

    local currentValue = SafeGetCVar(key)
    if currentValue == nil then return end

    local strValue = tostring(normalizedValue)

    if type(normalizedValue) == "number" then
        local numCurrent = tonumber(currentValue)
        if numCurrent and math_abs(numCurrent - normalizedValue) < 0.005 then
            return
        end
    else
        if currentValue == strValue then return end
    end

    local guard = ns.CVarGuard
    if guard and guard.BeginInternalWrite then
        guard:BeginInternalWrite()
    end

    isInternalUpdate = true
    local written = SafeSetCVar(key, normalizedValue)
    Functions:PerfCount("cvarWrites")
    isInternalUpdate = false
    if written ~= false then
        -- The client may store a clamped/reformatted value: remember both.
        Functions:NoteInternalCVarWrite(key, normalizedValue, SafeGetCVar(key))
    end

    if guard and guard.EndInternalWrite then
        guard:EndInternalWrite()
    end
end

-- ActionCam outputs are different from ordinary managed CVars: the player or a
-- second camera addon may already have a shoulder/pitch value before MCD takes
-- control. Capture that value once and let CVarGuard restore it when MCD stops
-- managing the output, instead of assuming zero is always the correct teardown.
-- These are methods rather than more top-level locals because Functions.lua is
-- already close to Lua 5.1's 200-local limit for one chunk.
-- Every client raises Blizzard's experimental-camera warning when a test_*
-- CVar is turned on, and its Disable button calls ResetTestCvars(): one click
-- wiped the shoulder offset and dynamic pitch MCD had just applied. Only the
-- warning raised by MCD's own write (within 0.35 s) is hidden; a change the
-- player makes still shows it.
function Functions:ArmExperimentalCameraWarningSuppression()

    local now = (GetTime and GetTime()) or 0
    self._experimentalCameraSuppressUntil = now + 0.35

    if not self._experimentalCameraHookInstalled
        and type(hooksecurefunc) == "function"
        and type(_G.StaticPopup_Show) == "function" then
        local ok = pcall(hooksecurefunc, "StaticPopup_Show", function(which)
            if which ~= "EXPERIMENTAL_CVAR_WARNING" then return end
            local deadline = Functions._experimentalCameraSuppressUntil or 0
            local current = (GetTime and GetTime()) or 0
            if current <= deadline and type(_G.StaticPopup_Hide) == "function" then
                pcall(_G.StaticPopup_Hide, which)
            end
        end)
        self._experimentalCameraHookInstalled = ok and true or false
    end
end

function Functions:HideOwnExperimentalCameraWarning()
    local deadline = self._experimentalCameraSuppressUntil or 0
    local now = (GetTime and GetTime()) or 0
    if now <= deadline and type(_G.StaticPopup_Hide) == "function" then
        pcall(_G.StaticPopup_Hide, "EXPERIMENTAL_CVAR_WARNING")
    end
end

function Functions:UpdateOwnedActionCamCVar(key, value)
    self:ArmExperimentalCameraWarningSuppression()
    local guard = ns.CVarGuard
    if guard and guard.CaptureActionCamOutput then
        guard:CaptureActionCamOutput(key)
    end

    UpdateCVar(key, value)
    self:HideOwnExperimentalCameraWarning()

    if guard and guard.RecordActionCamOutputWrite then
        guard:RecordActionCamOutputWrite(key)
    end
end

function Functions:RestoreOwnedActionCamCVar(key)
    local guard = ns.CVarGuard
    if guard and guard.RestoreActionCamOutput then
        return guard:RestoreActionCamOutput(key)
    end
    return false
end

-- =====================================================================
-- 7) MOUNT / TRAVEL DETECT
-- =====================================================================
-- Skyriding detection.
--
-- C_PlayerInfo.GetGlidingInfo() is the client's own answer (Blizzard's vigor,
-- motion-sickness and skyriding tutorial code all use it): canGlide is true
-- while the player is on a skyriding-capable mount or form, in Skyriding
-- flight style, in an area that allows it; isGliding while airborne. Its
-- returns are documented as plain (not secret) on Retail 12.x, PTR and Forever.
--
-- The old check never used it. It trusted an optional LibMountInfo first - and
-- returned that library's FALSE as final, so an outdated or unaware copy
-- disabled the mode outright - then the "Flight Style: Skyriding/Steady"
-- auras, which only describe the chosen style (true on a ground mount too,
-- unreadable under 12.x aura restrictions). The auras and the library are now
-- fallbacks for clients without the gliding API, and only a positive answer
-- from them counts.
-- (Fields, not locals: this file's main chunk is at Lua 5.1's 200-local limit.)
Functions.SKYRIDING_STYLE_AURA = 404464
Functions.STEADY_STYLE_AURA = 404468

function Functions:ReadGlidingCapability()
    local playerInfo = _G.C_PlayerInfo
    if type(playerInfo) ~= "table" or type(playerInfo.GetGlidingInfo) ~= "function" then
        return nil
    end
    local ok, isGliding, canGlide = pcall(playerInfo.GetGlidingInfo)
    if not ok or Compat.IsSecret(isGliding) or Compat.IsSecret(canGlide) then
        return nil
    end
    if isGliding == nil and canGlide == nil then return nil end
    return (isGliding or canGlide) and true or false
end

function Functions:IsSkyriding()
    local capability = self:ReadGlidingCapability()
    if capability ~= nil then
        return capability
    end

    if SafeBoolCall(IsMounted) and LibMountInfo and LibMountInfo.IsSkyriding then
        local ok, result = pcall(LibMountInfo.IsSkyriding, LibMountInfo)
        if ok and Compat.IsTruthy(result) then
            return true
        end
    end

    if (C_UnitAuras and (C_UnitAuras.GetPlayerAuraBySpellID or C_UnitAuras.GetAuraDataByIndex)) or type(_G.UnitBuff) == "function" then
        if HasPlayerAura(Functions.STEADY_STYLE_AURA) then return false end
        if HasPlayerAura(Functions.SKYRIDING_STYLE_AURA) then
            -- The style aura alone is also present on ground mounts.
            return self:IsFlyingMountActive() and true or false
        end
    end

    return false
end

function Functions:GetMountZoomMode(db)
    local mode = db and db.mountZoomMode
    if mode == MOUNT_ZOOM_MODE_FLYING or mode == MOUNT_ZOOM_MODE_SKYRIDING or mode == MOUNT_ZOOM_MODE_FORMS then
        return mode
    end
    return MOUNT_ZOOM_MODE_ALL
end

local activeMountCache = {
    expiresAt = 0,
    mounted = false,
    mountID = nil,
    mountTypeID = nil,
    isFlying = false,
    -- Survives cache expiry on purpose: it is only a hint for where to look
    -- first, and it is re-validated with GetMountInfoByID before being trusted.
    lastKnownMountID = nil,
}

function Functions:InvalidateMountCache()
    activeMountCache.expiresAt = 0
end

function Functions:GetActiveMountID()
    local mounted = SafeBoolCall(IsMounted)
    if not mounted or not C_MountJournal or not C_MountJournal.GetMountIDs or not C_MountJournal.GetMountInfoByID then
        activeMountCache.mounted = mounted
        activeMountCache.mountID = nil
        activeMountCache.mountTypeID = nil
        activeMountCache.isFlying = false
        activeMountCache.expiresAt = 0
        return nil
    end

    local now = GetTime and GetTime() or 0
    if activeMountCache.expiresAt > now and activeMountCache.mounted == mounted then
        return activeMountCache.mountID
    end

    -- Two cost fixes over the old scan.
    --
    -- 1. Check the previously active mount first. Re-summoning the same mount is
    --    overwhelmingly the common case, and it turns a full journal walk into a
    --    single lookup.
    -- 2. One pcall around the whole loop instead of one per mount. A large
    --    collection is well over a thousand entries, so the old version paid
    --    1000+ pcalls per rebuild - and this rebuilds several times a second
    --    while mounted.
    local mountID = nil

    local lastID = activeMountCache.lastKnownMountID
    if lastID then
        local okLast, _, _, _, lastActive = pcall(C_MountJournal.GetMountInfoByID, lastID)
        if okLast and lastActive then
            mountID = lastID
        end
    end

    if not mountID then
        local function ScanJournal()
            local mountIDs = C_MountJournal.GetMountIDs()
            if type(mountIDs) ~= "table" then return nil end
            for _, id in ipairs(mountIDs) do
                local _, _, _, isActive = C_MountJournal.GetMountInfoByID(id)
                if isActive then
                    return id
                end
            end
            return nil
        end

        local okScan, scanned = pcall(ScanJournal)
        mountID = okScan and scanned or nil
    end

    activeMountCache.lastKnownMountID = mountID or activeMountCache.lastKnownMountID

    activeMountCache.mounted = mounted
    activeMountCache.mountID = mountID
    activeMountCache.mountTypeID = nil
    activeMountCache.isFlying = false
    activeMountCache.expiresAt = now + 0.35

    return mountID
end

function Functions:IsFlyingMountActive()
    local mountID = self:GetActiveMountID()
    if not mountID or not C_MountJournal or not C_MountJournal.GetMountInfoExtraByID then
        return false, nil, mountID
    end

    if activeMountCache.mountID == mountID and activeMountCache.mountTypeID ~= nil then
        return activeMountCache.isFlying, activeMountCache.mountTypeID, mountID
    end

    local ok, _, _, _, _, mountTypeID = pcall(C_MountJournal.GetMountInfoExtraByID, mountID)
    if not ok then
        return false, nil, mountID
    end

    activeMountCache.mountTypeID = mountTypeID
    activeMountCache.isFlying = (mountTypeID and FLYCAM_FLYING_MOUNT_TYPES[mountTypeID]) and true or false

    return activeMountCache.isFlying, mountTypeID, mountID
end

function Functions:IsDragonRacingRaceActive()
    if not SafeBoolCall(IsMounted) then
        return false
    end

    if (C_UnitAuras and (C_UnitAuras.GetPlayerAuraBySpellID or C_UnitAuras.GetAuraDataByIndex)) or type(_G.UnitBuff) == "function" then
        for spellID in pairs(DRAGONRACING_RACE_AURAS) do
            if HasPlayerAura(spellID) then
                return true
            end
        end
    end

    -- AuraUtil.ForEachAura walks auras by index. As of 12.1, every index-, slot-
    -- and instanceID-based aura lookup raises a Lua error whenever auras are
    -- secret - which is exactly when a dragonriding race is running. The
    -- spellID path above already covers every ID in DRAGONRACING_RACE_AURAS on
    -- those clients, so the scan is now a fallback only for builds that lack
    -- GetPlayerAuraBySpellID (Classic flavors and pre-Midnight retail).
    local hasSpellIDLookup = C_UnitAuras and C_UnitAuras.GetPlayerAuraBySpellID and true or false

    if AuraUtil and AuraUtil.ForEachAura and not hasSpellIDLookup then
        local canaccessvalue = _G.canaccessvalue
        -- was misspelled as _G.isecretvalue, which silently disabled this guard
        -- and let secret aura spellIDs reach the table lookup below.
        local issecretvalue = _G.issecretvalue
        local inRace = false

        local function HasSafeDragonracingAuraSpellID(spellId)
            -- Test secrecy before any comparison/table-key operation.
            if issecretvalue then
                local okSecret, isSecret = pcall(issecretvalue, spellId)
                if not okSecret or isSecret then
                    return false
                end
            end
            if spellId == nil then
                return false
            end

            local ok, result = pcall(function()
                return DRAGONRACING_RACE_AURAS[spellId]
            end)

            return ok and result == true
        end

        local function CheckAura(auraData)
            if canaccessvalue and not canaccessvalue(auraData) then
                return
            end

            local spellId = auraData and auraData.spellId
            if HasSafeDragonracingAuraSpellID(spellId) then
                inRace = true
                return true
            end
        end

        pcall(AuraUtil.ForEachAura, "player", "HELPFUL", nil, CheckAura, true)
        if inRace then
            return true
        end
    end

    return false
end

function Functions:IsFlyingTravelContext()
    if self:IsSkyriding() then
        return true
    end

    local isFlyingMount = self:IsFlyingMountActive()
    if isFlyingMount then
        return true
    end

    local formIndex = GetShapeshiftForm and GetShapeshiftForm() or nil
    if formIndex and formIndex > 0 and GetShapeshiftFormInfo then
        local spellID = GetShapeshiftFormSpellID(formIndex)
        if spellID and FLYING_TRAVEL_FORM_IDS[spellID] then
            return true
        end
    end

    if (C_UnitAuras and (C_UnitAuras.GetPlayerAuraBySpellID or C_UnitAuras.GetAuraDataByIndex)) or type(_G.UnitBuff) == "function" then
        for spellID in pairs(FLYING_TRAVEL_BUFF_IDS) do
            if HasPlayerAura(spellID) then
                return true
            end
        end
    end

    return false
end

function Functions:IsPlayerMounted()
    if SafeBoolCall(IsMounted) then return true end
    return LibMountInfo and SafeBoolCall(LibMountInfo.IsMounted, LibMountInfo) or false
end

function Functions:IsTravelFormOnlyActive()
    if self:IsPlayerMounted() then return false end

    local formIndex = GetShapeshiftForm and GetShapeshiftForm() or nil
    if formIndex and formIndex > 0 and GetShapeshiftFormInfo then
        local spellID = GetShapeshiftFormSpellID(formIndex)
        if spellID and TRAVEL_FORM_IDS[spellID] then
            return true
        end
    end

    -- HasPlayerAura already falls back to the indexed scan (and UnitBuff) on
    -- clients without GetPlayerAuraBySpellID.
    if (C_UnitAuras and (C_UnitAuras.GetPlayerAuraBySpellID or C_UnitAuras.GetAuraDataByIndex)) or type(_G.UnitBuff) == "function" then
        for spellID in pairs(TRAVEL_BUFF_IDS) do
            if HasPlayerAura(spellID) then
                return true
            end
        end
    end

    return false
end

function Functions:ShouldUseMountZoom(db, knownTravelActive)
    local travelActive = knownTravelActive
    if travelActive == nil then
        travelActive = IsInTravelForm()
    end
    if not travelActive then
        return false
    end

    local mode = self:GetMountZoomMode(db)
    if mode == MOUNT_ZOOM_MODE_SKYRIDING then
        return self:IsSkyriding() or self:IsDragonRacingRaceActive()
    elseif mode == MOUNT_ZOOM_MODE_FLYING then
        return self:IsFlyingTravelContext()
    elseif mode == MOUNT_ZOOM_MODE_FORMS then
        return self:IsTravelFormOnlyActive()
    end

    return true
end

function Functions:ShouldUseDragonRacingFirstPerson(db)
    if not (db and db.autoMountZoom and db.dragonRacingRaceFirstPerson) then
        return false
    end

    if not self:IsDragonRacingRaceActive() then
        return false
    end

    return self:IsFlyingTravelContext()
end

function IsInTravelForm()
    if Functions:IsPlayerMounted() then return true end

    local formIndex = GetShapeshiftForm and GetShapeshiftForm() or nil
    if formIndex and formIndex > 0 and GetShapeshiftFormInfo then
        local spellID = GetShapeshiftFormSpellID(formIndex)
        if spellID and TRAVEL_FORM_IDS[spellID] then return true end
    end

    for spellID in pairs(TRAVEL_BUFF_IDS) do
        if HasPlayerAura(spellID) then return true end
    end

    return false
end

-- =====================================================================
-- 8) TRANSITIONS (fix race conditions)
-- =====================================================================
local function CancelTransition()
    runtimeCache.pendingZoomCap = nil
    pendingReturnInfo = nil
    if CameraStateController and CameraStateController.ClearPendingReturn then
        CameraStateController:ClearPendingReturn()
        CameraStateController:TouchTransition()
    end

    if not transitionTimer then return end

    if type(transitionTimer) == "table" and type(transitionTimer.Cancel) == "function" then
        pcall(function() transitionTimer:Cancel() end)
    end

    transitionTimer = nil
end

local function ScheduleTransition(delay, callback)
    CancelTransition()

    if not (C_Timer and (C_Timer.NewTimer or C_Timer.After)) then
        callback()
        return
    end

    if C_Timer.NewTimer then
        transitionTimer = C_Timer.NewTimer(delay, function()
            transitionTimer = nil
            callback()
        end)
        return
    end

    local token = {}
    transitionTimer = token
    C_Timer.After(delay, function()
        if transitionTimer ~= token then return end
        transitionTimer = nil
        callback()
    end)
end
local function GetCombatReturnDelay(db, context)
    if not db then return 0 end

    if Contexts and Contexts.GetDelayKey then
        local value = tonumber(db[Contexts:GetDelayKey(context)])
        if value then return value end
    end

    return db.worldCombatReturnDelay or 0
end

-- =====================================================================
-- ADAPTIVE RETURN DELAY
-- =====================================================================
-- The problem this solves: while farming, mobs are spaced far enough apart that
-- combat genuinely drops between them. The fixed return delay (0.4s in the open
-- world) expires during that lull, the camera zooms all the way in, and the next
-- pull immediately zooms it back out. The result is a camera that pumps in and
-- out on every mob even though the player never stopped fighting.
--
-- Raising the fixed delay is not a fix: it would also make the camera linger
-- after the player has genuinely finished, and the right value differs per zone,
-- per class, and per pull.
--
-- Instead, measure the player's actual rhythm. Every time combat restarts we
-- record how long the lull was. If those lulls keep being short, we are farming,
-- so the return delay grows to cover them and the camera simply stays out. When
-- the lulls stop arriving the samples age out and the delay returns to the
-- configured value on its own.
-- All rhythm state lives in one table: Lua 5.1 allows only 200 locals per chunk
-- and this file is already close to that ceiling.
local rhythm = {
    gaps = {},          -- ring buffer of recent lull lengths
    at = {},            -- when each lull ended, for ageing
    count = 0,
    lastEndAt = nil,
    lastApplied = nil,  -- last adaptive delay actually used, for /mcd status

    SAMPLES = 5,        -- a few pulls is enough to establish a rhythm
    GAP_MAX = 12,       -- a longer lull is a break, not a farming gap
    WINDOW = 45,        -- samples older than this stop counting
    MARGIN = 0.6,       -- headroom over the observed lull
    MIN_SAMPLES = 2,    -- one long lull must not trigger farming mode
}

local function ResetCombatRhythm()
    for i = 1, rhythm.SAMPLES do
        rhythm.gaps[i] = nil
        rhythm.at[i] = nil
    end
    rhythm.count = 0
    rhythm.lastEndAt = nil
    rhythm.lastApplied = nil
end

-- Called when the zoom state leaves combat.
local function NoteCombatEnded()
    rhythm.lastEndAt = (GetTime and GetTime()) or nil
end

-- Called when the zoom state enters combat. The interesting number is how long
-- the player was out of combat before this pull.
local function NoteCombatStarted()
    local now = (GetTime and GetTime()) or nil
    if not now or not rhythm.lastEndAt then
        rhythm.lastEndAt = nil
        return
    end

    local gap = now - rhythm.lastEndAt
    rhythm.lastEndAt = nil

    -- Ignore lulls long enough to mean the player actually stopped. Recording
    -- them would inflate the delay long after farming ended.
    if gap <= 0 or gap > rhythm.GAP_MAX then
        return
    end

    rhythm.count = rhythm.count + 1
    local slot = ((rhythm.count - 1) % rhythm.SAMPLES) + 1
    -- Parallel arrays rather than a table per sample: this runs on every pull,
    -- and a farming session is thousands of pulls of needless garbage.
    rhythm.gaps[slot] = gap
    rhythm.at[slot] = now
end

-- Returns the delay to actually use, and whether adaptation changed it.
local function GetAdaptiveReturnDelay(db, context)
    local base = GetCombatReturnDelay(db, context)

    if not db or db.adaptiveCombatReturn == false then
        return base, false
    end

    local now = (GetTime and GetTime()) or 0
    if now == 0 then return base, false end

    -- Use the LONGEST recent lull, not the average: the delay has to cover the
    -- worst gap seen, otherwise the camera still snaps in on the slowest pull.
    local longest, samples = 0, 0
    for i = 1, rhythm.SAMPLES do
        local gap = rhythm.gaps[i]
        if gap and (now - rhythm.at[i]) <= rhythm.WINDOW then
            samples = samples + 1
            if gap > longest then longest = gap end
        end
    end

    if samples < rhythm.MIN_SAMPLES then
        return base, false
    end

    local cap = tonumber(db.adaptiveCombatReturnMax) or 5
    local adaptive = math.min(cap, longest + rhythm.MARGIN)

    if adaptive <= base then
        rhythm.lastApplied = nil
        return base, false
    end

    rhythm.lastApplied = adaptive
    return adaptive, true
end

-- Diagnostics for /mcd status.
local function GetRhythmStatus(db)
    local now = (GetTime and GetTime()) or 0
    local longest, samples = 0, 0
    for i = 1, rhythm.SAMPLES do
        local gap = rhythm.gaps[i]
        if gap and (now - rhythm.at[i]) <= rhythm.WINDOW then
            samples = samples + 1
            if gap > longest then longest = gap end
        end
    end
    return samples, longest, rhythm.lastApplied,
        (db and db.adaptiveCombatReturn ~= false) and true or false
end

local function GetPendingReturnRemaining()
    if not pendingReturnInfo or not pendingReturnInfo.fireAt or not GetTime then
        return 0
    end
    return math.max(0, pendingReturnInfo.fireAt - GetTime())
end


local function NormalizeTargetYards(targetYards)
    local defaults = ns.Database and ns.Database.DEFAULTS
    local maxYards = (defaults and defaults.MAX_POSSIBLE_DISTANCE) or (Compat.MAX_CAMERA_YARDS or (USES_MODERN_API and 39 or 50))
    return ClampNumber(targetYards, 1, maxYards) or maxYards
end

local function ApplyZoomCap(targetYards)
    Functions._capApplied = true
    targetYards = NormalizeTargetYards(targetYards)
    local targetFactor = targetYards / CONVERSION_RATIO

    -- Reactive Zoom keeps its own target zoom. Moving the cap underneath it
    -- would leave that target outside the new range, and the next wheel notch
    -- would ease back to a distance the player can no longer reach.
    if ns.ReactiveZoom and ns.ReactiveZoom.ResetTarget then
        ns.ReactiveZoom:ResetTarget()
    end

    if SafeGetCVar("cameraDistanceMaxZoomFactor") ~= nil then
        UpdateCVar("cameraDistanceMaxZoomFactor", targetFactor)
    end

    if SafeGetCVar("cameraDistanceMax") ~= nil then
        UpdateCVar("cameraDistanceMax", targetYards)
    end
end

local function IsZoomCapAligned(targetYards)
    targetYards = NormalizeTargetYards(targetYards)
    local targetFactor = targetYards / CONVERSION_RATIO
    local currentFactor = SafeGetCVar("cameraDistanceMaxZoomFactor")
    local currentMax = SafeGetCVar("cameraDistanceMax")

    if currentFactor ~= nil and math_abs(currentFactor - targetFactor) > 0.01 then
        return false
    end

    if currentMax ~= nil and math_abs(currentMax - targetYards) > 0.1 then
        return false
    end

    return true
end

local function ApplyZoomTransition(targetYards, transitionTime, capYards)
    -- A restored zoom may sit inside the configured range (or at first person).
    -- Keep the allowed wheel range separate from the animation's destination.
    -- First person is reported as 0 or a float residue just above it (3e-15);
    -- clamping that up to the 1-yard minimum turned a restored first-person
    -- view into a 1-yard third-person one.
    local requested = tonumber(targetYards) or 0
    targetYards = requested < 1 and math.max(0, requested) or NormalizeTargetYards(requested)
    capYards = NormalizeTargetYards(capYards or targetYards)
    targetYards = math.min(targetYards, capYards)
    Functions:PerfCount("cameraAnimations")
    lastAutoAppliedZoomYards = targetYards
    lastAutoAppliedAt = (GetTime and GetTime() or 0)
    -- Until this moment the camera is still travelling to targetYards on the
    -- addon's behalf (LibCamera caps its speed at 50 yd/s).
    local startZoom = Functions:ReadCameraZoom()
    Functions._autoMoveEndsAt = lastAutoAppliedAt
        + math.max(tonumber(transitionTime) or 0, startZoom and math_abs(startZoom - targetYards) / 50 or 0) + 0.15

    local targetFactor = capYards / CONVERSION_RATIO
    local currentFactor = SafeGetCVar("cameraDistanceMaxZoomFactor")

    if currentFactor == nil then
        currentFactor = targetFactor
    end

    -- If we are shrinking max factor, do zoom first then lower cap (prevents snap)
    if targetFactor < currentFactor then
        if LibCamera and LibCamera.SetZoomUsingCVar then
            SafeLibCall(LibCamera, "SetZoomUsingCVar", targetYards, transitionTime)
        end

        local myToken = stateToken
        -- The native move starts next frame and speed is limited to 50 yd/s.
        -- Do not lower the ceiling halfway through a fast long-distance move.
        local current = Functions:ReadCameraZoom()
        local travel = current and math_abs(current - targetYards) / 50 or 0
        ScheduleTransition(math.max(transitionTime or 0, travel) + 0.05, function()
            -- If state changed since scheduling, ignore (prevents stale restore)
            if myToken ~= stateToken then return end
            runtimeCache.pendingZoomCap = nil
            if not Functions:IsGameCameraActive() then ApplyZoomCap(capYards) end
        end)
        runtimeCache.pendingZoomCap = transitionTimer and capYards or nil
    else
        ApplyZoomCap(capYards)
        if LibCamera and LibCamera.SetZoomUsingCVar then
            SafeLibCall(LibCamera, "SetZoomUsingCVar", targetYards, transitionTime)
        end
    end
end

local function ApplyManualCameraCapOnly(targetYards, reason)
    -- Manual mode must only update the maximum camera cap.
    -- It must not call LibCamera, CameraZoomIn/Out, or change cameraZoomSpeed;
    -- otherwise the addon fights normal mouse-wheel zooming.
    targetYards = NormalizeTargetYards(targetYards)
    lastAutoAppliedZoomYards = nil
    ApplyZoomCap(targetYards)
    Functions:logMessage("debug", "Manual camera cap only: " .. tostring(reason or "manual") .. " -> " .. tostring(targetYards))
    return targetYards
end

function Functions:ApplyManualCameraCapOnly(reason)
    if self:IsGameCameraActive() then return end
    local db = DB()
    if not db then return nil end
    SanitizeRuntimeProfile(db)
    local maxYards = (ns.Database and ns.Database.DEFAULTS and ns.Database.DEFAULTS.MAX_POSSIBLE_DISTANCE) or (Compat.MAX_CAMERA_YARDS or (USES_MODERN_API and 39 or 50))
    local manualTargetYards = (GetDistanceValue(db, "maxZoomFactor")) or db.maxZoomFactor or maxYards
    return ApplyManualCameraCapOnly(manualTargetYards, reason or "manual")
end

-- =====================================================================
-- 9) EVENT THROTTLING
-- =====================================================================
-- `reason` (optional) is forwarded to AdjustCamera. Without one a forced pass
-- is a "manual_update" that re-applies the target distance even when nothing
-- changed; "world_refresh" re-evaluates the situation and moves the camera
-- only when the state or its target changed.
function Functions:ScheduleStabilizedUpdate(delays, forceNow, reason)
    if not C_Timer or not C_Timer.After then
        if forceNow then
            self:AdjustCamera(true, reason)
        else
            self:RequestUpdate()
        end
        return
    end

    refreshBurstToken = refreshBurstToken + 1
    local myToken = refreshBurstToken
    local burstDelays = delays or { 0, 0.2, 0.8 }

    for _, delay in ipairs(burstDelays) do
        C_Timer.After(delay, function()
            if myToken ~= refreshBurstToken then return end
            if forceNow then
                Functions:AdjustCamera(true, reason)
            else
                Functions:RequestUpdate()
            end
        end)
    end
end

-- `scope` follows InvalidateRuntimeCaches: "combat-only" (player aura) keeps
-- the group-combat cache, anything else drops everything.
function Functions:RequestUpdate(scope)
    self:InvalidateRuntimeCaches(scope)
    if updatePending then return end
    updatePending = true
    updateFrame:Show()
end

-- Errors here used to reach the default error handler unprotected. Because this
-- pass is re-queued by events that keep firing (combat, auras, zoning), a single
-- bad state resolve turned into a wall of identical errors and every subsequent
-- camera update in that frame was skipped. Now one failure is reported at most
-- once every 10s and the other half of the pass still runs.
local lastUpdateErrorAt = {}

local function RunGuarded(func, label, ...)
    local ok, err = pcall(func, ...)
    if ok then return true end

    local now = (GetTime and GetTime()) or 0
    local previous = lastUpdateErrorAt[label] or 0
    if now == 0 or (now - previous) > 10 then
        lastUpdateErrorAt[label] = now
        Functions:logMessage("error", label .. ": " .. tostring(err))
    end
    return false
end

updateFrame:SetScript("OnUpdate", function(self)
    if not updatePending then
        self:Hide()
        return
    end
    updatePending = false
    self:Hide()

    Functions:EnsureGroupCombatWatch()

    -- Always refresh ActionCam too, so shoulder mode can switch on combat enter/leave.
    -- Pass methods directly instead of allocating two closures for every update.
    RunGuarded(Functions.UpdateActionCam, "UpdateActionCam", Functions)
    RunGuarded(Functions.UpdateSmartZoomState, "UpdateSmartZoomState", Functions, "auto_update")
end)

-- =====================================================================
-- 10) COMBAT DETECT (group-safe)
-- =====================================================================
-- true / false / nil(unknown). An API that is missing, errors or returns a
-- secret value is "unknown", never a proven "no".
function Functions.ReadTriState(func, ...)
    if type(func) ~= "function" then return nil, "missing" end
    local ok, value = pcall(func, ...)
    if not ok then return nil, "error" end
    if Compat.IsSecret and Compat.IsSecret(value) then
        Functions:PerfCount("secretReads")
        return nil, "secret"
    end
    return IsTruthySafe(value)
end

-- True when the last group scan could read no member at all (secret values in
-- protected Midnight instances, zoning). Group combat is then unknown, not "no".
function Functions:IsGroupCombatUnavailable()
    return runtimeCache.groupCombatUnavailable and true or false
end

-- Personal combat from PLAYER_REGEN_DISABLED/ENABLED, seeded on world entry.
-- Used only when UnitAffectingCombat("player") cannot be read.
Functions._playerCombatEvent = nil
function Functions:SetPlayerCombatEvent(inCombat)
    self._playerCombatEvent = inCombat and true or false
end

-- A group member fighting somewhere else in the zone is not the player's
-- fight. Outside instances a member the client reports as out of range
-- (UnitInRange: inRange=false with the range actually checked) is ignored.
-- Unknown, secret or missing range data keeps the member, as before.
function Functions.IsMemberOutOfRange(unit)
    local unitInRange = _G.UnitInRange
    if type(unitInRange) ~= "function" then return false end
    local ok, inRange, checked = pcall(unitInRange, unit)
    if not ok or Compat.IsSecret(inRange) or Compat.IsSecret(checked) then return false end
    if checked == nil then return inRange == false end
    return (checked and not inRange) and true or false
end

function Functions:IsGroupCombatDataIncomplete()
    return runtimeCache.groupCombatIncomplete and true or false
end
function Functions:IsGroupInCombat()
    -- This helper is intentionally GROUP-ONLY. Personal combat should be
    -- checked separately. The result is cached very briefly because the same
    -- camera pass can ask for it from ActionCam, Smart Zoom and status logic.
    local inRaid = SafeBoolCall(IsInRaid)
    local inGroup = (not inRaid) and SafeBoolCall(IsInGroup)
    local memberCount = 0
    if inRaid then
        memberCount = tonumber(SafeValueCall(GetNumGroupMembers)) or 0
    elseif inGroup then
        memberCount = tonumber(SafeValueCall(GetNumSubgroupMembers)) or 0
    end

    local key = (inRaid and "raid" or (inGroup and "party" or "solo")) .. ":" .. tostring(memberCount)
    local now = GetTime and GetTime() or 0

    if runtimeCache.groupCombatKey == key
        and runtimeCache.groupCombatExpiresAt > now
        and runtimeCache.groupCombat ~= nil then
        return runtimeCache.groupCombat
    end

    local result = false
    local incomplete = false
    local readable = 0
    local reads = 0
    local ReadTriState = Functions.ReadTriState
    local filterRange = memberCount > 0 and not SafeIsInInstance()
    local IsMemberOutOfRange = Functions.IsMemberOutOfRange

    -- Roster counts already define which raid/party unit tokens can exist, so
    -- UnitExists() was pure duplicate work. Prebuilt unit-token arrays also avoid
    -- allocating "raid"..i / "party"..i strings on every scan. Group-unit API
    -- returns may be secret on modern clients, so each value still goes through
    -- the secret-safe helper; an unreadable member is ignored instead of aborting
    -- the whole scan.
    -- A member whose identity cannot be established is NOT counted as a proven
    -- ally: on a failed UnitIsUnit the player's own combat used to be reported
    -- as group combat. A readable positive ally always wins; unreadable values
    -- only mark the result incomplete for diagnostics.
    local function ScanRaid(count)
        for i = 1, count do
            local unit = RAID_UNITS[i]
            local isSelf = ReadTriState(UnitIsUnit, unit, "player")
            if isSelf == nil then
                incomplete = true
            elseif not isSelf and not (filterRange and IsMemberOutOfRange(unit)) then
                reads = reads + 1
                local fighting = ReadTriState(UnitAffectingCombat, unit)
                if fighting then return true end
                if fighting == nil then incomplete = true else readable = readable + 1 end
            end
        end
        return false
    end

    local function ScanParty(count)
        for i = 1, count do
            local unit = PARTY_UNITS[i]
            if not (filterRange and IsMemberOutOfRange(unit)) then
                reads = reads + 1
                local fighting = ReadTriState(UnitAffectingCombat, unit)
                if fighting then return true end
                if fighting == nil then incomplete = true else readable = readable + 1 end
            end
        end
        return false
    end

    -- An active boss encounter is its own signal (raidEncounter below); it is
    -- not evidence that another member is in combat.
    if inRaid then
        result = ScanRaid(math.min(memberCount, 40))
    elseif inGroup then
        result = ScanParty(math.min(memberCount, 4))
    end

    -- Zoning/loading can make every member unreadable at once. That is no
    -- evidence that the group left combat: keep the last readable answer.
    if memberCount > 0 then
        Functions:PerfCount("rosterScans")
        Functions:PerfCount("memberReads", reads)
    end

    local positiveAlly = result
    if not result and incomplete and readable == 0 and memberCount > 0 then
        result = runtimeCache.groupCombatLastKnown and true or false
    elseif readable > 0 or result then
        runtimeCache.groupCombatLastKnown = result
    end
    if memberCount == 0 then runtimeCache.groupCombatLastKnown = nil end
    runtimeCache.groupCombatUnavailable = (memberCount > 0 and readable == 0 and not positiveAlly and incomplete) or nil

    runtimeCache.groupCombatKey = key
    runtimeCache.groupCombatIncomplete = incomplete and not positiveAlly
    runtimeCache.groupCombat = result
    runtimeCache.groupCombatExpiresAt = now + GROUP_COMBAT_CACHE_SECONDS

    return result
end

-- ---------------------------------------------------------------------
-- Group combat watch
-- ---------------------------------------------------------------------
-- A party member entering/leaving combat while the player stays out of it
-- produced no event the camera listened to, so the controller kept its old
-- state until the roster changed. UNIT_FLAGS (Core.lua) covers members in
-- range; this bounded poll covers missed or out-of-range signals and only runs
-- while grouped with a consumer of the group trigger.
Functions._groupWatch = { running = false, last = nil, interval = 0.5 }

function Functions:NeedsGroupCombatWatch()
    local db = DB()
    if not db or db.combatZoomOnGroup == false then return false end
    local shoulderSplit = (db.actionCamShoulderInCombat and true or false)
        ~= (db.actionCamShoulderOutOfCombat and true or false)
    if not (db.autoCombatZoom or shoulderSplit) then return false end
    return SafeBoolCall(IsInRaid) or SafeBoolCall(IsInGroup) or false
end

-- While the player's own combat already activates the combat camera, the
-- group result cannot change the outcome: skip roster reads entirely.
function Functions:IsGroupCombatDecisive()
    local db = DB()
    if not db then return false end
    if db.combatZoomOnPlayer == false then return true end
    local value = Functions.ReadTriState(UnitAffectingCombat, "player")
    if value == nil then value = self._playerCombatEvent end
    return not value
end

-- Re-read group combat and queue one camera pass only when it changed.
function Functions:PollGroupCombat()
    self:PerfCount("groupPolls")
    local watch = self._groupWatch
    if not self:IsGroupCombatDecisive() then
        -- Forget the old answer: the first poll after personal combat ends
        -- must count as a change if the group state differs by then.
        watch.last = nil
        return false
    end
    runtimeCache.groupCombat = nil
    runtimeCache.groupCombatExpiresAt = 0
    local now = self:IsGroupInCombat() and true or false
    local changed = (watch.last ~= now)
    watch.last = now
    if changed then
        self:RequestUpdate()
    end
    return changed
end

-- UNIT_FLAGS fires often in raids. Only the flagged unit is read unless it
-- could end group combat (a member dropping out while the group was fighting).
function Functions:OnGroupUnitFlags(unit)
    local watch = self._groupWatch
    if watch.last == nil or not self:IsGroupCombatDecisive() then
        return self:PollGroupCombat()
    end
    local isSelf = IsTruthySafe(SafeValueCall(UnitIsUnit, unit, "player"))
    if isSelf then return false end
    local fighting = IsTruthySafe(SafeValueCall(UnitAffectingCombat, unit))
    if fighting and not SafeIsInInstance() and Functions.IsMemberOutOfRange(unit) then
        fighting = false
    end
    if fighting == watch.last then
        -- Already in group combat and this member fights, or nobody fought
        -- and this member still does not: nothing can have changed.
        return false
    end
    return self:PollGroupCombat()
end

function Functions:EnsureGroupCombatWatch()
    local watch = self._groupWatch
    if watch.running or not self:NeedsGroupCombatWatch() then return end
    if not (C_Timer and C_Timer.After) then return end
    watch.running = true
    watch.last = nil
    local function Tick()
        if not Functions:NeedsGroupCombatWatch() then
            watch.running = false
            watch.last = nil
            return
        end
        Functions:PollGroupCombat()
        C_Timer.After(watch.interval, Tick)
    end
    C_Timer.After(watch.interval, Tick)
end

-- Activity detection now lives in Contexts.lua, which distinguishes arena from
-- battleground from world PvP, and dungeon from Mythic+ from scenario, instead
-- of collapsing them into the old "pvp" / "party" buckets.
local function GetCombatContextRaw(db)
    if Contexts and Contexts.Resolve then
        return Contexts:Resolve(db)
    end
    return "world"
end

local ShouldForceCombatZoom

local function GetCombatTargetYards(db, context)
    local defaults = ns.Database and ns.Database.DEFAULTS
    local maxYards = (defaults and defaults.MAX_POSSIBLE_DISTANCE) or 39
    local resolvedContext = context or "world"
    local distanceKey = GetContextDistanceKey(resolvedContext)
    local value = GetDistanceValue(db, distanceKey)
    return value or db.worldCombatZoomFactor or db.maxZoomFactor or maxYards, distanceKey
end

-- Threat APIs conditionally return secrets since 12.0.1, and the whole point of
-- a secret is that `threatStatus > 0` errors rather than lying. SafeValueCall
-- only guards the CALL, so the comparison used to raise a Lua error on every
-- camera pass inside instanced content - which is precisely where threat-driven
-- combat zoom is supposed to work. An unreadable threat level means "no threat
-- signal", and the player/group triggers still drive combat zoom there.
local function ResolveThreatFlag()
    local status = SafeValueCall(UnitThreatSituation, "player")
    local plainStatus
    if Compat.Plain then
        plainStatus = Compat.Plain(status)
    else
        plainStatus = status
    end
    if plainStatus == nil then return false end
    local numericStatus = tonumber(plainStatus)
    return (numericStatus ~= nil and numericStatus > 0) and true or false
end

function Functions:ResolveGlidingInfo(signals)
    if rawget(signals, "__glideResolved") then return end
    rawset(signals, "__glideResolved", true)

    local isGliding, canGlide, forwardSpeed = false, false, nil
    if _G.C_PlayerInfo and _G.C_PlayerInfo.GetGlidingInfo then
        local ok, glidingValue, canGlideValue, speedValue = pcall(_G.C_PlayerInfo.GetGlidingInfo)
        if ok then
            isGliding = IsTruthySafe(glidingValue)
            canGlide = IsTruthySafe(canGlideValue)
            local plainSpeed = speedValue
            if Compat.Plain then plainSpeed = Compat.Plain(speedValue) end
            forwardSpeed = tonumber(plainSpeed)
        end
    end

    rawset(signals, "isGliding", isGliding)
    rawset(signals, "canGlide", canGlide)
    rawset(signals, "glideSpeed", forwardSpeed)
end

-- Signals are lazy except for the activity context, which is cheap and shared.
-- Combat/threat and anything that touches the mount journal, aura scans or
-- shapeshift probes is computed on FIRST ACCESS and then memoised.
--
-- This matters because the state machine is a priority ladder: AFK and combat
-- both outrank mount, and each of their branches is guarded by its own db
-- option. Previously every camera pass paid for IsFlyingMountActive (a scan of
-- the entire mount journal), IsDragonRacingRaceActive and IsSkyriding even when
-- the player was in combat and the result was discarded, or when
-- autoMountZoom was switched off entirely and it could never be read.
local LAZY_SIGNALS = {
    playerInCombat = function()
        local value = Functions.ReadTriState(UnitAffectingCombat, "player")
        if value ~= nil then return value end
        -- Unreadable: fall back to the combat events, then to lockdown.
        if Functions._playerCombatEvent ~= nil then return Functions._playerCombatEvent end
        return SafeBoolCall(InCombatLockdown)
    end,
    groupInCombat = function()
        return Functions:IsGroupInCombat()
    end,
    groupCombatIncomplete = function(db, s)
        local _ = s.groupInCombat
        return Functions:IsGroupCombatDataIncomplete()
    end,
    -- Raid boss encounter in progress. Historically counted as "group in
    -- combat"; kept under the group trigger for existing profiles, but reported
    -- separately so diagnostics do not present it as a fighting ally.
    raidEncounter = function(db, s)
        if not SafeBoolCall(IsEncounterInProgress) then return false end
        if SafeBoolCall(IsInRaid) then return true end
        -- Party instances: only when ally combat cannot be read at all, so a
        -- boss pull still reaches a healer whose allies report secret values.
        if not SafeBoolCall(IsInGroup) or not SafeIsInInstance() then return false end
        local _ = s.groupInCombat
        return Functions:IsGroupCombatUnavailable()
    end,
    groupCombatUnavailable = function(db, s)
        local _ = s.groupInCombat
        return Functions:IsGroupCombatUnavailable()
    end,
    hasThreat = function()
        return ResolveThreatFlag()
    end,
    forceCombatZoom = function(db)
        return (db and ShouldForceCombatZoom(db)) and true or false
    end,
    -- Keep physical mount and shapeshift/travel-form state separate.
    -- called their union "isMounted", which made Druid travel form look like a
    -- mount and triggered unnecessary mount-journal resolution in diagnostics.
    isMounted = function()
        return SafeBoolCall(IsMounted)
    end,
    isTravelForm = function()
        return Functions:IsTravelFormOnlyActive() and true or false
    end,
    travelActive = function(db, s)
        return s.isMounted or s.isTravelForm
    end,
    mountZoomActive = function(db, s)
        return s.travelActive and Functions:ShouldUseMountZoom(db, true) or false
    end,
    isSkyriding = function(db, s)
        return s.travelActive and Functions:IsSkyriding() or false
    end,
    isDragonRacing = function(db, s)
        return s.isMounted and Functions:IsDragonRacingRaceActive() or false
    end,
    inVehicle = function()
        return SafeBoolCall(_G.UnitInVehicle, "player")
    end,
    onTaxi = function()
        return SafeBoolCall(UnitOnTaxi, "player")
    end,
    -- Flight paths and vehicles reuse the mount distance when enabled.
    taxiZoomActive = function(db, s)
        if not db then return false end
        if db.mountZoomOnTaxi and s.onTaxi then return true end
        return (db.mountZoomInVehicle and s.inVehicle) and true or false
    end,
    isIndoors = function()
        return SafeBoolCall(_G.IsIndoors)
    end,
    -- Player housing (Retail 12.x): inside a house interior.
    houseZoomActive = function(db)
        if not (db and db.houseZoom) or not Functions:SupportsHousing() then return false end
        return SafeBoolCall(_G.C_Housing.IsInsideHouse)
    end,
    -- Rested areas: capital cities and inns (every client has IsResting).
    cityZoomActive = function(db)
        if not (db and db.cityZoom) then return false end
        -- A rested area inside an instance is ignored, as for indoors.
        return SafeBoolCall(_G.IsResting) and not SafeIsInInstance()
    end,
    indoorZoomActive = function(db, s)
        if not (db and db.indoorZoom) or not s.isIndoors then return false end
        if db.indoorZoomInInstances then return true end
        return not SafeIsInInstance()
    end,
    isFlying = function()
        return SafeBoolCall(IsFlying, "player")
    end,
    isFalling = function()
        return SafeBoolCall(_G.IsFalling, "player")
    end,
    isSwimming = function()
        return SafeBoolCall(_G.IsSwimming, "player")
    end,
    isSubmerged = function()
        return SafeBoolCall(_G.IsSubmerged, "player")
    end,
    isGliding = function(db, s)
        Functions:ResolveGlidingInfo(s)
        return rawget(s, "isGliding")
    end,
    canGlide = function(db, s)
        Functions:ResolveGlidingInfo(s)
        return rawget(s, "canGlide")
    end,
    glideSpeed = function(db, s)
        Functions:ResolveGlidingInfo(s)
        return rawget(s, "glideSpeed")
    end,
    dragonRacingFirstPerson = function(db)
        return Functions:ShouldUseDragonRacingFirstPerson(db) and true or false
    end,
    mountZoomMode = function(db)
        return Functions:GetMountZoomMode(db)
    end,
    isFlyingMount = function(db, s)
        s:ResolveActiveMount()
        return rawget(s, "isFlyingMount")
    end,
    mountTypeID = function(db, s)
        s:ResolveActiveMount()
        return rawget(s, "mountTypeID")
    end,
    activeMountID = function(db, s)
        s:ResolveActiveMount()
        return rawget(s, "activeMountID")
    end,
}

local signalsMeta = {
    __index = function(self, key)
        local resolver = LAZY_SIGNALS[key]
        if not resolver then return nil end

        local value = resolver(rawget(self, "__db"), self)
        rawset(self, key, value)
        return value
    end,
}

-- IsFlyingMountActive returns three values from one journal lookup, so resolve
-- them together instead of scanning three times.
local function ResolveActiveMount(self)
    if rawget(self, "__mountResolved") then return end
    rawset(self, "__mountResolved", true)

    if not self.isMounted then
        rawset(self, "isFlyingMount", false)
        rawset(self, "mountTypeID", nil)
        rawset(self, "activeMountID", nil)
        return
    end

    local isFlying, mountTypeID, mountID = Functions:IsFlyingMountActive()
    rawset(self, "isFlyingMount", isFlying and true or false)
    rawset(self, "mountTypeID", mountTypeID)
    rawset(self, "activeMountID", mountID)
end

local function GetCombatSignals(db)
    local now = GetTime and GetTime() or 0
    if runtimeCache.combatSignals
        and runtimeCache.combatSignalsDb == db
        and runtimeCache.combatSignalsExpiresAt > now then
        return runtimeCache.combatSignals
    end

    local signals = setmetatable({
        __db = db,
        ResolveActiveMount = ResolveActiveMount,

        -- Only context is eager. Combat, threat and mount signals resolve on first
        -- access, so mount-only/manual profiles do not pay for raid scans or
        -- threat queries that cannot affect their camera state.
        rawContext = GetCombatContextRaw(db),
    }, signalsMeta)

    runtimeCache.combatSignals = signals
    runtimeCache.combatSignalsDb = db
    runtimeCache.combatSignalsExpiresAt = now + RUNTIME_SIGNAL_CACHE_SECONDS

    return signals
end

local function GetCombatTriggerConfig(db)
    return {
        player = (db and db.combatZoomOnPlayer ~= false) and true or false,
        group = (db and db.combatZoomOnGroup ~= false) and true or false,
        threat = (db and db.combatZoomOnThreat ~= false) and true or false,
        encounter = (db and db.combatZoomOnEncounter ~= false) and true or false,
    }
end

-- `full` evaluates every enabled trigger for the diagnostics table. A camera
-- pass only needs the first sufficient one, so cheap personal signals go first
-- and the roster scan is skipped once the outcome is decided.
local function GetCombatActivation(db, signals, full)
    local triggerConfig = GetCombatTriggerConfig(db)
    local activeTriggers = { player = false, group = false, encounter = false, threat = false, worldBoss = false }

    activeTriggers.player = triggerConfig.player and signals.playerInCombat or false
    activeTriggers.worldBoss = triggerConfig.encounter and signals.forceCombatZoom and true or false
    if full or not (activeTriggers.player or activeTriggers.worldBoss) then
        activeTriggers.threat = triggerConfig.threat and signals.hasThreat or false
    end
    if full or not (activeTriggers.player or activeTriggers.worldBoss or activeTriggers.threat) then
        activeTriggers.encounter = triggerConfig.group and triggerConfig.encounter and signals.raidEncounter or false
    end
    if full or not (activeTriggers.player or activeTriggers.worldBoss or activeTriggers.threat or activeTriggers.encounter) then
        activeTriggers.group = triggerConfig.group and signals.groupInCombat or false
    end

    local isActive = activeTriggers.player or activeTriggers.group or activeTriggers.encounter
        or activeTriggers.threat or activeTriggers.worldBoss
    return isActive and true or false, triggerConfig, activeTriggers
end

-- Resolves ONLY what the camera pass needs: which state we are in and how far
-- to zoom. Kept separate from BuildStatusSnapshot because that function
-- allocates a ~50 field table and, more importantly, reads every mount signal
-- in order to populate it - which defeats the lazy tier above. The camera pass
-- runs on every queued update; the full snapshot is only needed by /mcd status
-- and the options panel, where an extra mount journal lookup costs nothing.
local function ResolveZoomTarget(db, includeDiagnostics)
    local defaults = ns.Database and ns.Database.DEFAULTS
    local maxYards = (defaults and defaults.MAX_POSSIBLE_DISTANCE) or 39

    local signals = GetCombatSignals(db)
    local rawContext = signals.rawContext
    local resolvedContext = rawContext
    -- Only the diagnostics read the two tables; they always evaluate them.
    local combatActive, triggerConfig, activeTriggers = false, nil, nil
    if includeDiagnostics or (db and db.autoCombatZoom) then
        combatActive, triggerConfig, activeTriggers = GetCombatActivation(db, signals, includeDiagnostics)
    end

    local state = ZOOM_STATE_NORMAL
    if db and afkActive then
        state = ZOOM_STATE_AFK
    elseif db and db.dragonRacingRaceFirstPerson and signals.dragonRacingFirstPerson then
        state = ZOOM_STATE_DRAGON_RACE_FIRST_PERSON
    elseif db and db.autoCombatZoom and combatActive then
        state = ZOOM_STATE_COMBAT
    elseif db and db.teleportZoom and (db.autoCombatZoom or db.autoMountZoom)
        and Functions:GetTeleportCast() then
        -- Hearthstone or teleport cast: the camera arrives as the cast ends.
        state = Functions.ZOOM_STATE_TELEPORT
    elseif db and db.interactionZoom and (db.autoCombatZoom or db.autoMountZoom)
        and Functions:IsInteractionActive()
        and not Functions:IsOwnMountServiceNpc(signals.isMounted and signals.activeMountID or nil) then
        -- Talking to an NPC beats mount/indoor/normal, never combat.
        state = Functions.ZOOM_STATE_INTERACTION
    elseif db and db.swimZoom and (db.autoCombatZoom or db.autoMountZoom)
        and signals.isSwimming and not signals.taxiZoomActive then
        -- In the water, on foot or on a swimming mount (as DynamicCam: above mounts).
        state = Functions.ZOOM_STATE_SWIMMING
    elseif db and db.autoMountZoom and (signals.mountZoomActive or signals.taxiZoomActive) then
        state = ZOOM_STATE_MOUNT
    elseif db and db.fishingZoom and (db.autoCombatZoom or db.autoMountZoom)
        and Functions:IsFishingActive() then
        state = Functions.ZOOM_STATE_FISHING
    elseif db and not db.autoCombatZoom and not db.autoMountZoom then
        state = ZOOM_STATE_MANUAL
    elseif db and signals.houseZoomActive then
        state = Functions.ZOOM_STATE_HOUSE
    elseif db and signals.indoorZoomActive then
        state = Functions.ZOOM_STATE_INDOOR
    elseif db and signals.cityZoomActive then
        state = Functions.ZOOM_STATE_CITY
    end

    local targetYards, targetDistanceKey, targetSourceType, targetPresetId
    if not db then
        targetYards = maxYards
        targetDistanceKey = "maxZoomFactor"
        targetSourceType = "manual"
        targetPresetId = "manual"
    elseif state == ZOOM_STATE_AFK then
        targetYards = db.afkZoomOut ~= false
            and NormalizeTargetYards(db.afkZoomDistance or maxYards)
            or afkCamera.zoom or maxYards
        targetDistanceKey = "afkZoomDistance"
        targetSourceType = "afk"
        targetPresetId = "afk"
    elseif state == ZOOM_STATE_DRAGON_RACE_FIRST_PERSON then
        targetYards = RACE_FIRST_PERSON_YARDS
        targetDistanceKey = "mountZoomFactor"
        targetSourceType = "dragonrace_first_person"
        targetPresetId = "dragonrace_first_person"
    elseif state == ZOOM_STATE_COMBAT then
        local combatDistanceKey
        targetYards, combatDistanceKey = GetCombatTargetYards(db, resolvedContext)
        targetDistanceKey = combatDistanceKey
        local _, sourceType, presetId = GetDistanceValue(db, combatDistanceKey)
        targetSourceType = sourceType
        targetPresetId = presetId
    elseif state == ZOOM_STATE_MOUNT then
        targetDistanceKey = "mountZoomFactor"
        targetYards, targetSourceType, targetPresetId = GetDistanceValue(db, targetDistanceKey)
        targetYards = targetYards or db.mountZoomFactor or db.maxZoomFactor or maxYards
    elseif state == Functions.ZOOM_STATE_INTERACTION then
        targetDistanceKey = "interactionZoomFactor"
        targetYards = NormalizeTargetYards(db.interactionZoomFactor or 8)
        targetSourceType = "manual"
        targetPresetId = "manual"
    elseif state == Functions.ZOOM_STATE_TELEPORT then
        targetDistanceKey = "teleportZoomFactor"
        targetYards = NormalizeTargetYards(db.teleportZoomFactor or 6)
        targetSourceType = "manual"
        targetPresetId = "manual"
    elseif state == Functions.ZOOM_STATE_SWIMMING then
        targetDistanceKey = "swimZoomFactor"
        targetYards = NormalizeTargetYards(db.swimZoomFactor or 12)
        targetSourceType = "manual"
        targetPresetId = "manual"
    elseif state == Functions.ZOOM_STATE_FISHING then
        targetDistanceKey = "fishingZoomFactor"
        targetYards = NormalizeTargetYards(db.fishingZoomFactor or 12)
        targetSourceType = "manual"
        targetPresetId = "manual"
    elseif state == Functions.ZOOM_STATE_HOUSE then
        targetDistanceKey = "houseZoomFactor"
        targetYards = NormalizeTargetYards(db.houseZoomFactor or 10)
        targetSourceType = "manual"
        targetPresetId = "manual"
    elseif state == Functions.ZOOM_STATE_CITY then
        targetDistanceKey = "cityZoomFactor"
        targetYards = NormalizeTargetYards(db.cityZoomFactor or 20)
        targetSourceType = "manual"
        targetPresetId = "manual"
    elseif state == Functions.ZOOM_STATE_INDOOR then
        targetDistanceKey = "indoorZoomFactor"
        targetYards = NormalizeTargetYards(db.indoorZoomFactor or 12)
        targetSourceType = "manual"
        targetPresetId = "manual"
    elseif db.autoCombatZoom or db.autoMountZoom then
        -- "The distance the camera returns to when you are neither in combat
        -- nor mounted" - with Mount Zoom alone too. It used to fall back to
        -- the Max Distance there, so every dismount, reload and loading
        -- screen zoomed the camera all the way out.
        targetDistanceKey = "minZoomFactor"
        targetYards, targetSourceType, targetPresetId = GetDistanceValue(db, targetDistanceKey)
        targetYards = targetYards or db.minZoomFactor or 15
    else
        targetDistanceKey = "maxZoomFactor"
        targetYards, targetSourceType, targetPresetId = GetDistanceValue(db, targetDistanceKey)
        targetYards = targetYards or db.maxZoomFactor or maxYards
    end

    return state, targetYards, resolvedContext, signals, combatActive,
        triggerConfig, activeTriggers, rawContext,
        targetDistanceKey, targetSourceType, targetPresetId, maxYards
end

local function BuildStatusSnapshot(db)
    local state, targetYards, resolvedContext, signals, _,
        triggerConfig, activeTriggers, rawContext,
        targetDistanceKey, targetSourceType, targetPresetId = ResolveZoomTarget(db, true)

    local pendingReturnActive = pendingReturnInfo ~= nil
    local pendingReturnContext = pendingReturnActive and pendingReturnInfo.context or nil
    local pendingReturnKind = pendingReturnActive and pendingReturnInfo.kind or nil
    local pendingReturnDelay = pendingReturnActive and pendingReturnInfo.delay or 0
    local pendingReturnRemaining = pendingReturnActive and GetPendingReturnRemaining() or 0

    local controllerSnapshot = CameraStateController and CameraStateController.GetSnapshot and CameraStateController:GetSnapshot() or nil

    -- Membership and place, reported apart from the activity: a raid group
    -- outdoors uses the open-world distance unless a world boss is engaged.
    local groupType, groupSize = "solo", 1
    if SafeBoolCall(IsInRaid) then
        groupType, groupSize = "raid", tonumber(SafeValueCall(GetNumGroupMembers)) or 0
    elseif SafeBoolCall(IsInGroup) then
        groupType, groupSize = "party", (tonumber(SafeValueCall(GetNumSubgroupMembers)) or 0) + 1
    end
    local inInstance, instanceType = SafeIsInInstance()

    return {
        state = state,
        appliedState = controllerSnapshot and controllerSnapshot.currentState or nil,
        lastAppliedAt = controllerSnapshot and controllerSnapshot.lastAppliedAt or nil,
        groupType = groupType,
        groupSize = groupSize,
        inInstance = inInstance and true or false,
        instanceType = instanceType,
        previousState = controllerSnapshot and controllerSnapshot.previousState or nil,
        stateToken = controllerSnapshot and controllerSnapshot.stateToken or stateToken,
        transitionToken = controllerSnapshot and controllerSnapshot.transitionToken or nil,
        sourceEvent = controllerSnapshot and controllerSnapshot.sourceEvent or nil,
        rawContext = rawContext,
        resolvedContext = resolvedContext,
        targetYards = targetYards,
        targetDistanceKey = targetDistanceKey,
        targetSourceType = targetSourceType,
        targetPresetId = targetPresetId,
        playerInCombat = signals.playerInCombat,
        groupInCombat = signals.groupInCombat,
        groupCombatIncomplete = signals.groupCombatIncomplete,
        groupCombatUnavailable = signals.groupCombatUnavailable,
        raidEncounter = signals.raidEncounter,
        hasThreat = signals.hasThreat,
        isMounted = signals.isMounted,
        isTravelForm = signals.isTravelForm,
        travelActive = signals.travelActive,
        inVehicle = signals.inVehicle,
        onTaxi = signals.onTaxi,
        isFlying = signals.isFlying,
        isFalling = signals.isFalling,
        isSwimming = signals.isSwimming,
        isSubmerged = signals.isSubmerged,
        isGliding = signals.isGliding,
        canGlide = signals.canGlide,
        glideSpeed = signals.glideSpeed,
        isAFK = SafeBoolCall(UnitIsAFK, "player"),
        isDead = SafeBoolCall(UnitIsDead, "player"),
        isGhost = SafeBoolCall(UnitIsGhost, "player"),
        mountZoomActive = signals.mountZoomActive,
        mountZoomMode = signals.mountZoomMode,
        isFlyingMount = signals.isFlyingMount,
        isSkyriding = signals.isSkyriding,
        isDragonRacing = signals.isDragonRacing,
        dragonRacingFirstPerson = signals.dragonRacingFirstPerson,
        activeMountID = signals.activeMountID,
        mountTypeID = signals.mountTypeID,
        forceWorldBoss = signals.forceCombatZoom,
        reduceUnexpectedMovement = (db and db.reduceUnexpectedMovement) and true or false,
        indirectCollisionEnabled = (db and db.cameraIndirectVisibility) and true or false,
        indirectCollisionOffset = (db and db.cameraIndirectOffset) or GetIndirectOffsetDefault(),
        occludedSilhouetteEnabled = (db and db.occludedSilhouettePlayer) and true or false,
        triggerConfig = triggerConfig,
        activeTriggers = activeTriggers,
        activeReturnDelay = GetCombatReturnDelay(db, resolvedContext),
        mountReturnDelay = (db and db.dismountDelay) or 0,
        pendingReturnActive = pendingReturnActive,
        pendingReturnContext = pendingReturnContext,
        pendingReturnKind = pendingReturnKind,
        pendingReturnDelay = pendingReturnDelay,
        pendingReturnRemaining = pendingReturnRemaining,
        zoomRestoreSetting = (db and db.zoomRestoreSetting) or "adaptive",
        respectManualStateZoom = (db and db.respectManualStateZoom ~= false) and true or false,
        afkActive = afkActive and true or false,
        actionCamShoulderActive = (SafeGetCVar("test_cameraOverShoulder") or 0) ~= 0,
        dynamicPitchActive = (SafeGetCVar("test_cameraDynamicPitch") or 0) == 1,
        mountManualOverride = stateManualOverride[ZOOM_STATE_MOUNT] and true or false,
        combatManualOverride = stateManualOverride[ZOOM_STATE_COMBAT] and true or false,
    }
end

-- Called once per option row while the settings panel is drawing, so it must
-- not allocate the full status snapshot just to read two fields off it.
local function GetCurrentZoomContext(db)
    local state, _, resolvedContext = ResolveZoomTarget(db)
    return state, resolvedContext
end

ShouldForceCombatZoom = function(db)
    -- IsEncounterInProgress does not exist on every branch (it is missing on the
    -- oldest Classic clients). This runs on every camera pass, so an unguarded
    -- call produced continuous Lua errors there.
    local inInstance = SafeIsInInstance()
    if inInstance then
        return false
    end

    return SafeBoolCall(IsEncounterInProgress)
end

local function ClampAfkDelay(value)
    value = tonumber(value)
    if not value or value ~= value then
        return AFK_DEFAULT_DELAY
    end
    return math.max(0, math.min(30, math_floor(value + 0.5)))
end

local function ClampAfkRotationSpeed(value)
    value = tonumber(value)
    if not value or value ~= value then
        return AFK_DEFAULT_SPEED
    end
    value = math_floor(value * 10 + 0.5) / 10
    return math.max(0.1, math.min(2.0, value))
end

local function NormalizeAfkDirection(value)
    return (value == "left") and "left" or "right"
end

local function IsPlayerAFKSafe()
    return SafeBoolCall(UnitIsAFK, "player")
end

-- Hiding the UI closes every window, and closing a profession window ends its
-- queue (TradeSkillFrame_OnHide calls CloseTradeSkill on Classic).
Functions.PROFESSION_FRAMES = { "ProfessionsFrame", "ProfessionsCustomerOrdersFrame", "TradeSkillFrame", "CraftFrame" }

local function IsProfessionActivityBlockingAfk()
    for _, name in ipairs(Functions.PROFESSION_FRAMES) do
        local window = _G[name]
        if type(window) == "table" and SafeBoolCall(window.IsShown, window) then return true end
    end
    -- On modern clients the queue also runs with the window closed.
    local tradeSkill = _G.C_TradeSkillUI
    local remaining = type(tradeSkill) == "table" and SafeValueCall(tradeSkill.GetRemainingRecasts) or nil
    return (tonumber(Compat.Plain(remaining)) or 0) > 0
end

local function StopAfkRotation()
    afkCamera.rotationSpeed, afkCamera.rotationDirection = nil, nil
    SafeFunctionCall(MoveViewRightStop)
    SafeFunctionCall(MoveViewLeftStop)
end

local function ShowUiAfterAfk()
    if afkUIHidden then
        SafeFunctionCall(UIParent and UIParent.Show, UIParent)
        -- A blocked Show (combat lockdown: UIParent has protected children)
        -- raises no Lua error, it just does nothing. Clearing the flag anyway
        -- left the whole interface hidden with nothing left to bring it back.
        -- Keep the flag while UIParent is still hidden: RefreshAfkMode retries
        -- the exit on the next relevant event (PLAYER_REGEN_ENABLED).
        local isShown = UIParent and UIParent.IsShown
        if type(isShown) ~= "function" or SafeBoolCall(isShown, UIParent) then
            afkUIHidden = false
        end
    end
    safeExitFrame:Hide()
end

local function ApplyAfkZoom(db)
    if not db then return end

    local maxYards = (ns.Database and ns.Database.DEFAULTS and ns.Database.DEFAULTS.MAX_POSSIBLE_DISTANCE)
        or (Compat.MAX_CAMERA_YARDS or (USES_MODERN_API and 39 or 50))
    local transition = math.max(0.2, math.min(4, tonumber(db.zoomTransitionTime) or 0.5))

    local target = db.afkZoomOut ~= false
        and NormalizeTargetYards(db.afkZoomDistance or maxYards) or nil
    if target then
        afkCamera.changedZoom = true
    elseif afkCamera.changedZoom then
        -- Turning AFK zoom off while active returns to the entry distance.
        target = afkCamera.zoom
    end

    if afkCamera.applied and afkCamera.appliedTarget == target
        and afkCamera.transition == transition
        and (target == nil or IsZoomCapAligned(maxYards)) then
        return
    end
    afkCamera.applied, afkCamera.appliedTarget, afkCamera.transition = true, target, transition

    -- AFK owns the camera until exit. Invalidate pending combat/mount returns
    -- before they can move the camera or lower its cap behind this transition.
    stateToken = stateToken + 1
    CancelTransition()
    if LibCamera and LibCamera.StopZooming then
        SafeLibCall(LibCamera, "StopZooming")
    end
    if target ~= nil then
        ApplyZoomCap(maxYards)
        if LibCamera and LibCamera.SetZoomUsingCVar then
            SafeLibCall(LibCamera, "SetZoomUsingCVar", target, transition)
        end
    end
    if CameraStateController and CameraStateController.SetState then
        CameraStateController:SetState(ZOOM_STATE_AFK, target or afkCamera.zoom, "afk", "afk_mode")
    end
end

local function StartAfkRotation(db)
    if not db then return end

    local speed = ClampAfkRotationSpeed(db.afkRotationSpeed)
    local direction = NormalizeAfkDirection(db.afkDirection)
    if afkCamera.rotationSpeed == speed and afkCamera.rotationDirection == direction then return end

    StopAfkRotation()
    afkCamera.rotationSpeed, afkCamera.rotationDirection = speed, direction

    if direction == "left" then
        SafeFunctionCall(MoveViewLeftStart, speed)
    else
        SafeFunctionCall(MoveViewRightStart, speed)
    end
end

function Functions:ReadCameraZoom()
    local value = SafeValueCall(GetCameraZoom)
    if Compat.Plain then value = Compat.Plain(value) end
    value = tonumber(value)
    if value and value >= 0 and value < math.huge then return value end
    return nil
end

local function CanEnterAfkMode(db)
    if not db or not db.afkMode then
        return false, "disabled"
    end

    if Functions:IsHouseEditorActive() then return false, "house_editor" end
    if Functions:IsGameCameraActive() then return false, "game_camera" end

    if not IsPlayerAFKSafe() then
        return false, "not_afk"
    end

    if SafeBoolCall(UnitAffectingCombat, "player") then
        return false, "in_combat"
    end

    if SafeBoolCall(UnitIsDead, "player") or SafeBoolCall(UnitIsGhost, "player") then
        return false, "dead"
    end

    if SafeBoolCall(UnitOnTaxi, "player") then
        return false, "on_taxi"
    end

    if SafeBoolCall(_G.UnitInVehicle, "player") then
        return false, "in_vehicle"
    end

    if db.afkSkipMounted ~= false and IsInTravelForm() then
        return false, "travel_active"
    end

    if db.afkSkipFlying ~= false and SafeBoolCall(IsFlying) then
        return false, "flying"
    end

    if IsProfessionActivityBlockingAfk() then
        return false, "professions"
    end

    return true, nil
end

local ExitAfkMode

local function EnterAfkMode(db)
    if afkActive or not db then return end
    afkCamera.pendingToken = nil
    -- AFK takes the camera over; a held peek would otherwise outlive it and
    -- keep Smart Zoom paused after the player is back.
    local peek = Functions._peek
    Functions._peek = nil

    Functions:InvalidateRuntimeCaches()
    ResolveOptionalLibs()
    afkCamera.state, afkCamera.cap, afkCamera.context = ResolveZoomTarget(db)
    afkCamera.profile, afkCamera.smartState = db, currentZoomState
    local pending = pendingReturnInfo or (peek and peek.pending)
    local returning = pending and pending.profile == db and pending.state == afkCamera.state
        and pending.target == afkCamera.cap
    afkCamera.zoom = returning and pending.destination or (peek and peek.zoom) or Functions:ReadCameraZoom()
    -- A peek already moved the camera even when AFK zoom itself is disabled.
    afkCamera.changedZoom = peek ~= nil or returning == true
    afkActive = true
    afkResumeAfterCombat = false

    ApplyAfkZoom(db)
    StartAfkRotation(db)

    if db.afkHideUI ~= false then
        SafeFunctionCall(CloseAllWindows)
        afkUIHidden = SafeBoolCall(UIParent and UIParent.IsShown, UIParent)
        SafeFunctionCall(UIParent and UIParent.Hide, UIParent)
        safeExitFrame:Show()
    else
        ShowUiAfterAfk()
    end

    Functions:logMessage("info", L["AFK_ENTER_MSG"] or "AFK Mode: enabled (cinematic rotation).")
end

ExitAfkMode = function(reason, suppressUntilClear, restoreCamera)
    afkPendingToken = afkPendingToken + 1

    if suppressUntilClear then
        afkSuppressUntilClear = true
    end

    -- Only a running AFK mode owns the camera. A UI that is merely still
    -- hidden (its Show was blocked during combat) is retried by ShowUiAfterAfk
    -- below and must not replay the camera restore on every retry.
    local hadActiveAfk = afkActive

    StopAfkRotation()
    ShowUiAfterAfk()

    afkActive = false

    if hadActiveAfk then
        Functions:logMessage("info", L["AFK_EXIT_MSG"] or "AFK Mode: disabled (restored UI and camera).")
    end

    if hadActiveAfk then
        -- Stop the AFK animation even when no usable entry zoom was available.
        stateToken = stateToken + 1
        CancelTransition()
        if LibCamera and LibCamera.StopZooming then
            SafeLibCall(LibCamera, "StopZooming")
        end
    end
    if hadActiveAfk and restoreCamera ~= false then
        Functions:InvalidateRuntimeCaches()
        local db = DB()
        if db and afkCamera.zoom ~= nil then
            local state, cap, context = ResolveZoomTarget(db)
            -- Profile changes, new activities and edited normal distances use
            -- their current setting instead of reviving an obsolete snapshot.
            if db == afkCamera.profile and state == afkCamera.state
                and context == afkCamera.context and math_abs(cap - afkCamera.cap) < 0.01 then
                afkCamera.sameContext = true
                -- ApplyZoomTransition clamps to the actual wheel limit. The
                -- activity target can be closer than a valid manual zoom.
                if afkCamera.changedZoom then afkCamera.restoreZoom = afkCamera.zoom end
            end
        end
        afkCamera.exiting = true
        Functions:AdjustCamera(true)
    end
    afkCamera = {}
end

local function ScheduleAfkModeEntry(db)
    local delay = ClampAfkDelay(db and db.afkDelay)
    -- Repeated aura/model/flag events must not restart the same AFK countdown.
    if afkCamera.pendingToken == afkPendingToken
        and afkCamera.pendingProfile == db and afkCamera.pendingDelay == delay then return end
    afkPendingToken = afkPendingToken + 1
    local token = afkPendingToken
    afkCamera.pendingToken, afkCamera.pendingProfile, afkCamera.pendingDelay = token, db, delay

    if delay <= 0 then
        local currentDb = DB()
        local canEnter = currentDb and CanEnterAfkMode(currentDb)
        if canEnter and token == afkPendingToken then
            EnterAfkMode(currentDb)
        end
        return
    end

    if not (C_Timer and C_Timer.After) then
        local currentDb = DB()
        local canEnter = currentDb and CanEnterAfkMode(currentDb)
        if canEnter and token == afkPendingToken then
            EnterAfkMode(currentDb)
        end
        return
    end

    C_Timer.After(delay, function()
        if token ~= afkPendingToken then return end

        local currentDb = DB()
        if not currentDb then return end

        afkCamera.pendingToken = nil
        local canEnter = CanEnterAfkMode(currentDb)
        if not canEnter then return end

        EnterAfkMode(currentDb)
    end)
end

function Functions:ManualExitAfkMode()
    ExitAfkMode("manual_exit", true, true)
end

function Functions:RefreshAfkMode(force)
    local db = DB()
    if not db then return end

    local isAfk = IsPlayerAFKSafe()
    if not isAfk then
        afkSuppressUntilClear = false
    end

    if not db.afkMode then
        afkResumeAfterCombat = false
        if afkActive or afkUIHidden then
            ExitAfkMode("disabled", false, true)
        else
            afkPendingToken = afkPendingToken + 1
        end
        return
    end

    if not isAfk then
        afkResumeAfterCombat = false
        if afkActive or afkUIHidden then
            ExitAfkMode("not_afk", false, true)
        else
            afkPendingToken = afkPendingToken + 1
        end
        return
    end

    if afkSuppressUntilClear then
        afkPendingToken = afkPendingToken + 1
        return
    end

    local canEnter, reason = CanEnterAfkMode(db)
    if not canEnter then
        if reason == "in_combat" then
            afkResumeAfterCombat = (db.afkResumeAfterCombat ~= false) and true or false
            if afkResumeAfterCombat == false and (afkActive or afkUIHidden) then
                afkSuppressUntilClear = true
            end
        else
            afkResumeAfterCombat = false
        end

        if afkActive or afkUIHidden then
            ExitAfkMode(reason, false, true)
        else
            afkPendingToken = afkPendingToken + 1
        end
        return
    end

    afkResumeAfterCombat = false

    if afkActive then
        if force then
            ApplyAfkZoom(db)
            StartAfkRotation(db)
            if db.afkHideUI ~= false then
                SafeFunctionCall(CloseAllWindows)
                afkUIHidden = afkUIHidden or SafeBoolCall(UIParent and UIParent.IsShown, UIParent)
                SafeFunctionCall(UIParent and UIParent.Hide, UIParent)
                safeExitFrame:Show()
            else
                ShowUiAfterAfk()
            end
        end
        return
    end

    ScheduleAfkModeEntry(db)
end

function Functions:IsAfkModeActive()
    return afkActive
end

-- =====================================================================
-- 11) ACTIONCAM SHOULDER (dynamic shoulder offset + model compensation)
-- =====================================================================
safeExitFrame:Hide()
safeExitFrame:SetAllPoints(WorldFrame)
safeExitFrame:SetFrameStrata("TOOLTIP")
safeExitFrame:EnableKeyboard(true)
if safeExitFrame.SetPropagateKeyboardInput then
    safeExitFrame:SetPropagateKeyboardInput(true)
end
safeExitFrame:SetScript("OnKeyDown", function(self, key)
    -- SetPropagateKeyboardInput is restricted during combat lockdown on current
    -- clients (ADDON_ACTION_BLOCKED). The frame keeps propagating there; AFK
    -- mode is left before lockdown starts anyway.
    if self.SetPropagateKeyboardInput and not (InCombatLockdown and InCombatLockdown()) then
        self:SetPropagateKeyboardInput(key ~= "ESCAPE")
    end
    if key == "ESCAPE" then
        Functions:ManualExitAfkMode()
    end
end)

-- The AFK safe exit was keyboard-only, which is a trap on a gamepad: the UI is
-- hidden, the frame above swallows keyboard input, and a player on a controller
-- may have no ESC to press at all. Gamepad buttons arrive through a separate
-- input path (Frame:EnableGamePadButton + OnGamePadButtonDown), so they have to
-- be wired up explicitly.
--
-- ANY button exits, not just the one mapped to Esc. AFK mode is a screensaver;
-- if the player touched the controller they are back, and guessing at
-- GamePadEmulateEsc would leave anyone with a custom mapping stuck.
if safeExitFrame.EnableGamePadButton then
    pcall(safeExitFrame.EnableGamePadButton, safeExitFrame, true)
end
if safeExitFrame.SetPropagateGamePadInput then
    -- Deliberately propagating rather than swallowing. This frame sits at
    -- TOOLTIP strata over the whole WorldFrame, so blocking gamepad input here
    -- would make the controller feel dead for the frame or two before the UI
    -- comes back.
    pcall(safeExitFrame.SetPropagateGamePadInput, safeExitFrame, true)
end
if type(safeExitFrame.EnableGamePadButton) == "function" then
    pcall(safeExitFrame.SetScript, safeExitFrame, "OnGamePadButtonDown", function()
        Functions:ManualExitAfkMode()
    end)
end
if UISpecialFrames and safeExitFrame.GetName then
    table.insert(UISpecialFrames, safeExitFrame:GetName())
end

local raceFirstPersonApplied = false

-- Linear cross-fade between "fully centred" at fadeEnd yards and "full
-- shoulder offset" at fadeStart yards. Both edges are configurable now; they
-- used to be hardcoded at 2.0 and 5.0.
local function GetShoulderOffsetZoomFactor(zoomLevel, fadeStart, fadeEnd)
    if not (fadeStart and fadeEnd) or fadeStart <= fadeEnd then
        return 1
    end

    if zoomLevel <= fadeEnd then
        return 0
    elseif zoomLevel >= fadeStart then
        return 1
    end

    return (zoomLevel - fadeEnd) / (fadeStart - fadeEnd)
end

function Functions:GetShoulderSettings(db)
    db = db or DB()
    if not db then
        return SHOULDER.OFFSET_DEFAULT, SHOULDER.FADE_START_DEFAULT, SHOULDER.FADE_END_DEFAULT, true, true
    end

    local offset = ClampNumber(db.actionCamShoulderOffset, SHOULDER.OFFSET_MIN, SHOULDER.OFFSET_MAX)
    if offset == nil then offset = SHOULDER.OFFSET_DEFAULT end

    local smartFade = db.actionCamShoulderSmartFade ~= false
    local compensate = db.actionCamShoulderModelCompensation ~= false

    local fadeEnd = ClampNumber(db.actionCamShoulderFadeEnd, 0, SHOULDER.FADE_MAX) or SHOULDER.FADE_END_DEFAULT
    local fadeStart = ClampNumber(db.actionCamShoulderFadeStart, 0, SHOULDER.FADE_MAX) or SHOULDER.FADE_START_DEFAULT

    -- An inverted or collapsed window would make the offset flip between 0 and
    -- full on a single zoom tick. Treat it as "no fade" instead.
    if fadeStart <= fadeEnd then
        smartFade = false
    end

    return offset, fadeStart, fadeEnd, smartFade, compensate
end

-- Returns two flags: whether the CVar had to be rewritten, and whether the
-- camera moved at all. The OnUpdate driver below backs its polling off on the
-- second one, so a completely static camera stops costing a frame slot while a
-- zoom that happens to leave the offset unchanged still keeps polling hot.
function Functions:ApplyShoulderOffset(force)
    local db = DB()
    if not db then return false, false end
    -- The barber camera is framed by the game; a preview must not shift it.
    -- Closing the shop refreshes the offset.
    if self:IsGameCameraActive() then return false, false end

    if raceFirstPersonApplied or not shoulderHandlerFrame:IsShown() then
        shoulderHandlerFrame.lastZoom = -1
        shoulderHandlerFrame.lastOffset = nil
        return false, false
    end

    local offset, fadeStart, fadeEnd, smartFade, compensate = self:GetShoulderSettings(db)

    local currentZoom = self:ReadCameraZoom()
    if not currentZoom then return false, false end
    if (not force)
        and shoulderHandlerFrame.lastZoom >= 0
        and math_abs(shoulderHandlerFrame.lastZoom - currentZoom) < SHOULDER.ZOOM_EPSILON then
        return false, false
    end
    shoulderHandlerFrame.lastZoom = currentZoom

    local zoomFactor = smartFade and GetShoulderOffsetZoomFactor(currentZoom, fadeStart, fadeEnd) or 1

    local modelFactor = 1.0
    -- Skipping compensation is not just a preference: it removes the model /
    -- mount / shapeshift lookups from the hot path entirely for players who want
    -- the raw CVar value.
    if compensate and ShoulderCompensation and ShoulderCompensation.GetFactor then
        local okFactor, value = pcall(ShoulderCompensation.GetFactor, ShoulderCompensation)
        if okFactor and tonumber(value) then
            modelFactor = value
        elseif not okFactor then
            Functions:logMessage("warning", "Shoulder compensation failed; using neutral offset factor.")
        end
    end

    local target = offset * zoomFactor * modelFactor

    -- The old code compared ZOOM and then wrote the CVar unconditionally. Past
    -- the outer fade edge - which is where the camera sits most of the time -
    -- every bit of zoom jitter therefore produced a full GetCVar/SetCVar pair
    -- for a value that had not changed. Compare the RESULT instead.
    local previous = shoulderHandlerFrame.lastOffset
    if (not force) and previous ~= nil and math_abs(previous - target) < SHOULDER.OFFSET_EPSILON then
        return false, true
    end

    shoulderHandlerFrame.lastOffset = target
    self:UpdateOwnedActionCamCVar("test_cameraOverShoulder", target)
    return true, true
end

local shoulderRefreshQueued = false

function Functions:RequestShoulderRefresh()
    self._auraCache.expiresAt = 0 -- an aura may be the reason for this refresh
    -- When ActionCam shoulder tracking is not active there is nothing to write.
    -- Keep only the compensation cache invalidation so the next activation uses
    -- fresh model/mount data instead of scheduling timers for every aura/spell.
    if not shoulderHandlerFrame:IsShown() then
        if ShoulderCompensation and ShoulderCompensation.Invalidate then
            ShoulderCompensation:Invalidate()
        end
        shoulderHandlerFrame.lastZoom = -1
        return
    end

    if shoulderRefreshQueued then
        return
    end

    shoulderRefreshQueued = true
    shoulderHandlerFrame.lastZoom = -1

    local function RefreshShoulderNow(isFinalPass)
        if ShoulderCompensation and ShoulderCompensation.Invalidate then
            ShoulderCompensation:Invalidate()
        end
        Functions:ApplyShoulderOffset(true)
        RequestCVarGuardRefresh(isFinalPass == true)
    end

    -- One immediate pass makes model changes feel instant. One trailing pass
    -- catches the final model after shapeshift/mount event bursts settle. The old
    -- 0/.05/.18 three-pass recursion could remain alive indefinitely under
    -- UNIT_AURA churn.
    RefreshShoulderNow(false)

    if not (C_Timer and C_Timer.After) then
        shoulderRefreshQueued = false
        RefreshShoulderNow(true)
        return
    end

    C_Timer.After(0.16, function()
        if not shoulderRefreshQueued then return end
        -- The trailing pass observes the latest state after the event burst, so
        -- no recursive refresh series is necessary.
        shoulderRefreshQueued = false
        RefreshShoulderNow(true)
    end)
end

shoulderHandlerFrame.lastZoom = -1
shoulderHandlerFrame.lastOffset = nil
shoulderHandlerFrame.elapsed = 0
shoulderHandlerFrame.interval = SHOULDER.UPDATE_INTERVAL
shoulderHandlerFrame.idleFor = 0

function shoulderHandlerFrame:ResetPolling()
    self.elapsed = 0
    self.idleFor = 0
    self.interval = SHOULDER.UPDATE_INTERVAL
end

shoulderHandlerFrame:SetScript("OnUpdate", function(self, elapsed)
    self.elapsed = (self.elapsed or 0) + (elapsed or 0)

    local interval = self.interval or SHOULDER.UPDATE_INTERVAL
    if self.elapsed < interval then
        return
    end
    self.elapsed = 0

    local _, moved = Functions:ApplyShoulderOffset(false)
    if moved then
        -- The camera moved: go back to per-frame responsiveness immediately.
        self.idleFor = 0
        self.interval = SHOULDER.UPDATE_INTERVAL
        return
    end

    self.idleFor = (self.idleFor or 0) + interval
    if self.idleFor >= SHOULDER.IDLE_AFTER then
        self.interval = SHOULDER.IDLE_INTERVAL
    end
end)
shoulderHandlerFrame:Hide()

function Functions:IsForeverActionCamRuntimeAllowed()
    -- Product rule: on Forever, Action Camera now belongs to the built-in
    -- Gamepad UI (Alpha) workflow. Do not leave a previously-enabled shoulder
    -- profile active after that master mode is turned off. Other WoW flavours
    -- keep their existing, independent ActionCam behaviour.
    if not Compat.IS_FOREVER then
        return true
    end

    local gamePad = ns.GamePad
    if not (gamePad and gamePad.IsSupported and gamePad:IsSupported()) then
        return false
    end
    return gamePad:IsActive() and true or false
end

function Functions:ShouldEnableShoulderNow()
    local db = DB()
    if not db then return false end
    if not self:IsForeverActionCamRuntimeAllowed() then return false end

    local inCombatEnabled = db.actionCamShoulderInCombat and true or false
    local outOfCombatEnabled = db.actionCamShoulderOutOfCombat and true or false

    if not inCombatEnabled and not outOfCombatEnabled then
        return false
    end
    if inCombatEnabled and outOfCombatEnabled then
        return true
    end

    -- Explicit branch: `inCombat and inCombatEnabled or outOfCombatEnabled`
    -- fell through to the out-of-combat flag whenever the in-combat one was off,
    -- so "out of combat only" stayed active during combat.
    if self:IsShoulderCombatContext() then
        return inCombatEnabled
    end
    return outOfCombatEnabled
end

-- The single combat rule for the shoulder camera: the same combined trigger
-- (player, group, threat) that the combat camera uses. Both applying the
-- shoulder and the toggle command must read this, or the toggle edits the
-- checkbox for the other context.
function Functions:IsShoulderCombatContext()
    local db = DB()
    if not db then return false end
    local signals = GetCombatSignals(db)
    return GetCombatActivation(db, signals) and true or false
end

function Functions:UpdateActionCam()
    if self:IsGameCameraActive() then return end
    local db = DB()
    if not db then return end

    local guard = ns.CVarGuard

    local function PublishActionCamIntent(shoulderWanted, pitchWanted)
        if not (guard and guard.SetActionCamIntent) then return false end
        local ok, changed = pcall(guard.SetActionCamIntent, guard, shoulderWanted, pitchWanted)
        return ok and changed and true or false
    end

    local runtimeAllowed = self:IsForeverActionCamRuntimeAllowed()
    local shoulderManaged = runtimeAllowed
        and (db.actionCamShoulderInCombat or db.actionCamShoulderOutOfCombat)
        and true or false
    local pitchManaged = runtimeAllowed and db.actionCamPitch and true or false
    local pitchWanted = pitchManaged

    local dragonRaceFirstPerson = runtimeAllowed and self:ShouldUseDragonRacingFirstPerson(db) or false
    local shoulderWanted = shoulderManaged
        and (not dragonRaceFirstPerson)
        and self:ShouldEnableShoulderNow()
        or false

    -- ActionCam order matters on Forever. Its client default currently leaves
    -- CameraKeepCharacterCentered enabled, and since 11.0.2
    -- cameraReduceUnexpectedMovement can also suppress test_cameraOverShoulder.
    -- Mature camera addons such as DynamicCam disable those blockers before
    -- applying the shoulder CVar. Publish intent first, then synchronously arm
    -- CVarGuard before touching test_cameraDynamicPitch/test_cameraOverShoulder.
    local intentChanged = PublishActionCamIntent(shoulderWanted, pitchWanted)

    local blockersReady = true
    local blockerReason = nil
    if shoulderWanted or pitchWanted then
        -- Fast path: when intent has not changed and both blocker CVars are
        -- already clear, do not force a full guard reconciliation on every
        -- Smart Zoom/camera pass. External CVar changes have their own event
        -- path and will invalidate this state immediately.
        if guard and guard.IsActionCamReady then
            local ok, ready, reason = pcall(guard.IsActionCamReady, guard, shoulderWanted, pitchWanted)
            if ok then
                blockersReady = ready and true or false
                blockerReason = reason
            end
        end

        if intentChanged or not blockersReady then
            if guard and guard.Refresh then
                local ok, err = pcall(guard.Refresh, guard, true)
                if not ok then
                    blockersReady = false
                    blockerReason = "guard-error"
                    Functions:logMessage("error", "ActionCam compatibility guard failed: " .. tostring(err))
                end
            end

            if blockerReason ~= "guard-error" and guard and guard.IsActionCamReady then
                local ok, ready, reason = pcall(guard.IsActionCamReady, guard, shoulderWanted, pitchWanted)
                if ok then
                    blockersReady = ready and true or false
                    blockerReason = reason
                else
                    blockersReady = false
                    blockerReason = "readiness-error"
                    Functions:logMessage("error", "ActionCam readiness check failed: " .. tostring(ready))
                end
            end
        end
    end

    -- If a client-protected blocker could not be cleared, keep the desired
    -- intent published so the guard can retry after combat, but do not repeatedly
    -- hammer ActionCam CVars that the client is currently suppressing.
    local pitchApplied = pitchWanted and blockersReady
    if pitchManaged then
        self:UpdateOwnedActionCamCVar("test_cameraDynamicPitch", pitchApplied and 1 or 0)
    else
        self:RestoreOwnedActionCamCVar("test_cameraDynamicPitch")
    end

    local shoulderApplied = shoulderWanted and blockersReady
    if shoulderManaged and dragonRaceFirstPerson then
        -- Only Smart Zoom owns the distance. This path runs on every
        -- shoulder refresh, even while Peek or AFK has the camera.
        raceFirstPersonApplied = true
        shoulderHandlerFrame:Hide()
        shoulderHandlerFrame:ResetPolling()
        shoulderHandlerFrame.lastZoom = -1
        shoulderHandlerFrame.lastOffset = nil
        self:UpdateOwnedActionCamCVar("test_cameraOverShoulder", 0)
    else
        raceFirstPersonApplied = false

        if shoulderManaged and shoulderApplied then
            shoulderHandlerFrame:Show()
            shoulderHandlerFrame:ResetPolling()
            self:ApplyShoulderOffset(true)
        else
            shoulderHandlerFrame:Hide()
            shoulderHandlerFrame:ResetPolling()
            shoulderHandlerFrame.lastZoom = -1
            shoulderHandlerFrame.lastOffset = nil
            if shoulderManaged then
                self:UpdateOwnedActionCamCVar("test_cameraOverShoulder", 0)
            else
                self:RestoreOwnedActionCamCVar("test_cameraOverShoulder")
            end
        end
    end

    -- Gamepad face-direction compatibility is a second layer: ActionCam intent
    -- and blockers are resolved first, then controller-specific movement policy.
    if intentChanged and ns.GamePad and ns.GamePad.RefreshFaceMovement then
        pcall(ns.GamePad.RefreshFaceMovement, ns.GamePad)
    end

    -- On disable (or a partial transition such as shoulder off / pitch still on)
    -- reconcile after the ActionCam CVars have been cleared so saved Blizzard
    -- motion settings can be restored without a one-frame fight.
    if not shoulderWanted and not pitchWanted then
        if ns.GamePad and ns.GamePad.SetActionCamBlockerReason then
            pcall(ns.GamePad.SetActionCamBlockerReason, ns.GamePad, nil)
        end
        RequestCVarGuardRefresh(true)
    elseif not blockersReady then
        RequestCVarGuardRefresh(true)
        if blockerReason and ns.GamePad and ns.GamePad.SetActionCamBlockerReason then
            pcall(ns.GamePad.SetActionCamBlockerReason, ns.GamePad, blockerReason)
        end
    else
        if ns.GamePad and ns.GamePad.SetActionCamBlockerReason then
            pcall(ns.GamePad.SetActionCamBlockerReason, ns.GamePad, nil)
        end
        RequestCVarGuardRefresh(false)
    end
end

function Functions:ToggleActionCamShoulderForCurrentContext()
    local db = DB()
    if not db then return false end

    local inCombat = self:IsShoulderCombatContext()
    local key = inCombat and "actionCamShoulderInCombat" or "actionCamShoulderOutOfCombat"
    db[key] = not db[key]
    self:UpdateActionCam()
    NotifyConfigChanged()
    return db[key]
end

function Functions:SwapActionCamShoulder()
    local db = DB()
    if not db then return nil end

    local offset = ClampNumber(db.actionCamShoulderOffset, SHOULDER.OFFSET_MIN, SHOULDER.OFFSET_MAX)
        or SHOULDER.OFFSET_DEFAULT
    if math_abs(offset) < SHOULDER.OFFSET_EPSILON then
        offset = SHOULDER.OFFSET_DEFAULT
    else
        offset = -offset
    end
    db.actionCamShoulderOffset = offset
    self:UpdateActionCam()
    NotifyConfigChanged()
    return offset
end

function Functions:CenterActionCamShoulder()
    local db = DB()
    if not db then return false end
    db.actionCamShoulderOffset = 0
    self:UpdateActionCam()
    NotifyConfigChanged()
    return true
end

function Functions:OpenActionCamSettings()
    if IS_FOREVER and ns.Config and ns.Config.OpenGamePadPanel then
        ns.Config:OpenGamePadPanel()
        return true
    end
    if ns.Config and ns.Config.Open then
        ns.Config:Open()
        return true
    end
    return false
end

-- cameraZoomSpeed is a persistent client CVar that LibCamera temporarily lowers
-- for smooth transitions. An interrupted transition (reload, disconnect, crash,
-- a restore rejected during combat lockdown) could leave it at a tiny value in
-- Config.wtf, which made the plain mouse-wheel zoom appear dead even with every
-- addon disabled. Below this speed the native wheel zoom is unusable, and MCD's
-- own setting never goes lower, so such a value is treated as damage.
Functions.MIN_SANE_ZOOM_SPEED = 1

function Functions:RepairCameraZoomSpeed()
    ResolveOptionalLibs()
    local store = ns.Database and ns.Database.GetGlobalStore and ns.Database:GetGlobalStore() or nil
    if LibCamera and LibCamera.SetZoomSpeedStore then
        LibCamera:SetZoomSpeedStore(store)
    end
    if LibCamera and LibCamera.GetPendingZoomSpeed and LibCamera:GetPendingZoomSpeed() then
        -- This session still owns an override; LibCamera restores it itself.
        return false
    end
    if not Compat.HasCVar or not Compat.HasCVar("cameraZoomSpeed") then return false end

    local current = Compat.SafeGetCVarNumber and Compat.SafeGetCVarNumber("cameraZoomSpeed") or nil
    local target = store and tonumber(store.pendingZoomSpeed) or nil
    if target and target < Functions.MIN_SANE_ZOOM_SPEED then target = nil end
    if not target and current and current < Functions.MIN_SANE_ZOOM_SPEED then
        target = (Compat.SafeGetCVarNumberDefault and Compat.SafeGetCVarNumberDefault("cameraZoomSpeed")) or 20
    end
    if store then store.pendingZoomSpeed = nil end
    if not target or (current and math_abs(current - target) < 0.0001) then return false end

    if Compat.SafeSetCVar and Compat.SafeSetCVar("cameraZoomSpeed", target) then
        Functions:SendMessage(string.format(L["MSG_ZOOM_SPEED_REPAIRED"]
            or "Camera zoom speed was left at %s by an interrupted transition; restored to %s.",
            tostring(current), tostring(target)))
        return true
    end
    -- Could not write now (e.g. locked down): keep it for the next attempt.
    if store then store.pendingZoomSpeed = target end
    return false
end

function Functions:PrepareForLogout()
    -- Put cameraZoomSpeed back before the client saves Config.wtf. If the write
    -- is refused, LibCamera keeps the original in SavedVariables for next login.
    ResolveOptionalLibs()
    if LibCamera and LibCamera.StopZooming then
        pcall(LibCamera.StopZooming, LibCamera, true)
    end

    -- Temporary ActionCam values should never become the next session's client
    -- defaults simply because the player logged out while the feature was on.
    -- Keep the profile preference, release only the runtime ownership. The next
    -- login/world-entry pass will re-apply it after the camera is initialized.
    shoulderHandlerFrame:Hide()
    shoulderHandlerFrame:ResetPolling()
    shoulderHandlerFrame.lastZoom = -1
    shoulderHandlerFrame.lastOffset = nil
    raceFirstPersonApplied = false

    local guard = ns.CVarGuard
    if guard and guard.SetActionCamIntent then
        guard:SetActionCamIntent(false, false)
    end
    if guard and guard.RestoreActionCamOutputs then
        guard:RestoreActionCamOutputs()
    end
    if guard and guard.Refresh then
        guard:Refresh(true)
    end

    if ns.GamePad and ns.GamePad.ReleaseFaceMovement then
        pcall(ns.GamePad.ReleaseFaceMovement, ns.GamePad)
    end
end

-- =====================================================================
-- 12) SMART ZOOM CORE (FIXED: no “sticky” state)
-- =====================================================================
-- Hot path. Returns a tiny context table rather than the full status snapshot;
-- UpdateSmartZoomState only ever reads resolvedContext off the third value.
local function ComputeDesiredState(db)
    local state, targetYards, resolvedContext = ResolveZoomTarget(db)
    return state, targetYards, { resolvedContext = resolvedContext }
end

local function ClearStateManualOverride(state)
    if state then
        stateManualOverride[state] = false
        return
    end

    for stateKey in pairs(stateManualOverride) do
        stateManualOverride[stateKey] = false
    end
end

local function SaveCurrentZoomForState(state)
    if not state then return end
    if Functions._resumingCamera then
        -- The live zoom still belongs to the scene we just left.
        local saved = Functions._resumingCamera
        if saved.profile == DB() then lastZoomByState[state] = saved.zoom end
        return
    end
    if afkCamera.exiting then
        -- The visible AFK close-up is not a manual zoom for the previous state.
        if state == afkCamera.smartState and afkCamera.zoom ~= nil then
            lastZoomByState[state] = afkCamera.zoom
        end
        return
    end
    local currentZoom = Functions:ReadCameraZoom()
    if currentZoom == nil then return end
    -- Leaving a state while the addon is still moving the camera into it
    -- (dismounted, and combat starts half a second later) would remember a
    -- point halfway along the move as the player's zoom. What the player
    -- chose for that state is where the camera was going.
    if state == currentZoomState and lastAutoAppliedZoomYards ~= nil and Functions._autoMoveEndsAt
        and (GetTime and GetTime() or 0) < Functions._autoMoveEndsAt then
        currentZoom = lastAutoAppliedZoomYards
    end
    -- A camera still sitting on the distance the addon itself applied for this
    -- state is not the player's choice. Remembering it made the return ignore
    -- a Normal Distance (or any state distance) changed meanwhile, e.g. in
    -- combat or on a mount: the camera went back to the old value.
    local autoTarget = Functions._stateAutoTarget[state]
    if autoTarget and math_abs(currentZoom - autoTarget) <= 0.35 then
        lastZoomByState[state] = nil
        return
    end
    lastZoomByState[state] = currentZoom
end

-- The configured distance each state was last driven to (not a restored zoom).
Functions._stateAutoTarget = {}

local function RememberStateSource(newState, oldState)
    if not newState then return end
    lastStateSource[newState] = oldState
end

local function GetRestoreZoomTarget(db, oldState, newState, targetYards)
    if not db or not newState or not targetYards then return nil end

    local restoreSetting = tostring(db.zoomRestoreSetting or "adaptive")
    if restoreSetting == "never" then
        return nil
    end

    local savedZoom = lastZoomByState[newState]
    if savedZoom == nil then
        return nil
    end

    if savedZoom > (targetYards + 0.35) then
        return nil
    end

    if restoreSetting == "always" then
        return math.min(savedZoom, targetYards)
    end

    -- Adaptive: only when coming back to the state the camera came from
    -- (mount -> combat -> mount), not to any earlier visit of that state.
    -- RememberStateSource has already run for this change, so the old state's
    -- own source is what tells where the camera came from.
    -- A chain of temporary states (normal -> mount -> combat -> normal,
    -- normal -> mount -> NPC window -> normal) also returns to where it
    -- started: that calm zoom is the most recent one, not an old ride.
    if lastStateSource[oldState] ~= newState and Functions._chainOrigin ~= newState then
        return nil
    end

    return math.min(savedZoom, targetYards)
end

local function HasStateManualOverride(state, targetYards, transitionTime, db)
    if currentZoomState ~= state then
        return false
    end

    if not db or db.respectManualStateZoom == false then
        return false
    end

    if state ~= ZOOM_STATE_MOUNT and state ~= ZOOM_STATE_COMBAT then
        return false
    end

    local currentZoom = Functions:ReadCameraZoom()
    if currentZoom == nil or targetYards == nil then
        return stateManualOverride[state]
    end

    if lastAutoAppliedZoomYards ~= nil and math_abs(targetYards - lastAutoAppliedZoomYards) > 0.1 then
        stateManualOverride[state] = false
        return false
    end

    local now = GetTime and GetTime() or 0
    local settleWindow = (transitionTime or 0) + 0.25
    if lastAutoAppliedAt and (now - lastAutoAppliedAt) < settleWindow then
        return stateManualOverride[state]
    end

    if math_abs(currentZoom - targetYards) > 0.35 then
        stateManualOverride[state] = true
    end

    return stateManualOverride[state]
end

function Functions:GetPresetDistanceKey(presetKey)
    for distanceKey, boundPresetKey in pairs(DISTANCE_PRESET_BINDINGS) do
        if boundPresetKey == presetKey then return distanceKey end
    end
    return nil
end

function Functions:ShouldApplyOptionImmediately(key)
    local db = DB()
    if not db then return true end

    -- Return delays are hysteresis values: changing one must not yank the camera
    -- right now, it only affects the next time combat ends.
    if key == "dismountDelay" or DELAY_KEYS[key] then
        return false
    end

    local state, combatContext = GetCurrentZoomContext(db)

    if key == "houseZoomFactor" then
        return state == Functions.ZOOM_STATE_HOUSE
    elseif key == "cityZoomFactor" then
        return state == Functions.ZOOM_STATE_CITY
    elseif key == "interactionZoomFactor" then
        return state == Functions.ZOOM_STATE_INTERACTION
    elseif key == "teleportZoomFactor" then
        return state == Functions.ZOOM_STATE_TELEPORT
    elseif key == "fishingZoomFactor" then
        return state == Functions.ZOOM_STATE_FISHING
    elseif key == "fishingReturnDelay" or key == "swimReturnDelay" then
        return false
    elseif key == "swimZoomFactor" then
        return state == Functions.ZOOM_STATE_SWIMMING
    elseif key == "indoorZoomFactor" then
        return state == Functions.ZOOM_STATE_INDOOR
    elseif key == "indoorReturnDelay" or key == "cityReturnDelay" then
        return false
    elseif key == "minZoomFactor" then
        return state == ZOOM_STATE_NONE and GetDistancePresetId(db, key) == "manual"
    elseif key == "mountZoomFactor" then
        return state == ZOOM_STATE_MOUNT and GetDistancePresetId(db, key) == "manual"
    elseif key == "worldCombatZoomFactor" then
        return state == ZOOM_STATE_COMBAT and combatContext == "world" and GetDistancePresetId(db, key) == "manual"
    elseif COMBAT_CONTEXT_BY_DISTANCE_KEY[key] then
        return state == ZOOM_STATE_COMBAT
            and combatContext == COMBAT_CONTEXT_BY_DISTANCE_KEY[key]
            and GetDistancePresetId(db, key) == "manual"
    elseif key == "maxZoomFactor" then
        return not Functions:SmartZoomOwnsCap(db) and GetDistancePresetId(db, key) == "manual"
    elseif key == "cameraIndirectOffset" then
        return true
    elseif Functions:GetPresetDistanceKey(key) then
        -- `key` is a PRESET key here (DISTANCE_PRESET_BINDINGS is keyed by
        -- the distance key, so the old lookup never matched and every preset
        -- change re-applied the camera, whatever state it belonged to).
        local distanceKey = Functions:GetPresetDistanceKey(key)
        if distanceKey == "maxZoomFactor" then
            return not Functions:SmartZoomOwnsCap(db)
        elseif distanceKey == "minZoomFactor" then
            return state == ZOOM_STATE_NONE and (db.autoCombatZoom or db.autoMountZoom) and true or false
        elseif distanceKey == "mountZoomFactor" then
            return state == ZOOM_STATE_MOUNT
        elseif COMBAT_CONTEXT_BY_DISTANCE_KEY[distanceKey] then
            return state == ZOOM_STATE_COMBAT
                and combatContext == COMBAT_CONTEXT_BY_DISTANCE_KEY[distanceKey]
        end
    end

    return true
end

-- Settings that define a distance (or its preset) re-apply the target at once
-- ("manual_update"). Every other setting only re-evaluates the situation
-- ("option_changed"): the camera moves when the state or its target changed,
-- never just because a checkbox elsewhere was clicked.
-- Max Distance and its preset are not listed: under Smart Zoom they only move
-- the wheel limit (a drifted cap is repaired by any pass), and Manual mode
-- applies the cap on every pass anyway.
Functions.FORCE_APPLY_KEYS = {
    minZoomFactor = true, mountZoomFactor = true,
    indoorZoomFactor = true, interactionZoomFactor = true, houseZoomFactor = true,
    cityZoomFactor = true, teleportZoomFactor = true, fishingZoomFactor = true,
    swimZoomFactor = true,
}
function Functions:GetOptionApplyReason(key)
    if self.FORCE_APPLY_KEYS[key] or COMBAT_CONTEXT_BY_DISTANCE_KEY[key] then
        return "manual_update"
    end
    local distanceKey = self:GetPresetDistanceKey(key)
    if distanceKey and distanceKey ~= "maxZoomFactor" then
        return "manual_update"
    end
    return "option_changed"
end

-- The maximum-distance cap Smart Zoom applies for a state. By default Smart
-- Zoom moves only the CURRENT distance and leaves the cap at the player's Max
-- Distance: lowering the cap to each activity's distance locked players out of
-- zooming further, overrode other addons/game settings that own the cap, and
-- left a short cap behind in Config.wtf once MCD was disabled (Retail 12.x has
-- no game setting left to raise it again). The old behaviour is opt-in.
function Functions:SmartZoomOwnsCap(db)
    return db and (db.autoCombatZoom or db.autoMountZoom) and db.smartZoomLimitsMaxDistance and true or false
end

function Functions:GetSmartZoomCapYards(db, targetYards)
    if not db or db.smartZoomLimitsMaxDistance then
        return targetYards
    end
    local maxYards = (ns.Database and ns.Database.DEFAULTS and ns.Database.DEFAULTS.MAX_POSSIBLE_DISTANCE)
        or (Compat.MAX_CAMERA_YARDS or (USES_MODERN_API and 39 or 50))
    local userMax = GetDistanceValue(db, "maxZoomFactor") or db.maxZoomFactor or maxYards
    -- Never below the player's Max Distance; an activity distance configured
    -- beyond it still raises the cap so that activity stays reachable.
    return math.max(userMax, tonumber(targetYards) or 0)
end

function Functions:UpdateSmartZoomState(event)
    -- AFK zoom has its own distance and entry snapshot. Queued world/combat
    -- updates must not replace that target or overwrite normal-state history.
    -- A held peek owns the camera the same way until the key is released.
    if afkActive or Functions._peek or Functions:IsGameCameraActive() then return end
    local db = DB()
    Functions:RefreshIndoorWatch(db)
    if not db then return end
    if not db.autoCombatZoom and not db.autoMountZoom then
        -- Smart Zoom was switched off while a peek, the barbershop or the
        -- house editor held the camera: AdjustCamera skipped the switch to
        -- manual mode then, so the next pass makes it.
        if currentZoomState ~= ZOOM_STATE_MANUAL then
            Functions:AdjustCamera(true, "manual_mode")
        end
        return
    end

    Functions:EnsureGroupCombatWatch()
    Functions:PerfCount("cameraPasses")

    local previousState = currentZoomState
    local previousCombatContext = lastCombatContext
    local newState, targetYards, snapshot = ComputeDesiredState(db)
    local capYards = Functions:GetSmartZoomCapYards(db, targetYards)
    local transitionTime = db.zoomTransitionTime or 0.5
    if newState == Functions.ZOOM_STATE_TELEPORT then
        -- Arrive as the teleport happens, not half a second into the cast.
        local _, castLeft = Functions:GetTeleportCast()
        if castLeft and castLeft > transitionTime then transitionTime = castLeft end
    end

    if CameraStateController and CameraStateController.SetState then
        CameraStateController:SetState(newState, targetYards, snapshot and snapshot.resolvedContext, event or "smart_zoom")
    end

    -- A zone change can select a new combat target without changing state
    -- or wheel cap. Those two alone cannot identify a redundant update.
    local changedActivity = previousState == ZOOM_STATE_COMBAT and newState == ZOOM_STATE_COMBAT
        and snapshot and snapshot.resolvedContext ~= previousCombatContext
    if snapshot and snapshot.resolvedContext and newState == ZOOM_STATE_COMBAT then
        lastCombatContext = snapshot.resolvedContext
    end

    if afkCamera.exiting and afkCamera.sameContext and not afkCamera.changedZoom then
        stateToken = stateToken + 1
        currentZoomState = newState
        CancelTransition()
        ApplyZoomCap(capYards)
        NotifyConfigChanged(newState, targetYards)
        return
    end

    local stateChanged = (newState ~= previousState)
    if stateChanged then
        -- While a return to the previous state is still pending the camera
        -- never got there: it still shows the state before it (a doorway
        -- brushed during the indoor delay would otherwise save the indoor
        -- distance as the player's normal zoom).
        if not pendingReturnInfo then
            SaveCurrentZoomForState(previousState)
        end
        RememberStateSource(newState, previousState)
        -- The calm state a chain of temporary states started from.
        if Functions.IsCalmState(previousState) and not Functions.IsCalmState(newState) then
            Functions._chainOrigin = previousState
        end

        if newState == ZOOM_STATE_MOUNT or newState == ZOOM_STATE_COMBAT then
            ClearStateManualOverride(newState)
        end
        if previousState == ZOOM_STATE_MOUNT or previousState == ZOOM_STATE_COMBAT then
            ClearStateManualOverride(previousState)
        end
    end

    local appliedTargetYards = targetYards
    if afkCamera.exiting and afkCamera.changedZoom then
        appliedTargetYards = afkCamera.restoreZoom or targetYards
    elseif stateChanged then
        local restoredTarget = GetRestoreZoomTarget(db, previousState, newState, targetYards)
        if restoredTarget ~= nil then
            appliedTargetYards = restoredTarget
        end
    end
    if stateChanged and Functions.IsCalmState(newState) then
        Functions._chainOrigin = nil
    end

    -- The delayed cap reduction belongs to the current animation. A queued
    -- event must not restart it at the preset distance while restoring a
    -- closer saved zoom. Explicit edits still replace the transition.
    if not changedActivity and newState == currentZoomState and event ~= "manual_update"
        and runtimeCache.pendingZoomCap == capYards and not afkCamera.exiting then
        NotifyConfigChanged(newState, targetYards)
        return
    end

    -- A scheduled return is still valid while its deadline is pending and the
    -- normal target is unchanged. A routine re-evaluation (aura, roster,
    -- queued event) must not cut the delay short; only a new pull/mount, a
    -- changed target or an explicit manual update replaces it.
    if Functions.IsCalmState(newState) and newState == currentZoomState
        and pendingReturnInfo and event ~= "manual_update" and not afkCamera.exiting
        and pendingReturnInfo.target == targetYards
        -- Due in this very frame still counts: its timer runs next and moves
        -- the camera. Repairing the cap first made the camera jump.
        and (GetTime and GetTime() or 0) - pendingReturnInfo.fireAt < 1 then
        NotifyConfigChanged(newState, targetYards)
        return
    end

    -- If going INTO combat or mount, always cancel pending “zoom-in”
    -- (prevents normal transition from firing after re-enter combat)
    if not Functions.IsCalmState(newState) then
        CancelTransition()
    end

    -- Same state? only re-apply when the current camera cap drifted away
    -- or when we explicitly force a manual refresh.
    local stateSame = (newState == currentZoomState)
    local capAligned = IsZoomCapAligned(capYards)
    if stateSame and not Functions._resumingCamera and not afkCamera.exiting and HasStateManualOverride(newState, targetYards, transitionTime, db) then
        if not capAligned then
            ApplyZoomCap(capYards)
        end
        NotifyConfigChanged(newState, targetYards)
        return
    end
    if stateSame and not changedActivity and event ~= "manual_update"
        and not (afkCamera.exiting and afkCamera.changedZoom) then
        -- Routine passes (world events, settings that do not change this
        -- state's distance) only repair a drifted cap. Animating to the
        -- target here threw away the player's own wheel zoom every time.
        if not capAligned then
            ApplyZoomCap(capYards)
        end
        NotifyConfigChanged(newState, targetYards)
        return
    end

    -- Any change invalidates old delayed timers
    stateToken = stateToken + 1
    currentZoomState = newState
    Functions._stateAutoTarget[newState] = targetYards

    -- Record the player's combat rhythm across this transition. This has to
    -- happen before the delay is computed below, so the lull that just ended is
    -- already part of the sample set that decides how long to wait.
    if newState == ZOOM_STATE_COMBAT then
        if previousState ~= ZOOM_STATE_COMBAT then
            NoteCombatStarted()
        end
    elseif previousState == ZOOM_STATE_COMBAT then
        NoteCombatEnded()
    end

    if Functions.IsCalmState(newState) and event ~= "manual_update" then
        local delay = 0
        local returnKind = nil
        local returnContext = nil

        if previousState == ZOOM_STATE_COMBAT then
            returnKind = "combat"
            returnContext = previousCombatContext or "world"
            -- Adaptive: while the player keeps re-pulling, this stretches to
            -- cover the observed lulls so the camera stops pumping in and out.
            delay = GetAdaptiveReturnDelay(db, returnContext)
        elseif previousState == ZOOM_STATE_MOUNT then
            returnKind = "mount"
            delay = db.dismountDelay or 0
        elseif previousState == Functions.ZOOM_STATE_INTERACTION then
            -- One NPC window handing over to the next (gossip -> merchant,
            -- gossip -> quest) closes the first a server round trip before
            -- the second opens. Returning at once pumped the camera out and
            -- back in on every hand-over.
            returnKind = "interaction"
            delay = Functions.INTERACTION_RETURN_DELAY or 0
        elseif previousState == Functions.ZOOM_STATE_SWIMMING then
            -- Bobbing at the surface or wading along a shore flips
            -- IsSwimming back and forth: coming out of the water waits.
            returnKind = "swimming"
            delay = db.swimReturnDelay or 0
        elseif previousState == Functions.ZOOM_STATE_FISHING then
            -- Time to cast the line again without the camera leaving.
            returnKind = "fishing"
            delay = db.fishingReturnDelay or 0
        elseif not Functions.IsCalmStepDown(previousState, newState) then
            -- Moving to a closer calm place (into an inn, a house) is instant.
            delay = 0
        elseif previousState == Functions.ZOOM_STATE_INDOOR then
            -- Hysteresis for doorways: going in is instant, coming out waits,
            -- so walking along a threshold does not pump the camera.
            returnKind = "indoor"
            delay = db.indoorReturnDelay or 0
        elseif previousState == Functions.ZOOM_STATE_CITY then
            -- Same hysteresis at the edge of a city or an inn's rested area.
            returnKind = "city"
            delay = db.cityReturnDelay or 0
        end

        local myToken = stateToken
        -- A wheel notch from the player after this point means they took the
        -- camera while the return was waiting.
        local scheduledAt = GetTime and GetTime() or 0

        if delay <= 0 then
            pendingReturnInfo = nil
            if CameraStateController and CameraStateController.ClearPendingReturn then
                CameraStateController:ClearPendingReturn()
            end
            ApplyZoomTransition(appliedTargetYards, transitionTime, capYards)
            Functions:logMessage("info", string.format(L["SMART_ZOOM_MSG"] or "Smart Zoom: state=%s, target=%.1f yards", newState, appliedTargetYards))
            NotifyConfigChanged()
            return
        end

        ScheduleTransition(delay, function()
            if myToken ~= stateToken then return end
            -- The house editor (or a peek) owns the camera now; closing it
            -- re-applies the state, so this delayed return has nothing to do.
            if Functions._peek or Functions:IsGameCameraActive() then return end
            pendingReturnInfo = nil
            if CameraStateController and CameraStateController.ClearPendingReturn then
                CameraStateController:ClearPendingReturn()
            end

            local liveDb = DB()
            if not liveDb then return end

            local nowState = ComputeDesiredState(liveDb)
            if nowState ~= newState then
                -- The situation changed without an event that re-evaluated
                -- it (e.g. back in the rested area at the edge of a city).
                -- Dropping the return here left the state machine on a
                -- state the camera never reached; evaluate it now instead.
                Functions:InvalidateRuntimeCaches("combat-only")
                Functions:UpdateSmartZoomState("auto_update")
                return
            end
            capYards = Functions:GetSmartZoomCapYards(liveDb, targetYards)

            -- The player zoomed with the wheel while the return was waiting:
            -- they took the camera, so only the cap follows the new state.
            -- ("Limit Max Distance" makes the cap part of the state: it still moves.)
            local liveZoom = Functions:ReadCameraZoom()
            if liveDb.respectManualStateZoom ~= false and not Functions:SmartZoomOwnsCap(liveDb)
                and (Functions._lastPlayerZoomAt or 0) > scheduledAt and liveZoom then
                lastAutoAppliedZoomYards = nil
                ApplyZoomCap(math.max(capYards, liveZoom))
                Functions:logMessage("info", "Smart Zoom: return skipped, the player zoomed during the delay")
                NotifyConfigChanged()
                return
            end

            ApplyZoomTransition(appliedTargetYards, transitionTime, capYards)
            Functions:logMessage("info", string.format(L["SMART_ZOOM_MSG"] or "Smart Zoom: state=%s, target=%.1f yards", newState, appliedTargetYards))
            NotifyConfigChanged()
        end)
        pendingReturnInfo = {
            -- The preset and the saved wheel distance are distinct. Temporary
            -- camera modes must resume the actual destination of the return.
            profile = db, state = newState, destination = appliedTargetYards,
            kind = returnKind,
            context = returnContext,
            delay = delay,
            target = targetYards,
            fireAt = (GetTime and GetTime() or 0) + delay,
        }
        if CameraStateController and CameraStateController.SetPendingReturn then
            CameraStateController:SetPendingReturn(pendingReturnInfo)
        end
        NotifyConfigChanged()
    else
        pendingReturnInfo = nil
        if CameraStateController and CameraStateController.ClearPendingReturn then
            CameraStateController:ClearPendingReturn()
        end
        ApplyZoomTransition(appliedTargetYards, transitionTime, capYards)
        if snapshot and snapshot.resolvedContext then
            Functions:logMessage("info", string.format(L["SMART_ZOOM_MSG"] or "Smart Zoom: state=%s, target=%.1f yards", newState, appliedTargetYards) .. " [" .. tostring(snapshot.resolvedContext) .. "]")
        else
            Functions:logMessage("info", string.format(L["SMART_ZOOM_MSG"] or "Smart Zoom: state=%s, target=%.1f yards", newState, appliedTargetYards))
        end
        NotifyConfigChanged()
    end
end

-- =====================================================================
-- INDOOR WATCH
-- =====================================================================
-- The client fires no event when IsIndoors() flips (ZONE_CHANGED_INDOORS only
-- covers named sub-zones), so a small poller compares it while the feature is
-- on. It is hidden - and costs nothing - whenever no watched option is on
-- (Indoor Distance, the house distance, Mount Distance on flight paths or in
-- vehicles).
Functions.INDOOR_POLL_SECONDS = 0.25

-- The house interior is watched the same way: C_Housing.IsInsideHouse has no
-- enter/leave event (HOUSE_PLOT_* only cover the plot outside).
function Functions:GetPlaceKey(db)
    local indoors = db and db.indoorZoom and SafeBoolCall(_G.IsIndoors) or false
    local house = false
    if db and db.houseZoom and self:SupportsHousing() then
        house = SafeBoolCall(C_Housing.IsInsideHouse)
    end
    -- Flight paths too: PLAYER_CONTROL_LOST/GAINED fire around the taxi
    -- ride, but UnitOnTaxi can flip a moment after them, with no event of its
    -- own. Read only at the event, the ride was missed (no mount distance in
    -- flight) or outlived the landing (stuck at the mount distance, so
    -- mounting afterwards changed nothing). Vehicles get the same guard.
    local taxi = db and db.autoMountZoom and db.mountZoomOnTaxi and SafeBoolCall(UnitOnTaxi, "player") or false
    local vehicle = db and db.autoMountZoom and db.mountZoomInVehicle and SafeBoolCall(_G.UnitInVehicle, "player") or false
    local swimming = db and db.swimZoom and SafeBoolCall(_G.IsSwimming, "player") or false
    return (indoors and "i" or "-") .. (house and "h" or "-") .. (taxi and "t" or "-") .. (vehicle and "v" or "-")
        .. (swimming and "s" or "-")
end

function Functions:RefreshIndoorWatch(db)
    db = db or DB()
    local smart = db and (db.autoCombatZoom or db.autoMountZoom)
    local wantIndoor = db and db.indoorZoom and type(_G.IsIndoors) == "function"
    local wantHouse = db and db.houseZoom and self:SupportsHousing()
    local wantTravel = db and db.autoMountZoom and (db.mountZoomOnTaxi or db.mountZoomInVehicle)
    local wantSwim = db and db.swimZoom and type(_G.IsSwimming) == "function"
    local wanted = smart and (wantIndoor or wantHouse or wantTravel or wantSwim) and true or false
    local watch = self._indoorWatch
    if not wanted then
        if watch then watch:Hide() end
        return
    end
    if not watch then
        if type(CreateFrame) ~= "function" then return end
        watch = CreateFrame("Frame")
        watch.elapsed = 0
        watch:SetScript("OnUpdate", function(frame, elapsed)
            frame.elapsed = frame.elapsed + (tonumber(elapsed) or 0)
            if frame.elapsed < Functions.INDOOR_POLL_SECONDS then return end
            frame.elapsed = 0
            local place = Functions:GetPlaceKey(DB())
            if place ~= frame.lastPlace then
                frame.lastPlace = place
                Functions:RequestUpdate("combat-only")
            end
        end)
        self._indoorWatch = watch
    end
    if not watch:IsShown() then
        watch.lastPlace = self:GetPlaceKey(db)
        watch.elapsed = 0
        watch:Show()
    end
end

-- =====================================================================
-- PLAYER HOUSING
-- =====================================================================
-- The house editor drives its own camera. Smart Zoom stays out of it entirely
-- - a queued update could otherwise move the camera or, with "Limit Max
-- Distance" on, cap the editor's zoom - and catches up once the editor closes.
-- Every client's engine has C_Housing: Classic documents it and Forever's
-- minimap calls it. Only Retail loads the housing UI (Blizzard_Housing* are
-- AllowLoadGameType standard), so only Retail has houses to enter.
function Functions:SupportsHousing()
    if not Compat.IS_RETAIL then return false end
    local housing = _G.C_Housing
    return type(housing) == "table" and type(housing.IsInsideHouse) == "function"
end

function Functions:IsHouseEditorActive()
    local editor = _G.C_HouseEditor
    if type(editor) ~= "table" then return false end
    return SafeBoolCall(editor.IsHouseEditorActive)
end

-- =====================================================================
-- BARBERSHOP
-- =====================================================================
-- The barbershop (and the mount/dragon customisation at the same chair) drives
-- its own camera through C_BarberShop. MCD used to keep running there: queued
-- passes and a pending combat/mount return moved the zoom, and every preview
-- (UNIT_MODEL_CHANGED) rewrote the shoulder offset, pushing the barber camera
-- sideways. While it is open MCD leaves the camera entirely alone - like the
-- house editor - and on the way out puts the zoom back where it was before
-- the player sat down. BARBER_SHOP_OPEN/CLOSE exist on every client.
Functions.CAMERA_RESTORE_DELAY = 0.15  -- let the client finish its own exit camera
Functions.CAMERA_RESTORE_TIME = 0.35

function Functions:IsBarberShopActive()
    local barber = self._barber
    if not barber then return false end
    -- A lost BARBER_SHOP_CLOSE must not pause the camera for good: once the
    -- frame exists and has been hidden for a moment, the shop is closed.
    local frame = _G.BarberShopFrame
    if frame and type(frame.IsShown) == "function" then
        local ok, shown = pcall(frame.IsShown, frame)
        local now = GetTime and GetTime() or 0
        if ok and shown == false and now - (barber.at or now) > 1 then
            self:OnBarberShopClose("lost_close")
            return false
        end
    end
    return true
end

-- The game owns the camera: Smart Zoom, Reactive Zoom, peek and the shoulder
-- offset keep their hands off it.
function Functions:IsGameCameraActive()
    return self:IsBarberShopActive() or self._cameraReturn ~= nil or self:IsHouseEditorActive()
end

-- Owners can overlap or replace one another during the exit delay. Only the
-- first owner captures the player's position. Never snapshot a scene camera.
function Functions:SuspendCamera(owner)
    self[owner] = owner == "_barber" and { at = GetTime() } or true
    self._resumeToken = nil
    if self._cameraReturn then return end
    local peek = self._peek
    local pending = (peek and peek.pending) or pendingReturnInfo
    local zoom = (pending and pending.destination) or (peek and peek.zoom)
        or (afkActive and afkCamera.zoom)
    if not zoom and self._autoMoveEndsAt and GetTime() < self._autoMoveEndsAt then
        zoom = lastAutoAppliedZoomYards
    end
    self._cameraReturn = {
        zoom = zoom or self:ReadCameraZoom(), state = currentZoomState,
        target = self._stateAutoTarget[currentZoomState], profile = DB(),
        context = lastCombatContext,
    }
    if afkActive then ExitAfkMode("game_camera", false, false) end
    self:ReleaseCameraTransition()
end

function Functions:OnBarberShopOpen()
    if self._barber then return end
    self:SuspendCamera("_barber")
    self:WatchBarberShop()
end

-- Nothing else asks about the shop while the camera is parked, so a lost
-- BARBER_SHOP_CLOSE is noticed by a slow poll of the frame.
function Functions:WatchBarberShop()
    local barber = self._barber
    if not barber or not (C_Timer and C_Timer.After) then return end
    C_Timer.After(1, function()
        if self._barber ~= barber then return end
        if self:IsBarberShopActive() then self:WatchBarberShop() end
    end)
end

function Functions:ResumeCamera(owner)
    if not self[owner] then return end
    self[owner] = nil
    if self._barber or self._scriptedCamera then return end
    local token = {}
    self._resumeToken = token
    C_Timer.After(self.CAMERA_RESTORE_DELAY, function()
        if self._resumeToken ~= token then return end
        -- A seat or movie may take over during the exit delay without
        -- another event. Recheck live state before releasing the snapshot.
        ns.CameraModes:Refresh()
        if self._resumeToken ~= token then return end
        local saved = self._cameraReturn
        self._resumeToken, self._cameraReturn = nil, nil
        local db = DB()
        if not saved or not db or self:IsGameCameraActive() then return end
        self:InvalidateRuntimeCaches()
        local target, cap = saved.zoom, nil
        if db.autoCombatZoom or db.autoMountZoom then
            local state, yards, context = ResolveZoomTarget(db)
            if db ~= saved.profile or state ~= saved.state or not target
                or (saved.target and math_abs(yards - saved.target) > 0.01)
                or (state == ZOOM_STATE_COMBAT and context ~= saved.context) then
                target = nil
                self._resumingCamera = saved
                self:AdjustCamera(true, "manual_update")
                self._resumingCamera = nil
            else
                cap = self:GetSmartZoomCapYards(db, yards)
            end
        else
            self:AdjustCamera(true, "camera_return")
            cap = GetDistanceValue(db, "maxZoomFactor") or db.maxZoomFactor
        end
        if target and cap then
            stateToken = stateToken + 1
            CancelTransition()
            ApplyZoomTransition(target, self.CAMERA_RESTORE_TIME, cap)
        end
        self:RequestShoulderRefresh()
        self:UpdateActionCam()
        -- With a zero AFK delay, entering now would snapshot the last
        -- cinematic frame before LibCamera has even started the return.
        if IsPlayerAFKSafe() and db.afkMode then
            local delay = math.max(0, (self._autoMoveEndsAt or 0) - GetTime())
            C_Timer.After(delay, function()
                if not self:IsGameCameraActive() then self:RefreshAfkMode() end
            end)
        end
        self:ScheduleStabilizedUpdate({ 0.45, 0.85 }, false, "camera_return")
    end)
end

function Functions:OnBarberShopClose()
    self:ResumeCamera("_barber")
end

-- =====================================================================
-- NPC INTERACTION
-- =====================================================================
-- PLAYER_INTERACTION_MANAGER_FRAME_SHOW/HIDE carry Enum.PlayerInteractionType
-- on every current client (same values on Retail, Classic and Forever). Only
-- conversation-style windows zoom in. Barber, transmog and similar windows
-- drive their own camera; the flight master is followed by a taxi ride.
Functions.INTERACTION_TYPES = {
    Gossip = 3, QuestGiver = 4, Merchant = 5, Trainer = 7, Banker = 8,
    GuildBanker = 10, Registrar = 11, Vendor = 12, PetitionVendor = 13,
    GuildTabardVendor = 14, MailInfo = 17, Binder = 20, Auctioneer = 21,
    StableMaster = 22, BattleMaster = 23, VoidStorageBanker = 26,
    BlackMarketAuctioneer = 27, PersonalTabardVendor = 65,
    CharacterBanker = 67, AccountBanker = 68,
}
Functions._interactionOpen = {}

function Functions:IsZoomInteractionType(interactionType)
    local value = Compat.Plain and Compat.Plain(interactionType) or interactionType
    if type(value) ~= "number" then return false end
    local enum = _G.Enum and _G.Enum.PlayerInteractionType
    for name, fallback in pairs(self.INTERACTION_TYPES) do
        local id = (type(enum) == "table" and tonumber(enum[name])) or fallback
        if id == value then return true end
    end
    return false
end

-- The SHOW/HIDE events alone cannot be trusted to describe what is open: the
-- client closes NPC windows by itself (walking away, mounting, dying, combat,
-- another window taking over, gossip handing over to the quest frame) and the
-- matching HIDE can be lost, carry a different type (bank family) or arrive
-- with a nil/secret payload. Every such case used to leave the type in the
-- open set for good: the camera stayed at the interaction distance and mount
-- zoom and the post-combat return never applied again until a loading screen.
-- The open set is therefore re-checked against the client itself.
Functions.INTERACTION_POLL_SECONDS = 0.5
-- Grace period before the camera leaves the interaction distance, so a window
-- replaced by another (server round trip in between) keeps the camera still.
Functions.INTERACTION_RETURN_DELAY = 0.6
Functions.INTERACTION_FAMILIES = { [8] = "bank", [67] = "bank", [68] = "bank" }

-- true/false when the client can tell, nil when it cannot.
function Functions:QueryInteractionOpen(value)
    local manager = _G.C_PlayerInteractionManager
    local query = manager and manager.IsInteractingWithNpcOfType
    if type(query) == "function" then
        local ok, result = pcall(query, value)
        if ok and not (Compat.IsSecret and Compat.IsSecret(result)) and type(result) == "boolean" then
            return result
        end
    end
    -- Without the manager API: NPC dialogues keep the "npc" unit alive. The
    -- mailbox is an object, so it is checked through its frame.
    if value == 17 then
        local mail = _G.MailFrame
        if mail and type(mail.IsShown) == "function" then
            local ok, shown = pcall(mail.IsShown, mail)
            if ok and type(shown) == "boolean" then return shown end
        end
        return nil
    end
    if type(UnitExists) == "function" then
        local ok, exists = pcall(UnitExists, "npc")
        if ok and not (Compat.IsSecret and Compat.IsSecret(exists)) and exists ~= nil then
            return exists and true or false
        end
    end
    return nil
end

-- Drops every type the client no longer reports as open. Returns true when
-- the set changed. `notify` requests a Smart Zoom update for the change.
function Functions:ValidateInteractions(notify)
    local open = self._interactionOpen
    if next(open) == nil then return false end
    self._interactionCheckedAt = GetTime and GetTime() or 0
    local changed = false
    for value in pairs(open) do
        if self:QueryInteractionOpen(value) == false then
            open[value] = nil
            changed = true
        end
    end
    if changed and notify then self:RequestUpdate("combat-only") end
    if next(open) == nil then self._interactionWatchToken = (self._interactionWatchToken or 0) + 1 end
    return changed
end

-- Low-frequency watchdog, only while something is open (no idle cost).
-- `_interactionWatchRunning` holds the token of the live watch. A watch is
-- alive only while that token is still current: ValidateInteractions and
-- ClearInteractions retire it by bumping the token. A plain boolean used to
-- stay true after the set emptied inside ValidateInteractions (a new window
-- replacing an old one without its HIDE: gossip -> quest, a window reopened),
-- so the SHOW that followed found "a watch running", started none, and the
-- retired tick then stopped. With no watchdog left, a lost HIDE kept the
-- camera at the interaction distance until some unrelated event.
function Functions:EnsureInteractionWatch()
    if next(self._interactionOpen) == nil then return end
    local running = self._interactionWatchRunning
    if running and running == self._interactionWatchToken then return end
    if not (C_Timer and C_Timer.After) then return end
    local token = (self._interactionWatchToken or 0) + 1
    self._interactionWatchToken = token
    self._interactionWatchRunning = token
    local function tick()
        -- Retired: a newer watch (or none) owns the flag now; leave it alone.
        if self._interactionWatchToken ~= token then return end
        if next(self._interactionOpen) ~= nil then
            self:ValidateInteractions(true)
        end
        if self._interactionWatchToken ~= token or next(self._interactionOpen) == nil then
            if self._interactionWatchRunning == token then self._interactionWatchRunning = false end
            return
        end
        C_Timer.After(self.INTERACTION_POLL_SECONDS, tick)
    end
    C_Timer.After(self.INTERACTION_POLL_SECONDS, tick)
end

function Functions:IsInteractionActive()
    if next(self._interactionOpen) == nil then return false end
    -- Resolve against the client when the last check is stale, so a closed
    -- window never decides the camera state, even between watchdog ticks.
    -- Callers outside the camera pass (status snapshot, options panel, option
    -- checks) used to drop a closed window here silently: the watchdog then
    -- saw nothing left to change and no pass ever ran, so the camera stayed at
    -- the interaction distance. A change always queues a pass now (inside a
    -- pass it only costs one routine re-check on the next frame).
    local now = GetTime and GetTime() or 0
    if not self._interactionCheckedAt or now - self._interactionCheckedAt >= 0.2 then
        self:ValidateInteractions(true)
    end
    return next(self._interactionOpen) ~= nil
end

-- Returns true when the open set changed (so the caller re-evaluates).
function Functions:OnInteractionFrame(shown, interactionType)
    local open = self._interactionOpen
    local value = Compat.Plain and Compat.Plain(interactionType) or interactionType
    if shown then
        -- A new window often replaces an old one without its HIDE (gossip ->
        -- quest, gossip -> taxi map): re-check the others first.
        local changed = self:ValidateInteractions(false)
        if self:IsZoomInteractionType(interactionType) and not open[value] then
            open[value] = true
            self._interactionCheckedAt = GetTime and GetTime() or 0
            changed = true
        end
        if changed then self:RequestUpdate("combat-only") end
        self:EnsureInteractionWatch()
        return changed
    end
    local changed = false
    if type(value) == "number" and open[value] then
        open[value] = nil
        changed = true
    end
    -- One bank window, several types: closing it closes the family.
    local family = type(value) == "number" and self.INTERACTION_FAMILIES[value]
    if family then
        for key in pairs(open) do
            if self.INTERACTION_FAMILIES[key] == family then open[key] = nil; changed = true end
        end
    end
    -- The other windows may have closed with it (walking away closes them
    -- all, often with a single HIDE): re-check them now instead of keeping
    -- the camera close until the next watchdog tick.
    if changed and next(open) ~= nil then
        self:ValidateInteractions(false)
    end
    -- Unknown, nil or secret payload, or a type we never saw open: something
    -- closed, so ask the client what is still open. If it cannot tell and the
    -- payload is unusable, release everything: a camera left close to an NPC
    -- that is gone is worse than one that returns a little early.
    if not changed and next(open) ~= nil then
        changed = self:ValidateInteractions(false)
        if not changed and type(value) ~= "number" then
            local anyKnown = false
            for key in pairs(open) do
                if self:QueryInteractionOpen(key) ~= nil then anyKnown = true end
            end
            if not anyKnown then
                for key in pairs(open) do open[key] = nil end
                changed = true
            end
        end
    end
    if changed then self:RequestUpdate("combat-only") end
    return changed
end

-- Vendors, mailboxes and auctioneers that ride on the player's own mount
-- (npcID -> mount journal ID). Talking to one used to pull the camera to the
-- interaction distance from the saddle: deep inside the yak or brutosaur model.
-- While the player sits on that mount the camera keeps the mount distance.
-- IDs as DynamicCam lists them (MIT, github.com/Mpstark/DynamicCam).
Functions.MOUNT_SERVICE_NPCS = {
    [62821] = 460, [62822] = 460,      -- Grand Expedition Yak
    [227773] = 2237, [227774] = 2237,  -- Grizzly Hills Packmaster
    [231085] = 2265, [231086] = 2265,  -- Trader's Gilded Brutosaur (auctioneer, mailbox)
}

-- `activeMountID` is the journal ID when the caller already knows it (nil:
-- unknown, any mount counts). An unreadable or secret GUID means "not one".
function Functions:IsOwnMountServiceNpc(activeMountID)
    if not SafeBoolCall(IsMounted) or type(UnitGUID) ~= "function" then return false end
    local ok, guid = pcall(UnitGUID, "npc")
    if not ok or (Compat.IsSecret and Compat.IsSecret(guid)) or type(guid) ~= "string" then return false end
    local npcID = tonumber(guid:match("^[^-]+%-[^-]*%-[^-]*%-[^-]*%-[^-]*%-(%d+)"))
    local mountID = npcID and self.MOUNT_SERVICE_NPCS[npcID]
    if not mountID then return false end
    return activeMountID == nil or activeMountID == mountID
end

-- A missed HIDE (loading screen, disconnect) must not leave the camera close.
function Functions:ClearInteractions()
    self._interactionWatchToken = (self._interactionWatchToken or 0) + 1
    self._interactionWatchRunning = false
    if next(self._interactionOpen) == nil then return false end
    for key in pairs(self._interactionOpen) do self._interactionOpen[key] = nil end
    self:RequestUpdate("combat-only")
    return true
end

-- =====================================================================
-- TELEPORT AND FISHING (spell casts)
-- =====================================================================
-- Two activities DynamicCam has as situations (MIT, github.com/Mpstark/DynamicCam):
-- casting a hearthstone or teleport moves the camera to its own distance over
-- exactly the cast time, so it arrives when the teleport happens; channelling
-- Fishing holds its own distance, with a short return delay so recasting the
-- line does not pump the camera. Both are read live from the client on every
-- pass (no stored state a lost event could leave behind).
Functions.ZOOM_STATE_TELEPORT = "teleport"
Functions.ZOOM_STATE_FISHING = "fishing"
-- Swimming (DynamicCam's "Swimming" situation): IsSwimming() has no event of
-- its own, so the place poller (INDOOR WATCH) watches it.
Functions.ZOOM_STATE_SWIMMING = "swimming"

-- Hearthstones, teleports, portals of the player's own (not mage portals for
-- others), class recalls and transporters. List from DynamicCam.
Functions.TELEPORT_SPELLS = {
    [556]=true, [3561]=true, [3562]=true, [3563]=true, [3565]=true, [3566]=true, [3567]=true, [8690]=true,
    [18960]=true, [23442]=true, [23453]=true, [26373]=true, [32271]=true, [32272]=true, [33690]=true, [35715]=true,
    [36890]=true, [36941]=true, [41234]=true, [49358]=true, [49359]=true, [49844]=true, [50977]=true, [53140]=true,
    [54406]=true, [66238]=true, [67833]=true, [73324]=true, [75136]=true, [88342]=true, [88344]=true, [89157]=true,
    [89158]=true, [89597]=true, [89598]=true, [94719]=true, [120145]=true, [126755]=true, [126892]=true, [132621]=true,
    [132627]=true, [136508]=true, [140295]=true, [147985]=true, [163830]=true, [168487]=true, [168499]=true, [171253]=true,
    [175608]=true, [176242]=true, [176248]=true, [189838]=true, [192084]=true, [192085]=true, [193669]=true, [193753]=true,
    [193759]=true, [196079]=true, [196080]=true, [216016]=true, [222695]=true, [223352]=true, [223805]=true, [224869]=true,
    [225428]=true, [225434]=true, [225435]=true, [225436]=true, [225440]=true, [227334]=true, [231504]=true, [231505]=true,
    [248906]=true, [250796]=true, [262100]=true, [278244]=true, [278559]=true, [281403]=true, [281404]=true, [285362]=true,
    [285424]=true, [286031]=true, [286331]=true, [286353]=true, [291981]=true, [292764]=true, [293840]=true, [296687]=true,
    [298068]=true, [299083]=true, [299084]=true, [308742]=true, [311643]=true, [311678]=true, [311681]=true, [311704]=true,
    [311705]=true, [311709]=true, [311711]=true, [311712]=true, [311749]=true, [311897]=true, [312372]=true, [324031]=true,
    [325624]=true, [326064]=true, [335671]=true, [340200]=true, [340767]=true, [342122]=true, [344587]=true, [345393]=true,
    [346167]=true, [346168]=true, [346170]=true, [346171]=true, [346173]=true, [363799]=true, [366945]=true, [367013]=true,
    [368788]=true, [375357]=true, [386379]=true, [391042]=true, [395277]=true, [398099]=true, [401802]=true, [410148]=true,
    [412555]=true, [418549]=true, [420418]=true, [422284]=true, [426620]=true, [438606]=true, [441154]=true, [446540]=true,
    [448126]=true, [449508]=true, [450410]=true, [460271]=true, [463481]=true, [1217281]=true, [1220729]=true, [1221356]=true,
    [1221357]=true, [1221359]=true, [1221360]=true, [1225967]=true, [1225969]=true, [1233637]=true, [1240219]=true, [1242509]=true,
    [1250878]=true, [1255801]=true, [1258476]=true, [1258484]=true, [1259190]=true, [1261979]=true, [1265142]=true, [1270311]=true,
    [1270583]=true, [1270814]=true, [1271410]=true, [1273401]=true,
}

-- Fishing ranks on Classic and the Retail channel. The spell name is compared
-- too, so a rank or variant missing here still counts.
Functions.FISHING_SPELLS = {
    [7620]=true, [7731]=true, [7732]=true, [18248]=true, [33095]=true,
    [51294]=true, [88868]=true, [131474]=true, [131476]=true, [131490]=true,
}

local function PlainValue(value)
    if Compat.IsSecret and Compat.IsSecret(value) then return nil end
    return Compat.Plain and Compat.Plain(value) or value
end

function Functions:GetFishingSpellName()
    if self._fishingSpellName then return self._fishingSpellName end
    local name
    if _G.C_Spell and type(_G.C_Spell.GetSpellName) == "function" then
        local ok, value = pcall(_G.C_Spell.GetSpellName, 7620)
        if ok then name = PlainValue(value) end
    end
    if type(name) ~= "string" and type(_G.GetSpellInfo) == "function" then
        local ok, value = pcall(_G.GetSpellInfo, 7620)
        if ok then name = PlainValue(value) end
    end
    if type(name) == "string" and name ~= "" then self._fishingSpellName = name end
    return self._fishingSpellName
end

-- A finished teleport holds the distance this long: the cast ends a moment
-- before the loading screen (or the jump), and turning the camera back in
-- between looked like a twitch.
Functions.TELEPORT_HOLD_SECONDS = 1

-- true, seconds left of the cast; false when no teleport is being cast.
function Functions:GetTeleportCast()
    local now = GetTime and GetTime() or 0
    if type(UnitCastingInfo) ~= "function" then return false end
    local ok, name, _, _, _, endMs, _, _, _, spellID = pcall(UnitCastingInfo, "player")
    if not ok or PlainValue(name) == nil then
        if (self._teleportHoldUntil or 0) > now then return true, 0 end
        return false
    end
    spellID = PlainValue(spellID)
    if type(spellID) ~= "number" or not self.TELEPORT_SPELLS[spellID] then return false end
    endMs = PlainValue(endMs)
    local remaining = type(endMs) == "number" and (endMs / 1000 - now) or nil
    if remaining and remaining < 0 then remaining = 0 end
    return true, remaining
end

function Functions:IsFishingActive()
    if type(UnitChannelInfo) ~= "function" then return false end
    local ok, name, _, _, _, _, _, _, spellID = pcall(UnitChannelInfo, "player")
    if not ok then return false end
    spellID = PlainValue(spellID)
    if type(spellID) == "number" and self.FISHING_SPELLS[spellID] then return true end
    name = PlainValue(name)
    if type(name) ~= "string" then return false end
    return name == self:GetFishingSpellName()
end

function Functions:CastZoomEnabled(db)
    return db and (db.teleportZoom or db.fishingZoom) and (db.autoCombatZoom or db.autoMountZoom) and true or false
end

-- UNIT_SPELLCAST_* of the player. A low-frequency watch backs the events up
-- while a cast state is active (a lost STOP must not leave the camera there).
function Functions:OnPlayerCastEvent(event, spellID)
    local db = DB()
    if not self:CastZoomEnabled(db) then return end
    spellID = PlainValue(spellID)
    if event == "UNIT_SPELLCAST_SUCCEEDED" and type(spellID) == "number" and self.TELEPORT_SPELLS[spellID]
        and currentZoomState == self.ZOOM_STATE_TELEPORT then
        self._teleportHoldUntil = (GetTime and GetTime() or 0) + self.TELEPORT_HOLD_SECONDS
    elseif event == "UNIT_SPELLCAST_START" then
        self._teleportHoldUntil = nil
    end
    self:RequestUpdate("combat-only")
    self:EnsureCastWatch()
end

function Functions:EnsureCastWatch()
    if self._castWatchRunning or not (C_Timer and C_Timer.After) then return end
    self._castWatchRunning = true
    local function tick()
        local db = DB()
        local state = currentZoomState
        local inCastState = state == self.ZOOM_STATE_TELEPORT or state == self.ZOOM_STATE_FISHING
        local enabled = self:CastZoomEnabled(db)
        local desired = enabled and ((db.teleportZoom and self:GetTeleportCast() and self.ZOOM_STATE_TELEPORT)
            or (db.fishingZoom and self:IsFishingActive() and self.ZOOM_STATE_FISHING)) or nil
        if not inCastState and not desired then
            self._castWatchRunning = false
            return
        end
        -- The camera still holds a cast state the client no longer reports.
        if inCastState and state ~= desired then self:RequestUpdate("combat-only") end
        C_Timer.After(0.5, tick)
    end
    C_Timer.After(0.5, tick)
end

-- =====================================================================
-- PLAYER ZOOM INPUT
-- =====================================================================
-- Wheel notches reach CameraZoomIn/Out from the key bindings without a second
-- argument; LibCamera's steps pass `true` (see ReactiveZoom's
-- IsProgrammaticZoom). A post-hook only observes, it never changes the call.
Functions._lastPlayerZoomAt = 0
function Functions:NotePlayerZoom()
    self._lastPlayerZoomAt = GetTime and GetTime() or 0
end
if type(hooksecurefunc) == "function" then
    for _, name in ipairs({ "CameraZoomIn", "CameraZoomOut" }) do
        if type(_G[name]) == "function" then
            hooksecurefunc(name, function(increments, marker)
                if marker ~= true and tonumber(increments) ~= 0 then Functions:NotePlayerZoom() end
            end)
        end
    end
end

-- =====================================================================
-- PEEK (hold a key to look out to the maximum distance)
-- =====================================================================
-- While the key is held the camera eases to the client maximum and Smart Zoom
-- stops steering it. On release it returns to the zoom it had before, within
-- whatever cap the current state allows, and any state change that happened
-- meanwhile (combat started, dismounted) is applied normally.
function Functions:IsPeekActive()
    return self._peek ~= nil
end

function Functions:ReleaseCameraTransition()
    self._peek = nil
    stateToken = stateToken + 1
    CancelTransition()
    if LibCamera and LibCamera.IsZooming and LibCamera:IsZooming() then
        SafeLibCall(LibCamera, "StopZooming")
    end
    if ns.ReactiveZoom and ns.ReactiveZoom.ResetTarget then
        ns.ReactiveZoom:ResetTarget()
    end
end

function Functions:BeginPeek()
    -- The house editor owns its camera; AFK owns the camera while it runs.
    if self._peek or afkActive or self:IsGameCameraActive() then return false end
    local db = DB()
    if not db then return false end
    local maxYards = NormalizeTargetYards(nil)
    local zoom = self:ReadCameraZoom()
    if not zoom then return false end
    -- A return delay that was still running (combat just ended, a dismount)
    -- is cancelled below; remember it so the release can finish it.
    local pending = pendingReturnInfo
    self._peek = { zoom = zoom, pending = pending, profile = db }
    stateToken = stateToken + 1
    CancelTransition()
    ApplyZoomTransition(maxYards, db.zoomTransitionTime or 0.5, maxYards)
    return true
end

function Functions:EndPeek()
    local peek = self._peek
    if not peek then return false end
    self._peek = nil
    if self:IsGameCameraActive() then return true end
    self:InvalidateRuntimeCaches()
    local db = DB()
    if not db then return true end

    local capYards, targetYards, state
    local smart = db.autoCombatZoom or db.autoMountZoom
    if smart then
        state, targetYards = ComputeDesiredState(db)
        capYards = self:GetSmartZoomCapYards(db, targetYards)
    else
        capYards = (GetDistanceValue(db, "maxZoomFactor")) or db.maxZoomFactor
    end
    capYards = NormalizeTargetYards(capYards)
    local restoreYards = tonumber(peek.zoom) or capYards
    -- The peek interrupted a pending return: the zoom it saved belongs to the
    -- state the camera was leaving. Finish that return - now if its delay ran
    -- out during the peek, otherwise when the rest of it has passed.
    local remaining = nil
    local pending = peek.pending
    if smart and peek.profile ~= db then
        self:AdjustCamera(true)
        return true
    end
    if smart and pending and pending.state == state and pending.target == targetYards then
        remaining = pending.fireAt - (GetTime and GetTime() or 0)
        if remaining <= 0 or not (C_Timer and C_Timer.After) then
            restoreYards, remaining = pending.destination, nil
        end
    end
    stateToken = stateToken + 1
    CancelTransition()
    ApplyZoomTransition(math.min(restoreYards, capYards), db.zoomTransitionTime or 0.5, capYards)
    if remaining then
        local myToken = stateToken
        local resumedAt = GetTime()
        pendingReturnInfo = pending
        if CameraStateController then CameraStateController:SetPendingReturn(pending) end
        C_Timer.After(remaining, function()
            if myToken ~= stateToken or Functions._peek or afkActive then return end
            if pendingReturnInfo ~= pending then return end
            Functions:InvalidateRuntimeCaches()
            local live = DB()
            if not live or Functions:IsGameCameraActive() then return end
            local liveState, liveTarget = ComputeDesiredState(live)
            if live ~= db or state ~= liveState or liveTarget ~= targetYards then
                Functions:AdjustCamera(true)
                return
            end
            stateToken = stateToken + 1
            CancelTransition()
            -- Same rule as an uninterrupted return: a wheel notch during the
            -- wait means the player took the camera.
            if live.respectManualStateZoom ~= false and not Functions:SmartZoomOwnsCap(live)
                and (Functions._lastPlayerZoomAt or 0) > resumedAt then
                lastAutoAppliedZoomYards = nil
                ApplyZoomCap(math.max(Functions:GetSmartZoomCapYards(live, liveTarget), Functions:ReadCameraZoom() or 0))
                NotifyConfigChanged()
                return
            end
            ApplyZoomTransition(pending.destination, live.zoomTransitionTime or 0.5,
                Functions:GetSmartZoomCapYards(live, liveTarget))
        end)
    end
    -- A state that changed during the peek takes over from here.
    self:RequestUpdate()
    return true
end

function Functions:TogglePeek()
    if self._peek then return self:EndPeek() end
    return self:BeginPeek()
end

-- =====================================================================
-- COMFORT MODE (motion sickness quick preset)
-- =====================================================================
-- One action instead of hunting through four menus. It is a ONE-SHOT write,
-- never a managed CVar: shake and skyriding effects stay Blizzard's settings,
-- and the player can still change them there. The values in place before the
-- first apply are saved so "Restore" puts exactly those back.
-- CameraKeepCharacterCentered is left alone on purpose: it disables ActionCam,
-- and CVarGuard already owns that conflict.
Functions.COMFORT_CVARS = {
    { name = "ShakeStrengthCamera", value = 0 },
    { name = "ShakeStrengthUI", value = 0 },
    { name = "DisableAdvancedFlyingFullScreenEffects", value = 1 },
    { name = "DisableAdvancedFlyingVelocityVFX", value = 1 },
}
Functions.COMFORT_OPTIONS = {
    { key = "reduceUnexpectedMovement", value = true, cvar = "cameraReduceUnexpectedMovement" },
    { key = "actionCamShoulderInCombat", value = false },
    { key = "actionCamShoulderOutOfCombat", value = false },
    { key = "actionCamPitch", value = false },
}

-- CVars belong to the account, options to the profile: the CVar snapshot is
-- kept account-wide so switching profile (by hand or per specialization)
-- neither loses it nor overwrites it with the comfort values themselves.
function Functions:GetComfortCVarStore(create)
    local raw = _G.MaxCameraDistanceDB
    if type(raw) ~= "table" then return nil end
    if type(raw.global) ~= "table" then
        if not create then return nil end
        raw.global = {}
    end
    if type(raw.global.comfortCVars) ~= "table" and create then
        raw.global.comfortCVars = {}
    end
    if type(raw.global.comfortCVars) == "table" then return raw.global.comfortCVars end
end

-- Profiles saved before the split kept the CVars next to the options.
function Functions:MigrateComfortSaved(db)
    local saved = db and db.comfortSaved
    if type(saved) ~= "table" or type(saved.cvars) ~= "table" then return end
    local store = self:GetComfortCVarStore(true)
    if store and next(store) == nil then
        for name, value in pairs(saved.cvars) do store[name] = value end
    end
    if store then saved.cvars = nil end
end

function Functions:IsComfortModeApplied(db)
    db = db or DB()
    if db and type(db.comfortSaved) == "table" then return true end
    local store = self:GetComfortCVarStore(false)
    return (store and next(store) ~= nil) and true or false
end

-- Returns applied, skipped (names the client lacks or refused, e.g. a secure
-- CVar during combat).
function Functions:ApplyComfortMode()
    local db = DB()
    if not db then return 0, 0 end
    self:MigrateComfortSaved(db)
    local saved = type(db.comfortSaved) == "table" and db.comfortSaved or { options = {} }
    saved.options = type(saved.options) == "table" and saved.options or {}
    local cvarStore = self:GetComfortCVarStore(true)
    local applied, skipped = 0, 0

    for _, entry in ipairs(self.COMFORT_CVARS) do
        if Compat.HasCVar and Compat.HasCVar(entry.name) then
            local before = Compat.SafeGetCVar and Compat.SafeGetCVar(entry.name)
            if cvarStore and before ~= nil and Compat.SafeSetCVar and Compat.SafeSetCVar(entry.name, entry.value) then
                if cvarStore[entry.name] == nil then
                    cvarStore[entry.name] = before
                end
                applied = applied + 1
            else
                skipped = skipped + 1
            end
        end
    end

    for _, entry in ipairs(self.COMFORT_OPTIONS) do
        if not entry.cvar or (Compat.HasCVar and Compat.HasCVar(entry.cvar)) then
            if saved.options[entry.key] == nil then
                saved.options[entry.key] = db[entry.key] and true or false
            end
            db[entry.key] = entry.value
            applied = applied + 1
        end
    end

    db.comfortSaved = saved
    self:AdjustCamera(true)
    NotifyConfigChanged()
    return applied, skipped
end

function Functions:RestoreComfortMode()
    local db = DB()
    if not db then return false end
    self:MigrateComfortSaved(db)
    local saved = db.comfortSaved
    local cvarStore = self:GetComfortCVarStore(false)
    local hasCVars = cvarStore and next(cvarStore) ~= nil
    if type(saved) ~= "table" and not hasCVars then return false end

    local remaining = 0
    if hasCVars then
        -- Only restore known keys. Never replay arbitrary saved variables.
        local pending = {}
        for _, entry in ipairs(self.COMFORT_CVARS) do
            local value = cvarStore[entry.name]
            if value ~= nil and not (Compat.SafeSetCVar and Compat.SafeSetCVar(entry.name, value)) then
                pending[entry.name] = value
                remaining = remaining + 1
            end
        end
        _G.MaxCameraDistanceDB.global.comfortCVars = remaining > 0 and pending or nil
    end
    if type(saved) == "table" and type(saved.options) == "table" then
        for _, entry in ipairs(self.COMFORT_OPTIONS) do
            local value = saved.options[entry.key]
            if type(value) == "boolean" then db[entry.key] = value end
        end
    end
    db.comfortSaved = nil
    self:AdjustCamera(true)
    NotifyConfigChanged()
    return remaining == 0, remaining
end

function Functions:RunComfortCommand(arg)
    if arg == "off" or (arg == "" and self:IsComfortModeApplied()) then
        local restored, remaining = self:RestoreComfortMode()
        if remaining and remaining > 0 then
            self:SendMessage(string.format(L["MSG_COMFORT_PENDING"], remaining))
        else
            self:SendMessage(restored and L["MSG_COMFORT_RESTORED"] or L["MSG_COMFORT_NOTHING"])
        end
    elseif arg == "on" or arg == "" then
        local applied, skipped = self:ApplyComfortMode()
        self:SendMessage(string.format(L["MSG_COMFORT_APPLIED"], applied, skipped))
    else
        self:SendMessage("/mcd comfort [on|off]")
    end
end

-- =====================================================================
-- PRESET CYCLE (key binding / "/mcd preset")
-- =====================================================================
-- Steps the distance preset of the situation the camera is in right now (open
-- world, mount, the current combat activity, or the manual maximum when Smart
-- Zoom is off). Other situations keep their presets. Manual is never a stop:
-- from a manual distance the next step is the first preset beyond it.
Functions.PRESET_CYCLE = { "close", "balanced", "far", "max" }
Functions.PRESET_ALIASES = { default = "client_default", game = "client_default", client_default = "client_default",
    close = "close", balanced = "balanced", far = "far", max = "max", manual = "manual" }

function Functions:GetCycleDistanceKey(db)
    db = db or DB()
    if not db then return nil end
    local state, _, _, _, _, _, _, _, distanceKey = ResolveZoomTarget(db, false)
    if state == ZOOM_STATE_MANUAL then distanceKey = "maxZoomFactor" end
    if state == ZOOM_STATE_AFK or state == ZOOM_STATE_DRAGON_RACE_FIRST_PERSON then return nil, state end
    if not (distanceKey and DISTANCE_PRESET_BINDINGS[distanceKey]) then return nil, state end
    return distanceKey, state
end

-- step: 1 / -1, or a preset id. Returns presetId, distanceKey, yards; or nil
-- and the state that has no preset.
function Functions:CyclePreset(step)
    local db = DB()
    if not db then return nil end
    -- A key press is rare: read the situation fresh, not from the signal cache.
    self:InvalidateRuntimeCaches()
    local distanceKey, state = self:GetCycleDistanceKey(db)
    if not distanceKey then return nil, state end
    local presetKey = DISTANCE_PRESET_BINDINGS[distanceKey]
    local current = GetDistancePresetId(db, distanceKey)
    local cycle = self.PRESET_CYCLE
    local nextId
    if type(step) == "string" then
        nextId = self.PRESET_ALIASES[step]
        if not nextId then return nil, state end
    else
        local direction = (tonumber(step) or 1) < 0 and -1 or 1
        local index
        for i, id in ipairs(cycle) do
            if id == current then index = i end
        end
        if index then
            nextId = cycle[(index - 1 + direction) % #cycle + 1]
        else
            -- Manual or Game Default: continue from the distance in use.
            local yards = tonumber((GetDistanceValue(db, distanceKey))) or 0
            if direction > 0 then
                nextId = cycle[1]
                for _, id in ipairs(cycle) do
                    if (GetPresetDistanceValue(id, db, distanceKey) or 0) > yards then nextId = id break end
                end
            else
                nextId = cycle[#cycle]
                for i = #cycle, 1, -1 do
                    if (GetPresetDistanceValue(cycle[i], db, distanceKey) or 0) < yards then nextId = cycle[i] break end
                end
            end
        end
    end
    db[presetKey] = nextId
    self:AdjustCamera(true)
    if ns.Config and ns.Config.NotifyChange then ns.Config:NotifyChange() end
    local yards = GetDistanceValue(db, distanceKey)
    return nextId, distanceKey, yards
end

function Functions:GetPresetSituationLabel(distanceKey)
    if distanceKey == "maxZoomFactor" then return L["STATUS_STATE_MANUAL"] or "Manual" end
    if distanceKey == "minZoomFactor" then return L["STATUS_STATE_NORMAL"] or "Normal" end
    if distanceKey == "mountZoomFactor" then return L["STATUS_STATE_MOUNT"] or "Mount" end
    local context = COMBAT_CONTEXT_BY_DISTANCE_KEY[distanceKey]
    local def = context and Contexts and Contexts.DEFINITIONS and Contexts.DEFINITIONS[context]
    if def then
        return string.format("%s: %s", L["STATUS_STATE_COMBAT"] or "Combat", L[def.labelKey] or def.defaultLabel or context)
    end
    return tostring(distanceKey)
end

function Functions:RunPresetCommand(arg)
    local step = 1
    if arg == "prev" or arg == "previous" or arg == "-" then
        step = -1
    elseif arg ~= "" and arg ~= "next" and arg ~= "+" then
        step = arg
        if not self.PRESET_ALIASES[arg] then
            self:SendMessage(L["MSG_PRESET_USAGE"] or "Usage: /mcd preset [next|prev|close|balanced|far|max|default|manual]")
            return nil
        end
    end
    local presetId, distanceKey, yards = self:CyclePreset(step)
    if not presetId then
        self:SendMessage(L["MSG_PRESET_UNAVAILABLE"] or "This situation has no distance presets.")
        return nil
    end
    local choices = self:GetPresetChoices(distanceKey)
    local label = choices[presetId] or presetId
    if presetId == "manual" then
        label = string.format("%s (%.1f %s)", label, tonumber(yards) or 0, L["UI_YARDS_SHORT"])
    end
    self:SendMessage(string.format(L["MSG_PRESET_CHANGED"] or "%s preset: %s", self:GetPresetSituationLabel(distanceKey), label))
    return presetId
end

function Functions:ResetCombatRhythm()
    ResetCombatRhythm()
end

function Functions:GetStatusSnapshot()
    local db = DB()
    if not db then return nil end
    SanitizeRuntimeProfile(db)
    return BuildStatusSnapshot(db)
end


-- Plain-text performance report: no player or realm names, safe to paste.
function Functions:BuildPerfReportLines()
    local snap = self:GetPerfSnapshot()
    local groupText = "solo"
    if SafeBoolCall(IsInRaid) then
        groupText = "raid " .. tostring(tonumber(SafeValueCall(GetNumGroupMembers)) or 0)
    elseif SafeBoolCall(IsInGroup) then
        groupText = "party " .. tostring((tonumber(SafeValueCall(GetNumSubgroupMembers)) or 0) + 1)
    end
    local inInstance, instanceType = SafeIsInInstance()
    local lines = {
        string.format(L["PERF_HEADER"] or "Performance counters for the last %.0f s", snap.elapsed),
        string.format(" - client: %s %s interface=%s | %s | %s",
            tostring(Compat.CLIENT_TAG or "?"), tostring(Compat.VERSION or "?"), tostring(Compat.INTERFACE or "?"),
            groupText, inInstance and ("instance " .. tostring(instanceType or "?")) or "world"),
    }
    for _, key in ipairs(self.PERF_KEYS) do
        lines[#lines + 1] = string.format(" - %s: %d (%.1f/min)",
            L["PERF_" .. key:upper()] or key, snap.counts[key], snap.perMinute[key])
    end
    return lines
end

function Functions:PrintPerfReport()
    for _, line in ipairs(self:BuildPerfReportLines()) do
        self:SendMessage(line)
    end
    self:SendMessage(L["PERF_HINT"] or "Use /mcd perf reset before a key or a pull, then /mcd perf after it.")
end

local function FormatBool(value)
    return value and (L["STATUS_YES"] or "Yes") or (L["STATUS_NO"] or "No")
end

local function FormatCVar(name)
    local value = SafeGetCVar(name)
    if value == nil then
        return "unsupported"
    end
    return tostring(value)
end

function Functions:GetDependencySnapshot()
    local function HasLib(major)
        if major == "LibStub" then
            return type(_G.LibStub) == "table" or type(_G.LibStub) == "function"
        end
        return LibStub and LibStub(major, true) ~= nil
    end

    return {
        { label = "LibStub", found = HasLib("LibStub"), required = true },
        { label = "LibCamera", found = LibCamera ~= nil, required = true },
        { label = "AceDB", found = HasLib("AceDB-3.0"), optional = true },
        { label = "AceLocale", found = HasLib("AceLocale-3.0"), optional = true },
        { label = "LibMountInfo", found = LibMountInfo ~= nil, optional = true },
        { label = "LibDataBroker", found = HasLib("LibDataBroker-1.1"), optional = true },
        { label = "LibDBIcon", found = HasLib("LibDBIcon-1.0"), optional = true },

        -- The library being present is not the same as the options table having
        -- been registered: if Ace3 arrived after this addon loaded, every lib
        -- below reports "found" while the settings window still refuses to open.
        -- This line is the one that distinguishes those two cases.
        {
            label = "Native settings ready",
            found = (ns.Config and ns.Config.IsRegistered and ns.Config:IsRegistered()) or false,
            required = true,
        },
        {
            label = "Profile storage",
            found = (ns.Database and ns.Database.db and ns.Database.db.profile ~= nil) or false,
            required = true,
        },
    }
end

function Functions:PrintDependencyStatus()
    self:SendMessage("Dependency status:")
    for _, dep in ipairs(self:GetDependencySnapshot()) do
        local status
        if dep.found then
            status = "found"
        elseif dep.optional then
            status = "optional missing"
        else
            status = "missing"
        end
        self:SendMessage(" - " .. dep.label .. ": " .. status)
    end
end

function Functions:PrintRuntimeStatus()
    local db = DB()
    if not db then
        self:SendMessage(L["DB_NOT_READY"] or "Database not initialized yet.")
        return
    end

    local snapshot = self:GetStatusSnapshot()
    local version = Compat.GetAddonVersion and Compat.GetAddonVersion() or "Dev"
    local controllerSnapshot = CameraStateController and CameraStateController.GetSnapshot and CameraStateController:GetSnapshot() or nil

    self:SendMessage("Status:")
    self:SendMessage(" - version: " .. tostring(version))
    self:SendMessage(" - client: " .. tostring(Compat.CLIENT_TAG or "Unknown")
        .. " version=" .. tostring(Compat.VERSION ~= "" and Compat.VERSION or "unknown")
        .. " build=" .. tostring(Compat.BUILD_NUMBER or "unknown")
        .. " interface=" .. tostring(Compat.INTERFACE or "unknown")
        .. " modernAPI=" .. FormatBool(Compat.USES_MODERN_API)
        .. " forever=" .. FormatBool(Compat.IS_FOREVER))
    if Compat.GetRegionSupport then
        local support = Compat.GetRegionSupport()
        self:SendMessage(" - region: " .. support.region .. " locale=" .. support.locale
            .. " support=" .. support.status .. " product=" .. tostring(support.product or "unlisted")
            .. " snapshotBuild=" .. tostring(support.observedBuild or "unknown"))
    end
    self:SendMessage(" - game camera: " .. tostring(ns.CameraModes.reason
        or (self._barber and "barbershop") or (self._cameraReturn and "restoring")
        or (self:IsHouseEditorActive() and "house_editor") or "inactive"))
    self:SendMessage(" - zoom: " .. tostring(self:ReadCameraZoom() or "unknown"))
    local softTarget = self:GetSoftTargetIconsState()
    if softTarget.supported then
        local profileName = ns.Database and ns.Database.db and ns.Database.db.GetCurrentProfile
            and ns.Database.db:GetCurrentProfile() or "unknown"
        self:SendMessage(" - soft target icons: mode=" .. tostring(softTarget.mode)
            .. " enforced=" .. tostring(softTarget.desired or "none")
            .. " live=" .. tostring(softTarget.live or "unknown")
            .. " profile=" .. tostring(profileName))
    end
    self:SendMessage(" - state: " .. tostring(snapshot and snapshot.state or "unknown") .. " previous=" .. tostring(snapshot and snapshot.previousState or (controllerSnapshot and controllerSnapshot.previousState) or "none"))
    self:SendMessage(" - target yards: " .. tostring(snapshot and snapshot.targetYards or "unknown"))
    self:SendMessage(" - pending return: " .. tostring(snapshot and snapshot.pendingReturnActive and "active" or "none") .. " remaining=" .. tostring(snapshot and snapshot.pendingReturnRemaining or 0))
    self:SendMessage(" - combat: player=" .. FormatBool(snapshot and snapshot.playerInCombat)
        .. " group=" .. FormatBool(snapshot and snapshot.groupInCombat)
        .. (snapshot and snapshot.groupCombatIncomplete and " (incomplete)" or "")
        .. " encounter=" .. FormatBool(snapshot and snapshot.raidEncounter)
        .. " threat=" .. FormatBool(snapshot and snapshot.hasThreat))
    self:SendMessage(" - travel: mounted=" .. FormatBool(snapshot and snapshot.isMounted)
        .. " travelForm=" .. FormatBool(snapshot and snapshot.isTravelForm)
        .. " active=" .. FormatBool(snapshot and snapshot.travelActive)
        .. " flying=" .. FormatBool(snapshot and snapshot.isFlying)
        .. " skyriding=" .. FormatBool(snapshot and snapshot.isSkyriding))
    self:SendMessage(" - movement: gliding=" .. FormatBool(snapshot and snapshot.isGliding)
        .. " canGlide=" .. FormatBool(snapshot and snapshot.canGlide)
        .. " glideSpeed=" .. tostring(snapshot and snapshot.glideSpeed or "n/a")
        .. " vehicle=" .. FormatBool(snapshot and snapshot.inVehicle)
        .. " taxi=" .. FormatBool(snapshot and snapshot.onTaxi)
        .. " falling=" .. FormatBool(snapshot and snapshot.isFalling)
        .. " swimming=" .. FormatBool(snapshot and snapshot.isSwimming)
        .. " submerged=" .. FormatBool(snapshot and snapshot.isSubmerged))
    self:SendMessage(" - player: afkFlag=" .. FormatBool(snapshot and snapshot.isAFK)
        .. " dead=" .. FormatBool(snapshot and snapshot.isDead)
        .. " ghost=" .. FormatBool(snapshot and snapshot.isGhost)
        .. " afkMode=" .. FormatBool(snapshot and snapshot.afkActive)
        .. " shoulder=" .. FormatBool(snapshot and snapshot.actionCamShoulderActive)
        .. " dynamicPitch=" .. FormatBool(snapshot and snapshot.dynamicPitchActive))
    self:SendMessage(" - CVars: cameraDistanceMaxZoomFactor=" .. FormatCVar("cameraDistanceMaxZoomFactor") .. ", cameraDistanceMax=" .. FormatCVar("cameraDistanceMax") .. ", cameraDistanceMoveSpeed=" .. FormatCVar("cameraDistanceMoveSpeed") .. ", cameraZoomSpeed=" .. FormatCVar("cameraZoomSpeed"))
    self:SendMessage(" - timing: manualWheelSpeed=" .. tostring(db.moveViewDistance or "unknown") .. ", zoomTransitionTime=" .. tostring(db.zoomTransitionTime or "unknown"))
    self:SendMessage(" - CVars: keepCentered=" .. FormatCVar("CameraKeepCharacterCentered") .. ", reduceUnexpectedMovement=" .. FormatCVar("cameraReduceUnexpectedMovement") .. ", shoulder=" .. FormatCVar("test_cameraOverShoulder") .. ", dynamicPitch=" .. FormatCVar("test_cameraDynamicPitch"))

    do
        local shoulderIntent, pitchIntent = false, false
        local guard = ns.CVarGuard
        if guard and guard.GetActionCamIntent then
            local ok, wantShoulder, wantPitch = pcall(guard.GetActionCamIntent, guard)
            if ok then
                shoulderIntent, pitchIntent = wantShoulder, wantPitch
            end
        end
        local offset, fadeStart, fadeEnd, smartFade, compensate = self:GetShoulderSettings(db)
        self:SendMessage(string.format(" - shoulder: intent=%s pitchIntent=%s offset=%.2f fade=%s(%.1f..%.1f) modelCompensation=%s poll=%.0fms",
            FormatBool(shoulderIntent), FormatBool(pitchIntent), offset,
            FormatBool(smartFade), fadeEnd, fadeStart, FormatBool(compensate),
            (shoulderHandlerFrame.interval or SHOULDER.UPDATE_INTERVAL) * 1000))
    end

    for name, entry in pairs(self._reassert) do
        if entry.told then self:SendMessage(" - conflict: another addon keeps changing " .. name) end
    end
    self:PrintGamePadStatus()
    if IS_FOREVER then
        self:SendMessage(" - Forever fog: managed=" .. FormatBool(db and db.foreverFogOverride) .. ", volumeFog=" .. FormatCVar("volumeFog") .. ", interior=" .. FormatCVar("volumeFogInterior") .. ", level=" .. FormatCVar("volumeFogLevel"))
        self:SendMessage(" - Forever ground effects: managed=" .. FormatBool(db and db.foreverGroundEffectsOverride) .. ", density=" .. FormatCVar("groundEffectDensity") .. ", distance=" .. FormatCVar("groundEffectDist") .. ", fade=" .. FormatCVar("groundEffectFade"))
    end

    -- Adaptive return: without these numbers there is no way to tell whether
    -- the camera stayed out because adaptation kicked in or because the pull
    -- simply never ended.
    do
        local samples, longest, applied, enabled = GetRhythmStatus(db)
        self:SendMessage(string.format(" - adaptiveReturn: enabled=%s samples=%d longestGap=%.1fs applied=%s",
            FormatBool(enabled), samples, longest,
            applied and string.format("%.1fs", applied) or "base"))
    end

    -- Reactive Zoom is hard to tune blind: the useful numbers are the live gap
    -- between the wheel target and the camera, and the measured frame time that
    -- decides whether a notch gets eased at all.
    if ns.ReactiveZoom and ns.ReactiveZoom.GetStatus then
        local rz = ns.ReactiveZoom:GetStatus()
        self:SendMessage(" - reactiveZoom: enabled=" .. FormatBool(rz.enabled)
            .. " installed=" .. FormatBool(rz.installed)
            .. " libCamera=" .. FormatBool(rz.libCamera)
            .. " easing=" .. tostring(rz.easing))
        self:SendMessage(string.format(" - reactiveZoom: zoom=%.2f target=%s max=%.2f frame=%.1fms passthrough=%s",
            tonumber(rz.currentZoom) or -1,
            rz.target and string.format("%.2f", rz.target) or "none",
            tonumber(rz.maxZoom) or -1,
            (tonumber(rz.secondsPerFrame) or 0) * 1000,
            FormatBool(rz.passthrough)))
    end
end

-- `reason` names the pass for UpdateSmartZoomState. Settings changes, login
-- and loading screens use the default "manual_update", which re-applies the
-- target at once. World refreshes pass their own reason (see RefreshWorldState).
function Functions:AdjustCamera(forceNow, reason)
    ResolveOptionalLibs()

    local db = DB()
    if not db then return end

    self:InvalidateRuntimeCaches()
    SanitizeRuntimeProfile(db)
    Functions:UpdateActionCam()
    Functions:RefreshIndoorWatch(db)

    if Functions._peek or Functions:IsGameCameraActive() then
        -- The held peek / the house editor / the barbershop own zoom and cap;
        -- managed CVars still apply.
        Functions:ApplyManagedCVars()
        return
    end

    if afkActive then
        ApplyAfkZoom(db)
    elseif db.autoCombatZoom or db.autoMountZoom then
        if forceNow then
            Functions:UpdateSmartZoomState(afkCamera.exiting and not afkCamera.changedZoom and "afk_exit" or reason or "manual_update")
        else
            Functions:RequestUpdate()
        end
    else
        -- Manual-only mode
        local maxYards = (ns.Database and ns.Database.DEFAULTS and ns.Database.DEFAULTS.MAX_POSSIBLE_DISTANCE) or (Compat.MAX_CAMERA_YARDS or (USES_MODERN_API and 39 or 50))
        local manualTargetYards = (GetDistanceValue(db, "maxZoomFactor")) or db.maxZoomFactor or maxYards

        -- Keep an unfinished AFK restore smooth when a queued manual-mode
        -- refresh arrives before its delayed cap reduction.
        if afkCamera.exiting or currentZoomState ~= ZOOM_STATE_MANUAL
            or runtimeCache.pendingZoomCap ~= manualTargetYards then
            stateToken = stateToken + 1
            if currentZoomState ~= ZOOM_STATE_MANUAL and LibCamera and LibCamera.IsZooming
                and LibCamera:IsZooming() and not (ns.ReactiveZoom and ns.ReactiveZoom.wheelActive) then
                SafeLibCall(LibCamera, "StopZooming")
            end
            currentZoomState = ZOOM_STATE_MANUAL
            if CameraStateController and CameraStateController.SetState then
                CameraStateController:SetState(ZOOM_STATE_MANUAL, manualTargetYards, "manual", "manual_mode")
            end
            CancelTransition()

            if afkCamera.exiting and afkCamera.restoreZoom ~= nil then
                ApplyZoomTransition(afkCamera.restoreZoom, db.zoomTransitionTime or 0.5, manualTargetYards)
            else
                ApplyManualCameraCapOnly(manualTargetYards, "manual_mode")
            end

            Functions:logMessage("info", L["SMART_ZOOM_DISABLED_MSG"] or "Smart Zoom is disabled. Using manual max distance settings.")
            NotifyConfigChanged()
        end
    end

    Functions:ApplyManagedCVars()
end

-- Zone borders, boss pulls and kills, flight path control and difficulty
-- changes re-read the situation right away, but they are not a settings
-- change: a pending return delay keeps running and a zoom the player chose in
-- the current state stays. They used to run as "manual_update", which snapped
-- the camera back to the preset on every zone border and skipped the combat
-- return delay after a boss kill. Loading screens still force a full re-apply.
function Functions:RefreshWorldState(event)
    self:InvalidateRuntimeCaches()
    self:AdjustCamera(true, "world_refresh")
end

local FOREVER_GROUND_EFFECT_SPECS = {
    groundEffectDensity = { min = 16, max = 256, fallback = 16 },
    groundEffectDist = { min = 32, max = 600, fallback = 70 },
    groundEffectFade = { min = 0, max = 600, fallback = 70 },
}

local function GetForeverGroundEffectDefault(cvarName)
    local spec = FOREVER_GROUND_EFFECT_SPECS[cvarName]
    if not spec then return nil end

    local value = Compat.SafeGetCVarNumberDefault and Compat.SafeGetCVarNumberDefault(cvarName) or nil
    if value == nil then
        local defaults = ns.Database and ns.Database.DEFAULTS and ns.Database.DEFAULTS.FOREVER_ENVIRONMENT
        value = defaults and tonumber(defaults[cvarName]) or nil
    end

    value = ClampNumber(value, spec.min, spec.max) or spec.fallback
    return math_floor(value + 0.5)
end

function Functions:ResetForeverGroundEffectCVar(cvarName, suppressNotify)
    if not IS_FOREVER then return false end
    if not FOREVER_GROUND_EFFECT_SPECS[cvarName] then return false end
    if Compat.HasCVar and not Compat.HasCVar(cvarName) then return true end

    local db = DB()
    if not db then return false end

    local defaultValue = GetForeverGroundEffectDefault(cvarName)
    if defaultValue == nil then return false end

    -- Keep the profile and the live CVar in lockstep. The reset uses the
    -- client's own built-in default, not the current graphics preset value.
    db[cvarName] = defaultValue
    UpdateCVar(cvarName, defaultValue)
    if not suppressNotify then
        NotifyConfigChanged()
    end
    return true, defaultValue
end

function Functions:ResetForeverGroundEffectsToDefaults()
    if not IS_FOREVER then return false end

    local ok = true
    for _, cvarName in ipairs({ "groundEffectDensity", "groundEffectDist", "groundEffectFade" }) do
        if not self:ResetForeverGroundEffectCVar(cvarName, true) then
            ok = false
        end
    end
    NotifyConfigChanged()
    return ok
end

-- Applies every CVar the addon owns that is NOT part of the zoom state machine.
-- Kept separate from AdjustCamera so it can also run on paths where Smart Zoom
-- bails out early (Smart Zoom disabled, logging in dead/as a ghost, ...).
-- Without this, "Camera Turning Speed" and friends were never re-applied on
-- those logins.
function Functions:ApplyManagedCVars()
    local db = DB()
    if not db then return end

    SanitizeRuntimeProfile(db)
    self._managedApplied = true

    UpdateCVar("cameraDistanceMoveSpeed", db.moveViewDistance)

    -- CVarGuard owns the temporary ActionCam exception. Never briefly re-enable
    -- Reduce Unexpected Movement from the profile while shoulder intent says it
    -- must stay off; doing so causes a visible snap on Forever and an immediate
    -- write-back from the guard.
    local reduceUnexpectedMovement = db.reduceUnexpectedMovement and 1 or 0
    local guard = ns.CVarGuard
    if guard and guard.ShouldBlockReduceUnexpectedMovement then
        local ok, shouldBlock = pcall(guard.ShouldBlockReduceUnexpectedMovement, guard)
        if ok and shouldBlock then
            reduceUnexpectedMovement = 0
        end
    end
    -- In the gamepad interface the game pins this one; a write cannot show.
    if not (guard and guard.IsPinnedByGamepad and guard:IsPinnedByGamepad()) then
        UpdateCVar("cameraReduceUnexpectedMovement", reduceUnexpectedMovement)
    end

    UpdateCVar("cameraYawMoveSpeed", db.cameraYawMoveSpeed)
    UpdateCVar("cameraPitchMoveSpeed", db.cameraPitchMoveSpeed)
    UpdateCVar("cameraIndirectVisibility", db.cameraIndirectVisibility and 1 or 0)
    UpdateCVar("cameraIndirectOffset", db.cameraIndirectOffset or GetIndirectOffsetDefault())
    UpdateCVar("occludedSilhouettePlayer", db.occludedSilhouettePlayer and 1 or 0)
    local sharpen = Functions.GetSharpenDesired(db)
    if sharpen ~= nil then
        UpdateCVar("resampleAlwaysSharpen", sharpen)
    end
    local softTargetIcons = Functions.GetSoftTargetIconsDesired(db)
    if softTargetIcons ~= nil then
        UpdateCVar("SoftTargetIconGameObject", softTargetIcons)
    end

    if IS_FOREVER then
        -- Fog belongs to the graphics preset; write it only after opt-in.
        if db.foreverFogOverride then
            UpdateCVar("volumeFog", db.volumeFog and 1 or 0)
            UpdateCVar("volumeFogInterior", db.volumeFogInterior and 1 or 0)
            UpdateCVar("volumeFogLevel", db.volumeFogLevel)
        end
        if db.foreverGroundEffectsOverride then
            UpdateCVar("groundEffectDensity", db.groundEffectDensity)
            UpdateCVar("groundEffectDist", db.groundEffectDist)
            UpdateCVar("groundEffectFade", db.groundEffectFade)
        end
    end

    -- The gamepad has its own camera speed CVars; cameraYawMoveSpeed and
    -- cameraPitchMoveSpeed above only ever drive the mouse/keyboard camera.
    if ns.GamePad and ns.GamePad.Refresh then
        pcall(ns.GamePad.Refresh, ns.GamePad, false)
    end

    RequestCVarGuardRefresh(false)
end

-- CVAR_UPDATE is not always delivered from inside SetCVar: depending on the
-- client and the CVar it can arrive on a later frame, after the internal-write
-- flag above has been cleared. Such a late echo of the addon's OWN write must
-- not be mistaken for a change made by the player or another addon (for the
-- distance cap that used to overwrite the saved Max Distance with a temporary
-- Smart Zoom / AFK / peek cap). Every internal write is remembered for a short
-- while and the first matching event consumes it.
Functions.INTERNAL_ECHO_WINDOW = 3

function Functions:NoteInternalCVarWrite(key, value, observed)
    local pending = self._internalEchoes
    if not pending then
        pending = {}
        self._internalEchoes = pending
    end
    local lowered = string.lower(tostring(key))
    local list = pending[lowered]
    if not list then
        list = {}
        pending[lowered] = list
    end
    local now = GetTime and GetTime() or 0
    -- Drop expired records so a CVar the client never echoes cannot grow the list.
    for i = #list, 1, -1 do
        if now - list[i].at > Functions.INTERNAL_ECHO_WINDOW then table.remove(list, i) end
    end
    if #list >= 16 then table.remove(list, 1) end
    list[#list + 1] = { value = value, observed = observed, at = now }
end

function Functions:ConsumeInternalCVarEcho(key, value)
    local pending = self._internalEchoes
    local list = pending and pending[string.lower(tostring(key))]
    if not list or #list == 0 then return false end
    local now = GetTime and GetTime() or 0
    local num = tonumber(value)
    for i = 1, #list do
        local entry = list[i]
        if now - entry.at <= Functions.INTERNAL_ECHO_WINDOW then
            local same = false
            for _, expected in ipairs({ entry.value, entry.observed }) do
                local expectedNum = tonumber(expected)
                if num and expectedNum then
                    same = same or math_abs(num - expectedNum) < 0.005
                elseif expected ~= nil then
                    same = same or tostring(value) == tostring(expected)
                end
            end
            if same then
                -- Earlier records were superseded by this write; their events
                -- were either already delivered or will never be.
                for _ = 1, i do table.remove(list, 1) end
                return true
            end
        end
    end
    return false
end

-- Another addon can insist on its own value just as this one does. Where
-- CVAR_UPDATE arrives a frame later the two answered each other on every frame
-- for the whole session. After a burst this side gives way for a while and says
-- so once; ordinary passes still apply the setting.
Functions.REASSERT_LIMIT, Functions.REASSERT_WINDOW, Functions.REASSERT_PAUSE = 8, 3, 30
Functions._reassert = {}
function Functions:MayReassert(cvarName)
    local now = GetTime and GetTime() or 0
    local key = strlower(tostring(cvarName))
    local entry = self._reassert[key]
    if not entry then
        entry = { since = now, count = 0 }
        self._reassert[key] = entry
    end
    if entry.pausedUntil then
        if now < entry.pausedUntil then return false end
        entry.pausedUntil, entry.since, entry.count = nil, now, 0
    end
    if now - entry.since > self.REASSERT_WINDOW then entry.since, entry.count = now, 0 end
    entry.count = entry.count + 1
    if entry.count <= self.REASSERT_LIMIT then return true end
    entry.pausedUntil = now + self.REASSERT_PAUSE
    if not entry.told then
        entry.told = true
        self:SendMessage(string.format(L["MSG_CVAR_CONFLICT"], tostring(cvarName)))
    end
    return false
end

-- Settings the game's own menus offer too (mouse look speed, collision...).
-- A change made there is the player's choice: it used to be reverted on the
-- spot. Values reported while the client is still loading are not a choice.
function Functions:AdoptClientValue(db, key, value)
    if value == nil or not self._managedApplied or self:IsGameCameraActive() then return end
    if db[key] == value then return end
    db[key] = value
    NotifyConfigChanged()
end

function Functions:OnCVarUpdate(_, cvarName, value)
    if isInternalUpdate then return end

    -- CVarGuard and GamePad wrap addon-owned writes with an internal-write scope.
    -- Forever may fire CVAR_UPDATE from inside SetCVar before the new value is
    -- observable, so processing that event as external state creates recursion.
    local cvarGuard = ns.CVarGuard
    if cvarGuard and cvarGuard.IsInternalWrite and cvarGuard:IsInternalWrite() then
        return
    end

    cvarName = CanonicalCVarName(cvarName)

    if Functions:ConsumeInternalCVarEcho(cvarName, value) then
        return
    end

    local db = DB()
    if not db then return end

    -- A scripted view can temporarily replace both the view and its cap.
    -- Do not fight the client or copy its temporary range into the profile.
    if (cvarName == "cameraView" or cvarName == "cameraDistanceMaxZoomFactor"
        or cvarName == "cameraDistanceMax") and self:IsGameCameraActive() then return end

    if cvarName == "cameraView" then
        local normalizedView = NormalizeManagedCVarValue(cvarName, value, db)
        if tonumber(value) ~= normalizedView then
            UpdateCVar("cameraView", normalizedView)
        end
        -- Saved camera views can override zoom, yaw, pitch and other camera CVars
        -- during login / view restore. Re-read the situation and re-apply the
        -- cap and managed CVars, but do not pull the camera back to the state
        -- distance: the player just chose a view on purpose.
        Functions:ScheduleStabilizedUpdate({ 0, 0.15, 0.75, 1.5 }, true, "world_refresh")
        return
    end

    local normalizedValue = NormalizeManagedCVarValue(cvarName, value, db)
    local numValue = tonumber(normalizedValue) or 0

    if (cvarName == "cameraDistanceMaxZoomFactor" or cvarName == "cameraDistanceMax") then
        -- Only fight an external cap change when Smart Zoom was told to own the
        -- cap. Otherwise the cap belongs to the Max Distance setting below, so
        -- another addon or the game's own setting can change it.
        if Functions:SmartZoomOwnsCap(db) then
            local _, desiredYards = ComputeDesiredState(db)
            local expected = (cvarName == "cameraDistanceMax") and desiredYards or (desiredYards / CONVERSION_RATIO)
            local expectedNormalized = NormalizeManagedCVarValue(cvarName, expected, db)
            local epsilon = (cvarName == "cameraDistanceMax") and 0.1 or 0.01

            if (normalizedValue == nil or math_abs(numValue - expectedNormalized) > epsilon)
                and Functions:MayReassert(cvarName) then
                UpdateCVar(cvarName, expectedNormalized)
            end
            return
        end
    end

    if cvarName == "cameraDistanceMaxZoomFactor" or cvarName == "cameraDistanceMax" then
        if Functions:SmartZoomOwnsCap(db) then
            return
        end
        -- While the client loads its saved CVars it reports the cap the last
        -- session ended with, maybe a close activity's. Until this session has
        -- applied its own cap, that is not the player choosing a Max Distance.
        if not Functions._capApplied then return end

        local yards

        if cvarName == "cameraDistanceMaxZoomFactor" then
            yards = numValue * CONVERSION_RATIO
        else
            yards = numValue
        end

        local defaults = ns.Database and ns.Database.DEFAULTS
        local maxYards = (defaults and defaults.MAX_POSSIBLE_DISTANCE) or (Compat.MAX_CAMERA_YARDS or (USES_MODERN_API and 39 or 50))
        yards = ClampNumber(yards, 1, maxYards)

        -- Only mirror the CVar back into the profile while the slider is actually
        -- the source of truth. With a preset selected the CVar holds the PRESET
        -- value, and writing it back would permanently destroy the manual value
        -- the user gets when switching the preset back to "Manual".
        if GetDistancePresetId(db, "maxZoomFactor") ~= "manual" then
            local presetYards = GetDistanceValue(db, "maxZoomFactor")
            if presetYards and yards and math_abs(presetYards - yards) > 0.1 and Functions:MayReassert(cvarName) then
                UpdateCVar(cvarName, (cvarName == "cameraDistanceMax") and presetYards or (presetYards / CONVERSION_RATIO))
            end
            return
        end

        if yards and db.maxZoomFactor and math_abs(db.maxZoomFactor - yards) > 0.1 then
            db.maxZoomFactor = yards
            Functions:logMessage("info", string.format("DB synced from CVar: %s -> %.1f yards", tostring(value), yards))
        end
    elseif cvarName == "cameraDistanceMoveSpeed" then
        Functions:AdoptClientValue(db, "moveViewDistance", normalizedValue)
    elseif cvarName == "cameraYawMoveSpeed" then
        Functions:AdoptClientValue(db, "cameraYawMoveSpeed", normalizedValue)
    elseif cvarName == "cameraPitchMoveSpeed" then
        Functions:AdoptClientValue(db, "cameraPitchMoveSpeed", normalizedValue)
    elseif cvarName == "cameraReduceUnexpectedMovement" then
        -- Let CVarGuard own conflict resolution. In particular, do not call the
        -- generic UpdateCVar path from this event: on Forever CVAR_UPDATE may be
        -- delivered synchronously while the originating SetCVar is still active.
        local guard = ns.CVarGuard
        if guard and guard.OnExternalCVarSet then
            guard:OnExternalCVarSet(cvarName, value)
            return
        end
        db.reduceUnexpectedMovement = (numValue == 1)
    elseif cvarName == "cameraZoomSpeed" then
        -- LibCamera owns temporary cameraZoomSpeed transitions and restores the previous value.
        return
    elseif cvarName == "cameraIndirectVisibility" then
        Functions:AdoptClientValue(db, "cameraIndirectVisibility", numValue == 1)
    elseif cvarName == "cameraIndirectOffset" then
        Functions:AdoptClientValue(db, "cameraIndirectOffset", normalizedValue)
    elseif cvarName == "occludedSilhouettePlayer" then
        Functions:AdoptClientValue(db, "occludedSilhouettePlayer", numValue == 1)
    elseif cvarName == "resampleAlwaysSharpen" then
        local desired = Functions.GetSharpenDesired(db)
        if desired == nil then
            -- "Game setting" mode: graphics presets, the console and other UI
            -- packs own this CVar. Never revert their changes.
            NotifyConfigChanged()
            return
        end
        if numValue ~= desired then
            if Functions:MayReassert(cvarName) then UpdateCVar(cvarName, desired) end
            return
        end
        db.resampleAlwaysSharpen = (desired == 1)
    elseif cvarName == "SoftTargetIconGameObject" then
        local desired = Functions.GetSoftTargetIconsDesired(db)
        if desired == nil then
            -- "Game setting" mode: another addon or the player owns this CVar.
            -- Only refresh the settings UI that shows the live value.
            NotifyConfigChanged()
            return
        end
        if numValue ~= desired then
            if Functions:MayReassert(cvarName) then UpdateCVar(cvarName, desired) end
            return
        end
        db.softTargetInteract = (desired == 1)
    elseif IS_FOREVER and cvarName == "volumeFog" then
        -- Blizzard's own graphics UI/console may change this CVar. Mirror that
        -- external change into the profile instead of fighting it.
        db.volumeFog = (numValue == 1)
        NotifyConfigChanged()
    elseif IS_FOREVER and cvarName == "volumeFogInterior" then
        db.volumeFogInterior = (numValue == 1)
        NotifyConfigChanged()
    elseif IS_FOREVER and cvarName == "volumeFogLevel" then
        db.volumeFogLevel = math_floor((ClampNumber(numValue, 0, 3) or db.volumeFogLevel or 2) + 0.5)
        NotifyConfigChanged()
    elseif IS_FOREVER and cvarName == "groundEffectDensity" then
        db.groundEffectDensity = math_floor((ClampNumber(numValue, 16, 256) or 16) + 0.5)
        NotifyConfigChanged()
    elseif IS_FOREVER and cvarName == "groundEffectDist" then
        db.groundEffectDist = math_floor((ClampNumber(numValue, 32, 600) or 70) + 0.5)
        NotifyConfigChanged()
    elseif IS_FOREVER and cvarName == "groundEffectFade" then
        db.groundEffectFade = math_floor((ClampNumber(numValue, 0, 600) or 70) + 0.5)
        NotifyConfigChanged()
    elseif cvarName == "CameraKeepCharacterCentered" then
        -- Forward the event VALUE to the guard instead of forcing a live-value
        -- Refresh. On Forever the event can arrive before GetCVar observes the
        -- SetCVar commit, which previously caused an unbounded recursive write.
        local guard = ns.CVarGuard
        if guard and guard.OnExternalCVarSet then
            guard:OnExternalCVarSet(cvarName, value)
        end
        return
    elseif cvarName == "test_cameraDynamicPitch" or cvarName == "test_cameraOverShoulder" then
        local guard = ns.CVarGuard
        if guard and guard.OnExternalCVarSet then
            guard:OnExternalCVarSet(cvarName, value)
        end
        if Functions:MayReassert(cvarName) then Functions:UpdateActionCam() end
        return
    end
end

-- =====================================================================
-- 13) AFK (SAFE)
-- =====================================================================
function Functions:OnPlayerFlagsChanged()
    Functions:RefreshAfkMode(false)
end

function Functions:OnAfkRelevantStateChanged()
    Functions:RefreshAfkMode(false)
end

-- =====================================================================
-- 14) QUEST TRACKER
-- =====================================================================
-- Retail/Forever: C_QuestLog.GetNumQuestWatches + GetQuestIDForQuestWatchIndex
-- + RemoveQuestWatch(questID). Every Classic client (Era 1.15, TBC Anniversary
-- 2.5, Titan 3.80, Mists 5.5) still uses the global quest-log-index API:
-- GetNumQuestWatches + GetQuestIndexForWatch + RemoveQuestWatch(questIndex).
-- The C_QuestLog watch functions are not documented on any of those branches,
-- so requiring them hid the option on every Classic product.
-- No new file-scope locals here: Functions.lua's main chunk is at Lua 5.1's
-- 200-local limit, so these helpers are methods.
function Functions:PlainQuestValue(value)
    if Compat.Plain then return Compat.Plain(value) end
    return value
end

function Functions:GetQuestWatchAPI()
    local questLog = _G.C_QuestLog
    if type(questLog) == "table"
        and type(questLog.GetNumQuestWatches) == "function"
        and type(questLog.GetQuestIDForQuestWatchIndex) == "function"
        and type(questLog.RemoveQuestWatch) == "function" then
        return questLog.GetNumQuestWatches, questLog.GetQuestIDForQuestWatchIndex, questLog.RemoveQuestWatch
    end
    if type(_G.GetNumQuestWatches) == "function"
        and type(_G.GetQuestIndexForWatch) == "function"
        and type(_G.RemoveQuestWatch) == "function" then
        return _G.GetNumQuestWatches, _G.GetQuestIndexForWatch, _G.RemoveQuestWatch
    end
    return nil
end

function Functions:HasQuestWatchAPI()
    return Functions:GetQuestWatchAPI() ~= nil
end

function Functions:ClearAllQuestTracking()
    local getCount, getWatched, removeWatch = Functions:GetQuestWatchAPI()
    if not getCount then
        Functions:SendMessage(L["MSG_QUEST_API_MISSING"])
        return
    end

    local ok, numWatches = pcall(getCount)
    numWatches = ok and tonumber(Functions:PlainQuestValue(numWatches)) or 0
    if numWatches <= 0 then
        Functions:SendMessage(L["QUEST_TRACKER_EMPTY"] or "Quest tracker is already empty.")
        return
    end

    -- Resolve every watch first, then remove. Removing by index while walking
    -- would shift the remaining watch slots on the Classic API.
    local watched = {}
    for i = numWatches, 1, -1 do
        local okID, id = pcall(getWatched, i)
        id = okID and Functions:PlainQuestValue(id) or nil
        if id then watched[#watched + 1] = id end
    end

    local removed = 0
    for _, id in ipairs(watched) do
        if pcall(removeWatch, id) then
            removed = removed + 1
        end
    end

    -- Classic's watch frames only redraw on their own update call.
    if type(_G.QuestWatch_Update) == "function" then pcall(_G.QuestWatch_Update) end
    if type(_G.WatchFrame_Update) == "function" then pcall(_G.WatchFrame_Update) end

    Functions:SendMessage(string.format(L["QUEST_TRACKER_CLEARED"] or "Stopped tracking %d quests.", removed))
end

-- =====================================================================
-- 15) SLASH
-- =====================================================================
function Functions:PrintGamePadStatus()
    local gamePad = ns.GamePad
    if not (gamePad and gamePad.GetDiagnostics) then
        self:SendMessage(" - gamepad: module unavailable")
        return
    end

    local info = gamePad:GetDiagnostics()
    if not info.supported then
        if gamePad.IS_SUPPORTED_FLAVOR == false then
            self:SendMessage(" - gamepad: handled on WoW: Forever only (client is " .. tostring(Compat.CLIENT_TAG or "unknown") .. ")")
        else
            self:SendMessage(" - gamepad: not supported on this client")
        end
        return
    end

    local function Show(value)
        if value == nil then return "n/a" end
        return tostring(value)
    end

    self:SendMessage(" - gamepad: modeActive=" .. FormatBool(info.active)
        .. " inputActive=" .. Show(info.inputActive)
        .. " device=" .. Show(info.activeDeviceID)
        .. " cvarsReady=" .. FormatBool(info.cvarEnumerationReady)
        .. " GamePadEnable=" .. Show(info.enableCVar)
        .. " managingSpeed=" .. FormatBool(info.managingSpeed)
        .. " relaxFaceMovement=" .. FormatBool(info.relaxFaceMovement)
        .. " autoOpenPanel=" .. FormatBool(info.autoOpenPanel)
        .. " panelShown=" .. FormatBool(info.panelShown))
    self:SendMessage(" - gamepad sticks: camera=" .. Show(info.cameraStick)
        .. " move=" .. Show(info.moveStick)
        .. " cursor=" .. Show(info.cursorStick)
        .. " faceMovement=" .. Show(info.faceMovement)
        .. "  (0=none, 1=left, 2=right)")
    self:SendMessage(" - gamepad camera speed: yaw=" .. Show(info.yawSpeed) .. " (default " .. Show(info.yawDefault) .. ")"
        .. ", pitch=" .. Show(info.pitchSpeed) .. " (default " .. Show(info.pitchDefault) .. ")"
        .. ", ownedByGameUI=" .. FormatBool(info.speedOwnedByGame))
    self:SendMessage(" - gamepad UI toggle: cvar=" .. Show(info.uiCVar)
        .. " value=" .. Show(info.uiCVarValue)
        .. " discovered=" .. (info.uiCVarIsFallback and "no (fell back to GamePadEnable)" or "yes"))

    local actionCam = info.actionCam
    if actionCam then
        self:SendMessage(" - gamepad ActionCam: allowed=" .. FormatBool(actionCam.runtimeAllowed)
            .. " shoulderIntent=" .. FormatBool(actionCam.shoulderIntent)
            .. " pitchIntent=" .. FormatBool(actionCam.pitchIntent)
            .. " ready=" .. FormatBool(actionCam.ready)
            .. " blocker=" .. Show(actionCam.blockerReason))
        self:SendMessage(" - gamepad ActionCam CVars: shoulder=" .. Show(actionCam.shoulder)
            .. " dynamicPitch=" .. Show(actionCam.dynamicPitch)
            .. " keepCentered=" .. Show(actionCam.keepCentered)
            .. " reduceUnexpected=" .. Show(actionCam.reduceUnexpectedMovement))
        self:SendMessage(" - gamepad camera policy: turnWithCamera=" .. Show(actionCam.turnWithCamera)
            .. " lookMaxPitch=" .. Show(actionCam.lookMaxPitch)
            .. " lookMaxYaw=" .. Show(actionCam.lookMaxYaw)
            .. " followDelay=" .. Show(actionCam.followAdjustDelay)
            .. " followEase=" .. Show(actionCam.followAdjustEaseIn))
    end

    if info.problems and #info.problems > 0 then
        for _, id in ipairs(info.problems) do
            if id == "cameraStickUnassigned" then
                self:SendMessage(" - |cffff5555gamepad: no stick is assigned to the camera, so the client sends no camera input at all.|r")
            elseif id == "cameraStickSharedWithMovement" then
                self:SendMessage(" - |cffffcc00gamepad: the camera and movement share a physical stick.|r")
            elseif id == "cameraStickSharedWithCursor" then
                self:SendMessage(" - |cffffcc00gamepad: the camera and cursor share a physical stick.|r")
            end
        end
    end
end

-- The Gamepad (Alpha) panel is undocumented, so rather than shipping a guessed
-- list this prints what the client itself reports, together with whether
-- Blizzard's Settings panel already owns each CVar.
function Functions:PrintGamePadCVarInventory()
    local gamePad = ns.GamePad
    if not (gamePad and gamePad.GetClientCVarInventory) then return end

    local inventory = gamePad:GetClientCVarInventory()
    if #inventory == 0 then
        self:SendMessage(" - gamepad CVars: none reported by this client")
        return
    end

    self:SendMessage(" - gamepad CVars (" .. #inventory .. "), [game] = already in Blizzard's settings panel:")
    for _, entry in ipairs(inventory) do
        self:SendMessage(string.format("    %s = %s %s",
            entry.name,
            tostring(entry.value ~= nil and entry.value or "?"),
            entry.exposed and "|cff88ff88[game]|r" or "|cffffcc00[addon-only]|r"))
    end
end

function Functions:SlashCmdHandler(msg)
    ResolveOptionalLibs()

    local raw = tostring(msg or "")
    local command, arg = raw:match("^%s*(%S*)%s*(.-)%s*$")
    command = strlower(command or "")
    arg = strlower(arg or "")

    if not (ns.Database and ns.Database.db) then
        Functions:SendMessage(L["DB_NOT_READY"] or "Database not initialized yet.")
        return
    end

    local db = ns.Database.db.profile

    if command == "" or command == "help" then
        Functions:SendMessage(L["CMD_USAGE"] or "Usage: /mcd config | autozoom [on|off] | automount [on|off] | peek | preset [next|prev] | comfort [on|off] | shoulder [toggle|swap|center] | status | perf [reset] | gamepad [cvars] | deps | fastzoom | slowzoom | reset | debug on | debug off")

    elseif command == "config" then
        if ns.Config and ns.Config.Open then
            ns.Config:Open()
        else
            Functions:SendMessage(L["MSG_SETTINGS_NOT_READY"])
        end

    elseif command == "autozoom" or command == "automount" then
        local combat = command == "autozoom"
        local key = combat and "autoCombatZoom" or "autoMountZoom"
        local enabled = not db[key]
        if arg == "on" or arg == "off" then
            enabled = arg == "on"
        elseif arg ~= "" and arg ~= "toggle" then
            self:SendMessage("/mcd " .. command .. " [on|off|toggle]")
            return
        end
        -- Repeating a macro must not restart the transition or undo wheel input.
        if db[key] ~= enabled then
            db[key] = enabled
            self:AdjustCamera(true)
            NotifyConfigChanged()
        end
        local label = combat and L["MSG_AUTO_COMBAT_ZOOM"] or L["MSG_AUTO_MOUNT_ZOOM"]
        self:SendMessage(label .. ": " .. (enabled and L["ENABLED"] or L["DISABLED"]))

    elseif command == "shoulder" or command == "actioncam" then
        if arg == "toggle" or arg == "" then
            local enabled = Functions:ToggleActionCamShoulderForCurrentContext()
            Functions:SendMessage(L["MSG_SHOULDER_CONTEXT"] .. ": " .. (enabled and L["ENABLED"] or L["DISABLED"]))
        elseif arg == "swap" then
            local offset = Functions:SwapActionCamShoulder()
            Functions:SendMessage(string.format(L["MSG_SHOULDER_OFFSET"], tonumber(offset) or 0))
        elseif arg == "center" then
            Functions:CenterActionCamShoulder()
            Functions:SendMessage(string.format(L["MSG_SHOULDER_OFFSET"], 0))
        elseif arg == "config" then
            Functions:OpenActionCamSettings()
        else
            Functions:SendMessage(L["MSG_USAGE_SHOULDER"])
        end

    elseif command == "peek" then
        -- Bindings call "peek down" / "peek up"; a bare /mcd peek toggles.
        if arg == "down" then
            Functions:BeginPeek()
        elseif arg == "up" then
            Functions:EndPeek()
        elseif arg == "" then
            Functions:TogglePeek()
        else
            self:SendMessage("/mcd peek [down|up]")
        end

    elseif command == "preset" then
        Functions:RunPresetCommand(arg)

    elseif command == "comfort" then
        self:RunComfortCommand(arg)

    elseif command == "status" then
        Functions:PrintRuntimeStatus()

    elseif command == "perf" then
        if arg == "reset" then
            Functions:PerfReset()
            Functions:SendMessage(L["PERF_RESET"] or "Performance counters reset.")
        else
            Functions:PrintPerfReport()
        end

    elseif command == "deps" then
        Functions:PrintDependencyStatus()

    elseif command == "gamepad" then
        if ns.GamePad and ns.GamePad.Refresh then
            pcall(ns.GamePad.Refresh, ns.GamePad, true)
        end
        Functions:SendMessage(L["MSG_GAMEPAD_STATUS"])
        Functions:PrintGamePadStatus()
        if arg == "cvars" then
            Functions:PrintGamePadCVarInventory()
        else
            Functions:SendMessage(L["MSG_GAMEPAD_CVARS_HINT"])
        end

    elseif command == "fastzoom" then
        db.moveViewDistance = 50
        db.zoomTransitionTime = 0.1
        UpdateCVar("cameraDistanceMoveSpeed", 50)
        Functions:SendMessage(L["MSG_FAST_ZOOM"])
        NotifyConfigChanged()

    elseif command == "slowzoom" then
        db.moveViewDistance = 20
        db.zoomTransitionTime = 0.5
        UpdateCVar("cameraDistanceMoveSpeed", 20)
        Functions:SendMessage(L["MSG_SLOW_ZOOM"])
        NotifyConfigChanged()

    elseif command == "reset" and arg == "" then
        local ok = ns.Database and ns.Database.ResetCurrentProfile and ns.Database:ResetCurrentProfile()
        if ok then
            if ns.ReactiveZoom and ns.ReactiveZoom.Refresh then
                ns.ReactiveZoom:Refresh()
            end
            Functions:AdjustCamera(true)
            Functions:SendMessage(L["SETTINGS_RESET"] or "Profile has been reset to default values.")
        else
            Functions:SendMessage(L["MSG_RESET_UNAVAILABLE"])
        end

    elseif command == "debug" then
        if arg == "on" then
            db.enableDebugLogging = true
            db.debugLevel = db.debugLevel or {}
            db.debugLevel.error = true
            db.debugLevel.warning = true
            db.debugLevel.info = true
            db.debugLevel.debug = true
            Functions:SendMessage(L["MSG_DEBUG_LOGGING"] .. ": " .. L["ENABLED"])
        elseif arg == "off" then
            db.enableDebugLogging = false
            Functions:SendMessage(L["MSG_DEBUG_LOGGING"] .. ": " .. L["DISABLED"])
        else
            Functions:SendMessage(L["MSG_USAGE_DEBUG"])
        end

    else
        Functions:SendMessage(L["CMD_USAGE"] or "Usage: /mcd config | autozoom [on|off] | automount [on|off] | status | perf [reset] | deps | fastzoom | slowzoom | reset | debug on | debug off")
    end
end