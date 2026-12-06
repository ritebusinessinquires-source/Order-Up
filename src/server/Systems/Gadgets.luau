--!strict
-- The gadgets on the kitchen's spare counters (Shared.Gadgets says what they are).
--
-- A chef walks up to one and presses either button; Kitchen checks the press like any
-- other (in the kitchen, in reach) and passes it on. Here it is decided, in this order:
-- is the gadget rested, is there a round for it, may this chef use it (a game pass, or a
-- charge in their wallet), and is there anything for it to do. Only then is a charge
-- used up - one write to the wallet, which has to succeed before anything happens - and
-- the effect applied. A charge whose round ended while it was being written is handed
-- back. Clients are only ever told what happened.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Catalog = require(Shared.Gadgets)
local Net = require(Shared.Net)

local Chefs = require(script.Parent.Chefs)
local Kitchen = require(script.Parent.Kitchen)
local Round = require(script.Parent.Round)
local Shop = require(script.Parent.Shop)
local Wallet = require(script.Parent.Wallet)

local Gadgets = {}

-- What a press came to. Everything but "used" is only told to the chef who pressed.
export type Outcome = "used" | "wait" | "idle" | "lock" | "none" | "fail" | "busy"

local busy: { [number]: boolean } = {} -- user id -> a charge of theirs is being written
-- When each chef last set off each gadget ("userId:gadget"). A gadget's rest is kept on
-- its model, which a new kitchen replaces; this one follows the chef, so picking kitchens
-- over and over in the lobby does not make the Rubber Chicken a machine gun.
local lastUse: { [string]: number } = {}

local function now(): number
	return Workspace:GetServerTimeNow()
end

-- Who a prank lands on: every other chef in the kitchen, or the prankster if alone.
local function victims(userId: number): { Player }
	local others: { Player } = {}
	for _, player in Chefs.list() do
		if player.UserId ~= userId then
			table.insert(others, player)
		end
	end
	if #others == 0 then
		local own = Players:GetPlayerByUserId(userId)
		if own then
			table.insert(others, own)
		end
	end
	return others
end

-- Is there anything for this gadget to do right now?
local function useful(gadget: Catalog.Gadget): boolean
	if gadget.id == "spray" then
		return Kitchen.dirtyPlates() > 0
	elseif gadget.id == "bell" then
		return Round.waiting() > 0
	end
	return true
end

-- Does it. False if the moment has passed (the round ended while a charge was written).
local function apply(gadget: Catalog.Gadget, userId: number): boolean
	if gadget.id == "cat" then
		return Round.luck(gadget.lasts)
	elseif gadget.id == "bell" then
		return Round.calm(Catalog.CALM)
	elseif gadget.id == "spray" then
		return Round.playing() and Kitchen.cleanPlates() > 0
	elseif gadget.id == "chicken" then
		local untilTime = now() + Catalog.FLIP
		for _, player in victims(userId) do
			player:SetAttribute("FlippedUntil", untilTime)
		end
		return true
	end
	return false
end

-- A chef pressed a gadget. Yields while a charge is written.
local function press(userId: number, stationId: number, id: string): Outcome
	local gadget = Catalog.get(id)
	local model = Kitchen.stationModel(stationId)
	if not gadget or not model then
		return "fail"
	end
	if busy[userId] then
		return "busy"
	end
	local readyAt = model:GetAttribute("ReadyAt")
	if typeof(readyAt) == "number" and readyAt > now() then
		return "wait"
	end
	local mine = tostring(userId) .. ":" .. id
	if lastUse[mine] and now() - lastUse[mine] < gadget.rest then
		return "wait"
	end
	if not gadget.anytime and not Round.playing() then
		return "idle"
	end
	if gadget.pass and not Shop.owns(userId, gadget.pass) then
		return "lock"
	end
	local charge = gadget.charge
	if charge and not Wallet.loaded(userId) then
		return "fail" -- their wallet has not been read yet: not the moment to say "buy more"
	end
	if charge and Shop.charges(userId, charge) < 1 then
		return "lock"
	end
	if not useful(gadget) then
		return "none"
	end

	-- Rested from this moment, so two chefs pressing together cannot both set it off.
	local stamp = now() + gadget.rest
	model:SetAttribute("ReadyAt", stamp)
	-- Takes the rest back off, unless somebody else has used the gadget since.
	local function unrest()
		if model:GetAttribute("ReadyAt") == stamp then
			model:SetAttribute("ReadyAt", 0)
		end
	end
	if charge then
		busy[userId] = true
		local paid = Shop.useCharge(userId, charge)
		busy[userId] = nil
		if not paid then
			unrest()
			return "fail"
		end
	end
	-- The write can take a while. If the kitchen was swapped under it, or there is
	-- nothing left for the gadget to do, the charge goes back.
	if Kitchen.stationModel(stationId) ~= model or not apply(gadget, userId) then
		if charge then
			Shop.returnCharge(userId, charge)
		end
		unrest()
		return "idle"
	end
	lastUse[mine] = now()
	if gadget.lasts > 0 then
		model:SetAttribute("ActiveUntil", now() + gadget.lasts)
	end
	return "used"
end

function Gadgets.init()
	Kitchen.GadgetPressed:Connect(function(player: Player, stationId: number, id: string)
		local userId = player.UserId
		local outcome = press(userId, stationId, id)
		if outcome == "used" then
			Net.sendAll("Fx", "gadget_" .. id, stationId, userId)
		elseif outcome ~= "busy" and player.Parent == Players then
			Net.send(player, "Fx", "gadget_" .. outcome, stationId, userId)
		end
	end)

	Chefs.Left:Connect(function(player)
		busy[player.UserId] = nil
		local prefix = tostring(player.UserId) .. ":"
		for key in lastUse do
			if string.sub(key, 1, #prefix) == prefix then
				lastUse[key] = nil
			end
		end
	end)
end

-- For tests and tooling.
function Gadgets._debug()
	return {
		press = press,
		victims = victims,
		-- Forgets who used what when, as if every chef had waited the rests out.
		rested = function()
			table.clear(lastUse)
		end,
	}
end

return Gadgets
