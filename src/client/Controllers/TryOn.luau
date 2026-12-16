--!strict
-- The Midas Toque in the plaza: a chef who does not own it has it on their own head (on
-- their screen only - everybody else still sees the hat they really wear), with a card
-- beside it saying how many of the 200 have been sold and what it costs.
--
-- The hat is a copy of the sample the server keeps in ReplicatedStorage.HatSamples
-- (see Systems/Limited), welded where the server would put it. The hat they really
-- wear (parts marked HatPart) is hidden here while it is on. "Take off" puts theirs back
-- for as long as they stay; buying the pass makes it theirs for real.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Catalog = require(Shared.Perks)
local Palette = require(Shared.Palette)
local Store = require(Shared.Store)
local Local = require(script.Parent.Parent.Local)
local State = require(script.Parent.Parent.State)
local Sticker = require(script.Parent.Parent.UI.Sticker)
local Audio = require(script.Parent.Audio)
local Perks = require(script.Parent.Perks)
local Shop = require(script.Parent.Shop)

local TryOn = {}

local UI = Palette.ui
local HAT_ID = "midas"
local GOLD = Color3.fromRGB(255, 196, 52)
local GOLD_DARK = Color3.fromRGB(196, 128, 20)
local WIDTH, HEIGHT = 250, 156
local CHECK_EVERY = 0.5 -- seconds between looks at the chef (respawns, a new outfit)

type Card = {
	root: Frame,
	count: TextLabel,
	buy: Sticker.Button,
	toggle: Sticker.Button,
}

local card: Card? = nil
local takenOff = false

-- What is on now: the copy, the head it is on, the outfit whose hat it hides, and what
-- was switched off there (to switch back on).
local worn: Model? = nil
local wornOutfit: Instance? = nil
local hidden: { { object: Instance, property: string, value: any } } = {}

local hat = Catalog.hat(HAT_ID)
local pass = if hat and hat.pass then Store.pass(hat.pass) else nil

function TryOn.card(): Card?
	return card
end

function TryOn.wearing(): boolean
	return worn ~= nil and worn.Parent ~= nil
end

-- How many have been sold (from the server), or nil before it is known.
function TryOn.sold(): number?
	if not hat or not hat.pass then
		return nil
	end
	local count = ReplicatedStorage:GetAttribute("Limited_" .. hat.pass)
	return if typeof(count) == "number" then count else nil
end

function TryOn.soldOut(): boolean
	local sold = TryOn.sold()
	return hat ~= nil and hat.limited ~= nil and sold ~= nil and sold >= hat.limited
end

local function owned(): boolean
	return Perks.owned()[HAT_ID] == true
		or (hat ~= nil and hat.pass ~= nil and State.passes()[hat.pass] == true)
end

-- Should the hat be on (and the card up) right now?
local function shown(): boolean
	return hat ~= nil and State.phase() == "hub" and not owned()
end

local function remember(object: Instance, property: string, value: any)
	table.insert(
		hidden,
		{ object = object, property = property, value = (object :: any)[property] }
	);
	(object :: any)[property] = value
end

local function takeOff()
	if worn then
		worn:Destroy()
		worn = nil
	end
	for _, entry in hidden do
		if entry.object.Parent then
			(entry.object :: any)[entry.property] = entry.value
		end
	end
	table.clear(hidden)
	wornOutfit = nil
end

local function putOn()
	local character = Local.character()
	local head = character and character:FindFirstChild("Head")
	local outfit = character and character:FindFirstChild("ChefOutfit")
	local samples = ReplicatedStorage:FindFirstChild("HatSamples")
	local sample = samples and samples:FindFirstChild(HAT_ID)
	if not (character and head and head:IsA("BasePart") and outfit and sample) then
		return
	end
	local crown = outfit:GetAttribute("Crown")
	if typeof(crown) ~= "number" then
		return
	end
	-- the hat they really wear, out of sight on this screen
	for _, part in outfit:GetDescendants() do
		if part:IsA("BasePart") and part:GetAttribute("HatPart") then
			remember(part, "Transparency", 1)
			for _, child in part:GetDescendants() do
				if
					child:IsA("ParticleEmitter")
					or child:IsA("Trail")
					or child:IsA("Light")
					or child:IsA("Beam")
				then
					remember(child, "Enabled", false)
				end
			end
		end
	end
	local top = head.CFrame * CFrame.new(0, crown, 0)
	local copy = sample:Clone() :: Model
	copy.Name = "TryOnHat"
	for _, part in copy:GetDescendants() do
		if part:IsA("BasePart") then
			part.CFrame = top * part.CFrame -- (the sample was built with its crown at the origin)
			part.Anchored = false
			local weld = Instance.new("WeldConstraint")
			weld.Part0 = head
			weld.Part1 = part
			weld.Parent = part
		end
	end
	copy.Parent = character
	worn = copy
	wornOutfit = outfit
end

