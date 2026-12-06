--!strict
-- Picks the station the chef is facing and turns key presses, gamepad buttons and
-- touch buttons into requests. The server decides what a request actually does; this
-- module only works out which station you mean and what the buttons would do there,
-- so the hints can say so.

local ContextActionService = game:GetService("ContextActionService")
local GuiService = game:GetService("GuiService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared.Config)
local Gadgets = require(Shared.Gadgets)
local Items = require(Shared.Items)
local Net = require(Shared.Net)
local Signal = require(Shared.Util.Signal)

local Local = require(script.Parent.Parent.Local)
local State = require(script.Parent.Parent.State)
local LobbyView = require(script.Parent.Parent.UI.LobbyView)
local TouchView = require(script.Parent.Parent.UI.TouchView)
local Sticker = require(script.Parent.Parent.UI.Sticker)
local World = require(script.Parent.World)

local Input = {}

export type Device = "keyboard" | "gamepad" | "touch"

-- What the two action buttons would do at the current target.
export type Prompt = {
	grab: string?, -- "Pick up", "Put down", "Serve", ...
	use: string?, -- "Chop" | "Wash" | "Spray"
	useIcon: string?,
}

Input.TargetChanged = Signal.new() :: Signal.Signal<World.Station?>
Input.DeviceChanged = Signal.new() :: Signal.Signal<Device>

local target: World.Station? = nil
local device: Device = "keyboard"
local lastSend = 0
local lastStop = 0
local touch: TouchView.View? = nil
local touchLift = 0
local touchRead = 0 -- when the touch buttons last re-read the prompt
local touchTarget: World.Station? = nil
local touchIcon: string? = nil
local grounded: Humanoid? = nil -- the humanoid that has already been told not to jump

local LOBBY_CLEARANCE = 30 -- gap kept between the lobby panel and the touch buttons

local SWITCH_BIAS = 0.4 -- a new target must beat the current one by this much (studs)

local GADGET_ICONS: { [string]: string } =
	{ cat = "cat", bell = "bell", spray = "spray", chicken = "chicken" }

-- May this chef use the gadget? (A forecast for the prompt: the server decides.)
function Input.owns(gadget: Gadgets.Gadget): boolean
	if gadget.pass then
		return State.passes()[gadget.pass] == true
	end
	return gadget.charge ~= nil and (State.boosts()[gadget.charge] or 0) > 0
end

function Input.target(): World.Station?
	return target
end

function Input.device(): Device
	return device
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

-- "p:0:bun,patty:1" -> kind, dirty, contents, how many ; "i:tomato:raw" -> kind,
-- ingredient, state ; "t:extinguisher:" -> kind, which tool
local function parseItem(text: string): { kind: string, a: string, b: string, count: number }?
	local parts = string.split(text, ":")
	if #parts < 3 then
		return nil
	end
	return { kind = parts[1], a = parts[2], b = parts[3], count = tonumber(parts[4]) or 1 }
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
	-- one chef works at a station at a time
	local user = attr(station, "User")
	local free = user == 0 or user == Local.userId()

	if kind == "gadget" then
		-- a gadget: either button works it, for a chef who has the pass or a charge
		local gadget = Gadgets.get(station.ingredient)
		local readyAt = attr(station, "ReadyAt")
		local resting = typeof(readyAt) == "number" and readyAt > State.now()
		if gadget and not resting then
			if Input.owns(gadget) then
				prompt.use = gadget.verb
				prompt.useIcon = GADGET_ICONS[gadget.id] or "sparkle"
			else
				prompt.use = "Unlock"
				prompt.useIcon = "lock"
			end
		end
		return prompt
	end

	if attr(station, "Burning") == true then
		-- a fire: nothing comes off it, and only the extinguisher does anything to it
		if held and held.kind == "t" and free then
			prompt.use = "Spray"
			prompt.useIcon = "bubbles"
		elseif not held and onStation and onStation.kind == "t" then
			prompt.grab = "Pick up"
		end
		return prompt
	end

	if attr(station, "Open") == false and (kind == "crate" or kind == "counter") then
		-- shut by the kitchen's twist: a pantry whose turn it is not, a covered counter
		if kind == "crate" then
			prompt.grab = "Shut"
		elseif not held and onStation and onStation.kind == "t" then
			prompt.grab = "Pick up" -- (the extinguisher is never locked away)
		elseif held or onStation then
			prompt.grab = "Covered"
		end
		return prompt
	end

	if held and held.kind == "t" then
		-- the extinguisher only goes down on a free worktop
		local worktop = kind == "counter" or kind == "board" or kind == "belt"
		if worktop and not onStation then
			prompt.grab = "Put down"
		end
	elseif held then
		local dirtyPlate = held.kind == "p" and held.a == "1"
		if kind == "trash" then
			if held.kind == "i" then
				prompt.grab = "Bin it"
			elseif held.b ~= "" then
				prompt.grab = "Scrape"
			end
		elseif kind == "pass" then
			if held.kind == "p" and held.b ~= "" then
				-- a shuttered serving window says so before you try it
				prompt.grab = if attr(station, "Open") == false then "Closed" else "Serve"
			end
		elseif kind == "crate" then
			if held.kind == "p" and held.a == "0" then
				prompt.grab = "Add"
			elseif held.kind == "i" and held.a == station.ingredient and held.b == "raw" then
				prompt.grab = "Put back"
			end
		elseif kind == "sink" then
			if dirtyPlate then
				prompt.grab = "Drop in"
			end
		elseif kind == "return" then
			if dirtyPlate then
				-- plates that came back since join the stack already in hand
				prompt.grab = if dirty > 0 then "Take all" else "Put back"
			end
		elseif kind == "rack" then
			if held.kind == "p" and held.a == "0" and held.b == "" then
				prompt.grab = "Put back"
			end
		elseif onStation then
			if dirtyPlate then
				if onStation.kind == "p" and onStation.a == "1" then
					prompt.grab = "Stack"
				end
			elseif held.kind == "p" and onStation.kind == "i" then
				prompt.grab = "Plate it"
			elseif held.kind == "i" and onStation.kind == "p" and onStation.a == "0" then
				prompt.grab = "Add"
			end
		else
			prompt.grab = "Put down"
		end
	else
		-- (the crate's label and the plates themselves already say what you would take)
		if kind == "crate" then
			prompt.grab = "Take"
		elseif kind == "rack" or kind == "sink" then
			prompt.grab = if clean > 0 then "Take" else nil
		elseif kind == "return" then
			-- dirty plates leave as one stack
			if dirty > 0 then
				prompt.grab = if dirty > 1 then "Take all" else "Take"
			end
		elseif onStation then
			prompt.grab = "Pick up"
		end
	end

	if not held and free then
		if kind == "board" and onStation and onStation.kind == "i" then
			local def = Items.get(onStation.a)
			if def and def.chopTime and onStation.b == "raw" then
				prompt.use = "Chop"
				prompt.useIcon = "knife"
			end
		elseif kind == "sink" and dirty > 0 then
			-- (a sink with the water off says so before you try)
			prompt.use = if attr(station, "Open") == false then "No water" else "Wash"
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
	if not station then
		return
	end
	local works = station.kind == "board" or station.kind == "sink" or station.kind == "gadget"
	if works or station.model:GetAttribute("Burning") == true then
		send("Use", station.id)
	end
end

-- Throws whatever the chef is holding the way they face. (The server works out where
-- from and where to: all this says is "throw".)
function Input.throw()
	if State.held() ~= "" and World.active() then
		send("Throw")
	end
end

-- Set by QuickChat, which owns the menu; the touch button only needs to open it.
Input.onShout = nil :: (() -> ())?

-- Which device the chef is playing on, from the last thing they touched. Phones are the
-- awkward ones: opening chat counts as "keyboard" input and some report a keyboard or a
-- mouse they do not have, and a chef who loses the on-screen buttons cannot cook at all.
-- So on a touch screen only a real key press or pad button takes the buttons away, and
-- the next touch brings them straight back.
local function setDevice(inputType: Enum.UserInputType)
	local nextDevice: Device = device
	local touchScreen = UserInputService.TouchEnabled
	if inputType == Enum.UserInputType.Touch then
		nextDevice = "touch"
	elseif string.find(inputType.Name, "Gamepad", 1, true) then
		nextDevice = "gamepad"
	elseif inputType == Enum.UserInputType.Keyboard then
		local typing = UserInputService:GetFocusedTextBox() ~= nil
		if not touchScreen or (UserInputService.KeyboardEnabled and not typing) then
			nextDevice = "keyboard"
		end
	elseif string.find(inputType.Name, "Mouse", 1, true) then
		-- (a touch can arrive dressed as a mouse: only a mouse click on a touch screen counts)
		local click = inputType ~= Enum.UserInputType.MouseMovement
			and inputType ~= Enum.UserInputType.MouseWheel
		if not touchScreen or (UserInputService.MouseEnabled and click) then
			nextDevice = "keyboard"
		end
	end
	if nextDevice ~= device then
		device = nextDevice
		Input.DeviceChanged:Fire(device)
	end
end

-- The device a chef most likely holds before they have pressed anything.
local function firstDevice(): Device
	local tenFoot = false
	pcall(function()
		tenFoot = GuiService:IsTenFootInterface()
	end)
	if tenFoot then
		return "gamepad" -- a console
	end
	local touchScreen = UserInputService.TouchEnabled
	local desk = UserInputService.KeyboardEnabled and UserInputService.MouseEnabled
	if touchScreen and not desk then
		return "touch" -- a phone or tablet
	end
	if UserInputService.GamepadEnabled and not UserInputService.KeyboardEnabled then
		return "gamepad"
	end
	return "keyboard"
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
		onThrow = Input.throw,
		onShout = function()
			local shout = Input.onShout
			if shout then
				shout()
			end
		end,
	})
	touch = view
	Local.onViewport(function(viewport)
		-- thumbs do not shrink with the screen: keep touch buttons big on phones
		Sticker.setFit(view.root, view.scale, math.clamp(Sticker.fit(viewport) * 1.35, 0.8, 1.5))
	end)
