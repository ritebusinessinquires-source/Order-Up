--!strict
-- Dishes customers can order. A dish is identified by its set of ingredients.

local Types = require(script.Parent.Types)

type RecipeDef = Types.RecipeDef

local Recipes = {}

local function recipe(id: string, name: string, points: number, parts: { string }): RecipeDef
	return table.freeze({
		id = id,
		name = name,
		parts = table.freeze(parts),
		points = points,
		icon = "dish_" .. id,
	})
end

local DEFS: { [string]: RecipeDef } = {
	burger_plain = recipe("burger_plain", "Plain Jane", 30, { "bun", "patty" }),
	burger_garden = recipe("burger_garden", "Garden Stack", 45, { "bun", "patty", "lettuce" }),
	burger_works = recipe("burger_works", "The Works", 60, { "bun", "patty", "lettuce", "tomato" }),
	salad = recipe("salad", "Side Salad", 30, { "lettuce", "tomato" }),

	bowl_classic = recipe("bowl_classic", "Classic Slurp", 35, { "noodles", "scallion" }),
	bowl_forest = recipe("bowl_forest", "Forest Bowl", 50, { "noodles", "mushroom", "scallion" }),
	bowl_sunrise = recipe("bowl_sunrise", "Sunrise Bowl", 55, { "noodles", "egg", "scallion" }),
	bowl_loaded = recipe(
		"bowl_loaded",
		"Loaded Bowl",
		70,
		{ "noodles", "egg", "mushroom", "scallion" }
	),

	taco_street = recipe("taco_street", "Street Taco", 40, { "tortilla", "steak" }),
	taco_fiesta = recipe("taco_fiesta", "Fiesta Taco", 55, { "tortilla", "steak", "pepper" }),
	taco_melt = recipe("taco_melt", "Veggie Melt", 45, { "tortilla", "cheese", "pepper" }),
	taco_supreme = recipe(
		"taco_supreme",
		"The Supreme",
		75,
		{ "tortilla", "steak", "cheese", "tomato" }
	),

	-- Alien pack
	alien_snack = recipe("alien_snack", "Saucer Sizzler", 40, { "saucer", "tentacle" }),
	alien_glow = recipe("alien_glow", "Starlight Slider", 50, { "saucer", "starfruit", "slime" }),
	alien_goo = recipe("alien_goo", "Gooey Grabber", 55, { "saucer", "tentacle", "slime" }),
	alien_galaxy = recipe(
		"alien_galaxy",
		"The Whole Galaxy",
		80,
		{ "saucer", "tentacle", "starfruit", "slime" }
	),

	-- Zombie pack
	zombie_stare = recipe("zombie_stare", "Staring Contest", 45, { "worms", "eyeball" }),
	zombie_brain = recipe(
		"zombie_brain",
		"Big Brain Bowl",
		50,
		{ "worms", "brainflower", "ghostpepper" }
	),
	zombie_boo = recipe("zombie_boo", "Boo Bowl", 60, { "worms", "eyeball", "ghostpepper" }),
	zombie_mash = recipe(
		"zombie_mash",
		"Monster Mash",
		80,
		{ "worms", "eyeball", "brainflower", "ghostpepper" }
	),
}

Recipes.defs = table.freeze(DEFS)

function Recipes.get(id: string): RecipeDef?
	return DEFS[id]
end

-- Canonical key for a set of ingredients, independent of the order they were added.
function Recipes.key(parts: { string }): string
	local sorted = table.clone(parts)
	table.sort(sorted)
	return table.concat(sorted, "+")
end

-- The recipe (from `menu`) made of exactly these ingredients, if any.
function Recipes.match(menu: { string }, parts: { string }): RecipeDef?
	local key = Recipes.key(parts)
	for _, id in menu do
		local r = DEFS[id]
		if r and Recipes.key(r.parts) == key then
			return r
		end
	end
	return nil
end

-- May `add` go onto a plate already holding `contents`? Only if the result is still
-- on the way to something on the menu (stops junk plates, and gives players a clear "no").
function Recipes.canExtend(menu: { string }, contents: { string }, add: string): boolean
	if table.find(contents, add) then
		return false
	end
	for _, id in menu do
		local r = DEFS[id]
		if r and table.find(r.parts, add) then
			local fits = true
			for _, have in contents do
				if not table.find(r.parts, have) then
					fits = false
					break
				end
			end
			if fits then
				return true
			end
		end
	end
	return false
end

return Recipes
