--!strict
-- Picks the station the chef is facing and turns key presses, gamepad buttons and
-- touch buttons into requests. The server decides what a request actually does; this
-- module only works out which station you mean and what the buttons would do there,
-- so the hints can say so.

local ContextActionService = game:GetService("ContextActionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared.Config)
local Items = require(Shared.Items)
local Net = require(Shared.Net)
local Signal = require(Shared.Util.Signal)

local Local = require(script.Parent.Parent.Local)
local State = require(script.Parent.Parent.State)
local HubView = require(script.Parent.Parent.UI.HubView)
local LobbyView = require(script.Parent.Parent.UI.LobbyView)
local TouchView = require(script.Parent.Parent.UI.TouchView)
local Sticker = require(script.Parent.Parent.UI.Sticker)
local Plaza = require(script.Parent.Plaza)
local World = require(script.Parent.World)

local Input = {}

export type Device = "keyboard" | "gamepad" | "touch"

-- What the two action buttons would do at the current target.
export type Prompt = {
	grab: string?, -- "Pick up", "Put down", "Serve", ...
	use: string?, -- "Chop" | "Wash"
	useIcon: string?,
}

Input.TargetChanged = Signal.new() :: Signal.Signal<World.Station?>
Input.DeviceChanged = Signal.new() :: Signal.Signal<Device>
Input.Dashed = Signal.new() :: Signal.Signal<>

local target: World.Station? = nil
local device: Device = "keyboard"
local lastDash = -10
local lastSend = 0
local lastStop = 0
local touch: TouchView.View? = nil
local touchLift = 0

local LOBBY_CLEARANCE = 30 -- gap kept between the lobby panel and the touch buttons

local SWITCH_BIAS = 0.4 -- a new target must beat the current one by this much (studs)

function Input.target(): World.Station?
	return target
end

function Input.device(): Device
	return device
end

function Input.dashReady(): boolean
	return os.clock() - lastDash >= Config.DASH_COOLDOWN
end

local function flat(v: Vector3): Vector3
	return Vector3.new(v.X, 0, v.Z)
end

local function pickTarget(): World.Station?
	local root = Local.root()
	if not root or not World.active() then
		return nil
	end
	local origin = root.Position
	local look = flat(root.CFrame.LookVector)
	if look.Magnitude < 0.01 then
		return nil
	end
	look = look.Unit
	local probe = origin + look * 2.6

	local best: World.Station? = nil
	local bestScore = math.huge
	for _, station in World.stations do
		if station.reachable then
			local offset = flat(station.pos - origin)
			local distance = offset.Magnitude
			if distance <= Config.REACH then
				local facing = if distance > 0.05 then offset.Unit:Dot(look) else 1
				if facing > -0.1 then
					local score = flat(station.pos - probe).Magnitude - facing * 0.6
					if station == target then
						score -= SWITCH_BIAS
					end
					if score < bestScore then
						best, bestScore = station, score
					end
				end
			end
		end
	end
	return best
end

-- "p:0:bun,patty" -> kind, dirty, contents ; "i:tomato:raw" -> kind, ingredient, state
local function parseItem(text: string): { kind: string, a: string, b: string }?
	local parts = string.split(text, ":")
	if #parts < 3 then
		return nil
	end
	return { kind = parts[1], a = parts[2], b = parts[3] }
end

local function attr(station: World.Station, name: string): any
	return station.model:GetAttribute(name)
end

-- Best guess at what the buttons do here. Only a guide: the server has the final say.
function Input.prompt(): Prompt
	local station = target
	if not station then
		return {}
	end
	local held = parseItem(State.held())
	local onStation =
		parseItem(if typeof(attr(station, "Item")) == "string" then attr(station, "Item") else "")
	local kind = station.kind
	local clean = if typeof(attr(station, "Clean")) == "number" then attr(station, "Clean") else 0
	local dirty = if typeof(attr(station, "Dirty")) == "number" then attr(station, "Dirty") else 0
	local prompt: Prompt = {}

	if held then
		if kind == "trash" then
			prompt.grab = if held.kind == "p" then "Scrape" else "Bin it"
		elseif kind == "pass" then
			if held.kind == "p" and held.b ~= "" then
				prompt.grab = "Serve"
			end
		elseif kind == "crate" then
			if held.kind == "p" and held.a == "0" then
				prompt.grab = "Add"
			elseif held.kind == "i" and held.a == station.ingredient and held.b == "raw" then
				prompt.grab = "Put back"
			end
		elseif kind == "sink" or kind == "return" then
			if held.kind == "p" and held.a == "1" then
				prompt.grab = if kind == "sink" then "Drop in" else "Put back"
			end
		elseif kind == "rack" then
			if held.kind == "p" and held.a == "0" and held.b == "" then
				prompt.grab = "Put back"
			end
		elseif onStation then
			if held.kind == "p" and onStation.kind == "i" then
				prompt.grab = "Plate it"
			elseif held.kind == "i" and onStation.kind == "p" then
				prompt.grab = "Add"
			end
		else
			prompt.grab = "Put down"
		end
	else
		if kind == "crate" then
			local def = Items.get(station.ingredient)
			prompt.grab = "Take " .. string.lower(if def then def.name else "one")
		elseif kind == "rack" then
			local kitchen = World.kitchen()
			local dish = if kitchen then kitchen:GetAttribute("Dish") else nil
			prompt.grab = if clean > 0
				then "Take " .. (if dish == "bowl" then "bowl" else "plate")
				else nil
		elseif kind == "return" then
			prompt.grab = if dirty > 0 then "Take dirty" else nil
		elseif kind == "sink" then
			prompt.grab = if clean > 0 then "Take clean" else nil
		elseif onStation then
			prompt.grab = "Pick up"
		end
	end

	if not held then
		if kind == "board" and onStation and onStation.kind == "i" then
			local def = Items.get(onStation.a)
			if def and def.chopTime and onStation.b == "raw" then
				prompt.use = "Chop"
				prompt.useIcon = "knife"
			end
		elseif kind == "sink" and dirty > 0 then
			prompt.use = "Wash"
			prompt.useIcon = "bubbles"
		end
	end
	return prompt
end

local function send(name: Net.RemoteName, ...: any): boolean
	local now = os.clock()
	if now - lastSend < 0.08 then
		return false
	end
	lastSend = now
	Net.fire(name, ...)
	return true
end

function Input.grab()
	local station = target
	if station then
		send("Grab", station.id)
	end
end

function Input.use()
	local station = target
	if station and (station.kind == "board" or station.kind == "sink") then
		send("Use", station.id)
	end
end

-- A short burst of speed in the direction you are moving (or facing).
function Input.dash()
	local root = Local.root()
	local humanoid = Local.humanoid()
	-- dashing needs a live kitchen, or the plaza (where there is nothing to break)
	local allowed = World.active() or State.phase() == "hub"
	if not root or not humanoid or not Input.dashReady() or not allowed then
		return
	end
	lastDash = os.clock()

	local direction = flat(humanoid.MoveDirection)
	if direction.Magnitude < 0.1 then
		direction = flat(root.CFrame.LookVector)
	end
	if direction.Magnitude < 0.01 then
		return
	end
	direction = direction.Unit

	local attachment = root:FindFirstChild("DashAttachment")
	if not attachment or not attachment:IsA("Attachment") then
		local created = Instance.new("Attachment")
		created.Name = "DashAttachment"
		created.Parent = root
		attachment = created
	end
	local push = Instance.new("LinearVelocity")
	push.Name = "Dash"
	push.Attachment0 = attachment :: Attachment
	push.RelativeTo = Enum.ActuatorRelativeTo.World
	push.VelocityConstraintMode = Enum.VelocityConstraintMode.Plane
	push.PrimaryTangentAxis = Vector3.xAxis
	push.SecondaryTangentAxis = Vector3.zAxis
	push.PlaneVelocity = Vector2.new(direction.X, direction.Z) * Config.DASH_SPEED
	push.MaxForce = 400000
	push.Parent = root
	task.delay(Config.DASH_TIME, function()
		push:Destroy()
	end)

	Net.fire("Dash")
	Input.Dashed:Fire()
end

local function setDevice(inputType: Enum.UserInputType)
	local nextDevice: Device = device
	if inputType == Enum.UserInputType.Touch then
		nextDevice = "touch"
	elseif string.find(inputType.Name, "Gamepad", 1, true) then
		nextDevice = "gamepad"
	elseif
		inputType == Enum.UserInputType.Keyboard or string.find(inputType.Name, "Mouse", 1, true)
	then
		nextDevice = "keyboard"
	end
	if nextDevice ~= device then
		device = nextDevice
		Input.DeviceChanged:Fire(device)
	end
end

local function bind(name: string, action: () -> (), ...: Enum.KeyCode)
	ContextActionService:BindActionAtPriority(name, function(_, state: Enum.UserInputState)
		if state == Enum.UserInputState.Begin then
			action()
		end
		return Enum.ContextActionResult.Sink
	end, false, Enum.ContextActionPriority.High.Value, ...)
end

function Input.init()
	local gui = Local.screen("OrderUpTouch", 6)
	local view = TouchView.build(gui, {
		onGrab = Input.grab,
		onUse = Input.use,
		onDash = Input.dash,
	})
	touch = view
	Local.onViewport(function(viewport)
		-- thumbs do not shrink with the screen: keep touch buttons big on phones
		Sticker.setFit(view.root, view.scale, math.clamp(Sticker.fit(viewport) * 1.35, 0.8, 1.5))
	end)
end

function Input.start()
	if RunService:IsClient() then
		bind("OrderUpGrab", Input.grab, Enum.KeyCode.E, Enum.KeyCode.ButtonA)
		bind("OrderUpUse", Input.use, Enum.KeyCode.F, Enum.KeyCode.ButtonX)
		bind(
			"OrderUpDash",
			Input.dash,
			Enum.KeyCode.LeftShift,
			Enum.KeyCode.Space,
			Enum.KeyCode.Q,
			Enum.KeyCode.ButtonB,
			Enum.KeyCode.ButtonR2
		)
		setDevice(UserInputService:GetLastInputType())
		UserInputService.LastInputTypeChanged:Connect(setDevice)
		if UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled then
			device = "touch"
			Input.DeviceChanged:Fire(device)
		end
	else
		local forced = Local.forcedDevice()
		if forced == "touch" or forced == "gamepad" or forced == "keyboard" then
			device = forced
			Input.DeviceChanged:Fire(device)
		end
	end

	Local.Frame:Connect(function()
		local picked = pickTarget()
		if picked ~= target then
			target = picked
			Input.TargetChanged:Fire(picked)
		end

		-- Walking away from the board or sink puts the knife down.
		local using = State.using()
		if using ~= 0 then
			local station = World.station(using)
			local root = Local.root()
			local now = os.clock()
			if station and root and now - lastStop > 0.3 then
				if flat(station.pos - root.Position).Magnitude > Config.REACH + 1 then
					lastStop = now
					Net.fire("StopUse")
				end
			end
		end

		local view = touch
		if view then
			local phase = State.phase()
			local show = device == "touch" and (World.active() or phase == "hub")
			view.root.Visible = show
			if show then
				-- the kitchen picker owns the bottom of the screen in the lobby, and so
				-- does the queue panel in the plaza while you stand in a queue
				local panel = 0
				if phase == "lobby" then
					panel = LobbyView.HEIGHT
				elseif phase == "hub" and Plaza.queue() then
					panel = HubView.HEIGHT
				end
				local lift = 0
				if panel > 0 then
					lift = (panel + LOBBY_CLEARANCE)
						* Sticker.fit(Local.viewport())
						/ view.scale.Scale
				end
				if lift ~= touchLift then
					touchLift = lift
					TouchView.setLift(view, lift)
				end
				local prompt = Input.prompt()
				-- The hand button works whenever something is in reach, exactly like the
				-- E key: the server decides what it does, the prompt is only a forecast.
				TouchView.update(
					view,
					target ~= nil,
					prompt.useIcon,
					Input.dashReady(),
					phase ~= "hub"
				)
			end
		end
	end)
end

return Input
