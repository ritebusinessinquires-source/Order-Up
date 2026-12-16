--!strict
-- Drives the HUD from round state: tickets, score, clock, the countdown and
-- "time's up" banners, the control legend, and the music button.

local UserInputService = game:GetService("UserInputService")
local GuiService = game:GetService("GuiService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local StarterGui = game:GetService("StarterGui")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Net = require(Shared.Net)
local Modes = require(Shared.Modes)
local Palette = require(Shared.Palette)
local Types = require(Shared.Types)

local Local = require(script.Parent.Parent.Local)
local State = require(script.Parent.Parent.State)
local HudView = require(script.Parent.Parent.UI.HudView)
local Sticker = require(script.Parent.Parent.UI.Sticker)
local Audio = require(script.Parent.Audio)
local Input = require(script.Parent.Input)
local Plaza = require(script.Parent.Plaza)
local Twist = require(script.Parent.Twist)
local Hazards = require(script.Parent.Hazards)

local Hud = {}

local UI = Palette.ui

-- Used where the engine cannot say how tall its top bar is (headless test sessions).
local TOPBAR_FALLBACK = 58

local view: HudView.View? = nil
local lastPhase: Types.Phase? = nil
local bannerLevel: string? = nil -- kitchen the current countdown banner was shown for
local lastCount = -1
local lastLowTick = -1

local HINTS: { [Input.Device]: { HudView.Hint } } = {
	keyboard = {
		{ key = "WASD", text = "Move" },
		{ key = "SPACE / E", text = "Pick up / put down" },
		{ key = "CTRL / F", text = "Chop / wash" },
		{ key = "C", text = "Shout" },
	},
	gamepad = {
		{ key = "A", text = "Pick up / put down" },
		{ key = "X", text = "Chop / wash" },
		{ key = "LB", text = "Shout" },
	},
	touch = {},
}

-- In the plaza there is nothing to pick up or chop: just walking.
local PLAZA_HINTS: { [Input.Device]: { HudView.Hint } } = {
	keyboard = {
		{ key = "WASD", text = "Move" },
	},
	gamepad = {},
	touch = {},
}

-- Pad shortcuts for whoever leads: the party in a kitchen server, a queue in the plaza.
local PAD_LEADER_HINTS: { [string]: { HudView.Hint } } = {
	hub = {
		{ key = "Y", text = "Start now" },
		{ key = "X", text = "Friends only" },
		{ key = "B", text = "Leave queue" },
	},
	lobby = {
		{ key = "Y", text = "Start" },
		{ key = "D-pad", text = "Kitchen" },
	},
	results = {
		{ key = "Y", text = "Next" },
		{ key = "RB", text = "Retry" },
		{ key = "X", text = "Kitchens" },
	},
}

function Hud.view(): HudView.View?
	return view
end

local function refreshScore()
	local hud = view
	if hud then
		HudView.setScore(hud, State.score(), State.thresholds())
		HudView.setStreak(hud, if State.phase() == "playing" then State.streak() else 0)
	end
end

local function refreshOrders()
	local hud = view
	if hud then
		HudView.syncOrders(hud, State.orders())
	end
end

-- The control legend for the device in hand. A pad also gets the menu shortcuts for
-- whichever panel is open (see Menus), since it has no pointer to press them with.
local function refreshHints()
	local hud = view
	if not hud then
		return
	end
	local device = Input.device()
	local phase = State.phase()
	local hints = if phase == "hub" then PLAZA_HINTS[device] else HINTS[device]
	if device == "gamepad" then
		local leading = if phase == "hub" then Plaza.leading() else State.leading()
		local extra = if leading then PAD_LEADER_HINTS[phase] else nil
		if extra then
			hints = table.clone(hints)
			table.move(extra, 1, #extra, #hints + 1, hints)
		end
	end
	HudView.setHints(hud, hints)
end

local function onPhase()
	local hud = view
	if not hud then
		return
	end
	refreshHints()
	local phase = State.phase()
	local previous = lastPhase
	lastPhase = phase
	HudView.setRoundVisible(hud, phase ~= "lobby" and phase ~= "hub")
	refreshScore()
	refreshOrders()
	-- A countdown for a different kitchen is a new countdown, even straight after another.
	local levelId = State.level().id
	local newKitchen = phase == "countdown" and levelId ~= bannerLevel
	if phase == previous and not newKitchen then
		return
	end
	lastCount = -1
	lastLowTick = -1
	bannerLevel = if phase == "countdown" then levelId else nil
	if phase == "countdown" then
		-- a kitchen with a twist says which, so nobody is surprised by it mid-round
		local level = State.level()
		local twist = level.twist
		local hazards: { string } = {}
		for _, def in level.hazards or {} do
			table.insert(hazards, def.name)
		end
		local sub = if twist
			then "Twist: " .. twist.name
			elseif #hazards > 0 then "Watch out: " .. table.concat(hazards, " + ")
			else "Aprons on!"
		-- (and how hard the leader chose to play it, when that is not Normal)
		local mode = Modes.get(State.mode())
		if mode.index ~= Modes.DEFAULT then
			sub = mode.name .. "!  " .. sub
		end
		HudView.showBanner(hud, State.level().name, sub, UI.white, 1.2)
	elseif phase == "playing" and previous == "countdown" then
		HudView.showBanner(hud, "Order up!", nil, UI.sun, 0.9)
		Audio.play("go", 0)
	elseif phase == "results" and previous == "playing" then
		HudView.showBanner(hud, "Time!", "Knives down", UI.tomato, 1.4)
		Audio.play("round_end", 0)
	end
end

local function onScore(payload: unknown)
	local hud = view
	if not hud or typeof(payload) ~= "table" then
		return
	end
	local score = payload :: Types.ScoreView
	if typeof(score.orderId) == "number" then
		HudView.resolveOrder(
			hud,
			score.orderId,
			if score.reason == "serve" then "served" else "expired"
		)
	end
end

-- Height in screen pixels of the strip Roblox keeps its menu and chat buttons in.
local function topbarHeight(): number
	local ok, inset = pcall(function(): Rect
		return GuiService.TopbarInset
	end)
	local height = if ok then inset.Height else 0
	return if height > 0 then height else TOPBAR_FALLBACK
end

function Hud.init()
	local gui = Local.screen("OrderUpHud", 5)
	local hud = HudView.build(gui)
	view = hud
	Local.onViewport(function(viewport)
		local fit = Sticker.fit(viewport)
		Sticker.setFit(hud.root, hud.scale, fit)
		HudView.setTopInset(hud, topbarHeight() / fit)
	end)

	-- Music: the button drops a panel with a mute switch and a volume slider
	local function showMusic()
		HudView.setMusic(hud, Audio.musicLevel(), Audio.musicOn())
	end
	local function setLevel(level: number)
		Audio.setMusicLevel(level)
		if level > 0 and not Audio.musicOn() then
			Audio.setMusic(true)
		end
		showMusic()
	end
	hud.music.root.Activated:Connect(function()
		hud.musicPanel.Visible = not hud.musicPanel.Visible
	end)
	hud.musicMute.root.Activated:Connect(function()
		Audio.setMusic(not Audio.musicOn())
		showMusic()
	end)
	hud.musicDown.root.Activated:Connect(function()
		setLevel(math.round(Audio.musicLevel() * 10 - 1) / 10)
	end)
	hud.musicUp.root.Activated:Connect(function()
		setLevel(math.round(Audio.musicLevel() * 10 + 1) / 10)
	end)
	local dragging = false
	local function dragTo(x: number)
		local track = hud.musicTrack
		local width = track.AbsoluteSize.X
		if width > 0 then
			setLevel(math.clamp((x - track.AbsolutePosition.X) / width, 0, 1))
		end
	end
	local function pointer(input: InputObject): boolean
		return input.UserInputType == Enum.UserInputType.MouseButton1
			or input.UserInputType == Enum.UserInputType.Touch
	end
	hud.musicTrack.InputBegan:Connect(function(input)
		if pointer(input) then
			dragging = true
			dragTo(input.Position.X)
		end
	end)
	UserInputService.InputChanged:Connect(function(input)
		if
			dragging
			and (
				input.UserInputType == Enum.UserInputType.MouseMovement
				or input.UserInputType == Enum.UserInputType.Touch
			)
		then
			dragTo(input.Position.X)
		end
	end)
	UserInputService.InputEnded:Connect(function(input)
		if pointer(input) then
			dragging = false
		end
	end)
	showMusic()

	State.Changed:Connect(function(name)
		if name == "Phase" or name == "LevelId" then
			onPhase()
		elseif name == "Leader" then
			refreshHints()
		elseif name == "Score" or name == "Streak" or name == "Thresholds" then
			refreshScore()
		elseif name == "Orders" then
			refreshOrders()
		end
	end)
	Net.on("Score", onScore)
	Input.DeviceChanged:Connect(refreshHints)
	Plaza.QueueChanged:Connect(refreshHints)
end

function Hud.start()
	local hud = view
	if not hud then
		return
	end
	if RunService:IsClient() then
		-- the stock widgets sit exactly where the score and clock go
		for _, kind in
			{
				Enum.CoreGuiType.PlayerList,
				Enum.CoreGuiType.Backpack,
				Enum.CoreGuiType.Health,
				Enum.CoreGuiType.EmotesMenu,
			}
		do
			pcall(StarterGui.SetCoreGuiEnabled, StarterGui, kind, false)
		end
	end
	refreshHints()
	onPhase()

	Local.Frame:Connect(function()
		local now = State.now()
		local phase = State.phase()
		HudView.tick(hud, now)

		-- a hazard about to go off takes the chip; otherwise the twist, or the next hazard
		local status: { name: string, line: string, left: number? }? = Hazards.status()
			or Twist.status()
			or Hazards.status(true)
		if status then
			HudView.setTwist(hud, status.name, status.line, status.left)
		else
			HudView.setTwist(hud, nil, "")
		end
		HudView.setBoosts(hud, State.roundBoosts())

		local remaining = State.endsAt() - now
		if phase == "playing" then
			HudView.setTimer(hud, remaining, now)
			local whole = math.ceil(remaining)
			if whole <= 10 and whole > 0 and whole ~= lastLowTick then
				lastLowTick = whole
				Audio.play("time_low", 0)
			end
		elseif phase == "countdown" then
			HudView.setTimer(hud, State.duration(), now)
			local whole = math.ceil(remaining)
			if whole ~= lastCount and whole >= 1 and whole <= 3 then
				lastCount = whole
				HudView.showBanner(hud, tostring(whole), nil, UI.white, 0.55)
				Audio.play("countdown", 0)
			end
		end
	end)
end

return Hud
