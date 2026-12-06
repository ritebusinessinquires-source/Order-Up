--!strict
-- Builds the hat a chef wears, out of kit meshes and Roblox's own particle textures (no
-- uploaded assets). The catalogue (Shared.Perks) says which shape, which colours and
-- which effect; how much is going on grows with the rarity:
--
--   Common     the shape and its colours, nothing else
--   Rare       a soft drift of glints
--   Epic       a coloured light, rising motes, a neon band - and for some a ribbon
--   Legendary  the hat burns, pours rainbows or wears a ring of stars: several emitters,
--              a bright light and a ribbon that follows the chef
--
-- Everything is sized for an R6 head (see the README) and placed from `top`, the crown
-- of the head. Parts come back anchored; the caller welds them to the head.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Perks = require(Shared.Perks)
local Kit = require(script.Parent.Kit)

local Hats = {}

local VIP_GOLD = Color3.fromRGB(255, 200, 64)
local WHITE = Color3.new(1, 1, 1)

local SPARKLE = "rbxasset://textures/particles/sparkles_main.dds"
local FIRE = "rbxasset://textures/particles/fire_main.dds"
local SMOKE = "rbxasset://textures/particles/smoke_main.dds"

local RAINBOW = ColorSequence.new({
	ColorSequenceKeypoint.new(0, Color3.fromRGB(255, 72, 72)),
	ColorSequenceKeypoint.new(0.17, Color3.fromRGB(255, 160, 48)),
	ColorSequenceKeypoint.new(0.34, Color3.fromRGB(255, 232, 64)),
	ColorSequenceKeypoint.new(0.51, Color3.fromRGB(88, 220, 110)),
	ColorSequenceKeypoint.new(0.68, Color3.fromRGB(72, 170, 255)),
	ColorSequenceKeypoint.new(0.85, Color3.fromRGB(150, 104, 255)),
	ColorSequenceKeypoint.new(1, Color3.fromRGB(255, 104, 200)),
})

local NEON: Kit.Options = { material = Enum.Material.Neon, shadow = false }

local function fade(peak: number): NumberSequence
	return NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0),
		NumberSequenceKeypoint.new(0.25, peak),
		NumberSequenceKeypoint.new(1, 0),
	})
end

-- Shapes --------------------------------------------------------------------------------
-- Each returns its parts, the main one first (named "ChefHat": effects hang off it).

type Builder = (parent: Instance, top: CFrame, hat: Perks.Hat, color: Color3) -> { BasePart }

local MAIN: Kit.Options = { name = "ChefHat" }

