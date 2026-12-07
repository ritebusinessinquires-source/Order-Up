-- Engine check (python3 tools/oc.py run tests/engine/gadgets.luau): the kitchen gadgets.
-- Boots the real systems in a headless session with wallets held in memory and a chef
-- standing in by id, then presses every gadget without and with what it needs. No Robux
-- move: charges arrive as receipts handed straight to the receipt handler.
local HttpService = game:GetService("HttpService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage.Shared
local Server = ServerScriptService.Server
local Catalog = require(Shared.Gadgets)
local Levels = require(Shared.Levels)
local Net = require(Shared.Net)
local Store = require(Shared.Store)

local failures = {}
local function check(label, ok, detail)
	if not ok then
		table.insert(failures, label .. (if detail ~= nil then ": " .. tostring(detail) else ""))
	end
end

Net.setup()
local ORDER = { "Chefs", "Data", "Wallet", "Kitchen", "Shop", "Round", "Gadgets" }
local systems = {}
for _, name in ORDER do
	systems[name] = require(Server.Systems[name])
end
for _, name in ORDER do
	systems[name].init()
end
local Wallet, Shop, Round, Kitchen = systems.Wallet, systems.Shop, systems.Round, systems.Kitchen
local bank, shop, round = Wallet._debug(), Shop._debug(), Round._debug()
round.setDone(false)
local press = systems.Gadgets._debug().press
bank.useMemory()
round.setAllowEmpty(true)
for _, name in { "Chefs", "Data", "Kitchen", "Shop" } do
	task.spawn(systems[name].start)
end

local ME = 21
local me = Instance.new("Folder")
me.Name = "Chef" .. ME
me.Parent = ReplicatedStorage
bank.open(ME, me)
shop.join(ME, me)
round.setStandIns({ ME })
task.wait(0.2)

local function charges(id)
	return HttpService:JSONDecode(me:GetAttribute("Boosts"))[id] or 0
end
local function buy(key, purchaseId)
	for _, product in Store.products do
		if product.key == key then
			return shop.processReceipt({
				PlayerId = ME,
				PurchaseId = purchaseId,
				ProductId = product.id,
			})
		end
	end
	error("no product " .. key)
end

local out = { steps = {}, homes = {} }
local level = Levels.get("market")

-- Where the gadgets are in the kitchen that is loaded now.
local function gadgets()
	local found = {}
	local loaded = Kitchen._current()
	for _, station in loaded.sim.stations do
		if station.kind == "gadget" then
			found[station.ingredient] = station.id
		end
	end
	return found, loaded
end

-- 1. Built into the world -----------------------------------------------------------------
round.toLobby()
round.pickLevel(level)
task.wait(0.2)
do
	local at, loaded = gadgets()
	for _, gadget in Catalog.list do
		local id = at[gadget.id]
		check(gadget.id .. " is in the kitchen", id ~= nil)
		local model = id and loaded.built.stations[id]
		if model then
			check(gadget.id .. " model says what it is", model:GetAttribute("Kind") == "gadget")
			check(gadget.id .. " names its gadget", model:GetAttribute("Ingredient") == gadget.id)
			check(gadget.id .. " starts rested", model:GetAttribute("ReadyAt") == 0)
			check(gadget.id .. " has a prop", #model:GetChildren() >= 5, #model:GetChildren())
			out.homes[gadget.id] = id
		end
	end
	table.insert(out.steps, "built ok")
end

-- 2. In the lobby: locked, and nothing but the chicken works outside a round ----------------
do
	local at, loaded = gadgets()
	check(
		"no pass: the cat is locked",
		press(ME, at.cat, "cat") == "idle" or press(ME, at.cat, "cat") == "lock"
	)
	check("no pass: the chicken is locked", press(ME, at.chicken, "chicken") == "lock")
	shop.setPass(ME, "prankster", true)
	shop.setPass(ME, "lucky_cat", true)
	check("the cat waits for a round", press(ME, at.cat, "cat") == "idle")
	check("the chicken works in the lobby", press(ME, at.chicken, "chicken") == "used")
	local model = loaded.built.stations[at.chicken]
	check("and then rests", model:GetAttribute("ReadyAt") > Workspace:GetServerTimeNow() + 5)
	check("a second squeeze has to wait", press(ME, at.chicken, "chicken") == "wait")
	check("an unknown gadget does nothing", press(ME, at.cat, "toaster") == "fail")
	check("a station that is not there does nothing", press(ME, 9999, "cat") == "fail")
	table.insert(out.steps, "lobby ok")
end

-- 3. A round --------------------------------------------------------------------------------
round.beginRound(level)
round.startService()
task.wait(0.3)
do
	local at, loaded = gadgets()
	local book = Round._debug().book
	check("a round is on", Round.playing() and book ~= nil)
	local state = ReplicatedStorage:WaitForChild("RoundState")

	-- Lucky Cat (pass)
	check(
		"the cat is rested in a new kitchen",
		loaded.built.stations[at.cat]:GetAttribute("ReadyAt") == 0
	)
	check("pat the cat", press(ME, at.cat, "cat") == "used")
	check("tips are lucky", book.lucky > 19, book.lucky)
	check(
		"clients are told for how long",
		state:GetAttribute("LuckyUntil") > Workspace:GetServerTimeNow() + 15
	)
	check(
		"the cat shows it is working",
		loaded.built.stations[at.cat]:GetAttribute("ActiveUntil") > Workspace:GetServerTimeNow()
	)
	check("the cat naps", press(ME, at.cat, "cat") == "wait")

	-- Dinner Bell (charges)
	check("no charges: the bell is locked", press(ME, at.bell, "bell") == "lock")
	check(
		"five rings bought",
		buy("gadget_bell", "g-1") == Enum.ProductPurchaseDecision.PurchaseGranted
	)
	check("five rings in the wallet", charges("bell") == 5, charges("bell"))
	book:step(3) -- the first ticket arrives...
	check("a fresh ticket needs no bell", #book.orders == 0 or press(ME, at.bell, "bell") == "none")
	check("and no charge was used", charges("bell") == 5, charges("bell"))
	book:step(15) -- ...and waits a while
	local order = book.orders[1]
	local before = order.remaining
	check("ring the bell", press(ME, at.bell, "bell") == "used")
	check("the ticket got time back", order.remaining > before + 5, order.remaining - before)
	check("one ring used", charges("bell") == 4, charges("bell"))
	check("stored too", (bank.stored(ME).boosts.bell or 0) == 4)
	check("the bell rests", press(ME, at.bell, "bell") == "wait")
	check("resting costs nothing", charges("bell") == 4)

	-- Sparkle Spray (charges)
	check(
		"five sprays bought",
		buy("gadget_spray", "g-2") == Enum.ProductPurchaseDecision.PurchaseGranted
	)
	check("nothing dirty: nothing sprayed", press(ME, at.spray, "spray") == "none")
	check("and nothing spent", charges("spray") == 5, charges("spray"))
	local sim = loaded.sim
	local sink, back, rack
	for _, station in sim.stations do
		if station.kind == "sink" then
			sink = station
		elseif station.kind == "return" then
			back = station
		elseif station.kind == "rack" then
			rack = station
		end
	end
	back.dirty, sink.dirty = 2, 1
	local rackBefore = rack.clean
	check("spray", press(ME, at.spray, "spray") == "used")
	check("every plate is clean", back.dirty == 0 and sink.dirty == 0)
	check(
		"clean plates are where chefs pick them up",
		rack.clean == rackBefore + 2 and sink.clean == 1
	)
	check("one spray used", charges("spray") == 4, charges("spray"))
	task.wait(0.1)
	check("the world shows it", loaded.built.stations[back.id]:GetAttribute("Dirty") == 0)

	-- A wallet that cannot be written: nothing happens, nothing is lost.
	loaded.built.stations[at.bell]:SetAttribute("ReadyAt", 0)
	check("a chef's own rest outlasts a reset gadget", press(ME, at.bell, "bell") == "wait")
	systems.Gadgets._debug().rested()
	book:step(5)
	bank.failWrites(3)
	local outcome = press(ME, at.bell, "bell")
	check("a failed write means no ring", outcome == "fail", outcome)
	check(
		"and the bell is not left resting",
		loaded.built.stations[at.bell]:GetAttribute("ReadyAt") == 0
	)
	check("and the charge is still there", (bank.stored(ME).boosts.bell or 0) == 4)
	table.insert(out.steps, "round ok")
end

-- 4. After the round ----------------------------------------------------------------------------
round.finish()
do
	local at = gadgets()
	check(
		"the bell does nothing once the round is over",
		press(ME, at.bell, "bell") == "idle" or press(ME, at.bell, "bell") == "wait"
	)
	check("and costs nothing", (bank.stored(ME).boosts.bell or 0) == 4)
	table.insert(out.steps, "after ok")
end

out.failures = failures
return out
