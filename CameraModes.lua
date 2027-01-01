-- Only sample optional client APIs on relevant events and while the game
-- owns the view. No per-frame probes in normal play or on every wheel notch.
local _, ns = ...
local Timer, Compat = ns.Timer, ns.Compat
local Modes = {}
ns.CameraModes = Modes

local function Read(fn, ...)
    if type(fn) ~= "function" then return nil end
    local ok, value = pcall(fn, ...)
    if ok then return Compat.Plain(value) end
end

local function Bar(name)
    local api = _G.C_ActionBar
    local value = Read(api and api[name])
    if value == nil then value = Read(_G[name]) end
    return value
end

local function VehicleCamera()
    if Read(_G.IsVehicleAimAngleAdjustable) or Read(_G.IsVehicleAimPowerAdjustable) then
        return "aim"
    end
    if Bar("IsPossessBarVisible") then return "possession" end
    if Read(_G.UnitHasVehicleUI, "player") or Bar("HasVehicleActionBar") then
        return "vehicle_ui"
    end
    -- A replacement bar alone can just be a quest ability or riding spells.
    if Bar("HasOverrideActionBar") and Read(_G.UnitInVehicle, "player") then
        return "override_vehicle"
    end
end

local poll
function Modes:Refresh(event)
    local now = GetTime()
    if event == "UNIT_ENTERING_VEHICLE" then
        -- The aiming UI can appear several frames after the seat change.
        self.entering = now + 0.6
    elseif event == "UNIT_EXITED_VEHICLE" or event == "PLAYER_ENTERING_WORLD" then
        self.entering = nil
    end
    local reason = VehicleCamera()
    if not reason and self.entering and now < self.entering then reason = "boarding" end
    self.reason = reason
    local F = ns.Functions
    if reason then
        F:SuspendCamera("_scriptedCamera")
        if not poll then
            poll = Timer.NewTimer(0.3, function()
                poll = nil
                Modes:Refresh()
            end)
        end
    else
        if poll then poll:Cancel(); poll = nil end
        F:ResumeCamera("_scriptedCamera")
    end
end
