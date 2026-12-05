--!strict
-- GuiDump: serialise a Roblox UI tree into plain tables (JSON-safe) so it can be
-- rendered offline by tools/preview/gui/render_gui.mjs.
--
-- Dev tooling only. Safe on server or client; never errors on unknown classes or
-- properties (every read is pcall-guarded).
--
-- Node shape:
--   { class: string, name: string, props: { [string]: any }, children: { Node },
--     abs: { x, y, w, h, rotation }? }   -- engine-computed rect, GuiBase2d only
--
-- Encodings: UDim2 -> {xs, xo, ys, yo} | UDim -> {s, o} | Vector2 -> {x, y}
--   Color3 -> {r, g, b} (0-1) | Rect -> {minX, minY, maxX, maxY} | EnumItem -> Name
--   ColorSequence -> { {t, r, g, b} } | NumberSequence -> { {t, v} }
--   Font -> { family, weight, weightValue, style }
--   +-inf -> +-1e18, NaN -> 0

local GuiDump = {}

export type Node = {
	class: string,
	name: string,
	props: { [string]: any },
	children: { Node },
	abs: { number }?,
}

local HUGE = 1e18

local function num(v: number): number
	if v ~= v then
		return 0
	elseif v == math.huge then
		return HUGE
	elseif v == -math.huge then
		return -HUGE
	end
	return v
end

local function encode(v: any): any
	local t = typeof(v)
	if t == "number" then
		return num(v)
	elseif t == "string" or t == "boolean" then
		return v
	elseif t == "UDim2" then
		return { num(v.X.Scale), num(v.X.Offset), num(v.Y.Scale), num(v.Y.Offset) }
	elseif t == "UDim" then
		return { num(v.Scale), num(v.Offset) }
	elseif t == "Vector2" then
		return { num(v.X), num(v.Y) }
	elseif t == "Vector3" then
		return { num(v.X), num(v.Y), num(v.Z) }
	elseif t == "Color3" then
		return { num(v.R), num(v.G), num(v.B) }
	elseif t == "Rect" then
		return { num(v.Min.X), num(v.Min.Y), num(v.Max.X), num(v.Max.Y) }
	elseif t == "EnumItem" then
		return v.Name
	elseif t == "ColorSequence" then
		local out = {}
		for _, kp in v.Keypoints do
			table.insert(out, { num(kp.Time), num(kp.Value.R), num(kp.Value.G), num(kp.Value.B) })
		end
		return out
	elseif t == "NumberSequence" then
		local out = {}
		for _, kp in v.Keypoints do
			table.insert(out, { num(kp.Time), num(kp.Value) })
		end
		return out
	elseif t == "Font" then
		return {
			family = v.Family,
			weight = v.Weight.Name,
			weightValue = v.Weight.Value,
			style = v.Style.Name,
		}
	elseif t == "Content" then
		local ok, uri = pcall(function()
			return v.Uri
		end)
		return if ok then uri else nil
	end
	return nil
end

local GUI_BASE = {
	"Size",
	"Position",
	"AnchorPoint",
	"Rotation",
	"Visible",
	"ZIndex",
	"LayoutOrder",
	"BackgroundColor3",
	"BackgroundTransparency",
	"BorderSizePixel",
	"BorderColor3",
	"BorderMode",
	"ClipsDescendants",
	"AutomaticSize",
	"SizeConstraint",
}

local TEXT = {
	"Text",
	"ContentText",
	"TextColor3",
	"TextTransparency",
	"TextSize",
	"TextScaled",
	"TextWrapped",
	"RichText",
	"TextXAlignment",
	"TextYAlignment",
	"TextStrokeColor3",
	"TextStrokeTransparency",
	"TextTruncate",
	"LineHeight",
	"MaxVisibleGraphemes",
	"FontFace",
	"TextBounds",
	"TextFits",
}

local IMAGE = {
	"Image",
	"ImageColor3",
	"ImageTransparency",
	"ImageRectOffset",
	"ImageRectSize",
	"ScaleType",
	"SliceCenter",
	"SliceScale",
	"TileSize",
	"ResampleMode",
}

