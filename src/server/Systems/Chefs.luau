--!strict
-- Everything about the players' bodies: seat numbers (colour + spawn point), movement
-- settings, the chef hat, and the carrying / working arm poses.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared.Config)
local Palette = require(Shared.Palette)
local Signal = require(Shared.Util.Signal)
local Kit = require(script.Parent.Parent.World.Kit)

local Chefs = {}

export type Pose = "idle" | "carry" | "work"

Chefs.CharacterReady = Signal.new() :: Signal.Signal<Player, Model>
-- The chef's current body is about to go (died, reset, fell out of the kitchen).
Chefs.CharacterGone = Signal.new() :: Signal.Signal<Player>
Chefs.Joined = Signal.new() :: Signal.Signal<Player>
Chefs.Left = Signal.new() :: Signal.Signal<Player>

local VIP_GOLD = Color3.fromRGB(255, 200, 64)

local FALL_Y = -25 -- kitchens sit at y = 0: anyone this far down has left the floor
local FALL_CHECK = 0.25

local seats: { [Player]: number } = {}
local poses: { [Player]: Pose } = {}
local respawning: { [Player]: boolean } = {}

local function claimSeat(player: Player): number
	local taken: { [number]: boolean } = {}
	for _, seat in seats do
		taken[seat] = true
	end
	local seat = 1
	while taken[seat] do
		seat += 1
	end
	seats[player] = seat
	player:SetAttribute("Seat", seat)
	return seat
end

function Chefs.seatOf(player: Player): number
	return seats[player] or 1
end

function Chefs.colorOf(player: Player): Color3
	local colors = Palette.chefs
	return colors[(Chefs.seatOf(player) - 1) % #colors + 1]
end

-- Chefs currently in the game. A leaving player is off this list by the time Chefs.Left
-- fires, which Players:GetPlayers() does not promise.
function Chefs.list(): { Player }
	local list: { Player } = {}
	for player in seats do
		table.insert(list, player)
	end
	table.sort(list, function(a, b)
		return seats[a] < seats[b]
	end)
	return list
end

function Chefs.count(): number
	local count = 0
	for _ in seats do
		count += 1
	end
	return count
end

local function weldTo(anchor: BasePart, part: BasePart)
	part.Anchored = false
	local weld = Instance.new("WeldConstraint")
	weld.Part0 = anchor
	weld.Part1 = part
	weld.Parent = part
end

-- A slow drift of sparkles off a VIP's golden hat.
local function sparkle(hat: BasePart)
	local emitter = Instance.new("ParticleEmitter")
	emitter.Name = "Sparkle"
	emitter.Texture = "rbxasset://textures/particles/sparkles_main.dds"
	emitter.Color = ColorSequence.new(Color3.fromRGB(255, 244, 196), VIP_GOLD)
	emitter.LightEmission = 0.7
	emitter.Size = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0),
		NumberSequenceKeypoint.new(0.25, 0.42),
		NumberSequenceKeypoint.new(1, 0),
	})
	emitter.Lifetime = NumberRange.new(0.7, 1.1)
	emitter.Rate = 4
	emitter.Speed = NumberRange.new(0.6, 1.4)
	emitter.SpreadAngle = Vector2.new(180, 180)
	emitter.Rotation = NumberRange.new(0, 360)
	emitter.RotSpeed = NumberRange.new(-60, 60)
	emitter.LockedToPart = false
	emitter.Parent = hat
end

local function dress(player: Player, character: Model)
	local head = character:FindFirstChild("Head")
	local hrp = character:FindFirstChild("HumanoidRootPart")
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	if not (head and head:IsA("BasePart") and hrp and hrp:IsA("BasePart") and humanoid) then
		return
	end
	local color = Chefs.colorOf(player)

	-- Real hats would poke through the toque; hair and everything else stays.
	for _, child in character:GetChildren() do
		if child:IsA("Accessory") and child.AccessoryType == Enum.AccessoryType.Hat then
			child:Destroy()
		end
	end

	local outfit = Instance.new("Model")
	outfit.Name = "ChefOutfit"

	local top = head.CFrame * CFrame.new(0, head.Size.Y / 2, 0)
	local vip = player:GetAttribute("Vip") == true
	local hat = Kit.mesh(
		outfit,
		"ChefHat",
		Vector3.new(1.75, 1.5, 1.75),
		top * CFrame.new(0, 0.55, 0),
		if vip then VIP_GOLD else Palette.ui.white
	)
	if vip then
		sparkle(hat)
	end
	local band =
		Kit.mesh(outfit, "Torus", Vector3.new(1.66, 0.3, 1.66), top * CFrame.new(0, 0.02, 0), color)
	weldTo(head, hat)
	weldTo(head, band)

	-- A coloured ring on the floor so each chef can find themselves from above.
	-- R6 bodies report a hip height of 0: their legs are 2 studs
	local legs = if humanoid.RigType == Enum.HumanoidRigType.R6 then 2 else humanoid.HipHeight
	local drop = legs + hrp.Size.Y / 2
	local ring = Kit.mesh(
		outfit,
		"Torus",
		Vector3.new(3.3, 0.22, 3.3),
		hrp.CFrame * CFrame.new(0, -drop + 0.16, 0),
		color,
		{ shadow = false, name = "SeatRing" }
	)
	weldTo(hrp, ring)

	outfit.Parent = character