local SHAPES: { [string]: Builder } = {
	-- the pleated chef's hat
	toque = function(parent, top, _, color)
		return {
			Kit.mesh(
				parent,
				"ChefHat",
				Vector3.new(1.75, 1.5, 1.75),
				top * CFrame.new(0, 0.55, 0),
				color,
				MAIN
			),
		}
	end,
	-- a soft disc worn at a tilt, with a stalk
	beret = function(parent, top, hat, color)
		local tilt = top * CFrame.new(0.1, 0.12, 0) * CFrame.Angles(0, 0, math.rad(-9))
		return {
			Kit.mesh(
				parent,
				"Dome",
				Vector3.new(2.05, 0.66, 2.05),
				tilt * CFrame.new(0, 0.2, 0),
				color,
				MAIN
			),
			Kit.ball(parent, 0.22, tilt * CFrame.new(0, 0.6, 0), hat.accent, { name = "Stalk" }),
		}
	end,
	-- a folded paper cap, long front to back, with a stripe
	cap = function(parent, top, hat, color)
		return {
			Kit.mesh(
				parent,
				"RoundBox",
				Vector3.new(1.2, 0.78, 1.85),
				top * CFrame.new(0, 0.26, 0),
				color,
				MAIN
			),
			Kit.mesh(
				parent,
				"RoundBox",
				Vector3.new(1.26, 0.22, 1.91),
				top * CFrame.new(0, 0.14, 0),
				hat.accent,
				{ name = "Stripe" }
			),
		}
	end,
	-- a saucepan, upside down
	pot = function(parent, top, hat, color)
		return {
			Kit.mesh(
				parent,
				"Pot",
				Vector3.new(2.35, 1.15, 1.85),
				top * CFrame.new(0, 0.4, 0) * CFrame.Angles(math.pi, 0, 0),
				color,
				{ name = "ChefHat", material = Enum.Material.Metal, reflectance = 0.2 }
			),
			Kit.ball(
				parent,
				0.26,
				top * CFrame.new(0, 1.02, 0),
				hat.accent,
				{ name = "Knob", material = Enum.Material.Metal }
			),
		}
	end,
	-- brim, tall crown and a glowing band
	tophat = function(parent, top, hat, color)
		return {
			Kit.mesh(
				parent,
				"SoftCyl",
				Vector3.new(1.4, 1.5, 1.4),
				top * CFrame.new(0, 0.74, 0),
				color,
				MAIN
			),
			Kit.mesh(
				parent,
				"SoftDisc",
				Vector3.new(2.25, 0.18, 2.25),
				top * CFrame.new(0, 0.05, 0),
				color,
				{ name = "Brim" }
			),
			Kit.mesh(
				parent,
				"Torus",
				Vector3.new(1.56, 0.26, 1.56),
				top * CFrame.new(0, 0.3, 0),
				hat.accent,
				{ name = "Band", material = Enum.Material.Neon, shadow = false }
			),
		}
	end,
	-- a circlet with six points and three jewels
	crown = function(parent, top, hat, color)
		local metal: Kit.Options = { name = "Point", reflectance = 0.25 }
		local parts: { BasePart } = {
			Kit.mesh(
				parent,
				"SoftCyl",
				Vector3.new(1.55, 0.5, 1.55),
				top * CFrame.new(0, 0.2, 0),
				color,
				{ name = "ChefHat", reflectance = 0.25 }
			),
		}
		for index = 0, 5 do
			local around = top * CFrame.Angles(0, index * math.pi / 3, 0)
			table.insert(
				parts,
				Kit.mesh(
					parent,
					"Cone",
					Vector3.new(0.42, 0.62, 0.42),
					around * CFrame.new(0, 0.7, -0.56),
					color,
					metal
				)
			)
			if index % 2 == 0 then
				table.insert(
					parts,
					Kit.ball(
						parent,
						0.24,
						around * CFrame.new(0, 0.22, -0.78),
						hat.accent,
						{ name = "Jewel", material = Enum.Material.Neon, shadow = false }
					)
				)
			end
		end
		return parts
	end,
}

-- Effects -------------------------------------------------------------------------------

local function emitter(parent: Instance, name: string, texture: string): ParticleEmitter
	local particles = Instance.new("ParticleEmitter")
	particles.Name = name
	particles.Texture = texture
	particles.LightEmission = 0.8
	particles.Rotation = NumberRange.new(0, 360)
	particles.RotSpeed = NumberRange.new(-60, 60)
	particles.SpreadAngle = Vector2.new(180, 180)
	particles.LockedToPart = false
	particles.Parent = parent
	return particles
end

-- Glints drifting off the hat.
local function glints(main: BasePart, color: Color3, rate: number, size: number)
	local particles = emitter(main, "Glints", SPARKLE)
	particles.Color = ColorSequence.new(WHITE, color)
	particles.Size = fade(size)
	particles.Lifetime = NumberRange.new(0.7, 1.2)
	particles.Rate = rate
	particles.Speed = NumberRange.new(0.4, 1.1)
end

-- Bright specks rising from the hat.
local function motes(main: BasePart, color: Color3, rate: number)
	local particles = emitter(main, "Motes", SPARKLE)
	particles.Color = ColorSequence.new(color, WHITE)
	particles.LightEmission = 1
	particles.Size = fade(0.34)
	particles.Lifetime = NumberRange.new(0.9, 1.5)
	particles.Rate = rate
	particles.Speed = NumberRange.new(1, 2.2)
	particles.EmissionDirection = Enum.NormalId.Top
	particles.SpreadAngle = Vector2.new(35, 35)
	particles.Acceleration = Vector3.new(0, 1.5, 0)
end

