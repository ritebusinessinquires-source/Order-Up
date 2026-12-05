--!strict
-- One place for every colour in the game: kitchen themes, food, and UI.

local Types = require(script.Parent.Types)

local rgb = Color3.fromRGB

export type Lighting = {
	clockTime: number,
	brightness: number,
	ambient: Color3,
	outdoorAmbient: Color3,
	colorShiftTop: Color3,
	exposure: number,
	saturation: number,
	contrast: number,
	tint: Color3,
	haze: number,
	hazeColor: Color3,
}

export type Theme = {
	floorA: Color3,
	floorB: Color3,
	counter: Color3,
	counterDark: Color3,
	top: Color3,
	accent: Color3,
	accent2: Color3,
	ground: Color3,
	groundEdge: Color3,
	backdrop: Color3,
	rail: Color3,
	signature: Color3, -- the one colour that stands for this kitchen in menus
	lighting: Lighting,
}

local Palette = {}

Palette.ui = table.freeze({
	ink = rgb(42, 27, 61),
	inkSoft = rgb(92, 74, 112),
	paper = rgb(255, 248, 232),
	paperShade = rgb(240, 226, 200),
	white = rgb(255, 255, 255),
	tomato = rgb(238, 82, 72),
	tomatoDark = rgb(186, 48, 58),
	sun = rgb(255, 198, 56),
	sunDark = rgb(226, 148, 30),
	mint = rgb(84, 204, 164),
	mintDark = rgb(40, 150, 124),
	sky = rgb(92, 172, 255),
	skyDark = rgb(52, 116, 214),
	grape = rgb(150, 110, 232),
	night = rgb(30, 22, 48),
})

-- Chef colours, by seat number.
Palette.chefs = table.freeze({
	rgb(238, 82, 72),
	rgb(92, 172, 255),
	rgb(255, 198, 56),
	rgb(84, 204, 164),
})

-- Queue colours in the plaza, by party size (solo, duo, trio).
Palette.queues = table.freeze({
	rgb(255, 198, 56),
	rgb(92, 172, 255),
	rgb(238, 82, 72),
})

Palette.food = table.freeze({
	bun = rgb(238, 172, 92),
	bunLight = rgb(248, 206, 140),
	tortilla = rgb(244, 220, 166),
	noodleDry = rgb(250, 234, 178),
	noodle = rgb(255, 214, 104),
	broth = rgb(236, 168, 88),
	pattyRaw = rgb(236, 120, 128),
	patty = rgb(132, 76, 48),
	steakRaw = rgb(216, 72, 88),
	steak = rgb(124, 66, 44),
	cheese = rgb(255, 204, 64),
	eggShell = rgb(255, 242, 222),
	eggWhite = rgb(255, 252, 244),
	yolk = rgb(255, 180, 44),
	lettuce = rgb(124, 200, 84),
	lettuceLight = rgb(160, 222, 104),
	mushroomCap = rgb(198, 142, 104),
	mushroomStem = rgb(248, 236, 214),
	pepper = rgb(255, 150, 44),
	tomato = rgb(232, 62, 54),
	tomatoLight = rgb(250, 120, 100),
	stem = rgb(84, 168, 80),
	scallion = rgb(100, 192, 96),
	scallionWhite = rgb(240, 248, 226),
	burnt = rgb(52, 46, 52),
	plate = rgb(252, 250, 244),
	bowl = rgb(86, 132, 220),
	grime = rgb(150, 112, 74),
	wood = rgb(218, 160, 98),
	woodLight = rgb(238, 198, 138),
	woodDark = rgb(160, 104, 64),
	steel = rgb(188, 196, 212),
	steelDark = rgb(74, 72, 88),
	water = rgb(112, 204, 244),
	gold = rgb(255, 204, 64),
	rubber = rgb(62, 58, 74),
	ember = rgb(255, 120, 40),
})

