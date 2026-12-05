--!strict
-- Tunable gameplay values. NOTE: replicated to clients, so nothing secret here,
-- and the server never trusts a client-reported value from this file.

return table.freeze({
	CELL = 4, -- studs per kitchen grid cell
	COUNTER_HEIGHT = 3.4,

	-- Interaction
	REACH = 4.6, -- how far ahead of the chef a station may be to get highlighted
	SERVER_REACH = 9, -- generous server-side distance check (studs)
	USE_LEASH = 8.5, -- walk further than this from a board/sink and you stop working

	-- Movement
	WALK_SPEED = 19,
	DASH_SPEED = 62,
	DASH_TIME = 0.16,
	DASH_COOLDOWN = 0.9,

	-- Kitchen timings (seconds)
	CHOP_TIME = 2.2,
	WASH_TIME = 2.4,
	BELT_STEP = 1.1,
	PLATE_RETURN_DELAY = 5,
	BURN_WARN_AT = 0.45, -- fraction of the burn window when the alarm starts

	-- Orders and scoring
	FIRST_ORDER_DELAY = 1.5,
	SECOND_ORDER_DELAY = 6,
	PATIENCE_BASE = 38,
	PATIENCE_PER_PART = 9,
	SOLO_PATIENCE_BONUS = 1.25,
	TIP_FRACTION = 0.5, -- max tip as a fraction of the base price
	STREAK_STEP = 0.1, -- bonus per streak level
	STREAK_MAX = 5,
	EXPIRE_PENALTY = 10,
	EXTRA_PLAYER_SCORE = 0.6, -- star thresholds grow by this per extra chef

	-- Round flow
	COUNTDOWN = 4,
	RESULTS_HOLD = 4, -- seconds before results buttons unlock
	MAX_PLAYERS = 4,
	TIME_LOW = 30,

	DATASTORE = "OrderUp_Profile_v1",

	-- CollectionService tags the client uses to find kitchen objects as they replicate
	TAG_STATION = "OrderUpStation",
	TAG_ITEM = "OrderUpItem",
})
