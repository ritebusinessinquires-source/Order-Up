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
local Levels = require(Shared.Levels)
local LevelBuilder = require(Server.World.LevelBuilder)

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

		local seen: { [number]: boolean } = {}
		local queue = { { math.round(origin.X), math.round(origin.Z) } }
		seen[queue[1][1] * 4096 + queue[1][2]] = true
		local head, escaped = 1, 0
		while head <= #queue and #queue < MAX_CELLS do
			local cell = queue[head]
			head += 1
			local x, z = cell[1], cell[2]
			if
				x < minX - OUTSIDE
				or x > maxX + OUTSIDE
				or z < minZ - OUTSIDE
				or z > maxZ + OUTSIDE
			then
				escaped += 1
				continue
			end
			for _, step in { { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 } } do
				local nx, nz = x + step[1], z + step[2]
				local key = nx * 4096 + nz
				if not seen[key] then
					seen[key] = true
					if standable(nx, nz, origin.Y) then
						table.insert(queue, { nx, nz })
					end
				end
			end
		end
		if escaped > 0 then
			table.insert(failures, label .. ": a chef can walk out of the kitchen")
		end

		-- Belt segments in the middle of a run sit out of reach on purpose (food rides
		-- across), so belts only need two reachable ends between them.
		local missing = {}
		local belts, beltsReached = 0, 0
		for _, station in stations do
			if station.kind ~= "counter" then
				local reached = false
				for _, cell in queue do
					local dx, dz = cell[1] - station.pos.X, cell[2] - station.pos.Z
					if dx * dx + dz * dz <= USE_RANGE * USE_RANGE then
						reached = true
						break
					end
				end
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
		if #missing > 0 then
			table.insert(failures, label .. ": cannot reach " .. table.concat(missing, ", "))
		end

		summary.spawns[seat] = {
			floor = if floor then math.round(floor.Distance * 100) / 100 else -1,
			cells = #queue,
			escaped = escaped,
			unreachable = #missing,
		}
	end

	report[level.id] = summary
	built.model:Destroy()
	task.wait(0.1)
end

return { failures = failures, levels = report }
