--!strict
-- Everything drawn in the world on top of what the server builds: the highlight on the
-- station you are facing and the small button prompt beside it, progress bars, crate labels, the
-- ingredient bubble over each plate, score pop-ups, particles and the sounds that go
-- with them. All of it is driven by replicated attributes, so it is right for late
-- joiners too.

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared.Config)
local Gadgets = require(Shared.Gadgets)
local Items = require(Shared.Items)
local Net = require(Shared.Net)
local Palette = require(Shared.Palette)
local Recipes = require(Shared.Recipes)
local Types = require(Shared.Types)

local Local = require(script.Parent.Parent.Local)
local State = require(script.Parent.Parent.State)
local Sticker = require(script.Parent.Parent.UI.Sticker)
local Audio = require(script.Parent.Audio)
local Input = require(script.Parent.Input)
local Shop = require(script.Parent.Shop)
local Twist = require(script.Parent.Twist)
local World = require(script.Parent.World)

local WorldFx = {}

local UI = Palette.ui

type StationFx = {
	station: World.Station,
	anchor: Attachment,
	bar: BillboardGui?,
	fill: Frame?,
	badge: ImageLabel?,
	label: BillboardGui?,
	labelIcon: ImageLabel?,
	tagBack: Frame?, -- gadgets: the little tag that says whether you can use it
	tagText: TextLabel?,
	tagState: string,
	knifeHome: CFrame?,
	lastTick: number,
	connections: { RBXScriptConnection },
}

type ItemFx = {
	model: Model,
	bubble: BillboardGui?,
	connections: { RBXScriptConnection },
}

local guiFolder: Instance? = nil
local anchors: Instance? = nil
local stationFx: { [Model]: StationFx } = {}
local itemFx: { [Model]: ItemFx } = {}
local highlight: Highlight? = nil
local promptGui: BillboardGui? = nil
local promptRows: { [string]: { row: Frame, key: TextLabel, text: TextLabel } } = {}
local burst: Part? = nil
local emitters: { [string]: ParticleEmitter } = {}
local labelsHidden = false -- crate labels go dark with the kitchen in a blackout
local lastAlarm = 0
local fireNow = false -- something in the kitchen is burning
local lastBurnt = 0

-- The prompt is small and sits just past the station, on the far side from the chef,
-- so it never covers the food, the crate's label or the chef. Sizes are in studs.
local PROMPT_WIDTH = 4.0
local PROMPT_ROW = 1.02
local PROMPT_GAP = 0.12

local KEYS: { [Input.Device]: { grab: string, use: string } } = {
	keyboard = { grab = "SPACE", use = "CTRL" }, -- (E and F work too)
	gamepad = { grab = "A", use = "X" },
	touch = { grab = "", use = "" },
}

-- What the pad's two buttons are called on the pad in the chef's hands: A and X on an
-- Xbox pad, cross and square on a PlayStation one.
local PAD_NAMES: { [string]: string } = {
	ButtonA = "A",
	ButtonX = "X",
	ButtonCross = "✕",
	ButtonSquare = "■",
}

local function padKeys(): { grab: string, use: string }
	local keys = { grab = "A", use = "X" }
	pcall(function()
		local grab = UserInputService:GetStringForKeyCode(Enum.KeyCode.ButtonA)
		local use = UserInputService:GetStringForKeyCode(Enum.KeyCode.ButtonX)
		keys.grab = PAD_NAMES[grab] or keys.grab
		keys.use = PAD_NAMES[use] or keys.use
	end)
	return keys
end

-- Billboards ---------------------------------------------------------------------------

-- A billboard sized in studs, so it scales with the kitchen rather than the screen.
local function billboard(
	name: string,
	adornee: Instance,
	width: number,
	height: number,
	lift: number
): BillboardGui
	local gui = Instance.new("BillboardGui")
	gui.Name = name
	gui.Adornee = adornee
	gui.Size = UDim2.fromScale(width, height)
	gui.StudsOffsetWorldSpace = Vector3.new(0, lift, 0)
	gui.AlwaysOnTop = true
	gui.LightInfluence = 0
	gui.ResetOnSpawn = false
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	gui.Parent = guiFolder
	return gui
end

local function scaleCorner(target: Instance, scale: number)
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(scale, 0)
	corner.Parent = target
end

local function ensureBar(fx: StationFx): (Frame, ImageLabel)
	local fill, badge = fx.fill, fx.badge
	if fx.bar and fill and badge then
		return fill, badge
	end
	local gui = billboard("Progress", fx.anchor, 3.3, 0.9, 2.5)
	local track = Sticker.frame(gui, {
		name = "Track",
		size = UDim2.fromScale(0.74, 0.62),
		position = UDim2.fromScale(1, 0.5),
		anchor = Vector2.new(1, 0.5),
		color = UI.ink,
	})
	scaleCorner(track, 0.5)
	local inner = Sticker.frame(track, {
		name = "Inner",
		size = UDim2.new(1, -6, 1, -6),
		position = UDim2.fromScale(0.5, 0.5),
		anchor = Vector2.new(0.5, 0.5),
		color = UI.paper,
		clip = true,
	})
	scaleCorner(inner, 0.5)
	local newFill =
		Sticker.frame(inner, { name = "Fill", size = UDim2.fromScale(0, 1), color = UI.mint })
	local newBadge = Sticker.icon(gui, "clock", {
		name = "Badge",
		size = UDim2.fromScale(0.27, 1),
		position = UDim2.fromScale(0, 0.5),
		anchor = Vector2.new(0, 0.5),
	})
	fx.bar, fx.fill, fx.badge = gui, newFill, newBadge
	return newFill, newBadge
