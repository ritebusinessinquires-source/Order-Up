--!strict
-- Round flow: lobby (free practice + kitchen vote) -> countdown -> service -> results.
-- State is published as attributes on ReplicatedStorage.RoundState so late joiners
-- see the right thing without any catch-up remotes.

local HttpService = game:GetService("HttpService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared.Config)
local Levels = require(Shared.Levels)
local Net = require(Shared.Net)
local Types = require(Shared.Types)

local Server = script.Parent.Parent
local OrderBook = require(Server.Kitchen.OrderBook)
local Chefs = require(script.Parent.Chefs)
local Data = require(script.Parent.Data)
local Kitchen = require(script.Parent.Kitchen)

local Round = {}

local RESULTS_TIMEOUT = 75

local stateFolder: Folder
local phase: Types.Phase = "lobby"
local level: Types.LevelDef = Levels.list[1]
local endsAt = 0
local phaseStarted = 0
local book: OrderBook.OrderBook? = nil
local thresholds: { number } = {}
local votes: { [Player]: string } = {}
local ready: { [Player]: boolean } = {}
local results: Types.ResultsView? = nil
-- Who was in the kitchen when service started, and the most chefs it has held since.
-- Only the starters bank a result, and the star thresholds follow the peak, so nobody
-- can start alone on solo targets and then bring in help (or hop in for the last second).
local starters: { [number]: boolean } = {}
local peakChefs = 1
local allowEmpty = false -- headless test sessions run rounds with nobody in the server

local function now(): number
	return Workspace:GetServerTimeNow()
end

local function byUserId<T>(map: { [Player]: T }): { [string]: T }
	local out: { [string]: T } = {}
	for player, value in map do
		out[tostring(player.UserId)] = value
	end
	return out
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

local function publish()
	local open = book
	-- Phase goes last: clients react to it and expect everything else to be current.
	stateFolder:SetAttribute("LevelId", level.id)
	stateFolder:SetAttribute("EndsAt", endsAt)
	stateFolder:SetAttribute("Duration", level.duration)
	stateFolder:SetAttribute("Score", if open then open.score else 0)
	stateFolder:SetAttribute("Streak", if open then open.streak else 0)
	stateFolder:SetAttribute("Thresholds", HttpService:JSONEncode(thresholds))
	stateFolder:SetAttribute("Votes", HttpService:JSONEncode(byUserId(votes)))
	stateFolder:SetAttribute("Ready", HttpService:JSONEncode(byUserId(ready)))
	stateFolder:SetAttribute("Results", if results then HttpService:JSONEncode(results) else "")
	stateFolder:SetAttribute("Phase", phase)
end

local function setPhase(nextPhase: Types.Phase)
	phase = nextPhase
	phaseStarted = now()
end

local function toLobby()
	setPhase("lobby")
	book = nil
	results = nil
	endsAt = 0
	table.clear(ready)
	Kitchen.load(level)
	Kitchen.setActive(true) -- free practice while everyone picks a kitchen
	publish()
	publishOrders()
end

local function beginRound(nextLevel: Types.LevelDef)
	level = nextLevel
	book = nil
	results = nil
	table.clear(ready)
	table.clear(votes)
	Kitchen.setActive(false)
	Kitchen.load(level)
	setPhase("countdown")
	endsAt = now() + Config.COUNTDOWN
	thresholds = Levels.thresholds(level, math.max(1, Chefs.count()), Config.EXTRA_PLAYER_SCORE)
	publish()
	publishOrders()
end

local function startService()
	local count = math.max(1, Chefs.count())
	book = OrderBook.new(level, count, os.time() + level.index * 7919)
	thresholds = Levels.thresholds(level, count, Config.EXTRA_PLAYER_SCORE)
	peakChefs = count
	table.clear(starters)
	for _, player in Chefs.list() do
		starters[player.UserId] = true
	end
	setPhase("playing")
	endsAt = now() + level.duration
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
	local stars = Levels.starsFor(thresholds, open.score)
	local newBest = false
	for _, player in Chefs.list() do
		if starters[player.UserId] and Data.record(player, level.id, open.score, stars) then
			newBest = true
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
	}
	setPhase("results")
	publish()
	publishOrders()
end

-- The kitchen with the most votes wins; ties go to the earlier kitchen.
local function tally(): Types.LevelDef
	local counts: { [string]: number } = {}
	for _, player in Chefs.list() do
		local choice = votes[player] or level.id
		counts[choice] = (counts[choice] or 0) + 1
	end
	local winner, most = level, 0
	for _, candidate in Levels.list do
		local n = counts[candidate.id] or 0
		if n > most then
			winner, most = candidate, n
		end
	end
	return winner
end

local function everyoneReady(): boolean
	local players = Chefs.list()
	if #players == 0 then
		return false
	end
	for _, player in players do
		if not ready[player] then
			return false
		end
	end
	return true
end

local function onServed(player: Player?, stationId: number, contents: { string })
	local open = book
	local userId = if player then player.UserId else 0
	if phase ~= "playing" or not open then
		-- practice in the lobby: celebrate, but nothing is scored
		Net.sendAll("Fx", "serve", stationId, userId)
		return
	end
	local result = open:serve(contents)
	local view: Types.ScoreView = {
		score = open.score,
		streak = open.streak,
		delta = result.delta,
		tip = result.tip,
		reason = if result.ok then "serve" else "wrong",
		stationId = stationId,
		orderId = if result.order then result.order.id else nil,
	}
	Net.sendAll("Score", view)
	Net.sendAll("Fx", if result.ok then "serve" else "wrong", stationId, userId)
	stateFolder:SetAttribute("Score", open.score)
	stateFolder:SetAttribute("Streak", open.streak)
	publishOrders()
end

local function step(dt: number)
	local t = now()
	if phase == "countdown" then
		if t >= endsAt then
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

function Round.init()
	local folder = Instance.new("Folder")
	folder.Name = "RoundState"
	folder.Parent = ReplicatedStorage
	stateFolder = folder
	publish()
	publishOrders()

	Kitchen.Served:Connect(onServed)

	Net.handle("Vote", 4, 4, function(player, levelId)
		if phase ~= "lobby" or typeof(levelId) ~= "string" then
			return
		end
		local choice = Levels.get(levelId :: string)
		if not choice then
			return
		end
		votes[player] = choice.id
		publish()
	end)

	Net.handle("Ready", 4, 4, function(player, flag)
		if phase ~= "lobby" or typeof(flag) ~= "boolean" then
			return
		end
		ready[player] = if flag then true else nil
		publish()
		if everyoneReady() then
			beginRound(tally())
		end
	end)

	Net.handle("Continue", 2, 2, function(_player, action)
		if phase ~= "results" or now() - phaseStarted < Config.RESULTS_HOLD then
			return
		end
		if action == "retry" then
			beginRound(level)
		elseif action == "lobby" then
			toLobby()
		end
	end)

	Chefs.Left:Connect(function(player)
		votes[player] = nil
		ready[player] = nil
		if phase == "lobby" then
			publish()
			if everyoneReady() then
				beginRound(tally())
			end
		end
	end)

	-- More hands mid-service means higher star targets for the rest of the round.
	Chefs.Joined:Connect(function()
		local count = Chefs.count()
		if phase == "playing" and count > peakChefs then
			peakChefs = count
			thresholds = Levels.thresholds(level, count, Config.EXTRA_PLAYER_SCORE)
			publish()
		end
	end)
end

function Round.start()
	toLobby()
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
		step = step,
		setAllowEmpty = function(value: boolean)
			allowEmpty = value
		end,
	}
end

return Round
