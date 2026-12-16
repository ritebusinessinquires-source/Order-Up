-- Engine check (python3 tools/oc.py run tests/engine/round.luau): boots the real server
-- systems in a headless session and walks one round: lobby -> countdown -> service
-- (cook and serve the first order through the real Sim/View/OrderBook) -> results.
-- There are no players in a Luau Execution session, so the round is driven through
-- Round._debug() rather than through remotes.
local HttpService = game:GetService("HttpService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local ServerScriptService = game:GetService("ServerScriptService")

local Shared = ReplicatedStorage.Shared
local Server = ServerScriptService.Server
local Items = require(Shared.Items)
local Levels = require(Shared.Levels)
local Net = require(Shared.Net)
local Recipes = require(Shared.Recipes)

local failures = {}
local function check(label, ok, detail)
	if not ok then
		table.insert(failures, label .. (if detail then ": " .. tostring(detail) else ""))
	end
end

Net.setup()
local systems = {}
for _, name in { "Chefs", "Data", "Wallet", "Kitchen", "Shop", "Round" } do
	systems[name] = require(Server.Systems[name])
end
for _, name in { "Chefs", "Data", "Wallet", "Kitchen", "Shop", "Round" } do
	systems[name].init()
end
systems.Wallet._debug().useMemory()
-- Round.start() is skipped: its Heartbeat sends an empty server back to the lobby.
for _, name in { "Chefs", "Data", "Kitchen" } do
	task.spawn(systems[name].start)
end
local Round, Kitchen = systems.Round, systems.Kitchen

local beats = 0
local conn = RunService.Heartbeat:Connect(function()
	beats += 1
end)
task.wait(0.5)
conn:Disconnect()

local state = ReplicatedStorage:FindFirstChild("RoundState")
check("RoundState folder", state ~= nil)
local remotes = {}
for _, d in ReplicatedStorage:GetDescendants() do
	if d:IsA("RemoteEvent") then
		table.insert(remotes, d.Name)
	end
end
table.sort(remotes)

Round._debug().setDone(false) -- every kitchen open, until the test of the locks
Round._debug().toLobby()
check("lobby phase", state:GetAttribute("Phase") == "lobby", state:GetAttribute("Phase"))
check("practice kitchen active", workspace.Kitchen:GetAttribute("Active") == true)

local out = { beats = beats, remotes = remotes, levels = {} }

local function find(sim, kind, ingredient)
	for _, s in sim.stations do
		local right = s.kind == kind and (not ingredient or s.ingredient == ingredient)
		-- (a counter means a free one: the extinguisher rests on one of them)
		if right and s.reachable and (kind ~= "counter" or not s.item) then
			return s
		end
	end
	error("no " .. kind .. " " .. tostring(ingredient))
end
local function run(sim, seconds)
	local t = 0
	while t < seconds do
		sim:step(0.05)
		t += 0.05
	end
end

-- Some twists shut things for a while (a pantry whose turn it is not, counters under
-- their glass cases): a chef waits for the station to open, then does what they came for.
local function grabWhenOpen(sim, stationId)
	for _ = 1, 800 do
		local station = sim:getStation(stationId)
		local state = sim.state
		local shut = (
			station.kind == "crate"
			and state.openCrates ~= 0
			and station.group ~= state.openCrates
		) or (station.kind == "counter" and state.lids)
		if not shut then
			break
		end
		sim:step(0.05)
	end
	return sim:grab(1, stationId)
end

for _, level in Levels.list do
	local dbg = Round._debug()
	dbg.beginRound(level)
	check(
		level.id .. " countdown",
		state:GetAttribute("Phase") == "countdown",
		state:GetAttribute("Phase")
	)
	check(level.id .. " kitchen frozen", workspace.Kitchen:GetAttribute("Active") == false)
	check(level.id .. " level attr", workspace.Kitchen:GetAttribute("LevelId") == level.id)
	dbg.startService()
	check(level.id .. " playing", state:GetAttribute("Phase") == "playing")

	local book = Round._debug().book
	local loaded = Kitchen._current()
	local sim = loaded.sim
	sim:addPlayer(1)
	-- first order shows up after the opening delay
	local events = {}
	for _ = 1, 60 do
		for _, e in book:step(0.05) do
			table.insert(events, e.kind .. ":" .. e.order.recipe)
		end
	end
	check(level.id .. " first order", #book.orders >= 1, #book.orders)

	local served = {}
	for round = 1, 2 do
		local order = book.orders[1]
		if not order then
			break
		end
		local recipe = Recipes.get(order.recipe)
		local rack = find(sim, "rack")
		check(level.id .. " plate", sim:grab(1, rack.id))
		local spot = find(sim, "counter")
		local plate = sim:getPlayer(1).held
		check(level.id .. " plate down", grabWhenOpen(sim, spot.id))
		-- (a rocking deck or a poltergeist can move the plate: go to wherever it is now)
		local function plateSpot()
			return if plate and plate.holder.kind == "station" then plate.holder.id else spot.id
		end
		for _, part in recipe.parts do
			local def = Items.get(part)
			check(level.id .. " take " .. part, grabWhenOpen(sim, find(sim, "crate", part).id))
			if def.chopTime then
				local board = find(sim, "board")
				sim:grab(1, board.id)
				sim:use(1, board.id)
				run(sim, def.chopTime + 0.3)
				sim:grab(1, board.id)
			end
			if def.cook then
				local cooker = find(sim, def.cook.station)
				sim:grab(1, cooker.id)
				run(sim, def.cook.time + 0.3)
				sim:grab(1, cooker.id)
			end
			check(level.id .. " plate " .. part, grabWhenOpen(sim, plateSpot()))
		end
		check(level.id .. " lift dish", grabWhenOpen(sim, plateSpot()))
		local before = book.score
		-- where windows take turns, a chef walks to the one that is open
		local window = find(sim, "pass")
		local open = sim.state.openGroup
		for _, station in sim.stations do
			if
				station.kind == "pass"
				and station.reachable
				and open ~= 0
				and station.group == open
			then
				window = station
			end
		end
		check(level.id .. " serve", sim:grab(1, window.id))
		table.insert(served, { recipe = order.recipe, gained = book.score - before })
		check(level.id .. " scored", book.score > before, book.score)
		for _ = 1, 140 do
			book:step(0.05)
		end
		run(sim, 7) -- plate comes back
	end

	check(
		level.id .. " score attr",
		state:GetAttribute("Score") == book.score,
		state:GetAttribute("Score")
	)
	local rack = find(sim, "rack")
	local plateInfo = { clean = rack.clean, dirty = rack.dirty }
	for _, s in sim.stations do
		if s.kind == "return" then
			plateInfo.returned = s.dirty
		end
	end

	dbg.finish()
	check(level.id .. " results phase", state:GetAttribute("Phase") == "results")
	local results = HttpService:JSONDecode(state:GetAttribute("Results"))
	out.levels[level.id] = {
		served = served,
		results = results,
		thresholds = HttpService:JSONDecode(state:GetAttribute("Thresholds")),
		plates = plateInfo,
		events = events,
	}
end

-- Difficulty: the leader's mode reaches the round, its order book and its results
do
	local dbg = Round._debug()
	local diner = Levels.get("diner")
	local paces = {}
	for _, index in { 1, 2, 4 } do
		dbg.setMode(index)
		dbg.beginRound(diner)
		check(
			"mode " .. index .. " published",
			state:GetAttribute("Mode") == index,
			state:GetAttribute("Mode")
		)
		dbg.startService()
		local book = Round._debug().book
		paces[index] = { patience = book.patience, interval = book.interval, rail = book.maxOrders }
		book.score = 100000 -- far past every star
		dbg.finish()
		local results = HttpService:JSONDecode(state:GetAttribute("Results"))
		check("mode " .. index .. " in the results", results.mode == index, results.mode)
		check(
			"mode " .. index .. " stars",
			results.stars == ({ 2, 3, 4, 5 })[index], -- Chill tops out at 2; Inferno adds 2
			results.stars
		)
	end
	check(
		"chill is calmer than normal, inferno wilder",
		paces[1].patience > paces[2].patience
			and paces[2].patience > paces[4].patience
			and paces[1].interval > paces[2].interval
			and paces[2].interval > paces[4].interval
			and paces[4].rail == paces[2].rail + 1,
		HttpService:JSONEncode(paces)
	)
	dbg.setMode(2)
end

Round._debug().toLobby()
check("back to lobby", state:GetAttribute("Phase") == "lobby")
out.failures = failures
return out
