-- Real geometry for the emulator: resolves anchors, sizes and wrapped text of
-- the addon's own frames the way the client does. Used to check that every
-- settings page fits in every language, and to draw it (tools/render_settings.py).
-- Coordinates: x to the right, y DOWN, origin at the root frame's top left.
local Layout = {}
Layout.__index = Layout
local Metrics = require("font_metrics")

local FONT_SIZES = { GameFontNormalHuge2 = 24, GameFontNormalHuge = 20, GameFontNormalLarge2 = 18, GameFontNormalLarge = 16,
    GameFontNormalMed3 = 14, GameFontNormal = 12, GameFontNormalSmall = 10, GameFontHighlightSmall = 10 }
Layout.LINE = 1.15 -- line height in em

function Layout.New(sim, rootWidth, rootHeight)
    local self = setmetatable({ sim = sim, w = rootWidth or 1365, h = rootHeight or 768 }, Layout)
    sim.layout = self
    return self
end

function Layout:FontSize(f)
    local a = f._args
    local object = a.SetFontObject and a.SetFontObject[1]
    return FONT_SIZES[type(object) == "string" and object or "GameFontNormal"] or 12
end

local function charWidth(ch) return Metrics[ch] or (#ch >= 3 and 1000) or 600 end
function Layout.TextWidth(text, size)
    local total = 0
    text = text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
    for ch in text:gmatch("[%z\1-\127\194-\244][\128-\191]*") do total = total + charWidth(ch) end
    return total * size / 1000
end

-- Breaks at spaces; Chinese breaks between any two characters. A single word
-- longer than the line stays whole and is reported by the overflow check.
function Layout.Wrap(text, size, width)
    local lines = {}
    for paragraph in (tostring(text or "") .. "\n"):gmatch("(.-)\n") do
        local line, used = "", 0
        local tokens = {}
        for word, space in paragraph:gmatch("([^ ]*)( *)") do
            if word ~= "" then
                local piece = ""
                for ch in word:gmatch("[%z\1-\127\194-\244][\128-\191]*") do
                    if #ch >= 3 and charWidth(ch) >= 1000 then
                        if piece ~= "" then tokens[#tokens + 1] = piece; piece = "" end
                        tokens[#tokens + 1] = ch
                    else piece = piece .. ch end
                end
                if piece ~= "" then tokens[#tokens + 1] = piece end
            end
            if space ~= "" then tokens[#tokens + 1] = space end
        end
        for _, token in ipairs(tokens) do
            local w = Layout.TextWidth(token, size)
            if width and used + w > width + 0.01 and line:find("%S") and token:find("%S") then
                lines[#lines + 1] = (line:gsub(" +$", ""))
                line, used = "", 0
            end
            line, used = line .. token, used + w
        end
        lines[#lines + 1] = (line:gsub(" +$", ""))
    end
    return lines
end

local EDGE = { TOPLEFT = { "l", "t" }, TOP = { "cx", "t" }, TOPRIGHT = { "r", "t" }, LEFT = { "l", "cy" },
    CENTER = { "cx", "cy" }, RIGHT = { "r", "cy" }, BOTTOMLEFT = { "l", "b" }, BOTTOM = { "cx", "b" }, BOTTOMRIGHT = { "r", "b" } }

-- SetPoint(point [, relative [, relativePoint]] [, x, y])
local function anchor(f, p)
    local point, i, rel, relPoint = p[1], 2, f._parent, nil
    if type(p[2]) == "table" or (p[2] == nil and #p > 2) then rel, i = p[2] or f._parent, 3 end
    if type(p[i]) == "string" then relPoint, i = p[i], i + 1 end
    return point, rel, relPoint or point, p[i] or 0, p[i + 1] or 0
end

function Layout:Constraints(f)
    local x, y = {}, {}
    for _, p in ipairs(f._points) do -- a later SetPoint of the same point replaces it
        if p[1] == "ALL" then
            local r = self:Rect(p[2] or f._parent)
            x.l, x.r, y.t, y.b = r.l, r.r, r.t, r.b
        else
            local point, rel, relPoint, ox, oy = anchor(f, p)
            local r = self:Rect(rel)
            local e, re = EDGE[point], EDGE[relPoint]
            x[e[1]] = (re[1] == "cx" and (r.l + r.r) / 2 or r[re[1]]) + ox
            y[e[2]] = (re[2] == "cy" and (r.t + r.b) / 2 or r[re[2]]) - oy
        end
    end
    return x, y
end

function Layout:TextHeight(f)
    local size = self:FontSize(f)
    local spacing = f._args.SetSpacing and f._args.SetSpacing[1] or 0
    local n = #self:Lines(f)
    return n * size * Layout.LINE + (n - 1) * spacing
end
function Layout:Lines(f)
    local width = f._w
    if not width then
        local x = self:Constraints(f)
        if x.l and x.r then width = x.r - x.l end
    end
    if width == 0 then width = nil end
    return Layout.Wrap(f._text, self:FontSize(f), width), width
end

function Layout:Rect(f)
    if f == nil or f == self.sim.env.UIParent or f == self.sim.env.SettingsPanel then
        return { l = 0, t = 0, r = self.w, b = self.h }
    end
    -- Slider thumbs follow the value, not an anchor.
    if f._parent and f._parent._args and f._parent._args.SetThumbTexture and f._parent._args.SetThumbTexture[1] == f then
        local s = self:Rect(f._parent)
        local lo, hi = f._parent._min or 0, f._parent._max or 1
        local part = hi > lo and ((f._parent._value or lo) - lo) / (hi - lo) or 0
        local w, h = f._w or 10, f._h or 16
        local left = s.l + part * (s.r - s.l - w)
        return { l = left, r = left + w, t = (s.t + s.b - h) / 2, b = (s.t + s.b + h) / 2 }
    end
    local x, y = self:Constraints(f)
    local parent = f._parent
    if parent and parent._scrollChild == f and not next(x) then
        local r = self:Rect(parent)
        x.l, y.t = r.l, r.t - (parent._vscroll or 0)
    end
    local w, h = f._w, f._h
    if f._type == "FontString" then
        if not (x.l and x.r) and (w == nil or w == 0) then
            w = 0
            for _, line in ipairs((self:Lines(f))) do w = math.max(w, Layout.TextWidth(line, self:FontSize(f))) end
        end
        h = h or self:TextHeight(f)
    end
    local function span(a, b, c, size)
        if a and b then return a, b end
        size = size or (a and c and (c - a) * 2) or (b and c and (b - c) * 2) or 0
        if a then return a, a + size elseif b then return b - size, b elseif c then return c - size / 2, c + size / 2 end
        return nil
    end
    local l, r = span(x.l, x.r, x.cx, w)
    local t, b = span(y.t, y.b, y.cy, h)
    if not (l and t) then return { l = 0, r = 0, t = 0, b = 0, unplaced = true } end
    return { l = l, r = r, t = t, b = b }
end
function Layout:Width(f) local r = self:Rect(f) return r.r - r.l end
function Layout:Height(f) local r = self:Rect(f) return r.b - r.t end

-- Two things the client does not promise an order for: textures that share a
-- layer and sublevel, and clicks on overlapping frames of one level.
function Layout:Ambiguities(root)
    local found = {}
    local function cross(a, b)
        return a.l < b.r - 0.5 and b.l < a.r - 0.5 and a.t < b.b - 0.5 and b.t < a.b - 0.5
    end
    local function level(f) if f._level then return f._level end return f._parent and level(f._parent) + 1 or 1 end
    local function walk(f)
        if not f._shown then return end
        local textures, frames = {}, {}
        for c in pairs(f._children) do
            if c._shown and c._type == "Texture" and c._layer ~= "HIGHLIGHT" then textures[#textures + 1] = c
            elseif c._shown and c._type ~= "Texture" and c._type ~= "FontString" then
                walk(c)
                if c._type == "Button" or c._type == "CheckButton" or c._mouse then frames[#frames + 1] = c end
            end
        end
        for i, a in ipairs(textures) do
            for j = i + 1, #textures do
                local b = textures[j]
                if a._layer == b._layer and a._sublevel == b._sublevel and cross(self:Rect(a), self:Rect(b)) then
                    found[#found + 1] = "textures share a layer (" .. a._layer .. ") in " .. tostring(f._origin)
                end
            end
        end
        for i, a in ipairs(frames) do
            for j = i + 1, #frames do
                local b = frames[j]
                if level(a) == level(b) and cross(self:Rect(a), self:Rect(b)) then
                    found[#found + 1] = "frames compete for clicks: " .. tostring(a._origin) .. " and " .. tostring(b._origin)
                end
            end
        end
    end
    walk(root)
    return found
end

-- Visible regions of a frame in drawing order, each with its clip rectangle.
local LAYERS = { BACKGROUND = 1, BORDER = 2, ARTWORK = 3, OVERLAY = 4, HIGHLIGHT = 5 }
function Layout:Collect(root)
    local frames = {}
    local function walk(f, level, alpha, clip)
        if not f._shown then return end
        level = f._level or level
        alpha = alpha * (f._args.SetAlpha and f._args.SetAlpha[1] or 1)
        frames[#frames + 1] = { f = f, level = level, alpha = alpha, clip = clip, seq = f._seq }
        local children = {}
        for c in pairs(f._children) do
            if c._type ~= "Texture" and c._type ~= "FontString" then children[#children + 1] = c end
        end
        table.sort(children, function(a, b) return a._seq < b._seq end)
        for _, c in ipairs(children) do walk(c, level + 1, alpha, f._scrollChild == c and self:Rect(f) or clip) end
    end
    walk(root, 1, 1, nil)
    table.sort(frames, function(a, b) if a.level == b.level then return a.seq < b.seq end return a.level < b.level end)
    local out = {}
    for _, item in ipairs(frames) do
        out[#out + 1] = { kind = "frame", f = item.f, rect = self:Rect(item.f), alpha = item.alpha, clip = item.clip }
        local regions = {}
        for c in pairs(item.f._children) do
            if (c._type == "Texture" or c._type == "FontString") and c._shown and c._layer ~= "HIGHLIGHT" then regions[#regions + 1] = c end
        end
        table.sort(regions, function(a, b)
            local x, y = LAYERS[a._layer] or 3, LAYERS[b._layer] or 3
            if x ~= y then return x < y end
            x, y = a._sublevel or 0, b._sublevel or 0
            if x ~= y then return x < y end
            return a._seq < b._seq
        end)
        for _, r in ipairs(regions) do
            out[#out + 1] = { kind = r._type == "Texture" and "texture" or "text", f = r, rect = self:Rect(r),
                alpha = item.alpha * (r._args.SetAlpha and r._args.SetAlpha[1] or 1), clip = item.clip }
        end
    end
    return out
end

return Layout
