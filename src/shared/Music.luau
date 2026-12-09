--!strict
-- Which tune plays where. Pure data and lookups, so it can be unit tested: the tunes
-- themselves are regions of one music file (Assets.tracks, made by tools/audio/music.py).

local Music = {}

-- The tune for any kitchen whose theme has none of its own.
Music.DEFAULT = "kitchen"
-- The tune for the plaza.
Music.PLAZA = "plaza"

-- Every tune the generator makes; Assets.tracks has a region for each.
Music.tracks = table.freeze({
	"kitchen", -- sunny ukulele shuffle
	"plaza", -- relaxed bossa
	"night", -- swung minor blues
	"east", -- pentatonic zither and flute
	"western", -- whistled trail tune
	"spooky", -- tiptoeing minor waltz
	"space", -- floaty synth pop
	"sea", -- steel-pan calypso
	"frost", -- music-box sparkle
	"lava", -- stomping minor romp
	"alien", -- wobbly whole-tone theremin
	"zombie", -- lurching oom-pah
})

-- Kitchen theme (Levels: LevelDef.theme) -> tune.
local THEMES: { [string]: string } = table.freeze({
	diner = "kitchen",
	canteen = "kitchen",
	grocer = "kitchen",
	bistro = "night",
	drivein = "night",
	bamboo = "east",
	market = "east",
	saloon = "western",
	canyon = "western",
	camp = "western",
	pipes = "western", -- the taqueria
	manor = "spooky",
	castle = "spooky",
	space = "space",
	beach = "sea",
	harbor = "sea",
	glacier = "frost",
	volcano = "lava",
	foundry = "lava",
	subway = "night",
	rooftop = "night",
	jungle = "east",
	airship = "sea",
	summit = "frost",
})

-- Families of themes that share a tune by the start of their name ("alien_diner", ...).
local PREFIXES: { { prefix: string, track: string } } = {
	{ prefix = "alien", track = "alien" },
	{ prefix = "zombie", track = "zombie" },
}

function Music.forTheme(theme: string): string
	local track = THEMES[theme]
	if track then
		return track
	end
	for _, family in PREFIXES do
		if string.sub(theme, 1, #family.prefix) == family.prefix then
			return family.track
		end
	end
	return Music.DEFAULT
end

-- The tune for where the player is: the plaza, or a kitchen with this theme.
function Music.forPlace(phase: string, theme: string): string
	if phase == "hub" then
		return Music.PLAZA
	end
	return Music.forTheme(theme)
end

return Music
