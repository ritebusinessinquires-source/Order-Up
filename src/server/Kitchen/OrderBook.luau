--!strict
-- Customer orders and scoring for one round. Pure logic: time is fed in through step().

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared.Config)
local Gadgets = require(Shared.Gadgets)
local Levels = require(Shared.Levels)
local Recipes = require(Shared.Recipes)
local Types = require(Shared.Types)

local OrderBook = {}
OrderBook.__index = OrderBook

export type Order = {
	id: number,
	recipe: string,
	duration: number,
	remaining: number,
}

export type Event = { kind: "added" | "expired", order: Order }

export type ServeResult = {
	ok: boolean,
	order: Order?,
	recipe: Types.RecipeDef?,
	delta: number,
	tip: number,
	multiplier: number, -- what the tip was multiplied by
	streak: number,
}

export type OrderBook = typeof(setmetatable(
	{} :: {
		level: Types.LevelDef,
		playerCount: number,
		orders: { Order },
		score: number,
		streak: number, -- tickets served in a row while each was the oldest one open
		bestStreak: number,
		served: number,
		missed: number,
		nextId: number,
		spawnIn: number,
		spawned: number,
		interval: number,
		maxOrders: number,
		patience: number,
		seed: number,
		lucky: number, -- seconds of doubled tips left (the Lucky Cat)
	},
	OrderBook
))

function OrderBook.new(
	level: Types.LevelDef,
	playerCount: number,
	seed: number,
	modeIndex: number?
): OrderBook
	local scaling = Levels.scaling(level, playerCount, modeIndex)
	return setmetatable({
		level = level,
		playerCount = scaling.chefs,
		orders = {},
		score = 0,
		streak = 0,
		bestStreak = 0,
		served = 0,
		missed = 0,
		nextId = 1,
		spawnIn = Config.FIRST_ORDER_DELAY,
		spawned = 0,
		interval = scaling.interval,
		maxOrders = scaling.maxOrders,
		patience = scaling.patience,
		seed = (math.floor(seed) % 2147483646) + 1,
		lucky = 0,
	}, OrderBook)
end

-- Small deterministic generator (Park-Miller) so rounds are reproducible in tests.
local function random(self: OrderBook): number
	self.seed = (self.seed * 48271) % 2147483647
	return self.seed / 2147483647
end

local function countOpen(self: OrderBook, recipeId: string): number
	local n = 0
	for _, order in self.orders do
		if order.recipe == recipeId then
			n += 1
		end
	end
	return n
end

