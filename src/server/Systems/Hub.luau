--!strict
-- The plaza server: builds the plaza, watches who stands on which queue pad, and sends
-- full queues off to a kitchen server of their own. Where a chef stands is decided here
-- from their character's position; the only things a client can ask for are the leader's
-- two buttons (friends-only and start now).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TeleportService = game:GetService("TeleportService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared.Config)
local Net = require(Shared.Net)
local Palette = require(Shared.Palette)

local Server = script.Parent.Parent
local Mode = require(Server.Mode)
local QueueBook = require(Server.Hub.QueueBook)
local PlazaBuilder = require(Server.World.PlazaBuilder)
local Analytics = require(script.Parent.Analytics)
local Chefs = require(script.Parent.Chefs)
local Party = require(script.Parent.Party)

local Hub = {}

-- The outside world, as far as the queues are concerned. Tests swap these out.
export type Deps = {
	positions: () -> { [number]: Vector3 }, -- user id -> where that chef stands
	friends: (userId: number, otherId: number) -> boolean, -- may yield
	notify: (userId: number, code: string) -> (),
	launch: (launch: QueueBook.Launch) -> boolean, -- may yield; true = the party is leaving
	-- roots a queued chef to their table (at `spot`), or lets them walk again
	hold: (userId: number, held: boolean, spot: Vector3?) -> (),
}

local LEAVE_SLACK = 0.9 -- studs past the pad edge before a chef counts as gone
local FRIEND_CACHE = 120 -- seconds a friendship answer is reused
local FRIEND_RETRY = 5 -- seconds before asking again after the lookup itself failed
local DEPART_TIMEOUT = 25 -- seconds to wait for a launched party to leave the server
local TELEPORT_RETRIES = 2 -- extra tries for one chef whose teleport fell through

local built: PlazaBuilder.Built? = nil
local book: QueueBook.QueueBook? = nil
local deps: Deps

local told: { [number]: string } = {} -- last notice per chef, so each is said once
local held: { [number]: boolean } = {} -- chefs rooted to a table
local sentAway: { [number]: number } = {} -- pad a chef must step off before rejoining it
local friendCache: { [string]: { value: boolean, at: number, life: number, a: number, b: number } } =
	{}
local friendPending: { [string]: boolean } = {}
local retries: { [number]: number } = {} -- teleport retries used, per chef in a launch
local stranded: { [number]: boolean } = {} -- chefs whose teleport failed for good

local function now(): number
	return Workspace:GetServerTimeNow()
end

-- Publishing ---------------------------------------------------------------------------

local function publishPad(pad: QueueBook.Pad)
	local plaza = built
	local view = plaza and plaza.pads[pad.id]
	if not view then
		return
	end
	local ids: { string } = {}
	for index, userId in pad.members do
		ids[index] = tostring(userId)
	end
	local model = view.model
	model:SetAttribute("Members", table.concat(ids, ","))
	model:SetAttribute("FriendsOnly", pad.friendsOnly)
	model:SetAttribute("LaunchAt", pad.launchAt)
	model:SetAttribute("State", pad.state)
	view.ring.Color = if pad.friendsOnly then Palette.ui.ink else Palette.ui.white
end

local function tell(userId: number, padId: number, code: string)
	local key = padId .. ":" .. code
	if told[userId] ~= key then
		told[userId] = key
		deps.notify(userId, code)
	end
end

-- Friendships --------------------------------------------------------------------------

local function friendKey(a: number, b: number): string
	return if a < b then a .. ":" .. b else b .. ":" .. a
end

-- Yields. Asks once per pair and remembers the answer for a while.
local function fetchFriendship(a: number, b: number): boolean
	local key = friendKey(a, b)
	local cached = friendCache[key]
	if cached and os.clock() - cached.at < cached.life then
		return cached.value
	end
	local ok, value = pcall(deps.friends, a, b)
	local answer = ok and value == true
	-- a lookup that failed says nothing about the friendship: ask again soon
	friendCache[key] = {
		value = answer,
		at = os.clock(),
		life = if ok then FRIEND_CACHE else FRIEND_RETRY,
		a = a,
		b = b,
	}
	return answer
end

-- Does not yield: the cached answer, or nil while it is being looked up.
local function knownFriendship(a: number, b: number): boolean?
	local key = friendKey(a, b)
	local cached = friendCache[key]
	if cached and os.clock() - cached.at < cached.life then
		return cached.value
	end
	if not friendPending[key] then
		friendPending[key] = true
		task.spawn(function()
			fetchFriendship(a, b)
			friendPending[key] = nil
		end)
	end
	return nil
end

-- Launching ----------------------------------------------------------------------------

-- Opens a kitchen server for the party and sends everyone there. Yields.
local function teleportParty(launch: QueueBook.Launch): boolean
	local record: Party.Record =
		{ leader = launch.leader, members = launch.members, size = launch.size }
	if not Mode.canTeleport() then
		Party.begin(record)
		Mode.set("party")
		return true
	end

	local reserved, code, serverId = pcall(function()
		return TeleportService:ReserveServer(game.PlaceId)
	end)
	if not reserved or typeof(code) ~= "string" then
		warn(`[Hub] could not reserve a kitchen server: {code}`)
		return false
	end
	-- the kitchen server learns who leads from this record: no record, no trip
	if typeof(serverId) ~= "string" or serverId == "" or not Party.save(serverId, record) then
		warn("[Hub] could not leave the party's details for its kitchen server")
		return false
	end

	-- whoever is still here now (the calls above take a moment)
	local travellers: { Player } = {}
	for _, userId in launch.members do
		local player = Players:GetPlayerByUserId(userId)
		if player then
			table.insert(travellers, player)
		end
	end
	if #travellers == 0 then
		return false
	end

	local options = Instance.new("TeleportOptions")
	options.ReservedServerAccessCode = code
	local sent, problem = pcall(function()
		return TeleportService:TeleportAsync(game.PlaceId, travellers, options)
	end)
	if not sent then
		warn(`[Hub] could not send the party to its kitchen: {problem}`)
		return false
	end
	return true
end

local function runLaunch(queues: QueueBook.QueueBook, launch: QueueBook.Launch)
	local pad = queues:pad(launch.padId)
	if not pad then
		return
	end
	publishPad(pad)

	local leaving = deps.launch(launch)
	if book ~= queues then
		return -- the plaza closed while we were away (the queue launched in place)
	end

	if leaving then
		-- hold the pad until the party has actually gone
		local waited = 0
		while waited < DEPART_TIMEOUT and book == queues do
			local positions = deps.positions()
			local anyoneLeft = false
			for _, userId in launch.members do
				if positions[userId] and not stranded[userId] then
					anyoneLeft = true
				end
			end
			if not anyoneLeft then
				break
			end
			waited += task.wait(0.5)
		end
		if book ~= queues then
			return
		end
	else
		for _, userId in launch.members do
			deps.notify(userId, "launch_failed")
		end
	end

	-- whoever is still standing here steps off before queueing again
	local positions = deps.positions()
	for _, userId in launch.members do
		if positions[userId] then
			sentAway[userId] = launch.padId
		end
		retries[userId] = nil
		stranded[userId] = nil
	end
	queues:finish(launch.padId)
	publishPad(pad)
end

-- Watching the pads ----------------------------------------------------------------------

local function padAt(plaza: PlazaBuilder.Built, pos: Vector3, slack: number): number?
	for _, view in plaza.pads do
		local dx, dz = pos.X - view.position.X, pos.Z - view.position.Z
		local reach = view.radius + slack
		if dx * dx + dz * dz <= reach * reach then
			return view.id
		end
	end
	return nil
end

-- A queued chef stays on their table until they press "Leave queue" (or the table
-- leaves): each member is stood on their own spot of the plate and cannot walk.
local function seat(pad: QueueBook.Pad)
	local plaza = built
	if not plaza then
		return
	end
	for _, view in plaza.pads do
		if view.id == pad.id then
			local count = #pad.members
			for index, member in pad.members do
				local spot = view.position
				if count > 1 then
					local angle = (index - 1) / count * math.pi * 2
					local reach = view.radius * 0.45
					spot += Vector3.new(math.sin(angle) * reach, 0, math.cos(angle) * reach)
				end
				held[member] = true
				deps.hold(member, true, spot)
			end
		end
	end
end

-- Takes a chef out of their queue and lets them walk. They have to step off the table
-- before it will take them again.
local function release(userId: number, notice: string?)
	local queues = book
	local pad = queues and queues:padOf(userId)
	if not queues or not pad or pad.state == "launching" then
		return
	end
	queues:leave(userId)
	sentAway[userId] = pad.id
	held[userId] = nil
	deps.hold(userId, false, nil)
	publishPad(pad)
	if notice then
		deps.notify(userId, notice)
	end
end

local function tryJoin(queues: QueueBook.QueueBook, userId: number, pad: QueueBook.Pad, t: number)
	local leader = pad.members[1]
	local isFriend = true
	if pad.friendsOnly and leader and leader ~= userId then
		local known = knownFriendship(userId, leader)
		if known == nil then
			return -- still being looked up; try again next scan
		end
		isFriend = known
	end
	local result = queues:join(pad.id, userId, t, isFriend)
	if result == "ok" then
		told[userId] = nil
		seat(pad)
		publishPad(pad)
		deps.notify(userId, "queue_joined")
		Analytics.onboard(userId, "queued")
	elseif result == "full" or result == "friends" or result == "busy" then
		tell(userId, pad.id, "queue_" .. result)
	end
end

-- One pass over everyone in the plaza. Split out so tests can drive it directly.
local function scan()
	local queues, plaza = book, built
	if not queues or not plaza then
		return
	end
	local t = now()
	local positions = deps.positions()

	-- whoever is no longer queued, however that came about, may walk again
	for userId in table.clone(held) do
		if not queues.byUser[userId] then
			held[userId] = nil
			deps.hold(userId, false, nil)
		end
	end

	-- chefs who walked off their pad, or left the game
	for userId, padId in table.clone(queues.byUser) do
		local pad = queues.pads[padId]
		local pos = positions[userId]
		if pad.state == "launching" then
			if not pos then
				queues:leave(userId)
				publishPad(pad)
			end
		elseif not pos then
			queues:leave(userId)
			publishPad(pad)
		elseif padAt(plaza, pos, LEAVE_SLACK) ~= padId then
			seat(pad) -- knocked off somehow: back onto the plate (only the button leaves)
		end
	end

	-- chefs standing on a pad they are not queued in
	for userId, pos in positions do
		local padId = padAt(plaza, pos, 0)
		if sentAway[userId] and padAt(plaza, pos, LEAVE_SLACK) ~= sentAway[userId] then
			sentAway[userId] = nil
		end
		if not padId then
			if not padAt(plaza, pos, LEAVE_SLACK) then
				told[userId] = nil
			end
		elseif not queues.byUser[userId] and sentAway[userId] ~= padId then
			tryJoin(queues, userId, queues.pads[padId], t)
		end
	end

	for _, launch in queues:step(t) do
		task.spawn(runLaunch, queues, launch)
	end
end

-- The leader's two buttons ----------------------------------------------------------------

-- Friends-only: only friends of the leader may join (and stay in) this queue.
local function requestLock(userId: number, value: boolean)
	local queues = book
	if not queues then
		return
	end
	local pad = queues:padOf(userId)
	if not pad or not queues:isLeader(userId) then
		return
	end
	if not value then
		queues:setFriendsOnly(userId, false, function()
			return true
		end)
		publishPad(pad)
		return
	end
	-- friendships have to be asked for, which yields: collect them, then apply. Chefs
	-- can join while we ask, so keep going until everyone seated has an answer.
	task.spawn(function()
		local friendly: { [number]: boolean } = {}
		while true do
			local asked = false
			for _, member in table.clone(pad.members) do
				if member ~= userId and friendly[member] == nil then
					friendly[member] = fetchFriendship(member, userId)
					asked = true
				end
			end
			if book ~= queues or queues:padOf(userId) ~= pad or not queues:isLeader(userId) then
				return -- things moved on while we were asking
			end
			if not asked then
				break
			end
		end
		local _, removed = queues:setFriendsOnly(userId, true, function(member)
			return friendly[member] == true
		end)
		for _, member in removed do
			sentAway[member] = pad.id
			held[member] = nil
			deps.hold(member, false, nil)
			deps.notify(member, "queue_friends")
		end
		publishPad(pad)
	end)
end

-- Start now: leave with whoever is here.
local function requestStart(userId: number)
	local queues = book
	if not queues then
		return
	end
	local pad = queues:padOf(userId)
	if pad and queues:start(userId, now()) then
		publishPad(pad)
	end
end

-- Opening and closing the plaza ----------------------------------------------------------

local function spawnFor(plaza: PlazaBuilder.Built, player: Player): CFrame
	local spawns = plaza.spawns
	return spawns[(Chefs.seatOf(player) - 1) % #spawns + 1]
end

local function place(player: Player)
	local plaza = built
	local character = player.Character
	local hrp = character and character:FindFirstChild("HumanoidRootPart")
	if plaza and character and hrp and hrp:IsA("BasePart") then
		hrp.AssemblyLinearVelocity = Vector3.zero
		character:PivotTo(spawnFor(plaza, player))
	end
end

local function open()
	if built then
		return
	end
	local plaza = PlazaBuilder.build(Workspace)
	local defs: { QueueBook.PadDef } = {}
	for _, view in plaza.pads do
		table.insert(defs, { id = view.id, size = view.size })
	end
	built = plaza
	book = QueueBook.new(defs, {
		countdown = Config.QUEUE_COUNTDOWN,
		startDelay = Config.QUEUE_START_DELAY,
		autoStart = Config.QUEUE_AUTO_START,
	})
	table.clear(told)
	table.clear(sentAway)
	for _, player in Chefs.list() do
		place(player)
	end
end

local function close()
	local plaza = built
	built = nil
	book = nil
	if plaza then
		plaza.model:Destroy()
	end
end

function Hub.init()
	deps = {
		positions = function()
			local positions: { [number]: Vector3 } = {}
			for _, player in Chefs.list() do
				local character = player.Character
				local hrp = character and character:FindFirstChild("HumanoidRootPart")
				local humanoid = character and character:FindFirstChildOfClass("Humanoid")
				if hrp and hrp:IsA("BasePart") and humanoid and humanoid.Health > 0 then
					positions[player.UserId] = hrp.Position
				end
			end
			return positions
		end,
		friends = function(userId, otherId)
			local player = Players:GetPlayerByUserId(userId)
			return player ~= nil and player:IsFriendsWith(otherId)
		end,
		notify = function(userId, code)
			local player = Players:GetPlayerByUserId(userId)
			if player then
				Net.send(player, "Notice", code)
			end
		end,
		launch = teleportParty,
		hold = function(userId, on, spot)
			local player = Players:GetPlayerByUserId(userId)
			if player then
				-- the perks system keeps the walking speed, and reads this
				player:SetAttribute("QueueHeld", if on then true else nil)
			end
			local character = player and player.Character
			local humanoid = character and character:FindFirstChildOfClass("Humanoid")
			local hrp = character and character:FindFirstChild("HumanoidRootPart")
			if not character or not humanoid or not hrp or not hrp:IsA("BasePart") then
				return
			end
			if on then
				humanoid.WalkSpeed = 0
			end
			if on and spot then
				local at = Vector3.new(spot.X, hrp.Position.Y, spot.Z)
				if (hrp.Position - at).Magnitude > 1 then
					character:PivotTo(CFrame.new(at) * hrp.CFrame.Rotation)
				end
			end
		end,
	}

	Net.handle("QueueLeave", 2, 2, function(player)
		release(player.UserId, "queue_left")
	end)

	Net.handle("QueueLock", 2, 3, function(player, value)
		if typeof(value) == "boolean" then
			requestLock(player.UserId, value :: boolean)
		end
	end)

	Net.handle("QueueStart", 2, 2, function(player)
		requestStart(player.UserId)
	end)

	Chefs.CharacterReady:Connect(function(player, character)
		task.wait() -- let the character finish assembling before moving it
		if built and player.Parent == Players and player.Character == character then
			place(player)
		end
	end)

	Chefs.Left:Connect(function(player)
		local userId = player.UserId
		told[userId] = nil
		sentAway[userId] = nil
		for key, entry in friendCache do
			if entry.a == userId or entry.b == userId then
				friendCache[key] = nil
			end
		end
	end)

	-- A teleport that was accepted but then fell through for one chef: try that chef
	-- again with the same ticket, and if it keeps failing stop holding the pad for them.
	TeleportService.TeleportInitFailed:Connect(
		function(player, _result, _message, _placeId, options)
			local queues = book
			local userId = player.UserId
			local pad = queues and queues:padOf(userId)
			if not built or not pad or pad.state ~= "launching" then
				return
			end
			local used = (retries[userId] or 0) + 1
			retries[userId] = used
			if
				used <= TELEPORT_RETRIES
				and typeof(options) == "Instance"
				and options:IsA("TeleportOptions")
			then
				task.delay(used * 1.5, function()
					if player.Parent ~= Players or book ~= queues then
						return
					end
					local sent = pcall(function()
						return TeleportService:TeleportAsync(game.PlaceId, { player }, options)
					end)
					if not sent then
						stranded[userId] = true
						Net.send(player, "Notice", "launch_failed")
					end
				end)
				return
			end
			stranded[userId] = true
			Net.send(player, "Notice", "launch_failed")
		end
	)

	Mode.Changed:Connect(function(kind)
		if kind == "hub" then
			open()
		else
			close()
		end
	end)
end

function Hub.start()
	if Mode.get() == "hub" then
		open()
	end
	task.spawn(function()
		while true do
			task.wait(Config.QUEUE_SCAN)
			scan()
		end
	end)
end

-- For tests and tooling.
function Hub._debug()
	return {
		built = built,
		book = book,
		deps = deps,
		scan = scan,
		open = open,
		close = close,
		requestLock = requestLock,
		requestStart = requestStart,
		release = release,
	}
end

return Hub
