--!strict
-- Hazards: things that happen to a kitchen's floor on a timetable. Each one warns first
-- (a glow, a shadow, a drip and a sound), then goes off for a moment, then rests.
--
--   vent   steam blasts up out of the grates ("!" on the map). Caught in it: stunned.
--   drop   something falls from above onto a few floor cells. Caught under it: stunned.
--   spill  puddles flood the spill spots ("%"). Wading through them: slowed.
--
-- The timetable is worked out from the round's clock alone, the same way on the server
-- (which applies the rules) and on every client (which draws the warnings), so the two
-- cannot drift. Being caught costs a chef time, never what they are carrying.

local Types = require(script.Parent.Types)
local Grid = require(script.Parent.Util.Grid)

local Hazards = {}

export type Phase = "warn" | "live"

export type Active = {
	index: number, -- which of the level's hazards
	def: Types.HazardDef,
	cycle: number, -- how many times it has gone off before (0 for the first)
	phase: Phase,
	progress: number, -- 0..1 through the phase
	left: number, -- seconds left in the phase
	since: number, -- seconds since the phase began
	cells: { Grid.Cell },
}

Hazards.STUN = 1.6 -- seconds a chef stands dazed after being caught
Hazards.IMMUNE = 1.2 -- and then cannot be caught again for this long
Hazards.SLOW = 0.5 -- walking speed in a flooded spill
Hazards.IMPACT = 0.35 -- seconds of a drop's live phase that hurt (the landing)
Hazards.WALKWAY_SPEED = 7 -- studs a second a moving walkway carries chefs

-- A small, stable hash so every machine picks the same cells (no Random: its sequence is
-- not promised to match between the engine and the test runner).
local function hash(text: string): number
	local h = 2166136261
	for i = 1, #text do
		h = bit32.bxor(h, string.byte(text, i))
		h = (h * 16777619) % 4294967296
	end
	return h
end

local function rng(seed: number): () -> number
	local state = seed % 4294967296
	if state == 0 then
		state = 2463534242
	end
	return function(): number
		state = bit32.bxor(state, bit32.lshift(state, 13))
		state = bit32.bxor(state, bit32.rshift(state, 17))
		state = bit32.bxor(state, bit32.lshift(state, 5))
		return state / 4294967296
	end
end

-- Floor a falling thing may land on: plain floor and spawns, away from doors, bridges,
-- portals and walkways (and the vents and spills, which have hazards of their own).
local floors: { [Grid.Parsed]: { Grid.Cell } } = setmetatable({}, { __mode = "k" }) :: any

local function dropFloor(parsed: Grid.Parsed): { Grid.Cell }
	local cached = floors[parsed]
	if cached then
		return cached
	end
	local out: { Grid.Cell } = {}
	for z = 0, parsed.height - 1 do
		for x = 0, parsed.width - 1 do
			local ch = Grid.charAt(parsed, x, z)
			if ch == "." or (ch >= "1" and ch <= "9") then
				table.insert(out, { x = x, z = z })
			end
		end
	end
	floors[parsed] = out
	return out
end

-- Every cell this hazard could pick.
function Hazards.candidates(parsed: Grid.Parsed, def: Types.HazardDef): { Grid.Cell }
	if def.kind == "vent" then
		return parsed.vents
	elseif def.kind == "spill" then
		return parsed.spills
	end
	return dropFloor(parsed)
end