-- Puts the hat on or takes it off to match what should be, and keeps it on the chef
-- they are now (a respawn or a change of hat builds a new outfit).
local function check()
	local want = shown() and not takenOff
	if not want then
		if worn or #hidden > 0 then
			takeOff()
		end
		return
	end
	local character = Local.character()
	local outfit = character and character:FindFirstChild("ChefOutfit")
	if worn and worn.Parent == character and outfit == wornOutfit then
		return
	end
	takeOff()
	putOn()
end

local function refresh()
	local view = card
	if not view or not hat then
		return
	end
	view.root.Visible = shown()
	local sold = TryOn.sold()
	local limit = hat.limited or 0
	view.count.Text = if sold
		then string.format("LIMITED  %d/%d", math.min(sold, limit), limit)
		else string.format("LIMITED  - only %d", limit)
	local forSale = pass ~= nil and pass.id > 0
	if TryOn.soldOut() then
		view.buy.setText("SOLD OUT")
		view.buy.setEnabled(false)
	elseif forSale and pass then
		view.buy.setText("R$" .. Shop.price(pass.id, pass.price))
		view.buy.setEnabled(true)
	else
		view.buy.setText("Soon")
		view.buy.setEnabled(false)
	end
	view.toggle.setText(if takenOff then "Try on" else "Take off")
	check()
end

function TryOn.buy()
	if pass and pass.id > 0 and not TryOn.soldOut() and shown() then
		Shop.offer("pass", pass.key)
	end
end

function TryOn.toggle()
	takenOff = not takenOff
	Audio.play("ui_toggle", 0.05)
	refresh()
end

function TryOn.init()
	if not hat then
		return
	end
	local root, scale = Sticker.screen(Local.screen("OrderUpTryOn", 6), "TryOn")
	local frame, face = Sticker.card(root, {
		name = "Card",
		size = UDim2.fromOffset(WIDTH, HEIGHT),
		position = UDim2.new(0, 16, 0.5, 40),
		anchor = Vector2.new(0, 0.5),
		color = GOLD,
		shade = GOLD_DARK,
		radius = 18,
		depth = 6,
		visible = false,
	})
	Sticker.text(face, {
		name = "Title",
		text = string.upper(hat.name),
		size = UDim2.new(1, -20, 0, 30),
		position = UDim2.fromOffset(10, 6),
		textSize = 26,
		font = Sticker.TITLE,
		textColor = UI.white,
		outline = 2,
		z = 3,
	})
	local badge = Sticker.frame(face, {
		name = "Badge",
		size = UDim2.new(1, -40, 0, 30),
		position = UDim2.new(0.5, 0, 0, 40),
		anchor = Vector2.new(0.5, 0),
		color = UI.tomato,
		z = 3,
	})
	Sticker.corner(badge, 15)
	Sticker.stroke(badge, 2)
	local count = Sticker.text(badge, {
		name = "Count",
		text = "LIMITED",
		textSize = 19,
		font = Sticker.TITLE,
		textColor = UI.white,
		z = 4,
	})
	Sticker.text(face, {
		name = "Note",
		text = "You're trying it on - only you can see it",
		size = UDim2.new(1, -16, 0, 20),
		position = UDim2.fromOffset(8, 74),
		textSize = 13,
		textColor = UI.ink,
		z = 3,
	})
	local buy = Sticker.button(face, {
		name = "Buy",
		text = "Soon",
		textSize = 20,
		size = UDim2.new(0.5, -14, 0, 44),
		position = UDim2.fromOffset(10, 98),
		color = UI.mint,
		radius = 12,
		depth = 4,
		onActivated = TryOn.buy,
	})
	local toggle = Sticker.button(face, {
		name = "Toggle",
		text = "Take off",
		textSize = 18,
		size = UDim2.new(0.5, -14, 0, 44),
		position = UDim2.new(0.5, 4, 0, 98),
		color = UI.paper,
		radius = 12,
		depth = 4,
		onActivated = TryOn.toggle,
	})
	card = { root = frame, count = count, buy = buy, toggle = toggle }

	Local.onViewport(function(viewport)
		Sticker.setFit(root, scale, Sticker.fit(viewport))
	end)
	State.Changed:Connect(function(name)
		if name == "Phase" or name == "Passes" then
			refresh()
		end
	end)
	Local.attributes():GetAttributeChangedSignal("Hats"):Connect(refresh)
	if hat.pass then
		ReplicatedStorage:GetAttributeChangedSignal("Limited_" .. hat.pass):Connect(refresh)
	end
	refresh()
end

function TryOn.start()
	if not hat then
		return
	end
	while true do
		task.wait(CHECK_EVERY)
		refresh() -- (also picks up the live price once the shop has it)
	end
end

-- For tests.
function TryOn._debug()
	return {
		check = check,
		refresh = refresh,
		setTakenOff = function(value: boolean)
			takenOff = value
			refresh()
		end,
	}
end

return TryOn
