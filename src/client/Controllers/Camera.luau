--!strict
-- Fixed, tilted "diorama" camera. It frames the whole kitchen inside the part of the
-- screen the HUD leaves free, for any screen shape, and glides when the framing changes
-- (new kitchen, lobby panel opening, window resized). The plaza is not: there the camera is
-- Roblox's own, following the chef.

local Lighting = game:GetService("Lighting")
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")

local Local = require(script.Parent.Parent.Local)
local State = require(script.Parent.Parent.State)
local Twist = require(script.Parent.Twist)
local World = require(script.Parent.World)

local Camera = {}

local FOV = 32
local PITCH = math.rad(57) -- below the horizon
local HEADROOM = 6.5 -- tallest thing to keep in frame (a chef carrying a plate)
local APRON = 2.5 -- studs of floor shown around the kitchen

-- Fractions of the screen kept clear of the kitchen: { left, top, right, bottom }.
local MARGIN_PLAY = { 0.03, 0.21, 0.03, 0.05 }
local MARGIN_LOBBY = { 0.03, 0.05, 0.03, 0.45 }

-- The plaza is framed whole, like a kitchen, with room at the back for the booths' signs.
local MARGIN_PLAZA = { 0.02, 0.13, 0.02, 0.07 }
local PLAZA_ZOOM = NumberRange.new(8, 42) -- how near and far the plaza's own camera goes
local PLAZA_BACK = 9 -- studs behind the court that must stay in view

local goal: CFrame? = nil
local current: CFrame? = nil
local goalDistance = 80
local blur: DepthOfFieldEffect? = nil

local BACK = Vector3.new(0, math.sin(PITCH), math.cos(PITCH))

local function frameFor(target: Vector3, distance: number): CFrame
	return CFrame.lookAt(target + BACK * distance, target)
end

-- Screen-space bounds (in -1..1 units) of the kitchen's bounding box seen from `cf`.
local function project(
	cf: CFrame,
	width: number,
	depth: number,
	aspect: number,
	back: number
): (number, number, number, number)
	local tanV = math.tan(math.rad(FOV) / 2)
	local tanH = tanV * aspect
	local minX, maxX, minY, maxY = math.huge, -math.huge, math.huge, -math.huge
	local halfW, halfD = width / 2 + APRON, depth / 2 + APRON
	for _, x in { -halfW, halfW } do
		for _, z in { -halfD - back, halfD } do
			for _, y in { 0, HEADROOM } do
				local v = cf:PointToObjectSpace(Vector3.new(x, y, z))
				local forward = math.max(-v.Z, 0.1)
				local sx, sy = v.X / (forward * tanH), v.Y / (forward * tanV)
				minX, maxX = math.min(minX, sx), math.max(maxX, sx)
				minY, maxY = math.min(minY, sy), math.max(maxY, sy)
			end
		end
	end
	return minX, maxX, minY, maxY
end

-- Closest camera that fits the kitchen inside the safe area, centred in it.
-- `back` adds that many studs behind the far edge to what must be in view.
function Camera.fit(
	width: number,
	depth: number,
	viewport: Vector2,
	margins: { number },
	back: number?
): (CFrame, number)
	local extra = back or 0
	local aspect = math.max(viewport.X, 1) / math.max(viewport.Y, 1)
	local safeW = 2 * (1 - margins[1] - margins[3])
	local safeH = 2 * (1 - margins[2] - margins[4])
	local centreX = margins[1] - margins[3]
	local centreY = margins[4] - margins[2]

	local target = Vector3.new(0, 1.5, 0)
	local distance = 80
	for _ = 1, 6 do
		-- distance: bisect until the box just fits
		local near, far = 10, 600
		for _ = 1, 22 do
			local mid = (near + far) / 2
			local minX, maxX, minY, maxY =
				project(frameFor(target, mid), width, depth, aspect, extra)
			if maxX - minX <= safeW and maxY - minY <= safeH then
				far = mid
			else
				near = mid
			end
		end
		distance = far
		-- target: slide along the floor until the box sits in the middle of the safe area
		local cf = frameFor(target, distance)
		local minX, maxX, minY, maxY = project(cf, width, depth, aspect, extra)
		local offX = (minX + maxX) / 2 - centreX
		local offY = (minY + maxY) / 2 - centreY
		local tanV = math.tan(math.rad(FOV) / 2)
		-- one screen unit is about distance * tan(fov/2) studs at the target
		local right = offX * distance * tanV * aspect
		local up = offY * distance * tanV / math.sin(PITCH)
		target += Vector3.new(right, 0, -up)
	end
	return frameFor(target, distance), distance
