--!strict
-- Part factory for the "vinyl toy" look. Every visual in the world goes through here, so
-- defaults (smooth plastic, no collision, no queries) are set once. Rounded shapes come
-- from the MeshKit templates in ReplicatedStorage.Assets; if a template is missing the
-- nearest primitive is used instead, so the game still runs without the kit.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Kit = {}

export type Options = {
	material: Enum.Material?,
	transparency: number?,
	shadow: boolean?,
	name: string?,
	reflectance: number?,
}

local FALLBACK: { [string]: "Block" | "Cylinder" | "Ball" } = {
	RoundBox = "Block",
	RoundSlab = "Block",
	SoftCyl = "Cylinder",
	SoftDisc = "Cylinder",
	Pill = "Cylinder",
	Dome = "Ball",
	Torus = "Cylinder",
	Cone = "Cylinder",
	Blob = "Ball",
	Rock = "Ball",
	RectRing = "Block",
	Chevron = "Block",
	Star = "Block",
	Plate = "Cylinder",
	Bowl = "Cylinder",
	Pan = "Cylinder",
	PanHandle = "Block",
	Pot = "Cylinder",
	Board = "Block",
	KnifeBlade = "Block",
	KnifeHandle = "Block",
	Faucet = "Block",
	Bell = "Ball",
	Bin = "Cylinder",
	ChefHat = "Cylinder",
	Crate = "Block",
	Tomato = "Ball",
	TomatoCap = "Cylinder",
	Lettuce = "Ball",
	LettuceLeaf = "Cylinder",
	BunTop = "Ball",
	Patty = "Cylinder",
	CheeseWedge = "Block",
	CheeseSlice = "Block",
	MushroomCap = "Ball",
	MushroomSlice = "Block",
	NoodleNest = "Cylinder",
	Egg = "Ball",
	EggHalf = "Ball",
	Tortilla = "Cylinder",
	Steak = "Block",
	Pepper = "Ball",
	PepperRing = "Cylinder",
	Cactus = "Block",
	Lantern = "Ball",
}

local templates: { [string]: MeshPart } = {}
local templatesLoaded = false

local function loadTemplates()
	templatesLoaded = true
	local assets = ReplicatedStorage:FindFirstChild("Assets")
	local folder = assets and assets:FindFirstChild("MeshKit")
	if not folder then
		return
	end
	for _, child in folder:GetDescendants() do
		if child:IsA("MeshPart") then
			templates[child.Name] = child
		end
	end
end

function Kit.hasMesh(name: string): boolean
	if not templatesLoaded then
		loadTemplates()
	end
	return templates[name] ~= nil
end

local function finish(part: BasePart, parent: Instance?, color: Color3, options: Options?)
	part.Anchored = true
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.Massless = true
	part.Color = color
	part.Material = Enum.Material.SmoothPlastic
	part.TopSurface = Enum.SurfaceType.Smooth
	part.BottomSurface = Enum.SurfaceType.Smooth
	if options then
		if options.material then
			part.Material = options.material
		end
		if options.transparency then
			part.Transparency = options.transparency
		end
		if options.shadow == false then
			part.CastShadow = false
		end
		if options.name then
			part.Name = options.name
		end
		if options.reflectance then
			part.Reflectance = options.reflectance
		end
	end
	part.Parent = parent
end

function Kit.block(
	parent: Instance?,
	size: Vector3,
	cf: CFrame,
	color: Color3,
	options: Options?
): Part
	local part = Instance.new("Part")
	part.Name = "Block"
	part.Size = size
	part.CFrame = cf
	finish(part, parent, color, options)
	return part
end

-- Cylinder standing on its end (axis along the CFrame's Y).
function Kit.cyl(
	parent: Instance?,
	diameter: number,
	height: number,
	cf: CFrame,
	color: Color3,
	options: Options?
): Part
	local part = Instance.new("Part")
	part.Name = "Cylinder"
	part.Shape = Enum.PartType.Cylinder
	part.Size = Vector3.new(height, diameter, diameter)
	part.CFrame = cf * CFrame.Angles(0, 0, math.rad(90))
	finish(part, parent, color, options)
	return part
end

function Kit.ball(
	parent: Instance?,
	diameter: number,
	cf: CFrame,
	color: Color3,
	options: Options?
): Part
	local part = Instance.new("Part")
	part.Name = "Ball"
	part.Shape = Enum.PartType.Ball
	part.Size = Vector3.new(diameter, diameter, diameter)
	part.CFrame = cf
	finish(part, parent, color, options)
	return part
end

-- A kit mesh scaled to `size` (its bounding box), centred on `cf`.
function Kit.mesh(
	parent: Instance?,
	name: string,
	size: Vector3,
	cf: CFrame,
	color: Color3,
	options: Options?
): BasePart
	if not templatesLoaded then
		loadTemplates()
	end
	local template = templates[name]
	if template then
		local part = template:Clone()
		part.Name = name
		part.Size = size
		part.CFrame = cf
		part:SetAttribute("KitMesh", name)
		finish(part, parent, color, options)
		return part
	end

	local shape = FALLBACK[name] or "Block"
	local part: Part
	if shape == "Cylinder" then
		part = Kit.cyl(parent, math.max(size.X, size.Z), size.Y, cf, color, options)
	elseif shape == "Ball" then
		-- An ellipsoid: a block carrying a sphere mesh keeps non-uniform proportions.
		part = Kit.block(parent, size, cf, color, options)
		local mesh = Instance.new("SpecialMesh")
		mesh.MeshType = Enum.MeshType.Sphere
		mesh.Parent = part
	else
		part = Kit.block(parent, size, cf, color, options)
	end
	if not (options and options.name) then
		part.Name = name
	end
	return part
end

-- Turns an anchored, assembled model into a single rigid body hanging off `root`
-- (so it can be carried by a character or moved by setting root.CFrame).
function Kit.weld(root: BasePart, model: Instance)
	for _, child in model:GetDescendants() do
		if child:IsA("BasePart") and child ~= root then
			local weld = Instance.new("WeldConstraint")
			weld.Part0 = root
			weld.Part1 = child
			weld.Parent = child
			child.Anchored = false
		end
	end
end

function Kit.attachment(parent: BasePart, name: string, offset: Vector3): Attachment
	local attachment = Instance.new("Attachment")
	attachment.Name = name
	attachment.Position = offset
	attachment.Parent = parent
	return attachment
end

function Kit.light(parent: Instance, color: Color3, brightness: number, range: number): PointLight
	local light = Instance.new("PointLight")
	light.Color = color
	light.Brightness = brightness
	light.Range = range
	light.Shadows = false
	light.Parent = parent
	return light
end

return Kit