end

local function setupCharacter(player: Player, character: Model)
	local humanoid = character:WaitForChild("Humanoid", 10)
	if not humanoid or not humanoid:IsA("Humanoid") then
		return
	end
	humanoid.WalkSpeed = Config.WALK_SPEED
	humanoid.UseJumpPower = true
	humanoid.JumpPower = 0
	humanoid:SetStateEnabled(Enum.HumanoidStateType.Jumping, false)
	humanoid:SetStateEnabled(Enum.HumanoidStateType.Climbing, false)
	humanoid.DisplayDistanceType = Enum.HumanoidDisplayDistanceType.None

	humanoid.Died:Once(function()
		if player.Character == character then
			Chefs.CharacterGone:Fire(player)
		end
	end)
	respawning[player] = nil

	Chefs.CharacterReady:Fire(player, character)

	-- Body parts are swapped while the avatar loads, so dress the chef afterwards.
	task.spawn(function()
		if not player:HasAppearanceLoaded() then
			local done = false
			local connection = player.CharacterAppearanceLoaded:Once(function()
				done = true
			end)
			local waited = 0
			while not done and waited < 6 do
				waited += task.wait(0.1)
			end
			connection:Disconnect()
		end
		if character.Parent and player.Character == character then
			dress(player, character)
			-- the avatar's own limbs replaced the ones the pose was applied to
			Chefs.setPose(player, poses[player] or "idle")
		end
	end)
end

-- Dresses a chef again, after something about their outfit changed (a VIP pass). Before
-- the first dressing there is nothing to redo: that one will see the change itself.
function Chefs.redress(player: Player)
	local character = player.Character
	local outfit = character and character:FindFirstChild("ChefOutfit")
	if character and outfit then
		outfit:Destroy()
		dress(player, character)
	end
end

-- Shoulder angles (degrees): pitch forward, then roll inwards.
local POSES: { [Pose]: { pitch: number, inward: number } } = {
	idle = { pitch = 0, inward = 0 },
	carry = { pitch = 76, inward = 14 },
	work = { pitch = 74, inward = 26 },
}

-- Rotates a shoulder away from its rest pose. Older rigs join limbs with Motor6Ds, whose
-- C0 can be written; newer ones use AnimationConstraints, where C0 is read-only and follows
-- the torso-side attachment instead.
local function aimShoulder(joint: Instance, offset: CFrame)
	local target: Instance? = nil
	local property = "C0"
	if joint:IsA("Motor6D") then
		target = joint
	elseif joint:IsA("AnimationConstraint") then
		target = joint.Attachment0
		property = "CFrame"
	end
	if not target then
		return
	end
	local rest = target:GetAttribute("Rest")
	if typeof(rest) ~= "CFrame" then
		rest = (target :: any)[property]
		target:SetAttribute("Rest", rest)
	end
	(target :: any)[property] = (rest :: CFrame) * offset
end

-- Arms forward while carrying, hands down on the board while chopping or washing.
-- Animations play on top of this, so the walk cycle still reads.
function Chefs.setPose(player: Player, pose: Pose)
	poses[player] = pose
	local character = player.Character
	if not character then
		return
	end
	local angles = POSES[pose]
	for _, side in { "Right", "Left" } do
		local upperArm = character:FindFirstChild(side .. "UpperArm")
		local joint = upperArm and upperArm:FindFirstChild(side .. "Shoulder")
		if joint then
			local inward = if side == "Right" then -angles.inward else angles.inward
			aimShoulder(joint, CFrame.Angles(math.rad(angles.pitch), 0, math.rad(inward)))
		end
	end
end

local function onPlayer(player: Player)
	claimSeat(player)
	player.CharacterAdded:Connect(function(character)
		setupCharacter(player, character)
	end)
	player.CharacterRemoving:Connect(function()
		Chefs.CharacterGone:Fire(player)
	end)
	Chefs.Joined:Fire(player)
	if player.Character then
		setupCharacter(player, player.Character)
	end
end

function Chefs.init()
	Players.PlayerAdded:Connect(onPlayer)
	Players.PlayerRemoving:Connect(function(player)
		if not seats[player] then
			return
		end
		Chefs.CharacterGone:Fire(player)
		seats[player] = nil
		poses[player] = nil
		respawning[player] = nil
		Chefs.Left:Fire(player)
	end)
end

-- Nothing in a kitchen should let a chef leave the floor, but if one does (flung, pushed
-- through a wall) bring them straight back instead of letting them fall for seconds.
local function rescueFallen()
	for player in seats do
		local character = player.Character
		local hrp = character and character:FindFirstChild("HumanoidRootPart")
		if hrp and hrp:IsA("BasePart") and hrp.Position.Y < FALL_Y and not respawning[player] then
			respawning[player] = true
			Chefs.CharacterGone:Fire(player)
			task.spawn(function()
				local ok, problem = pcall(player.LoadCharacter, player)
				if not ok then
					warn(`[Chefs] could not respawn {player.Name}: {problem}`)
					respawning[player] = nil
				end
			end)
		end
	end
end

function Chefs.start()
	for _, player in Players:GetPlayers() do
		if not seats[player] then
			onPlayer(player)
		end
	end
	task.spawn(function()
		while true do
			task.wait(FALL_CHECK)
			rescueFallen()
		end
	end)
end

return Chefs
