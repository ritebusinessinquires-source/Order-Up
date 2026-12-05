-- Edge-case fixture: one labelled 300x160 cell per layout question, so the JS
-- layout engine can be diffed against the real engine. Not part of the game.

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

local function buildEdge(parent: Instance): Instance
	local root = mk("Frame", { Name = "Edge", Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1, BorderSizePixel = 0 })
	local index = 0
	local function cell(name: string, children: { Instance }, extra: { [string]: any }?): Instance
		local col = index % 4
		local row = index // 4
		index += 1
		local props: { [string]: any } = {
			Name = name,
			Position = UDim2.fromOffset(10 + col * 318, 8 + row * 142),
			Size = UDim2.fromOffset(300, 134),
			BackgroundColor3 = C_BG,
			BorderSizePixel = 0,
		}
		if extra then
			for k, v in extra do
				props[k] = v
			end
		end
		local frame = mk("Frame", props, children)
		frame.Parent = root
		return frame
	end

	-- 1. UIScale on an object with scale size + offset children.
	cell("ScaleUI", {
		box("Half", UDim2.fromScale(0.25, 0.25), C_A, { Position = UDim2.fromOffset(10, 10) }, {
			mk("UIScale", { Scale = 2 }),
			box("Inner", UDim2.fromOffset(10, 10), C_B, { Position = UDim2.fromOffset(5, 5) }),
			box("InnerScale", UDim2.fromScale(0.5, 0.5), C_C, { Position = UDim2.fromScale(0.5, 0.5) }),
		}),
	})

	-- 2. Nested UIScale + padding offsets.
	cell("NestedScale", {
		mk("UIScale", { Scale = 1.5 }),
		box("Mid", UDim2.fromOffset(60, 30), C_A, { Position = UDim2.fromOffset(4, 4) }, {
			mk("UIScale", { Scale = 2 }),
			mk("UIPadding", { PaddingLeft = UDim.new(0, 4), PaddingTop = UDim.new(0, 2) }),
			box("Leaf", UDim2.fromOffset(10, 10), C_B, { Position = UDim2.fromOffset(2, 2) }),
		}),
	}, { Size = UDim2.fromOffset(200, 89) })

	-- 3. UISizeConstraint, also under a UIScale ancestor.
	cell("SizeC", {
		box("Max", UDim2.fromScale(1, 1), C_A, nil, { mk("UISizeConstraint", { MaxSize = Vector2.new(120, 60) }) }),
		box("Min", UDim2.fromOffset(10, 10), C_B, { Position = UDim2.fromOffset(130, 0) }, { mk("UISizeConstraint", { MinSize = Vector2.new(40, 30) }) }),
		box("Scaled", UDim2.fromOffset(40, 40), C_D, { Position = UDim2.fromOffset(0, 70) }, {
			mk("UIScale", { Scale = 2 }),
			box("MaxInScale", UDim2.fromOffset(100, 50), C_C, nil, { mk("UISizeConstraint", { MaxSize = Vector2.new(30, 30) }) }),
		}),
		box("SelfScaled", UDim2.fromOffset(100, 50), C_C, { Position = UDim2.fromOffset(180, 70) }, {
			mk("UIScale", { Scale = 2 }),
			mk("UISizeConstraint", { MaxSize = Vector2.new(60, 60) }),
		}),
	})

	-- 4. Aspect ratio combinations (each inside a 100x100 pen).
	local function pen(name: string, x: number, child: Instance): Instance
		return box(name, UDim2.fromOffset(60, 60), C_INK, { Position = UDim2.fromOffset(x, 4) }, { child })
	end
	cell("Aspect", {
		pen("WDom", 4, box("A", UDim2.fromScale(1, 0.2), C_A, nil, {
			mk("UIAspectRatioConstraint", { AspectRatio = 0.5, AspectType = Enum.AspectType.ScaleWithParentSize, DominantAxis = Enum.DominantAxis.Width }),
		})),
		pen("HDom", 76, box("A", UDim2.fromScale(0.2, 1), C_B, nil, {
			mk("UIAspectRatioConstraint", { AspectRatio = 2, AspectType = Enum.AspectType.ScaleWithParentSize, DominantAxis = Enum.DominantAxis.Height }),
		})),
		pen("FitH", 148, box("A", UDim2.fromScale(1, 0.5), C_C, nil, {
			mk("UIAspectRatioConstraint", { AspectRatio = 1, DominantAxis = Enum.DominantAxis.Height }),
		})),
		pen("HDomSmall", 220, box("A", UDim2.fromScale(0.5, 0.5), C_D, { AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5) }, {
			mk("UIAspectRatioConstraint", { AspectRatio = 1.5, AspectType = Enum.AspectType.ScaleWithParentSize, DominantAxis = Enum.DominantAxis.Height }),
		})),
		box("WithMax", UDim2.fromOffset(140, 60), C_A, { Position = UDim2.fromOffset(4, 70) }, {
			mk("UIAspectRatioConstraint", { AspectRatio = 1 }),
			mk("UISizeConstraint", { MaxSize = Vector2.new(40, 40) }),
		}),
		box("WithMin", UDim2.fromOffset(140, 30), C_B, { Position = UDim2.fromOffset(150, 70) }, {
			mk("UIAspectRatioConstraint", { AspectRatio = 1 }),
			mk("UISizeConstraint", { MinSize = Vector2.new(50, 50) }),
		}),
	})

	-- 5. List sorting.
	cell("SortName", {
		mk("UIListLayout", { FillDirection = Enum.FillDirection.Horizontal, SortOrder = Enum.SortOrder.Name, Padding = UDim.new(0, 4) }),
		box("b", UDim2.fromOffset(30, 30), C_B),
		box("a", UDim2.fromOffset(40, 30), C_A),
		box("c", UDim2.fromOffset(50, 30), C_C),
		box("B", UDim2.fromOffset(20, 30), C_D),
		box("a10", UDim2.fromOffset(10, 30), C_INK),
		box("a2", UDim2.fromOffset(15, 30), C_INK),
	})
	cell("SortTies", {
		mk("UIListLayout", { FillDirection = Enum.FillDirection.Horizontal, SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0, 4) }),
		box("z", UDim2.fromOffset(30, 30), C_B),
		box("y", UDim2.fromOffset(40, 30), C_A, { LayoutOrder = -1 }),
		box("x", UDim2.fromOffset(50, 30), C_C),
		box("w", UDim2.fromOffset(20, 30), C_D, { Visible = false }),
		box("v", UDim2.fromOffset(25, 30), C_D, { Position = UDim2.fromOffset(99, 99), AnchorPoint = Vector2.new(0.5, 0.5) }),
	})

	-- 6. Flex modes.
	local function flexRow(name: string, flex: Enum.UIFlexAlignment, widths: { number }, y: number): Instance
		local kids: { Instance } = {
			mk("UIListLayout", { FillDirection = Enum.FillDirection.Horizontal, SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0, 10), HorizontalFlex = flex }),
		}
		for i, w in widths do
			table.insert(kids, box("i" .. i, UDim2.fromOffset(w, 16), if i % 2 == 0 then C_B else C_A, { LayoutOrder = i }))
		end
		return box(name, UDim2.new(1, 0, 0, 18), C_INK, { Position = UDim2.fromOffset(0, y), BackgroundTransparency = 0.8 }, kids)
	end
	cell("Flex", {
		flexRow("Fill", Enum.UIFlexAlignment.Fill, { 20, 40, 60 }, 0),
		flexRow("Shrink", Enum.UIFlexAlignment.Fill, { 150, 150, 100 }, 22),
		flexRow("Between", Enum.UIFlexAlignment.SpaceBetween, { 40, 40, 40 }, 44),
		flexRow("Around", Enum.UIFlexAlignment.SpaceAround, { 40, 40, 40 }, 66),
		flexRow("Evenly", Enum.UIFlexAlignment.SpaceEvenly, { 40, 40, 40 }, 88),
		box("Custom", UDim2.new(1, 0, 0, 18), C_INK, { Position = UDim2.fromOffset(0, 110), BackgroundTransparency = 0.8 }, {
			mk("UIListLayout", { FillDirection = Enum.FillDirection.Horizontal, SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0, 10) }),
			box("g1", UDim2.fromOffset(20, 16), C_A, { LayoutOrder = 1 }, { mk("UIFlexItem", { FlexMode = Enum.UIFlexMode.Custom, GrowRatio = 1 }) }),
			box("fixed", UDim2.fromOffset(40, 16), C_C, { LayoutOrder = 2 }),
			box("g3", UDim2.fromOffset(20, 16), C_B, { LayoutOrder = 3 }, { mk("UIFlexItem", { FlexMode = Enum.UIFlexMode.Custom, GrowRatio = 3 }) }),
		}),
	})

	-- 7. Cross-axis behaviour.
	cell("Cross", {
		box("Stretch", UDim2.new(0.5, -2, 1, 0), C_INK, { BackgroundTransparency = 0.8 }, {
			mk("UIListLayout", { FillDirection = Enum.FillDirection.Horizontal, SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0, 6), VerticalFlex = Enum.UIFlexAlignment.Fill }),
			box("s1", UDim2.fromOffset(30, 20), C_A, { LayoutOrder = 1 }),
			box("s2", UDim2.fromOffset(30, 40), C_B, { LayoutOrder = 2 }),
		}),
		box("VList", UDim2.new(0.5, -2, 1, 0), C_INK, { Position = UDim2.new(0.5, 2, 0, 0), BackgroundTransparency = 0.8 }, {
			mk("UIListLayout", { FillDirection = Enum.FillDirection.Vertical, SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0.05, 2), HorizontalAlignment = Enum.HorizontalAlignment.Center, VerticalAlignment = Enum.VerticalAlignment.Bottom }),
			box("v1", UDim2.fromOffset(30, 20), C_A, { LayoutOrder = 1 }),
			box("v2", UDim2.new(0.5, 0, 0, 20), C_B, { LayoutOrder = 2 }),
			box("v3", UDim2.fromScale(0.3, 0.2), C_C, { LayoutOrder = 3 }, { mk("UIAspectRatioConstraint", { AspectRatio = 1 }) }),
		}),
	})

	-- 8. Wrapping with mixed heights and alignment.
	local function wrapKids(layout: Instance): { Instance }
		local kids = { layout }
		local heights = { 20, 40, 30, 20, 50, 24, 36 }
		for i, h in heights do
			table.insert(kids, box("w" .. i, UDim2.fromOffset(36 + (i % 3) * 16, h), if i % 2 == 0 then C_B else C_A, { LayoutOrder = i }))
		end
		return kids
	end
	cell("Wrap", {
		box("CenterBottom", UDim2.new(0.5, -2, 1, 0), C_INK, { BackgroundTransparency = 0.8 }, wrapKids(mk("UIListLayout", {
			FillDirection = Enum.FillDirection.Horizontal, SortOrder = Enum.SortOrder.LayoutOrder, Wraps = true, Padding = UDim.new(0, 4),
			HorizontalAlignment = Enum.HorizontalAlignment.Center, VerticalAlignment = Enum.VerticalAlignment.Bottom,
		}))),
		box("LineCenter", UDim2.new(0.5, -2, 1, 0), C_INK, { Position = UDim2.new(0.5, 2, 0, 0), BackgroundTransparency = 0.8 }, wrapKids(mk("UIListLayout", {
			FillDirection = Enum.FillDirection.Horizontal, SortOrder = Enum.SortOrder.LayoutOrder, Wraps = true, Padding = UDim.new(0, 4),
			ItemLineAlignment = Enum.ItemLineAlignment.Center,
		}))),
	})

	-- 9. Grids.
	local function gridKids(layout: Instance, n: number): { Instance }
		local kids = { layout }
		for i = 1, n do
			table.insert(kids, box("g" .. i, UDim2.fromOffset(5, 5), if i % 2 == 0 then C_B else C_A, { LayoutOrder = i }))
		end
		return kids
	end
	cell("Grid", {
		box("BottomRight", UDim2.new(0.5, -2, 1, 0), C_INK, { BackgroundTransparency = 0.8 }, gridKids(mk("UIGridLayout", {
			CellSize = UDim2.fromOffset(30, 24), CellPadding = UDim2.fromOffset(6, 6), SortOrder = Enum.SortOrder.LayoutOrder,
			StartCorner = Enum.StartCorner.BottomRight, HorizontalAlignment = Enum.HorizontalAlignment.Right, VerticalAlignment = Enum.VerticalAlignment.Bottom,
		}), 7)),
		box("VerticalMax2", UDim2.new(0.5, -2, 1, 0), C_INK, { Position = UDim2.new(0.5, 2, 0, 0), BackgroundTransparency = 0.8 }, gridKids(mk("UIGridLayout", {
			CellSize = UDim2.new(0.2, 0, 0, 24), CellPadding = UDim2.new(0.05, 0, 0, 6), SortOrder = Enum.SortOrder.LayoutOrder,
			FillDirection = Enum.FillDirection.Vertical, FillDirectionMaxCells = 2, HorizontalAlignment = Enum.HorizontalAlignment.Center, VerticalAlignment = Enum.VerticalAlignment.Center,
		}), 5)),
	})
	cell("GridKids", {
		mk("UIGridLayout", { CellSize = UDim2.fromOffset(60, 40), CellPadding = UDim2.fromOffset(8, 8), SortOrder = Enum.SortOrder.LayoutOrder }),
		mk("UIPadding", { PaddingLeft = UDim.new(0, 6), PaddingTop = UDim.new(0, 6) }),
		box("aspect", UDim2.fromOffset(5, 5), C_A, { LayoutOrder = 1 }, { mk("UIAspectRatioConstraint", { AspectRatio = 1 }) }),
		box("maxed", UDim2.fromOffset(5, 5), C_B, { LayoutOrder = 2 }, { mk("UISizeConstraint", { MaxSize = Vector2.new(30, 30) }) }),
		box("plain", UDim2.fromOffset(5, 5), C_C, { LayoutOrder = 3 }, { box("fill", UDim2.fromScale(0.5, 0.5), C_INK, { AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5) }) }),
		box("scaled", UDim2.fromOffset(5, 5), C_D, { LayoutOrder = 4 }, { mk("UIScale", { Scale = 0.5 }) }),
	})

	-- 10. AutomaticSize.
	cell("Auto", {
		box("XY", UDim2.fromOffset(0, 0), C_A, { AutomaticSize = Enum.AutomaticSize.XY, Position = UDim2.fromOffset(4, 4) }, {
			mk("UIPadding", { PaddingLeft = UDim.new(0, 6), PaddingRight = UDim.new(0, 6), PaddingTop = UDim.new(0, 6), PaddingBottom = UDim.new(0, 6) }),
			box("k1", UDim2.fromOffset(40, 20), C_INK, { Position = UDim2.fromOffset(10, 10) }),
			box("k2", UDim2.fromOffset(50, 30), C_B, { Position = UDim2.fromOffset(30, 40) }),
		}),
		box("List", UDim2.fromOffset(0, 0), C_C, { AutomaticSize = Enum.AutomaticSize.XY, Position = UDim2.fromOffset(120, 4) }, {
			mk("UIPadding", { PaddingLeft = UDim.new(0, 5), PaddingRight = UDim.new(0, 5), PaddingTop = UDim.new(0, 5), PaddingBottom = UDim.new(0, 5) }),
			mk("UIListLayout", { FillDirection = Enum.FillDirection.Horizontal, SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0, 5) }),
			box("c1", UDim2.fromOffset(30, 20), C_INK, { LayoutOrder = 1 }),
			box("c2", UDim2.fromOffset(40, 30), C_B, { LayoutOrder = 2 }),
			box("c3", UDim2.fromOffset(20, 10), C_A, { LayoutOrder = 3 }),
		}),
		box("Min", UDim2.fromOffset(70, 40), C_D, { AutomaticSize = Enum.AutomaticSize.XY, Position = UDim2.fromOffset(120, 60) }, {
			box("tiny", UDim2.fromOffset(10, 10), C_INK),
		}),
		box("YList", UDim2.fromOffset(80, 0), C_B, { AutomaticSize = Enum.AutomaticSize.Y, Position = UDim2.fromOffset(210, 60), AnchorPoint = Vector2.new(0, 0) }, {
			mk("UIListLayout", { FillDirection = Enum.FillDirection.Vertical, SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0, 4) }),
			box("r1", UDim2.new(1, 0, 0, 16), C_INK, { LayoutOrder = 1 }),
			box("r2", UDim2.new(0.5, 0, 0, 12), C_A, { LayoutOrder = 2 }),
		}),
	})
	cell("AutoText", {
		label("WrapY", "Automatic height with wrapped text inside", { Size = UDim2.fromOffset(120, 0), AutomaticSize = Enum.AutomaticSize.Y, TextWrapped = true, Position = UDim2.fromOffset(4, 4) }),
		label("HugXY", "Hug me", { Size = UDim2.fromOffset(0, 0), AutomaticSize = Enum.AutomaticSize.XY, Position = UDim2.fromOffset(140, 4), FontFace = FREDOKA, TextSize = 22 }, {
			mk("UIPadding", { PaddingLeft = UDim.new(0, 10), PaddingRight = UDim.new(0, 10), PaddingTop = UDim.new(0, 4), PaddingBottom = UDim.new(0, 4) }),
		}),
		label("HugX", "Chip label", { Size = UDim2.fromOffset(0, 24), AutomaticSize = Enum.AutomaticSize.X, Position = UDim2.fromOffset(140, 50) }),
		label("AnchoredHug", "Right anchored", { Size = UDim2.fromOffset(0, 24), AutomaticSize = Enum.AutomaticSize.X, AnchorPoint = Vector2.new(1, 1), Position = UDim2.new(1, -4, 1, -4) }),
	})

	-- 11. Text metrics.
	cell("Text", {
		label("LineH", "Two\nlines", { Size = UDim2.fromOffset(70, 70), TextSize = 20, LineHeight = 1.5 }),
		label("Rich", "<b>Bold</b> and <font size=\"26\" color=\"#ff6b5e\">big</font>", { Size = UDim2.fromOffset(140, 40), Position = UDim2.fromOffset(76, 0), RichText = true }),
		label("ScaledWrap", "Order up now please", { Size = UDim2.fromOffset(90, 84), Position = UDim2.fromOffset(76, 46), TextScaled = true }),
		label("ScaledMax", "Capped", { Size = UDim2.fromOffset(120, 50), Position = UDim2.fromOffset(172, 46), TextScaled = true }, { mk("UITextSizeConstraint", { MaxTextSize = 20 }) }),
		label("ScaledPad", "Padded", { Size = UDim2.fromOffset(120, 34), Position = UDim2.fromOffset(172, 100), TextScaled = true }, {
			mk("UIPadding", { PaddingLeft = UDim.new(0, 10), PaddingRight = UDim.new(0, 10), PaddingTop = UDim.new(0, 6), PaddingBottom = UDim.new(0, 6) }),
		}),
		label("TopLeft", "TL", { Size = UDim2.fromOffset(70, 60), Position = UDim2.fromOffset(0, 74), TextXAlignment = Enum.TextXAlignment.Left, TextYAlignment = Enum.TextYAlignment.Top }),
	})
	cell("TextScale", {
		box("Scaled", UDim2.fromOffset(100, 40), C_A, nil, {
			mk("UIScale", { Scale = 2 }),
			label("Fit", "Scaled", { Size = UDim2.fromScale(1, 1), TextScaled = true, BackgroundTransparency = 1 }),
		}),
		label("LongWord", "Supercalifragilistic word wrap", { Size = UDim2.fromOffset(90, 50), Position = UDim2.fromOffset(204, 0), TextWrapped = true, TextSize = 14 }),
		label("Hundred", "Hi", { Size = UDim2.fromOffset(290, 50), Position = UDim2.fromOffset(4, 84), TextScaled = true }),
	})

	-- 12. ScrollingFrame.
	cell("Scroll", {
		mk("ScrollingFrame", { Name = "SF", Size = UDim2.fromOffset(200, 100), CanvasSize = UDim2.new(0, 0, 2, 0), ScrollBarThickness = 12, BackgroundColor3 = C_INK, BorderSizePixel = 0, CanvasPosition = Vector2.new(0, 30) }, {
			box("Half", UDim2.fromScale(1, 0.5), C_A),
			box("Low", UDim2.new(0.5, 0, 0, 30), C_B, { Position = UDim2.new(0, 0, 1, -30) }),
		}),
	})

	-- 13. Rotation, Folder passthrough, padding by scale, RelativeXX under padding.
	cell("Misc", {
		box("Rot", UDim2.fromOffset(60, 40), C_A, { Position = UDim2.fromOffset(20, 20), Rotation = 30 }, {
			box("RotKid", UDim2.fromOffset(20, 10), C_B, { Position = UDim2.fromOffset(10, 10), Rotation = 15 }),
		}),
		mk("Folder", { Name = "Folder" }, { box("InFolder", UDim2.fromScale(0.2, 0.2), C_C, { Position = UDim2.fromScale(0.4, 0.1) }) }),
		box("Padded", UDim2.fromOffset(100, 50), C_D, { Position = UDim2.fromOffset(190, 4) }, {
			mk("UIPadding", { PaddingLeft = UDim.new(0.1, 0), PaddingRight = UDim.new(0.1, 0), PaddingTop = UDim.new(0.1, 0), PaddingBottom = UDim.new(0.1, 0) }),
			box("Fill", UDim2.fromScale(1, 1), C_C),
			box("XX", UDim2.fromScale(0.25, 0.25), C_INK, { SizeConstraint = Enum.SizeConstraint.RelativeXX, Position = UDim2.fromScale(1, 1), AnchorPoint = Vector2.new(1, 1) }),
		}),
		box("Neg", UDim2.new(0, 60, 0, 30), C_B, { Position = UDim2.new(1, -30, 1, -15) }),
	})

	root.Parent = parent
	return root
end
