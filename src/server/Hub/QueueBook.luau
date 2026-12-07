--!strict
-- The plaza's walk-in queues. Pure logic: who is standing in which queue, who leads it,
-- and when it is ready to leave for a kitchen. Time is passed in, friendships are
-- answered by the caller, and nothing here touches the engine.
--
-- A queue ("pad") holds up to `size` chefs. The first chef in is its leader, and the
-- leader may lock it to friends or start early. A full queue counts down and launches.
-- A queue that is not full leaves anyway `autoStart` seconds after its first chef
-- stepped in, with whoever is there.

local QueueBook = {}
QueueBook.__index = QueueBook

export type PadDef = { id: number, size: number }

export type PadState = "open" | "countdown" | "launching"

export type Pad = {
	id: number,
	size: number,
	members: { number }, -- user ids in the order they joined; the first is the leader
	friendsOnly: boolean,
	state: PadState,
	launchAt: number, -- when it leaves: the countdown's end, or the wait running out (0: empty)
	autoAt: number, -- when the wait for more chefs runs out (0: empty)
	launchedAt: number,
}

export type Launch = {
	padId: number,
	size: number,
	leader: number,
	members: { number },
}

export type JoinResult = "ok" | "already" | "busy" | "full" | "friends" | "unknown"

export type Options = {
	countdown: number, -- seconds between a queue filling up and leaving
	startDelay: number, -- seconds when the leader starts early
	autoStart: number?, -- seconds a queue waits for more chefs before leaving anyway
}

export type QueueBook = typeof(setmetatable(
	{} :: {
		pads: { [number]: Pad },
		order: { number },
		byUser: { [number]: number },
		options: Options,
	},
	QueueBook
))

function QueueBook.new(defs: { PadDef }, options: Options): QueueBook
	local pads: { [number]: Pad } = {}
	local order: { number } = {}
	for _, def in defs do
		assert(def.size >= 1, "a queue needs room for at least one chef")
		assert(not pads[def.id], `duplicate queue id {def.id}`)
		pads[def.id] = {
			id = def.id,
			size = def.size,
			members = {},
			friendsOnly = false,
			state = "open",
			launchAt = 0,
			autoAt = 0,
			launchedAt = 0,
		}
		table.insert(order, def.id)
	end
	table.sort(order)
	return setmetatable({ pads = pads, order = order, byUser = {}, options = options }, QueueBook)
end

function QueueBook.pad(self: QueueBook, padId: number): Pad?
	return self.pads[padId]
end

-- The queue this chef is standing in, if any.
function QueueBook.padOf(self: QueueBook, userId: number): Pad?
	local padId = self.byUser[userId]
	return if padId then self.pads[padId] else nil
end

function QueueBook.leaderOf(_self: QueueBook, pad: Pad): number?
	return pad.members[1]
end

function QueueBook.isLeader(self: QueueBook, userId: number): boolean
	local pad = self:padOf(userId)
	return pad ~= nil and pad.members[1] == userId
end

-- A countdown never pushes a queue's leaving back past the end of its wait.
local function sooner(pad: Pad, at: number): number
	return if pad.autoAt > 0 then math.min(pad.autoAt, at) else at
end

local function clear(pad: Pad)
	table.clear(pad.members)
	pad.friendsOnly = false
	pad.state = "open"
	pad.launchAt = 0
	pad.autoAt = 0
	pad.launchedAt = 0
end

