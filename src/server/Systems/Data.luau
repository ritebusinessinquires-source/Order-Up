--!strict
-- Persists each player's best score and stars per kitchen.
--
-- Design note: the only thing stored is "best ever", and it is written exclusively through
-- an UpdateAsync whose transform merges with max(). Writes are therefore commutative and
-- idempotent: two servers saving the same player cannot lose or duplicate anything, and a
-- failed load can never overwrite stored progress (the next save merges with it). That is
-- why there is no session lock here. If spendable data (currency, unlocks) is ever added,
-- move to a session-locked profile library first.

local DataStoreService = game:GetService("DataStoreService")
local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared.Config)
local Levels = require(Shared.Levels)

local Data = {}

local SCHEMA_VERSION = 1
local AUTOSAVE_INTERVAL = 90
local MAX_SCORE = 100000

type Best = { score: number, stars: number }
type Profile = { best: { [string]: Best }, dirty: boolean, saving: boolean }

local profiles: { [Player]: Profile } = {}
local store: DataStore? = nil

local function withRetry<T>(attempts: number, fn: () -> T): (boolean, T?)
	local delaySeconds = 1
	for attempt = 1, attempts do
		local ok, result = pcall(fn)
		if ok then
			return true, result
		end
		warn(`[Data] attempt {attempt}/{attempts} failed: {result}`)
		if attempt < attempts then
			task.wait(delaySeconds)
			delaySeconds = math.min(delaySeconds * 2, 8)
		end
	end
	return false, nil
end

-- Keeps only well-formed entries for kitchens that exist.
local function sanitize(raw: unknown): { [string]: Best }
	local out: { [string]: Best } = {}
	if typeof(raw) ~= "table" then
		return out
	end
	for levelId, entry in raw :: { [unknown]: unknown } do
		if typeof(levelId) == "string" and Levels.get(levelId) and typeof(entry) == "table" then
			local e = entry :: { [string]: unknown }
			local score, stars = e.score, e.stars
			if typeof(score) == "number" and typeof(stars) == "number" and score == score then
				out[levelId] = {
					score = math.clamp(math.floor(score), 0, MAX_SCORE),
					stars = math.clamp(math.floor(stars), 0, 3),
				}
			end
		end
	end
	return out
end

local function merge(into: { [string]: Best }, from: { [string]: Best })
	for levelId, entry in from do
		local have = into[levelId]
		if have then
			have.score = math.max(have.score, entry.score)
			have.stars = math.max(have.stars, entry.stars)
		else
			into[levelId] = { score = entry.score, stars = entry.stars }
		end
	end
end

local function publish(player: Player, profile: Profile)
	player:SetAttribute("Best", HttpService:JSONEncode(profile.best))
end

local function keyFor(player: Player): string
	return "u_" .. player.UserId
end

local function load(player: Player)
	local profile: Profile = { best = {}, dirty = false, saving = false }
	profiles[player] = profile
	publish(player, profile)

	local dataStore = store
	if not dataStore then
		return
	end
	local ok, stored = withRetry(3, function()
		return dataStore:GetAsync(keyFor(player))
	end)
	if not ok or profiles[player] ~= profile then
		return
	end
	if typeof(stored) == "table" then
		merge(profile.best, sanitize((stored :: any).best))
		publish(player, profile)
	end
end

local function save(player: Player, profile: Profile)
	local dataStore = store
	if not dataStore or not profile.dirty or profile.saving then
		return
	end
	profile.saving = true
	profile.dirty = false
	local snapshot = sanitize(profile.best)
	local ok = withRetry(3, function()
		return dataStore:UpdateAsync(keyFor(player), function(old: any)
			local merged = if typeof(old) == "table" then sanitize(old.best) else {}
			merge(merged, snapshot)
			return { version = SCHEMA_VERSION, best = merged }
		end)
	end)
	profile.saving = false
	if not ok then
		profile.dirty = true
	end
end

function Data.best(player: Player, levelId: string): Best?
	local profile = profiles[player]
	return if profile then profile.best[levelId] else nil
end

-- Records a finished round. Returns true if it beat the player's previous best score.
function Data.record(player: Player, levelId: string, score: number, stars: number): boolean
	local profile = profiles[player]
	if not profile or not Levels.get(levelId) then
		return false
	end
	local have = profile.best[levelId]
	local newBest = not have or score > have.score
	if newBest or (have and stars > have.stars) then
		merge(profile.best, {
			[levelId] = {
				score = math.clamp(math.floor(score), 0, MAX_SCORE),
				stars = math.clamp(math.floor(stars), 0, 3),
			},
		})
		profile.dirty = true
		publish(player, profile)
	end
	return newBest and score > 0
end

function Data.init()
	local ok, result = pcall(function()
		return DataStoreService:GetDataStore(Config.DATASTORE)
	end)
	if ok then
		store = result
	else
		warn(`[Data] DataStores unavailable, best scores will not persist: {result}`)
	end

	Players.PlayerAdded:Connect(load)
	Players.PlayerRemoving:Connect(function(player)
		local profile = profiles[player]
		if profile then
			save(player, profile)
			profiles[player] = nil
		end
	end)

	game:BindToClose(function()
		if RunService:IsStudio() then
			return
		end
		local pending = 0
		for player, profile in profiles do
			if profile.dirty then
				pending += 1
				task.spawn(function()
					save(player, profile)
					pending -= 1
				end)
			end
		end
		local waited = 0
		while pending > 0 and waited < 25 do
			waited += task.wait(0.2)
		end
	end)
end

function Data.start()
	for _, player in Players:GetPlayers() do
		if not profiles[player] then
			task.spawn(load, player)
		end
	end
	while true do
		task.wait(AUTOSAVE_INTERVAL)
		for player, profile in profiles do
			if profile.dirty then
				task.spawn(save, player, profile)
				task.wait(1) -- spread the writes out
			end
		end
	end
end

return Data
