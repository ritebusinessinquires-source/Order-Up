--!strict
-- Ingredient catalogue: how each ingredient is prepared and which state goes on a plate.

local Types = require(script.Parent.Types)

type IngredientDef = Types.IngredientDef

local Items = {}

local function def(d: IngredientDef): IngredientDef
	return table.freeze(d)
end

-- `layer` orders ingredients when stacked on a plate (low = bottom).
local DEFS: { [string]: IngredientDef } = {
	bun = def({
		id = "bun",
		name = "Bun",
		plateState = "raw",
		layer = 1,
		icons = { raw = "bun" },
	}),
	tortilla = def({
		id = "tortilla",
		name = "Tortilla",
		plateState = "raw",
		layer = 1,
		icons = { raw = "tortilla" },
	}),
	noodles = def({
		id = "noodles",
		name = "Noodles",
		cook = { station = "pot", from = "raw", time = 8, burn = 9 },
		plateState = "cooked",
		layer = 1,
		icons = { raw = "noodles_raw", cooked = "noodles" },
	}),
	patty = def({
		id = "patty",
		name = "Patty",
		cook = { station = "grill", from = "raw", time = 8, burn = 9 },
		plateState = "cooked",
		layer = 2,
		icons = { raw = "patty_raw", cooked = "patty" },
	}),
	steak = def({
		id = "steak",
		name = "Steak",
		chopTime = 2.2,
		cook = { station = "grill", from = "chopped", time = 7, burn = 9 },
		plateState = "cooked",
		layer = 2,
		icons = { raw = "steak_raw", chopped = "steak_chopped", cooked = "steak" },
	}),
	cheese = def({
		id = "cheese",
		name = "Cheese",
		chopTime = 1.8,
		plateState = "chopped",
		layer = 3,
		icons = { raw = "cheese", chopped = "cheese_chopped" },
	}),
	egg = def({
		id = "egg",
		name = "Egg",
		cook = { station = "pot", from = "raw", time = 6, burn = 9 },
		plateState = "cooked",
		layer = 3,
		icons = { raw = "egg", cooked = "egg_cooked" },
	}),
	lettuce = def({
		id = "lettuce",
		name = "Lettuce",
		chopTime = 2.2,
		plateState = "chopped",
		layer = 4,
		icons = { raw = "lettuce", chopped = "lettuce_chopped" },
	}),
	mushroom = def({
		id = "mushroom",
		name = "Mushroom",
		chopTime = 2.2,
		plateState = "chopped",
		layer = 4,
		icons = { raw = "mushroom", chopped = "mushroom_chopped" },
	}),
	pepper = def({
		id = "pepper",
		name = "Pepper",
		chopTime = 2.2,
		plateState = "chopped",
		layer = 4,
		icons = { raw = "pepper", chopped = "pepper_chopped" },
	}),
	tomato = def({
		id = "tomato",
		name = "Tomato",
		chopTime = 2.2,
		plateState = "chopped",
		layer = 5,
		icons = { raw = "tomato", chopped = "tomato_chopped" },
	}),
	scallion = def({
		id = "scallion",
		name = "Scallion",
		chopTime = 1.8,
		plateState = "chopped",
		layer = 6,
		icons = { raw = "scallion", chopped = "scallion_chopped" },
	}),
}

Items.defs = table.freeze(DEFS)

function Items.get(id: string): IngredientDef?
	return DEFS[id]
end

-- Atlas icon for an ingredient in a given state.
function Items.icon(id: string, state: Types.ItemState): string
	if state == "burnt" then
		return "burnt"
	end
	local d = DEFS[id]
	if not d then
		return "warning"
	end
	return d.icons[state] or d.icons.raw or "warning"
end

-- Icon of the ingredient as it appears on a finished dish.
function Items.platedIcon(id: string): string
	local d = DEFS[id]
	if not d then
		return "warning"
	end
	return Items.icon(id, d.plateState)
end

-- The prep steps an ingredient needs, as atlas icon names (for order tickets).
function Items.prepIcons(id: string): { string }
	local d = DEFS[id]
	local out: { string } = {}
	if not d then
		return out
	end
	if d.chopTime then
		table.insert(out, "knife")
	end
	if d.cook then
		table.insert(out, if d.cook.station == "pot" then "pot" else "pan")
	end
	return out
end

return Items