-- Lighting values are calibrated against a capture of the diner in the live client. With
-- the sun nearly overhead, an upward face renders at about
--   albedo * (ambient share + 0.93 * sun share)
-- and the original numbers (brightness 2.6, ambient ~155) put that at ~1.5, clipping every
-- floor and counter top to white, while camera-facing sides sat at ~0.97. These aim for
-- ~0.95 on tops and ~0.72 on sides. Lower suns light west faces hardest, hence the earlier
-- clock times than "dusk" would suggest; the colour grade carries the mood instead.
local THEMES: { [Types.ThemeId]: Theme } = {
	diner = {
		floorA = rgb(255, 244, 222),
		floorB = rgb(126, 216, 198),
		counter = rgb(236, 96, 88),
		counterDark = rgb(196, 66, 70),
		top = rgb(255, 250, 240),
		accent = rgb(255, 198, 56),
		accent2 = rgb(92, 172, 255),
		ground = rgb(132, 208, 112),
		groundEdge = rgb(98, 172, 98),
		backdrop = rgb(150, 218, 242),
		rail = rgb(255, 250, 240),
		signature = rgb(236, 96, 88),
		lighting = {
			clockTime = 13.4,
			brightness = 1.2,
			ambient = rgb(120, 116, 122),
			outdoorAmbient = rgb(128, 126, 132),
			colorShiftTop = rgb(255, 244, 220),
			exposure = 0,
			saturation = 0.16,
			contrast = 0.04,
			tint = rgb(255, 252, 246),
			haze = 0.6,
			hazeColor = rgb(214, 238, 250),
		},
	},
	market = {
		floorA = rgb(132, 118, 190),
		floorB = rgb(104, 92, 160),
		counter = rgb(44, 150, 156),
		counterDark = rgb(30, 110, 124),
		top = rgb(240, 190, 128),
		accent = rgb(255, 96, 120),
		accent2 = rgb(255, 208, 84),
		ground = rgb(80, 68, 130),
		groundEdge = rgb(56, 46, 98),
		backdrop = rgb(34, 26, 66),
		rail = rgb(255, 208, 84),
		signature = rgb(124, 104, 196),
		-- Dusk, not night: the sun stays up so the kitchen keeps its shadows and
		-- reads clearly, and the colour grade supplies the evening mood.
		lighting = {
			clockTime = 15.0,
			brightness = 1.3,
			ambient = rgb(117, 107, 150),
			outdoorAmbient = rgb(112, 104, 147),
			colorShiftTop = rgb(214, 188, 255),
			exposure = 0,
			saturation = 0.18,
			contrast = 0.05,
			tint = rgb(240, 232, 255),
			haze = 1.4,
			hazeColor = rgb(96, 78, 150),
		},
	},
	canyon = {
		floorA = rgb(250, 214, 160),
		floorB = rgb(236, 172, 116),
		counter = rgb(48, 178, 178),
		counterDark = rgb(32, 134, 144),
		top = rgb(255, 238, 206),
		accent = rgb(238, 82, 72),
		accent2 = rgb(255, 198, 56),
		ground = rgb(232, 150, 96),
		groundEdge = rgb(198, 110, 78),
		backdrop = rgb(255, 196, 150),
		rail = rgb(160, 104, 64),
		signature = rgb(232, 138, 72),
		lighting = {
			clockTime = 14.8,
			brightness = 1.3,
			ambient = rgb(122, 101, 94),
			outdoorAmbient = rgb(127, 108, 101),
			colorShiftTop = rgb(255, 206, 150),
			exposure = 0,
			saturation = 0.18,
			contrast = 0.04,
			tint = rgb(255, 246, 236),
			haze = 0.8,
			hazeColor = rgb(255, 214, 180),
		},
	},
	-- The plaza where everyone meets: a sunny food court in the diner's colours.
	plaza = {
		floorA = rgb(255, 240, 214),
		floorB = rgb(255, 216, 158),
		counter = rgb(236, 96, 88),
		counterDark = rgb(196, 66, 70),
		top = rgb(255, 250, 240),
		accent = rgb(255, 198, 56),
		accent2 = rgb(92, 172, 255),
		ground = rgb(126, 204, 116),
		groundEdge = rgb(94, 168, 100),
		backdrop = rgb(158, 222, 244),
		rail = rgb(255, 250, 240),
		signature = rgb(255, 198, 56),
		lighting = {
			clockTime = 14.0,
			brightness = 1.25,
			ambient = rgb(122, 116, 116),
			outdoorAmbient = rgb(130, 126, 128),
			colorShiftTop = rgb(255, 240, 212),
			exposure = 0,
			saturation = 0.18,
			contrast = 0.04,
			tint = rgb(255, 251, 243),
			haze = 0.6,
			hazeColor = rgb(220, 238, 248),
		},
	},
}

function Palette.theme(id: Types.ThemeId): Theme
	return THEMES[id] or THEMES.diner
end

function Palette.lerp(a: Color3, b: Color3, t: number): Color3
	return a:Lerp(b, t)
end

return Palette
