--!strict
-- Every chef is a classic R6 body (Head, Torso, two arms, two legs) in their own avatar's
-- colours, clothes and accessories, whatever the experience's avatar setting says.
--
-- That setting cannot be trusted from here: it lives in Roblox's game settings, and the
-- copy in the place file (StarterPlayer.GameSettingsAvatar, which default.project.json
-- sets to R6) is a hidden property the engine does not promise to honour. So the server
-- spawns bodies itself:
--
--   1. Players.CharacterAutoLoads is off; Chefs calls Rig.spawn() on join and after death.
--   2. An R6 body is built once and kept as StarterPlayer.StarterCharacter, the documented
--      "use this model for every player" override. LoadCharacterAsync() then clones it,
--      and the engine still does everything it normally does for a spawn: RespawnLocation
--      and spawn pads, the Animate and Health scripts, StarterCharacterScripts, sounds.
--   3. A StarterCharacter does not wear the player's avatar, so Rig.wear() fetches their
--      HumanoidDescription and applies it to the R6 body.
--   4. If a spawn still does not produce an R6 body, one is built for that player with
--      CreateHumanoidModelFromDescriptionAsync(description, R6) and handed to them.
--
-- Avatar look-ups are web calls and can fail. Nothing here depends on them for the rig
-- itself: with no answer the body is a plain R6 in chef's whites, built by hand if need be.

local Players = game:GetService("Players")
local StarterPlayer = game:GetService("StarterPlayer")
local Workspace = game:GetService("Workspace")

local Rig = {}

local TEMPLATE_NAME = "StarterCharacter"
local TEMPLATE_TRIES = 3
local DESCRIBE_TRIES = 3
local WORLD_WAIT = 5 -- seconds to wait for a new body to reach the Workspace

local SKIN = Color3.fromRGB(234, 184, 146)
local WHITES = Color3.fromRGB(244, 244, 240)
local TROUSERS = Color3.fromRGB(58, 62, 74)

local template: Model? = nil
local building = false
local spawning: { [Player]: boolean } = {}
-- false: looked up and not available
local descriptions: { [Player]: HumanoidDescription | false } = {}

-- Calls the first of `names` that this engine version has. Roblox is renaming its yielding
-- methods to ...Async and deprecating the old names; this works on either side of that.
local function call(target: Instance, names: { string }, ...: any): (boolean, any)
	for _, name in names do
		local found, method = pcall(function(): any
			return (target :: any)[name]
		end)
		if found and typeof(method) == "function" then
			return pcall(method, target, ...)
		end
	end
	return false, `no {names[1]} on {target.ClassName}`
end

function Rig.isR6(model: Instance?): boolean
	if not model or not model:IsA("Model") then
		return false
	end
	local humanoid = model:FindFirstChildOfClass("Humanoid")
	return humanoid ~= nil
		and humanoid.RigType == Enum.HumanoidRigType.R6
		and model:FindFirstChild("Torso") ~= nil
		and model:FindFirstChild("Head") ~= nil
		and model:FindFirstChild("HumanoidRootPart") ~= nil
end

-- What a chef looks like when their own avatar cannot be fetched: chef's whites.
local function plainDescription(): HumanoidDescription
	local description = Instance.new("HumanoidDescription")
	description.HeadColor = SKIN
	description.LeftArmColor = SKIN
	description.RightArmColor = SKIN
	description.TorsoColor = WHITES
	description.LeftLegColor = TROUSERS
	description.RightLegColor = TROUSERS
	return description
end

local function limb(model: Model, name: string, size: Vector3, color: Color3): Part
	local part = Instance.new("Part")
	part.Name = name
	part.Size = size
	part.Color = color
	part.TopSurface = Enum.SurfaceType.Smooth
	part.BottomSurface = Enum.SurfaceType.Smooth
	part.CanCollide = false
	part.Parent = model
	return part
end

local function joint(name: string, part0: BasePart, part1: BasePart, c0: CFrame, c1: CFrame)
	local motor = Instance.new("Motor6D")
	motor.Name = name
	motor.Part0 = part0
	motor.Part1 = part1
	motor.C0 = c0
	motor.C1 = c1
	motor.Parent = part0
end

