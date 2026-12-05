--!strict
-- On-screen buttons for phones and tablets, clustered under the right thumb.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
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
	dash: Sticker.Button,
	dashCover: Frame,
}

export type Callbacks = {
	onGrab: () -> (),
	onUse: () -> (),
	onDash: () -> (),
}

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
	local dash = round(cluster, "Dash", 88, 34, 156, UI.sky, "dash", callbacks.onDash)

	-- darkens the dash button while it recharges
	local dashCover = Sticker.frame(
		dash.face,
		{ name = "Cooldown", color = UI.ink, transparency = 0.45, z = 6, visible = false }
	)
	Sticker.corner(dashCover, 44)

	return {
		root = root,
		scale = scale,
		cluster = cluster,
		grab = grab,
		use = use,
		dash = dash,
		dashCover = dashCover,
	}
end

-- Moves the buttons up by `lift` (in this view's own units), e.g. above the lobby panel.
function TouchView.setLift(view: View, lift: number)
	view.cluster.Position = UDim2.fromOffset(0, -lift)
end

-- `useIcon` is nil when there is nothing to chop or wash in reach. Outside a kitchen (in
-- the plaza) there is nothing to pick up or chop, so only the dash button is offered.
function TouchView.update(
	view: View,
	canGrab: boolean,
	useIcon: string?,
	dashReady: boolean,
	inKitchen: boolean
)
	view.grab.root.Visible = inKitchen
	view.use.root.Visible = inKitchen
	view.grab.setEnabled(canGrab)
	view.use.setEnabled(useIcon ~= nil)
	if useIcon and view.use.icon then
		Sticker.setIcon(view.use.icon, useIcon)
	end
	view.dashCover.Visible = not dashReady
end

return TouchView
