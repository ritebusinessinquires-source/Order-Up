-- Engine check (python3 tools/oc.py run tests/engine/hub.luau): boots the real server in
-- plaza mode and walks the queues: stepping on and off pads, the leader's friends-only
-- lock and early start, a launch that succeeds, one that fails, and a queue launching in
-- place (how Studio and this headless session stand in for the teleport to a kitchen
-- server). There are no players in a Luau Execution session, so chefs are user ids whose
-- positions the test supplies through Hub._debug().deps.
local CollectionService = game:GetService("CollectionService")
local HttpService = game:GetService("HttpService")
local Lighting = game:GetService("Lighting")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

local Shared = ReplicatedStorage.Shared
local Server = ServerScriptService.Server
local Config = require(Shared.Config)
local Net = require(Shared.Net)
local Palette = require(Shared.Palette)
local Mode = require(Server.Mode)

local failures = {}
local function check(label, ok, detail)
	if not ok then
		table.insert(failures, label .. (if detail ~= nil then ": " .. tostring(detail) else ""))
	end
end

Net.setup()
local ORDER = { "Chefs", "Data", "Wallet", "Kitchen", "Shop", "Party", "Round", "Hub" }
local systems = {}
for _, name in ORDER do
	systems[name] = require(Server.Systems[name])
end
for _, name in ORDER do
	systems[name].init()
end
systems.Wallet._debug().useMemory()
-- Round.start and Hub.start are skipped: the test drives their steps itself.
for _, name in { "Chefs", "Data", "Kitchen", "Party" } do
	task.spawn(systems[name].start)
end
local Round, Hub, Party = systems.Round, systems.Hub, systems.Party

check("a public server starts as the plaza", Mode.get() == "hub", Mode.get())
Round._debug().toHub()
Hub._debug().open()

local state = ReplicatedStorage:FindFirstChild("RoundState")
local plaza = workspace:FindFirstChild("Plaza")
check("phase is hub", state and state:GetAttribute("Phase") == "hub")
check("plaza is built", plaza ~= nil)
check("no kitchen in the plaza", workspace:FindFirstChild("Kitchen") == nil)
check(
	"plaza lighting",
	math.abs(Lighting.Brightness - Palette.lit(Palette.theme("plaza")).brightness) < 0.01,
	Lighting.Brightness
)