end

function Camera.goal(): CFrame?
	return goal
end

local function refit()
	if State.phase() == "hub" then
		if World.plaza() then
			local width, depth = World.plazaSize()
			local cf, distance =
				Camera.fit(width, depth, Local.viewport(), MARGIN_PLAZA, PLAZA_BACK)
			goal = cf
			goalDistance = distance
		end
		return
	end
	if not World.kitchen() then
		return
	end
	local width, depth = World.size()
	local margins = if State.phase() == "lobby" then MARGIN_LOBBY else MARGIN_PLAY
	local cf, distance = Camera.fit(width, depth, Local.viewport(), margins)
	goal = cf
	goalDistance = distance
end

function Camera.init()
	World.KitchenChanged:Connect(refit)
	World.PlazaChanged:Connect(refit)
	State.Changed:Connect(function(name)
		if name == "Phase" then
			refit()
		end
	end)
end

-- A small, short shake: something heavy landed nearby.
local shakeAt = -math.huge
function Camera.shake()
	shakeAt = os.clock()
end

local function shakeOffset(): CFrame
	local age = os.clock() - shakeAt
	if age > 0.3 then
		return CFrame.identity
	end
	local strength = 0.35 * (1 - age / 0.3)
	return CFrame.new(math.sin(age * 90) * strength, math.cos(age * 77) * strength * 0.6, 0)
end

function Camera.start()
	Local.onViewport(function()
		refit()
	end)

	if RunService:IsClient() then
		-- Soft focus beyond the kitchen sells the miniature look (high graphics only).
		local effect = Instance.new("DepthOfFieldEffect")
		effect.Name = "OrderUpFocus"
		effect.NearIntensity = 0
		effect.FarIntensity = 0.35
		effect.InFocusRadius = 45
		effect.FocusDistance = goalDistance
		effect.Parent = Lighting
		blur = effect
	end

	Local.Frame:Connect(function(dt: number)
		local wanted = goal
		if not wanted then
			return
		end
		local camera = Local.camera()
		if State.phase() == "hub" then
			-- The plaza is walked like any Roblox place: the ordinary camera, behind the
			-- chef, turned and zoomed by the player. (The framed view above is still worked
			-- out - pictures of the plaza and the tests use it.)
			local player = Players.LocalPlayer
			local character = player and player.Character
			local humanoid = character and character:FindFirstChildOfClass("Humanoid")
			if camera.CameraType ~= Enum.CameraType.Custom then
				camera.CameraType = Enum.CameraType.Custom
				camera.FieldOfView = 70
				if player then
					player.CameraMinZoomDistance = PLAZA_ZOOM.Min
					player.CameraMaxZoomDistance = PLAZA_ZOOM.Max
				end
			end
			if humanoid and camera.CameraSubject ~= humanoid then
				camera.CameraSubject = humanoid
			end
			current = nil -- a kitchen's view starts fresh, without a sweep in from here
			return
		end
		local now = current
		if not now then
			now = wanted
		else
			now = now:Lerp(wanted, 1 - math.exp(-7 * dt))
		end
		current = now
		camera.CameraType = Enum.CameraType.Scriptable
		camera.FieldOfView = FOV
		-- a leaning deck rolls the whole picture with it
		camera.CFrame = now * CFrame.Angles(0, 0, Twist.roll()) * shakeOffset()
		if blur then
			blur.FocusDistance = goalDistance
		end
	end)
end

return Camera
