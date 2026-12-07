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
local BotBrain = h.require(Kitchen.BotBrain)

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

	local chefs = {}
	local brain = BotBrain.new(sim, parsed, function()
		return book.orders
	end, chefs, cookFirst)
	local decide, route, beside = brain.decide, brain.route, brain.beside

	local rng = seed
	local function random()
		rng = (rng * 48271) % 2147483647
		return rng / 2147483647
	end

	for id = 1, chefCount do
		local spawn = parsed.spawns[id] or parsed.spawns[1]
		sim:addPlayer(id)
		chefs[id] = { id = id, x = spawn.x, z = spawn.z, wait = 0, budget = 0, key = "" }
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
	-- (the stand-in chefs do not pass things on, so they cannot play a team kitchen)
	if Levels.minChefs(level) == 1 and (next(wanted) == nil or wanted[level.id]) then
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
