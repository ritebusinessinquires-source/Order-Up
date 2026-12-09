--!strict
-- The floor that hazards live on, built once with the kitchen: steam vent grates ("!"),
-- spill-spot drains ("%") and moving walkways (")" and "("). What the hazards do over
-- time (warnings, blasts, puddles) is drawn by the clients (Controllers/Hazards); the
-- walkways themselves carry chefs here, by giving their anchored belt a surface speed.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared.Config)
local Grid = require(Shared.Util.Grid)
local Hazards = require(Shared.Hazards)
local Palette = require(Shared.Palette)
local Kit = require(script.Parent.Kit)

local HazardFloor = {}

local CELL = Config.CELL
local V3 = Vector3.new
local rgb = Color3.fromRGB

local IRON = rgb(58, 60, 66)
local IRON_DARK = rgb(30, 31, 36)
local HAZARD = rgb(255, 196, 46)
local BELT = rgb(44, 47, 56)
local CHEVRON = rgb(255, 214, 92)

local function vent(folder: Instance, centre: Vector3)
	local grate = Instance.new("Model")
	grate.Name = "Vent"
	local size = CELL * 0.86
	-- a dark pit with a frame and slats over it
	Kit.block(grate, V3(size, 0.08, size), CFrame.new(centre + V3(0, 0.02, 0)), IRON_DARK, {
		material = Enum.Material.Metal,
		shadow = false,
		name = "Pit",
	})
	for i = -1, 1, 2 do
		Kit.block(
			grate,
			V3(size, 0.14, 0.32),
			CFrame.new(centre + V3(0, 0.07, i * (size - 0.32) / 2)),
			IRON,
			{ material = Enum.Material.Metal, shadow = false, name = "Frame" }
		)
		Kit.block(
			grate,
			V3(0.32, 0.14, size),
			CFrame.new(centre + V3(i * (size - 0.32) / 2, 0.07, 0)),
			IRON,
			{ material = Enum.Material.Metal, shadow = false, name = "Frame" }
		)
	end
	for k = -2, 2 do
		Kit.block(
			grate,
			V3(0.18, 0.1, size - 0.5),
			CFrame.new(centre + V3(k * size / 6.2, 0.06, 0)),
			IRON,
			{ material = Enum.Material.Metal, shadow = false, name = "Slat" }
		)
	end
	-- warning stripes on two corners, so a vent reads as a vent before it ever blows
	for _, corner in { V3(-1, 0, -1), V3(1, 0, 1) } do
		Kit.block(
			grate,
			V3(0.5, 0.16, 0.5),
			CFrame.new(
				centre + V3(corner.X * (size / 2 - 0.25), 0.08, corner.Z * (size / 2 - 0.25))
			),
			HAZARD,
			{ shadow = false, name = "Stripe" }
		)
	end
	grate:SetAttribute("Cell", centre)
	grate.Parent = folder
end

local function drain(folder: Instance, centre: Vector3, theme: Palette.Theme)
	-- a small round drain and a faint stain where the water comes up
	local spot = Instance.new("Model")
	spot.Name = "Spill"
	Kit.cyl(
		spot,
		CELL * 0.8,
		0.03,
		CFrame.new(centre + V3(0, 0.02, 0)),
		theme.floorB:Lerp(rgb(70, 90, 110), 0.25),
		{ shadow = false, name = "Stain", transparency = 0.35 }
	)
	Kit.cyl(spot, 0.9, 0.06, CFrame.new(centre + V3(0, 0.04, 0)), IRON, {
		material = Enum.Material.Metal,
		shadow = false,
		name = "Drain",
	})
	spot.Parent = folder
end

-- One belt per run of walkway cells going the same way along a row.
local function walkway(
	folder: Instance,
	parsed: Grid.Parsed,
	z: number,
	first: number,
	last: number,
	dir: Grid.Dir
)
	local a = Grid.cellToWorld(parsed, first, z)
	local b = Grid.cellToWorld(parsed, last, z)
	local length = b.X - a.X + CELL
	local centre = (a + b) / 2
	local sign = if dir == "E" then 1 else -1

	local belt = Instance.new("Model")
	belt.Name = "Walkway"
	belt:SetAttribute("Dir", sign)
	belt:SetAttribute("Length", length)
	local surface =
		Kit.block(belt, V3(length, 0.16, CELL * 0.92), CFrame.new(centre + V3(0, 0.08, 0)), BELT, {
			material = Enum.Material.Fabric,
			shadow = false,
			name = "Belt",
		})
	-- the belt carries whoever stands on it: an anchored part with a surface speed
	surface.CanCollide = true
	surface.AssemblyLinearVelocity = V3(sign * Hazards.WALKWAY_SPEED, 0, 0)
	for side = -1, 1, 2 do
		Kit.block(
			belt,
			V3(length, 0.22, 0.22),
			CFrame.new(centre + V3(0, 0.11, side * CELL * 0.47)),
			HAZARD,
			{ shadow = false, name = "Edge" }
		)
	end
	-- chevrons pointing the way it goes; the clients slide them along (Controllers/Hazards)
	local chevrons = Instance.new("Folder")
	chevrons.Name = "Chevrons"
	chevrons.Parent = belt
	local count = math.max(2, math.floor(length / 2.4))
	for i = 0, count - 1 do
		local x = a.X - CELL / 2 + (i + 0.5) * length / count
		for side = -1, 1, 2 do
			local arm = Kit.block(
				chevrons,
				V3(1.1, 0.04, 0.26),
				CFrame.new(V3(x, 0.18, centre.Z + side * 0.42))
					* CFrame.Angles(0, math.rad(side * sign * 40), 0),
				CHEVRON,
				{ shadow = false, name = "Chevron", material = Enum.Material.Neon }
			)
			arm:SetAttribute("Home", arm.CFrame)
		end
	end
	belt.Parent = folder
end

function HazardFloor.build(model: Model, parsed: Grid.Parsed, theme: Palette.Theme)
	if #parsed.vents == 0 and #parsed.spills == 0 and #parsed.walkways == 0 then
		return
	end
	local folder = Instance.new("Folder")
	folder.Name = "HazardFloor"
	for _, cell in parsed.vents do
		vent(folder, Grid.cellToWorld(parsed, cell.x, cell.z))
	end
	for _, cell in parsed.spills do
		drain(folder, Grid.cellToWorld(parsed, cell.x, cell.z), theme)
	end
	-- walkway cells, run by run along each row
	local byRow: { [number]: { [number]: Grid.Dir } } = {}
	for _, w in parsed.walkways do
		byRow[w.z] = byRow[w.z] or {}
		byRow[w.z][w.x] = w.dir
	end
	for z, row in byRow do
		local x = 0
		while x < parsed.width do
			local dir = row[x]
			if dir then
				local last = x
				while row[last + 1] == dir do
					last += 1
				end
				walkway(folder, parsed, z, x, last, dir)
				x = last + 1
			else
				x += 1
			end
		end
	end
	folder.Parent = model
end

return HazardFloor
