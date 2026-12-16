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
-- This player's coins, boosts, armed boosts, passes or last takings changed.
State.WalletChanged = Signal.new() :: Signal.Signal<>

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

-- The difficulty the round is (or was last) played at: a Modes index.
function State.mode(): number
	local value = attribute("Mode")
	return if typeof(value) == "number" then value else 2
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

-- Is the kitchen server still waiting for the rest of the party to arrive?
function State.gathering(): boolean
	return attribute("Gathering") == true
end

-- User ids of everyone the party is waiting for (those here and those still on the way).
function State.expected(): { number }
	local value = json(folder, "Expected", "Expected")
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

-- Boosts at work in this round, in the order they took effect.
function State.roundBoosts(): { string }
	local value = json(folder, "Boosts", "RoundBoosts")
	return if typeof(value) == "table" then value else {}
end

function State.coins(): number
	local value = Local.attributes():GetAttribute("Coins")
	return if typeof(value) == "number" then value else 0
end

-- Has the server seen this player's stored wallet yet?
function State.walletReady(): boolean
	return Local.attributes():GetAttribute("WalletReady") == true
end

-- Boosts this player owns: boost id -> how many.
function State.boosts(): { [string]: number }
	local value = json(Local.attributes(), "Boosts", "Boosts")
	return if typeof(value) == "table" then value else {}
end

local function set(name: string): { [string]: boolean }
	local out: { [string]: boolean } = {}
	local value = json(Local.attributes(), name, name)
	if typeof(value) == "table" then
		for _, key in value :: { unknown } do
			if typeof(key) == "string" then
				out[key] = true
			end
		end
	end
	return out
end

-- Boosts this player has put into the next round.
function State.armed(): { [string]: boolean }
	return set("Armed")
end

-- Game passes this player owns, by key.
function State.passes(): { [string]: boolean }
	return set("Passes")
end

-- The DLC packs this party holds between its chefs (pass keys): one owner opens a pack's
-- kitchens for everybody. Decided and published by the server.
function State.packs(): { [string]: boolean }
	local out: { [string]: boolean } = {}
	local value = json(folder, "Packs", "Packs")
	if typeof(value) == "table" then
		for _, key in value :: { unknown } do
			if typeof(key) == "string" then
				out[key] = true
			end
		end
	end
	return out
end

-- The kitchens the party may pick: nil until the server has said (then every kitchen its
-- packs allow counts as open), else kitchen id -> true for the ones it has earned.
function State.open(): { [string]: boolean }?
	local value = json(folder, "Open", "Open")
	if typeof(value) ~= "table" then
		return nil
	end
	local out: { [string]: boolean } = {}
	for _, key in value :: { unknown } do
		if typeof(key) == "string" then
			out[key] = true
		end
	end
	return out
end

-- Coins this player took home from the round just finished.
function State.earned(): number
	local value = Local.attributes():GetAttribute("Earned")
	return if typeof(value) == "number" then value else 0
end

-- Held item description published by the server: "" | "i:<ingredient>:<state>" |
-- "p:<dirty>:<a,b,c>:<how many stacked>" | "t:<tool>:".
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
	for _, name in { "Coins", "WalletReady", "Boosts", "Armed", "Passes", "Vip", "Earned" } do
		Local.attributes():GetAttributeChangedSignal(name):Connect(function()
			State.WalletChanged:Fire()
		end)
	end
end

return State
