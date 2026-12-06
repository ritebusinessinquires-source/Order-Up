--!strict
-- Quick chat. One key (C, the left bumper, or the speech button on a phone) opens a
-- little menu of four calls - plates, washing up, fire, chopping - and picking one makes
-- the chef shout it: a speech bubble over their head that everybody sees. The calls are
-- fixed, so there is nothing to type and nothing to filter.

local ContextActionService = game:GetService("ContextActionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Assets = require(Shared.Assets)
local Config = require(Shared.Config)
local Net = require(Shared.Net)
local Palette = require(Shared.Palette)
local Local = require(script.Parent.Parent.Local)
local State = require(script.Parent.Parent.State)
local LobbyView = require(script.Parent.Parent.UI.LobbyView)
local Sticker = require(script.Parent.Parent.UI.Sticker)
local Audio = require(script.Parent.Audio)
local Input = require(script.Parent.Input)
local World = require(script.Parent.World)

local QuickChat = {}

local UI = Palette.ui

export type Call = { id: string, icon: string, word: string, yell: string, color: Color3 }

local function iconOr(name: string, fallback: string): string
	return if (Assets.icons :: { [string]: any })[name] then name else fallback
end

-- The four calls, in menu order (which is also D-pad order: up, right, down, left).
QuickChat.calls = table.freeze({
	{ id = "plates", icon = "plate_clean", word = "Plates", yell = "PLATES!", color = UI.sky },
	{ id = "wash", icon = "bubbles", word = "Wash up", yell = "WASH UP!", color = UI.mint },
	{
		id = "fire",
		icon = iconOr("extinguisher", "flame"),
		word = "Fire",
		yell = "FIRE!",
		color = UI.tomato,
	},
	{ id = "chop", icon = "knife", word = "Chop", yell = "CHOP!", color = UI.sun },
} :: { Call })

local KEYS = { Enum.KeyCode.One, Enum.KeyCode.Two, Enum.KeyCode.Three, Enum.KeyCode.Four }
local PAD = {
	Enum.KeyCode.DPadUp,
	Enum.KeyCode.DPadRight,
	Enum.KeyCode.DPadDown,
	Enum.KeyCode.DPadLeft,
}
local PAD_NAMES = { "Up", "Right", "Down", "Left" }

local BUTTON = 92
local GAP = 10
local OPEN_FOR = 5 -- seconds the menu waits for a choice
local COOLDOWN = 1.2 -- seconds between shouts (the server has the last word)
local BUBBLE_FOR = 2.6

type Menu = {
	root: Frame,
	scale: UIScale,
	card: Frame,
	buttons: { Sticker.Button },
	caps: { TextLabel },
}

local menu: Menu? = nil
local open = false
local openToken = 0
local lastShout = 0
local bubbles: { [number]: BillboardGui } = {}

function QuickChat.isOpen(): boolean
	return open
end

-- The speech bubble over a chef's head right now, if any (for tests).
function QuickChat.bubbleOf(userId: number): BillboardGui?
	local bubble = bubbles[userId]
	return if bubble and bubble.Parent then bubble else nil
end

local function callOf(id: string): Call?
	for _, call in QuickChat.calls do
		if call.id == id then
			return call
		end
	end
	return nil
end

local function characterOf(userId: number): Model?
	if userId == Local.userId() then
		return Local.character()
	end
	local player = Players:GetPlayerByUserId(userId)
	return if player then player.Character else nil
end

local function refreshCaps()
	local view = menu
	if not view then
		return
	end
	local device = Input.device()
	for index, cap in view.caps do
		cap.Visible = device ~= "touch"
		cap.Text = if device == "gamepad" then PAD_NAMES[index] else tostring(index)
	end
end

local function place()
	local view = menu
	if not view then
		return
	end
	-- the kitchen picker owns the bottom of the screen in the lobby
	local lift = if State.phase() == "lobby" then LobbyView.HEIGHT + 26 else 70
	view.card.Position = UDim2.new(0.5, 0, 1, -lift)
end

function QuickChat.close()
	local view = menu
	open = false
	openToken += 1
	if view and view.root.Visible then
		view.root.Visible = false
	end
end

function QuickChat.open()
	local view = menu
	if not view or not World.active() then
		return
	end
	open = true
	openToken += 1
	local mine = openToken
	refreshCaps()
	place()
	view.root.Visible = true
	Sticker.pop(view.card, 0.8)
	Audio.play("ui_open", 0.03)
	task.delay(OPEN_FOR, function()
		if open and openToken == mine then
			QuickChat.close()
		end
	end)
end

function QuickChat.toggle()
	if open then
		QuickChat.close()
		Audio.play("ui_close", 0.03)
	else
		QuickChat.open()
	end
end

-- Asks the server to shout call number `index` for this chef.
function QuickChat.choose(index: number)
	local call = QuickChat.calls[index]
	QuickChat.close()
	if not call then
		return
	end
	local now = os.clock()
	if now - lastShout < COOLDOWN then
		return
	end
	lastShout = now
	Net.fire("Shout", call.id)
end

-- The bubble: the call's icon and the word, yelled, over the chef's head.
local function shout(userId: number, call: Call)
	local old = bubbles[userId]
	if old then
		old:Destroy()
		bubbles[userId] = nil
	end
	local character = characterOf(userId)
	local head = character and (character:FindFirstChild("Head") or character.PrimaryPart)
	if not head or not head:IsA("BasePart") then
		return
	end
	local gui = Instance.new("BillboardGui")
	gui.Name = "Shout"
	gui.Adornee = head
	gui.Size = UDim2.fromScale(6.4, 2.3)
	gui.StudsOffsetWorldSpace = Vector3.new(0, 3.9, 0)
	gui.AlwaysOnTop = true
	gui.LightInfluence = 0
	gui.ResetOnSpawn = false
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	gui:SetAttribute("Call", call.id)
	gui.Parent = Local.worldGui()
	bubbles[userId] = gui

	local back = Sticker.frame(gui, {
		name = "Back",
		size = UDim2.fromScale(1, 0.84),
		color = call.color,
	})
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0.42, 0)
	corner.Parent = back
	local stroke = Instance.new("UIStroke")
	stroke.Thickness = 3
	stroke.Color = UI.ink
	stroke.Parent = back
	-- the little tail that makes it a speech bubble
	local tail = Sticker.frame(gui, {
		name = "Tail",
		size = UDim2.fromScale(0.09, 0.25),
		position = UDim2.fromScale(0.5, 0.82),
		anchor = Vector2.new(0.5, 0.5),
		color = call.color,
		z = 0,
	})
	tail.Rotation = 45
	local tailStroke = Instance.new("UIStroke")
	tailStroke.Thickness = 3
	tailStroke.Color = UI.ink
	tailStroke.Parent = tail
	Sticker.icon(back, call.icon, {
		name = "Icon",
		size = UDim2.fromScale(0.26, 0.82),
		position = UDim2.fromScale(0.05, 0.5),
		anchor = Vector2.new(0, 0.5),
		z = 2,
	})
	local word = Sticker.text(back, {
		name = "Word",
		text = call.yell,
		size = UDim2.fromScale(0.6, 0.72),
		position = UDim2.fromScale(0.34, 0.5),
		anchor = Vector2.new(0, 0.5),
		font = Sticker.TITLE,
		textColor = UI.white,
		outline = 2.5,
		z = 2,
	})
	word.TextScaled = true

	Sticker.pop(back, 0.5)
	Audio.play(if call.id == "fire" then "burn_warn" else "order_new", 0.08)
	task.delay(BUBBLE_FOR, function()
		if bubbles[userId] == gui then
			bubbles[userId] = nil
		end
		gui:Destroy()
	end)
