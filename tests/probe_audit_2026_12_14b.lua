-- Regressions from the second 2026-12-14 audit:
--  1. A blocked UIParent:Show() after AFK must not be forgotten: the UI comes
--     back on the next AFK refresh (PLAYER_REGEN_ENABLED), and the retry must
--     not replay the AFK camera restore.
--  2. A shapeshift form whose slot has no spell ID must not report the icon's
--     file ID as a spell ID.
local stub = dofile("tests/wow_stub.lua")
_G.CreateFrame = stub.CreateFrame
_G.WOW_PROJECT_MAINLINE, _G.WOW_PROJECT_ID = 1, 1
_G.GetBuildInfo = function() return "12.1.7", "71423", "2026", 120107 end
_G.UnitName = function() return "Tester" end
_G.GetRealmName = function() return "Realm" end
_G.UnitClass = function() return "Druid", "DRUID" end
_G.GetTime = function() return 100 end
local afk, combat, zoom = false, false, 18
_G.UnitIsAFK = function() return afk end
_G.IsMounted = function() return false end
_G.UnitAffectingCombat = function() return combat end
_G.GetCameraZoom = function() return zoom end
_G.IsInInstance = function() return false, "none" end
_G.C_Timer = { After = function(_, cb) cb() end }
local zoomCalls = 0
_G.LibStub = function(name)
    if name == "MaxCameraDistance-LibCamera-1.0" then return {
        StopZooming = function() end,
        SetZoomUsingCVar = function(_, target) zoomCalls = zoomCalls + 1; zoom = target end,
    } end
end

-- UIParent whose Show() can be "blocked" the way combat lockdown blocks it:
-- no Lua error, the frame simply stays hidden.
local blocked = false
_G.UIParent = CreateFrame()
UIParent:Show()
local rawShow = UIParent.Show
UIParent.Show = function(self) if not blocked then rawShow(self) end end

-- Form 1: modern tuple with a spell ID. Form 2: no spell ID; its icon file ID
-- equals a travel-form spell ID (783) on purpose.
_G.GetShapeshiftFormInfo = function(index)
    if index == 1 then return 132144, true, true, 783 end
    if index == 2 then return 783, true, true, nil end
end
local form = 0
_G.GetShapeshiftForm = function() return form end

stub.InstallCVars({ cameraDistanceMaxZoomFactor = 2.6, cameraDistanceMax = 39 })
local ns = {}
for _, file in ipairs({ "Compat.lua", "Contexts.lua", "Database.lua", "CameraStateController.lua", "Functions.lua" }) do
    assert(loadfile(file))("Max_Camera_Distance", ns)
end
local f, db = ns.Functions, ns.Database:GetDefaultProfile()
ns.Database.db = { profile = db }
db.afkMode, db.afkHideUI, db.afkDelay = true, true, 0
db.afkSkipMounted, db.afkSkipFlying = false, false

-- 1. Blocked Show is retried.
afk = true; f:RefreshAfkMode(false)
assert(f:IsAfkModeActive(), "AFK did not start")
assert(not UIParent:IsShown(), "AFK did not hide the UI")

blocked = true
afk = false; f:RefreshAfkMode(false)
assert(not f:IsAfkModeActive(), "AFK did not end")
assert(not UIParent:IsShown(), "test setup: Show should have been blocked")

local callsBeforeRetry = zoomCalls
blocked = false
f:RefreshAfkMode(false) -- what PLAYER_REGEN_ENABLED triggers
assert(UIParent:IsShown(), "UI stayed hidden after a blocked Show")
assert(zoomCalls == callsBeforeRetry, "UI retry replayed the AFK camera restore")

-- Nothing left to retry: further refreshes do nothing.
f:RefreshAfkMode(false)
assert(UIParent:IsShown() and zoomCalls == callsBeforeRetry, "retry state was not cleared")

-- 2. Icon file ID is never taken for a spell ID.
db.afkMode = false
form = 1
assert(f:IsTravelFormOnlyActive(), "travel form with a spell ID not detected")
form = 2
assert(not f:IsTravelFormOnlyActive(), "icon file ID was read as a travel-form spell ID")

print("probe_audit_2026_12_14b: PASS (blocked UI retry, shapeshift icon is not a spell ID)")
