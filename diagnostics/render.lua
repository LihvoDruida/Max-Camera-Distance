-- Writes the settings window as a list of drawing commands (one Lua-free text
-- format, tab separated) for tools/render_settings.py.
--   lua5.1 diagnostics/render.lua <client> <language> <layout> <page> [open]
local DIR = arg[0]:match("^(.*)/[^/]*$") or "diagnostics"
package.path = DIR .. "/?.lua;" .. package.path
local Emu, Layout = require("emu"), require("layout")
local client, language, mode, page, extra = arg[1], arg[2], arg[3], arg[4], arg[5]

local sim = Emu.New({ flavor = client, locale = language, zoom = 20,
    cvars = { InputDeviceInterfaceStyle = page == "gamePadSettings" and "1" or nil } })
local layout = Layout.New(sim, mode == "embedded" and 680 or 1365, mode == "embedded" and 580 or 768)
sim:Login()
local db = sim:Profile()
for key, value in pairs({ autoCombatZoom = true, autoMountZoom = true, reactiveZoom = true, afkMode = true,
    indoorZoom = true, cityZoom = true, interactionZoom = true, houseZoom = true, teleportZoom = true, fishingZoom = true,
    actionCamShoulderInCombat = true, actionCamShoulderOutOfCombat = true, minZoomFactor = 18,
    worldCombatZoomFactor = 30, dungeonCombatPreset = "balanced", mountZoomFactor = 35 }) do db[key] = value end
if extra == "defaults" then sim.ns.Database:ResetCurrentProfile() end
sim.ns.Functions:AdjustCamera(true); sim:Advance(4)
local ui = sim.ns.SettingsWindow
if mode == "embedded" then sim.env.Settings.OpenToCategory(1) else sim:Slash("config") end
ui:SelectPage(page); sim:Advance(1.2)
if extra == "choices" then
    for _, row in ipairs(ui.rows) do if row.option.type == "select" then ui:ShowDetails(row); ui:ShowChoices(row) break end end
elseif extra == "confirm" then
    for _, row in ipairs(ui.rows) do if row.option.confirm then ui:Apply(row) break end end
elseif extra and extra:match("^search=") then
    ui.search:SetText(extra:sub(8)); sim:Advance(0.5)
elseif extra and extra:match("^scroll=") then
    ui.scroll:SetVerticalScroll(math.min(tonumber(extra:sub(8)), ui.scroll:GetVerticalScrollRange()))
end
for _, e in ipairs(sim.errors) do io.stderr:write("error: ", e.msg, "\n") end

local function num(v) return ("%.2f"):format(v) end
local function color(c, alpha) return ("%.3f,%.3f,%.3f,%.3f"):format(c[1] or 1, c[2] or 1, c[3] or 1, (c[4] or 1) * alpha) end
local function emit(...) io.write(table.concat({ ... }, "\t"), "\n") end
local window = layout:Rect(ui.window)
emit("size", num(window.r - window.l), num(window.b - window.t))
for _, item in ipairs(layout:Collect(ui.window)) do
    local f, r, a = item.f, item.rect, item.f._args
    if not r.unplaced then
        local box = { num(r.l - window.l), num(r.t - window.t), num(r.r - window.l), num(r.b - window.t) }
        local clip = item.clip and table.concat({ num(item.clip.l - window.l), num(item.clip.t - window.t),
            num(item.clip.r - window.l), num(item.clip.b - window.t) }, ",") or "-"
        local pos = table.concat(box, ",")
        if item.kind == "frame" then
            if a.SetBackdrop then
                emit("box", pos, clip, color(a.SetBackdropColor or {}, item.alpha), color(a.SetBackdropBorderColor or {}, item.alpha))
            end
            if f._type == "EditBox" and (f._text or "") ~= "" then
                emit("text", pos, clip, color({ 1, 1, 1 }, item.alpha), "10", "LEFT", "MIDDLE", "0", "9", tostring(f._text))
            end
        elseif item.kind == "texture" then
            if a.SetColorTexture then emit("fill", pos, clip, color(a.SetColorTexture, item.alpha))
            elseif a.SetTexture then emit("image", pos, clip, color({}, item.alpha), tostring(a.SetTexture[1])) end
        elseif (f._text or "") ~= "" then
            emit("text", pos, clip, color(a.SetTextColor or { 1, 0.82, 0 }, item.alpha), num(layout:FontSize(f)),
                a.SetJustifyH and a.SetJustifyH[1] or "CENTER", a.SetJustifyV and a.SetJustifyV[1] or "MIDDLE",
                num(a.SetSpacing and a.SetSpacing[1] or 0), "0", (table.concat((layout:Lines(f)), "\\n")))
        end
    end
end
