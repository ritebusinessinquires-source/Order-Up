-- Engine check (python3 tools/oc.py run tests/engine/walk.luau --timeout 200)
--
-- Physics does not step in a Luau Execution session, so nobody can walk around in one.
-- This asks the collision geometry directly instead: flood-fills the floor from every
-- spawn point with a chef-sized box and reports
--   * spawns with no floor under them, or with something solid in the way,
--   * kitchens a chef could walk out of,
--   * working stations (anything but a plain counter) no chef can get close enough to use.
-- Returns { failures = {...}, levels = {...} }; an empty failures list is a pass.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage.Shared
local Server = ServerScriptService.Server
local Config = require(Shared.Config)
local Grid = require(Shared.Util.Grid)
local Levels = require(Shared.Levels)
local LevelBuilder = require(Server.World.LevelBuilder)
local Twists = require(Server.World.Twists)

local BODY = Vector3.new(1.9, 4.2, 1.9) -- a little slimmer than a chef, so doorways count
local USE_RANGE = Config.REACH - 1 -- stand this close to a station to be sure of reaching it
local OUTSIDE = 6 -- studs past the outermost station that count as "left the kitchen"
local MAX_CELLS = 20000

local overlap = OverlapParams.new()
overlap.RespectCanCollide = true
local ray = RaycastParams.new()
ray.RespectCanCollide = true

local function standable(x: number, z: number, y: number): boolean
	if #Workspace:GetPartBoundsInBox(CFrame.new(x, y + 0.3, z), BODY, overlap) > 0 then
		return false
	end
	local floor = Workspace:Raycast(Vector3.new(x, y, z), Vector3.new(0, -8, 0), ray)
	return floor ~= nil and floor.Distance < 5
end

-- Everywhere a chef can get to from `origin`, walking and taking portals.
local function flood(built, origin: Vector3, bounds: { number })
	local parsed = built.parsed
	local seen: { [number]: boolean } = {}
	local queue = { { math.round(origin.X), math.round(origin.Z) } }
	seen[queue[1][1] * 4096 + queue[1][2]] = true
	local head, escaped = 1, 0
	local function visit(nx: number, nz: number)
		local key = nx * 4096 + nz
		if not seen[key] then
			seen[key] = true
			if standable(nx, nz, origin.Y) then
				table.insert(queue, { nx, nz })
			end
		end
	end
	while head <= #queue and #queue < MAX_CELLS do
		local cell = queue[head]
		head += 1
		local x, z = cell[1], cell[2]
		if
			x < bounds[1] - OUTSIDE
			or x > bounds[2] + OUTSIDE
			or z < bounds[3] - OUTSIDE
			or z > bounds[4] + OUTSIDE
		then
			escaped += 1
			continue
		end
		for _, step in { { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 } } do
			visit(x + step[1], z + step[2])
		end
		for _, portal in parsed.portals do
			local entry = Grid.cellToWorld(parsed, portal.x, portal.z)
			if math.abs(entry.X - x) < 1 and math.abs(entry.Z - z) < 1 then
				local out = Grid.cellToWorld(parsed, portal.toX, portal.toZ)
				visit(math.round(out.X), math.round(out.Z))
			end
		end
	end
	return queue, escaped
end

local function reaches(queue, pos: Vector3): boolean
	for _, cell in queue do
		local dx, dz = cell[1] - pos.X, cell[2] - pos.Z
		if dx * dx + dz * dz <= USE_RANGE * USE_RANGE then
			return true
		end
	end
	return false
end

local failures = {}
local report = {}

