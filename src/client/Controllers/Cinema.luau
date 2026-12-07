--!strict
-- The finishing flourish. When a chef serves a dish, a little card pops up in the bottom
-- right corner of everyone's screen: that chef, seen from the front, sprinkling the last
-- touch over the plate, with rays, sparkles and the dish's name. It is a picture of the
-- chef (a copy in a ViewportFrame), so nothing in the kitchen stops for it.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Net = require(Shared.Net)
local Palette = require(Shared.Palette)
local Recipes = require(Shared.Recipes)
local Types = require(Shared.Types)
local Local = require(script.Parent.Parent.Local)
local State = require(script.Parent.Parent.State)
local LobbyView = require(script.Parent.Parent.UI.LobbyView)
local Sticker = require(script.Parent.Parent.UI.Sticker)
local Audio = require(script.Parent.Audio)
local Input = require(script.Parent.Input)
local World = require(script.Parent.World)

local Cinema = {}

local UI = Palette.ui

local WIDTH = 268
local HEIGHT = 212
local STAGE = 134 -- height of the picture
local MARGIN = 16
local DURATION = 2.5 -- seconds on screen
local TOUCH_LIFT = 250 -- clears the touch buttons, which own the corner on phones
local SPRINKLES = 9
local SPARKLES = 11
local ARM = 96 -- degrees the sprinkling arm is raised
local SHAKE = 9 -- and how far it shakes either side of that

local SPRINKLE_COLORS = {
	Color3.fromRGB(255, 236, 130),
	Color3.fromRGB(255, 255, 255),
	Color3.fromRGB(255, 170, 190),
	Color3.fromRGB(150, 230, 255),
}

-- What the plated dish looks like from across the pass, by family.
export type Shot = {
	card: Frame,
	viewport: ViewportFrame,
	chef: Model?, -- the copy on stage
	arm: BasePart?, -- its sprinkling arm
	recipe: string,
	chefName: string,
	points: number,
	sparkles: { ImageLabel },
}

local root: Frame? = nil
local scale: UIScale? = nil
local current: Shot? = nil
local stepper: RBXScriptConnection? = nil
local token = 0

-- The cinematic on screen now, if any (for tests).
function Cinema.current(): Shot?
	return current
end

local function part(parent: Instance, size: Vector3, cframe: CFrame, color: Color3): Part
	local made = Instance.new("Part")
	made.Anchored = true
	made.CanCollide = false
	made.Size = size
	made.CFrame = cframe
	made.Color = color
	made.Material = Enum.Material.SmoothPlastic
	made.TopSurface = Enum.SurfaceType.Smooth
	made.BottomSurface = Enum.SurfaceType.Smooth
	made.Parent = parent
	return made
end

-- A copy of a chef fit for a picture: no scripts, sounds or labels, standing at the
-- origin and facing -Z.
local function copyChef(character: Model): Model?
	local was = character.Archivable
	character.Archivable = true
	local ok, copy = pcall(function()
		return character:Clone()
	end)
	character.Archivable = was
	if not ok or not copy then
		return nil
	end
	for _, item in copy:GetDescendants() do
		if
			item:IsA("LuaSourceContainer")
			or item:IsA("Sound")
			or item:IsA("BillboardGui")
			or item:IsA("ParticleEmitter")
			or item:IsA("ForceField")
			or item:IsA("Highlight")
		then
			item:Destroy()
		elseif item:IsA("BasePart") then
			item.Anchored = item.Name == "HumanoidRootPart"
		end
	end
	local humanoid = copy:FindFirstChildOfClass("Humanoid")
	if humanoid then
		humanoid.DisplayDistanceType = Enum.HumanoidDisplayDistanceType.None
		humanoid.HealthDisplayType = Enum.HumanoidHealthDisplayType.AlwaysOff
	end
	-- the ring under their feet belongs to the kitchen floor
	local ring = copy:FindFirstChild("SeatRing", true)
	if ring then
		ring:Destroy()
	end
	return copy
end

type Shoulder = { target: Instance, property: string, rest: CFrame, r15: boolean }

