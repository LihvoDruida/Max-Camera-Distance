-- =====================================================================
-- Max Camera Distance - strict WoW client emulator (diagnostics v2)
-- =====================================================================
-- Loads the REAL addon files, in the order the flavour's TOC and the XML
-- manifests list them, into an isolated Lua environment that models the parts
-- of the client the addon talks to. Every emulator instance is independent:
-- nothing leaks between scenarios.
--
-- What is modelled and deliberately STRICT (unlike a permissive mock):
--   * widgets: an unknown widget method is an error, BackdropTemplate methods
--     exist only on frames created with that template;
--   * combat lockdown: protected frames (SecureActionButtonTemplate, UIParent
--     and every frame that has a protected descendant) cannot be shown,
--     hidden, moved, re-parented or re-attributed in combat. A blocked call is
--     recorded as ADDON_ACTION_BLOCKED and NOT executed, as in the client;
--     SetPropagateKeyboardInput is restricted in combat on modern clients;
--   * secure CVars refuse writes in combat;
--   * secret values (Midnight 12.x): in "restricted" mode unit/threat/range
--     APIs return opaque secret objects; arithmetic, comparison, indexing or
--     concatenation of one raises, exactly like tainted code in the client;
--   * CVAR_UPDATE delivery: synchronous (inside SetCVar) or deferred to the
--     next frame. Both happen on real clients, so the addon must handle both;
--   * unknown events: RegisterEvent raises, as on current clients;
--   * camera: zoom, cap (cameraDistanceMaxZoomFactor), native wheel steps at
--     cameraZoomSpeed, MoveView* continuous motion, SetView/ResetView.
--
-- Not modelled: rendering, taint propagation through secure code, the
-- client's own camera collision/smoothing.

local Emu = {}

local ROOT = (arg and arg[0] and arg[0]:match("^(.*)/diagnostics/")) or "."
Emu.ROOT = ROOT

Emu.FLAVORS = {
    retail  = { version = "12.1.7", build = 71586, interface = 120107, project = 1,  toc = "Max_Camera_Distance_Mainline.toc", modern = true },
    era     = { version = "1.15.9", build = 65000, interface = 11509,  project = 2,  toc = "Max_Camera_Distance_Vanilla.toc" },
    tbc     = { version = "2.5.6",  build = 65000, interface = 20506,  project = 5,  toc = "Max_Camera_Distance_TBC.toc" },
    titan   = { version = "3.80.2", build = 65000, interface = 38002,  project = 11, toc = "Max_Camera_Distance_Wrath.toc" },
    mists   = { version = "5.5.4",  build = 65000, interface = 50504,  project = 19, toc = "Max_Camera_Distance_Mists.toc" },
    forever = { version = "1.60.1", build = 71619, interface = 16001,  project = 18, toc = "Max_Camera_Distance_Camelot.toc", modern = true, forever = true },
}
Emu.FLAVOR_ORDER = { "retail", "era", "tbc", "titan", "mists", "forever" }

-- Files that the packager downloads (.pkgmeta externals). They are not in the
-- repository; the addon must run without them (fallback DB / minimap button).
local EXTERNAL_LIBS = {
    ["libs/LibStub/LibStub.lua"] = true,
    ["libs/CallbackHandler-1.0/CallbackHandler-1.0.lua"] = true,
    ["libs/AceDB-3.0/AceDB-3.0.lua"] = true,
    ["libs/LibDataBroker-1.1/LibDataBroker-1.1.lua"] = true,
    ["libs/LibDBIcon-1.0/LibDBIcon-1.0.lua"] = true,
}

-- ---------------------------------------------------------------------
-- Load order from TOC + XML manifests
-- ---------------------------------------------------------------------
local function ReadFile(path)
    local f = io.open(path, "rb")
    if not f then return nil end
    local data = f:read("*a")
    f:close()
    return data
end
Emu.ReadFile = ReadFile

