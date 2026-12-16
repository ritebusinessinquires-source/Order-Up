--!strict
-- How hard the party wants this round to be. Separate from a kitchen's own flame rating
-- (Levels): the leader picks a kitchen, then a mode for it, and the mode bends that
-- kitchen's pace for one round. Star targets stay the same in every mode, so a harder
-- mode makes stars harder to reach. Chill is there to learn a kitchen in, and its
-- rounds can earn two stars at most; Spicy and Inferno pay bonus stars on top of a
-- three-star round (four and five stars), saved like any other.

local Modes = {}

export type Mode = {
	index: number,
	id: string,
	name: string,
	blurb: string, -- what changes, one short line
	reward: string, -- what it pays, one short line
	patience: number, -- multiplier on how long customers wait
	rate: number, -- multiplier on how often new orders come in
	rail: number, -- extra tickets allowed on the rail at once
	coins: number, -- multiplier on the coins a round pays
	maxStars: number, -- most stars a round in this mode can earn
	bonus: number, -- stars added to a round that earned every star of the kitchen
	peppers: number, -- how many chillies its button shows (0: a clock)
}

Modes.list = table.freeze({
	table.freeze({
		index = 1,
		id = "chill",
		name = "Chill",
		blurb = "Patient customers, slower orders",
		reward = "Coins x0.75 - 2 stars max",
		patience = 1.4,
		rate = 0.8,
		rail = 0,
		coins = 0.75,
		maxStars = 2,
		bonus = 0,
		peppers = 0,
	}),
	table.freeze({
		index = 2,
		id = "normal",
		name = "Normal",
		blurb = "The kitchen as it was made",
		reward = "Coins x1",
		patience = 1,
		rate = 1,
		rail = 0,
		coins = 1,
		maxStars = 3,
		bonus = 0,
		peppers = 1,
	}),
	table.freeze({
		index = 3,
		id = "spicy",
		name = "Spicy",
		blurb = "Impatient customers, faster orders",
		reward = "Coins x1.4 - 4th star",
		patience = 0.82,
		rate = 1.18,
		rail = 0,
		coins = 1.4,
		maxStars = 4,
		bonus = 1,
		peppers = 2,
	}),
	table.freeze({
		index = 4,
		id = "inferno",
		name = "Inferno",
		blurb = "A full rail and no time to wait",
		reward = "Coins x2 - 5 stars",
		patience = 0.68,
		rate = 1.38,
		rail = 1,
		coins = 2,
		maxStars = 5,
		bonus = 2,
		peppers = 3,
	}),
} :: { Mode })

Modes.DEFAULT = 2

-- The mode at `index`, or Normal for anything that is not one.
function Modes.get(index: unknown): Mode
	if typeof(index) == "number" and index == index and Modes.list[index] then
		return Modes.list[index]
	end
	return Modes.list[Modes.DEFAULT]
end

-- Is this a mode a client may ask for (a whole number in range)?
function Modes.valid(index: unknown): boolean
	return typeof(index) == "number"
		and index == index
		and index == math.floor(index)
		and Modes.list[index] ~= nil
end

return Modes
