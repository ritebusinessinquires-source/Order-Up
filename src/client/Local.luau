--!strict
-- The local player, behind one small interface. Controllers never touch
-- Players.LocalPlayer directly, which lets the whole client be driven in a headless
-- test session (where there is no LocalPlayer) by calling Local.configure first.

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local Local = {}

export type Overrides = {
	userId: number,
	attributes: Instance, -- stands in for the Player (Held / Using / Seat / Best)
	gui: Instance, -- stands in for PlayerGui
	character: () -> Model?,
	camera: Camera,
	viewport: Vector2,
	screen: (name: string, displayOrder: number) -> LayerCollector,
	device: string?, -- "keyboard" | "gamepad" | "touch": pretend this is the input in use
	names: { [number]: string }?, -- stand-in chefs: user id -> display name
	seats: { [number]: number }?, -- stand-in chefs: user id -> seat number
	vips: { [number]: boolean }?, -- stand-in chefs who wear the VIP hat
}

local overrides: Overrides? = nil

function Local.configure(values: Overrides)
	overrides = values
end

function Local.isTest(): boolean
	return overrides ~= nil
end

-- Input device a test wants the client to act as; nil on a real client.
function Local.forcedDevice(): string?
	return if overrides then overrides.device else nil
end

local function player(): Player
	return Players.LocalPlayer :: Player
end

function Local.userId(): number
	return if overrides then overrides.userId else player().UserId
end

-- What to call another chef in menus.
function Local.nameOf(userId: number): string
	if overrides then
		local names = overrides.names
		return (names and names[userId]) or ("Chef " .. userId)
	end
	local other = Players:GetPlayerByUserId(userId)
	return if other then other.DisplayName else "Chef"
end

-- A chef's seat number (their colour), 1 if it is not known yet.
function Local.seatOf(userId: number): number
	if overrides then
		local seats = overrides.seats
		return (seats and seats[userId]) or 1
	end
	local other = Players:GetPlayerByUserId(userId)
	local seat = if other then other:GetAttribute("Seat") else nil
	return if typeof(seat) == "number" then seat else 1
end

-- Does that chef hold the VIP pass? (The server publishes it on each player.)
function Local.vipOf(userId: number): boolean
	if overrides then
		if userId == overrides.userId then
			return overrides.attributes:GetAttribute("Vip") == true
		end
		local vips = overrides.vips
		return vips ~= nil and vips[userId] == true
	end
	local other = Players:GetPlayerByUserId(userId)
	return other ~= nil and other:GetAttribute("Vip") == true
end

-- The instance carrying this player's replicated attributes.
function Local.attributes(): Instance
	return if overrides then overrides.attributes else player()
end

function Local.gui(): Instance
	return if overrides then overrides.gui else player():WaitForChild("PlayerGui")
end

-- Where world-space GUIs (billboards over stations, plates and queue tables) are kept.
-- On a real client that is the PlayerGui itself: a respawn empties the PlayerGui of
-- everything except GUIs marked ResetOnSpawn = false, so a plain Folder there - and every
-- billboard in it - would be thrown away the first time a character (re)spawned.
function Local.worldGui(): Instance
	local gui = Local.gui()
	if not overrides then
		return gui
	end
	local folder = gui:FindFirstChild("OrderUpWorld")
	if not folder then
		local created = Instance.new("Folder")
		created.Name = "OrderUpWorld"
		created.Parent = gui
		folder = created
	end
	return folder :: Instance
end

function Local.character(): Model?
	if overrides then
		return overrides.character()
	end
	return player().Character
end

function Local.root(): BasePart?
	local character = Local.character()
	local hrp = character and character:FindFirstChild("HumanoidRootPart")
	return if hrp and hrp:IsA("BasePart") then hrp else nil
end

function Local.humanoid(): Humanoid?
	local character = Local.character()
	return if character then character:FindFirstChildOfClass("Humanoid") else nil
end

function Local.camera(): Camera
	return if overrides then overrides.camera else Workspace.CurrentCamera :: Camera
end

function Local.viewport(): Vector2
	return if overrides then overrides.viewport else Local.camera().ViewportSize
end

-- Calls `handler` with the viewport size now and again whenever it changes.
function Local.onViewport(handler: (viewport: Vector2) -> ())
	handler(Local.viewport())
	if not overrides then
		Local.camera():GetPropertyChangedSignal("ViewportSize"):Connect(function()
			handler(Local.viewport())
		end)
	end
end

-- A ScreenGui in this player's PlayerGui.
function Local.screen(name: string, displayOrder: number): LayerCollector
	if overrides then
		return overrides.screen(name, displayOrder)
	end
	local gui = Instance.new("ScreenGui")
	gui.Name = name
	gui.ResetOnSpawn = false
	gui.IgnoreGuiInset = true
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	gui.DisplayOrder = displayOrder
	gui.Parent = Local.gui()
	return gui
end

-- Fires once per rendered frame on a client (per simulation step in a test session).
Local.Frame = (
	if RunService:IsClient() then RunService.RenderStepped else RunService.Heartbeat
) :: RBXScriptSignal

return Local
