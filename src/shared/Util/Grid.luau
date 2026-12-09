--!strict
-- Turns a level's ASCII map into stations, floor cells and spawn points.

local Types = require(script.Parent.Parent.Types)
local Config = require(script.Parent.Parent.Config)
local Gadgets = require(script.Parent.Parent.Gadgets)

export type Dir = "N" | "S" | "E" | "W"

export type StationCell = {
	id: number,
	kind: Types.StationKind,
	x: number,
	z: number,
	dir: Dir, -- which way the station faces (toward walkable floor), or belt travel direction
	ingredient: string, -- crates: what is inside; gadgets: which one; "" otherwise
	reachable: boolean, -- has a floor cell next to it
	-- pass windows: 1 for "P", 2 for "Q". Crates: 1 and 2 turn about, in the order they
	-- appear (kitchens whose pantries take turns). 0 for everything else.
	group: number,
}

export type Cell = { x: number, z: number }

-- Step on (x, z) and you come out at (toX, toZ).
export type Portal = { x: number, z: number, toX: number, toZ: number, oneWay: boolean }

-- A doorway whose door shuts: "[" is group 1, "]" is group 2.
export type Gate = { x: number, z: number, group: number }

export type Walkway = { x: number, z: number, dir: Dir }

export type Parsed = {
	width: number,
	height: number,
	stations: { StationCell },
	floor: { Cell },
	spawns: { Cell },
	bridge: { Cell }, -- drawbridge deck: floor only while the bridge is open
	portals: { Portal },
	landings: { Cell }, -- where one-way portals let you out
	gates: { Gate }, -- doorways that take turns to be open
	vents: { Cell }, -- "!": floor that blasts steam (see Shared.Hazards)
	spills: { Cell }, -- "%": floor that floods now and then
	walkways: { Walkway }, -- ")" "(": moving floor that carries chefs east or west
	cells: { [number]: string }, -- index z * width + x -> map character
}

local Grid = {}

local KIND_BY_CHAR: { [string]: Types.StationKind } = {
	["#"] = "counter",
	K = "board",
	G = "grill",
	O = "pot",
	L = "rack",
	R = "return",
	S = "sink",
	T = "trash",
	P = "pass",
	Q = "pass",
	[">"] = "belt",
	["<"] = "belt",
	["^"] = "belt",
	v = "belt",
}

local BELT_DIR: { [string]: Dir } = { [">"] = "E", ["<"] = "W", ["^"] = "N", v = "S" }

Grid.OFFSET = table.freeze({
	N = { x = 0, z = -1 },
	S = { x = 0, z = 1 },
	E = { x = 1, z = 0 },
	W = { x = -1, z = 0 },
})

-- Floor you can stand on: plain floor, spawns, drawbridge deck, portal pads, doorways,
-- and the floor hazards live on (steam vents, spill spots, moving walkways).
local FLOOR_CHARS = {
	["."] = true,
	["!"] = true,
	["%"] = true,
	[")"] = true,
	["("] = true,
	["="] = true,
	["@"] = true,
	["&"] = true,
	["{"] = true,
	["}"] = true,
	["["] = true,
	["]"] = true,
}

local GATE_GROUP: { [string]: number } = { ["["] = 1, ["]"] = 2 }
local WALK_DIR: { [string]: Dir } = { [")"] = "E", ["("] = "W" }

-- Floor that is just floor as far as getting about goes (hazards included: they come
-- and go, and a chef can always step round them).
function Grid.isPlain(ch: string): boolean
	return ch == "." or ch == "!" or ch == "%" or WALK_DIR[ch] ~= nil or (ch >= "1" and ch <= "9")
end

local function isFloorChar(ch: string): boolean
	return FLOOR_CHARS[ch] == true or (ch >= "1" and ch <= "9")
end

function Grid.charAt(parsed: Parsed, x: number, z: number): string
	if x < 0 or z < 0 or x >= parsed.width or z >= parsed.height then
		return " "
	end
	return parsed.cells[z * parsed.width + x] or " "
