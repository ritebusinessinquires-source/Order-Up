--!strict
-- The rules of a chef's wallet: coins, boosts and the receipts of Robux purchases already
-- granted. Pure logic on plain tables, so tests can run it as often, and in whatever
-- order, a pair of servers might.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared.Config)
local Store = require(Shared.Store)

local Ledger = {}

Ledger.VERSION = 1
Ledger.MAX_COINS = 10000000
Ledger.MAX_BOOSTS = 9999
Ledger.MAX_RECEIPTS = 100 -- purchase ids remembered per chef, newest kept
Ledger.MAX_WRITES = 6 -- ids of the latest writes remembered per chef, newest kept

export type Wallet = {
	coins: number,
	boosts: { [string]: number },
	receipts: { string }, -- PurchaseIds already granted, oldest first
}

-- One change to make to a stored wallet. `apply` is handed the wallet as it is stored
-- (plus anything earned since) and reports what it did through its return value.
export type Op = { apply: (wallet: Wallet) -> any, result: any }

local function whole(value: unknown, max: number): number
	if typeof(value) ~= "number" or value ~= value then
		return 0
	end
	return math.clamp(math.floor(value), 0, max)
end

function Ledger.new(): Wallet
	return { coins = 0, boosts = {}, receipts = {} }
end

-- A well-formed wallet from whatever is stored (nothing at all, for a new chef).
function Ledger.read(stored: unknown): Wallet
	local wallet = Ledger.new()
	if typeof(stored) ~= "table" then
		return wallet
	end
	local doc = stored :: { [string]: unknown }
	wallet.coins = whole(doc.coins, Ledger.MAX_COINS)
	if typeof(doc.boosts) == "table" then
		for id, count in doc.boosts :: { [unknown]: unknown } do
			-- boosts this build does not know are kept: a newer server may have sold them
			if typeof(id) == "string" and #id <= 32 then
				local have = whole(count, Ledger.MAX_BOOSTS)
				if have > 0 then
					wallet.boosts[id] = have
				end
			end
		end
	end
	if typeof(doc.receipts) == "table" then
		for _, id in doc.receipts :: { unknown } do
			if typeof(id) == "string" then
				table.insert(wallet.receipts, id)
			end
		end
		while #wallet.receipts > Ledger.MAX_RECEIPTS do
			table.remove(wallet.receipts, 1)
		end
	end
	return wallet
end

-- The stored form of a wallet. Fields of `stored` this build does not know are kept.
function Ledger.write(wallet: Wallet, stored: unknown): { [string]: any }
	local doc: { [string]: any } = {}
	if typeof(stored) == "table" then
		for key, value in stored :: { [unknown]: unknown } do
			if typeof(key) == "string" then
				doc[key] = value
			end
		end
	end
	-- never stamped back down: an older server may be writing a newer build's wallet
	local version = if typeof(doc.version) == "number" and doc.version == doc.version
		then doc.version
		else 0
	doc.version = math.max(version, Ledger.VERSION)
	doc.coins = wallet.coins
	doc.boosts = table.clone(wallet.boosts)
	doc.receipts = table.clone(wallet.receipts)
	return doc
end

function Ledger.earn(wallet: Wallet, coins: number)
	wallet.coins = math.min(Ledger.MAX_COINS, wallet.coins + whole(coins, Ledger.MAX_COINS))
end

local function addBoost(wallet: Wallet, id: string, count: number)
	wallet.boosts[id] = math.min(Ledger.MAX_BOOSTS, (wallet.boosts[id] or 0) + count)
end

function Ledger.count(wallet: Wallet, boostId: string): number
	return wallet.boosts[boostId] or 0
end

function Ledger.hasReceipt(wallet: Wallet, purchaseId: string): boolean
	return table.find(wallet.receipts, purchaseId) ~= nil
end

-- Grants a Robux purchase, once. Returns false if this very purchase was granted before
-- (Roblox delivers a receipt again whenever it is not sure the last answer arrived).
function Ledger.grant(wallet: Wallet, purchaseId: string, product: Store.Product): boolean
	if Ledger.hasReceipt(wallet, purchaseId) then
		return false
	end
	Ledger.earn(wallet, product.coins)
	for id, count in product.boosts do
		addBoost(wallet, id, count)
	end
	table.insert(wallet.receipts, purchaseId)
	while #wallet.receipts > Ledger.MAX_RECEIPTS do
		table.remove(wallet.receipts, 1)
	end
	return true
end