local function pickRecipe(self: OrderBook): string
	local menu = self.level.recipes
	-- Ease in: the first order is always the simplest dish, and the menu opens up
	-- one dish at a time over the first few orders.
	local unlocked = math.clamp(self.spawned + 1, 1, #menu)
	if self.spawned == 0 then
		return menu[1]
	end
	local choice = menu[1]
	for _ = 1, 6 do
		choice = menu[math.floor(random(self) * unlocked) + 1] or menu[1]
		if countOpen(self, choice) < 2 then
			break
		end
	end
	return choice
end

local function patienceFor(self: OrderBook, recipe: Types.RecipeDef): number
	local base = Config.PATIENCE_BASE + Config.PATIENCE_PER_PART * #recipe.parts
	return math.floor(base * self.patience + 0.5)
end

local function spawn(self: OrderBook, events: { Event })
	local recipeId = pickRecipe(self)
	local recipe = Recipes.get(recipeId)
	if not recipe then
		return
	end
	local duration = patienceFor(self, recipe)
	local order: Order = {
		id = self.nextId,
		recipe = recipeId,
		duration = duration,
		remaining = duration,
	}
	self.nextId += 1
	self.spawned += 1
	table.insert(self.orders, order)
	table.insert(events, { kind = "added", order = order })
end

function OrderBook.step(self: OrderBook, dt: number): { Event }
	local events: { Event } = {}
	self.lucky = math.max(0, self.lucky - dt)

	for i = #self.orders, 1, -1 do
		local order = self.orders[i]
		order.remaining -= dt
		if order.remaining <= 0 then
			table.remove(self.orders, i)
			self.missed += 1
			self.streak = 0
			self.score = math.max(0, self.score - Config.EXPIRE_PENALTY)
			table.insert(events, { kind = "expired", order = order })
		end
	end

	self.spawnIn -= dt
	if #self.orders == 0 and self.spawned > 0 then
		-- Never leave the rail empty for long.
		self.spawnIn = math.min(self.spawnIn, 1.5)
	end
	if self.spawnIn <= 0 then
		if #self.orders < self.maxOrders then
			spawn(self, events)
			self.spawnIn = if self.spawned == 1
				then Config.SECOND_ORDER_DELAY
				else self.interval * (0.85 + 0.3 * random(self))
		else
			self.spawnIn = 1
		end
	end

	return events
end

-- Customers wait `multiplier` times as long (a party boost). Tickets already on the rail
-- are stretched by the same amount, so it does not matter when in the round this lands.
function OrderBook.stretchPatience(self: OrderBook, multiplier: number)
	local factor = math.clamp(multiplier, 0.25, 4)
	self.patience *= factor
	for _, order in self.orders do
		order.duration *= factor
		order.remaining *= factor
	end
end

-- The Dinner Bell: every open ticket gets `seconds` back, up to what it started with.
-- Returns how many tickets were helped.
function OrderBook.calm(self: OrderBook, seconds: number): number
	local helped = 0
	for _, order in self.orders do
		if order.remaining < order.duration then
			order.remaining = math.min(order.duration, order.remaining + math.max(0, seconds))
			helped += 1
		end
	end
	return helped
end

-- The Lucky Cat: tips are doubled for the next `seconds`.
function OrderBook.luck(self: OrderBook, seconds: number)
	self.lucky = math.max(self.lucky, seconds)
end

-- What the next tip is multiplied by after `streak` tickets served in order.
function OrderBook.tipMultiplier(streak: number): number
	return math.clamp(streak + 1, 1, Config.TIP_MULTIPLIER_MAX)
end

-- A plate arrived at the pass. It goes to the most urgent open ticket for that dish.
-- Tips reward working down the rail: each ticket served while it is the oldest one
-- open raises the multiplier on the next tip (x2, x3, x4). Serving around the oldest
-- ticket, sending out something nobody ordered or letting a ticket run out puts it
-- back to x1.
--
-- `tipBonus` multiplies the tip once more: the perk of the chef who carried the plate up
-- (1, or left out, for none). It never touches the dish's price or the streak.
function OrderBook.serve(self: OrderBook, contents: { string }, tipBonus: number?): ServeResult
	local recipe = Recipes.match(self.level.recipes, contents)
	local best: Order? = nil
	local bestIndex = 0
	if recipe then
		for i, order in self.orders do
			if order.recipe == recipe.id and (not best or order.remaining < best.remaining) then
				best = order
				bestIndex = i
			end
		end
	end

	if not recipe or not best then
		self.streak = 0
		return {
			ok = false,
			order = nil,
			recipe = recipe,
			delta = 0,
			tip = 0,
			multiplier = 1,
			streak = 0,
		}
	end

	local inOrder = bestIndex == 1
	table.remove(self.orders, bestIndex)
	if not inOrder then
		self.streak = 0
	end
	local multiplier = OrderBook.tipMultiplier(self.streak)
	local speed = math.clamp(best.remaining / best.duration, 0, 1)
	if self.lucky > 0 then
		multiplier *= Gadgets.LUCKY_TIPS
	end
	local bonus = if tipBonus and tipBonus == tipBonus then math.clamp(tipBonus, 1, 2) else 1
	local tip = math.floor(recipe.points * Config.TIP_FRACTION * speed * multiplier * bonus)
	local delta = recipe.points + tip

	if inOrder then
		self.streak += 1
		self.bestStreak = math.max(self.bestStreak, self.streak)
	end
	self.served += 1
	self.score += delta

	return {
		ok = true,
		order = best,
		recipe = recipe,
		delta = delta,
		tip = tip,
		multiplier = multiplier,
		streak = self.streak,
	}
end

return OrderBook
