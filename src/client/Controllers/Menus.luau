--!strict
-- The party's kitchen picker (lobby) and the results card. The party leader picks the
-- kitchen, starts the round and decides what follows it; everyone can leave.

local ContextActionService = game:GetService("ContextActionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared.Config)
local Levels = require(Shared.Levels)
local Modes = require(Shared.Modes)
local Net = require(Shared.Net)
local Palette = require(Shared.Palette)

local Local = require(script.Parent.Parent.Local)
local State = require(script.Parent.Parent.State)
local LobbyView = require(script.Parent.Parent.UI.LobbyView)
local ModeView = require(script.Parent.Parent.UI.ModeView)
local ResultsView = require(script.Parent.Parent.UI.ResultsView)
local Sticker = require(script.Parent.Parent.UI.Sticker)
local Audio = require(script.Parent.Audio)
local Input = require(script.Parent.Input)
local Shop = require(script.Parent.Shop)

local Menus = {}

local paidOut = 0 -- coins the results card already shows

local lobby: LobbyView.View? = nil
local modes: ModeView.View? = nil
local results: ResultsView.View? = nil
local shownResults: string? = nil

function Menus.views(): (LobbyView.View?, ResultsView.View?)
	return lobby, results
end

-- Everyone in the party, leader first, as the lists show them.
local function partyMembers(): { LobbyView.Member }
	local me = Local.userId()
	local leader = State.leader()
	local colors = Palette.chefs
	local members: { LobbyView.Member } = {}
	for _, userId in State.party() do
		table.insert(members, {
			userId = userId,
			name = Local.nameOf(userId),
			color = colors[(Local.seatOf(userId) - 1) % #colors + 1],
			leader = userId == leader,
			me = userId == me,
			vip = Local.vipOf(userId),
		})
	end
	return members
end

local function leaderName(): string
	local leader = State.leader()
	return if leader ~= 0 then Local.nameOf(leader) else "the leader"
end

-- One line on how the round bends to the size of the party.
local function scalingNote(chefs: number): string
	local level = State.level()
	local scaling = Levels.scaling(level, chefs)
	local targets = Levels.thresholds(level, scaling.chefs)
	return string.format(
		"%s: up to %d orders at once, 3 stars at %d",
		if scaling.chefs == 1 then "Solo" else scaling.chefs .. " chefs",
		scaling.maxOrders,
		targets[#targets] or 0
	)
end

-- Opens the purchase prompt for a DLC pack (any chef may buy it: one owner in the party
-- opens its kitchens for everyone).
local function unlock(pack: string)
	Audio.play("locked", 0.04)
	Shop.offer("pass", pack)
end

local function pick(levelId: string)
	local level = Levels.get(levelId)
	if not level then
		return
	end
	local open = State.open()
	if #State.party() < Levels.minChefs(level) then
		return -- a team kitchen, and a party too small for it (it is not shown either)
	end
	if open and not open[levelId] then
		return -- not earned yet: the kitchen before it has to be finished first (padlock)
	end
	if not Levels.unlocked(level, State.packs()) then
		-- a pack's kitchen, and nobody here owns the pack: offer it instead of asking
		local pack = Levels.packOf(level)
		if pack then
			unlock(pack)
		end
		return
	end
	if State.leading() and levelId ~= State.level().id then
		Net.fire("Pick", levelId)
	end
end

-- The picker shows in the lobby, except while the difficulty card is up in its place.
local function showPicker()
	local view = lobby
	if view then
		local choosing = modes ~= nil and modes.open
		LobbyView.setShown(view, State.phase() == "lobby" and not choosing)
	end
end

local function closeModes()
	local view = modes
	if view and view.open then
		ModeView.close(view)
		showPicker()
	end
end

-- Start! opens the difficulty card for the picked kitchen (separate from its flames).
local function start()
	local view = modes
	if not State.leading() or State.phase() ~= "lobby" or not view then
		return
	end
	local level = State.level()
	ModeView.open(
		view,
		level.name,
		Levels.difficultyName(level),
		State.mode(),
		Input.device() == "gamepad"
	)
	showPicker()
	Audio.play("ui_click", 0.04)
end

-- A difficulty was chosen: the round begins at it.
local function choose(index: number)
	if not State.leading() or State.phase() ~= "lobby" or not Modes.valid(index) then
		return
	end
	Net.fire("Start", index)
	Audio.play("ui_click", 0.04)
	closeModes()
end

local function proceed(action: string)
	if State.leading() then
		Net.fire("Continue", action)
	end
end

local function leave()
	Net.fire("Leave")
end

-- A tap on a boost switch in the lobby: on, off, or off to the shop for one.
local function toggleBoost(boostId: string)
	local have = State.boosts()[boostId] or 0
	if have < 1 then
		Shop.open("Boosts")
		return
	end
	Net.fire("Arm", boostId, not State.armed()[boostId])
	Audio.play("ui_toggle", 0.04)
end

local function refreshLobby()
	local view = lobby
	if not view then
		return
	end
	local members = partyMembers()
	local twist = State.level().twist
	local hazards = State.level().hazards or {}
	local warning = ""
	if twist and #hazards > 0 then
		local names = {}
		for _, def in hazards do
			table.insert(names, def.name)
		end
		warning = "Twist: " .. twist.hint .. "\nWatch out: " .. table.concat(names, ", ")
	elseif twist then
		warning = "Twist: " .. twist.hint
	elseif #hazards > 0 then
		warning = "Watch out: " .. hazards[1].hint
	end
	LobbyView.update(view, {
		twist = warning,
		selected = State.level().id,
		best = State.best(),
		leading = State.leading(),
		leaderName = leaderName(),
		gathering = State.leader() == 0,
		party = members,
		note = scalingNote(math.max(1, #members)),
		boosts = State.boosts(),
		armed = State.armed(),
		packs = State.packs(),
		open = State.open(),
	})
end

local function refreshPhase()
	local phase = State.phase()
	local lobbyView, resultsView = lobby, results
	if phase ~= "lobby" or not State.leading() then
		closeModes() -- the round began, or someone else leads now
	end
	if lobbyView then
		showPicker()
		if phase == "lobby" then
			refreshLobby()
		end
	end
	if resultsView then
		ResultsView.setLeading(resultsView, State.leading(), leaderName())
		local data = State.results()
		if phase == "results" and data then
			local raw = tostring(data.score) .. ":" .. tostring(State.endsAt())
			if shownResults ~= raw then
				shownResults = raw
				-- let the "Time!" banner land first
				task.delay(1.2, function()
					if State.phase() ~= "results" or shownResults ~= raw then
						return
					end
					ResultsView.setCoins(resultsView, 0)
					ResultsView.show(resultsView, data, State.level().name)
					ResultsView.setCoins(resultsView, State.earned())
					task.delay(math.max(0, Config.RESULTS_HOLD - 1.2) + 0.3, function()
						if State.phase() == "results" and shownResults == raw then
							ResultsView.setButtonsEnabled(resultsView, true)
						end
					end)
				end)
			end
		else
			shownResults = nil
			ResultsView.hide(resultsView)
		end
	end
end

function Menus.init()
	local gui = Local.screen("OrderUpMenus", 10)

	local lobbyView = LobbyView.build(gui, {
		onPick = pick,
		onStart = start,
		onLeave = leave,
		onBoost = toggleBoost,
		onUnlock = unlock,
		onSound = function(name)
			Audio.play(name, 0.02)
		end,
	})
	lobby = lobbyView

	modes = ModeView.build(gui, { onChoose = choose, onBack = closeModes })

	local resultsView = ResultsView.build(gui, {
		onNext = function()
			proceed("next")
		end,
		onRetry = function()
			proceed("retry")
		end,
		onLobby = function()
			proceed("lobby")
		end,
		onLeave = leave,
		onStar = function()
			Audio.play("star", 0)
		end,
		onBest = function()
			Audio.play("new_best", 0)
		end,
	})
	results = resultsView

	Local.onViewport(function(viewport)
		local fit = Sticker.fit(viewport)
		Sticker.setFit(lobbyView.root, lobbyView.scale, fit)
		local modeView = modes
		if modeView then
			Sticker.setFit(modeView.root, modeView.scale, fit)
		end
		Sticker.setFit(resultsView.root, resultsView.scale, fit)
	end)

	State.Changed:Connect(function(name)
		if name == "Phase" or name == "Results" then
			refreshPhase()
		elseif name == "LevelId" or name == "Packs" or name == "Open" then
			refreshLobby()
		elseif name == "Party" or name == "Leader" then
			if not State.leading() then
				closeModes()
			end
			refreshLobby()
			local resultsNow = results
			if resultsNow then
				ResultsView.setLeading(resultsNow, State.leading(), leaderName())
			end
		end
	end)
	State.BestChanged:Connect(refreshLobby)
	State.WalletChanged:Connect(function()
		refreshLobby()
		local resultsNow = results
		if resultsNow and resultsNow.shown then
			if State.earned() > paidOut then
				Audio.play("coin", 0.05) -- the round's takings land on the card
			end
			paidOut = State.earned()
			ResultsView.setCoins(resultsNow, State.earned())
		end
	end)
	-- names and seat colours arrive with the players themselves, a VIP star a moment later
	local function watch(player: Player)
		player:GetAttributeChangedSignal("Vip"):Connect(refreshLobby)
		task.defer(refreshLobby)
	end
	Players.PlayerAdded:Connect(watch)
	for _, player in Players:GetPlayers() do
		watch(player)
	end
end

-- Gamepad shortcuts ------------------------------------------------------------------
-- The panels are built for a pointer. A pad gets direct buttons instead, so nobody has
-- to find the platform's UI-selection mode before they can start a round.

-- Moves the leader's pick one kitchen left or right.
local function stepPick(step: number)
	if not State.leading() then
		return
	end
	-- (kitchens of packs nobody here owns are stepped over)
	local packs = State.packs()
	local open = State.open()
	local list: { typeof(Levels.list[1]) } = {}
	for _, level in Levels.list do
		if Levels.unlocked(level, packs, nil, #State.party()) and (not open or open[level.id]) then
			table.insert(list, level)
		end
	end
	local current = State.level().id
	local index = 1
	for i, level in list do
		if level.id == current then
			index = i
		end
	end
	local nextLevel = list[(index - 1 + step) % #list + 1]
	pick(nextLevel.id)
	Audio.play("ui_click", 0.04)
end

-- Binds a pad button that only does something (and only swallows the press) while
-- `phase` is showing; otherwise the press falls through to the kitchen controls.
local function bindPad(name: string, key: Enum.KeyCode, phase: string, action: () -> ())
	ContextActionService:BindActionAtPriority(name, function(_, state: Enum.UserInputState)
		if State.phase() ~= phase then
			return Enum.ContextActionResult.Pass
		end
		if state == Enum.UserInputState.Begin then
			action()
		end
		return Enum.ContextActionResult.Sink
	end, false, Enum.ContextActionPriority.High.Value + 1, key)
end

function Menus.start()
	refreshPhase()
	if RunService:IsClient() then
		-- (while the difficulty card is up: the d-pad moves between modes, A or Y picks
		-- the highlighted one and B goes back to the kitchens)
		local function choosing(): ModeView.View?
			local view = modes
			return if view and view.open then view else nil
		end
		local function stepMode(step: number)
			local view = choosing()
			if view then
				local from = if view.focus > 0 then view.focus else State.mode()
				ModeView.setFocus(view, math.clamp(from + step, 1, #Modes.list))
				Audio.play("ui_click", 0.04)
			end
		end
		bindPad("OrderUpPadStart", Enum.KeyCode.ButtonY, "lobby", function()
			local view = choosing()
			if view then
				choose(if view.focus > 0 then view.focus else State.mode())
			else
				start()
			end
		end)
		bindPad("OrderUpPadPickLeft", Enum.KeyCode.DPadLeft, "lobby", function()
			if choosing() then
				stepMode(-1)
			else
				stepPick(-1)
			end
		end)
		bindPad("OrderUpPadPickRight", Enum.KeyCode.DPadRight, "lobby", function()
			if choosing() then
				stepMode(1)
			else
				stepPick(1)
			end
		end)
		local function bindChoosing(name: string, key: Enum.KeyCode, action: () -> ())
			ContextActionService:BindActionAtPriority(name, function(_, state: Enum.UserInputState)
				if State.phase() ~= "lobby" or not choosing() then
					return Enum.ContextActionResult.Pass
				end
				if state == Enum.UserInputState.Begin then
					action()
				end
				return Enum.ContextActionResult.Sink
			end, false, Enum.ContextActionPriority.High.Value + 2, key)
		end
		bindChoosing("OrderUpPadModeA", Enum.KeyCode.ButtonA, function()
			local view = choosing()
			if view then
				choose(if view.focus > 0 then view.focus else State.mode())
			end
		end)
		bindChoosing("OrderUpPadModeBack", Enum.KeyCode.ButtonB, closeModes)
		for index, key in
			{ Enum.KeyCode.One, Enum.KeyCode.Two, Enum.KeyCode.Three, Enum.KeyCode.Four }
		do
			bindChoosing("OrderUpKeyMode" .. index, key, function()
				choose(index)
			end)
		end
		bindPad("OrderUpPadRetry", Enum.KeyCode.ButtonY, "results", function()
			proceed("next")
		end)
		bindPad("OrderUpPadAgain", Enum.KeyCode.ButtonR1, "results", function()
			proceed("retry")
		end)
		bindPad("OrderUpPadKitchens", Enum.KeyCode.ButtonX, "results", function()
			proceed("lobby")
		end)
	end
end

-- For tests and tooling: what the buttons do.
function Menus._debug()
	return {
		pick = pick,
		unlock = unlock,
		start = start,
		choose = choose,
		back = closeModes,
		modes = function()
			return modes
		end,
		proceed = proceed,
		leave = leave,
		toggleBoost = toggleBoost,
	}
end

return Menus
