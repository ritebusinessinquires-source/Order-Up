--!strict
-- Shared type definitions. Anything that crosses the client/server boundary
-- (remote payloads, level data) lives here so both sides agree.

export type ItemState = "raw" | "chopped" | "cooked" | "burnt"

export type StationKind =
	"counter"
	| "gadget"
	| "crate"
	| "board"
	| "grill"
	| "pot"
	| "sink"
	| "rack"
	| "return"
	| "pass"
	| "trash"
	| "belt"

export type CookDef = {
	station: "grill" | "pot",
	from: ItemState,
	time: number,
	burn: number,
}

export type IngredientDef = {
	id: string,
	name: string,
	chopTime: number?,
	cook: CookDef?,
	plateState: ItemState,
	layer: number,
	icons: { [string]: string },
}

export type RecipeDef = {
	id: string,
	name: string,
	parts: { string },
	points: number,
	icon: string,
}

export type ThemeId =
	"diner"
	| "foundry"
	| "subway"
	| "rooftop"
	| "jungle"
	| "airship"
	| "summit"
	| "market"
	| "canyon"
	| "plaza"
	| "beach"
	| "drivein"
	| "space"
	| "glacier"
	| "bistro"
	| "bamboo"
	| "harbor"
	| "castle"
	| "grocer"
	| "pipes"
	| "volcano"
	| "manor"
	| "camp"
	| "canteen"
	| "saloon"
	-- DLC packs (ids start with the pack's name: the music follows that prefix)
	| "alien_saucer"
	| "alien_moon"
	| "alien_mothership"
	| "zombie_graveyard"
	| "zombie_crypt"
	| "zombie_manor"

-- What makes a kitchen different from the others.
--   shuffle   the crates swap what they hold           windows  two passes take turns
--   portal    the pass is only reached through portals  ice      the floor is slippery
--   blackout  the lights keep going out                 reverse  the belts change direction
--   tilt      the deck leans and loose things slide     bridge   a drawbridge opens and shuts
--   pantry    two sets of crates take turns to open     pressure the sink only runs some of the time
--   flare     the stoves run hot in bursts              haunt    things left on counters get moved
--   raid      loose food left out gets stolen           lids     the counters shut for a while
--   gates     two doorways take turns to open
export type TwistKind =
	"shuffle"
	| "windows"
	| "portal"
	| "ice"
	| "blackout"
	| "reverse"
	| "tilt"
	| "bridge"
	| "pantry"
	| "pressure"
	| "flare"
	| "haunt"
	| "raid"
	| "lids"
	| "gates"

-- Hazards: things that happen to the floor, on a timetable, with a warning first. A
-- kitchen can have a twist and hazards at once. See Shared.Hazards.
export type HazardKind = "vent" | "drop" | "spill"

export type HazardDef = {
	kind: HazardKind,
	name: string, -- what the picker calls it
	hint: string, -- one line of advice
	every: number, -- seconds from one to the next
	warn: number, -- seconds of warning before it happens
	live: number, -- seconds it lasts once it has
	count: number, -- how many cells it picks each time
	offset: number?, -- seconds into the round of the first warning (default: half of `every`)
	look: string?, -- drops: what falls ("icicle", "coconut", "rock", "crate", "hail", "spark")
}

export type TwistDef = {
	kind: TwistKind,
	name: string, -- what the picker calls it
	hint: string, -- one line of advice
	status: { string }, -- what the HUD says in each phase (one entry if it has no cycle)
	phases: { number }?, -- seconds of each phase of its cycle, for twists that keep time
}

-- What a twist is doing in a given phase of its cycle (see Levels.twistState).
export type TwistState = {
	tilt: number, -- -1 leaning west, 0 level, 1 leaning east
	dark: boolean,
	bridgeOpen: boolean,
	reversed: boolean, -- belts run backwards
	openGroup: number, -- which group of pass windows is serving; 0 = all of them
	openCrates: number, -- which set of crates is open; 0 = all of them
	water: boolean, -- the sink has water to wash with
	heat: number, -- how fast the stoves cook and burn, as a multiple of normal
	lids: boolean, -- the plain counters are shut: nothing goes on or comes off
	openGate: number, -- which doorway is open; 0 = all of them
	warning: boolean, -- something is about to happen (a haunting, a raid)
}

-- A kitchen's place on the map: one of three streets of six kitchens, or one of the
-- DLC packs' three.
export type LevelGroup = {
	index: number,
	name: string,
	tab: string, -- a short name, for the picker's tabs
	tagline: string,
	color: Color3,
	-- The game pass (its key in Store.passes) that opens this group: its kitchens can be
	-- played when at least one chef in the party owns it. nil for the kitchens everyone has.
	pack: string?,
	-- Team kitchens: split in two, so nobody can run one alone (see LevelDef.minChefs).
	team: boolean?,
}

export type LevelDef = {
	id: string,
	index: number, -- its place in Levels.list, in group and order sequence
	group: number, -- which group of kitchens it belongs to (see Levels.groups)
	order: number, -- its place within the group, easiest first
	name: string,
	tagline: string,
	theme: ThemeId,
	dish: "plate" | "bowl",
	difficulty: number, -- 1 easy, 2 medium, 3 hard, 4 expert
	duration: number,
	plates: number,
	recipes: { string },
	orderInterval: number,
	maxOrders: number,
	stars: { number },
	crates: { [string]: string },
	twist: TwistDef?,
	hazards: { HazardDef }?,
	-- The fewest chefs who can play it (nil: one). Smaller parties are not shown it.
	minChefs: number?,
	map: { string },
}

-- Remote payloads -----------------------------------------------------------

export type Phase = "hub" | "lobby" | "countdown" | "playing" | "results"

export type OrderView = {
	id: number,
	recipe: string,
	expiresAt: number,
	duration: number,
}

export type ResultsView = {
	levelId: string,
	score: number,
	stars: number,
	served: number,
	missed: number,
	bestStreak: number,
	thresholds: { number },
	newBest: boolean,
	mode: number?, -- the difficulty it was played at (Modes index)
}

export type RoundView = {
	phase: Phase,
	levelId: string,
	endsAt: number,
	duration: number,
	score: number,
	streak: number,
	party: { number }, -- user ids, leader first
	leader: number,
	results: ResultsView?,
}

export type ScoreView = {
	score: number,
	streak: number,
	delta: number,
	tip: number,
	multiplier: number, -- what the tip was multiplied by (1 when there was none)
	reason: "serve" | "expired" | "wrong",
	stationId: number?,
	orderId: number?,
}

export type ProfileView = {
	best: { [string]: { score: number, stars: number } },
}

return nil
