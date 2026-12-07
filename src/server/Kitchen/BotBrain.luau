--!nocheck
-- A stand-in chef's head: what to do next in a kitchen, and how to walk there. It works on
-- the Sim alone (no Instances), so the balance check (tests/balance) and the test
-- experience's bots (Systems/Bots) share it.
--
-- A stand-in claims the oldest ticket nobody is making and makes that dish alone: starts
-- whatever has to cook, fetches a plate and puts it on a counter, chops the rest, collects
-- everything onto the plate and serves it. Between dishes it washes plates and clears up;
-- one of them at a time fetches the extinguisher when something is alight.
--
--   chefs    the stand-ins, by id: { id, x, z (the cell they stand in), job, fire }
--   orders   the tickets open right now, oldest first
--   cookFirst  start the cooking before the chopping (see `decide`)

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Grid = require(Shared.Util.Grid)
local Items = require(Shared.Items)
local Recipes = require(Shared.Recipes)

local BotBrain = {}

local function isCooker(kind)
	return kind == "grill" or kind == "pot"
end

function BotBrain.new(sim, parsed, orders, chefs, cookFirst)
	local width = parsed.width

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
			for _, order in orders() do
				open = open or order.id == job.order
			end
			if not open then
				local again = nil
				for _, order in orders() do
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
			for _, order in orders() do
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

	return { decide = decide, route = route, beside = beside, walkable = walkable }
end

return BotBrain
