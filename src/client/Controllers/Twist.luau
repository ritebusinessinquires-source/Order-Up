--!strict
-- The local half of a kitchen's twist: what it is doing right now (for the HUD and the
-- camera) and what it does to this chef's footing. Food sliding, bridges lifting and
-- lights going out are the server's business. A chef's own movement is simulated on
-- their client, so sliding on ice and being pushed along a leaning deck happen here.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared.Config)
local Levels = require(Shared.Levels)
local Types = require(Shared.Types)

local Local = require(script.Parent.Parent.Local)
local State = require(script.Parent.Parent.State)
local World = require(script.Parent.World)

local Twist = {}

export type Status = {
	name: string,
	hint: string,
	line: string, -- what it is doing in this phase
	left: number?, -- seconds until the phase ends, for twists that keep time
}

local CALM: Types.TwistState = table.freeze({
	tilt = 0,
	dark = false,
	bridgeOpen = true,
	reversed = false,
	openGroup = 0,
	openCrates = 0,
	water = true,
	heat = 1,
	lids = false,
	openGate = 0,
	warning = false,
})

local roll = 0 -- radians the camera is rolled by, eased towards the deck's lean
local feet = Vector3.zero -- where the chef's legs are taking them (ice lags the stick)
local controls: any = nil

-- The twist of the kitchen on screen, once the kitchen the server built matches the
-- level the round says it is (they can differ for a moment while one is swapped in).
local function definition(): Types.TwistDef?
	local twist = State.level().twist
	if twist and World.twist().kind == twist.kind then
		return twist
	end
	return nil
end

function Twist.kind(): string
	local twist = definition()
	return if twist then twist.kind else ""
end

-- What the twist means for the kitchen at this moment. Calm while the kitchen is frozen.
function Twist.state(): Types.TwistState
	if not definition() or not World.active() then
		return CALM
	end
	return Levels.twistState(State.level(), World.twist().phase)
end

-- What to tell the chef about it, or nil in a kitchen without a twist.
function Twist.status(): Status?
	local twist = definition()
	if not twist then
		return nil
	end
	local published = World.twist()
	local left: number? = nil
	if twist.phases and #twist.phases > 0 and World.active() then
		left = math.max(0, published.endsAt - State.now())
	end
	return {
		name = twist.name,
		hint = twist.hint,
		line = twist.status[published.phase] or twist.status[1] or "",
		left = left,
	}
end

-- Are this chef's controls back to front (the Rubber Chicken)?
function Twist.flipped(): boolean
	local untilTime = Local.attributes():GetAttribute("FlippedUntil")
	return typeof(untilTime) == "number" and untilTime > State.now()
end

-- Radians to roll the camera by so the picture leans with the deck.
function Twist.roll(): number
	return roll
end

-- On ice the legs only gradually come round to where the stick points.
function Twist.glide(current: Vector3, wanted: Vector3, dt: number): Vector3
	return current:Lerp(wanted, 1 - math.exp(-Config.ICE_GRIP * dt))
end

-- Where the chef's legs should take them this frame, given where the stick points
-- (a flat vector no longer than 1). Nil means the twist leaves walking alone.
function Twist.steer(stick: Vector3, kind: string, state: Types.TwistState, dt: number): Vector3?
	if kind == "ice" then
		feet = Twist.glide(feet, stick, dt)
		if stick.Magnitude < 0.01 and feet.Magnitude < 0.04 then
			feet = Vector3.zero
		end
		return feet
	end
	feet = stick
	if kind == "tilt" and state.tilt ~= 0 then
		local pushed = stick + Vector3.new(state.tilt * Config.TILT_DRIFT, 0, 0)
		return if pushed.Magnitude > 1 then pushed.Unit else pushed
	end
	return nil
end

-- The stock control module already reads the stick for every kind of device.
local function stockControls(): any
	local player = Players.LocalPlayer
	local scripts = player and player:FindFirstChild("PlayerScripts")
	local module = scripts and scripts:FindFirstChild("PlayerModule")
	if not module or not module:IsA("ModuleScript") then
		return nil
	end
	local ok, result = pcall(function()
		return (require :: any)(module):GetControls()
	end)
	return if ok then result else nil
end

function Twist.start()
	Local.Frame:Connect(function(dt: number)
		local goal = math.rad(Config.TILT_ROLL) * Twist.state().tilt
		roll += (goal - roll) * (1 - math.exp(-3 * dt))
		if math.abs(roll) < 0.0005 and goal == 0 then
			roll = 0
		end
	end)

	if not RunService:IsClient() or Local.isTest() then
		return
	end
	-- Runs straight after the stock controls have told the humanoid where to go, and
	-- overrules them while the floor is slippery or leaning. The camera never turns, so
	-- the stick maps straight onto the floor: right is +X, down the screen is +Z.
	RunService:BindToRenderStep("OrderUpFooting", Enum.RenderPriority.Input.Value + 1, function(dt)
		local kind = Twist.kind()
		local flipped = Twist.flipped()
		if not World.active() or (kind ~= "ice" and kind ~= "tilt" and not flipped) then
			feet = Vector3.zero
			return
		end
		if not controls then
			controls = stockControls()
		end
		local player = Players.LocalPlayer
		if not controls or not player then
			return
		end
		local ok, raw = pcall(function(): Vector3
			return controls:GetMoveVector()
		end)
		if not ok or typeof(raw) ~= "Vector3" then
			return
		end
		local stick = Vector3.new(raw.X, 0, raw.Z)
		if stick.Magnitude > 1 then
			stick = stick.Unit
		end
		if flipped then
			stick = -stick -- somebody squeezed the rubber chicken
		end
		local move = Twist.steer(stick, kind, Twist.state(), dt) or (if flipped then stick else nil)
		if move then
			player:Move(move, false)
		end
	end)
end

function Twist._debug()
	return {
		reset = function()
			feet = Vector3.zero
			roll = 0
		end,
	}
end

return Twist
