-- Stand-in for AceDB-3.0, which the packager downloads and the repository does
-- not contain. Released builds keep their profiles in AceDB, and two of its
-- habits decide whether a migration works:
--   * the first access to db.profile WRITES every missing default into the
--     saved table, so afterwards an absent key looks like a chosen value;
--   * at logout every value equal to its default is removed again.
local Stub = {}

local function copyDefaults(dest, src)
    for k, v in pairs(src) do
        if type(v) == "table" then
            if not rawget(dest, k) then dest[k] = {} end
            if type(dest[k]) == "table" then copyDefaults(dest[k], v) end
        elseif rawget(dest, k) == nil then
            dest[k] = v
        end
    end
end

local function removeDefaults(db, defaults)
    for k, v in pairs(defaults) do
        if type(v) == "table" and type(db[k]) == "table" then
            removeDefaults(db[k], v)
            if next(db[k]) == nil then db[k] = nil end
        elseif db[k] == v then
            db[k] = nil
        end
    end
end

function Stub.Install(env)
    local lib = {}
    function lib:New(name, defaults)
        local sv = env[name]
        if type(sv) ~= "table" then sv = {}; env[name] = sv end
        sv.profiles, sv.profileKeys = sv.profiles or {}, sv.profileKeys or {}
        local character = env.UnitName("player") .. " - " .. env.GetRealmName()
        local callbacks, db = {}, { sv = sv, defaults = defaults }
        local function select(key)
            sv.profileKeys[character] = key
            sv.profiles[key] = sv.profiles[key] or {}
            copyDefaults(sv.profiles[key], defaults.profile)
            db.key, db.profile = key, sv.profiles[key]
        end
        local function fire(event) if callbacks[event] then callbacks[event](event) end end
        function db:RegisterCallback(event, fn) callbacks[event] = fn end
        function db:GetCurrentProfile() return self.key end
        function db:GetProfiles()
            local out = {}
            for key in pairs(sv.profiles) do out[#out + 1] = key end
            return out, #out
        end
        function db:SetProfile(key)
            if key == self.key then return end
            removeDefaults(self.profile, defaults.profile)
            select(key); fire("OnProfileChanged")
        end
        function db:ResetProfile()
            for k in pairs(self.profile) do self.profile[k] = nil end
            copyDefaults(self.profile, defaults.profile); fire("OnProfileReset")
        end
        function db:CopyProfile(key)
            for k in pairs(self.profile) do self.profile[k] = nil end
            for k, v in pairs(env.CopyTable(sv.profiles[key])) do self.profile[k] = v end
            copyDefaults(self.profile, defaults.profile); fire("OnProfileCopied")
        end
        function db:DeleteProfile(key) sv.profiles[key] = nil end
        select(sv.profileKeys[character] or character)
        env.__aceDB = db
        return db
    end
    env.LibStub = setmetatable({ libs = { ["AceDB-3.0"] = lib }, minors = { ["AceDB-3.0"] = 1 }, minor = 2 }, {
        __call = function(self, major, silent)
            if not self.libs[major] and not silent then error("Cannot find a library instance of " .. tostring(major)) end
            return self.libs[major], self.minors[major]
        end,
    })
    function env.LibStub:NewLibrary(major, minor)
        if self.minors[major] and self.minors[major] >= minor then return nil end
        self.libs[major], self.minors[major] = self.libs[major] or {}, minor
        return self.libs[major]
    end
    function env.LibStub:GetLibrary(major, silent) return self(major, silent) end
end

function Stub.Logout(env)
    local db = env.__aceDB
    if db then removeDefaults(db.profile, db.defaults.profile) end
end

return Stub
