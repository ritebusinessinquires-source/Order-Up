--!strict
-- Mirrors the kitchen simulation into the world: item models, plate stacks, burner
-- effects, and the attributes clients read to draw progress bars and button hints.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Types = require(Shared.Types)

local World = script.Parent.Parent.World
local Food = require(World.Food)
local LevelBuilder = require(World.LevelBuilder)
local Stations = require(World.Stations)
local Twists = require(World.Twists)
local Sim = require(script.Parent.Sim)

local View = {}
View.__index = View

-- How the view reaches the outside world (kept as callbacks so it can be driven by tests).
export type Host = {
	getCharacter: (playerId: number) -> Model?,
	setPlayerState: (playerId: number, held: string, using: number) -> (),
	fx: (name: string, stationId: number, playerId: number) -> (),
	served: (playerId: number, stationId: number, contents: { string }) -> (),
	-- the kitchen's twist changed (bridge shut, lights out, ...): chefs may need moving
	twist: (state: Types.TwistState) -> (),
}

export type View = typeof(setmetatable(
	{} :: {
		built: LevelBuilder.Built,
		level: Types.LevelDef,
		host: Host,
		sim: Sim.Sim?,
		models: { [number]: Model },
		stacks: { [number]: string },
		slides: { [number]: Tween },
	},
	View
))

-- Where a carried item rides, from the chef's root part. Chefs are R6: the root is 3 studs
-- off the floor, and arms in the "carry" pose end 1.46 studs ahead of it at about y = 3.1,
-- 2.2 studs apart (see the pose notes in Systems/Chefs). So the item sits level with the
-- hands and just past them, a plate's rim lying between the two.
local CARRY_OFFSET = CFrame.new(0, 0.3, -1.75)
local BELT_TWEEN = TweenInfo.new(0.32, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut)
local LIMBO = CFrame.new(0, -400, 0)

-- Compact description of an item for client hints: "i:tomato:raw", "p:0:bun,patty:1"
-- (a plate: dirty flag, contents, how many are stacked) or "t:extinguisher:".
local function describe(item: Sim.Item?): string
	if not item then
		return ""
	end
	if item.kind == "plate" then
		local dirty = if item.dirty then 1 else 0
		return `p:{dirty}:{table.concat(item.contents, ",")}:{item.count}`
	elseif item.kind == "tool" then
		return `t:{item.ingredient}:`
	end
	return `i:{item.ingredient}:{item.state}`
end

function View.new(built: LevelBuilder.Built, level: Types.LevelDef, host: Host): View
	return setmetatable({
		built = built,
		level = level,
		host = host,
		sim = nil :: Sim.Sim?,
		models = {},
		stacks = {},
		slides = {},
	}, View)
end

local function carryWeld(root: BasePart): Weld?
	local weld = root:FindFirstChild("Carry")
	return if weld and weld:IsA("Weld") then weld else nil
end

-- A belt slide must never outlive the hop it belongs to: it writes the root's CFrame
-- every frame, and once the item is welded to a chef that would drag the chef along.
local function stopSlide(self: View, itemId: number)
	local slide = self.slides[itemId]
	if slide then
		self.slides[itemId] = nil
		slide:Cancel()
	end
end

-- The model for an item, rebuilt if the engine destroyed it (a part that falls out of
-- the world is deleted, and the simulation still owns the item).
local function modelOf(self: View, item: Sim.Item): (Model?, BasePart?)
	local model = self.models[item.id]
	if not model then
		return nil, nil
	end
	local root = model.PrimaryPart
	if not root or not root.Parent then
		model:Destroy()
		model = Food.create(item, self.level.dish)
		self.models[item.id] = model
		model.Parent = self.built.items
		root = model.PrimaryPart
	end
	return model, root
end

-- Takes an item out of a chef's hands without giving it anywhere to be: anchored out of
-- sight until reattach() or the next move.
local function stow(root: BasePart)
	local old = carryWeld(root)
	if old then
		old:Destroy()
	end
	root.Anchored = true
	root.AssemblyLinearVelocity = Vector3.zero
	root.CFrame = LIMBO
end

local function place(self: View, item: Sim.Item, from: Sim.Holder?)
	stopSlide(self, item.id)
	local model, root = modelOf(self, item)
	if not model or not root then
		return
	end
	local holder = item.holder
	local old = carryWeld(root)

	if holder.kind == "station" then
		local stationModel = self.built.stations[holder.id]
		if not stationModel then
			return
		end
		if old then
			old:Destroy()
		end
		local target = Stations.socket(stationModel)
		local fromBelt = from
			and from.kind == "station"
			and self.built.stations[from.id]
			and self.built.stations[from.id]:GetAttribute("Kind") == "belt"
		root.Anchored = true
		if fromBelt and stationModel:GetAttribute("Kind") == "belt" then
			local slide = TweenService:Create(root, BELT_TWEEN, { CFrame = target })
			self.slides[item.id] = slide
			slide:Play()
		else
			root.CFrame = target
		end
	elseif holder.kind == "player" then
		local character = self.host.getCharacter(holder.id)
		local hrp = character and character:FindFirstChild("HumanoidRootPart")
		if old then
			old:Destroy()
		end
		if hrp and hrp:IsA("BasePart") then
			root.CFrame = hrp.CFrame * CARRY_OFFSET
			local weld = Instance.new("Weld")
			weld.Name = "Carry"
			weld.Part0 = hrp
			weld.Part1 = root
			weld.C0 = CARRY_OFFSET
			weld.Parent = root
			root.Anchored = false
		else
			-- no body right now (respawning): keep the item out of sight until reattach()
			stow(root)
		end
	end
