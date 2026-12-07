--!strict
-- The plaza's notice boards and name tags.
--
--   * Two leaderboards kept in OrderedDataStores: the chefs with the most stars, and the
--     biggest donors (Robux given at the tip jar - donation products only; nothing else a
--     player buys is counted, because only Ledger.grant on a donation adds to that total).
--   * A tag over every chef's head in the plaza: their name, stars and wins.
--
-- Everything here is decoration: a failed read or write is tried again later and never
-- touches anybody's progress.

local DataStoreService = game:GetService("DataStoreService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Palette = require(Shared.Palette)
local Chefs = require(script.Parent.Chefs)
local Data = require(script.Parent.Data)

local Boards = {}

local UI = Palette.ui
local ROWS = 10
local REFRESH = 90 -- seconds between reads of each board
local FLUSH = 30 -- seconds between writes of what changed
local TAG_STEP = 2

export type Entry = { userId: number, value: number }
type Board = {
	name: string, -- the model's name in the plaza
	store: OrderedDataStore?,
	top: { Entry },
	written: { [number]: number }, -- what this server last wrote for a chef
	unit: string,
}

local boards: { [string]: Board } = {
	stars = { name = "TopChefs", store = nil, top = {}, written = {}, unit = "stars" },
	donated = { name = "TopDonors", store = nil, top = {}, written = {}, unit = "R$" },
}
local names: { [number]: string } = {}
local lookups: { [number]: boolean } = {}

-- Stand-ins for tests: where the numbers come from and go to.
local deps = {
	read = function(board: Board): { Entry }?
		local store = board.store
		if not store then
			return nil
		end
		local ok, result = pcall(function()
			local page = store:GetSortedAsync(false, ROWS):GetCurrentPage()
			local out: { Entry } = {}
			for _, item in page do
				local userId = tonumber(item.key)
				if userId and typeof(item.value) == "number" and item.value > 0 then
					table.insert(out, { userId = userId, value = item.value })
				end
			end
			return out
		end)
		return if ok then result else nil
	end,
	write = function(board: Board, userId: number, value: number): boolean
		local store = board.store
		if not store then
			return false
		end
		return (pcall(function()
			store:SetAsync(tostring(userId), value)
		end))
	end,
	nameOf = function(userId: number): string?
		local ok, name = pcall(Players.GetNameFromUserIdAsync, Players, userId)
		return if ok and typeof(name) == "string" then name else nil
	end,
}

local function plaza(): Instance?
	return Workspace:FindFirstChild("Plaza")
end

-- A chef's name for a board: at once if they are here or were asked about before,
-- otherwise "..." now and the name on the next drawing.
local function nameFor(userId: number): string
	local known = names[userId]
	if known then
		return known
	end
	local here = Players:GetPlayerByUserId(userId)
	if here then
		names[userId] = here.DisplayName
		return here.DisplayName
	end
	if not lookups[userId] then
		lookups[userId] = true
		-- deferred: a name Roblox already knows comes back without yielding, and drawing
		-- again from inside this drawing would be overwritten by the "..." below
		task.defer(function()
			names[userId] = deps.nameOf(userId) or ("Chef " .. userId)
			lookups[userId] = nil
			Boards.draw()
		end)
	end
	return "..."
end

local function amount(value: number): string
	local whole = tostring(math.floor(value))
	local out = whole:reverse():gsub("(%d%d%d)", "%1,"):reverse()
	return (out:gsub("^,", ""))
end

-- Writes what is known onto the boards standing in the plaza (if there is one).
function Boards.draw()
	local court = plaza()
	local folder = court and court:FindFirstChild("Boards")
	if not folder then
		return
	end
	for _, board in boards do
		local model = folder:FindFirstChild(board.name)
		local gui = model and model:FindFirstChild("Face", true)
		if gui then
			for index = 1, ROWS do
				local row = gui:FindFirstChild("Row" .. index)
				local who = row and row:FindFirstChild("Who")
				local value = row and row:FindFirstChild("Value")
				local entry = board.top[index]
				if who and who:IsA("TextLabel") and value and value:IsA("TextLabel") then
					who.Text = if entry then nameFor(entry.userId) else "-"
					value.Text = if not entry
						then ""
						elseif board.unit == "R$" then "R$ " .. amount(entry.value)
						else amount(entry.value) .. " stars"
				end
			end
		end
	end
end

-- What a chef has now, per board (nil: not known yet, so nothing is written).
local function current(player: Player): { [string]: number? }
	local _, stars = Data.totals(player)
	local donated = player:GetAttribute("Donated")
	return {
		stars = if Data.loaded(player) then stars else nil,
		donated = if player:GetAttribute("WalletReady") == true
				and typeof(donated) == "number"
			then donated
			else nil,
	}
end

-- Slots a chef's own number into the list this server shows, so a new star or a tip is on
-- the board straight away rather than at the next read.
local function place(board: Board, userId: number, value: number)
	for index, entry in board.top do
		if entry.userId == userId then
			table.remove(board.top, index)
			break
		end
	end
	if value > 0 then
		table.insert(board.top, { userId = userId, value = value })
		table.sort(board.top, function(a, b)
			return if a.value == b.value then a.userId < b.userId else a.value > b.value
		end)
		while #board.top > ROWS do
			table.remove(board.top)
		end
	end
end

-- Writes every number that has changed since this server last wrote it.
function Boards.flush()
	for _, player in Players:GetPlayers() do
		local have = current(player)
		for key, board in boards do
			local value = have[key]
			if value and value > 0 and board.written[player.UserId] ~= value then
				if deps.write(board, player.UserId, value) then
					board.written[player.UserId] = value
				end
				place(board, player.UserId, value)
			end
		end
	end
	Boards.draw()
end

function Boards.refresh()
	for _, board in boards do
		local top = deps.read(board)
		if top then
			board.top = top
		end
	end
	-- (what the chefs here have may be newer than what was just read)
	for _, player in Players:GetPlayers() do
		local have = current(player)
		for key, board in boards do
			local value = have[key]
			if value and value > 0 then
				place(board, player.UserId, value)
			end
		end
	end
	Boards.draw()
end

-- Name tags --------------------------------------------------------------------------------

local function label(parent: Instance, name: string, size: UDim2, position: UDim2, color: Color3)
	local text = Instance.new("TextLabel")
	text.Name = name
	text.Size = size
	text.Position = position
	text.BackgroundTransparency = 1
	text.Font = Enum.Font.FredokaOne
	text.TextScaled = true
	text.TextColor3 = color
	text.TextStrokeColor3 = UI.ink
	text.TextStrokeTransparency = 0
	text.Parent = parent
	return text
end

-- Puts a chef's tag on (in the plaza) or takes it off (anywhere else), and brings its
-- numbers up to date.
function Boards.tag(player: Player)
	local character = player.Character
	if character then
		local wins, stars = Data.totals(player)
		Boards.tagBody(character, player.DisplayName, stars, wins)
	end
end

-- The same for any body (a stand-in chef has one too).
function Boards.tagBody(character: Model, title: string, stars: number, wins: number)
	local head = character:FindFirstChild("Head")
	if not head or not head:IsA("BasePart") then
		return
	end
	local tag = head:FindFirstChild("ChefTag")
	if not plaza() then
		if tag then
			tag:Destroy()
		end
		return
	end
	if not tag or not tag:IsA("BillboardGui") then
		local made = Instance.new("BillboardGui")
		made.Name = "ChefTag"
		made.Size = UDim2.fromScale(7, 1.9)
		made.StudsOffsetWorldSpace = Vector3.new(0, 3.4, 0)
		made.MaxDistance = 90
		made.LightInfluence = 0
		made.Adornee = head
		label(made, "Name", UDim2.fromScale(1, 0.52), UDim2.fromScale(0, 0), UI.white)
		label(made, "Stats", UDim2.fromScale(1, 0.44), UDim2.fromScale(0, 0.54), UI.sun)
		made.Parent = head
		tag = made
	end
	local name = tag:FindFirstChild("Name")
	local stats = tag:FindFirstChild("Stats")
	if name and name:IsA("TextLabel") then
		name.Text = title
	end
	if stats and stats:IsA("TextLabel") then
		stats.Text = string.format("⭐ %s   🏆 %s", amount(stars), amount(wins))
	end
end

function Boards.init()
	for key, board in boards do
		local ok, store = pcall(function()
			return DataStoreService:GetOrderedDataStore("OrderUp_Top_" .. key .. "_v1")
		end)
		board.store = if ok then store else nil
	end
	Chefs.CharacterReady:Connect(function(player)
		Boards.tag(player)
	end)
	Data.Changed:Connect(function(player)
		Boards.tag(player)
	end)
	-- a tip goes on the board as soon as the wallet has it
	local function watch(player: Player)
		player:GetAttributeChangedSignal("Donated"):Connect(function()
			task.spawn(Boards.flush)
		end)
	end
	Players.PlayerAdded:Connect(watch)
	for _, player in Players:GetPlayers() do
		watch(player)
	end
	Players.PlayerRemoving:Connect(function(player)
		-- one last write of anything new, then forget them
		local have = current(player)
		for key, board in boards do
			local value = have[key]
			if value and value > 0 and board.written[player.UserId] ~= value then
				task.spawn(deps.write, board, player.UserId, value)
			end
			board.written[player.UserId] = nil
		end
	end)
end

function Boards.start()
	task.spawn(function()
		while true do
			for _, player in Players:GetPlayers() do
				Boards.tag(player)
			end
			task.wait(TAG_STEP)
		end
	end)
	task.spawn(function()
		while true do
			task.wait(FLUSH)
			Boards.flush()
		end
	end)
	while true do
		-- (no plaza yet, or a kitchen: look again soon, so a new plaza's boards fill quickly)
		if plaza() then
			Boards.refresh()
			task.wait(REFRESH)
		else
			task.wait(TAG_STEP)
		end
	end
end

-- For tests and tooling.
function Boards._debug()
	return {
		deps = deps,
		boards = boards,
		names = names,
		amount = amount,
		place = place,
	}
end

return Boards
