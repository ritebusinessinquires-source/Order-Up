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
local Signal = require(Shared.Util.Signal)

local Data = {}

-- Fires with the player whenever what is known of their progress changes.
local changed = Signal.new() :: Signal.Signal<Player>
Data.Changed = changed

local SCHEMA_VERSION = 1
local AUTOSAVE_INTERVAL = 90
local MAX_SCORE = 100000
local MAX_WINS = 10000000

local LOAD_RETRY_STEP = 20 -- a failed load is tried again after 20 s, 40 s, ... up to
local LOAD_RETRY_MAX = 120

type Best = { score: number, stars: number }
type Profile = {
	best: { [string]: Best },
	dirty: boolean,
	saving: boolean,
	loaded: boolean, -- stored bests have been merged in (or there is no store to read)
	wins: number, -- rounds won (a star or more), as last read or written
	newWins: number, -- ...and those won since, not yet written
}

local profiles: { [Player]: Profile } = {}
local store: DataStore? = nil
local busy = 0 -- saves started and not yet finished, including ones waiting their turn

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

-- A well-formed copy of one stored entry, or nil.
local function sanitizeEntry(entry: unknown): Best?
	if typeof(entry) ~= "table" then
		return nil
	end
	local e = entry :: { [string]: unknown }
	local score, stars = e.score, e.stars
	if
		typeof(score) ~= "number"
		or typeof(stars) ~= "number"
		or score ~= score
		or stars ~= stars
	then
		return nil
	end
	return {
		score = math.clamp(math.floor(score), 0, MAX_SCORE),
		stars = math.clamp(math.floor(stars), 0, Config.MAX_STARS),
	}
end

-- Keeps only well-formed entries for kitchens that exist.
local function sanitize(raw: unknown): { [string]: Best }
	local out: { [string]: Best } = {}
	if typeof(raw) ~= "table" then
		return out
	end
	for levelId, entry in raw :: { [unknown]: unknown } do
		if typeof(levelId) == "string" and Levels.get(levelId) then
			out[levelId] = sanitizeEntry(entry)
		end
	end
	return out
end

-- What to write back: everything already stored, with this session's bests merged in.
-- Entries for kitchens this build does not know are kept untouched, so a server running
-- an older version never erases progress made in a newer one.
local function mergeForWrite(old: unknown, snapshot: { [string]: Best }): { [string]: any }
	local best: { [string]: any } = {}
	if typeof(old) == "table" and typeof((old :: any).best) == "table" then
		for levelId, entry in (old :: any).best :: { [unknown]: unknown } do
			if typeof(levelId) == "string" then
				best[levelId] = entry
			end
		end
	end
	for levelId, mine in snapshot do
		local have = sanitizeEntry(best[levelId])
		best[levelId] = if have
			then {
				score = math.max(have.score, mine.score),
				stars = math.max(have.stars, mine.stars),
			}
			else { score = mine.score, stars = mine.stars }
	end
	return best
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
	local stars = 0
	for _, entry in profile.best do
		stars += entry.stars
	end
	player:SetAttribute("Stars", stars)
	player:SetAttribute("Wins", profile.wins + profile.newWins)
	changed:Fire(player)
end

local function keyFor(player: Player): string
	return "u_" .. player.UserId
end

local function load(player: Player)
	local dataStore = store
	local profile: Profile = {
		best = {},
		dirty = false,
		saving = false,
		loaded = dataStore == nil,
		wins = 0,
		newWins = 0,
	}
	profiles[player] = profile
	publish(player, profile)
	if not dataStore then
		return
	end

	-- Keep trying for as long as the player is here: until this succeeds the lobby shows
	-- no bests. Playing meanwhile is safe, because saves merge with what is stored.
	local pause = 0
	while profiles[player] == profile do
		local ok, stored = withRetry(3, function()
			return dataStore:GetAsync(keyFor(player))
		end)
		if profiles[player] ~= profile then
			return
		end
		if ok then
			if typeof(stored) == "table" then
				merge(profile.best, sanitize((stored :: any).best))
				local wins = (stored :: any).wins
				if typeof(wins) == "number" and wins == wins then
					profile.wins = math.clamp(math.floor(wins), 0, MAX_WINS)
				end
			end
			profile.loaded = true
			publish(player, profile)
			return
		end
		pause = math.min(pause + LOAD_RETRY_STEP, LOAD_RETRY_MAX)
		task.wait(pause)
	end
end

-- Writes the profile if it has unsaved changes. A save already under way is waited for
-- rather than skipped, so a best set while it was in flight is never left behind.
local function save(key: string, profile: Profile)
	local dataStore = store
	if not dataStore then
		return
	end
	busy += 1
	while profile.saving do
		task.wait(0.1)
	end
	if profile.dirty then
		profile.saving = true
		profile.dirty = false
		local snapshot = sanitize(profile.best)
		-- wins are counted up: what is stored (another server may have added to it) plus
		-- the ones won here since the last write
		local won = profile.newWins
		profile.newWins = 0
		local total = profile.wins + won
		local ok = withRetry(3, function()
			return dataStore:UpdateAsync(key, function(old: unknown)
				local had = if typeof(old) == "table" then (old :: any).wins else nil
				local base = if typeof(had) == "number" and had == had then math.floor(had) else 0
				total = math.clamp(math.max(base, 0) + won, 0, MAX_WINS)
				return {
					version = SCHEMA_VERSION,
					best = mergeForWrite(old, snapshot),
					wins = total,
				}
			end)
		end)
		profile.saving = false
		if ok then
			profile.wins = total
		else
			profile.newWins += won
			profile.dirty = true
		end
	end
	busy -= 1
end

-- Rounds won, and stars held across every kitchen.
function Data.totals(player: Player): (number, number)
	local profile = profiles[player]
	if not profile then
		return 0, 0
	end
	local stars = 0
	for _, entry in profile.best do
		stars += entry.stars
	end
	return profile.wins + profile.newWins, stars
end

function Data.loaded(player: Player): boolean
	local profile = profiles[player]
	return profile ~= nil and profile.loaded and store ~= nil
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
	if stars >= 1 then
		profile.newWins += 1 -- a win: the round ended with a star or more
		profile.dirty = true
		if not (newBest or (have and stars > have.stars)) then
			publish(player, profile)
		end
	end
	if newBest or (have and stars > have.stars) then
		merge(profile.best, {
			[levelId] = {
				score = math.clamp(math.floor(score), 0, MAX_SCORE),
				stars = math.clamp(math.floor(stars), 0, Config.MAX_STARS),
			},
		})
		profile.dirty = true
		publish(player, profile)
	end
	-- Before the stored bests have loaded, "new best" would only be a guess.
	return newBest and score > 0 and profile.loaded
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
			profiles[player] = nil
			save(keyFor(player), profile)
		end
	end)

	game:BindToClose(function()
		if RunService:IsStudio() then
			return
		end
		for player, profile in profiles do
			if profile.dirty then
				task.spawn(save, keyFor(player), profile)
			end
		end
		-- also covers saves that PlayerRemoving started just before the shutdown
		local waited = 0
		while busy > 0 and waited < 25 do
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
		-- snapshot first: players come and go while this loop yields
		local due: { { key: string, profile: Profile } } = {}
		for player, profile in profiles do
			if profile.dirty and not profile.saving then
				table.insert(due, { key = keyFor(player), profile = profile })
			end
		end
		for _, entry in due do
			task.spawn(save, entry.key, entry.profile)
			task.wait(1) -- spread the writes out
		end
	end
end

return Data
