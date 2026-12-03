-- "Skyriding only" mount zoom: detection must follow the client's own gliding
-- capability (C_PlayerInfo.GetGlidingInfo), not an optional library's FALSE
-- or the flight-style aura alone, and must re-evaluate on glide events.
local stub = dofile("tests/wow_stub.lua")
_G.CreateFrame = stub.CreateFrame
_G.UIParent = CreateFrame()
_G.WOW_PROJECT_MAINLINE = 1
_G.UnitName = function() return "Tester" end
_G.GetRealmName = function() return "Realm" end
_G.UnitClass = function() return "Druid", "DRUID" end
_G.GetTime = function() return 100 end
local mounted, zoom = false, 15
_G.UnitIsAFK = function() return false end
_G.IsMounted = function() return mounted end
_G.UnitAffectingCombat = function() return false end
_G.GetCameraZoom = function() return zoom end
_G.IsInInstance = function() return false, "none" end
local timers = {}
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

-- Client state the detection reads.
local gliding = { isGliding = false, canGlide = false, available = true, secret = false }
local secretToken = {}
_G.issecretvalue = function(value) return value == secretToken end
local auras = {}
local mountTypeID = 402
-- LibMountInfo is resolved once and cached by the addon, so keep one object and
-- vary its answer.
local libAnswer = false
local libMountInfo = {
    IsSkyriding = function() return libAnswer end,
    IsMounted = function() return mounted end,
}
_G.C_PlayerInfo = {}
local function installGliding()
    if gliding.available then
        C_PlayerInfo.GetGlidingInfo = function()
            if gliding.secret then return secretToken, secretToken, 0 end
            return gliding.isGliding, gliding.canGlide, gliding.isGliding and 30 or 0
        end
    else
        C_PlayerInfo.GetGlidingInfo = nil
    end
end
_G.C_UnitAuras = {
    GetPlayerAuraBySpellID = function(id) return auras[id] and { spellId = id } or nil end,
}
_G.C_MountJournal = {
    GetMountIDs = function() return { 1 } end,
    GetMountInfoByID = function() return "Test Mount", 1, nil, mounted end,
    GetMountInfoExtraByID = function() return nil, nil, nil, nil, mountTypeID end,
}
local camera = {
    StopZooming = function() end,
    SetZoomUsingCVar = function(_, target) zoom = target end,
}
_G.LibStub = function(name)
    if name == "MaxCameraDistance-LibCamera-1.0" then return camera end
    if name == "LibMountInfo-1.1" or name == "LibMountInfo-1.0" then return libMountInfo end
end

_G.WOW_PROJECT_ID = 1
_G.GetBuildInfo = function() return "12.1.7", "71240", "2026", 120107 end
local cvars = stub.InstallCVars({ cameraDistanceMaxZoomFactor = 2.6, cameraDistanceMax = 39, cameraZoomSpeed = 20 })
_G.MaxCameraDistanceDB = { global = {} }
local ns = {}
for _, file in ipairs({ "Compat.lua", "Contexts.lua", "Database.lua", "CameraStateController.lua", "Functions.lua" }) do
    assert(loadfile(file))("Max_Camera_Distance", ns)
end
local f, db = ns.Functions, ns.Database:GetDefaultProfile()
ns.Database.db = { profile = db }
db.autoCombatZoom, db.autoMountZoom = false, true
db.mountZoomMode = "skyriding"
db.minZoomFactor, db.mountZoomFactor, db.maxZoomFactor = 15, 35, 15 -- normal target = Max Distance without combat zoom
db.zoomRestoreSetting = "never"
assert(ns.Compat.SupportsSkyriding(), "Retail must offer the Skyriding mode")
f:AdjustCamera(true); flush() -- resolves the optional libraries

local function evaluate(label)
    f:InvalidateMountCache(); f:InvalidateRuntimeCaches()
    f:UpdateSmartZoomState(label); flush()
    return zoom
end
local function reset()
    mounted, zoom, auras, mountTypeID, libAnswer = false, 15, {}, 402, false
    gliding.isGliding, gliding.canGlide, gliding.available, gliding.secret = false, false, true, false
    installGliding()
    evaluate("reset")
    assert(zoom == 15, "reset did not return to the normal distance")
end

-- 1. Client reports gliding capability on a skyriding mount.
reset()
mounted, gliding.canGlide = true, true
assert(f:IsSkyriding(), "canGlide was not treated as skyriding")
assert(evaluate("mount") == 35, "Skyriding mount zoom did not apply")

-- 2. Airborne (isGliding) also counts.
gliding.canGlide, gliding.isGliding = false, true
assert(evaluate("glide") == 35, "gliding lost the skyriding mount zoom")

-- 3. Mounted but the client says no skyriding (ground mount / no-fly zone /
--    Steady Flight): normal distance, even with the Skyriding style aura.
gliding.canGlide, gliding.isGliding = false, false
auras[ns.Functions.SKYRIDING_STYLE_AURA] = true
assert(not f:IsSkyriding(), "style aura overrode the client's gliding answer")
assert(evaluate("land") == 15, "non-skyriding mount used the skyriding zoom")

-- 4. An optional library answering FALSE must not veto the client's answer.
reset()
mounted, gliding.canGlide = true, true
libAnswer = false
f:InvalidateRuntimeCaches()
assert(f:IsSkyriding(), "LibMountInfo's false disabled Skyriding detection")
assert(evaluate("lib_false") == 35, "LibMountInfo's false disabled the Skyriding zoom")

-- 5. Secret or missing gliding API: fall back to library / aura + flying mount.
for _, mode in ipairs({ "secret", "missing" }) do
    reset()
    gliding.secret = (mode == "secret")
    gliding.available = (mode ~= "missing")
    installGliding()
    mounted = true
    auras[ns.Functions.SKYRIDING_STYLE_AURA] = true
    assert(f:IsSkyriding(), mode .. ": style aura on a flying mount was not detected")
    mountTypeID = 230 -- ground mount
    f:InvalidateMountCache()
    assert(not f:IsSkyriding(), mode .. ": style aura on a ground mount counted as skyriding")
    mountTypeID = 402
    auras = { [ns.Functions.STEADY_STYLE_AURA] = true }
    f:InvalidateMountCache()
    assert(not f:IsSkyriding(), mode .. ": Steady Flight counted as skyriding")
    libAnswer = true
    assert(f:IsSkyriding(), mode .. ": a positive library answer was ignored")
end

-- 6. Other mount modes are unaffected by the change.
reset()
db.mountZoomMode = "flying"
mounted, gliding.canGlide = true, false -- steady flight on a flying mount
assert(evaluate("flying_mode") == 35, "Flying mode lost steady-flight mounts")
db.mountZoomMode = "all"
mountTypeID = 230
assert(evaluate("all_mode") == 35, "All mounts mode changed")

-- 7. Core re-evaluates on the client's glide events.
local core = assert(io.open("Core.lua")):read("*a")
for _, event in ipairs({ "PLAYER_CAN_GLIDE_CHANGED", "PLAYER_IS_GLIDING_CHANGED" }) do
    assert(core:find("eventHandlers." .. event .. " =", 1, true), "Core does not handle " .. event)
end

print("probe_skyriding: PASS (gliding API authority, airborne, ground/no-fly, library veto, secret/missing fallbacks, other modes, glide events)")
