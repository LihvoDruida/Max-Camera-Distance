-- =====================================================================
-- Max Camera Distance - static analyzer (diagnostics v2)
-- =====================================================================
-- Checks that need no running client:
--   * every shipped Lua file compiles under Lua 5.1 (the client's dialect);
--   * Lua 5.1 hard limits, measured from the bytecode (`luac5.1 -l -l`):
--     at most 200 ACTIVE locals per function and 60 upvalues. Functions.lua
--     lives close to the first one, so the headroom is reported;
--   * every global the addon reads or writes is a known WoW/Lua global
--     (catches typos such as `isecretvalue` that silently disable a guard);
--   * locale tables: every key the code uses exists in enUS, translations
--     have no unknown keys and keep the same format specifiers;
--   * TOC files, XML manifests and Bindings.xml are consistent.
-- Returns a list of { ok = bool, name = string, detail = string } results.

local Static = {}

local function read(path)
    local f = io.open(path, "rb")
    if not f then return nil end
    local s = f:read("*a")
    f:close()
    return s
end

local function shell(cmd)
    local p = io.popen(cmd .. " 2>&1")
    local out = p:read("*a")
    p:close()
    return out
end

local function listFiles(root)
    local out = {}
    for line in shell("cd '" .. root .. "' && find . -name '*.lua' -not -path './diagnostics/*' -not -path './tools/*' -not -path './.git/*' | sort"):gmatch("[^\n]+") do
        out[#out + 1] = line:gsub("^%./", "")
    end
    return out
end

-- Remove comments, keep string literals (so keys like L["X"] survive) and
-- line structure.
local function stripComments(src)
    local out, i, n = {}, 1, #src
    while i <= n do
        local c = src:sub(i, i)
        if c == "-" and src:sub(i, i + 1) == "--" then
            local eqs = src:match("^%-%-%[(=*)%[", i)
            if eqs then
                local close = "]" .. eqs .. "]"
                local e = src:find(close, i, true)
                local chunk = src:sub(i, e and (e + #close - 1) or n)
                out[#out + 1] = (chunk:gsub("[^\n]", ""))
                i = (e and (e + #close) or n + 1)
            else
                local e = src:find("\n", i, true) or (n + 1)
                i = e
            end
        elseif c == "\"" or c == "'" then
            local j = i + 1
            while j <= n do
                local d = src:sub(j, j)
                if d == "\\" then j = j + 2
                elseif d == c then break
                else j = j + 1 end
            end
            out[#out + 1] = src:sub(i, j)
            i = j + 1
        elseif c == "[" and src:match("^%[=*%[", i) then
            local eqs = src:match("^%[(=*)%[", i)
            local close = "]" .. eqs .. "]"
            local e = src:find(close, i, true) or n
            out[#out + 1] = src:sub(i, e + #close - 1)
            i = e + #close
        else
            out[#out + 1] = c
            i = i + 1
        end
    end
    return table.concat(out)
end
Static.StripComments = stripComments

-- Globals the addon may legitimately touch. Anything else is reported.
local KNOWN_GLOBALS = {}
for name in ([[
_G assert error ipairs next pairs pcall xpcall print rawget rawset rawequal select setmetatable getmetatable
string table math tonumber tostring type unpack loadstring setfenv getfenv coroutine os debugstack
strsplit strtrim strlower strupper strfind strmatch strsub format tinsert tremove wipe floor ceil abs max min
geterrorhandler hooksecurefunc securecallfunction issecretvalue canaccessvalue canaccesstable
LibStub MaxCameraDistanceCompat MaxCameraDistanceDB SLASH_MAXCAMDIST1 SlashCmdList
BackdropTemplateMixin CopyTable CreateFrame DEFAULT_CHAT_FRAME GameTooltip Minimap UIParent WorldFrame
UISpecialFrames CloseAllWindows StaticPopup_Show StaticPopup_Hide IsShiftKeyDown
C_AddOns GetAddOnMetadata C_CVar GetCVar SetCVar GetCVarDefault C_Console ConsoleGetAllCommands
C_Timer GetTime GetFramerate GetBuildInfo GetLocale GetRealmName GetCurrentRegion GetCurrentRegionName
WOW_PROJECT_ID WOW_PROJECT_MAINLINE WOW_PROJECT_CAMELOT Enum Settings InterfaceOptions_AddCategory InCombatLockdown
C_ChallengeMode C_Housing C_HouseEditor C_PvP C_QuestLog C_UnitAuras C_PlayerInfo C_MountJournal
C_SpecializationInfo C_GamePad AuraUtil GetActiveTalentGroup C_PlayerInteractionManager MailFrame
GetQuestIndexForWatch GetNumQuestWatches RemoveQuestWatch WatchFrame_Update QuestWatch_Update
ProfessionsFrame ProfessionsCustomerOrdersFrame C_TradeSkillUI TradeSkillFrame CraftFrame
CameraZoomIn CameraZoomOut GetCameraZoom SetView ResetView
MoveViewDownStart MoveViewDownStop MoveViewInStart MoveViewInStop MoveViewLeftStart MoveViewLeftStop
MoveViewOutStart MoveViewOutStop MoveViewRightStart MoveViewRightStop MoveViewUpStart MoveViewUpStop
GetInstanceInfo GetNumGroupMembers GetNumSubgroupMembers GetShapeshiftForm GetShapeshiftFormInfo
GetShapeshiftFormID IsEncounterInProgress IsFlying IsFalling IsSwimming IsSubmerged IsResting IsIndoors
IsInGroup IsInInstance IsInRaid IsMounted UnitAffectingCombat UnitBuff UnitClass UnitExists UnitGUID
C_ActionBar IsVehicleAimAngleAdjustable IsVehicleAimPowerAdjustable UnitHasVehicleUI MovieFrame CinematicFrame InCinematic
UnitInVehicle UnitIsAFK UnitIsDead UnitIsDeadOrGhost UnitIsGhost UnitIsPVP UnitIsUnit UnitName UnitOnTaxi UnitCastingInfo UnitChannelInfo C_Spell GetSpellInfo
BarberShopFrame
UnitRace UnitSex UnitThreatSituation UnitInRange
]]):gmatch("%S+") do KNOWN_GLOBALS[name] = true end
-- Globals the addon is allowed to WRITE.
local WRITABLE_GLOBALS = { SLASH_MAXCAMDIST1 = true, LibStub = true, MaxCameraDistanceCompat = true }
Static.KNOWN_GLOBALS = KNOWN_GLOBALS

-- Parse `luac -l -l` output into per-function stats.
local function analyzeBytecode(listing)
    local funcs, cur = {}, nil
    local section
    for line in listing:gmatch("[^\n]+") do
        local kind, where = line:match("^(%a+) <([^>]+)>")
        if kind == "main" or kind == "function" then
            cur = { where = where, locals = {}, upvalues = 0, gets = {}, sets = {} }
            funcs[#funcs + 1] = cur
            section = nil
        elseif cur then
            local n = line:match("^locals %((%d+)%)")
            if n then section = "locals" end
            local u = line:match("^upvalues %((%d+)%)")
            if u then section = "upvalues"; cur.upvalues = tonumber(u) end
            if line:match("^constants %(") then section = "constants" end
            if section == "locals" then
                local name, s, e = line:match("^%s+%d+%s+(%S+)%s+(%d+)%s+(%d+)")
                if name then cur.locals[#cur.locals + 1] = { name = name, s = tonumber(s), e = tonumber(e) } end
            end
            local op, gname = line:match("%s(GETGLOBAL)%s.-; (%S+)")
            if op then cur.gets[gname] = true end
            local op2, sname = line:match("%s(SETGLOBAL)%s.-; (%S+)")
            if op2 then cur.sets[sname] = true end
        end
    end
    for _, f in ipairs(funcs) do
        local events = {}
        for _, l in ipairs(f.locals) do
            events[#events + 1] = { l.s, 1 }
            events[#events + 1] = { l.e, -1 }
        end
        table.sort(events, function(a, b) if a[1] == b[1] then return a[2] < b[2] end return a[1] < b[1] end)
        local active, peak = 0, 0
        for _, ev in ipairs(events) do
            active = active + ev[2]
            if active > peak then peak = active end
        end
        f.peakLocals = peak
    end
    return funcs
end

local function formatSpecifiers(s)
    local out = {}
    for spec in tostring(s):gsub("%%%%", ""):gmatch("%%[%-%+ #0]*%d*%.?%d*([sdifgxXqc])") do out[#out + 1] = spec end
    table.sort(out)
    return table.concat(out, ",")
end

function Static.Run(root)
    local results = {}
    local function check(ok, name, detail)
        results[#results + 1] = { ok = ok and true or false, name = name, detail = detail or "" }
    end

    local files = listFiles(root)
    check(#files > 0, "static: found Lua files", tostring(#files) .. " files")

    -- 1) compilation + bytecode limits + globals
    local worstLocals, worstLocalsWhere, worstUp, worstUpWhere = 0, "", 0, ""
    for _, rel in ipairs(files) do
        local path = root .. "/" .. rel
        local chunk, err = loadfile(path)
        check(chunk ~= nil, "compile " .. rel, err)
        if chunk then
            local listing = shell("luac5.1 -p -l -l '" .. path .. "'")
            local funcs = analyzeBytecode(listing)
            check(#funcs > 0, "bytecode listing " .. rel, #funcs == 0 and listing:sub(1, 200) or nil)
            for _, f in ipairs(funcs) do
                if f.peakLocals > worstLocals then worstLocals, worstLocalsWhere = f.peakLocals, rel .. " <" .. f.where .. ">" end
                if f.upvalues > worstUp then worstUp, worstUpWhere = f.upvalues, rel .. " <" .. f.where .. ">" end
                if f.peakLocals > 190 then
                    check(false, "local headroom " .. rel .. " <" .. f.where .. ">",
                        ("%d active locals (Lua 5.1 limit 200, keep >= 10 free)"):format(f.peakLocals))
                end
                if f.upvalues > 55 then
                    check(false, "upvalue headroom " .. rel .. " <" .. f.where .. ">",
                        ("%d upvalues (Lua 5.1 limit 60)"):format(f.upvalues))
                end
                for g in pairs(f.gets) do
                    check(KNOWN_GLOBALS[g], "global read is known: " .. g .. " (" .. rel .. ")",
                        not KNOWN_GLOBALS[g] and "unknown global read (typo or unlisted API)" or nil)
                end
                for g in pairs(f.sets) do
                    check(WRITABLE_GLOBALS[g], "global write allowed: " .. g .. " (" .. rel .. ")",
                        not WRITABLE_GLOBALS[g] and "addon leaks a global" or nil)
                end
            end
            -- _G.X / _G["X"] accesses are not visible as GETGLOBAL.
            local src = stripComments(read(path) or "")
            for name in src:gmatch("_G%.([%a_][%w_]*)") do
                check(KNOWN_GLOBALS[name], "_G access is known: " .. name .. " (" .. rel .. ")",
                    not KNOWN_GLOBALS[name] and "unknown global via _G (typo?)" or nil)
            end
            for name in src:gmatch("_G%[\"([%a_][%w_]*)\"%]") do
                if not name:match("^BINDING_") then
                    check(KNOWN_GLOBALS[name], "_G access is known: " .. name .. " (" .. rel .. ")")
                end
            end
        end
    end
    check(worstLocals <= 190, "peak active locals (worst function)", ("%d in %s"):format(worstLocals, worstLocalsWhere))
    check(worstUp <= 55, "peak upvalues (worst function)", ("%d in %s"):format(worstUp, worstUpWhere))
    Static.peakLocals, Static.peakLocalsWhere = worstLocals, worstLocalsWhere

    -- 2) locale coverage
    local function loadLocale(code)
        local path = root .. "/locale/" .. code .. ".lua"
        local src = read(path)
        if not src then return nil end
        local data = {}
        local env = setmetatable({}, { __index = _G })
        local ns = { LocaleData = {}, RegisterLocale = function() end }
        local chunk = loadfile(path)
        if not chunk then return nil end
        -- Locale files fill a table through ns; capture every L["KEY"] = value.
        for key, rest in stripComments(src):gmatch("L%[\"([%w_]+)\"%]%s*=%s*([^\n]+)") do
            data[key] = rest
        end
        local ok = pcall(setfenv(chunk, env), "Max_Camera_Distance", ns)
        return data, ok
    end
    local codes = {}
    for line in shell("ls '" .. root .. "/locale'"):gmatch("[^\n]+") do
        local code = line:match("^(%a%a%a%a)%.lua$")
        if code then codes[#codes + 1] = code end
    end
    local en = loadLocale("enUS")
    check(en ~= nil and next(en) ~= nil, "enUS locale parsed")
    en = en or {}
    local used = {}
    for _, rel in ipairs(files) do
        if not rel:match("^locale/") then
            local src = stripComments(read(root .. "/" .. rel) or "")
            for key in src:gmatch("L%[\"([%u%d_]+)\"%]") do used[key] = rel end
            for key in src:gmatch("L%.([%u][%u%d_]+)") do used[key] = rel end
            for key in src:gmatch("L:Get%(\"([%u%d_]+)\"%)") do used[key] = rel end
        end
    end
    local missing = {}
    for key, rel in pairs(used) do
        if not en[key] then missing[#missing + 1] = key .. " (" .. rel .. ")" end
    end
    table.sort(missing)
    check(#missing == 0, "every locale key used in code exists in enUS", table.concat(missing, ", "))
    for _, code in ipairs(codes) do
        if code ~= "enUS" then
            local tr, ok = loadLocale(code)
            check(tr ~= nil and ok, "locale " .. code .. " loads")
            tr = tr or {}
            local extra, specs = {}, {}
            for key, value in pairs(tr) do
                if not en[key] then extra[#extra + 1] = key
                elseif formatSpecifiers(value) ~= formatSpecifiers(en[key]) then specs[#specs + 1] = key end
            end
            table.sort(extra); table.sort(specs)
            check(#extra == 0, "locale " .. code .. " has no keys unknown to enUS", table.concat(extra, ", "))
            check(#specs == 0, "locale " .. code .. " keeps enUS format specifiers", table.concat(specs, ", "))
        end
    end

    -- 3) TOC / manifest / bindings
    local Emu = require("emu")
    local baseline
    local tocs = {}
    for line in shell("ls '" .. root .. "'"):gmatch("[^\n]+") do
        if line:match("%.toc$") then tocs[#tocs + 1] = line end
    end
    check(#tocs > 0, "TOC files present", table.concat(tocs, " "))
    for _, toc in ipairs(tocs) do
        local order, problems = Emu.ResolveLoadOrder(toc)
        check(#problems == 0, "load order resolves: " .. toc, table.concat(problems, "; "))
        local list = {}
        for _, e in ipairs(order) do
            if e.path ~= "Forever.lua" then list[#list + 1] = e.path end
        end
        local joined = table.concat(list, "|")
        baseline = baseline or joined
        check(joined == baseline, "same addon files in " .. toc .. " as in the other TOCs")
        local text = read(root .. "/" .. toc) or ""
        check(text:match("## SavedVariables: MaxCameraDistanceDB") ~= nil, toc .. " declares SavedVariables")
        check(text:match("## Interface:%s*%d+") ~= nil, toc .. " declares Interface")
    end
    -- every Lua file shipped is loaded by some TOC (dead files are a smell)
    local loaded = {}
    for _, toc in ipairs(tocs) do
        for _, e in ipairs(Emu.ResolveLoadOrder(toc)) do loaded[e.path] = true end
    end
    for _, rel in ipairs(files) do
        if not rel:match("^diagnostics/") then
            check(loaded[rel], "file is loaded by a TOC: " .. rel, not loaded[rel] and "never loaded" or nil)
        end
    end
    local bindings = read(root .. "/Bindings.xml") or ""
    local names = {}
    for name in bindings:gmatch("<Binding%s+name=\"([^\"]+)\"") do names[#names + 1] = name end
    check(#names > 0, "Bindings.xml declares bindings", tostring(#names))
    local allSrc = {}
    for _, rel in ipairs(files) do allSrc[#allSrc + 1] = read(root .. "/" .. rel) or "" end
    allSrc = table.concat(allSrc, "\n")
    for _, name in ipairs(names) do
        check(allSrc:find("BINDING_NAME_" .. name, 1, true) ~= nil, "binding has a localized name: " .. name)
    end
    for header in bindings:gmatch("header=\"([^\"]+)\"") do
        check(allSrc:find("BINDING_HEADER_" .. header, 1, true) ~= nil, "binding header has a name: " .. header)
    end
    return results
end

return Static
