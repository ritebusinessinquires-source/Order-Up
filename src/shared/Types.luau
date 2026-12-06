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

-- What makes a kitchen different from the others.
--   shuffle   the crates swap what they hold           windows  two passes take turns
--   portal    the pass is only reached through portals  ice      the floor is slippery
--   blackout  the lights keep going out                 reverse  the belts change direction
--   tilt      the deck leans and loose things slide     bridge   a drawbridge opens and shuts
export type TwistKind =
	"shuffle"
	| "windows"
	| "portal"
	| "ice"
	| "blackout"
	| "reverse"
	| "tilt"
	| "bridge"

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
}

export type LevelDef = {
	id: string,
	index: number,
	name: string,
	tagline: string,
	theme: ThemeId,
	dish: "plate" | "bowl",
	difficulty: number, -- 1 easy, 2 medium, 3 hard
	duration: number,
	plates: number,
	recipes: { string },
	orderInterval: number,
	maxOrders: number,
	stars: { number },
	crates: { [string]: string },
	twist: TwistDef?,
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
