--!strict
-- Turns a level's ASCII map into stations, floor cells and spawn points.

local Types = require(script.Parent.Parent.Types)
local Config = require(script.Parent.Parent.Config)

export type Dir = "N" | "S" | "E" | "W"

export type StationCell = {
	id: number,
	kind: Types.StationKind,
	x: number,
	z: number,
	dir: Dir, -- which way the station faces (toward walkable floor), or belt travel direction
	ingredient: string, -- crates only, "" otherwise
	reachable: boolean, -- has a floor cell next to it
}

export type Parsed = {
	width: number,
	height: number,
	stations: { StationCell },
	floor: { { x: number, z: number } },
	spawns: { { x: number, z: number } },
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

local function isFloorChar(ch: string): boolean
	return ch == "." or (ch >= "1" and ch <= "9")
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

	local spawnByNumber: { [number]: { x: number, z: number } } = {}
	for z = 0, height - 1 do
		for x = 0, width - 1 do
			local ch = Grid.charAt(parsed, x, z)
			if isFloorChar(ch) then
				table.insert(parsed.floor, { x = x, z = z })
				local n = tonumber(ch)
				if n then
					spawnByNumber[n] = { x = x, z = z }
				end
			elseif ch ~= " " and ch ~= "~" then
				local kind = KIND_BY_CHAR[ch]
				local ingredient = ""
				if not kind then
					local crate = level.crates[ch]
					assert(crate, `level {level.id}: unknown map character "{ch}" at {x},{z}`)
					kind = "crate"
					ingredient = crate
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
				})
			end
		end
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
