--!strict
-- What this server is for. One place runs in two ways:
--
--   hub    a public server: the plaza, where chefs meet and queue up
--   party  a reserved server opened by a queue: one party and its kitchens
--
-- Studio and headless test sessions have no second server to go to, so there a launching
-- queue switches this server from hub to party in place (and "leave" switches it back).

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Signal = require(ReplicatedStorage:WaitForChild("Shared").Util.Signal)

export type Kind = "hub" | "party"

local Mode = {}

Mode.Changed = Signal.new() :: Signal.Signal<Kind>

-- A reserved server has an id but no owner; only our own queues create them. (A headless
-- test session reports the same two values, but is not a running game.)
function Mode.isReserved(): boolean
	return RunService:IsRunning() and game.PrivateServerId ~= "" and game.PrivateServerOwnerId == 0
end

local kind: Kind = if Mode.isReserved() then "party" else "hub"

function Mode.get(): Kind
	return kind
end

-- True on live servers, where a party really moves to a server of its own.
function Mode.canTeleport(): boolean
	return RunService:IsRunning() and not RunService:IsStudio()
end

function Mode.set(nextKind: Kind)
	if kind ~= nextKind then
		kind = nextKind
		Mode.Changed:Fire(nextKind)
	end
end

return Mode
