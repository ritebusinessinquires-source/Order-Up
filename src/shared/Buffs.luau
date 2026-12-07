--!strict
-- Gameplay perks: small boosts a chef wins on the perk spinner and chooses to equip
-- (the "Perks" tab of the shop window). Players only ever see the word "Perks"; the code
-- calls them buffs, because `Perks` is already the hats-and-rewards catalogue.
--
-- One frozen catalogue read by the server (which decides every spin and applies every
-- effect) and by the client (which draws the tab and the icons shown during a round).
-- Nothing in here is trusted from a client.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Perks = require(ReplicatedStorage:WaitForChild("Shared").Perks)

export type Rarity = Perks.Rarity

-- What a perk changes:
--   chop      your chopping speed (multiplier)
--   wash      your washing-up speed (multiplier)
--   walk      your walking speed (multiplier)
--   douse     how fast you put fires out (multiplier)
--   tip       the tip on a dish you carry to the pass (multiplier)
--   coins     the coins you take home from a round (multiplier)
--   burn      how long cooked food can sit on the heat before it burns (multiplier, party)
--   patience  how long orders wait (multiplier, party)
--   time      seconds added to the round's clock (party)
export type Kind =
	"chop"
	| "wash"
	| "walk"
	| "douse"
	| "tip"
	| "coins"
	| "burn"
	| "patience"
	| "time"

export type Buff = {
	id: string,
	name: string,
	rarity: Rarity,
	icon: string, -- an icon from Assets.icons
	kind: Kind,
	amount: number, -- a multiplier, or seconds for "time"
	party: boolean, -- helps the whole kitchen (the best one in the party counts, once)
	text: string, -- one line: what it does
}

-- What one chef's own perks do for them. 1 = no change.
export type Mine = {
	chop: number,
	wash: number,
	walk: number,
	douse: number,
	tip: number,
	coins: number,
}

-- What the party's perks do for the round. The best single value of each kind counts:
-- three chefs with the same perk are no better off than one.
export type Party = {
	burn: number, -- 1 = no change
	patience: number, -- 1 = no change
	time: number, -- seconds; 0 = no change
}

local Buffs = {}

Buffs.SLOTS = 2 -- perks a chef can have equipped at once
Buffs.SPIN_COST = 250 -- coins for one spin
Buffs.DUPLICATE_REFUND = 100 -- coins paid back when a spin lands on a perk already owned

-- The chance, in percent, that a spin lands on each rarity. They add up to 100. Within a
-- rarity every perk is equally likely. The spin window shows exactly these numbers.
Buffs.ODDS = table.freeze({
	Common = 60,
	Rare = 28,
	Epic = 10,
	Legendary = 2,
} :: { [string]: number })

Buffs.rarities = Perks.rarities
Buffs.rarityColors = Perks.rarityColors

