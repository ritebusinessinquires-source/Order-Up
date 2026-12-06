-- Engine check (python3 tools/oc.py run tests/engine/wallet_store.luau): the wallet
-- against the REAL DataStore. Every other test keeps wallets in memory; this one writes
-- one throwaway key (a user id no account can have), walks earn -> buy -> receipt ->
-- leave -> come straight back, reads the key directly to see what was really stored, and
-- removes it again. No Robux move: the receipt is a made-up one handed to the ledger.
local DataStoreService = game:GetService("DataStoreService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

local Shared = ReplicatedStorage.Shared
local Server = ServerScriptService.Server
local Config = require(Shared.Config)
local Store = require(Shared.Store)
local Ledger = require(Server.Shop.Ledger)
local Wallet = require(Server.Systems.Wallet)

local GHOST = -424242 -- real accounts have positive ids
local KEY = "w_" .. GHOST

local failures = {}
local out = { steps = {}, failures = failures }
local function check(label, ok, detail)
	if not ok then
		table.insert(failures, label .. (if detail ~= nil then ": " .. tostring(detail) else ""))
	end
end

local function waitFor(seconds, done, step)
	local waited = 0
	while waited < seconds do
		if done() then
			return true
		end
		waited += task.wait(step or 0.1)
	end
	return done()
end
local SLOW = 2 -- between direct reads of the key: a session's read budget is small

local okStore, store = pcall(function()
	return DataStoreService:GetDataStore(Config.DATASTORE)
end)
if not okStore then
	out.skipped = "no DataStore in this session: " .. tostring(store)
	return out
end
local okRead, before = pcall(function()
	return store:GetAsync(KEY)
end)
if not okRead then
	out.skipped = "DataStore calls are refused in this session: " .. tostring(before)
	return out
end
if before ~= nil then
	pcall(function()
		store:RemoveAsync(KEY) -- left over from a run that was cut short
	end)
	task.wait(7) -- the same key cannot be written again straight away
end

Wallet.init()
local bank = Wallet._debug()
local time = Store.boost("time")
local product
for _, item in Store.products do
	if item.key == "coins_100" then
		product = item
	end
end

local okRun, problem = pcall(function()
	-- arrive: nothing stored yet
	local holder = Instance.new("Folder")
	bank.open(GHOST, holder)
	check(
		"the wallet loads",
		waitFor(30, function()
			return Wallet.loaded(GHOST)
		end)
	)
	check("this session uses the real DataStore", not bank.isMemory())
	check("a new chef starts with nothing", Wallet.coins(GHOST) == 0, Wallet.coins(GHOST))
	table.insert(out.steps, "loaded")

	-- earn: shown at once, stored by one write
	Wallet.earn(GHOST, 130)
	check(
		"earnings show at once",
		holder:GetAttribute("Coins") == 130,
		holder:GetAttribute("Coins")
	)
	check(
		"earnings are stored",
		waitFor(30, function()
			local raw = store:GetAsync(KEY)
			return typeof(raw) == "table" and raw.coins == 130
		end, SLOW)
	)
	table.insert(out.steps, "earned")

	-- spend: checked against the stored balance, in the write
	local ok, bought = Wallet.transact(GHOST, function(wallet)
		return Ledger.buyBoost(wallet, time)
	end)
	check(
		"the boost purchase is written",
		ok and bought == true,
		tostring(ok) .. "/" .. tostring(bought)
	)
	check("coins after the boost", Wallet.coins(GHOST) == 130 - time.cost, Wallet.coins(GHOST))
	check("boost count", Wallet.count(GHOST, "time") == 1, Wallet.count(GHOST, "time"))
	local okPoor, boughtPoor = Wallet.transact(GHOST, function(wallet)
		return Ledger.buyBoost(wallet, time)
	end)
	check("a boost the chef cannot afford is refused", okPoor and boughtPoor == false)
	check(
		"a refused purchase costs nothing",
		Wallet.coins(GHOST) == 130 - time.cost,
		Wallet.coins(GHOST)
	)
	table.insert(out.steps, "spent")

	-- an answer that gets lost: the write is saved, Roblox reports an error, and the same
	-- write goes out again. The stored wallet has to recognise it, which also shows that
	-- the list of write ids survives being stored.
	bank.lostReply(1)
	local okUse, used = Wallet.transact(GHOST, function(wallet)
		return Ledger.useBoosts(wallet, { "time" })
	end)
	check(
		"a boost used under a lost answer is used once",
		okUse and typeof(used) == "table" and #used == 1 and used[1] == "time",
		tostring(okUse)
	)
	check("none left", Wallet.count(GHOST, "time") == 0, Wallet.count(GHOST, "time"))
	bank.lostReply(1)
	local okBack = Wallet.transact(GHOST, function(wallet)
		Ledger.refund(wallet, { "time" })
		return nil
	end)
	check("handed back under a lost answer", okBack)
	check("exactly one comes back", Wallet.count(GHOST, "time") == 1, Wallet.count(GHOST, "time"))
	table.insert(out.steps, "lost answers")

	-- a receipt: granted once however often it is delivered
	local function deliver()
		return Wallet.transact(GHOST, function(wallet)
			Ledger.grant(wallet, "test-receipt-1", product)
			return Ledger.hasReceipt(wallet, "test-receipt-1")
		end)
	end
	local okFirst, hasFirst = deliver()
	local okAgain, hasAgain = deliver()
	check("the receipt is recorded", okFirst and hasFirst == true)
	check("the repeat is acknowledged", okAgain and hasAgain == true)
	local expected = 130 - time.cost + product.coins
	check("coins were granted once", Wallet.coins(GHOST) == expected, Wallet.coins(GHOST))
	table.insert(out.steps, "receipt")

	-- leave with coins still being written, and come straight back. The write lands on
	-- its own; the wallet read on arrival may be the old one, and catches up by itself.
	Wallet.earn(GHOST, 7)
	task.spawn(bank.close, GHOST)
	local again = Instance.new("Folder")
	bank.open(GHOST, again)
	check(
		"the wallet loads again",
		waitFor(30, function()
			return Wallet.loaded(GHOST)
		end)
	)
	out.onReturn = Wallet.coins(GHOST)
	check(
		"the last coins are stored",
		waitFor(30, function()
			local raw = store:GetAsync(KEY)
			return typeof(raw) == "table" and raw.coins == expected + 7
		end, SLOW)
	)
	check(
		"the wallet catches up with what is stored",
		waitFor(40, function()
			return Wallet.coins(GHOST) == expected + 7
		end),
		Wallet.coins(GHOST)
	)
	check(
		"the coins attribute",
		again:GetAttribute("Coins") == expected + 7,
		again:GetAttribute("Coins")
	)
	check("the boost is still there", Wallet.count(GHOST, "time") == 1)
	table.insert(out.steps, "returned")

	-- the key itself
	local raw = store:GetAsync(KEY)
	out.stored = raw
	check("stored as a table", typeof(raw) == "table")
	if typeof(raw) == "table" then
		check("stored coins", raw.coins == expected + 7, raw.coins)
		check("stored boosts", typeof(raw.boosts) == "table" and raw.boosts.time == 1)
		check(
			"stored receipt",
			typeof(raw.receipts) == "table" and table.find(raw.receipts, "test-receipt-1") ~= nil
		)
	end

	-- a write for somebody who is not here (a receipt that arrives after they left)
	bank.close(GHOST)
	local okAway, hasAway = Wallet.transact(GHOST, function(wallet)
		Ledger.grant(wallet, "test-receipt-2", product)
		return Ledger.hasReceipt(wallet, "test-receipt-2")
	end)
	check("a receipt for an absent chef is written", okAway and hasAway == true)
	local final = store:GetAsync(KEY)
	check(
		"the absent chef's coins",
		typeof(final) == "table" and final.coins == expected + 7 + product.coins,
		typeof(final) == "table" and final.coins
	)
	table.insert(out.steps, "absent")
end)
check("the test ran to the end", okRun, problem)

-- leave nothing behind
local removed = false
for _ = 1, 4 do
	removed = pcall(function()
		store:RemoveAsync(KEY)
	end)
	if removed then
		break
	end
	task.wait(4)
end
check("the throwaway key was removed", removed)
local okGone, leftover = pcall(function()
	return store:GetAsync(KEY)
end)
check("nothing is left stored", okGone and leftover == nil)

return out
