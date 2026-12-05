--!strict
-- Kitchen definitions. Maps are drawn top-down, first row = far side from the camera.
--
--   .  floor            1-4  chef spawn (floor)        (space) no floor, ground only
--   ~  chasm: the ground is missing for this whole column (bridges and belts span it)
--   #  counter          K    chopping board            G  grill        O  pot
--   L  clean plates     R    dirty plate return        S  sink         T  trash
--   P  the pass (serve) > < ^ v  conveyor belt         a-z  ingredient crate (see `crates`)

local Types = require(script.Parent.Types)

type LevelDef = Types.LevelDef

local Levels = {}

local LIST: { LevelDef } = {
	{
		id = "diner",
		index = 1,
		name = "Sunny Side Diner",
		tagline = "Burgers, salads and a gentle lunch rush.",
		theme = "diner",
		dish = "plate",
		duration = 180,
		plates = 4,
		recipes = { "burger_plain", "salad", "burger_garden", "burger_works" },
		orderInterval = 17,
		maxOrders = 5,
		stars = { 80, 180, 300 },
		crates = { b = "bun", p = "patty", l = "lettuce", t = "tomato" },
		map = {
			"#bp##PP##lt##",
			"L...........T",
			"#...........#",
			"#..KK###GG..#",
			"#...........#",
			"#.1..3.4..2.#",
			"#############",
		},
	},
	{
		id = "market",
		index = 2,
		name = "Lantern Noodle House",
		tagline = "Two rooms, one doorway. Pass it over the counter!",
		theme = "market",
		dish = "bowl",
		duration = 210,
		plates = 4,
		recipes = { "bowl_classic", "bowl_forest", "bowl_sunrise", "bowl_loaded" },
		orderInterval = 18,
		maxOrders = 5,
		stars = { 90, 200, 330 },
		crates = { n = "noodles", m = "mushroom", s = "scallion", e = "egg" },
		map = {
			"#nmse###OO#PP##",
			"#......#......R",
			"K......#......S",
			"K......#......#",
			"#......#......L",
			"#.1.3.....4.2.#",
			"#######T#######",
		},
	},
	{
		id = "canyon",
		index = 3,
		name = "Cactus Canyon Cantina",
		tagline = "Tacos across the gap. Let the belts do the walking.",
		theme = "canyon",
		dish = "plate",
		duration = 240,
		plates = 4,
		recipes = { "taco_street", "taco_melt", "taco_fiesta", "taco_supreme" },
		orderInterval = 19,
		maxOrders = 5,
		stars = { 90, 210, 350 },
		crates = { o = "tortilla", t = "tomato", c = "cheese", p = "pepper", x = "steak" },
		map = {
			"#otcpx#~~~#GG#PP#",
			"#.....#~~~#.....L",
			"K.....>>>>>.....#",
			"K.....#~~~#.....S",
			"#.....<<<<<.....R",
			"#.1.3.......4.2.#",
			"###T###~~~###T###",
		},
	},
}

for _, level in LIST do
	table.freeze(level)
end

Levels.list = table.freeze(LIST)

function Levels.get(id: string): LevelDef?
	for _, level in LIST do
		if level.id == id then
			return level
		end
	end
	return nil
end

-- Star count for a score, with thresholds scaled for the number of chefs.
function Levels.thresholds(
	level: LevelDef,
	playerCount: number,
	extraPlayerScore: number
): { number }
	local scale = 1 + extraPlayerScore * math.max(0, playerCount - 1)
	local out: { number } = {}
	for i, base in level.stars do
		out[i] = math.floor(base * scale / 5 + 0.5) * 5
	end
	return out
end

function Levels.starsFor(thresholds: { number }, score: number): number
	local stars = 0
	for i, need in thresholds do
		if score >= need then
			stars = i
		end
	end
	return stars
end

return Levels
