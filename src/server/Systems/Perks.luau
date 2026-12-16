--!strict
-- Hats, the daily reward and the one-time rewards (tutorial, group), on the server.
--
-- All of it lives in the chef's wallet (Systems/Wallet): every request below is one
-- operation run against the STORED wallet inside a write (Shop/Ledger), so two servers,
-- a double click or a retried write cannot pay twice or sell a hat for nothing. Clients
-- only ever ask; what they are told back is the `Notice` remote (code, text, coins) and
-- the attributes published on their Player:
--
--   Hats         JSON list of hat ids owned (the default toque is everybody's)
--   Hat          id of the hat being worn (Systems/Chefs builds it)
--   DailyDay     UTC day number of the last daily reward claimed (0 = never)
--   DailyStreak  how many days in a row that claim made
--   Flags        JSON map of one-time things done ("tutorial", "tutorial_paid", "group")
--
-- The group reward: the client asks (VerifyGroup), the server asks Roblox whether that
-- chef is in the group NOW, and pays once. Nothing the client says is believed, and
-- nothing here can tell whether somebody liked the game - no API says - so that is only
-- ever asked for, never checked.

local GroupService = game:GetService("GroupService")
local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Catalog = require(Shared.Perks)
local Net = require(Shared.Net)

local Server = script.Parent.Parent
local Ledger = require(Server.Shop.Ledger)
local Analytics = require(script.Parent.Analytics)
local Chefs = require(script.Parent.Chefs)
local Shop = require(script.Parent.Shop)
local Wallet = require(script.Parent.Wallet)

local Perks = {}

local VERIFY_COOLDOWN = 5 -- seconds between one chef's group checks

type Chef = {
	userId: number,
	holder: Instance, -- the Player (a stand-in in tests): carries the replicated attributes
	busy: boolean, -- a request of theirs is being written
	verifiedAt: number, -- os.clock() of their last group check
	hat: string, -- the hat last published, to know when to dress them again
}

local chefs: { [number]: Chef } = {}

-- Which UTC day it is. The server's clock decides; a client's never does.
local today = function(): number
	return Catalog.dayOf(os.time())
end

-- Is this user in the group right now? Asks Roblox; errors when Roblox does not answer.
--
-- Player:IsInGroupAsync (and the deprecated IsInGroup) answer from a cache the server
-- keeps per player for as long as they stay, so somebody who joins the group while they
-- are here would go on being told "no". GroupService:GetGroupsAsync is a fresh request
-- every time, which is what a Verify button needs.
local member = function(userId: number): boolean
	local groups = GroupService:GetGroupsAsync(userId)
	if typeof(groups) ~= "table" then
		error("no group list")
	end
	for _, group in groups :: { any } do
		if typeof(group) == "table" and group.Id == Catalog.GROUP_ID then
			return true
		end
	end
	return false
end

-- Tells a chef how a request went. Returns the code, which is what tests look at.
local function notice(chef: Chef, code: string, coins: number?): string
	local holder = chef.holder
	if holder:IsA("Player") then
		Net.send(holder, "Notice", code, Catalog.NOTICES[code] or "", coins or 0)
	end
	return code
end

local function publish(chef: Chef)
	local wallet = Wallet.peek(chef.userId)
	if not wallet then
		return
	end
	local holder = chef.holder
	holder:SetAttribute("Hats", HttpService:JSONEncode(wallet.hats))
	holder:SetAttribute("DailyDay", wallet.daily.day)
	holder:SetAttribute("DailyStreak", wallet.daily.streak)
	holder:SetAttribute("Flags", HttpService:JSONEncode(wallet.flags))
	holder:SetAttribute("Hat", wallet.hat)
	if chef.hat ~= wallet.hat then
		chef.hat = wallet.hat
		if holder:IsA("Player") then
			Chefs.redress(holder)
		end
	end
end

-- Runs one wallet operation for a chef, one at a time per chef. Returns whether it was
-- written and what it answered; (false, nil) also when the chef is busy or has left.
local function run(chef: Chef, apply: (wallet: Ledger.Wallet) -> any): (boolean, any)
	if chef.busy then
		return false, nil
	end
	chef.busy = true
	local ok, result = Wallet.transact(chef.userId, apply)
	chef.busy = false
	if chefs[chef.userId] ~= chef then
		return false, nil
	end
	return ok, result
end

-- Requests --------------------------------------------------------------------------
-- Each returns the notice code it answered with ("" when it answered nothing).

-- Buys a hat with coins and puts it on.
local function buyHat(userId: number, hatId: unknown): string
	local chef = chefs[userId]
	if not chef or chef.busy or typeof(hatId) ~= "string" or #(hatId :: string) > 32 then
		return ""
	end
	local hat = Catalog.hat(hatId :: string)
	if not hat or not Catalog.forCoins(hat) then
		return ""
	end
	-- (what this server last saw is only a shortcut: the write below decides)
	local seen = Wallet.peek(userId)
	if seen and Wallet.loaded(userId) then
		if Ledger.ownsHat(seen, hat.id) then
			return notice(chef, "perk_hat_owned")
		elseif Wallet.coins(userId) < hat.price then
			return notice(chef, "perk_poor")
		end
	end
	local ok, result = run(chef, function(wallet)
		local bought = Ledger.buyHat(wallet, hat)
		if bought == "ok" then
			Ledger.wearHat(wallet, hat.id)
		end
		return bought
	end)
	if not ok then
		return notice(chef, "perk_failed")
	end
	return notice(
		chef,
		if result == "ok"
			then "perk_hat_bought"
			elseif result == "owned" then "perk_hat_owned"
			else "perk_poor"
	)
end

-- Puts on a hat the chef owns.
local function wearHat(userId: number, hatId: unknown): string
	local chef = chefs[userId]
	if not chef or chef.busy or typeof(hatId) ~= "string" or #(hatId :: string) > 32 then
		return ""
	end
	local hat = Catalog.hat(hatId :: string)
	if not hat then
		return ""
	end
	local seen = Wallet.peek(userId)
	if seen and Wallet.loaded(userId) then
		if not Ledger.ownsHat(seen, hat.id) or seen.hat == hat.id then
			return "" -- not theirs, or on already: nothing to write
		end
	end
	local ok, worn = run(chef, function(wallet)
		return Ledger.wearHat(wallet, hat.id)
	end)
	if not ok then
		return notice(chef, "perk_failed")
	end
	return if worn then notice(chef, "perk_hat_worn") else ""
end

-- Claims today's daily reward.
local function claimDaily(userId: number): string
	local chef = chefs[userId]
	if not chef or chef.busy then
		return ""
	end
	local day = today() -- read once, out here: the write may run its operation twice
	local seen = Wallet.peek(userId)
	if seen and Wallet.loaded(userId) and not Ledger.dailyOffer(seen, day) then
		return notice(chef, "perk_daily_wait")
	end
	local ok, reward = run(chef, function(wallet)
		return Ledger.claimDaily(wallet, day)
	end)
	if not ok then
		return notice(chef, "perk_failed")
	end
	if typeof(reward) == "number" then
		return notice(chef, "perk_daily", reward)
	end
	return notice(chef, "perk_daily_wait")
end

-- Checks with Roblox that the chef is in the group, and pays the group reward once.
local function verifyGroup(userId: number): string
	local chef = chefs[userId]
	if not chef or chef.busy then
		return ""
	end
	local seen = Wallet.peek(userId)
	if seen and Ledger.flag(seen, Catalog.FLAG_GROUP) then
		return notice(chef, "perk_group_claimed")
	end
	local now = os.clock()
	if now - chef.verifiedAt < VERIFY_COOLDOWN then
		return ""
	end
	chef.verifiedAt = now
	chef.busy = true
	local answered, isMember = pcall(member, userId)
	chef.busy = false
	if chefs[userId] ~= chef then
		return ""
	end
	if not answered then
		warn(`[Perks] group check for {userId} failed: {isMember}`)
		return notice(chef, "perk_group_error")
	end
	if isMember ~= true then
		return notice(chef, "perk_group_no")
	end
	local ok, paid = run(chef, function(wallet)
		return Ledger.claimOnce(wallet, Catalog.FLAG_GROUP, Catalog.GROUP_REWARD)
	end)
	if not ok then
		return notice(chef, "perk_failed")
	end
	if paid then
		return notice(chef, "perk_group_ok", Catalog.GROUP_REWARD)
	end
	return notice(chef, "perk_group_claimed")
end

-- The tutorial offer was answered: skipped (`finished` false) or read to the end. Either
-- way it is not offered again; reading to the end pays, the first time only (so a chef
-- who skipped can still earn it later from "How to play").
local function tutorialDone(userId: number, finished: unknown): string
	local chef = chefs[userId]
	if not chef or chef.busy or typeof(finished) ~= "boolean" then
		return ""
	end
	Analytics.onboard(userId, "tutorial")
	local seen = Wallet.peek(userId)
	if seen and Wallet.loaded(userId) then
		local offered = Ledger.flag(seen, Catalog.FLAG_TUTORIAL)
		local paid = Ledger.flag(seen, Catalog.FLAG_TUTORIAL_PAID)
		if offered and (paid or finished ~= true) then
			return "" -- nothing new to remember
		end
	end
	local ok, paid = run(chef, function(wallet)
		Ledger.setFlag(wallet, Catalog.FLAG_TUTORIAL)
		if finished == true then
			return Ledger.claimOnce(wallet, Catalog.FLAG_TUTORIAL_PAID, Catalog.TUTORIAL_REWARD)
		end
		return false
	end)
	if ok and paid == true then
		return notice(chef, "perk_tutorial", Catalog.TUTORIAL_REWARD)
	end
	return ""
end

-- Hats that come with a game pass go into the wallet of whoever has the pass, once, and
-- straight onto their head. (Kept in the wallet like any other hat: the pass is only
-- asked about to hand it over.)
local function grantPassHats(chef: Chef)
	if chef.busy or not Wallet.loaded(chef.userId) then
		return
	end
	local seen = Wallet.peek(chef.userId)
	if not seen then
		return
	end
	for _, hat in Catalog.hats do
		local pass = hat.pass
		if pass and Shop.owns(chef.userId, pass) and not Ledger.ownsHat(seen, hat.id) then
			local ok, added = run(chef, function(wallet)
				return Ledger.grantHat(wallet, hat)
			end)
			if ok and added == true then
				notice(chef, "perk_hat_pass")
			elseif not ok and chefs[chef.userId] == chef then
				-- a write that failed is tried again a little later
				task.delay(10, function()
					if chefs[chef.userId] == chef then
						grantPassHats(chef)
					end
				end)
			end
			return
		end
	end
end

-- Lifecycle --------------------------------------------------------------------------

local function join(userId: number, holder: Instance)
	if chefs[userId] then
		return
	end
	local chef: Chef = {
		userId = userId,
		holder = holder,
		busy = false,
		verifiedAt = -VERIFY_COOLDOWN,
		hat = Catalog.DEFAULT_HAT,
	}
	chefs[userId] = chef
	publish(chef)
end

local function leave(userId: number)
	chefs[userId] = nil
end

function Perks.init()
	Wallet.Changed:Connect(function(userId)
		local chef = chefs[userId]
		if chef then
			publish(chef)
			task.spawn(grantPassHats, chef)
		end
	end)
	Shop.PassesChanged:Connect(function()
		for _, chef in chefs do
			task.spawn(grantPassHats, chef)
		end
	end)
	Players.PlayerAdded:Connect(function(player)
		join(player.UserId, player)
	end)
	Players.PlayerRemoving:Connect(function(player)
		leave(player.UserId)
	end)

	-- Each is a DataStore write (or a web request), so the limits are tight.
	Net.handle("BuyHat", 1, 3, function(player, hatId)
		buyHat(player.UserId, hatId)
	end)
	Net.handle("WearHat", 2, 4, function(player, hatId)
		wearHat(player.UserId, hatId)
	end)
	Net.handle("ClaimDaily", 0.5, 2, function(player)
		claimDaily(player.UserId)
	end)
	Net.handle("VerifyGroup", 1 / VERIFY_COOLDOWN, 1, function(player)
		verifyGroup(player.UserId)
	end)
	Net.handle("TutorialDone", 0.5, 2, function(player, finished)
		tutorialDone(player.UserId, finished)
	end)
end

function Perks.start()
	for _, player in Players:GetPlayers() do
		join(player.UserId, player)
	end
end

-- For tests and tooling.
function Perks._debug()
	return {
		join = join,
		leave = leave,
		buyHat = buyHat,
		wearHat = wearHat,
		claimDaily = claimDaily,
		verifyGroup = verifyGroup,
		tutorialDone = tutorialDone,
		grantPassHats = function(userId: number)
			local chef = chefs[userId]
			if chef then
				grantPassHats(chef)
			end
		end,
		-- Pretends it is this UTC day (nil puts the real clock back).
		setDay = function(day: number?)
			today = if day
				then function(): number
					return day
				end
				else function(): number
					return Catalog.dayOf(os.time())
				end
		end,
		day = function(): number
			return today()
		end,
		-- Stands in for Roblox's group answer; a check that errors is Roblox not answering.
		setMembership = function(check: (userId: number) -> boolean)
			member = check
		end,
		-- Lets the next group check through without waiting out the cooldown.
		resetCooldown = function(userId: number)
			local chef = chefs[userId]
			if chef then
				chef.verifiedAt = -VERIFY_COOLDOWN
			end
		end,
	}
end

return Perks
