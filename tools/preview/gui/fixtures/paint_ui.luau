-- Paint fixture: images, CanvasGroup, ZIndex, strokes, gradients, text styles,
-- placeholders and classes the previewer does not know. Exercises GuiDump on
-- every class it lists and the painter on every feature. Not part of the game.

local function mk(className: string, props: { [string]: any }, children: { Instance }?): Instance
	local inst = Instance.new(className)
	for key, value in props do
		(inst :: any)[key] = value
	end
	if children then
		for _, child in children do
			child.Parent = inst
		end
	end
	return inst
end

local C_A = Color3.fromRGB(38, 198, 190)
local C_B = Color3.fromRGB(255, 107, 94)
local C_C = Color3.fromRGB(255, 200, 61)
local C_D = Color3.fromRGB(126, 87, 194)
local C_INK = Color3.fromRGB(43, 33, 64)
local C_BG = Color3.fromRGB(255, 246, 228)
local NUNITO = Font.new("rbxasset://fonts/families/Nunito.json", Enum.FontWeight.Bold)
local FREDOKA = Font.new("rbxasset://fonts/families/FredokaOne.json")

local function box(name: string, size: UDim2, color: Color3, extra: { [string]: any }?, children: { Instance }?): Instance
	local props: { [string]: any } = { Name = name, Size = size, BackgroundColor3 = color, BorderSizePixel = 0 }
	if extra then
		for k, v in extra do
			props[k] = v
		end
	end
	return mk("Frame", props, children)
end

local function label(name: string, text: string, extra: { [string]: any }?, children: { Instance }?): Instance
	local props: { [string]: any } = {
		Name = name,
		Text = text,
		FontFace = NUNITO,
		TextSize = 16,
		TextColor3 = C_INK,
		BackgroundColor3 = C_C,
		BorderSizePixel = 0,
		Size = UDim2.fromOffset(100, 30),
	}
	if extra then
		for k, v in extra do
			props[k] = v
		end
	end
	return mk("TextLabel", props, children)
end

local function try(inst: Instance, prop: string, enumName: string, item: string)
	pcall(function()
		(inst :: any)[prop] = (Enum :: any)[enumName][item]
	end)
end

