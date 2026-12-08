--!strict
-- The game's remote API in one place. The server creates every remote at startup;
-- clients wait for them. Server handlers are rate limited per player per remote, and
-- receive raw `unknown` arguments that they must validate themselves.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

export type RemoteName =
	-- client -> server
	"Grab"
	| "Use"
	| "StopUse"
	| "Shout"
	| "Pick"
	| "Start"
	| "Continue"
	| "Leave"
	| "QueueLock"
	| "QueueStart"
	| "QueueLeave"
	| "AdminBots"
	| "BuyBoost"
	| "Arm"
	| "BuyHat"
	| "WearHat"
	| "ClaimDaily"
	| "VerifyGroup"
	| "TutorialDone"
	| "Spin"
	| "EquipPerk"
	| "ShopStep"
	-- server -> client
	| "Fx"
	| "Score"
	| "Dish"
	| "Notice"
	| "Spun"

local NAMES: { RemoteName } = {
	"Grab",
	"Use",
	"StopUse",
	"Shout",
	"Pick",
	"Start",
	"Continue",
	"Leave",
	"QueueLock",
	"QueueStart",
	"QueueLeave",
	"AdminBots",
	"BuyBoost",
	"Arm",
	"BuyHat",
	"WearHat",
	"ClaimDaily",
	"VerifyGroup",
	"TutorialDone",
	"Spin",
	"EquipPerk",
	"ShopStep",
	"Fx",
	"Score",
	"Dish",
	"Notice",
	"Spun",
}

-- Remotes only the server should ever fire.
local TO_CLIENT: { [string]: boolean } =
	{ Fx = true, Score = true, Dish = true, Notice = true, Spun = true }

local FOLDER = "Remotes"

local Net = {}

local remotes: { [string]: RemoteEvent } = {}
local loops: { [string]: BindableEvent } = {}

-- Test sessions only: what client code "sent" (see the client API notes below).
Net.sent = {} :: { { name: string, args: { any } } }

local function folder(): Instance
	local existing = ReplicatedStorage:FindFirstChild(FOLDER)
	if existing then
		return existing
	end
	if RunService:IsServer() then
		local created = Instance.new("Folder")
		created.Name = FOLDER
		created.Parent = ReplicatedStorage
		return created
	end
	return ReplicatedStorage:WaitForChild(FOLDER)
end

-- Server only: create all remotes. Call once during init, before any handler is added.
function Net.setup()
	assert(RunService:IsServer(), "Net.setup is server-only")
	local parent = folder()
	for _, name in NAMES do
		local remote = parent:FindFirstChild(name)
		if not remote then
			remote = Instance.new("RemoteEvent")
			remote.Name = name
			remote.Parent = parent
		end
		remotes[name] = remote :: RemoteEvent
		if TO_CLIENT[name] then
			-- A client can still fire these at the server. With nothing listening the
			-- engine would queue every such call forever, so listen and drop them.
			(remote :: RemoteEvent).OnServerEvent:Connect(function() end)
		end
	end
end

local function get(name: RemoteName): RemoteEvent
	local remote = remotes[name]
	if remote then
		return remote
	end
	local found = folder():WaitForChild(name)
	assert(found:IsA("RemoteEvent"), `{name} is not a RemoteEvent`)
	remotes[name] = found
	return found
end

-- Rate limiting (token bucket per player per remote) --------------------------------

type Bucket = { tokens: number, last: number }
local buckets: { [Player]: { [string]: Bucket } } = {}

local function allow(player: Player, key: string, ratePerSec: number, burst: number): boolean
	local now = os.clock()
	local mine = buckets[player]
	if not mine then
		mine = {}
		buckets[player] = mine
	end
	local bucket = mine[key]
	if not bucket then
		bucket = { tokens = burst, last = now }
		mine[key] = bucket
	end
	bucket.tokens = math.min(burst, bucket.tokens + (now - bucket.last) * ratePerSec)
	bucket.last = now
	if bucket.tokens < 1 then
		return false
	end
	bucket.tokens -= 1
	return true
end

if RunService:IsServer() then
	Players.PlayerRemoving:Connect(function(player)
		buckets[player] = nil
	end)
end

-- Server API --------------------------------------------------------------------------

function Net.handle(
	name: RemoteName,
	ratePerSec: number,
	burst: number,
	handler: (player: Player, ...unknown) -> ()
)
	get(name).OnServerEvent:Connect(function(player: Player, ...: unknown)
		if not allow(player, name, ratePerSec, burst) then
			return
		end
		handler(player, ...)
	end)
end

function Net.send(player: Player, name: RemoteName, ...: any)
	get(name):FireClient(player, ...)
end

function Net.sendAll(name: RemoteName, ...: any)
	get(name):FireAllClients(...)
	local event = loops[name]
	if event then
		event:Fire(...)
	end
end

-- Client API --------------------------------------------------------------------------
-- A headless test session has no clients, so client code under test shares the server's
-- VM. There the client half of this API is looped through BindableEvents: Net.on hears
-- what Net.sendAll broadcasts, and Net.fire is recorded in Net.sent instead of sent.

function Net.fire(name: RemoteName, ...: any)
	if RunService:IsServer() then
		table.insert(Net.sent, { name = name, args = { ... } })
		return
	end
	get(name):FireServer(...)
end

function Net.on(name: RemoteName, handler: (...any) -> ()): RBXScriptConnection
	if RunService:IsServer() then
		local event = loops[name]
		if not event then
			event = Instance.new("BindableEvent")
			loops[name] = event
		end
		return event.Event:Connect(handler)
	end
	return get(name).OnClientEvent:Connect(handler)
end

-- Validation helpers for server handlers.
function Net.isInteger(value: unknown, min: number, max: number): boolean
	if typeof(value) ~= "number" then
		return false
	end
	local n = value :: number
	return n == n and n == math.floor(n) and n >= min and n <= max
end

return Net
