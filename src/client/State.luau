--!strict
-- Read-only view of what the server publishes: the round (attributes on
-- ReplicatedStorage.RoundState) and this player's saved bests. Everything the UI shows
-- comes from here, so a late joiner needs no catch-up messages.

local HttpService = game:GetService("HttpService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Levels = require(Shared.Levels)
local Signal = require(Shared.Util.Signal)
local Types = require(Shared.Types)
local Local = require(script.Parent.Local)

local State = {}

-- Fired with the attribute name ("Phase", "Orders", "Score", ...) when it changes.
State.Changed = Signal.new() :: Signal.Signal<string>
State.BestChanged = Signal.new() :: Signal.Signal<>

export type Best = { score: number, stars: number }

local folder: Instance? = nil
local decoded: { [string]: { raw: string, value: any } } = {}

local function attribute(name: string): any
	return if folder then folder:GetAttribute(name) else nil
end

-- JSON attributes are decoded once per distinct value.
local function json(holder: Instance?, name: string, key: string): any
	local raw = if holder then holder:GetAttribute(name) else nil
	if typeof(raw) ~= "string" or raw == "" then
		return nil
	end
	local cached = decoded[key]
	if cached and cached.raw == raw then
		return cached.value
	end
	local ok, value = pcall(HttpService.JSONDecode, HttpService, raw)
	if not ok then
		return nil
	end
	decoded[key] = { raw = raw, value = value }
	return value
end

function State.now(): number
	return Workspace:GetServerTimeNow()
end

function State.phase(): Types.Phase
	local value = attribute("Phase")
	if value == "hub" or value == "countdown" or value == "playing" or value == "results" then
		return value
	end
	return "lobby"
end

function State.level(): Types.LevelDef
	local id = attribute("LevelId")
	local level = if typeof(id) == "string" then Levels.get(id) else nil
	return level or Levels.list[1]
end

function State.endsAt(): number
	local value = attribute("EndsAt")
	return if typeof(value) == "number" then value else 0
end

function State.duration(): number
	local value = attribute("Duration")
	return if typeof(value) == "number" then value else 0
end

function State.score(): number
	local value = attribute("Score")
	return if typeof(value) == "number" then value else 0
end

function State.streak(): number
	local value = attribute("Streak")
	return if typeof(value) == "number" then value else 0
end

function State.thresholds(): { number }
	local value = json(folder, "Thresholds", "Thresholds")
	return if typeof(value) == "table" then value else {}
end

function State.orders(): { Types.OrderView }
	local value = json(folder, "Orders", "Orders")
	return if typeof(value) == "table" then value else {}
end

-- User ids of the party in this kitchen server, leader first.
function State.party(): { number }
	local value = json(folder, "Party", "Party")
	return if typeof(value) == "table" then value else {}
end

function State.leader(): number
	local value = attribute("Leader")
	return if typeof(value) == "number" then value else 0
end

-- Is this player the one who picks the kitchen and starts the round?
function State.leading(): boolean
	return State.leader() == Local.userId()
end

function State.results(): Types.ResultsView?
	local value = json(folder, "Results", "Results")
	return if typeof(value) == "table" then value else nil
end

function State.best(): { [string]: Best }
	local value = json(Local.attributes(), "Best", "Best")
	return if typeof(value) == "table" then value else {}
end

-- Held item description published by the server: "" | "i:<ingredient>:<state>" | "p:<dirty>:<a,b,c>".
function State.held(): string
	local value = Local.attributes():GetAttribute("Held")
	return if typeof(value) == "string" then value else ""
end

function State.using(): number
	local value = Local.attributes():GetAttribute("Using")
	return if typeof(value) == "number" then value else 0
end

function State.init()
	local found = ReplicatedStorage:WaitForChild("RoundState")
	folder = found
	found.AttributeChanged:Connect(function(name)
		State.Changed:Fire(name)
	end)
	Local.attributes():GetAttributeChangedSignal("Best"):Connect(function()
		State.BestChanged:Fire()
	end)
end

return State