-- A ribbon behind the hat while the chef moves.
local function ribbon(main: BasePart, color: ColorSequence, height: number, lifetime: number)
	local upper = Kit.attachment(main, "RibbonTop", Vector3.new(0, height / 2, 0))
	local lower = Kit.attachment(main, "RibbonBottom", Vector3.new(0, -height / 2, 0))
	local trail = Instance.new("Trail")
	trail.Name = "Ribbon"
	trail.Attachment0 = upper
	trail.Attachment1 = lower
	trail.Color = color
	trail.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.15),
		NumberSequenceKeypoint.new(1, 1),
	})
	trail.WidthScale = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 1),
		NumberSequenceKeypoint.new(1, 0.2),
	})
	trail.Lifetime = lifetime
	trail.MinLength = 0.05
	trail.LightEmission = 1
	trail.FaceCamera = true
	trail.Parent = main
end

local function neonRing(parent: Instance, top: CFrame, y: number, width: number, color: Color3)
	return Kit.mesh(
		parent,
		"Torus",
		Vector3.new(width, 0.2, width),
		top * CFrame.new(0, y, 0),
		color,
		{ name = "Glow", material = Enum.Material.Neon, shadow = false }
	)
end

type Dresser = (parent: Instance, top: CFrame, hat: Perks.Hat, main: BasePart) -> { BasePart }

