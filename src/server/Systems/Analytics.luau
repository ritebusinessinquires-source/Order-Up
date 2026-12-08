--!strict
-- Funnels for the creator dashboard (Analytics > Funnels): where chefs drop out between
-- joining and finishing a round, between picking a kitchen and earning its stars, and
-- between opening the shop and buying something.
--
--   Onboarding   one-time: each chef counts once per step, ever
--   Round        recurring: one run per chef per round
--   Shop         recurring: one run per chef each time the shop is opened
--
-- Other systems say what happened (Analytics.roundStarted, Analytics.shop, ...); which
-- step that is, and whether it was already counted, is decided here. Steps are logged
-- for real players only. Nothing in the game depends on a step being logged: a failed
-- call is dropped.
--
-- Changing a funnel: add steps at the end, or start a new funnel under a new name. The
-- dashboard keys on the step number, so renumbering mixes old data with new.

local AnalyticsService = game:GetService("AnalyticsService")
local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Net = require(ReplicatedStorage:WaitForChild("Shared").Net)

local Analytics = {}

export type Step = { key: string, name: string }

Analytics.ONBOARDING = table.freeze({
	{ key = "joined", name = "Joined the game" },
	{ key = "tutorial", name = "Answered the tutorial offer" },
	{ key = "queued", name = "Stepped on a queue pad" },
	{ key = "picked", name = "In a kitchen with a round counting down" },
	{ key = "started", name = "Started a round" },
	{ key = "served", name = "Team served a dish" },
	{ key = "finished", name = "Finished a round" },
	{ key = "star", name = "Earned a star" },
	{ key = "again", name = "Started a second round" },
}) :: { Step }

Analytics.FUNNELS = table.freeze({
	Round = {
		{ key = "picked", name = "Kitchen picked" },
		{ key = "started", name = "Round started" },
		{ key = "served", name = "First dish served" },
		{ key = "finished", name = "Round finished" },
		{ key = "star1", name = "One star or more" },
		{ key = "star2", name = "Two stars or more" },
		{ key = "star3", name = "Three stars" },
	},
	Shop = {
		{ key = "open", name = "Opened the shop" },
		{ key = "prompt", name = "Asked to buy with Robux" },
		{ key = "bought", name = "Bought" },
	},
}) :: { [string]: { Step } }

-- Everything logged on this server, newest last (bounded): tests read it, and so can a
-- developer from the console.
export type Entry = { userId: number, funnel: string, session: string, step: number, name: string }
Analytics.log = {} :: { Entry }
local LOG_LIMIT = 400

type Run = { session: string, reached: { [number]: boolean } }
type Chef = {
	onboarded: { [number]: boolean },
	runs: { [string]: Run },
	rounds: number, -- rounds started on this server
}

local chefs: { [number]: Chef } = {}

local function indexOf(steps: { Step }, key: string): number?
	for index, step in steps do
		if step.key == key then
			return index
		end
	end
	return nil
end

-- Who is here. Tests put stand-ins in (Analytics._present): a session without players
-- could otherwise never reach a step.
local function present(userId: number): Player?
	return Players:GetPlayerByUserId(userId)
end
Analytics._present = present

local function chefOf(userId: number): (Chef?, Player?)
	local player = Analytics._present(userId)
	if not player then
		return nil, nil -- a bot, or somebody who has left
	end
	local chef = chefs[userId]
	if not chef then
		chef = { onboarded = {}, runs = {}, rounds = 0 }
		chefs[userId] = chef
	end
	return chef, player
end

local function remember(entry: Entry)
	table.insert(Analytics.log, entry)
	if #Analytics.log > LOG_LIMIT then
		table.remove(Analytics.log, 1)
	end
end

