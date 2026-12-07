--!strict
-- Kitchen rules as a pure state machine: no Instances, no services, no clocks.
-- The server feeds it validated player actions and a delta time; it reports what changed
-- through a Listener so a separate view layer can mirror it in the world.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared.Config)
local Grid = require(Shared.Util.Grid)
local Items = require(Shared.Items)
local Levels = require(Shared.Levels)
local Recipes = require(Shared.Recipes)
local Types = require(Shared.Types)

local Sim = {}
Sim.__index = Sim

export type Holder = { kind: "station" | "player" | "none", id: number }

export type Item = {
	id: number,
	kind: "ingredient" | "plate" | "tool",
	ingredient: string, -- "" for plates; which tool it is for tools
	state: Types.ItemState, -- ingredients only
	dirty: boolean, -- plates only
	contents: { string }, -- plates only: ingredient ids, each in its plated state
	count: number, -- plates only: dirty plates travel as one stack of this many
	holder: Holder,
}

export type Mode = "idle" | "chop" | "wash" | "cook" | "ready" | "burnt" | "fire"

export type Station = {
	id: number,
	kind: Types.StationKind,
	x: number,
	z: number,
	dir: Grid.Dir,
	ingredient: string,
	reachable: boolean,
	item: Item?,
	progress: number, -- seconds of chopping / washing / cooking done so far
	burn: number, -- seconds a cooked item has been left on the heat
	warned: boolean,
	clean: number, -- clean plates stacked here (rack, sink)
	dirty: number, -- dirty plates stacked here (return, sink)
	user: number?, -- player currently chopping / washing here, or spraying it
	burning: boolean, -- on fire: nothing can be done here until it is put out
	douse: number, -- seconds of spraying this fire has had
	spread: number, -- seconds since this fire last spread
	nextBelt: number?, -- belt: station the item travels to
	prevBelt: number?, -- belt: station that feeds this one (where items go in reverse)
	beltClock: number,
	group: number, -- pass windows: which group this one belongs to
}

export type PlayerState = {
	id: number,
	held: Item?,
	using: number?, -- station id being chopped / washed at, or sprayed
}

-- One chef's own pace at each job, on top of everything else (their equipped perks).
-- A job left out runs at the normal pace.
export type Rates = { chop: number?, wash: number?, douse: number? }

export type Listener = {
	itemCreated: (item: Item) -> (),
	itemChanged: (item: Item) -> (),
	itemMoved: (item: Item, from: Holder) -> (),
	itemRemoved: (item: Item) -> (),
	stationChanged: (station: Station) -> (),
	playerChanged: (player: PlayerState) -> (),
	fx: (name: string, stationId: number?, playerId: number?) -> (),
	served: (playerId: number, stationId: number, contents: { string }) -> (),
	-- the kitchen's twist moved to phase `phase`, which lasts another `left` seconds
	twist: (phase: number, left: number) -> (),
}

export type Sim = typeof(setmetatable(
	{} :: {
		level: Types.LevelDef,
		listener: Listener,
		stations: { Station },
		players: { [number]: PlayerState },
		items: { [number]: Item },
		nextItemId: number,
		returns: { number }, -- countdowns for plates on their way back from the dining room
		rackId: number?,
		returnId: number?,
		toolHome: number?, -- the counter the extinguisher starts on
		tool: Item?, -- the extinguisher, wherever it is
		fireTurn: number, -- which way the next fire spreads first
		width: number,
		byCell: { [number]: Station }, -- z * width + x -> station
		phase: number, -- where the kitchen's twist is in its cycle (1-based)
		phaseLeft: number,
		state: Types.TwistState,
		slideClock: number,
		seed: number, -- for the twists that pick things at random
		prepSpeed: number, -- multiplier on everyone's chopping and washing (a party boost)
		speeds: { [number]: number }, -- player id -> their own multiplier on top of that
		rates: { [number]: Rates }, -- player id -> what their equipped perks do for them
		plateCount: number, -- plates this kitchen has in all
		burnTime: number, -- how much longer cooked food lasts on the heat (a party perk)
	},
	Sim
))

local NONE: Holder = table.freeze({ kind = "none" :: "none", id = 0 })

local stockTool: (self: Sim) -> ()

local function isCooker(kind: Types.StationKind): boolean
	return kind == "grill" or kind == "pot"
end

local function holdsOneItem(kind: Types.StationKind): boolean
	return kind == "counter"
		or kind == "board"
		or kind == "belt"
		or kind == "grill"
		or kind == "pot"
end

-- What a fire can spread to.
local function flammable(kind: Types.StationKind): boolean
	return kind == "counter" or kind == "board" or kind == "grill" or kind == "pot"
end

local SPREAD_ORDER: { Grid.Dir } = { "E", "S", "W", "N" }

