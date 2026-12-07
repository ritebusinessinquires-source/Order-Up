--!nocheck
-- Balance check:  lune run tests/balance [kitchen-id ...]
--
-- Plays whole rounds of every kitchen with stand-in chefs, through the real rules (Sim and
-- OrderBook), for parties of one to four at several levels of skill, and reports how the
-- scores sit against the star targets. Nothing here is a pass/fail test: it prints a table
-- (and writes out/balance.json) for a person to read.
--
-- What a stand-in chef does: claims the oldest ticket nobody is making, and makes that dish
-- alone - starts whatever has to cook, fetches a plate and puts it on a counter, chops the
-- rest, collects everything onto the plate and serves it. Between jobs it washes plates and
-- clears up. One chef at a time fetches the extinguisher when something is alight.
--
-- What is modelled: walking (cell by cell round the counters, through portals, over the
-- drawbridge and through the doorways only while they are open), a pause before every
-- action that depends on skill, and everything the Sim enforces (crates that shuffle or
-- shut, the two windows, lids, water pressure, flaring stoves, hauntings, raids, the lean).
-- What is not: chefs bumping into each other (a flat slowdown per extra chef stands in for
-- it), sliding on ice or a leaning deck (a flat slowdown), the dark (a longer pause),
-- conveyor belts (the chefs walk instead), gadgets, boosts and perks (none are used), and
-- any teamwork beyond "one dish each".
local fs = require("@lune/fs")
local process = require("@lune/process")
local serde = require("@lune/serde")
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

local DT = 0.1
local SEEDS = { 11, 2024, 77777, 31337, 9001 }

-- pace: share of a straight-line walk actually covered; think: seconds before each action.
local PROFILES = {
	{ name = "new", pace = 0.62, think = 1.15 },
	{ name = "casual", pace = 0.78, think = 0.65 },
	{ name = "skilled", pace = 0.9, think = 0.32 },
	{ name = "expert", pace = 1, think = 0.12 },
}
local CROWD = 0.05 -- each extra chef slows everyone's walking by this share
local SLOW = { ice = 0.8, tilt = 0.9 } -- walking in kitchens where the floor fights back
local DARK_THINK = 1.6 -- how much longer every decision takes with the lights out

local function isCooker(kind)
	return kind == "grill" or kind == "pot"
end

local TRACE = process.env.TRACE ~= nil
local TRACE_CLOCK

