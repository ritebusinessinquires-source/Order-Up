-- Engine check (python3 tools/oc.py run tests/engine/limited.luau): the limited Midas
-- Toque. Its pass hands the hat over once and puts it on; the count of owners goes up
-- once per owner; the plaza's try-on sample is there. Wallets and the count are held in
-- memory and chefs stand in by id: nothing real is written or bought.
local HttpService = game:GetService("HttpService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

local Shared = ReplicatedStorage.Shared
local Server = ServerScriptService.Server
local Catalog = require(Shared.Perks)
local Net = require(Shared.Net)

local failures = {}
local function check(label, ok, detail)
	if not ok then
		table.insert(failures, label .. (if detail ~= nil then ": " .. tostring(detail) else ""))
	end
end

Net.setup()
local ORDER = { "Chefs", "Wallet", "Shop", "Perks", "Limited" }
local systems = {}
for _, name in ORDER do
	systems[name] = require(Server.Systems[name])
end
for _, name in ORDER do
	systems[name].init()
end
local bank = systems.Wallet._debug()
local shop = systems.Shop._debug()
local perks = systems.Perks._debug()
local limited = systems.Limited._debug()
bank.useMemory()
limited.useMemory()
task.spawn(systems.Perks.start)

local out = { steps = {} }
local hat = Catalog.hat("midas")
check("the Midas Toque is in the catalogue", hat ~= nil and hat.pass == "midas")

-- 1. The try-on sample ------------------------------------------------------------------------
do
	local samples = ReplicatedStorage:FindFirstChild("HatSamples")
	local sample = samples and samples:FindFirstChild("midas")
	check("a sample of the hat is kept for the try-on", sample ~= nil and sample:IsA("Model"))
	if sample then
		local parts, jewels, lit = 0, 0, false
		for _, part in sample:GetDescendants() do
			if part:IsA("BasePart") then
				parts += 1
				if part.Name == "Jewel" or part.Name == "Diamond" or part.Name == "TopJewel" then
					jewels += 1
				end
			elseif part:IsA("PointLight") then
				lit = true
			end
		end
		check("it has its jewels", jewels >= 10, jewels)
		check("and it shines", lit)
		check("it is gold", sample.PrimaryPart ~= nil and sample.PrimaryPart.Color.R > 0.9)
		check("only limited hats have samples", #samples:GetChildren() == 1, #samples:GetChildren())
		out.parts = parts
	end
	table.insert(out.steps, "sample ok")
end

-- A chef, standing in for a Player.
local ME, OTHER = 41, 42
local function join(userId)
	local holder = Instance.new("Folder")
	holder.Name = "Chef" .. userId
	holder.Parent = ReplicatedStorage
	bank.open(userId, holder)
	shop.join(userId, holder)
	perks.join(userId, holder)
	return holder
end
local me = join(ME)
task.wait(0.3)
local function hats(holder)
	return HttpService:JSONDecode(holder:GetAttribute("Hats"))
end

-- 2. Coins cannot buy it; the pass gives it -------------------------------------------------------
do
	check("coins cannot buy it", perks.buyHat(ME, "midas") == "", perks.buyHat(ME, "midas"))
	check("nor can it be worn without the pass", perks.wearHat(ME, "midas") == "")
	check("nothing given yet", #hats(me) == 0)
	shop.setPass(ME, "midas", true) -- what buying the pass leads to
	local waited = 0
	while me:GetAttribute("Hat") ~= "midas" and waited < 5 do
		waited += task.wait(0.1)
	end
	check("the pass gives the hat", table.find(hats(me), "midas") ~= nil, me:GetAttribute("Hats"))
	check("and puts it on", me:GetAttribute("Hat") == "midas", me:GetAttribute("Hat"))
	perks.grantPassHats(ME)
	task.wait(0.3)
	check("given once", #hats(me) == 1, #hats(me))
	-- taking it off and putting it back on works like any hat
	check("off", perks.wearHat(ME, Catalog.DEFAULT_HAT) == "perk_hat_worn")
	task.wait(0.2)
	perks.grantPassHats(ME)
	task.wait(0.2)
	check("not put back on by itself", me:GetAttribute("Hat") == Catalog.DEFAULT_HAT)
	check("on again", perks.wearHat(ME, "midas") == "perk_hat_worn")
	table.insert(out.steps, "grant ok")
end

-- 3. The count, once per owner ----------------------------------------------------------------------
do
	check("nothing counted yet", ReplicatedStorage:GetAttribute("Limited_midas") == nil)
	check("the first owner", limited.record(ME, "midas") == 1)
	check("is published", ReplicatedStorage:GetAttribute("Limited_midas") == 1)
	check("counted once on this server", limited.record(ME, "midas") == nil)
	check("a second owner", limited.record(OTHER, "midas") == 2)
	limited.poll()
	check("the stored count agrees", ReplicatedStorage:GetAttribute("Limited_midas") == 2)
	check("only limited passes are counted", limited.record(ME, "vip") == nil)
	table.insert(out.steps, "count ok")
end

out.failures = failures
return out