-- { IsA class, property names }. Every matching row is applied, so subclasses
-- pick up their base-class rows too.
local SPEC: { { any } } = {
	{ "GuiObject", GUI_BASE },
	{ "TextLabel", TEXT },
	{ "TextButton", TEXT },
	{ "TextBox", TEXT },
	{ "TextBox", { "PlaceholderText", "PlaceholderColor3" } },
	{ "ImageLabel", IMAGE },
	{ "ImageButton", IMAGE },
	{ "GuiButton", { "AutoButtonColor" } },
	{ "CanvasGroup", { "GroupTransparency", "GroupColor3" } },
	{
		"ScrollingFrame",
		{
			"CanvasSize",
			"CanvasPosition",
			"AutomaticCanvasSize",
			"ScrollBarThickness",
			"ScrollBarImageColor3",
			"ScrollBarImageTransparency",
			"ScrollingDirection",
			"VerticalScrollBarInset",
			"HorizontalScrollBarInset",
			"VerticalScrollBarPosition",
			"AbsoluteCanvasSize",
			"AbsoluteWindowSize",
		},
	},
	{
		"ViewportFrame",
		{ "ImageColor3", "ImageTransparency", "Ambient", "LightColor" },
	},
	{ "VideoFrame", { "Video" } },
	{ "LayerCollector", { "Enabled", "ZIndexBehavior" } },
	{ "ScreenGui", { "IgnoreGuiInset", "DisplayOrder", "ScreenInsets" } },
	{
		"BillboardGui",
		{
			"Size",
			"SizeOffset",
			"StudsOffset",
			"StudsOffsetWorldSpace",
			"ExtentsOffset",
			"AlwaysOnTop",
			"MaxDistance",
			"LightInfluence",
			"ClipsDescendants",
		},
	},
	{
		"SurfaceGui",
		{
			"CanvasSize",
			"SizingMode",
			"PixelsPerStud",
			"Face",
			"AlwaysOnTop",
			"LightInfluence",
			"ClipsDescendants",
		},
	},
	{ "UICorner", { "CornerRadius" } },
	{
		"UIStroke",
		{
			"Color",
			"Thickness",
			"Transparency",
			"ApplyStrokeMode",
			"LineJoinMode",
			"Enabled",
			"BorderStrokePosition",
			"StrokeSizingMode",
		},
	},
	{ "UIPadding", { "PaddingLeft", "PaddingRight", "PaddingTop", "PaddingBottom" } },
	{
		"UIGridStyleLayout",
		{
			"FillDirection",
			"HorizontalAlignment",
			"VerticalAlignment",
			"SortOrder",
			"AbsoluteContentSize",
		},
	},
	{
		"UIListLayout",
		{ "Padding", "Wraps", "HorizontalFlex", "VerticalFlex", "ItemLineAlignment" },
	},
	{
		"UIGridLayout",
		{ "CellSize", "CellPadding", "FillDirectionMaxCells", "StartCorner" },
	},
	{ "UITableLayout", { "Padding", "FillEmptySpaceColumns", "FillEmptySpaceRows", "MajorAxis" } },
	{ "UIPageLayout", { "Padding", "Circular" } },
	{ "UIAspectRatioConstraint", { "AspectRatio", "AspectType", "DominantAxis" } },
	{ "UISizeConstraint", { "MinSize", "MaxSize" } },
	{ "UITextSizeConstraint", { "MinTextSize", "MaxTextSize" } },
	{ "UIScale", { "Scale" } },
	{ "UIGradient", { "Color", "Transparency", "Rotation", "Offset", "Enabled" } },
	{
		"UIFlexItem",
		{ "FlexMode", "GrowRatio", "ShrinkRatio", "ItemLineAlignment" },
	},
}

local function readProp(inst: Instance, prop: string): any
	local ok, value = pcall(function()
		return (inst :: any)[prop]
	end)
	if not ok then
		return nil
	end
	return encode(value)
end

local function isA(inst: Instance, className: string): boolean
	local ok, result = pcall(function()
		return inst:IsA(className)
	end)
	return ok and result == true
end

-- Is this something that draws nothing, along with everything under it?
local function hidden(inst: Instance): boolean
	if isA(inst, "GuiObject") then
		return (inst :: any).Visible == false
	elseif isA(inst, "LayerCollector") then
		return (inst :: any).Enabled == false
	end
	return false
end

local function dumpNode(inst: Instance, visibleOnly: boolean): Node
	local props: { [string]: any } = {}
	for _, row in SPEC do
		if isA(inst, row[1]) then
			for _, prop in row[2] :: { string } do
				if props[prop] == nil then
					props[prop] = readProp(inst, prop)
				end
			end
		end
	end

	local node: Node = {
		class = inst.ClassName,
		name = inst.Name,
		props = props,
		children = {},
	}

	if isA(inst, "GuiBase2d") then
		local ok, abs = pcall(function(): { number }
			local gui = inst :: any
			local pos: Vector2 = gui.AbsolutePosition
			local size: Vector2 = gui.AbsoluteSize
			local rot: number = gui.AbsoluteRotation
			return { num(pos.X), num(pos.Y), num(size.X), num(size.Y), num(rot) }
		end)
		if ok then
			node.abs = abs
		end
	end

	for _, child in inst:GetChildren() do
		-- hidden objects take no part in layout either, so a dump for drawing can drop them
		if not (visibleOnly and hidden(child)) then
			table.insert(node.children, dumpNode(child, visibleOnly))
		end
	end
	return node
end

-- Serialise `root` and everything under it. With `visibleOnly`, objects that are not
-- visible are left out along with everything under them (a much smaller document).
function GuiDump.dump(root: Instance, visibleOnly: boolean?): { [string]: any }
	return dumpNode(root, visibleOnly == true) :: any
end

-- Serialise several roots (e.g. every ScreenGui in a PlayerGui) into one document.
function GuiDump.dumpAll(roots: { Instance }, visibleOnly: boolean?): { [string]: any }
	local out = {}
	for _, root in roots do
		table.insert(out, dumpNode(root, visibleOnly == true))
	end
	return { roots = out }
end

return GuiDump
