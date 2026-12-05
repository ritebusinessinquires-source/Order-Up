--!strict
-- Shared type definitions. Anything that crosses the client/server boundary
-- (remote payloads, level data) lives here so both sides agree.

export type ItemState = "raw" | "chopped" | "cooked" | "burnt"

export type StationKind =
	"counter"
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

export type ThemeId = "diner" | "market" | "canyon" | "plaza"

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
	reason: "serve" | "expired" | "wrong",
	stationId: number?,
	orderId: number?,
}

export type ProfileView = {
	best: { [string]: { score: number, stars: number } },
}

return nil
