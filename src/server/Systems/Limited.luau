--!strict
-- Counts the limited game passes (the Midas Toque: see Shared/Perks, `limited`) across
-- every server, from real sales only.
--
-- One DataStore key per pass keeps the user ids of everybody seen owning it. An owner is
-- added the first time any server sees them with the pass (bought here, or found by the
-- ownership check when they join - which covers passes bought on the website), so each
-- buyer counts once however many servers they visit. The count is how many ids there are.
--
-- Every server publishes the count as a ReplicatedStorage attribute ("Limited_<pass>")
-- for the shop cards. A server that adds an owner tells the others at once through
-- MessagingService; every server also reads the key once a minute, in case a message
-- went missing. The count only ever goes up.
--
-- Roblox itself cannot stop selling a pass from in here: at the limit the game stops
-- offering it, and the pass is taken off sale on the website (see the README).

local MessagingService = game:GetService("MessagingService")
local DataStoreService = game:GetService("DataStoreService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Catalog = require(Shared.Perks)

local Server = script.Parent.Parent
local Hats = require(Server.World.Hats)
local Shop = require(script.Parent.Shop)

local Limited = {}

local STORE = "OrderUp_Limited_v1"
local TOPIC = "OrderUpLimited"
local POLL = 60 -- seconds between reads of the stored counts
local RETRIES = 3

export type Backend = {
	-- Adds `userId` to the owners kept under `key`; returns the count afterwards.
	add: (key: string, userId: number) -> number,
	-- The count kept under `key` (0 when nothing is).
	count: (key: string) -> number,
}

type Stored = { owners: { string } }

local function owners(stored: unknown): { string }
	if typeof(stored) == "table" and typeof((stored :: any).owners) == "table" then
		local list: { string } = {}
		for _, id in (stored :: any).owners do
			if typeof(id) == "string" then
				table.insert(list, id)
			end
		end
		return list
	end
	return {}
end

local function storeBackend(store: GlobalDataStore): Backend
	return {
		add = function(key: string, userId: number): number
			local id = tostring(userId)
			local count = 0
			store:UpdateAsync(key, function(stored: unknown): Stored?
				local list = owners(stored)
				count = #list
				if table.find(list, id) then
					return nil -- counted already: nothing to write
				end
				table.insert(list, id)
				count = #list
				return { owners = list }
			end)
			return count
		end,
		count = function(key: string): number
			return #owners(store:GetAsync(key))
		end,
	}
end

local function memoryBackend(): Backend
	local kept: { [string]: { string } } = {}
	return {
		add = function(key: string, userId: number): number
			local list = kept[key] or {}
			kept[key] = list
			if not table.find(list, tostring(userId)) then
				table.insert(list, tostring(userId))
			end
			return #list
		end,
		count = function(key: string): number
			return #(kept[key] or {})
		end,
	}
end

local backend: Backend = memoryBackend()
local announce = function(_key: string, _count: number) end

-- The limited passes, from the hat catalogue.
local passes: { string } = {}
for _, hat in Catalog.hats do
	if hat.pass and hat.limited then
		table.insert(passes, hat.pass)
	end
end

-- Owners this server has already added (or is adding), by pass.
local counted: { [string]: { [number]: boolean } } = {}
for _, key in passes do
	counted[key] = {}
end

local function attribute(key: string): string
	return "Limited_" .. key
end

-- Raises the published count (it never goes down).
local function show(key: string, count: number)
	local now = ReplicatedStorage:GetAttribute(attribute(key))
	if typeof(now) ~= "number" or count > now then
		ReplicatedStorage:SetAttribute(attribute(key), count)
	end
end

local function withRetry<T>(fn: () -> T): (boolean, T?)
	local pause = 1
	for attempt = 1, RETRIES do
		local ok, result = pcall(fn)
		if ok then
			return true, result
		end
		warn(`[Limited] attempt {attempt}/{RETRIES} failed: {result}`)
		if attempt < RETRIES then
			task.wait(pause)
			pause *= 2
		end
	end
	return false, nil
end

-- Counts `userId` as an owner of `key`. Returns the count, or nil if it could not be
-- written (it is tried again the next time this server looks).
local function record(userId: number, key: string): number?
	local seen = counted[key]
	if not seen or seen[userId] then
		return nil
	end
	seen[userId] = true
	local ok, count = withRetry(function()
		return backend.add(key, userId)
	end)
	if not ok or typeof(count) ~= "number" then
		seen[userId] = nil
		return nil
	end
	show(key, count)
	announce(key, count)
	return count
end

-- Looks for owners here that have not been counted yet.
local function sweep()
	for _, player in Players:GetPlayers() do
		for _, key in passes do
			if Shop.owns(player.UserId, key) and not counted[key][player.UserId] then
				task.spawn(record, player.UserId, key)
			end
		end
	end
end

local function poll()
	for _, key in passes do
		local ok, count = withRetry(function()
			return backend.count(key)
		end)
		if ok and typeof(count) == "number" then
			show(key, count)
		end
	end
end

-- A copy of each limited hat, built on an imaginary head whose crown is at the origin,
-- for the plaza's try-on: a client puts it on its own chef (see Controllers/TryOn).
local function samples()
	local folder = Instance.new("Folder")
	folder.Name = "HatSamples"
	for _, hat in Catalog.hats do
		if hat.limited then
			local model = Instance.new("Model")
			model.Name = hat.id
			local parts = Hats.build(model, CFrame.identity, hat.id, false)
			model.PrimaryPart = parts[1]
			model.Parent = folder
		end
	end
	folder.Parent = ReplicatedStorage
end

function Limited.init()
	samples()
	local ok, store = pcall(function()
		return DataStoreService:GetDataStore(STORE)
	end)
	if ok then
		backend = storeBackend(store)
	else
		warn(`[Limited] DataStores unavailable, limited sales are counted on this server only`)
	end

	local subscribed = pcall(function()
		MessagingService:SubscribeAsync(TOPIC, function(message: any)
			local data = if typeof(message) == "table" then message.Data else nil
			if typeof(data) ~= "table" then
				return
			end
			local key, count = data.k, data.c
			if typeof(key) == "string" and counted[key] and typeof(count) == "number" then
				if count == count and count >= 0 and count <= 1e6 then
					show(key, math.floor(count))
				end
			end
		end)
	end)
	if subscribed then
		announce = function(key: string, count: number)
			pcall(function()
				MessagingService:PublishAsync(TOPIC, { k = key, c = count })
			end)
		end
	end

	Shop.PassesChanged:Connect(sweep)
end

function Limited.start()
	-- In Studio without API access the first read fails: count in memory instead.
	local ok = pcall(function()
		return backend.count(passes[1] or "none")
	end)
	if not ok and RunService:IsStudio() then
		backend = memoryBackend()
	end
	while true do
		poll()
		sweep()
		task.wait(POLL)
	end
end

-- The count published for a limited pass, or nil before it is known.
function Limited.sold(key: string): number?
	local count = ReplicatedStorage:GetAttribute(attribute(key))
	return if typeof(count) == "number" then count else nil
end

-- For tests and tooling.
function Limited._debug()
	return {
		record = record,
		poll = poll,
		sweep = sweep,
		-- Counts in memory from now on (nothing stored is touched), starting from nothing.
		useMemory = function()
			backend = memoryBackend()
			for _, key in passes do
				counted[key] = {}
				ReplicatedStorage:SetAttribute(attribute(key), nil)
			end
		end,
	}
end

return Limited