local function buildPaint(parent: Instance): Instance
	local root = mk("Frame", { Name = "Paint", Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1, BorderSizePixel = 0 })
	local index = 0
	local function cell(name: string, children: { Instance }): Instance
		local col = index % 4
		local row = index // 4
		index += 1
		local frame = mk("Frame", {
			Name = name,
			Position = UDim2.fromOffset(10 + col * 318, 8 + row * 236),
			Size = UDim2.fromOffset(300, 228),
			BackgroundColor3 = C_BG,
			BorderSizePixel = 0,
		}, children)
		frame.Parent = root
		return frame
	end
	local function image(name: string, x: number, y: number, w: number, h: number, extra: { [string]: any }, children: { Instance }?): Instance
		local props: { [string]: any } = { Name = name, Position = UDim2.fromOffset(x, y), Size = UDim2.fromOffset(w, h), BackgroundColor3 = C_INK, BorderSizePixel = 0, Image = "rbxassetid://1001" }
		for k, v in extra do
			props[k] = v
		end
		return mk("ImageLabel", props, children)
	end
	local ATLAS, PANEL, TILE = "rbxassetid://1001", "rbxassetid://1002", "rbxassetid://1003"

	cell("Images", {
		image("Stretch", 6, 6, 90, 50, { Image = ATLAS }),
		image("Sprite", 102, 6, 50, 50, { Image = ATLAS, ImageRectOffset = Vector2.new(64, 0), ImageRectSize = Vector2.new(64, 64), BackgroundTransparency = 1 }),
		image("Fit", 158, 6, 90, 50, { Image = ATLAS, ScaleType = Enum.ScaleType.Fit }),
		image("Crop", 254, 6, 40, 50, { Image = ATLAS, ScaleType = Enum.ScaleType.Crop }),
		image("Slice", 6, 62, 140, 70, { Image = PANEL, ScaleType = Enum.ScaleType.Slice, SliceCenter = Rect.new(16, 16, 32, 32), BackgroundTransparency = 1 }),
		image("Slice2x", 152, 62, 142, 70, { Image = PANEL, ScaleType = Enum.ScaleType.Slice, SliceCenter = Rect.new(16, 16, 32, 32), SliceScale = 0.5, BackgroundTransparency = 1, ImageColor3 = C_A }),
		image("Tile", 6, 138, 110, 84, { Image = TILE, ScaleType = Enum.ScaleType.Tile, TileSize = UDim2.fromOffset(24, 24) }),
		image("Tint", 122, 138, 50, 50, { Image = ATLAS, ImageRectSize = Vector2.new(64, 64), ImageColor3 = C_B, BackgroundTransparency = 1 }),
		image("Faded", 178, 138, 50, 50, { Image = ATLAS, ImageTransparency = 0.6, BackgroundTransparency = 1 }),
		image("Round", 234, 138, 60, 60, { Image = ATLAS }, { mk("UICorner", { CornerRadius = UDim.new(0.5, 0) }), mk("UIStroke", { Thickness = 3, Color = C_INK }) }),
		image("Missing", 122, 194, 106, 28, { Image = "rbxassetid://9999" }),
	})

	cell("Canvas", {
		mk("CanvasGroup", { Name = "Group", Position = UDim2.fromOffset(10, 10), Size = UDim2.fromOffset(130, 100), BackgroundColor3 = C_A, BorderSizePixel = 0, GroupTransparency = 0.35 }, {
			mk("UICorner", { CornerRadius = UDim.new(0, 24) }),
			box("corner", UDim2.fromOffset(60, 60), C_B, { Position = UDim2.fromOffset(-10, -10) }),
			box("overlap", UDim2.fromOffset(60, 60), C_C, { Position = UDim2.fromOffset(30, 30) }),
			label("txt", "Group", { Position = UDim2.fromOffset(70, 70), Size = UDim2.fromOffset(70, 40), BackgroundTransparency = 1 }),
		}),
		mk("CanvasGroup", { Name = "Tinted", Position = UDim2.fromOffset(160, 10), Size = UDim2.fromOffset(130, 100), BackgroundColor3 = Color3.new(1, 1, 1), BorderSizePixel = 0, GroupColor3 = C_C }, {
			mk("UICorner", { CornerRadius = UDim.new(0, 12) }),
			mk("UIStroke", { Thickness = 4, Color = C_INK }),
			box("w", UDim2.fromOffset(60, 40), Color3.new(1, 1, 1), { Position = UDim2.fromOffset(90, 70) }),
			box("g", UDim2.fromOffset(60, 40), Color3.new(0.5, 0.5, 0.5), { Position = UDim2.fromOffset(10, 10) }),
		}),
		box("Clip", UDim2.fromOffset(120, 80), C_D, { Position = UDim2.fromOffset(10, 130), ClipsDescendants = true }, {
			mk("UICorner", { CornerRadius = UDim.new(0, 20) }),
			box("over", UDim2.fromOffset(80, 60), C_C, { Position = UDim2.fromOffset(70, 40) }),
			box("corner", UDim2.fromOffset(30, 30), C_B, { Position = UDim2.fromOffset(-5, -5) }),
		}),
		box("ClipRot", UDim2.fromOffset(100, 60), C_A, { Position = UDim2.fromOffset(170, 140), ClipsDescendants = true, Rotation = 20 }, {
			box("over", UDim2.fromOffset(80, 40), C_B, { Position = UDim2.fromOffset(50, 35) }),
		}),
	})

	cell("ZIndex", {
		box("z3", UDim2.fromOffset(100, 80), C_A, { Position = UDim2.fromOffset(10, 10), ZIndex = 3 }, {
			box("kidZ1", UDim2.fromOffset(60, 30), C_INK, { Position = UDim2.fromOffset(60, 60), ZIndex = 1 }),
		}),
		box("z1", UDim2.fromOffset(100, 80), C_B, { Position = UDim2.fromOffset(60, 40), ZIndex = 1 }, {
			box("kidZ9", UDim2.fromOffset(60, 30), C_D, { Position = UDim2.fromOffset(-20, 30), ZIndex = 9 }),
		}),
		box("z2", UDim2.fromOffset(100, 80), C_C, { Position = UDim2.fromOffset(110, 70), ZIndex = 2 }),
		box("late", UDim2.fromOffset(60, 60), C_D, { Position = UDim2.fromOffset(200, 120), ZIndex = 2 }),
		box("alpha", UDim2.fromOffset(120, 50), C_INK, { Position = UDim2.fromOffset(150, 160), ZIndex = 5, BackgroundTransparency = 0.5 }),
	})

	local strokeChildren: { Instance } = {}
	local function stroked(name: string, x: number, y: number, strokeProps: { [string]: any }, more: { Instance }?, setup: ((Instance) -> ())?): Instance
		local stroke = mk("UIStroke", strokeProps)
		if setup then
			setup(stroke)
		end
		local kids: { Instance } = { stroke }
		if more then
			for _, m in more do
				table.insert(kids, m)
			end
		end
		local b = box(name, UDim2.fromOffset(56, 40), C_C, { Position = UDim2.fromOffset(x, y) }, kids)
		table.insert(strokeChildren, b)
		return b
	end
	stroked("Round", 14, 14, { Thickness = 6, Color = C_INK })
	stroked("Bevel", 90, 14, { Thickness = 6, Color = C_INK, LineJoinMode = Enum.LineJoinMode.Bevel })
	stroked("Miter", 166, 14, { Thickness = 6, Color = C_INK, LineJoinMode = Enum.LineJoinMode.Miter })
	stroked("Corner", 236, 14, { Thickness = 4, Color = C_B }, { mk("UICorner", { CornerRadius = UDim.new(0, 12) }) })
	stroked("Half", 14, 76, { Thickness = 6, Color = C_INK, Transparency = 0.5 })
	stroked("Grad", 90, 76, { Thickness = 6, Color = Color3.new(1, 1, 1) }, nil, function(s)
		mk("UIGradient", { Color = ColorSequence.new(C_A, C_B), Rotation = 90 }).Parent = s
	end)
	stroked("Inner", 166, 76, { Thickness = 6, Color = C_INK }, nil, function(s)
		try(s, "BorderStrokePosition", "BorderStrokePosition", "Inner")
	end)
	stroked("Center", 236, 76, { Thickness = 6, Color = C_INK }, nil, function(s)
		try(s, "BorderStrokePosition", "BorderStrokePosition", "Center")
	end)
	table.insert(strokeChildren, mk("Frame", { Name = "Legacy", Position = UDim2.fromOffset(14, 140), Size = UDim2.fromOffset(56, 40), BackgroundColor3 = C_A, BorderSizePixel = 4, BorderColor3 = C_B }))
	table.insert(strokeChildren, label("TextCtx", "Text", { Position = UDim2.fromOffset(84, 136), Size = UDim2.fromOffset(90, 48), TextSize = 30, TextColor3 = C_BG, BackgroundColor3 = C_D }, { mk("UIStroke", { Thickness = 3, Color = C_INK }) }))
	table.insert(strokeChildren, label("TextBorder", "Border", { Position = UDim2.fromOffset(190, 136), Size = UDim2.fromOffset(96, 48), TextSize = 22 }, {
		mk("UIStroke", { Thickness = 3, Color = C_INK, ApplyStrokeMode = Enum.ApplyStrokeMode.Border }),
		mk("UICorner", { CornerRadius = UDim.new(0, 10) }),
	}))
	cell("Strokes", strokeChildren)

	local function grad(name: string, x: number, y: number, props: { [string]: any }): Instance
		return box(name, UDim2.fromOffset(84, 60), Color3.new(1, 1, 1), { Position = UDim2.fromOffset(x, y) }, { mk("UIGradient", props), mk("UICorner", { CornerRadius = UDim.new(0, 8) }) })
	end
	local three = ColorSequence.new({ ColorSequenceKeypoint.new(0, C_A), ColorSequenceKeypoint.new(0.5, C_C), ColorSequenceKeypoint.new(1, C_B) })
	cell("Gradients", {
		grad("R0", 10, 10, { Color = three }),
		grad("R45", 104, 10, { Color = three, Rotation = 45 }),
		grad("R90", 198, 10, { Color = three, Rotation = 90 }),
		grad("Offset", 10, 80, { Color = ColorSequence.new(C_INK, C_A), Offset = Vector2.new(0.3, 0) }),
		grad("Alpha", 104, 80, { Color = ColorSequence.new(C_D), Transparency = NumberSequence.new(0, 1) }),
		box("Tinted", UDim2.fromOffset(84, 60), C_C, { Position = UDim2.fromOffset(198, 80) }, { mk("UIGradient", { Color = ColorSequence.new(Color3.new(1, 1, 1), Color3.new(0.4, 0.4, 0.4)), Rotation = 90 }) }),
		label("GradText", "GRADIENT", { Position = UDim2.fromOffset(10, 150), Size = UDim2.fromOffset(272, 60), TextSize = 44, FontFace = FREDOKA, TextColor3 = Color3.new(1, 1, 1), BackgroundColor3 = C_INK }, {
			mk("UIGradient", { Color = ColorSequence.new(C_C, C_B), Rotation = 90 }),
		}),
	})

	local function font(family: string, weight: Enum.FontWeight?): Font
		return Font.new("rbxasset://fonts/families/" .. family .. ".json", weight or Enum.FontWeight.Regular)
	end
	local function line(name: string, y: number, text: string, extra: { [string]: any }): Instance
		local props: { [string]: any } = { Position = UDim2.fromOffset(6, y), Size = UDim2.fromOffset(288, 22), TextSize = 18, BackgroundTransparency = 1, TextXAlignment = Enum.TextXAlignment.Left }
		for k, v in extra do
			props[k] = v
		end
		return label(name, text, props)
	end
	cell("Fonts", {
		line("Fredoka", 4, "FredokaOne Order Up 123", { FontFace = FREDOKA }),
		line("Luckiest", 26, "LuckiestGuy Order Up 123", { FontFace = font("LuckiestGuy") }),
		line("Bangers", 48, "Bangers Order Up 123", { FontFace = font("Bangers") }),
		line("Gotham", 70, "GothamSSm Bold Order Up", { FontFace = font("GothamSSm", Enum.FontWeight.Bold) }),
		line("Builder", 92, "BuilderSans Medium 123", { FontFace = font("BuilderSans", Enum.FontWeight.Medium) }),
		line("Source", 114, "SourceSansPro Regular 123", { FontFace = font("SourceSansPro") }),
		line("Roboto", 136, "Roboto Italic 123", { FontFace = Font.new("rbxasset://fonts/families/Roboto.json", Enum.FontWeight.Regular, Enum.FontStyle.Italic) }),
		line("Nunito", 158, "Nunito ExtraBold 123", { FontFace = font("Nunito", Enum.FontWeight.ExtraBold) }),
		line("Marker", 180, "PermanentMarker 123", { FontFace = font("PermanentMarker") }),
		line("Unknown", 202, "Creepster (not bundled)", { FontFace = font("Creepster") }),
	})

	cell("TextStyle", {
		label("Trunc", "Truncated single line of text that is too long", { Position = UDim2.fromOffset(6, 6), Size = UDim2.fromOffset(140, 26), TextTruncate = Enum.TextTruncate.AtEnd, TextXAlignment = Enum.TextXAlignment.Left }),
		label("TruncWrap", "Wrapped text that is truncated after the lines that fit in the box", { Position = UDim2.fromOffset(152, 6), Size = UDim2.fromOffset(142, 44), TextWrapped = true, TextTruncate = Enum.TextTruncate.AtEnd, TextSize = 14 }),
		label("Overflow", "Overflowing text is not clipped", { Position = UDim2.fromOffset(6, 38), Size = UDim2.fromOffset(100, 20), TextSize = 14 }),
		label("Stroke", "TextStroke", { Position = UDim2.fromOffset(6, 64), Size = UDim2.fromOffset(140, 36), TextSize = 24, TextColor3 = C_BG, BackgroundColor3 = C_A, TextStrokeTransparency = 0, TextStrokeColor3 = C_INK }),
		label("Rich", "<u>under</u> <s>strike</s> <i>ital</i> <font color=\"rgb(255,107,94)\">red</font> <uc>caps</uc>", { Position = UDim2.fromOffset(6, 106), Size = UDim2.fromOffset(288, 26), RichText = true, BackgroundColor3 = C_BG, TextXAlignment = Enum.TextXAlignment.Left }),
		label("Faded", "50% text", { Position = UDim2.fromOffset(152, 64), Size = UDim2.fromOffset(142, 36), TextTransparency = 0.5 }),
		label("BR", "Bottom right", { Position = UDim2.fromOffset(6, 138), Size = UDim2.fromOffset(140, 40), TextXAlignment = Enum.TextXAlignment.Right, TextYAlignment = Enum.TextYAlignment.Bottom }),
		mk("TextBox", { Name = "Box", Position = UDim2.fromOffset(152, 138), Size = UDim2.fromOffset(142, 40), Text = "", PlaceholderText = "Type here", PlaceholderColor3 = Color3.new(0.6, 0.6, 0.6), FontFace = NUNITO, TextSize = 16, BackgroundColor3 = Color3.new(1, 1, 1), BorderSizePixel = 0 }, { mk("UIStroke", { Thickness = 2, Color = C_INK, ApplyStrokeMode = Enum.ApplyStrokeMode.Border }) }),
		mk("TextButton", { Name = "Button", Position = UDim2.fromOffset(6, 184), Size = UDim2.fromOffset(288, 38), Text = "TEXT BUTTON", FontFace = FREDOKA, TextSize = 22, TextColor3 = C_BG, BackgroundColor3 = C_B, BorderSizePixel = 0 }, {
			mk("UICorner", { CornerRadius = UDim.new(0, 12) }),
			mk("UIStroke", { Thickness = 3, Color = C_INK, ApplyStrokeMode = Enum.ApplyStrokeMode.Border }),
		}),
	})

	local unknown: { Instance } = {
		mk("ViewportFrame", { Name = "Viewport", Position = UDim2.fromOffset(6, 6), Size = UDim2.fromOffset(120, 90), BackgroundColor3 = C_INK, BorderSizePixel = 0 }, { mk("UICorner", { CornerRadius = UDim.new(0, 10) }) }),
		mk("VideoFrame", { Name = "Video", Position = UDim2.fromOffset(134, 6), Size = UDim2.fromOffset(80, 50), BackgroundColor3 = C_INK, BorderSizePixel = 0 }),
		mk("ImageButton", { Name = "ImgButton", Position = UDim2.fromOffset(222, 6), Size = UDim2.fromOffset(64, 64), Image = "rbxassetid://1001", ImageRectOffset = Vector2.new(0, 64), ImageRectSize = Vector2.new(64, 64), BackgroundTransparency = 1 }),
		mk("Folder", { Name = "Folder" }, { box("InFolder", UDim2.fromOffset(60, 30), C_A, { Position = UDim2.fromOffset(134, 64) }) }),
		mk("StringValue", { Name = "Value", Value = "ignored" }),
		mk("LocalScript", { Name = "Script" }),
		box("Table", UDim2.fromOffset(140, 60), C_INK, { Position = UDim2.fromOffset(6, 104) }, {
			mk("UITableLayout", {}),
			box("r1", UDim2.fromOffset(60, 20), C_A, nil, { box("c1", UDim2.fromOffset(20, 20), C_B), box("c2", UDim2.fromOffset(20, 20), C_C) }),
		}),
		box("Pages", UDim2.fromOffset(130, 60), C_INK, { Position = UDim2.fromOffset(156, 104), ClipsDescendants = true }, {
			mk("UIPageLayout", {}),
			box("p1", UDim2.fromScale(1, 1), C_A),
			box("p2", UDim2.fromScale(1, 1), C_B),
		}),
	}
	pcall(function()
		table.insert(unknown, mk("UIDragDetector", { Name = "Drag" }))
	end)
	cell("Other", unknown)

	root.Parent = parent
	return root
end