-- The cells hazard `index` of `level` picks the `cycle`th time it goes off.
function Hazards.pick(
	level: Types.LevelDef,
	parsed: Grid.Parsed,
	index: number,
	cycle: number
): { Grid.Cell }
	local defs = level.hazards
	local def = defs and defs[index]
	if not def then
		return {}
	end
	local pool = Hazards.candidates(parsed, def)
	local count = math.min(def.count, #pool)
	if count >= #pool then
		return table.clone(pool)
	end
	local order = table.create(#pool, 0) :: { number }
	for i = 1, #pool do
		order[i] = i
	end
	local nextValue = rng(hash(`{level.id}/{index}/{cycle}`))
	local out: { Grid.Cell } = {}
	for i = 1, count do
		local j = i + math.floor(nextValue() * (#pool - i + 1))
		order[i], order[j] = order[j], order[i]
		table.insert(out, pool[order[i]])
	end
	return out
end

function Hazards.offset(def: Types.HazardDef): number
	return def.offset or def.every * 0.5
end

-- Which hazards are warning or going off `t` seconds into the round.
function Hazards.at(level: Types.LevelDef, parsed: Grid.Parsed, t: number): { Active }
	local out: { Active } = {}
	local defs = level.hazards
	if not defs or t ~= t then
		return out
	end
	for index, def in defs do
		local since = t - Hazards.offset(def)
		if since >= 0 then
			local cycle = math.floor(since / def.every)
			local into = since - cycle * def.every
			local phase: Phase? = nil
			local length, start = 0, 0
			if into < def.warn then
				phase, length, start = "warn", def.warn, 0
			elseif into < def.warn + def.live then
				phase, length, start = "live", def.live, def.warn
			end
			if phase then
				local inPhase = into - start
				table.insert(out, {
					index = index,
					def = def,
					cycle = cycle,
					phase = phase,
					progress = math.clamp(inPhase / length, 0, 1),
					left = length - inPhase,
					since = inPhase,
					cells = Hazards.pick(level, parsed, index, cycle),
				})
			end
		end
	end
	return out
end

-- Does this live hazard hurt right now? A drop only on landing; a vent all the while it
-- blows; a spill never stuns (it slows, see Hazards.slows).
function Hazards.stuns(active: Active): boolean
	if active.phase ~= "live" then
		return false
	end
	if active.def.kind == "drop" then
		return active.since < Hazards.IMPACT
	end
	return active.def.kind == "vent"
end

function Hazards.slows(active: Active): boolean
	return active.phase == "live" and active.def.kind == "spill"
end

-- The cell a world position stands in (may be outside the grid).
function Hazards.cellOf(parsed: Grid.Parsed, position: Vector3, cell: number): (number, number)
	local x = math.floor(position.X / cell + (parsed.width - 1) / 2 + 0.5)
	local z = math.floor(position.Z / cell + (parsed.height - 1) / 2 + 0.5)
	return x, z
end

function Hazards.covers(active: Active, x: number, z: number): boolean
	for _, c in active.cells do
		if c.x == x and c.z == z then
			return true
		end
	end
	return false
end

-- Checks a level's hazards make sense against its map (for the level asserts and tests).
function Hazards.problems(level: Types.LevelDef, parsed: Grid.Parsed): { string }
	local out: { string } = {}
	for index, def in level.hazards or {} do
		local where = `{level.id} hazard {index}`
		if #Hazards.candidates(parsed, def) == 0 then
			table.insert(out, `{where}: nowhere on the map for a {def.kind}`)
		end
		if def.warn < 1 then
			table.insert(out, `{where}: needs at least a second of warning`)
		end
		if def.warn + def.live >= def.every then
			table.insert(out, `{where}: must rest between goes`)
		end
		if def.count < 1 then
			table.insert(out, `{where}: picks nothing`)
		end
	end
	if #parsed.vents > 0 and not Hazards.has(level, "vent") then
		table.insert(out, `{level.id}: vents on the map but no vent hazard`)
	end
	if #parsed.spills > 0 and not Hazards.has(level, "spill") then
		table.insert(out, `{level.id}: spill spots on the map but no spill hazard`)
	end
	return out
end

function Hazards.has(level: Types.LevelDef, kind: Types.HazardKind): boolean
	for _, def in level.hazards or {} do
		if def.kind == kind then
			return true
		end
	end
	return false
end

-- What the picker says about a kitchen's dangers: its twist and hazards, by name.
function Hazards.names(level: Types.LevelDef): { string }
	local out: { string } = {}
	if level.twist then
		table.insert(out, level.twist.name)
	end
	for _, def in level.hazards or {} do
		table.insert(out, def.name)
	end
	return out
end

return Hazards
