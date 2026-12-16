--!strict
-- Tunable gameplay values. NOTE: replicated to clients, so nothing secret here,
-- and the server never trusts a client-reported value from this file.

return table.freeze({
	CELL = 4, -- studs per kitchen grid cell
	COUNTER_HEIGHT = 3.4,

	-- Interaction
	REACH = 4.6, -- how far ahead of the chef a station may be to get highlighted
	SHOUTS = table.freeze({ "plates", "wash", "fire", "chop" }), -- the quick chat's calls
	SERVER_REACH = 9, -- generous server-side distance check (studs)
	USE_LEASH = 8.5, -- walk further than this from a board/sink and you stop working

	-- Movement
	WALK_SPEED = 19, -- chefs walk; there is no jumping and no dashing
	ICE_GRIP = 2.4, -- how quickly a chef's feet catch up with the stick on ice (per second)
	TILT_DRIFT = 0.22, -- how hard a leaning deck pushes a chef, as a fraction of a full walk
	TILT_ROLL = 4.5, -- degrees the camera rolls with the deck

	-- Kitchen timings (seconds)
	CHOP_TIME = 2.2,
	WASH_TIME = 2.4,
	BELT_STEP = 1.1,
	SLIDE_STEP = 0.8, -- seconds between slides of a loose item on a leaning deck
	FLARE_HEAT = 2, -- how much faster a flaring stove cooks, and burns
	PLATE_RETURN_DELAY = 5,
	BURN_WARN_AT = 0.45, -- fraction of the burn window when the alarm starts
	FIRE = true, -- food left to burn sets its burner alight (false: it only goes black)
	FIRE_SPREAD = 8, -- seconds before an untended fire catches the next worktop along
	DOUSE_TIME = 1.4, -- seconds of spraying that put one fire out

	-- Orders and scoring
	FIRST_ORDER_DELAY = 1.5,
	SECOND_ORDER_DELAY = 6,
	PATIENCE_BASE = 38,
	PATIENCE_PER_PART = 9,
	-- How a round bends to the party (index = number of chefs) and to the kitchen's
	-- difficulty (index = 1 easy, 2 medium, 3 hard). See Levels.scaling.
	PATIENCE_BY_CHEFS = table.freeze({ 1.25, 1.1, 1, 0.92 }),
	PATIENCE_BY_DIFFICULTY = table.freeze({ 1.08, 1, 0.92, 0.86 }),
	-- How much custom a party brings, against a solo chef (index = chefs). Four chefs get
	-- a little more than their share: a full kitchen is quicker than four times one chef.
	ORDER_RATE_BY_CHEFS = table.freeze({ 1, 1.55, 2.1, 2.8 }),
	EXTRA_PLATES_BY_CHEFS = table.freeze({ 0, 0, 0, 1 }), -- more plates on the rack
	RAIL_BASE = 2, -- open tickets allowed = this + chefs, up to the kitchen's limit
	TIP_FRACTION = 0.35, -- most a quick dish tips, as a fraction of its price...
	TIP_MULTIPLIER_MAX = 4, -- ...times up to this, for serving tickets in the order they came
	EXPIRE_PENALTY = 10,
	-- Star targets against a solo chef's (index = chefs). They follow what a party of the
	-- same skill scores in tests/balance: about 1.8, 2.1 and 2.3 times a solo chef (the
	-- boards, stoves and plates are shared, so four chefs are far from four times one),
	-- with a little on top for three and four, who can do better than that by teamwork.
	STAR_SCALE_BY_CHEFS = table.freeze({ 1, 1.75, 2.2, 2.6 }),

	-- Plaza queues
	QUEUE_SIZES = table.freeze({ 1, 1, 2, 2, 3, 3, 4, 4 }), -- one walk-in queue per entry
	QUEUE_COUNTDOWN = 5, -- seconds between a queue filling up and leaving
	QUEUE_START_DELAY = 3, -- seconds when the leader starts early
	QUEUE_AUTO_START = 20, -- seconds a queue waits for more chefs, then leaves with who it has
	QUEUE_RADIUS = 5.2, -- studs: stand inside this circle to be in the queue
	QUEUE_SCAN = 0.15, -- seconds between checks of who stands where
	HUB_PLAYERS = 24, -- public plaza servers are sized for this many (place setting)

	-- Round flow
	COUNTDOWN = 4,
	MAX_STARS = 5, -- a kitchen's three, and Inferno's two bonus stars (see Modes)
	RESULTS_HOLD = 4, -- seconds before results buttons unlock
	MAX_PLAYERS = 4,
	TIME_LOW = 30,

	-- Coins, boosts and passes (what they cost is in Store, which is generated)
	COINS_SCORE_DIVISOR = 8, -- a chef takes home one coin per this many points...
	COINS_PER_STAR = 10, -- ...plus this for every star
	VIP_COINS = 1.25, -- VIP Chef pass: coin multiplier
	DOUBLE_COINS = 2, -- Double Coins pass: coin multiplier (stacks with VIP)
	PRO_KNIVES = 1.25, -- Pro Knives pass: that chef's own chopping and washing speed
	BOOST_TIME = 30, -- Extra Time: seconds added to the round
	BOOST_PATIENCE = 1.25, -- Patient Customers: how much longer orders wait
	BOOST_PREP = 1.5, -- Speedy Prep: everyone's chopping and washing speed

	DATASTORE = "OrderUp_Profile_v1",

	-- CollectionService tags the client uses to find kitchen objects as they replicate
	TAG_STATION = "OrderUpStation",
	TAG_DRIFT = "OrderUpDrift", -- scenery the clients keep moving (see World/Backdrops)
	TAG_ITEM = "OrderUpItem",
	TAG_PAD = "OrderUpQueue",
})
