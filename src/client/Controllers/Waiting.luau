--!strict
-- The "waiting for players" screen. A kitchen server opened by a queue holds the lead for
-- a few seconds until the whole party has arrived (Systems/Party); while it does, this
-- covers the screen: the kitchen itself behind a blur, the party as faces that tick off as
-- each chef lands, and a count. It lifts the moment the server says the party is together.

local Lighting = game:GetService("Lighting")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Palette = require(Shared.Palette)

local Local = require(script.Parent.Parent.Local)
local State = require(script.Parent.Parent.State)
local Sticker = require(script.Parent.Parent.UI.Sticker)

local UI = Palette.ui

local Waiting = {}

local BLUR = 26
local MAX_FACES = 8

export type Face = { root: Frame, picture: ImageLabel, tick: Frame, shows: number }
export type View = {
	root: Frame,
	scale: UIScale,
	dim: Frame,
	card: Frame,
	title: TextLabel,
	kitchen: TextLabel,
	count: TextLabel,
	dots: TextLabel,
	faces: { Face },
	shown: boolean,
}

local view: View? = nil
local blur: BlurEffect? = nil

function Waiting.view(): View?
	return view
end

function Waiting.blur(): BlurEffect?
	return blur
end

local function build(parent: Instance): View
	local root, scale = Sticker.screen(parent, "Waiting")
	root.Visible = false

	local dim = Instance.new("Frame")
	dim.Name = "Dim"
	dim.Size = UDim2.fromScale(1, 1)
	dim.BackgroundColor3 = UI.night
	dim.BackgroundTransparency = 0.45
	dim.BorderSizePixel = 0
	dim.Active = true -- nothing behind it can be pressed
	dim.Parent = root

	local card, face = Sticker.card(root, {
		name = "Card",
		size = UDim2.fromOffset(520, 250),
		position = UDim2.fromScale(0.5, 0.5),
		anchor = Vector2.new(0.5, 0.5),
		color = UI.paper,
		radius = 22,
		depth = 8,
		z = 2,
	})
	local title = Sticker.text(face, {
		name = "Title",
		text = "Waiting for players",
		size = UDim2.new(1, 0, 0, 44),
		position = UDim2.fromOffset(0, 16),
		textSize = 32,
		font = Sticker.TITLE,
		z = 3,
	})
	local dots = Sticker.text(face, {
		name = "Dots",
		text = "",
		size = UDim2.fromOffset(60, 44),
		position = UDim2.new(0.5, 150, 0, 16),
		textSize = 32,
		font = Sticker.TITLE,
		xAlign = Enum.TextXAlignment.Left,
		z = 3,
	})
	local kitchen = Sticker.text(face, {
		name = "Kitchen",
		text = "",
		size = UDim2.new(1, 0, 0, 22),
		position = UDim2.fromOffset(0, 60),
		textSize = 16,
		textColor = UI.inkSoft,
		z = 3,
	})

	local row = Sticker.frame(face, {
		name = "Faces",
		size = UDim2.new(1, -40, 0, 76),
		position = UDim2.fromOffset(20, 94),
		z = 3,
	})
	local layout = Instance.new("UIListLayout")
	layout.FillDirection = Enum.FillDirection.Horizontal
	layout.HorizontalAlignment = Enum.HorizontalAlignment.Center
	layout.VerticalAlignment = Enum.VerticalAlignment.Center
	layout.Padding = UDim.new(0, 10)
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.Parent = row

	local faces: { Face } = {}
	for index = 1, MAX_FACES do
		local holder = Sticker.frame(row, {
			name = "Chef" .. index,
			size = UDim2.fromOffset(52, 52),
			z = 3,
		})
		holder.LayoutOrder = index
		holder.Visible = false
		local picture = Instance.new("ImageLabel")
		picture.Name = "Picture"
		picture.Size = UDim2.fromScale(1, 1)
		picture.BackgroundColor3 = UI.paperShade
		picture.BorderSizePixel = 0
		picture.ZIndex = 4
		picture.Parent = holder
		local corner = Instance.new("UICorner")
		corner.CornerRadius = UDim.new(1, 0)
		corner.Parent = picture
		local stroke = Instance.new("UIStroke")
		stroke.Thickness = 3
		stroke.Color = UI.ink
		stroke.Parent = picture
		local tick = Instance.new("Frame")
		tick.Name = "Here"
		tick.Size = UDim2.fromOffset(22, 22)
		tick.Position = UDim2.new(1, 2, 1, 2)
		tick.AnchorPoint = Vector2.new(1, 1)
		tick.BackgroundColor3 = UI.mint
		tick.BorderSizePixel = 0
		tick.ZIndex = 5
		tick.Parent = holder
		local tickCorner = Instance.new("UICorner")
		tickCorner.CornerRadius = UDim.new(1, 0)
		tickCorner.Parent = tick
		local tickStroke = Instance.new("UIStroke")
		tickStroke.Thickness = 2
		tickStroke.Color = UI.ink
		tickStroke.Parent = tick
		Sticker.icon(tick, "check", {
			name = "Icon",
			size = UDim2.fromScale(0.8, 0.8),
			position = UDim2.fromScale(0.5, 0.5),
			anchor = Vector2.new(0.5, 0.5),
			z = 6,
		})
		faces[index] = { root = holder, picture = picture, tick = tick, shows = 0 }
	end

	local count = Sticker.text(face, {
		name = "Count",
		text = "",
		size = UDim2.new(1, 0, 0, 30),
		position = UDim2.fromOffset(0, 184),
		textSize = 20,
		font = Sticker.TITLE,
		z = 3,
	})

	return {
		root = root,
		scale = scale,
		dim = dim,
		card = card,
		title = title,
		kitchen = kitchen,
		count = count,
		dots = dots,
		faces = faces,
		shown = false,
	}
