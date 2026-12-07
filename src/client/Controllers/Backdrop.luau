--!strict
-- Keeps a kitchen's surroundings moving: waves rolling in, saucers circling, traffic on
-- the road. The server builds each of those as a small tagged Model whose attributes say
-- how it moves (see server World/Backdrops); every client moves its own copies here.
-- Nothing in the game depends on where any of them is.

local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared.Config)

local Backdrop = {}

local TAU = math.pi * 2
local FADE = 0.14 -- share of a run spent fading in, and again fading out

type Drift = {
	model: Model,
	motion: string,
	period: number,
	phase: number,
	base: CFrame,
	parts: { BasePart },
	shown: number, -- the fade last applied (-1: none yet)
	-- orbit
	centre: Vector3,
	rx: number,
	rz: number,
	bob: number,
	square: boolean,
	-- slide
	from: Vector3,
	to: Vector3,
	arc: number,
	fade: boolean,
	duty: number,
	roll: number,
	upright: boolean,
	-- bob
	amp: number,
	turn: number,
}

local drifts: { [Model]: Drift } = {}

local function number(model: Model, name: string, default: number): number
	local value = model:GetAttribute(name)
	return if typeof(value) == "number" then value else default
end

local function vector(model: Model, name: string): Vector3
	local value = model:GetAttribute(name)
	return if typeof(value) == "Vector3" then value else Vector3.zero
end

-- Where a drifting thing is `now` seconds into the session, and how faded (0 solid,
-- 1 gone).
function Backdrop.pose(drift: Drift, now: number): (CFrame, number)
	local period = if drift.period == 0 then 1 else drift.period
	local t = (now / math.abs(period) + drift.phase) % 1
	if drift.motion == "orbit" then
		-- (a phase of p starts the loop at angle p, whichever way round it goes)
		local angle = (if period < 0 then drift.phase * 2 - t else t) * TAU
		local function where(a: number): Vector3
			local c, s = math.cos(a), math.sin(a)
			if drift.square then
				c = math.sign(c) * math.abs(c) ^ (1 / 3)
				s = math.sign(s) * math.abs(s) ^ (1 / 3)
			end
			return drift.centre + Vector3.new(c * drift.rx, 0, s * drift.rz)
		end
		local pos = where(angle)
		local ahead = where(angle + (if period < 0 then -0.02 else 0.02)) - pos
		if ahead.Magnitude < 1e-4 then
			ahead = Vector3.new(0, 0, -1)
		end
		local lift = math.sin(now * 1.7 + drift.phase * TAU) * drift.bob
		pos += Vector3.new(0, lift, 0)
		return CFrame.lookAt(pos, pos + ahead), 0
	elseif drift.motion == "slide" then
		if t >= drift.duty then
			return CFrame.new(drift.from), 1
		end
		local s = t / drift.duty
		local pos = drift.from:Lerp(drift.to, s) + Vector3.new(0, drift.arc * 4 * s * (1 - s), 0)
		local flat = Vector3.new(drift.to.X - drift.from.X, 0, drift.to.Z - drift.from.Z)
		local at = if flat.Magnitude > 0.1 and not drift.upright
			then CFrame.lookAt(pos, pos + flat)
			else CFrame.new(pos)
		if drift.roll ~= 0 then
			at *= CFrame.Angles(-s * drift.roll * TAU, 0, 0)
		end
		local faded = 0
		if drift.fade then
			faded = math.clamp(math.max(1 - s / FADE, (s - (1 - FADE)) / FADE), 0, 1)
		end
		return at, faded
	end
	-- bob
	local lift = math.sin(t * TAU) * drift.amp
	local turned = if drift.turn ~= 0
		then CFrame.Angles(0, now / drift.turn * TAU, 0)
		else CFrame.identity
	return drift.base * CFrame.new(0, lift, 0) * turned, 0
end

local function add(instance: Instance)
	if not instance:IsA("Model") or drifts[instance] then
		return
	end
	local parts: { BasePart } = {}
	for _, child in instance:GetDescendants() do
		if child:IsA("BasePart") then
			table.insert(parts, child)
		end
	end
	local motion = instance:GetAttribute("Motion")
	drifts[instance] = {
		model = instance,
		motion = if typeof(motion) == "string" then motion else "bob",
		period = number(instance, "Period", 10),
		phase = number(instance, "Phase", 0),
		base = instance:GetPivot(),
		parts = parts,
		shown = -1,
		centre = vector(instance, "Centre"),
		rx = number(instance, "RadiusX", 10),
		rz = number(instance, "RadiusZ", 10),
		bob = number(instance, "Bob", 0),
		square = instance:GetAttribute("Square") == true,
		from = vector(instance, "From"),
		to = vector(instance, "To"),
		arc = number(instance, "Arc", 0),
		fade = instance:GetAttribute("Fade") == true,
		duty = math.clamp(number(instance, "Duty", 1), 0.05, 1),
		roll = number(instance, "Roll", 0),
		upright = instance:GetAttribute("Upright") == true,
		amp = number(instance, "Amp", 0),
		turn = number(instance, "Turn", 0),
	}
end

local function remove(instance: Instance)
	if instance:IsA("Model") then
		drifts[instance] = nil
	end
end

function Backdrop.step(now: number)
	for model, drift in drifts do
		if model.Parent == nil then
			drifts[model] = nil
			continue
		end
		local at, faded = Backdrop.pose(drift, now)
		if faded < 1 then
			model:PivotTo(at)
		end
		-- (in steps of a twentieth: no need to touch every part on every frame)
		local level = math.floor(faded * 20 + 0.5) / 20
		if level ~= drift.shown then
			drift.shown = level
			for _, part in drift.parts do
				part.LocalTransparencyModifier = level
			end
		end
	end
end

function Backdrop.count(): number
	local total = 0
	for _ in drifts do
		total += 1
	end
	return total
end

function Backdrop.init()
	CollectionService:GetInstanceAddedSignal(Config.TAG_DRIFT):Connect(add)
	CollectionService:GetInstanceRemovedSignal(Config.TAG_DRIFT):Connect(remove)
end

function Backdrop.start()
	for _, instance in CollectionService:GetTagged(Config.TAG_DRIFT) do
		add(instance)
	end
	RunService:BindToRenderStep("OrderUpBackdrop", Enum.RenderPriority.Camera.Value - 1, function()
		Backdrop.step(Workspace:GetServerTimeNow())
	end)
end

return Backdrop
