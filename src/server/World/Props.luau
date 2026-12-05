--!strict
-- Scenery pieces shared by the kitchens and the plaza: trees, tables, lantern posts and
-- the invisible colliders that keep chefs where they belong.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Palette = require(Shared.Palette)
local Kit = require(script.Parent.Kit)

local Props = {}

local C = Palette.food
local V3 = Vector3.new
local rgb = Color3.fromRGB

function Props.yaw(degrees: number): CFrame
	return CFrame.Angles(0, math.rad(degrees), 0)
end

local yaw = Props.yaw

-- An invisible, anchored collider.
function Props.solid(parent: Instance, size: Vector3, cf: CFrame, name: string): Part
	local part = Instance.new("Part")
	part.Name = name
	part.Size = size
	part.CFrame = cf
	part.Transparency = 1
	part.Anchored = true
	part.CanCollide = true
	part.CanTouch = false
	part.CanQuery = false
	part.CastShadow = false
	part.Parent = parent
	return part
end

function Props.tree(parent: Instance, pos: Vector3, scale: number, leaf: Color3)
	Kit.mesh(
		parent,
		"SoftCyl",
		V3(1.0, 3.4, 1.0) * scale,
		CFrame.new(pos + V3(0, 1.7, 0) * scale),
		C.woodDark
	)
	Kit.mesh(
		parent,
		"Blob",
		V3(5.2, 4.4, 5.2) * scale,
		CFrame.new(pos + V3(0, 4.9, 0) * scale),
		leaf
	)
end

function Props.bush(parent: Instance, pos: Vector3, scale: number, leaf: Color3)
	Kit.mesh(
		parent,
		"Blob",
		V3(3.2, 2.2, 3.2) * scale,
		CFrame.new(pos + V3(0, 1.0, 0) * scale),
		leaf
	)
end

function Props.stool(parent: Instance, pos: Vector3, seat: Color3)
	Kit.cyl(parent, 0.4, 1.9, CFrame.new(pos + V3(0, 0.95, 0)), C.steel)
	Kit.mesh(parent, "SoftDisc", V3(1.7, 0.5, 1.7), CFrame.new(pos + V3(0, 2.05, 0)), seat)
	Kit.mesh(parent, "SoftDisc", V3(1.2, 0.2, 1.2), CFrame.new(pos + V3(0, 0.1, 0)), C.steel)
end

function Props.diningTable(parent: Instance, pos: Vector3, theme: Palette.Theme, seats: number)
	Kit.mesh(parent, "SoftCyl", V3(0.8, 2.6, 0.8), CFrame.new(pos + V3(0, 1.3, 0)), C.steel)
	Kit.mesh(parent, "SoftDisc", V3(4.4, 0.5, 4.4), CFrame.new(pos + V3(0, 2.8, 0)), theme.top)
	for i = 1, seats do
		local angle = (i / seats) * math.pi * 2 + 0.6
		Props.stool(
			parent,
			pos + V3(math.cos(angle) * 3.2, 0, math.sin(angle) * 3.2),
			theme.counter
		)
	end
end

function Props.lanternPost(parent: Instance, pos: Vector3, glow: Color3)
	Kit.cyl(parent, 0.4, 8.5, CFrame.new(pos + V3(0, 4.25, 0)), C.woodDark)
	Kit.mesh(parent, "SoftDisc", V3(1.4, 0.4, 1.4), CFrame.new(pos + V3(0, 0.2, 0)), C.woodDark)
	local lantern = Kit.mesh(
		parent,
		"Lantern",
		V3(1.9, 2.4, 1.9),
		CFrame.new(pos + V3(0, 9.4, 0)),
		glow,
		{ material = Enum.Material.Neon, shadow = false }
	)
	Kit.light(lantern, glow, 1.6, 26)
end

function Props.cactus(parent: Instance, pos: Vector3, scale: number, turn: number)
	Kit.mesh(
		parent,
		"Cactus",
		V3(1.8, 3.2, 0.9) * scale,
		CFrame.new(pos + V3(0, 1.6, 0) * scale) * yaw(turn),
		rgb(98, 176, 118)
	)
	Kit.ball(parent, 0.5 * scale, CFrame.new(pos + V3(0, 3.3, 0) * scale), rgb(255, 130, 160))
end

function Props.rock(parent: Instance, pos: Vector3, scale: number, color: Color3, turn: number)
	Kit.mesh(
		parent,
		"Rock",
		V3(3, 2, 2.6) * scale,
		CFrame.new(pos + V3(0, 1, 0) * scale) * yaw(turn),
		color
	)
end

function Props.cloud(parent: Instance, pos: Vector3, scale: number, color: Color3)
	Kit.mesh(
		parent,
		"Blob",
		V3(9, 4.2, 6.5) * scale,
		CFrame.new(pos),
		color,
		{ shadow = false, transparency = 0.04 }
	)
end

return Props
