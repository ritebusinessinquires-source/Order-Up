-- Engine check (python3 tools/oc.py run tests/engine/perks.luau): hats, the daily reward,
-- the group reward and the tutorial flag, on the server. Boots the real systems in a
-- headless session with wallets held in memory and chefs standing in by id. The day is
-- injected (no waiting for midnight) and so is Roblox's answer about the group (a
-- headless session has no players to be in one). Nothing real is written.
local HttpService = game:GetService("HttpService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

local Shared = ReplicatedStorage.Shared
local Server = ServerScriptService.Server
local Catalog = require(Shared.Perks)
local Net = require(Shared.Net)
local Hats = require(Server.World.Hats)

local failures = {}
local function check(label, ok, detail)
	if not ok then
		table.insert(failures, label .. (if detail ~= nil then ": " .. tostring(detail) else ""))
	end
end

Net.setup()
local ORDER = { "Chefs", "Wallet", "Perks" }
local systems = {}
for _, name in ORDER do
	systems[name] = require(Server.Systems[name])
end
for _, name in ORDER do
	systems[name].init()
end
local Wallet = systems.Wallet
local bank, perks = Wallet._debug(), systems.Perks._debug()
bank.useMemory()
check("wallets are in memory for this test", bank.isMemory())
task.spawn(systems.Perks.start)

local out = { steps = {} }

local remotes = ReplicatedStorage:FindFirstChild("Remotes")
for _, name in { "BuyHat", "WearHat", "ClaimDaily", "VerifyGroup", "TutorialDone", "Notice" } do
	check(name .. " remote", remotes:FindFirstChild(name) ~= nil)
end

-- A chef, standing in for a Player: an id and something to carry the attributes.
local ME, OTHER = 31, 32
local function join(userId)
	local holder = Instance.new("Folder")
	holder.Name = "Chef" .. userId
	holder.Parent = ReplicatedStorage
	bank.open(userId, holder)
	perks.join(userId, holder)
	return holder
end
local me = join(ME)
task.wait(0.3)

local function hats(holder)
	return HttpService:JSONDecode(holder:GetAttribute("Hats"))
end
local function flags(holder)
	return HttpService:JSONDecode(holder:GetAttribute("Flags"))
end

-- 1. A new chef ---------------------------------------------------------------------------
do
	check("the wallet loaded", me:GetAttribute("WalletReady") == true)
	check("a new chef wears the toque", me:GetAttribute("Hat") == Catalog.DEFAULT_HAT)
	check("and owns no other hat", #hats(me) == 0)
	check("has claimed no daily reward", me:GetAttribute("DailyDay") == 0)
	check("has no streak", me:GetAttribute("DailyStreak") == 0)
	check("and no flags", next(flags(me)) == nil)
	table.insert(out.steps, "new chef ok")
end

-- 2. Hats -----------------------------------------------------------------------------------
do
	local beret, crown = Catalog.hat("beret"), Catalog.hat("crown")
	check("no coins: no hat", perks.buyHat(ME, "beret") == "perk_poor")
	check("nothing was sold", #hats(me) == 0 and bank.stored(ME).coins == 0)
	check("cannot wear a hat that is not owned", perks.wearHat(ME, "beret") == "")
	check("still in the toque", bank.stored(ME).hat == Catalog.DEFAULT_HAT)

	-- arguments a client could send
	for _, bad in { 5, true, "", "no-such-hat", string.rep("x", 200), Catalog.DEFAULT_HAT } do
		check("buying " .. tostring(bad) .. " is refused", perks.buyHat(ME, bad) == "")
	end
	check(
		"no hat id at all is refused",
		perks.buyHat(ME, nil) == "" and perks.wearHat(ME, nil) == ""
	)
	check("wearing an unknown hat is refused", perks.wearHat(ME, "no-such-hat") == "")
	check("a stranger is ignored", perks.buyHat(999, "beret") == "")

	Wallet.earn(ME, beret.price + 20)
	task.wait(0.2)
	check("bought", perks.buyHat(ME, "beret") == "perk_hat_bought")
	check("paid for in storage", bank.stored(ME).coins == 20, bank.stored(ME).coins)
	check("the coins on show followed", me:GetAttribute("Coins") == 20, me:GetAttribute("Coins"))
	check("the hat is in the list", table.find(hats(me), "beret") ~= nil)
	check("and on their head", me:GetAttribute("Hat") == "beret")
	check("stored as worn", bank.stored(ME).hat == "beret")
	check("not sold twice", perks.buyHat(ME, "beret") == "perk_hat_owned")
	check("nor charged twice", bank.stored(ME).coins == 20)
	check("the crown is out of reach", perks.buyHat(ME, "crown") == "perk_poor")
	check("and not owned", table.find(hats(me), "crown") == nil)

	check("back to the toque", perks.wearHat(ME, Catalog.DEFAULT_HAT) == "perk_hat_worn")
	check("the toque is on", me:GetAttribute("Hat") == Catalog.DEFAULT_HAT)
	check("the beret is still theirs", table.find(hats(me), "beret") ~= nil)
	check("wearing what is already on writes nothing", perks.wearHat(ME, Catalog.DEFAULT_HAT) == "")
	check("the beret again", perks.wearHat(ME, "beret") == "perk_hat_worn")
	check("it is on", me:GetAttribute("Hat") == "beret")

	-- an outage: nothing is sold, nothing is charged
	Wallet.earn(ME, crown.price)
	task.wait(0.2)
	local before = bank.stored(ME).coins
	bank.failWrites(3)
	check("a write that fails sells nothing", perks.buyHat(ME, "crown") == "perk_failed")
	check("and charges nothing", bank.stored(ME).coins == before, bank.stored(ME).coins)
	check("and the crown is not theirs", table.find(hats(me), "crown") == nil)
	check("it can be bought once the store is back", perks.buyHat(ME, "crown") == "perk_hat_bought")
	check("charged once", bank.stored(ME).coins == before - crown.price, bank.stored(ME).coins)
	check("two hats now", #hats(me) == 2, #hats(me))
	check("the crown is on", me:GetAttribute("Hat") == "crown")
	table.insert(out.steps, "hats ok")
end

-- 3. Every hat can be built, and the rarer it is the more it does -------------------------------
do
	local least = {
		Common = { emitters = 0, lights = 0, trails = 0 },
		Rare = { emitters = 1, lights = 0, trails = 0 },
		Epic = { emitters = 1, lights = 1, trails = 0 },
		Legendary = { emitters = 2, lights = 1, trails = 1 },
	}
	local most = {
		Common = { emitters = 0, lights = 0, trails = 0 },
		Rare = { emitters = 2, lights = 0, trails = 0 },
		Epic = { emitters = 2, lights = 1, trails = 1 },
		Legendary = { emitters = 12, lights = 1, trails = 1 },
	}
	out.hats = {}
	for _, hat in Catalog.hats do
		local model = Instance.new("Model")
		local parts = Hats.build(model, CFrame.new(0, 50, 0), hat.id, false)
		local count = { emitters = 0, lights = 0, trails = 0 }
		for _, item in model:GetDescendants() do
			if item:IsA("ParticleEmitter") then
				count.emitters += 1
				check(hat.id .. " emitter has a texture", item.Texture ~= "")
				check(hat.id .. " emitter is modest", item.Rate <= 30, item.Rate)
			elseif item:IsA("PointLight") then
				count.lights += 1
			elseif item:IsA("Trail") then
				count.trails += 1
				check(
					hat.id .. " trail is joined up",
					item.Attachment0 ~= nil and item.Attachment1 ~= nil
				)
			elseif item:IsA("BasePart") then
				check(hat.id .. " part cannot be bumped into", not item.CanCollide)
				check(hat.id .. " part weighs nothing", item.Massless)
				check(
					hat.id .. " part is near the head",
					(item.Position - Vector3.new(0, 50, 0)).Magnitude < 3,
					item.Name
				)
			end
		end
		check(hat.id .. " has a main part", parts[1] ~= nil and parts[1].Name == "ChefHat")
		check(hat.id .. " says which hat it is", parts[1]:GetAttribute("Hat") == hat.id)
		for kind, floor in least[hat.rarity] do
			check(
				`{hat.id} ({hat.rarity}) has at least {floor} {kind}`,
				count[kind] >= floor,
				count[kind]
			)
			check(
				`{hat.id} ({hat.rarity}) has at most {most[hat.rarity][kind]} {kind}`,
				count[kind] <= most[hat.rarity][kind],
				count[kind]
			)
		end
		out.hats[hat.id] = { parts = #parts, emitters = count.emitters, trails = count.trails }
		model:Destroy()
	end
	-- a VIP's plain toque is golden; an id nobody knows is the plain toque
	local model = Instance.new("Model")
	local gold = Hats.build(model, CFrame.new(), Catalog.DEFAULT_HAT, true)[1]
	local plain = Hats.build(model, CFrame.new(), "hat-from-the-future", false)[1]
	check("a VIP's toque is golden", gold.Color ~= plain.Color)
	check("an unknown hat is the toque", plain:GetAttribute("Hat") == Catalog.DEFAULT_HAT)
	model:Destroy()
	table.insert(out.steps, "hat models ok")
end

-- 4. The daily reward, across days ----------------------------------------------------------------
do
	local day = 20000
	perks.setDay(day)
	check("the day is the injected one", perks.day() == day)
	local before = bank.stored(ME).coins
	check("day one", perks.claimDaily(ME) == "perk_daily")
	check("paid", bank.stored(ME).coins == before + Catalog.DAILY[1], bank.stored(ME).coins)
	check("the day is published", me:GetAttribute("DailyDay") == day)
	check("and the streak", me:GetAttribute("DailyStreak") == 1)
	check("not twice in a day", perks.claimDaily(ME) == "perk_daily_wait")
	check("nothing more was paid", bank.stored(ME).coins == before + Catalog.DAILY[1])

	perks.setDay(day + 1)
	check("the next day", perks.claimDaily(ME) == "perk_daily")
	check("pays day two", bank.stored(ME).coins == before + Catalog.DAILY[1] + Catalog.DAILY[2])
	check("two in a row", me:GetAttribute("DailyStreak") == 2)

	-- the clock going backwards pays nothing
	perks.setDay(day)
	check("yesterday again", perks.claimDaily(ME) == "perk_daily_wait")

	-- a missed day starts the run again
	perks.setDay(day + 3)
	local held = bank.stored(ME).coins
	check("after a gap", perks.claimDaily(ME) == "perk_daily")
	check("it is day one again", bank.stored(ME).coins == held + Catalog.DAILY[1])
	check("streak of one", me:GetAttribute("DailyStreak") == 1)

	-- a whole week, then it loops
	for offset = 4, 9 do
		perks.setDay(day + offset)
		check("day " .. (offset - 2) .. " of the run", perks.claimDaily(ME) == "perk_daily")
	end
	check("seven in a row", me:GetAttribute("DailyStreak") == 7, me:GetAttribute("DailyStreak"))
	held = bank.stored(ME).coins
	perks.setDay(day + 10)
	check("the eighth day", perks.claimDaily(ME) == "perk_daily")
	check("pays day one's reward", bank.stored(ME).coins == held + Catalog.DAILY[1])
	check("and the streak keeps counting", me:GetAttribute("DailyStreak") == 8)

	-- an outage: not paid, not marked as claimed
	perks.setDay(day + 11)
	held = bank.stored(ME).coins
	bank.failWrites(3)
	check("a claim that cannot be written", perks.claimDaily(ME) == "perk_failed")
	check("pays nothing", bank.stored(ME).coins == held)
	check("and can be made again", perks.claimDaily(ME) == "perk_daily")
	check("once", perks.claimDaily(ME) == "perk_daily_wait")

	-- another server (a second chef record on the same stored wallet) cannot pay again:
	-- what is stored decides, not what this server remembers
	check("the stored day is the last claim", bank.stored(ME).daily.day == day + 11)
	table.insert(out.steps, "daily ok")
end

-- 5. The group reward ---------------------------------------------------------------------------
do
	local asked = 0
	local answer = false
	perks.setMembership(function(userId)
		asked += 1
		check("the check is about the chef who asked", userId == ME, userId)
		if answer == "down" then
			error("simulated outage")
		end
		return answer
	end)
	local before = bank.stored(ME).coins

	check("not in the group: not verified", perks.verifyGroup(ME) == "perk_group_no")
	check(
		"with the words the owner asked for",
		Catalog.NOTICES.perk_group_no == "Group join not verified"
	)
	check("Roblox was asked", asked == 1, asked)
	check("nothing was paid", bank.stored(ME).coins == before)
	check("no flag", flags(me).group == nil)

	-- pressing again straight away does not ask Roblox again
	check("a second press inside the cooldown is dropped", perks.verifyGroup(ME) == "")
	check("Roblox was not asked again", asked == 1, asked)

	-- Roblox not answering is not a "no"
	perks.resetCooldown(ME)
	answer = "down"
	check("Roblox does not answer", perks.verifyGroup(ME) == "perk_group_error")
	check("nothing was paid for that either", bank.stored(ME).coins == before)

	-- they join the group while they are here, and press Verify again
	perks.resetCooldown(ME)
	answer = true
	check("joined during the session: verified", perks.verifyGroup(ME) == "perk_group_ok")
	check(
		"the reward is paid",
		bank.stored(ME).coins == before + Catalog.GROUP_REWARD,
		bank.stored(ME).coins
	)
	check("the flag is published", flags(me).group == true)
	check("and stored", bank.stored(ME).flags.group == true)

	-- once
	local calls = asked
	perks.resetCooldown(ME)
	check("a second claim", perks.verifyGroup(ME) == "perk_group_claimed")
	check("says so in the owner's words", Catalog.NOTICES.perk_group_claimed == "Already claimed")
	check("without asking Roblox", asked == calls)
	check("and pays nothing", bank.stored(ME).coins == before + Catalog.GROUP_REWARD)

	-- a member whose write fails is not paid, and can try again
	local other = join(OTHER)
	task.wait(0.3)
	perks.setMembership(function()
		return true
	end)
	bank.failWrites(3)
	check("a reward that cannot be written", perks.verifyGroup(OTHER) == "perk_failed")
	check("is not paid", bank.stored(OTHER).coins == 0)
	check("nor marked as paid", flags(other).group == nil)
	perks.resetCooldown(OTHER)
	check("and is paid on the next try", perks.verifyGroup(OTHER) == "perk_group_ok")
	check("in full", bank.stored(OTHER).coins == Catalog.GROUP_REWARD)
	table.insert(out.steps, "group ok")
end

-- 6. The tutorial flag ---------------------------------------------------------------------------
do
	local before = bank.stored(ME).coins
	for _, bad in { "yes", 1, {} } do
		check("a tutorial answer that is not a boolean", perks.tutorialDone(ME, bad) == "")
	end
	check("no answer at all", perks.tutorialDone(ME, nil) == "")
	check("is not remembered", flags(me).tutorial == nil)

	-- skipping: remembered, not paid
	check("a skip pays nothing", perks.tutorialDone(ME, false) == "")
	check("but is remembered", flags(me).tutorial == true)
	check("no coins for it", bank.stored(ME).coins == before)
	check("and no paid flag", flags(me).tutorial_paid == nil)

	-- finishing later (from How to play) pays, once
	check("finishing pays", perks.tutorialDone(ME, true) == "perk_tutorial")
	check(
		"the tutorial reward",
		bank.stored(ME).coins == before + Catalog.TUTORIAL_REWARD,
		bank.stored(ME).coins
	)
	check("paid flag", flags(me).tutorial_paid == true)
	check("finishing again pays nothing", perks.tutorialDone(ME, true) == "")
	check("still one reward", bank.stored(ME).coins == before + Catalog.TUTORIAL_REWARD)

	-- finishing straight away sets both
	local other = ReplicatedStorage:FindFirstChild("Chef" .. OTHER)
	local held = bank.stored(OTHER).coins
	check("a first-timer who reads to the end", perks.tutorialDone(OTHER, true) == "perk_tutorial")
	check("is paid", bank.stored(OTHER).coins == held + Catalog.TUTORIAL_REWARD)
	check("and not offered it again", flags(other).tutorial == true)
	table.insert(out.steps, "tutorial ok")
end

-- 7. Leaving and coming back: everything was in the wallet ------------------------------------------
do
	perks.leave(ME)
	bank.close(ME)
	check("a chef who has left is ignored", perks.claimDaily(ME) == "")
	local again = join(ME)
	task.wait(0.3)
	check("the hat is still on", again:GetAttribute("Hat") == "crown", again:GetAttribute("Hat"))
	check("both hats are still theirs", #hats(again) == 2)
	check("the streak is still there", again:GetAttribute("DailyStreak") == 9)
	check("the flags are still set", flags(again).group == true and flags(again).tutorial == true)
	check("today's reward stays claimed", perks.claimDaily(ME) == "perk_daily_wait")
	perks.resetCooldown(ME)
	check("the group reward stays claimed", perks.verifyGroup(ME) == "perk_group_claimed")
	table.insert(out.steps, "rejoin ok")
end

perks.setDay(nil)
out.failures = failures
return out
