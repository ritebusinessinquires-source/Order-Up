--!strict
-- What a chef can collect outside the rounds: chef hats bought with coins, the daily
-- reward, and the one-time rewards (the tutorial, joining the group). One frozen
-- catalogue read by the server (prices, rules, the hats it builds) and by the client
-- (the Perks panel).

export type Rarity = "Common" | "Rare" | "Epic" | "Legendary"

-- How a hat is built (see World/Hats on the server) and drawn (see UI/PerksView).
export type Shape = "toque" | "beret" | "cap" | "pot" | "tophat" | "crown" | "midas"

-- What a hat does besides sitting there. It grows with the rarity:
--   none     Common: only the shape and the colours
--   sparkle  Rare: a soft drift of glints
--   glow     Epic: a coloured light and rising motes
--   trail    Epic: a coloured light, motes and a ribbon that follows the chef
--   flames   Legendary: the hat burns - fire, embers, smoke, a hot light and ribbon
--   rainbow  Legendary: a rainbow ribbon and a fountain of colour-changing confetti
--   stars    Legendary: a ring of stars round the head, golden light and a golden ribbon
--   treasure Limited: gold glints and gem-coloured sparkles, a warm gold light and ribbon
export type Effect =
	"none"
	| "sparkle"
	| "glow"
	| "trail"
	| "flames"
	| "rainbow"
	| "stars"
	| "treasure"

export type Hat = {
	id: string,
	name: string,
	rarity: Rarity,
	price: number, -- coins; 0 = everybody has it (unless it comes with a game pass)
	pass: string?, -- the game pass (its key in Store.passes) that gives this hat instead
	limited: number?, -- only this many of its pass are sold, ever (see Systems/Limited)
	shape: Shape,
	effect: Effect,
	color: Color3, -- the hat itself
	accent: Color3, -- its band, stripe or jewels, and the colour of its effect
	text: string, -- one line for the shop card
}

local Perks = {}

local rgb = Color3.fromRGB

Perks.DEFAULT_HAT = "toque"

Perks.rarities = table.freeze({ "Common", "Rare", "Epic", "Legendary" } :: { Rarity })

Perks.rarityColors = table.freeze({
	Common = rgb(150, 160, 176),
	Rare = rgb(92, 172, 255),
	Epic = rgb(150, 110, 232),
	Legendary = rgb(255, 170, 40),
} :: { [string]: Color3 })

-- Cheapest first. Prices climb steeply with the rarity: a round pays a few dozen coins.
Perks.hats = table.freeze({
	table.freeze({
		id = "toque",
		name = "Classic Toque",
		rarity = "Common",
		price = 0,
		shape = "toque",
		effect = "none",
		color = rgb(255, 255, 255),
		accent = rgb(240, 226, 200),
		text = "The hat every chef starts in.",
	}),
	table.freeze({
		id = "beret",
		name = "Bistro Beret",
		rarity = "Common",
		price = 150,
		shape = "beret",
		effect = "none",
		color = rgb(214, 64, 68),
		accent = rgb(42, 27, 61),
		text = "Soft, red and a little bit smug.",
	}),
	table.freeze({
		id = "diner",
		name = "Diner Cap",
		rarity = "Common",
		price = 250,
		shape = "cap",
		effect = "none",
		color = rgb(255, 255, 255),
		accent = rgb(92, 172, 255),
		text = "Paper cap with a blue stripe. Order up!",
	}),
	table.freeze({
		id = "copper",
		name = "Copper Pot",
		rarity = "Rare",
		price = 600,
		shape = "pot",
		effect = "sparkle",
		color = rgb(214, 126, 72),
		accent = rgb(255, 226, 170),
		text = "Polished until it glints.",
	}),
	table.freeze({
		id = "sprinkle",
		name = "Sprinkle Toque",
		rarity = "Rare",
		price = 900,
		shape = "toque",
		effect = "sparkle",
		color = rgb(255, 170, 204),
		accent = rgb(132, 232, 255),
		text = "Pink icing and a drift of sprinkles.",
	}),
	table.freeze({
		id = "wasabi",
		name = "Wasabi Glow",
		rarity = "Epic",
		price = 1800,
		shape = "toque",
		effect = "glow",
		color = rgb(140, 240, 110),
		accent = rgb(96, 255, 150),
		text = "Glows green and fizzes. Handle with care.",
	}),
	table.freeze({
		id = "midnight",
		name = "Midnight Top Hat",
		rarity = "Epic",
		price = 2600,
		shape = "tophat",
		effect = "trail",
		color = rgb(52, 36, 92),
		accent = rgb(196, 120, 255),
		text = "A violet glow and a ribbon of light behind you.",
	}),
	table.freeze({
		id = "inferno",
		name = "Inferno Toque",
		rarity = "Legendary",
		price = 4000,
		shape = "toque",
		effect = "flames",
		color = rgb(96, 28, 24),
		accent = rgb(255, 140, 40),
		text = "It is on fire. It is supposed to be.",
	}),
	table.freeze({
		id = "rainbow",
		name = "Rainbow Souffle",
		rarity = "Legendary",
		price = 5000,
		shape = "toque",
		effect = "rainbow",
		color = rgb(255, 250, 240),
		accent = rgb(255, 96, 160),
		text = "Every colour at once, and a rainbow in your wake.",
	}),
	table.freeze({
		id = "crown",
		name = "Head Chef's Crown",
		rarity = "Legendary",
		price = 6000,
		shape = "crown",
		effect = "stars",
		color = rgb(255, 200, 64),
		accent = rgb(238, 82, 72),
		text = "Solid gold, ringed with stars. The kitchen is yours.",
	}),
	-- Not sold for coins: it comes with the limited Midas Toque pass (see Store).
	table.freeze({
		id = "midas",
		name = "Midas Toque",
		rarity = "Legendary",
		price = 0,
		pass = "midas",
		limited = 200,
		shape = "midas",
		effect = "treasure",
		color = rgb(255, 196, 52),
		accent = rgb(230, 40, 72),
		text = "Shining gold, set with rubies, sapphires and emeralds. Only 200 ever.",
	}),
} :: { Hat })

