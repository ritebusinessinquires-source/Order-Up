-- Entry script for engine_dump.mjs (needs --fixture surface_host.luau and
-- --fixture paint_ui.luau). Regenerates fixtures/paint_engine_dump.json.
local surface = hostSurface("PaintSurface", 1280, 720)
buildPaint(surface)
return GuiDump.dump(surface)