-- `isFriend` is only consulted for a friends-only queue that already has a leader: is
-- this chef a friend of that leader?
function QueueBook.join(
	self: QueueBook,
	padId: number,
	userId: number,
	now: number,
	isFriend: boolean
): JoinResult
	local pad = self.pads[padId]
	if not pad then
		return "unknown"
	end
	if self.byUser[userId] then
		return "already"
	end
	if pad.state == "launching" then
		return "busy"
	end
	if #pad.members >= pad.size then
		return "full"
	end
	if pad.friendsOnly and #pad.members > 0 and not isFriend then
		return "friends"
	end
	table.insert(pad.members, userId)
	self.byUser[userId] = padId
	if #pad.members == 1 and pad.state == "open" then
		-- the wait for more chefs starts with the first one in
		local wait = self.options.autoStart
		pad.autoAt = if wait then now + wait else 0
		pad.launchAt = pad.autoAt
	end
	if #pad.members >= pad.size and pad.state == "open" then
		-- (a queue the leader already started keeps its shorter countdown)
		pad.state = "countdown"
		pad.launchAt = sooner(pad, now + self.options.countdown)
	end
	return "ok"
end

-- Removes a chef from their queue. The next chef in line becomes the leader, with the
-- friends-only lock off (it was about the old leader's friends); an empty queue forgets
-- its settings. Anyone stepping out stops a countdown.
function QueueBook.leave(self: QueueBook, userId: number): Pad?
	local pad = self:padOf(userId)
	if not pad then
		return nil
	end
	self.byUser[userId] = nil
	local index = table.find(pad.members, userId)
	if index then
		table.remove(pad.members, index)
	end
	if #pad.members == 0 then
		if pad.state ~= "launching" then
			clear(pad)
		end
		return pad
	end
	if index == 1 and pad.state ~= "launching" then
		pad.friendsOnly = false
	end
	if pad.state == "countdown" then
		pad.state = "open"
		pad.launchAt = pad.autoAt -- (the wait for more chefs carries on)
	end
	return pad
end

-- Leader only. Turning the lock on sends away members who are not the leader's friends
-- (`isFriend` answers for each of them) and returns who was removed.
function QueueBook.setFriendsOnly(
	self: QueueBook,
	userId: number,
	value: boolean,
	isFriend: (memberId: number) -> boolean
): (boolean, { number })
	local pad = self:padOf(userId)
	local removed: { number } = {}
	if not pad or pad.members[1] ~= userId or pad.state == "launching" then
		return false, removed
	end
	pad.friendsOnly = value
	if value then
		for index = #pad.members, 2, -1 do
			local member = pad.members[index]
			if not isFriend(member) then
				table.remove(pad.members, index)
				self.byUser[member] = nil
				table.insert(removed, 1, member)
			end
		end
		if #removed > 0 and pad.state == "countdown" then
			pad.state = "open"
			pad.launchAt = pad.autoAt
		end
	end
	return true, removed
end

-- Leader only: leave now with whoever is here instead of waiting for a full queue.
function QueueBook.start(self: QueueBook, userId: number, now: number): boolean
	local pad = self:padOf(userId)
	if not pad or pad.members[1] ~= userId or pad.state ~= "open" then
		return false
	end
	pad.state = "countdown"
	pad.launchAt = sooner(pad, now + self.options.startDelay)
	return true
end

-- Queues whose countdown has run out. They stay "launching" (nobody in, nobody out)
-- until the caller reports how the launch went with `finish`.
function QueueBook.step(self: QueueBook, now: number): { Launch }
	local launches: { Launch } = {}
	for _, padId in self.order do
		local pad = self.pads[padId]
		local waiting = pad.state == "countdown" or (pad.state == "open" and pad.launchAt > 0)
		if waiting and now >= pad.launchAt and #pad.members > 0 then
			pad.state = "launching"
			pad.launchedAt = now
			table.insert(launches, {
				padId = pad.id,
				size = pad.size,
				leader = pad.members[1],
				members = table.clone(pad.members),
			})
		end
	end
	return launches
end

-- The launch is over, one way or the other: free the queue for the next party.
function QueueBook.finish(self: QueueBook, padId: number)
	local pad = self.pads[padId]
	if not pad then
		return
	end
	for _, member in pad.members do
		self.byUser[member] = nil
	end
	clear(pad)
end

return QueueBook
