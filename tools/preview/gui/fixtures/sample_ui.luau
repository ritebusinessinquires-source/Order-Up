-- Fixture for validating the GUI previewer against the real engine.
-- `buildSample(parent)` builds a HUD-like tree that exercises the layout features
-- the previewer supports. Not part of the game.

local function make(className: string, props: { [string]: any }, children: { Instance }?): Instance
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

local INK = Color3.fromRGB(43, 33, 64)
local CREAM = Color3.fromRGB(255, 246, 228)
local TEAL = Color3.fromRGB(38, 198, 190)
local CORAL = Color3.fromRGB(255, 107, 94)
local SUN = Color3.fromRGB(255, 200, 61)
local FREDOKA = Font.new("rbxasset://fonts/families/FredokaOne.json")
local NUNITO_BOLD = Font.new("rbxasset://fonts/families/Nunito.json", Enum.FontWeight.ExtraBold)

local function ticket(order: number, title: string, color: Color3): Instance
	return make("Frame", {
		Name = "Ticket" .. order,
		LayoutOrder = order,
		Size = UDim2.fromScale(0.2, 1),
		BackgroundColor3 = CREAM,
		BorderSizePixel = 0,
	}, {
		make("UIAspectRatioConstraint", { AspectRatio = 0.8 }),
		make("UICorner", { CornerRadius = UDim.new(0.12, 0) }),
		make("UIStroke", { Color = INK, Thickness = 3 }),
		make("UIPadding", {
			PaddingLeft = UDim.new(0.08, 0),
			PaddingRight = UDim.new(0.08, 0),
			PaddingTop = UDim.new(0, 6),
			PaddingBottom = UDim.new(0, 6),
		}),
		make("TextLabel", {
			Name = "Title",
			Size = UDim2.fromScale(1, 0.24),
			BackgroundTransparency = 1,
			Text = title,
			TextScaled = true,
			FontFace = FREDOKA,
			TextColor3 = INK,
		}),
		make("Frame", {
			Name = "Dish",
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.52),
			Size = UDim2.fromScale(0.62, 0.62),
			SizeConstraint = Enum.SizeConstraint.RelativeXX,
			BackgroundColor3 = color,
			BorderSizePixel = 0,
		}, {
			make("UICorner", { CornerRadius = UDim.new(1, 0) }),
			make("UIStroke", { Color = INK, Thickness = 2 }),
		}),
		make("Frame", {
			Name = "PatienceTrack",
			AnchorPoint = Vector2.new(0.5, 1),
			Position = UDim2.fromScale(0.5, 1),
			Size = UDim2.new(1, 0, 0, 10),
			BackgroundColor3 = INK,
			BorderSizePixel = 0,
		}, {
			make("UICorner", { CornerRadius = UDim.new(1, 0) }),
			make("Frame", {
				Name = "Fill",
				Size = UDim2.fromScale(0.25 * order, 1),
				BackgroundColor3 = Color3.new(1, 1, 1),
				BorderSizePixel = 0,
			}, {
				make("UICorner", { CornerRadius = UDim.new(1, 0) }),
				make("UIGradient", {
					Color = ColorSequence.new(CORAL, SUN),
				}),
			}),
		}),
	})
end

