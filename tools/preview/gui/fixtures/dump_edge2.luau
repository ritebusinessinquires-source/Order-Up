-- Entry script for engine_dump.mjs (needs --fixture surface_host.luau and
-- --fixture edge2_ui.luau). Regenerates fixtures/edge2_engine_dump.json.
local surface = hostSurface("Edge2Surface", 1280, 720)
buildEdge2(surface)
return GuiDump.dump(surface)