end

function Input.start()
	if RunService:IsClient() then
		-- The genre's own layout (Space picks up and puts down, Ctrl chops; A and X on
		-- a pad), with E and F kept as the keys Roblox players reach for first. Chefs
		-- keep their feet on the floor, so Space is free: nothing here jumps.
		bind("OrderUpGrab", Input.grab, Enum.KeyCode.Space, Enum.KeyCode.E, Enum.KeyCode.ButtonA)
		bind(
			"OrderUpUse",
			Input.use,
			Enum.KeyCode.LeftControl,
			Enum.KeyCode.RightControl,
			Enum.KeyCode.F,
			Enum.KeyCode.ButtonX
		)
		bind("OrderUpThrow", Input.throw, Enum.KeyCode.Q, Enum.KeyCode.ButtonB)
		device = firstDevice()
		Input.DeviceChanged:Fire(device)
		setDevice(UserInputService:GetLastInputType())
		UserInputService.LastInputTypeChanged:Connect(setDevice)
	else
		local forced = Local.forcedDevice()
		if forced == "touch" or forced == "gamepad" or forced == "keyboard" then
			device = forced
			Input.DeviceChanged:Fire(device)
		end
	end

	Local.Frame:Connect(function()
		-- The server takes the jump out of every chef; a chef's own client simulates
		-- their body, so it has to be told as well, once per body.
		local humanoid = Local.humanoid()
		if humanoid and humanoid ~= grounded then
			grounded = humanoid
			humanoid:SetStateEnabled(Enum.HumanoidStateType.Jumping, false)
		end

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
			-- (in the plaza there is nothing to pick up or chop, so no buttons at all)
			local show = device == "touch" and World.active()
			view.root.Visible = show
			if show then
				-- the kitchen picker owns the bottom of the screen in the lobby
				local panel = if phase == "lobby" then LobbyView.HEIGHT else 0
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
				-- The hand button works whenever something is in reach, exactly like the
				-- pick-up key: the server decides what it does, the prompt is only a
				-- forecast, re-read a few times a second (and at once for a new target).
				local now = os.clock()
				if now - touchRead > 0.15 or touchTarget ~= target then
					touchRead = now
					touchTarget = target
					touchIcon = Input.prompt().useIcon
				end
				TouchView.update(view, target ~= nil, touchIcon, State.held() ~= "")
			end
		end
	end)
end

return Input
