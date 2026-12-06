--!strict
-- One customer order on the rail: the dish, what goes in it (with a badge for anything
-- that must be chopped or cooked first) and a patience bar that drains.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Items = require(Shared.Items)
local Palette = require(Shared.Palette)
local Recipes = require(Shared.Recipes)
local Sticker = require(script.Parent.Sticker)

local Ticket = {}

local UI = Palette.ui

Ticket.WIDTH = 150
Ticket.HEIGHT = 128

export type Ticket = {
	slot: Frame, -- sits in the rail's list layout
	card: Frame, -- animates inside the slot
	orderId: number,
	recipe: string,
	duration: number,
	expiresAt: number,
	bar: Sticker.Bar,
	closing: boolean,
}

local function partIcon(parent: Instance, ingredient: string, order: number)
	local holder = Sticker.frame(
		parent,
		{ name = ingredient, size = UDim2.fromOffset(30, 30), order = order, z = 3 }
	)
	Sticker.icon(
		holder,
		Items.platedIcon(ingredient),
		{ name = "Icon", size = UDim2.fromOffset(30, 30), z = 3 }
	)
	local prep = Items.prepIcons(ingredient)
	local last = prep[#prep]
	if last then
		-- the last step is the one players forget (it is also what puts it on the plate)
		local badge = Sticker.frame(holder, {
			name = "Prep",
			size = UDim2.fromOffset(16, 16),
			position = UDim2.new(1, 3, 1, 3),
			anchor = Vector2.new(1, 1),
			color = UI.white,
			z = 4,
		})
		Sticker.corner(badge, 8)
		Sticker.stroke(badge, 1.5)
		Sticker.icon(badge, last, {
			name = "Icon",
			size = UDim2.fromOffset(13, 13),
			position = UDim2.fromScale(0.5, 0.5),
			anchor = Vector2.new(0.5, 0.5),
			z = 5,
		})
	end
end

function Ticket.new(
	parent: Instance?,
	orderId: number,
	recipeId: string,
	duration: number,
	expiresAt: number
): Ticket
	local recipe = Recipes.get(recipeId)

	local slot = Sticker.frame(parent, {
		name = "Order_" .. orderId,
		size = UDim2.fromOffset(Ticket.WIDTH, Ticket.HEIGHT + 10),
		order = orderId,
	})
	local card, face = Sticker.card(slot, {
		name = "Card",
		size = UDim2.fromOffset(Ticket.WIDTH, Ticket.HEIGHT),
		position = UDim2.new(0.5, 0, 0, 10),
		anchor = Vector2.new(0.5, 0),
		radius = 12,
		depth = 5,
	})

	-- the pin holding the ticket to the rail
	local pin = Sticker.frame(card, {
		name = "Pin",
		size = UDim2.fromOffset(16, 16),
		position = UDim2.new(0.5, 0, 0, -7),
		anchor = Vector2.new(0.5, 0),
		color = UI.tomato,
		z = 6,
	})
	Sticker.corner(pin, 8)
	Sticker.stroke(pin, 2.5)

	Sticker.icon(face, if recipe then recipe.icon else "warning", {
		name = "Dish",
		size = UDim2.fromOffset(58, 58),
		position = UDim2.fromOffset(8, 10),
		z = 3,
	})
	Sticker.text(face, {
		name = "Name",
		text = if recipe then recipe.name else recipeId,
		size = UDim2.fromOffset(74, 56),
		position = UDim2.fromOffset(70, 11),
		textSize = 16,
		font = Sticker.TITLE,
		xAlign = Enum.TextXAlignment.Left,
		wrap = true,
		z = 3,
	})

	local parts = Sticker.frame(face, {
		name = "Parts",
		size = UDim2.new(1, 0, 0, 30),
		position = UDim2.fromOffset(0, 70),
		z = 3,
	})
	Sticker.list(
		parts,
		Enum.FillDirection.Horizontal,
		5,
		Enum.HorizontalAlignment.Center,
		Enum.VerticalAlignment.Center
	)
	if recipe then
		for index, ingredient in recipe.parts do
			partIcon(parts, ingredient, index)
		end
	end

	local bar = Sticker.bar(face, {
		name = "Patience",
		size = UDim2.new(1, -18, 0, 10),
		position = UDim2.new(0.5, 0, 1, -8),
		anchor = Vector2.new(0.5, 1),
		z = 3,
	})

	return {
		slot = slot,
		card = card,
		orderId = orderId,
		recipe = recipeId,
		duration = duration,
		expiresAt = expiresAt,
		bar = bar,
		closing = false,
	}
end

-- Drop in from above the rail.
function Ticket.enter(ticket: Ticket)
	ticket.card.Position = UDim2.new(0.5, 0, 0, -Ticket.HEIGHT - 30)
	Sticker.tween(ticket.card, Sticker.POP, { Position = UDim2.new(0.5, 0, 0, 10) })
end

-- Marks the ticket the tip multiplier is waiting on: the oldest one on the rail. The
-- badge is the same flame as the "Tip x2" chip it feeds.
function Ticket.setFirst(ticket: Ticket, first: boolean)
	local badge = ticket.card:FindFirstChild("First")
	if first and not badge and not ticket.closing then
		local created = Sticker.frame(ticket.card, {
			name = "First",
			size = UDim2.fromOffset(26, 26),
			position = UDim2.fromOffset(-7, -7),
			color = UI.tomato,
			z = 7,
		})
		Sticker.corner(created, 13)
		Sticker.stroke(created, 2.5)
		Sticker.icon(created, "flame", {
			name = "Icon",
			size = UDim2.fromOffset(18, 18),
			position = UDim2.fromScale(0.5, 0.5),
			anchor = Vector2.new(0.5, 0.5),
			z = 8,
		})
	elseif badge and not first then
		badge:Destroy()
	end
end

-- Per-frame: drain the bar and wobble when the customer is about to walk.
function Ticket.update(ticket: Ticket, now: number)
	if ticket.closing then
		return
	end
	local fraction = if ticket.duration > 0 then (ticket.expiresAt - now) / ticket.duration else 0
	local color = if fraction > 0.5 then UI.mint elseif fraction > 0.25 then UI.sun else UI.tomato
	ticket.bar.set(fraction, color)
	ticket.card.Rotation = if fraction < 0.25 then math.sin(now * 20) * 2.2 else 0
end

-- Flash a verdict, shrink away, then free the slot in the rail.
function Ticket.close(ticket: Ticket, verdict: "served" | "expired" | "gone")
	if ticket.closing then
		return
	end
	ticket.closing = true
	ticket.card.Rotation = 0
	local first = ticket.card:FindFirstChild("First")
	if first then
		first:Destroy() -- the flag moves on to the next ticket
	end
	local face = ticket.card:FindFirstChild("Face")
	if face and face:IsA("Frame") and verdict ~= "gone" then
		face.BackgroundColor3 = if verdict == "served" then UI.mint else UI.tomato
	end
	local shrink = Instance.new("UIScale")
	shrink.Parent = ticket.card
	local hold = if verdict == "gone" then 0 else 0.25
	task.delay(hold, function()
		Sticker.tween(shrink, Sticker.SMOOTH, { Scale = 0 })
		Sticker.tween(
			ticket.slot,
			Sticker.SMOOTH,
			{ Size = UDim2.fromOffset(0, Ticket.HEIGHT + 10) }
		)
		task.delay(0.32, function()
			ticket.slot:Destroy()
		end)
	end)
end

return Ticket