-- The right shoulder of either kind of avatar, and how it sits at rest. Blocky (R6)
-- avatars hang the arm off the torso; R15 ones off the upper arm. Newer rigs replace the
-- Motor6D with an AnimationConstraint, whose torso-side attachment is moved instead.
local function shoulderOf(chef: Model): (Shoulder?, BasePart?)
	local torso = chef:FindFirstChild("Torso")
	local upper = chef:FindFirstChild("RightUpperArm")
	local joint: Instance? = nil
	local arm: Instance? = nil
	local r15 = false
	if torso and torso:FindFirstChild("Right Shoulder") then
		joint = torso:FindFirstChild("Right Shoulder")
		arm = chef:FindFirstChild("Right Arm")
	elseif upper and upper:FindFirstChild("RightShoulder") then
		joint = upper:FindFirstChild("RightShoulder")
		arm = chef:FindFirstChild("RightHand") or upper
		r15 = true
	end
	local limb = if arm and arm:IsA("BasePart") then arm else nil
	if not joint then
		return nil, limb
	end
	local target: Instance? = nil
	local property = "C0"
	if joint:IsA("Motor6D") then
		target = joint
	elseif joint:IsA("AnimationConstraint") then
		target = joint.Attachment0
		property = "CFrame"
	end
	if not target then
		return nil, limb
	end
	-- the kitchen poses arms by turning this same joint: start from its rest, not its pose
	local rest = target:GetAttribute("Rest")
	if typeof(rest) ~= "CFrame" then
		rest = (target :: any)[property]
	end
	return { target = target, property = property, rest = rest :: CFrame, r15 = r15 }, limb
end

-- Raises the arm `degrees` out in front of the chef.
local function raise(shoulder: Shoulder, degrees: number)
	local turn = if shoulder.r15
		then CFrame.Angles(math.rad(degrees), 0, math.rad(-12))
		else CFrame.Angles(0, 0, math.rad(degrees))
	local target = shoulder.target :: any
	target[shoulder.property] = shoulder.rest * turn
end

type Stage = {
	chef: Model?,
	arm: BasePart?,
	shoulder: Shoulder?,
	camera: Camera,
	plate: Vector3,
	sprinkles: { Part },
	from: CFrame,
	to: CFrame,
}

