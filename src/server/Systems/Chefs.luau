--!strict
-- Everything about the players' bodies: seat numbers (colour + spawn point), spawning
-- (always a classic R6 body, see World/Rig), movement settings, the chef hat, and the
-- carrying / working arm poses.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared.Config)
local Palette = require(Shared.Palette)
local Signal = require(Shared.Util.Signal)
local Mode = require(script.Parent.Parent.Mode)
local Hats = require(script.Parent.Parent.World.Hats)
local Kit = require(script.Parent.Parent.World.Kit)
local Rig = require(script.Parent.Parent.World.Rig)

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
local SPAWN_TRIES = 4
local BODILESS_LIMIT = 4 -- seconds past the respawn time before a body is forced

local seats: { [Player]: number } = {}
local poses: { [Player]: Pose } = {}
local respawning: { [Player]: boolean } = {}
local bodiless: { [Player]: number } = {}

-- A party's chefs in the order they stood in their queue, once that is known: the
-- first is seat 1 (red), the second seat 2 (green), and so on.
local lineUp: { number } = {}

local function claimSeat(player: Player): number
	local taken: { [number]: boolean } = {}
	for _, seat in seats do
		taken[seat] = true
	end
	local wanted = table.find(lineUp, player.UserId)
	local seat = if wanted and not taken[wanted] then wanted else 1
	while taken[seat] do
		seat += 1
	end
	seats[player] = seat
	player:SetAttribute("Seat", seat)
	return seat
end

-- Seats the chefs who are here by their place in `order` (user ids), and whoever joins
-- later by theirs. Chefs not in it keep a seat after everyone who is. Their colours, and
-- so their hats, follow.
function Chefs.lineUp(order: { number })
	lineUp = table.clone(order)
	local here = Chefs.list() -- (by the seats they have now)
	local placed: { [Player]: number } = {}
	local taken: { [number]: boolean } = {}
	for _, player in here do
		local wanted = table.find(lineUp, player.UserId)
		if wanted and not taken[wanted] then
			placed[player] = wanted
			taken[wanted] = true
		end
	end
	local nextFree = 1
	for _, player in here do
		if not placed[player] then
			while taken[nextFree] do
				nextFree += 1
			end
			placed[player] = nextFree
			taken[nextFree] = true
		end
	end
	for player, seat in placed do
		if seats[player] ~= seat then
			seats[player] = seat
			player:SetAttribute("Seat", seat)
			Chefs.redress(player)
		end
	end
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

-- In a kitchen every hat is the colour of the chef under it, so four chefs can be told
-- apart at a glance from above. In the plaza hats keep their own colours: that is where
-- they are shown off, and there are more chefs there than colours.
local function tinted(): boolean
	return Mode.get() == "party"
end

