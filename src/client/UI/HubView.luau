--!strict
-- Plaza screens: a welcome hint, short notices, and the panel for the queue you are
-- standing in (who is here, who leads, and the leader's two buttons).

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Palette = require(Shared.Palette)
local Sticker = require(script.Parent.Sticker)

local HubView = {}

local UI = Palette.ui

HubView.WIDTH = 580
HubView.HEIGHT = 246

local MAX_ROWS = 4
local SIZE_NAMES = { "SOLO TABLE", "DUO TABLE", "TRIO TABLE", "SQUAD TABLE" }

export type Row = {
	root: Frame,
	dot: Frame,
	name: TextLabel,
	hat: ImageLabel,
}

export type View = {
	root: Frame,
	scale: UIScale,
	noticeRoot: Frame, -- its own screen: notices also show outside the plaza
	noticeScale: UIScale,
	welcome: Frame,
	panel: Frame,
	header: Frame,
	title: TextLabel,
	count: TextLabel,
	rows: { Row },
	status: TextLabel,
	lock: Sticker.Button,
	start: Sticker.Button,
	leave: Sticker.Button,
	lockChip: Frame,
	toast: Frame,
	toastText: TextLabel,
	toastToken: number,
	topInset: number,
	shown: boolean,
}

export type Callbacks = {
	onLock: () -> (),
	onStart: () -> (),
	onLeave: () -> (),
}

export type Member = { name: string, color: Color3, leader: boolean, me: boolean }

export type Model = {
	size: number,
	members: { Member }, -- leader first
	leading: boolean,
	friendsOnly: boolean,
	state: string, -- "open" | "countdown" | "launching"
	secondsLeft: number,
}

local function memberRow(parent: Instance, index: number): Row
	local root = Sticker.frame(parent, {
		name = "Chef" .. index,
		size = UDim2.new(1, 0, 0, 32),
		order = index,
		z = 3,
	})
	local dot = Sticker.frame(root, {
		name = "Dot",
		size = UDim2.fromOffset(18, 18),
		position = UDim2.fromOffset(2, 7),
		color = UI.paperShade,
		z = 4,
	})
	Sticker.corner(dot, 9)
	Sticker.stroke(dot, 2)
	local name = Sticker.text(root, {
		name = "Name",
		text = "",
		size = UDim2.new(1, -60, 1, 0),
		position = UDim2.fromOffset(30, 0),
		textSize = 18,
		xAlign = Enum.TextXAlignment.Left,
		z = 4,
	})
	name.TextTruncate = Enum.TextTruncate.AtEnd
	local hat = Sticker.icon(root, "chef_hat", {
		name = "Leader",
		size = UDim2.fromOffset(26, 26),
		position = UDim2.new(1, -2, 0, 3),
		anchor = Vector2.new(1, 0),
		z = 4,
		visible = false,
	})
	return { root = root, dot = dot, name = name, hat = hat }
end

function HubView.build(parent: Instance?, callbacks: Callbacks): View
	local root, scale = Sticker.screen(parent, "Hub")
	root.Visible = false

	-- Welcome hint, bottom centre (where the queue panel shows once you are in one) --
	local welcome, welcomeFace = Sticker.card(root, {
		name = "Welcome",
		size = UDim2.fromOffset(500, 78),
		position = UDim2.new(0.5, 0, 1, -18),
		anchor = Vector2.new(0.5, 1),
		radius = 18,
		depth = 6,
	})
	Sticker.text(welcomeFace, {
		name = "Title",
		text = "Step onto a table to queue up",
		size = UDim2.new(1, -24, 0, 34),
		position = UDim2.fromOffset(12, 6),
		textSize = 24,
		font = Sticker.TITLE,
		z = 3,
	})
	Sticker.text(welcomeFace, {
		name = "Sub",
		text = "Solo, Duo, Trio or Squad - the first chef in leads the party.",
		size = UDim2.new(1, -24, 0, 24),
		position = UDim2.fromOffset(12, 40),
		textSize = 15,
		textColor = UI.inkSoft,
		z = 3,
	})

	-- Short notices ("That table is full") -------------------------------------------
	local noticeRoot, noticeScale = Sticker.screen(parent, "Notice", 20)
	local toast = Sticker.frame(noticeRoot, {
		name = "Toast",
		size = UDim2.fromOffset(440, 46),
		position = UDim2.new(0.5, 0, 0, 14),
		anchor = Vector2.new(0.5, 0),
		color = UI.tomato,
		z = 20,
		visible = false,
	})
	Sticker.corner(toast, 16)
	Sticker.stroke(toast, 3)
	local toastText = Sticker.text(toast, {
		name = "Text",
		text = "",
		textSize = 19,
		textColor = UI.white,
		font = Sticker.TITLE,
		outline = 2,
		z = 21,
	})

	-- Queue panel, bottom centre -----------------------------------------------------
	local panel, face = Sticker.card(root, {
		name = "Queue",
		size = UDim2.fromOffset(HubView.WIDTH, HubView.HEIGHT),
		position = UDim2.new(0.5, 0, 1, HubView.HEIGHT + 40),
		anchor = Vector2.new(0.5, 1),
		radius = 22,
		depth = 7,
	})

	local header = Sticker.frame(face, {
		name = "Header",
		size = UDim2.new(1, -12, 0, 42),
		position = UDim2.fromOffset(6, 6),
		color = UI.sun,
		z = 3,
	})
	Sticker.corner(header, 16)
	Sticker.stroke(header, 2)
	local title = Sticker.text(header, {
		name = "Title",
		text = "",
		size = UDim2.new(0.6, 0, 1, 0),
		position = UDim2.fromOffset(14, 0),
		textSize = 24,
		textColor = UI.white,
		font = Sticker.TITLE,
		xAlign = Enum.TextXAlignment.Left,
		outline = 2.5,
		z = 4,
	})
	local count = Sticker.text(header, {
		name = "Count",
		text = "",
		size = UDim2.new(0.4, -14, 1, 0),
		position = UDim2.new(0.6, 0, 0, 0),
		textSize = 20,
		textColor = UI.white,
		font = Sticker.TITLE,
		xAlign = Enum.TextXAlignment.Right,
		outline = 2.5,
		z = 4,
	})

	local list = Sticker.frame(face, {
		name = "Chefs",
		size = UDim2.fromOffset(280, MAX_ROWS * 34),
		position = UDim2.fromOffset(18, 58),
		z = 3,
	})
	Sticker.list(list, Enum.FillDirection.Vertical, 2)
	local rows: { Row } = {}
	for index = 1, MAX_ROWS do
		rows[index] = memberRow(list, index)
	end
	-- a queued chef stays put on the table: this is the way off it
	local leave = Sticker.button(face, {
		name = "Leave",
		size = UDim2.fromOffset(170, 34),
		position = UDim2.fromOffset(18, 198),
		color = UI.tomato,
		text = "Leave queue",
		textSize = 17,
		textColor = UI.white,
		radius = 11,
		depth = 4,
		onActivated = callbacks.onLeave,
	})

	local status = Sticker.text(face, {
		name = "Status",
		text = "",
		size = UDim2.fromOffset(244, 40),
		position = UDim2.fromOffset(318, 54),
		textSize = 18,
		font = Sticker.TITLE,
		wrap = true,
		z = 3,
	})
	local lock = Sticker.button(face, {
		name = "Lock",
		size = UDim2.fromOffset(244, 42),
		position = UDim2.fromOffset(318, 112),
		color = UI.paperShade,
		icon = "lock",
		iconSize = 24,
		text = "Friends only: Off",
		textSize = 18,
		radius = 12,
		depth = 5,
		onActivated = callbacks.onLock,
	})
	local start = Sticker.button(face, {
		name = "Start",
		size = UDim2.fromOffset(244, 50),
		position = UDim2.fromOffset(318, 174),
		color = UI.mint,
		text = "Start now",
		textSize = 24,
		radius = 14,
		depth = 6,
		onActivated = callbacks.onStart,
	})
	-- what everyone but the leader sees in place of the lock button
	local lockChip = Sticker.frame(face, {
		name = "LockChip",
		size = UDim2.fromOffset(176, 34),
		position = UDim2.fromOffset(352, 118),
		color = UI.paperShade,
		z = 3,
		visible = false,
	})
	Sticker.corner(lockChip, 12)
	Sticker.stroke(lockChip, 2)
	Sticker.icon(lockChip, "lock", {
		name = "Icon",
		size = UDim2.fromOffset(24, 24),
		position = UDim2.fromOffset(8, 5),
		z = 4,
	})
	Sticker.text(lockChip, {
		name = "Text",
		text = "Friends only",
		size = UDim2.new(1, -40, 1, 0),
		position = UDim2.fromOffset(36, 0),
		textSize = 17,
		font = Sticker.TITLE,
		xAlign = Enum.TextXAlignment.Left,
		z = 4,
	})

	return {
		root = root,
		scale = scale,
		noticeRoot = noticeRoot,
		noticeScale = noticeScale,
		welcome = welcome,
		panel = panel,
		header = header,
		title = title,
		count = count,
		rows = rows,
		status = status,
		lock = lock,
		start = start,
		leave = leave,
		lockChip = lockChip,
		toast = toast,
		toastText = toastText,
		toastToken = 0,
		topInset = 0,
		shown = false,
	}
end

-- Keeps the notice clear of Roblox's own buttons.
function HubView.setTopInset(view: View, inset: number)
	view.topInset = inset
	view.toast.Position = UDim2.new(0.5, 0, 0, 14 + inset)
end

local function statusText(model: Model): string
	if model.state == "launching" then
		return "Opening your kitchen..."
	elseif model.state == "countdown" then
		return "Leaving in " .. math.max(1, math.ceil(model.secondsLeft)) .. "..."
	end
	local missing = model.size - #model.members
	if missing <= 0 then
		return "Everyone is here!"
	end
	local waiting = "Waiting for "
		.. missing
		.. (if missing == 1 then " more chef" else " more chefs")
	if model.secondsLeft > 0 then
		-- (the queue leaves with whoever is here when its wait runs out)
		return waiting .. " - starting in " .. math.ceil(model.secondsLeft)
	end
	return waiting
end

function HubView.update(view: View, model: Model)
	local color = Palette.queues[math.clamp(model.size, 1, #Palette.queues)]
	view.header.BackgroundColor3 = color
	view.title.Text = SIZE_NAMES[model.size] or "TABLE"
	view.count.Text = #model.members .. " / " .. model.size

	for index, row in view.rows do
		local member = model.members[index]
		row.root.Visible = index <= model.size
		if member then
			row.dot.BackgroundColor3 = member.color
			row.name.Text = if member.me then member.name .. " (you)" else member.name
			row.name.TextColor3 = UI.ink
			row.name.TextTransparency = 0
			row.hat.Visible = member.leader
		else
			row.dot.BackgroundColor3 = UI.paperShade
			row.name.Text = "Open seat"
			row.name.TextColor3 = UI.inkSoft
			row.name.TextTransparency = 0.35
			row.hat.Visible = false
		end
	end

	view.status.Text = statusText(model)

	local open = model.state == "open"
	local group = model.size > 1
	view.lock.root.Visible = model.leading and group
	view.lock.setText(if model.friendsOnly then "Friends only: On" else "Friends only: Off")
	view.lock.setColor(if model.friendsOnly then UI.grape else UI.paperShade)
	view.lock.setEnabled(model.state ~= "launching")
	view.lockChip.Visible = not model.leading and model.friendsOnly

	-- a solo table leaves by itself; a bigger one can leave early if the leader says so
	view.start.root.Visible = model.leading and group
	view.start.setEnabled(open)
	view.start.setText(if open then "Start now" else "Starting...")
	view.leave.setEnabled(model.state ~= "launching")
end

-- Slides the queue panel in from below (and hides the welcome hint), or back out.
function HubView.setQueueShown(view: View, shown: boolean)
	if view.shown == shown then
		return
	end
	view.shown = shown
	view.welcome.Visible = not shown
	local rest = UDim2.new(0.5, 0, 1, -12)
	local away = UDim2.new(0.5, 0, 1, HubView.HEIGHT + 40)
	if shown then
		view.panel.Position = away
		Sticker.tween(view.panel, Sticker.POP, { Position = rest })
	else
		Sticker.tween(view.panel, Sticker.SMOOTH, { Position = away })
	end
end

function HubView.showToast(view: View, text: string, color: Color3?)
	view.toastToken += 1
	local token = view.toastToken
	view.toastText.Text = text
	view.toast.BackgroundColor3 = color or UI.tomato
	view.toast.Visible = true
	Sticker.pop(view.toast, 1.15)
	task.delay(2.8, function()
		if view.toastToken == token then
			view.toast.Visible = false
		end
	end)
end

return HubView
