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

local function newSim(levelId)
	local level = Levels.get(levelId)
	local parsed = Grid.parse(level)
	local log = { fx = {}, served = {}, created = 0, removed = 0 }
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
	})
	sim:addPlayer(1)
	return sim, parsed, log, level
end

local function find(sim, kind, ingredient)
	for _, s in sim.stations do
		if s.kind == kind and s.reachable and (not ingredient or s.ingredient == ingredient) then
			return s
		end
	end
	error(`no reachable {kind} {ingredient or ""}`)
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
		end
		h.eq(count, #parsed.floor, "connected floor cells")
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

h.test("food burns if left on the heat, and burnt food cannot be plated", function()
	local sim = newSim("diner")
	local grill = find(sim, "grill")
	sim:grab(1, find(sim, "crate", "patty").id)
	sim:grab(1, grill.id)
	run(sim, 8.2)
	local mode = sim:progressOf(grill)
	h.eq(mode, "ready", "mode after cooking")
	run(sim, 9.5)
	h.eq(grill.item.state, "burnt", "state")
	sim:grab(1, find(sim, "rack").id)
	h.eq(sim:grab(1, grill.id), false, "plate refuses burnt food")
	sim:grab(1, find(sim, "rack").id) -- put the plate back
	h.truthy(sim:grab(1, grill.id), "pick burnt patty by hand")
	h.truthy(sim:grab(1, find(sim, "trash").id), "bin it")
	h.eq(sim:getPlayer(1).held, nil, "hands empty")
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

print("orders")
h.test("orders arrive, score with tips and streaks, and expire", function()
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
	h.truthy(first.tip > 10, "fast service earns a tip")
	h.eq(first.delta, 30 + first.tip, "no streak bonus on the first dish")
	h.eq(book.streak, 1, "streak")

	local wrong = book:serve({ "bun" })
	h.eq(wrong.ok, false, "junk dish")
	h.eq(book.streak, 0, "streak reset")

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

h.test("streak multiplies the payout", function()
	local level = Levels.get("diner")
	local book = OrderBook.new(level, 2, 7)
	book.orders = {
		{ id = 1, recipe = "salad", duration = 50, remaining = 0.001 },
		{ id = 2, recipe = "salad", duration = 50, remaining = 0.002 },
	}
	local a = book:serve({ "lettuce", "tomato" })
	local b = book:serve({ "tomato", "lettuce" })
	h.eq(a.delta, 30, "base")
	h.eq(b.delta, 33, "10% streak bonus")
	h.eq(a.order.id, 1, "most urgent order first")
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

process.exit(h.finish())
