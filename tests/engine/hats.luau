-- Engine script (python3 tools/hats.py runs it): every hat on a plain R6 chef, in a row,
-- as a scene dump, with what a fit check found. The head is drawn as the classic head's
-- real outline (a 1.25 stud drum), not as its 2 x 1 x 1 part.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")
local ServerStorage = game:GetService("ServerStorage")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage.Shared
local Server = ServerScriptService.Server
local Perks = require(Shared.Perks)
local Chefs = require(Server.Systems.Chefs)
local Kit = require(Server.World.Kit)
local Rig = require(Server.World.Rig)
local Mode = require(Server.Mode)
local Palette = require(Shared.Palette)

-- TINT is rewritten by tools/hats.py --kitchen: the hats as worn in a kitchen, each in
-- its chef's colour.
local TINT = false
local was = Mode.get()
Mode.set(if TINT then "party" else "hub")
local SceneDump = require(ServerStorage.Dev.SceneDump)

local out = { failures = {}, steps = {}, hats = {}, fit = {} }
local function check(label, ok, detail)
	if not ok then
		table.insert(
			out.failures,
			label .. (if detail ~= nil then " (" .. tostring(detail) .. ")" else "")
		)
	end
end

local stage = Instance.new("Model")
stage.Name = "Hats"
stage.Parent = Workspace

local HEAD = 1.25 -- the classic head as drawn: this wide, this tall
local SPACING = 4.5
for index, hat in Perks.hats do
	local body = Rig.plain()
	body.Name = hat.id
	for _, part in body:GetDescendants() do
		if part:IsA("BasePart") then
			part.Anchored = true
		end
	end
	-- (anchored parts are not pulled together by their joints: stand the body up by hand)
	local at = CFrame.new((index - (#Perks.hats + 1) / 2) * SPACING, 3, 0)
	local places = {
		HumanoidRootPart = CFrame.new(),
		Torso = CFrame.new(),
		Head = CFrame.new(0, 1.5, 0),
		["Right Arm"] = CFrame.new(1.5, 0, 0),
		["Left Arm"] = CFrame.new(-1.5, 0, 0),
		["Right Leg"] = CFrame.new(0.5, -2, 0),
		["Left Leg"] = CFrame.new(-0.5, -2, 0),
	}
	for name, offset in places do
		(body:FindFirstChild(name) :: BasePart).CFrame = at * offset
	end
	body.Parent = stage
	local chefColor = Palette.chefs[(index - 1) % #Palette.chefs + 1]
	Chefs.dressBody(body, chefColor, hat.id)

	local head = body:FindFirstChild("Head") :: BasePart
	local crownY = head.Position.Y + HEAD / 2
	local outfit = body:FindFirstChild("ChefOutfit")
	local main = outfit and outfit:FindFirstChild("ChefHat")
	check(hat.id .. ": it has a hat", main ~= nil)
	if main and main:IsA("BasePart") then
		check(hat.id .. ": it says which hat it is", main:GetAttribute("Hat") == hat.id)
		check(
			hat.id .. ": in a kitchen it is the chef's colour, in the plaza its own",
			main.Color == (if TINT then chefColor else hat.color),
			tostring(main.Color)
		)
		check(
			hat.id .. ": a neckerchief in the chef's colour",
			(function()
				local scarf = outfit:FindFirstChild("Kerchief")
				return scarf ~= nil and scarf:IsA("BasePart") and scarf.Color == chefColor
			end)()
		)
		-- everything worn on the head, but not the ring on the floor
		local low, high, wide = math.huge, -math.huge, 0
		for _, part in outfit:GetDescendants() do
			local worn = part.Name ~= "SeatRing"
				and part.Name ~= "Kerchief"
				and part.Name ~= "Knot"
				and part.Name ~= "Tail"
			if part:IsA("BasePart") and worn then
				local size = part.Size
				local reach = math.max(size.X, size.Y, size.Z) / 2
				low = math.min(low, part.Position.Y - size.Y / 2)
				high = math.max(high, part.Position.Y + size.Y / 2)
				local offset = part.Position - head.Position
				wide = math.max(wide, Vector2.new(offset.X, offset.Z).Magnitude + reach)
				check(hat.id .. ": nothing to bump into", not part.CanCollide, part.Name)
				check(hat.id .. ": it moves with the head", not part.Anchored, part.Name)
				check(hat.id .. ": weightless", part.Massless, part.Name)
			end
		end
		local centre = main.Position - head.Position
		out.fit[hat.id] = {
			sits = low - crownY, -- how far the lowest part is from the crown (negative: pulled down)
			tall = high - crownY,
			wide = wide,
		}
		check(hat.id .. ": it sits on the head", low - crownY <= 0.02, low - crownY)
		check(hat.id .. ": it does not cover the face", low - crownY >= -0.36, low - crownY)
		check(hat.id .. ": not a tower", high - crownY <= 2.4, high - crownY)
		check(
			hat.id .. ": centred on the head",
			Vector2.new(centre.X, centre.Z).Magnitude <= 0.2,
			Vector2.new(centre.X, centre.Z).Magnitude
		)
	end

	-- draw the head as it looks
	head.Transparency = 1
	Kit.mesh(stage, "SoftCyl", Vector3.new(HEAD, HEAD, HEAD), head.CFrame, head.Color)
	table.insert(out.hats, hat.id)
	table.insert(out.steps, hat.id)
end

out.scene = SceneDump.encode({ stage }, "hats", Color3.fromRGB(226, 232, 240))
out.spacing = SPACING
stage:Destroy()
Mode.set(was)
return out