-- Buys one boost with coins. Returns false (and changes nothing) if it cannot be paid for.
function Ledger.buyBoost(wallet: Wallet, boost: Store.Boost): boolean
	if wallet.coins < boost.cost or Ledger.count(wallet, boost.id) >= Ledger.MAX_BOOSTS then
		return false
	end
	wallet.coins -= boost.cost
	addBoost(wallet, boost.id, 1)
	return true
end

-- Uses up one of each boost named, wherever the wallet has one. Returns those it used.
function Ledger.useBoosts(wallet: Wallet, ids: { string }): { string }
	local used: { string } = {}
	for _, id in ids do
		local have = Ledger.count(wallet, id)
		if have > 0 and not table.find(used, id) then
			wallet.boosts[id] = if have > 1 then have - 1 else nil
			table.insert(used, id)
		end
	end
	return used
end

-- Hands boosts back (a round that never started).
function Ledger.refund(wallet: Wallet, ids: { string })
	for _, id in ids do
		addBoost(wallet, id, 1)
	end
end

type Written = { id: string, r: { any } }

-- The writes the stored wallet remembers: each one's id, and what its operations answered.
local function pastWrites(stored: unknown): { Written }
	local list: { Written } = {}
	if typeof(stored) ~= "table" then
		return list
	end
	local writes = (stored :: { [string]: unknown }).writes
	if typeof(writes) ~= "table" then
		return list
	end
	for _, entry in writes :: { unknown } do
		if typeof(entry) == "table" then
			local record = entry :: { [string]: unknown }
			if typeof(record.id) == "string" and typeof(record.r) == "table" then
				table.insert(list, { id = record.id :: string, r = record.r :: { any } })
			end
		end
	end
	return list
end

-- An operation's answer in a form that can be stored: a boolean, a number, a string, or a
-- list of those. Anything else is not remembered.
local function storable(result: unknown): any
	local kind = typeof(result)
	if kind == "boolean" or kind == "string" then
		return result
	elseif kind == "number" then
		return if result == result then result else nil
	elseif kind == "table" then
		local list: { any } = {}
		for index, value in result :: { unknown } do
			local inner = typeof(value)
			if
				typeof(index) ~= "number"
				or (inner ~= "boolean" and inner ~= "string" and inner ~= "number")
			then
				return nil
			end
			list[index] = value
		end
		return list
	end
	return nil
end

-- What one write does to the stored wallet: add the coins earned since the last write,
-- then run each operation against the result. This is the UpdateAsync transform, so it
-- may run more than once for one write and depends on nothing but its arguments.
--
-- `id` names the write. A wallet remembers the last few ids written to it, with what the
-- operations answered. Roblox can save a write and still report an error (the answer
-- gets lost on the way back); when the same write is then sent again, it is recognised,
-- nothing is applied a second time, and the operations get their first answers back.
function Ledger.commit(stored: unknown, earned: number, ops: { Op }, id: string?): { [string]: any }
	local writes = pastWrites(stored)
	if id ~= nil then
		for _, written in writes do
			if written.id == id then
				for index, op in ops do
					local kept = written.r[index]
					op.result = if typeof(kept) == "table" then kept.v else nil
				end
				return stored :: { [string]: any }
			end
		end
	end
	local wallet = Ledger.read(stored)
	Ledger.earn(wallet, earned)
	local results: { any } = {}
	for index, op in ops do
		op.result = op.apply(wallet)
		results[index] = { v = storable(op.result) }
	end
	local doc = Ledger.write(wallet, stored)
	if id ~= nil then
		table.insert(writes, { id = id, r = results })
		while #writes > Ledger.MAX_WRITES do
			table.remove(writes, 1)
		end
		doc.writes = writes
	end
	return doc
end

-- How a chef's passes multiply the coins they take home.
function Ledger.multiplier(passes: { [string]: boolean }): number
	local multiplier = 1
	if passes.vip then
		multiplier *= Config.VIP_COINS
	end
	if passes.double_coins then
		multiplier *= Config.DOUBLE_COINS
	end
	return multiplier
end

-- Coins a chef takes home from a round.
function Ledger.payout(score: number, stars: number, multiplier: number): number
	if score ~= score or stars ~= stars or multiplier ~= multiplier then
		return 0
	end
	local base = math.floor(math.max(0, score) / Config.COINS_SCORE_DIVISOR)
		+ Config.COINS_PER_STAR * math.clamp(math.floor(stars), 0, 3)
	return math.floor(base * math.clamp(multiplier, 1, 10) + 0.5)
end

return Ledger