for _, level in Levels.list do
	local built = LevelBuilder.build(level, Workspace)
	task.wait(0.2)

	local stations = {}
	local minX, maxX, minZ, maxZ = math.huge, -math.huge, math.huge, -math.huge
	for _, model in built.model:GetDescendants() do
		local pos = model:GetAttribute("Pos")
		local kind = model:GetAttribute("Kind")
		if typeof(pos) == "Vector3" and typeof(kind) == "string" then
			table.insert(stations, { pos = pos, kind = kind })
			minX, maxX = math.min(minX, pos.X), math.max(maxX, pos.X)
			minZ, maxZ = math.min(minZ, pos.Z), math.max(maxZ, pos.Z)
		end
	end

	local summary = { stations = #stations, spawns = {} }
	-- a team kitchen is split in two on purpose: no chef reaches everything, the party does
	local team = Levels.minChefs(level) > 1
	local reachedBy, whole = {}, 0
	for seat, spawn in built.spawns do
		local origin = spawn.Position
		local label = level.id .. " seat " .. seat

		local floor = Workspace:Raycast(origin, Vector3.new(0, -10, 0), ray)
		if not floor then
			table.insert(failures, label .. ": no floor under the spawn point")
		end
		if #Workspace:GetPartBoundsInBox(CFrame.new(origin), BODY, overlap) > 0 then
			table.insert(failures, label .. ": spawn point is inside something solid")
		end

		local queue, escaped = flood(built, origin, { minX, maxX, minZ, maxZ })
		if escaped > 0 then
			table.insert(failures, label .. ": a chef can walk out of the kitchen")
		end

		-- Belt segments in the middle of a run sit out of reach on purpose (food rides
		-- across), so belts only need two reachable ends between them.
		local missing = {}
		local belts, beltsReached = 0, 0
		for index, station in stations do
			if station.kind ~= "counter" then
				local reached = false
				for _, cell in queue do
					local dx, dz = cell[1] - station.pos.X, cell[2] - station.pos.Z
					if dx * dx + dz * dz <= USE_RANGE * USE_RANGE then
						reached = true
						break
					end
				end
				reachedBy[index] = reachedBy[index] or reached
				if station.kind == "belt" then
					belts += 1
					beltsReached += if reached then 1 else 0
				elseif not reached then
					table.insert(missing, station.kind)
				end
			end
		end
		if belts > 0 and beltsReached < 2 then
			table.insert(missing, "belt ends")
		end
		if team then
			whole += if #missing == 0 then 1 else 0
		elseif #missing > 0 then
			table.insert(failures, label .. ": cannot reach " .. table.concat(missing, ", "))
		end

		summary.spawns[seat] = {
			floor = if floor then math.round(floor.Distance * 100) / 100 else -1,
			cells = #queue,
			escaped = escaped,
			unreachable = #missing,
		}
	end

	if team then
		if whole > 0 then
			table.insert(failures, level.id .. ": a chef can run this team kitchen alone")
		end
		for index, station in stations do
			if station.kind ~= "counter" and station.kind ~= "belt" and not reachedBy[index] then
				table.insert(failures, level.id .. ": nobody can reach its " .. station.kind)
			end
		end
	end

	-- A drawbridge that is up really does cut the kitchen in two, the portal on the far
	-- side still brings you home, and nobody can step off the open ends.
	if level.twist and level.twist.kind == "bridge" then
		local bounds = { minX, maxX, minZ, maxZ }
		local shut = table.clone(Levels.twistState(level, 1))
		shut.bridgeOpen = false
		Twists.apply(built.twists, shut, true)
		task.wait(0.1)
		local pass, landing
		for _, station in stations do
			if station.kind == "pass" then
				pass = station.pos
			end
		end
		local out = built.parsed.landings[1]
		landing = Grid.cellToWorld(built.parsed, out.x, out.z)
		local queue, escaped = flood(built, built.spawns[1].Position, bounds)
		if reaches(queue, pass) then
			table.insert(failures, level.id .. ": the pass can be reached with the bridge up")
		end
		if escaped > 0 then
			table.insert(failures, level.id .. ": a chef can walk off the raised bridge")
		end
		local entry = built.parsed.portals[1]
		local far = Grid.cellToWorld(built.parsed, entry.x, entry.z)
			+ Vector3.new(0, built.spawns[1].Position.Y, 0)
		local back = flood(built, far, bounds)
		if not reaches(back, landing) then
			table.insert(failures, level.id .. ": the portal does not lead back from the keep")
		end
		summary.bridgeShut = { cells = #queue }
	end

	report[level.id] = summary
	built.model:Destroy()
	task.wait(0.1)
end

return { failures = failures, levels = report }