end

local function onFx(name: unknown, _stationId: unknown, playerId: unknown)
	if typeof(name) ~= "string" or typeof(playerId) ~= "number" then
		return
	end
	if string.sub(name, 1, 6) ~= "shout_" then
		return
	end
	local call = callOf(string.sub(name, 7))
	if call and table.find(Config.SHOUTS, call.id) then
		shout(playerId, call)
	end
end

local function build(parent: Instance?): Menu
	local root, scale = Sticker.screen(parent, "QuickChat")
	root.Visible = false
	local count = #QuickChat.calls
	local width = count * BUTTON + (count - 1) * GAP + 24
	local card, face = Sticker.card(root, {
		name = "Menu",
		size = UDim2.fromOffset(width, BUTTON + 52),
		position = UDim2.new(0.5, 0, 1, -70),
		anchor = Vector2.new(0.5, 1),
		radius = 20,
		depth = 6,
	})
	Sticker.text(face, {
		name = "Title",
		text = "Shout!",
		size = UDim2.new(1, 0, 0, 22),
		position = UDim2.fromOffset(0, 4),
		textSize = 17,
		font = Sticker.TITLE,
		z = 3,
	})
	local buttons: { Sticker.Button } = {}
	local caps: { TextLabel } = {}
	for index, call in QuickChat.calls do
		local button = Sticker.button(face, {
			name = "Call_" .. call.id,
			size = UDim2.fromOffset(BUTTON, BUTTON),
			position = UDim2.fromOffset(12 + (index - 1) * (BUTTON + GAP), 28),
			color = call.color,
			icon = call.icon,
			iconSize = 50,
			radius = 18,
			depth = 5,
			z = 4,
			onActivated = function()
				QuickChat.choose(index)
			end,
		})
		if button.icon then
			button.icon.Position = UDim2.new(0.5, 0, 0.42, 0)
		end
		Sticker.text(button.face, {
			name = "Word",
			text = call.word,
			size = UDim2.new(1, 0, 0, 18),
			position = UDim2.new(0, 0, 1, -21),
			textSize = 14,
			font = Sticker.TITLE,
			textColor = UI.white,
			outline = 2,
			z = 6,
		})
		-- which key or D-pad direction picks it
		local cap = Sticker.text(button.face, {
			name = "Key",
			text = tostring(index),
			size = UDim2.fromOffset(34, 18),
			position = UDim2.fromOffset(4, 3),
			textSize = 12,
			font = Sticker.TITLE,
			textColor = UI.ink,
			xAlign = Enum.TextXAlignment.Left,
			z = 6,
		})
		buttons[index] = button
		caps[index] = cap
	end
	return { root = root, scale = scale, card = card, buttons = buttons, caps = caps }