end

function Grid.isFloor(parsed: Parsed, x: number, z: number): boolean
	return isFloorChar(Grid.charAt(parsed, x, z))
end

function Grid.isSolid(parsed: Parsed, x: number, z: number): boolean
	local ch = Grid.charAt(parsed, x, z)
	return ch ~= " " and ch ~= "~" and not isFloorChar(ch)
end

-- Open air: nothing to stand on and nothing built here.
function Grid.isVoid(parsed: Parsed, x: number, z: number): boolean
	local ch = Grid.charAt(parsed, x, z)
	return ch == " " or ch == "~"
end

-- A column marked with "~" is a chasm: the ground itself is missing there.
function Grid.isChasmColumn(parsed: Parsed, x: number): boolean
	for z = 0, parsed.height - 1 do
		if Grid.charAt(parsed, x, z) == "~" then
			return true
		end
	end
	return false
end

-- The gadgets (see Gadgets) take over spare counters: ones a chef can walk to from the
-- first spawn without a portal, a bridge or a door, on the row nearest the camera that has
-- any, spread out along it. Those are the counters kitchens use least.
local function placeGadgets(parsed: Parsed)
	local start = parsed.spawns[1]
	if not start then
		return
	end
	local width = parsed.width
	local function plain(x: number, z: number): boolean
		return Grid.isPlain(Grid.charAt(parsed, x, z))
	end
	local seen: { [number]: boolean } = { [start.z * width + start.x] = true }
	local queue: { Cell } = { start }
	local head = 1
	while head <= #queue do
		local cell = queue[head]
		head += 1
		for _, o in Grid.OFFSET do
			local x, z = cell.x + o.x, cell.z + o.z
			if plain(x, z) and not seen[z * width + x] then
				seen[z * width + x] = true
				table.insert(queue, { x = x, z = z })
			end
		end
	end

	local spare: { StationCell } = {}
	for _, station in parsed.stations do
		local o = Grid.OFFSET[station.dir]
		local front = (station.z + o.z) * width + station.x + o.x
		if station.kind == "counter" and station.reachable and seen[front] then
			table.insert(spare, station)
		end
	end
	-- nearest the camera first; along a row, left to right
	table.sort(spare, function(p, q)
		if p.z ~= q.z then
			return p.z > q.z
		end
		return p.x < q.x
	end)
	local want = #Gadgets.list
	local pool: { StationCell } = {}
	for index, station in spare do
		if #pool >= want and station.z ~= spare[index - 1].z then
			break
		end
		table.insert(pool, station)
	end
	if #pool < want then
		return -- a kitchen with no room for them goes without
	end
	table.sort(pool, function(p, q)
		if p.x ~= q.x then
			return p.x < q.x
		end
		return p.z < q.z
	end)
	for index, gadget in Gadgets.list do
		local station = pool[math.floor((index - 0.5) * #pool / want) + 1]
		station.kind = "gadget"
		station.ingredient = gadget.id
	end
end

function Grid.parse(level: Types.LevelDef): Parsed
	local height = #level.map
	local width = 0
	for _, row in level.map do
		width = math.max(width, #row)
	end

	local parsed: Parsed = {
		width = width,
		height = height,
		stations = {},
		floor = {},
		spawns = {},
		bridge = {},
		portals = {},
		landings = {},
		gates = {},
		vents = {},
		spills = {},
		walkways = {},
		cells = {},
	}

	for rowIndex, row in level.map do
		local z = rowIndex - 1
		for x = 0, width - 1 do
			local ch = string.sub(row, x + 1, x + 1)
			if ch == "" then
				ch = " "
			end
			parsed.cells[z * width + x] = ch
		end
	end

	local spawnByNumber: { [number]: Cell } = {}
	local marks: { [string]: Cell } = {} -- portal pads, by map character
	local crates = 0
	for z = 0, height - 1 do
		for x = 0, width - 1 do
			local ch = Grid.charAt(parsed, x, z)
			if isFloorChar(ch) then
				table.insert(parsed.floor, { x = x, z = z })
				local n = tonumber(ch)
				if n then
					spawnByNumber[n] = { x = x, z = z }
				elseif ch == "=" then
					table.insert(parsed.bridge, { x = x, z = z })
				elseif GATE_GROUP[ch] then
					table.insert(parsed.gates, { x = x, z = z, group = GATE_GROUP[ch] })
				elseif ch == "!" then
					table.insert(parsed.vents, { x = x, z = z })
				elseif ch == "%" then
					table.insert(parsed.spills, { x = x, z = z })
				elseif WALK_DIR[ch] then
					table.insert(parsed.walkways, { x = x, z = z, dir = WALK_DIR[ch] })
				elseif ch ~= "." then
					assert(not marks[ch], `level {level.id}: more than one "{ch}" portal pad`)
					marks[ch] = { x = x, z = z }
				end
			elseif ch ~= " " and ch ~= "~" then
				local kind = KIND_BY_CHAR[ch]
				local ingredient = ""
				if not kind then
					local crate = level.crates[ch]
					assert(crate, `level {level.id}: unknown map character "{ch}" at {x},{z}`)
					kind = "crate"
					ingredient = crate
					crates += 1
				end
				-- Face the first neighbouring floor cell, preferring the camera side.
				local dir: Dir = "S"
				local reachable = false
				for _, candidate: Dir in { "S", "N", "E", "W" } :: { Dir } do
					local o = Grid.OFFSET[candidate]
					if Grid.isFloor(parsed, x + o.x, z + o.z) then
						dir = candidate
						reachable = true
						break
					end
				end
				if kind == "belt" then
					dir = BELT_DIR[ch]
				end
				table.insert(parsed.stations, {
					id = #parsed.stations + 1,
					kind = kind,
					x = x,
					z = z,
					dir = dir,
					ingredient = ingredient,
					reachable = reachable,
					group = if kind == "pass"
						then (if ch == "Q" then 2 else 1)
						elseif kind == "crate" then (crates - 1) % 2 + 1
						else 0,
				})
			end
		end
	end

	-- "@" and "&" are the two ends of a two-way portal; "{" sends you to "}" and not back.
	local a, b = marks["@"], marks["&"]
	assert((a == nil) == (b == nil), `level {level.id}: "@" and "&" portal pads come in pairs`)
	if a and b then
		table.insert(parsed.portals, { x = a.x, z = a.z, toX = b.x, toZ = b.z, oneWay = false })
		table.insert(parsed.portals, { x = b.x, z = b.z, toX = a.x, toZ = a.z, oneWay = false })
	end
	local entry, landing = marks["{"], marks["}"]
	assert(
		(entry == nil) == (landing == nil),
		`level {level.id}: a "\{" portal needs a "}" to come out of`
	)
	if entry and landing then
		table.insert(
			parsed.portals,
			{ x = entry.x, z = entry.z, toX = landing.x, toZ = landing.z, oneWay = true }
		)
		table.insert(parsed.landings, landing)
	end

	for n = 1, 9 do
		local spawn = spawnByNumber[n]
		if spawn then
			table.insert(parsed.spawns, spawn)
		end
	end
	if #parsed.spawns == 0 and #parsed.floor > 0 then
		table.insert(parsed.spawns, parsed.floor[1])
	end

	placeGadgets(parsed)
	return parsed
end

-- World-space centre of a cell at floor level; the kitchen is centred on the origin.
function Grid.cellToWorld(parsed: Parsed, x: number, z: number): Vector3
	local cell = Config.CELL
	return Vector3.new((x - (parsed.width - 1) / 2) * cell, 0, (z - (parsed.height - 1) / 2) * cell)
end

function Grid.stationAt(parsed: Parsed, x: number, z: number): StationCell?
	for _, station in parsed.stations do
		if station.x == x and station.z == z then
			return station
		end
	end
	return nil
end

return Grid
