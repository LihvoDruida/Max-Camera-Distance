-- Profile per specialization: the per-character map "spec -> profile" switches
-- the profile on a spec change, waits for the end of combat, forgets deleted
-- profiles, and works with the fallback store as well as an AceDB-like one.
local stub = dofile("tests/wow_stub.lua")
_G.CreateFrame = stub.CreateFrame
_G.UnitName = function() return "Tester" end
_G.GetRealmName = function() return "Realm" end
_G.UnitClass = function() return "Monk", "MONK" end
_G.GetTime = function() return 0 end
_G.WOW_PROJECT_ID = 1
_G.GetBuildInfo = function() return "12.1.7", "71423", "2026", 120107 end
stub.InstallCVars({ cameraDistanceMaxZoomFactor = 2.6 })
_G.LibStub = nil

local combat = false
_G.InCombatLockdown = function() return combat end
local spec = 1
local SPECS = { { 268, "Brewmaster" }, { 270, "Mistweaver" }, { 269, "Windwalker" } }
_G.GetSpecialization = function() return spec end
_G.GetNumSpecializations = function() return #SPECS end
_G.GetSpecializationInfo = function(i) local s = SPECS[i]; if s then return s[1], s[2] end end

_G.MaxCameraDistanceDB = { global = {} }
local ns = {}
local messages, adjusted = {}, 0
ns.Functions = {
    SendMessage = function(_, text) messages[#messages + 1] = text end,
    AdjustCamera = function() adjusted = adjusted + 1 end,
}
for _, file in ipairs({ "Compat.lua", "Contexts.lua", "Database.lua" }) do
    assert(loadfile(file))("Max_Camera_Distance", ns)
end
local Database, Compat = ns.Database, ns.Compat

-- Spec discovery through the Compat wrapper.
assert(Compat.GetActiveSpecIndex() == 1, "active spec not read")
local list = Compat.GetSpecList()
assert(#list == 3 and list[2].name == "Mistweaver" and list[3].index == 3, "spec list wrong")

local function run(label)
    -- Two profiles besides the character's own one.
    local db = Database.db
    local own = db:GetCurrentProfile()
    db:SetProfile("Healer"); db:SetProfile("Melee"); db:SetProfile(own)
    messages = {}

    -- Off by default: a spec change does nothing.
    assert(not Database:IsSpecProfileEnabled(), label .. ": enabled by default")
    Database:SetSpecProfile(2, "Healer")
    spec = 2
    assert(Database:ApplySpecProfile("test") == nil and db:GetCurrentProfile() == own, label .. ": switched while disabled")

    -- Enabling applies the current spec at once.
    Database:SetSpecProfileEnabled(true)
    assert(db:GetCurrentProfile() == "Healer", label .. ": enabling did not apply the current spec")
    assert(#messages == 1 and messages[1]:find("Healer", 1, true), label .. ": no chat note on switch")

    -- A spec with no mapping keeps the profile.
    spec = 1
    assert(Database:ApplySpecProfile("test") == nil and db:GetCurrentProfile() == "Healer", label .. ": unmapped spec switched")

    -- In combat the switch waits for PLAYER_REGEN_ENABLED.
    Database:SetSpecProfile(3, "Melee")
    spec = 3
    combat = true
    assert(Database:ApplySpecProfile("test") == "deferred" and db:GetCurrentProfile() == "Healer", label .. ": switched in combat")
    combat = false
    assert(Database:OnCombatEnded() == "switched" and db:GetCurrentProfile() == "Melee", label .. ": deferred switch lost")
    assert(Database:OnCombatEnded() == nil, label .. ": deferred switch ran twice")

    -- Already on the right profile: nothing happens.
    assert(Database:ApplySpecProfile("test") == nil, label .. ": re-applied the active profile")

    -- Mapping the active spec applies immediately; clearing it does not switch.
    Database:SetSpecProfile(3, own)
    assert(db:GetCurrentProfile() == own, label .. ": new mapping for the active spec not applied")
    Database:SetSpecProfile(3, nil)
    assert(Database:GetSpecProfile(3) == nil and db:GetCurrentProfile() == own, label .. ": cleared mapping misbehaved")

    -- A deleted profile is dropped from the map and never recreated.
    db:DeleteProfile("Healer")
    assert(Database:PruneSpecProfiles() == 1 and Database:GetSpecProfile(2) == nil, label .. ": deleted profile kept in the map")
    Database:SetSpecProfile(1, "Gone")
    spec = 1
    assert(Database:ApplySpecProfile("test") == nil and db:GetCurrentProfile() == own, label .. ": switched to a missing profile")
    assert(Database:GetSpecProfile(1) == nil, label .. ": missing profile not pruned on apply")

    -- The map is per character and outside the profiles.
    local raw = _G.MaxCameraDistanceDB
    assert(raw.specProfiles and raw.specProfiles["Tester - Realm"], label .. ": map not stored per character")
    for name, profile in pairs(raw.profiles) do
        assert(profile.specProfiles == nil, label .. ": map leaked into profile " .. name)
    end

    -- No specs on this client: nothing to do and no error.
    local getSpec = _G.GetSpecialization
    _G.GetSpecialization = nil
    assert(Compat.GetActiveSpecIndex() == nil and #Compat.GetSpecList() == 0, label .. ": specs reported without the API")
    assert(Database:ApplySpecProfile("test") == nil, label .. ": applied without specs")
    _G.GetSpecialization = getSpec

    Database:SetSpecProfileEnabled(false)
    raw.specProfiles = nil
end

-- 1. Fallback store (no AceDB).
Database:InitDB()
assert(Database.usingFallbackDB, "expected the fallback store")
run("fallback")

-- 2. AceDB-like store: only the methods AceDB offers, profiles kept in the raw
--    SavedVariables the same way.
local raw = _G.MaxCameraDistanceDB
local current = "Tester - Realm"
local ace = { profiles = raw.profiles }
function ace:GetCurrentProfile() return current end
function ace:GetProfiles(t)
    t = t or {}
    for k in pairs(raw.profiles) do t[#t + 1] = k end
    return t, #t
end
function ace:SetProfile(name)
    raw.profiles[name] = raw.profiles[name] or Database:GetDefaultProfile()
    current = name
    self.profile = raw.profiles[name]
    Database:OnProfileUpdate("OnProfileChanged")
end
function ace:DeleteProfile(name) raw.profiles[name] = nil end
ace:SetProfile(current)
Database.db, Database.usingFallbackDB = ace, false
run("acedb")

-- 3. Settings: the block is hidden without specs, one select per spec.
local L = setmetatable({}, { __index = function(_, k) return k end })
local options = Database:GetProfileOptions(L)
local args = options.args
assert(args.specProfiles and args.specProfile1 and args.specProfile4, "spec profile controls missing")
assert(not args.specHeader.hidden() and args.specProfile4.hidden(), "spec rows do not follow the spec list")
assert(args.specProfile2.name() == "Mistweaver", "spec row not named after the spec")
assert(args.specProfile2.values().__none, "no 'keep current profile' choice")
local getSpec = _G.GetSpecialization
_G.GetSpecialization = nil
assert(args.specHeader.hidden() and args.specProfiles.hidden(), "spec block shown on a client without specs")
_G.GetSpecialization = getSpec

-- 4. Events are wired.
local core = assert(io.open("Core.lua")):read("*a")
for _, event in ipairs({ "ACTIVE_PLAYER_SPECIALIZATION_CHANGED", "ACTIVE_TALENT_GROUP_CHANGED", "PLAYER_SPECIALIZATION_CHANGED" }) do
    assert(core:find("eventHandlers." .. event .. " =", 1, true), "Core does not handle " .. event)
end
assert(core:find("Database.OnCombatEnded", 1, true), "deferred switch not wired to combat end")

print("probe_spec_profile: PASS (fallback + AceDB-like store, combat deferral, deleted profiles, per-character map, no-spec clients, settings)")
