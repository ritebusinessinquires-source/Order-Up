-- Host for laying out UI in a headless engine session (Open Cloud Luau Execution).
--
-- The engine computes AbsolutePosition/AbsoluteSize synchronously for a SurfaceGui
-- with a fixed CanvasSize that is adorned to a part in the workspace, at any
-- resolution. (A ScreenGui in StarterGui also works but is stuck at 800x600, and a
-- BillboardGui reports zeros.) Parent your UI to the returned SurfaceGui, then
-- `return GuiDump.dump(surface)`.
local function hostSurface(name: string, width: number, height: number): SurfaceGui
	local part = Instance.new("Part")
	part.Name = name .. "Host"
	part.Anchored = true
	part.Size = Vector3.new(width / 100, height / 100, 1)
	part.Parent = workspace

	local surface = Instance.new("SurfaceGui")
	surface.Name = name
	surface.SizingMode = Enum.SurfaceGuiSizingMode.FixedSize
	surface.CanvasSize = Vector2.new(width, height)
	surface.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	surface.Adornee = part
	surface.Parent = part
	return surface
end
