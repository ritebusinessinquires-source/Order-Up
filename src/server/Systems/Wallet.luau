--!strict
-- Persists each chef's wallet: coins, boosts and the receipts of Robux purchases that
-- have already been granted. Kept under its own key, apart from the best scores.
--
-- Design note. Nothing is ever written from memory as an absolute value. Every write is
-- one UpdateAsync whose transform starts from what is STORED and changes that:
--   * coins earned in rounds are added as a delta, which commutes with anything else;
--   * spending, using a boost and granting a purchase are operations that check the
--     stored balance or receipt list inside the transform (Ledger.commit), and take
--     effect in the game only once that write has succeeded.
-- Two servers holding the same chef therefore cannot duplicate or lose anything, and a
-- failed load cannot overwrite stored progress: no server ever writes back a copy it was
-- holding. That stale copy is what a session lock protects against, which is why there
-- is none here. The wallet in memory is a view for the UI, refreshed by every write.
--
-- Every write carries an id that the stored wallet remembers for a while. Roblox can save
-- a write and still report an error; the retry is then recognised and applied only once.
-- What is left over: a write whose three attempts all report errors is treated as not
-- having happened. Its operations are refused (should the first attempt have landed
-- unnoticed, what it bought or used stays bought or used), and coins earned go out again
-- later under the same id, so they are never counted twice.

local DataStoreService = game:GetService("DataStoreService")
local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared.Config)
local Signal = require(Shared.Util.Signal)
local Ledger = require(script.Parent.Parent.Shop.Ledger)

local Wallet = {}

-- Fired with a user id when that chef's coins or boosts change.
Wallet.Changed = Signal.new() :: Signal.Signal<number>

local AUTOSAVE_INTERVAL = 90 -- only retries what an earlier write could not save
local LOAD_RETRY_STEP = 20 -- a failed load is tried again after 20 s, 40 s, ... up to
local LOAD_RETRY_MAX = 120
local REFRESH_AFTER = 12 -- a chef's wallet is read once more this long after they arrive
local CLOSE_TRIES = 3 -- how often a chef who has left gets what they are owed written
local CLOSE_RETRY = 4 -- seconds between those tries
local MAX_QUEUE = 8 -- operations one chef may have waiting for a write

type Backend = {
	get: (key: string) -> any,
	update: (key: string, transform: (old: any) -> any) -> any,
}

type Pending = Ledger.Op & { done: boolean, ok: boolean }

type Profile = {
	key: string,
	holder: Instance, -- the Player (a stand-in in tests): carries the replicated attributes
	view: Ledger.Wallet, -- the stored wallet as this server last saw it
	earned: number, -- coins earned here and not yet written
	-- Coins whose write failed. They may have been saved all the same (the answer can get
	-- lost on the way back), so they go out again under the same write id: counted once.
	stuck: { earned: number, id: string }?,
	queue: { Pending },
	writing: boolean,
	loaded: boolean,
	stamp: number, -- goes up every time the view is replaced
}

local profiles: { [number]: Profile } = {}
local backend: Backend
local inMemory = false
local unsaved = false -- a live server that could not reach DataStores at all
local busy = 0 -- writes started and not yet finished
local leaving = 0 -- chefs who have left and are still being written

local function withRetry<T>(attempts: number, fn: () -> T): (boolean, T?)
	local delaySeconds = 1
	for attempt = 1, attempts do
		local ok, result = pcall(fn)
		if ok then
			return true, result
		end
		warn(`[Wallet] attempt {attempt}/{attempts} failed: {result}`)
		if attempt < attempts then
			task.wait(delaySeconds)
			delaySeconds = math.min(delaySeconds * 2, 8)
		end
	end
	return false, nil
end

-- Wallets that live only as long as this server: Studio without API access, and tests.
local function memoryBackend(): Backend
	local docs: { [string]: any } = {}
	return {
		get = function(key: string): any
			return docs[key]
		end,
		update = function(key: string, transform: (old: any) -> any): any
			local value = transform(docs[key])
			if value ~= nil then
				docs[key] = value
			end
			return value
		end,
	}