local function playRound(level, chefCount, profile, seed, cookFirst)
	local parsed = Grid.parse(level)
	local book = OrderBook.new(level, chefCount, seed)
	local stats = { fires = 0, wasted = 0 }
	local sim
	sim = Sim.new(level, parsed, {
		itemCreated = function() end,
		itemChanged = function() end,
		itemMoved = function() end,
		itemRemoved = function() end,
		stationChanged = function() end,
		playerChanged = function() end,
		fx = function(name)
			if name == "fire" then
				stats.fires += 1
			end
		end,
		served = function(_, _, contents)
			if not book:serve(contents).ok then
				stats.wasted += 1
			end
		end,
		twist = function() end,
	})
	sim:setPlates(Levels.plates(level, chefCount))

	local width = parsed.width
	local rng = seed
	local function random()
		rng = (rng * 48271) % 2147483647
		return rng / 2147483647
	end

	local portals = {}
	for _, portal in parsed.portals do
		portals[portal.z * width + portal.x] = { x = portal.toX, z = portal.toZ }
	end
	local gates = {}
	for _, gate in parsed.gates do
		gates[gate.z * width + gate.x] = gate.group
	end

	local function walkable(x, z)
		if not Grid.isFloor(parsed, x, z) then
			return false
		end
		local ch = Grid.charAt(parsed, x, z)
		if ch == "=" then
			return sim.state.bridgeOpen
		end
		local group = gates[z * width + x]
		if group and sim.state.openGate ~= 0 and group ~= sim.state.openGate then
			return false
		end
		return true
	end

	local function beside(chef, station)
		return math.abs(chef.x - station.x) + math.abs(chef.z - station.z) == 1
	end

	-- The cells to walk through to stand next to `station`, or nil if there is no way.
	local function route(chef, station)
		local start = chef.z * width + chef.x
		local from = { [start] = -1 }
		local queue = { { x = chef.x, z = chef.z } }
		local head = 1
		while head <= #queue do
			local cell = queue[head]
			head += 1
			if math.abs(cell.x - station.x) + math.abs(cell.z - station.z) == 1 then
				local path = {}
				local key = cell.z * width + cell.x
				while key ~= start do
					table.insert(path, 1, { x = key % width, z = math.floor(key / width) })
					key = from[key]
				end
				return path
			end
			for _, o in Grid.OFFSET do
				local x, z = cell.x + o.x, cell.z + o.z
				if walkable(x, z) then
					local out = portals[z * width + x]
					if out then
						x, z = out.x, out.z
					end
					local key = z * width + x
					if from[key] == nil then
						from[key] = cell.z * width + cell.x
						table.insert(queue, { x = x, z = z })
					end
				end
			end
		end
		return nil
	end

	local chefs = {}
	for id = 1, chefCount do
		local spawn = parsed.spawns[id] or parsed.spawns[1]
		sim:addPlayer(id)
		chefs[id] = { id = id, x = spawn.x, z = spawn.z, wait = 0, budget = 0, key = "" }
	end

	local function claimed(orderId)
		for _, chef in chefs do
			if chef.job and chef.job.order == orderId then
				return true
			end
		end
		return false
	end

	local function owned()
		local set = {}
		for _, chef in chefs do
			local job = chef.job
			if job then
				if job.plate then
					set[job.plate] = true
				end
				for _, part in job.parts do
					if part.item then
						set[part.item] = true
					end
				end
			end
		end
		return set
	end

	local function distance(chef, station)
		return math.abs(chef.x - station.x) + math.abs(chef.z - station.z)
	end

	-- The nearest station that passes `test`.
	local function nearest(chef, test)
		local best, bestDistance = nil, math.huge
		for _, station in sim.stations do
			if station.reachable and not station.burning and test(station) then
				local d = distance(chef, station)
				if d < bestDistance then
					best, bestDistance = station, d
				end
			end
		end
		return best
	end

	local function freeOf(kind)
		return function(station)
			return station.kind == kind and not station.item
		end
	end

	local function crateFor(chef, ingredient)
		return nearest(chef, function(station)
			local open = sim.state.openCrates
			return station.kind == "crate"
				and station.ingredient == ingredient
				and (open == 0 or station.group == open)
		end)
	end

	local function openPass(chef)
		return nearest(chef, function(station)
			local open = sim.state.openGroup
			return station.kind == "pass" and (open == 0 or station.group == open)
		end)
	end

	local function stationOf(item)
		if item and item.holder.kind == "station" then
			return sim.stations[item.holder.id]
		end
		return nil
	end

	local function needsChop(def, item)
		return def.chopTime ~= nil and item.state == "raw" and def.plateState ~= "raw"
	end

	local function newJob(order)
		local recipe = Recipes.get(order.recipe)
		local parts = {}
		for _, ingredient in recipe.parts do
			parts[ingredient] = { status = "todo" }
		end
		return { order = order.id, recipe = recipe, parts = parts }
	end

	-- Anything this chef can usefully do while there is nothing to make.
	local function chores(chef, mine)
		for _, station in sim.stations do
			local item = station.item
			local loose = item and not mine[item.id] and item.kind ~= "tool" and not item.dirty
			if loose and station.reachable and not station.burning and station.kind ~= "belt" then
				if not (station.kind == "counter" and sim.state.lids) then
					return { station = station, act = "grab" }
				end
			end
		end
		local sink = nearest(chef, function(station)
			return station.kind == "sink" and station.dirty > 0 and not station.user
		end)
		if sink and sim.state.water then
			return { station = sink, act = "use" }
		end
		local back = nearest(chef, function(station)
			return station.kind == "return" and station.dirty > 0
		end)
		if back then
			return { station = back, act = "grab" }
		end
		return nil
	end

	local function decide(chef)
		local player = sim.players[chef.id]
		local held = player.held
		local mine = owned()

		-- Fire: one chef with free hands deals with it
		local fire = nearest(chef, function()
			return false
		end)
		for _, station in sim.stations do
			if station.burning and (not fire or distance(chef, station) < distance(chef, fire)) then
				fire = station
			end
		end
		if fire then
			local taken = false
			for _, other in chefs do
				if other ~= chef and other.fire then
					taken = true
				end
			end
			if held and held.kind == "tool" then
				chef.fire = true
				return { station = fire, act = "use" }
			elseif not held and not taken then
				local home = stationOf(sim.tool)
				if home then
					chef.fire = true
					return { station = home, act = "grab" }
				end
			end
			chef.fire = chef.fire and held ~= nil and held.kind == "tool"
		else
			chef.fire = false
			if held and held.kind == "tool" then
				local spot = nearest(chef, freeOf("counter"))
				return spot and { station = spot, act = "grab" }
			end
		end

		-- The ticket this chef was making has gone: carry on for another like it, or stop
		local job = chef.job
		if job then
			local open = false
			for _, order in book.orders do
				open = open or order.id == job.order
			end
			if not open then
				local again = nil
				for _, order in book.orders do
					if order.recipe == job.recipe.id and not claimed(order.id) then
						again = order
						break
					end
				end
				if again then
					job.order = again.id
				else
					chef.job = nil
					job = nil
					mine = owned()
				end
			end
		end

		if not job and (not held or (held.kind == "plate" and not held.dirty)) then
			for _, order in book.orders do
				if not claimed(order.id) then
					job = newJob(order)
					chef.job = job
					break
				end
			end
		end

		-- Things in hand that belong to no dish
		if held and held.kind == "ingredient" and (held.state == "burnt" or not mine[held.id]) then
			local bin = nearest(chef, function(station)
				return station.kind == "trash"
			end)
			return bin and { station = bin, act = "grab" }
		end
		if held and held.kind == "plate" and held.dirty then
			local sink = nearest(chef, function(station)
				return station.kind == "sink"
			end)
			return sink and { station = sink, act = "grab" }
		end
		if held and held.kind == "plate" and not (job and job.plate == held.id) then
			if #held.contents > 0 then
				local bin = nearest(chef, function(station)
					return station.kind == "trash"
				end)
				return bin and { station = bin, act = "grab" }
			elseif job and not job.plate then
				job.plate = held.id
			else
				local rack = nearest(chef, function(station)
					return station.kind == "rack"
				end)
				return rack and { station = rack, act = "grab" }
			end
		end

		if not job then
			if held then
				return nil
			end
			return chores(chef, mine)
		end

		-- Where the dish has got to
		local plate = job.plate and sim.items[job.plate]
		if not plate then
			job.plate = nil
		end
		for ingredient, part in job.parts do
			if plate and table.find(plate.contents, ingredient) then
				part.status, part.item = "plated", nil
			elseif part.item then
				local item = sim.items[part.item]
				if not item or item.state == "burnt" then
					part.status, part.item = "todo", nil -- stolen, or ruined
				end
			elseif part.status ~= "todo" then
				part.status = "todo"
			end
		end

		if held and held.kind == "ingredient" then
			local def = Items.get(held.ingredient)
			if needsChop(def, held) then
				local board = nearest(chef, freeOf("board"))
				return board and { station = board, act = "grab" }
			elseif def.cook and held.state == def.cook.from then
				local stove = nearest(chef, freeOf(def.cook.station))
				return stove and { station = stove, act = "grab" }
			end
			local spot = stationOf(plate)
			if spot and held.state == def.plateState then
				return { station = spot, act = "grab" }
			end
			-- ready, and no plate to put it on yet: it waits on a counter
			if sim.state.lids then
				return nil
			end
			local rest = nearest(chef, freeOf("counter"))
			return rest and { station = rest, act = "grab" }
		end

		-- What could go on the plate right now, and what still needs hands
		local collect, handsNeeded, cooking, all = nil, false, nil, true
		local done = nil -- a stove with this dish's food cooked on it: that comes first
		for ingredient, part in job.parts do
			local def = Items.get(ingredient)
			if part.status ~= "plated" then
				all = false
				local item = part.item and sim.items[part.item]
				local at = stationOf(item)
				if item and at and item.state == def.plateState then
					if isCooker(at.kind) then
						done = done or at
					end
					collect = collect or at
				elseif item and at and isCooker(at.kind) then
					cooking = cooking or at
				elseif item then
					handsNeeded = true -- on a board: to chop, or to carry to the stove
				elseif def.plateState == "raw" then
					collect = collect or crateFor(chef, ingredient)
				else
					handsNeeded = true
				end
			end
		end

		if held and held.kind == "plate" then
			if all then
				local pass = openPass(chef)
				return pass and { station = pass, act = "grab", serve = true }
			elseif done or collect then
				return { station = done or collect, act = "grab" }
			elseif handsNeeded then
				if sim.state.lids then
					return nil
				end
				local spot = nearest(chef, freeOf("counter"))
				return spot and { station = spot, act = "grab" }
			elseif cooking then
				return { station = cooking, act = "wait" }
			end
			return nil
		end

		-- Empty hands
		for _, part in job.parts do
			local item = part.item and sim.items[part.item]
			local at = stationOf(item)
			if item and at and at.kind == "board" then
				local def = Items.get(item.ingredient)
				if needsChop(def, item) then
					if not at.user then
						return { station = at, act = "use" }
					end
				elseif def.cook and item.state == def.cook.from then
					if nearest(chef, freeOf(def.cook.station)) then
						return { station = at, act = "grab" }
					end
				end
			end
		end
		if done then
			local spot = stationOf(plate)
			if spot and not (spot.kind == "counter" and sim.state.lids) then
				return { station = spot, act = "grab" }
			elseif done.burn > 0 then
				return { station = done, act = "grab" } -- no plate to hand: just save it
			end
		end
		local function start(wantCook)
			for ingredient, part in job.parts do
				local def = Items.get(ingredient)
				local prepared = def.plateState ~= "raw"
				if part.status == "todo" and prepared and (def.cook ~= nil) == wantCook then
					local first = if def.chopTime and (not def.cook or def.cook.from ~= "raw")
						then "board"
						else def.cook.station
					local crate = crateFor(chef, ingredient)
					if crate and nearest(chef, freeOf(first)) then
						return {
							station = crate,
							act = "grab",
							took = function(item)
								part.status, part.item = "prep", item.id
							end,
						}
					end
				end
			end
			return nil
		end
		-- Either the cooking is started first and the chopping done while it cooks, or the
		-- other way about (where the boards are a long walk from the stoves, food put on
		-- first is burnt by the time the chef gets back). Each kitchen is played both ways
		-- and the better one kept: a player learns which suits a kitchen.
		local intent = if cookFirst then start(true) else nil
		if intent then
			return intent
		end
		if not plate then
			local source = nearest(chef, function(station)
				return (station.kind == "rack" or station.kind == "sink") and station.clean > 0
			end)
			if source then
				return {
					station = source,
					act = "grab",
					took = function(item)
						job.plate = item.id
					end,
				}
			end
			local wash = chores(chef, mine)
			if wash then
				return wash
			end
		end
		intent = start(false)
		if intent then
			return intent
		end
		local spot = stationOf(plate)
		local shut = spot ~= nil and spot.kind == "counter" and sim.state.lids
		if not cookFirst then
			if spot and collect and not shut then
				return { station = spot, act = "grab" }
			end
			intent = start(true)
			if intent then
				return intent
			end
		end
		if spot and not shut and (collect or (cooking and not handsNeeded)) then
			return { station = spot, act = "grab" }
		end
		return chores(chef, mine)
	end

	local slow = (level.twist and SLOW[level.twist.kind] or 1) * (1 - CROWD * (chefCount - 1))
	local speed = Config.WALK_SPEED / Config.CELL * profile.pace * slow

	local function update(chef)
		if chef.wait > 0 then
			chef.wait -= DT
			return
		end
		local player = sim.players[chef.id]
		if player.using then
			return
		end
		local intent = decide(chef)
		if not intent then
			chef.key = ""
			chef.wait = 0.3
			return
		end
		local station = intent.station
		if not beside(chef, station) then
			chef.key = ""
			chef.budget += DT * speed
			while chef.budget >= 1 do
				local path = route(chef, station)
				if not path or #path == 0 then
					chef.budget = 0
					break
				end
				chef.x, chef.z = path[1].x, path[1].z
				chef.budget -= 1
			end
			return
		end
		chef.budget = 0
		if intent.act == "wait" then
			return
		end
		local key = station.id .. intent.act
		if chef.key ~= key then
			chef.key = key
			local think = profile.think * (0.7 + 0.6 * random())
			chef.wait = think * (if sim.state.dark then DARK_THINK else 1)
			return
		end
		chef.key = ""
		local ok
		if TRACE then
			local held = player.held
			print(
				string.format(
					"%6.1f chef%d %s %s#%d held=%s",
					TRACE_CLOCK(),
					chef.id,
					intent.act,
					station.kind,
					station.id,
					held and (held.kind .. ":" .. held.ingredient .. ":" .. held.state) or "-"
				)
			)
		end
		if intent.act == "use" then
			ok = sim:use(chef.id, station.id)
		else
			ok = sim:grab(chef.id, station.id)
		end
		if not ok then
			if TRACE then
				print("        refused")
			end
			chef.wait = 0.5
		elseif intent.took and player.held then
			intent.took(player.held)
		elseif intent.serve then
			chef.job = nil
		end
	end

	local clock = 0
	TRACE_CLOCK = function()
		return clock
	end
	while clock < level.duration do
		book:step(DT)
		sim:step(DT)
		for _, chef in chefs do
			update(chef)
		end
		clock += DT
	end

	local thresholds = Levels.thresholds(level, chefCount)
	return {
		score = book.score,
		stars = Levels.starsFor(thresholds, book.score),
		served = book.served,
		missed = book.missed,
		spawned = book.spawned,
		streak = book.bestStreak,
		fires = stats.fires,
		wasted = stats.wasted,
		thresholds = thresholds,
	}