local function buildSample(parent: Instance): Instance
	local root = make("Frame", {
		Name = "Root",
		Size = UDim2.fromScale(1, 1),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
	})

	-- Top bar: horizontal list of aspect-constrained tickets.
	make("Frame", {
		Name = "TopBar",
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 12),
		Size = UDim2.fromScale(0.6, 0.22),
		BackgroundColor3 = INK,
		BackgroundTransparency = 0.6,
		BorderSizePixel = 0,
		Parent = root,
	}, {
		make("UICorner", { CornerRadius = UDim.new(0, 18) }),
		make("UIPadding", {
			PaddingLeft = UDim.new(0, 14),
			PaddingRight = UDim.new(0, 14),
			PaddingTop = UDim.new(0, 10),
			PaddingBottom = UDim.new(0, 10),
		}),
		make("UIListLayout", {
			FillDirection = Enum.FillDirection.Horizontal,
			HorizontalAlignment = Enum.HorizontalAlignment.Center,
			VerticalAlignment = Enum.VerticalAlignment.Center,
			SortOrder = Enum.SortOrder.LayoutOrder,
			Padding = UDim.new(0.02, 4),
		}),
		ticket(3, "Loaded Bowl", TEAL),
		ticket(1, "Plain Jane", SUN),
		ticket(2, "The Works", CORAL),
	})

	-- Stroked pill with icon dot and text (top-left).
	make("Frame", {
		Name = "TimerPill",
		Position = UDim2.new(0, 16, 0, 16),
		Size = UDim2.new(0.14, 0, 0.075, 0),
		BackgroundColor3 = CREAM,
		BorderSizePixel = 0,
		Parent = root,
	}, {
		make("UICorner", { CornerRadius = UDim.new(1, 0) }),
		make("UIStroke", { Color = INK, Thickness = 4 }),
		make("UISizeConstraint", { MinSize = Vector2.new(120, 36), MaxSize = Vector2.new(260, 64) }),
		make("Frame", {
			Name = "Dot",
			AnchorPoint = Vector2.new(0, 0.5),
			Position = UDim2.new(0, 8, 0.5, 0),
			Size = UDim2.fromScale(0.7, 0.7),
			SizeConstraint = Enum.SizeConstraint.RelativeYY,
			BackgroundColor3 = CORAL,
			BorderSizePixel = 0,
		}, { make("UICorner", { CornerRadius = UDim.new(1, 0) }) }),
		make("TextLabel", {
			Name = "Time",
			AnchorPoint = Vector2.new(1, 0.5),
			Position = UDim2.new(1, -12, 0.5, 0),
			Size = UDim2.fromScale(0.62, 0.8),
			BackgroundTransparency = 1,
			Text = "2:47",
			TextScaled = true,
			FontFace = FREDOKA,
			TextColor3 = INK,
			TextXAlignment = Enum.TextXAlignment.Right,
		}),
	})

	-- Score card with UIScale (top-right).
	make("Frame", {
		Name = "ScoreCard",
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -16, 0, 16),
		Size = UDim2.fromOffset(110, 40),
		BackgroundColor3 = SUN,
		BorderSizePixel = 0,
		Parent = root,
	}, {
		make("UIScale", { Scale = 1.5 }),
		make("UICorner", { CornerRadius = UDim.new(0, 10) }),
		make("UIStroke", { Color = INK, Thickness = 2 }),
		make("UIPadding", { PaddingLeft = UDim.new(0, 8), PaddingRight = UDim.new(0, 8) }),
		make("TextLabel", {
			Name = "Score",
			Size = UDim2.fromScale(1, 1),
			BackgroundTransparency = 1,
			Text = "1,240",
			TextSize = 24,
			FontFace = FREDOKA,
			TextColor3 = INK,
			TextXAlignment = Enum.TextXAlignment.Right,
		}),
		make("Frame", {
			Name = "Badge",
			AnchorPoint = Vector2.new(0, 0.5),
			Position = UDim2.new(0, 0, 0.5, 0),
			Size = UDim2.fromOffset(20, 20),
			BackgroundColor3 = CORAL,
			BorderSizePixel = 0,
		}, { make("UICorner", { CornerRadius = UDim.new(0, 6) }) }),
	})

	-- Grid of level cards (centre).
	make("Frame", {
		Name = "Grid",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.56),
		Size = UDim2.fromScale(0.5, 0.36),
		BackgroundColor3 = CREAM,
		BorderSizePixel = 0,
		Parent = root,
	}, {
		make("UICorner", { CornerRadius = UDim.new(0, 16) }),
		make("UIStroke", { Color = INK, Thickness = 3 }),
		make("UIPadding", {
			PaddingLeft = UDim.new(0.03, 0),
			PaddingRight = UDim.new(0.03, 0),
			PaddingTop = UDim.new(0.06, 0),
			PaddingBottom = UDim.new(0.06, 0),
		}),
		make("UIGridLayout", {
			CellSize = UDim2.new(0.3, 0, 0.45, 0),
			CellPadding = UDim2.new(0.05, 0, 0.1, 0),
			HorizontalAlignment = Enum.HorizontalAlignment.Center,
			VerticalAlignment = Enum.VerticalAlignment.Center,
			SortOrder = Enum.SortOrder.LayoutOrder,
		}),
		make("TextLabel", { Name = "A", LayoutOrder = 1, Text = "Diner", TextScaled = true, FontFace = NUNITO_BOLD, BackgroundColor3 = TEAL, TextColor3 = CREAM, BorderSizePixel = 0 }, { make("UICorner", { CornerRadius = UDim.new(0, 8) }) }),
		make("TextLabel", { Name = "B", LayoutOrder = 2, Text = "Noodles", TextScaled = true, FontFace = NUNITO_BOLD, BackgroundColor3 = CORAL, TextColor3 = CREAM, BorderSizePixel = 0 }, { make("UICorner", { CornerRadius = UDim.new(0, 8) }) }),
		make("TextLabel", { Name = "C", LayoutOrder = 3, Text = "Tacos", TextScaled = true, FontFace = NUNITO_BOLD, BackgroundColor3 = SUN, TextColor3 = INK, BorderSizePixel = 0 }, { make("UICorner", { CornerRadius = UDim.new(0, 8) }) }),
		make("TextLabel", { Name = "D", LayoutOrder = 4, Text = "Locked", TextSize = 18, FontFace = NUNITO_BOLD, BackgroundColor3 = INK, TextColor3 = CREAM, BorderSizePixel = 0 }, { make("UICorner", { CornerRadius = UDim.new(0, 8) }) }),
		make("TextLabel", { Name = "E", LayoutOrder = 5, Text = "Wrapped text that should flow onto lines", TextSize = 14, TextWrapped = true, FontFace = NUNITO_BOLD, BackgroundColor3 = INK, TextColor3 = CREAM, BorderSizePixel = 0 }, { make("UICorner", { CornerRadius = UDim.new(0, 8) }) }),
	})

	-- Rotated card (left).
	make("Frame", {
		Name = "Rotated",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.12, 0.55),
		Size = UDim2.fromOffset(150, 96),
		Rotation = -8,
		BackgroundColor3 = CREAM,
		BorderSizePixel = 0,
		Parent = root,
	}, {
		make("UICorner", { CornerRadius = UDim.new(0, 12) }),
		make("UIStroke", { Color = INK, Thickness = 3 }),
		make("TextLabel", {
			Name = "Label",
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.5),
			Size = UDim2.fromScale(0.85, 0.6),
			BackgroundTransparency = 1,
			Text = "ORDER UP!",
			TextScaled = true,
			FontFace = FREDOKA,
			TextColor3 = CORAL,
		}, { make("UIStroke", { Color = INK, Thickness = 2 }) }),
	})

	-- Vertical list with AutomaticSize, flex item and mixed alignment (right).
	make("Frame", {
		Name = "Side",
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, -16, 0.56, 0),
		Size = UDim2.new(0.16, 0, 0, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		BackgroundColor3 = INK,
		BackgroundTransparency = 0.2,
		BorderSizePixel = 0,
		Parent = root,
	}, {
		make("UICorner", { CornerRadius = UDim.new(0, 12) }),
		make("UIPadding", {
			PaddingLeft = UDim.new(0, 10),
			PaddingRight = UDim.new(0, 10),
			PaddingTop = UDim.new(0, 10),
			PaddingBottom = UDim.new(0, 10),
		}),
		make("UIListLayout", {
			FillDirection = Enum.FillDirection.Vertical,
			HorizontalAlignment = Enum.HorizontalAlignment.Right,
			SortOrder = Enum.SortOrder.LayoutOrder,
			Padding = UDim.new(0, 8),
		}),
		make("TextLabel", { Name = "H", LayoutOrder = 1, Size = UDim2.new(1, 0, 0, 28), BackgroundTransparency = 1, Text = "Chefs", TextSize = 22, FontFace = FREDOKA, TextColor3 = CREAM, TextXAlignment = Enum.TextXAlignment.Left }),
		make("Frame", { Name = "Row1", LayoutOrder = 2, Size = UDim2.new(1, 0, 0, 30), BackgroundColor3 = TEAL, BorderSizePixel = 0 }, { make("UICorner", { CornerRadius = UDim.new(0, 8) }) }),
		make("Frame", { Name = "Row2", LayoutOrder = 3, Size = UDim2.new(0.7, 0, 0, 30), BackgroundColor3 = CORAL, BorderSizePixel = 0 }, { make("UICorner", { CornerRadius = UDim.new(0, 8) }) }),
		make("TextLabel", { Name = "Auto", LayoutOrder = 4, Size = UDim2.new(0, 0, 0, 24), AutomaticSize = Enum.AutomaticSize.X, BackgroundColor3 = SUN, BorderSizePixel = 0, Text = "auto width", TextSize = 16, FontFace = NUNITO_BOLD, TextColor3 = INK }, { make("UIPadding", { PaddingLeft = UDim.new(0, 8), PaddingRight = UDim.new(0, 8) }), make("UICorner", { CornerRadius = UDim.new(0, 6) }) }),
	})

	-- Bottom hint bar: horizontal list with a flex-fill spacer and hug-content chips.
	make("Frame", {
		Name = "Hints",
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -14),
		Size = UDim2.new(0.5, 0, 0, 44),
		BackgroundColor3 = CREAM,
		BorderSizePixel = 0,
		Parent = root,
	}, {
		make("UICorner", { CornerRadius = UDim.new(1, 0) }),
		make("UIStroke", { Color = INK, Thickness = 3 }),
		make("UIPadding", { PaddingLeft = UDim.new(0, 12), PaddingRight = UDim.new(0, 12) }),
		make("UIListLayout", {
			FillDirection = Enum.FillDirection.Horizontal,
			VerticalAlignment = Enum.VerticalAlignment.Center,
			SortOrder = Enum.SortOrder.LayoutOrder,
			Padding = UDim.new(0, 8),
		}),
		make("TextLabel", { Name = "K1", LayoutOrder = 1, Size = UDim2.fromOffset(30, 30), BackgroundColor3 = INK, BorderSizePixel = 0, Text = "E", TextSize = 18, FontFace = FREDOKA, TextColor3 = CREAM }, { make("UICorner", { CornerRadius = UDim.new(0, 8) }) }),
		make("TextLabel", { Name = "L1", LayoutOrder = 2, Size = UDim2.fromOffset(60, 30), BackgroundTransparency = 1, Text = "Grab", TextSize = 18, FontFace = NUNITO_BOLD, TextColor3 = INK, TextXAlignment = Enum.TextXAlignment.Left }),
		make("Frame", { Name = "Spacer", LayoutOrder = 3, Size = UDim2.fromOffset(10, 6), BackgroundColor3 = TEAL, BorderSizePixel = 0 }, { make("UIFlexItem", { FlexMode = Enum.UIFlexMode.Fill }) }),
		make("TextLabel", { Name = "K2", LayoutOrder = 4, Size = UDim2.fromOffset(52, 30), BackgroundColor3 = INK, BorderSizePixel = 0, Text = "Shift", TextSize = 14, FontFace = FREDOKA, TextColor3 = CREAM }, { make("UICorner", { CornerRadius = UDim.new(0, 8) }) }),
		make("TextLabel", { Name = "L2", LayoutOrder = 5, Size = UDim2.fromOffset(52, 30), BackgroundTransparency = 1, Text = "Dash", TextSize = 18, FontFace = NUNITO_BOLD, TextColor3 = INK, TextXAlignment = Enum.TextXAlignment.Left }),
	})

	-- Aspect-ratio cases (bottom-left).
	make("Frame", {
		Name = "AspectFit",
		Position = UDim2.new(0, 16, 1, -120),
		Size = UDim2.fromOffset(160, 100),
		BackgroundColor3 = TEAL,
		BorderSizePixel = 0,
		Parent = root,
	}, {
		make("UIAspectRatioConstraint", { AspectRatio = 1 }),
		make("Frame", {
			Name = "ScaleParent",
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.5),
			Size = UDim2.fromScale(0.5, 0.2),
			BackgroundColor3 = SUN,
			BorderSizePixel = 0,
		}, {
			make("UIAspectRatioConstraint", {
				AspectRatio = 2,
				AspectType = Enum.AspectType.ScaleWithParentSize,
				DominantAxis = Enum.DominantAxis.Width,
			}),
		}),
	})

	-- Wrapping list (bottom-right).
	local wrap = make("Frame", {
		Name = "Wrap",
		AnchorPoint = Vector2.new(1, 1),
		Position = UDim2.new(1, -16, 1, -14),
		Size = UDim2.fromOffset(170, 96),
		BackgroundColor3 = CREAM,
		BorderSizePixel = 0,
		ClipsDescendants = true,
		Parent = root,
	}, {
		make("UIPadding", { PaddingLeft = UDim.new(0, 6), PaddingTop = UDim.new(0, 6), PaddingRight = UDim.new(0, 6), PaddingBottom = UDim.new(0, 6) }),
		make("UIListLayout", {
			FillDirection = Enum.FillDirection.Horizontal,
			SortOrder = Enum.SortOrder.LayoutOrder,
			Wraps = true,
			Padding = UDim.new(0, 6),
		}),
	})
	for i = 1, 7 do
		make("Frame", {
			Name = "Chip" .. i,
			LayoutOrder = i,
			Size = UDim2.fromOffset(30 + (i % 3) * 14, 24),
			BackgroundColor3 = if i % 2 == 0 then CORAL else TEAL,
			BorderSizePixel = 0,
			Parent = wrap,
		}, { make("UICorner", { CornerRadius = UDim.new(0, 6) }) })
	end

	root.Parent = parent
	return root
end
