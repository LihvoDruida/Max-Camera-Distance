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

local function Shown(frame)
    if frame then return Read(frame.IsShown, frame) end
end

-- A movie may replace a cinematic without a frame of normal gameplay.
-- InCinematic alone misses some scenes. Keep independent event latches and
-- use frame visibility to recover from a skipped ending or a reload.
function Modes:Scene(event, now)
    if event == "PLAYER_ENTERING_WORLD" then
        self.movie, self.cinematic = nil, nil
    elseif event == "CINEMATIC_START" then
        self.cinematic = now
    elseif event == "CINEMATIC_STOP" then
        self.cinematic = nil
    elseif event == "PLAY_MOVIE" then
        self.movie = now
    elseif event == "STOP_MOVIE" then
        self.movie = nil
    end
    local movie = Shown(_G.MovieFrame)
    local cinematic = Shown(_G.CinematicFrame)
    local playing = Read(_G.InCinematic)
    -- Give the UI time to appear. A movie can finish simply by hiding
    -- MovieFrame. Older clients may have neither a frame nor a stop event.
    if self.movie and now - self.movie > 1 and not movie then self.movie = nil end
    if self.cinematic and now - self.cinematic > 1 and not playing
        and (cinematic == false or (cinematic == nil and playing == false)) then
        self.cinematic = nil
    end
    if self.movie or movie then return "movie" end
    if self.cinematic or cinematic or playing then return "cinematic" end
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
    local reason = self:Scene(event, now) or VehicleCamera()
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
