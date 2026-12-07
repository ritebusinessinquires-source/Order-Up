--!strict
-- The tip jar. In the plaza a stand by the donors' board carries a prompt; using it opens
-- this little window with five tips to choose from. A tip buys nothing whatsoever - the
-- window says so in as many words - and only puts the chef on the donors' board.

local ProximityPromptService = game:GetService("ProximityPromptService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Palette = require(Shared.Palette)
local Store = require(Shared.Store)
local Local = require(script.Parent.Parent.Local)
local State = require(script.Parent.Parent.State)
local Sticker = require(script.Parent.Parent.UI.Sticker)
local Audio = require(script.Parent.Audio)
local Shop = require(script.Parent.Shop)

local Donate = {}

local UI = Palette.ui
local WIDTH, HEIGHT = 560, 318

export type View = {
	root: Frame,
	scale: UIScale,
	card: Frame,
	warning: TextLabel,
	tips: { [string]: Sticker.Button },
	close: Sticker.Button,
	open: boolean,
}

local view: View? = nil

function Donate.view(): View?
	return view
end

function Donate.isOpen(): boolean
	return view ~= nil and view.open
end

function Donate.close()
	local window = view
	if window and window.open then
		window.open = false
		window.card.Visible = false
	end
end

function Donate.open()
	local window = view
	if not window or State.phase() ~= "hub" then
		return
	end
	Shop.close() -- (one window at a time; this one sits above the rest all the same)
	if not window.open then
		Audio.play("ui_open", 0.04)
	end
	window.open = true
	window.card.Visible = true
	Sticker.pop(window.card, 1.04)
end

-- Asks Roblox to sell the tip with this key (the purchase itself is Roblox's window).
function Donate.tip(key: string)
	for _, product in Store.donations do
		if product.key == key and product.id > 0 then
			Shop.promptProduct(product.id)
		end
	end
end

function Donate.init()
	local root, scale = Sticker.screen(Local.screen("OrderUpDonate", 15), "Donate")
	local card, face = Sticker.card(root, {
		name = "Window",
		size = UDim2.fromOffset(WIDTH, HEIGHT),
		position = UDim2.fromScale(0.5, 0.5),
		anchor = Vector2.new(0.5, 0.5),
		radius = 22,
		depth = 8,
		z = 2,
	})
	card.Visible = false
	Sticker.text(face, {
		name = "Title",
		text = "Tip the makers",
		size = UDim2.fromOffset(WIDTH - 110, 40),
		position = UDim2.fromOffset(22, 12),
		textSize = 30,
		font = Sticker.TITLE,
		xAlign = Enum.TextXAlignment.Left,
		z = 3,
	})
	local close = Sticker.button(face, {
		name = "Close",
		size = UDim2.fromOffset(46, 46),
		position = UDim2.new(1, -14, 0, 10),
		anchor = Vector2.new(1, 0),
		color = UI.paper,
		icon = "cross",
		radius = 14,
		depth = 4,
		z = 4,
		onActivated = Donate.close,
	})
	-- the one thing a chef must not miss
	local banner = Sticker.frame(face, {
		name = "Banner",
		size = UDim2.fromOffset(WIDTH - 44, 74),
		position = UDim2.fromOffset(22, 62),
		color = UI.tomato,
		z = 3,
	})
	Sticker.corner(banner, 14)
	Sticker.stroke(banner, 2)
	local warning = Sticker.text(banner, {
		name = "Warning",
		text = "A tip gives you NOTHING in the game.\nNo coins, no items, no boosts - only your name on the donors' board.",
		size = UDim2.new(1, -20, 1, -8),
		position = UDim2.fromOffset(10, 4),
		textSize = 17,
		font = Sticker.TITLE,
		textColor = UI.white,
		wrap = true,
		z = 4,
	})
	local tips: { [string]: Sticker.Button } = {}
	local count = #Store.donations
	local gap = 8
	local each = (WIDTH - 44 - gap * (count - 1)) / math.max(1, count)
	for index, product in Store.donations do
		local made = Sticker.button(face, {
			name = "Tip_" .. product.key,
			size = UDim2.fromOffset(each, 96),
			position = UDim2.fromOffset(22 + (index - 1) * (each + gap), 150),
			color = product.color,
			radius = 14,
			depth = 5,
			z = 3,
			onActivated = function()
				Donate.tip(product.key)
			end,
		})
		Sticker.text(made.face, {
			name = "Price",
			text = "R$ " .. product.price,
			size = UDim2.new(1, -6, 0, 34),
			position = UDim2.fromOffset(3, 14),
			textSize = 24,
			font = Sticker.TITLE,
			textColor = UI.white,
			outline = 2.5,
			z = 4,
		})
		Sticker.text(made.face, {
			name = "Name",
			text = product.name,
			size = UDim2.new(1, -6, 0, 30),
			position = UDim2.fromOffset(3, 50),
			textSize = 13,
			textColor = UI.white,
			outline = 2,
			wrap = true,
			z = 4,
		})
		tips[product.key] = made
	end
	Sticker.text(face, {
		name = "Thanks",
		text = "Tips are optional and are not refunded. Thank you for supporting the game!",
		size = UDim2.fromOffset(WIDTH - 44, 36),
		position = UDim2.fromOffset(22, 258),
		textSize = 13,
		textColor = UI.inkSoft,
		wrap = true,
		z = 3,
	})

	view = {
		root = root,
		scale = scale,
		card = card,
		warning = warning,
		tips = tips,
		close = close,
		open = false,
	}

	Local.onViewport(function(viewport)
		Sticker.setFit(root, scale, Sticker.fit(viewport))
	end)
	State.Changed:Connect(function(name)
		if name == "Phase" and State.phase() ~= "hub" then
			Donate.close()
		end
	end)
end

function Donate.start()
	if not RunService:IsClient() or Local.isTest() then
		return
	end
	ProximityPromptService.PromptTriggered:Connect(function(prompt)
		if prompt.Name == "DonatePrompt" then
			Donate.open()
		end
	end)
end

return Donate
