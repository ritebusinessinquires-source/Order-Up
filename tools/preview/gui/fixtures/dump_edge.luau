-- Entry script for engine_dump.mjs (needs --fixture surface_host.luau and
-- --fixture edge_ui.luau). Regenerates fixtures/edge_engine_dump.json.
local surface = hostSurface("EdgeSurface", 1280, 720)
buildEdge(surface)
return GuiDump.dump(surface)