local byId: { [string]: Hat } = {}
for _, hat in Perks.hats do
	byId[hat.id] = hat
end

function Perks.hat(id: string): Hat?
	return byId[id]
end

-- Is this a hat everybody has (no coins, no pass)?
function Perks.free(hat: Hat): boolean
	return hat.price <= 0 and hat.pass == nil
end

-- Is this hat sold for coins?
function Perks.forCoins(hat: Hat): boolean
	return hat.price > 0 and hat.pass == nil
end

-- The hat that comes with a game pass, if any.
function Perks.hatForPass(passKey: string): Hat?
	for _, hat in Perks.hats do
		if hat.pass == passKey then
			return hat
		end
	end
	return nil
end

-- The hat to show for whatever id is stored: an id this build does not know (a newer
-- server sold it) is drawn as the plain toque.
function Perks.hatOrDefault(id: unknown): Hat
	local hat = if typeof(id) == "string" then byId[id :: string] else nil
	return hat or byId[Perks.DEFAULT_HAT]
end

-- Daily rewards: coins for each day of a streak. After day 7 it starts again at day 1
-- (the streak number itself keeps counting).
Perks.DAILY = table.freeze({ 25, 40, 60, 80, 110, 150, 300 })

-- Which day of the seven a streak is on (1..7), and what it pays.
function Perks.dailySlot(streak: number): number
	return (math.max(1, math.floor(streak)) - 1) % #Perks.DAILY + 1
end

function Perks.dailyReward(streak: number): number
	return Perks.DAILY[Perks.dailySlot(streak)]
end

-- The UTC day a unix time falls on. The server decides which day it is; the client uses
-- the same sum on the server's clock to show "ready" or "come back tomorrow".
function Perks.dayOf(unixSeconds: number): number
	return math.floor(unixSeconds / 86400)
end

Perks.GROUP_ID = 1104976471
Perks.GROUP_REWARD = 500 -- coins, once, for a chef who is in the group
Perks.TUTORIAL_REWARD = 100 -- coins, once, for finishing the tutorial

-- One-time things a wallet remembers (Ledger.claimOnce / Ledger.setFlag).
Perks.FLAG_TUTORIAL = "tutorial" -- the tutorial was offered and taken or skipped
Perks.FLAG_TUTORIAL_PAID = "tutorial_paid" -- its reward was paid
Perks.FLAG_GROUP = "group" -- the group reward was paid

-- What the server answers a request with (the `Notice` remote: code, text, coins).
Perks.NOTICES = table.freeze({
	perk_hat_bought = "Hat bought - you're wearing it!",
	perk_hat_worn = "Hat on!",
	perk_hat_pass = "Your limited hat is here - you're wearing it!",
	perk_hat_owned = "You already own that hat",
	perk_poor = "Not enough coins for that",
	perk_failed = "That didn't save - try again",
	perk_daily = "Daily reward claimed!",
	perk_daily_wait = "Already claimed today - come back tomorrow",
	perk_group_ok = "Group verified - thank you!",
	perk_group_no = "Group join not verified",
	perk_group_claimed = "Already claimed",
	perk_group_error = "Couldn't reach Roblox - try again",
	perk_tutorial = "Tutorial complete!",
} :: { [string]: string })

return table.freeze(Perks)