-- The classic R6 body, part by part, with the standard joint names and frames (the ones
-- the default R6 Animate script and Chefs.setPose expect). Only used when Roblox cannot
-- build one for us.
function Rig.plain(): Model
	local model = Instance.new("Model")
	local root = limb(model, "HumanoidRootPart", Vector3.new(2, 2, 1), WHITES)
	root.Transparency = 1
	local torso = limb(model, "Torso", Vector3.new(2, 2, 1), WHITES)
	local head = limb(model, "Head", Vector3.new(2, 1, 1), SKIN)
	local rightArm = limb(model, "Right Arm", Vector3.new(1, 2, 1), SKIN)
	local leftArm = limb(model, "Left Arm", Vector3.new(1, 2, 1), SKIN)
	local rightLeg = limb(model, "Right Leg", Vector3.new(1, 2, 1), TROUSERS)
	local leftLeg = limb(model, "Left Leg", Vector3.new(1, 2, 1), TROUSERS)
	torso.CanCollide = true
	head.CanCollide = true

	local mesh = Instance.new("SpecialMesh")
	mesh.MeshType = Enum.MeshType.Head
	mesh.Scale = Vector3.new(1.25, 1.25, 1.25)
	mesh.Parent = head

	local right = CFrame.Angles(0, math.pi / 2, 0)
	local left = CFrame.Angles(0, -math.pi / 2, 0)
	local up = CFrame.new(0, 0, 0, -1, 0, 0, 0, 0, 1, 0, 1, 0)
	joint("RootJoint", root, torso, up, up)
	joint("Neck", torso, head, CFrame.new(0, 1, 0) * up, CFrame.new(0, -0.5, 0) * up)
	joint(
		"Right Shoulder",
		torso,
		rightArm,
		CFrame.new(1, 0.5, 0) * right,
		CFrame.new(-0.5, 0.5, 0) * right
	)
	joint(
		"Left Shoulder",
		torso,
		leftArm,
		CFrame.new(-1, 0.5, 0) * left,
		CFrame.new(0.5, 0.5, 0) * left
	)
	joint("Right Hip", torso, rightLeg, CFrame.new(1, -1, 0) * right, CFrame.new(0.5, 1, 0) * right)
	joint("Left Hip", torso, leftLeg, CFrame.new(-1, -1, 0) * left, CFrame.new(-0.5, 1, 0) * left)

	local humanoid = Instance.new("Humanoid")
	humanoid.RigType = Enum.HumanoidRigType.R6
	humanoid.HipHeight = 0
	humanoid.Parent = model
	model.PrimaryPart = root
	return model
end

-- An R6 body wearing `description`: Roblox's own if it can be had, hand-built otherwise.
function Rig.build(description: HumanoidDescription?, tries: number?): (Model, boolean)
	for attempt = 1, tries or 1 do
		local ok, model = call(
			Players,
			{ "CreateHumanoidModelFromDescriptionAsync", "CreateHumanoidModelFromDescription" },
			description or plainDescription(),
			Enum.HumanoidRigType.R6
		)
		if ok and Rig.isR6(model) then
			local root = model:FindFirstChild("HumanoidRootPart")
			if root and root:IsA("BasePart") then
				-- PivotTo() should move the feet, not the head
				model.PrimaryPart = root
			end
			return model, true
		end
		warn(`[Rig] could not build an R6 body (try {attempt}): {model}`)
		if attempt < (tries or 1) then
			task.wait(attempt)
		end
	end
	return Rig.plain(), false
end

-- The body every spawn is cloned from. Yields the first time; safe to call from anywhere.
function Rig.template(): Model
	while building do
		task.wait()
	end
	local ready = template
	if ready and ready.Parent == StarterPlayer then
		return ready
	end
	building = true
	local model = Rig.build(nil, TEMPLATE_TRIES)
	for _, child in StarterPlayer:GetChildren() do
		if child.Name == TEMPLATE_NAME then
			child:Destroy()
		end
	end
	model.Name = TEMPLATE_NAME
	model.Parent = StarterPlayer
	template = model
	building = false
	return model
end

-- Takes over spawning from the engine. Call once, before any player has a body.
function Rig.prepare()
	Players.CharacterAutoLoads = false
	-- the avatar is put on by Rig.wear(); the engine doing it too would double it up
	StarterPlayer.LoadCharacterAppearance = false
	task.spawn(Rig.template)
