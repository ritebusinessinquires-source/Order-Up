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
local Hazards = h.require(Shared.Hazards)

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
		-- (a team kitchen is split in two on purpose: there the chefs start on both sides)
		local seen, queue = {}, {}
		for index, spawn in parsed.spawns do
			if index == 1 or Levels.minChefs(level) > 1 then
				seen[spawn.z * parsed.width + spawn.x] = true
				table.insert(queue, spawn)
			end
		end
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
h.test("difficulty modes bend a kitchen's pace, and only whole known ones are accepted", function()
	local Modes = h.require(Shared.Modes)
	local diner = Levels.get("diner")
	h.eq(#Modes.list, 4, "four modes")
	for index, mode in Modes.list do
		h.eq(mode.index, index, "index matches " .. mode.id)
	end
	h.eq(Modes.get(nil).id, "normal", "normal by default")
	local normal = Levels.scaling(diner, 2)
	local same = Levels.scaling(diner, 2, Modes.DEFAULT)
	h.eq(same.interval, normal.interval, "normal changes nothing (interval)")
	h.eq(same.patience, normal.patience, "normal changes nothing (patience)")
	h.eq(same.maxOrders, normal.maxOrders, "normal changes nothing (rail)")
	local last = Levels.scaling(diner, 2, 1)
	for index = 2, #Modes.list do
		local scaling = Levels.scaling(diner, 2, index)
		h.truthy(scaling.patience < last.patience, "less patience at mode " .. index)
		h.truthy(scaling.interval < last.interval, "orders come sooner at mode " .. index)
		h.truthy(scaling.maxOrders >= last.maxOrders, "rail never shrinks at mode " .. index)
		h.truthy(Modes.list[index].coins > Modes.list[index - 1].coins, "pays more at " .. index)
		last = scaling
	end
	h.eq(Levels.scaling(diner, 2, 4).maxOrders, normal.maxOrders + 1, "inferno: one more ticket")
	h.eq(Modes.list[1].maxStars, 2, "chill stops at two stars")
	h.eq(Modes.list[3].maxStars, 4, "spicy reaches four stars")
	h.eq(Modes.list[4].maxStars, 5, "inferno reaches five stars")
	for _, mode in Modes.list do
		h.truthy(mode.maxStars <= Config.MAX_STARS, "saves can hold " .. mode.id .. "'s stars")
		h.eq(math.max(3, mode.maxStars) - 3, mode.bonus, mode.id .. " bonus matches its top")
	end
	for _, bad in { 0, 5, 2.5, 0 / 0, math.huge, "2", nil :: any, {} } do
		h.truthy(not Modes.valid(bad), "rejects " .. tostring(bad))
	end
	h.truthy(Modes.valid(3), "accepts 3")
	-- the order book follows the mode it was made with
	local calm, wild = OrderBook.new(diner, 1, 9, 1), OrderBook.new(diner, 1, 9, 4)
	h.truthy(calm.patience > wild.patience and calm.interval > wild.interval, "book follows mode")
end)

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
-- The kitchens everyone has: the streets (a DLC pack's group names its pass).
local function streetLevels()
	local out = {}
	for _, level in Levels.list do
		if not Levels.packOf(level) and Levels.minChefs(level) == 1 then
			table.insert(out, level)
		end
	end
	return out
end

-- The first three streets: easy to hard, a twist each (the harder streets have hazards).
local function coreLevels()
	local out = {}
	for _, level in streetLevels() do
		if level.group <= 3 then
			table.insert(out, level)
		end
	end
	return out
end

h.test("three groups of six kitchens, each climbing from easy to hard", function()
	h.eq(#coreLevels(), 18, "eighteen kitchens in the first three streets")
	h.eq(#streetLevels(), 30, "thirty kitchens that everyone has")
	h.eq(#Levels.groups - #Levels.packs, 6, "five streets of them, and the team kitchens")
	for g = 1, 5 do
		h.eq(Levels.groups[g].pack, nil, "the streets come first, and need no pass")
	end
	local seenIds = {}
	local means = {}
	local index = 0
	for g, group in Levels.groups do
		h.eq(group.index, g, "groups are numbered in order")
		h.truthy(#group.name > 0 and #group.tagline > 0, "a group has a name and a line")
		h.eq(typeof(group.color), "Color3", "and a colour")
		h.truthy(#group.tab > 0 and #group.tab <= 11, "and a short name for its tab")
		local members = Levels.inGroup(g)
		h.eq(
			#members,
			if group.pack or group.team then 3 else 6,
			group.name .. ": how many kitchens"
		)
		local last = 0
		local spread = { 0, 0, 0, 0 }
		for order, level in members do
			index += 1
			h.eq(level.group, g, level.id .. " knows its group")
			h.eq(level.order, order, level.id .. " is in order")
			h.eq(level.index, index, level.id .. " is numbered straight through")
			h.eq(Levels.list[index], level, level.id .. " sits there in the list")
			h.eq(Levels.get(level.id), level, level.id .. " is found by id")
			h.eq(seenIds[level.id], nil, level.id .. " appears once")
			seenIds[level.id] = true
			h.truthy(level.difficulty >= last, level.id .. " is no easier than the one before")
			last = level.difficulty
			spread[level.difficulty] += 1
		end
		means[g] = spread
		local want = if group.pack or group.team
			then "1,1,1,0"
			elseif g == 4 then "0,0,4,2"
			elseif g == 5 then "0,0,0,6"
			else "2,2,2,0"
		h.eq(table.concat(spread, ","), want, group.name .. ": how hard its kitchens are")
	end
	h.eq(index, #Levels.list, "every kitchen is in a group")
	h.eq(#Levels.inGroup(#Levels.groups + 1), 0, "there is no group after the last")
	-- best scores are saved by id: the kitchens that were here before keep theirs
	for _, id in
		{
			"diner",
			"market",
			"canyon",
			"beach",
			"drivein",
			"space",
			"glacier",
			"bistro",
			"bamboo",
			"harbor",
			"castle",
		}
	do
		h.truthy(seenIds[id], id .. " is still here")
	end
end)

h.test("every twist belongs to one kitchen, and only three kitchens go without", function()
	local seen = {}
	local plain = {}
	local kinds = 0
	-- (the DLC packs' kitchens borrow twists, or go without: see the packs' own tests)
	for _, level in coreLevels() do
		local twist = level.twist
		if twist then
			h.eq(seen[twist.kind], nil, twist.kind .. " is used once")
			seen[twist.kind] = level.id
			kinds += 1
			h.truthy(#twist.name > 0 and #twist.hint > 0, level.id .. ": the twist is explained")
			h.eq(
				#twist.status,
				math.max(1, #(twist.phases or {})),
				level.id .. ": a line per phase"
			)
			-- every phase of every twist describes a whole kitchen state
			for phase = 1, #twist.status do
				local state = Levels.twistState(level, phase)
				h.truthy(state.heat >= 1, level.id .. ": stoves never run cold")
				h.eq(type(state.water), "boolean", level.id .. ": water")
				h.eq(type(state.lids), "boolean", level.id .. ": lids")
				h.eq(type(state.warning), "boolean", level.id .. ": warning")
			end
		else
			table.insert(plain, level.id)
			local calm = Levels.twistState(level, 1)
			h.truthy(calm.water and calm.bridgeOpen and not calm.lids, "nothing is shut")
			h.eq(calm.openCrates + calm.openGate + calm.openGroup, 0, "everything is open")
			h.eq(calm.heat, 1, "stoves run as usual")
		end
	end
	table.sort(plain)
	h.eq(table.concat(plain, ","), "canyon,diner,market", "the three plain kitchens")
	h.eq(kinds, 15, "fifteen twists")
	local byDifficulty = { 0, 0, 0, 0 }
	for _, level in Levels.list do
		byDifficulty[level.difficulty] += 1
	end
	h.truthy(byDifficulty[1] >= 3 and byDifficulty[2] >= 3 and byDifficulty[3] >= 3, "a spread")
end)

print("hazards")
h.test("the harder streets have hazards, and every hazard fits its map", function()
	local with, kinds = 0, {}
	for _, level in Levels.list do
		local parsed = Grid.parse(level)
		h.eq(table.concat(Hazards.problems(level, parsed), "; "), "", level.id .. ": hazards fit")
		if level.hazards and #level.hazards > 0 then
			with += 1
			h.truthy(
				level.group == 4 or level.group == 5,
				level.id .. ": hazards are for the new streets"
			)
			for _, def in level.hazards do
				kinds[def.kind] = true
				h.truthy(#def.name > 0 and #def.hint > 0, level.id .. ": a hazard is explained")
				h.truthy(def.warn >= 2, level.id .. ": two seconds' warning or more")
			end
		end
		-- every station can still be reached: hazards are floor, and floor gets you about
		for _, station in parsed.stations do
			if station.kind ~= "counter" and station.kind ~= "belt" then
				h.truthy(
					station.reachable,
					`{level.id}: {station.kind} at {station.x},{station.z} reachable`
				)
			end
		end
	end
	h.eq(with, 11, "eleven of the twelve new kitchens have hazards (one has walkways and a twist)")
	h.truthy(kinds.vent and kinds.drop and kinds.spill, "all three kinds are used")
	local street = 0
	for _, level in Levels.inGroup(4) do
		street += if level.twist then 1 else 0
	end
	h.truthy(street >= 2 and street < 6, "not every kitchen stacks a twist on its hazards")
end)

h.test("a hazard warns, goes off, rests, and picks the same cells everywhere", function()
	local level = Levels.get("foundry_works")
	local parsed = Grid.parse(level)
	local def = level.hazards[1]
	local first = Hazards.offset(def)
	h.eq(#Hazards.at(level, parsed, first - 0.01), 0, "nothing before the first warning")
	local warn = Hazards.at(level, parsed, first + 0.1)
	h.eq(#warn, 1, "then a warning")
	h.eq(warn[1].phase, "warn", "warning first")
	h.eq(#warn[1].cells, def.count, "on as many vents as it says")
	h.eq(Hazards.stuns(warn[1]), false, "a warning never hurts")
	local live = Hazards.at(level, parsed, first + def.warn + 0.1)
	h.eq(live[1].phase, "live", "then it goes off")
	h.truthy(Hazards.stuns(live[1]), "a blowing vent stuns")
	for i, cell in warn[1].cells do
		h.eq(cell.x, live[1].cells[i].x, "the cells it warned about are the cells that blow")
		h.eq(Grid.charAt(parsed, cell.x, cell.z), "!", "on a vent")
	end
	h.eq(#Hazards.at(level, parsed, first + def.warn + def.live + 0.1), 0, "then it rests")
	-- the same timetable every time it is worked out
	local again = Hazards.pick(level, parsed, 1, 3)
	local once = Hazards.pick(level, parsed, 1, 3)
	h.eq(#again, #once, "same count")
	for i in again do
		h.eq(again[i].x * 100 + again[i].z, once[i].x * 100 + once[i].z, "same cells")
	end
	-- and different goes pick different cells now and then
	local differ = false
	for cycle = 1, 8 do
		local a, b =
			Hazards.pick(level, parsed, 1, cycle), Hazards.pick(level, parsed, 1, cycle + 1)
		for i in a do
			differ = differ or a[i].x ~= b[i].x or a[i].z ~= b[i].z
		end
	end
	h.truthy(differ, "the vents take turns")
end)

h.test("drops land on plain floor and only hurt on landing; spills slow and never stun", function()
	local level = Levels.get("jungle_ruins")
	local parsed = Grid.parse(level)
	local seen = { vent = false, drop = false, spill = false }
	for t = 0, 120, 0.1 do
		for _, active in Hazards.at(level, parsed, t) do
			seen[active.def.kind] = true
			if active.def.kind == "drop" then
				for _, cell in active.cells do
					local ch = Grid.charAt(parsed, cell.x, cell.z)
					h.truthy(ch == "." or (ch >= "1" and ch <= "9"), "a drop lands on plain floor")
				end
				if active.phase == "live" then
					h.eq(
						Hazards.stuns(active),
						active.since < Hazards.IMPACT,
						"hurts on landing only"
					)
				end
			elseif active.def.kind == "spill" then
				h.eq(Hazards.stuns(active), false, "a spill never stuns")
				h.eq(Hazards.slows(active), active.phase == "live", "it slows while flooded")
				for _, cell in active.cells do
					h.eq(Grid.charAt(parsed, cell.x, cell.z), "%", "on a spill spot")
				end
			end
		end
	end
	h.truthy(seen.vent and seen.drop and seen.spill, "all three go off in two minutes")
	local x, z = Hazards.cellOf(parsed, Grid.cellToWorld(parsed, 3, 2), Config.CELL)
	h.eq(x * 100 + z, 302, "a cell's centre is in that cell")
end)

h.test("walkways and hazard floor parse as floor", function()
	local parsed = Grid.parse(Levels.get("subway_line"))
	h.truthy(#parsed.walkways > 10, "walkways")
	local east, west = 0, 0
	for _, w in parsed.walkways do
		east += if w.dir == "E" then 1 else 0
		west += if w.dir == "W" then 1 else 0
		h.truthy(Grid.isFloor(parsed, w.x, w.z), "a walkway is floor")
	end
	h.truthy(east > 0 and west > 0, "both ways")
	h.eq(#parsed.portals + #parsed.landings, 0, "none of it is a portal")
	h.eq(#parsed.spills, 4, "four spill spots")
	h.truthy(Grid.isPlain("!") and Grid.isPlain("%") and Grid.isPlain(")"), "plain to walk on")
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
		if s.kind == "counter" and s.z == 2 and s.x <= 10 then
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

h.test("pantry: two sets of crates take turns, and a shut one gives and takes nothing", function()
	local sim, _, log = newSim("grocer")
	local noodles, mushroom = find(sim, "crate", "noodles"), find(sim, "crate", "mushroom")
	local scallion, egg = find(sim, "crate", "scallion"), find(sim, "crate", "egg")
	h.eq(noodles.group, scallion.group, "the left wall is one pantry")
	h.eq(mushroom.group, egg.group, "the right wall is the other")
	h.truthy(noodles.group ~= mushroom.group, "two pantries")
	h.eq(sim.state.openCrates, noodles.group, "the left pantry opens first")
	h.eq(sim:grab(1, mushroom.id), false, "the shut pantry gives nothing")
	h.eq(sim:getPlayer(1).held, nil, "hands stay empty")
	h.truthy(table.find(log.fx, "closed"), "and it says so")
	h.truthy(sim:grab(1, noodles.id), "the open one does")
	run(sim, 12.1)
	h.eq(sim.state.openCrates, mushroom.group, "then they swap")
	h.eq(sim:grab(1, noodles.id), false, "nothing goes back into a shut pantry")
	h.eq(sim:getPlayer(1).held.ingredient, "noodles", "the noodles stay in hand")
	h.truthy(sim:grab(1, find(sim, "counter").id), "a counter takes them")
	h.truthy(sim:grab(1, egg.id), "the other pantry is open now")
	-- a plate cannot be dressed from a shut crate either
	local other = newSim("grocer")
	other:grab(1, find(other, "rack").id)
	h.eq(other:grab(1, find(other, "crate", "egg").id), false, "shut to plates too")
	run(other, 24.1)
	h.eq(other.state.openCrates, 1, "and round again")
end)

h.test("pressure: the sink only washes while the water runs", function()
	local sim, _, log = newSim("pipes")
	local sink = find(sim, "sink")
	find(sim, "rack").clean -= 3
	find(sim, "return").dirty += 3
	h.eq(sim.state.water, true, "the water starts on")
	run(sim, 13)
	sim:grab(1, find(sim, "return").id)
	h.truthy(sim:grab(1, sink.id), "plates go in the sink")
	h.truthy(sim:use(1, sink.id), "washing starts")
	run(sim, 1.2)
	h.eq(sim.state.water, false, "the water cut out")
	h.eq(sim:getPlayer(1).using, nil, "and the washing stopped with it")
	h.eq(sink.user, nil, "nobody at the sink")
	h.eq(sink.dirty, 3, "nothing got washed in a second")
	h.truthy(sink.progress > 0.5, "but the scrubbing done so far is kept")
	local mode, _, rate = sim:progressOf(sink)
	h.eq(mode, "wash", "the bar waits")
	h.eq(rate, 0, "without moving")
	h.eq(sim:use(1, sink.id), false, "no washing without water")
	h.truthy(table.find(log.fx, "closed"), "the sink says why")
	run(sim, 3)
	h.eq(sink.dirty, 3, "and waiting does nothing")
	-- plates can still be dropped in to wait
	sim:addPlayer(2)
	find(sim, "return").dirty += 1
	sim:grab(2, find(sim, "return").id)
	h.truthy(sim:grab(2, sink.id), "a dry sink still takes plates")
	h.eq(sink.dirty, 4, "all four waiting")
	run(sim, 5)
	h.eq(sim.state.water, true, "the water is back")
	h.truthy(sim:use(1, sink.id), "washing again")
	run(sim, Config.WASH_TIME * 4 + 0.2)
	h.eq(sink.clean, 4, "every plate clean")
	h.eq(#log.phases, 2, "each change was announced")
end)

h.test("flare: a flaring stove cooks twice as fast, and burns twice as fast", function()
	local sim, _, log = newSim("volcano")
	local grill = find(sim, "grill")
	local cook = Items.get("patty").cook
	h.eq(sim.state.heat, 1, "steady at first")
	sim:grab(1, find(sim, "crate", "patty").id)
	sim:grab(1, grill.id)
	local _, _, steady = sim:progressOf(grill)
	h.truthy(math.abs(steady - 1 / cook.time) < 1e-6, "the usual pace")
	run(sim, 11)
	h.eq(grill.item.state, "cooked", "cooked in the usual time")
	sim:grab(1, grill.id)
	sim:grab(1, find(sim, "counter").id)

	run(sim, 1.1) -- 12 s in: the flare
	h.eq(sim.state.heat, Config.FLARE_HEAT, "the stoves flare")
	h.truthy(table.find(log.fx, "flare"), "announced")
	sim:grab(1, find(sim, "crate", "patty").id)
	sim:grab(1, grill.id)
	local mode, _, rate = sim:progressOf(grill)
	h.eq(mode, "cook", "cooking")
	h.truthy(math.abs(rate - Config.FLARE_HEAT / cook.time) < 1e-6, "the bar runs double")
	run(sim, cook.time / Config.FLARE_HEAT + 0.2)
	h.eq(grill.item.state, "cooked", "done in half the time")
	local before = grill.burn
	run(sim, 0.5)
	h.truthy(
		math.abs(grill.burn - before - 0.5 * Config.FLARE_HEAT) < 0.11,
		"burning at double too"
	)
	run(sim, 1.5) -- 18 s in: steady again
	h.eq(sim.state.heat, 1, "and it dies down")
	local _, _, calm = sim:progressOf(grill)
	h.truthy(math.abs(calm - 1 / cook.burn) < 1e-6, "back to the usual pace")
	h.eq(grill.item.state, "cooked", "not burnt yet")
	h.eq(grill.burning, false, "no fire yet")
end)

h.test("haunt: things left on counters hop to other counters, and nothing is lost", function()
	local sim, _, log = newSim("manor")
	local tool = toolCounter(sim)
	local first = find(sim, "counter")
	sim:grab(1, find(sim, "crate", "tortilla").id)
	h.truthy(sim:grab(1, first.id), "a tortilla on a counter")
	local tortilla = first.item
	local second = find(sim, "counter")
	sim:grab(1, find(sim, "rack").id)
	h.truthy(sim:grab(1, second.id), "a plate on another")
	local plate = second.item
	local board = find(sim, "board")
	sim:grab(1, find(sim, "crate", "pepper").id)
	sim:grab(1, board.id)
	local items = 0
	for _ in sim.items do
		items += 1
	end

	run(sim, 11.5)
	h.eq(sim.state.warning, false, "all quiet")
	run(sim, 1)
	h.eq(sim.state.warning, true, "something stirs")
	h.eq(first.item, tortilla, "nothing has moved yet")
	run(sim, 3)
	h.eq(sim.state.warning, false, "and it is over")
	h.truthy(table.find(log.fx, "haunt"), "announced")
	h.truthy(tortilla.holder.kind == "station" and tortilla.holder.id ~= first.id, "it moved")
	h.truthy(plate.holder.kind == "station" and plate.holder.id ~= second.id, "so did the plate")
	for _, item in { tortilla, plate } do
		local at = sim:getStation(item.holder.id)
		h.eq(at.item, item, "the counter knows what landed on it")
		h.truthy(at.kind == "counter" and at.reachable, "on a counter a chef can reach")
	end
	h.truthy(board.item and board.item.ingredient == "pepper", "the board is left alone")
	h.eq(toolCounter(sim), tool, "and so is the extinguisher")
	local after = 0
	for _ in sim.items do
		after += 1
	end
	h.eq(after, items, "nothing was lost or made")
	h.eq(log.removed, 0, "nothing was destroyed")
end)

h.test("raid: loose food on a counter is taken; plates, boards and stoves are safe", function()
	local sim, _, log = newSim("camp")
	local tool = toolCounter(sim)
	local loose = find(sim, "counter")
	sim:grab(1, find(sim, "crate", "bun").id)
	h.truthy(sim:grab(1, loose.id), "a bun left out")
	-- a bun on a plate, on the next counter
	local plated = find(sim, "counter")
	sim:grab(1, find(sim, "rack").id)
	sim:grab(1, find(sim, "crate", "bun").id)
	h.eq(#sim:getPlayer(1).held.contents, 1, "bun on the plate")
	h.truthy(sim:grab(1, plated.id), "plate down")
	local board, grill = find(sim, "board"), find(sim, "grill")
	sim:grab(1, find(sim, "crate", "lettuce").id)
	sim:grab(1, board.id)
	run(sim, 12.5)
	h.eq(sim.state.warning, false, "hiding")
	run(sim, 1)
	h.eq(sim.state.warning, true, "on their way")
	h.truthy(loose.item, "nothing taken during the warning")
	sim:grab(1, find(sim, "crate", "patty").id)
	sim:grab(1, grill.id)
	run(sim, 3.6)
	h.eq(sim.state.warning, false, "gone again")
	h.eq(loose.item, nil, "the loose bun went with them")
	h.truthy(table.find(log.fx, "raid") and table.find(log.fx, "raided"), "announced")
	h.truthy(plated.item and plated.item.kind == "plate", "the plate is still there")
	h.eq(#plated.item.contents, 1, "with its bun")
	h.truthy(board.item, "the board was left alone")
	h.truthy(grill.item, "and the grill")
	h.eq(toolCounter(sim), tool, "and the extinguisher")
	h.eq(log.removed, 1, "only the loose bun was taken")
	-- a raid on a tidy kitchen takes nothing and says nothing
	local tidy, _, quiet = newSim("camp")
	run(tidy, 17.2)
	h.eq(table.find(quiet.fx, "raid"), nil, "nothing to announce")
	h.eq(#quiet.phases, 2, "though the phases still turn")
end)

h.test("lids: covered counters give and take nothing, except the extinguisher", function()
	local sim, _, log = newSim("canteen")
	local tool = toolCounter(sim)
	local spare = find(sim, "counter")
	sim:grab(1, find(sim, "crate", "noodles").id)
	h.truthy(sim:grab(1, spare.id), "noodles on a counter while it is open")
	run(sim, 13.1)
	h.eq(sim.state.lids, true, "the cases come down")
	h.eq(sim:grab(1, spare.id), false, "nothing comes off")
	h.eq(sim:getPlayer(1).held, nil, "hands stay empty")
	h.truthy(table.find(log.fx, "closed"), "and the counter says so")
	h.truthy(spare.item, "the noodles are still under the glass")
	sim:grab(1, find(sim, "crate", "scallion").id)
	h.eq(sim:grab(1, find(sim, "counter").id), false, "nothing goes on")
	h.eq(sim:getPlayer(1).held.ingredient, "scallion", "it stays in hand")
	local board = find(sim, "board")
	h.truthy(sim:grab(1, board.id), "boards are not counters")
	h.truthy(sim:use(1, board.id), "and still chop")
	sim:addPlayer(2)
	h.truthy(sim:grab(2, tool.id), "the extinguisher always comes out")
	h.eq(sim:grab(2, tool.id), false, "but cannot be put back under a case")
	h.eq(sim:getPlayer(2).held.kind, "tool", "it stays in hand")
	run(sim, 6)
	h.eq(sim.state.lids, false, "the cases lift")
	h.truthy(sim:grab(2, tool.id), "and it goes back")
	sim:stopUse(1)
	h.truthy(sim:grab(1, spare.id), "the noodles come off again")
end)

h.test("gates: two doorways take turns, and both are floor", function()
	local sim, parsed = newSim("saloon")
	h.eq(#parsed.gates, 2, "two doorways")
	local groups = {}
	for _, gate in parsed.gates do
		groups[gate.group] = gate
		h.truthy(Grid.isFloor(parsed, gate.x, gate.z), "a doorway is floor")
		h.eq(Grid.stationAt(parsed, gate.x, gate.z), nil, "and not a station")
		-- it leads from one room to the other
		h.truthy(
			Grid.isFloor(parsed, gate.x - 1, gate.z) and Grid.isFloor(parsed, gate.x + 1, gate.z),
			"with floor on both sides"
		)
	end
	h.truthy(groups[1] and groups[2], "one of each")
	h.truthy(groups[1].z < groups[2].z, "the far door is the first")
	h.eq(sim.state.openGate, 1, "the far door opens first")
	run(sim, 9.1)
	h.eq(sim.state.openGate, 2, "then the near one")
	run(sim, 9)
	h.eq(sim.state.openGate, 1, "and back")
	-- kitchens without doors have every way open
	h.eq(#Grid.parse(Levels.get("market")).gates, 0, "no doors in the noodle house")
	h.eq(newSim("market").state.openGate, 0, "nothing to shut")
	-- the gadgets and the extinguisher are on the side a chef can always walk to
	h.truthy(sim.toolHome, "an extinguisher")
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
	local kitchens = { "market", "harbor", "canyon", "castle" }
	for _, level in Levels.list do
		-- (and every kitchen whose twist has rules of its own in the Sim)
		local kind = level.twist and level.twist.kind
		for _, has in { "pantry", "pressure", "flare", "haunt", "raid", "lids", "gates" } do
			if kind == has then
				table.insert(kitchens, level.id)
			end
		end
	end
	h.eq(#kitchens, 15, "the kitchens that are played at random")
	for _, levelId in kitchens do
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
	local solo = Levels.thresholds(level, 1)
	h.eq(solo[3], level.stars[3], "a solo chef's targets are the kitchen's own")
	local last = solo
	for chefs = 2, Config.MAX_PLAYERS do
		local party = Levels.thresholds(level, chefs)
		local scale = Config.STAR_SCALE_BY_CHEFS[chefs]
		for star = 1, 3 do
			h.truthy(party[star] > last[star], chefs .. " chefs need more than " .. (chefs - 1))
			h.truthy(party[star] % 5 == 0, "a round number")
			h.truthy(math.abs(party[star] - level.stars[star] * scale) <= 2.5, "by the scale")
		end
		-- sharing boards, stoves and plates, a party never does as well as that many
		-- solo chefs: the targets must not ask it to (see tests/balance)
		h.truthy(scale < chefs, chefs .. " chefs are asked for less than " .. chefs .. " times one")
		last = party
	end
	h.eq(#Levels.thresholds(level, 9), 3, "a silly count is clamped")
	h.eq(Levels.starsFor(solo, solo[1] - 1), 0, "no stars")
	h.eq(Levels.starsFor(solo, solo[2]), 2, "two stars")
	for _, each in Levels.list do
		local stars = each.stars
		h.truthy(stars[1] < stars[2] and stars[2] < stars[3], each.id .. ": targets climb")
		h.truthy(stars[1] >= 35, each.id .. ": a star takes at least a dish")
	end
end)

h.test("kitchens are rated and rounds scale with the party", function()
	local seen = {}
	for _, level in Levels.list do
		h.truthy(level.difficulty >= 1 and level.difficulty <= 4, level.id .. " has a rating")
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
	h.truthy(seen[1] and seen[2] and seen[3] and seen[4], "one kitchen of each rating")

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
	local HatCatalog = h.require(Shared.Perks)
	local perks, dlc = 0, 0
	for _, pass in Store.passes do
		if HatCatalog.hatForPass(pass.key) then
			continue -- a hat's pass (see the hat catalogue tests)
		elseif pass.pack then
			dlc += 1
		else
			perks += 1
		end
	end
	h.truthy(perks >= 2 and perks <= 5, "a handful of passes")
	h.eq(dlc, #Levels.packs, "and one for each DLC pack")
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
		-- (a DLC pack or a hat's pass may be in the catalogue before tools/store.py has
		-- created it: its id is 0 until then, and it is neither sold nor owned)
		local soon = pass.pack or HatCatalog.hatForPass(pass.key) ~= nil
		if pass.id > 0 or not soon then
			h.truthy(pass.id > 0 and not seen[pass.id], pass.key .. " has its own id")
			seen[pass.id] = true
			h.eq(Store.passById(pass.id), pass, "found by id")
		end
		h.truthy(pass.price >= 1 and #pass.perk > 0, pass.key .. " has a price and a perk")
	end
	h.eq(Store.passById(0), nil, "no pass is found by a missing id")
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
	h.eq(Ledger.payout(-10, 9, 1), Config.MAX_STARS * Config.COINS_PER_STAR, "clamped")
	h.eq(Ledger.payout(0 / 0, 1, 1), 0, "NaN pays nothing")
end)

print("packs")
h.test("each DLC pack is a pass and three kitchens of its own: easy, medium, hard", function()
	h.eq(table.concat(Levels.packs, ","), "pack_alien,pack_zombie", "the two packs")
	for g, group in Levels.groups do
		if group.pack then
			local pass = Store.pass(group.pack)
			h.truthy(pass and pass.pack, group.name .. ": its pass is in the shop, as a pack")
			h.eq(pass.name, group.name, "the pack and its kitchens go by one name")
			-- "pack_alien" -> "alien": theme ids start with it (the music follows them)
			local prefix = string.sub(group.pack, 6)
			local members = Levels.inGroup(g)
			h.eq(#members, 3, group.name .. " holds three kitchens")
			for order, level in members do
				h.eq(level.difficulty, order, level.id .. ": easy, then medium, then hard")
				h.eq(Levels.packOf(level), group.pack, level.id .. " needs the pack")
				h.eq(string.sub(level.theme, 1, #prefix), prefix, level.id .. ": theme of the pack")
				h.eq(string.sub(level.id, 1, #prefix), prefix, level.id .. ": id of the pack")
				for _, recipeId in level.recipes do
					local wanted = prefix .. "_"
					h.eq(
						string.sub(recipeId, 1, #wanted),
						wanted,
						recipeId .. " is the pack's dish"
					)
				end
			end
		end
	end
	-- nothing from a pack is served in the kitchens everyone has
	for _, level in coreLevels() do
		for _, recipeId in level.recipes do
			h.truthy(
				not string.find(recipeId, "^alien_") and not string.find(recipeId, "^zombie_"),
				level.id .. " serves no DLC dish"
			)
		end
	end
end)

h.test("a pack's kitchens open when one chef in the party owns the pack", function()
	local none, alien, zombie = {}, { pack_alien = true }, { pack_zombie = true }
	local both = { pack_alien = true, pack_zombie = true }
	for _, level in Levels.list do
		local pack = Levels.packOf(level)
		if pack == nil then
			h.truthy(Levels.unlocked(level, none), level.id .. " is open to everyone")
		else
			h.eq(Levels.unlocked(level, none), false, level.id .. " is locked without its pack")
			h.eq(Levels.unlocked(level, alien), pack == "pack_alien", level.id .. ": alien pack")
			h.eq(Levels.unlocked(level, zombie), pack == "pack_zombie", level.id .. ": zombie pack")
			h.truthy(Levels.unlocked(level, both), level.id .. " opens with both")
			h.eq(Levels.unlocked(level, { [pack] = false }), false, "a pack nobody holds")
		end
	end
	local fallback = Levels.fallback()
	h.eq(Levels.packOf(fallback), nil, "a party that loses its pack lands in a kitchen it has")
	h.truthy(Levels.unlocked(fallback, none), "which is open")
end)

h.test("every dish on every menu can be made from that kitchen's crates and stations", function()
	local Assets = h.require(Shared.Assets)
	for _, level in Levels.list do
		local parsed = Grid.parse(level)
		local have = {}
		local crates = {}
		for _, station in parsed.stations do
			if station.reachable then
				have[station.kind] = true
				if station.kind == "crate" then
					crates[station.ingredient] = true
				end
			end
		end
		local used = {}
		for _, recipeId in level.recipes do
			local recipe = Recipes.get(recipeId)
			h.truthy(recipe, level.id .. ": " .. recipeId .. " is a dish")
			h.truthy(Assets.icons[recipe.icon], recipeId .. " has an icon")
			h.eq(Recipes.match(level.recipes, recipe.parts), recipe, recipeId .. " is told apart")
			for _, part in recipe.parts do
				local def = Items.get(part)
				h.truthy(def, part .. " is an ingredient")
				used[part] = true
				h.truthy(crates[part], level.id .. ": a crate of " .. part)
				h.truthy(not def.chopTime or have.board, level.id .. ": a board for " .. part)
				h.truthy(
					not def.cook or have[def.cook.station],
					level.id .. ": a stove for " .. part
				)
				for state, icon in def.icons do
					h.truthy(Assets.icons[icon], part .. " (" .. state .. ") has an icon")
				end
				h.truthy(Assets.icons[Items.platedIcon(part)], part .. " has an icon on a ticket")
			end
		end
		-- (a pack's kitchens stock nothing their menus leave out)
		if Levels.packOf(level) then
			for ingredient in crates do
				h.truthy(
					used[ingredient],
					level.id .. ": the crate of " .. ingredient .. " is used"
				)
			end
		end
	end
	-- an icon names its sheet when it is not on the first one
	for name, cell in Assets.icons do
		local sheet = cell[3] or 1
		h.truthy(Assets.atlases[sheet] ~= nil, name .. " is on a sheet that exists")
	end
end)

-- Makes `recipe` the long way (plate on a counter, every part prepared and brought to it)
-- and serves it.
local function cookAndServe(sim, recipe)
	h.truthy(sim:grab(1, find(sim, "rack").id), "take a plate")
	local spot = find(sim, "counter")
	h.truthy(sim:grab(1, spot.id), "put it down")
	for _, part in recipe.parts do
		local def = Items.get(part)
		h.truthy(sim:grab(1, find(sim, "crate", part).id), "take " .. part)
		if def.chopTime then
			local board = find(sim, "board")
			h.truthy(sim:grab(1, board.id), part .. " onto the board")
			h.truthy(sim:use(1, board.id), "chop " .. part)
			run(sim, def.chopTime + 0.3)
			h.truthy(sim:grab(1, board.id), "pick up the chopped " .. part)
		end
		if def.cook then
			local stove = find(sim, def.cook.station)
			h.truthy(sim:grab(1, stove.id), part .. " onto the " .. def.cook.station)
			run(sim, def.cook.time + 0.3)
			h.truthy(sim:grab(1, stove.id), "take the cooked " .. part)
		end
		h.eq(sim:getPlayer(1).held.state, def.plateState, part .. " is ready for the plate")
		h.truthy(sim:grab(1, spot.id), part .. " onto the plate")
	end
	h.truthy(sim:grab(1, spot.id), "lift the dish")
	h.truthy(sim:grab(1, find(sim, "pass").id), "serve it")
end

for _, levelId in { "alien_bar", "zombie_graveyard" } do
	h.test(levelId .. ": every dish on the menu is cooked and served through the Sim", function()
		local sim, _, log, level = newSim(levelId)
		for index, recipeId in level.recipes do
			local recipe = Recipes.get(recipeId)
			cookAndServe(sim, recipe)
			h.eq(#log.served, index, recipeId .. " went out")
			h.eq(Recipes.match(level.recipes, log.served[index]), recipe, "and is what was ordered")
		end
		-- a dish is one of this pack's or nothing: a plate takes no stranger's food
		h.eq(Recipes.canExtend(level.recipes, {}, "bun"), false, "no burgers here")
	end)
end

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

h.test(
	"every place has a tune: kitchens by theme, packs by prefix, anything else the default",
	function()
		local Music = h.require(Shared.Music)
		local Assets = h.require(Shared.Assets)
		local known = {}
		for _, name in Music.tracks do
			h.truthy(not known[name], `{name} is listed once`)
			known[name] = true
			local track = Assets.tracks[name]
			h.truthy(track, `{name} has a region of the music file`)
			if track then
				h.truthy(
					track.start >= 0 and track.finish > track.start + 10,
					`{name} is a loop of some length`
				)
				h.truthy(track.finish <= Assets.musicLength, `{name} lies inside the file`)
				h.truthy(
					track.volume > 0 and track.volume <= 0.5,
					`{name} plays at a background volume`
				)
			end
		end
		for name in Assets.tracks do
			h.truthy(known[name], `{name} in the file is a tune the game knows`)
		end
		-- no two tunes share any of the file
		for a, one in Assets.tracks do
			for b, other in Assets.tracks do
				if a ~= b then
					h.truthy(
						one.finish < other.start or other.finish < one.start,
						`{a} and {b} do not overlap`
					)
				end
			end
		end
		h.truthy(
			known[Music.DEFAULT] and known[Music.PLAZA],
			"the default and the plaza tunes exist"
		)

		local used = {}
		for _, level in Levels.list do
			local track = Music.forTheme(level.theme)
			h.truthy(known[track], `{level.id} ({level.theme}) resolves to a real tune`)
			used[track] = true
			h.eq(Music.forPlace("playing", level.theme), track, "a round plays the kitchen's tune")
			h.eq(Music.forPlace("lobby", level.theme), track, "and so does its lobby")
			h.eq(
				Music.forPlace("hub", level.theme),
				Music.PLAZA,
				"the plaza has its own, whatever kitchen is set"
			)
		end
		for _, name in Music.tracks do
			h.truthy(
				used[name] or name == Music.PLAZA or name == "alien" or name == "zombie",
				`{name} is heard somewhere`
			)
		end
		h.eq(Music.forTheme("diner"), Music.DEFAULT, "the diner has the house tune")
		h.truthy(
			Music.forTheme("manor") ~= Music.forTheme("beach"),
			"different places sound different"
		)
		for _, theme in { "alien", "alien_diner", "alienlab" } do
			h.eq(Music.forTheme(theme), "alien", `{theme} is an alien kitchen`)
		end
		for _, theme in { "zombie", "zombie_mall", "zombiecrypt" } do
			h.eq(Music.forTheme(theme), "zombie", `{theme} is a zombie kitchen`)
		end
		for _, theme in { "", "nowhere", "dinersaur", "an_alien", "Zombie" } do
			h.eq(Music.forTheme(theme), Music.DEFAULT, `"{theme}" falls back to the house tune`)
		end
	end
)

-- Perks: hats, the daily reward and one-time rewards (Shared.Perks + Ledger) -------------
do
	local Perks = h.require(Shared.Perks)

	h.test("the hat catalogue climbs in price with rarity, and the plain toque is free", function()
		h.truthy(#Perks.hats >= 8 and #Perks.hats <= 15, "eight to fifteen hats")
		local rank = { Common = 1, Rare = 2, Epic = 3, Legendary = 4 }
		local loud = {
			none = 1,
			sparkle = 2,
			glow = 3,
			trail = 3,
			flames = 4,
			rainbow = 4,
			stars = 4,
			treasure = 4,
		}
		local seen, last = {}, nil
		local passSeen = false
		for _, hat in Perks.hats do
			if hat.pass then
				passSeen = true
				-- a pass hat: never sold for coins, never free, listed after the coin hats
				h.eq(hat.price, 0, hat.id .. " has no coin price")
				h.truthy(
					not Perks.free(hat) and not Perks.forCoins(hat),
					hat.id .. " is a pass hat"
				)
				h.eq(Perks.hatForPass(hat.pass), hat, hat.id .. " found by its pass")
				h.eq(loud[hat.effect], rank[hat.rarity], hat.id .. " effect matches its rarity")
				h.truthy(not seen[hat.id], hat.id .. " listed once")
				seen[hat.id] = true
				continue
			end
			h.truthy(not passSeen, hat.id .. ": coin hats come before pass hats")
			h.truthy(not seen[hat.id], hat.id .. " listed once")
			seen[hat.id] = true
			h.eq(Perks.hat(hat.id), hat, "found by id")
			h.truthy(rank[hat.rarity], hat.id .. " has a known rarity")
			h.truthy(#hat.id <= 32 and hat.name ~= "" and hat.text ~= "", hat.id .. " is described")
			-- what a hat does grows with its rarity
			h.eq(loud[hat.effect], rank[hat.rarity], hat.id .. " effect matches its rarity")
			if last then
				h.truthy(hat.price > last.price, hat.id .. " costs more than " .. last.id)
				h.truthy(rank[hat.rarity] >= rank[last.rarity], hat.id .. " is no less rare")
			end
			last = hat
		end
		local default = Perks.hat(Perks.DEFAULT_HAT)
		h.eq(default.price, 0, "the default hat is free")
		h.eq(Perks.hats[1], default, "and comes first")
		h.eq(Perks.hatOrDefault("no-such-hat"), default, "an unknown hat is the plain one")
		h.eq(Perks.hatOrDefault(nil), default, "so is no hat at all")
		h.eq(last.rarity, "Legendary", "the dearest hat is legendary")
		h.truthy(last.price >= 20 * Perks.hats[2].price, "prices climb steeply")
		h.eq(Perks.GROUP_ID, 1104976471, "the group")
		h.truthy(Perks.GROUP_REWARD >= 300, "a decent group reward")
		h.truthy(Perks.TUTORIAL_REWARD > 0, "the tutorial pays")
	end)

	h.test("daily rewards run for seven days, the seventh the biggest, then loop", function()
		h.eq(#Perks.DAILY, 7, "seven days")
		for day = 2, 7 do
			h.truthy(Perks.DAILY[day] > Perks.DAILY[day - 1], "day " .. day .. " pays more")
		end
		h.eq(Perks.dailyReward(1), Perks.DAILY[1], "day one")
		h.eq(Perks.dailyReward(7), Perks.DAILY[7], "day seven")
		h.eq(Perks.dailyReward(8), Perks.DAILY[1], "day eight is day one again")
		h.eq(Perks.dailySlot(15), 1, "and so is day fifteen")
		h.eq(Perks.dailySlot(0), 1, "never below day one")
		h.eq(Perks.dayOf(86400 * 20000 + 5), 20000, "a UTC day number")
		h.eq(Perks.dayOf(86400 * 20000 - 1), 19999, "the second before midnight")
	end)

	h.test("a pass hat is never sold for coins, and is given once with its pass", function()
		local midas = Perks.hat("midas")
		h.truthy(
			midas and midas.pass == "midas" and midas.limited == 200,
			"the Midas Toque, 200 only"
		)
		local wallet = Ledger.new()
		Ledger.earn(wallet, 1000000)
		h.eq(Ledger.buyHat(wallet, midas), "owned", "coins cannot buy it")
		h.eq(wallet.coins, 1000000, "and nothing was charged")
		h.eq(Ledger.wearHat(wallet, "midas"), false, "not worn without the pass")
		h.eq(Ledger.grantHat(wallet, Perks.hat("beret")), false, "only pass hats are given")
		h.eq(Ledger.grantHat(wallet, midas), true, "given with its pass")
		h.eq(wallet.hat, "midas", "and straight on")
		h.eq(Ledger.grantHat(wallet, midas), false, "given once")
		h.eq(#wallet.hats, 1, "one hat")
		h.eq(Ledger.ownsHat(Ledger.read(Ledger.write(wallet, nil)), "midas"), true, "kept")
	end)

	h.test("a hat is bought once, with enough coins, and only an owned hat is worn", function()
		local beret, crown = Perks.hat("beret"), Perks.hat("crown")
		local wallet = Ledger.new()
		h.eq(wallet.hat, Perks.DEFAULT_HAT, "a new chef wears the plain toque")
		h.eq(Ledger.ownsHat(wallet, Perks.DEFAULT_HAT), true, "which everybody owns")
		h.eq(Ledger.buyHat(wallet, Perks.hat(Perks.DEFAULT_HAT)), "owned", "and nobody buys")
		h.eq(Ledger.buyHat(wallet, beret), "poor", "no coins")
		h.eq(Ledger.wearHat(wallet, "beret"), false, "cannot wear what is not owned")
		h.eq(wallet.hat, Perks.DEFAULT_HAT, "still the toque")
		Ledger.earn(wallet, beret.price + 7)
		h.eq(Ledger.buyHat(wallet, beret), "ok", "bought")
		h.eq(wallet.coins, 7, "paid for")
		h.eq(Ledger.buyHat(wallet, beret), "owned", "not sold twice")
		h.eq(wallet.coins, 7, "and not charged twice")
		h.eq(Ledger.buyHat(wallet, crown), "poor", "the crown costs more")
		h.eq(Ledger.wearHat(wallet, "beret"), true, "worn")
		h.eq(wallet.hat, "beret", "on")
		h.eq(Ledger.wearHat(wallet, "crown"), false, "not the crown")
		h.eq(Ledger.wearHat(wallet, Perks.DEFAULT_HAT), true, "back to the toque")
		h.eq(wallet.hat, Perks.DEFAULT_HAT, "off again")
		Ledger.wearHat(wallet, "beret")

		-- survives storage, and an older build's write keeps it
		local stored = Ledger.write(wallet, nil)
		local back = Ledger.read(stored)
		h.eq(back.hat, "beret", "the worn hat is stored")
		h.eq(Ledger.ownsHat(back, "beret"), true, "so is the owned one")
		h.eq(#back.hats, 1, "one hat")
		local old = { version = 1, coins = 5, boosts = {}, receipts = {} }
		for key, value in stored do
			if old[key] == nil then
				old[key] = value -- (what Ledger.write did before hats existed: keep the rest)
			end
		end
		h.eq(Ledger.read(old).hat, "beret", "kept through a write by an older server")
	end)

	h.test("two servers selling the same chef a hat charge for it once", function()
		local beret = Perks.hat("beret")
		local stored = Ledger.commit(nil, beret.price * 2, {}, "seed")
		local function buy(id)
			local op = {
				apply = function(wallet)
					local bought = Ledger.buyHat(wallet, beret)
					if bought == "ok" then
						Ledger.wearHat(wallet, beret.id)
					end
					return bought
				end,
			}
			stored = Ledger.commit(stored, 0, { op }, id)
			return op.result
		end
		h.eq(buy("a"), "ok", "the first server")
		h.eq(buy("b"), "owned", "the second")
		h.eq(buy("a"), "ok", "the first write sent again gets its first answer")
		local wallet = Ledger.read(stored)
		h.eq(wallet.coins, beret.price, "charged once")
		h.eq(wallet.hat, "beret", "and wearing it")
	end)

	h.test("the daily reward pays once a day and the streak follows the calendar", function()
		local wallet = Ledger.new()
		local day = 20000
		h.eq(Ledger.claimDaily(wallet, day), Perks.DAILY[1], "the first claim is day one")
		h.eq(wallet.coins, Perks.DAILY[1], "paid")
		h.eq(Ledger.claimDaily(wallet, day), nil, "not twice in a day")
		h.eq(Ledger.claimDaily(wallet, day - 1), nil, "nor for a day gone by")
		h.eq(wallet.coins, Perks.DAILY[1], "nothing more was paid")
		h.eq(Ledger.claimDaily(wallet, day + 1), Perks.DAILY[2], "the next day carries on")
		h.eq(wallet.daily.streak, 2, "two in a row")
		h.eq(Ledger.claimDaily(wallet, day + 3), Perks.DAILY[1], "a missed day starts again")
		h.eq(wallet.daily.streak, 1, "back to one")
		local total = wallet.coins
		for offset = 4, 9 do
			total += Perks.DAILY[offset - 2]
			h.eq(Ledger.claimDaily(wallet, day + offset), Perks.DAILY[offset - 2], "day by day")
		end
		h.eq(wallet.daily.streak, 7, "a full week")
		h.eq(wallet.coins, total, "all of it paid")
		h.eq(Ledger.claimDaily(wallet, day + 10), Perks.DAILY[1], "then it loops")
		h.eq(wallet.daily.streak, 8, "while the streak keeps counting")

		-- nonsense days pay nothing
		for _, bad in { 0, -5, 1.5, 0 / 0, math.huge } do
			h.eq(Ledger.claimDaily(wallet, bad), nil, "no reward for day " .. tostring(bad))
		end
		h.eq(wallet.daily.day, day + 10, "and move nothing")

		-- looking is not claiming
		local streak, reward = Ledger.dailyOffer(wallet, day + 11)
		h.eq(streak, 9, "what tomorrow would make")
		h.eq(reward, Perks.DAILY[2], "and pay")
		h.eq(wallet.daily.day, day + 10, "without claiming it")

		-- stored, and read back
		local back = Ledger.read(Ledger.write(wallet, nil))
		h.eq(back.daily.day, day + 10, "the day is stored")
		h.eq(back.daily.streak, 8, "with the streak")
		h.eq(Ledger.claimDaily(back, day + 10), nil, "so another server cannot pay again")
	end)

	h.test("a daily claim written twice, or by two servers, pays once", function()
		local stored = nil
		local function claim(id, day)
			local op = {
				apply = function(wallet)
					return Ledger.claimDaily(wallet, day)
				end,
			}
			stored = Ledger.commit(stored, 0, { op }, id)
			return op.result
		end
		h.eq(claim("a", 20000), Perks.DAILY[1], "claimed")
		h.eq(claim("b", 20000), nil, "another server, same day")
		h.eq(claim("a", 20000), Perks.DAILY[1], "the same write again: its first answer")
		h.eq(Ledger.read(stored).coins, Perks.DAILY[1], "paid once")
	end)

	h.test("a one-time reward is paid the first time and never again", function()
		local wallet = Ledger.new()
		h.eq(Ledger.flag(wallet, "group"), false, "not yet")
		h.eq(Ledger.claimOnce(wallet, "group", Perks.GROUP_REWARD), true, "paid")
		h.eq(Ledger.claimOnce(wallet, "group", Perks.GROUP_REWARD), false, "once")
		h.eq(wallet.coins, Perks.GROUP_REWARD, "one reward")
		h.eq(Ledger.flag(wallet, "group"), true, "remembered")
		-- skipping the tutorial is remembered without paying; finishing later still pays
		h.eq(Ledger.setFlag(wallet, Perks.FLAG_TUTORIAL), true, "tutorial skipped")
		h.eq(Ledger.setFlag(wallet, Perks.FLAG_TUTORIAL), false, "already known")
		h.eq(wallet.coins, Perks.GROUP_REWARD, "nothing paid for a skip")
		h.eq(
			Ledger.claimOnce(wallet, Perks.FLAG_TUTORIAL_PAID, Perks.TUTORIAL_REWARD),
			true,
			"finished later"
		)
		h.eq(wallet.coins, Perks.GROUP_REWARD + Perks.TUTORIAL_REWARD, "paid then")
		local back = Ledger.read(Ledger.write(wallet, nil))
		h.eq(Ledger.claimOnce(back, "group", Perks.GROUP_REWARD), false, "stored flags hold")
		h.eq(Ledger.claimOnce(back, Perks.FLAG_TUTORIAL_PAID, 100), false, "both of them")
	end)

	h.test("old wallets read as before, and bad perk fields are cleaned up", function()
		-- a wallet stored before any of this existed
		local old =
			Ledger.read({ version = 1, coins = 40, boosts = { time = 2 }, receipts = { "p" } })
		h.eq(old.coins, 40, "coins")
		h.eq(old.hat, Perks.DEFAULT_HAT, "the plain toque")
		h.eq(#old.hats, 0, "no hats")
		h.eq(old.daily.day, 0, "never claimed")
		h.eq(next(old.flags), nil, "no flags")
		-- and it is stored exactly as it was: nothing new until there is something to say
		local doc = Ledger.write(old, nil)
		h.eq(doc.hats, nil, "no hats field")
		h.eq(doc.hat, nil, "no hat field")
		h.eq(doc.daily, nil, "no daily field")
		h.eq(doc.flags, nil, "no flags field")

		local messy = Ledger.read({
			coins = 10,
			hats = { "beret", "beret", 7, "", "toque", "hat-from-the-future", string.rep("x", 40) },
			hat = 12,
			daily = { day = -3, streak = "many" },
			flags = { group = true, tutorial = "yes", [5] = true, other = false },
		})
		h.eq(#messy.hats, 2, "hats: strings, once each, not the default")
		h.eq(Ledger.ownsHat(messy, "hat-from-the-future"), true, "a newer build's hat is kept")
		h.eq(messy.hat, Perks.DEFAULT_HAT, "a hat that is not a string")
		h.eq(messy.daily.day, 0, "a bad day")
		h.eq(messy.daily.streak, 0, "a bad streak")
		h.eq(messy.flags.group, true, "a real flag")
		h.eq(messy.flags.tutorial, nil, "only true counts")
		h.eq(messy.flags.other, nil, "false is not stored")
		h.eq(Ledger.read({ hats = "all", daily = 4, flags = "x" }).hat, Perks.DEFAULT_HAT, "junk")
		-- a hat this build does not know stays on in storage (and is drawn as the toque)
		local future =
			Ledger.read({ hats = { "hat-from-the-future" }, hat = "hat-from-the-future" })
		h.eq(Ledger.write(future, nil).hat, "hat-from-the-future", "still worn in storage")
		h.eq(Perks.hatOrDefault(future.hat).id, Perks.DEFAULT_HAT, "shown as the toque")
	end)
end

h.test("team kitchens are for two chefs or more, and are split so that they have to be", function()
	local team = {}
	for _, level in Levels.list do
		if Levels.minChefs(level) > 1 then
			table.insert(team, level)
			h.truthy(Levels.groups[level.group].team, level.id .. " is in the team group")
			h.truthy(string.find(level.tagline, "(2 - 4 players)", 1, true), level.id .. " says so")
			h.eq(Levels.unlocked(level, {}, nil, 1), false, level.id .. " is not for a solo chef")
			h.truthy(Levels.unlocked(level, {}, nil, 2), level.id .. " opens for two")
			h.truthy(Levels.unlocked(level, {}, nil, 4), level.id .. " and for four")
			-- the first two chefs start on different sides, and neither side has everything
			local parsed = Grid.parse(level)
			local function side(spawn)
				local seen, queue = {}, { spawn }
				seen[spawn.z * parsed.width + spawn.x] = true
				while #queue > 0 do
					local c = table.remove(queue)
					for _, o in Grid.OFFSET do
						local x, z = c.x + o.x, c.z + o.z
						if Grid.isFloor(parsed, x, z) and not seen[z * parsed.width + x] then
							seen[z * parsed.width + x] = true
							table.insert(queue, { x = x, z = z })
						end
					end
				end
				local kinds, shared = {}, 0
				for _, station in parsed.stations do
					for _, o in Grid.OFFSET do
						if seen[(station.z + o.z) * parsed.width + station.x + o.x] then
							kinds[station.kind] = true
						end
					end
				end
				return seen, kinds, shared
			end
			local seenA, kindsA = side(parsed.spawns[1])
			local seenB, kindsB = side(parsed.spawns[2])
			local second = parsed.spawns[2]
			h.eq(
				seenA[second.z * parsed.width + second.x],
				nil,
				level.id .. ": chefs 1 and 2 are apart"
			)
			h.truthy(
				not (kindsA.pass and kindsA.crate) or not kindsB.crate,
				level.id .. ": no side is whole"
			)
			h.truthy(kindsA.pass or kindsB.pass, level.id .. ": somebody can serve")
			-- and something both can reach, to pass things across
			local bridge = false
			for _, station in parsed.stations do
				local a, b = false, false
				for _, o in Grid.OFFSET do
					local key = (station.z + o.z) * parsed.width + station.x + o.x
					a = a or seenA[key] == true
					b = b or seenB[key] == true
				end
				bridge = bridge or (a and b) or station.kind == "belt"
			end
			h.truthy(bridge, level.id .. ": there is a way to hand things over")
			local _ = seenB
		end
	end
	h.eq(#team, 3, "three of them")
	for _, level in Levels.list do
		if Levels.minChefs(level) == 1 then
			h.truthy(
				Levels.unlocked(level, { pack_alien = true, pack_zombie = true }, nil, 1),
				level.id
			)
		end
	end
end)

h.test("team kitchens: what one side puts on the belt arrives on the other", function()
	local sim = newSim("team_divide")
	sim:addPlayer(2)
	local belts = {}
	for _, s in sim.stations do
		if s.kind == "belt" and s.z == 2 then
			table.insert(belts, s)
		end
	end
	table.sort(belts, function(a, b)
		return a.x < b.x
	end)
	h.truthy(#belts >= 3, "a belt across the gap")
	sim:grab(1, find(sim, "crate", "tortilla").id)
	h.truthy(sim:grab(1, belts[1].id), "the prep chef puts a tortilla on the belt")
	run(sim, Config.BELT_STEP * (#belts + 1))
	h.truthy(belts[#belts].item, "it rides to the far end and waits there")
	h.truthy(sim:grab(2, belts[#belts].id), "where the other chef takes it")
	h.eq(sim:getPlayer(2).held.ingredient, "tortilla", "the same tortilla")
end)

h.test("Next walks the kitchens in order and skips locked packs", function()
	local last = Levels.list[30]
	h.eq(last.id, "summit_peak", "the last street's last kitchen")
	h.eq(Levels.after(Levels.get("diner"), {}).id, Levels.list[2].id, "the one after")
	h.eq(Levels.after(last, {}, nil, 1).id, "diner", "no packs: round to the start")
	h.eq(Levels.after(last, {}, nil, 2).id, "team_divide", "two chefs go on to the team kitchens")
	h.eq(Levels.after(Levels.get("team_loop"), {}, nil, 2).id, "diner", "and round again")
	h.eq(Levels.after(last, { pack_zombie = true }).id, "zombie_graveyard", "skips the alien pack")
	h.eq(
		Levels.after(Levels.get("zombie_ballroom"), { pack_zombie = true }, nil, 1).id,
		"diner",
		"wraps"
	)
end)

print("gameplay perks")
do
	local Buffs = h.require(Shared.Buffs)
	local Assets = h.require(Shared.Assets)

	h.test("the perk catalogue: modest boosts, real icons, odds that add up", function()
		local total = 0
		for _, rarity in Buffs.rarities do
			local odds = Buffs.ODDS[rarity]
			h.truthy(odds and odds > 0 and odds == math.floor(odds), rarity .. " has whole odds")
			h.truthy(#Buffs.ofRarity(rarity) > 0, rarity .. " has a perk to land on")
			total += odds
		end
		h.eq(total, 100, "the odds add up to 100%")
		h.truthy(#Buffs.list >= 20 and #Buffs.list <= 40, "a good long list of perks")
		local ids, kinds, names = {}, {}, {}
		for _, buff in Buffs.list do
			h.eq(ids[buff.id], nil, buff.id .. " is listed once")
			ids[buff.id] = true
			h.eq(names[buff.name], nil, buff.name .. " is one perk's name")
			names[buff.name] = true
			-- perks of a kind come in steps: none repeats another's strength
			local key = buff.kind .. ":" .. buff.amount
			h.eq(kinds[key], nil, buff.id .. " is not a copy of another perk")
			kinds[key] = true
			h.truthy(Assets.icons[buff.icon], buff.id .. " has an icon on the sheet")
			h.truthy(#buff.id <= 32 and #buff.name > 0 and #buff.text > 0, buff.id .. " reads")
			h.truthy(Buffs.ODDS[buff.rarity], buff.id .. " has a rarity with odds")
			if buff.kind == "time" then
				h.truthy(buff.amount > 0 and buff.amount <= 15, buff.id .. " adds a few seconds")
			else
				h.truthy(buff.amount > 1 and buff.amount <= 1.35, buff.id .. " is 35% at most")
			end
			h.eq(
				buff.party,
				buff.kind == "burn" or buff.kind == "patience" or buff.kind == "time",
				buff.id .. " says whether it is for the party"
			)
			h.eq(Buffs.get(buff.id), buff, "found by id")
		end
		h.eq(Buffs.get("no-such-perk"), nil, "an unknown id")
		h.truthy(Buffs.SPIN_COST > 0, "a spin costs coins")
		h.truthy(
			Buffs.DUPLICATE_REFUND > 0 and Buffs.DUPLICATE_REFUND < Buffs.SPIN_COST,
			"a duplicate pays part of it back"
		)
		for code, text in Buffs.NOTICES do
			h.truthy(string.sub(code, 1, 5) == "perk_", code .. " is a perk notice")
			h.truthy(#text > 0 and #text <= 80, code .. " fits the toast")
		end
	end)

	h.test("a spin lands on each rarity exactly as often as the odds say", function()
		local steps = 1000
		local seen, each = {}, {}
		for i = 0, steps - 1 do
			local buff = Buffs.pick(i / steps, (i * 131 % steps) / steps)
			seen[buff.rarity] = (seen[buff.rarity] or 0) + 1
			each[buff.id] = (each[buff.id] or 0) + 1
		end
		for _, rarity in Buffs.rarities do
			h.eq(seen[rarity], Buffs.ODDS[rarity] * steps / 100, rarity)
		end
		for _, buff in Buffs.list do
			h.truthy((each[buff.id] or 0) > 0, buff.id .. " can be won")
		end
		-- inside a rarity every perk has the same share
		local commons = Buffs.ofRarity("Common")
		local counts = {}
		for i = 0, 299 do
			local buff = Buffs.pick(0, i / 300)
			counts[buff.id] = (counts[buff.id] or 0) + 1
		end
		for _, buff in commons do
			h.eq(counts[buff.id], 300 / #commons, buff.id .. " has an equal share")
		end
		-- the ends of the range, and rolls no generator should make
		h.eq(Buffs.pick(0, 0).rarity, "Common", "the lowest roll")
		h.eq(Buffs.pick(0.999999, 0.999999).rarity, "Legendary", "the highest")
		h.eq(Buffs.pick(1, 1).rarity, "Legendary", "a roll of exactly one")
		h.eq(Buffs.pick(-3, -3), Buffs.list[1], "a roll below nothing")
		h.eq(Buffs.pick(0.5999, 0).rarity, "Common", "just inside common")
		h.eq(Buffs.pick(0.6, 0).rarity, "Rare", "the first rare roll")
		h.eq(Buffs.pick(0.88, 0).rarity, "Epic", "the first epic roll")
		h.eq(Buffs.pick(0.98, 0).rarity, "Legendary", "the first legendary roll")
	end)

	h.test("equipped perks: two slots, own boosts apart, party boosts best-of", function()
		h.eq(#Buffs.clean({ "sharp", "sharp", "nope", 4, "suds", "feet" }), 2, "two real ones")
		h.eq(#Buffs.clean("sharp"), 0, "junk")
		h.eq(#Buffs.clean(nil), 0, "nothing")
		local mine = Buffs.mine({ "sharp", "pockets" })
		h.eq(mine.chop, 1.12, "chopping")
		h.eq(mine.coins, 1.1, "coins")
		h.eq(mine.wash, 1, "washing is untouched")
		h.eq(mine.walk, 1, "walking is untouched")
		h.eq(mine.tip, 1, "tips are untouched")
		h.eq(mine.douse, 1, "fires are untouched")
		local none = Buffs.mine({})
		h.eq(none.chop * none.wash * none.walk * none.douse * none.tip * none.coins, 1, "none")
		-- a party perk does nothing for its owner alone, and a chef's own perk nothing
		-- for the party
		h.eq(Buffs.mine({ "simmer", "overtime" }).chop, 1, "party perks are not personal")
		local alone = Buffs.party({ { "sharp", "suds" } })
		h.eq(alone.burn, 1, "no burn perk")
		h.eq(alone.patience, 1, "no patience perk")
		h.eq(alone.time, 0, "no time perk")
		-- three chefs with the same perk are no better off than one
		local same = Buffs.party({ { "regulars" }, { "regulars" }, { "regulars", "overtime" } })
		h.eq(same.patience, 1.08, "patience counts once")
		h.eq(same.time, 10, "ten seconds")
		h.eq(same.burn, 1, "nobody brought the burn perk")
		local all = Buffs.party({ { "simmer", "regulars" }, { "overtime", "simmer" }, {} })
		h.eq(all.burn, 1.15, "burn")
		h.eq(all.patience, 1.08, "patience")
		h.eq(all.time, 10, "time")
		h.eq(Buffs.party({}).time, 0, "an empty kitchen")
	end)

	h.test("a paid spin charges once, adds the perk, and refunds part of a duplicate", function()
		local wallet = Ledger.new()
		h.eq(Ledger.spin(wallet, "sharp", nil), "poor", "no coins, no spin")
		h.eq(#wallet.buffs, 0, "nothing won")
		Ledger.earn(wallet, Buffs.SPIN_COST * 2 - 1)
		local first = Ledger.spin(wallet, "sharp", nil)
		h.eq(first[1], "sharp", "what it landed on")
		h.eq(first[2], false, "new")
		h.eq(first[3], 0, "no refund")
		h.eq(wallet.coins, Buffs.SPIN_COST - 1, "charged")
		h.truthy(Ledger.ownsBuff(wallet, "sharp"), "owned")
		h.eq(Ledger.spin(wallet, "suds", nil), "poor", "one coin short")
		h.eq(wallet.coins, Buffs.SPIN_COST - 1, "nothing was taken")
		Ledger.earn(wallet, 1)
		local again = Ledger.spin(wallet, "sharp", nil)
		h.eq(again[2], true, "a duplicate")
		h.eq(again[3], Buffs.DUPLICATE_REFUND, "pays the refund")
		h.eq(wallet.coins, Buffs.DUPLICATE_REFUND, "the price less the refund")
		h.eq(#wallet.buffs, 1, "still owned once")
		h.eq(wallet.spinDay, 0, "a paid spin leaves the free one alone")
		h.eq(Ledger.spin(wallet, "", nil), "full", "an id that is no id")
	end)

	h.test("spins bought with Robux are granted once and used before coins", function()
		local Store = h.require(Shared.Store)
		local pack = Store.spinPacks[1]
		h.truthy(pack ~= nil and (pack.boosts[Ledger.SPIN_CREDIT] or 0) > 0, "a pack of spins")
		h.truthy(Store.productById(pack.id) == pack or pack.id == 0, "found by its id")
		local wallet = Ledger.new()
		h.eq(Ledger.spin(wallet, "sharp", nil, true), "none", "no bought spins, no spin")
		h.truthy(Ledger.grant(wallet, "receipt-1", pack), "granted")
		h.truthy(not Ledger.grant(wallet, "receipt-1", pack), "the same receipt grants nothing")
		local count = pack.boosts[Ledger.SPIN_CREDIT]
		h.eq(Ledger.count(wallet, Ledger.SPIN_CREDIT), count, "spins in the wallet")
		local won = Ledger.spin(wallet, "sharp", nil, true)
		h.eq(won[1], "sharp", "it spun")
		h.eq(wallet.coins, 0, "no coins were needed")
		h.eq(Ledger.count(wallet, Ledger.SPIN_CREDIT), count - 1, "one spin used")
		h.eq(wallet.spinDay, 0, "the free spin is left alone")
	end)

	h.test("the free spin is one a day and costs nothing", function()
		local wallet = Ledger.new()
		local day = 20000
		h.truthy(Ledger.freeSpin(wallet, day), "a new chef has one")
		local won = Ledger.spin(wallet, "feet", day)
		h.eq(won[1], "feet", "landed")
		h.eq(wallet.coins, 0, "free")
		h.eq(wallet.spinDay, day, "the day is remembered")
		h.eq(Ledger.freeSpin(wallet, day), false, "used")
		h.eq(Ledger.spin(wallet, "suds", day), "wait", "not twice in a day")
		h.eq(Ledger.spin(wallet, "suds", day - 1), "wait", "nor for a day gone by")
		h.eq(#wallet.buffs, 1, "nothing more was won")
		local dupe = Ledger.spin(wallet, "feet", day + 1)
		h.eq(dupe[2], true, "tomorrow's lands on the same perk")
		h.eq(wallet.coins, Buffs.DUPLICATE_REFUND, "and still pays the refund")
		h.eq(Ledger.spin(wallet, "suds", 0 / 0), "wait", "a day that is not a number")
		h.eq(Ledger.spin(wallet, "suds", 1.5), "wait", "a day that is not whole")
		h.eq(Ledger.freeSpin(wallet, -1), false, "a day before time")
	end)

	h.test("a spin written twice, or by two servers, is paid for and won once", function()
		local stored = Ledger.commit(nil, Buffs.SPIN_COST * 2, {}, "seed")
		local function spin(id, buffId, day)
			local op = {
				apply = function(wallet)
					return Ledger.spin(wallet, buffId, day)
				end,
			}
			stored = Ledger.commit(stored, 0, { op }, id)
			return op.result
		end
		local first = spin("a", "drill", nil)
		h.eq(first[1], "drill", "the first write")
		h.eq(first[2], false, "a new perk")
		-- Roblox saved it but said it failed: the same write goes out again
		local replay = spin("a", "drill", nil)
		h.eq(replay[1], "drill", "the same answer comes back")
		h.eq(replay[2], false, "still new, not a duplicate of itself")
		h.eq(Ledger.read(stored).coins, Buffs.SPIN_COST, "charged once")
		-- another server spins for the same chef and lands on the same perk
		local other = spin("b", "drill", nil)
		h.eq(other[2], true, "that one is a duplicate")
		h.eq(Ledger.read(stored).coins, Buffs.DUPLICATE_REFUND, "charged, less the refund")
		h.eq(#Ledger.read(stored).buffs, 1, "one perk")
		-- two servers both use "today's" free spin
		h.eq(spin("c", "sharp", 20000)[1], "sharp", "the first free spin")
		h.eq(spin("d", "suds", 20000), "wait", "the second server is too late")
		h.eq(spin("c", "sharp", 20000)[1], "sharp", "the first one sent again")
		h.eq(#Ledger.read(stored).buffs, 2, "two perks in all")
	end)

	h.test("equipping: only owned perks, two slots, and off again", function()
		local wallet = Ledger.new()
		h.eq(Ledger.equipBuff(wallet, "sharp", true), "missing", "not owned")
		for _, id in { "sharp", "suds", "feet" } do
			Ledger.earn(wallet, Buffs.SPIN_COST)
			Ledger.spin(wallet, id, nil)
		end
		h.eq(Ledger.equipBuff(wallet, "sharp", true), "ok", "the first slot")
		h.eq(Ledger.equipBuff(wallet, "sharp", true), "same", "already on")
		h.eq(Ledger.equipBuff(wallet, "suds", true), "ok", "the second slot")
		h.eq(Ledger.equipBuff(wallet, "feet", true), "full", "there is no third")
		h.eq(#wallet.equipped, Buffs.SLOTS, "two on")
		h.eq(Ledger.equipBuff(wallet, "feet", false), "same", "it was not on")
		h.eq(Ledger.equipBuff(wallet, "sharp", false), "ok", "one off")
		h.eq(Ledger.equipBuff(wallet, "feet", true), "ok", "room now")
		h.eq(table.concat(wallet.equipped, ","), "suds,feet", "what is on")
		-- stored and read back
		local back = Ledger.read(Ledger.write(wallet, nil))
		h.eq(table.concat(back.equipped, ","), "suds,feet", "the loadout is stored")
		h.eq(#back.buffs, 3, "and the perks")
		-- taking the last one off empties the stored list too
		Ledger.equipBuff(back, "suds", false)
		Ledger.equipBuff(back, "feet", false)
		local stored = Ledger.write(back, Ledger.write(wallet, nil))
		h.eq(#stored.equipped, 0, "nothing equipped in storage")
		h.eq(#Ledger.read(stored).equipped, 0, "nor when read back")
	end)

	h.test("old wallets have no perks, and bad perk fields are cleaned up", function()
		local old =
			Ledger.read({ version = 1, coins = 40, boosts = { time = 2 }, receipts = { "p" } })
		h.eq(#old.buffs, 0, "no perks")
		h.eq(#old.equipped, 0, "none equipped")
		h.eq(old.spinDay, 0, "never spun")
		local doc = Ledger.write(old, nil)
		h.eq(doc.buffs, nil, "no perks field")
		h.eq(doc.equipped, nil, "no loadout field")
		h.eq(doc.spin_day, nil, "no spin field")

		local messy = Ledger.read({
			coins = 10,
			buffs = { "sharp", "sharp", 7, "", "perk-from-the-future", string.rep("x", 40), "suds" },
			equipped = { "feet", "sharp", "sharp", 3, "perk-from-the-future", "suds" },
			spin_day = -4,
		})
		h.eq(#messy.buffs, 3, "perks: strings, once each")
		h.truthy(Ledger.ownsBuff(messy, "perk-from-the-future"), "a newer build's perk is kept")
		h.eq(
			table.concat(messy.equipped, ","),
			"sharp,perk-from-the-future",
			"equipped: owned, once each, two at most"
		)
		h.eq(#Buffs.clean(messy.equipped), 1, "and only the known one does anything")
		h.eq(messy.spinDay, 0, "a bad day")
		h.eq(#Ledger.read({ buffs = "all", equipped = 4, spin_day = "x" }).buffs, 0, "junk")
		-- a server that does not know the fields keeps them
		local kept = Ledger.write(Ledger.read({ coins = 1 }), { coins = 1, future = { 1, 2 } })
		h.eq(#kept.future, 2, "unknown fields survive a write")
	end)

	h.test("a chef's own perks speed up their chopping, washing and fire fighting", function()
		-- chopping: the chef with the perk finishes sooner, the one without does not
		local sim = newSim("diner")
		sim:addPlayer(2)
		local chopTime = Items.get("lettuce").chopTime
		local boards = {}
		for _, s in sim.stations do
			if s.kind == "board" and s.reachable then
				table.insert(boards, s)
			end
		end
		local board = boards[1]
		sim:setPlayerRates(1, { chop = 1.12 })
		sim:grab(1, find(sim, "crate", "lettuce").id)
		sim:grab(1, board.id)
		sim:use(1, board.id)
		local _, _, rate = sim:progressOf(board)
		h.truthy(math.abs(rate - 1.12 / chopTime) < 1e-6, "the bar runs 12% faster")
		run(sim, chopTime / 1.12 + 0.1)
		h.eq(board.item.state, "chopped", "chopped in 1/1.12 of the time")
		sim:grab(1, board.id)
		sim:grab(1, find(sim, "trash").id)
		-- (a chop perk does nothing for washing, and nothing for anybody else)
		sim:grab(2, find(sim, "crate", "lettuce").id)
		sim:grab(2, board.id)
		sim:use(2, board.id)
		local _, _, plain = sim:progressOf(board)
		h.truthy(math.abs(plain - 1 / chopTime) < 1e-6, "the other chef chops as ever")
		run(sim, chopTime / 1.12 + 0.1)
		h.eq(board.item.state, "raw", "and is not done yet")
		run(sim, chopTime)
		h.eq(board.item.state, "chopped", "but gets there")

		-- it stacks with the party boost and the pass, and comes off again
		sim:setPrepSpeed(1.5)
		sim:setPlayerSpeed(1, 1.25)
		sim:grab(2, board.id)
		sim:grab(2, find(sim, "trash").id)
		sim:grab(1, find(sim, "crate", "lettuce").id)
		sim:grab(1, board.id)
		sim:use(1, board.id)
		local _, _, stacked = sim:progressOf(board)
		h.truthy(math.abs(stacked - 1.5 * 1.25 * 1.12 / chopTime) < 1e-6, "all three multiply")
		sim:setPlayerRates(1, nil)
		local _, _, off = sim:progressOf(board)
		h.truthy(math.abs(off - 1.5 * 1.25 / chopTime) < 1e-6, "the perk came off")
		sim:setPlayerRates(1, { chop = 99, wash = 0 / 0, douse = -1 })
		local _, _, capped = sim:progressOf(board)
		h.truthy(math.abs(capped - 1.5 * 1.25 * 4 / chopTime) < 1e-6, "silly values are capped")
	end)

	h.test("the wash perk speeds up the sink only", function()
		local function washOne(rates)
			local sim = newSim("market")
			local sink = find(sim, "sink")
			sink.dirty = 1
			if rates then
				sim:setPlayerRates(1, rates)
			end
			h.truthy(sim:use(1, sink.id), "scrub")
			local _, _, rate = sim:progressOf(sink)
			local t = 0
			while sink.clean < 1 and t < 10 do
				sim:step(0.01)
				t += 0.01
			end
			return t, rate
		end
		local plain, plainRate = washOne(nil)
		local quick, quickRate = washOne({ wash = 1.12 })
		local other = washOne({ chop = 1.12, douse = 1.2 })
		h.truthy(math.abs(plain - Config.WASH_TIME) < 0.03, "the normal time")
		h.truthy(math.abs(quick - Config.WASH_TIME / 1.12) < 0.03, "12% faster")
		h.truthy(math.abs(other - plain) < 0.011, "other perks do not wash")
		h.truthy(math.abs(quickRate / plainRate - 1.12) < 1e-6, "and the bar knows")
	end)

	h.test("the fire perk puts fires out sooner, and the burn perk gives food longer", function()
		local function douse(rates)
			local sim = newSim("diner")
			if rates then
				sim:setPlayerRates(1, rates)
			end
			local grill = burnPatty(sim)
			h.truthy(grill.burning, "alight")
			sim:grab(1, toolCounter(sim).id)
			h.truthy(sim:use(1, grill.id), "spray")
			local _, _, rate = sim:progressOf(grill)
			local t = 0
			while grill.burning and t < 10 do
				sim:step(0.01)
				t += 0.01
			end
			return t, rate
		end
		local plain, plainRate = douse(nil)
		local quick, quickRate = douse({ douse = 1.2 })
		h.truthy(math.abs(plain - Config.DOUSE_TIME) < 0.03, "the normal time")
		h.truthy(math.abs(quick - Config.DOUSE_TIME / 1.2) < 0.03, "20% faster")
		h.truthy(math.abs(quickRate / plainRate - 1.2) < 1e-6, "and the bar knows")
		h.truthy(math.abs(douse({ chop = 1.12 }) - plain) < 0.011, "a chop perk sprays as ever")

		-- burning: cooking takes as long as ever, the time after that is stretched
		local cook = Items.get("patty").cook
		local function burnAfter(multiplier)
			local sim = newSim("diner")
			if multiplier then
				sim:setBurnTime(multiplier)
			end
			local grill = find(sim, "grill")
			sim:grab(1, find(sim, "crate", "patty").id)
			sim:grab(1, grill.id)
			local t, cookedAt = 0, nil
			while grill.item.state ~= "burnt" and t < 120 do
				sim:step(0.01)
				t += 0.01
				if not cookedAt and grill.item.state == "cooked" then
					cookedAt = t
					local mode, _, rate = sim:progressOf(grill)
					h.eq(mode, "ready", "cooked and waiting")
					h.truthy(
						math.abs(rate - 1 / (multiplier or 1) / cook.burn) < 1e-6,
						"the warning bar runs at the stretched pace"
					)
				end
			end
			return cookedAt, t - cookedAt
		end
		local cooked, burnt = burnAfter(nil)
		local cookedSlow, burntSlow = burnAfter(1.15)
		h.truthy(math.abs(cooked - cook.time) < 0.03, "cooks in the usual time")
		h.truthy(math.abs(cookedSlow - cooked) < 0.011, "the perk does not slow cooking")
		h.truthy(math.abs(burnt - cook.burn) < 0.03, "burns after the usual wait")
		h.truthy(math.abs(burntSlow - cook.burn * 1.15) < 0.03, "15% longer with the perk")
		-- silly values are capped, and a bad one is ignored
		local sim = newSim("diner")
		sim:setBurnTime(100)
		h.eq(sim.burnTime, 4, "capped")
		sim:setBurnTime(0 / 0)
		h.eq(sim.burnTime, 4, "not a number: left alone")
	end)

	h.test("the tip perk raises the tip, never the price or the streak", function()
		local level = Levels.get("diner")
		local function serveFirst(bonus)
			local book = OrderBook.new(level, 1, 42)
			for _ = 1, 20 do
				book:step(0.1)
			end
			local order = book.orders[1]
			local speed = order.remaining / order.duration
			return book:serve({ "patty", "bun" }, bonus), book, speed
		end
		local plain = serveFirst(nil)
		local boosted, book, speed = serveFirst(1.15)
		h.truthy(plain.ok and boosted.ok, "both served")
		h.eq(boosted.tip, math.floor(30 * Config.TIP_FRACTION * speed * 1.15), "15% more tip")
		h.truthy(boosted.tip > plain.tip, "a bigger tip")
		h.truthy(boosted.tip <= math.ceil(plain.tip * 1.15) + 1, "but only by the perk")
		h.eq(boosted.delta - boosted.tip, plain.delta - plain.tip, "the price is the same")
		h.eq(boosted.multiplier, plain.multiplier, "the streak multiplier is the same")
		h.eq(book.streak, 1, "and the streak counts as ever")
		h.eq(serveFirst(1).tip, plain.tip, "a bonus of one is no bonus")
		h.eq(serveFirst(0.2).tip, plain.tip, "a bonus cannot shrink a tip")
		h.eq(serveFirst(0 / 0).tip, plain.tip, "nor break it")
		h.eq(serveFirst(50).tip, math.floor(30 * Config.TIP_FRACTION * speed * 2), "capped")
	end)
end

h.test("a squad of four: more custom, more plates, less patience, same rail", function()
	local diner = Levels.get("diner")
	local three, four = Levels.scaling(diner, 3), Levels.scaling(diner, 4)
	h.truthy(four.interval < three.interval, "orders come faster")
	h.truthy(four.patience < three.patience, "customers wait less")
	h.eq(four.maxOrders, three.maxOrders, "the rail has room for five tickets, no more")
	for _, level in Levels.list do
		h.eq(Levels.plates(level, 1), level.plates, level.id .. ": a solo chef's plates")
		h.eq(Levels.plates(level, 3), level.plates, level.id .. ": a trio's plates")
		h.eq(Levels.plates(level, 4), level.plates + 1, level.id .. ": one more for four")
		h.truthy(
			#Grid.parse(level).spawns >= Config.MAX_PLAYERS,
			level.id .. " has a place for every chef"
		)
	end
	h.truthy(table.find(Config.QUEUE_SIZES, 4) ~= nil, "the plaza has a table for four")
	for size = 1, Config.MAX_PLAYERS do
		h.truthy(table.find(Config.QUEUE_SIZES, size) ~= nil, "and still one for " .. size)
	end

	local sim = newSim("diner")
	local rack = sim.stations[sim.rackId]
	h.eq(rack.clean, diner.plates, "the rack starts with the kitchen's plates")
	sim:setPlates(diner.plates + 1)
	h.eq(rack.clean, diner.plates + 1, "one more goes on the rack")
	rack.clean -= 2 -- two are out in the kitchen
	sim:setPlates(diner.plates)
	h.eq(rack.clean, diner.plates - 2, "going back takes one off, plates in use stay out")
	sim:setPlates(0 / 0)
	h.eq(rack.clean, diner.plates - 2, "nonsense is ignored")
end)

h.test("kitchens open one at a time", function()
	local none = {}
	local first = Levels.list[1]
	h.eq(Levels.previous(first), nil, "nothing comes before the first kitchen")
	h.truthy(Levels.opened(first, none), "so it is open")
	for _, level in Levels.list do
		local before = Levels.previous(level)
		if before then
			h.eq(before.index, level.index - 1, level.id .. " follows the kitchen before it")
			h.eq(Levels.packOf(before), Levels.packOf(level), level.id .. ": in the same pack")
			h.eq(Levels.minChefs(before) > 1, Levels.minChefs(level) > 1, level.id .. ": same sort")
			h.eq(Levels.opened(level, none), false, level.id .. " starts locked")
			if before.group == level.group then
				h.truthy(
					Levels.opened(level, { [before.id] = true }),
					level.id .. " opens after it"
				)
			else
				-- a new street: the whole street before it, not just its last kitchen
				h.eq(
					Levels.opened(level, { [before.id] = true }),
					false,
					level.id .. ": street first"
				)
				local all = {}
				for _, other in Levels.inGroup(before.group) do
					all[other.id] = true
				end
				h.truthy(Levels.opened(level, all), level.id .. " opens with the street cleared")
				h.truthy(Levels.streetCleared(before.group, all), "that street is cleared")
				h.truthy(Levels.streetOpen(level.group, all), "and this street is open")
				h.eq(Levels.streetOpen(level.group, { [before.id] = true }), false, "not before")
			end
			h.truthy(Levels.opened(level, { [level.id] = true }), "what was played stays open")
		else
			h.truthy(
				level.index == 1 or Levels.packOf(level) ~= nil or level.id == "team_divide",
				"only packs and the team kitchens start afresh"
			)
			h.truthy(Levels.opened(level, none), level.id .. " is open from the start")
		end
	end
	local second = Levels.list[2]
	h.eq(Levels.unlocked(second, {}, none), false, "locked until the first is finished")
	h.truthy(Levels.unlocked(second, {}, { [first.id] = true }), "then open")
	h.truthy(Levels.unlocked(second, {}), "no progress given: only packs are checked")
	local alien = Levels.get("alien_bar")
	h.eq(Levels.unlocked(alien, {}, none), false, "a pack's first kitchen still needs the pack")
	h.truthy(Levels.unlocked(alien, { pack_alien = true }, none), "and only the pack")
	h.eq(Levels.after(first, {}, none, 1).id, first.id, "nothing earned: next is this one again")
	h.eq(Levels.after(first, {}, { [first.id] = true }).id, second.id, "earned: on to the next")
end)

h.test("a donation grants nothing and is the only thing counted as one", function()
	h.eq(#Store.donations, 5, "five tips")
	local seen = {}
	for _, tip in Store.donations do
		h.truthy(tip.donation, tip.key .. " is a donation")
		h.eq(tip.coins, 0, tip.key .. " gives no coins")
		h.eq(next(tip.boosts), nil, tip.key .. " gives no boosts")
		h.eq(seen[tip.price], nil, tip.key .. " has a price of its own")
		seen[tip.price] = true
		h.eq(Store.productById(tip.id), tip, tip.key .. " is found by its id")
	end
	local tip = Store.donations[2]
	local wallet = Ledger.new()
	Ledger.earn(wallet, 40)
	h.eq(Ledger.grant(wallet, "d-1", tip), true, "first delivery")
	h.eq(wallet.donated, tip.price, "the listed price is counted")
	h.eq(wallet.coins, 40, "and nothing else changes")
	h.eq(next(wallet.boosts), nil, "no boosts")
	h.eq(Ledger.grant(wallet, "d-1", tip), false, "the same receipt again")
	h.eq(wallet.donated, tip.price, "is not counted twice")
	h.eq(Ledger.grant(wallet, "d-2", tip, 35), true, "a regional price")
	h.eq(wallet.donated, tip.price + 35, "what was really paid is what counts")
	-- shop purchases never count
	for _, product in Store.products do
		h.eq(product.donation, false, product.key .. " is not a donation")
		Ledger.grant(wallet, "s-" .. product.key, product, 999)
	end
	h.eq(wallet.donated, tip.price + 35, "buying from the shop adds nothing to it")
	local back = Ledger.read(Ledger.write(wallet, nil))
	h.eq(back.donated, wallet.donated, "stored and read back")
	h.eq(Ledger.read(Ledger.write(Ledger.new(), nil)).donated, 0, "none: none")
	h.eq(Ledger.write(Ledger.new(), nil).donated, nil, "and nothing written for it")
	h.eq(Ledger.read({ donated = -5 }).donated, 0, "junk is cleaned")
end)

h.test("a queue leaves on its own 20 seconds after its first chef", function()
	local book = QueueBook.new(
		{ { id = 1, size = 4 }, { id = 2, size = 2 } },
		{ countdown = 5, startDelay = 3, autoStart = 20 }
	)
	h.eq(book:pad(1).launchAt, 0, "an empty queue waits for nobody")
	h.eq(book:join(1, 10, 100, false), "ok")
	h.eq(book:pad(1).state, "open", "still open to others")
	h.eq(book:pad(1).launchAt, 120, "but it has a time to leave by")
	h.eq(book:join(1, 11, 112, false), "ok", "a second chef")
	h.eq(book:pad(1).launchAt, 120, "does not put the time back")
	h.eq(#book:step(119.9), 0, "not yet")
	local launches = book:step(120)
	h.eq(#launches, 1, "time is up: it leaves half full")
	h.eq(#launches[1].members, 2, "with the two who were there")
	h.eq(book:pad(1).state, "launching")
	book:finish(1)
	h.eq(book:pad(1).launchAt, 0, "and the next party starts a fresh wait")

	-- a countdown never pushes the leaving later, and stopping one keeps the wait
	h.eq(book:join(2, 20, 200, false), "ok")
	h.eq(book:join(2, 21, 218, false), "ok", "full with two seconds of the wait left")
	h.eq(book:pad(2).state, "countdown")
	h.eq(book:pad(2).launchAt, 220, "leaves when the wait ends, not five seconds on")
	book:leave(21)
	h.eq(book:pad(2).state, "open", "someone stepped out")
	h.eq(book:pad(2).launchAt, 220, "the wait carries on")
	h.eq(#book:step(220), 1, "and it leaves with the one who stayed")
	book:finish(2)
	h.eq(book:join(2, 20, 300, false), "ok")
	h.truthy(book:start(20, 301), "the leader can still start early")
	h.eq(book:pad(2).launchAt, 304, "after the short countdown")
	book:leave(20)
	h.eq(book:pad(2).launchAt, 0, "an emptied queue forgets its wait")
	h.eq(#book:step(400), 0, "and never leaves empty")
end)

process.exit(h.finish())
