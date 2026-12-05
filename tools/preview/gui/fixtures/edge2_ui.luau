-- Second edge-case fixture (scrolling, nested AutomaticSize, UIScale + layouts,
-- aspect ratio inside lists). Diffed against the real engine like edge_ui.luau.
-- Not part of the game.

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

local function buildEdge2(parent: Instance): Instance
	local root = mk("Frame", { Name = "Edge2", Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1, BorderSizePixel = 0 })
	local index = 0
	local function cell(name: string, children: { Instance }): Instance
		local col = index % 4
		local row = index // 4
		index += 1
		local frame = mk("Frame", {
			Name = name,
			Position = UDim2.fromOffset(10 + col * 318, 8 + row * 178),
			Size = UDim2.fromOffset(300, 170),
			BackgroundColor3 = C_BG,
			BorderSizePixel = 0,
		}, children)
		frame.Parent = root
		return frame
	end
	local function pad(n: number): Instance
		return mk("UIPadding", { PaddingLeft = UDim.new(0, n), PaddingRight = UDim.new(0, n), PaddingTop = UDim.new(0, n), PaddingBottom = UDim.new(0, n) })
	end

	-- 1. AutomaticCanvasSize with a list; CanvasPosition is set after parenting.
	local rows = {}
	for i = 1, 6 do
		table.insert(rows, box("row" .. i, UDim2.new(1, 0, 0, 30), if i % 2 == 0 then C_A else C_B, { LayoutOrder = i }))
	end
	table.insert(rows, pad(6))
	table.insert(rows, mk("UIListLayout", { SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0, 4) }))
	local sfAuto = mk("ScrollingFrame", { Name = "SFAuto", Size = UDim2.fromOffset(140, 100), Position = UDim2.fromOffset(4, 4), CanvasSize = UDim2.new(), AutomaticCanvasSize = Enum.AutomaticSize.Y, ScrollBarThickness = 8, BackgroundColor3 = C_INK, BorderSizePixel = 0 }, rows)
	-- 2. Explicit canvas, both axes.
	local sfXY = mk("ScrollingFrame", { Name = "SFXY", Size = UDim2.fromOffset(140, 100), Position = UDim2.fromOffset(152, 4), CanvasSize = UDim2.fromOffset(300, 260), ScrollBarThickness = 6, BackgroundColor3 = C_INK, BorderSizePixel = 0 }, {
		box("Far", UDim2.fromOffset(40, 40), C_C, { Position = UDim2.fromOffset(250, 210) }),
		box("Near", UDim2.fromOffset(60, 30), C_A, { Position = UDim2.fromOffset(60, 90) }),
		box("Half", UDim2.fromScale(0.5, 0.25), C_B, { Position = UDim2.fromScale(0.5, 0.5) }),
	})
	cell("Scroll2", { sfAuto, sfXY })

	-- 3. Grid inside an auto canvas.
	local tiles = {}
	for i = 1, 14 do
		table.insert(tiles, box("t" .. string.format("%02d", i), UDim2.fromOffset(10, 10), if i % 3 == 0 then C_C else C_A, { LayoutOrder = i }))
	end
	table.insert(tiles, pad(5))
	table.insert(tiles, mk("UIGridLayout", { CellSize = UDim2.fromOffset(40, 40), CellPadding = UDim2.fromOffset(5, 5), SortOrder = Enum.SortOrder.LayoutOrder }))
	local sfGrid = mk("ScrollingFrame", { Name = "SFGrid", Size = UDim2.fromOffset(200, 120), Position = UDim2.fromOffset(4, 4), CanvasSize = UDim2.new(), AutomaticCanvasSize = Enum.AutomaticSize.Y, ScrollBarThickness = 8, BackgroundColor3 = C_INK, BorderSizePixel = 0 }, tiles)
	cell("ScrollGrid", { sfGrid })

	-- 4. UIScale over padding + list + auto-sized text.
	cell("ScaledList", {
		box("Panel", UDim2.fromOffset(120, 90), C_D, { Position = UDim2.fromOffset(6, 6) }, {
			mk("UIScale", { Scale = 1.5 }),
			pad(4),
			mk("UIListLayout", { SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0, 6) }),
			box("a", UDim2.new(1, 0, 0, 20), C_A, { LayoutOrder = 1 }),
			box("b", UDim2.new(0.5, 0, 0, 20), C_B, { LayoutOrder = 2 }),
			label("chip", "Chip", { LayoutOrder = 3, Size = UDim2.fromOffset(0, 18), AutomaticSize = Enum.AutomaticSize.X, TextSize = 14 }, { pad(3) }),
		}),
	})

	-- 5. Nested AutomaticSize containers.
	cell("NestedAuto", {
		box("Row", UDim2.fromOffset(0, 0), C_INK, { AutomaticSize = Enum.AutomaticSize.XY, Position = UDim2.fromOffset(6, 6) }, {
			pad(6),
			mk("UIListLayout", { FillDirection = Enum.FillDirection.Horizontal, SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0, 8), VerticalAlignment = Enum.VerticalAlignment.Center }),
			box("icon", UDim2.fromOffset(36, 36), C_C, { LayoutOrder = 1 }),
			box("Col", UDim2.fromOffset(0, 0), C_D, { AutomaticSize = Enum.AutomaticSize.XY, LayoutOrder = 2 }, {
				pad(4),
				mk("UIListLayout", { SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0, 2), HorizontalAlignment = Enum.HorizontalAlignment.Right }),
				label("title", "Title text", { LayoutOrder = 1, Size = UDim2.fromOffset(0, 0), AutomaticSize = Enum.AutomaticSize.XY, TextSize = 18 }),
				label("sub", "sub", { LayoutOrder = 2, Size = UDim2.fromOffset(0, 0), AutomaticSize = Enum.AutomaticSize.XY, TextSize = 12 }),
			}),
			box("tail", UDim2.fromOffset(20, 60), C_B, { LayoutOrder = 3 }),
		}),
		-- hug frame with a child positioned by scale
		box("HugScale", UDim2.fromOffset(40, 30), C_A, { AutomaticSize = Enum.AutomaticSize.XY, Position = UDim2.fromOffset(6, 100) }, {
			box("wide", UDim2.fromOffset(90, 20), C_INK, { Position = UDim2.fromOffset(10, 5) }),
			box("pin", UDim2.fromOffset(10, 10), C_C, { AnchorPoint = Vector2.new(1, 1), Position = UDim2.fromScale(1, 1) }),
		}),
	})

	-- 6. Aspect ratio inside lists.
	cell("AspectList", {
		box("Bar", UDim2.fromOffset(288, 60), C_INK, { Position = UDim2.fromOffset(6, 6) }, {
			mk("UIListLayout", { FillDirection = Enum.FillDirection.Horizontal, SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0, 6), VerticalAlignment = Enum.VerticalAlignment.Center }),
			box("sq", UDim2.fromScale(1, 1), C_A, { LayoutOrder = 1 }, { mk("UIAspectRatioConstraint", { AspectRatio = 1 }) }),
			box("fit", UDim2.new(0, 30, 1, 0), C_B, { LayoutOrder = 2 }, { mk("UIAspectRatioConstraint", { AspectRatio = 2 }) }),
			box("dom", UDim2.new(0, 30, 0.5, 0), C_C, { LayoutOrder = 3 }, { mk("UIAspectRatioConstraint", { AspectRatio = 2, AspectType = Enum.AspectType.ScaleWithParentSize, DominantAxis = Enum.DominantAxis.Height }) }),
			box("flex", UDim2.new(0, 10, 0.8, 0), C_D, { LayoutOrder = 4 }, { mk("UIFlexItem", { FlexMode = Enum.UIFlexMode.Fill }) }),
		}),
		box("Col", UDim2.fromOffset(100, 96), C_INK, { Position = UDim2.fromOffset(6, 70) }, {
			mk("UIListLayout", { SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0.05, 0) }),
			box("q1", UDim2.fromScale(1, 0.25), C_A, { LayoutOrder = 1 }),
			box("q2", UDim2.fromScale(0.5, 0.25), C_B, { LayoutOrder = 2 }),
			box("q3", UDim2.new(1, -20, 0.3, 0), C_C, { LayoutOrder = 3 }),
		}),
		box("GridHide", UDim2.fromOffset(170, 96), C_INK, { Position = UDim2.fromOffset(120, 70) }, {
			mk("UIGridLayout", { CellSize = UDim2.fromOffset(50, 40), CellPadding = UDim2.fromOffset(6, 6), SortOrder = Enum.SortOrder.LayoutOrder, HorizontalAlignment = Enum.HorizontalAlignment.Center }),
			box("g1", UDim2.fromOffset(1, 1), C_A, { LayoutOrder = 1 }),
			box("g2", UDim2.fromOffset(1, 1), C_B, { LayoutOrder = 2, Visible = false }),
			box("g3", UDim2.fromOffset(1, 1), C_C, { LayoutOrder = 3 }),
			box("g4", UDim2.fromOffset(1, 1), C_D, { LayoutOrder = 4 }),
			box("g5", UDim2.fromOffset(1, 1), C_A, { LayoutOrder = 5 }),
		}),
	})

	-- 7. Centred list of auto-sized text, capped paragraph width.
	cell("TextList", {
		box("Stack", UDim2.fromOffset(288, 158), C_INK, { Position = UDim2.fromOffset(6, 6) }, {
			pad(6),
			mk("UIListLayout", { SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0, 5), HorizontalAlignment = Enum.HorizontalAlignment.Center }),
			label("pill", "Pill button", { LayoutOrder = 1, Size = UDim2.fromOffset(0, 0), AutomaticSize = Enum.AutomaticSize.XY }, {
				mk("UIPadding", { PaddingLeft = UDim.new(0, 14), PaddingRight = UDim.new(0, 14), PaddingTop = UDim.new(0, 6), PaddingBottom = UDim.new(0, 6) }),
				mk("UICorner", { CornerRadius = UDim.new(1, 0) }),
				mk("UIStroke", { Thickness = 3, Color = C_B }),
			}),
			label("para", "A paragraph that wraps inside a capped width and grows downwards", { LayoutOrder = 2, Size = UDim2.fromOffset(0, 0), AutomaticSize = Enum.AutomaticSize.XY, TextWrapped = true, TextSize = 14 }, {
				mk("UISizeConstraint", { MaxSize = Vector2.new(160, math.huge) }),
				pad(4),
			}),
			label("full", "Full width wrapped paragraph of text in a list", { LayoutOrder = 3, Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, TextWrapped = true, TextSize = 14, TextXAlignment = Enum.TextXAlignment.Left }),
		}),
	})

	root.Parent = parent
	;(sfAuto :: any).CanvasPosition = Vector2.new(0, 40)
	;(sfXY :: any).CanvasPosition = Vector2.new(50, 80)
	return root
end