-- Where the extinguisher starts: a plain counter a few steps' walk from the heat and
-- never right beside a burner (the first thing a fire spreads to). The walk is over
-- ordinary floor only, so it is on the cooks' side of any drawbridge or portal and can
-- be reached without standing on one.
local function pickToolHome(
	stations: { Station },
	byCell: { [number]: Station },
	parsed: Grid.Parsed
): number?
	local width = parsed.width
	local walk: { [number]: number } = {}
	local queue: { Grid.Cell } = {}
	local function visit(x: number, z: number, steps: number)
		local key = z * width + x
		local ch = Grid.charAt(parsed, x, z)
		local plain = ch == "." or (ch >= "1" and ch <= "9")
		if walk[key] == nil and plain and x >= 0 and x < width then
			walk[key] = steps
			table.insert(queue, { x = x, z = z })
		end
	end
	local cookers = 0
	for _, station in stations do
		if isCooker(station.kind) then
			cookers += 1
			for _, o in Grid.OFFSET do
				visit(station.x + o.x, station.z + o.z, 0)
			end
		end
	end
	if cookers == 0 then
		return nil
	end
	local head = 1
	while head <= #queue do
		local cell = queue[head]
		head += 1
		local steps = walk[cell.z * width + cell.x]
		for _, o in Grid.OFFSET do
			visit(cell.x + o.x, cell.z + o.z, steps + 1)
		end
	end

	local best: number? = nil
	local bestScore = math.huge
	for _, station in stations do
		if station.kind == "counter" and station.reachable then
			local nearest = math.huge
			local beside = false
			for _, o in Grid.OFFSET do
				local x, z = station.x + o.x, station.z + o.z
				if x >= 0 and x < width then
					local neighbour = byCell[z * width + x]
					if neighbour and isCooker(neighbour.kind) then
						beside = true
					end
					local steps = walk[z * width + x]
					if steps and steps < nearest then
						nearest = steps
					end
				end
			end
			-- (beside a burner, or off the cooks' floor, only if there is nowhere better)
			local score = if nearest == math.huge then 1000 else math.abs(nearest - 3)
			if beside then
				score += 500
			end
			if score < bestScore then
				best, bestScore = station.id, score
			end
		end
	end
	return best
end

function Sim.new(level: Types.LevelDef, parsed: Grid.Parsed, listener: Listener): Sim
	local self = setmetatable({
		level = level,
		listener = listener,
		stations = {},
		players = {},
		items = {},
		nextItemId = 1,
		returns = {},
		rackId = nil :: number?,
		returnId = nil :: number?,
		toolHome = nil :: number?,
		tool = nil :: Item?,
		fireTurn = 0,
		width = parsed.width,
		byCell = {},
		phase = 1,
		phaseLeft = 0,
		state = Levels.twistState(level, 1),
		slideClock = 0,
		seed = 20077 + level.index * 7919,
		prepSpeed = 1,
		speeds = {},
		rates = {},
		burnTime = 1,
		plateCount = level.plates,
	}, Sim)

	local phases = level.twist and level.twist.phases
	if phases and #phases > 0 then
		self.phaseLeft = phases[1]
	end

	for _, cell in parsed.stations do
		local station: Station = {
			id = cell.id,
			kind = cell.kind,
			x = cell.x,
			z = cell.z,
			dir = cell.dir,
			ingredient = cell.ingredient,
			reachable = cell.reachable,
			item = nil,
			progress = 0,
			burn = 0,
			warned = false,
			clean = 0,
			dirty = 0,
			user = nil,
			burning = false,
			douse = 0,
			spread = 0,
			nextBelt = nil,
			prevBelt = nil,
			beltClock = 0,
			group = cell.group,
		}
		self.stations[cell.id] = station
		self.byCell[cell.z * parsed.width + cell.x] = station
		if cell.kind == "rack" and not self.rackId then
			self.rackId = cell.id
			station.clean = level.plates
			self.plateCount = level.plates
		elseif cell.kind == "return" and not self.returnId then
			self.returnId = cell.id
		end
	end

	-- Link each belt cell to the belt cell it feeds.
	for _, station in self.stations do
		if station.kind == "belt" then
			local o = Grid.OFFSET[station.dir]
			local nextCell = Grid.stationAt(parsed, station.x + o.x, station.z + o.z)
			if nextCell and nextCell.kind == "belt" then
				station.nextBelt = nextCell.id
				self.stations[nextCell.id].prevBelt = station.id
			end
		end
	end

	if Config.FIRE then
		self.toolHome = pickToolHome(self.stations, self.byCell, parsed)
		stockTool(self)
	end

	return self
end

-- Queries ---------------------------------------------------------------------

function Sim.getStation(self: Sim, stationId: number): Station?
	return self.stations[stationId]
end

function Sim.getPlayer(self: Sim, playerId: number): PlayerState?
	return self.players[playerId]
end

-- How fast this chef chops or washes, as a multiple of the normal pace.
local function prepRate(self: Sim, playerId: number, job: "chop" | "wash"): number
	local rates = self.rates[playerId]
	local own = if rates then (if job == "chop" then rates.chop else rates.wash) or 1 else 1
	return self.prepSpeed * (self.speeds[playerId] or 1) * own
end

-- How fast this chef puts a fire out, as a multiple of the normal pace.
local function douseRate(self: Sim, playerId: number): number
	local rates = self.rates[playerId]
	return if rates then rates.douse or 1 else 1
end

-- What the station is doing right now, how far along it is (0-1), and how fast that
-- fraction is growing per second. Views replicate this only when it changes and let
-- clients extrapolate, so progress bars cost no per-frame network traffic.
function Sim.progressOf(self: Sim, station: Station): (Mode, number, number)
	local item = station.item
	if station.burning then
		local rate = if station.user then douseRate(self, station.user) / Config.DOUSE_TIME else 0
		return "fire", station.douse / Config.DOUSE_TIME, rate
	end
	if station.kind == "sink" then
		if station.dirty > 0 then
			local rate = if station.user
				then prepRate(self, station.user, "wash") / Config.WASH_TIME
				else 0
			return "wash", station.progress / Config.WASH_TIME, rate
		end
		return "idle", 0, 0
	end
	if not item or item.kind ~= "ingredient" then
		return "idle", 0, 0
	end
	local def = Items.get(item.ingredient)
	if not def then
		return "idle", 0, 0
	end
	if station.kind == "board" then
		local chopTime = def.chopTime
		if chopTime and item.state == "raw" and (station.progress > 0 or station.user) then
			local rate = if station.user then prepRate(self, station.user, "chop") / chopTime else 0
			return "chop", station.progress / chopTime, rate
		end
		return "idle", 0, 0
	end
	if isCooker(station.kind) then
		local cook = def.cook
		if not cook or cook.station ~= station.kind then
			return "idle", 0, 0
		end
		local heat = self.state.heat -- (a flaring stove hurries both)
		if item.state == "burnt" then
			return "burnt", 1, 0
		elseif item.state == "cooked" then
			return "ready", station.burn / cook.burn, heat / self.burnTime / cook.burn
		elseif item.state == cook.from then
			return "cook", station.progress / cook.time, heat / cook.time
		end
	end
	return "idle", 0, 0
end

function Sim.canPlate(_self: Sim, item: Item): boolean
	if item.kind ~= "ingredient" then
		return false
	end
	local def = Items.get(item.ingredient)
	return def ~= nil and def.plateState == item.state
end

-- Internals -------------------------------------------------------------------

local function newItem(self: Sim, kind: "ingredient" | "plate" | "tool", ingredient: string): Item
	local item: Item = {
		id = self.nextItemId,
		kind = kind,
		ingredient = ingredient,
		state = "raw",
		dirty = false,
		contents = {},
		count = 1,
		holder = NONE,
	}
	self.nextItemId += 1
	self.items[item.id] = item
	return item
end

local function detach(self: Sim, item: Item)
	local holder = item.holder
	if holder.kind == "station" then
		local station = self.stations[holder.id]
		if station and station.item == item then
			station.item = nil
			station.progress = 0
			station.burn = 0
			station.warned = false
			if station.user then
				local user = self.players[station.user]
				if user then
					user.using = nil
					self.listener.playerChanged(user)
				end
				station.user = nil
			end
		end
	elseif holder.kind == "player" then
		local player = self.players[holder.id]
		if player and player.held == item then
			player.held = nil
		end
	end
end

local function touchHolder(self: Sim, holder: Holder)
	if holder.kind == "station" then
		local station = self.stations[holder.id]
		if station then
			self.listener.stationChanged(station)
		end
	elseif holder.kind == "player" then
		local player = self.players[holder.id]
		if player then
			self.listener.playerChanged(player)
		end
	end
end

local function give(self: Sim, item: Item, to: Holder, created: boolean?)
	local from = item.holder
	detach(self, item)
	item.holder = to
	if to.kind == "station" then
		local station = self.stations[to.id]
		station.item = item
		station.progress = 0
		station.burn = 0
		station.warned = false
		station.beltClock = 0
	elseif to.kind == "player" then
		self.players[to.id].held = item
	end
	if created then
		self.listener.itemCreated(item)
	else
		self.listener.itemMoved(item, from)
	end
	touchHolder(self, from)
	touchHolder(self, to)
end

local function destroy(self: Sim, item: Item)
	local from = item.holder
	detach(self, item)
	item.holder = NONE
	self.items[item.id] = nil
	if self.tool == item then
		self.tool = nil
	end
	self.listener.itemRemoved(item)
	touchHolder(self, from)
end

local function addToPlate(self: Sim, plate: Item, ingredient: Item): boolean
	if plate.kind ~= "plate" or plate.dirty or not self:canPlate(ingredient) then
		return false
	end
	if not Recipes.canExtend(self.level.recipes, plate.contents, ingredient.ingredient) then
		return false
	end
	table.insert(plate.contents, ingredient.ingredient)
	destroy(self, ingredient)
	self.listener.itemChanged(plate)
	return true
end

local function stationHolder(station: Station): Holder
	return { kind = "station", id = station.id }
end

local function playerHolder(player: PlayerState): Holder
	return { kind = "player", id = player.id }
end

local function accepts(station: Station, item: Item): boolean
	if isCooker(station.kind) then
		if item.kind ~= "ingredient" then
			return false
		end
		local def = Items.get(item.ingredient)
		local cook = def and def.cook
		return cook ~= nil and cook.station == station.kind and item.state == cook.from
	end
	return true
end

local function deny(self: Sim, station: Station, player: PlayerState): boolean
	self.listener.fx("deny", station.id, player.id)
	return false
end

-- A twist has this station shut for now: say so, and leave everything where it is.
local function shut(self: Sim, station: Station, player: PlayerState): boolean
	self.listener.fx("closed", station.id, player.id)
	return false
end

-- Fire ------------------------------------------------------------------------

local function ignite(self: Sim, station: Station)
	if station.burning then
		return
	end
	if station.user then
		self:stopUse(station.user)
	end
	station.burning = true
	station.douse = 0
	station.spread = 0
	self.listener.stationChanged(station)
	self.listener.fx("fire", station.id, nil)
end

-- A fire that is being sprayed dies down; one that is left alone catches the next
-- thing along the worktop. It never takes the counter the extinguisher is resting on.
local function stepFire(self: Sim, station: Station, dt: number)
	local userId = station.user
	if userId then
		station.douse += dt * douseRate(self, userId)
		if station.douse >= Config.DOUSE_TIME then
			station.burning = false
			station.douse = 0
			station.spread = 0
			self:stopUse(userId)
			self.listener.stationChanged(station)
			self.listener.fx("fire_out", station.id, userId)
		end
		return
	end
	station.spread += dt
	if station.spread < Config.FIRE_SPREAD then
		return
	end
	station.spread = 0
	self.fireTurn += 1
	for i = 1, #SPREAD_ORDER do
		local o = Grid.OFFSET[SPREAD_ORDER[(self.fireTurn + i) % #SPREAD_ORDER + 1]]
		local x, z = station.x + o.x, station.z + o.z
		local near = if x >= 0 and x < self.width then self.byCell[z * self.width + x] else nil
		local item = near and near.item
		-- (only worktops a chef can stand at: a fire nobody could spray would never go out)
		local catches = near ~= nil and near.reachable and flammable(near.kind) and not near.burning
		if near and catches and not (item and item.kind == "tool") then
			ignite(self, near)
			return
		end
	end
end

-- The nearest free counter to the extinguisher's own.
local function toolSpot(self: Sim): Station?
	local home = self.toolHome and self.stations[self.toolHome]
	if not home then
		return nil
	end
	local best: Station? = nil
	local bestDistance = math.huge
	for _, station in self.stations do
		local free = station.kind == "counter" and station.reachable and not station.item
		if free and not station.burning then
			local distance = math.abs(station.x - home.x) + math.abs(station.z - home.z)
			if distance < bestDistance then
				best, bestDistance = station, distance
			end
		end
	end
	return best
end

-- The extinguisher is never lost: it goes back to its counter, or the nearest free one.
local function rehome(self: Sim, tool: Item)
	local spot = toolSpot(self)
	if spot then
		give(self, tool, stationHolder(spot))
	else
		destroy(self, tool) -- every counter is taken: stockTool brings one out later
	end
end

-- Puts the extinguisher out if the kitchen should have one and does not.
stockTool = function(self: Sim)
	if self.tool then
		return
	end
	local spot = toolSpot(self)
	if spot then
		local tool = newItem(self, "tool", "extinguisher")
		self.tool = tool
		give(self, tool, stationHolder(spot), true)
	end
end

-- Players ---------------------------------------------------------------------

function Sim.addPlayer(self: Sim, playerId: number)
	if not self.players[playerId] then
		self.players[playerId] = { id = playerId, held = nil, using = nil }
	end
end

-- Puts a plate back into circulation (used when a chef leaves or a served plate returns).
local function recyclePlate(self: Sim, dirty: boolean)
	local returnStation = self.returnId and self.stations[self.returnId]
	local rack = self.rackId and self.stations[self.rackId]
	if dirty and returnStation then
		returnStation.dirty += 1
		self.listener.stationChanged(returnStation)
		self.listener.fx("plate_back", returnStation.id, nil)
	elseif rack then
		rack.clean += 1
		self.listener.stationChanged(rack)
		self.listener.fx("plate_back", rack.id, nil)
	end
end

-- Takes an item out of play for good. What the kitchen has only so many of comes back
-- where it started: the extinguisher to its counter, a plate (emptied) to the rack or,
-- dirty, to the return. Food is simply gone.
local function discard(self: Sim, item: Item)
	if item.kind == "tool" then
		rehome(self, item)
		return
	end
	local wasPlate, wasDirty, count = item.kind == "plate", item.dirty, item.count
	destroy(self, item)
	if wasPlate then
		for _ = 1, count do
			recyclePlate(self, wasDirty)
		end
	end
end

function Sim.removePlayer(self: Sim, playerId: number)
	local player = self.players[playerId]
	if not player then
		return
	end
	self:stopUse(playerId)
	local held = player.held
	if held then
		discard(self, held)
	end
	self.players[playerId] = nil
end

-- Actions ---------------------------------------------------------------------

function Sim.stopUse(self: Sim, playerId: number)
	local player = self.players[playerId]
	if not player or not player.using then
		return
	end
	local station = self.stations[player.using]
	player.using = nil
	if station and station.user == playerId then
		station.user = nil
		self.listener.stationChanged(station)
	end
	self.listener.playerChanged(player)
end

-- Chop at a board, scrub at a sink, or spray a fire with the extinguisher. Work
-- continues on its own until it is finished, the chef walks away (the server calls
-- stopUse) or grabs something.
function Sim.use(self: Sim, playerId: number, stationId: number): boolean
	local player = self.players[playerId]
	local station = self.stations[stationId]
	if not player or not station then
		return false
	end
	if player.using == stationId then
		return true
	end
	if station.user and station.user ~= playerId then
		return deny(self, station, player)
	end

	local held = player.held
	local ok = false
	if station.burning then
		-- the only thing to do with a fire is spray it
		ok = held ~= nil and held.kind == "tool"
	elseif held then
		ok = false
	elseif station.kind == "board" then
		local item = station.item
		if item and item.kind == "ingredient" and item.state == "raw" then
			local def = Items.get(item.ingredient)
			ok = def ~= nil and def.chopTime ~= nil
		end
	elseif station.kind == "sink" then
		if station.dirty > 0 and not self.state.water then
			return shut(self, station, player) -- nothing comes out of the tap
		end
		ok = station.dirty > 0
	end
	if not ok then
		return deny(self, station, player)
	end

	self:stopUse(playerId)
	station.user = playerId
	player.using = stationId
	self.listener.stationChanged(station)
	self.listener.playerChanged(player)
	return true
end

-- The one-button "grab / place / combine / serve" action.
function Sim.grab(self: Sim, playerId: number, stationId: number): boolean
	local player = self.players[playerId]
	local station = self.stations[stationId]
	if not player or not station then
		return false
	end
	self:stopUse(playerId)

	local held = player.held
	local kind = station.kind
	local fx = self.listener.fx

	if station.burning then
		-- Nothing comes off a burning worktop, except the extinguisher itself.
		local on = station.item
		if not held and on and on.kind == "tool" then
			give(self, on, playerHolder(player))
			fx("grab", station.id, playerId)
			return true
		end
		return deny(self, station, player)
	end

	if kind == "gadget" then
		return deny(self, station, player) -- nothing goes on a gadget's counter
	end

	if kind == "crate" then
		local openCrates = self.state.openCrates
		if openCrates ~= 0 and station.group ~= openCrates then
			return shut(self, station, player)
		end
		if not held then
			give(self, newItem(self, "ingredient", station.ingredient), playerHolder(player), true)
			fx("grab", station.id, playerId)
			return true
		elseif
			held.kind == "ingredient"
			and held.ingredient == station.ingredient
			and held.state == "raw"
		then
			destroy(self, held)
			fx("place", station.id, playerId)
			return true
		elseif held.kind == "plate" and not held.dirty then
			-- Ingredients that need no prep can go straight from the crate onto a plate.
			local def = Items.get(station.ingredient)
			if
				def
				and def.plateState == "raw"
				and Recipes.canExtend(self.level.recipes, held.contents, station.ingredient)
			then
				table.insert(held.contents, station.ingredient)
				self.listener.itemChanged(held)
				fx("plate_add", station.id, playerId)
				return true
			end
		end
		return deny(self, station, player)
	end

	if kind == "trash" then
		if not held then
			return deny(self, station, player)
		elseif held.kind == "ingredient" then
			destroy(self, held)
		elseif #held.contents > 0 then
			table.clear(held.contents)
			self.listener.itemChanged(held)
		else
			return deny(self, station, player)
		end
		fx("trash", station.id, playerId)
		return true
	end

	if kind == "rack" then
		if not held and station.clean > 0 then
			station.clean -= 1
			give(self, newItem(self, "plate", ""), playerHolder(player), true)
			self.listener.stationChanged(station)
			fx("grab", station.id, playerId)
			return true
		elseif held and held.kind == "plate" and not held.dirty and #held.contents == 0 then
			destroy(self, held)
			station.clean += 1
			self.listener.stationChanged(station)
			fx("place", station.id, playerId)
			return true
		end
		return deny(self, station, player)
	end

	if kind == "return" then
		-- Dirty plates travel as one stack: a chef takes every plate that is waiting,
		-- and takes the newcomers too if they come back for more.
		local holdsDirty = held ~= nil and held.kind == "plate" and held.dirty
		if station.dirty > 0 and (not held or holdsDirty) then
			local waiting = station.dirty
			station.dirty = 0
			if held then
				held.count += waiting
				self.listener.itemChanged(held)
			else
				local stack = newItem(self, "plate", "")
				stack.dirty = true
				stack.count = waiting
				give(self, stack, playerHolder(player), true)
			end
			self.listener.stationChanged(station)
			fx("grab", station.id, playerId)
			return true
		elseif held and holdsDirty then
			station.dirty += held.count
			destroy(self, held)
			self.listener.stationChanged(station)
			fx("place", station.id, playerId)
			return true
		end
		return deny(self, station, player)
	end

	if kind == "sink" then
		if held and held.kind == "plate" and held.dirty then
			station.dirty += held.count
			destroy(self, held)
			self.listener.stationChanged(station)
			fx("place", station.id, playerId)
			return true
		elseif not held and station.clean > 0 then
			station.clean -= 1
			give(self, newItem(self, "plate", ""), playerHolder(player), true)
			self.listener.stationChanged(station)
			fx("grab", station.id, playerId)
			return true
		end
		return deny(self, station, player)
	end

	if kind == "pass" then
		local open = self.state.openGroup
		if open ~= 0 and station.group ~= open then
			return shut(self, station, player)
		end
		if held and held.kind == "plate" and not held.dirty and #held.contents > 0 then
			local contents = table.clone(held.contents)
			destroy(self, held)
			table.insert(self.returns, Config.PLATE_RETURN_DELAY)
			self.listener.served(playerId, station.id, contents)
			return true
		end
		return deny(self, station, player)
	end

	if not holdsOneItem(kind) then
		return false
	end

	local on = station.item
	if kind == "counter" and self.state.lids then
		-- Covered: nothing goes on or comes off. The extinguisher is the exception,
		-- because a kitchen that cannot reach it burns down.
		if held or not on or on.kind ~= "tool" then
			return shut(self, station, player)
		end
	end
	if not held then
		if not on then
			return false
		end
		give(self, on, playerHolder(player))
		fx("grab", station.id, playerId)
		return true
	end

	if not on then
		if not accepts(station, held) then
			return deny(self, station, player)
		end
		give(self, held, stationHolder(station))
		fx("place", station.id, playerId)
		return true
	end

	-- Both hands and station are occupied: try to build a dish.
	if held.kind == "plate" and on.kind == "ingredient" then
		if addToPlate(self, held, on) then
			fx("plate_add", station.id, playerId)
			return true
		end
	elseif held.kind == "ingredient" and on.kind == "plate" then
		if addToPlate(self, on, held) then
			fx("plate_add", station.id, playerId)
			return true
		end
	end
	if held.kind == "plate" and held.dirty and on.kind == "plate" and on.dirty then
		-- dirty plates stack on each other wherever they are put down
		on.count += held.count
		destroy(self, held)
		self.listener.itemChanged(on)
		fx("place", station.id, playerId)
		return true
	end
	return deny(self, station, player)
end

-- Time ------------------------------------------------------------------------

local function stepCooker(self: Sim, station: Station, elapsed: number)
	local dt = elapsed * self.state.heat
	local item = station.item
	if not item or item.kind ~= "ingredient" then
		return
	end
	local def = Items.get(item.ingredient)
	local cook = def and def.cook
	if not cook or cook.station ~= station.kind then
		return
	end
	if item.state == cook.from then
		station.progress += dt
		if station.progress >= cook.time then
			item.state = "cooked"
			station.burn = 0
			station.warned = false
			self.listener.itemChanged(item)
			self.listener.stationChanged(station)
			self.listener.fx("cook_done", station.id, nil)
		end
	elseif item.state == "cooked" then
		station.burn += dt / self.burnTime
		if not station.warned and station.burn >= cook.burn * Config.BURN_WARN_AT then
			station.warned = true
			self.listener.fx("burn_warn", station.id, nil)
		end
		if station.burn >= cook.burn then
			item.state = "burnt"
			self.listener.itemChanged(item)
			self.listener.stationChanged(station)
			self.listener.fx("burnt", station.id, nil)
			if Config.FIRE then
				ignite(self, station)
			end
		end
	end
end

local function stepBoard(self: Sim, station: Station, dt: number)
	local item = station.item
	local userId = station.user
	if not userId or not item then
		return
	end
	local def = Items.get(item.ingredient)
	local chopTime = def and def.chopTime
	if not chopTime or item.state ~= "raw" then
		self:stopUse(userId)
		return
	end
	station.progress += dt * prepRate(self, userId, "chop")
	if station.progress >= chopTime then
		item.state = "chopped"
		station.progress = 0
		self.listener.itemChanged(item)
		self.listener.fx("chop_done", station.id, userId)
		self:stopUse(userId)
		self.listener.stationChanged(station)
	end
end

local function stepSink(self: Sim, station: Station, dt: number)
	local userId = station.user
	if not userId then
		return
	end
	if station.dirty <= 0 or not self.state.water then
		self:stopUse(userId)
		return
	end
	station.progress += dt * prepRate(self, userId, "wash")
	if station.progress >= Config.WASH_TIME then
		station.progress = 0
		station.dirty -= 1
		station.clean += 1
		self.listener.fx("wash_done", station.id, userId)
		if station.dirty <= 0 then
			self:stopUse(userId)
		end
		self.listener.stationChanged(station)
	end
end

-- Gadgets ----------------------------------------------------------------------

-- Dirty plates waiting at the return and in the sink (not ones being carried about).
function Sim.dirtyPlates(self: Sim): number
	local count = 0
	for _, station in self.stations do
		-- (the return's plates go back to the rack, so they need one to go to)
		if station.kind == "sink" or (station.kind == "return" and self.rackId) then
			count += station.dirty
		end
	end
	return count
end

-- Sparkle Spray: every one of those plates is clean. The sink's are ready to pick up
-- where they are; the return's go back on the rack. Returns how many were cleaned.
function Sim.cleanPlates(self: Sim): number
	local rack = self.rackId and self.stations[self.rackId]
	local cleaned = 0
	for _, station in self.stations do
		if
			station.dirty > 0 and (station.kind == "sink" or (station.kind == "return" and rack))
		then
			local home = if station.kind == "sink" then station else rack :: Station
			if station.user then
				self:stopUse(station.user)
			end
			cleaned += station.dirty
			home.clean += station.dirty
			station.dirty = 0
			station.progress = 0
			self.listener.stationChanged(station)
			if home ~= station then
				self.listener.stationChanged(home)
			end
		end
	end
	return cleaned
end

-- Prep speed -----------------------------------------------------------------

-- Progress bars extrapolate from a rate, so anyone already working needs a fresh one.
local function refreshWorkers(self: Sim, playerId: number?)
	for _, station in self.stations do
		local busy = station.kind == "board" or station.kind == "sink" or station.burning
		if busy and station.user and (playerId == nil or station.user == playerId) then
			self.listener.stationChanged(station)
		end
	end
end

-- Everyone chops and washes `multiplier` times as fast (a party boost).
function Sim.setPrepSpeed(self: Sim, multiplier: number)
	self.prepSpeed = math.clamp(multiplier, 0.25, 4)
	refreshWorkers(self, nil)
end

-- One chef's own pace, on top of the party's (a game pass).
function Sim.setPlayerSpeed(self: Sim, playerId: number, multiplier: number)
	self.speeds[playerId] = math.clamp(multiplier, 0.25, 4)
	refreshWorkers(self, playerId)
end

-- One chef's own pace at chopping, washing and putting fires out, on top of the party's
-- and their pass's (their equipped perks). Nil puts them back to the normal pace.
function Sim.setPlayerRates(self: Sim, playerId: number, rates: Rates?)
	local function pace(value: number?): number?
		if value == nil or value ~= value then
			return nil
		end
		return math.clamp(value, 0.25, 4)
	end
	self.rates[playerId] = if rates
		then { chop = pace(rates.chop), wash = pace(rates.wash), douse = pace(rates.douse) }
		else nil
	refreshWorkers(self, playerId)
end

-- Cooked food lasts `multiplier` times as long on the heat before it burns (a party
-- perk). Food that is already past cooked keeps the share of its time it has used.
-- The rack holds `count` plates in all from now on (a bigger party gets more). Plates
-- already out stay out: only the difference is put on, or taken off, the rack.
function Sim.setPlates(self: Sim, count: number)
	local rack = self.rackId and self.stations[self.rackId]
	if not rack or count ~= count then
		return
	end
	local wanted = math.clamp(math.floor(count), 1, 12)
	local change = wanted - self.plateCount
	if change ~= 0 then
		self.plateCount = wanted
		rack.clean = math.max(0, rack.clean + change)
		self.listener.stationChanged(rack)
	end
end

function Sim.setBurnTime(self: Sim, multiplier: number)
	if multiplier ~= multiplier then
		return
	end
	self.burnTime = math.clamp(multiplier, 0.25, 4)
	-- (the warning bars extrapolate from a rate too)
	for _, station in self.stations do
		local item = station.item
		if isCooker(station.kind) and item and item.state == "cooked" then
			self.listener.stationChanged(station)
		end
	end
end

-- Twists ---------------------------------------------------------------------

-- Every crate hands its ingredient to the next crate along.
local function shuffleCrates(self: Sim)
	local crates: { Station } = {}
	for _, station in self.stations do
		if station.kind == "crate" then
			table.insert(crates, station)
		end
	end
	if #crates < 2 then
		return
	end
	local carried = crates[#crates].ingredient
	for _, crate in crates do
		crate.ingredient, carried = carried, crate.ingredient
		self.listener.stationChanged(crate)
	end
	self.listener.fx("shuffle", nil, nil)
end

-- The next number in the kitchen's own sequence, from 1 to `n`. (A Sim has no clock and
-- no Random: the same play always gives the same kitchen.)
local function pick(self: Sim, n: number): number
	self.seed = (self.seed * 48271) % 2147483647
	return self.seed % n + 1
end

local function loose(station: Station): boolean
	local item = station.item
	return station.kind == "counter"
		and station.reachable
		and not station.burning
		and item ~= nil
		and item.kind ~= "tool"
end

-- The poltergeist: everything left on a plain counter hops to another free counter.
-- Nothing is lost and nothing lands where a chef cannot get it; the extinguisher and
-- anything on a burning worktop stay put.
local function haunt(self: Sim)
	local movers: { Station } = {}
	local free: { Station } = {}
	for _, station in self.stations do
		if loose(station) then
			table.insert(movers, station)
		elseif
			station.kind == "counter"
			and station.reachable
			and not station.burning
			and not station.item
		then
			table.insert(free, station)
		end
	end
	if #movers == 0 or #free == 0 then
		return
	end
	for _, station in movers do
		local index = pick(self, #free)
		local target = free[index]
		free[index] = station -- (the counter it left is free for the next one)
		give(self, station.item :: Item, stationHolder(target))
	end
	self.listener.fx("haunt", nil, nil)
end

-- The raccoons: loose ingredients on plain counters are gone. Anything on a plate is
-- safe, and so is whatever is on a board or a stove.
local function raid(self: Sim)
	local taken = 0
	for _, station in self.stations do
		local item = station.item
		if item and item.kind == "ingredient" and loose(station) then
			destroy(self, item)
			self.listener.fx("raided", station.id, nil)
			taken += 1
		end
	end
	if taken > 0 then
		self.listener.fx("raid", nil, nil)
	end
end

-- The twist's cycle moved on a phase: work out what that means for the kitchen.
local function enterPhase(self: Sim)
	local twist = self.level.twist
	if not twist then
		return
	end
	local before = self.state
	local after = Levels.twistState(self.level, self.phase)
	self.state = after
	if twist.kind == "shuffle" then
		shuffleCrates(self)
	elseif twist.kind == "reverse" and before.reversed ~= after.reversed then
		for _, station in self.stations do
			if station.kind == "belt" then
				station.beltClock = 0
			end
		end
	elseif twist.kind == "tilt" then
		self.slideClock = 0
	elseif twist.kind == "pressure" and before.water ~= after.water then
		for _, station in self.stations do
			if station.kind == "sink" then
				if station.user and not after.water then
					self:stopUse(station.user) -- (this republishes the sink)
				else
					self.listener.stationChanged(station)
				end
			end
		end
	elseif twist.kind == "flare" and before.heat ~= after.heat then
		-- progress bars run from a rate: every stove with something on it has a new one
		for _, station in self.stations do
			if isCooker(station.kind) and station.item then
				self.listener.stationChanged(station)
			end
		end
		if after.heat > 1 then
			self.listener.fx("flare", nil, nil)
		end
	elseif twist.kind == "haunt" and before.warning and not after.warning then
		haunt(self)
	elseif twist.kind == "raid" and before.warning and not after.warning then
		raid(self)
	end
	self.listener.twist(self.phase, self.phaseLeft)
end

-- A leaning deck: loose things on plain counters slide one counter downhill, the one
-- furthest downhill first so a row of them moves together.
local function slide(self: Sim, lean: number)
	local movers: { Station } = {}
	for _, station in self.stations do
		if station.kind == "counter" and station.item and not station.burning then
			table.insert(movers, station)
		end
	end
	table.sort(movers, function(a, b)
		return if lean > 0 then a.x > b.x else a.x < b.x
	end)
	local moved = false
	for _, station in movers do
		local downhill = self.byCell[station.z * self.width + station.x + lean]
		local onMap = station.x + lean >= 0 and station.x + lean < self.width
		local free = downhill and downhill.kind == "counter" and not downhill.item
		-- (never into a corner nobody can reach, and never into a fire)
		if onMap and downhill and free and downhill.reachable and not downhill.burning then
			give(self, station.item :: Item, stationHolder(downhill))
			moved = true
		end
	end
	if moved then
		self.listener.fx("slide", nil, nil)
	end
end

local function stepTwist(self: Sim, dt: number)
	local twist = self.level.twist
	local phases = twist and twist.phases
	if not phases or #phases == 0 then
		return
	end
	self.phaseLeft -= dt
	while self.phaseLeft <= 0 do
		self.phase = self.phase % #phases + 1
		self.phaseLeft += math.max(phases[self.phase], 0.1)
		enterPhase(self)
	end
	if self.state.tilt ~= 0 then
		self.slideClock += dt
		if self.slideClock >= Config.SLIDE_STEP then
			self.slideClock -= Config.SLIDE_STEP
			slide(self, self.state.tilt)
		end
	end
end

function Sim.step(self: Sim, dt: number)
	stepTwist(self, dt)

	-- Belts first, far end to near end is not needed: an item that just arrived has a
	-- fresh clock, so nothing moves twice in one step.
	for _, station in self.stations do
		if station.kind == "belt" and station.item then
			station.beltClock += dt
			local nextId = if self.state.reversed then station.prevBelt else station.nextBelt
			if nextId and station.beltClock >= Config.BELT_STEP then
				local nextStation = self.stations[nextId]
				if nextStation.item == nil then
					give(self, station.item :: Item, stationHolder(nextStation))
					self.listener.fx("belt", nextStation.id, nil)
				end
			end
		end
	end

	for _, station in self.stations do
		if station.burning then
			stepFire(self, station, dt)
		elseif station.kind == "board" then
			stepBoard(self, station, dt)
		elseif station.kind == "sink" then
			stepSink(self, station, dt)
		elseif isCooker(station.kind) then
			stepCooker(self, station, dt)
		end
	end

	for i = #self.returns, 1, -1 do
		self.returns[i] -= dt
		if self.returns[i] <= 0 then
			table.remove(self.returns, i)
			recyclePlate(self, true)
		end
	end

	if self.toolHome and not self.tool then
		stockTool(self)
	end
end

return Sim
