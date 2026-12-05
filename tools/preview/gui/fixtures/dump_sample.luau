-- Entry script for engine_dump.mjs (needs --fixture surface_host.luau and
-- --fixture sample_ui.luau). Regenerates fixtures/sample_engine_dump.json.
local surface = hostSurface("SampleSurface", 1280, 720)
buildSample(surface)
return GuiDump.dump(surface)
