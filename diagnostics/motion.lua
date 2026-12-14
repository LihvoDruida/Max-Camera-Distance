-- Exercise the bundled library with a speed-limited camera, not the instant
-- SetZoom stand-in in sim.lua. Run from the repository root with Lua 5.1.
local report = print
local env = setmetatable({}, { __index = _G })
env._G = env
setfenv(1, env)
local failures, total = 0, 0
local function check(name, ok)
    total = total + 1
    if not ok then failures = failures + 1; report("FAIL: " .. name) end
end
local scripts, clock, zoom, speed, goal, blocked = {}, 0, 10, 20
local function noop() end
LibStub = {}
CreateFrame = function()
    return { SetScript = function(_, k, v) scripts[k] = v end, GetScript = function(_, k) return scripts[k] end }
end
GetTime = function() return clock end
GetCameraZoom = function() return zoom end
C_CVar = {
    GetCVar = function() return speed end,
    SetCVar = function(_, v) if blocked then return false end; speed = v; return true end,
}
MoveViewInStart, MoveViewOutStart = noop, noop
MoveViewInStop = function() goal = nil end
MoveViewOutStop = MoveViewInStop
MoveViewRightStart, MoveViewLeftStart, MoveViewUpStart, MoveViewDownStart = noop, noop, noop, noop
MoveViewRightStop, MoveViewLeftStop, MoveViewUpStop, MoveViewDownStop = noop, noop, noop, noop
CameraZoomOut = function(n) goal = zoom + n end
CameraZoomIn = function(n) goal = zoom - n end
local cam = {}
LibStub.NewLibrary = function() return cam end
setfenv(assert(loadfile("libs/LibCamera/LibCamera.lua")), env)()
local function step(n, dt)
    for i = 1, n do
        clock = clock + dt
        if goal then zoom = zoom + math.max(-speed * dt, math.min(speed * dt, goal - zoom)) end
        if scripts.OnUpdate then scripts.OnUpdate(cam.frame, dt) end
    end
end
local calls, cancelled
local function done(aborted) calls = calls + 1; cancelled = aborted end
for _, fps in ipairs({ 20, 60, 120 }) do
    zoom, calls = 10, 0
    cam:SetZoomUsingCVar(39, 0.1, done)
    step(fps, 1 / fps)
    check("long transition at " .. fps .. " fps", math.abs(zoom - 39) < 0.01)
    check("single success at " .. fps .. " fps", calls == 1 and not cancelled)
    check("release and restore at " .. fps .. " fps", not cam:IsZooming() and speed == 20)
end
calls = 0
cam:SetZoomUsingCVar(5, 0.3, done)
cam:StopZooming()
check("single cancel", calls == 1 and cancelled and speed == 20)
calls = 0
cam:SetZoomUsingCVar(12, 0.2, done)
step(1, 0.05)
speed = 31
step(16, 0.05)
check("external speed edit survives restore", speed == 31)
calls, blocked, zoom = 0, true, 10
cam:SetZoomUsingCVar(22, 0.2, done)
step(90, 1 / 60)
check("blocked easing terminates", not cam:IsZooming() and calls == 1 and cancelled)
cam:StopZooming()
blocked = false
for _, method in ipairs({ "Yaw", "Pitch", "CustomZoom" }) do
    calls = 0
    if method == "CustomZoom" then cam:CustomZoom(noop, done)
    else cam[method](cam, 15, 0.2, nil, done) end
    step(24, 1 / 60)
    check(method .. " completes once", calls == 1 and not cancelled)
end
calls = 0
local ok = pcall(function()
    cam:Yaw(5, 0.01, nil, done)
    step(4, 1 / 120)
end)
check("short yaw", ok and calls == 1 and not cancelled)
cam:StopYawing()
local store = {}
cam:SetZoomSpeedStore(store)
zoom, speed = 5, 20
cam:SetZoomUsingCVar(32, 0.2)
blocked = true
cam:StopZooming()
check("rejected restore retained", store.pendingZoomSpeed == 20 and cam:GetPendingZoomSpeed() == 20)
blocked = false
check("retry restores speed", cam:RestoreZoomSpeed() and speed == 20 and store.pendingZoomSpeed == nil)
calls = 0
CameraZoomOut = function() error("unavailable") end
cam:SetZoomUsingCVar(30, 0.3, done)
step(2, 0.05)
check("API error cleans up immediately", cancelled and calls == 1 and speed == 20 and not cam:IsZooming())
report(string.format("Motion: %d passed, %d failed", total - failures, failures))
if failures > 0 then error("Camera motion checks failed") end
return total