end

local function clearBar(fx: StationFx)
	if fx.bar then
		fx.bar:Destroy()
	end
	fx.bar, fx.fill, fx.badge = nil, nil, nil
end

-- Stations -----------------------------------------------------------------------------

local function attrNumber(model: Model, name: string): number
	local value = model:GetAttribute(name)
	return if typeof(value) == "number" then value else 0
end

local function modeOf(model: Model): string
	local value = model:GetAttribute("Mode")
	return if typeof(value) == "string" then value else "idle"
end

-- Progress right now: the server sends a value, a rate and a timestamp, not a stream.
local function progressOf(model: Model): number
	local elapsed = State.now() - attrNumber(model, "Stamp")
	return math.clamp(attrNumber(model, "Prog") + attrNumber(model, "Rate") * elapsed, 0, 1)
end

local CHOPS = { "chop", "chop2", "chop3" }

local function refreshLoops()
	local sizzle, boil, fire = 0, 0, 0
	for _, fx in stationFx do
		local mode = modeOf(fx.station.model)
		if mode == "fire" then
			fire += 1
		end
		if mode == "cook" or mode == "ready" then
			if fx.station.kind == "grill" then
				sizzle += 1
			elseif fx.station.kind == "pot" then
				boil += 1
			end
		end
	end
	Audio.loop("sizzle", sizzle)
	Audio.loop("boil", boil)
	Audio.loop("fire_loop", if World.active() then fire else 0)
end

local function restKnife(fx: StationFx)
	local home = fx.knifeHome
	local knife = fx.station.model:FindFirstChild("Knife")
	if home and knife and knife:IsA("Model") then
		knife:PivotTo(home)
	end
end

local function onModeChanged(fx: StationFx)
	local mode = modeOf(fx.station.model)
	if mode == "idle" then
		clearBar(fx)
		restKnife(fx)
	elseif mode == "fire" then
		restKnife(fx) -- (a board that catches fire mid-chop)
	end
	refreshLoops()
end

