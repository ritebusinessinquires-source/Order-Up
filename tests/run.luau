--!nocheck
-- Headless logic tests:  lune run tests/run  (the harness builds the place first)
local process = require("@lune/process")
local h = require("./harness")

local Shared = h.path("ReplicatedStorage/Shared")
local Kitchen = h.path("ServerScriptService/Server/Kitchen")

local Levels = h.require(Shared.Levels)
local Grid = h.require(Shared.Util.Grid)
local Recipes = h.require(Shared.Recipes)
local Items = h.require(Shared.Items)
local Config = h.require(Shared.Config)
local Sim = h.require(Kitchen.Sim)
local OrderBook = h.require(Kitchen.OrderBook)
local QueueBook = h.require(h.path("ServerScriptService/Server/Hub").QueueBook)
local Ledger = h.require(h.path("ServerScriptService/Server/Shop").Ledger)
local Store = h.require(Shared.Store)
local Gadgets = h.require(Shared.Gadgets)

local function newSim(levelId)
	local level = Levels.get(levelId)
	local parsed = Grid.parse(level)
	local log = { fx = {}, served = {}, phases = {}, created = 0, removed = 0 }
	local sim = Sim.new(level, parsed, {
		itemCreated = function()
			log.created += 1
		end,
		itemChanged = function() end,
		itemMoved = function() end,
		itemRemoved = function()
			log.removed += 1
		end,
		stationChanged = function() end,
		playerChanged = function() end,
		fx = function(name)
			table.insert(log.fx, name)
		end,
		served = function(_, _, contents)
			table.insert(log.served, contents)
		end,
		twist = function(phase)
			table.insert(log.phases, phase)
		end,
	})
	sim:addPlayer(1)
	return sim, parsed, log, level
end

local function find(sim, kind, ingredient)
	for _, s in sim.stations do
		local right = s.kind == kind and (not ingredient or s.ingredient == ingredient)
		-- (a counter means a free one: the extinguisher is resting on one of them)
		if right and s.reachable and (kind ~= "counter" or not s.item) then
			return s
		end
	end
	error(`no reachable {kind} {ingredient or ""}`)
end

-- The counter the extinguisher is on.
local function toolCounter(sim)
	local tool = sim.tool
	h.truthy(tool and tool.holder.kind == "station", "the extinguisher is on a worktop")
	return sim:getStation(tool.holder.id)
end

-- Cooks a patty on the diner's grill and leaves it there until it burns.
local function burnPatty(sim)
	local grill = find(sim, "grill")
	sim:grab(1, find(sim, "crate", "patty").id)
	sim:grab(1, grill.id)
	local cook = Items.get("patty").cook
	local t = 0
	while t < cook.time + cook.burn + 0.2 do
		sim:step(0.05)
		t += 0.05
	end
	return grill
end

local function findAll(sim, kind)
	local out = {}
	for _, s in sim.stations do
		if s.kind == kind and s.reachable then
			table.insert(out, s)
		end
	end
	return out
end

local function run(sim, seconds)
	local t = 0
	while t < seconds do
		sim:step(0.05)
		t += 0.05
	end
end