local function dressBody(character: Model, color: Color3, hatId: any, vip: boolean)
	local head = character:FindFirstChild("Head")
	local hrp = character:FindFirstChild("HumanoidRootPart")
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	if not (head and head:IsA("BasePart") and hrp and hrp:IsA("BasePart") and humanoid) then
		return
	end
	-- Real hats would poke through the toque; hair and everything else stays.
	for _, child in character:GetChildren() do
		if child:IsA("Accessory") and child.AccessoryType == Enum.AccessoryType.Hat then
			child:Destroy()
		end
	end

	local outfit = Instance.new("Model")
	outfit.Name = "ChefOutfit"

	-- A classic R6 head is a 2 x 1 x 1 block drawn through a mesh scaled up by a quarter,
	-- so it is taller than its part. A catalogue head on an R6 body is the same block
	-- drawn through a file mesh made to the same outline, whatever its scale says.
	local crown = head.Size.Y / 2
	local headMesh = head:FindFirstChildOfClass("SpecialMesh")
	if headMesh and headMesh.MeshType == Enum.MeshType.Head then
		crown *= headMesh.Scale.Y
	elseif headMesh and head.Size.Y <= 1.05 then
		crown *= 1.25
	end
	local top = head.CFrame * CFrame.new(0, crown, 0)
	-- The hat they have on (the `Hat` attribute follows their wallet: see Systems/Perks).
	-- A VIP's plain toque is golden, and whatever a VIP wears sparkles.
	local tint = if tinted() then color else nil
	local hat = Hats.build(outfit, top, hatId, vip, tint)
	if vip then
		sparkle(hat[1])
	end
	for _, part in hat do
		part:SetAttribute("HatPart", true) -- (the plaza's try-on hides these on one screen)
		weldTo(head, part)
	end
	outfit:SetAttribute("Crown", crown)
	-- the chef's colour, as a trim round the brow of whatever they wear
	local band = Kit.mesh(
		outfit,
		"Torus",
		Vector3.new(1.58, 0.2, 1.58),
		top * CFrame.new(0, -0.18, 0),
		if tint then Palette.shade(color, -0.28) else color,
		{ name = "ColourBand" }
	)
	weldTo(head, band)

	-- A neckerchief in the chef's colour, knotted at the front (an R6 torso faces -Z).
	local torso = character:FindFirstChild("Torso")
	if torso and torso:IsA("BasePart") then
		local neck = torso.CFrame * CFrame.new(0, torso.Size.Y / 2, 0)
		local front = -torso.Size.Z / 2
		local scarf: { BasePart } = {
			Kit.mesh(
				outfit,
				"Torus",
				Vector3.new(1.5, 0.3, 1.16),
				neck * CFrame.new(0, 0.02, 0),
				color,
				{ name = "Kerchief" }
			),
			Kit.ball(
				outfit,
				0.3,
				neck * CFrame.new(0, -0.16, front - 0.08),
				Palette.shade(color, -0.15),
				{ name = "Knot" }
			),
		}
		for _, side in { -1, 1 } do
			table.insert(
				scarf,
				Kit.mesh(
					outfit,
					"Cone",
					Vector3.new(0.4, 0.62, 0.14),
					neck
						* CFrame.new(side * 0.17, -0.44, front - 0.07)
						* CFrame.Angles(0, 0, math.pi + side * math.rad(22)),
					color,
					{ name = "Tail" }
				)
			)
		end
		for _, part in scarf do
			weldTo(torso, part)
		end
	end

	-- A coloured ring on the floor so each chef can find themselves from above.
	-- On an R6 body HipHeight is only an offset (0) on top of the 2 stud legs, so the
	-- floor is leg + half a root part below the root: 3 studs.
	local legs = humanoid.HipHeight
	local leg = character:FindFirstChild("Left Leg")
	if humanoid.RigType == Enum.HumanoidRigType.R6 then
		legs += if leg and leg:IsA("BasePart") then leg.Size.Y else 2
	end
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

local function dress(player: Player, character: Model)
	local vip = player:GetAttribute("Vip") == true
	dressBody(character, Chefs.colorOf(player), player:GetAttribute("Hat"), vip)
end

-- The chef's hat, band and floor ring on a body that belongs to no player (a stand-in).
function Chefs.dressBody(character: Model, color: Color3, hatId: string?)
	dressBody(character, color, hatId, false)
end

local spawnChef: (player: Player) -> ()

local function setupCharacter(player: Player, character: Model)
	local humanoid = character:WaitForChild("Humanoid", 10)
	local hrp = character:WaitForChild("HumanoidRootPart", 10)
	if not humanoid or not humanoid:IsA("Humanoid") then
		return
	end
	if hrp and hrp:IsA("BasePart") then
		-- older R6 models pivot on the head; Kitchen.place() and the plaza move the root
		character.PrimaryPart = hrp
	end
	humanoid.WalkSpeed = Config.WALK_SPEED
	humanoid.UseJumpPower = true
	humanoid.JumpPower = 0
	humanoid:SetStateEnabled(Enum.HumanoidStateType.Jumping, false)
	humanoid:SetStateEnabled(Enum.HumanoidStateType.Climbing, false)
	humanoid.DisplayDistanceType = Enum.HumanoidDisplayDistanceType.None

	-- Players.CharacterAutoLoads is off (the engine's own respawn would not promise an R6
	-- body), so a chef who dies is brought back from here.
	humanoid.Died:Once(function()
		if player.Character == character then
			Chefs.CharacterGone:Fire(player)
			task.delay(Players.RespawnTime, function()
				if player.Character == character then
					spawnChef(player)
				end
			end)
		end
	end)
	bodiless[player] = nil

	Chefs.CharacterReady:Fire(player, character)

	-- Put the pose on straight away, then again once the avatar is on: dressing a body in
	-- its avatar can swap parts and joints.
	Chefs.setPose(player, poses[player] or "idle")
	task.spawn(function()
		Rig.wear(player, character) -- yields; the chef stays in plain whites if it fails
		if character.Parent and player.Character == character then
			dress(player, character)
			Chefs.setPose(player, poses[player] or "idle")
		end
	end)
end

-- Dresses a chef again, after something about their outfit changed (a VIP pass, another
-- hat). Before
-- the first dressing there is nothing to redo: that one will see the change itself.
function Chefs.redress(player: Player)
	local character = player.Character
	local outfit = character and character:FindFirstChild("ChefOutfit")
	if character and outfit then
		outfit:Destroy()
		dress(player, character)
	end
end

-- Arm poses ------------------------------------------------------------------------------
--
-- A pose is a turn of each arm about its shoulder, written in the torso's own axes
-- (+X the chef's right, +Y up, -Z the way they face), so it means the same on any rig:
--
--   turn = Rx(pitch) * Rz(roll)
--
-- An arm at rest hangs along -Y. Rz(roll) tips it sideways first: (0,-1,0) becomes
-- (sin roll, -cos roll, 0), so a positive roll swings the hand towards +X. "Inward" is
-- therefore a negative roll for the right arm and a positive one for the left. Rx(pitch)
-- then lifts it forward: (0,-1,0) becomes (0, -cos pitch, -sin pitch), so 90 degrees
-- points the arm straight ahead and smaller angles leave it sloping down.
--
-- A joint places its limb at  Part1 = Part0 * C0 * Transform * C1^-1  (Transform is the
-- animation). To turn the limb about the shoulder by `turn` in torso space, C0 becomes
--
--   C0' = T(p) * turn * T(p)^-1 * C0  =  C0 * (R0^-1 * turn * R0)
--
-- where p is C0's position (the shoulder) and R0 its rotation. On an R15 body R0 is the
-- identity and this is just C0 * turn. On an R6 body the shoulders are Motor6Ds in the
-- Torso named "Right Shoulder" / "Left Shoulder" whose C0 is turned a quarter about Y:
--
--   Right Shoulder  C0 = (1, 0.5, 0) * Ry(+90)   C1 = (-0.5, 0.5, 0) * Ry(+90)
--   Left Shoulder   C0 = (-1, 0.5, 0) * Ry(-90)  C1 = (0.5, 0.5, 0) * Ry(-90)
--
-- so the torso's X axis is the right joint's +Z and the left joint's -Z: lifting both
-- arms forward by `pitch` comes out as C0 * Rz(+pitch) on the right and C0 * Rz(-pitch)
-- on the left, the familiar mirrored R6 pair, without writing the mirror out by hand.
-- Because the turn sits in front of Transform, the walk animation would still swing the
-- arms around the lifted direction; clients hold them still while carrying (see Arms).
--
-- Sizes on R6 (root and torso centred 3 studs up, shoulders at y = 3.5, an arm reaching
-- 1.5 studs below its shoulder): "carry" at 76 degrees puts the hands 1.46 studs ahead
-- at y = 3.14, 2.2 studs apart, either side of the item welded at y = 3.3 (see
-- CARRY_OFFSET in Kitchen/View). "work" slopes two degrees lower and brings the hands
-- together (1.6 studs apart) over the board; counters are 3.4 high.
local POSES: { [Pose]: { pitch: number, inward: number } } = {
	idle = { pitch = 0, inward = 0 },
	carry = { pitch = 76, inward = 14 },
	work = { pitch = 74, inward = 26 },
}

-- The joint that hangs an arm off the body: under the Torso (with a space in its name)
-- on R6, under the upper arm on R15.
local function shoulderOf(character: Model, side: string): Instance?
	local torso = character:FindFirstChild("Torso")
	local joint = torso and torso:FindFirstChild(side .. " Shoulder")
	if not joint then
		local upperArm = character:FindFirstChild(side .. "UpperArm")
		joint = upperArm and upperArm:FindFirstChild(side .. "Shoulder")
	end
	return joint
end

-- Turns a shoulder away from its rest pose by `turn`, given in torso space. Motor6Ds have
-- a C0 that can be written; bodies with the newer AnimationConstraints follow the
-- torso-side attachment instead, whose CFrame plays the same part.
local function aimShoulder(joint: Instance, turn: CFrame)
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
	local frame = (rest :: CFrame).Rotation
	local aimed = (rest :: CFrame) * (frame:Inverse() * turn * frame);
	(target :: any)[property] = aimed
end

-- Arms forward while carrying, hands down on the board while chopping or washing.
-- Animations play on top of this, so the walk cycle still reads.
function Chefs.poseBody(character: Model, pose: Pose)
	local angles = POSES[pose]
	-- (clients read this to keep a carrying chef's arms from swinging: see Arms)
	character:SetAttribute("Pose", pose)
	for _, side in { "Right", "Left" } do
		local joint = shoulderOf(character, side)
		if joint then
			local inward = if side == "Right" then -angles.inward else angles.inward
			aimShoulder(joint, CFrame.Angles(math.rad(angles.pitch), 0, math.rad(inward)))
		end
	end
end

function Chefs.setPose(player: Player, pose: Pose)
	poses[player] = pose
	local character = player.Character
	if character then
		Chefs.poseBody(character, pose)
	end
end

-- Spawning ---------------------------------------------------------------------------------

-- Gives a chef a new R6 body (first spawn, after dying, after falling out of the world).
-- Yields. CharacterAdded does the rest, through setupCharacter.
function spawnChef(player: Player)
	if respawning[player] or not seats[player] then
		return
	end
	respawning[player] = true
	for attempt = 1, SPAWN_TRIES do
		local ok, body = pcall(Rig.spawn, player)
		if (ok and body) or player.Parent ~= Players then
			break
		end
		warn(`[Chefs] no body for {player.Name} (try {attempt}): {if ok then "none" else body}`)
		task.wait(attempt)
	end
	respawning[player] = nil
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
	local character = player.Character
	if character then
		task.spawn(setupCharacter, player, character)
		if not Rig.isR6(character) then
			task.spawn(spawnChef, player) -- the engine got in first with another rig
		end
	else
		task.spawn(spawnChef, player)
	end
end

function Chefs.init()
	Rig.prepare()
	-- (Studio and tests switch one server between plaza and kitchen: hats follow)
	Mode.Changed:Connect(function()
		for player in seats do
			Chefs.redress(player)
		end
	end)
	Players.PlayerAdded:Connect(onPlayer)
	Players.PlayerRemoving:Connect(function(player)
		if not seats[player] then
			return
		end
		Chefs.CharacterGone:Fire(player)
		seats[player] = nil
		poses[player] = nil
		respawning[player] = nil
		bodiless[player] = nil
		Rig.forget(player)
		Chefs.Left:Fire(player)
	end)
end

-- Nothing in a kitchen should let a chef leave the floor, but if one does (flung, pushed
-- through a wall) bring them straight back instead of letting them fall for seconds. The
-- same pass is the safety net for spawning by hand: a chef left with no living body (it
-- was destroyed, or a respawn failed) gets a new one.
local function rescueFallen()
	for player in seats do
		local character = player.Character
		local hrp = character and character:FindFirstChild("HumanoidRootPart")
		local humanoid = character and character:FindFirstChildOfClass("Humanoid")
		if respawning[player] then
			bodiless[player] = nil
		elseif
			character
			and character.Parent
			and hrp
			and hrp:IsA("BasePart")
			and humanoid
			and humanoid.Health > 0
		then
			bodiless[player] = nil
			if hrp.Position.Y < FALL_Y then
				Chefs.CharacterGone:Fire(player)
				task.spawn(spawnChef, player)
			end
		else
			local gone = (bodiless[player] or 0) + FALL_CHECK
			bodiless[player] = gone
			if gone >= BODILESS_LIMIT + Players.RespawnTime then
				bodiless[player] = nil
				task.spawn(spawnChef, player)
			end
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