-- Commonest first. Several perks share a kind, a stronger one at each rarity: equipping
-- two of a kind is allowed but only the better one counts.
Buffs.list = table.freeze({
	table.freeze({
		id = "sharp",
		name = "Sharp Knives",
		rarity = "Common",
		icon = "knife",
		kind = "chop",
		amount = 1.12,
		party = false,
		text = "You chop 12% faster.",
	}),
	table.freeze({
		id = "suds",
		name = "Soapy Hands",
		rarity = "Common",
		icon = "bubbles",
		kind = "wash",
		amount = 1.12,
		party = false,
		text = "You wash plates 12% faster.",
	}),
	table.freeze({
		id = "feet",
		name = "Quick Feet",
		rarity = "Common",
		icon = "arrow_right",
		kind = "walk",
		amount = 1.06,
		party = false,
		text = "You walk 6% faster.",
	}),
	table.freeze({
		id = "towel",
		name = "Wet Towel",
		rarity = "Common",
		icon = "spray",
		kind = "douse",
		amount = 1.1,
		party = false,
		text = "You put fires out 10% faster.",
	}),
	table.freeze({
		id = "smile",
		name = "Friendly Smile",
		rarity = "Common",
		icon = "hand",
		kind = "tip",
		amount = 1.08,
		party = false,
		text = "Dishes you serve tip 8% more.",
	}),
	table.freeze({
		id = "piggy",
		name = "Piggy Bank",
		rarity = "Common",
		icon = "coin",
		kind = "coins",
		amount = 1.05,
		party = false,
		text = "You earn 5% more coins from every round.",
	}),
	table.freeze({
		id = "razor",
		name = "Razor Edge",
		rarity = "Rare",
		icon = "knife",
		kind = "chop",
		amount = 1.2,
		party = false,
		text = "You chop 20% faster.",
	}),
	table.freeze({
		id = "scrub",
		name = "Power Scrub",
		rarity = "Rare",
		icon = "bubbles",
		kind = "wash",
		amount = 1.2,
		party = false,
		text = "You wash plates 20% faster.",
	}),
	table.freeze({
		id = "shoes",
		name = "Running Shoes",
		rarity = "Rare",
		icon = "arrow_right",
		kind = "walk",
		amount = 1.1,
		party = false,
		text = "You walk 10% faster.",
	}),
	table.freeze({
		id = "drill",
		name = "Fire Drill",
		rarity = "Rare",
		icon = "extinguisher",
		kind = "douse",
		amount = 1.2,
		party = false,
		text = "You put fires out 20% faster.",
	}),
	table.freeze({
		id = "service",
		name = "Five-Star Service",
		rarity = "Rare",
		icon = "star_full",
		kind = "tip",
		amount = 1.15,
		party = false,
		text = "Dishes you serve tip 15% more.",
	}),
	table.freeze({
		id = "pockets",
		name = "Deep Pockets",
		rarity = "Rare",
		icon = "coin",
		kind = "coins",
		amount = 1.1,
		party = false,
		text = "You earn 10% more coins from every round.",
	}),
	table.freeze({
		id = "timer",
		name = "Kitchen Timer",
		rarity = "Rare",
		icon = "pan",
		kind = "burn",
		amount = 1.08,
		party = true,
		text = "Party: food takes 8% longer to burn.",
	}),
	table.freeze({
		id = "breadsticks",
		name = "Free Breadsticks",
		rarity = "Rare",
		icon = "bun",
		kind = "patience",
		amount = 1.04,
		party = true,
		text = "Party: orders wait 4% longer.",
	}),
	table.freeze({
		id = "blade",
		name = "Master Blade",
		rarity = "Epic",
		icon = "knife",
		kind = "chop",
		amount = 1.3,
		party = false,
		text = "You chop 30% faster.",
	}),
	table.freeze({
		id = "machine",
		name = "Dish Machine",
		rarity = "Epic",
		icon = "plate_clean",
		kind = "wash",
		amount = 1.3,
		party = false,
		text = "You wash plates 30% faster.",
	}),
	table.freeze({
		id = "skates",
		name = "Roller Skates",
		rarity = "Epic",
		icon = "sparkle",
		kind = "walk",
		amount = 1.14,
		party = false,
		text = "You walk 14% faster.",
	}),
	table.freeze({
		id = "chief",
		name = "Fire Chief",
		rarity = "Epic",
		icon = "extinguisher",
		kind = "douse",
		amount = 1.35,
		party = false,
		text = "You put fires out 35% faster.",
	}),
	table.freeze({
		id = "charmer",
		name = "Charmer",
		rarity = "Epic",
		icon = "star_full",
		kind = "tip",
		amount = 1.25,
		party = false,
		text = "Dishes you serve tip 25% more.",
	}),
	table.freeze({
		id = "simmer",
		name = "Low Simmer",
		rarity = "Epic",
		icon = "flame",
		kind = "burn",
		amount = 1.15,
		party = true,
		text = "Party: food takes 15% longer to burn.",
	}),
	table.freeze({
		id = "regulars",
		name = "Patient Regulars",
		rarity = "Epic",
		icon = "bell",
		kind = "patience",
		amount = 1.08,
		party = true,
		text = "Party: orders wait 8% longer.",
	}),
	table.freeze({
		id = "closing",
		name = "Late Closing",
		rarity = "Epic",
		icon = "clock",
		kind = "time",
		amount = 5,
		party = true,
		text = "Party: 5 more seconds on the clock.",
	}),
	table.freeze({
		id = "ladle",
		name = "Golden Ladle",
		rarity = "Legendary",
		icon = "coin",
		kind = "coins",
		amount = 1.2,
		party = false,
		text = "You earn 20% more coins from every round.",
	}),
	table.freeze({
		id = "pans",
		name = "Fireproof Pans",
		rarity = "Legendary",
		icon = "pot",
		kind = "burn",
		amount = 1.25,
		party = true,
		text = "Party: food takes 25% longer to burn.",
	}),
	table.freeze({
		id = "music",
		name = "Live Music",
		rarity = "Legendary",
		icon = "music_on",
		kind = "patience",
		amount = 1.12,
		party = true,
		text = "Party: orders wait 12% longer.",
	}),
	table.freeze({
		id = "overtime",
		name = "Overtime",
		rarity = "Legendary",
		icon = "clock",
		kind = "time",
		amount = 10,
		party = true,
		text = "Party: 10 more seconds on the clock.",
	}),
} :: { Buff })