end

local function storeBackend(store: DataStore): Backend
	return {
		get = function(key: string): any
			return (store:GetAsync(key))
		end,
		update = function(key: string, transform: (old: any) -> any): any
			return (store:UpdateAsync(key, transform))
		end,
	}
end

local function keyFor(userId: number): string
	return "w_" .. userId
end

-- Coins a chef has that no write has confirmed yet.
local function unwritten(profile: Profile): number
	return profile.earned + (if profile.stuck then profile.stuck.earned else 0)
end

local function dirty(profile: Profile): boolean
	return profile.stuck ~= nil or profile.earned > 0 or #profile.queue > 0
end

local function publish(userId: number, profile: Profile)
	local holder = profile.holder
	holder:SetAttribute("Coins", profile.view.coins + unwritten(profile))
	holder:SetAttribute("Boosts", HttpService:JSONEncode(profile.view.boosts))
	holder:SetAttribute("WalletReady", profile.loaded)
	holder:SetAttribute("Donated", profile.view.donated or 0)
	Wallet.Changed:Fire(userId)
end

local function load(userId: number, profile: Profile)
	-- Keep trying for as long as the chef is here. Until this succeeds the shop shows an
	-- empty wallet; buying and earning meanwhile are safe, because writes start from
	-- what is stored and bring the view up to date themselves.
	local pause = 0
	while profiles[userId] == profile and not profile.loaded do
		local source = backend
		local ok, stored = withRetry(3, function()
			return source.get(profile.key)
		end)
		if profiles[userId] ~= profile or profile.loaded then
			return -- gone, or a write got there first and already brought the view up to date
		end
		if ok then
			profile.view = Ledger.read(stored)
			profile.loaded = true
			profile.stamp += 1
			publish(userId, profile)
			return
		end
		if RunService:IsStudio() and not inMemory then
			warn("[Wallet] no DataStore access in Studio: wallets will not be saved")
			inMemory = true
			backend = memoryBackend()
		else
			pause = math.min(pause + LOAD_RETRY_STEP, LOAD_RETRY_MAX)
			task.wait(pause)
		end
	end
end

-- Looks once more at what is stored, a little after a chef arrives. The server they came
-- from (a kitchen paying out as they head back to the plaza) may still have been writing
-- when this one read, and nothing else would bring the view up to date until this
-- server's next write. Only the view changes: what is stored was never wrong.
local function refresh(userId: number, profile: Profile)
	task.wait(REFRESH_AFTER)
	if profiles[userId] ~= profile then
		return
	end
	local stamp = profile.stamp
	local source = backend
	local ok, stored = pcall(function()
		return source.get(profile.key)
	end)
	-- a write that finished meanwhile is newer than this read
	if ok and profiles[userId] == profile and profile.stamp == stamp then
		profile.view = Ledger.read(stored)
		profile.loaded = true
		profile.stamp += 1
		publish(userId, profile)
	end
end

-- Writes everything a chef has waiting: coins earned since the last write, and any
-- queued operations, all in one UpdateAsync. One writer per chef; whatever arrives while
-- it is busy goes out with its next write.
local function flush(userId: number, profile: Profile)
	if profile.writing then
		return
	end
	profile.writing = true
	busy += 1
	while dirty(profile) do
		-- coins from a write that failed go first, alone, under the id they had
		local stuck = profile.stuck
		local ops: { Pending } = {}
		local earned: number, id: string
		if stuck then
			earned, id = stuck.earned, stuck.id
		else
			ops = profile.queue
			profile.queue = {}
			earned, id = profile.earned, HttpService:GenerateGUID(false)
		end
		local source = backend
		local ok, stored = withRetry(3, function()
			return source.update(profile.key, function(old: unknown)
				return Ledger.commit(old, earned, ops :: { any }, id)
			end)
		end)
		if ok then
			if stuck then
				profile.stuck = nil
			else
				profile.earned -= earned
			end
			profile.view = Ledger.read(stored)
			profile.loaded = true
			profile.stamp += 1
		elseif not stuck and earned > 0 then
			profile.earned -= earned
			profile.stuck = { earned = earned, id = id }
		end
		for _, op in ops do
			op.ok = ok
			op.done = true
		end
		if not ok then
			-- Nothing that queued up meanwhile is left waiting on a store that is not
			-- answering: it is refused now, and its caller decides what to do.
			local waiting = profile.queue
			profile.queue = {}
			for _, op in waiting do
				op.ok = false
				op.done = true
			end
		end
		if profiles[userId] == profile then
			publish(userId, profile)
		end
		if not ok then
			break -- earnings stay pending; the autosave loop tries again
		end
	end
	profile.writing = false
	busy -= 1
