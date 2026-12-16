--!strict
-- Round flow in a party's kitchen server: lobby (free practice while the leader picks a
-- kitchen) -> countdown -> service -> results. In the plaza the phase is simply "hub".
-- State is published as attributes on ReplicatedStorage.RoundState so late joiners
-- see the right thing without any catch-up remotes.

local HttpService = game:GetService("HttpService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared.Config)
local Levels = require(Shared.Levels)
local Modes = require(Shared.Modes)
local Recipes = require(Shared.Recipes)
local Net = require(Shared.Net)
local Types = require(Shared.Types)

local Server = script.Parent.Parent
local Mode = require(Server.Mode)
local OrderBook = require(Server.Kitchen.OrderBook)
local Analytics = require(script.Parent.Analytics)
local Buffs = require(script.Parent.Buffs)
local Chefs = require(script.Parent.Chefs)
local Data = require(script.Parent.Data)
local Kitchen = require(script.Parent.Kitchen)
local Party = require(script.Parent.Party)
local Shop = require(script.Parent.Shop)

local Round = {}

local RESULTS_TIMEOUT = 75
local PICK_GAP = 0.6 -- seconds between kitchen changes in the lobby (each one rebuilds it)

local stateFolder: Folder
local phase: Types.Phase = if Mode.get() == "hub" then "hub" else "lobby"
local level: Types.LevelDef = Levels.list[1]
-- The difficulty the leader chose with Start (Modes): kept for "next" and "retry".
local mode: Modes.Mode = Modes.get(Modes.DEFAULT)
local endsAt = 0
local phaseStarted = 0
local book: OrderBook.OrderBook? = nil
local thresholds: { number } = {}
local lastPick = 0
local results: Types.ResultsView? = nil
-- Who was in the kitchen when service started, and the most chefs it has held since.
-- Only the starters bank a result, and the star thresholds follow the peak, so nobody
-- can start alone on solo targets and then bring in help (or hop in for the last second).
local starters: { [number]: boolean } = {}
local peakChefs = 1
local allowEmpty = false -- headless test sessions run rounds with nobody in the server
local standIns: { number } = {} -- ...and may name chefs who are not really there
-- Boosts the party put into this round, in the order they took effect. A boost is paid
-- for with a write, so it can land a few seconds after the round it was armed for began;
-- `serial` is how a late one tells whether that round is still the one being played.
local boosts: { string } = {}
local serial = 0
-- What the party's equipped perks do for this round (Systems/Buffs): read when the round
-- begins and once more as service starts, then left alone until the round is over.
local perks: { burn: number, patience: number, time: number } = { burn = 1, patience = 1, time = 0 }
-- Test sessions only: the DLC packs the party is taken to hold, whoever is here.
local packsOverride: { [string]: boolean }? = nil
local doneOverride: ({ [string]: boolean } | boolean)? = nil -- false: no kitchen is locked

local function now(): number
	return Workspace:GetServerTimeNow()
end

local function publishOrders()
	local list: { Types.OrderView } = {}
	local open = book
	if open and phase == "playing" then
		local t = now()
		for _, order in open.orders do
			table.insert(list, {
				id = order.id,
				recipe = order.recipe,
				expiresAt = t + order.remaining,
				duration = order.duration,
			})
		end
	end
	stateFolder:SetAttribute("Orders", HttpService:JSONEncode(list))
end

local function has(boostId: string): boolean
	return table.find(boosts, boostId) ~= nil
end

-- How long service lasts this round.
local function serviceTime(): number
	return level.duration + (if has("time") then Config.BOOST_TIME else 0) + perks.time
end

-- User ids of the chefs in the kitchen, leader first.
local extraChefs = 0 -- stand-in chefs cooking alongside (the test experience's bots)

-- How big a party the round is tuned for.
local function partySize(): number
	return math.clamp(Chefs.count() + extraChefs, 1, Config.MAX_PLAYERS)
end

local function chefIds(): { number }
	local ids: { number } = {}
	for _, player in Party.order() do
		table.insert(ids, player.UserId)
	end
	for _, player in Chefs.list() do
		if not table.find(ids, player.UserId) then
			table.insert(ids, player.UserId)
		end
	end
	for _, userId in standIns do
		if not table.find(ids, userId) then
			table.insert(ids, userId)
		end
	end
	return ids
end

-- The DLC packs this party holds: one chef owning a pack opens its kitchens for everybody.
local function partyPacks(): { [string]: boolean }
	if packsOverride then
		return packsOverride
	end
	local held: { [string]: boolean } = {}
	for _, userId in chefIds() do
		for _, pack in Levels.packs do
			if Shop.owns(userId, pack) then
				held[pack] = true
			end
		end
	end
	return held
end

-- The kitchens somebody in the party has finished with a star or more: each opens the
-- kitchen after it. Nil while the rule is switched off (tests of other things).
local function partyDone(): { [string]: boolean }?
	if doneOverride == false then
		return nil
	elseif doneOverride then
		return doneOverride
	end
	local done: { [string]: boolean } = {}
	for _, player in Chefs.list() do
		for _, entry in Levels.list do
			local best = Data.best(player, entry.id)
			if best and best.stars >= 1 then
				done[entry.id] = true
			end
		end
	end
	return done
end

local function publishPacks()
	local held = partyPacks()
	local list: { string } = {}
	for _, pack in Levels.packs do
		if held[pack] then
			table.insert(list, pack)
		end
	end
	stateFolder:SetAttribute("Packs", HttpService:JSONEncode(list))
	-- and the kitchens the party may pick: the ones it has earned
	local done = partyDone()
	local open: { string } = {}
	for _, entry in Levels.list do
		local enough = partySize() >= Levels.minChefs(entry)
		if enough and (not done or Levels.opened(entry, done)) then
			table.insert(open, entry.id)
		end
	end
	stateFolder:SetAttribute("Open", HttpService:JSONEncode(open))
end

local function publish()
	local open = book
	-- Phase goes last: clients react to it and expect everything else to be current.
	stateFolder:SetAttribute("LevelId", level.id)
	stateFolder:SetAttribute("Mode", mode.index)
	stateFolder:SetAttribute("EndsAt", endsAt)
	stateFolder:SetAttribute("Duration", serviceTime())
	stateFolder:SetAttribute("Boosts", HttpService:JSONEncode(boosts))
	stateFolder:SetAttribute("Score", if open then open.score else 0)
	stateFolder:SetAttribute("Streak", if open then open.streak else 0)
	stateFolder:SetAttribute("Thresholds", HttpService:JSONEncode(thresholds))
	local party: { number } = {}
	for index, player in Party.order() do
		party[index] = player.UserId
	end
	local leader = Party.leader()
	stateFolder:SetAttribute("Party", HttpService:JSONEncode(party))
	stateFolder:SetAttribute("Leader", if leader then leader.UserId else 0)
	-- a kitchen server waits a few seconds for its whole party: who is still on the way
	stateFolder:SetAttribute("Gathering", Party.gathering())
	stateFolder:SetAttribute("Expected", HttpService:JSONEncode(Party.expected()))
	stateFolder:SetAttribute("Results", if results then HttpService:JSONEncode(results) else "")
	publishPacks()
	stateFolder:SetAttribute("Phase", phase)
end

local function setPhase(nextPhase: Types.Phase)
	phase = nextPhase
	Buffs.setPhase(nextPhase) -- perks can be changed between rounds, never during one
	if stateFolder then
		stateFolder:SetAttribute("LuckyUntil", 0)
	end
	phaseStarted = now()
end

-- Forgets the round that was: its boosts, and what it paid.
local function clearRound()
	serial += 1
	table.clear(boosts)
	perks = { burn = 1, patience = 1, time = 0 }
	Shop.clearEarned()
end

local function toLobby()
	-- a pack's kitchen is only open while somebody here owns the pack
	if not Levels.unlocked(level, partyPacks(), partyDone(), partySize()) then
		level = Levels.fallback()
	end
	setPhase("lobby")
	clearRound()
	book = nil
	results = nil
	endsAt = 0
	Kitchen.load(level)
	Kitchen.setActive(true) -- free practice while the leader picks a kitchen
	publish()
	publishOrders()
end

-- Switches the lobby (and its practice kitchen) to another kitchen.
local function pickLevel(choice: Types.LevelDef)
	level = choice
	toLobby()
end

-- Who is here, or what they own, changed: the party may have gained a pack, or lost the
-- one its picked kitchen needs (its owner left before the round began). A round that is
-- already counting down or being played carries on.
local function packsChanged()
	if phase == "lobby" and not Levels.unlocked(level, partyPacks(), partyDone(), partySize()) then
		toLobby()
	elseif stateFolder then
		publishPacks()
	end
end

-- The plaza: no kitchen, no round.
local function toHub()
	setPhase("hub")
	clearRound()
	book = nil
	results = nil
	endsAt = 0
	Kitchen.setActive(false)
	Kitchen.unload()
	publish()
	publishOrders()
end

-- A boost the party armed has been paid for. Returns false if its round is gone.
local function applyBoost(boostId: string): boolean
	if phase ~= "countdown" and phase ~= "playing" then
		return false
	end
	if has(boostId) then
		return true
	end
	table.insert(boosts, boostId)
	if boostId == "time" then
		if phase == "playing" then
			endsAt += Config.BOOST_TIME -- during the countdown, service simply starts longer
		end
	elseif boostId == "patience" then
		local open = book
		if open then
			open:stretchPatience(Config.BOOST_PATIENCE)
			publishOrders()
		end
	elseif boostId == "prep" then
		Kitchen.setPrepSpeed(Config.BOOST_PREP)
	end
	publish()
	Net.sendAll("Fx", "boost", 0, 0)
	return true
end

local function beginRound(nextLevel: Types.LevelDef)
	Party.seal() -- the match is on: nobody new joins this server
	level = nextLevel
	book = nil
	results = nil
	clearRound()
	Kitchen.setActive(false)
	Kitchen.load(level)
	setPhase("countdown")
	perks = Buffs.party(chefIds()) -- (so the clock on show already counts a time perk)
	endsAt = now() + Config.COUNTDOWN
	thresholds = Levels.thresholds(level, partySize())
	publish()
	publishOrders()

	local mine = serial
	local ids = chefIds()
	Analytics.roundPicked(ids)
	Shop.recheck(ids)
	Shop.spend(ids, function(boostId)
		return mine == serial and applyBoost(boostId)
	end)
end

local function startService()
	local count = partySize()
	local open = OrderBook.new(level, count, os.time() + level.index * 7919, mode.index)
	if has("patience") then
		open:stretchPatience(Config.BOOST_PATIENCE)
	end
	-- The party's perks, as they stand now that everybody is in: the best one of each
	-- kind counts once. From here to the end of the round nothing about them changes.
	perks = Buffs.party(chefIds())
	if perks.patience ~= 1 then
		open:stretchPatience(perks.patience)
	end
	Kitchen.setBurnTime(perks.burn)
	Kitchen.setPlates(Levels.plates(level, count))
	book = open
	thresholds = Levels.thresholds(level, count)
	peakChefs = count
	table.clear(starters)
	for _, userId in chefIds() do
		starters[userId] = true
	end
	Analytics.roundStarted(chefIds())
	setPhase("playing")
	endsAt = now() + serviceTime()
	Kitchen.setActive(true)
	publish()
	publishOrders()
end

local function finish()
	local open = book
	if not open then
		toLobby()
		return
	end
	Kitchen.setActive(false)
	-- (a Chill round stops short of the top star; Spicy and Inferno add bonus stars to a
	-- round that earned all of the kitchen's: see Modes)
	local stars = Levels.starsFor(thresholds, open.score)
	if stars >= #thresholds then
		stars += mode.bonus
	end
	stars = math.min(stars, mode.maxStars)
	local newBest = false
	for _, player in Chefs.list() do
		if starters[player.UserId] and Data.record(player, level.id, open.score, stars) then
			newBest = true
		end
	end
	-- coins for everyone who was there from the first order
	for _, userId in chefIds() do
		if starters[userId] then
			-- (a chef's own coin perk goes on top of what the passes make of it)
			Buffs.bonus(userId, Shop.payout(userId, open.score, stars, mode.coins))
		end
	end
	results = {
		levelId = level.id,
		score = open.score,
		stars = stars,
		served = open.served,
		missed = open.missed,
		bestStreak = open.bestStreak,
		thresholds = thresholds,
		newBest = newBest,
		mode = mode.index,
	}
	Analytics.roundFinished(chefIds(), stars)
	setPhase("results")
	publish()
	publishOrders()
end

local function onServed(userId: number, stationId: number, contents: { string })
	local open = book
	if phase ~= "playing" or not open then
		-- practice in the lobby: celebrate, but nothing is scored
		Net.sendAll("Fx", "serve", stationId, userId)
		local practised = Recipes.match(level.recipes, contents)
		if practised and phase ~= "hub" then
			Net.sendAll("Dish", userId, practised.id, 0)
		end
		return
	end
	local result = open:serve(contents, Buffs.tip(userId)) -- (the tip perk of whoever served it)
	local view: Types.ScoreView = {
		score = open.score,
		streak = open.streak,
		delta = result.delta,
		tip = result.tip,
		multiplier = result.multiplier,
		reason = if result.ok then "serve" else "wrong",
		stationId = stationId,
		orderId = if result.order then result.order.id else nil,
	}
	if result.ok then
		Analytics.served(chefIds())
	end
	Net.sendAll("Score", view)
	Net.sendAll("Fx", if result.ok then "serve" else "wrong", stationId, userId)
	if result.ok and result.recipe then
		-- every client plays the chef's finishing flourish in the corner of the screen
		Net.sendAll("Dish", userId, result.recipe.id, result.delta)
	end
	stateFolder:SetAttribute("Score", open.score)
	stateFolder:SetAttribute("Streak", open.streak)
	publishOrders()
end

local function step(dt: number)
	if phase == "hub" then
		return
	end
	local t = now()
	if phase == "countdown" then
		if partySize() < Levels.minChefs(level) then
			-- somebody left during the countdown, and this kitchen (a team kitchen) needs
			-- more chefs than are here now
			toLobby()
		elseif t >= endsAt then
			startService()
		end
	elseif phase == "playing" then
		local open = book
		if not open then
			return
		end
		local changed = false
		for _, event in open:step(dt) do
			changed = true
			if event.kind == "expired" then
				local view: Types.ScoreView = {
					score = open.score,
					streak = open.streak,
					delta = -Config.EXPIRE_PENALTY,
					tip = 0,
					multiplier = 1,
					reason = "expired",
					orderId = event.order.id,
				}
				Net.sendAll("Score", view)
				Net.sendAll("Fx", "order_expire", 0, 0)
			else
				Net.sendAll("Fx", "order_new", 0, 0)
			end
		end
		if changed then
			stateFolder:SetAttribute("Score", open.score)
			stateFolder:SetAttribute("Streak", open.streak)
			publishOrders()
		end
		if t >= endsAt then
			finish()
		end
	elseif phase == "results" then
		if t - phaseStarted > RESULTS_TIMEOUT then
			toLobby()
		end
	end

	-- An empty server always falls back to the lobby.
	if phase ~= "lobby" and Chefs.count() == 0 and not allowEmpty then
		toLobby()
	end
end

-- Gadgets ----------------------------------------------------------------------------

-- Stand-in chefs count towards the party the next round is tuned for.
function Round.setExtraChefs(count: number)
	extraChefs = math.clamp(math.floor(count), 0, Config.MAX_PLAYERS)
end

-- The tickets open right now, oldest first (none outside a round).
function Round.openOrders(): { OrderBook.Order }
	local open = book
	return if open and phase == "playing" then open.orders else {}
end

function Round.playing(): boolean
	return phase == "playing" and book ~= nil
end

-- Tickets on the rail that have lost some of their time.
function Round.waiting(): number
	local open = book
	local count = 0
	if phase == "playing" and open then
		for _, order in open.orders do
			if order.remaining < order.duration then
				count += 1
			end
		end
	end
	return count
end

-- The Dinner Bell. Returns false if there is no round to ring it in.
function Round.calm(seconds: number): boolean
	local open = book
	if phase ~= "playing" or not open then
		return false
	end
	if open:calm(seconds) < 1 then
		return false -- nobody was waiting after all
	end
	publishOrders()
	return true
end

-- The Lucky Cat. Returns false if there is no round for it to bring luck to.
function Round.luck(seconds: number): boolean
	local open = book
	if phase ~= "playing" or not open then
		return false
	end
	open:luck(seconds)
	stateFolder:SetAttribute("LuckyUntil", now() + open.lucky)
	return true
end

function Round.init()
	local folder = Instance.new("Folder")
	folder.Name = "RoundState"
	folder.Parent = ReplicatedStorage
	stateFolder = folder
	publish()
	publishOrders()

	Kitchen.Served:Connect(onServed)

	-- Leader only: choose the kitchen. The lobby switches to it straight away, so the
	-- whole party can look around (and practise in) the kitchen they are about to play.
	Net.handle("Pick", 3, 3, function(player, levelId)
		if phase ~= "lobby" or typeof(levelId) ~= "string" or not Party.isLeader(player) then
			return
		end
		local choice = Levels.get(levelId :: string)
		if not choice or choice.id == level.id or os.clock() - lastPick < PICK_GAP then
			return
		end
		if not Levels.unlocked(choice, partyPacks(), partyDone(), partySize()) then
			return -- a pack nobody here owns, or a kitchen the party has not earned yet
		end
		lastPick = os.clock()
		pickLevel(choice)
	end)

	-- Leader only: open the doors, at the difficulty they chose for this kitchen.
	Net.handle("Start", 2, 2, function(player, modeIndex)
		if phase ~= "lobby" or not Party.isLeader(player) then
			return
		end
		if not Modes.valid(modeIndex) then
			return
		end
		mode = Modes.get(modeIndex)
		if Levels.unlocked(level, partyPacks(), partyDone(), partySize()) then
			beginRound(level)
		else
			toLobby() -- (falls back to a kitchen the party does have)
		end
	end)

	-- Leader only: on to the next kitchen (or the same one again), or back to the list.
	Net.handle("Continue", 2, 2, function(player, action)
		if phase ~= "results" or now() - phaseStarted < Config.RESULTS_HOLD then
			return
		end
		if not Party.isLeader(player) then
			return
		end
		if action == "next" then
			-- on to the next kitchen the party can play
			local onward = Levels.after(level, partyPacks(), nil, partySize())
			if not Levels.unlocked(onward, partyPacks(), partyDone(), partySize()) then
				onward = level -- the next kitchen is not earned yet: this one again
			end
			beginRound(onward)
		elseif
			action == "retry" and Levels.unlocked(level, partyPacks(), partyDone(), partySize())
		then
			beginRound(level)
		elseif action == "retry" or action == "lobby" then
			-- (the pack's owner left during the round: back to the kitchens instead)
			toLobby()
		end
	end)

	-- A new leader, or someone joining or leaving: the party list changed.
	Party.Changed:Connect(publish)
	-- ...and with it, perhaps, the packs the party holds between its chefs.
	Party.Changed:Connect(packsChanged)
	Shop.PassesChanged:Connect(packsChanged)
	Data.Changed:Connect(packsChanged) -- a kitchen finished, or a chef's progress read
	Chefs.Left:Connect(function()
		packsChanged()
	end)

	Mode.Changed:Connect(function(kind)
		if kind == "hub" then
			toHub()
		else
			toLobby()
		end
	end)

	-- More hands mid-service means higher star targets for the rest of the round.
	Chefs.Joined:Connect(function()
		local count = Chefs.count()
		if phase == "playing" and count > peakChefs then
			peakChefs = count
			thresholds = Levels.thresholds(level, count)
			publish()
		end
	end)
end

function Round.start()
	if Mode.get() == "hub" then
		toHub()
	else
		toLobby()
	end
	RunService.Heartbeat:Connect(step)
end

-- For tests and tooling.
function Round._debug()
	return {
		phase = phase,
		level = level,
		book = book,
		results = results,
		beginRound = beginRound,
		startService = startService,
		finish = finish,
		toLobby = toLobby,
		toHub = toHub,
		pickLevel = pickLevel,
		step = step,
		mode = mode,
		setMode = function(index: number)
			mode = Modes.get(index)
		end,
		setAllowEmpty = function(value: boolean)
			allowEmpty = value
		end,
		setStandIns = function(userIds: { number })
			standIns = userIds
		end,
		-- Stands in for pass ownership: the packs the party holds (nil: ask the shop again).
		setPacks = function(keys: { string }?)
			if keys then
				local held: { [string]: boolean } = {}
				for _, key in keys do
					held[key] = true
				end
				packsOverride = held
			else
				packsOverride = nil
			end
			packsChanged()
		end,
		packs = partyPacks,
		-- Stands in for saved progress: the kitchens the party has finished. `false`
		-- switches the rule off, nil goes back to what the chefs have really done.
		setDone = function(ids: ({ string } | boolean)?)
			if typeof(ids) == "table" then
				local done: { [string]: boolean } = {}
				for _, id in ids do
					done[id] = true
				end
				doneOverride = done
			elseif ids == false then
				doneOverride = false
			else
				doneOverride = nil
			end
			packsChanged()
		end,
	}
end

return Round
