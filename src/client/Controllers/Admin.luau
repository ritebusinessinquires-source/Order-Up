--!strict
-- The admin menu of the TEST experience: a small button and a card for adding stand-in
-- chefs (see the server's Systems/Bots). The server only says there is a menu
-- (Workspace's OrderUpAdmin attribute) in the test experience, and refuses the request
-- anywhere else, so in the public game none of this ever shows or does anything.
-- F8 hides the button and the card (and brings them back), for recording.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Net = require(Shared.Net)
local Palette = require(Shared.Palette)
local Local = require(script.Parent.Parent.Local)
local Sticker = require(script.Parent.Parent.UI.Sticker)

local Admin = {}

local UI = Palette.ui
local WIDTH, HEIGHT = 320, 232
local CHOICES = { 0, 1, 2, 3, 6 }

export type View = {
	root: Frame,
	scale: UIScale,
	button: Sticker.Button,
	card: Frame,
	choices: { [number]: Sticker.Button },
	status: TextLabel,
}

local view: View? = nil
local hidden = false
local open = false
local asked = 0

Admin.sent = {} :: { number } -- what was asked of the server (tests read this)

function Admin.view(): View?
	return view
end

function Admin.available(): boolean
	return Workspace:GetAttribute("OrderUpAdmin") == true
end

local function refresh()
	local menu = view
	if not menu then
		return
	end
	local shown = Admin.available() and not hidden
	menu.button.root.Visible = shown
	menu.card.Visible = shown and open
	for count, choice in menu.choices do
		choice.setColor(if count == asked then UI.sun else UI.paperShade)
	end
	menu.status.Text = if asked == 0
		then "No bots."
		else asked .. (if asked == 1 then " bot" else " bots") .. " asked for."
end

function Admin.toggle()
	open = not open
	refresh()
end

-- Hides the whole menu, or brings it back (F8).
function Admin.hide(value: boolean)
	hidden = value
	refresh()
end

function Admin.setBots(count: number)
	if not Admin.available() then
		return
	end
	asked = count
	table.insert(Admin.sent, count)
	Net.fire("AdminBots", count)
	refresh()
end

function Admin.init()
	local root, scale = Sticker.screen(Local.screen("OrderUpAdmin", 16), "Admin")
	local button = Sticker.button(root, {
		name = "Open",
		text = "Admin",
		textSize = 15,
		size = UDim2.fromOffset(92, 34),
		position = UDim2.fromOffset(16, 176),
		color = UI.tomato,
		textColor = UI.white,
		radius = 10,
		depth = 4,
		z = 2,
		onActivated = Admin.toggle,
	})
	local card, face = Sticker.card(root, {
		name = "Card",
		size = UDim2.fromOffset(WIDTH, HEIGHT),
		position = UDim2.fromOffset(16, 222),
		radius = 18,
		depth = 6,
		z = 3,
	})
	Sticker.text(face, {
		name = "Title",
		text = "Admin - test experience only",
		size = UDim2.fromOffset(WIDTH - 28, 28),
		position = UDim2.fromOffset(14, 10),
		textSize = 18,
		font = Sticker.TITLE,
		xAlign = Enum.TextXAlignment.Left,
		z = 4,
	})
	Sticker.text(face, {
		name = "Label",
		text = "Add bots",
		size = UDim2.fromOffset(WIDTH - 28, 20),
		position = UDim2.fromOffset(14, 44),
		textSize = 14,
		textColor = UI.inkSoft,
		xAlign = Enum.TextXAlignment.Left,
		z = 4,
	})
	local choices: { [number]: Sticker.Button } = {}
	local gap = 6
	local each = (WIDTH - 28 - gap * (#CHOICES - 1)) / #CHOICES
	for index, count in CHOICES do
		choices[count] = Sticker.button(face, {
			name = "Bots_" .. count,
			text = if count == 0 then "None" else tostring(count),
			textSize = 16,
			size = UDim2.fromOffset(each, 40),
			position = UDim2.fromOffset(14 + (index - 1) * (each + gap), 68),
			color = UI.paperShade,
			radius = 10,
			depth = 4,
			z = 4,
			onActivated = function()
				Admin.setBots(count)
			end,
		})
	end
	local status = Sticker.text(face, {
		name = "Status",
		text = "",
		size = UDim2.fromOffset(WIDTH - 28, 20),
		position = UDim2.fromOffset(14, 118),
		textSize = 14,
		xAlign = Enum.TextXAlignment.Left,
		z = 4,
	})
	Sticker.text(face, {
		name = "Help",
		text = "Bots stroll about the plaza. In a kitchen they fill the free places (four chefs in all) and cook. Each server has its own: add them again once you are in the kitchen. F8 hides this menu.",
		size = UDim2.fromOffset(WIDTH - 28, 78),
		position = UDim2.fromOffset(14, 142),
		textSize = 12,
		textColor = UI.inkSoft,
		xAlign = Enum.TextXAlignment.Left,
		yAlign = Enum.TextYAlignment.Top,
		wrap = true,
		z = 4,
	})

	view = {
		root = root,
		scale = scale,
		button = button,
		card = card,
		choices = choices,
		status = status,
	}
	Local.onViewport(function(viewport)
		Sticker.setFit(root, scale, Sticker.fit(viewport))
	end)
	Workspace:GetAttributeChangedSignal("OrderUpAdmin"):Connect(refresh)
	refresh()
end

function Admin.start()
	if not RunService:IsClient() or Local.isTest() then
		return
	end
	UserInputService.InputBegan:Connect(function(input, processed)
		if not processed and input.KeyCode == Enum.KeyCode.F8 and Admin.available() then
			Admin.hide(not hidden)
		end
	end)
end

return Admin
