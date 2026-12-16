--!strict
-- Gameplay perks on the server: the spinner that hands them out, which ones a chef has
-- equipped, and what those do. (Players see "Perks"; the code says buffs, because
-- Systems/Perks is the hats and rewards.) The catalogue is Shared/Buffs.
--
-- Like the hats, all of it lives in the chef's wallet and every request is one operation
-- run against the STORED wallet inside a write (Shop/Ledger), so a double press, a
-- retried write or a second server cannot charge twice, hand out two perks for one spin
-- or fill a third slot. Clients only ever ask (`Spin`, `EquipPerk`). They are answered
-- with `Spun` (what the spin landed on) or `Notice` (code, text, coins), and read these
-- attributes on their Player:
--
--   PerksOwned  JSON list of the perk ids owned
--   PerksOn     JSON list of the perk ids equipped (at most Buffs.SLOTS)
--   SpinDay     UTC day number of the last free spin (0 = never)
--   PaidSpins   true once Roblox has said this player may be sold random items
--
-- The spin. Where it lands is drawn here, with the server's own Random, before the write;
-- the write then pays for it and adds the perk (or the refund for one already owned) in a
-- single step. A spin bought with coins is a paid random item, because coins can be
-- bought with Robux: the odds are published (Shared/Buffs.ODDS, shown in the window), and
-- a player Roblox's PolicyService says may not be sold random items - or whose policy
-- could not be read - is refused coin spins. The free daily spin is not a purchase and
-- stays open to everybody.
--
-- The effects. A chef's own perks (chop, wash, fire, walk, tips, coins) follow what they
-- have equipped; the party's (burn, patience, clock) are read by Systems/Round when a
-- round begins, best single value in the party. Equipping is only allowed in the plaza
-- and the kitchen lobby, and what a round uses is frozen while it is being played.