local function Normalize(path)
    path = path:gsub("\\", "/")
    local parts = {}
    for part in path:gmatch("[^/]+") do
        if part == ".." then parts[#parts] = nil elseif part ~= "." then parts[#parts + 1] = part end
    end
    return table.concat(parts, "/")
end

local function Dir(path)
    return path:match("^(.*)/[^/]*$") or ""
end

-- Returns the ordered list of Lua files (relative to ROOT) and a list of
-- problems (missing files, unknown entries).
function Emu.ResolveLoadOrder(tocName)
    local files, problems, seen = {}, {}, {}
    local function addLua(rel)
        rel = Normalize(rel)
        if seen[rel] then
            problems[#problems + 1] = "file listed twice: " .. rel
            return
        end
        seen[rel] = true
        if EXTERNAL_LIBS[rel] and not ReadFile(ROOT .. "/" .. rel) then
            files[#files + 1] = { path = rel, external = true }
            return
        end
        if not ReadFile(ROOT .. "/" .. rel) then
            problems[#problems + 1] = "missing file: " .. rel
            return
        end
        files[#files + 1] = { path = rel }
    end
    local function addXml(rel, depth)
        rel = Normalize(rel)
        if depth > 8 then problems[#problems + 1] = "XML include loop at " .. rel; return end
        local text = ReadFile(ROOT .. "/" .. rel)
        if not text then problems[#problems + 1] = "missing manifest: " .. rel; return end
        local base = Dir(rel)
        for tag, file in text:gmatch("<(%a+)%s+file%s*=%s*\"([^\"]+)\"") do
            local target = (base ~= "" and (base .. "/") or "") .. file
            if tag == "Script" then addLua(target)
            elseif tag == "Include" then addXml(target, depth + 1)
            else problems[#problems + 1] = "unknown XML tag " .. tag .. " in " .. rel end
        end
    end
    local toc = ReadFile(ROOT .. "/" .. tocName)
    if not toc then return files, { "missing TOC: " .. tocName } end
    for line in toc:gmatch("[^\r\n]+") do
        line = line:gsub("^%s+", ""):gsub("%s+$", "")
        if line ~= "" and not line:match("^#") then
            if line:lower():match("%.xml$") then addXml(line, 0)
            elseif line:lower():match("%.lua$") then addLua(line)
            else problems[#problems + 1] = "unknown TOC entry: " .. line end
        end
    end
    return files, problems
end

-- ---------------------------------------------------------------------
-- Secret values
-- ---------------------------------------------------------------------
local SecretMT = {}
local function secretError() error("attempted to use a secret value", 2) end
for _, mm in ipairs({ "__index", "__newindex", "__add", "__sub", "__mul", "__div", "__mod",
    "__pow", "__unm", "__concat", "__len", "__lt", "__le", "__call" }) do
    SecretMT[mm] = secretError
end
SecretMT.__tostring = function() return "<secret>" end
SecretMT.__metatable = "secret"
local function Secret(v) return setmetatable({ _v = v }, SecretMT) end
local function IsSecretObj(v) return type(v) == "table" and getmetatable(v) == "secret" end
Emu.Secret, Emu.IsSecret = Secret, IsSecretObj

-- ---------------------------------------------------------------------
-- Widget method tables
-- ---------------------------------------------------------------------
local function set(list) local t = {} for _, k in ipairs(list) do t[k] = true end return t end

local REGION = { "GetName", "GetParent", "IsShown", "IsVisible", "Show", "Hide", "SetShown",
    "SetPoint", "ClearAllPoints", "SetAllPoints", "GetPoint", "GetNumPoints", "SetSize", "SetWidth",
    "SetHeight", "GetWidth", "GetHeight", "GetSize", "SetAlpha", "GetAlpha", "GetTop", "GetBottom",
    "GetLeft", "GetRight", "GetCenter", "IsObjectType", "GetObjectType", "SetScale", "GetScale",
    "GetEffectiveScale", "IsProtected", "IsForbidden", "SetIgnoreParentAlpha", "SetDrawLayer", "SetParent" }
local FONTSTRING = { "SetText", "GetText", "SetFontObject", "GetFontObject", "SetFont", "GetFont", "SetTextColor",
    "SetJustifyH", "SetJustifyV", "GetStringHeight", "GetStringWidth", "SetWordWrap", "SetNonSpaceWrap",
    "SetMaxLines", "SetFontHeight", "SetFormattedText", "SetShadowColor", "SetShadowOffset", "SetSpacing" }
local TEXTURE = { "SetTexture", "GetTexture", "SetColorTexture", "SetTexCoord", "SetVertexColor", "SetAtlas",
    "SetBlendMode", "SetDesaturated", "SetRotation", "SetGradient", "SetHorizTile", "SetVertTile" }
local FRAME = { "CreateTexture", "CreateFontString", "RegisterEvent", "RegisterUnitEvent", "UnregisterEvent",
    "UnregisterAllEvents", "IsEventRegistered", "SetScript", "GetScript", "HookScript", "HasScript",
    "EnableMouse", "IsMouseEnabled", "EnableMouseWheel", "EnableKeyboard", "SetPropagateKeyboardInput",
    "GetPropagateKeyboardInput", "SetFrameStrata", "GetFrameStrata", "SetFrameLevel", "GetFrameLevel",
    "SetMovable", "IsMovable", "StartMoving", "StopMovingOrSizing", "RegisterForDrag", "SetClampedToScreen",
    "SetHitRectInsets", "SetAttribute", "GetAttribute", "SetID", "GetID", "GetChildren", "GetNumChildren",
    "Raise", "Lower", "SetToplevel", "IsMouseOver", "SetResizable", "SetFixedFrameStrata", "SetFixedFrameLevel" }
local GAMEPAD = { "EnableGamePadButton", "EnableGamePadStick", "SetPropagateGamePadInput" }
local BACKDROP = { "SetBackdrop", "SetBackdropColor", "SetBackdropBorderColor", "ApplyBackdrop", "GetBackdrop" }
local BUTTON = { "SetText", "GetText", "GetFontString", "SetFontString", "SetNormalTexture", "SetPushedTexture",
    "SetHighlightTexture", "SetDisabledTexture", "GetNormalTexture", "GetPushedTexture", "GetHighlightTexture",
    "RegisterForClicks", "Click", "Enable", "Disable", "IsEnabled", "SetEnabled", "SetNormalFontObject",
    "SetHighlightFontObject", "SetDisabledFontObject", "LockHighlight", "UnlockHighlight", "SetMotionScriptsWhileDisabled" }
local CHECKBUTTON = { "SetChecked", "GetChecked", "SetCheckedTexture", "SetDisabledCheckedTexture", "GetCheckedTexture" }
local SLIDER = { "SetOrientation", "SetMinMaxValues", "GetMinMaxValues", "SetValue", "GetValue", "SetValueStep",
    "GetValueStep", "SetThumbTexture", "GetThumbTexture", "SetObeyStepOnDrag", "Enable", "Disable", "IsEnabled",
    "SetEnabled", "SetStepsPerPage" }
local EDITBOX = { "SetText", "GetText", "SetFontObject", "SetFont", "SetAutoFocus", "SetFocus", "ClearFocus",
    "HasFocus", "SetMaxLetters", "SetNumeric", "SetTextInsets", "SetJustifyH", "SetTextColor", "HighlightText",
    "SetCursorPosition", "Enable", "Disable", "IsEnabled", "SetEnabled", "SetMultiLine", "Insert", "GetNumber" }
local SCROLL = { "SetScrollChild", "GetScrollChild", "SetVerticalScroll", "GetVerticalScroll",
    "GetVerticalScrollRange", "SetHorizontalScroll", "GetHorizontalScroll", "UpdateScrollChildRect" }
local MODEL = { "SetUnit", "GetModelFileID", "ClearModel", "SetDisplayInfo", "GetModelScale", "SetCamDistanceScale" }
local TOOLTIP = { "SetOwner", "AddLine", "AddDoubleLine", "ClearLines", "SetText", "NumLines" }

-- Methods that the client refuses on a protected frame during combat lockdown.
local RESTRICTED_ON_PROTECTED = set({ "Show", "Hide", "SetShown", "SetPoint", "ClearAllPoints", "SetAllPoints",
    "SetParent", "SetSize", "SetWidth", "SetHeight", "SetScale", "EnableMouse", "SetAttribute", "EnableKeyboard",
    "SetFrameStrata", "SetFrameLevel", "SetHitRectInsets", "Raise", "Lower", "EnableMouseWheel", "SetMovable",
    "StartMoving", "RegisterForClicks", "SetEnabled", "Enable", "Disable" })
-- Restricted in combat on ANY frame (modern clients).
local RESTRICTED_ALWAYS_MODERN = set({ "SetPropagateKeyboardInput" })

-- ---------------------------------------------------------------------
-- Events known to each client family
-- ---------------------------------------------------------------------
local COMMON_EVENTS = set({ "ADDON_LOADED", "VARIABLES_LOADED", "PLAYER_LOGIN", "PLAYER_LOGOUT",
    "PLAYER_ENTERING_WORLD", "PLAYER_REGEN_DISABLED", "PLAYER_REGEN_ENABLED", "PLAYER_DEAD", "PLAYER_ALIVE",
    "PLAYER_UNGHOST", "UPDATE_SHAPESHIFT_FORM", "UNIT_MODEL_CHANGED", "UNIT_AURA", "UNIT_ENTERING_VEHICLE",
    "UNIT_ENTERED_VEHICLE", "UNIT_SPELLCAST_START", "UNIT_SPELLCAST_STOP", "UNIT_SPELLCAST_FAILED",
    "UNIT_SPELLCAST_INTERRUPTED", "UNIT_SPELLCAST_SUCCEEDED", "UNIT_SPELLCAST_CHANNEL_START", "UNIT_SPELLCAST_CHANNEL_STOP",
    "CINEMATIC_START", "CINEMATIC_STOP", "PLAY_MOVIE", "UPDATE_POSSESS_BAR", "UPDATE_VEHICLE_ACTIONBAR",
    "UPDATE_OVERRIDE_ACTIONBAR", "VEHICLE_UPDATE", "VEHICLE_ANGLE_SHOW",
    "BARBER_SHOP_OPEN", "BARBER_SHOP_CLOSE", "UNIT_EXITING_VEHICLE", "UNIT_EXITED_VEHICLE", "LOADING_SCREEN_DISABLED",
    "PLAYER_CONTROL_GAINED", "PLAYER_CONTROL_LOST", "UNIT_THREAT_SITUATION_UPDATE", "UNIT_FLAGS",
    "GROUP_ROSTER_UPDATE", "RAID_ROSTER_UPDATE", "ENCOUNTER_START", "ENCOUNTER_END", "ZONE_CHANGED_NEW_AREA",
    "ZONE_CHANGED", "ZONE_CHANGED_INDOORS", "PLAYER_UPDATE_RESTING", "PLAYER_INTERACTION_MANAGER_FRAME_SHOW",
    "PLAYER_INTERACTION_MANAGER_FRAME_HIDE", "PLAYER_DIFFICULTY_CHANGED", "PLAYER_FLAGS_CHANGED", "CVAR_UPDATE",
    "DISPLAY_SIZE_CHANGED", "UI_SCALE_CHANGED", "ACTIVE_TALENT_GROUP_CHANGED", "PLAYER_MOUNT_DISPLAY_CHANGED",
    "PLAYER_SPECIALIZATION_CHANGED",
    -- The engines share these: every branch's API documentation lists them,
    -- whether or not that product has the system behind them (housing,
    -- skyriding, controllers).
    "PLAYER_CAN_GLIDE_CHANGED", "PLAYER_IS_GLIDING_CHANGED", "HOUSE_PLOT_ENTERED",
    "HOUSE_PLOT_EXITED", "HOUSE_EDITOR_MODE_CHANGED", "ACTIVE_PLAYER_SPECIALIZATION_CHANGED",
    "TRAIT_CONFIG_UPDATED", "GAME_PAD_ACTIVE_CHANGED", "GAME_PAD_CONNECTED", "GAME_PAD_DISCONNECTED",
    "GAME_PAD_CONFIGS_CHANGED" })
local MODERN_EVENTS = set({})

-- ---------------------------------------------------------------------
-- CVar table per flavour (client canonical spelling, default, flags)
-- ---------------------------------------------------------------------
local function BuildCVars(flavor)
    local modern = flavor.modern
    local ratioMax = modern and "2.6" or "4.0"
    local t = {
        cameraDistanceMaxZoomFactor = { default = modern and "1.9" or "4.0", max = tonumber(ratioMax), min = 0.1 },
        cameraZoomSpeed = { default = "20", min = 0.002778, max = 50 },
        cameraYawMoveSpeed = { default = "180" },
        cameraPitchMoveSpeed = { default = "90" },
        cameraView = { default = "1" },
        cameraIndirectVisibility = { default = "1" },
        cameraIndirectOffset = { default = "6" },
        occludedSilhouettePlayer = { default = "0" },
        test_cameraOverShoulder = { default = "0" },
        test_cameraDynamicPitch = { default = "0" },
        CameraKeepCharacterCentered = { default = modern and "1" or "0" },
        ShakeStrengthCamera = { default = "1" },
        ShakeStrengthUI = { default = "1" },
        -- Every branch's settings UI has these two (Accessibility, soft target).
        CameraReduceUnexpectedMovement = { default = "0" },
        -- Controller support is part of every engine.
        GamePadEnable = { default = "0" },
        GamePadCameraYawSpeed = { default = "1" },
        GamePadCameraPitchSpeed = { default = "1" },
        GamePadFaceMovementMaxAngle = { default = "0" },
        GamePadFaceMovementMaxAngleCombat = { default = "105" },
        SoftTargetIconGameObject = { default = "0" },
    }
    if modern then
        -- "Enable Gamepad UI": 0 = mouse and keyboard, 1 = gamepad
        -- (Enum.InputDeviceInterfaceType). Its name never mentions a gamepad.
        t.InputDeviceInterfaceStyle = { default = "0" }
        t.ResampleAlwaysSharpen = { default = "0" }
        t.DisableAdvancedFlyingFullScreenEffects = { default = "0" }
        t.DisableAdvancedFlyingVelocityVFX = { default = "0" }
    end
    if flavor.forever then
        t.volumeFog = { default = "1" }
        t.volumeFogInterior = { default = "1" }
        t.volumeFogLevel = { default = "2" }
        t.groundEffectDensity = { default = "16" }
        t.groundEffectDist = { default = "70" }
        t.groundEffectFade = { default = "70" }
        t.GamePadCursorPushCamera = { default = "1" }
        t.GamePadTankTurnSpeed = { default = "0" }
    end
    return t
end

-- =====================================================================
-- Emulator instance
-- =====================================================================
function Emu.New(opts)
    opts = opts or {}
    local flavorKey = opts.flavor or "retail"
    local flavor = assert(Emu.FLAVORS[flavorKey], "unknown flavor " .. tostring(flavorKey))
    if opts.client then -- another build of the same product: a PTR, another TOC
        local base = flavor
        flavor = setmetatable(opts.client, { __index = base })
    end
    local modern = flavor.modern and true or false
    local ratio = modern and 15 or 12.5
    local maxYards = modern and 39 or 50

    local sim = {
        flavorKey = flavorKey, flavor = flavor, modern = modern, ratio = ratio, maxYards = maxYards,
        now = 1000, frameTime = opts.frameTime or 1 / 60,
        errors = {}, blocked = {}, violations = {}, chat = {}, eventLog = {},
        cvarDelivery = opts.cvarDelivery or "sync",
        restricted = opts.restricted and true or false,
        writes = {}, -- CVar write log { name, value, internal }
    }

    -- -------------------------------------------------------------- env
    local env = {}
    sim.env = env
    for _, k in ipairs({ "assert", "error", "ipairs", "next", "pairs", "pcall", "rawequal", "rawget", "rawset",
        "select", "setmetatable", "getmetatable", "tonumber", "tostring", "type", "unpack", "xpcall",
        "string", "table", "math", "coroutine", "os", "loadstring", "setfenv", "getfenv", "collectgarbage" }) do
        env[k] = _G[k]
    end
    env._G = env
    env.math = setmetatable({}, { __index = math })
    env.string = setmetatable({}, { __index = string })
    env.table = setmetatable({}, { __index = table })
    env.strsplit = function(sep, s, limit)
        local out, pattern = {}, "([^" .. sep:gsub("%p", "%%%0") .. "]*)"
        for piece in (s .. sep):gmatch(pattern .. sep:gsub("%p", "%%%0")) do out[#out + 1] = piece end
        return unpack(out)
    end
    env.strtrim = function(s) return (s:gsub("^%s+", ""):gsub("%s+$", "")) end
    env.strlower, env.strupper, env.strfind, env.strmatch = string.lower, string.upper, string.find, string.match
    env.strsub, env.strlen, env.strrep, env.gsub, env.format = string.sub, string.len, string.rep, string.gsub, string.format
    env.tinsert, env.tremove, env.wipe = table.insert, table.remove, function(t) for k in pairs(t) do t[k] = nil end return t end
    env.floor, env.ceil, env.abs, env.max, env.min, env.sqrt = math.floor, math.ceil, math.abs, math.max, math.min, math.sqrt
    env.tContains = function(t, v) for _, x in ipairs(t) do if x == v then return true end end return false end
    env.CopyTable = function(src)
        local function copy(t) local o = {} for k, v in pairs(t) do o[k] = type(v) == "table" and copy(v) or v end return o end
        return copy(src)
    end
    env.Mixin = function(o, ...) for i = 1, select("#", ...) do for k, v in pairs((select(i, ...))) do o[k] = v end end return o end
    env.debugstack = function() return debug.traceback() end
    env.issecure = function() return false end
    env.securecall = function(fn, ...) if type(fn) == "string" then fn = env[fn] end return pcall(fn, ...) end
    env.securecallfunction = function(fn, ...) return fn(...) end -- every branch uses it

    local function RecordError(msg, where)
        sim.errors[#sim.errors + 1] = { msg = tostring(msg), where = where, trace = debug.traceback("", 2) }
    end
    sim.RecordError = RecordError
    env.geterrorhandler = function() return function(err) RecordError(err, "errorhandler") end end
    env.seterrorhandler = function() end
    env.print = function(...)
        local parts = {}
        for i = 1, select("#", ...) do parts[#parts + 1] = tostring((select(i, ...))) end
        local line = table.concat(parts, " ")
        sim.chat[#sim.chat + 1] = line
        if line:find("Error", 1, true) and line:find("|cffff0000", 1, true) then RecordError(line, "print") end
    end
    local function violation(kind, detail)
        sim.violations[#sim.violations + 1] = { kind = kind, detail = detail, trace = debug.traceback("", 3) }
    end
    sim.Violation = violation

    -- ------------------------------------------------------------ clock
    env.GetTime = function() return sim.now end
    env.GetFramerate = function() return 1 / sim.frameTime end
    env.time = function() return math.floor(sim.now) end
    env.date = os.date

    -- -------------------------------------------------------- combat
    sim.world = {
        inCombat = false, lockdown = false, mounted = false, mountID = nil, flying = false, falling = false,
        swimming = false, submerged = false, taxi = false, vehicle = false, indoors = false, resting = false,
        instance = nil, instanceType = "none", difficulty = 0, raid = false, party = false, members = {},
        afk = false, dead = false, ghost = false, auras = {}, form = 0, forms = {}, gliding = false,
        canGlide = false, glideSpeed = 0, warMode = false, pvpFlag = false, encounter = false, threat = 0,
        insideHouse = false, houseEditor = false, challenge = false, spec = 1,
    }
    local W = sim.world
    env.InCombatLockdown = function() return W.lockdown end

    -- ------------------------------------------------------------ frames
    sim.frames = {}
    local FrameMT = {}
    local methodsByType = {}
    local function methodSet(kind, template)
        local key = kind .. "|" .. tostring(template)
        if methodsByType[key] then return methodsByType[key] end
        local list = {}
        local function add(names) for _, n in ipairs(names) do list[n] = true end end
        if kind == "FontString" then add(REGION); add(FONTSTRING)
        elseif kind == "Texture" then add(REGION); add(TEXTURE)
        else
            add(REGION); add(FRAME)
            if modern or flavor.forever then add(GAMEPAD) end
            if kind == "Button" or kind == "CheckButton" then add(BUTTON) end
            if kind == "CheckButton" then add(CHECKBUTTON) end
            if kind == "Slider" then add(SLIDER) end
            if kind == "EditBox" then add(EDITBOX) end
            if kind == "ScrollFrame" then add(SCROLL) end
            if kind == "PlayerModel" or kind == "Model" then add(MODEL) end
            if kind == "GameTooltip" then add(TOOLTIP) end
            if template and template:find("BackdropTemplate", 1, true) then add(BACKDROP) end
        end
        methodsByType[key] = list
        return list
    end

    local function IsProtected(f)
        if f._explicitProtected then return true end
        for child in pairs(f._children) do
            if IsProtected(child) then return true end
        end
        return false
    end
    sim.IsProtected = IsProtected

    local function IsVisible(f)
        while f do
            if not f._shown then return false end
            f = f._parent
        end
        return true
    end

    local impl = {}
    function impl:GetName() return self._name end
    function impl:GetParent() return self._parent end
    function impl:IsShown() return self._shown end
    function impl:IsVisible() return IsVisible(self) end
    function impl:Show()
        local was = IsVisible(self)
        self._shown = true
        if not was and IsVisible(self) and self._scripts.OnShow then sim:Call(self._scripts.OnShow, self) end
    end
    function impl:Hide()
        local was = IsVisible(self)
        self._shown = false
        if was and self._scripts.OnHide then sim:Call(self._scripts.OnHide, self) end
    end
    function impl:SetShown(v) if v then self:Show() else self:Hide() end end
    function impl:SetParent(p)
        if self._parent then self._parent._children[self] = nil end
        self._parent = p
        if p then p._children[self] = true end
    end
    function impl:SetPoint(...) self._points[#self._points + 1] = { ... } end
    function impl:ClearAllPoints() self._points = {} end
    function impl:SetAllPoints(rel) self._points = { { "ALL", rel } } end
    function impl:GetPoint(i) local p = self._points[i or 1] if p then return unpack(p) end end
    function impl:GetNumPoints() return #self._points end
    function impl:SetSize(w, h) self._w, self._h = w, h end
    function impl:SetWidth(w) self._w = w end
    function impl:SetHeight(h) self._h = h end
    -- With sim.layout (diagnostics/layout.lua) geometry is real: anchors are
    -- resolved and text is measured. Without it every size is a constant.
    function impl:GetWidth() if sim.layout then return sim.layout:Width(self) end return self._w or 100 end
    function impl:GetHeight() if sim.layout then return sim.layout:Height(self) end return self._h or 100 end
    function impl:GetSize() return self:GetWidth(), self:GetHeight() end
    function impl:GetTop() if sim.layout then return -(sim.layout:Rect(self).t) end return 500 end
    function impl:GetBottom() if sim.layout then return -(sim.layout:Rect(self).b) end return 0 end
    function impl:GetLeft() return 0 end
    function impl:GetRight() return 500 end
    function impl:GetCenter() return 250, 250 end
    function impl:IsObjectType(t) return self._type == t end
    function impl:GetObjectType() return self._type end
    function impl:SetScale(s) self._scale = s end
    function impl:GetScale() return self._scale or 1 end
    function impl:GetEffectiveScale() return self._scale or 1 end
    function impl:IsProtected() return IsProtected(self), self._explicitProtected or false end
    function impl:IsForbidden() return false end
    function impl:GetStringHeight() if sim.layout then return sim.layout:TextHeight(self) end return 14 end
    function impl:GetStringWidth() return 50 end
    function impl:SetText(t)
        local old = self._text
        self._text = t
        -- EditBox:SetText fires OnTextChanged(userInput = false), as in the client.
        if self._type == "EditBox" and old ~= t and self._scripts.OnTextChanged then
            sim:Call(self._scripts.OnTextChanged, self, false)
        end
    end
    function impl:GetText() return self._text or "" end
    function impl:CreateTexture(name, layer, _, sublevel)
        local r = sim:NewRegion("Texture", name, self)
        r._sublevel = sublevel or 0
        r._layer = layer or "ARTWORK"
        return r
    end
    function impl:CreateFontString(name, layer)
        local r = sim:NewRegion("FontString", name, self)
        r._layer = layer or "ARTWORK"
        return r
    end
    function impl:RegisterEvent(e)
        if type(e) ~= "string" or not (COMMON_EVENTS[e] or (modern and MODERN_EVENTS[e])) then
            error(("Frame:RegisterEvent(): Attempt to register unknown event \"%s\""):format(tostring(e)), 2)
        end
        if not self._events[e] then self._eventOrder[#self._eventOrder + 1] = e end
        self._events[e] = true
    end
    function impl:RegisterUnitEvent(e, ...)
        self:RegisterEvent(e)
        local units = { ... }
        self._events[e] = #units > 0 and set(units) or true
    end
    function impl:UnregisterEvent(e) self._events[e] = nil end
    function impl:UnregisterAllEvents() self._events = {} end
    function impl:IsEventRegistered(e) return self._events[e] ~= nil end
    function impl:SetScript(k, fn) self._scripts[k] = fn end
    function impl:GetScript(k) return self._scripts[k] end
    function impl:HookScript(k, fn)
        local old = self._scripts[k]
        self._scripts[k] = function(...) if old then old(...) end fn(...) end
    end
    function impl:HasScript() return true end
    function impl:EnableMouse(v) self._mouse = v end
    function impl:IsMouseEnabled() return self._mouse end
    function impl:SetPropagateKeyboardInput(v) self._propagate = v end
    function impl:GetPropagateKeyboardInput() return self._propagate end
    function impl:SetFrameStrata(s) self._strata = s end
    function impl:GetFrameStrata() return self._strata or "MEDIUM" end
    function impl:SetFrameLevel(l) self._level = l end
    function impl:GetFrameLevel() return self._level or 1 end
    function impl:SetAttribute(k, v) self._attrs[k] = v end
    function impl:GetAttribute(k) return self._attrs[k] end
    function impl:GetChildren() local out = {} for c in pairs(self._children) do out[#out + 1] = c end return unpack(out) end
    function impl:GetNumChildren() local n = 0 for _ in pairs(self._children) do n = n + 1 end return n end
    function impl:SetChecked(v) self._checked = v and true or false end
    function impl:GetChecked() return self._checked end
    function impl:SetMinMaxValues(a, b) self._min, self._max = a, b end
    function impl:GetMinMaxValues() return self._min or 0, self._max or 1 end
    function impl:SetValue(v)
        self._value = v
        if self._scripts.OnValueChanged then sim:Call(self._scripts.OnValueChanged, self, v, false) end
    end
    function impl:GetValue() return self._value or 0 end
    function impl:IsEnabled() return self._enabled ~= false end
    function impl:Enable() self._enabled = true end
    function impl:Disable() self._enabled = false end
    function impl:SetEnabled(v) self._enabled = v and true or false end
    function impl:SetScrollChild(c) self._scrollChild = c end
    function impl:GetScrollChild() return self._scrollChild end
    function impl:SetVerticalScroll(v)
        self._vscroll = v
        if self._scripts.OnVerticalScroll then sim:Call(self._scripts.OnVerticalScroll, self, v) end
    end
    function impl:GetVerticalScroll() return self._vscroll or 0 end
    function impl:GetVerticalScrollRange()
        if sim.layout and self._scrollChild then return math.max(0, self._scrollChild:GetHeight() - self:GetHeight()) end
        return 2000
    end
    function impl:HasFocus() return self._focus end
    function impl:SetFocus() self._focus = true end
    function impl:ClearFocus() self._focus = false end
    function impl:GetNumber() return tonumber(self._text) or 0 end
    function impl:GetFontString() return self._fs end
    function impl:GetModelFileID() return self._modelFile end
    function impl:SetUnit() self._modelFile = 12345 end
    function impl:Click(button)
        if self._scripts.OnClick then sim:Call(self._scripts.OnClick, self, button or "LeftButton", false) end
    end
    function impl:NumLines() return 0 end

    local function noop() end

    FrameMT.__index = function(self, key)
        local methods = rawget(self, "_methods")
        if methods and methods[key] then
            -- Methods without behaviour here still leave their arguments behind
            -- (colours, fonts, justification) for the layout and the renderer.
            local fn = impl[key] or function(obj, ...) obj._args[key] = { ... } end
            return function(obj, ...)
                if obj ~= self then
                    violation("widget-call", ("%s:%s called with a foreign self"):format(self._type, key))
                end
                if W.lockdown then
                    if RESTRICTED_ALWAYS_MODERN[key] and modern then
                        sim.blocked[#sim.blocked + 1] = { call = self._type .. ":" .. key, frame = self._name, trace = debug.traceback("", 2) }
                        return
                    end
                    if RESTRICTED_ON_PROTECTED[key] and IsProtected(self) then
                        sim.blocked[#sim.blocked + 1] = { call = self._type .. ":" .. key, frame = self._name or "<anon>",
                            trace = debug.traceback("", 2) }
                        return
                    end
                end
                return fn(obj, ...)
            end
        end
        return nil
    end
    sim.FrameMT = FrameMT

    -- Field writes on widgets are allowed (addons hang data off frames), but
    -- reading a method name that does not exist must fail loudly. Fields are
    -- stored raw; method lookups go through __index above. To catch calls of
    -- unknown methods we wrap: an unknown method resolves to nil and the call
    -- raises "attempt to call method", which is recorded by the caller.
    local regionSeq = 0
    function sim:NewRegion(kind, name, parent, template)
        regionSeq = regionSeq + 1
        local obj = setmetatable({
            _seq = regionSeq, _args = {},
            _type = kind, _name = name, _parent = nil, _children = {}, _shown = kind ~= "Frame" or true,
            _points = {}, _scripts = {}, _events = {}, _eventOrder = {}, _attrs = {},
            _methods = methodSet(kind, template), _template = template,
        }, FrameMT)
        obj._shown = true
        if parent then
            obj._parent = parent
            parent._children[obj] = true
        end
        if template and template:find("SecureActionButtonTemplate", 1, true) then
            obj._explicitProtected = true
        end
        if kind == "Button" or kind == "CheckButton" then
            obj._fs = sim:NewRegion("FontString", nil, obj)
        end
        if name then env[name] = obj end
        -- Where the addon created it (for anonymous frames in reports).
        for level = 3, 6 do
            local info = debug.getinfo(level, "Sl")
            if info and info.short_src and not info.short_src:find("emu.lua", 1, true) then
                obj._origin = (info.short_src:match("[^/]+$") or info.short_src) .. ":" .. tostring(info.currentline)
                break
            end
        end
        if kind ~= "Texture" and kind ~= "FontString" then sim.frames[#sim.frames + 1] = obj end
        return obj
    end

    local KNOWN_FRAME_TYPES = set({ "Frame", "Button", "CheckButton", "Slider", "EditBox", "ScrollFrame",
        "PlayerModel", "Model", "GameTooltip", "StatusBar", "Cooldown" })
    env.CreateFrame = function(kind, name, parent, template)
        if not KNOWN_FRAME_TYPES[kind] then error("CreateFrame: unknown frame type " .. tostring(kind), 2) end
        if template and template:find("SecureActionButtonTemplate", 1, true) and W.lockdown then
            -- Creating protected frames is allowed in combat, but they cannot be
            -- placed or shown; record it so scenarios can see the attempt.
            violation("secure-create-in-combat", tostring(name))
        end
        if template and not (template:find("BackdropTemplate", 1, true) or template:find("SecureActionButtonTemplate", 1, true)
            or template:find("UICheckButtonTemplate", 1, true) or template:find("GameTooltipTemplate", 1, true)) then
            violation("unknown-template", template)
        end
        if template and template:find("BackdropTemplate", 1, true) and not modern and flavorKey ~= "era"
            and flavorKey ~= "tbc" and flavorKey ~= "titan" and flavorKey ~= "mists" then
            violation("template-unavailable", template)
        end
        return sim:NewRegion(kind, name, parent, template)
    end
    env.BackdropTemplateMixin = {}

    -- UIParent always has protected descendants (action bars), WorldFrame too.
    env.UIParent = sim:NewRegion("Frame", "UIParent", nil)
    env.WorldFrame = sim:NewRegion("Frame", "WorldFrame", nil)
    local bars = sim:NewRegion("Frame", "MainActionBar", env.UIParent)
    bars._explicitProtected = true
    env.Minimap = sim:NewRegion("Frame", "Minimap", env.UIParent)
    env.GameTooltip = sim:NewRegion("GameTooltip", "GameTooltip", env.UIParent)
    env.GameTooltip:Hide()
    env.DEFAULT_CHAT_FRAME = { AddMessage = function(_, msg) env.print(msg) end }
    env.UISpecialFrames = {}
    env.SlashCmdList = {}
    env.GameFontNormal, env.GameFontHighlight, env.GameFontHighlightSmall, env.GameFontNormalLarge = {}, {}, {}, {}
    env.GameFontNormalMed3, env.GameFontNormalLarge2, env.GameFontNormalHuge, env.GameFontNormalHuge2 = {}, {}, {}, {}
    env.GameFontDisable, env.GameFontNormalSmall, env.ChatFontNormal = {}, {}, {}
    -- Shown popups by name. The client raises the experimental-camera warning
    -- whenever a test_* CVar is turned on; its Disable button resets them all.
    sim.popups = {}
    env.StaticPopup_Show = function(which) if which then sim.popups[which] = true end end
    env.StaticPopup_Hide = function(which) if which then sim.popups[which] = nil end end
    env.IsShiftKeyDown = function() return false end

    -- --------------------------------------------------------- hooks
    env.hooksecurefunc = function(a, b, c)
        local tbl, name, hook = env, a, b
        if type(a) == "table" then tbl, name, hook = a, b, c end
        local orig = tbl[name]
        if type(orig) ~= "function" then error("hooksecurefunc(): " .. tostring(name) .. " is not a function", 2) end
        tbl[name] = function(...)
            local r = { orig(...) }
            hook(...)
            return unpack(r)
        end
    end

    -- ------------------------------------------------------------- CVars
    local cvars = BuildCVars(flavor)
    sim.cvars = cvars
    local cvarIndex = {}
    for name, spec in pairs(cvars) do
        spec.name = name
        spec.value = spec.value or spec.default
        cvarIndex[name:lower()] = spec
    end
    if opts.cvars then
        for k, v in pairs(opts.cvars) do
            local spec = cvarIndex[k:lower()]
            if spec then spec.value = tostring(v) end
        end
    end
    -- CVars that refuse writes during combat lockdown. None of the camera CVars
    -- the addon writes are restricted on live clients; the mechanism stays so a
    -- scenario can mark one as restricted.
    sim.secureCVars = {}
    local deferredCVarEvents = {}
    local function fmtValue(v)
        if type(v) == "boolean" then return v and "1" or "0" end
        local n = tonumber(v)
        if n then
            if n == math.floor(n) and math.abs(n) < 1e15 then return string.format("%d", n) end
            return string.format("%.6g", n)
        end
        return tostring(v)
    end
    local function GetCVarRaw(name)
        if IsSecretObj(name) then error("attempted to use a secret value", 2) end
        local spec = type(name) == "string" and cvarIndex[name:lower()]
        -- A temporary value hides the saved one until it is removed.
        return spec and (spec.temp or spec.value) or nil
    end
    local function SetCVarRaw(name, value, internalSource)
        if type(name) ~= "string" then error("SetCVar: bad name", 2) end
        local spec = cvarIndex[name:lower()]
        if not spec then return false end
        if W.lockdown and sim.secureCVars[spec.name] then
            sim.blocked[#sim.blocked + 1] = { call = "SetCVar(" .. spec.name .. ")", trace = debug.traceback("", 2), soft = true }
            return false
        end
        local str = fmtValue(value)
        local n = tonumber(str)
        if n and spec.min and n < spec.min - 1e-9 then return false end
        if n and spec.max and n > spec.max + 1e-9 then str = fmtValue(spec.max) end
        local old = spec.value
        spec.value = str
        sim.writes[#sim.writes + 1] = { name = spec.name, value = str, at = sim.now }
        if spec.name == "cameraDistanceMaxZoomFactor" then sim:ClampZoomToCap() end
        if old ~= str and spec.name:sub(1, 5) == "test_" and str ~= spec.default then
            env.StaticPopup_Show("EXPERIMENTAL_CVAR_WARNING")
        end
        if spec.name == "InputDeviceInterfaceStyle" and sim.cvarsLoaded then sim:ApplyInterfaceStyle() end
        if old ~= str and not spec.temp then
            if sim.cvarDelivery == "sync" then
                sim:Fire("CVAR_UPDATE", spec.name, str)
            else
                deferredCVarEvents[#deferredCVarEvents + 1] = { spec.name, str }
            end
        end
        return true
    end
    sim.SetCVarRaw = SetCVarRaw
    env.GetCVar = function(name) return GetCVarRaw(name) end
    env.SetCVar = function(name, value) SetCVarRaw(name, value) end
    env.GetCVarDefault = function(name) local s = cvarIndex[tostring(name):lower()] return s and s.default end
    env.C_CVar = {
        GetCVar = function(name) return GetCVarRaw(name) end,
        SetCVar = function(name, value) return SetCVarRaw(name, value) end,
        GetCVarDefault = env.GetCVarDefault,
        GetCVarInfo = function(name)
            local s = cvarIndex[tostring(name):lower()]
            if not s then return nil end
            return s.value, s.default, false, false, false, sim.secureCVars[s.name] or false, false
        end,
    }
    if modern then
        env.C_CVar.AreCVarsLoaded = function() return sim.cvarsLoaded end
        local function setTemp(name, value)
            local spec = cvarIndex[name:lower()]
            if not spec then return false end
            local old = spec.temp or spec.value
            spec.temp = value ~= nil and fmtValue(value) or nil
            local new = spec.temp or spec.value
            if old ~= new then
                if sim.cvarDelivery == "sync" then sim:Fire("CVAR_UPDATE", spec.name, new)
                else deferredCVarEvents[#deferredCVarEvents + 1] = { spec.name, new } end
            end
            return true
        end
        env.C_CVar.SetTempCVar = function(name, value) return setTemp(name, value) end
        env.C_CVar.RemoveTempCVar = function(name) return setTemp(name, nil) end
    end
    -- Blizzard_Gamepad/Core.lua: the gamepad interface pins these with
    -- temporary values, which a plain SetCVar does not replace.
    function sim:ApplyInterfaceStyle()
        if not modern then return end
        local pad = cvarIndex.inputdeviceinterfacestyle.value == "1"
        env.C_CVar.SetTempCVar("CameraReduceUnexpectedMovement", pad and "0" or nil)
        env.C_CVar.SetTempCVar("CameraKeepCharacterCentered", pad and "1" or nil)
    end
    sim.cvarsLoaded = false
    function sim:GetCVarNumber(name) return tonumber(GetCVarRaw(name)) end
    -- A change made by the player or another addon (not via the addon).
    function sim:ExternalSetCVar(name, value)
        return env.C_CVar.SetCVar(name, value)
    end

    -- ------------------------------------------------------------ camera
    local cam = { zoom = opts.zoom or 15, nativeTarget = nil, moveIn = 0, moveOut = 0, yaw = 0, views = {} }
    sim.camera = cam
    function sim:CapYards() return (tonumber(GetCVarRaw("cameraDistanceMaxZoomFactor")) or 1.9) * ratio end
    function sim:ClampZoomToCap()
        local cap = self:CapYards()
        if cam.zoom > cap then cam.zoom = cap end
        if cam.nativeTarget and cam.nativeTarget > cap then cam.nativeTarget = cap end
    end
    function sim:Zoom() return cam.zoom end
    env.GetCameraZoom = function() return cam.zoom end
    local function zoomSpeed() return tonumber(GetCVarRaw("cameraZoomSpeed")) or 20 end
    local function nativeStep(dir, n)
        n = tonumber(n) or 1
        local base = cam.nativeTarget or cam.zoom
        if cam.nativeTarget and ((dir > 0) ~= (cam.nativeTarget > cam.zoom)) then base = cam.zoom end
        cam.nativeTarget = math.max(0, math.min(sim:CapYards(), base + dir * n))
        cam.lastNativeAt = sim.now
    end
    env.CameraZoomIn = function(n) nativeStep(-1, n) end
    env.CameraZoomOut = function(n) nativeStep(1, n) end
    env.MoveViewInStart = function(s) cam.moveIn = tonumber(s) or 1; cam.moveOut = 0; cam.nativeTarget = nil end
    env.MoveViewOutStart = function(s) cam.moveOut = tonumber(s) or 1; cam.moveIn = 0; cam.nativeTarget = nil end
    env.MoveViewInStop = function() cam.moveIn = 0 end
    env.MoveViewOutStop = function() cam.moveOut = 0 end
    env.MoveViewLeftStart = function(s) cam.yaw = -(tonumber(s) or 1) end
    env.MoveViewRightStart = function(s) cam.yaw = tonumber(s) or 1 end
    env.MoveViewLeftStop = function() cam.yaw = 0 end
    env.MoveViewRightStop = function() cam.yaw = 0 end
    env.MoveViewUpStart, env.MoveViewDownStart, env.MoveViewUpStop, env.MoveViewDownStop = noop, noop, noop, noop
    env.SetView = function(v) local z = cam.views[v] if z then cam.zoom = math.min(z, sim:CapYards()) end cam.nativeTarget = nil end
    env.ResetView = function() end
    env.SaveView = function(v) cam.views[v] = cam.zoom end
    local function advanceCamera(dt)
        local speed = zoomSpeed()
        local cap = sim:CapYards()
        if cam.moveOut > 0 then cam.zoom = math.min(cap, cam.zoom + cam.moveOut * speed * dt) end
        if cam.moveIn > 0 then cam.zoom = math.max(0, cam.zoom - cam.moveIn * speed * dt) end
        if cam.nativeTarget then
            local d = cam.nativeTarget - cam.zoom
            local step = speed * dt
            if math.abs(d) <= step then cam.zoom = cam.nativeTarget; cam.nativeTarget = nil
            else cam.zoom = cam.zoom + (d > 0 and step or -step) end
        end
        if cam.zoom > cap then cam.zoom = cap end
    end

    -- ----------------------------------------------------- world APIs
    local function S(v) -- secret wrapper in restricted mode
        if sim.restricted then return Secret(v) end
        return v
    end
    local function memberFor(unit)
        if type(unit) ~= "string" then return nil end
        local idx = tonumber(unit:match("^party(%d+)$") or unit:match("^raid(%d+)$"))
        if not idx then return nil end
        if unit:match("^raid") then
            if not W.raid then return nil end
            if idx == (W.playerRaidIndex or 1) then return "player" end
            return W.members[idx]
        end
        if not W.party and not W.raid then return nil end
        return W.members[idx]
    end
    env.UnitExists = function(u)
        if u == "player" then return true end
        if u == "npc" then return sim.npcUnitExists and sim.npcUnitExists() or false end
        return memberFor(u) ~= nil
    end
    env.UnitAffectingCombat = function(u)
        if u == "player" then return W.inCombat end
        local m = memberFor(u)
        if m == "player" then return W.inCombat end
        return S(m and m.combat or false)
    end
    env.UnitIsUnit = function(a, b)
        if a == b then return true end
        if b == "player" and memberFor(a) == "player" then return S(true) end
        return S(false)
    end
    env.UnitInRange = function(u)
        local m = memberFor(u)
        if not m or m == "player" then return false, false end
        return S(m.inRange ~= false), S(true)
    end
    env.UnitThreatSituation = function(u) if u == "player" then return S(W.threat) end return nil end
    env.UnitIsDeadOrGhost = function() return W.dead or W.ghost end
    env.UnitIsDead = function() return W.dead end
    env.UnitIsGhost = function() return W.ghost end
    env.UnitIsAFK = function() return W.afk end
    env.UnitInVehicle = function() return W.vehicle end
    env.UnitOnTaxi = function() return W.taxi end
    -- ------------------------------------------------ spell casts
    -- W.cast = { spellID, name, startMs, endMs } while casting;
    -- W.channel = { spellID, name, startMs, endMs } while channelling.
    -- On restricted clients W.secretCasts makes the cast data secret.
    local SPELL_NAMES = { [7620] = "Fishing", [131474] = "Fishing", [131476] = "Fishing", [8690] = "Hearthstone" }
    local function castValue(v)
        if sim.restricted and W.secretCasts and v ~= nil then return Secret(v) end
        return v
    end
    env.UnitCastingInfo = function(u)
        local c = u == "player" and W.cast
        if not c then return nil end
        return castValue(c.name), castValue(c.name), 136243, castValue(c.startMs), castValue(c.endMs),
            false, "Cast-1", false, castValue(c.spellID), nil, 0
    end
    env.UnitChannelInfo = function(u)
        local c = u == "player" and W.channel
        if not c then return nil end
        return castValue(c.name), castValue(c.name), 136245, castValue(c.startMs), castValue(c.endMs),
            false, false, castValue(c.spellID), false, 0, nil
    end
    env.GetSpellInfo = function(id) local n = SPELL_NAMES[id] return n, nil, 136243, 0, 0, 0, id end
    if modern then
        env.C_Spell = env.C_Spell or {}
        env.C_Spell.GetSpellName = function(id) return SPELL_NAMES[id] end
    end
    -- Start a cast of `seconds`; it ends by itself (SUCCEEDED + STOP) unless
    -- interrupted. o.event = false: the client does not report the end.
    function sim:CastSpell(spellID, seconds, o)
        o = o or {}
        local now = math.floor(self.now * 1000)
        W.cast = { spellID = spellID, name = o.name or SPELL_NAMES[spellID] or ("Spell" .. spellID),
            startMs = now, endMs = now + math.floor(seconds * 1000) }
        local cast = W.cast
        self:Fire("UNIT_SPELLCAST_START", "player", "Cast-1", spellID)
        self:After(seconds, function()
            if W.cast ~= cast then return end
            W.cast = nil
            if o.endEvent == false then return end
            self:Fire("UNIT_SPELLCAST_SUCCEEDED", "player", "Cast-1", spellID)
            self:Fire("UNIT_SPELLCAST_STOP", "player", "Cast-1", spellID)
        end)
    end
    function sim:InterruptCast()
        local c = W.cast
        if not c then return end
        W.cast = nil
        self:Fire("UNIT_SPELLCAST_INTERRUPTED", "player", "Cast-1", c.spellID)
        self:Fire("UNIT_SPELLCAST_STOP", "player", "Cast-1", c.spellID)
    end
    -- Fishing: a channel of up to 21 s that ends with CHANNEL_STOP (a bite or
    -- the player stopping it). o.event = false: no CHANNEL_STOP.
    function sim:StartChannel(spellID, seconds, o)
        o = o or {}
        local now = math.floor(self.now * 1000)
        W.channel = { spellID = spellID, name = o.name or SPELL_NAMES[spellID] or ("Spell" .. spellID),
            startMs = now, endMs = now + math.floor((seconds or 21) * 1000) }
        self:Fire("UNIT_SPELLCAST_CHANNEL_START", "player", "Cast-2", spellID)
    end
    function sim:StopChannel(o)
        o = o or {}
        local c = W.channel
        if not c then return end
        W.channel = nil
        if o.event ~= false then self:Fire("UNIT_SPELLCAST_CHANNEL_STOP", "player", "Cast-2", c.spellID) end
    end
    env.UnitIsPVP = function() return S(W.pvpFlag) end
    env.UnitName = function() return "Tester" end
    env.UnitGUID = function(u)
        if u == "npc" then
            if not (W.npcID and sim.npcUnitExists and sim.npcUnitExists()) then return nil end
            local guid = "Creature-0-1-0-1-" .. W.npcID .. "-0000000001"
            if sim.restricted and W.secretNpcGUID then return Secret(guid) end
            return guid
        end
        return "Player-1-0001"
    end
    env.UnitClass = function() return "Druid", "DRUID", 11 end
    env.UnitRace = function() return "Night Elf", "NightElf", 4 end
    env.UnitSex = function() return 3 end
    env.GetRealmName = function() return "Realm" end
    -- Only the bundled AceDB-3.0 reads these (a packaged copy can be tested).
    env.UnitNameUnmodified = env.UnitName
    env.UnitFactionGroup = function() return "Alliance", "Alliance" end
    env.strlenutf8 = function(s) return #s end
    env.GetLocale = function() return opts.locale or "enUS" end
    env.GetBuildInfo = function() return flavor.version, tostring(flavor.build), "Dec 1 2026", flavor.interface end
    env.WOW_PROJECT_ID = flavor.project
    env.WOW_PROJECT_MAINLINE = 1
    -- Blizzard_ProjectConstants/Camelot/ProjectConstants.lua, Forever only.
    if flavor.forever then env.WOW_PROJECT_CAMELOT = 18 end
    env.IsMounted = function() return W.mounted end
    env.IsFlying = function() return W.flying end
    env.IsFalling = function() return W.falling end
    env.IsSwimming = function() return W.swimming end
    env.IsSubmerged = function() return W.submerged end
    env.IsIndoors = function() return W.indoors end
    env.IsResting = function() return W.resting end
    env.IsInInstance = function() return W.instanceType ~= "none", W.instanceType end
    env.GetInstanceInfo = function() return "Zone", W.instanceType, W.difficulty end
    env.IsInRaid = function() return W.raid end
    env.IsInGroup = function() return W.raid or W.party end
    env.GetNumGroupMembers = function()
        if W.raid then return #W.members end
        if W.party then return #W.members + 1 end
        return 0
    end
    env.GetNumSubgroupMembers = function() if W.party then return #W.members end return 0 end
    env.IsEncounterInProgress = function() return W.encounter end
    env.GetShapeshiftForm = function() return W.form end
    env.GetShapeshiftFormInfo = function(i)
        local spellID = W.forms[i]
        if not spellID then return nil end
        -- (texture, isActive, isCastable, spellID) on every current client:
        -- StanceBar.lua reads it so on Era, Mists and Retail alike.
        return 132144, i == W.form, true, spellID
    end
    env.GetShapeshiftFormID = function() return W.form > 0 and W.form or nil end
    -- Profession windows (load on demand). Closing one ends its queue:
    -- TradeSkillFrame_OnHide calls CloseTradeSkill on every Classic client.
    W.crafting = 0
    local professionFrames = modern and { "ProfessionsFrame" } or { "TradeSkillFrame", "CraftFrame" }
    function sim:OpenProfession(name, queue)
        name = name or professionFrames[1]
        if not env[name] then
            sim:NewRegion("Frame", name, env.UIParent)
            env[name]:Hide()
            env[name]:SetScript("OnHide", function() W.crafting = 0 end)
        end
        env[name]:Show()
        W.crafting = queue or 0
    end
    env.CloseAllWindows = function()
        local closed = false
        for _, name in ipairs(professionFrames) do
            if env[name] and env[name]:IsShown() then env[name]:Hide(); closed = true end
        end
        return closed
    end
    if modern then
        env.C_TradeSkillUI = { GetRemainingRecasts = function() return W.crafting end }
    else
        env.GetTradeskillRepeatCount = function() return math.max(1, W.crafting) end
    end
    env.GetCurrentRegion = function() return 3 end
    env.GetCurrentRegionName = function() return "EU" end
    env.Enum = { PlayerInteractionType = { None = 0, TradePartner = 1, Item = 2, Gossip = 3, QuestGiver = 4,
        Merchant = 5, TaxiNode = 6, Trainer = 7, Banker = 8, AlliedRaceDetailsGiver = 9, GuildBanker = 10,
        Registrar = 11, Vendor = 12, PetitionVendor = 13, GuildTabardVendor = 14, TalentMaster = 15,
        SpecializationMaster = 16, MailInfo = 17, SpiritHealer = 18, AreaSpiritHealer = 19, Binder = 20,
        Auctioneer = 21, StableMaster = 22, BattleMaster = 23, Transmogrifier = 24, LFGDungeon = 25,
        VoidStorageBanker = 26, BlackMarketAuctioneer = 27, Barber = 31, CharacterBanker = 67, AccountBanker = 68 } }

    local function auraTable(id) return { spellId = id, name = "Aura" .. id } end
    env.C_UnitAuras = {
        GetAuraDataByIndex = function(unit, i)
            local ids = {}
            for id in pairs(W.auras) do ids[#ids + 1] = id end
            table.sort(ids)
            local id = ids[i]
            if not id then return nil end
            return auraTable(id)
        end,
    }
    if modern or flavorKey == "mists" then
        env.C_UnitAuras.GetPlayerAuraBySpellID = function(id)
            if W.auras[id] then
                if sim.restricted and W.secretAuras then return Secret(auraTable(id)) end
                return auraTable(id)
            end
            return nil
        end
    end
    if not modern then
        env.UnitBuff = function(unit, i)
            local ids = {}
            for id in pairs(W.auras) do ids[#ids + 1] = id end
            table.sort(ids)
            local id = ids[i]
            if not id then return nil end
            return "Aura" .. id, 0, 0, nil, 0, 0, nil, false, false, id
        end
    end
    if flavorKey ~= "era" then
        env.C_MountJournal = {
            GetMountIDs = function() return { 1, 2, 3 } end,
            GetMountInfoByID = function(id) return "Mount" .. id, 1000 + id, 0, W.mounted and W.mountID == id end,
            GetMountInfoExtraByID = function(id) return 1, "", "", false, id == 2 and 424 or 230 end,
        }
    end
    if modern then
        env.C_PlayerInfo = { GetGlidingInfo = function() return W.gliding, W.canGlide, W.glideSpeed end }
        env.C_PvP = { IsWarModeActive = function() return W.warMode end }
        env.C_ChallengeMode = { IsChallengeModeActive = function() return W.challenge end }
        env.C_SpecializationInfo = {
            GetActiveSpecGroup = function() return W.spec end,
            GetSpecialization = function() return W.spec end,
            GetNumSpecializations = function() return 3 end,
            GetSpecializationInfo = function(i) return 100 + i, "Spec" .. i end,
        }
        env.C_QuestLog = { GetNumQuestWatches = function() return 0 end,
            GetQuestIDForQuestWatchIndex = function() return nil end, RemoveQuestWatch = function() end }
        env.C_GamePad = { IsEnabled = function() return false end, GetActiveDeviceID = function() return nil end }
        env.ConsoleGetAllCommands = function()
            local out = {}
            for _, spec in pairs(cvars) do out[#out + 1] = { command = spec.name, commandType = 0 } end
            return out
        end
    else
        env.GetActiveTalentGroup = function() return W.spec end
        -- Classic UIs call both; the C_ version is what Forever relies on.
        env.C_SpecializationInfo = { GetActiveSpecGroup = function() return W.spec end }
        env.GetNumQuestWatches = function() return 0 end
        env.GetQuestIndexForWatch = function() return nil end
        env.RemoveQuestWatch = function() end
        if flavorKey == "mists" then
            env.GetSpecialization = function() return W.spec end
            env.GetNumSpecializations = function() return 3 end
            env.GetSpecializationInfo = function(i) return 100 + i, "Spec" .. i end
        end
    end
    -- Every engine has the housing API (Classic documents it, Forever's
    -- minimap calls it); only Retail loads the housing UI, so elsewhere a
    -- test that sets insideHouse checks the addon ignores it.
    env.C_Housing = { IsInsideHouse = function() return W.insideHouse end }
    env.C_HouseEditor = { IsHouseEditorActive = function() return W.houseEditor end }
    -- Changing specialization / talent group, with the events each client
    -- really sends. how = "group" (dual spec swap) or "spec" (another
    -- specialization in the same group: Retail and Mists only).
    function sim:ChangeSpec(slot, how)
        W.spec = slot
        if how == "spec" then
            if modern then self:Fire("ACTIVE_PLAYER_SPECIALIZATION_CHANGED") end
            self:Fire("PLAYER_SPECIALIZATION_CHANGED", "player")
            return
        end
        self:Fire("ACTIVE_TALENT_GROUP_CHANGED", slot, slot == 1 and 2 or 1)
        if modern then self:Fire("ACTIVE_PLAYER_SPECIALIZATION_CHANGED") end
        if modern or flavorKey == "mists" then self:Fire("PLAYER_SPECIALIZATION_CHANGED", "player") end
    end
    env.C_AddOns = { GetAddOnMetadata = function(_, key) if key == "Version" then return "vTest" end end }
    if modern then
        env.issecretvalue = function(v) return IsSecretObj(v) end
        env.canaccessvalue = function(v) return not IsSecretObj(v) end
        env.canaccesstable = function(v) return not IsSecretObj(v) end
    end

    -- Settings panel (modern clients and current Classic share it)
    -- Blizzard_SettingsDefinitions_Shared/Gamepad.lua (Retail and Forever)
    -- registers its camera sliders as proxy settings under their own names.
    local registeredSettings = modern and {
        PROXY_GAMEPAD_CAMERA_YAW_SPEED = {}, PROXY_GAMEPAD_CAMERA_PITCH_SPEED = {},
        PROXY_GAMEPAD_TURN_WITH_CAMERA = {}, PROXY_GAMEPAD_FACE_MOVEMENT_MAX_ANGLE = {},
        PROXY_GAMEPAD_FACE_MOVEMENT_MAX_ANGLE_COMBAT = {}, GAMEPAD_INTERFACE_TOGGLE = {},
    } or {}
    if opts.noGamepadSettings then registeredSettings = {} end
    env.Settings = {
        GetSetting = function(variable) return registeredSettings[variable] end,
        -- The client re-parents a canvas panel into SettingsPanel's container
        -- when it is displayed, so anything protected inside it makes
        -- Blizzard's own SettingsPanel protected too.
        RegisterCanvasLayoutCategory = function(panel, name)
            sim.canvasPanel = panel
            return { panel = panel, name = name, ID = 1, GetID = function() return 1 end }
        end,
        RegisterAddOnCategory = function() end,
        OpenToCategory = function()
            local panel = sim.canvasPanel
            if panel then
                panel:SetParent(env.SettingsPanel)
                env.SettingsPanel:Show()
                panel:Show()
            end
        end,
    }
    env.SettingsPanel = sim:NewRegion("Frame", "SettingsPanel", env.UIParent)
    env.SettingsPanel:Hide()

    -- ------------------------------------------------------------ timers
    sim.timers = {}
    local timerSeq = 0
    local function addTimer(delay, fn, obj)
        timerSeq = timerSeq + 1
        local t = { due = sim.now + math.max(0, tonumber(delay) or 0), fn = fn, seq = timerSeq, obj = obj }
        sim.timers[#sim.timers + 1] = t
        return t
    end
    -- Client-side happenings scheduled by a scenario (a cast finishing).
    function sim:After(delay, fn) addTimer(delay, fn) end
    env.C_Timer = {
        After = function(delay, fn)
            if type(fn) ~= "function" then error("C_Timer.After: callback must be a function", 2) end
            addTimer(delay, fn)
        end,
        NewTimer = function(delay, fn)
            local obj = { cancelled = false }
            function obj:Cancel() self.cancelled = true end
            function obj:IsCancelled() return self.cancelled end
            addTimer(delay, function() if not obj.cancelled then fn(obj) end end, obj)
            return obj
        end,
    }
    env.C_Timer.NewTicker = function(delay, fn)
        local obj = { cancelled = false }
        function obj:Cancel() self.cancelled = true end
        local function tick() if obj.cancelled then return end fn(obj) addTimer(delay, tick) end
        addTimer(delay, tick)
        return obj
    end

    -- ----------------------------------------------------------- dispatch
    function sim:Call(fn, ...)
        local ok, err = pcall(fn, ...)
        if not ok then RecordError(err, "script") end
        return ok
    end
    function sim:Fire(event, ...)
        self.eventLog[#self.eventLog + 1] = event
        local snapshot = {}
        for _, f in ipairs(self.frames) do
            if f._events[event] then snapshot[#snapshot + 1] = f end
        end
        for _, f in ipairs(snapshot) do
            local reg = f._events[event]
            local handler = f._scripts.OnEvent
            if reg and handler then
                local unit = ...
                if reg == true or (type(reg) == "table" and reg[unit]) then
                    self:Call(handler, f, event, ...)
                end
            end
        end
    end

    function sim:Step(dt)
        dt = dt or self.frameTime
        self.now = self.now + dt
        -- deferred CVAR_UPDATE (delivered on the next frame)
        if #deferredCVarEvents > 0 then
            local batch = deferredCVarEvents
            deferredCVarEvents = {}
            for _, e in ipairs(batch) do self:Fire("CVAR_UPDATE", e[1], e[2]) end
        end
        -- timers due
        local due = {}
        local keep = {}
        for _, t in ipairs(self.timers) do
            if t.due <= self.now then due[#due + 1] = t else keep[#keep + 1] = t end
        end
        self.timers = keep
        table.sort(due, function(a, b) if a.due == b.due then return a.seq < b.seq end return a.due < b.due end)
        for _, t in ipairs(due) do self:Call(t.fn) end
        -- OnUpdate scripts of visible frames
        local snapshot = {}
        for _, f in ipairs(self.frames) do
            if f._scripts.OnUpdate and IsVisible(f) then snapshot[#snapshot + 1] = f end
        end
        for _, f in ipairs(snapshot) do
            local fn = f._scripts.OnUpdate
            if fn and IsVisible(f) then self:Call(fn, f, dt) end
        end
        advanceCamera(dt)
        if self.onStep then self.onStep(self, dt) end
    end
    function sim:Advance(seconds)
        local steps = math.max(1, math.floor(seconds / self.frameTime + 0.5))
        for _ = 1, steps do self:Step() end
    end
    function sim:ActiveOnUpdates()
        local out = {}
        for _, f in ipairs(self.frames) do
            if f._scripts.OnUpdate and IsVisible(f) then out[#out + 1] = f._name or (f._type .. "@" .. tostring(f._origin)) end
        end
        return out
    end

    -- ------------------------------------------------- world transitions
    function sim:EnterCombat()
        W.inCombat = true
        self:Fire("PLAYER_REGEN_DISABLED") -- handlers run before lockdown, as in the client
        W.lockdown = true
        self:Fire("UNIT_FLAGS", "player")
    end
    function sim:LeaveCombat()
        W.inCombat = false
        W.lockdown = false
        W.threat = 0
        self:Fire("PLAYER_REGEN_ENABLED")
    end
    function sim:Mount(id)
        W.mounted, W.mountID = true, id or 1
        self:Fire("PLAYER_MOUNT_DISPLAY_CHANGED")
        self:Fire("UNIT_AURA", "player")
    end
    function sim:Dismount()
        W.mounted, W.mountID, W.flying, W.gliding, W.canGlide = false, nil, false, false, false
        self:Fire("PLAYER_MOUNT_DISPLAY_CHANGED")
        self:Fire("UNIT_AURA", "player")
    end
    -- ------------------------------------------------ NPC interaction windows
    -- world.interactions[type] = true while the client considers the player
    -- interacting with an NPC/object of that PlayerInteractionType.
    W.interactions = {}
    env.C_PlayerInteractionManager = {
        IsInteractingWithNpcOfType = function(t)
            if sim.restricted and W.secretInteraction then return Secret(W.interactions[t] == true) end
            return W.interactions[t] == true
        end,
        IsValidNPCInteraction = function(t) return W.interactions[t] == true end,
        ClearInteraction = function(t)
            if t then sim:CloseInteraction(t) else for k in pairs(W.interactions) do sim:CloseInteraction(k) end end
        end,
    }
    if opts.noInteractionManager then env.C_PlayerInteractionManager = nil end
    if opts.secretInteraction then W.secretInteraction = true end
    -- MailFrame, as the default UI shows it while the mailbox is open.
    env.MailFrame = sim:NewRegion("Frame", "MailFrame", env.UIParent)
    env.MailFrame:Hide()
    local NPC_LESS = { [17] = true } -- mailbox is an object, not a unit
    local function npcUnitExists()
        for t in pairs(W.interactions) do if not NPC_LESS[t] or W.npcUnit then return true end end
        return false
    end
    sim.npcUnitExists = npcUnitExists
    -- Open an interaction window. o.event = false: the client opens it without
    -- telling addons (another addon re-opened it, event lost).
    function sim:OpenInteraction(t, o)
        o = o or {}
        W.interactions[t] = true
        -- o.npcID: who the window belongs to (UnitGUID("npc")); o.npcUnit:
        -- the "npc" unit exists even for a mailbox (one that rides a mount).
        W.npcID = o.npcID
        W.npcUnit = o.npcUnit
        if t == 17 then env.MailFrame:Show() end
        if o.event ~= false then self:Fire("PLAYER_INTERACTION_MANAGER_FRAME_SHOW", o.reportType or t) end
    end
    -- Close it. o.event = false: no HIDE at all (lost event); o.reportType:
    -- the HIDE carries another type (bank family, gossip -> quest hand-over);
    -- o.secret: the HIDE payload is a secret value.
    function sim:CloseInteraction(t, o)
        o = o or {}
        if not W.interactions[t] then return end
        W.interactions[t] = nil
        if t == 17 then env.MailFrame:Hide() end
        if o.event == false then return end
        local payload = o.reportType or t
        if o.secret and sim.restricted then payload = Secret(payload) end
        if o.nilType then payload = nil end
        self:Fire("PLAYER_INTERACTION_MANAGER_FRAME_HIDE", payload)
    end

    function sim:SetAFK(v)
        W.afk = v and true or false
        self:Fire("PLAYER_FLAGS_CHANGED", "player")
    end
    function sim:SetIndoors(v) W.indoors = v and true or false; self:Fire("ZONE_CHANGED_INDOORS") end
    -- Entering or leaving water fires no event of its own on any client.
    function sim:SetSwimming(v) W.swimming = v and true or false end
    -- Barbershop. The client drives the camera itself (C_BarberShop): it
    -- frames the character close up and, on the way out, leaves it wherever
    -- o.exitZoom says (default: still at the barber distance - the worst case).
    -- The frame is load-on-demand: it only exists after the first visit, and
    -- Blizzard's handler may run after the addon's for the same event.
    function sim:OpenBarberShop(o)
        o = o or {}
        W.barber = true
        -- Same order as the client: the event shows the load-on-demand
        -- frame, and the frame then moves the camera (C_BarberShop.*).
        if o.event ~= false then self:Fire("BARBER_SHOP_OPEN") end
        if not env.BarberShopFrame then env.BarberShopFrame = sim:NewRegion("Frame", "BarberShopFrame", env.UIParent) end
        env.BarberShopFrame:Show()
        cam.zoom = o.barberZoom or 2.5
        cam.nativeTarget = nil
    end
    -- A preview of another hairstyle or colour.
    function sim:BarberPreview()
        self:Fire("UNIT_MODEL_CHANGED", "player")
        self:Fire("UNIT_AURA", "player")
    end
    function sim:CloseBarberShop(o)
        o = o or {}
        W.barber = false
        if env.BarberShopFrame then env.BarberShopFrame:Hide() end
        if o.exitZoom then cam.zoom = o.exitZoom end
        cam.nativeTarget = nil
        if o.event ~= false then self:Fire("BARBER_SHOP_CLOSE") end
    end
    function sim:SetResting(v) W.resting = v and true or false; self:Fire("PLAYER_UPDATE_RESTING") end
    function sim:Party(n, combat)
        W.party, W.raid, W.members = n > 0, false, {}
        for i = 1, n do W.members[i] = { combat = combat or false, inRange = true } end
        self:Fire("GROUP_ROSTER_UPDATE")
    end
    function sim:Raid(n)
        W.raid, W.party, W.members, W.playerRaidIndex = n > 0, false, {}, 1
        for i = 1, n do W.members[i] = { combat = false, inRange = true } end
        self:Fire("GROUP_ROSTER_UPDATE")
    end
    function sim:MemberCombat(i, v)
        if W.members[i] then W.members[i].combat = v end
        self:Fire("UNIT_FLAGS", (W.raid and "raid" or "party") .. i)
    end
    -- A loading screen closes every NPC window without HIDE events.
    local function dropInteractions()
        for t in pairs(W.interactions) do W.interactions[t] = nil end
        env.MailFrame:Hide()
    end
    function sim:EnterInstance(kind, difficulty)
        dropInteractions()
        W.instanceType, W.difficulty = kind or "party", difficulty or 1
        self:Fire("PLAYER_ENTERING_WORLD", false, false)
        self:Fire("ZONE_CHANGED_NEW_AREA")
        self:Fire("LOADING_SCREEN_DISABLED")
    end
    function sim:LeaveInstance()
        dropInteractions()
        W.instanceType, W.difficulty = "none", 0
        self:Fire("PLAYER_ENTERING_WORLD", false, false)
        self:Fire("ZONE_CHANGED_NEW_AREA")
        self:Fire("LOADING_SCREEN_DISABLED")
    end
    -- The player spinning the mouse wheel (the binding calls CameraZoomIn/Out(1)).
    -- zeroSteps: the client follows each notch with in/out calls of 0
    -- (as DynamicCam observed).
    function sim:Wheel(notches, zeroSteps)
        local fn = notches < 0 and "CameraZoomIn" or "CameraZoomOut"
        for _ = 1, math.abs(notches) do
            local ok, err = pcall(env[fn], 1)
            if not ok then RecordError(err, "wheel") end
            if zeroSteps then
                for _, z in ipairs({ "CameraZoomIn", "CameraZoomOut", "CameraZoomIn", "CameraZoomOut" }) do
                    local okz, errz = pcall(env[z], 0)
                    if not okz then RecordError(errz, "wheel") end
                end
            end
            self:Step()
        end
    end
    function sim:Slash(text)
        local handler = env.SlashCmdList.MAXCAMDIST
        if not handler then RecordError("slash handler missing", "slash") return end
        self:Call(handler, text or "")
    end
    function sim:Binding(name, keystate)
        -- Bindings.xml runs its snippet with `keystate` in scope.
        local snippet = self.bindings and self.bindings[name]
        if not snippet then RecordError("binding missing: " .. tostring(name), "binding") return end
        local chunk, err = loadstring("local keystate = ...; " .. snippet, "=binding:" .. name)
        if not chunk then RecordError(err, "binding") return end
        setfenv(chunk, env)
        self:Call(chunk, keystate or "down")
    end

    -- ------------------------------------------------------------- load
    function sim:LoadAddon()
        if opts.aceDB then require("acedb_stub").Install(env) end
        local files, problems = Emu.ResolveLoadOrder(flavor.toc)
        self.loadProblems = problems
        self.loadedFiles = {}
        local ns = {}
        self.ns = ns
        env.MaxCameraDistanceDB = opts.savedVariables
        for _, entry in ipairs(files) do
            if not entry.external then
                local chunk, err = loadfile(ROOT .. "/" .. entry.path)
                if not chunk then
                    RecordError("compile " .. entry.path .. ": " .. tostring(err), "load")
                else
                    setfenv(chunk, env)
                    local ok, runErr = pcall(chunk, "Max_Camera_Distance", ns)
                    if not ok then RecordError("run " .. entry.path .. ": " .. tostring(runErr), "load") end
                    self.loadedFiles[#self.loadedFiles + 1] = entry.path
                end
            end
        end
        -- Bindings.xml snippets
        self.bindings = {}
        local xml = ReadFile(ROOT .. "/Bindings.xml") or ""
        for name, body in xml:gmatch("<Binding%s+name=\"([^\"]+)\"[^>]*>(.-)</Binding>") do
            self.bindings[name] = body
        end
        return self
    end

    -- Client start-up sequence.
    function sim:Login(o)
        o = o or {}
        self:LoadAddon()
        self:Fire("ADDON_LOADED", "Max_Camera_Distance")
        self.cvarsLoaded = true
        self:ApplyInterfaceStyle()
        self:Fire("VARIABLES_LOADED")
        self:Fire("PLAYER_LOGIN")
        if o.combat then W.inCombat = true; W.lockdown = true end
        self:Fire("PLAYER_ENTERING_WORLD", true, false)
        self:Fire("LOADING_SCREEN_DISABLED")
        self:Advance(o.settle or 10)
        return self
    end
    function sim:Logout()
        self:Fire("PLAYER_LOGOUT")
        if opts.aceDB then require("acedb_stub").Logout(env) end
        return env.MaxCameraDistanceDB
    end
    function sim:Profile()
        local db = self.ns.Database and self.ns.Database.db
        return db and db.profile
    end
    -- Change an option the way the settings UI does: find the option in the
    -- AceConfig-style tree built by Config.lua and call its setter.
    function sim:FindOption(key)
        local cfg = self.ns.Config
        if not cfg then return nil end
        if not cfg.options and cfg.SetupOptions then pcall(cfg.SetupOptions, cfg) end
        local found
        local function walk(node, path)
            if found or type(node) ~= "table" then return end
            local args = node.args
            if type(args) ~= "table" then return end
            for k, child in pairs(args) do
                if k == key and type(child) == "table" and child.set then
                    found = { node = child, path = path .. "." .. k }
                    return
                end
                walk(child, path .. "." .. k)
            end
        end
        walk(cfg.options, "root")
        return found
    end
    function sim:SetOption(key, value)
        local opt = self:FindOption(key)
        if not opt then
            RecordError("option not found in settings tree: " .. tostring(key), "SetOption")
            return false
        end
        local info = { key, option = opt.node }
        info[#info] = key
        local ok, err = pcall(opt.node.set, info, value)
        if not ok then RecordError("set " .. key .. ": " .. tostring(err), "SetOption") end
        return ok
    end
    function sim:GetOption(key)
        local opt = self:FindOption(key)
        if not opt or not opt.node.get then return nil end
        local ok, v = pcall(opt.node.get, { key, option = opt.node })
        return ok and v or nil
    end
    -- Execute buttons ("func") in the settings tree.
    function sim:RunOption(key)
        local cfg = self.ns.Config
        local found
        local function walk(node)
            if found or type(node) ~= "table" or type(node.args) ~= "table" then return end
            for k, child in pairs(node.args) do
                if k == key and type(child) == "table" and child.func then found = child return end
                walk(child)
            end
        end
        walk(cfg and cfg.options)
        if not found then RecordError("execute option not found: " .. tostring(key), "RunOption") return false end
        if type(found.func) == "function" then return self:Call(found.func, { key }) end
        return false
    end

    return sim
end

return Emu
