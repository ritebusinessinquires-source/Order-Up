-- Measures real text widths in the engine for the font families the previewer
-- bundles, so calibrate.mjs can fit TextSize -> em size per family/weight.
-- Uses TextService:GetTextBoundsAsync because that is the only API that loads
-- the real font headlessly (GuiObjects in Luau Execution always measure with
-- Source Sans Pro). Returns rows { family, weight, size, stringIndex, x, y }.
local TextService = game:GetService("TextService")

local FAMILIES: { { any } } = {
	{ "FredokaOne", { 400 } },
	{ "Nunito", { 400, 600, 700, 800, 900 } },
	{ "GothamSSm", { 400, 500, 700, 900 } },
	{ "Montserrat", { 400, 500, 600, 700, 800, 900 } },
	{ "BuilderSans", { 400, 500, 600, 700, 800, 900 } },
	{ "LuckiestGuy", { 400 } },
	{ "Bangers", { 400 } },
	{ "SourceSansPro", { 300, 400, 600, 700 } },
	{ "Roboto", { 400, 500, 700 } },
	{ "LegacyArial", { 400 } },
	{ "Arial", { 400, 700 } },
	{ "Ubuntu", { 400, 500, 700 } },
	{ "TitilliumWeb", { 400, 600, 700 } },
	{ "Oswald", { 400, 600, 700 } },
	{ "PermanentMarker", { 400 } },
	{ "ComicNeueAngular", { 400, 700 } },
	{ "PatrickHand", { 400 } },
	{ "PressStart2P", { 400 } },
}
local STRINGS = {
	"The quick brown fox jumps",
	"ORDER UP! 0123456789",
	"Grab Chop Dash Wash",
	"1,240 pts x3",
	"Sunny's Diner - Noodle House",
}
local SIZES = { 12, 16, 20, 28, 40, 64, 96 }

local weightByValue: { [number]: Enum.FontWeight } = {}
for _, item in Enum.FontWeight:GetEnumItems() do
	weightByValue[item.Value] = item
end

local rows = {}
local failures = {}
for _, entry in FAMILIES do
	local family: string = entry[1]
	for _, weight in entry[2] do
		local font = Font.new(`rbxasset://fonts/families/{family}.json`, weightByValue[weight])
		for si, text in STRINGS do
			for _, size in SIZES do
				local params = Instance.new("GetTextBoundsParams")
				params.Text = text
				params.Font = font
				params.Size = size
				params.Width = 100000
				local ok, bounds = pcall(function()
					return TextService:GetTextBoundsAsync(params)
				end)
				if ok then
					table.insert(rows, { family, weight, size, si, bounds.X, bounds.Y })
				else
					failures[`{family}|{weight}`] = tostring(bounds)
				end
			end
		end
	end
end
return { rows = rows, failures = failures, strings = STRINGS }