end

-- Run -------------------------------------------------------------------------------------

local wanted = {}
for _, arg in process.args do
	wanted[arg] = true
end

local results = {}
for _, level in Levels.list do
	if next(wanted) == nil or wanted[level.id] then
		for chefCount = 1, Config.MAX_PLAYERS do
			for _, profile in PROFILES do
				local total, thresholds
				for _, cookFirst in { true, false } do
					local sum = {
						score = 0,
						stars = 0,
						served = 0,
						missed = 0,
						fires = 0,
						wasted = 0,
						spawned = 0,
						streak = 0,
					}
					for _, seed in SEEDS do
						local round = playRound(level, chefCount, profile, seed, cookFirst)
						thresholds = round.thresholds
						for key in sum do
							sum[key] += round[key] / #SEEDS
						end
					end
					if not total or sum.score > total.score then
						total = sum
					end
				end
				table.insert(results, {
					level = level.id,
					index = level.index,
					difficulty = level.difficulty,
					twist = level.twist and level.twist.kind or "",
					chefs = chefCount,
					skill = profile.name,
					score = math.floor(total.score + 0.5),
					stars = math.floor(total.stars * 10 + 0.5) / 10,
					served = math.floor(total.served * 10 + 0.5) / 10,
					missed = math.floor(total.missed * 10 + 0.5) / 10,
					fires = math.floor(total.fires * 10 + 0.5) / 10,
					wasted = math.floor(total.wasted * 10 + 0.5) / 10,
					spawned = math.floor(total.spawned * 10 + 0.5) / 10,
					streak = math.floor(total.streak * 10 + 0.5) / 10,
					thresholds = thresholds,
				})
			end
		end
	end
end

if not fs.isDir("out") then
	fs.writeDir("out")
end
fs.writeFile("out/balance.json", serde.encode("json", results))

-- One row per kitchen and skill, a cell per party size: stars, score as a share of the
-- three-star target, and tickets that ran out.
print(
	string.format(
		"%-18s %-4s %-9s %-8s | %-12s %-12s %-12s %-12s",
		"kitchen",
		"diff",
		"twist",
		"skill",
		"1 chef",
		"2 chefs",
		"3 chefs",
		"4 chefs"
	)
)
local cells = {}
for _, result in results do
	local key = result.level .. "/" .. result.skill
	cells[key] = cells[key] or {}
	cells[key][result.chefs] = string.format(
		"%.1f* %3d%% -%d",
		result.stars,
		100 * result.score / result.thresholds[3],
		math.floor(result.missed + 0.5)
	)
end
for _, result in results do
	if result.chefs == 1 then
		local row = cells[result.level .. "/" .. result.skill]
		print(
			string.format(
				"%-18s %-4d %-9s %-8s | %-12s %-12s %-12s %-12s",
				result.level,
				result.difficulty,
				result.twist,
				result.skill,
				row[1],
				row[2],
				row[3],
				row[4]
			)
		)
	end
end