end

-- The player's own avatar, or nil when Roblox will not say. Yields; remembered per player.
function Rig.describe(player: Player): HumanoidDescription?
	local known = descriptions[player]
	if known ~= nil then
		return known or nil
	end
	local found: HumanoidDescription? = nil
	if player.UserId > 0 then -- Studio's test players have no avatar to fetch
		for attempt = 1, DESCRIBE_TRIES do
			local ok, description = call(
				Players,
				{ "GetHumanoidDescriptionFromUserIdAsync", "GetHumanoidDescriptionFromUserId" },
				player.UserId
			)
			if
				ok
				and typeof(description) == "Instance"
				and description:IsA("HumanoidDescription")
			then
				found = description
				break
			end
			warn(`[Rig] no avatar for {player.Name} (try {attempt}): {description}`)
			if player.Parent ~= Players then
				return nil
			end
			task.wait(attempt)
		end
	end
	if found then
		-- avatar animation packs are made for R15 bodies; an R6 keeps its own
		found.ClimbAnimation = 0
		found.FallAnimation = 0
		found.IdleAnimation = 0
		found.JumpAnimation = 0
		found.RunAnimation = 0
		found.SwimAnimation = 0
		found.WalkAnimation = 0
	end
	if player.Parent == Players then
		descriptions[player] = found or false
	end
	return found
end

function Rig.forget(player: Player)
	descriptions[player] = nil
	spawning[player] = nil
end

-- Where a body that the engine did not place should stand.
local function spawnPoint(player: Player): CFrame
	local pad: SpawnLocation? = player.RespawnLocation
	if not (pad and pad:IsDescendantOf(Workspace)) then
		pad = Workspace:FindFirstChildWhichIsA("SpawnLocation", true)
	end
	if pad then
		return pad.CFrame * CFrame.new(0, pad.Size.Y / 2 + 3, 0)
	end
	return CFrame.new(0, 6, 0)
end

-- Last resort: build this player's R6 body here and hand it to them.
local function assign(player: Player): Model?
	local description = Rig.describe(player)
	local model, official = Rig.build(description, 2)
	if player.Parent ~= Players then
		model:Destroy()
		return nil
	end
	if description and official then
		model:SetAttribute("Worn", true)
	end
	model.Name = player.Name
	model:PivotTo(spawnPoint(player))
	local old = player.Character
	player.Character = model
	if old then
		old:Destroy()
	end
	model.Parent = Workspace
	return model
end

-- Gives the player a fresh R6 body, replacing any they have. Yields. Returns nil if the
-- player left, or is already being given one.
function Rig.spawn(player: Player): Model?
	if spawning[player] or player.Parent ~= Players then
		return nil
	end
	spawning[player] = true
	Rig.template()
	local ok, problem = call(player, { "LoadCharacterAsync", "LoadCharacter" })
	local character: Model? = player.Character
	if player.Parent ~= Players then
		spawning[player] = nil
		return nil
	end
	if not (ok and character and Rig.isR6(character)) then
		warn(`[Rig] {player.Name} did not spawn as R6 ({if ok then "wrong rig" else problem})`)
		local built, body = pcall(assign, player)
		if not built then
			warn(`[Rig] could not hand {player.Name} a body: {body}`)
		end
		character = if built then body else nil
	end
	spawning[player] = nil
	return character
end

-- Puts the player's own avatar on their R6 body. Yields; returns whether it is on.
function Rig.wear(player: Player, character: Model): boolean
	if character:GetAttribute("Worn") == true then
		return true
	end
	local description = Rig.describe(player)
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	if not description or not humanoid then
		return false
	end
	-- a description can only be applied to a body that is in the world
	local waited = 0
	while not character:IsDescendantOf(Workspace) and waited < WORLD_WAIT do
		waited += task.wait()
	end
	if player.Character ~= character or not character:IsDescendantOf(Workspace) then
		return false
	end
	local ok, problem =
		call(humanoid, { "ApplyDescriptionAsync", "ApplyDescription" }, description:Clone())
	if not ok then
		warn(`[Rig] could not dress {player.Name} in their avatar: {problem}`)
		return false
	end
	character:SetAttribute("Worn", true)
	return true
end

return Rig