end

local function syncStation(self: View, station: Sim.Station)
	local sim = self.sim
	local model = self.built.stations[station.id]
	if not sim or not model then
		return
	end

	local mode, fraction, rate = sim:progressOf(station)
	model:SetAttribute("Mode", mode)
	model:SetAttribute("Prog", fraction)
	model:SetAttribute("Rate", rate)
	model:SetAttribute("Stamp", Workspace:GetServerTimeNow())
	model:SetAttribute("User", station.user or 0)
	model:SetAttribute("Item", describe(station.item))
	if model:GetAttribute("Burning") ~= station.burning then
		model:SetAttribute("Burning", station.burning)
		Stations.setFire(model, station.burning)
	end

	local kind = station.kind
	if kind == "rack" or kind == "return" or kind == "sink" then
		local key = `{station.clean}/{station.dirty}`
		if self.stacks[station.id] ~= key then
			self.stacks[station.id] = key
			Stations.setStacks(model, station.clean, station.dirty, self.level.dish)
		end
	elseif kind == "grill" or kind == "pot" then
		Stations.setHeat(model, mode)
	elseif kind == "crate" and model:GetAttribute("Ingredient") ~= station.ingredient then
		Stations.setCrate(model, station.ingredient)
	end
end

-- Publishes where the kitchen's twist is in its cycle and moves its parts to match.
local function syncTwist(self: View, phase: number, left: number, instant: boolean)
	local sim = self.sim
	if not sim then
		return
	end
	local model = self.built.model
	model:SetAttribute("TwistPhase", phase)
	model:SetAttribute("TwistEndsAt", Workspace:GetServerTimeNow() + left)
	Twists.apply(self.built.twists, sim.state, instant)
end

local function syncPlayer(self: View, player: Sim.PlayerState)
	self.host.setPlayerState(player.id, describe(player.held), player.using or 0)
end

function View.listener(self: View): Sim.Listener
	return {
		itemCreated = function(item)
			local model = Food.create(item, self.level.dish)
			self.models[item.id] = model
			-- Parent first: welds only hold the visual to its root once the model is
			-- in the world, so placing an unparented model would leave the food behind.
			model.Parent = self.built.items
			place(self, item, nil)
		end,
		itemChanged = function(item)
			local model = modelOf(self, item)
			if model then
				Food.refresh(model, item, self.level.dish)
			end
			local holder = item.holder
			local sim = self.sim
			if sim and holder.kind == "station" then
				local station = sim:getStation(holder.id)
				if station then
					syncStation(self, station)
				end
			elseif sim and holder.kind == "player" then
				local player = sim:getPlayer(holder.id)
				if player then
					syncPlayer(self, player)
				end
			end
		end,
		itemMoved = function(item, from)
			place(self, item, from)
		end,
		itemRemoved = function(item)
			stopSlide(self, item.id)
			local model = self.models[item.id]
			if model then
				self.models[item.id] = nil
				model:Destroy()
			end
		end,
		stationChanged = function(station)
			syncStation(self, station)
		end,
		playerChanged = function(player)
			syncPlayer(self, player)
		end,
		fx = function(name, stationId, playerId)
			self.host.fx(name, stationId or 0, playerId or 0)
		end,
		served = function(playerId, stationId, contents)
			self.host.served(playerId, stationId, contents)
		end,
		twist = function(phase, left)
			syncTwist(self, phase, left, false)
			local sim = self.sim
			if sim then
				self.host.twist(sim.state)
			end
		end,
	}
end

-- Call once the Sim exists: publishes the starting state of every station.
function View.bind(self: View, sim: Sim.Sim)
	self.sim = sim
	for _, station in sim.stations do
		syncStation(self, station)
	end
	syncTwist(self, sim.phase, sim.phaseLeft, true)
end

-- The kitchen's clock was stopped and is running again: the time its twist's phase
-- ends has moved, so say so.
function View.resume(self: View)
	local sim = self.sim
	if sim then
		syncTwist(self, sim.phase, sim.phaseLeft, true)
	end
end

-- A chef got a new body: put whatever they were holding back in their hands.
function View.reattach(self: View, playerId: number)
	local sim = self.sim
	local player = sim and sim:getPlayer(playerId)
	if player then
		if player.held then
			place(self, player.held, nil)
		end
		syncPlayer(self, player)
	end
end

-- A chef's body is going away (died, reset, fell, left): get whatever they hold off it
-- first, or it falls out of the world with them.
function View.detach(self: View, playerId: number)
	local sim = self.sim
	local player = sim and sim:getPlayer(playerId)
	local held = player and player.held
	if held then
		stopSlide(self, held.id)
		local _, root = modelOf(self, held)
		if root then
			stow(root)
		end
	end
end

function View.destroy(self: View)
	self.sim = nil
	Twists.destroy(self.built.twists)
	for _, slide in self.slides do
		slide:Cancel()
	end
	table.clear(self.slides)
	table.clear(self.models)
end

return View