-- Sets the scene inside the picture: the chef behind a strip of pass, a plated dish in
-- front of their right hand, the camera looking them in the face.
local function setStage(viewport: ViewportFrame, character: Model?): Stage
	local world = Instance.new("WorldModel")
	world.Parent = viewport

	local chef = if character then copyChef(character) else nil
	local head = Vector3.new(0, 4.5, 0)
	local waist = 2.6
	local shoulder: Shoulder? = nil
	local arm: BasePart? = nil
	if chef then
		chef:PivotTo(CFrame.new(0, 3, 0))
		chef.Parent = world
		local headPart = chef:FindFirstChild("Head")
		if headPart and headPart:IsA("BasePart") then
			head = headPart.Position
		end
		waist = head.Y - 1.9
		shoulder, arm = shoulderOf(chef)
		if shoulder then
			raise(shoulder, ARM)
		end
	end

	-- the chef's right is the viewer's left: the plate sits under that hand
	local plate = Vector3.new(1.35, waist, -1.75)
	part(world, Vector3.new(9, 0.5, 2.2), CFrame.new(0, waist - 0.42, -1.9), UI.paper)
	part(world, Vector3.new(9, 0.16, 2.3), CFrame.new(0, waist - 0.12, -1.9), UI.sun)
	local dish = part(
		world,
		Vector3.new(0.12, 1.5, 1.5),
		CFrame.new(plate) * CFrame.Angles(0, 0, math.rad(90)),
		UI.white
	)
	dish.Shape = Enum.PartType.Cylinder
	-- (what is on the plate is the dish's own picture, laid over the stage: see play)

	local sprinkles: { Part } = {}
	for index = 1, SPRINKLES do
		local grain = part(
			world,
			Vector3.new(0.13, 0.13, 0.13),
			CFrame.new(plate),
			SPRINKLE_COLORS[(index - 1) % #SPRINKLE_COLORS + 1]
		)
		grain.Shape = Enum.PartType.Ball
		grain.Material = Enum.Material.Neon
		sprinkles[index] = grain
	end

	local camera = Instance.new("Camera")
	camera.FieldOfView = 36
	local focus = Vector3.new(0.55, head.Y - 0.85, 0)
	local from = CFrame.lookAt(Vector3.new(0.9, head.Y + 0.5, -8.4), focus)
	local to = CFrame.lookAt(Vector3.new(0.7, head.Y + 0.25, -6.6), focus)
	camera.CFrame = from
	camera.Parent = viewport
	viewport.CurrentCamera = camera

	return {
		chef = chef,
		arm = arm,
		shoulder = shoulder,
		camera = camera,
		plate = plate,
		sprinkles = sprinkles,
		from = from,
		to = to,
	}
end

-- Rays turning behind the chef, clipped to the picture's rounded corners.
local function backdrop(face: Frame, duration: number): CanvasGroup
	local stage = Instance.new("CanvasGroup")
	stage.Name = "Stage"
	stage.Size = UDim2.new(1, -12, 0, STAGE)
	stage.Position = UDim2.fromOffset(6, 6)
	stage.BackgroundColor3 = UI.sky
	stage.BorderSizePixel = 0
	stage.ZIndex = 3
	Sticker.corner(stage, 13)
	Sticker.stroke(stage, 2)
	stage.Parent = face
	-- (the wash of colour is a frame of its own: a gradient on the CanvasGroup itself
	-- would tint everything drawn inside it, the chef included)
	local wash = Sticker.frame(stage, {
		name = "Wash",
		size = UDim2.fromScale(1, 1),
		color = UI.white,
		z = 2,
	})
	local gradient = Instance.new("UIGradient")
	gradient.Rotation = 90
	gradient.Color = ColorSequence.new(UI.sky, UI.mint)
	gradient.Parent = wash

	local rays = Sticker.frame(stage, {
		name = "Rays",
		size = UDim2.fromOffset(10, 10),
		position = UDim2.fromScale(0.5, 0.55),
		anchor = Vector2.new(0.5, 0.5),
		z = 3,
	})
	for index = 1, 9 do
		local ray = Sticker.frame(rays, {
			name = "Ray" .. index,
			size = UDim2.fromOffset(22, 460),
			position = UDim2.fromScale(0.5, 0.5),
			anchor = Vector2.new(0.5, 0.5),
			color = UI.white,
			z = 3,
		})
		ray.BackgroundTransparency = 0.76
		ray.Rotation = index * 20
	end
	Sticker.tween(rays, TweenInfo.new(duration + 0.5, Enum.EasingStyle.Linear), { Rotation = 70 })
	return stage
end

-- Sparkles bursting out of the dish and fading.
local function burst(face: Frame): { ImageLabel }
	local sparkles: { ImageLabel } = {}
	local origin = Vector2.new(WIDTH * 0.3, STAGE * 0.78)
	for index = 1, SPARKLES do
		local angle = (index / SPARKLES) * math.pi * 2 + math.random() * 0.5
		local reach = 46 + math.random() * 70
		local size = 16 + math.random(0, 16)
		local sparkle = Sticker.icon(face, if index % 3 == 0 then "star_full" else "sparkle", {
			name = "Sparkle" .. index,
			size = UDim2.fromOffset(0, 0),
			position = UDim2.fromOffset(origin.X, origin.Y),
			anchor = Vector2.new(0.5, 0.5),
			z = 9,
		})
		local hold = 0.35 + (index % 4) * 0.22
		task.delay(hold, function()
			if not sparkle.Parent then
				return
			end
			Sticker.tween(
				sparkle,
				TweenInfo.new(0.5, Enum.EasingStyle.Back, Enum.EasingDirection.Out),
				{
					Size = UDim2.fromOffset(size, size),
					Position = UDim2.fromOffset(
						origin.X + math.cos(angle) * reach,
						origin.Y - math.abs(math.sin(angle)) * reach * 0.9
					),
					Rotation = math.random(-90, 90),
				}
			)
			task.delay(0.55, function()
				if sparkle.Parent then
					Sticker.tween(
						sparkle,
						TweenInfo.new(0.45, Enum.EasingStyle.Quad),
						{ ImageTransparency = 1, Size = UDim2.fromOffset(size * 0.4, size * 0.4) }
					)
				end
			end)
		end)
		sparkles[index] = sparkle
	end
	return sparkles
end

-- How far the card sits above the bottom of the screen, in the card's own units.
local function lift(): number
	local fit = if scale then scale.Scale else 1
	local tall = Local.viewport().Y / fit
	local wanted = 0
	if State.phase() == "lobby" then
		wanted = LobbyView.HEIGHT + 22 -- the kitchen picker owns the bottom of the screen
	end
	if Input.device() == "touch" then
		wanted += TOUCH_LIFT
	end
	return math.clamp(wanted, 0, math.max(0, tall - HEIGHT - 70))
end

local function clear()
	if stepper then
		stepper:Disconnect()
		stepper = nil
	end
	local shot = current
	current = nil
	if shot then
		shot.card:Destroy()
	end
end

-- Plays the flourish for one served dish.
function Cinema.play(character: Model?, chefName: string, recipe: Types.RecipeDef, points: number)
	local screen = root
	if not screen then
		return
	end
	clear()
	token += 1
	local mine = token

	local bottom = -MARGIN - lift()
	local card, face = Sticker.card(screen, {
		name = "Flourish",
		size = UDim2.fromOffset(WIDTH, HEIGHT),
		position = UDim2.new(1, WIDTH + 40, 1, bottom),
		anchor = Vector2.new(1, 1),
		radius = 18,
		depth = 6,
		z = 2,
	})
	card.Rotation = 2

	local stageFrame = backdrop(face, DURATION)
	local viewport = Instance.new("ViewportFrame")
	viewport.Name = "Chef"
	viewport.Size = UDim2.fromScale(1, 1)
	viewport.BackgroundTransparency = 1
	viewport.Ambient = Color3.fromRGB(190, 180, 170)
	viewport.LightColor = Color3.fromRGB(255, 250, 240)
	viewport.LightDirection = Vector3.new(0.4, -1, 0.9)
	viewport.ZIndex = 4
	viewport.Parent = stageFrame
	local stage = setStage(viewport, character)

	-- the dish itself, on the plate: its own picture, so it always matches the ticket
	local plated = Sticker.icon(face, recipe.icon, {
		name = "Plated",
		size = UDim2.fromOffset(74, 74),
		position = UDim2.fromOffset(WIDTH * 0.3, STAGE * 0.8),
		anchor = Vector2.new(0.5, 0.5),
		z = 8,
	})
	plated.Rotation = -6
	task.delay(0.2, function()
		if plated.Parent then
			Sticker.pop(plated, 1.35)
		end
	end)

	-- a camera flash as the card lands
	local flash = Sticker.frame(stageFrame, {
		name = "Flash",
		size = UDim2.fromScale(1, 1),
		color = UI.white,
		z = 6,
	})
	flash.BackgroundTransparency = 0.15
	Sticker.tween(flash, TweenInfo.new(0.5, Enum.EasingStyle.Quad), { BackgroundTransparency = 1 })

	-- the caption: the dish, who plated it, what it earned
	Sticker.icon(face, recipe.icon, {
		name = "Dish",
		size = UDim2.fromOffset(52, 52),
		position = UDim2.fromOffset(8, STAGE + 12),
		z = 4,
	})
	Sticker.text(face, {
		name = "Shout",
		text = "ORDER UP!",
		size = UDim2.fromOffset(130, 16),
		position = UDim2.fromOffset(66, STAGE + 10),
		textSize = 13,
		font = Sticker.TITLE,
		textColor = UI.tomato,
		xAlign = Enum.TextXAlignment.Left,
		z = 4,
	})
	local name = Sticker.text(face, {
		name = "Name",
		text = recipe.name,
		size = UDim2.fromOffset(if points > 0 then 128 else 190, 22),
		position = UDim2.fromOffset(66, STAGE + 25),
		textSize = 19,
		font = Sticker.TITLE,
		xAlign = Enum.TextXAlignment.Left,
		z = 4,
	})
	name.TextTruncate = Enum.TextTruncate.AtEnd
	local by = Sticker.text(face, {
		name = "By",
		text = "by " .. chefName,
		size = UDim2.fromOffset(if points > 0 then 128 else 190, 16),
		position = UDim2.fromOffset(66, STAGE + 47),
		textSize = 13,
		textColor = UI.inkSoft,
		xAlign = Enum.TextXAlignment.Left,
		z = 4,
	})
	by.TextTruncate = Enum.TextTruncate.AtEnd
	if points > 0 then
		local badge = Sticker.frame(face, {
			name = "Points",
			size = UDim2.fromOffset(58, 34),
			position = UDim2.new(1, -8, 0, STAGE + 20),
			anchor = Vector2.new(1, 0),
			color = UI.mint,
			z = 4,
		})
		badge.Rotation = -5
		Sticker.corner(badge, 11)
		Sticker.stroke(badge, 2)
		Sticker.text(badge, {
			name = "Value",
			text = "+" .. points,
			size = UDim2.fromScale(1, 1),
			textSize = 19,
			font = Sticker.TITLE,
			textColor = UI.white,
			outline = 2,
			z = 5,
		})
		task.delay(0.45, function()
			if badge.Parent then
				Sticker.pop(badge, 1.5)
			end
		end)
	end

	local shot: Shot = {
		card = card,
		viewport = viewport,
		chef = stage.chef,
		arm = stage.arm,
		recipe = recipe.id,
		chefName = chefName,
		points = points,
		sparkles = burst(face),
	}
	current = shot

	Sticker.tween(card, Sticker.POP, { Position = UDim2.new(1, -MARGIN, 1, bottom), Rotation = -2 })
	Sticker.tween(
		stage.camera,
		TweenInfo.new(DURATION, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
		{ CFrame = stage.to }
	)
	Audio.play("sparkle_spray", 0.06)

	-- the sprinkle: the arm shakes over the plate, grains fall from the hand
	local started = os.clock()
	stepper = RunService.Heartbeat:Connect(function()
		local t = os.clock() - started
		local shoulder = stage.shoulder
		if shoulder then
			raise(shoulder, ARM + math.sin(t * 17) * SHAKE)
		end
		local arm = stage.arm
		local hand = if arm
			then (arm.CFrame * CFrame.new(0, -arm.Size.Y / 2, 0)).Position
			else stage.plate + Vector3.new(0, 1.6, 0)
		for index, grain in stage.sprinkles do
			local along = (t * 1.5 + index / SPRINKLES) % 1
			local spread =
				Vector3.new(math.sin(index * 2.4) * 0.45, 0.42, math.cos(index * 1.7) * 0.4)
			local landing = stage.plate + spread
			local flat = hand:Lerp(landing, along)
			-- falls faster as it goes
			local y = hand.Y + (landing.Y - hand.Y) * along * along
			grain.Position = Vector3.new(flat.X, y, flat.Z)
			grain.Transparency = if along > 0.9 then (along - 0.9) * 10 else 0
		end
	end)

	task.delay(DURATION, function()
		if token ~= mine then
			return
		end
		Sticker.tween(
			card,
			Sticker.SMOOTH,
			{ Position = UDim2.new(1, WIDTH + 40, 1, bottom), Rotation = 4 }
		)
		task.delay(0.32, function()
			if token == mine then
				clear()
			end
		end)
	end)
end

local function characterOf(userId: number): Model?
	if userId == Local.userId() then
		return Local.character()
	end
	local player = Players:GetPlayerByUserId(userId)
	return if player then player.Character else nil
end

local function onDish(userId: unknown, recipeId: unknown, points: unknown)
	if typeof(userId) ~= "number" or typeof(recipeId) ~= "string" then
		return
	end
	local recipe = Recipes.get(recipeId)
	if not recipe or not World.active() then
		return
	end
	local earned = if typeof(points) == "number" then math.max(0, math.floor(points)) else 0
	Cinema.play(characterOf(userId), Local.nameOf(userId), recipe, earned)
end

function Cinema.init()
	local gui = Local.screen("OrderUpCinema", 7)
	local screen, fit = Sticker.screen(gui, "Cinema")
	root = screen
	scale = fit
	Local.onViewport(function(viewport)
		Sticker.setFit(screen, fit, Sticker.fit(viewport))
	end)
	Net.on("Dish", onDish)
	State.Changed:Connect(function(name)
		-- a flourish does not outlive the round it belongs to
		if name == "Phase" and current then
			token += 1
			clear()
		end
	end)
end

return Cinema
