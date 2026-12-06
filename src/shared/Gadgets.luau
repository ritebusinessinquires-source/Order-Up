--!strict
-- Kitchen gadgets: four things that sit on spare counters in every kitchen and do
-- something for the chef who walks up and presses a button. Each needs a game pass or a
-- charge bought with Robux (Store says what those are and what they cost); the server
-- checks that before anything happens. Replicated to clients, for the prompts and tags.

export type Gadget = {
	id: string,
	name: string,
	verb: string, -- the prompt for a chef who may use it
	text: string, -- what it does, in a few words
	pass: string?, -- Store pass key: owners use it as often as its rest allows
	charge: string?, -- wallet item used up by each press...
	product: string?, -- ...and the Store product that sells more
	rest: number, -- seconds before it can be used again (by anyone)
	lasts: number, -- seconds its effect lasts (0: instant)
	anytime: boolean, -- also works in the kitchen lobby, outside a round
	troll: boolean,
	color: Color3,
}

local Gadgets = {}

Gadgets.LUCKY_TIPS = 2 -- Lucky Cat: tips are multiplied by this...
Gadgets.CALM = 12 -- Dinner Bell: seconds every open ticket gets back
Gadgets.FLIP = 4 -- Rubber Chicken: seconds the other chefs' controls stay flipped

Gadgets.list = table.freeze({
	{
		id = "cat",
		name = "Lucky Cat",
		verb = "Pat",
		text = "Double tips for 20s",
		pass = "lucky_cat",
		rest = 60,
		lasts = 20,
		anytime = false,
		troll = false,
		color = Color3.fromRGB(255, 198, 56),
	},
	{
		id = "bell",
		name = "Dinner Bell",
		verb = "Ring",
		text = "+12s on every ticket",
		charge = "bell",
		product = "gadget_bell",
		rest = 8,
		lasts = 0,
		anytime = false,
		troll = false,
		color = Color3.fromRGB(255, 182, 72),
	},
	{
		id = "spray",
		name = "Sparkle Spray",
		verb = "Spray",
		text = "Cleans every dirty plate",
		charge = "spray",
		product = "gadget_spray",
		rest = 5,
		lasts = 0,
		anytime = false,
		troll = false,
		color = Color3.fromRGB(111, 214, 242),
	},
	{
		id = "chicken",
		name = "Rubber Chicken",
		verb = "Squeeze",
		text = "Flips the other chefs' controls",
		pass = "prankster",
		rest = 20,
		lasts = 4,
		anytime = true,
		troll = true,
		color = Color3.fromRGB(184, 224, 74),
	},
} :: { Gadget })

function Gadgets.get(id: string): Gadget?
	for _, gadget in Gadgets.list do
		if gadget.id == id then
			return gadget
		end
	end
	return nil
end

return Gadgets
