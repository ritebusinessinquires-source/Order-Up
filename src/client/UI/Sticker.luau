--!strict
-- The "sticker" look shared by every screen: chunky paper cards with ink outlines and a
-- darker lip underneath, rounded type, flat colours. Pure UI construction: nothing in
-- here knows about the player or the round, so the screens can be built headlessly.
--
-- Sizes are authored in pixels against a 1280x720 reference and scaled as a whole by a
-- UIScale on each screen root (see Sticker.fit), so layouts keep their proportions from
-- phones to ultrawide monitors.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Assets = require(Shared.Assets)
local Palette = require(Shared.Palette)

local Sticker = {}

local UI = Palette.ui

Sticker.TITLE = Font.fromEnum(Enum.Font.FredokaOne)
Sticker.BODY = Font.new("rbxasset://fonts/families/Nunito.json", Enum.FontWeight.ExtraBold)

-- Animation vocabulary: use these everywhere so the whole UI moves the same way.
Sticker.FAST = TweenInfo.new(0.12, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
Sticker.SMOOTH = TweenInfo.new(0.3, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
Sticker.POP = TweenInfo.new(0.34, Enum.EasingStyle.Back, Enum.EasingDirection.Out)
Sticker.LINEAR = TweenInfo.new(0.25, Enum.EasingStyle.Linear)

Sticker.REFERENCE = Vector2.new(1280, 720)

-- Set by the audio controller so buttons can click without the UI knowing about sound.
Sticker.onClick = nil :: (() -> ())?

-- Tweens ---------------------------------------------------------------------------

local live: { [Instance]: { [string]: Tween } } = setmetatable({}, { __mode = "k" }) :: any

-- Plays a tween, cancelling any earlier one on the same properties of the same instance.
function Sticker.tween(target: Instance, info: TweenInfo, goals: { [string]: any }): Tween
	local running = live[target]
	if not running then
		running = {}
		live[target] = running
	end
	local tween = TweenService:Create(target, info, goals)
	for property in goals do
		local previous = running[property]
		if previous then
			previous:Cancel()
		end
		running[property] = tween
	end
	tween:Play()
	return tween
end

-- A quick "boing": the object jumps to `amount` times its size and settles back.
function Sticker.pop(target: GuiObject, amount: number?)
	local scale = target:FindFirstChild("Pop")
	if not scale or not scale:IsA("UIScale") then
		local created = Instance.new("UIScale")
		created.Name = "Pop"
		created.Parent = target
		scale = created
	end
	local pop = scale :: UIScale
	pop.Scale = amount or 1.2
	Sticker.tween(pop, Sticker.POP, { Scale = 1 })
end

-- Building blocks ------------------------------------------------------------------

function Sticker.corner(target: Instance, radius: number): UICorner
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, radius)
	corner.Parent = target
	return corner
end

function Sticker.stroke(target: Instance, thickness: number, color: Color3?): UIStroke
	local stroke = Instance.new("UIStroke")
	stroke.Thickness = thickness
	stroke.Color = color or UI.ink
	stroke.ApplyStrokeMode = if target:IsA("TextLabel") or target:IsA("TextButton")
		then Enum.ApplyStrokeMode.Contextual
		else Enum.ApplyStrokeMode.Border
	stroke.LineJoinMode = Enum.LineJoinMode.Round
	stroke.Parent = target
	return stroke
end

function Sticker.pad(
	target: Instance,
	left: number,
	top: number,
	right: number?,
	bottom: number?
): UIPadding
	local padding = Instance.new("UIPadding")
	padding.PaddingLeft = UDim.new(0, left)
	padding.PaddingTop = UDim.new(0, top)
	padding.PaddingRight = UDim.new(0, right or left)
	padding.PaddingBottom = UDim.new(0, bottom or top)
	padding.Parent = target
	return padding
end

function Sticker.list(
	target: Instance,
	direction: Enum.FillDirection,
	gap: number,
	horizontal: Enum.HorizontalAlignment?,
	vertical: Enum.VerticalAlignment?
): UIListLayout
	local layout = Instance.new("UIListLayout")
	layout.FillDirection = direction
	layout.Padding = UDim.new(0, gap)
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.HorizontalAlignment = horizontal or Enum.HorizontalAlignment.Left
	layout.VerticalAlignment = vertical or Enum.VerticalAlignment.Top
	layout.Parent = target
	return layout
end

export type FrameProps = {
	name: string?,
	size: UDim2?,
	position: UDim2?,
	anchor: Vector2?,
	color: Color3?, -- omitted = invisible container
	transparency: number?,
	order: number?,
	z: number?,
	clip: boolean?,
	visible: boolean?,
}

local function applyLayout(object: GuiObject, props: FrameProps)
	object.Name = props.name or object.ClassName
	object.Size = props.size or UDim2.fromScale(1, 1)
	object.Position = props.position or UDim2.new()
	object.AnchorPoint = props.anchor or Vector2.zero
	object.BorderSizePixel = 0
	object.LayoutOrder = props.order or 0
	object.ZIndex = props.z or 1
	if props.visible ~= nil then
		object.Visible = props.visible
	end
end

function Sticker.frame(parent: Instance?, props: FrameProps): Frame
	local frame = Instance.new("Frame")
	applyLayout(frame, props)
	if props.color then
		frame.BackgroundColor3 = props.color
		frame.BackgroundTransparency = props.transparency or 0
	else
		frame.BackgroundTransparency = 1
	end
	frame.ClipsDescendants = props.clip == true
	frame.Parent = parent
	return frame
end

-- Full-screen container whose contents are scaled to the viewport height.
function Sticker.screen(parent: Instance?, name: string, z: number?): (Frame, UIScale)
	local root = Sticker.frame(parent, { name = name, z = z })
	local scale = Instance.new("UIScale")
	scale.Name = "Fit"
	scale.Parent = root
	return root, scale
end

-- Applies a scale factor to a screen root. A UIScale shrinks the frame it sits in as well
-- as its contents, so the frame is grown by the inverse to keep covering the screen.
function Sticker.setFit(root: Frame, scale: UIScale, value: number)
	scale.Scale = value
	root.Size = UDim2.fromScale(1 / value, 1 / value)
end

-- Scale factor for a viewport: 1 at 720p, clamped so phones stay legible.
function Sticker.fit(viewport: Vector2, minimum: number?, maximum: number?): number
	local byHeight = viewport.Y / Sticker.REFERENCE.Y
	local byWidth = viewport.X / Sticker.REFERENCE.X
	return math.clamp(math.min(byHeight, byWidth * 1.15), minimum or 0.55, maximum or 1.6)
end

export type CardProps = FrameProps & {
	shade: Color3?,
	radius: number?,
	depth: number?,
	stroke: number?,
}

-- A slab: `face` sits on top of a darker lip `depth` pixels tall. Returns (root, face).
function Sticker.card(parent: Instance?, props: CardProps): (Frame, Frame)
	local radius = props.radius or 14
	local depth = props.depth or 5
	local thickness = props.stroke or 3

	local root = Instance.new("Frame")
	applyLayout(root, props)
	root.BackgroundTransparency = 1

	local shade = Sticker.frame(root, { name = "Shade", color = props.shade or UI.ink })
	Sticker.corner(shade, radius)
	if thickness > 0 then
		Sticker.stroke(shade, thickness)
	end

	local face = Sticker.frame(root, {
		name = "Face",
		size = UDim2.new(1, 0, 1, -depth),
		color = props.color or UI.paper,
		z = 2,
	})
	Sticker.corner(face, radius)
	if thickness > 0 then
		Sticker.stroke(face, thickness)
	end

	root.Parent = parent
	return root, face
end

export type TextProps = FrameProps & {
	text: string,
	textSize: number?,
	textColor: Color3?,
	font: Font?,
	xAlign: Enum.TextXAlignment?,
	yAlign: Enum.TextYAlignment?,
	wrap: boolean?,
	outline: number?, -- ink outline thickness for "sticker" lettering
	outlineColor: Color3?,
	rich: boolean?,
}

function Sticker.text(parent: Instance?, props: TextProps): TextLabel
	local label = Instance.new("TextLabel")
	applyLayout(label, props)
	label.BackgroundTransparency = 1
	label.Text = props.text
	label.TextSize = props.textSize or 18
	label.TextColor3 = props.textColor or UI.ink
	label.FontFace = props.font or Sticker.BODY
	label.TextXAlignment = props.xAlign or Enum.TextXAlignment.Center
	label.TextYAlignment = props.yAlign or Enum.TextYAlignment.Center
	label.TextWrapped = props.wrap == true
	label.RichText = props.rich == true
	if props.outline then
		Sticker.stroke(label, props.outline, props.outlineColor)
	end
	label.Parent = parent
	return label
end

function Sticker.setIcon(image: ImageLabel, name: string)
	local cell = Assets.icons[name]
	local size = Assets.atlasCell
	-- (an icon names its sheet when it is not on the first one)
	image.Image = if cell then Assets.atlases[cell[3] or 1] or "" else Assets.atlas
	image.ImageRectSize = Vector2.new(size, size)
	if cell then
		image.ImageRectOffset = Vector2.new(cell[1] * size, cell[2] * size)
		image.ImageTransparency = 0
	else
		image.ImageTransparency = 1
	end
	image:SetAttribute("Icon", name)
end

function Sticker.icon(parent: Instance?, name: string, props: FrameProps): ImageLabel
	local image = Instance.new("ImageLabel")
	applyLayout(image, props)
	image.BackgroundTransparency = 1
	image.ScaleType = Enum.ScaleType.Fit
	Sticker.setIcon(image, name)
	image.Parent = parent
	return image
end

-- Progress bars ----------------------------------------------------------------------

export type Bar = {
	root: Frame,
	fill: Frame,
	set: (fraction: number, color: Color3?) -> (),
}

function Sticker.bar(
	parent: Instance?,
	props: FrameProps & { fillColor: Color3?, radius: number?, stroke: number? }
): Bar
	local radius = props.radius or 5
	local root = Sticker.frame(parent, {
		name = props.name or "Bar",
		size = props.size,
		position = props.position,
		anchor = props.anchor,
		color = props.color or UI.paperShade,
		order = props.order,
		z = props.z,
	})
	Sticker.corner(root, radius)
	if (props.stroke or 2) > 0 then
		Sticker.stroke(root, props.stroke or 2)
	end
	local fill = Sticker.frame(
		root,
		{ name = "Fill", color = props.fillColor or UI.mint, z = (props.z or 1) + 1 }
	)
	Sticker.corner(fill, radius)

	local function set(fraction: number, color: Color3?)
		local clamped = math.clamp(fraction, 0, 1)
		fill.Visible = clamped > 0.015
		fill.Size = UDim2.fromScale(math.max(clamped, 0.06), 1)
		if color then
			fill.BackgroundColor3 = color
		end
	end
	set(1)
	return { root = root, fill = fill, set = set }
end

-- Buttons ------------------------------------------------------------------------------

export type ButtonProps = CardProps & {
	text: string?,
	textSize: number?,
	textColor: Color3?,
	icon: string?,
	iconSize: number?,
	onActivated: (() -> ())?,
}

export type Button = {
	root: TextButton,
	face: Frame,
	label: TextLabel?,
	icon: ImageLabel?,
	setEnabled: (enabled: boolean) -> (),
	setColor: (color: Color3, shade: Color3?) -> (),
	setText: (text: string) -> (),
}

function Sticker.button(parent: Instance?, props: ButtonProps): Button
	local radius = props.radius or 14
	local depth = props.depth or 6
	local color = props.color or UI.sun
	local enabled = true
	local hovering = false

	local root = Instance.new("TextButton")
	applyLayout(root, props)
	root.BackgroundTransparency = 1
	root.Text = ""
	root.AutoButtonColor = false

	local shade = Sticker.frame(root, { name = "Shade", color = props.shade or UI.ink })
	Sticker.corner(shade, radius)
	Sticker.stroke(shade, props.stroke or 3)

	local face = Sticker.frame(root, {
		name = "Face",
		size = UDim2.new(1, 0, 1, -depth),
		color = color,
		z = 2,
	})
	Sticker.corner(face, radius)
	Sticker.stroke(face, props.stroke or 3)

	local icon: ImageLabel? = nil
	local label: TextLabel? = nil
	local iconSize = props.iconSize or 28
	if props.icon and props.text then
		local row = Sticker.frame(face, { name = "Row", z = 3 })
		Sticker.list(
			row,
			Enum.FillDirection.Horizontal,
			6,
			Enum.HorizontalAlignment.Center,
			Enum.VerticalAlignment.Center
		)
		icon = Sticker.icon(
			row,
			props.icon,
			{ name = "Icon", size = UDim2.fromOffset(iconSize, iconSize), order = 1, z = 3 }
		)
		local text = Sticker.text(row, {
			name = "Label",
			text = props.text,
			size = UDim2.fromOffset(0, iconSize),
			textSize = props.textSize or 22,
			textColor = props.textColor or UI.ink,
			font = Sticker.TITLE,
			order = 2,
			z = 3,
		})
		text.AutomaticSize = Enum.AutomaticSize.X
		label = text
	elseif props.icon then
		icon = Sticker.icon(face, props.icon, {
			name = "Icon",
			size = UDim2.fromOffset(iconSize, iconSize),
			position = UDim2.fromScale(0.5, 0.5),
			anchor = Vector2.new(0.5, 0.5),
			z = 3,
		})
	elseif props.text then
		label = Sticker.text(face, {
			name = "Label",
			text = props.text,
			textSize = props.textSize or 22,
			textColor = props.textColor or UI.ink,
			font = Sticker.TITLE,
			z = 3,
		})
	end

	local function paint()
		local shown = color
		if not enabled then
			shown = color:Lerp(UI.paperShade, 0.65)
		elseif hovering then
			shown = color:Lerp(UI.white, 0.18)
		end
		Sticker.tween(face, Sticker.FAST, { BackgroundColor3 = shown })
		if label then
			label.TextTransparency = if enabled then 0 else 0.45
		end
		if icon then
			icon.ImageTransparency = if enabled then 0 else 0.45
		end
	end

	local function press(down: boolean)
		local offset = if down and enabled then depth - 2 else 0
		Sticker.tween(face, Sticker.FAST, { Position = UDim2.fromOffset(0, offset) })
	end

	root.MouseEnter:Connect(function()
		hovering = true
		paint()
	end)
	root.MouseLeave:Connect(function()
		hovering = false
		press(false)
		paint()
	end)
	root.MouseButton1Down:Connect(function()
		press(true)
	end)
	root.MouseButton1Up:Connect(function()
		press(false)
	end)
	root.Activated:Connect(function()
		if not enabled then
			return
		end
		local click = Sticker.onClick
		if click then
			click()
		end
		if props.onActivated then
			props.onActivated()
		end
	end)

	root.Parent = parent
	return {
		root = root,
		face = face,
		label = label,
		icon = icon,
		setEnabled = function(value: boolean)
			if enabled ~= value then
				enabled = value
				root.Active = value
				paint()
			end
		end,
		setColor = function(nextColor: Color3, nextShade: Color3?)
			color = nextColor
			if nextShade then
				shade.BackgroundColor3 = nextShade
			end
			paint()
		end,
		setText = function(text: string)
			if label then
				label.Text = text
			end
		end,
	}
end

-- A button that asks before it acts: the first press changes its label to `ask` for a
-- few seconds, and only a second press in that time calls `onConfirmed`.
function Sticker.confirmButton(
	parent: Instance?,
	props: ButtonProps & { ask: string, askColor: Color3?, onConfirmed: () -> () }
): Button
	local idleText = props.text or ""
	local idleColor = props.color or UI.paperShade
	local armed = 0
	local button: Button
	local settings = table.clone(props) :: any
	settings.onActivated = function()
		if armed > 0 and os.clock() - armed < 3 then
			armed = 0
			button.setText(idleText)
			button.setColor(idleColor)
			props.onConfirmed()
			return
		end
		local stamp = os.clock()
		armed = stamp
		button.setText(props.ask)
		button.setColor(props.askColor or UI.tomato)
		task.delay(3, function()
			if armed == stamp then
				armed = 0
				button.setText(idleText)
				button.setColor(idleColor)
			end
		end)
	end
	button = Sticker.button(parent, settings)
	return button
end

return Sticker
