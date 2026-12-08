--!strict
-- The party in a kitchen server: who came in together and who leads. The chef who
-- opened the queue leads; if they leave, the next chef in queue order takes over.
--
-- A queue writes the party to a MemoryStore record keyed by the reserved server it is
-- about to send everyone to; that server reads it back here. Nobody leads until the
-- whole party has arrived (or a short wait is over), so an early arrival cannot start
-- without the rest. If the record cannot be read, whoever has been here longest leads.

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
local SAVE_ATTEMPTS = 3
local LOAD_ATTEMPTS = 4
local GATHER_TIME = 12 -- seconds a kitchen server waits for the whole party to arrive

local record: Record? = nil
local leader: Player? = nil
local order: { Player } = {}
local gathered = true -- false while a kitchen server is still waiting for its party
local sealed: { [number]: boolean }? = nil -- who was inside when the first round began
local turnedAway: { [number]: boolean } = {} -- chefs being sent out: not in this party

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
	for index, member in members :: { [unknown]: unknown } do
		if typeof(index) ~= "number" or index > MAX_MEMBERS or typeof(member) ~= "number" then
			return nil
		end
		list[index :: number] = member :: number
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

-- Is every chef named in the party record in this server?
local function everyoneHere(list: { Player }): boolean
	local current = record
	if not current then
		return false
	end
	local present: { [number]: boolean } = {}
	for _, player in list do
		present[player.UserId] = true
	end
	for _, userId in current.members do
		if not present[userId] then
			return false
		end
	end
	return true
end

local function refresh()
	local list = ordering()
	if not gathered and everyoneHere(list) then
		gathered = true
	end
	local nextLeader = if gathered then list[1] else nil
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

-- Is this kitchen server still waiting for its party to arrive?
function Party.gathering(): boolean
	return not gathered
end

-- User ids of everyone the party record names (empty until it has been read).
function Party.expected(): { number }
	local current = record
	return if current then table.clone(current.members) else {}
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

-- Adopts a party (called by a queue that launches in place, and by the record loader).
function Party.begin(value: Record)
	local clean = sanitize(value)
	if clean then
		record = clean
		Chefs.lineUp(clean.members)
		refresh()
	end
end

function Party.clear()
	record = nil
	Chefs.lineUp({})
	sealed = nil
	refresh()
end

-- Hub side: leave the party's details where the reserved server will look for them.
-- Yields. False means the record is not there, and the party should not be sent.
function Party.save(serverId: string, value: Record): boolean
	for attempt = 1, SAVE_ATTEMPTS do
		local ok, problem = pcall(function()
			MemoryStoreService:GetHashMap(STORE):SetAsync(serverId, value, RECORD_LIFETIME)
		end)
		if ok then
			return true
		end
		warn(`[Party] could not save the party for {serverId} (attempt {attempt}): {problem}`)
		if attempt < SAVE_ATTEMPTS then
			task.wait(attempt * 0.5)
		end
	end
	return false
end

-- A kitchen server belongs to the party its queue sent. Anyone else who turns up goes
-- back to the plaza (or, if that fails, out of the game).
--
-- Roblox itself lets nobody into a reserved server except through our own teleport, so a
-- kitchen cannot be joined from a profile, a friends list or an invite. This is the second
-- lock: the party record names who belongs, and once a round has started the door is shut
-- to everyone who was not already inside (which covers a server whose record was lost).
function Party.allowed(
	userId: number,
	members: { number }?,
	inside: { [number]: boolean }?,
	reserved: boolean
): boolean
	if not reserved then
		return true -- the plaza is open to all
	end
	if members then
		return table.find(members, userId) ~= nil
	end
	return inside == nil or inside[userId] == true
end

-- A round is starting: from now on nobody new comes in.
function Party.seal()
	if sealed then
		return
	end
	local inside: { [number]: boolean } = {}
	for _, player in Chefs.list() do
		inside[player.UserId] = true
	end
	sealed = inside
end

local function admit(player: Player)
	local current = record
	local members = if current then current.members else nil
	if Party.allowed(player.UserId, members, sealed, Mode.isReserved()) then
		return
	end
	turnedAway[player.UserId] = true
	local ok = pcall(function()
		return TeleportService:TeleportAsync(game.PlaceId, { player })
	end)
	if not ok and player.Parent then
		player:Kick("This kitchen belongs to another party.")
	end
end

local function loadRecord()
	local serverId = game.PrivateServerId
	for attempt = 1, LOAD_ATTEMPTS do
		local ok, value = pcall(function()
			return MemoryStoreService:GetHashMap(STORE):GetAsync(serverId)
		end)
		if ok then
			local clean = sanitize(value)
			if clean then
				record = clean
				Chefs.lineUp(clean.members)
				refresh()
				Party.Changed:Fire() -- who is expected is news even if nobody moved
				for _, player in Chefs.list() do
					task.spawn(admit, player)
				end
				return
			end
		else
			warn(`[Party] reading the party failed (attempt {attempt}): {value}`)
		end
		if attempt < LOAD_ATTEMPTS then
			task.wait(attempt * 1.5)
		end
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
	Chefs.Joined:Connect(function(player)
		refresh()
		task.spawn(admit, player)
	end)
	Chefs.Left:Connect(function(player)
		turnedAway[player.UserId] = nil
		refresh()
	end)

	Net.handle("Leave", 0.5, 1, function(player)
		sendHome(player)
	end)

	-- a teleport that was accepted but then fell through
	TeleportService.TeleportInitFailed:Connect(function(player)
		if Mode.get() ~= "party" then
			return
		end
		if turnedAway[player.UserId] then
			player:Kick("This kitchen belongs to another party.")
		else
			Net.send(player, "Notice", "leave_failed")
		end
	end)
end

function Party.start()
	if Mode.isReserved() then
		-- a kitchen server opened by a queue: hold the lead until the party is together
		gathered = false
		task.spawn(loadRecord)
		task.delay(GATHER_TIME, function()
			if not gathered then
				gathered = true
				refresh()
			end
		end)
	end
	refresh()
end

-- For tests and tooling.
function Party._debug()
	return {
		sanitize = sanitize,
		record = record,
		sendHome = sendHome,
		-- puts the server in (or out of) the "party still arriving" state
		setGathered = function(value: boolean)
			gathered = value
			refresh()
		end,
	}
end

return Party