end

local function refresh()
	local screen = view
	if not screen then
		return
	end
	local show = State.gathering() and State.phase() ~= "hub"
	if show ~= screen.shown then
		screen.shown = show
		screen.root.Visible = show
		local effect = blur
		if effect then
			effect.Enabled = true
			local tween = TweenService:Create(
				effect,
				TweenInfo.new(if show then 0.15 else 0.5, Enum.EasingStyle.Quad),
				{ Size = if show then BLUR else 0 }
			)
			tween:Play()
			if not RunService:IsClient() or Local.isTest() then
				effect.Size = if show then BLUR else 0
			end
		end
	end
	if not show then
		return
	end

	local here: { [number]: boolean } = {}
	for _, userId in State.party() do
		here[userId] = true
	end
	-- everyone the party names, and anyone here that it does not (yet) name
	local list = State.expected()
	local named: { [number]: boolean } = {}
	for _, userId in list do
		named[userId] = true
	end
	for _, userId in State.party() do
		if not named[userId] then
			table.insert(list, userId)
		end
	end
	local arrived = 0
	for index, face in screen.faces do
		local userId = list[index]
		face.root.Visible = userId ~= nil
		if userId then
			local present = here[userId] == true
			if present then
				arrived += 1
			end
			face.tick.Visible = present
			face.picture.ImageTransparency = if present then 0 else 0.55
			if face.shows ~= userId then
				face.shows = userId
				face.picture.Image = if userId > 0
					then string.format("rbxthumb://type=AvatarHeadShot&id=%d&w=150&h=150", userId)
					else ""
			end
		end
	end
	screen.kitchen.Text = State.level().name
	screen.count.Text = if #list > 0
		then string.format("%d of %d chefs here", arrived, #list)
		else "Finding your party"
end

function Waiting.init()
	local screen = build(Local.screen("OrderUpWaiting", 20))
	view = screen
	Local.onViewport(function(viewport)
		Sticker.setFit(screen.root, screen.scale, Sticker.fit(viewport))
	end)

	local effect = Instance.new("BlurEffect")
	effect.Name = "OrderUpWaitBlur"
	effect.Size = 0
	effect.Parent = Lighting
	blur = effect

	State.Changed:Connect(function(name)
		if
			name == "Gathering"
			or name == "Expected"
			or name == "Party"
			or name == "Phase"
			or name == "LevelId"
		then
			refresh()
		end
	end)

	-- three dots that come and go while it waits
	local elapsed = 0
	Local.Frame:Connect(function(dt: number)
		if screen.shown then
			elapsed += dt
			screen.dots.Text = string.rep(".", math.floor(elapsed / 0.4) % 4)
		end
	end)
end

function Waiting.start()
	refresh()
end

return Waiting