local hub = Hub._debug()
local built = hub.built
local out = { parts = #plaza:GetDescendants(), pads = {}, notices = {} }

-- Layout ----------------------------------------------------------------------------
local halfW, halfD = built.width / 2, built.depth / 2
local tagged = CollectionService:GetTagged(Config.TAG_PAD)
check("a queue per size", #built.pads == #Config.QUEUE_SIZES and #tagged == #built.pads, #tagged)
check("room for a full server to arrive", #built.spawns >= Config.HUB_PLAYERS, #built.spawns)

-- things chefs cannot walk through, as circles/boxes on the floor plan
local obstacles = {}
for _, d in plaza:GetDescendants() do
	if d:IsA("BasePart") and d.CanCollide and (d.Name == "Obstacle" or d.Name == "Stall") then
		local half = d.Size / 2
		if d.Name == "Obstacle" then
			table.insert(obstacles, { pos = d.Position, radius = half.Y })
		else
			table.insert(obstacles, { pos = d.Position, hx = half.X, hz = half.Z })
		end
	end
end
local function blocked(pos, clearance)
	if math.abs(pos.X) > halfW - clearance or math.abs(pos.Z) > halfD - clearance then
		return "outside the court"
	end
	for _, o in obstacles do
		local dx, dz = math.abs(pos.X - o.pos.X), math.abs(pos.Z - o.pos.Z)
		if o.radius then
			if math.sqrt(dx * dx + dz * dz) < o.radius + clearance then
				return "inside an obstacle"
			end
		elseif dx < o.hx + clearance and dz < o.hz + clearance then
			return "inside a stall"
		end
	end
	return nil
end

local sizes = {}
for index, pad in built.pads do
	sizes[index] = pad.size
	local model = pad.model
	check("pad " .. index .. " size attribute", model:GetAttribute("Size") == pad.size)
	check("pad " .. index .. " starts open", model:GetAttribute("State") == "open")
	check("pad " .. index .. " starts empty", model:GetAttribute("Members") == "")
	-- every point of the pad's edge must be standable
	for step = 0, 7 do
		local angle = step / 8 * math.pi * 2
		local edge = pad.position
			+ Vector3.new(math.cos(angle), 0, math.sin(angle)) * (pad.radius - 1)
		check("pad " .. index .. " edge is clear", blocked(edge, 1) == nil, blocked(edge, 1))
	end
	for other = index + 1, #built.pads do
		local gap = (built.pads[other].position - pad.position).Magnitude
		check("pads " .. index .. "/" .. other .. " apart", gap > pad.radius * 2 + 3, gap)
	end
end
table.sort(sizes)
check(
	"sizes are 1, 1, 2, 2, 3, 3, 4, 4",
	table.concat(sizes, ",") == "1,1,2,2,3,3,4,4",
	table.concat(sizes, ",")
)

for index, spawn in built.spawns do
	local pos = spawn.Position
	check("spawn " .. index .. " is clear", blocked(pos, 1.5) == nil, blocked(pos, 1.5))
	for _, pad in built.pads do
		local gap = (Vector3.new(pos.X, 0, pos.Z) - pad.position).Magnitude
		check("spawn " .. index .. " is not on a queue", gap > pad.radius + 3, gap)
	end
end

-- Queues ------------------------------------------------------------------------------
local positions = {}
local friends = {}
local notices = {}
local launches = {}
local launchResult = true
local deps = hub.deps
deps.positions = function()
	return table.clone(positions)
end
deps.friends = function(a, b)
	task.wait(0.05) -- the real call yields too
	return friends[a .. ":" .. b] == true or friends[b .. ":" .. a] == true
end
deps.notify = function(userId, code)
	table.insert(notices, userId .. ":" .. code)
end
-- a held chef is stood on their spot of the table; a released one may walk again
local holds = {}
deps.hold = function(userId, held, spot)
	holds[userId] = held
	if held and spot then
		positions[userId] = spot + Vector3.new(0, 3, 0)
	end
end
local realLaunch = deps.launch
deps.launch = function(launch)
	table.insert(launches, launch)
	task.wait(0.1)
	return launchResult
end

local function padOfSize(size, nth)
	local seen = 0
	for _, pad in built.pads do
		if pad.size == size then
			seen += 1
			if seen == (nth or 1) then
				return pad
			end
		end
	end
	error("no pad of size " .. size)
end
local function members(pad)
	return pad.model:GetAttribute("Members")
end
local function stand(userId, pad, offset)
	positions[userId] = pad.position + (offset or Vector3.zero) + Vector3.new(0, 3, 0)
end
local function scan(times)
	for _ = 1, times or 1 do
		hub.scan()
		task.wait(0.06)
	end
end
local function noticed(text)
	local n = 0
	for _, entry in notices do
		if entry == text then
			n += 1
		end
	end
	return n
end

local trio, duo, solo = padOfSize(3), padOfSize(2), padOfSize(1)
local A, B, C, D = 101, 102, 103, 104

-- walking in and out
positions[A] = built.spawns[1].Position
scan()
check("standing at the spawn joins nothing", members(trio) == "" and members(solo) == "")
stand(A, trio)
scan()
check("first chef joins", members(trio) == "101", members(trio))
check("joining is announced to the chef", noticed("101:queue_joined") == 1)
stand(B, trio, Vector3.new(2, 0, 0))
scan()
check("second chef joins behind the leader", members(trio) == "101,102", members(trio))
stand(A, trio, Vector3.new(trio.radius + 0.5, 0, 0)) -- on the rim: still in
scan()
check("the rim still counts", members(trio) == "101,102", members(trio))
check("a queued chef is held on the table", holds[A] == true and holds[B] == true)
stand(A, trio, Vector3.new(trio.radius + 3, 0, 0))
scan()
check("walking off does not leave the queue", members(trio) == "101,102", members(trio))
check(
	"they are put back on the plate",
	(positions[A] - trio.position).Magnitude < trio.radius + 3.5,
	tostring(positions[A])
)
hub.release(A, "queue_left")
check("Leave queue leaves; the next chef leads", members(trio) == "102", members(trio))
check("and lets them walk", holds[A] == false and noticed("101:queue_left") == 1)
scan(2)
check("still standing there, they are not taken straight back", members(trio) == "102")
stand(A, trio, Vector3.new(30, 0, 30))
scan()
stand(A, trio)
scan()
check("step off and on again: back in, now second", members(trio) == "102,101", members(trio))

-- the leader's lock
friends["102:104"] = true
hub.requestLock(A, true)
scan(3)
check("only the leader can lock", trio.model:GetAttribute("FriendsOnly") == false)
hub.requestLock(B, true)
scan(3)
check("leader locks the queue", trio.model:GetAttribute("FriendsOnly") == true)
check("a non-friend is sent away by the lock", members(trio) == "102", members(trio))
check("and told why", noticed("101:queue_friends") == 1, table.concat(notices, " "))
scan(2)
check("they do not hop straight back in", members(trio) == "102", members(trio))
stand(C, trio, Vector3.new(-2, 0, 0))
scan(4)
check("a stranger cannot join a locked queue", members(trio) == "102", members(trio))
check("the stranger is told once", noticed("103:queue_friends") == 1, noticed("103:queue_friends"))
stand(D, trio, Vector3.new(0, 0, 2))
scan(4)
check("a friend can", members(trio) == "102,104", members(trio))
hub.requestLock(B, false)
scan()
check("unlocking lets the stranger in", members(trio) == "102,104,103", members(trio))
check("a full queue counts down", trio.model:GetAttribute("State") == "countdown")
check(
	"countdown length",
	math.abs(
		trio.model:GetAttribute("LaunchAt") - workspace:GetServerTimeNow() - Config.QUEUE_COUNTDOWN
	) < 1.5
)
-- a solo queue cannot be joined by a second chef
stand(A, solo)
scan()
check("solo queue takes one", members(solo) == "101", members(solo))
positions[105] = solo.position + Vector3.new(1, 3, 0)
scan(2)
check("and no more", members(solo) == "101" and noticed("105:queue_full") == 1, members(solo))

-- a table for four fills with four, and each chef gets their own spot on the plate
local squad = padOfSize(4)
check("the plaza has a squad table", squad ~= nil and squad.size == 4)
for offset, userId in { 201, 202, 203, 204, 205 } do
	positions[userId] = squad.position + Vector3.new(offset - 3, 3, 0)
	scan()
end
check("four chefs fit", members(squad) == "201,202,203,204", members(squad))
check("a fifth is told it is full", noticed("205:queue_full") == 1)
check("a full squad counts down", squad.model:GetAttribute("State") == "countdown")
local apart = true
for _, a in { 201, 202, 203, 204 } do
	for _, b in { 201, 202, 203, 204 } do
		if a ~= b and (positions[a] - positions[b]).Magnitude < 2 then
			apart = false
		end
	end
end
check("and they stand apart on it", apart)
for _, userId in { 201, 202, 203, 204 } do
	hub.release(userId, nil)
end
positions[201], positions[202], positions[203], positions[204], positions[205] =
	nil, nil, nil, nil, nil
scan()
check("the squad table empties again", members(squad) == "", members(squad))
positions[105] = nil
hub.release(A, "queue_left")
scan()
check(
	"leaving a solo queue cancels it",
	members(solo) == "" and solo.model:GetAttribute("State") == "open"
)

-- launch: the party leaves
task.wait(Config.QUEUE_COUNTDOWN + 0.4)
scan()
task.wait(0.3)
check("the full queue launches", #launches == 1, #launches)
if launches[1] then
	check("leader is the first chef in", launches[1].leader == B, launches[1].leader)
	check("party travels in queue order", table.concat(launches[1].members, ",") == "102,104,103")
end
check("the pad is closed while launching", trio.model:GetAttribute("State") == "launching")
stand(A, trio)
scan(2)
check("nobody joins a launching queue", noticed("101:queue_busy") == 1, table.concat(notices, " "))
stand(A, trio, Vector3.new(30, 0, 30))
positions[B], positions[C], positions[D] = nil, nil, nil -- they have gone to their kitchen
task.wait(1.2)
scan()
check("the pad reopens once the party has gone", trio.model:GetAttribute("State") == "open")
check("and is empty", members(trio) == "", members(trio))

-- launch: the leader starts early, and the kitchen server cannot be opened
launchResult = false
stand(A, duo)
scan()
hub.requestStart(A)
check("early start begins a short countdown", duo.model:GetAttribute("State") == "countdown")
task.wait(Config.QUEUE_START_DELAY + 0.4)
scan()
task.wait(0.4)
check("the early start launches", #launches == 2 and launches[2].leader == A, #launches)
check("a failed launch is reported", noticed("101:launch_failed") == 1, table.concat(notices, " "))
check("and frees the pad", duo.model:GetAttribute("State") == "open" and members(duo) == "")
scan(2)
check("without bouncing the chef straight back in", members(duo) == "", members(duo))
check("the stranded chef can walk", holds[A] == false)
stand(A, duo, Vector3.new(30, 0, 30))
scan()
stand(A, duo)
scan()
check("stepping off and on queues again", members(duo) == "101", members(duo))
check(
	"a failed launch let the chef walk again, and queueing holds them once more",
	holds[A] == true
)
hub.release(A, "queue_left")
stand(A, duo, Vector3.new(30, 0, 30))
scan()

for index, pad in built.pads do
	out.pads[index] = { size = pad.size, x = pad.position.X, z = pad.position.Z }
end
out.notices = notices

-- Launching in place ---------------------------------------------------------------
-- With no other server to go to, the plaza closes and this server becomes the party's.
deps.launch = realLaunch
check("this session cannot teleport", Mode.canTeleport() == false)
stand(A, solo)
scan()
task.wait(Config.QUEUE_COUNTDOWN + 0.4)
scan()
task.wait(0.5)
check("the server became a kitchen server", Mode.get() == "party", Mode.get())
check("plaza removed", workspace:FindFirstChild("Plaza") == nil)
check("kitchen loaded", workspace:FindFirstChild("Kitchen") ~= nil)
check("lobby phase", state:GetAttribute("Phase") == "lobby", state:GetAttribute("Phase"))
do
	local record = Party._debug().record
	check("party is remembered", record ~= nil and record.size == 1 and record.leader == 101)
end
check(
	"party list is published",
	typeof(HttpService:JSONDecode(state:GetAttribute("Party"))) == "table"
)
check("no queue pads left behind", #CollectionService:GetTagged(Config.TAG_PAD) == 0)

-- and "Leave" brings everyone home
Party._debug().sendHome(nil)
task.wait(0.3)
check("back to the plaza", Mode.get() == "hub" and workspace:FindFirstChild("Plaza") ~= nil)
check("kitchen unloaded", workspace:FindFirstChild("Kitchen") == nil)
check("phase is hub again", state:GetAttribute("Phase") == "hub", state:GetAttribute("Phase"))
check("fresh queues", #CollectionService:GetTagged(Config.TAG_PAD) == #Config.QUEUE_SIZES)

-- A party record that is not ours is ignored
-- Who may come into a kitchen server
check("the plaza takes anyone", Party.allowed(5, nil, nil, false))
check("a kitchen takes its party", Party.allowed(5, { 4, 5 }, nil, true))
check("and nobody else", not Party.allowed(6, { 4, 5 }, nil, true))
check(
	"not even one who was let in by mistake",
	not Party.allowed(6, { 4, 5 }, { [6] = true }, true)
)
check(
	"a party member running late still gets in mid-round",
	Party.allowed(5, { 4, 5 }, { [4] = true }, true)
)
check("with no record, the door is open until a round starts", Party.allowed(7, nil, nil, true))
check("then shut to newcomers", not Party.allowed(7, nil, { [4] = true }, true))
check("but not to those already cooking", Party.allowed(4, nil, { [4] = true }, true))
local sanitize = Party._debug().sanitize
check("good record", sanitize({ leader = 5, members = { 5, 6 }, size = 2 }) ~= nil)
check("leader must be a member", sanitize({ leader = 9, members = { 5, 6 } }) == nil)
check("members must be numbers", sanitize({ leader = 5, members = { 5, "x" } }) == nil)
check("junk is ignored", sanitize("hello") == nil and sanitize({}) == nil)
do
	local ok, value = pcall(sanitize, { leader = 5, members = { a = 5, b = 6 } })
	check("a members table that is not a list is refused, not an error", ok and value == nil, value)
end

-- A fresh kitchen server holds the lead until its party is together
do
	local debug = Party._debug()
	debug.setGathered(false)
	check("nobody leads while the party gathers", Party.leader() == nil)
	check("no leader is published", state:GetAttribute("Leader") == 0, state:GetAttribute("Leader"))
	debug.setGathered(true)
end

out.failures = failures
return HttpService:JSONEncode(out)