local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local PolicyService = game:GetService("PolicyService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Catalog = require(Shared.Buffs)
local Config = require(Shared.Config)
local Net = require(Shared.Net)
local Rewards = require(Shared.Perks)
local Types = require(Shared.Types)

local Server = script.Parent.Parent
local Ledger = require(Server.Shop.Ledger)
local Chefs = require(script.Parent.Chefs)
local Kitchen = require(script.Parent.Kitchen)
local Wallet = require(script.Parent.Wallet)

local Buffs = {}

local POLICY_TRIES = 3 -- times Roblox is asked about one player before giving up
local POLICY_RETRY = 8 -- seconds between those

type Chef = {
	userId: number,
	holder: Instance, -- the Player (a stand-in in tests): carries the replicated attributes
	busy: boolean, -- a request of theirs is being written
	applied: { string }, -- the equipped perks in effect (frozen while a round is played)
	paidSpins: boolean, -- Roblox said this player may be sold random items
}

local chefs: { [number]: Chef } = {}
local phase: Types.Phase = "lobby" -- Systems/Round says when it changes

-- Which UTC day it is. The server's clock decides; a client's never does.
local today = function(): number
	return Rewards.dayOf(os.time())
end

-- Where a spin lands. The server's own generator: nothing a client sends goes into it.
local rng = Random.new()
local draw = function(): Catalog.Buff
	return Catalog.pick(rng:NextNumber(), rng:NextNumber())
end

-- May this player NOT be sold random items? Asks Roblox; errors when it does not answer
-- (which is treated as "may not"). Stand-ins in a test session are nobody's customer.
local restricted = function(holder: Instance): boolean
	if holder:IsA("Player") then
		local info = PolicyService:GetPolicyInfoForPlayerAsync(holder) :: any
		if typeof(info) ~= "table" or typeof(info.ArePaidRandomItemsRestricted) ~= "boolean" then
			error("no policy")
		end
		return info.ArePaidRandomItemsRestricted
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

-- Effects ------------------------------------------------------------------------------

local function setWalk(chef: Chef)
	local holder = chef.holder
	if holder:IsA("Player") then
		local character = holder.Character
		local humanoid = character and character:FindFirstChildOfClass("Humanoid")
		if humanoid then
			-- a chef waiting on a plaza table is rooted there (see Hub)
			humanoid.WalkSpeed = if holder:GetAttribute("QueueHeld")
				then 0
				else Config.WALK_SPEED * Catalog.mine(chef.applied).walk
		end
	end
end

-- Puts what the chef has equipped into effect - unless a round is being played, which
-- keeps the perks it started with (an equip that was still being written when the round
-- began counts from the next one).
local function sync(chef: Chef)
	if phase == "playing" then
		return
	end
	local wallet = Wallet.peek(chef.userId)
	local equipped = Catalog.clean(if wallet then wallet.equipped else nil)
	if table.concat(equipped, ",") == table.concat(chef.applied, ",") then
		return
	end
	chef.applied = equipped
	local mine = Catalog.mine(equipped)
	if mine.chop ~= 1 or mine.wash ~= 1 or mine.douse ~= 1 then
		Kitchen.setChefRates(
			chef.userId,
			{ chop = mine.chop, wash = mine.wash, douse = mine.douse }
		)
	else
		Kitchen.setChefRates(chef.userId, nil)
	end
	setWalk(chef)
end

local function publish(chef: Chef)
	local wallet = Wallet.peek(chef.userId)
	if not wallet then
		return
	end
	local holder = chef.holder
	holder:SetAttribute("PerksOwned", HttpService:JSONEncode(wallet.buffs))
	holder:SetAttribute("PerksOn", HttpService:JSONEncode(wallet.equipped))
	holder:SetAttribute("SpinDay", wallet.spinDay)
	holder:SetAttribute("PaidSpins", chef.paidSpins)
	sync(chef)
end

-- The equipped perks in effect for a chef (none for somebody who is not here).
function Buffs.loadout(userId: number): { string }
	local chef = chefs[userId]
	return if chef then table.clone(chef.applied) else {}
end

-- What the perks of these chefs do for the round they share: the best single value of
-- each kind (see Shared/Buffs.party).
function Buffs.party(userIds: { number }): Catalog.Party
	local loadouts: { { string } } = {}
	for _, userId in userIds do
		local chef = chefs[userId]
		if chef then
			table.insert(loadouts, chef.applied)
		end
	end
	return Catalog.party(loadouts)
end

-- What the tip on a dish this chef serves is multiplied by.
function Buffs.tip(userId: number): number
	local chef = chefs[userId]
	return if chef then Catalog.mine(chef.applied).tip else 1
end

-- A chef has just been paid `coins` for a round: adds what their perks put on top, and
-- shows the total on the results card. Returns the extra coins.
function Buffs.bonus(userId: number, coins: number): number
	local chef = chefs[userId]
	if not chef or coins ~= coins or coins <= 0 then
		return 0
	end
	local extra = math.floor(coins * (Catalog.mine(chef.applied).coins - 1) + 0.5)
	if extra <= 0 then
		return 0
	end
	Wallet.earn(userId, extra)
	chef.holder:SetAttribute("Earned", coins + extra)
	return extra
end

-- The round moved on (Systems/Round). Perks can be changed in "hub" and "lobby"; what is
-- in effect is frozen while the phase is "playing".
function Buffs.setPhase(nextPhase: Types.Phase)
	phase = nextPhase
	for _, chef in chefs do
		sync(chef)
	end
end

-- Requests -----------------------------------------------------------------------------
-- Each returns the notice code it answered with ("" when it answered nothing), or
-- "perk_spun" for a spin that happened.

-- Runs one wallet operation for a chef, one at a time per chef. Returns whether it was
-- written and what it answered; (false, nil) also when the chef has left meanwhile.
local function run(chef: Chef, apply: (wallet: Ledger.Wallet) -> any): (boolean, any)
	chef.busy = true
	local ok, result = Wallet.transact(chef.userId, apply)
	chef.busy = false
	if chefs[chef.userId] ~= chef then
		return false, nil
	end
	return ok, result
end

-- Does this wallet hold every perk in the catalogue?
local function ownsAll(wallet: Ledger.Wallet): boolean
	for _, buff in Catalog.list do
		if not Ledger.ownsBuff(wallet, buff.id) then
			return false
		end
	end
	return true
end

-- One spin: `free` true uses today's free spin, "bought" one of the spins bought with
-- Robux, false costs coins. Bought spins were paid for, so like coin spins they are a
-- paid random item and need Roblox's say-so (`paidSpins`).
local function spin(userId: number, free: unknown): string
	local chef = chefs[userId]
	if not chef or chef.busy or (typeof(free) ~= "boolean" and free ~= "bought") then
		return ""
	end
	local useFree = free == true
	local bought = free == "bought"
	if not useFree and not chef.paidSpins then
		return notice(chef, "perk_spin_blocked")
	end
	local day = today() -- read once, out here: the write may run its operation twice
	-- (what this server last saw is only a shortcut: the write below decides)
	local seen = Wallet.peek(userId)
	if seen and Wallet.loaded(userId) then
		if useFree and not Ledger.freeSpin(seen, day) then
			return notice(chef, "perk_spin_wait")
		elseif not useFree and ownsAll(seen) then
			return notice(chef, "perk_spin_all")
		elseif bought and Ledger.count(seen, Ledger.SPIN_CREDIT) < 1 then
			return notice(chef, "perk_spin_failed")
		elseif not useFree and not bought and Wallet.coins(userId) < Catalog.SPIN_COST then
			return notice(chef, "perk_spin_poor")
		end
	end
	-- drawn once, out here, for the same reason as the day: every attempt at the write
	-- must land on the same perk
	local landed = draw()
	local ok, result = run(chef, function(wallet)
		return Ledger.spin(wallet, landed.id, if useFree then day else nil, bought)
	end)
	if not ok then
		return notice(chef, "perk_spin_failed")
	end
	if typeof(result) ~= "table" then
		return notice(
			chef,
			if result == "wait"
				then "perk_spin_wait"
				elseif result == "poor" then "perk_spin_poor"
				else "perk_spin_failed"
		)
	end
	local answer = result :: { any }
	local duplicate = answer[2] == true
	local refund = if typeof(answer[3]) == "number" then answer[3] else 0
	local holder = chef.holder
	if holder:IsA("Player") then
		Net.send(holder, "Spun", landed.id, duplicate, refund, useFree)
	end
	return "perk_spun"
end

-- Switches one owned perk on or off. Only between rounds.
local function equip(userId: number, buffId: unknown, on: unknown): string
	local chef = chefs[userId]
	if
		not chef
		or chef.busy
		or typeof(buffId) ~= "string"
		or #(buffId :: string) > 32
		or typeof(on) ~= "boolean"
	then
		return ""
	end
	local buff = Catalog.get(buffId :: string)
	if not buff then
		return ""
	end
	if phase ~= "hub" and phase ~= "lobby" then
		return notice(chef, "perk_equip_locked")
	end
	local wanted = on == true
	local seen = Wallet.peek(userId)
	if seen and Wallet.loaded(userId) then
		local isOn = table.find(seen.equipped, buff.id) ~= nil
		if not Ledger.ownsBuff(seen, buff.id) or isOn == wanted then
			return "" -- not theirs, or that way already: nothing to write
		elseif wanted and #seen.equipped >= Catalog.SLOTS then
			return notice(chef, "perk_equip_full")
		end
	end
	local ok, result = run(chef, function(wallet)
		return Ledger.equipBuff(wallet, buff.id, wanted)
	end)
	if not ok then
		return notice(chef, "perk_equip_failed")
	end
	if result == "ok" then
		return notice(chef, if wanted then "perk_equip_on" else "perk_equip_off")
	elseif result == "full" then
		return notice(chef, "perk_equip_full")
	end
	return ""
end

-- Lifecycle ----------------------------------------------------------------------------

-- Asks Roblox, a few times if it has to, whether this player may be sold random items.
-- Until it says they may, they may not.
local function checkPolicy(chef: Chef)
	for attempt = 1, POLICY_TRIES do
		local ok, isRestricted = pcall(restricted, chef.holder)
		if chefs[chef.userId] ~= chef then
			return
		end
		if ok then
			chef.paidSpins = isRestricted == false
			publish(chef)
			return
		end
		warn(`[Buffs] policy check for {chef.userId} failed ({attempt}): {isRestricted}`)
		if attempt < POLICY_TRIES then
			task.wait(POLICY_RETRY)
			if chefs[chef.userId] ~= chef then
				return
			end
		end
	end
end

local function join(userId: number, holder: Instance)
	if chefs[userId] then
		return
	end
	local chef: Chef = {
		userId = userId,
		holder = holder,
		busy = false,
		applied = {},
		paidSpins = false,
	}
	chefs[userId] = chef
	holder:SetAttribute("PaidSpins", false)
	holder:GetAttributeChangedSignal("QueueHeld"):Connect(function()
		setWalk(chef)
	end)
	publish(chef)
	task.spawn(checkPolicy, chef)
end

local function leave(userId: number)
	if chefs[userId] then
		chefs[userId] = nil
		Kitchen.setChefRates(userId, nil)
	end
end

function Buffs.init()
	Wallet.Changed:Connect(function(userId)
		local chef = chefs[userId]
		if chef then
			publish(chef)
		end
	end)
	Players.PlayerAdded:Connect(function(player)
		join(player.UserId, player)
	end)
	Players.PlayerRemoving:Connect(function(player)
		leave(player.UserId)
	end)
	-- a new body starts at the normal walking speed
	Chefs.CharacterReady:Connect(function(player)
		local chef = chefs[player.UserId]
		if chef then
			setWalk(chef)
		end
	end)

	-- Each is a DataStore write, so the limits are tight.
	Net.handle("Spin", 1, 2, function(player, free)
		spin(player.UserId, free)
	end)
	Net.handle("EquipPerk", 2, 4, function(player, buffId, on)
		equip(player.UserId, buffId, on)
	end)
end

function Buffs.start()
	for _, player in Players:GetPlayers() do
		join(player.UserId, player)
	end
end

-- For tests and tooling.
function Buffs._debug()
	return {
		join = join,
		leave = leave,
		spin = spin,
		equip = equip,
		-- Pretends it is this UTC day (nil puts the real clock back).
		setDay = function(day: number?)
			if day then
				local fixed: number = day
				today = function(): number
					return fixed
				end
			else
				today = function(): number
					return Rewards.dayOf(os.time())
				end
			end
		end,
		-- Makes every spin land on this perk (nil puts the real draw back).
		forceSpin = function(buffId: string?)
			local forced = if buffId then Catalog.get(buffId) else nil
			if forced then
				local fixed: Catalog.Buff = forced
				draw = function(): Catalog.Buff
					return fixed
				end
			else
				draw = function(): Catalog.Buff
					return Catalog.pick(rng:NextNumber(), rng:NextNumber())
				end
			end
		end,
		-- One real draw, as a spin would make it.
		draw = function(): string
			return Catalog.pick(rng:NextNumber(), rng:NextNumber()).id
		end,
		-- Puts a perk straight into a chef's wallet, without a spin. Yields.
		grant = function(userId: number, buffId: string): boolean
			local ok, added = Wallet.transact(userId, function(wallet)
				if Ledger.ownsBuff(wallet, buffId) or #wallet.buffs >= Ledger.MAX_BUFFS then
					return false
				end
				table.insert(wallet.buffs, buffId)
				return true
			end)
			return ok and added == true
		end,
		-- Says whether a chef may buy spins with coins, as Roblox's policy answer would.
		setPaidSpins = function(userId: number, allowed: boolean)
			local chef = chefs[userId]
			if chef then
				chef.paidSpins = allowed
				publish(chef)
			end
		end,
		-- Stands in for Roblox's policy answer for chefs who join from now on: returns
		-- whether paid random items are restricted; a check that errors is Roblox not
		-- answering.
		setPolicy = function(check: (holder: Instance) -> boolean)
			restricted = check
		end,
		phase = function(): Types.Phase
			return phase
		end,
	}
end

return Buffs
