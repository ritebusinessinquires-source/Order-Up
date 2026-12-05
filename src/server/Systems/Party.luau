--!strict
-- The party in a kitchen server: who came in together and who leads. The chef who
-- opened the queue leads; if they leave, the next chef in queue order takes over.
--
-- A queue writes the party to a MemoryStore record keyed by the reserved server it is
-- about to send everyone to; that server reads it back here. If the record cannot be
-- read, whoever has been in the server longest leads.

local MemoryStoreService = game:GetService("MemoryStoreService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TeleportService = game:GetService("TeleportService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Net = require(Shared.Net)
local Signal = require(Shared.Util.Signal)
local Mode = require(script.Parent.Parent.Mode)
local Chefs = require(script.Parent.Chefs)

local Party = {}

export type Record = {
	leader: number,
	members: { number }, -- user ids in the order they joined the queue
	size: number, -- the queue's size (1, 2 or 3)
}

-- Fired when the leader or the order of the party changes.
Party.Changed = Signal.new() :: Signal.Signal<>

local STORE = "OrderUpParties"
local RECORD_LIFETIME = 900 -- seconds: far longer than a teleport takes
local MAX_MEMBERS = 8

local record: Record? = nil
local leader: Player? = nil
local order: { Player } = {}

-- Accepts only a well-formed record; anything else (a stale or foreign value) is ignored.
local function sanitize(value: unknown): Record?
	if typeof(value) ~= "table" then
		return nil
	end
	local raw = value :: { [string]: unknown }
	local members = raw.members
	if typeof(raw.leader) ~= "number" or typeof(members) ~= "table" then
		return nil
	end
	local list: { number } = {}
	for index, member in members :: { unknown } do
		if index > MAX_MEMBERS or typeof(member) ~= "number" then
			return nil
		end
		list[index] = member :: number
	end
	if #list == 0 or not table.find(list, raw.leader :: number) then
		return nil
	end
	local size = if typeof(raw.size) == "number" then raw.size :: number else #list
	return { leader = raw.leader :: number, members = list, size = math.clamp(size, 1, MAX_MEMBERS) }
end

-- Chefs present, in party order: queue order first, then by how long they have been here.
local function ordering(): { Player }
	local rank: { [number]: number } = {}
	local current = record
	if current then
		for index, userId in current.members do
			rank[userId] = index
		end
	end
	local list = Chefs.list()
	table.sort(list, function(a, b)
		local ra, rb = rank[a.UserId] or math.huge, rank[b.UserId] or math.huge
		if ra ~= rb then
			return ra < rb
		end
		return Chefs.seatOf(a) < Chefs.seatOf(b)
	end)
	return list
end

local function refresh()
	local list = ordering()
	local nextLeader = list[1]
	local changed = nextLeader ~= leader or #list ~= #order
	if not changed then
		for index, player in list do
			if order[index] ~= player then
				changed = true
				break
			end
		end
	end
	order = list
	leader = nextLeader
	if changed then
		Party.Changed:Fire()
	end
end

function Party.leader(): Player?
	return leader
end

function Party.isLeader(player: Player): boolean
	return leader == player
end

-- Everyone present, leader first.
function Party.order(): { Player }
	return order
end

function Party.size(): number
	local current = record
	return if current then current.size else 0
end

-- Adopts a party (called by a queue that launches in place, and by the record loader).
function Party.begin(value: Record)
	local clean = sanitize(value)
	if clean then
		record = clean
		refresh()
	end
end

function Party.clear()
	record = nil
	refresh()
end

-- Hub side: leave the party's details where the reserved server will look for them.
function Party.save(serverId: string, value: Record): boolean
	local ok, problem = pcall(function()
		MemoryStoreService:GetHashMap(STORE):SetAsync(serverId, value, RECORD_LIFETIME)
	end)
	if not ok then
		warn(`[Party] could not save the party for {serverId}: {problem}`)
	end
	return ok
end

local function loadRecord()
	local serverId = game.PrivateServerId
	for attempt = 1, 4 do
		local ok, value = pcall(function()
			return MemoryStoreService:GetHashMap(STORE):GetAsync(serverId)
		end)
		if ok then
			local clean = sanitize(value)
			if clean then
				record = clean
				refresh()
				return
			end
		else
			warn(`[Party] reading the party failed (attempt {attempt}): {value}`)
		end
		task.wait(attempt * 1.5)
	end
	warn("[Party] no party record for this server; the longest-standing chef leads")
end

-- Sends one chef back to the plaza.
local function sendHome(player: Player)
	if Mode.get() ~= "party" then
		return
	end
	if not Mode.canTeleport() then
		-- nowhere else to go: the whole (test) server returns to the plaza
		Party.clear()
		Mode.set("hub")
		return
	end
	local ok, problem = pcall(function()
		return TeleportService:TeleportAsync(game.PlaceId, { player })
	end)
	if not ok then
		warn(`[Party] could not send {player.Name} to the plaza: {problem}`)
		Net.send(player, "Notice", "leave_failed")
	end
end

function Party.init()
	Chefs.Joined:Connect(refresh)
	Chefs.Left:Connect(refresh)

	Net.handle("Leave", 0.5, 1, function(player)
		sendHome(player)
	end)
end

function Party.start()
	refresh()
	if Mode.isReserved() then
		task.spawn(loadRecord)
	end
end

-- For tests and tooling.
function Party._debug()
	return { sanitize = sanitize, record = record, sendHome = sendHome }
end

return Party