-- Per-frame upkeep of one station's bar. Returns whether the station is on fire.
local function updateStation(fx: StationFx, now: number): boolean
	local model = fx.station.model
	local mode = modeOf(model)
	if mode == "idle" then
		return false
	end
	local fill, badge = ensureBar(fx)
	local progress = progressOf(model)

	if mode == "chop" or mode == "wash" then
		Sticker.setIcon(badge, if mode == "chop" then "knife" else "bubbles")
		fill.BackgroundColor3 = UI.mint
		fill.Size = UDim2.fromScale(progress, 1)
		local working = attrNumber(model, "Rate") > 0
		if working and now - fx.lastTick > (if mode == "chop" then 0.24 else 0.5) then
			fx.lastTick = now
			Audio.play(if mode == "chop" then CHOPS[math.random(#CHOPS)] else "wash", 0.12)
		end
		if mode == "chop" then
			local knife = model:FindFirstChild("Knife")
			if knife and knife:IsA("Model") then
				local home = fx.knifeHome
				if not home then
					home = knife:GetPivot()
					fx.knifeHome = home
				end
				if working then
					-- stood on its edge over the board, bobbing up and down
					local swing = math.abs(math.sin(now * 13))
					local right = fx.station.face:Cross(Vector3.yAxis)
					local shift = right * -1.45 + Vector3.new(0, 0.7 + 0.5 * swing, 0)
					knife:PivotTo(
						CFrame.new(shift) * (home :: CFrame) * CFrame.Angles(0, 0, math.rad(-90))
					)
				else
					knife:PivotTo(home :: CFrame)
				end
			end
		end
	elseif mode == "cook" then
		Sticker.setIcon(badge, if fx.station.kind == "pot" then "pot" else "pan")
		fill.BackgroundColor3 = UI.sun
		fill.Size = UDim2.fromScale(progress, 1)
	elseif mode == "ready" then
		-- cooked: the bar now counts down to burning
		local alarm = progress >= Config.BURN_WARN_AT
		Sticker.setIcon(badge, if alarm then "warning" else "check")
		fill.BackgroundColor3 = if alarm then UI.tomato else UI.mint
		fill.Size = UDim2.fromScale(1 - progress, 1)
		badge.ImageTransparency = if alarm and (now * 4) % 1 < 0.4 then 0.6 else 0
	elseif mode == "burnt" then
		Sticker.setIcon(badge, "burnt")
		badge.ImageTransparency = 0
		fill.BackgroundColor3 = UI.ink
		fill.Size = UDim2.fromScale(1, 1)
	elseif mode == "fire" then
		-- on fire: the bar is the fire, and it shrinks while someone sprays it
		Sticker.setIcon(badge, "flame")
		badge.ImageTransparency = if (now * 4) % 1 < 0.4 then 0.5 else 0
		fill.BackgroundColor3 = UI.tomato
		fill.Size = UDim2.fromScale(1 - progress, 1)
		if attrNumber(model, "Rate") > 0 and now - fx.lastTick > 0.3 then
			fx.lastTick = now
			Audio.play("spray", 0.1)
		end
	end
	return mode == "fire"
end

-- A gadget's tag: a padlock until you own it, then how many charges you have, how long
-- it is resting for, or how long its effect has left.
local GADGET_ICONS: { [string]: string } =
	{ cat = "cat", bell = "bell", spray = "spray", chicken = "chicken" }

local function refreshGadget(fx: StationFx, now: number)
	local gadget = Gadgets.get(fx.station.ingredient)
	local icon, text, back = fx.labelIcon, fx.tagText, fx.tagBack
	if not gadget or not icon or not text or not back then
		return
	end
	local model = fx.station.model
	local activeFor = attrNumber(model, "ActiveUntil") - now
	local restFor = attrNumber(model, "ReadyAt") - now
	local owned = Input.owns(gadget)
	local state, picture, label, color =
		"ready", GADGET_ICONS[gadget.id] or "sparkle", "GO", UI.paper
	if activeFor > 0 then
		state, label, color = "active", string.format("%ds", math.ceil(activeFor)), UI.sun
	elseif restFor > 0 then
		state, picture, label = "rest", "clock", string.format("%ds", math.ceil(restFor))
	elseif not owned then
		state, picture, label = "lock", "lock", if gadget.pass then "PASS" else "x0"
	elseif gadget.charge then
		label = "x" .. tostring(State.boosts()[gadget.charge] or 0)
	end
	if text.Text ~= label then
		text.Text = label
	end
	if state ~= fx.tagState then
		local before = fx.tagState
		fx.tagState = state
		Sticker.setIcon(icon, picture)
		back.BackgroundColor3 = color
		if before == "rest" and state == "ready" and World.active() then
			Audio.play("ready", 0.03) -- rested: yours to use again
			Sticker.pop(icon, 1.3)
		end
	end
end

local function addStation(station: World.Station)
	local parent = anchors
	if not parent or stationFx[station.model] then
		return
	end
	local anchor = Instance.new("Attachment")
	anchor.Name = "Station_" .. station.id
	anchor.WorldPosition = station.pos
	anchor.Parent = parent

	local fx: StationFx = {
		station = station,
		anchor = anchor,
		bar = nil,
		fill = nil,
		badge = nil,
		label = nil,
		labelIcon = nil,
		tagBack = nil,
		tagText = nil,
		tagState = "",
		knifeHome = nil,
		lastTick = 0,
		connections = {},
	}
	stationFx[station.model] = fx

	if station.kind == "crate" and station.ingredient ~= "" then
		-- what is in the crate, readable from across the kitchen
		local gui = billboard("Crate", anchor, 1.9, 1.9, 2.2)
		local back = Sticker.frame(gui, { name = "Back", color = UI.paper })
		scaleCorner(back, 0.3)
		local stroke = Instance.new("UIStroke")
		stroke.Thickness = 2.5
		stroke.Color = UI.ink
		stroke.Parent = back
		fx.labelIcon = Sticker.icon(back, Items.icon(station.ingredient, "raw"), {
			name = "Icon",
			size = UDim2.fromScale(0.86, 0.86),
			position = UDim2.fromScale(0.5, 0.5),
			anchor = Vector2.new(0.5, 0.5),
		})
		gui.Enabled = not labelsHidden
		fx.label = gui
	end

	if station.kind == "gadget" then
		local gui = billboard("Gadget", anchor, 2.7, 1.05, 3.5)
		local back = Sticker.frame(gui, { name = "Back", color = UI.paper })
		scaleCorner(back, 0.5)
		local stroke = Instance.new("UIStroke")
		stroke.Thickness = 2.5
		stroke.Color = UI.ink
		stroke.Parent = back
		fx.labelIcon = Sticker.icon(back, "lock", {
			name = "Icon",
			size = UDim2.fromScale(0.34, 0.86),
			position = UDim2.fromScale(0.05, 0.5),
			anchor = Vector2.new(0, 0.5),
		})
		local text = Sticker.text(back, {
			name = "Text",
			text = "",
			size = UDim2.fromScale(0.52, 0.7),
			position = UDim2.fromScale(0.42, 0.15),
			textColor = UI.ink,
			font = Sticker.TITLE,
		})
		text.TextScaled = true
		gui.Enabled = not labelsHidden
		fx.label = gui
		fx.tagBack = back
		fx.tagText = text
		refreshGadget(fx, State.now())
	end

	table.insert(
		fx.connections,
		station.model:GetAttributeChangedSignal("Mode"):Connect(function()
			onModeChanged(fx)
		end)
	)
	refreshLoops()
end

-- A crate was refilled with something else: its label follows.
local function onStationChanged(station: World.Station)
	local fx = stationFx[station.model]
	local icon = fx and fx.labelIcon
	if icon and station.ingredient ~= "" then
		Sticker.setIcon(icon, Items.icon(station.ingredient, "raw"))
		Sticker.pop(icon, 1.35)
	end
end

local function removeStation(station: World.Station)
	local fx = stationFx[station.model]
	if not fx then
		return
	end
	stationFx[station.model] = nil
	for _, connection in fx.connections do
		connection:Disconnect()
	end
	clearBar(fx)
	if fx.label then
		fx.label:Destroy()
	end
	fx.anchor:Destroy()
	refreshLoops()
end

-- Plates -------------------------------------------------------------------------------

local function refreshItem(fx: ItemFx)
	local model = fx.model
	if model:GetAttribute("Kind") == "tool" then
		-- the extinguisher: flagged for as long as something is burning
		if fx.bubble then
			fx.bubble:Destroy()
			fx.bubble = nil
		end
		local handle = model:FindFirstChild("Root")
		if fireNow and handle then
			local gui = billboard("Tool", handle, 1.5, 1.5, 3.7)
			local back = Sticker.frame(gui, { name = "Back", color = UI.tomato })
			scaleCorner(back, 0.5)
			local stroke = Instance.new("UIStroke")
			stroke.Thickness = 2.5
			stroke.Color = UI.ink
			stroke.Parent = back
			Sticker.icon(back, "flame", {
				name = "Icon",
				size = UDim2.fromScale(0.74, 0.74),
				position = UDim2.fromScale(0.5, 0.5),
				anchor = Vector2.new(0.5, 0.5),
			})
			fx.bubble = gui
		end
		return
	end
	local contents = model:GetAttribute("Contents")
	local list = if typeof(contents) == "string" and contents ~= ""
		then string.split(contents, ",")
		else {}
	local show = model:GetAttribute("Kind") == "plate"
		and model:GetAttribute("Dirty") ~= true
		and #list > 0
	if fx.bubble then
		fx.bubble:Destroy()
		fx.bubble = nil
	end
	local root = model:FindFirstChild("Root")
	if not show or not root then
		return
	end

	local gui = billboard("Plate", root, 0.95 * #list + 0.3, 1.2, 2.3)
	local complete = Recipes.match(State.level().recipes, list) ~= nil
	local back =
		Sticker.frame(gui, { name = "Back", color = if complete then UI.mint else UI.paper })
	scaleCorner(back, 0.4)
	local stroke = Instance.new("UIStroke")
	stroke.Thickness = 2.5
	stroke.Color = UI.ink
	stroke.Parent = back
	local row = Sticker.frame(back, { name = "Row" })
	local layout = Instance.new("UIListLayout")
	layout.FillDirection = Enum.FillDirection.Horizontal
	layout.HorizontalAlignment = Enum.HorizontalAlignment.Center
	layout.VerticalAlignment = Enum.VerticalAlignment.Center
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.Parent = row
	for index, ingredient in list do
		local icon = Sticker.icon(row, Items.platedIcon(ingredient), {
			name = ingredient,
			size = UDim2.fromScale(0.92 / #list, 0.86),
			order = index,
		})
		local square = Instance.new("UIAspectRatioConstraint")
		square.Parent = icon
	end
	fx.bubble = gui
end

local function addItem(instance: Instance)
	if not instance:IsA("Model") or itemFx[instance] or not instance:IsDescendantOf(Workspace) then
		return
	end
	local fx: ItemFx = { model = instance, bubble = nil, connections = {} }
	itemFx[instance] = fx
	for _, name in { "Contents", "Dirty", "Kind" } do
		table.insert(
			fx.connections,
			instance:GetAttributeChangedSignal(name):Connect(function()
				refreshItem(fx)
			end)
		)
	end
	-- the root part can arrive a moment after the model itself
	task.spawn(function()
		if not instance:FindFirstChild("Root") then
			instance:WaitForChild("Root", 5)
		end
		if itemFx[instance] == fx then
			refreshItem(fx)
		end
	end)
end

local function removeItem(instance: Instance)
	local fx = itemFx[instance :: Model]
	if not fx then
		return
	end
	itemFx[instance :: Model] = nil
	for _, connection in fx.connections do
		connection:Disconnect()
	end
	if fx.bubble then
		fx.bubble:Destroy()
	end
end

-- A safety net, run once a second: anything that should have a label, bar or bubble and
-- has lost it (or never got one, because it arrived in pieces) is given one again.
local function heal()
	local broken: { World.Station } = {}
	for _, fx in stationFx do
		if fx.bar and fx.bar.Parent == nil then
			fx.bar, fx.fill, fx.badge = nil, nil, nil -- (the next frame draws a new one)
		end
		if fx.anchor.Parent == nil or (fx.label ~= nil and fx.label.Parent == nil) then
			table.insert(broken, fx.station)
		end
	end
	for _, station in broken do
		removeStation(station)
	end
	for _, station in World.stations do
		if not stationFx[station.model] then
			addStation(station)
		end
	end
	for _, instance in CollectionService:GetTagged(Config.TAG_ITEM) do
		local fx = if instance:IsA("Model") then itemFx[instance] else nil
		if not fx then
			addItem(instance)
		elseif fx.bubble and fx.bubble.Parent == nil then
			fx.bubble = nil
			refreshItem(fx)
		end
	end
end

-- Target highlight and button prompt ---------------------------------------------------------

-- Where the prompt goes, relative to the station: one step past it, straight away from
-- the chef (so beside it for a chef coming from the side, behind it otherwise).
function WorldFx.promptOffset(station: World.Station, chef: Vector3, hasBar: boolean): Vector3
	local delta = station.pos - chef
	local away: Vector3
	if math.abs(delta.X) > math.abs(delta.Z) then
		away = Vector3.new(if delta.X >= 0 then 1 else -1, 0, 0)
	else
		away = Vector3.new(0, 0, if delta.Z >= 0 then 1 else -1)
	end
	local half = Config.CELL / 2
	local reach: number
	if away.X ~= 0 then
		reach = half + PROMPT_WIDTH / 2 + 0.35 -- clear of the counter's edge
	elseif away.Z < 0 then
		-- behind a far counter is "up" the screen, where labels and bars already are
		reach = if hasBar then 4.5 else 3.7
	else
		reach = 3.3
	end
	return away * reach + Vector3.new(0, 0.4, 0)
end

local function promptRow(parent: Instance, name: string, order: number)
	local share = PROMPT_ROW / (PROMPT_ROW * 2 + PROMPT_GAP)
	local row = Sticker.frame(
		parent,
		{ name = name, size = UDim2.fromScale(1, share), order = order, color = UI.paper }
	)
	scaleCorner(row, 0.5)
	local stroke = Instance.new("UIStroke")
	stroke.Thickness = 2
	stroke.Color = UI.ink
	stroke.Parent = row
	local key = Sticker.text(row, {
		name = "Key",
		text = "",
		size = UDim2.fromScale(0.22, 0.76),
		position = UDim2.fromScale(0.035, 0.5),
		anchor = Vector2.new(0, 0.5),
		textColor = UI.white,
		font = Sticker.TITLE,
	})
	key.BackgroundColor3 = UI.ink
	key.BackgroundTransparency = 0
	key.TextScaled = true
	scaleCorner(key, 0.35)
	local text = Sticker.text(row, {
		name = "Text",
		text = "",
		size = UDim2.fromScale(0.68, 0.7),
		position = UDim2.fromScale(0.29, 0.5),
		anchor = Vector2.new(0, 0.5),
		font = Sticker.TITLE,
		xAlign = Enum.TextXAlignment.Left,
	})
	text.TextScaled = true
	promptRows[name] = { row = row, key = key, text = text }
end

local function refreshPrompt()
	local gui = promptGui
	local station = Input.target()
	if not gui then
		return
	end
	local device = Input.device()
	if not station or device == "touch" then
		gui.Enabled = false
		return
	end
	local prompt = Input.prompt()
	local keys = if device == "gamepad" then padKeys() else KEYS[device]
	local grab, use = promptRows.Grab, promptRows.Use
	grab.row.Visible = prompt.grab ~= nil
	grab.text.Text = prompt.grab or ""
	use.row.Visible = prompt.use ~= nil
	use.text.Text = prompt.use or ""
	for row, name in { [grab] = keys.grab, [use] = keys.use } do
		-- a key with a name ("SPACE") needs a wider cap than one with a letter
		local wide = (utf8.len(name) or #name) > 1
		row.key.Text = name
		row.key.Size = UDim2.fromScale(if wide then 0.43 else 0.22, 0.76)
		row.text.Position = UDim2.fromScale(if wide then 0.5 else 0.29, 0.5)
		row.text.Size = UDim2.fromScale(if wide then 0.47 else 0.68, 0.7)
	end

	local fx = stationFx[station.model]
	gui.Adornee = if fx then fx.anchor else nil
	local root = Local.root()
	gui.StudsOffsetWorldSpace = WorldFx.promptOffset(
		station,
		if root then root.Position else station.pos + station.face,
		fx ~= nil and fx.bar ~= nil
	)
	gui.Enabled = fx ~= nil and (prompt.grab ~= nil or prompt.use ~= nil)
end

local function onTargetChanged(station: World.Station?)
	local glow = highlight
	if not glow or glow.Parent == nil then
		-- the previous one went down with the kitchen it was parented to
		local created = Instance.new("Highlight")
		created.Name = "OrderUpTarget"
		created.FillColor = UI.white
		created.FillTransparency = 0.7
		created.OutlineColor = UI.white
		created.OutlineTransparency = 0
		created.DepthMode = Enum.HighlightDepthMode.Occluded
		glow = created
		highlight = created
	end
	local shine = glow :: Highlight
	if station then
		shine.Adornee = station.model
		shine.Parent = station.model
		shine.Enabled = true
	else
		shine.Enabled = false
	end
	refreshPrompt()
end

-- Bursts and pop-ups -------------------------------------------------------------------

local function emitter(
	name: string,
	texture: string,
	color: ColorSequence,
	setup: (ParticleEmitter) -> ()
)
	local host = burst
	if not host then
		return
	end
	local created = Instance.new("ParticleEmitter")
	created.Name = name
	created.Texture = texture
	created.Color = color
	created.Enabled = false
	created.LightEmission = 0.3
	created.SpreadAngle = Vector2.new(180, 180)
	setup(created)
	created.Parent = host
	emitters[name] = created
end

local function emit(name: string, position: Vector3, count: number)
	local host, particles = burst, emitters[name]
	if host and particles then
		host.CFrame = CFrame.new(position)
		particles:Emit(count)
	end
end

local function popup(position: Vector3, text: string, sub: string?, color: Color3)
	local parent = anchors
	if not parent then
		return
	end
	local anchor = Instance.new("Attachment")
	anchor.WorldPosition = position
	anchor.Parent = parent
	local gui = billboard("Popup", anchor, 7, 2.6, 2.5)
	local main = Sticker.text(gui, {
		name = "Main",
		text = text,
		size = UDim2.fromScale(1, 0.62),
		textColor = color,
		font = Sticker.TITLE,
		outline = 3,
	})
	main.TextScaled = true
	local labels = { main }
	if sub then
		local second = Sticker.text(gui, {
			name = "Sub",
			text = sub,
			size = UDim2.fromScale(1, 0.36),
			position = UDim2.fromScale(0, 0.64),
			textColor = UI.white,
			font = Sticker.TITLE,
			outline = 2.5,
		})
		second.TextScaled = true
		table.insert(labels, second)
	end
	Sticker.tween(gui, TweenInfo.new(1.1, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
		StudsOffsetWorldSpace = Vector3.new(0, 6, 0),
	})
	task.delay(0.7, function()
		for _, label in labels do
			Sticker.tween(label, Sticker.SMOOTH, { TextTransparency = 1 })
			local stroke = label:FindFirstChildOfClass("UIStroke")
			if stroke then
				Sticker.tween(stroke, Sticker.SMOOTH, { Transparency = 1 })
			end
		end
		task.delay(0.4, function()
			gui:Destroy()
			anchor:Destroy()
		end)
	end)
end

local function characterOf(userId: number): Model?
	if userId == Local.userId() then
		return Local.character()
	end
	local player = Players:GetPlayerByUserId(userId)
	return if player then player.Character else nil
end

-- Something thrown: a bright blob that arcs from hand to landing in a blink. (The item
-- itself is moved by the server; this is only the eye's way of following it.)
local function streak(from: Vector3, to: Vector3)
	local ball = Instance.new("Part")
	ball.Name = "Thrown"
	ball.Shape = Enum.PartType.Ball
	ball.Size = Vector3.new(0.9, 0.9, 0.9)
	ball.Material = Enum.Material.Neon
	ball.Color = UI.sun
	ball.Anchored = true
	ball.CanCollide = false
	ball.CanQuery = false
	ball.CanTouch = false
	ball.Position = from
	ball.Parent = anchors
	local started = os.clock()
	local flight = 0.22
	local connection: RBXScriptConnection
	connection = Local.Frame:Connect(function()
		local along = math.min(1, (os.clock() - started) / flight)
		local flat = from:Lerp(to, along)
		ball.Position = flat + Vector3.new(0, math.sin(along * math.pi) * 2.2, 0)
		ball.Transparency = along * 0.5
		if along >= 1 then
			connection:Disconnect()
			ball:Destroy()
		end
	end)
end

local SOUNDS: { [string]: string } = {
	throw = "dash",
	catch = "grab",
	throw_lost = "trash",
	grab = "grab",
	place = "place",
	plate_add = "plate_add",
	plate_back = "plate_back",
	trash = "trash",
	cook_done = "cook_done",
	burn_warn = "burn_warn",
	burnt = "burnt",
	fire = "fire_start",
	fire_out = "fire_out",
	chop_done = "chop_done",
	wash_done = "wash_done",
	serve = "serve",
	wrong = "wrong",
	order_new = "order_new",
	order_expire = "order_expire",
	portal = "portal",
	shuffle = "shuffle",
	slide = "slide",
	haunt = "shuffle",
	raid = "dizzy",
	flare = "fire_start",
	boost = "boost",
	gadget_cat = "meow",
	gadget_bell = "dinner_bell",
	gadget_spray = "sparkle_spray",
	gadget_chicken = "chicken",
}

-- What a station says when a kitchen's twist has it shut.
local CLOSED: { [string]: { string } } = {
	pass = { "Closed!", "Try the other window" },
	crate = { "Shut!", "The other pantry is open" },
	sink = { "No water!", "Wait for the tap" },
	counter = { "Covered!", "Wait for the cases to lift" },
}

-- What a gadget says when it goes off, and when it will not.
local GADGET_USED: { [string]: { string } } = {
	gadget_cat = { "Lucky!", "Double tips for 20 seconds" },
	gadget_bell = { "Ding ding!", "+12s on every ticket" },
	gadget_spray = { "Sparkling!", "Every dirty plate is clean" },
	gadget_chicken = { "BAWK!", "Controls flipped" },
}
local GADGET_REFUSED: { [string]: string } = {
	gadget_wait = "Still resting",
	gadget_idle = "Works during a round",
	gadget_fail = "Didn't work - try again",
}
local GADGET_NOTHING: { [string]: string } = {
	spray = "No dirty plates to clean",
	bell = "Nobody has been kept waiting",
}

-- A sound for picking something up that suits where it came from.
local function grabSound(station: World.Station?): string
	local kind = station and station.kind
	if kind == "crate" then
		return "crate"
	elseif kind == "return" then
		return "plate_stack"
	elseif kind == "rack" or kind == "sink" then
		return "plate_pick"
	end
	return "grab"
end

local function placeSound(station: World.Station?): string
	local kind = station and station.kind
	if kind == "grill" then
		return "sear"
	elseif kind == "pot" then
		return "plop"
	elseif kind == "sink" or kind == "return" then
		return "plate_stack"
	end
	return "place"
end

-- A gadget went off, or would not: say so over it.
local function onGadgetFx(name: string, station: World.Station?, mine: boolean): boolean
	local used = GADGET_USED[name]
	if used then
		if station then
			local gadget = Gadgets.get(station.ingredient)
			popup(station.pos, used[1], used[2], if gadget then gadget.color else UI.sun)
			emit("Sparkle", station.pos + Vector3.new(0, 1.2, 0), 24)
		end
		if name == "gadget_spray" then
			for _, fx in stationFx do
				local kind = fx.station.kind
				if kind == "sink" or kind == "rack" or kind == "return" then
					emit("Sparkle", fx.station.pos + Vector3.new(0, 1, 0), 14)
				end
			end
		elseif name == "gadget_chicken" then
			-- the attribute that flips the controls arrives beside this event
			task.delay(0.25, function()
				if Twist.flipped() then
					Audio.play("dizzy", 0.04)
					local root = Local.root()
					if root then
						popup(root.Position, "Whoa!", "Your controls are flipped", UI.tomato)
					end
				end
			end)
		end
		return true
	end
	if string.sub(name, 1, 7) ~= "gadget_" then
		return false
	end
	if not mine or not station then
		return true
	end
	local gadget = Gadgets.get(station.ingredient)
	if name == "gadget_lock" and gadget then
		-- not theirs yet: say what it needs, and offer it
		Audio.play("locked", 0.04)
		popup(
			station.pos,
			gadget.name,
			if gadget.pass then "Needs the game pass" else "Out of charges",
			UI.white
		)
		if gadget.pass then
			Shop.offer("pass", gadget.pass)
		elseif gadget.product and State.walletReady() then
			Shop.offer("product", gadget.product)
		end
	elseif name == "gadget_none" and gadget then
		Audio.play("wrong", 0.1)
		popup(station.pos, GADGET_NOTHING[gadget.id] or "Nothing to do", nil, UI.white)
	elseif GADGET_REFUSED[name] then
		Audio.play("wrong", 0.1)
		popup(station.pos, GADGET_REFUSED[name], nil, UI.white)
	end
	return true
end

local function onFx(name: unknown, stationId: unknown, playerId: unknown)
	if typeof(name) ~= "string" then
		return
	end
	local station = if typeof(stationId) == "number" then World.station(stationId) else nil
	local mine = playerId == Local.userId()

	if name == "deny" then
		-- only the chef who tried hears the "nope"
		if mine then
			Audio.play("wrong", 0.1)
		end
		return
	end
	if name == "closed" then
		-- something the twist has shut: tell the chef who tried what to do instead
		if mine then
			Audio.play("wrong", 0.1)
			if station then
				local said = CLOSED[station.kind] or CLOSED.pass
				popup(station.pos, said[1], said[2], UI.tomato)
			end
		end
		return
	end
	if onGadgetFx(name, station, mine) then
		local jingle = SOUNDS[name]
		if jingle then
			Audio.play(jingle, 0.03)
		end
		return
	end
	local sound = SOUNDS[name]
	if name == "grab" then
		sound = grabSound(station)
	elseif name == "place" then
		sound = placeSound(station)
	end
	if name == "burnt" then
		lastBurnt = os.clock()
	elseif name == "fire" and os.clock() - lastBurnt < 0.2 then
		sound = nil -- (the burner that just burnt its food: that whoosh covers both)
	end
	if sound then
		Audio.play(sound)
	end

	if station then
		local above = station.pos + Vector3.new(0, 1, 0)
		if name == "serve" or name == "cook_done" or name == "chop_done" or name == "wash_done" then
			emit("Sparkle", above, if name == "serve" then 26 else 10)
		elseif name == "trash" or name == "burnt" then
			emit("Puff", above, 10)
		elseif name == "fire" then
			popup(station.pos, "Fire!", "Spray it with the extinguisher", UI.tomato)
		elseif name == "fire_out" then
			emit("Puff", above, 22)
		end
	end
	if
		(name == "throw" or name == "throw_lost" or name == "bounce")
		and typeof(playerId) == "number"
	then
		local character = characterOf(playerId)
		local hrp = character and character:FindFirstChild("HumanoidRootPart")
		if hrp and hrp:IsA("BasePart") then
			local reach = Config.CELL * Config.THROW_RANGE
			local from = hrp.Position + Vector3.new(0, 1, 0)
			local to = if station
				then station.pos + Vector3.new(0, 1, 0)
				else from + hrp.CFrame.LookVector * reach
			if name == "throw" then
				streak(from, to)
			elseif name == "throw_lost" then
				emit("Puff", to, 14)
				if mine then
					popup(to, "Gone!", "Thrown clean out of the kitchen", UI.tomato)
				end
			elseif mine then
				Audio.play("wrong", 0.1)
			end
		end
	end
	if name == "portal" and typeof(playerId) == "number" then
		local character = characterOf(playerId)
		local hrp = character and character:FindFirstChild("HumanoidRootPart")
		if hrp and hrp:IsA("BasePart") then
			emit("Sparkle", hrp.Position - Vector3.new(0, 1.2, 0), 18)
		end
	elseif name == "shuffle" then
		for _, fx in stationFx do
			if fx.station.kind == "crate" then
				emit("Sparkle", fx.station.pos + Vector3.new(0, 1.4, 0), 6)
			end
		end
	elseif name == "haunt" then
		-- the poltergeist: a shimmer wherever something just landed
		for _, fx in stationFx do
			if fx.station.kind == "counter" and fx.station.model:GetAttribute("Item") ~= "" then
				emit("Sparkle", fx.station.pos + Vector3.new(0, 1.2, 0), 8)
			end
		end
	elseif name == "raided" and station then
		emit("Puff", station.pos + Vector3.new(0, 1, 0), 12)
		popup(station.pos, "Pinched!", "Plated food is safe", UI.tomato)
	elseif name == "flare" then
		for _, fx in stationFx do
			if fx.station.kind == "grill" or fx.station.kind == "pot" then
				emit("Puff", fx.station.pos + Vector3.new(0, 1.2, 0), 6)
			end
		end
	end
end

local function onScore(payload: unknown)
	if typeof(payload) ~= "table" then
		return
	end
	local view = payload :: Types.ScoreView
	local station = if typeof(view.stationId) == "number"
		then World.station(view.stationId)
		else nil
	if not station then
		return
	end
	if view.reason == "serve" then
		local tip: string? = nil
		if view.tip > 0 and view.multiplier > 1 then
			tip = string.format("+%d tip  x%d", view.tip, view.multiplier)
		elseif view.tip > 0 then
			tip = string.format("+%d tip", view.tip)
		end
		popup(station.pos, "+" .. tostring(view.delta), tip, UI.sun)
		if view.multiplier > 1 then
			Audio.play("tip", 0.03)
		elseif view.tip > 0 then
			Audio.play("coin", 0.06)
		end
	elseif view.reason == "wrong" then
		popup(station.pos, "Not on the menu!", nil, UI.tomato)
	end
end

-- Lifecycle ----------------------------------------------------------------------------

function WorldFx.init()
	guiFolder = Local.worldGui()

	-- Attachments only have a place in the world under a part, so the anchors that
	-- billboards hang from live on an invisible one at the origin.
	local holder = Instance.new("Part")
	holder.Name = "OrderUpAnchors"
	holder.Anchored = true
	holder.CanCollide = false
	holder.CanQuery = false
	holder.CanTouch = false
	holder.Transparency = 1
	holder.Size = Vector3.new(0.2, 0.2, 0.2)
	holder.CFrame = CFrame.identity
	holder.Parent = Workspace
	anchors = holder

	local host = Instance.new("Part")
	host.Name = "OrderUpBurst"
	host.Anchored = true
	host.CanCollide = false
	host.CanQuery = false
	host.CanTouch = false
	host.Transparency = 1
	host.Size = Vector3.new(0.5, 0.5, 0.5)
	host.Parent = holder
	burst = host
	emitter(
		"Sparkle",
		"rbxasset://textures/particles/sparkles_main.dds",
		ColorSequence.new(UI.sun, UI.white),
		function(p)
			p.Lifetime = NumberRange.new(0.4, 0.8)
			p.Speed = NumberRange.new(8, 16)
			p.Size = NumberSequence.new({
				NumberSequenceKeypoint.new(0, 0.9),
				NumberSequenceKeypoint.new(1, 0),
			})
			p.Acceleration = Vector3.new(0, -18, 0)
			p.LightEmission = 0.8
		end
	)
	emitter(
		"Puff",
		"rbxasset://textures/particles/smoke_main.dds",
		ColorSequence.new(UI.paper, UI.paperShade),
		function(p)
			p.Lifetime = NumberRange.new(0.35, 0.6)
			p.Speed = NumberRange.new(3, 7)
			p.Size = NumberSequence.new({
				NumberSequenceKeypoint.new(0, 0.8),
				NumberSequenceKeypoint.new(1, 2.2),
			})
			p.Transparency = NumberSequence.new({
				NumberSequenceKeypoint.new(0, 0.3),
				NumberSequenceKeypoint.new(1, 1),
			})
			p.LightEmission = 0
		end
	)

	-- the prompt beside the station you are facing
	local gui = billboard("Prompt", host, PROMPT_WIDTH, PROMPT_ROW * 2 + PROMPT_GAP, 0)
	gui.Enabled = false
	local stack = Sticker.frame(gui, { name = "Stack" })
	local layout = Instance.new("UIListLayout")
	layout.FillDirection = Enum.FillDirection.Vertical
	layout.VerticalAlignment = Enum.VerticalAlignment.Center
	layout.HorizontalAlignment = Enum.HorizontalAlignment.Center
	layout.Padding = UDim.new(PROMPT_GAP / (PROMPT_ROW * 2 + PROMPT_GAP), 0)
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.Parent = stack
	promptRows = {}
	promptRow(stack, "Use", 1)
	promptRow(stack, "Grab", 2)
	promptGui = gui

	World.StationAdded:Connect(addStation)
	World.StationRemoved:Connect(removeStation)
	World.StationChanged:Connect(onStationChanged)
	Input.TargetChanged:Connect(onTargetChanged)
	Input.DeviceChanged:Connect(refreshPrompt)
	Net.on("Fx", onFx)
	Net.on("Score", onScore)
end

function WorldFx.start()
	for _, station in World.stations do
		addStation(station)
	end
	CollectionService:GetInstanceAddedSignal(Config.TAG_ITEM):Connect(addItem)
	CollectionService:GetInstanceRemovedSignal(Config.TAG_ITEM):Connect(removeItem)
	for _, instance in CollectionService:GetTagged(Config.TAG_ITEM) do
		addItem(instance)
	end

	-- A kitchen's twist announces each change: shutters, lights, the bridge, the belt.
	local SHUTTERS = { windows = true, reverse = true, pantry = true, lids = true }
	local lastTwist = ""
	World.TwistChanged:Connect(function()
		local published = World.twist()
		local key = published.kind .. tostring(published.phase)
		local sameKitchen = string.sub(lastTwist, 1, #published.kind) == published.kind
		local changed = key ~= lastTwist and sameKitchen and lastTwist ~= ""
		lastTwist = key
		if not changed or not World.active() then
			return
		end
		if published.kind == "blackout" then
			Audio.play(if Twist.state().dark then "lights_off" else "lights_on", 0.02)
		elseif published.kind == "bridge" or published.kind == "gates" then
			Audio.play("bridge", 0.04)
		elseif SHUTTERS[published.kind] then
			Audio.play("window", 0.04)
		elseif published.kind == "pressure" then
			Audio.play(if Twist.state().water then "wash_done" else "locked", 0.04)
		elseif published.kind == "haunt" or published.kind == "raid" then
			-- (what they do when the warning ends makes its own noise)
			if Twist.state().warning then
				Audio.play("burn_warn", 0.04)
			end
		end
	end)

	local sinceRefresh = 0
	local sinceHeal = 0
	Local.Frame:Connect(function(dt: number)
		local now = State.now()
		local burning = false
		for _, fx in stationFx do
			if updateStation(fx, now) then
				burning = true
			end
		end
		-- (a kitchen frozen for the countdown or the results has nobody to warn)
		burning = burning and World.active()
		-- a kitchen on fire keeps saying so, and points at the extinguisher
		if burning ~= fireNow then
			fireNow = burning
			for _, fx in itemFx do
				if fx.model:GetAttribute("Kind") == "tool" then
					refreshItem(fx)
				end
			end
		end
		if burning and now - lastAlarm > 1.5 then
			lastAlarm = now
			Audio.play("burn_warn")
		end
		-- lights out: the crate labels go dark too, so chefs have to know their kitchen
		local dark = Twist.state().dark
		if dark ~= labelsHidden then
			labelsHidden = dark
			for _, fx in stationFx do
				if fx.label then
					fx.label.Enabled = not dark
				end
			end
		end
		sinceHeal += dt
		if sinceHeal > 1 then
			sinceHeal = 0
			heal()
		end
		-- what the buttons do depends on attributes that change under you; re-read a few times a second
		sinceRefresh += dt
		if sinceRefresh > 0.15 then
			sinceRefresh = 0
			refreshPrompt()
			for _, fx in stationFx do
				if fx.tagText then
					refreshGadget(fx, now)
				end
			end
		end
	end)
end

return WorldFx
