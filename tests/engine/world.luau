-- Engine check (python3 tools/oc.py run tests/engine/world.luau --out scenes.json):
-- builds every kitchen in a real engine session, puts food on the counters through the
-- real Sim + View, and returns scene dumps for tools/preview/render_scene.mjs.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")
local ServerStorage = game:GetService("ServerStorage")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage.Shared
local Server = ServerScriptService.Server
local Levels = require(Shared.Levels)
local Palette = require(Shared.Palette)
local Sim = require(Server.Kitchen.Sim)
local View = require(Server.Kitchen.View)
local Kit = require(Server.World.Kit)
local LevelBuilder = require(Server.World.LevelBuilder)
local Items = require(Shared.Items)
local Recipes = require(Shared.Recipes)
local SceneDump = require(ServerStorage.Dev.SceneDump)

local report = {}
local scenes = {}

local function find(sim, kind, ingredient, nth)
	local seen = 0
	for _, s in sim.stations do
		if s.kind == kind and s.reachable and (not ingredient or s.ingredient == ingredient) then
			seen += 1
			if seen == (nth or 1) then
				return s
			end
		end
	end
	return nil
end

local function run(sim, seconds)
	local t = 0
	while t < seconds do
		sim:step(0.05)
		t += 0.05
	end
end

for _, level in Levels.list do
	local started = os.clock()
	local built = LevelBuilder.build(level, Workspace)
	LevelBuilder.applyLighting(Palette.theme(level.theme))
	local fxLog = {}
	local view = View.new(built, level, {
		getCharacter = function()
			return nil
		end,
		setPlayerState = function() end,
		fx = function(name)
			fxLog[name] = (fxLog[name] or 0) + 1
		end,
		served = function() end,
		twist = function() end,
	})
	-- The scene is staged in a calm copy of the kitchen, so a rocking deck or shuffling
	-- crates cannot move things mid-setup. The twist itself runs further down.
	local calm = table.clone(level)
	calm.twist = nil
	local sim = Sim.new(calm, built.parsed, view:listener())
	view:bind(sim)
	sim:addPlayer(1)

	-- Stage a busy moment through the real rules: a finished dish, loose ingredients,
	-- something on the board, something cooking and something burnt.
	local notes = {}
	local function step(label, ok)
		if not ok then
			table.insert(notes, "FAILED: " .. label)
		end
	end
	local counterIndex = 0
	local function nextCounter()
		-- (skipping the counter the extinguisher is on)
		while true do
			counterIndex += 1
			local spot = find(sim, "counter", nil, counterIndex)
			if not spot or not spot.item then
				return spot
			end
		end
	end
	-- Leaves the chef holding `part`, prepared as far as `upTo` ("raw" | "ready").
	local function prepare(part, ready)
		local def = Items.get(part)
		step("take " .. part, sim:grab(1, find(sim, "crate", part).id))
		if not ready then
			return
		end
		if def.chopTime then
			local board = find(sim, "board")
			step("board " .. part, sim:grab(1, board.id))
			step("chop " .. part, sim:use(1, board.id))
			run(sim, def.chopTime + 0.3)
			step("lift " .. part, sim:grab(1, board.id))
		end
		if def.cook then
			local cooker = find(sim, def.cook.station)
			step("cooker " .. part, sim:grab(1, cooker.id))
			run(sim, def.cook.time + 0.3)
			step("lift cooked " .. part, sim:grab(1, cooker.id))
		end
	end

	local recipe = Recipes.get(level.recipes[#level.recipes])
	local dishSpot = nextCounter()
	step("take plate", sim:grab(1, find(sim, "rack").id))
	step("plate down", sim:grab(1, dishSpot.id))
	for _, part in recipe.parts do
		prepare(part, true)
		step("plate " .. part, sim:grab(1, dishSpot.id))
	end
	local plated = dishSpot.item and table.concat(dishSpot.item.contents, ",") or "nothing"

	local seenCrate = {}
	local chopping, cooking = false, 0
	for _, s in sim.stations do
		if s.kind == "crate" and s.reachable and not seenCrate[s.ingredient] then
			seenCrate[s.ingredient] = true
			local def = Items.get(s.ingredient)
			local spot = nextCounter()
			if spot then
				prepare(s.ingredient, false)
				step("put " .. s.ingredient, sim:grab(1, spot.id))
			end
			if def.cook and def.cook.from == "raw" and cooking < 2 then
				cooking += 1
				local cooker = find(sim, def.cook.station, nil, cooking)
				if cooker then
					prepare(s.ingredient, false)
					step("cook " .. s.ingredient, sim:grab(1, cooker.id))
					if cooking == 1 then
						run(sim, def.cook.time + def.cook.burn + 1) -- leave the first one to burn
					end
				end
			elseif def.chopTime and not def.cook and not chopping then
				chopping = true
				local board = find(sim, "board", nil, 2) or find(sim, "board")
				prepare(s.ingredient, false)
				step("board " .. s.ingredient, sim:grab(1, board.id))
				step("chop " .. s.ingredient, sim:use(1, board.id))
			end
		end
	end
	run(sim, 1.0)
	local midAttrs = {}
	for id, model in built.stations do
		local mode = model:GetAttribute("Mode")
		if mode ~= "idle" then
			table.insert(
				midAttrs,
				`{model:GetAttribute("Kind")}#{id}:{mode}:{string.format(
					"%.2f",
					model:GetAttribute("Prog")
				)}@{string.format("%.2f", model:GetAttribute("Rate"))}`
			)
		end
	end

	-- the burnt one set its burner alight, and the kitchen has its extinguisher
	local fires, flames = 0, 0
	for id, model in built.stations do
		if model:GetAttribute("Burning") == true then
			fires += 1
			local point = model.PrimaryPart:FindFirstChild("FirePoint")
			local emitter = point and point:FindFirstChild("Flames")
			if emitter and emitter.Enabled and sim:getStation(id).burning then
				flames += 1
			end
		end
	end
	local toolModel = sim.tool and built.items:FindFirstChild("Item_" .. sim.tool.id)
	local toolParts = 0
	if toolModel then
		for _, d in toolModel:GetDescendants() do
			if d:IsA("BasePart") and d.Name ~= "Root" then
				toolParts += 1
			end
		end
	end

	-- every item model must sit on its station socket
	local misplaced = 0
	for _, s in sim.stations do
		if s.item then
			local itemModel = built.items:FindFirstChild("Item_" .. s.item.id)
			local stationModel = built.stations[s.id]
			local visual = itemModel and itemModel:FindFirstChildWhichIsA("Model")
			local anyPart = visual and visual:FindFirstChildWhichIsA("BasePart", true)
			if
				not anyPart
				or (anyPart.Position - stationModel.PrimaryPart.Position).Magnitude > 6
			then
				misplaced += 1
			end
		end
	end

	-- census
	local counts = { parts = 0, mesh = 0, fallbackNamed = 0, unanchoredLoose = 0, collide = 0 }
	local kitNames = {}
	for _, d in built.model:GetDescendants() do
		if d:IsA("BasePart") then
			counts.parts += 1
			if d:IsA("MeshPart") then
				counts.mesh += 1
				kitNames[d:GetAttribute("KitMesh") or "?"] = true
			end
			if d.CanCollide then
				counts.collide += 1
			end
			if not d.Anchored and #d:GetConnectedParts() == 0 then
				counts.unanchoredLoose += 1
			end
		end
	end
	local used = {}
	for name in kitNames do
		table.insert(used, name)
	end
	table.sort(used)

	local labels = {}
	for id, model in built.stations do
		local kind = model:GetAttribute("Kind")
		if kind ~= "counter" and kind ~= "belt" and model.PrimaryPart then
			local text = kind
			if kind == "crate" then
				text = model:GetAttribute("Ingredient")
			end
			table.insert(
				labels,
				{ text = text, pos = model.PrimaryPart.Position + Vector3.new(0, 4.5, 0) }
			)
		end
	end

	scenes[level.id] =
		SceneDump.encode({ built.model }, level.name, Palette.theme(level.theme).backdrop, labels)
	report[level.id] = {
		buildMs = math.floor((os.clock() - started) * 1000),
		counts = counts,
		kitMeshes = #used,
		hasMeshKit = Kit.hasMesh("Plate"),
		stations = #sim.stations,
		items = #built.items:GetChildren(),
		midAttrs = midAttrs,
		plated = plated,
		misplaced = misplaced,
		fires = fires,
		flames = flames,
		toolParts = toolParts,
		toolOn = if sim.tool then sim.tool.holder.kind else "missing",
		fx = fxLog,
		notes = notes,
		width = built.model:GetAttribute("Width"),
		depth = built.model:GetAttribute("Depth"),
		sceneBytes = #scenes[level.id],
	}
	view:destroy()
	built.model:Destroy()

	-- The twist, through the real Sim, View and world parts, for two full cycles.
	local twist = level.twist
	if twist then
		local again = LevelBuilder.build(level, Workspace)
		local turns = 0
		local seen = {}
		local live = View.new(again, level, {
			getCharacter = function()
				return nil
			end,
			setPlayerState = function() end,
			fx = function(name)
				seen[name] = (seen[name] or 0) + 1
			end,
			served = function() end,
			twist = function()
				turns += 1
			end,
		})
		local twisting = Sim.new(level, again.parsed, live:listener())
		live:bind(twisting)
		twisting:addPlayer(1)
		-- something loose on a counter, so a rocking deck has something to slide
		local crate = find(twisting, "crate")
		local counter = find(twisting, "counter")
		if counter and counter.item then
			counter = find(twisting, "counter", nil, 2) -- (the first has the extinguisher)
		end
		if crate and counter then
			twisting:grab(1, crate.id)
			twisting:grab(1, counter.id)
		end
		local cycle = 0
		for _, seconds in twist.phases or {} do
			cycle += seconds
		end
		run(twisting, cycle * 2 + 0.5)
		report[level.id].twist = {
			kind = twist.kind,
			attr = again.model:GetAttribute("Twist"),
			phase = again.model:GetAttribute("TwistPhase"),
			endsAt = again.model:GetAttribute("TwistEndsAt") ~= nil,
			turns = turns,
			fx = seen,
			bridge = again.model:FindFirstChild("Bridge") ~= nil,
			portals = again.model:FindFirstChild("Portals") ~= nil,
		}
		live:destroy()
		again.model:Destroy()
	end
end

return { report = report, scenes = scenes }
