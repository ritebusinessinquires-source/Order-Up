--!strict
-- A gentle ask for a thumbs up. Roblox has no way for a game to open its own "like"
-- button, so this is only a small card at the side of the results screen, the first time
-- in a visit that a round ends with two stars or more. It offers nothing in return (games
-- may not reward ratings), it never comes back once shut, and it is gone with the results.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Palette = require(Shared.Palette)
local Local = require(script.Parent.Parent.Local)
local State = require(script.Parent.Parent.State)
local Sticker = require(script.Parent.Parent.UI.Sticker)

local Like = {}

local UI = Palette.ui
local WIDTH, HEIGHT = 300, 168
local MIN_STARS = 2

export type View = {
	root: Frame,
	scale: UIScale,
	card: Frame,
	message: TextLabel,
	close: Sticker.Button,
}

local view: View? = nil
local asked = false -- once a visit, whatever happens after

function Like.view(): View?
	return view
end

function Like.isOpen(): boolean
	return view ~= nil and view.card.Visible
end

function Like.close()
	if view then
		view.card.Visible = false
	end
end

-- Shows the card if this round earned it and it has not been shown this visit.
function Like.consider()
	local card = view and view.card
	local results = State.results()
	if not card or asked or State.phase() ~= "results" or not results then
		return
	end
	if results.stars < MIN_STARS then
		return
	end
	asked = true
	card.Visible = true
	Sticker.pop(card, 1.05)
end

function Like.init()
	local root, scale = Sticker.screen(Local.screen("OrderUpLike", 11), "Like")
	local card, face = Sticker.card(root, {
		name = "Card",
		size = UDim2.fromOffset(WIDTH, HEIGHT),
		position = UDim2.new(0, 16, 0.5, 0),
		anchor = Vector2.new(0, 0.5),
		radius = 18,
		depth = 6,
		z = 2,
	})
	card.Visible = false
	Sticker.icon(face, "star_full", {
		name = "Icon",
		size = UDim2.fromOffset(34, 34),
		position = UDim2.fromOffset(14, 12),
		z = 3,
	})
	Sticker.text(face, {
		name = "Title",
		text = "Enjoying Order Up?",
		size = UDim2.fromOffset(WIDTH - 70, 34),
		position = UDim2.fromOffset(54, 12),
		textSize = 21,
		font = Sticker.TITLE,
		xAlign = Enum.TextXAlignment.Left,
		z = 3,
	})
	local message = Sticker.text(face, {
		name = "Message",
		text = "A thumbs up on the game's page helps other chefs find it. Thank you!",
		size = UDim2.fromOffset(WIDTH - 28, 54),
		position = UDim2.fromOffset(14, 50),
		textSize = 15,
		textColor = UI.inkSoft,
		xAlign = Enum.TextXAlignment.Left,
		wrap = true,
		z = 3,
	})
	local close = Sticker.button(face, {
		name = "Close",
		text = "Got it",
		textSize = 17,
		size = UDim2.fromOffset(WIDTH - 28, 40),
		position = UDim2.fromOffset(14, 110),
		color = UI.mint,
		radius = 12,
		depth = 4,
		z = 3,
		onActivated = Like.close,
	})

	view = { root = root, scale = scale, card = card, message = message, close = close }

	Local.onViewport(function(viewport)
		Sticker.setFit(root, scale, Sticker.fit(viewport))
	end)
	State.Changed:Connect(function(name)
		if name == "Phase" or name == "Results" then
			if State.phase() == "results" then
				Like.consider()
			else
				Like.close()
			end
		end
	end)
end

-- For tests: forget that the card was shown.
function Like._debug()
	return {
		reset = function()
			asked = false
		end,
	}
end

return Like