end

-- Public API ------------------------------------------------------------------------

-- Coins the chef can spend, including what this server has yet to write.
function Wallet.coins(userId: number): number
	local profile = profiles[userId]
	return if profile then profile.view.coins + unwritten(profile) else 0
end

function Wallet.count(userId: number, boostId: string): number
	local profile = profiles[userId]
	return if profile then Ledger.count(profile.view, boostId) else 0
end

-- Has the stored wallet been seen yet? Until then coins() and count() are zero.
function Wallet.loaded(userId: number): boolean
	local profile = profiles[userId]
	return profile ~= nil and profile.loaded
end

-- The stored wallet as this server last saw it, to read from and nothing else (hats,
-- the daily reward, one-time flags). Nil for somebody who is not here.
function Wallet.peek(userId: number): Ledger.Wallet?
	local profile = profiles[userId]
	return if profile then profile.view else nil
end

-- False on a live server that has no DataStores to write to: whatever it "saved" would be
-- gone when it closes, so nothing paid for with Robux may be acknowledged there.
function Wallet.persists(): boolean
	return not unsaved
end

-- Adds coins a chef earned. Written straight away; if that fails, again later.
function Wallet.earn(userId: number, coins: number)
	local profile = profiles[userId]
	if not profile or coins ~= coins or coins <= 0 then
		return
	end
	profile.earned += math.min(math.floor(coins), Ledger.MAX_COINS)
	publish(userId, profile)
	task.spawn(flush, userId, profile)
end

-- Runs `apply` on the chef's STORED wallet inside a write, and yields until that write
-- has finished. Returns whether the write succeeded, and what `apply` returned in the
-- attempt that was written. `apply` must not yield and must touch nothing but the wallet
-- it is given: a write can run it more than once before one attempt sticks.
function Wallet.transact(userId: number, apply: (wallet: Ledger.Wallet) -> any): (boolean, any)
	local op: Pending = { apply = apply, result = nil, done = false, ok = false }
	local profile = profiles[userId]
	if profile then
		if #profile.queue >= MAX_QUEUE then
			return false, nil
		end
		table.insert(profile.queue, op)
		task.spawn(flush, userId, profile)
		while not op.done do
			task.wait()
		end
		return op.ok, op.result
	end
	-- Nobody here by that id (a receipt for a chef who has just left): the write needs
	-- only their key.
	busy += 1
	local source = backend
	local id = HttpService:GenerateGUID(false)
	local ok, stored = withRetry(3, function()
		return source.update(keyFor(userId), function(old: unknown)
			return Ledger.commit(old, 0, { op :: any }, id)
		end)
	end)
	busy -= 1
	-- they may have arrived while this was being written
	local arrived = profiles[userId]
	if ok and arrived then
		arrived.view = Ledger.read(stored)
		arrived.loaded = true
		arrived.stamp += 1
		publish(userId, arrived)
	end
	return ok, op.result
end

-- Lifecycle -------------------------------------------------------------------------

local function open(userId: number, holder: Instance)
	if profiles[userId] then
		return
	end
	local profile: Profile = {
		key = keyFor(userId),
		holder = holder,
		view = Ledger.new(),
		earned = 0,
		stuck = nil,
		queue = {},
		writing = false,
		loaded = false,
		stamp = 0,
	}
	profiles[userId] = profile
	publish(userId, profile)
	task.spawn(function()
		load(userId, profile)
		refresh(userId, profile)
	end)
