-- Engine check (python3 tools/oc.py run tests/engine/boards.luau): builds the plaza and
-- fills its two notice boards from stand-ins for the OrderedDataStores, then puts a name
-- tag on a stand-in chef. There are no players in a Luau Execution session, so the
-- numbers come through Boards._debug().deps.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

local Shared = ReplicatedStorage.Shared
local Server = ServerScriptService.Server
local Net = require(Shared.Net)
local Store = require(Shared.Store)

local failures = {}
local function check(label, ok, detail)
	if not ok then
		table.insert(failures, label .. (if detail ~= nil then ": " .. tostring(detail) else ""))
	end
end

Net.setup()
local ORDER = { "Chefs", "Data", "Wallet", "Kitchen", "Shop", "Party", "Round", "Hub", "Boards" }
local systems = {}
for _, name in ORDER do
	systems[name] = require(Server.Systems[name])
end
for _, name in ORDER do
	systems[name].init()
end
systems.Wallet._debug().useMemory()
for _, name in { "Chefs", "Data", "Kitchen", "Party" } do
	task.spawn(systems[name].start)
end
local Round, Hub, Boards = systems.Round, systems.Hub, systems.Boards
Round._debug().toHub()
Hub._debug().open()

local plaza = workspace:FindFirstChild("Plaza")
local folder = plaza and plaza:FindFirstChild("Boards")
check("the plaza has its boards", folder ~= nil)
local chefs = folder and folder:FindFirstChild("TopChefs")
local donors = folder and folder:FindFirstChild("TopDonors")
check("one for chefs and one for donors", chefs ~= nil and donors ~= nil)
local prompt = donors and donors:FindFirstChild("DonatePrompt", true)
check(
	"the donors' board has a tip jar to walk up to",
	prompt ~= nil and prompt:IsA("ProximityPrompt")
)

local function row(board, index)
	local face = board:FindFirstChild("Face", true)
	local line = face and face:FindFirstChild("Row" .. index)
	return line and line.Who.Text, line and line.Value.Text
end
check("ten rows each", row(chefs, 10) ~= nil and row(donors, 10) ~= nil)
check("empty to begin with", row(chefs, 1) == "-")

local debug = Boards._debug()
local wrote = {}
debug.deps.read = function(board)
	if board.name == "TopChefs" then
		return {
			{ userId = 11, value = 54 },
			{ userId = 12, value = 31 },
			{ userId = 13, value = 7 },
		}
	end
	return { { userId = 12, value = 1500 }, { userId = 14, value = 10 } }
end
debug.deps.write = function(board, userId, value)
	table.insert(wrote, board.name .. ":" .. userId .. ":" .. value)
	return true
end
debug.deps.nameOf = function(userId)
	return "Chef" .. userId
end
Boards.refresh()
task.wait(0.3)
local who, value = row(chefs, 1)
check(
	"the top chef leads the stars board",
	who == "Chef11" and value == "54 stars",
	tostring(who) .. " " .. tostring(value)
)
who, value = row(chefs, 3)
check("in order", who == "Chef13" and value == "7 stars", tostring(who))
check("the rest stay empty", row(chefs, 4) == "-")
who, value = row(donors, 1)
check("donors show Robux", who == "Chef12" and value == "R$ 1,500", tostring(value))
who, value = row(donors, 2)
check("down to the smallest tip", who == "Chef14" and value == "R$ 10", tostring(value))

-- a chef's own new number slots in at once
debug.place(debug.boards.donated, 15, 500)
Boards.draw()
task.wait(0.3)
who, value = row(donors, 2)
check("a new tip goes straight on the board", who == "Chef15" and value == "R$ 500", tostring(who))
debug.place(debug.boards.donated, 15, 2000)
Boards.draw()
who, value = row(donors, 1)
check(
	"and a bigger one moves them up, once",
	value == "R$ 2,000" and select(1, row(donors, 3)) == "Chef14"
)
for index = 1, 14 do
	debug.place(debug.boards.stars, 100 + index, index)
end
check("a board never holds more than ten", #debug.boards.stars.top == 10, #debug.boards.stars.top)
check("thousands are grouped", debug.amount(1234567) == "1,234,567" and debug.amount(999) == "999")

-- donation products: five of them, never in the coin shop
check("five tips to choose from", #Store.donations == 5, #Store.donations)
local clean = true
for _, product in Store.donations do
	if
		not product.donation
		or product.coins ~= 0
		or next(product.boosts) ~= nil
		or product.id <= 0
	then
		clean = false
	end
end
check("each gives nothing and is for sale", clean)
for _, product in Store.products do
	if product.donation then
		clean = false
	end
end
check("the coin shop sells none of them", clean)

-- name tags: on in the plaza, off outside it
local body = Instance.new("Model")
local head = Instance.new("Part")
head.Name = "Head"
head.Anchored = true
head.Parent = body
body.Parent = workspace
local chef = { Character = body, DisplayName = "Pepper", UserId = 77 }
Boards.tag(chef)
local tag = head:FindFirstChild("ChefTag")
check("a chef in the plaza wears a tag", tag ~= nil and tag:IsA("BillboardGui"))
check(
	"with their name",
	tag and tag.Name == "ChefTag" and tag:FindFirstChild("Name").Text == "Pepper"
)
local stats = tag and tag:FindFirstChild("Stats").Text or ""
check("and their stars and wins", string.find(stats, "0") ~= nil and #stats > 3, stats)
Boards.tag(chef)
local count = 0
for _, child in head:GetChildren() do
	if child.Name == "ChefTag" then
		count += 1
	end
end
check("only ever one tag", count == 1, count)
Hub._debug().close()
task.wait(0.2)
Boards.tag(chef)
check(
	"outside the plaza the tag comes off",
	workspace:FindFirstChild("Plaza") ~= nil or head:FindFirstChild("ChefTag") == nil
)
body:Destroy()

return { failures = failures, steps = wrote }
