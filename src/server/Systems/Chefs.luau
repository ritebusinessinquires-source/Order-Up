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

Chefs.CharacterReady = Signal.new() :: Signal.Signal<Player, Model>
Chefs.Joined = Signal.new() :: Signal.Signal<Player>
Chefs.Left = Signal.new() :: Signal.Signal<Player>

local seats: { [Player]: number } = {}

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

function Chefs.count(): number
	return #Players:GetPlayers()
end

local function weldTo(anchor: BasePart, part: BasePart)
	part.Anchored = false
	local weld = Instance.new("WeldConstraint")
	weld.Part0 = anchor
	weld.Part1 = part
	weld.Parent = part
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
	local hat = Kit.mesh(
		outfit,
		"ChefHat",
		Vector3.new(1.75, 1.5, 1.75),
		top * CFrame.new(0, 0.55, 0),
		Palette.ui.white
	)
	local band =
		Kit.mesh(outfit, "Torus", Vector3.new(1.66, 0.3, 1.66), top * CFrame.new(0, 0.02, 0), color)
	weldTo(head, hat)
	weldTo(head, band)

	-- A coloured ring on the floor so each chef can find themselves from above.
	local drop = humanoid.HipHeight + hrp.Size.Y / 2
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
		end
	end)
end

export type Pose = "idle" | "carry" | "work"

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
	Chefs.Joined:Fire(player)
	if player.Character then
		setupCharacter(player, player.Character)
	end
end

function Chefs.init()
	Players.PlayerAdded:Connect(onPlayer)
	Players.PlayerRemoving:Connect(function(player)
		Chefs.Left:Fire(player)
		seats[player] = nil
	end)
end

function Chefs.start()
	for _, player in Players:GetPlayers() do
		if not seats[player] then
			onPlayer(player)
		end
	end
end

return Chefs