end

-- A chef has left. What they are still owed gets a few tries of its own, because nothing
-- else will come back for it; yields until it is written or given up on.
local function close(userId: number)
	local profile = profiles[userId]
	if not profile then
		return
	end
	profiles[userId] = nil
	leaving += 1
	for attempt = 1, CLOSE_TRIES do
		while profile.writing do
			task.wait(0.1)
		end
		if not dirty(profile) then
			break
		end
		flush(userId, profile)
		if not dirty(profile) then
			break
		end
		if attempt < CLOSE_TRIES then
			task.wait(CLOSE_RETRY)
		end
	end
	if unwritten(profile) > 0 then
		warn(`[Wallet] gave up saving {unwritten(profile)} coins earned by {userId}`)
	end
	leaving -= 1
end

function Wallet.init()
	local ok, result = pcall(function()
		return DataStoreService:GetDataStore(Config.DATASTORE)
	end)
	if ok then
		backend = storeBackend(result)
	else
		warn(`[Wallet] DataStores unavailable, coins and boosts will not persist: {result}`)
		inMemory = true
		unsaved = not RunService:IsStudio()
		backend = memoryBackend()
	end

	Players.PlayerAdded:Connect(function(player)
		open(player.UserId, player)
	end)
	Players.PlayerRemoving:Connect(function(player)
		close(player.UserId)
	end)

	game:BindToClose(function()
		if RunService:IsStudio() then
			return
		end
		local here: { number } = {}
		for userId in profiles do
			table.insert(here, userId)
		end
		for _, userId in here do
			task.spawn(close, userId)
		end
		-- also covers chefs who left, and purchases that started, just before
		local waited = 0
		while (busy > 0 or leaving > 0) and waited < 25 do
			waited += task.wait(0.2)
		end
	end)
end

function Wallet.start()
	for _, player in Players:GetPlayers() do
		open(player.UserId, player)
	end
	while true do
		task.wait(AUTOSAVE_INTERVAL)
		-- snapshot first: chefs come and go while this loop yields
		local due: { { userId: number, profile: Profile } } = {}
		for userId, profile in profiles do
			if unwritten(profile) > 0 and not profile.writing then
				table.insert(due, { userId = userId, profile = profile })
			end
		end
		for _, entry in due do
			task.spawn(flush, entry.userId, entry.profile)
			task.wait(1) -- spread the writes out
		end
	end
end

-- For tests and tooling.
function Wallet._debug()
	return {
		-- Swaps the DataStore for wallets held in memory, so a test writes nothing real.
		useMemory = function()
			inMemory = true
			backend = memoryBackend()
			table.clear(profiles)
		end,
		isMemory = function(): boolean
			return inMemory
		end,
		open = open,
		close = close,
		-- What is stored for a chef right now.
		stored = function(userId: number): Ledger.Wallet
			return Ledger.read(backend.get(keyFor(userId)))
		end,
		-- Makes the next write take `seconds`, as a slow DataStore would.
		slowWrite = function(seconds: number)
			local real = backend
			local pending = true
			backend = {
				get = real.get,
				update = function(key: string, transform: (old: any) -> any): any
					if pending then
						pending = false
						task.wait(seconds)
					end
					return real.update(key, transform)
				end,
			}
		end,
		-- Makes the next `count` writes land and then report an error, as a lost answer
		-- would.
		lostReply = function(count: number)
			local real = backend
			local left = count
			backend = {
				get = real.get,
				update = function(key: string, transform: (old: any) -> any): any
					local value = real.update(key, transform)
					if left > 0 then
						left -= 1
						error("simulated lost answer")
					end
					return value
				end,
			}
		end,
		-- Makes the next `count` writes fail, as an outage would.
		failWrites = function(count: number)
			local real = backend
			local left = count
			backend = {
				get = real.get,
				update = function(key: string, transform: (old: any) -> any): any
					if left > 0 then
						left -= 1
						error("simulated outage")
					end
					return real.update(key, transform)
				end,
			}
		end,
	}
end

return Wallet