print("levels")
for _, level in Levels.list do
	h.test(`{level.id}: map is well formed`, function()
		local parsed = Grid.parse(level)
		for _, row in level.map do
			h.eq(#row, parsed.width, "row width")
		end
		h.truthy(#parsed.spawns >= 4, "four spawns")
		-- every floor cell reachable from the first spawn
		local seen, queue = {}, { parsed.spawns[1] }
		seen[parsed.spawns[1].z * parsed.width + parsed.spawns[1].x] = true
		local count = 0
		while #queue > 0 do
			local c = table.remove(queue)
			count += 1
			for _, o in Grid.OFFSET do
				local x, z = c.x + o.x, c.z + o.z
				local key = z * parsed.width + x
				if Grid.isFloor(parsed, x, z) and not seen[key] then
					seen[key] = true
					table.insert(queue, { x = x, z = z })
				end
			end
			-- portals count as a way through
			for _, portal in parsed.portals do
				local key = portal.toZ * parsed.width + portal.toX
				if portal.x == c.x and portal.z == c.z and not seen[key] then
					seen[key] = true
					table.insert(queue, { x = portal.toX, z = portal.toZ })
				end
			end
		end
		h.eq(count, #parsed.floor, "connected floor cells")
	end)

	h.test(`{level.id}: the extinguisher starts somewhere a cook can get at it`, function()
		local sim, parsed = newSim(level.id)
		local home = toolCounter(sim)
		h.eq(home.id, sim.toolHome, "on its own counter")
		h.truthy(home.kind == "counter" and home.reachable, "a counter with floor beside it")
		local plainFloor = false
		for _, o in Grid.OFFSET do
			local x, z = home.x + o.x, home.z + o.z
			local ch = Grid.charAt(parsed, x, z)
			-- (not a portal pad or the drawbridge: standing there is not an option)
			if ch == "." or (ch >= "1" and ch <= "9") then
				plainFloor = true
			end
			local near = Grid.stationAt(parsed, x, z)
			h.truthy(
				not near or (near.kind ~= "grill" and near.kind ~= "pot"),
				"not beside a burner"
			)
		end
		h.truthy(plainFloor, "reachable from ordinary floor")
	end)

	h.test(`{level.id}: every dish can be cooked with the stations present`, function()
		local parsed = Grid.parse(level)
		local have = {}
		for _, s in parsed.stations do
			if s.reachable then
				have[s.kind] = true
				if s.kind == "crate" then
					have["crate:" .. s.ingredient] = true
				end
			end
		end
		h.truthy(have.pass and have.rack and have.trash, "pass, rack, trash")
		if have["return"] then
			h.truthy(have.sink, "a return needs a sink")
		end
		for _, recipeId in level.recipes do
			local recipe = Recipes.get(recipeId)
			h.truthy(recipe, "recipe " .. recipeId)
			for _, part in recipe.parts do
				local def = Items.get(part)
				h.truthy(def, "ingredient " .. part)
				h.truthy(have["crate:" .. part], "crate for " .. part)
				if def.chopTime then
					h.truthy(have.board, "board")
				end
				if def.cook then
					h.truthy(have[def.cook.station], def.cook.station)
				end
			end
		end
	end)
end

print("kitchen")
h.test("cook and serve a full burger", function()
	local sim, _, log = newSim("diner")
	local grill, board = find(sim, "grill"), find(sim, "board")
	local counter = find(sim, "counter")

	h.truthy(sim:grab(1, find(sim, "crate", "patty").id), "take patty")
	h.truthy(sim:grab(1, grill.id), "patty on grill")
	h.truthy(sim:grab(1, find(sim, "crate", "lettuce").id), "take lettuce")
	h.truthy(sim:grab(1, board.id), "lettuce on board")
	h.truthy(sim:use(1, board.id), "start chopping")
	run(sim, 2.5)
	h.eq(board.item.state, "chopped", "lettuce state")
	h.eq(sim:getPlayer(1).using, nil, "chopping finished")

	h.truthy(sim:grab(1, find(sim, "rack").id), "take plate")
	h.truthy(sim:grab(1, find(sim, "crate", "bun").id), "bun straight onto plate")
	h.truthy(sim:grab(1, board.id), "lettuce onto plate")
	h.eq(board.item, nil, "board is empty")
	run(sim, 6)
	h.eq(grill.item.state, "cooked", "patty state")
	h.truthy(sim:grab(1, grill.id), "patty onto plate")
	h.eq(#sim:getPlayer(1).held.contents, 3, "plate contents")

	h.truthy(sim:grab(1, counter.id), "park plate on a counter")
	h.truthy(sim:grab(1, counter.id), "pick it back up")
	h.truthy(sim:grab(1, find(sim, "pass").id), "serve")
	h.eq(#log.served, 1, "served count")
	h.eq(Recipes.key(log.served[1]), "bun+lettuce+patty", "served dish")
	h.eq(sim:getPlayer(1).held, nil, "hands empty after serving")

	local rack = find(sim, "rack")
	h.eq(rack.clean, 3, "plates left on rack")
	run(sim, Config.PLATE_RETURN_DELAY + 0.5)
	h.eq(rack.clean, 4, "plate came back clean (no sink in this kitchen)")
end)

h.test("food left on the heat burns, sets the burner alight and has to be put out", function()
	local sim, _, log = newSim("diner")
	local grill = find(sim, "grill")
	sim:grab(1, find(sim, "crate", "patty").id)
	sim:grab(1, grill.id)
	run(sim, 8.2)
	local mode = sim:progressOf(grill)
	h.eq(mode, "ready", "mode after cooking")
	run(sim, 9.5)
	h.eq(grill.item.state, "burnt", "state")
	h.truthy(grill.burning, "the grill is on fire")
	h.eq((sim:progressOf(grill)), "fire", "mode while burning")
	h.eq(sim:grab(1, grill.id), false, "nothing comes off a burning grill")
	h.eq(sim:use(1, grill.id), false, "bare hands do not put a fire out")

	local home = toolCounter(sim)
	h.eq(home.kind, "counter", "the extinguisher starts on a counter")
	h.truthy(sim:grab(1, home.id), "pick up the extinguisher")
	h.eq(sim:getPlayer(1).held.kind, "tool", "holding it")
	h.truthy(sim:use(1, grill.id), "spray the fire")
	local _, _, rate = sim:progressOf(grill)
	h.truthy(rate > 0, "the fire is dying down")
	run(sim, Config.DOUSE_TIME + 0.2)
	h.eq(grill.burning, false, "the fire is out")
	h.eq(sim:getPlayer(1).using, nil, "spraying stops by itself")
	h.truthy(table.find(log.fx, "fire") and table.find(log.fx, "fire_out"), "both announced")
	h.eq((sim:progressOf(grill)), "burnt", "the food is still burnt")

	h.eq(sim:grab(1, grill.id), false, "the extinguisher does not go on a burner")
	h.eq(sim:grab(1, find(sim, "trash").id), false, "or in the bin")
	h.eq(sim:grab(1, find(sim, "pass").id), false, "or out to a customer")
	h.truthy(sim:grab(1, home.id), "put it back down")
	sim:grab(1, find(sim, "rack").id)
	h.eq(sim:grab(1, grill.id), false, "plate refuses burnt food")
	sim:grab(1, find(sim, "rack").id) -- put the plate back
	h.truthy(sim:grab(1, grill.id), "pick burnt patty by hand")
	h.truthy(sim:grab(1, find(sim, "trash").id), "bin it")
	h.eq(sim:getPlayer(1).held, nil, "hands empty")
end)

h.test("a fire nobody tends spreads along the worktop, but never traps the extinguisher", function()
	local sim = newSim("diner")
	local grill = burnPatty(sim)
	local home = toolCounter(sim)
	local function burning()
		local list = {}
		for _, s in sim.stations do
			if s.burning then
				table.insert(list, s)
			end
		end
		return list
	end
	h.eq(#burning(), 1, "one fire to begin with")
	run(sim, Config.FIRE_SPREAD + 0.2)
	h.eq(#burning(), 2, "it caught the next worktop")
	local second
	for _, s in burning() do
		if s ~= grill then
			second = s
		end
	end
	h.eq(math.abs(second.x - grill.x) + math.abs(second.z - grill.z), 1, "right beside it")
	run(sim, 240)
	h.truthy(#burning() > 4, "left alone it keeps going")
	for _, s in burning() do
		local worktop = s.kind == "counter"
			or s.kind == "board"
			or s.kind == "grill"
			or s.kind == "pot"
		h.truthy(worktop, `only worktops and burners burn, not a {s.kind}`)
		h.truthy(s.reachable, "and only ones a chef can stand at and spray")
	end
	h.eq(home.burning, false, "the extinguisher's counter never catches")
	h.truthy(sim:grab(1, home.id), "so it can always be picked up")
	-- one press per fire, and every one of them can be put out
	for _ = 1, 60 do
		local list = burning()
		if #list == 0 then
			break
		end
		h.truthy(sim:use(1, list[1].id), "spray")
		run(sim, Config.DOUSE_TIME + 0.1)
	end
	h.eq(#burning(), 0, "the kitchen is saved")
end)

h.test("a fire stops the chef working there, and the extinguisher outlives its holder", function()
	local sim = newSim("diner")
	local board = find(sim, "board")
	sim:grab(1, find(sim, "crate", "lettuce").id)
	sim:grab(1, board.id)
	sim:use(1, board.id)
	run(sim, 0.5)
	h.eq(sim:getPlayer(1).using, board.id, "chopping")
	-- (a fire reaching the board, without waiting for one to spread there)
	board.burning = true
	sim:stopUse(1)
	h.eq(sim:use(1, board.id), false, "no chopping on a burning board")
	h.eq(sim:grab(1, board.id), false, "and the lettuce stays where it is")
	local before = board.progress
	run(sim, 1)
	h.eq(board.progress, before, "nothing gets chopped meanwhile")

	sim:addPlayer(2)
	local home = toolCounter(sim)
	h.truthy(sim:grab(2, home.id), "second chef takes the extinguisher")
	h.truthy(sim:use(2, board.id), "and sprays the board")
	sim:removePlayer(2)
	h.eq(board.user, nil, "nobody is spraying any more")
	h.eq(toolCounter(sim).id, home.id, "the extinguisher is back on its counter")
	h.truthy(board.burning, "the fire is still there")
end)

h.test("plates reject ingredients that lead to no dish", function()
	local sim = newSim("canyon")
	local boards = findAll(sim, "board")
	local function chopped(ingredient, board)
		sim:grab(1, find(sim, "crate", ingredient).id)
		sim:grab(1, board.id)
		sim:use(1, board.id)
		run(sim, 2.5)
		h.eq(board.item.state, "chopped", ingredient .. " chopped")
	end
	chopped("tomato", boards[1])
	chopped("pepper", boards[2])
	sim:grab(1, find(sim, "rack").id)
	h.truthy(sim:grab(1, boards[1].id), "tomato on plate")
	-- tomato only appears in The Supreme, which has no pepper
	h.eq(sim:grab(1, boards[2].id), false, "pepper refused")
	h.truthy(sim:grab(1, find(sim, "crate", "tortilla").id), "tortilla accepted")
	h.eq(sim:grab(1, find(sim, "crate", "tortilla").id), false, "no duplicates")
	-- raw ingredients that need prep are refused
	local counter = find(sim, "counter")
	sim:grab(1, counter.id) -- park the plate
	sim:grab(1, find(sim, "crate", "cheese").id)
	h.eq(sim:grab(1, counter.id), false, "raw cheese refused")
	-- binning a plate empties it but keeps the plate
	sim:grab(1, find(sim, "trash").id)
	sim:grab(1, counter.id)
	h.truthy(sim:grab(1, find(sim, "trash").id), "scrape plate")
	h.eq(#sim:getPlayer(1).held.contents, 0, "plate emptied")
end)

h.test("cookers only accept the right ingredient in the right state", function()
	local sim = newSim("canyon")
	local grill, board = find(sim, "grill"), find(sim, "board")
	sim:grab(1, find(sim, "crate", "steak").id)
	h.eq(sim:grab(1, grill.id), false, "raw steak must be chopped first")
	sim:grab(1, board.id)
	sim:use(1, board.id)
	run(sim, 2.5)
	sim:grab(1, board.id)
	h.truthy(sim:grab(1, grill.id), "chopped steak accepted")
	run(sim, 7.2)
	h.eq(grill.item.state, "cooked", "steak cooked")
end)

h.test("walking away pauses chopping and keeps the progress", function()
	local sim = newSim("diner")
	local board = find(sim, "board")
	sim:grab(1, find(sim, "crate", "lettuce").id)
	sim:grab(1, board.id)
	sim:use(1, board.id)
	run(sim, 1)
	sim:stopUse(1)
	run(sim, 5)
	h.eq(board.item.state, "raw", "still raw")
	local mode, fraction, rate = sim:progressOf(board)
	h.eq(mode, "chop", "mode")
	h.eq(rate, 0, "paused")
	h.truthy(fraction > 0.3 and fraction < 0.6, "progress kept")
	sim:use(1, board.id)
	run(sim, 1.5)
	h.eq(board.item.state, "chopped", "finished after resuming")
end)

h.test("dirty plates come back, get washed and reused", function()
	local sim, _, log = newSim("market")
	local pot, board, sink = find(sim, "pot"), find(sim, "board"), find(sim, "sink")
	local ret, rack = find(sim, "return"), find(sim, "rack")
	sim:grab(1, find(sim, "crate", "noodles").id)
	sim:grab(1, pot.id)
	sim:grab(1, find(sim, "crate", "scallion").id)
	sim:grab(1, board.id)
	sim:use(1, board.id)
	run(sim, 8.5)
	sim:grab(1, rack.id)
	h.truthy(sim:grab(1, pot.id), "noodles into bowl")
	h.truthy(sim:grab(1, board.id), "scallion into bowl")
	h.truthy(sim:grab(1, find(sim, "pass").id), "serve")
	h.eq(#log.served, 1, "served")
	run(sim, Config.PLATE_RETURN_DELAY + 0.5)
	h.eq(ret.dirty, 1, "dirty plate at the return")
	h.truthy(sim:grab(1, ret.id), "take dirty plate")
	h.eq(sim:grab(1, rack.id), false, "rack refuses dirty plates")
	h.truthy(sim:grab(1, sink.id), "into the sink")
	h.truthy(sim:use(1, sink.id), "scrub")
	run(sim, Config.WASH_TIME + 0.3)
	h.eq(sink.clean, 1, "clean plate on the sink")
	h.truthy(sim:grab(1, sink.id), "take clean plate")
	h.truthy(sim:grab(1, rack.id), "back on the rack")
	h.eq(rack.clean, 4, "all plates accounted for")
end)

h.test(
	"dirty plates are carried as one stack, washed in one go, and clean ones go singly",
	function()
		local sim = newSim("market")
		local ret, sink, rack = find(sim, "return"), find(sim, "sink"), find(sim, "rack")
		local counter = find(sim, "counter")
		ret.dirty = 3
		h.truthy(sim:grab(1, ret.id), "take the dirty plates")
		local held = sim:getPlayer(1).held
		h.eq(held.count, 3, "all three in one trip")
		h.truthy(held.dirty, "they are dirty")
		h.eq(ret.dirty, 0, "none left behind")
		h.eq(sim:grab(1, rack.id), false, "the rack refuses them")

		ret.dirty = 1 -- another one comes back
		h.truthy(sim:grab(1, ret.id), "back for the newcomer")
		h.eq(held.count, 4, "it joins the stack in hand")
		h.truthy(sim:grab(1, counter.id), "put the stack down")
		h.eq(counter.item.count, 4, "it stays a stack on the counter")

		sim:addPlayer(2)
		ret.dirty = 1
		sim:grab(2, ret.id)
		h.truthy(sim:grab(2, counter.id), "a second chef adds to the stack")
		h.eq(counter.item.count, 5, "five high")
		h.eq(sim:getPlayer(2).held, nil, "their hands are free again")

		h.truthy(sim:grab(1, counter.id), "pick the whole stack back up")
		h.truthy(sim:grab(1, sink.id), "all of it into the sink")
		h.eq(sink.dirty, 5, "five to wash")
		h.eq(sim:getPlayer(1).held, nil, "hands empty")
		h.truthy(sim:use(1, sink.id), "start scrubbing")
		run(sim, Config.WASH_TIME * 5 + 0.5)
		h.eq(sink.clean, 5, "one press washes the lot, a plate at a time")
		h.eq(sim:getPlayer(1).using, nil, "and stops when the sink is empty")

		h.truthy(sim:grab(1, sink.id), "take a clean plate")
		h.eq(sim:getPlayer(1).held.count, 1, "clean plates leave one at a time")
		h.eq(sink.clean, 4, "the rest wait")

		ret.dirty = 2
		sim:grab(2, ret.id)
		sim:removePlayer(2)
		h.eq(ret.dirty, 2, "a chef who leaves with a stack leaves every plate behind")
	end
)

h.test("belts carry items to the far end and queue up", function()
	local sim = newSim("canyon")
	local belts = {}
	for _, s in sim.stations do
		if s.kind == "belt" and s.dir == "E" then
			table.insert(belts, s)
		end
	end
	table.sort(belts, function(a, b)
		return a.x < b.x
	end)
	h.eq(#belts, 5, "eastbound belt length")
	local first, last = belts[1], belts[#belts]
	h.truthy(first.reachable and last.reachable, "both ends reachable")
	sim:grab(1, find(sim, "crate", "tortilla").id)
	sim:grab(1, first.id)
	run(sim, Config.BELT_STEP * 4 + 0.5)
	h.truthy(last.item, "arrived")
	h.eq(first.item, nil, "start is clear")
	sim:grab(1, find(sim, "crate", "pepper").id)
	sim:grab(1, first.id)
	run(sim, Config.BELT_STEP * 6)
	h.truthy(belts[4].item, "second item queued behind the first")
	h.truthy(sim:grab(1, last.id), "take from the end")
	run(sim, Config.BELT_STEP + 0.2)
	h.truthy(last.item, "queue advanced")
end)

print("twists")
h.test("every kitchen past the first three has a twist of its own", function()
	local seen = {}
	for _, level in Levels.list do
		if level.index > 3 then
			h.truthy(level.twist, level.id .. " has a twist")
			h.eq(seen[level.twist.kind], nil, level.twist.kind .. " is used once")
			seen[level.twist.kind] = level.id
		end
	end
	local byDifficulty = { 0, 0, 0 }
	for _, level in Levels.list do
		byDifficulty[level.difficulty] += 1
	end
	h.truthy(byDifficulty[1] >= 3 and byDifficulty[2] >= 3 and byDifficulty[3] >= 3, "a spread")
end)

h.test("shuffle: crates pass their ingredient along and nothing is lost", function()
	local sim, _, log = newSim("beach")
	local crates = findAll(sim, "crate")
	local before = {}
	for index, crate in crates do
		before[index] = crate.ingredient
	end
	run(sim, 19)
	h.eq(crates[1].ingredient, before[1], "not yet")
	run(sim, 1.5)
	h.eq(crates[2].ingredient, before[1], "the first crate's ingredient moved to the second")
	h.eq(crates[1].ingredient, before[#before], "and the last wrapped round to the first")
	h.truthy(table.find(log.fx, "shuffle"), "announced")
	-- a crate hands out what it holds now
	sim:grab(1, crates[2].id)
	h.eq(sim:getPlayer(1).held.ingredient, before[1], "grab follows the shuffle")
	run(sim, 20 * (#crates - 1))
	for index, crate in crates do
		h.eq(crate.ingredient, before[index], "back where they started after a full turn")
	end
end)

h.test("windows: only the open window takes a dish", function()
	local sim, _, log = newSim("drivein")
	local first, second
	for _, s in sim.stations do
		if s.kind == "pass" and s.group == 1 then
			first = first or s
		elseif s.kind == "pass" and s.group == 2 then
			second = second or s
		end
	end
	h.truthy(first and second, "two groups of windows")
	local function dish()
		sim:grab(1, find(sim, "rack").id)
		local grill = find(sim, "grill")
		local board = find(sim, "board")
		-- a street taco: tortilla + chopped, grilled steak
		sim:grab(1, find(sim, "crate", "tortilla").id)
		local plate = sim:getPlayer(1).held
		h.truthy(plate and #plate.contents == 1, "tortilla straight onto the plate")
		local spare = find(sim, "counter")
		sim:grab(1, spare.id)
		sim:grab(1, find(sim, "crate", "steak").id)
		sim:grab(1, board.id)
		sim:use(1, board.id)
		run(sim, 2.4)
		sim:grab(1, board.id)
		sim:grab(1, grill.id)
		run(sim, 7.2)
		sim:grab(1, spare.id) -- pick the plate back up
		sim:grab(1, grill.id) -- steak onto the plate
		h.eq(#sim:getPlayer(1).held.contents, 2, "taco built")
	end
	dish()
	h.eq(sim.state.openGroup, 1, "window one opens first")
	h.eq(sim:grab(1, second.id), false, "the shut window refuses")
	h.truthy(table.find(log.fx, "closed"), "and says so")
	h.truthy(sim:getPlayer(1).held, "the dish stays in hand")
	h.truthy(sim:grab(1, first.id), "the open window takes it")
	h.eq(#log.served, 1, "served")
	run(sim, 6) -- into the second phase (15 s in total by now)
	h.eq(sim.state.openGroup, 2, "then they swap")
end)

h.test("reverse: the belt carries things back the way they came", function()
	local sim = newSim("bamboo")
	local start
	for _, s in sim.stations do
		if s.kind == "belt" and s.reachable and s.dir == "E" then
			start = s
			break
		end
	end
	h.truthy(start, "a belt to load")
	sim:grab(1, find(sim, "crate", "noodles").id)
	sim:grab(1, start.id)
	local item = sim:getPlayer(1).held
	h.eq(item, nil, "placed")
	run(sim, Config.BELT_STEP * 3 + 0.3)
	local forward = sim:getStation(sim:getStation(sim:getStation(start.nextBelt).nextBelt).nextBelt)
	h.truthy(forward.item, "three cells along after three steps")
	run(sim, 14 - (Config.BELT_STEP * 3 + 0.3)) -- phase two: reversed
	h.eq(sim.state.reversed, true, "reversed")
	local at
	for _, s in sim.stations do
		if s.kind == "belt" and s.item then
			at = s
		end
	end
	run(sim, Config.BELT_STEP + 0.2)
	h.eq(at.item, nil, "it moved on")
	h.truthy(sim:getStation(at.prevBelt).item, "to the cell it came from")
end)

h.test("tilt: loose food slides downhill along the counters and stops at the end", function()
	local sim, _, log = newSim("harbor")
	-- the long counter in the middle of the deck
	local row = {}
	for _, s in sim.stations do
		if s.kind == "counter" and s.z == 2 then
			table.insert(row, s)
		end
	end
	table.sort(row, function(a, b)
		return a.x < b.x
	end)
	h.truthy(#row >= 8, "a long run of counters")
	-- (the extinguisher slides like everything else: keep it in a second chef's hands)
	sim:addPlayer(2)
	sim:grab(2, toolCounter(sim).id)
	local middle = row[4]
	sim:grab(1, find(sim, "crate", "bun").id)
	h.truthy(sim:grab(1, middle.id), "bun on the counter")
	local board = find(sim, "board")
	sim:grab(1, find(sim, "crate", "lettuce").id)
	sim:grab(1, board.id)

	-- exact steps: the deck is calm for 7 s, leans east for 6, calm for 7, leans west
	local function advance(seconds)
		for _ = 1, math.floor(seconds / 0.05 + 0.5) do
			sim:step(0.05)
		end
	end
	local slideTime = Config.SLIDE_STEP
	advance(6.5)
	h.eq(sim.state.tilt, 0, "calm at first")
	h.truthy(middle.item, "nothing moves on a level deck")
	advance(0.5 + slideTime * 2.5) -- two and a half slides into the lean
	h.eq(sim.state.tilt, 1, "leaning east")
	h.eq(middle.item, nil, "the bun slid away")
	h.truthy(row[6].item, "two counters east after two slides")
	h.truthy(board.item, "things on a board stay put")
	advance(6 - slideTime * 2.5 + 0.5) -- to the end of the lean and a little beyond
	h.truthy(row[#row].item, "it stops at the end of the counter")
	h.truthy(table.find(log.fx, "slide"), "slides are announced")
	advance(6.5 + slideTime * 3.5) -- the rest of the calm, then three and a half slides west
	h.eq(sim.state.tilt, -1, "leaning west")
	h.truthy(row[#row - 3].item, "three counters back west")
end)

h.test("tilt: nothing slides into a corner no chef can reach", function()
	local sim = newSim("harbor")
	-- the counter beside the top-left corner: the corner itself has no floor next to it
	local corner, beside
	for _, s in sim.stations do
		if s.kind == "counter" and s.z == 0 and s.x == 0 then
			corner = s
		elseif s.kind == "counter" and s.z == 0 and s.x == 1 then
			beside = s
		end
	end
	h.truthy(corner and not corner.reachable, "the corner is out of reach")
	h.truthy(beside and beside.reachable, "the counter beside it is not")
	sim:grab(1, find(sim, "rack").id)
	h.truthy(sim:grab(1, beside.id), "a plate beside the corner")
	run(sim, 7 + 6 + 7 + 6 + 7) -- a whole cycle: it leans both ways
	h.truthy(beside.item, "the plate is still where a chef can pick it up")
	h.eq(corner.item, nil, "nothing in the corner")
end)

h.test("bridge and blackout keep time", function()
	local sim, _, log = newSim("castle")
	h.eq(sim.state.bridgeOpen, true, "the bridge starts down")
	run(sim, 10.2)
	h.eq(sim.state.bridgeOpen, false, "up after ten seconds")
	run(sim, 10)
	h.eq(sim.state.bridgeOpen, true, "down again")
	h.eq(#log.phases, 2, "each change is announced")

	local dark = newSim("bistro")
	h.eq(dark.state.dark, false, "lights on")
	run(dark, 16.2)
	h.eq(dark.state.dark, true, "lights out")
	run(dark, 7)
	h.eq(dark.state.dark, false, "and back")
end)

h.test("portals pair up, and one-way portals only go one way", function()
	local space = Grid.parse(Levels.get("space"))
	h.eq(#space.portals, 2, "a two-way pair is two doors")
	h.eq(space.portals[1].toX, space.portals[2].x, "each leads to the other")
	h.eq(space.portals[2].toX, space.portals[1].x, "and back")
	h.eq(#space.landings, 0, "no one-way exits")

	local castle = Grid.parse(Levels.get("castle"))
	h.eq(#castle.portals, 1, "one way in")
	h.eq(castle.portals[1].oneWay, true, "marked one-way")
	h.eq(#castle.landings, 1, "one way out")
	h.eq(#castle.bridge, 5, "a five-plank bridge")
	local keepSide = castle.portals[1].x > castle.bridge[#castle.bridge].x
	h.truthy(keepSide, "the way back starts on the far side of the bridge")
end)

h.test("a prep boost speeds up the boards", function()
	local sim = newSim("diner")
	local board = find(sim, "board")
	sim:setPrepSpeed(1.5)
	sim:grab(1, find(sim, "crate", "lettuce").id)
	sim:grab(1, board.id)
	sim:use(1, board.id)
	local chopTime = Items.get("lettuce").chopTime
	run(sim, chopTime / 1.5 + 0.15)
	h.eq(board.item.state, "chopped", "done in two thirds of the time")
end)

h.test("a leaving chef returns their plate to circulation", function()
	local sim = newSim("diner")
	local rack = find(sim, "rack")
	sim:addPlayer(2)
	sim:grab(2, rack.id)
	h.eq(rack.clean, 3, "plate taken")
	sim:removePlayer(2)
	h.eq(rack.clean, 4, "plate returned")
	h.eq(sim:grab(2, rack.id), false, "removed players cannot act")
end)

h.test("two chefs cannot chop the same board", function()
	local sim = newSim("diner")
	local board = find(sim, "board")
	sim:addPlayer(2)
	sim:grab(1, find(sim, "crate", "lettuce").id)
	sim:grab(1, board.id)
	h.truthy(sim:use(1, board.id), "first chef chops")
	h.eq(sim:use(2, board.id), false, "second chef refused")
	h.truthy(sim:grab(2, board.id), "second chef may take the item")
	h.eq(sim:getPlayer(1).using, nil, "first chef stopped")
end)

h.test("random play never loses a plate, the extinguisher or track of who is working", function()
	local seen = {}
	for _, levelId in { "market", "harbor", "canyon", "castle" } do
		local sim, _, log, level = newSim(levelId)
		sim:addPlayer(2)
		sim:addPlayer(3)
		-- two of the plates start out dirty, so stacks get carried and washed
		find(sim, "rack").clean -= 2
		find(sim, "return").dirty += 2
		local seed = 12345
		local function random(n)
			seed = (seed * 48271) % 2147483647
			return seed % n + 1
		end
		local reachable = {}
		for _, s in sim.stations do
			if s.reachable then
				table.insert(reachable, s)
			end
		end
		local function audit(step)
			local where = `{levelId} step {step}`
			local plates = #sim.returns
			local tools = 0
			for _, s in sim.stations do
				plates += s.clean + s.dirty
				if s.user then
					local user = sim:getPlayer(s.user)
					h.truthy(
						user and user.using == s.id,
						`{where}: station {s.id} has a ghost user`
					)
				end
				if s.item then
					-- (a belt over the gap is out of reach on purpose: it is on its way)
					local fine = s.reachable or s.kind == "belt"
					h.truthy(fine, `{where}: an item on a station nobody can reach`)
					h.eq(s.item.holder.id, s.id, `{where}: item knows where it is`)
				end
				if s.burning then
					h.truthy(s.reachable, `{where}: a fire nobody can reach`)
				end
			end
			for id, player in sim.players do
				if player.using then
					h.eq(sim:getStation(player.using).user, id, `{where}: chef {id} works nowhere`)
				end
			end
			for _, item in sim.items do
				if item.kind == "plate" then
					plates += item.count
				elseif item.kind == "tool" then
					tools += 1
				end
				h.truthy(item.holder.kind ~= "none", `{where}: an item held by nothing`)
			end
			h.eq(plates, level.plates, `{where}: plates in circulation`)
			h.eq(tools, 1, `{where}: one extinguisher`)
		end
		for step = 1, 6000 do
			local chef = random(3)
			local roll = random(100)
			local station = reachable[random(#reachable)]
			if not sim:getPlayer(chef) then
				sim:addPlayer(chef)
			elseif roll <= 62 then
				sim:grab(chef, station.id)
			elseif roll <= 82 then
				sim:use(chef, station.id)
			elseif roll <= 88 then
				sim:stopUse(chef)
			elseif roll <= 89 then
				sim:removePlayer(chef)
			end
			sim:step(random(8) * 0.05)
			if step % 25 == 0 then
				audit(step)
			end
		end
		audit("end")
		for _, name in log.fx do
			seen[name] = (seen[name] or 0) + 1
		end
	end
	-- (and between them the kitchens saw enough to mean something)
	h.truthy((seen.fire or 0) > 0, "something caught fire")
	h.truthy((seen.fire_out or 0) > 0, "a fire was put out")
	h.truthy((seen.wash_done or 0) > 0, "plates were washed")
end)

print("orders")
h.test("orders arrive, score with tips, and expire", function()
	local level = Levels.get("diner")
	local book = OrderBook.new(level, 1, 42)
	local events = {}
	local function step(seconds)
		local t = 0
		while t < seconds do
			for _, e in book:step(0.1) do
				table.insert(events, e)
			end
			t += 0.1
		end
	end
	step(2)
	h.eq(#book.orders, 1, "first order")
	h.eq(book.orders[1].recipe, "burger_plain", "first order is the simplest dish")

	local first = book:serve({ "patty", "bun" })
	h.truthy(first.ok, "served")
	h.truthy(first.tip >= 9, "fast service earns a tip")
	h.eq(first.multiplier, 1, "nothing multiplies the first tip")
	h.eq(first.delta, 30 + first.tip, "price plus tip")
	h.eq(book.streak, 1, "one ticket served in order")

	local wrong = book:serve({ "bun" })
	h.eq(wrong.ok, false, "junk dish")
	h.eq(book.streak, 0, "and the run is over")

	step(400)
	h.truthy(book.missed > 0, "orders expire")
	h.truthy(#book.orders <= book.maxOrders, "rail capped")
	h.truthy(book.score >= 0, "score never negative")
	local sawExpired = false
	for _, e in events do
		if e.kind == "expired" then
			sawExpired = true
		end
	end
	h.truthy(sawExpired, "expired event")
end)

h.test("serving tickets in the order they came multiplies the tip, up to four times", function()
	local level = Levels.get("diner")
	local book = OrderBook.new(level, 2, 7)
	local function rail(...)
		local orders = {}
		for id, recipe in { ... } do
			orders[id] = { id = id, recipe = recipe, duration = 50, remaining = 50 }
		end
		book.orders = orders
	end
	local salad, burger = { "lettuce", "tomato" }, { "patty", "bun" }
	rail("salad", "burger_plain", "salad", "burger_plain", "salad", "burger_plain", "salad")

	-- a 30-point dish served at once tips 10; in order that becomes 21, 31, 42, 42
	local tips, multipliers = {}, {}
	for index, dish in { salad, burger, salad, burger, salad } do
		local result = book:serve(dish)
		h.eq(result.order.id, index, "the oldest ticket each time")
		h.eq(result.delta, 30 + result.tip, "the price is never multiplied, only the tip")
		table.insert(tips, result.tip)
		table.insert(multipliers, result.multiplier)
	end
	h.eq(table.concat(multipliers, ","), "1,2,3,4,4", "multipliers")
	h.eq(table.concat(tips, ","), "10,21,31,42,42", "tips")
	h.eq(book.streak, 5, "five in a row")
	h.eq(OrderBook.tipMultiplier(book.streak), Config.TIP_MULTIPLIER_MAX, "capped")

	-- the rail now reads burger, salad: sending the salad first jumps the queue
	local jumped = book:serve(salad)
	h.eq(jumped.order.id, 7, "the salad ticket")
	h.eq(jumped.multiplier, 1, "out of order: no multiplier")
	h.eq(jumped.tip, 10, "plain tip")
	h.eq(book.streak, 0, "and the run starts again")
	local nextOne = book:serve(burger)
	h.eq(nextOne.multiplier, 1, "first of a new run")
	h.eq(book.streak, 1, "counting again")
	h.eq(book.bestStreak, 5, "the best run is remembered")

	-- two tickets for the same dish: the plate goes to the older one, which is in order
	book.orders = {
		{ id = 20, recipe = "salad", duration = 50, remaining = 20 },
		{ id = 21, recipe = "salad", duration = 50, remaining = 40 },
	}
	local twin = book:serve(salad)
	h.eq(twin.order.id, 20, "most urgent ticket for that dish")
	h.eq(twin.multiplier, 2, "still in order")

	-- a ticket that runs out breaks the run as well
	book.orders = { { id = 30, recipe = "salad", duration = 50, remaining = 0.05 } }
	h.eq(book.streak, 2, "two in a row before it")
	book:step(0.1)
	h.eq(book.streak, 0, "an expired ticket resets the multiplier")
end)

h.test("star thresholds scale with chef count", function()
	local level = Levels.get("diner")
	local solo = Levels.thresholds(level, 1, Config.EXTRA_PLAYER_SCORE)
	local duo = Levels.thresholds(level, 2, Config.EXTRA_PLAYER_SCORE)
	h.eq(solo[3], 300, "solo three stars")
	h.eq(duo[3], 480, "duo three stars")
	h.eq(Levels.starsFor(solo, 79), 0, "no stars")
	h.eq(Levels.starsFor(solo, 180), 2, "two stars")
end)

h.test("kitchens are rated and rounds scale with the party", function()
	local seen = {}
	for _, level in Levels.list do
		h.truthy(level.difficulty >= 1 and level.difficulty <= 3, level.id .. " has a rating")
		h.truthy(Levels.difficultyName(level) ~= nil, level.id .. " rating has a name")
		seen[level.difficulty] = true
		local last = nil
		for chefs = 1, Config.MAX_PLAYERS do
			local scaling = Levels.scaling(level, chefs)
			h.truthy(scaling.maxOrders <= level.maxOrders, "rail never exceeds the kitchen's limit")
			if last then
				h.truthy(scaling.interval < last.interval, "more chefs, orders come faster")
				h.truthy(scaling.maxOrders >= last.maxOrders, "more chefs, no fewer tickets")
				h.truthy(scaling.patience <= last.patience, "more chefs, no extra patience")
			end
			last = scaling
		end
	end
	h.truthy(seen[1] and seen[2] and seen[3], "one kitchen of each rating")

	local diner, canyon = Levels.get("diner"), Levels.get("canyon")
	h.eq(Levels.scaling(diner, 1).maxOrders, 3, "solo rail")
	h.eq(Levels.scaling(diner, 3).maxOrders, 5, "trio rail")
	h.eq(Levels.scaling(diner, 0).chefs, 1, "clamped below")
	h.eq(Levels.scaling(diner, 99).chefs, Config.MAX_PLAYERS, "clamped above")
	h.truthy(
		Levels.scaling(canyon, 2).patience < Levels.scaling(diner, 2).patience,
		"harder kitchens have less patient customers"
	)

	-- the order book follows the scaling it was created with
	local solo = OrderBook.new(diner, 1, 5)
	local trio = OrderBook.new(diner, 3, 5)
	local function fill(book)
		local most = 0
		for _ = 1, 3000 do
			book:step(0.1)
			most = math.max(most, #book.orders)
		end
		return most
	end
	h.eq(fill(solo), 3, "solo never sees more than three tickets")
	h.truthy(fill(trio) > 3, "a trio does")
	h.truthy(trio.spawned > solo.spawned, "a trio gets more orders in the same time")
end)

print("queues")
local function newQueues()
	return QueueBook.new({
		{ id = 1, size = 1 },
		{ id = 2, size = 2 },
		{ id = 3, size = 3 },
	}, { countdown = 5, startDelay = 3 })
end

h.test("the first chef into a queue leads it, and a full queue launches", function()
	local q = newQueues()
	h.eq(q:join(3, 10, 0, true), "ok", "first in")
	h.eq(q:join(3, 20, 1, true), "ok", "second in")
	h.truthy(q:isLeader(10), "first chef leads")
	h.eq(q:isLeader(20), false, "second chef does not")
	h.eq(q:pad(3).state, "open", "not full yet")
	h.eq(#q:step(100), 0, "nothing launches while there is room")

	h.eq(q:join(3, 30, 2, true), "ok", "third in")
	h.eq(q:pad(3).state, "countdown", "full queue counts down")
	h.eq(q:pad(3).launchAt, 7, "countdown length")
	h.eq(q:join(3, 40, 2, true), "full", "no room for a fourth")
	h.eq(q:join(2, 10, 2, true), "already", "one queue at a time")
	h.eq(#q:step(6.9), 0, "not yet")

	local launches = q:step(7)
	h.eq(#launches, 1, "launch")
	h.eq(launches[1].leader, 10, "leader travels as leader")
	h.eq(table.concat(launches[1].members, ","), "10,20,30", "members in join order")
	h.eq(launches[1].size, 3, "queue size")
	h.eq(#q:step(8), 0, "launches once")
	h.eq(q:join(3, 40, 8, true), "busy", "closed while launching")

	q:finish(3)
	h.eq(q:pad(3).state, "open", "free again")
	h.eq(q:padOf(10), nil, "members released")
	h.eq(q:join(3, 40, 9, true), "ok", "next party")
	h.truthy(q:isLeader(40), "new leader")
end)

h.test("a solo queue leaves on its own, and stepping out cancels", function()
	local q = newQueues()
	h.eq(q:join(1, 5, 0, true), "ok", "in")
	h.eq(q:pad(1).state, "countdown", "a solo queue is full at once")
	q:leave(5)
	h.eq(q:pad(1).state, "open", "stepping out cancels")
	h.eq(#q:step(60), 0, "nothing launches")
	h.eq(q:join(1, 5, 60, true), "ok", "back in")
	h.eq(#q:step(65), 1, "launches after the countdown")
end)

h.test("leaving hands the lead to the next chef in line", function()
	local q = newQueues()
	q:join(3, 1, 0, true)
	q:join(3, 2, 0, true)
	q:join(3, 3, 0, true)
	h.eq(q:pad(3).state, "countdown", "full")
	q:leave(1)
	h.truthy(q:isLeader(2), "second chef leads now")
	h.eq(q:pad(3).state, "open", "countdown stops when someone leaves")
	q:leave(2)
	q:leave(3)
	h.eq(#q:pad(3).members, 0, "empty")
	h.eq(q:leave(3), nil, "leaving twice is harmless")
end)

h.test("a friends-only lock does not outlive its leader", function()
	local q = newQueues()
	q:join(3, 1, 0, true)
	q:join(3, 2, 0, true)
	local ok = q:setFriendsOnly(1, true, function()
		return true
	end)
	h.eq(ok, true, "the leader locks the queue")
	h.eq(q:join(3, 9, 1, false), "friends", "strangers are kept out")
	q:leave(1)
	h.truthy(q:isLeader(2), "the next chef leads")
	h.eq(q:pad(3).friendsOnly, false, "the lock was about the old leader's friends")
	h.eq(q:join(3, 9, 2, false), "ok", "the queue is open again")
end)

h.test("the leader can start early; nobody else can", function()
	local q = newQueues()
	q:join(3, 1, 0, true)
	q:join(3, 2, 0, true)
	h.eq(q:start(2, 10), false, "members cannot start")
	h.eq(q:start(99, 10), false, "strangers cannot start")
	h.eq(q:start(1, 10), true, "the leader can")
	h.eq(q:start(1, 10), false, "only once")
	h.eq(q:join(3, 3, 11, true), "ok", "others may still hop in during the countdown")
	local launches = q:step(13)
	h.eq(#launches, 1, "short countdown")
	h.eq(#launches[1].members, 3, "everyone who made it")
end)

h.test("friends-only keeps strangers out and resets with the queue", function()
	local q = newQueues()
	q:join(3, 1, 0, true)
	q:join(3, 2, 0, true)
	q:join(3, 3, 0, true)

	local ok = q:setFriendsOnly(2, true, function()
		return true
	end)
	h.eq(ok, false, "only the leader can lock")
	h.eq(q:pad(3).friendsOnly, false, "unchanged")

	local locked, removed = q:setFriendsOnly(1, true, function(member)
		return member == 2
	end)
	h.eq(locked, true, "leader locks")
	h.eq(table.concat(removed, ","), "3", "non-friends are sent away")
	h.eq(q:padOf(3), nil, "and are out of the queue")
	h.eq(q:pad(3).state, "open", "which stops the countdown")

	h.eq(q:join(3, 4, 1, false), "friends", "strangers bounce")
	h.eq(q:join(3, 5, 1, true), "ok", "friends get in")

	q:setFriendsOnly(1, false, function()
		return true
	end)
	q:leave(5)
	h.eq(q:join(3, 4, 2, false), "ok", "unlocked again")

	q:setFriendsOnly(1, true, function()
		return true
	end)
	q:leave(1)
	q:leave(2)
	q:leave(4)
	h.eq(q:pad(3).friendsOnly, false, "an empty queue forgets its lock")
	h.eq(q:join(3, 9, 3, false), "ok", "the first chef in never needs a friend")
	h.eq(q:join(9, 9, 3, true), "unknown", "no such queue")
end)

h.test("a chef who quits mid-launch does not hold the queue", function()
	local q = newQueues()
	q:join(2, 1, 0, true)
	q:join(2, 2, 0, true)
	h.eq(#q:step(5), 1, "launching")
	q:leave(1)
	q:leave(2)
	h.eq(q:pad(2).state, "launching", "still closed until the launch is reported")
	q:finish(2)
	h.eq(q:pad(2).state, "open", "then free")
	h.eq(q:join(2, 3, 6, true), "ok", "usable again")
end)

-- Prep speed, patience, wallet ----------------------------------------------------

h.test("a prep boost speeds up washing too, and a chef's own pace stacks on it", function()
	local sim = newSim("market")
	local board = find(sim, "board")
	sim:addPlayer(2)
	sim:setPrepSpeed(Config.BOOST_PREP)
	sim:setPlayerSpeed(2, Config.PRO_KNIVES)
	sim:grab(2, find(sim, "crate", "scallion").id)
	sim:grab(2, board.id)
	sim:use(2, board.id)
	local chopTime = Items.get("scallion").chopTime
	local _, _, rate = sim:progressOf(board)
	h.truthy(math.abs(rate - Config.BOOST_PREP * Config.PRO_KNIVES / chopTime) < 1e-6, "rate")
	run(sim, chopTime / (Config.BOOST_PREP * Config.PRO_KNIVES) + 0.15)
	h.eq(board.item.state, "chopped", "both multipliers applied")

	local sink = find(sim, "sink")
	sink.dirty = 1
	sim:use(1, sink.id)
	local _, _, washRate = sim:progressOf(sink)
	h.truthy(math.abs(washRate - Config.BOOST_PREP / Config.WASH_TIME) < 1e-6, "chef 1 has no pass")
	run(sim, Config.WASH_TIME / Config.BOOST_PREP + 0.15)
	h.eq(sink.clean, 1, "washed in two thirds of the time")
end)

h.test("patient customers wait longer, including the ones already waiting", function()
	local level = Levels.get("diner")
	local book = OrderBook.new(level, 2, 7)
	book:step(Config.FIRST_ORDER_DELAY + 0.1)
	local first = book.orders[1]
	local before, left = first.duration, first.remaining
	book:stretchPatience(Config.BOOST_PATIENCE)
	h.eq(first.duration, before * Config.BOOST_PATIENCE, "open ticket stretched")
	h.eq(first.remaining, left * Config.BOOST_PATIENCE, "and what is left of it")
	local plain = OrderBook.new(level, 2, 7)
	plain:step(Config.FIRST_ORDER_DELAY + 0.1)
	plain:step(Config.SECOND_ORDER_DELAY + 0.1)
	book:step(Config.SECOND_ORDER_DELAY + 0.1)
	h.truthy(book.orders[2].duration > plain.orders[2].duration, "new tickets wait longer too")
end)

h.test("the shop sells what the brief asked for, and says what it does", function()
	h.truthy(#Store.products >= 5 and #Store.products <= 10, "5 to 10 products")
	h.truthy(#Store.passes >= 2 and #Store.passes <= 5, "a handful of passes")
	local seen = {}
	for _, product in Store.products do
		h.truthy(product.id > 0 and not seen[product.id], product.key .. " has its own id")
		seen[product.id] = true
		h.truthy(product.price >= 1, product.key .. " has a price")
		local grants = product.coins
		for id, count in product.boosts do
			local charge = false
			for _, gadget in Gadgets.list do
				charge = charge or gadget.charge == id
			end
			h.truthy(Store.boost(id) or charge, product.key .. " grants a real boost or charge")
			grants += count
		end
		h.truthy(grants > 0, product.key .. " grants something")
		h.eq(Store.productById(product.id), product, "found by id")
	end
	for _, pass in Store.passes do
		h.truthy(pass.id > 0 and not seen[pass.id], pass.key .. " has its own id")
		seen[pass.id] = true
		h.eq(Store.passById(pass.id), pass, "found by id")
	end
	-- the numbers on the labels are the numbers the game uses
	h.truthy(string.find(Store.boost("time").text, tostring(Config.BOOST_TIME), 1, true), "time")
	local patience = math.floor((Config.BOOST_PATIENCE - 1) * 100 + 0.5) .. "%"
	h.truthy(string.find(Store.boost("patience").text, patience, 1, true), "patience")
	local prep = math.floor((Config.BOOST_PREP - 1) * 100 + 0.5) .. "%"
	h.truthy(string.find(Store.boost("prep").text, prep, 1, true), "prep")
	local knives = math.floor((Config.PRO_KNIVES - 1) * 100 + 0.5) .. "%"
	h.truthy(string.find(Store.pass("pro_knives").perk, knives, 1, true), "pro knives")
	local vip = math.floor((Config.VIP_COINS - 1) * 100 + 0.5) .. "%"
	h.truthy(string.find(Store.pass("vip").perk, vip, 1, true), "vip")
	h.truthy(
		string.find(Store.pass("double_coins").perk, Config.DOUBLE_COINS .. "x", 1, true),
		"x2"
	)
end)

h.test("a purchase is granted exactly once however often its receipt arrives", function()
	local pack = Store.productById(Store.products[2].id)
	local bundle
	for _, product in Store.products do
		if product.key == "boost_bundle" then
			bundle = product
		end
	end
	local wallet = Ledger.new()
	h.eq(Ledger.grant(wallet, "p-1", pack), true, "first delivery")
	h.eq(wallet.coins, pack.coins, "coins granted")
	h.eq(Ledger.grant(wallet, "p-1", pack), false, "same receipt again")
	h.eq(wallet.coins, pack.coins, "nothing added")
	h.eq(Ledger.grant(wallet, "p-2", pack), true, "a second purchase of the same pack")
	h.eq(wallet.coins, pack.coins * 2, "is a different receipt")
	h.eq(Ledger.grant(wallet, "p-3", bundle), true, "bundle")
	h.eq(Ledger.count(wallet, "time"), 2, "two of each")
	h.eq(Ledger.count(wallet, "patience"), 2, "two of each")
	h.eq(Ledger.count(wallet, "prep"), 2, "two of each")

	-- survives a trip through storage, and the receipt list stays bounded
	local back = Ledger.read(Ledger.write(wallet, nil))
	h.eq(back.coins, wallet.coins, "coins stored")
	h.eq(Ledger.grant(back, "p-3", bundle), false, "receipts stored")
	for i = 1, Ledger.MAX_RECEIPTS + 20 do
		Ledger.grant(back, "bulk-" .. i, pack)
	end
	h.eq(#back.receipts, Ledger.MAX_RECEIPTS, "bounded")
	h.eq(Ledger.hasReceipt(back, "bulk-" .. (Ledger.MAX_RECEIPTS + 20)), true, "newest kept")
end)

h.test("boosts are bought with coins and used one at a time", function()
	local time = Store.boost("time")
	local wallet = Ledger.new()
	h.eq(Ledger.buyBoost(wallet, time), false, "cannot afford it")
	h.eq(wallet.coins, 0, "nothing taken")
	Ledger.earn(wallet, time.cost * 2 + 5)
	h.eq(Ledger.buyBoost(wallet, time), true, "bought")
	h.eq(Ledger.buyBoost(wallet, time), true, "bought another")
	h.eq(Ledger.buyBoost(wallet, time), false, "out of coins")
	h.eq(wallet.coins, 5, "change left")
	h.eq(Ledger.count(wallet, "time"), 2, "two in the bag")

	local used = Ledger.useBoosts(wallet, { "time", "prep", "time" })
	h.eq(#used, 1, "only what it has, and never two of one kind")
	h.eq(used[1], "time", "time used")
	h.eq(Ledger.count(wallet, "time"), 1, "one left")
	Ledger.useBoosts(wallet, { "time" })
	h.eq(#Ledger.useBoosts(wallet, { "time" }), 0, "none left to use")
	h.eq(wallet.boosts.time, nil, "an empty slot is not stored")
	Ledger.refund(wallet, { "time" })
	h.eq(Ledger.count(wallet, "time"), 1, "handed back")
end)

h.test("two servers writing one wallet cannot duplicate or lose anything", function()
	local time = Store.boost("time")
	local pack = Store.products[1]
	local function buy(): any
		return {
			apply = function(wallet)
				return Ledger.buyBoost(wallet, time)
			end,
		}
	end
	local function receipt(id: string): any
		return {
			apply = function(wallet)
				Ledger.grant(wallet, id, pack)
				return Ledger.hasReceipt(wallet, id)
			end,
		}
	end

	-- both servers believe the chef has 100 coins; each lets them buy a boost
	local stored = Ledger.write({ coins = 100, boosts = {}, receipts = {} }, nil)
	local a, b = buy(), buy()
	stored = Ledger.commit(stored, 0, { a })
	stored = Ledger.commit(stored, 0, { b })
	h.eq(a.result, true, "the first write buys it")
	h.eq(b.result, false, "the second finds the coins gone")
	h.eq(stored.coins, 100 - time.cost, "paid for once")
	h.eq(stored.boosts.time, 1, "got one")

	-- earnings from both servers add up, whatever the order
	stored = Ledger.commit(stored, 40, {})
	stored = Ledger.commit(stored, 25, {})
	h.eq(stored.coins, 100 - time.cost + 65, "both rounds counted")

	-- the same receipt handled on two servers at once
	local r1, r2 = receipt("dup"), receipt("dup")
	stored = Ledger.commit(stored, 0, { r1 })
	stored = Ledger.commit(stored, 0, { r2 })
	h.eq(r1.result, true, "granted")
	h.eq(r2.result, true, "and reported as granted again")
	h.eq(stored.coins, 100 - time.cost + 65 + pack.coins, "but added once")

	-- a transform that is retried starts again from what is stored
	local retry = buy()
	Ledger.commit(stored, 0, { retry })
	local after = Ledger.commit(stored, 0, { retry })
	h.eq(after.coins, stored.coins - time.cost, "one purchase, not two")

	-- fields a newer build stored are passed through untouched
	stored.future = { anything = true }
	h.eq(Ledger.commit(stored, 0, {}).future.anything, true, "unknown fields kept")
end)

h.test("a write that is sent twice is applied once", function()
	local time = Store.boost("time") :: any
	local function use(): any
		return {
			apply = function(wallet)
				return Ledger.useBoosts(wallet, { "time" })
			end,
		}
	end
	local function buy(): any
		return {
			apply = function(wallet)
				return Ledger.buyBoost(wallet, time)
			end,
		}
	end

	-- Roblox saved the write but reported an error, so the same write goes out again
	local stored = Ledger.write({ coins = 200, boosts = { time = 1 }, receipts = {} }, nil)
	local first, bought = use(), buy()
	local landed = Ledger.commit(stored, 30, { first, bought }, "write-1")
	h.eq(#first.result, 1, "the boost was used")
	h.eq(landed.coins, 200 + 30 - time.cost, "earned and spent")
	h.eq(landed.boosts.time, 1, "one used, one bought")

	local again, boughtAgain = use(), buy()
	local replay = Ledger.commit(landed, 30, { again, boughtAgain }, "write-1")
	h.eq(replay.coins, landed.coins, "coins are not counted twice")
	h.eq(replay.boosts.time, 1, "boosts are not used or bought twice")
	h.eq(#again.result, 1, "the first answer comes back")
	h.eq(again.result[1], "time", "with what it used")
	h.eq(boughtAgain.result, true, "for every operation")

	-- a different write is a different write
	local next = use()
	local later = Ledger.commit(replay, 5, { next }, "write-2")
	h.eq(later.coins, landed.coins + 5, "new earnings count")
	h.eq(later.boosts.time, nil, "and the next boost is used")

	-- an answer of nothing comes back as nothing
	local quiet: any = {
		apply = function(wallet)
			Ledger.refund(wallet, { "prep" })
			return nil
		end,
		result = "unset",
	}
	local refunded = Ledger.commit(later, 0, { quiet }, "write-3")
	quiet.result = "unset"
	local refundedAgain = Ledger.commit(refunded, 0, { quiet }, "write-3")
	h.eq(quiet.result, nil, "nil stays nil")
	h.eq(refundedAgain.boosts.prep, 1, "handed back once")

	-- only the latest few ids are kept, and junk in their place does no harm
	local doc = refundedAgain
	for index = 1, Ledger.MAX_WRITES + 3 do
		doc = Ledger.commit(doc, 1, {}, "bulk-" .. index)
	end
	h.eq(#doc.writes, Ledger.MAX_WRITES, "the list of ids stays short")
	h.eq(doc.writes[#doc.writes].id, "bulk-" .. (Ledger.MAX_WRITES + 3), "newest last")
	doc.writes = { 5, "x", { id = 7 }, { id = "ok", r = "no" }, { id = "kept", r = {} } }
	local cleaned = Ledger.commit(doc, 1, {}, "after-junk")
	h.eq(#cleaned.writes, 2, "junk entries are dropped")
	h.eq(cleaned.coins, doc.coins + 1, "and the write still happens")

	-- a write with no id is never remembered (and never mistaken for another)
	local anonymous = Ledger.commit(cleaned, 1, {})
	h.eq(#anonymous.writes, 2, "no id, no entry")
	h.eq(anonymous.coins, cleaned.coins + 1, "applied as usual")

	-- a newer build's version stamp survives an older server's write
	local newer = Ledger.commit({ version = Ledger.VERSION + 4, coins = 3 }, 0, {}, "v")
	h.eq(newer.version, Ledger.VERSION + 4, "version is not stamped back down")
	h.eq(Ledger.commit(nil, 0, {}, "v0").version, Ledger.VERSION, "a new wallet gets this build's")
end)

h.test("stored wallets are cleaned up on the way in", function()
	local wallet = Ledger.read({
		coins = -50,
		boosts = { time = 2.9, prep = -1, [7] = 3, patience = 0 / 0, mystery = 4 },
		receipts = { "a", 5, "b" },
	})
	h.eq(wallet.coins, 0, "no negative balance")
	h.eq(wallet.boosts.time, 2, "whole numbers")
	h.eq(wallet.boosts.prep, nil, "no negative counts")
	h.eq(wallet.boosts.patience, nil, "no NaN")
	h.eq(wallet.boosts.mystery, 4, "boosts from a newer build survive")
	h.eq(#wallet.receipts, 2, "only strings")
	h.eq(Ledger.read(nil).coins, 0, "a new chef starts empty")
	h.eq(Ledger.read("junk").coins, 0, "junk reads as empty")
	h.eq(Ledger.read({ coins = 1e30 }).coins, Ledger.MAX_COINS, "capped")
end)

h.test("coins follow the score, the stars and the passes", function()
	h.eq(Ledger.payout(0, 0, 1), 0, "nothing for nothing")
	h.eq(
		Ledger.payout(240, 2, 1),
		240 // Config.COINS_SCORE_DIVISOR + 2 * Config.COINS_PER_STAR,
		"base"
	)
	h.eq(Ledger.multiplier({}), 1, "no passes")
	h.eq(Ledger.multiplier({ vip = true }), Config.VIP_COINS, "vip")
	h.eq(
		Ledger.multiplier({ vip = true, double_coins = true }),
		Config.VIP_COINS * Config.DOUBLE_COINS,
		"stack"
	)
	local base = Ledger.payout(240, 2, 1)
	h.eq(Ledger.payout(240, 2, Config.DOUBLE_COINS), base * 2, "doubled")
	h.eq(Ledger.payout(-10, 9, 1), 3 * Config.COINS_PER_STAR, "clamped")
	h.eq(Ledger.payout(0 / 0, 1, 1), 0, "NaN pays nothing")
end)

print("gadgets")

h.test("every kitchen has the four gadgets on counters a chef can walk to", function()
	for _, level in Levels.list do
		local sim = newSim(level.id)
		local seen = {}
		for _, station in sim.stations do
			if station.kind == "gadget" then
				h.truthy(Gadgets.get(station.ingredient), level.id .. ": a known gadget")
				h.truthy(not seen[station.ingredient], level.id .. ": one of each")
				h.truthy(station.reachable, level.id .. ": in reach")
				h.eq(station.item, nil, level.id .. ": nothing rests on it")
				seen[station.ingredient] = true
			end
		end
		for _, gadget in Gadgets.list do
			h.truthy(seen[gadget.id], level.id .. " has the " .. gadget.name)
			h.truthy(
				(gadget.pass ~= nil) ~= (gadget.charge ~= nil),
				gadget.id .. ": pass or charge"
			)
			if gadget.pass then
				h.truthy(Store.pass(gadget.pass), gadget.id .. ": its pass is for sale")
			else
				local sold = false
				for _, product in Store.products do
					if product.key == gadget.product then
						sold = (product.boosts[gadget.charge] or 0) > 0
					end
				end
				h.truthy(sold, gadget.id .. ": its charges are for sale")
			end
		end
		h.truthy(sim.toolHome, level.id .. ": the extinguisher still has a home")
	end
end)

h.test("nothing can be put on, taken from or worked at a gadget's counter", function()
	local sim = newSim("diner")
	sim:addPlayer(1)
	local gadget = find(sim, "gadget")
	h.eq(sim:grab(1, gadget.id), false, "empty hands")
	h.eq(sim:use(1, gadget.id), false, "no work")
	sim:grab(1, find(sim, "crate", "bun").id)
	h.eq(sim:grab(1, gadget.id), false, "cannot put down")
	h.truthy(sim:getPlayer(1).held, "still holding the bun")
	h.eq(gadget.item, nil, "counter stays clear")
end)

h.test("the sparkle spray cleans every plate at the return and in the sink", function()
	local sim = newSim("market")
	sim:addPlayer(1)
	local back, sink, rack = find(sim, "return"), find(sim, "sink"), find(sim, "rack")
	h.eq(sim:dirtyPlates(), 0, "a clean start")
	h.eq(sim:cleanPlates(), 0, "nothing to clean")
	back.dirty, sink.dirty = 2, 1
	sim:use(1, sink.id)
	run(sim, 0.5)
	h.eq(sim:dirtyPlates(), 3, "three waiting")
	local rackBefore, sinkBefore = rack.clean, sink.clean
	h.eq(sim:cleanPlates(), 3, "all three cleaned")
	h.eq(back.dirty + sink.dirty, 0, "none left dirty")
	h.eq(sink.clean, sinkBefore + 1, "the sink's plate is clean where it was")
	h.eq(rack.clean, rackBefore + 2, "the return's plates are back on the rack")
	h.eq(sink.user, nil, "whoever was scrubbing has stopped")
	h.eq(sink.progress, 0, "and the half-washed plate is not counted twice")
end)

h.test("the dinner bell gives time back and the lucky cat doubles tips for a while", function()
	local level = Levels.get("diner")
	local book = OrderBook.new(level, 1, 7)
	book:step(Config.FIRST_ORDER_DELAY + 0.1)
	h.eq(book:calm(Gadgets.CALM), 0, "a fresh ticket needs no calming")
	book:step(20)
	local order = book.orders[1]
	local before = order.remaining
	h.truthy(book:calm(Gadgets.CALM) >= 1, "waiting tickets are helped")
	h.truthy(math.abs(order.remaining - before - Gadgets.CALM) < 0.01, "twelve seconds back")
	book:calm(1e6)
	h.eq(order.remaining, order.duration, "never more than it started with")

	local function tipFor(lucky)
		local fresh = OrderBook.new(level, 1, 7)
		fresh:step(Config.FIRST_ORDER_DELAY + 0.1)
		if lucky then
			fresh:luck(20)
		end
		local recipe = Recipes.get(fresh.orders[1].recipe)
		return fresh:serve(recipe.parts), fresh
	end
	local plain = tipFor(false)
	local lucky, book2 = tipFor(true)
	h.truthy(plain.tip > 0, "a quick dish tips")
	h.eq(lucky.multiplier, plain.multiplier * Gadgets.LUCKY_TIPS, "multiplier doubled")
	h.truthy(lucky.tip >= plain.tip * 2 - 1, "tip doubled")
	h.eq(lucky.delta - lucky.tip, plain.delta - plain.tip, "the dish itself is worth the same")
	book2:step(21)
	h.eq(book2.lucky, 0, "the luck runs out")
end)

process.exit(h.finish())