-- One-time funnel: a step counts once per chef per visit here (and once ever on the
-- dashboard, which only counts a chef's first time through each step).
function Analytics.onboard(userId: number, key: string)
	local chef, player = chefOf(userId)
	local step = indexOf(Analytics.ONBOARDING, key)
	if not chef or not player or not step or chef.onboarded[step] then
		return
	end
	chef.onboarded[step] = true
	local name = Analytics.ONBOARDING[step].name
	remember({ userId = userId, funnel = "Onboarding", session = "", step = step, name = name })
	task.spawn(pcall, function()
		AnalyticsService:LogOnboardingFunnelStepEvent(player, step, name)
	end)
end

-- Starts a new run of a recurring funnel for this chef, at its first step.
function Analytics.begin(userId: number, funnel: string)
	local chef = chefOf(userId)
	if not chef or not Analytics.FUNNELS[funnel] then
		return
	end
	chef.runs[funnel] = { session = HttpService:GenerateGUID(false), reached = {} }
	Analytics.step(userId, funnel, Analytics.FUNNELS[funnel][1].key)
end

-- A step of the chef's current run of a recurring funnel. Nothing happens without a
-- run, or if the step was already reached in it.
function Analytics.step(userId: number, funnel: string, key: string)
	local chef, player = chefOf(userId)
	local steps = Analytics.FUNNELS[funnel]
	if not chef or not player or not steps then
		return
	end
	local run = chef.runs[funnel]
	local step = indexOf(steps, key)
	if not run or not step or run.reached[step] then
		return
	end
	run.reached[step] = true
	local name = steps[step].name
	remember({ userId = userId, funnel = funnel, session = run.session, step = step, name = name })
	local session = run.session
	task.spawn(pcall, function()
		AnalyticsService:LogFunnelStepEvent(player, funnel, session, step, name)
	end)
end

-- Rounds -------------------------------------------------------------------------------

-- A kitchen is picked and the countdown is running.
function Analytics.roundPicked(userIds: { number })
	for _, userId in userIds do
		Analytics.onboard(userId, "picked")
		Analytics.begin(userId, "Round")
	end
end

-- The first order is up.
function Analytics.roundStarted(userIds: { number })
	for _, userId in userIds do
		local chef = chefOf(userId)
		if chef then
			chef.rounds += 1
			Analytics.onboard(userId, "started")
			if chef.rounds >= 2 then
				Analytics.onboard(userId, "again")
			end
			Analytics.step(userId, "Round", "started")
		end
	end
end

-- The team got a dish out that counted.
function Analytics.served(userIds: { number })
	for _, userId in userIds do
		Analytics.onboard(userId, "served")
		Analytics.step(userId, "Round", "served")
	end
end

-- The clock ran out, with this many stars.
function Analytics.roundFinished(userIds: { number }, stars: number)
	for _, userId in userIds do
		Analytics.onboard(userId, "finished")
		Analytics.step(userId, "Round", "finished")
		if stars >= 1 then
			Analytics.onboard(userId, "star")
		end
		for count = 1, math.min(stars, 3) do
			Analytics.step(userId, "Round", "star" .. count)
		end
	end
end

-- Shop ---------------------------------------------------------------------------------

-- "open": the chef opened the shop. "prompt": Roblox's purchase prompt went up (from
-- the shop, or from walking up to something they do not own: that starts a run of its
-- own). "bought": a pass or product was granted.
function Analytics.shop(userId: number, what: "open" | "prompt" | "bought")
	local chef = chefOf(userId)
	if not chef then
		return
	end
	if what == "open" then
		Analytics.begin(userId, "Shop")
		return
	end
	local run = chef.runs.Shop
	if not run or run.reached[3] or (what == "prompt" and run.reached[2]) then
		-- no run, or the last one is used up: this is a new trip
		if what == "bought" and not run then
			return -- granted with no prompt seen here (a receipt from an earlier visit)
		end
		Analytics.begin(userId, "Shop")
	end
	Analytics.step(userId, "Shop", what)
end

-- Tests: forget everybody.
function Analytics._reset()
	table.clear(chefs)
	table.clear(Analytics.log)
end

function Analytics.init()
	Players.PlayerAdded:Connect(function(player)
		Analytics.onboard(player.UserId, "joined")
	end)
	for _, player in Players:GetPlayers() do
		Analytics.onboard(player.UserId, "joined")
	end
	Players.PlayerRemoving:Connect(function(player)
		chefs[player.UserId] = nil
	end)
	-- The client says when the shop opens and when a Robux prompt goes up: the server
	-- cannot see either. Worth nothing to fake, so only the word is checked.
	Net.handle("ShopStep", 2, 4, function(player, what)
		if what == "open" or what == "prompt" then
			Analytics.shop(player.UserId, what)
		end
	end)
end

return Analytics
