--!strict
-- The plaza on the client: a floating sign over every queue pad (who is in, locked or
-- not, countdown) and the panel for the queue this player is standing in. Everything
-- shown comes from attributes the server keeps on the pad models; the only requests
-- sent are the leader's two buttons.

local CollectionService = game:GetService("CollectionService")
local ContextActionService = game:GetService("ContextActionService")
local GuiService = game:GetService("GuiService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared.Config)
local Net = require(Shared.Net)
local Palette = require(Shared.Palette)
local Signal = require(Shared.Util.Signal)

local Local = require(script.Parent.Parent.Local)
local State = require(script.Parent.Parent.State)
local HubView = require(script.Parent.Parent.UI.HubView)
local Sticker = require(script.Parent.Parent.UI.Sticker)
local Audio = require(script.Parent.Audio)

local Plaza = {}

local UI = Palette.ui

local TOPBAR_FALLBACK = 58
local SIGN_WIDTH, SIGN_HEIGHT, SIGN_LIFT = 11.4, 3.8, 9.2 -- studs

local NOTICES: { [string]: string } = {
	queue_full = "That table is full",
	queue_friends = "That table is friends only",
	queue_busy = "That table is just leaving",
	queue_left = "You left the queue",
	launch_failed = "Couldn't open a kitchen - step off and try again",
	leave_failed = "Couldn't get back to the plaza - try again",
	shop_poor = "Not enough coins for that",
	shop_failed = "The shop didn't answer - try again",
	shop_bought = "Boost bought!",
	shop_thanks = "Thank you! It's all yours",
	donate_thanks = "Thank you for the tip! (It gives nothing in game.)",
	shop_pending = "Still saving your purchase - it won't be lost",
	boost_failed = "Couldn't use your boost - it's still yours",
}
-- Notices that are good news: shown in green, and without the "nope" sound.
local GOOD: { [string]: boolean } = { shop_bought = true, shop_thanks = true, donate_thanks = true }

export type Queue = {
	id: number,
	size: number,
	members: { number }, -- user ids, leader first
	friendsOnly: boolean,
	state: string, -- "open" | "countdown" | "launching"
	launchAt: number,
}

type Sign = {
	model: Model,
	gui: BillboardGui,
	card: Frame,
	hats: { ImageLabel },
	lock: ImageLabel,
	badge: Frame,
	number: TextLabel,
}

-- Fired when the queue this player stands in changes (joined, left, or its details).
Plaza.QueueChanged = Signal.new() :: Signal.Signal<>

local view: HubView.View? = nil
local signFolder: Instance? = nil
local signs: { [Instance]: Sign } = {}
local mine: Queue? = nil

function Plaza.view(): HubView.View?
	return view
end

-- The queue this player is standing in, if any.
function Plaza.queue(): Queue?
	return mine
end

function Plaza.leading(): boolean
	local queue = mine
	return queue ~= nil and queue.members[1] == Local.userId()
end

local function readQueue(model: Model): Queue?
	local id = model:GetAttribute("PadId")
	local size = model:GetAttribute("Size")
	if typeof(id) ~= "number" or typeof(size) ~= "number" then
		return nil
	end
	local members: { number } = {}
	local raw = model:GetAttribute("Members")
	if typeof(raw) == "string" and raw ~= "" then
		for _, piece in string.split(raw, ",") do
			local userId = tonumber(piece)
			if userId then
				table.insert(members, userId)
			end
		end
	end
	local state = model:GetAttribute("State")
	local launchAt = model:GetAttribute("LaunchAt")
	return {
		id = id,
		size = size,
		members = members,
		friendsOnly = model:GetAttribute("FriendsOnly") == true,
		state = if typeof(state) == "string" then state else "open",
		launchAt = if typeof(launchAt) == "number" then launchAt else 0,
	}
end

-- Pad signs ----------------------------------------------------------------------------

local function scaleCorner(target: Instance, scale: number)
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(scale, 0)
	corner.Parent = target
end

local function buildSign(model: Model, size: number): Sign?
	local adornee = model.PrimaryPart
	if not adornee then
		return nil
	end
	local color = Palette.queues[math.clamp(size, 1, #Palette.queues)]

	local gui = Instance.new("BillboardGui")
	gui.Name = "QueueSign" .. tostring(model:GetAttribute("PadId"))
	gui.Adornee = adornee
	gui.Size = UDim2.fromScale(SIGN_WIDTH, SIGN_HEIGHT)
	gui.StudsOffsetWorldSpace = Vector3.new(0, SIGN_LIFT, 0)
	gui.AlwaysOnTop = true
	gui.LightInfluence = 0
	gui.ResetOnSpawn = false
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	gui.Parent = signFolder

	-- ink slab with a paper card inset on it: an outline that scales with the sign
	local slab = Sticker.frame(gui, { name = "Slab", color = UI.ink })
	scaleCorner(slab, 0.34)
	local card = Sticker.frame(slab, {
		name = "Card",
		size = UDim2.fromScale(0.955, 0.86),
		position = UDim2.fromScale(0.5, 0.47),
		anchor = Vector2.new(0.5, 0.5),
		color = UI.paper,
		z = 2,
	})
	scaleCorner(card, 0.32)
	local strip = Sticker.frame(card, {
		name = "Strip",
		size = UDim2.fromScale(1, 0.2),
		position = UDim2.fromScale(0, 0.8),
		color = color,
		z = 2,
	})
	scaleCorner(strip, 0.5)

	local hats: { ImageLabel } = {}
	local icon = SIGN_HEIGHT * 0.62 / SIGN_WIDTH -- a square, as a fraction of the width
	for index = 1, size do
		hats[index] = Sticker.icon(card, "chef_hat", {
			name = "Seat" .. index,
			size = UDim2.fromScale(icon / 0.955, 0.62 / 0.86),
			position = UDim2.fromScale(0.5 + (index - (size + 1) / 2) * 0.235, 0.42),
			anchor = Vector2.new(0.5, 0.5),
			z = 3,
		})
	end
	local lock = Sticker.icon(card, "lock", {
		name = "Lock",
		size = UDim2.fromScale(icon * 0.8 / 0.955, 0.5 / 0.86),
		position = UDim2.fromScale(0.9, 0.42),
		anchor = Vector2.new(0.5, 0.5),
		z = 3,
		visible = false,
	})
	local badge = Sticker.frame(card, {
		name = "Countdown",
		size = UDim2.fromScale(icon * 0.95 / 0.955, 0.6 / 0.86),
		position = UDim2.fromScale(0.105, 0.42),
		anchor = Vector2.new(0.5, 0.5),
		color = UI.tomato,
		z = 3,
		visible = false,
	})
	scaleCorner(badge, 0.5)
	local number = Sticker.text(badge, {
		name = "Number",
		text = "",
		size = UDim2.fromScale(0.8, 0.8),
		position = UDim2.fromScale(0.5, 0.5),
		anchor = Vector2.new(0.5, 0.5),
		textColor = UI.white,
		font = Sticker.TITLE,
		z = 4,
	})
	number.TextScaled = true

	return {
		model = model,
		gui = gui,
		card = card,
		hats = hats,
		lock = lock,
		badge = badge,
		number = number,
	}
end

local function refreshSign(sign: Sign, queue: Queue, now: number)
	-- a hat for each place in the queue, in the colour that chef will cook in: the
	-- first in is red, then green, blue, yellow
	local colors = Palette.chefs
	for index, hat in sign.hats do
		local filled = index <= #queue.members
		hat.ImageTransparency = if filled then 0 else 0.72
		hat.ImageColor3 = if filled then colors[(index - 1) % #colors + 1] else UI.white
	end
	sign.lock.Visible = queue.friendsOnly
	sign.card.BackgroundColor3 = if queue.friendsOnly then UI.paperShade else UI.paper
	if queue.state == "countdown" or (queue.state == "open" and queue.launchAt > 0) then
		sign.badge.Visible = true
		sign.number.Text = tostring(math.max(1, math.ceil(queue.launchAt - now)))
	elseif queue.state == "launching" then
		sign.badge.Visible = true
		sign.number.Text = "GO"
	else
		sign.badge.Visible = false
	end
end

-- The queue panel ------------------------------------------------------------------------

local function refreshPanel()
	local hub = view
	if not hub then
		return
	end
	local inHub = State.phase() == "hub"
	hub.root.Visible = inHub
	local queue = mine
	HubView.setQueueShown(hub, inHub and queue ~= nil)
	if not inHub or not queue then
		return
	end
	local me = Local.userId()
	local colors = Palette.chefs
	local members: { HubView.Member } = {}
	for index, userId in queue.members do
		members[index] = {
			name = Local.nameOf(userId),
			color = colors[(index - 1) % #colors + 1], -- (their place in the queue)
			leader = index == 1,
			me = userId == me,
		}
	end
	HubView.update(hub, {
		size = queue.size,
		members = members,
		leading = queue.members[1] == me,
		friendsOnly = queue.friendsOnly,
		state = queue.state,
		secondsLeft = queue.launchAt - State.now(),
	})
end

-- Re-reads every pad: refreshes its sign and works out which queue (if any) is ours.
local function refreshAll()
	local me = Local.userId()
	local now = State.now()
	local found: Queue? = nil
	for _, sign in signs do
		local queue = readQueue(sign.model)
		if queue then
			refreshSign(sign, queue, now)
			if table.find(queue.members, me) then
				found = queue
			end
		end
	end
	local before = mine
	mine = found
	if found and found.state == "launching" and not (before and before.state == "launching") then
		Audio.play("launch", 0.02) -- off to the kitchen
	end
	if (before == nil) ~= (found == nil) then
		Audio.play(if found then "queue_join" else "queue_leave", 0.03)
	end
	refreshPanel()
	Plaza.QueueChanged:Fire()
end

local function addPad(instance: Instance)
	if signs[instance] or not instance:IsA("Model") or not instance:IsDescendantOf(Workspace) then
		return
	end
	local size = instance:GetAttribute("Size")
	local sign = if typeof(size) == "number" then buildSign(instance, size) else nil
	if not sign then
		return
	end
	signs[instance] = sign
	instance.AttributeChanged:Connect(function()
		if signs[instance] then
			refreshAll()
		end
	end)
	refreshAll()
end

local function removePad(instance: Instance)
	local sign = signs[instance]
	if sign then
		signs[instance] = nil
		sign.gui:Destroy()
		refreshAll()
	end
end

-- Requests --------------------------------------------------------------------------------

local function toggleLock()
	local queue = mine
	if queue and Plaza.leading() and queue.state ~= "launching" then
		Net.fire("QueueLock", not queue.friendsOnly)
		Audio.play("ui_toggle", 0.04)
	end
end

local function startNow()
	local queue = mine
	if queue and Plaza.leading() and queue.state == "open" then
		Net.fire("QueueStart")
	end
end

local function leaveQueue()
	local queue = mine
	if queue and queue.state ~= "launching" then
		Net.fire("QueueLeave")
	end
end

local function onNotice(code: unknown)
	local hub = view
	if not hub or typeof(code) ~= "string" then
		return
	end
	local text = NOTICES[code :: string]
	if text then
		local good = GOOD[code :: string] == true
		HubView.showToast(hub, text, if good then UI.mintDark else nil)
		if not good then
			Audio.play("wrong", 0.05)
		end
	end
end

-- A short notice along the top of the screen (green when it is good news).
function Plaza.toast(text: string, good: boolean?)
	local hub = view
	if hub then
		HubView.showToast(hub, text, if good then UI.mintDark else nil)
		if not good then
			Audio.play("wrong", 0.05)
		end
	end
end

local function topbarHeight(): number
	local ok, inset = pcall(function(): Rect
		return GuiService.TopbarInset
	end)
	local height = if ok then inset.Height else 0
	return if height > 0 then height else TOPBAR_FALLBACK
end

-- Lifecycle -------------------------------------------------------------------------------

function Plaza.init()
	signFolder = Local.worldGui()

	local gui = Local.screen("OrderUpHub", 8)
	local hub =
		HubView.build(gui, { onLock = toggleLock, onStart = startNow, onLeave = leaveQueue })
	view = hub
	Local.onViewport(function(viewport)
		local fit = Sticker.fit(viewport)
		Sticker.setFit(hub.root, hub.scale, fit)
		Sticker.setFit(hub.noticeRoot, hub.noticeScale, fit)
		HubView.setTopInset(hub, topbarHeight() / fit)
	end)

	CollectionService:GetInstanceAddedSignal(Config.TAG_PAD):Connect(addPad)
	CollectionService:GetInstanceRemovedSignal(Config.TAG_PAD):Connect(removePad)
	Net.on("Notice", onNotice)
	State.Changed:Connect(function(name)
		if name == "Phase" then
			refreshAll()
		end
	end)
end

-- A pad button that only acts (and only swallows the press) while leading a queue.
local function bindPad(name: string, key: Enum.KeyCode, action: () -> ())
	ContextActionService:BindActionAtPriority(name, function(_, state: Enum.UserInputState)
		if State.phase() ~= "hub" or not Plaza.leading() then
			return Enum.ContextActionResult.Pass
		end
		if state == Enum.UserInputState.Begin then
			action()
		end
		return Enum.ContextActionResult.Sink
	end, false, Enum.ContextActionPriority.High.Value + 1, key)
end

function Plaza.start()
	for _, instance in CollectionService:GetTagged(Config.TAG_PAD) do
		addPad(instance)
	end
	refreshAll()

	if RunService:IsClient() then
		bindPad("OrderUpPadQueueStart", Enum.KeyCode.ButtonY, startNow)
		bindPad("OrderUpPadQueueLock", Enum.KeyCode.ButtonX, toggleLock)
		-- anyone queued can leave, not only the leader
		ContextActionService:BindActionAtPriority(
			"OrderUpPadQueueLeave",
			function(_, state: Enum.UserInputState)
				if State.phase() ~= "hub" or not mine then
					return Enum.ContextActionResult.Pass
				end
				if state == Enum.UserInputState.Begin then
					leaveQueue()
				end
				return Enum.ContextActionResult.Sink
			end,
			false,
			Enum.ContextActionPriority.High.Value + 1,
			Enum.KeyCode.ButtonB
		)
	end

	-- countdowns tick without the server having to say so
	local lastSecond = -1
	Local.Frame:Connect(function()
		if State.phase() ~= "hub" then
			return
		end
		local now = State.now()
		local second = math.floor(now * 4)
		if second == lastSecond then
			return
		end
		lastSecond = second
		for _, sign in signs do
			local queue = readQueue(sign.model)
			if queue and queue.launchAt > 0 then
				refreshSign(sign, queue, now)
			end
		end
		local queue = mine
		if queue and queue.launchAt > 0 then
			refreshPanel()
		end
	end)
end

-- For tests and tooling: what the buttons do.
function Plaza._debug()
	return { toggleLock = toggleLock, startNow = startNow, signs = signs }
end

return Plaza