end

-- The menu, for tests.
function QuickChat.view(): Menu?
	return menu
end

function QuickChat.init()
	local gui = Local.screen("OrderUpChat", 9)
	local view = build(gui)
	menu = view
	Local.onViewport(function(viewport)
		Sticker.setFit(view.root, view.scale, Sticker.fit(viewport))
	end)
	Net.on("Fx", onFx)
	Input.DeviceChanged:Connect(refreshCaps)
	Input.onShout = QuickChat.toggle
	State.Changed:Connect(function(name)
		if name == "Phase" then
			QuickChat.close()
		end
	end)
end

function QuickChat.start()
	if not RunService:IsClient() then
		return
	end
	local function pressed(action: () -> ())
		return function(_: string, state: Enum.UserInputState)
			if state == Enum.UserInputState.Begin then
				action()
			end
			return Enum.ContextActionResult.Sink
		end
	end
	ContextActionService:BindActionAtPriority(
		"OrderUpShout",
		pressed(QuickChat.toggle),
		false,
		Enum.ContextActionPriority.High.Value,
		Enum.KeyCode.C,
		Enum.KeyCode.ButtonL1
	)
	-- 1-4, or a D-pad direction, pick a call - but only while the menu is up
	for index = 1, #QuickChat.calls do
		ContextActionService:BindActionAtPriority(
			"OrderUpShout" .. index,
			function(_: string, state: Enum.UserInputState)
				if not open then
					return Enum.ContextActionResult.Pass
				end
				if state == Enum.UserInputState.Begin then
					QuickChat.choose(index)
				end
				return Enum.ContextActionResult.Sink
			end,
			false,
			Enum.ContextActionPriority.High.Value + 3,
			KEYS[index],
			PAD[index]
		)
	end
end

return QuickChat