local EFFECTS: { [string]: Dresser } = {
	none = function()
		return {}
	end,

	-- Rare
	sparkle = function(_, _, hat, main)
		glints(main, hat.accent, 4, 0.4)
		return {}
	end,

	-- Epic
	glow = function(parent, top, hat, main)
		Kit.light(main, hat.accent, 1.4, 10)
		motes(main, hat.accent, 9)
		return { neonRing(parent, top, 0.3, 1.34, hat.accent) }
	end,
	trail = function(_, _, hat, main)
		Kit.light(main, hat.accent, 1.4, 10)
		motes(main, hat.accent, 6)
		ribbon(main, ColorSequence.new(hat.accent), 1.2, 0.55)
		return {}
	end,

	-- Legendary
	flames = function(parent, top, hat, main)
		local crest = Kit.attachment(main, "Crest", Vector3.new(0, 0.35, 0))
		local fire = emitter(crest, "Flames", FIRE)
		fire.Color = ColorSequence.new({
			ColorSequenceKeypoint.new(0, Color3.fromRGB(255, 236, 140)),
			ColorSequenceKeypoint.new(0.4, hat.accent),
			ColorSequenceKeypoint.new(1, Color3.fromRGB(200, 40, 24)),
		})
		fire.LightEmission = 0.9
		fire.Size = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 0.9),
			NumberSequenceKeypoint.new(0.3, 1.25),
			NumberSequenceKeypoint.new(1, 0.15),
		})
		fire.Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 0.2),
			NumberSequenceKeypoint.new(0.7, 0.4),
			NumberSequenceKeypoint.new(1, 1),
		})
		fire.Lifetime = NumberRange.new(0.5, 0.9)
		fire.Rate = 24
		fire.Speed = NumberRange.new(2.4, 4)
		fire.EmissionDirection = Enum.NormalId.Top
		fire.SpreadAngle = Vector2.new(16, 16)
		fire.RotSpeed = NumberRange.new(-120, 120)

		local embers = emitter(crest, "Embers", SPARKLE)
		embers.Color = ColorSequence.new(Color3.fromRGB(255, 220, 120), hat.accent)
		embers.LightEmission = 1
		embers.Size = fade(0.22)
		embers.Lifetime = NumberRange.new(1, 1.7)
		embers.Rate = 7
		embers.Speed = NumberRange.new(3, 5)
		embers.EmissionDirection = Enum.NormalId.Top
		embers.SpreadAngle = Vector2.new(40, 40)
		embers.Acceleration = Vector3.new(0, 2, 0)
		embers.Drag = 1.2

		local smoke = emitter(crest, "Smoke", SMOKE)
		smoke.Color = ColorSequence.new(Color3.fromRGB(70, 60, 60))
		smoke.LightEmission = 0
		smoke.Size = NumberSequence.new(0.5, 1.5)
		smoke.Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 0.75),
			NumberSequenceKeypoint.new(1, 1),
		})
		smoke.Lifetime = NumberRange.new(1.1, 1.6)
		smoke.Rate = 3
		smoke.Speed = NumberRange.new(2.5, 3.5)
		smoke.EmissionDirection = Enum.NormalId.Top
		smoke.SpreadAngle = Vector2.new(12, 12)

		Kit.light(main, hat.accent, 2.2, 13)
		ribbon(
			main,
			ColorSequence.new(Color3.fromRGB(255, 220, 120), Color3.fromRGB(220, 60, 30)),
			1.3,
			0.6
		)
		return { neonRing(parent, top, 0.3, 1.34, hat.accent) }
	end,
	rainbow = function(parent, top, hat, main)
		local crest = Kit.attachment(main, "Crest", Vector3.new(0, 0.6, 0))
		-- a fountain of confetti that changes colour as it falls
		local confetti = emitter(crest, "Confetti", SPARKLE)
		confetti.Color = RAINBOW
		confetti.LightEmission = 0.9
		confetti.Size = fade(0.42)
		confetti.Lifetime = NumberRange.new(1.1, 1.6)
		confetti.Rate = 16
		confetti.Speed = NumberRange.new(4, 6.5)
		confetti.EmissionDirection = Enum.NormalId.Top
		confetti.SpreadAngle = Vector2.new(32, 32)
		confetti.Acceleration = Vector3.new(0, -9, 0)
		confetti.RotSpeed = NumberRange.new(-220, 220)
		glints(main, hat.accent, 5, 0.45)
		Kit.light(main, Color3.fromRGB(255, 214, 240), 1.8, 12)
		ribbon(main, RAINBOW, 1.5, 0.9)
		-- the souffle's stripes
		local stripes = {
			{ y = 0.42, width = 1.5, color = Color3.fromRGB(255, 96, 96) },
			{ y = 0.7, width = 1.74, color = Color3.fromRGB(255, 220, 72) },
			{ y = 0.98, width = 1.74, color = Color3.fromRGB(88, 220, 110) },
			{ y = 1.2, width = 1.46, color = Color3.fromRGB(92, 172, 255) },
		}
		local parts: { BasePart } = {}
		for _, stripe in stripes do
			table.insert(parts, neonRing(parent, top, stripe.y, stripe.width, stripe.color))
		end
		return parts
	end,
	stars = function(parent, top, hat, main)
		-- five stars standing in a ring round the head, each twinkling
		local parts: { BasePart } = {}
		for index = 0, 4 do
			local around = top * CFrame.Angles(0, index * math.pi * 2 / 5 + math.pi / 5, 0)
			local star = Kit.mesh(
				parent,
				"Star",
				Vector3.new(0.56, 0.56, 0.16),
				around * CFrame.new(0, 0.95, -1.5),
				Color3.fromRGB(255, 232, 120),
				NEON
			)
			local twinkle = emitter(star, "Twinkle", SPARKLE)
			twinkle.Color = ColorSequence.new(WHITE, hat.color)
			twinkle.LightEmission = 1
			twinkle.Size = fade(0.5)
			twinkle.Lifetime = NumberRange.new(0.5, 0.9)
			twinkle.Rate = 3
			twinkle.Speed = NumberRange.new(0.1, 0.5)
			twinkle.LockedToPart = true
			table.insert(parts, star)
		end
		motes(main, hat.color, 8)
		glints(main, Color3.fromRGB(255, 244, 196), 5, 0.5)
		Kit.light(main, hat.color, 2.2, 13)
		ribbon(main, ColorSequence.new(Color3.fromRGB(255, 240, 170), hat.color), 1.4, 0.8)
		return parts
	end,
}

-- Builds the hat with id `hatId` (anything unknown gives the plain toque) on a head whose
-- crown is at `top`. A VIP's plain toque is golden, as it always was. Returns the parts,
-- main one first, anchored and unwelded.
function Hats.build(parent: Instance, top: CFrame, hatId: unknown, vip: boolean): { BasePart }
	local hat = Perks.hatOrDefault(hatId)
	local color = if vip and hat.id == Perks.DEFAULT_HAT then VIP_GOLD else hat.color
	local parts = (SHAPES[hat.shape] or SHAPES.toque)(parent, top, hat, color)
	local main = parts[1]
	main:SetAttribute("Hat", hat.id)
	main:SetAttribute("Rarity", hat.rarity)
	for _, part in (EFFECTS[hat.effect] or EFFECTS.none)(parent, top, hat, main) do
		table.insert(parts, part)
	end
	return parts
end

return Hats
