-- Profile per specialization: opt-in, per character, switches only to a
-- profile that exists, uses specs on Retail/MoP and talent groups elsewhere.
local stub = dofile("tests/wow_stub.lua")
_G.CreateFrame = stub.CreateFrame
_G.UIParent = CreateFrame()
_G.WOW_PROJECT_MAINLINE = 1
_G.UnitName = function() return "Tester" end
_G.GetRealmName = function() return "Realm" end
_G.UnitClass = function() return "Warrior", "WARRIOR" end
_G.GetTime = function() return 100 end
_G.C_Timer = { After = function(_, cb) cb() end }
_G.LibStub = nil

local spec, group = 1, 1
local L = setmetatable({}, { __index = function(_, k) return k == "UI_SPEC_SLOT" and "Group %d" or nil end })

local function load(build, interface, projectId)
    _G.WOW_PROJECT_ID = projectId
    _G.GetBuildInfo = function() return build, "1", "2026", interface end
    stub.InstallCVars({ cameraDistanceMaxZoomFactor = 2.6, cameraDistanceMax = 39 })
    _G.MaxCameraDistanceDB = nil
    local ns = {}
    for _, file in ipairs({ "Compat.lua", "Contexts.lua", "Database.lua" }) do
        assert(loadfile(file))("Max_Camera_Distance", ns)
    end
    local switches = 0
    ns.Database.OnProfileUpdate = function() switches = switches + 1 end
    ns.Database:InitDB()
    assert(ns.Database.usingFallbackDB, "probe expects the fallback store")
    return ns.Database, function() return switches end
end

-- 1. Retail: specializations with names.
_G.C_SpecializationInfo = {
    GetSpecialization = function() return spec end,
    GetNumSpecializations = function() return 3 end,
    GetSpecializationInfo = function(i) return 70 + i, ({ "Arms", "Fury", "Protection" })[i] end,
    GetActiveSpecGroup = function() return group end,
}
local db, switches = load("12.1.7", 120107, 1)
assert(db:UsesSpecializations(), "Retail must use specializations")
assert(db:GetNumSpecSlots() == 3 and db:GetSpecSlot() == 1, "spec slots wrong")
assert(db:GetSpecSlotName(2, L) == "Fury", "spec name not used")
db.db:SetProfile("Tank"); db.db:SetProfile("Dps"); db.db:SetProfile("Tester - Realm")
local base = switches()

-- Off by default: nothing switches.
assert(db:ApplySpecProfile() == nil and switches() == base, "switched while disabled")
local args = db:GetProfileOptions(L).args
assert(args.specEnabled and args.specSlot1 and args.specSlot3, "spec options missing")
assert(args.specSlot4.hidden() and not args.specSlot3.hidden(), "slot visibility wrong")
assert(args.specSlot1.disabled(), "slot selectable while the feature is off")

args.specSlot3.set(nil, "Tank")   -- not active: no switch
args.specEnabled.set(nil, true)   -- spec 1 has nothing bound: no switch
assert(db.db:GetCurrentProfile() == "Tester - Realm", "enabling switched without a binding")
args.specSlot1.set(nil, "Dps")    -- active slot: switches now
assert(db.db:GetCurrentProfile() == "Dps", "binding the active slot did not switch")
spec = 3
assert(db:ApplySpecProfile() == "Tank" and db.db:GetCurrentProfile() == "Tank", "spec change did not switch")
assert(db:ApplySpecProfile() == nil, "re-applying the same profile switched again")
-- In combat the switch waits for the end of combat.
_G.InCombatLockdown = function() return true end
spec = 1
db.db:SetProfile("Tank")
args.specSlot1.set(nil, "Dps")
assert(db.db:GetCurrentProfile() == "Tank" and db.pendingSpecProfile, "switched during combat")
_G.InCombatLockdown = function() return false end
assert(db:ApplySpecProfile() == "Dps" and not db.pendingSpecProfile, "deferred switch did not run after combat")
spec = 3
db:ApplySpecProfile()
assert(db.db:GetCurrentProfile() == "Tank", "spec 3 did not switch back after the combat case")
_G.InCombatLockdown = nil
spec = 2
assert(db:ApplySpecProfile() == nil and db.db:GetCurrentProfile() == "Tank", "unbound spec changed the profile")
-- A deleted profile is ignored, never recreated.
spec = 1
db.db:SetProfile("Tester - Realm")
db.db:DeleteProfile("Dps")
assert(db:ApplySpecProfile() == nil and db.db:GetCurrentProfile() == "Tester - Realm", "deleted profile was recreated")
-- Stored per character in global, outside the profiles.
local store = _G.MaxCameraDistanceDB.global.specProfiles["Tester - Realm"]
assert(store.enabled == true and store[3] == "Tank", "binding not stored per character")
assert(args.specSlot2.get() == "", "unbound slot does not read as 'do not switch'")
args.specSlot3.set(nil, "")
assert(store[3] == nil, "clearing a slot did not remove the binding")
-- Secret / broken spec API: no switch, no error.
_G.C_SpecializationInfo.GetSpecialization = function() error("boom") end
assert(db:GetSpecSlot() == nil and db:ApplySpecProfile() == nil, "broken spec API was not tolerated")

-- 2. Classic Era: talent groups (dual spec), two slots.
_G.C_SpecializationInfo = {
    GetSpecialization = function() return 2 end,  -- must be ignored here
    GetActiveSpecGroup = function() return group end,
}
db = load("1.15.9", 11509, 2)
assert(not db:UsesSpecializations(), "Era must use talent groups")
assert(db:GetNumSpecSlots() == 2 and db:GetSpecSlot() == 1, "talent group slots wrong")
assert(db:GetSpecSlotName(2, L) == "Group 2", "talent group label wrong")
db.db:SetProfile("Pvp"); db.db:SetProfile("Tester - Realm")
args = db:GetProfileOptions(L).args
args.specEnabled.set(nil, true)
args.specSlot2.set(nil, "Pvp")
group = 2
assert(db:ApplySpecProfile() == "Pvp", "talent group change did not switch")

-- 3. No talent API at all: no options, nothing happens.
_G.C_SpecializationInfo, _G.GetActiveTalentGroup = nil, nil
db = load("1.15.9", 11509, 2)
assert(db:GetNumSpecSlots() == 0 and db:GetProfileOptions(L).args.specEnabled == nil, "options shown without a talent API")

-- 4. Core wiring.
local core = assert(io.open("Core.lua")):read("*a")
for _, event in ipairs({ "ACTIVE_PLAYER_SPECIALIZATION_CHANGED", "ACTIVE_TALENT_GROUP_CHANGED" }) do
    assert(core:find("eventHandlers." .. event .. " =", 1, true), "Core does not handle " .. event)
end
assert(core:find("ns.Database.pendingSpecProfile", 1, true), "deferred spec switch not retried after combat")

print("probe_spec_profiles: PASS (opt-in, per character, specs on Retail, talent groups on Classic, missing profiles ignored, combat deferral)")
