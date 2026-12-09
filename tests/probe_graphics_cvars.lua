-- Graphics CVars belong to the game's graphics settings. The addon must not
-- force-write or revert them unless the user explicitly opted in:
--   * resampleAlwaysSharpen (Retail/Classic/Forever): "game" mode by default.
--   * volumeFog / volumeFogInterior / volumeFogLevel (Forever): foreverFogOverride.
-- Regression for "the addon messed up my graphics, everything is blurry".
local stub = dofile("tests/wow_stub.lua")
_G.CreateFrame = stub.CreateFrame
_G.UIParent = CreateFrame()
_G.WOW_PROJECT_MAINLINE = 1
_G.WOW_PROJECT_ID = 1
_G.UnitName = function() return "Tester" end
_G.GetRealmName = function() return "Realm" end
_G.UnitClass = function() return "Druid", "DRUID" end
_G.GetTime = function() return 100 end
_G.UnitIsAFK = function() return false end
_G.IsMounted = function() return false end
_G.UnitAffectingCombat = function() return false end
_G.GetCameraZoom = function() return 15 end
_G.IsInInstance = function() return false, "none" end
_G.C_Timer = { After = function() end, NewTimer = function() return { Cancel = function() end } end }
_G.LibStub = function() return nil end

local failures = 0
local function check(label, ok, detail)
    if ok then
        print("  ok   " .. label)
    else
        failures = failures + 1
        print("  FAIL " .. label .. (detail and ("  -> " .. tostring(detail)) or ""))
    end
end

local function load(forever)
    if forever then
        _G.GetBuildInfo = function() return "1.60.1", "69913", "2026", 16001 end
    else
        _G.GetBuildInfo = function() return "12.1.7", "71240", "2026", 120107 end
    end
    local cvars = stub.InstallCVars({
        cameraDistanceMaxZoomFactor = 2.6, cameraDistanceMax = 39, cameraZoomSpeed = 20,
        resampleAlwaysSharpen = 1,
        volumeFog = 1, volumeFogInterior = 1, volumeFogLevel = 3,
    })
    _G.MaxCameraDistanceDB = { global = {} }
    local ns = forever and { ClientFlavor = { FOREVER = true, SOURCE = "probe" } } or {}
    for _, file in ipairs({ "Compat.lua", "Contexts.lua", "Database.lua", "CameraStateController.lua", "Functions.lua" }) do
        assert(loadfile(file))("Max_Camera_Distance", ns)
    end
    local db = ns.Database:GetDefaultProfile()
    ns.Database.db = { profile = db }
    return ns, db, cvars
end

local function get(name) return tonumber(_G.GetCVar(name)) end
local function external(ns, name, value)
    _G.SetCVar(name, value)
    ns.Functions:OnCVarUpdate("CVAR_UPDATE", name, tostring(value))
end

print("PROBE graphics CVars")

-- Retail: default profile leaves sharpening to the game.
do
    local ns, db = load(false)
    check("default sharpen mode is game", db.resampleAlwaysSharpenMode == "game", db.resampleAlwaysSharpenMode)
    ns.Functions:ApplyManagedCVars()
    check("game mode: login does not write sharpen", get("resampleAlwaysSharpen") == 1, get("resampleAlwaysSharpen"))
    external(ns, "resampleAlwaysSharpen", 0)
    check("game mode: external change (EUI/preset) is not reverted", get("resampleAlwaysSharpen") == 0)
    external(ns, "resampleAlwaysSharpen", 1)
    check("game mode: external re-enable is kept", get("resampleAlwaysSharpen") == 1)

    db.resampleAlwaysSharpenMode = "off"
    ns.Functions:ApplyManagedCVars()
    check("explicit off writes 0", get("resampleAlwaysSharpen") == 0)
    external(ns, "resampleAlwaysSharpen", 1)
    check("explicit off still enforces", get("resampleAlwaysSharpen") == 0)
    db.resampleAlwaysSharpenMode = "on"
    ns.Functions:ApplyManagedCVars()
    check("explicit on writes 1", get("resampleAlwaysSharpen") == 1)
end

-- Migration: only a saved TRUE keeps being enforced.
do
    local ns = load(false)
    local cases = {
        { saved = false, expect = "game" },
        { saved = nil, expect = "game" },
        { saved = true, expect = "on" },
    }
    for _, case in ipairs(cases) do
        local profile = { resampleAlwaysSharpen = case.saved }
        ns.Database:ApplyMigrations(profile)
        check("migration " .. tostring(case.saved) .. " -> " .. case.expect,
            profile.resampleAlwaysSharpenMode == case.expect, profile.resampleAlwaysSharpenMode)
    end
    local keep = { resampleAlwaysSharpen = true, resampleAlwaysSharpenMode = "game" }
    ns.Database:ApplyMigrations(keep)
    check("migration keeps an explicit mode", keep.resampleAlwaysSharpenMode == "game")
    local bogus = { resampleAlwaysSharpenMode = "bogus" }
    ns.Database:ApplyMigrations(bogus)
    check("invalid mode normalizes to game", bogus.resampleAlwaysSharpenMode == "game")
end

-- Forever fog: not written without opt-in, even when the stored profile
-- values (possibly read before the client loaded its CVars) disagree.
do
    local ns, db = load(true)
    check("Forever flavor loaded", ns.Compat.IS_FOREVER == true)
    check("fog override off by default", db.foreverFogOverride == false)
    db.volumeFog, db.volumeFogInterior, db.volumeFogLevel = false, false, 0
    ns.Functions:ApplyManagedCVars()
    check("fog untouched without opt-in",
        get("volumeFog") == 1 and get("volumeFogInterior") == 1 and get("volumeFogLevel") == 3,
        tostring(get("volumeFog")) .. "/" .. tostring(get("volumeFogInterior")) .. "/" .. tostring(get("volumeFogLevel")))
    external(ns, "volumeFogLevel", 2)
    check("preset change to fog is kept", get("volumeFogLevel") == 2)

    db.foreverFogOverride = true
    db.volumeFog, db.volumeFogLevel = false, 1
    ns.Functions:ApplyManagedCVars()
    check("opt-in writes fog", get("volumeFog") == 0 and get("volumeFogLevel") == 1)
end

-- Source guard: the Config toggle seeds fog from live values on opt-in.
local config = assert(io.open("Config.lua")):read("*a")
check("Config seeds fog from live values on opt-in",
    config:find('key == "foreverFogOverride" and value and not db.foreverFogOverride', 1, true) ~= nil)
check("Config exposes the sharpen mode select",
    config:find('SetOption("resampleAlwaysSharpenMode", val)', 1, true) ~= nil)

if failures > 0 then
    print("probe_graphics_cvars: FAIL (" .. failures .. ")")
    os.exit(1)
end
print("probe_graphics_cvars: PASS")
