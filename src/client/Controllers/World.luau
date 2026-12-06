--!strict
-- The client's picture of the kitchen: which model is loaded and where its stations
-- are. Stations are found through their CollectionService tag, so this works no matter
-- what order the kitchen replicates in, and survives the kitchen being rebuilt.

local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared.Config)
local Signal = require(Shared.Util.Signal)

local World = {}

export type Station = {
	id: number,
	model: Model,
	kind: string,
	ingredient: string,
	pos: Vector3, -- where an item rests on it
	face: Vector3, -- unit vector towards the side chefs stand on
	reachable: boolean,
}

World.stations = {} :: { [number]: Station }
World.StationAdded = Signal.new() :: Signal.Signal<Station>
World.StationRemoved = Signal.new() :: Signal.Signal<Station>
World.StationChanged = Signal.new() :: Signal.Signal<Station> -- a crate holds something new
World.TwistChanged = Signal.new() :: Signal.Signal<>
World.KitchenChanged = Signal.new() :: Signal.Signal<>
World.PlazaChanged = Signal.new() :: Signal.Signal<>

export type Twist = {
	kind: string, -- "" in a kitchen without one
	phase: number,
	endsAt: number, -- server time the phase ends; 0 for a twist that keeps no time
}

local kitchen: Model? = nil
local plaza: Model? = nil
local watching: { [Instance]: RBXScriptConnection } = {}

function World.kitchen(): Model?
	return kitchen
end

-- The plaza model, while this is a plaza server.
function World.plaza(): Model?
	return plaza
end

-- Footprint of the plaza's walkable court in studs.
function World.plazaSize(): (number, number)
	local width = if plaza then plaza:GetAttribute("Width") else nil
	local depth = if plaza then plaza:GetAttribute("Depth") else nil
	return if typeof(width) == "number" then width else 88,
		if typeof(depth) == "number" then depth else 56
end

-- False while the kitchen is frozen (countdown, results).
function World.active(): boolean
	return kitchen ~= nil and kitchen:GetAttribute("Active") == true
end

-- Footprint of the loaded kitchen in studs (width along X, depth along Z).
function World.size(): (number, number)
	local width = if kitchen then kitchen:GetAttribute("Width") else nil
	local depth = if kitchen then kitchen:GetAttribute("Depth") else nil
	return if typeof(width) == "number" then width else 52,
		if typeof(depth) == "number" then depth else 28
end

function World.station(id: number): Station?
	return World.stations[id]
end

-- What the loaded kitchen's twist is doing right now, as the server last published it.
function World.twist(): Twist
	local kind = if kitchen then kitchen:GetAttribute("Twist") else nil
	local phase = if kitchen then kitchen:GetAttribute("TwistPhase") else nil
	local endsAt = if kitchen then kitchen:GetAttribute("TwistEndsAt") else nil
	return {
		kind = if typeof(kind) == "string" then kind else "",
		phase = if typeof(phase) == "number" then phase else 1,
		endsAt = if typeof(endsAt) == "number" then endsAt else 0,
	}
end

local pending: { [Instance]: RBXScriptConnection } = {}

local addStation: (instance: Instance) -> ()

addStation = function(instance: Instance)
	if not instance:IsA("Model") or not instance:IsDescendantOf(Workspace) then
		return
	end
	local id = instance:GetAttribute("StationId")
	local pos = instance:GetAttribute("Pos")
	local kind = instance:GetAttribute("Kind")
	if typeof(id) ~= "number" or typeof(pos) ~= "Vector3" or typeof(kind) ~= "string" then
		-- not all here yet: look again once what is missing arrives
		if not pending[instance] then
			pending[instance] = instance.AttributeChanged:Connect(function()
				if instance:GetAttribute("StationId") and instance:GetAttribute("Pos") then
					addStation(instance)
				end
			end)
		end
		return
	end
	local waited = pending[instance]
	if waited then
		waited:Disconnect()
		pending[instance] = nil
	end
	if World.stations[id] and World.stations[id].model == instance then
		return
	end
	local ingredient = instance:GetAttribute("Ingredient")
	local face = instance:GetAttribute("Face")
	local station: Station = {
		id = id,
		model = instance,
		kind = kind,
		ingredient = if typeof(ingredient) == "string" then ingredient else "",
		pos = pos,
		face = if typeof(face) == "Vector3" then face else Vector3.zAxis,
		reachable = instance:GetAttribute("Reachable") == true,
	}
	World.stations[id] = station
	if kind == "crate" then
		-- crates can be refilled with something else mid-round (see the shuffle twist)
		watching[instance] = instance:GetAttributeChangedSignal("Ingredient"):Connect(function()
			local now = instance:GetAttribute("Ingredient")
			if typeof(now) == "string" and now ~= station.ingredient then
				station.ingredient = now
				World.StationChanged:Fire(station)
			end
		end)
	end
	World.StationAdded:Fire(station)
end

local function removeStation(instance: Instance)
	local waited = pending[instance]
	if waited then
		waited:Disconnect()
		pending[instance] = nil
	end
	local connection = watching[instance]
	if connection then
		connection:Disconnect()
		watching[instance] = nil
	end
	for id, station in World.stations do
		if station.model == instance then
			World.stations[id] = nil
			World.StationRemoved:Fire(station)
			return
		end
	end
end

local function watchKitchen(child: Instance)
	if child:IsA("Model") and child.Name == "Plaza" then
		plaza = child
		World.PlazaChanged:Fire()
	elseif child:IsA("Model") and child.Name == "Kitchen" then
		kitchen = child
		World.KitchenChanged:Fire()
		for _, name in { "Width", "Depth", "Active" } do
			child:GetAttributeChangedSignal(name):Connect(function()
				if kitchen == child then
					World.KitchenChanged:Fire()
				end
			end)
		end
		for _, name in { "Twist", "TwistPhase", "TwistEndsAt" } do
			child:GetAttributeChangedSignal(name):Connect(function()
				if kitchen == child then
					World.TwistChanged:Fire()
				end
			end)
		end
		World.TwistChanged:Fire()
	end
end

function World.init()
	CollectionService:GetInstanceAddedSignal(Config.TAG_STATION):Connect(addStation)
	CollectionService:GetInstanceRemovedSignal(Config.TAG_STATION):Connect(removeStation)
	Workspace.ChildAdded:Connect(watchKitchen)
	Workspace.ChildRemoved:Connect(function(child)
		if child == kitchen then
			kitchen = nil
			World.KitchenChanged:Fire()
			World.TwistChanged:Fire()
		elseif child == plaza then
			plaza = nil
			World.PlazaChanged:Fire()
		end
	end)
end

function World.start()
	for _, child in Workspace:GetChildren() do
		watchKitchen(child)
	end
	for _, instance in CollectionService:GetTagged(Config.TAG_STATION) do
		addStation(instance)
	end
	-- a safety net for stations that were announced before they were whole
	task.spawn(function()
		while true do
			task.wait(2)
			for _, instance in CollectionService:GetTagged(Config.TAG_STATION) do
				local id = instance:GetAttribute("StationId")
				local known = if typeof(id) == "number" then World.stations[id] else nil
				if not known or known.model ~= instance then
					addStation(instance)
				end
			end
		end
	end)
end

return World
