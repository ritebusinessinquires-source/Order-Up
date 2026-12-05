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
	kind: "ingredient" | "plate",
	ingredient: string, -- "" for plates
	state: Types.ItemState, -- ingredients only
	dirty: boolean, -- plates only
	contents: { string }, -- plates only: ingredient ids, each in its plated state
	holder: Holder,
}

export type Mode = "idle" | "chop" | "wash" | "cook" | "ready" | "burnt"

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
	user: number?, -- player currently chopping / washing here
	nextBelt: number?, -- belt: station the item travels to
	prevBelt: number?, -- belt: station that feeds this one (where items go in reverse)
	beltClock: number,
	group: number, -- pass windows: which group this one belongs to
}

export type PlayerState = {
	id: number,
	held: Item?,
	using: number?, -- station id being chopped / washed at
}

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
		width: number,
		byCell: { [number]: Station }, -- z * width + x -> station
		phase: number, -- where the kitchen's twist is in its cycle (1-based)
		phaseLeft: number,
		state: Types.TwistState,
		slideClock: number,
		prepSpeed: number, -- multiplier on everyone's chopping and washing (a party boost)
		speeds: { [number]: number }, -- player id -> their own multiplier on top of that
	},
	Sim
))

local NONE: Holder = table.freeze({ kind = "none" :: "none", id = 0 })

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
		width = parsed.width,
		byCell = {},
		phase = 1,
		phaseLeft = 0,
		state = Levels.twistState(level, 1),
		slideClock = 0,
		prepSpeed = 1,
		speeds = {},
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

	return self
end

-- Queries ---------------------------------------------------------------------

function Sim.getStation(self: Sim, stationId: number): Station?
	return self.stations[stationId]
end

function Sim.getPlayer(self: Sim, playerId: number): PlayerState?
	return self.players[playerId]
end

-- How fast this chef chops and washes, as a multiple of the normal pace.
local function prepRate(self: Sim, playerId: number): number
	return self.prepSpeed * (self.speeds[playerId] or 1)
end

-- What the station is doing right now, how far along it is (0-1), and how fast that
-- fraction is growing per second. Views replicate this only when it changes and let
-- clients extrapolate, so progress bars cost no per-frame network traffic.
function Sim.progressOf(self: Sim, station: Station): (Mode, number, number)
	local item = station.item
	if station.kind == "sink" then
		if station.dirty > 0 then
			local rate = if station.user then prepRate(self, station.user) / Config.WASH_TIME else 0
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
			local rate = if station.user then prepRate(self, station.user) / chopTime else 0
			return "chop", station.progress / chopTime, rate
		end
		return "idle", 0, 0
	end
	if isCooker(station.kind) then
		local cook = def.cook
		if not cook or cook.station ~= station.kind then
			return "idle", 0, 0
		end
		if item.state == "burnt" then
			return "burnt", 1, 0
		elseif item.state == "cooked" then
			return "ready", station.burn / cook.burn, 1 / cook.burn
		elseif item.state == cook.from then
			return "cook", station.progress / cook.time, 1 / cook.time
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

local function newItem(self: Sim, kind: "ingredient" | "plate", ingredient: string): Item
	local item: Item = {
		id = self.nextItemId,
		kind = kind,
		ingredient = ingredient,
		state = "raw",
		dirty = false,
		contents = {},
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

function Sim.removePlayer(self: Sim, playerId: number)
	local player = self.players[playerId]
	if not player then
		return
	end
	self:stopUse(playerId)
	local held = player.held
	if held then
		local wasPlate, wasDirty = held.kind == "plate", held.dirty
		destroy(self, held)
		if wasPlate then
			recyclePlate(self, wasDirty)
		end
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

-- Chop at a board / scrub at a sink. Work continues on its own until it is finished,
-- the chef walks away (the server calls stopUse) or grabs something.
function Sim.use(self: Sim, playerId: number, stationId: number): boolean
	local player = self.players[playerId]
	local station = self.stations[stationId]
	if not player or not station then
		return false
	end
	if player.using == stationId then
		return true
	end
	if player.held or (station.user and station.user ~= playerId) then
		return deny(self, station, player)
	end

	local ok = false
	if station.kind == "board" then
		local item = station.item
		if item and item.kind == "ingredient" and item.state == "raw" then
			local def = Items.get(item.ingredient)
			ok = def ~= nil and def.chopTime ~= nil
		end
	elseif station.kind == "sink" then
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

	if kind == "crate" then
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
		if not held and station.dirty > 0 then
			station.dirty -= 1
			local plate = newItem(self, "plate", "")
			plate.dirty = true
			give(self, plate, playerHolder(player), true)
			self.listener.stationChanged(station)
			fx("grab", station.id, playerId)
			return true
		elseif held and held.kind == "plate" and held.dirty then
			destroy(self, held)
			station.dirty += 1
			self.listener.stationChanged(station)
			fx("place", station.id, playerId)
			return true
		end
		return deny(self, station, player)
	end

	if kind == "sink" then
		if held and held.kind == "plate" and held.dirty then
			destroy(self, held)
			station.dirty += 1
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
			fx("closed", station.id, playerId)
			return false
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
	return deny(self, station, player)
end

-- Time ------------------------------------------------------------------------

local function stepCooker(self: Sim, station: Station, dt: number)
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
		station.burn += dt
		if not station.warned and station.burn >= cook.burn * Config.BURN_WARN_AT then
			station.warned = true
			self.listener.fx("burn_warn", station.id, nil)
		end
		if station.burn >= cook.burn then
			item.state = "burnt"
			self.listener.itemChanged(item)
			self.listener.stationChanged(station)
			self.listener.fx("burnt", station.id, nil)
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
	station.progress += dt * prepRate(self, userId)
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
	if station.dirty <= 0 then
		self:stopUse(userId)
		return
	end
	station.progress += dt * prepRate(self, userId)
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

-- Prep speed -----------------------------------------------------------------

-- Progress bars extrapolate from a rate, so anyone already working needs a fresh one.
local function refreshWorkers(self: Sim, playerId: number?)
	for _, station in self.stations do
		local busy = station.kind == "board" or station.kind == "sink"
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
	end
	self.listener.twist(self.phase, self.phaseLeft)
end

-- A leaning deck: loose things on plain counters slide one counter downhill, the one
-- furthest downhill first so a row of them moves together.
local function slide(self: Sim, lean: number)
	local movers: { Station } = {}
	for _, station in self.stations do
		if station.kind == "counter" and station.item then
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
		if onMap and downhill and downhill.kind == "counter" and not downhill.item then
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
		if station.kind == "board" then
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
end

return Sim