local byId: { [string]: Buff } = {}
local byRarity: { [string]: { Buff } } = {}
for _, rarity in Buffs.rarities do
	byRarity[rarity] = {}
end
for _, buff in Buffs.list do
	byId[buff.id] = buff
	table.insert(byRarity[buff.rarity], buff)
end

function Buffs.get(id: string): Buff?
	return byId[id]
end

-- The perks of one rarity, in catalogue order.
function Buffs.ofRarity(rarity: string): { Buff }
	return table.clone(byRarity[rarity] or {})
end

-- The perk a spin lands on. `roll` picks the rarity by Buffs.ODDS and `which` picks the
-- perk inside it; both are numbers in [0, 1) drawn by the server. Pure, so the odds can
-- be tested by walking the whole range.
function Buffs.pick(roll: number, which: number): Buff
	local point = math.clamp(roll, 0, 0.999999) * 100
	local chosen = byRarity.Common
	local edge = 0
	for _, rarity in Buffs.rarities do
		edge += Buffs.ODDS[rarity] or 0
		if point < edge and #byRarity[rarity] > 0 then
			chosen = byRarity[rarity]
			break
		end
	end
	local index = math.floor(math.clamp(which, 0, 0.999999) * #chosen) + 1
	return chosen[index]
end

-- The ids in `ids` that are real perks, once each, at most Buffs.SLOTS of them.
function Buffs.clean(ids: unknown): { string }
	local out: { string } = {}
	if typeof(ids) ~= "table" then
		return out
	end
	for _, id in ids :: { unknown } do
		if
			typeof(id) == "string"
			and byId[id :: string]
			and #out < Buffs.SLOTS
			and not table.find(out, id :: string)
		then
			table.insert(out, id :: string)
		end
	end
	return out
end

local LIMIT = 2 -- no perk, and no pile of them, multiplies anything by more than this

-- What a chef's own equipped perks do for them. Two perks of one kind do not add up: the
-- better one counts.
function Buffs.mine(equipped: { string }): Mine
	local mine: Mine = { chop = 1, wash = 1, walk = 1, douse = 1, tip = 1, coins = 1 }
	local values = (mine :: any) :: { [string]: number }
	for _, id in Buffs.clean(equipped) do
		local buff = byId[id]
		if not buff.party and values[buff.kind] ~= nil then
			values[buff.kind] = math.clamp(math.max(values[buff.kind], buff.amount), 1, LIMIT)
		end
	end
	return mine
end

-- What the party's equipped perks do for the round: the best single value of each kind.
function Buffs.party(loadouts: { { string } }): Party
	local party: Party = { burn = 1, patience = 1, time = 0 }
	for _, equipped in loadouts do
		for _, id in Buffs.clean(equipped) do
			local buff = byId[id]
			if buff.party then
				if buff.kind == "burn" then
					party.burn = math.clamp(math.max(party.burn, buff.amount), 1, LIMIT)
				elseif buff.kind == "patience" then
					party.patience = math.clamp(math.max(party.patience, buff.amount), 1, LIMIT)
				elseif buff.kind == "time" then
					party.time = math.clamp(math.max(party.time, buff.amount), 0, 60)
				end
			end
		end
	end
	return party
end

-- What the server answers a request with (the `Notice` remote: code, text, coins).
Buffs.NOTICES = table.freeze({
	perk_spin_poor = "Not enough coins for a spin",
	perk_spin_wait = "Free spin used - come back tomorrow",
	perk_spin_blocked = "Coin spins aren't available for your account - the free spin is",
	perk_spin_all = "You own every perk - nothing left to win",
	perk_spin_failed = "That spin didn't save - nothing was charged",
	perk_equip_on = "Perk equipped!",
	perk_equip_off = "Perk taken off",
	perk_equip_full = "Both slots are full - take a perk off first",
	perk_equip_locked = "Perks can't be changed during a round",
	perk_equip_failed = "That didn't save - try again",
} :: { [string]: string })

return table.freeze(Buffs)
