--!strict
-- Kitchen definitions. Maps are drawn top-down, first row = far side from the camera.
--
--   .  floor            1-4  chef spawn (floor)        (space) no floor, ground only
--   ~  chasm: the ground is missing for this whole column (bridges and belts span it)
--   #  counter          K    chopping board            G  grill        O  pot
--   L  clean plates     R    dirty plate return        S  sink         T  trash
--   P  the pass (serve) > < ^ v  conveyor belt         a-z  ingredient crate (see `crates`)
--   Q  a second group of pass windows (kitchens where the windows take turns)
--   =  drawbridge deck: floor only while the bridge is open
--   @ &  the two ends of a two-way portal        { }  one-way portal: in at {, out at }
--   [ ]  doorways that take turns to be open: floor, with a door that shuts across it
--   !  steam vent: floor that blasts now and then (a "vent" hazard)
--   %  spill spot: floor that floods now and then (a "spill" hazard)
--   ) (  moving walkway: floor that carries chefs east / west
--
-- The kitchens come in streets of six (see Levels.groups). The first three each climb from
-- two easy kitchens through two medium ones to two hard ones; the next two are harder
-- (hard and expert kitchens, most with hazards: see Shared.Hazards). `index` runs
-- through them in order. A kitchen's `id` never changes: best scores are saved under it.
--
-- Kitchens open one at a time along a street, and a street opens once every kitchen of
-- the street before it has been finished (Levels.opened).
--
-- After those come the DLC packs: a group of three kitchens each (easy, medium, hard) that
-- serve the pack's own dishes. A pack group names the game pass that opens it (`pack`);
-- its kitchens can be played when at least one chef in the party owns that pass
-- (Levels.unlocked; the server decides, see Systems/Round).

local Config = require(script.Parent.Config)
local Modes = require(script.Parent.Modes)
local Types = require(script.Parent.Types)

type LevelDef = Types.LevelDef

local Levels = {}

local GROUP_SIZE = 6 -- the kitchens everyone has
local PACK_SIZE = 3 -- a DLC pack's

local GROUPS: { Types.LevelGroup } = {
	{
		index = 1,
		name = "Sunny Street",
		tab = "Sunny",
		tagline = "The high street: a gentle lunch first, a full house by the end.",
		color = Color3.fromRGB(255, 198, 56),
	},
	{
		index = 2,
		name = "The Curious Quarter",
		tab = "Curious",
		tagline = "Odd kitchens that join in. Each pair is trickier than the last.",
		color = Color3.fromRGB(150, 110, 232),
	},
	{
		index = 3,
		name = "The Wild Frontier",
		tab = "Frontier",
		tagline = "Out of town, where the weather cooks too. Ends in a storm.",
		color = Color3.fromRGB(238, 82, 72),
	},
	{
		index = 4,
		name = "Steamworks Row",
		tab = "Steam",
		tagline = "Hard kitchens in the old works, where the floor steams, slides and leaks.",
		color = Color3.fromRGB(232, 132, 56),
	},
	{
		index = 5,
		name = "The High Wilds",
		tab = "Wilds",
		tagline = "Expert kitchens up in the jungle, the clouds and the peaks.",
		color = Color3.fromRGB(64, 176, 120),
	},
	{
		index = 6,
		name = "Alien Dishes Pack",
		tab = "Alien",
		tagline = "Three kitchens of space food. One chef in the party needs the pack.",
		color = Color3.fromRGB(150, 236, 84),
		pack = "pack_alien",
	},
	{
		index = 7,
		name = "Zombie Dishes Pack",
		tab = "Zombie",
		tagline = "Three kitchens of spooky snacks. One chef in the party needs the pack.",
		color = Color3.fromRGB(190, 140, 255),
		pack = "pack_zombie",
	},
	{
		index = 8,
		name = "Team Kitchens",
		tab = "Team",
		tagline = "Kitchens split in two: nobody can run one alone. For 2 - 4 players.",
		color = Color3.fromRGB(92, 172, 255),
		team = true,
	},
}

local LIST: { LevelDef } = {
	-- 1. Sunny Street: the high street, from a gentle lunch to a full house ----------------------
	{
		id = "diner",
		index = 1,
		group = 1,
		order = 1,
		name = "Sunny Side Diner",
		tagline = "Burgers, salads and a gentle lunch rush.",
		theme = "diner",
		dish = "plate",
		difficulty = 1,
		duration = 180,
		plates = 4,
		recipes = { "burger_plain", "salad", "burger_garden", "burger_works" },
		orderInterval = 17,
		maxOrders = 5,
		stars = { 85, 230, 380 },
		crates = { b = "bun", p = "patty", l = "lettuce", t = "tomato" },
		map = {
			"#bp##PP###      ",
			"L........#      ",
			"#........#lt####",
			"#..KK###GG.....T",
			"#..............#",
			"#.1.3....4...2.#",
			"################",
		},
	},
	{
		id = "drivein",
		index = 2,
		group = 1,
		order = 2,
		name = "Two-Lane Drive-In",
		tagline = "Two serving windows, and only one is open at a time.",
		theme = "drivein",
		dish = "plate",
		difficulty = 1,
		duration = 180,
		plates = 4,
		recipes = { "taco_street", "taco_melt", "taco_fiesta" },
		orderInterval = 18,
		maxOrders = 5,
		stars = { 50, 140, 235 },
		crates = { o = "tortilla", t = "tomato", x = "steak", c = "cheese", p = "pepper" },
		twist = {
			kind = "windows",
			name = "Two windows",
			hint = "Serve at the window with the green light. They swap.",
			status = { "Left window open", "Right window open" },
			phases = { 15, 15 },
		},
		map = {
			"#KK# #otxcp# #GG#",
			"P..# #.....# #..Q",
			"P..###.....###..Q",
			"#...............#",
			"R..#L#.....#S#..#",
			"#1.# #.3.4.# #.2#",
			"#### ###T### ####",
		},
	},
	{
		id = "bistro",
		index = 3,
		group = 1,
		order = 3,
		name = "Blackout Bistro",
		tagline = "Somebody keeps tripping the fuse. Cook by the glow of the stoves.",
		theme = "bistro",
		dish = "plate",
		difficulty = 2,
		duration = 210,
		plates = 4,
		recipes = { "taco_street", "taco_melt", "taco_fiesta", "taco_supreme" },
		orderInterval = 18,
		maxOrders = 5,
		stars = { 60, 165, 275 },
		crates = { o = "tortilla", t = "tomato", c = "cheese", p = "pepper", x = "steak" },
		twist = {
			kind = "blackout",
			name = "Blackouts",
			hint = "The lights cut out for 7 seconds. Learn your kitchen.",
			status = { "Lights are on", "Lights are out" },
			phases = { 16, 7 },
		},
		map = {
			"#otcpx#   #GG#PP#",
			"#.....#   #.....L",
			"K.....#   #.....R",
			"K.....#####.....S",
			"#...............#",
			"#.1.3.......4.2.#",
			"########T########",
		},
	},
	{
		id = "bamboo",
		index = 4,
		group = 1,
		order = 4,
		name = "Round-Trip Ramen",
		tagline = "A noodle train runs round the middle, and it keeps changing its mind.",
		theme = "bamboo",
		dish = "bowl",
		difficulty = 2,
		duration = 210,
		plates = 4,
		recipes = { "bowl_classic", "bowl_forest", "bowl_sunrise", "bowl_loaded" },
		orderInterval = 18,
		maxOrders = 5,
		stars = { 45, 125, 210 },
		crates = { n = "noodles", m = "mushroom", s = "scallion", e = "egg" },
		twist = {
			kind = "reverse",
			name = "Reversing belt",
			hint = "The loop changes direction every 14 seconds.",
			status = { "Belt runs clockwise", "Belt runs backwards" },
			phases = { 14, 14 },
		},
		map = {
			"#nmse##OO##PP##",
			"K.............R",
			"K..>>>>>>>v...#",
			"#..^      v...L",
			"#..^      v...#",
			"S..^<<<<<<<...#",
			"#.1.3.....4.2.#",
			"#######T#######",
		},
	},
	{
		id = "canteen",
		index = 5,
		group = 1,
		order = 5,
		name = "Spotless Canteen",
		tagline = "Hygiene first: the worktops keep shutting themselves for a clean.",
		theme = "canteen",
		dish = "bowl",
		difficulty = 3,
		duration = 240,
		plates = 4,
		recipes = { "bowl_classic", "bowl_forest", "bowl_sunrise", "bowl_loaded" },
		orderInterval = 19,
		maxOrders = 5,
		stars = { 35, 90, 150 },
		crates = { n = "noodles", m = "mushroom", s = "scallion", e = "egg" },
		twist = {
			kind = "lids",
			name = "Clean-downs",
			hint = "Glass cases drop over the counters. Nothing goes on or comes off.",
			status = { "Counters are open", "Counters are covered" },
			phases = { 13, 6 },
		},
		map = {
			"#nmse#OO####     ",
			"K..........#     ",
			"K..........##PP##",
			"#....##...##....L",
			"####T#..........R",
			"     #.1.3.4.2..S",
			"     ############",
		},
	},
	{
		id = "saloon",
		index = 6,
		group = 1,
		order = 6,
		name = "Swing-Door Saloon",
		tagline = "Two doors between the rooms, and they never agree to be open together.",
		theme = "saloon",
		dish = "plate",
		difficulty = 3,
		duration = 240,
		plates = 4,
		recipes = { "taco_street", "taco_melt", "taco_fiesta", "taco_supreme" },
		orderInterval = 19,
		maxOrders = 5,
		stars = { 75, 200, 330 },
		crates = { o = "tortilla", t = "tomato", c = "cheese", p = "pepper", x = "steak" },
		twist = {
			kind = "gates",
			name = "Swing doors",
			hint = "One door at a time. Pass things over the wall while you wait.",
			status = { "Far door open", "Near door open" },
			phases = { 9, 9 },
		},
		map = {
			"#otcpx###        ",
			"#.......#        ",
			"K.......###GG#PP#",
			"K.......[.......L",
			"#.......#.......R",
			"#.......#.......S",
			"#.1.3...].......#",
			"###T#####..4.2..#",
			"        ####T####",
		},
	},
	-- 2. The Curious Quarter: odd kitchens that join in ------------------------------------------
	{
		id = "grocer",
		index = 7,
		group = 2,
		order = 1,
		name = "Peekaboo Pantry",
		tagline = "Two pantries, and only one of them is ever open.",
		theme = "grocer",
		dish = "bowl",
		difficulty = 1,
		duration = 180,
		plates = 4,
		recipes = { "bowl_classic", "bowl_forest", "bowl_sunrise" },
		orderInterval = 18,
		maxOrders = 5,
		stars = { 40, 105, 175 },
		crates = { n = "noodles", s = "scallion", m = "mushroom", e = "egg" },
		-- (crates take turns in the order they appear on the map: the left wall's are
		-- the first set, the right wall's the second)
		twist = {
			kind = "pantry",
			name = "Peekaboo pantries",
			hint = "Only one pantry is open at a time. Grab what you can while it is.",
			status = { "Left pantry open", "Right pantry open" },
			phases = { 12, 12 },
		},
		map = {
			"    #K#OO#PP#    ",
			"    #.......#    ",
			"#####.......#####",
			"n...............m",
			"s...............e",
			"#####..#K#..#####",
			"    L.......R    ",
			"    S1.3.4.2T    ",
			"    #########    ",
		},
	},
	{
		id = "pipes",
		index = 8,
		group = 2,
		order = 2,
		name = "Leaky Tap Taqueria",
		tagline = "The plumbing is temperamental. Wash up while the water runs.",
		theme = "pipes",
		dish = "plate",
		difficulty = 1,
		duration = 180,
		plates = 4,
		recipes = { "taco_street", "taco_melt", "taco_fiesta" },
		orderInterval = 18,
		maxOrders = 5,
		stars = { 65, 180, 300 },
		crates = { o = "tortilla", x = "steak", c = "cheese", p = "pepper" },
		twist = {
			kind = "pressure",
			name = "Dodgy plumbing",
			hint = "The sink only washes while the water is on. Stack plates and wait.",
			status = { "Water is running", "Water is off" },
			phases = { 14, 8 },
		},
		map = {
			"#oxcp#KK####     ",
			"G..........#     ",
			"G..........#     ",
			"######.....#PP###",
			"     #..........L",
			"     #..........R",
			"     #.1.3.4.2..S",
			"     ####T#######",
		},
	},
	{
		id = "space",
		index = 9,
		group = 2,
		order = 3,
		name = "Wormhole Wok",
		tagline = "The pass is on another rock. Step into the portal!",
		theme = "space",
		dish = "bowl",
		difficulty = 2,
		duration = 210,
		plates = 4,
		recipes = { "bowl_classic", "bowl_forest", "bowl_sunrise", "bowl_loaded" },
		orderInterval = 18,
		maxOrders = 5,
		stars = { 70, 190, 315 },
		crates = { n = "noodles", m = "mushroom", s = "scallion", e = "egg" },
		twist = {
			kind = "portal",
			name = "Portals",
			hint = "Glowing pads link the kitchen and the serving rock.",
			status = { "Pads link both sides" },
		},
		map = {
			"  #nmse#OO#~~    ",
			" ##.......#~~#PP#",
			"K.........L~~#..#",
			"K........@#~~#&.R",
			"#.........S~~#..#",
			" ##1.3.4.2#~~####",
			"  ###T#####~~    ",
		},
	},
	{
		id = "manor",
		index = 10,
		group = 2,
		order = 4,
		name = "Haunted Hash House",
		tagline = "Something in here moves whatever you put down. It thinks it is helping.",
		theme = "manor",
		dish = "plate",
		difficulty = 2,
		duration = 210,
		plates = 4,
		recipes = { "taco_street", "taco_melt", "taco_fiesta", "taco_supreme" },
		orderInterval = 18,
		maxOrders = 5,
		stars = { 70, 185, 310 },
		crates = { o = "tortilla", t = "tomato", c = "cheese", p = "pepper", x = "steak" },
		twist = {
			kind = "haunt",
			name = "Poltergeist",
			hint = "When the ghost stirs, everything left on a counter hops to another one.",
			status = { "All quiet", "Something stirs..." },
			phases = { 12, 3 },
		},
		map = {
			"#otc#  #GG#  #PP#",
			"#...#  #..#  #..L",
			"#...####..####..R",
			"K...............S",
			"K..#px#...####..#",
			"#.1.3.......4.2.#",
			"########T########",
		},
	},
	{
		id = "castle",
		index = 11,
		group = 2,
		order = 5,
		name = "Drawbridge Diner",
		tagline = "The bridge is down for ten seconds at a time. Don't get stranded!",
		theme = "castle",
		dish = "plate",
		difficulty = 3,
		duration = 240,
		plates = 4,
		recipes = { "taco_street", "taco_melt", "taco_fiesta", "taco_supreme" },
		orderInterval = 19,
		maxOrders = 5,
		stars = { 75, 205, 340 },
		crates = { o = "tortilla", t = "tomato", c = "cheese", p = "pepper", x = "steak" },
		twist = {
			kind = "bridge",
			name = "Drawbridge",
			hint = "Cross while the bridge is down. A portal brings you back.",
			status = { "Bridge is down", "Bridge is up" },
			phases = { 10, 10 },
		},
		map = {
			"#otcpx#GG#~~~#PP#",
			"K........#~~~#..#",
			"K........#~~~#..R",
			"#........=====..#",
			"S.......}#~~~#{.#",
			"L.1.3.4.2#~~~####",
			"####T#####~~~    ",
		},
	},
	{
		id = "canyon",
		index = 12,
		group = 2,
		order = 6,
		name = "Cactus Canyon Cantina",
		tagline = "Tacos across the gap. Let the belts do the walking.",
		theme = "canyon",
		dish = "plate",
		difficulty = 3,
		duration = 240,
		plates = 4,
		recipes = { "taco_street", "taco_melt", "taco_fiesta", "taco_supreme" },
		orderInterval = 19,
		maxOrders = 5,
		stars = { 65, 175, 290 },
		crates = { o = "tortilla", t = "tomato", c = "cheese", p = "pepper", x = "steak" },
		map = {
			"#otcpx#~~~       ",
			"#.....#~~~#GG#PP#",
			"K.....>>>>>.....L",
			"K.....#~~~#.....S",
			"#.....<<<<<.....R",
			"#.1.3.......4.2.#",
			"###T###~~~###T###",
		},
	},
	-- 3. The Wild Frontier: out of town, where the weather cooks too -----------------------------
	{
		id = "beach",
		index = 13,
		group = 3,
		order = 1,
		name = "Shuffle Shack",
		tagline = "The crates keep swapping what's inside. Read the labels!",
		theme = "beach",
		dish = "plate",
		difficulty = 1,
		duration = 180,
		plates = 4,
		recipes = { "burger_plain", "salad", "burger_garden" },
		orderInterval = 18,
		maxOrders = 5,
		stars = { 80, 220, 370 },
		crates = { b = "bun", p = "patty", t = "tomato", l = "lettuce" },
		twist = {
			kind = "shuffle",
			name = "Shuffling crates",
			hint = "Every 20 seconds the crates trade ingredients.",
			status = { "Crates swap in" },
			phases = { 20 },
		},
		map = {
			"   #bptl#PP#   ",
			"   #.......L   ",
			"   #.......R   ",
			"####..KK#..####",
			"G.............S",
			"G.1.3...4.2...#",
			"#######T#######",
		},
	},
	{
		id = "market",
		index = 14,
		group = 3,
		order = 2,
		name = "Lantern Noodle House",
		tagline = "Two rooms, one doorway. Pass it over the counter!",
		theme = "market",
		dish = "bowl",
		difficulty = 1,
		duration = 210,
		plates = 4,
		recipes = { "bowl_classic", "bowl_forest", "bowl_sunrise", "bowl_loaded" },
		orderInterval = 18,
		maxOrders = 5,
		stars = { 65, 175, 290 },
		crates = { n = "noodles", m = "mushroom", s = "scallion", e = "egg" },
		map = {
			"   #nmse#PP#   ",
			"   K.......O   ",
			"  K.........O  ",
			" L...........S ",
			" R....###....# ",
			"  #.1.3.4.2.#  ",
			"   #####T###   ",
		},
	},
	{
		id = "glacier",
		index = 15,
		group = 3,
		order = 3,
		name = "Glacier Grill",
		tagline = "Burgers on ice. Mind your brakes.",
		theme = "glacier",
		dish = "plate",
		difficulty = 2,
		duration = 210,
		plates = 4,
		recipes = { "burger_plain", "salad", "burger_garden", "burger_works" },
		orderInterval = 18,
		maxOrders = 5,
		stars = { 35, 95, 160 },
		crates = { b = "bun", p = "patty", l = "lettuce", t = "tomato" },
		twist = {
			kind = "ice",
			name = "Icy floor",
			hint = "You keep sliding after you let go. Turn early.",
			status = { "Slippery floor" },
		},
		map = {
			"#bpl# #KKG# #PP##",
			"t...# #...G #...L",
			"#...# #...# #...R",
			"#...............S",
			"#...............#",
			"#1.3# #...# #4.2#",
			"##T## ##### #####",
		},
	},
	{
		id = "volcano",
		index = 16,
		group = 3,
		order = 4,
		name = "Mount Sizzle",
		tagline = "The grills sit on a volcano, and now and then it clears its throat.",
		theme = "volcano",
		dish = "plate",
		difficulty = 2,
		duration = 210,
		plates = 4,
		recipes = { "burger_plain", "salad", "burger_garden", "burger_works" },
		orderInterval = 18,
		maxOrders = 5,
		stars = { 80, 215, 360 },
		crates = { b = "bun", p = "patty", l = "lettuce", t = "tomato" },
		twist = {
			kind = "flare",
			name = "Flare-ups",
			hint = "When the stoves flare, food cooks twice as fast. It burns twice as fast too.",
			status = { "Stoves are steady", "Stoves are flaring!" },
			phases = { 12, 6 },
		},
		map = {
			"#bp#GGG#lt#PP##",
			"#.............L",
			"K...#######...R",
			"K...#     #...S",
			"#...#     #...#",
			"#...#######...#",
			"#.1.3.....4.2.#",
			"#######T#######",
		},
	},
	{
		id = "harbor",
		index = 17,
		group = 3,
		order = 5,
		name = "The Tipsy Trawler",
		tagline = "The deck leans with every wave, and everything loose slides with it.",
		theme = "harbor",
		dish = "plate",
		difficulty = 3,
		duration = 240,
		plates = 4,
		recipes = { "burger_plain", "salad", "burger_garden", "burger_works" },
		orderInterval = 19,
		maxOrders = 5,
		stars = { 65, 180, 300 },
		crates = { b = "bun", p = "patty", l = "lettuce", t = "tomato" },
		twist = {
			kind = "tilt",
			name = "Rocking deck",
			hint = "When the deck leans, loose food slides. So do you.",
			status = { "Deck is steady", "Leaning right", "Deck is steady", "Leaning left" },
			phases = { 7, 6, 7, 6 },
		},
		map = {
			"##bpltGG#PP##    ",
			"#..........###   ",
			"K..########..R#  ",
			"K.............S  ",
			"#..########..L#  ",
			"#.1.3..4.2.###   ",
			"#####T######     ",
		},
	},
	{
		id = "camp",
		index = 18,
		group = 3,
		order = 6,
		name = "Raccoon Ridge Cookout",
		tagline = "The locals have little hands and no manners. Plate it or lose it.",
		theme = "camp",
		dish = "plate",
		difficulty = 3,
		duration = 240,
		plates = 4,
		recipes = { "burger_plain", "salad", "burger_garden", "burger_works" },
		orderInterval = 19,
		maxOrders = 5,
		stars = { 70, 190, 315 },
		crates = { b = "bun", p = "patty", l = "lettuce", t = "tomato" },
		twist = {
			kind = "raid",
			name = "Raccoon raids",
			hint = "Raccoons take loose food off the counters. Food on a plate is safe.",
			status = { "Raccoons are hiding", "Raccoons incoming!" },
			phases = { 13, 4 },
		},
		map = {
			"#bp##GG###lt#PP#",
			"#..............L",
			"K..............R",
			"K....######....S",
			"T....#    #....#",
			"#.1.3#    #4.2.#",
			"######    ######",
		},
	},
	-- 4. Steamworks Row and 5. The High Wilds: harder streets, where the floor fights back --
	{
		id = "foundry_works",
		index = 19,
		group = 4,
		order = 1,
		name = "Boiler Room Burgers",
		tagline = "The floor is all grates, and the boilers let off steam.",
		theme = "foundry",
		dish = "plate",
		difficulty = 3,
		duration = 210,
		plates = 4,
		recipes = { "burger_plain", "salad", "burger_garden", "burger_works" },
		orderInterval = 16,
		maxOrders = 6,
		stars = { 80, 210, 365 },
		crates = { b = "bun", p = "patty", l = "lettuce", t = "tomato" },
		hazards = {
			{
				kind = "vent",
				name = "Steam vents",
				hint = "Grates glow red, then blast steam. Step off a glowing grate.",
				every = 10,
				warn = 2.2,
				live = 1.4,
				count = 2,
			},
		},
		map = {
			"#bplt#GGG#PP####",
			"K..............L",
			"K...!......!...R",
			"#.....####.....S",
			"#...!.#  #..!..#",
			"#.1.3.#  #.4.2.#",
			"#######  ###T###",
		},
	},
	{
		id = "subway_line",
		index = 20,
		group = 4,
		order = 2,
		name = "Platform Noodles",
		tagline = "Moving walkways carry you along - handy one way, a slog the other.",
		theme = "subway",
		dish = "bowl",
		difficulty = 3,
		duration = 210,
		plates = 4,
		recipes = { "bowl_classic", "bowl_forest", "bowl_sunrise", "bowl_loaded" },
		orderInterval = 16,
		maxOrders = 6,
		stars = { 55, 150, 255 },
		crates = { n = "noodles", m = "mushroom", s = "scallion", e = "egg" },
		hazards = {
			{
				kind = "spill",
				name = "Leaky ceiling",
				hint = "Drips mean a puddle is coming. Puddles slow you down.",
				every = 15,
				warn = 2.5,
				live = 5,
				count = 2,
			},
		},
		map = {
			"#nmse#OO###PP###",
			"K..............L",
			"K.)))))))))))..R",
			"#.....%%.......S",
			"#..((((((((((..#",
			"#.1.3..%%..4.2.#",
			"#######T########",
		},
	},
	{
		id = "rooftop_grill",
		index = 21,
		group = 4,
		order = 3,
		name = "Thunder Top Tacos",
		tagline = "A barbecue on the roof in a hailstorm. Watch for shadows.",
		theme = "rooftop",
		dish = "plate",
		difficulty = 3,
		duration = 210,
		plates = 4,
		recipes = { "taco_street", "taco_melt", "taco_fiesta", "taco_supreme" },
		orderInterval = 16,
		maxOrders = 6,
		stars = { 85, 220, 380 },
		crates = { o = "tortilla", x = "steak", c = "cheese", p = "pepper", t = "tomato" },
		hazards = {
			{
				kind = "drop",
				name = "Hailstones",
				hint = "A shadow means hail is coming. Get out from under it.",
				every = 9,
				warn = 2.4,
				live = 0.8,
				count = 3,
				look = "hail",
			},
			{
				kind = "spill",
				name = "Rain puddles",
				hint = "Drips mean a puddle is coming. Puddles slow you down.",
				every = 15,
				warn = 2.5,
				live = 5,
				count = 2,
			},
		},
		map = {
			"#oxcpt#KK#GG#PP#",
			"#..............L",
			"K....%....%....R",
			"K..####..####..S",
			"#..............#",
			"#.1.3..%%..4.2.#",
			"#######T########",
		},
	},
	{
		id = "foundry_forge",
		index = 22,
		group = 4,
		order = 4,
		name = "Forge & Fork",
		tagline = "Steam from the floor, fire from the furnaces. Keep moving.",
		theme = "foundry",
		dish = "plate",
		difficulty = 3,
		duration = 210,
		plates = 4,
		recipes = { "taco_street", "taco_melt", "taco_fiesta", "taco_supreme" },
		orderInterval = 16,
		maxOrders = 6,
		stars = { 80, 215, 375 },
		crates = { o = "tortilla", x = "steak", c = "cheese", p = "pepper", t = "tomato" },
		twist = {
			kind = "flare",
			name = "Flare-ups",
			hint = "When the furnaces flare, food cooks twice as fast. It burns twice as fast too.",
			status = { "Furnaces are steady", "Furnaces are flaring!" },
			phases = { 12, 6 },
		},
		hazards = {
			{
				kind = "vent",
				name = "Steam vents",
				hint = "Grates glow red, then blast steam. Step off a glowing grate.",
				every = 11,
				warn = 2.2,
				live = 1.4,
				count = 2,
			},
		},
		map = {
			"#otxcp#GGG#PP###",
			"#..............L",
			"K..!...##...!..R",
			"K......##......S",
			"#..!...##...!..#",
			"#.1.3......4.2.#",
			"########T#######",
		},
	},
	{
		id = "subway_rush",
		index = 23,
		group = 4,
		order = 5,
		name = "Rush Hour Ramen",
		tagline = "Two serving hatches, walkways both ways and luggage off the racks.",
		theme = "subway",
		dish = "bowl",
		difficulty = 4,
		duration = 240,
		plates = 4,
		recipes = { "bowl_classic", "bowl_forest", "bowl_sunrise", "bowl_loaded" },
		orderInterval = 15,
		maxOrders = 6,
		stars = { 45, 120, 210 },
		crates = { n = "noodles", m = "mushroom", s = "scallion", e = "egg" },
		twist = {
			kind = "windows",
			name = "Two windows",
			hint = "Serve at the window with the green light. They swap.",
			status = { "Left window open", "Right window open" },
			phases = { 15, 15 },
		},
		hazards = {
			{
				kind = "drop",
				name = "Falling luggage",
				hint = "A shadow means a case is coming down. Step aside.",
				every = 9,
				warn = 2.4,
				live = 0.8,
				count = 3,
				look = "crate",
			},
		},
		map = {
			"#nmse##OO###KK###",
			"P...............Q",
			"P..))))))))))...Q",
			"#...............#",
			"L...((((((((((..S",
			"R.1.3.......4.2.#",
			"#######T#########",
		},
	},
	{
		id = "rooftop_storm",
		index = 24,
		group = 4,
		order = 6,
		name = "Lightning Lunch",
		tagline = "The storm hits: hail, puddles, and the power keeps cutting out.",
		theme = "rooftop",
		dish = "plate",
		difficulty = 4,
		duration = 240,
		plates = 4,
		recipes = { "burger_plain", "salad", "burger_garden", "burger_works" },
		orderInterval = 15,
		maxOrders = 6,
		stars = { 80, 215, 375 },
		crates = { b = "bun", p = "patty", l = "lettuce", t = "tomato" },
		twist = {
			kind = "blackout",
			name = "Blackouts",
			hint = "The lights cut out for 7 seconds. Learn your kitchen.",
			status = { "Lights are on", "Lights are out" },
			phases = { 16, 7 },
		},
		hazards = {
			{
				kind = "drop",
				name = "Hailstones",
				hint = "A shadow means hail is coming. Get out from under it.",
				every = 8,
				warn = 2.4,
				live = 0.8,
				count = 3,
				look = "hail",
			},
			{
				kind = "spill",
				name = "Rain puddles",
				hint = "Drips mean a puddle is coming. Puddles slow you down.",
				every = 14,
				warn = 2.5,
				live = 5,
				count = 2,
			},
		},
		map = {
			"#bplt#GG#KK#PP##",
			"#..............L",
			"K..%........%..R",
			"#...###..###...S",
			"#..............#",
			"#.1.3..%%..4.2.#",
			"#######T########",
		},
	},
	{
		id = "jungle_temple",
		index = 25,
		group = 5,
		order = 1,
		name = "Temple Tacos",
		tagline = "Coconuts drop without warning. Well - with a little warning.",
		theme = "jungle",
		dish = "plate",
		difficulty = 4,
		duration = 240,
		plates = 4,
		recipes = { "taco_street", "taco_melt", "taco_fiesta", "taco_supreme" },
		orderInterval = 15,
		maxOrders = 6,
		stars = { 80, 210, 365 },
		crates = { o = "tortilla", x = "steak", c = "cheese", p = "pepper", t = "tomato" },
		hazards = {
			{
				kind = "drop",
				name = "Coconuts",
				hint = "A shadow means a coconut is coming. Step aside.",
				every = 7,
				warn = 2.4,
				live = 0.8,
				count = 3,
				look = "coconut",
			},
			{
				kind = "spill",
				name = "Flooding",
				hint = "Drips mean a puddle is coming. Puddles slow you down.",
				every = 13,
				warn = 2.5,
				live = 5,
				count = 2,
			},
		},
		map = {
			"##otxcpt##PP###",
			"K.............L",
			"K..%..###..%..R",
			"#.....# #.....S",
			"G.....###.....#",
			"G.1.3..%..4.2.#",
			"#######T#######",
		},
	},
	{
		id = "airship_deck",
		index = 26,
		group = 5,
		order = 2,
		name = "Cloud Nine Galley",
		tagline = "A galley in the sky. The deck banks and the walkways never stop.",
		theme = "airship",
		dish = "plate",
		difficulty = 4,
		duration = 240,
		plates = 4,
		recipes = { "burger_plain", "salad", "burger_garden", "burger_works" },
		orderInterval = 15,
		maxOrders = 6,
		stars = { 75, 195, 335 },
		crates = { b = "bun", p = "patty", l = "lettuce", t = "tomato" },
		twist = {
			kind = "tilt",
			name = "Rolling deck",
			hint = "When the ship banks, loose food slides. So do you.",
			status = { "Flying level", "Banking right", "Flying level", "Banking left" },
			phases = { 7, 6, 7, 6 },
		},
		hazards = {},
		map = {
			"#bplt##GG##PP##",
			"K.............L",
			"K..)))))))....R",
			"#.............S",
			"#....(((((((..#",
			"#.1.3.....4.2.#",
			"#######T#######",
		},
	},
	{
		id = "summit_lodge",
		index = 27,
		group = 5,
		order = 3,
		name = "Avalanche Lodge",
		tagline = "Ice underfoot and icicles overhead. Brake early, look up.",
		theme = "summit",
		dish = "bowl",
		difficulty = 4,
		duration = 240,
		plates = 4,
		recipes = { "bowl_classic", "bowl_forest", "bowl_sunrise", "bowl_loaded" },
		orderInterval = 15,
		maxOrders = 6,
		stars = { 40, 110, 190 },
		crates = { n = "noodles", m = "mushroom", s = "scallion", e = "egg" },
		twist = {
			kind = "ice",
			name = "Icy floor",
			hint = "You keep sliding after you let go. Turn early.",
			status = { "Slippery floor" },
		},
		hazards = {
			{
				kind = "drop",
				name = "Icicles",
				hint = "A shadow means an icicle is coming. Slide clear.",
				every = 8,
				warn = 2.8,
				live = 0.8,
				count = 3,
				look = "icicle",
			},
		},
		map = {
			"#nmse#OO#KK#PP#",
			"#.............L",
			"K.............R",
			"#...##...##...S",
			"#.............#",
			"#.1.3.....4.2.#",
			"#######T#######",
		},
	},
	{
		id = "jungle_ruins",
		index = 28,
		group = 5,
		order = 4,
		name = "Geyser Gardens",
		tagline = "Old ruins on hot springs: geysers, falling stones and floods.",
		theme = "jungle",
		dish = "bowl",
		difficulty = 4,
		duration = 240,
		plates = 4,
		recipes = { "bowl_classic", "bowl_forest", "bowl_sunrise", "bowl_loaded" },
		orderInterval = 15,
		maxOrders = 6,
		stars = { 65, 170, 290 },
		crates = { n = "noodles", m = "mushroom", s = "scallion", e = "egg" },
		hazards = {
			{
				kind = "vent",
				name = "Geysers",
				hint = "Glowing rings mean a geyser is about to blow. Step off.",
				every = 11,
				warn = 2,
				live = 1.5,
				count = 2,
			},
			{
				kind = "drop",
				name = "Falling stones",
				hint = "A shadow means a stone is coming. Step aside.",
				every = 10,
				warn = 2.4,
				live = 0.8,
				count = 2,
				look = "rock",
			},
			{
				kind = "spill",
				name = "Flooding",
				hint = "Drips mean a puddle is coming. Puddles slow you down.",
				every = 16,
				warn = 2.5,
				live = 5,
				count = 2,
			},
		},
		map = {
			"#nmse#OO##KK#PP#",
			"K..............L",
			"#..!..%..%..!..R",
			"#..............S",
			"#..!..####..!..#",
			"#.1.3.#  #.4.2.#",
			"#######  ##T####",
		},
	},
	{
		id = "airship_storm",
		index = 29,
		group = 5,
		order = 5,
		name = "Sky Pirates' Pantry",
		tagline = "The crates keep swapping, the cargo keeps falling and the belts keep running.",
		theme = "airship",
		dish = "plate",
		difficulty = 4,
		duration = 240,
		plates = 4,
		recipes = { "taco_street", "taco_melt", "taco_fiesta", "taco_supreme" },
		orderInterval = 15,
		maxOrders = 6,
		stars = { 95, 255, 435 },
		crates = { o = "tortilla", x = "steak", c = "cheese", p = "pepper", t = "tomato" },
		twist = {
			kind = "shuffle",
			name = "Shuffling crates",
			hint = "Every 20 seconds the crates trade ingredients.",
			status = { "Crates swap in" },
			phases = { 20 },
		},
		hazards = {
			{
				kind = "drop",
				name = "Loose cargo",
				hint = "A shadow means cargo is coming down. Step aside.",
				every = 9,
				warn = 2.4,
				live = 0.8,
				count = 2,
				look = "crate",
			},
		},
		map = {
			"#otxcp#KK#GG#PP#",
			"#..............L",
			"K..))))))))....R",
			"#..............S",
			"#....((((((((..#",
			"#.1.3......4.2.#",
			"########T#######",
		},
	},
	{
		id = "summit_peak",
		index = 30,
		group = 5,
		order = 6,
		name = "Peak Panic",
		tagline = "The top of the world: hot springs, icicles, floods and frozen pipes.",
		theme = "summit",
		dish = "plate",
		difficulty = 4,
		duration = 240,
		plates = 4,
		recipes = { "burger_plain", "salad", "burger_garden", "burger_works" },
		orderInterval = 14,
		maxOrders = 6,
		stars = { 80, 210, 360 },
		crates = { b = "bun", p = "patty", l = "lettuce", t = "tomato" },
		twist = {
			kind = "pressure",
			name = "Frozen pipes",
			hint = "The sink only washes while the water is on. Stack plates and wait.",
			status = { "Water is running", "Pipes are frozen" },
			phases = { 14, 8 },
		},
		hazards = {
			{
				kind = "vent",
				name = "Hot springs",
				hint = "Glowing rings mean a spring is about to blow. Step off.",
				every = 12,
				warn = 2,
				live = 1.5,
				count = 2,
			},
			{
				kind = "drop",
				name = "Icicles",
				hint = "A shadow means an icicle is coming. Step aside.",
				every = 9,
				warn = 2.4,
				live = 0.8,
				count = 2,
				look = "icicle",
			},
			{
				kind = "spill",
				name = "Meltwater",
				hint = "Drips mean a puddle is coming. Puddles slow you down.",
				every = 15,
				warn = 2.5,
				live = 5,
				count = 2,
			},
		},
		map = {
			"#bplt#GG#KK##PP#",
			"K..............L",
			"#..!..%...%..!.R",
			"#..............S",
			"#...##.!!.##...#",
			"#.1.3......4.2.#",
			"#######T########",
		},
	},
	-- 6. Alien Dishes Pack (DLC): saucer buns, wiggly tentacles, slime sauce and glow fruit ----
	{
		id = "alien_bar",
		index = 31,
		group = 6,
		order = 1,
		name = "Saucer Snack Bar",
		tagline = "Parked in orbit and open for lunch. Mind the tentacles.",
		theme = "alien_saucer",
		dish = "plate",
		difficulty = 1,
		duration = 180,
		plates = 4,
		recipes = { "alien_snack", "alien_glow", "alien_goo" },
		orderInterval = 18,
		maxOrders = 5,
		stars = { 90, 250, 415 },
		crates = { u = "saucer", w = "tentacle", f = "starfruit", g = "slime" },
		map = {
			"   #uwfg#KK#PP#  ",
			"   G..........L  ",
			"  O............R ",
			" #....##..##....S",
			"  #............# ",
			"   #.1.3..4.2.#  ",
			"   ######T#####  ",
		},
	},
	{
		id = "alien_moonbase",
		index = 32,
		group = 6,
		order = 2,
		name = "Moonbase Munchies",
		tagline = "Hardly any gravity up here. You drift a long way before you stop.",
		theme = "alien_moon",
		dish = "plate",
		difficulty = 2,
		duration = 210,
		plates = 4,
		recipes = { "alien_snack", "alien_glow", "alien_goo", "alien_galaxy" },
		orderInterval = 18,
		maxOrders = 5,
		stars = { 35, 80, 130 },
		crates = { u = "saucer", w = "tentacle", f = "starfruit", g = "slime" },
		twist = {
			kind = "ice",
			name = "Low gravity",
			hint = "You keep drifting after you let go. Turn early.",
			status = { "Low gravity" },
		},
		map = {
			"#uwfg##   #KK#PP#",
			"G.....#   #.....L",
			"G.....#   #.....R",
			"#...............S",
			"O...............#",
			"#.1.3.#   #.4.2.#",
			"###T###   #######",
		},
	},
	{
		id = "alien_mothership",
		index = 33,
		group = 6,
		order = 3,
		name = "Mothership Mess Hall",
		tagline = "Every time the engines fire, the stoves fire with them.",
		theme = "alien_mothership",
		dish = "plate",
		difficulty = 3,
		duration = 240,
		plates = 4,
		recipes = { "alien_snack", "alien_glow", "alien_goo", "alien_galaxy" },
		orderInterval = 19,
		maxOrders = 5,
		stars = { 130, 350, 585 },
		crates = { u = "saucer", w = "tentacle", f = "starfruit", g = "slime" },
		twist = {
			kind = "flare",
			name = "Engine burns",
			hint = "When the engines fire, food cooks twice as fast. It burns twice as fast too.",
			status = { "Engines are idling", "Engines are firing!" },
			phases = { 12, 6 },
		},
		map = {
			"#uw#GG#OO#fg#PP#",
			"K..............L",
			"K...#......#...R",
			" #..#..##..#..S ",
			"  #..........#  ",
			"   #.1.3.4.2#   ",
			"    ###T####    ",
		},
	},
	-- 7. Zombie Dishes Pack (DLC): gummy worm noodles, googly meatballs, brainy cauliflower -----
	{
		id = "zombie_graveyard",
		index = 34,
		group = 7,
		order = 1,
		name = "Graveyard Grub",
		tagline = "The regulars are slow, groany and very fond of noodles.",
		theme = "zombie_graveyard",
		dish = "bowl",
		difficulty = 1,
		duration = 180,
		plates = 4,
		recipes = { "zombie_stare", "zombie_brain", "zombie_boo" },
		orderInterval = 18,
		maxOrders = 5,
		stars = { 75, 210, 350 },
		crates = { w = "worms", e = "eyeball", b = "brainflower", h = "ghostpepper" },
		map = {
			"  #webh#PP#  ",
			"  G.......O  ",
			" K.........O ",
			"K....###....L",
			"#...........R",
			"#.1.3...4.2.S",
			"######T######",
		},
	},
	{
		id = "zombie_crypt",
		index = 35,
		group = 7,
		order = 2,
		name = "Creaky Crypt Cafe",
		tagline = "Something keeps blowing the candles out. Cook by the glow of the stoves.",
		theme = "zombie_crypt",
		dish = "bowl",
		difficulty = 2,
		duration = 210,
		plates = 4,
		recipes = { "zombie_stare", "zombie_brain", "zombie_boo", "zombie_mash" },
		orderInterval = 18,
		maxOrders = 5,
		stars = { 80, 215, 360 },
		crates = { w = "worms", e = "eyeball", b = "brainflower", h = "ghostpepper" },
		twist = {
			kind = "blackout",
			name = "Snuffed candles",
			hint = "The candles go out for 7 seconds. Learn your kitchen.",
			status = { "Candles are lit", "Candles are out" },
			phases = { 16, 7 },
		},
		map = {
			"   #webh#PP#   ",
			"   O.......G   ",
			"  O.........#  ",
			"  K.........L  ",
			"   K.......R   ",
			"   ###...###   ",
			"     S3.4#     ",
			"     #1.2#     ",
			"     ##T##     ",
		},
	},
	{
		id = "zombie_ballroom",
		index = 36,
		group = 7,
		order = 3,
		name = "Monster Mash Ballroom",
		tagline = "The ghosts here love to tidy up. Nothing stays where you left it.",
		theme = "zombie_manor",
		dish = "bowl",
		difficulty = 3,
		duration = 240,
		plates = 4,
		recipes = { "zombie_stare", "zombie_brain", "zombie_boo", "zombie_mash" },
		orderInterval = 19,
		maxOrders = 5,
		stars = { 85, 230, 385 },
		crates = { w = "worms", e = "eyeball", b = "brainflower", h = "ghostpepper" },
		twist = {
			kind = "haunt",
			name = "Tidy ghosts",
			hint = "When the ghosts stir, everything left on a counter hops to another one.",
			status = { "All quiet", "The ghosts stir..." },
			phases = { 12, 3 },
		},
		map = {
			"     #OOPPG#     ",
			"    wb.....eh    ",
			"  KK.........G#  ",
			" #.............L ",
			"S..###.....###..R",
			" #.............# ",
			"  ##.1.3.4.2.##  ",
			"    ##.....##    ",
			"     ###T###     ",
		},
	},

	-- 8. Team kitchens: split in two, for parties of two or more -------------------------------
	-- (their star targets are set by hand: the balance bot's chefs do not pass things on)
	{
		id = "team_divide",
		index = 37,
		group = 8,
		order = 1,
		name = "The Great Divide",
		tagline = "Prep on one mesa, cook on the other. Only the belts cross. (2 - 4 players)",
		theme = "canyon",
		dish = "plate",
		difficulty = 1,
		duration = 210,
		plates = 4,
		recipes = { "taco_street", "taco_melt", "taco_fiesta" },
		orderInterval = 19,
		maxOrders = 5,
		stars = { 35, 100, 165 },
		crates = { o = "tortilla", t = "tomato", c = "cheese", p = "pepper", x = "steak" },
		minChefs = 2,
		map = {
			"#otcpx#~~~#GG#PP#",
			"#.....#~~~#.....L",
			"K.....>>>>>.....R",
			"K.....#~~~#.....S",
			"#.....<<<<<.....#",
			"#.1.3.#~~~#.4.2.#",
			"###T###~~~###T###",
		},
	},
	{
		id = "team_tugs",
		index = 38,
		group = 8,
		order = 2,
		name = "Twin Tugs",
		tagline = "Two boats lashed together: the grill on one, the boards on the other. (2 - 4 players)",
		theme = "harbor",
		dish = "plate",
		difficulty = 2,
		duration = 210,
		plates = 4,
		recipes = { "burger_plain", "salad", "burger_garden", "burger_works" },
		orderInterval = 19,
		maxOrders = 5,
		stars = { 55, 150, 250 },
		crates = { b = "bun", p = "patty", l = "lettuce", t = "tomato" },
		minChefs = 2,
		map = {
			"#bp#GG#   #lt#PP#",
			"#.....#   #.....L",
			"#.......#.......R",
			"S.......#.......K",
			"#.......#.......K",
			"#.1.3.#   #.4.2.#",
			"###T###   ###T###",
		},
	},
	{
		id = "team_loop",
		index = 39,
		group = 8,
		order = 3,
		name = "Inside the Loop",
		tagline = "The stoves are shut inside the noodle train. Everything rides the belt. (2 - 4 players)",
		theme = "bamboo",
		dish = "bowl",
		difficulty = 3,
		duration = 240,
		plates = 4,
		recipes = { "bowl_classic", "bowl_forest", "bowl_sunrise", "bowl_loaded" },
		orderInterval = 20,
		maxOrders = 5,
		stars = { 35, 85, 140 },
		crates = { n = "noodles", m = "mushroom", s = "scallion", e = "egg" },
		minChefs = 2,
		twist = {
			kind = "reverse",
			name = "Reversing belt",
			hint = "The loop changes direction every 14 seconds.",
			status = { "Belt runs clockwise", "Belt runs backwards" },
			phases = { 14, 14 },
		},
		map = {
			"#nmse#####PP###",
			"L.............R",
			"#.>>>>>>>>>v..S",
			"#.^........v..#",
			"#.^2.OKKO.4v..#",
			"#.^........v..#",
			"#.^<<<<<<<<<..#",
			"#.1.3.........#",
			"#######T#######",
		},
	},
}

-- The fewest chefs who can play this kitchen: one, but for the team kitchens.
function Levels.minChefs(level: LevelDef): number
	return level.minChefs or 1
end

local BY_GROUP: { { LevelDef } } = {}
for index, group in GROUPS do
	table.freeze(group)
	BY_GROUP[index] = {}
end
for index, level in LIST do
	local members = BY_GROUP[level.group]
	assert(members, `level {level.id}: no such group`)
	table.insert(members, level)
	local last = LIST[index - 1]
	local follows = if not last
		then level.group == 1
		elseif level.order == 1 then level.group == last.group + 1
		else level.group == last.group
	local inOrder = level.index == index and level.order == #members and follows
	assert(inOrder, `level {level.id}: out of sequence`)
	table.freeze(level)
end
local PACKS: { string } = {}
for index, members in BY_GROUP do
	local pack = GROUPS[index].pack
	if pack or GROUPS[index].team then
		assert(#members == PACK_SIZE, "a pack holds three kitchens, and so does the team group")
		for order, level in members do
			assert(level.difficulty == order, `level {level.id}: a pack runs easy, medium, hard`)
			assert(
				(GROUPS[index].team == true) == (Levels.minChefs(level) > 1),
				`level {level.id}: team kitchens, and only those, need more than one chef`
			)
		end
		if pack then
			table.insert(PACKS, pack)
		end
	else
		assert(#members == GROUP_SIZE, "every street holds six kitchens")
	end
	table.freeze(members)
end

Levels.list = table.freeze(LIST)
Levels.groups = table.freeze(GROUPS)
-- The game passes (keys in Store.passes) that open a group of kitchens, in group order.
Levels.packs = table.freeze(PACKS)

-- The kitchens of group `index`, easiest first.
function Levels.inGroup(index: number): { LevelDef }
	return BY_GROUP[index] or {}
end

function Levels.get(id: string): LevelDef?
	for _, level in LIST do
		if level.id == id then
			return level
		end
	end
	return nil
end

-- The pass a party needs for this kitchen, nil for the ones everyone has.
function Levels.packOf(level: LevelDef): string?
	local group = GROUPS[level.group]
	return if group then group.pack else nil
end

-- May a party play this kitchen? `packs` is the set of packs it holds between its chefs:
-- one owner is enough for everybody.
function Levels.unlocked(
	level: LevelDef,
	packs: { [string]: boolean },
	done: { [string]: boolean }?,
	chefs: number?
): boolean
	-- (a team kitchen is not for a party too small to run it: `chefs` nil skips the check)
	if chefs ~= nil and chefs < Levels.minChefs(level) then
		return false
	end
	local pack = Levels.packOf(level)
	if pack ~= nil and packs[pack] ~= true then
		return false
	end
	return done == nil or Levels.opened(level, done)
end

-- The kitchen that has to be finished before this one opens: the one before it in the
-- list. The very first kitchen has none, and neither has the first of a DLC pack (owning
-- the pack opens that).
function Levels.previous(level: LevelDef): LevelDef?
	local before = LIST[level.index - 1]
	if
		not before
		or Levels.packOf(before) ~= Levels.packOf(level)
		or GROUPS[before.group].team ~= GROUPS[level.group].team
	then
		return nil
	end
	return before
end

-- Is this one of the streets everyone has (not a pack, not the team kitchens)?
function Levels.isStreet(index: number): boolean
	local group = GROUPS[index]
	return group ~= nil and group.pack == nil and group.team ~= true
end

-- Has every kitchen of this street been finished?
function Levels.streetCleared(index: number, done: { [string]: boolean }): boolean
	for _, level in BY_GROUP[index] or {} do
		if done[level.id] ~= true then
			return false
		end
	end
	return true
end

-- Is this street open: the first, or the one before it cleared? (Packs and the team
-- kitchens are always open here; they have their own rules, see Levels.unlocked.)
function Levels.streetOpen(index: number, done: { [string]: boolean }): boolean
	if not Levels.isStreet(index) or index == 1 then
		return true
	end
	return Levels.streetCleared(index - 1, done) or Levels.streetCleared(index, done)
end

-- Has this kitchen been earned? `done` holds the kitchens finished with a star or more.
-- A kitchen that has itself been finished stays open whatever came before it. The first
-- kitchen of a street needs the whole street before it cleared, not just its last one.
function Levels.opened(level: LevelDef, done: { [string]: boolean }): boolean
	if done[level.id] == true then
		return true
	end
	local before = Levels.previous(level)
	if before == nil then
		return true
	end
	if before.group ~= level.group then
		return Levels.streetCleared(before.group, done)
	end
	return done[before.id] == true
end

-- Where a party is put when the kitchen it had picked is no longer open to it.
function Levels.fallback(): LevelDef
	return LIST[1]
end

local DIFFICULTY_NAMES = { "Easy", "Medium", "Hard", "Expert" }

-- The kitchen that follows `level` for a party holding `packs`: the next one in order
-- that they can play, round to the first again after the last.
function Levels.after(
	level: LevelDef,
	packs: { [string]: boolean },
	done: { [string]: boolean }?,
	chefs: number?
): LevelDef
	local count = #LIST
	for step = 1, count do
		local candidate = LIST[(level.index - 1 + step) % count + 1]
		if Levels.unlocked(candidate, packs, done, chefs) then
			return candidate
		end
	end
	return Levels.fallback()
end

function Levels.difficultyName(level: LevelDef): string
	return DIFFICULTY_NAMES[math.clamp(level.difficulty, 1, #DIFFICULTY_NAMES)]
end

-- What a kitchen's twist is doing in phase `phase` (1-based) of its cycle. The server's
-- rules and the clients' effects both read the twist through this, so they cannot drift.
function Levels.twistState(level: LevelDef, phase: number): Types.TwistState
	local kind = if level.twist then level.twist.kind else nil
	return {
		-- calm, lean east, calm, lean west
		tilt = if kind ~= "tilt" then 0 elseif phase == 2 then 1 elseif phase == 4 then -1 else 0,
		dark = kind == "blackout" and phase == 2,
		bridgeOpen = kind ~= "bridge" or phase == 1,
		reversed = kind == "reverse" and phase == 2,
		openGroup = if kind == "windows" then phase else 0,
		openCrates = if kind == "pantry" then phase else 0,
		water = kind ~= "pressure" or phase == 1,
		heat = if kind == "flare" and phase == 2 then Config.FLARE_HEAT else 1,
		lids = kind == "lids" and phase == 2,
		openGate = if kind == "gates" then phase else 0,
		-- (what was warned about happens as the warning ends)
		warning = (kind == "haunt" or kind == "raid") and phase == 2,
	}
end

export type Scaling = {
	chefs: number,
	interval: number, -- average seconds between new orders
	maxOrders: number, -- tickets on the rail at once
	patience: number, -- multiplier on how long a customer waits
}

-- How a round in this kitchen is tuned for a party of `playerCount`. More chefs means
-- orders come faster, more of them wait at once and customers are less patient; harder
-- kitchens trim the patience further. The mode the leader chose (Modes; Normal when not
-- given) bends all three again. Star targets scale separately (see thresholds).
function Levels.scaling(level: LevelDef, playerCount: number, modeIndex: number?): Scaling
	local chefs = math.clamp(math.floor(playerCount), 1, Config.MAX_PLAYERS)
	local byChefs = Config.PATIENCE_BY_CHEFS
	local byDifficulty = Config.PATIENCE_BY_DIFFICULTY
	local mode = Modes.get(modeIndex)
	return {
		chefs = chefs,
		interval = level.orderInterval / (Config.ORDER_RATE_BY_CHEFS[chefs] * mode.rate),
		maxOrders = math.min(level.maxOrders, Config.RAIL_BASE + chefs) + mode.rail,
		patience = byChefs[math.min(chefs, #byChefs)]
			* byDifficulty[math.clamp(level.difficulty, 1, #byDifficulty)]
			* mode.patience,
	}
end

-- How many plates the rack starts with for a party of this size.
function Levels.plates(level: LevelDef, playerCount: number): number
	local extra = Config.EXTRA_PLATES_BY_CHEFS
	return level.plates + extra[math.clamp(math.floor(playerCount), 1, #extra)]
end

-- Star count for a score, with thresholds scaled for the number of chefs.
function Levels.thresholds(level: LevelDef, playerCount: number): { number }
	local byChefs = Config.STAR_SCALE_BY_CHEFS
	local scale = byChefs[math.clamp(math.floor(playerCount), 1, #byChefs)]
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
