--!strict
-- The lobby panel (kitchen vote + Ready) and the results card.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared.Config)
local Net = require(Shared.Net)

local Local = require(script.Parent.Parent.Local)
local State = require(script.Parent.Parent.State)
local LobbyView = require(script.Parent.Parent.UI.LobbyView)
local ResultsView = require(script.Parent.Parent.UI.ResultsView)
local Sticker = require(script.Parent.Parent.UI.Sticker)
local Audio = require(script.Parent.Audio)

local Menus = {}

local lobby: LobbyView.View? = nil
local results: ResultsView.View? = nil
local shownResults: string? = nil

function Menus.views(): (LobbyView.View?, ResultsView.View?)
	return lobby, results
end

local function myKey(): string
	return tostring(Local.userId())
end

local function refreshLobby()
	local view = lobby
	if not view then
		return
	end
	local votes = State.votes()
	local ready = State.ready()
	local counts: { [string]: number } = {}
	for _, levelId in votes do
		counts[levelId] = (counts[levelId] or 0) + 1
	end
	local readyCount = 0
	for _, flag in ready do
		if flag then
			readyCount += 1
		end
	end
	LobbyView.update(view, {
		selected = votes[myKey()] or State.level().id,
		votes = counts,
		best = State.best(),
		ready = ready[myKey()] == true,
		readyCount = readyCount,
		playerCount = math.max(1, #Players:GetPlayers()),
	})
end

local function refreshPhase()
	local phase = State.phase()
	local lobbyView, resultsView = lobby, results
	if lobbyView then
		LobbyView.setShown(lobbyView, phase == "lobby")
		if phase == "lobby" then
			refreshLobby()
		end
	end
	if resultsView then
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
					ResultsView.show(resultsView, data, State.level().name)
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
		onVote = function(levelId)
			Net.fire("Vote", levelId)
		end,
		onReady = function()
			Net.fire("Ready", State.ready()[myKey()] ~= true)
		end,
	})
	lobby = lobbyView

	local resultsView = ResultsView.build(gui, {
		onRetry = function()
			Net.fire("Continue", "retry")
		end,
		onLobby = function()
			Net.fire("Continue", "lobby")
		end,
		onStar = function()
			Audio.play("star", 0)
		end,
	})
	results = resultsView

	Local.onViewport(function(viewport)
		local fit = Sticker.fit(viewport)
		Sticker.setFit(lobbyView.root, lobbyView.scale, fit)
		Sticker.setFit(resultsView.root, resultsView.scale, fit)
	end)

	State.Changed:Connect(function(name)
		if name == "Phase" or name == "Results" then
			refreshPhase()
		elseif name == "Votes" or name == "Ready" or name == "LevelId" then
			refreshLobby()
		end
	end)
	State.BestChanged:Connect(refreshLobby)
	Players.PlayerAdded:Connect(refreshLobby)
	Players.PlayerRemoving:Connect(function()
		task.defer(refreshLobby)
	end)
end

function Menus.start()
	refreshPhase()
end

return Menus
