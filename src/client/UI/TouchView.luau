--!strict
-- On-screen buttons for phones and tablets, clustered under the right thumb.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Assets = require(Shared.Assets)
local Palette = require(Shared.Palette)
local Sticker = require(script.Parent.Sticker)

local TouchView = {}

local UI = Palette.ui

export type View = {
	root: Frame,
	scale: UIScale,
	cluster: Frame,
	grab: Sticker.Button,
	use: Sticker.Button,
	throw: Sticker.Button,
	shout: Sticker.Button,
}

export type Callbacks = {
	onGrab: () -> (),
	onUse: () -> (),
	onThrow: () -> (),
	onShout: () -> (),
}

local function iconOr(name: string, fallback: string): string
	return if (Assets.icons :: { [string]: any })[name] then name else fallback
end

local function round(
	parent: Instance,
	name: string,
	size: number,
	x: number,
	y: number,
	color: Color3,
	icon: string,
	action: () -> ()
): Sticker.Button
	local button = Sticker.button(parent, {
		name = name,
		size = UDim2.fromOffset(size, size + 6),
		position = UDim2.new(1, -x, 1, -y),
		anchor = Vector2.new(1, 1),
		color = color,
		icon = icon,
		iconSize = math.floor(size * 0.58),
		radius = math.floor(size / 2),
		depth = 7,
	})
	-- act on touch-down: waiting for the release feels sluggish mid-service
	button.root.MouseButton1Down:Connect(action)
	return button
end

function TouchView.build(parent: Instance?, callbacks: Callbacks): View
	local root, scale = Sticker.screen(parent, "Touch")
	root.Visible = false

	-- the buttons ride on one frame so they can be lifted clear of a panel below them
	local cluster = Sticker.frame(root, { name = "Cluster", size = UDim2.fromScale(1, 1) })
	local grab = round(cluster, "Grab", 112, 26, 30, UI.sun, "hand", callbacks.onGrab)
	local use = round(cluster, "Use", 88, 150, 22, UI.mint, "knife", callbacks.onUse)
	-- above them: throw what you hold, and the quick chat
	local throw = round(
		cluster,
		"Throw",
		72,
		44,
		156,
		UI.sky,
		iconOr("throw", "arrow_right"),
		callbacks.onThrow
	)
	if throw.icon and not Assets.icons["throw"] then
		throw.icon.Rotation = -45
	end
	local shout = round(
		cluster,
		"Shout",
		64,
		160,
		126,
		UI.tomato,
		iconOr("speech", "warning"),
		callbacks.onShout
	)

	return {
		root = root,
		scale = scale,
		cluster = cluster,
		grab = grab,
		use = use,
		throw = throw,
		shout = shout,
	}
end

-- Moves the buttons up by `lift` (in this view's own units), e.g. above the lobby panel.
function TouchView.setLift(view: View, lift: number)
	view.cluster.Position = UDim2.fromOffset(0, -lift)
end

-- `useIcon` is nil when there is nothing to chop or wash in reach.
function TouchView.update(view: View, canGrab: boolean, useIcon: string?, holding: boolean)
	view.throw.root.Visible = holding
	view.grab.setEnabled(canGrab)
	view.use.setEnabled(useIcon ~= nil)
	if useIcon and view.use.icon then
		Sticker.setIcon(view.use.icon, useIcon)
	end
end

return TouchView
