-- Engine check (python3 tools/oc.py run tests/engine/client.luau --timeout 240 --out client.json)
--
-- Boots the real server systems AND the real client controllers in one headless
-- session and plays through plaza -> queue -> party lobby -> countdown -> service ->
-- results. There is no player in a Luau Execution session, so the client is pointed at
-- stand-ins through Local.configure: a folder for the player's attributes, SurfaceGuis
-- for its screens, and a rig for its character; the other chefs are user ids with names.
-- Returns: checks that failed, every error or warning the engine logged, and UI + scene
-- dumps for tools/preview.
local HttpService = game:GetService("HttpService")
local LogService = game:GetService("LogService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")
local ServerStorage = game:GetService("ServerStorage")
local StarterPlayer = game:GetService("StarterPlayer")
local Workspace = game:GetService("Workspace")

-- tools/shots.py rewrites this line to preview other screens (phones, tablets).
local VIEW_W, VIEW_H, DEVICE = 1280, 720, "keyboard"
-- The session hands back at most 4 MB, so tools/shots.py takes the pictures in three
-- passes: 1 the main screens, 2 the shop window's pages, 3 the other kitchens. 0 takes all.
local SHOT_PASS = 0

local problems = {}
LogService.MessageOut:Connect(function(message, kind)
	if kind == Enum.MessageType.MessageError or kind == Enum.MessageType.MessageWarning then
		table.insert(problems, kind.Name .. ": " .. message)
	end
end)

local failures = {}
local function check(label, ok, detail)
	if not ok then
		table.insert(
			failures,
			label .. (if detail ~= nil then " (" .. tostring(detail) .. ")" else "")
		)
	end
end

local Shared = ReplicatedStorage.Shared
local Server = ServerScriptService.Server
local Client = StarterPlayer.StarterPlayerScripts.Client
local Config = require(Shared.Config)
local Items = require(Shared.Items)
local Levels = require(Shared.Levels)
local Net = require(Shared.Net)
local Palette = require(Shared.Palette)
local Recipes = require(Shared.Recipes)
local Store = require(Shared.Store)
local GuiDump = require(ServerStorage.Dev.GuiDump)
local SceneDump = require(ServerStorage.Dev.SceneDump)

-- Server ---------------------------------------------------------------------------------
Net.setup()
local systems = {}
local ORDER = { "Chefs", "Data", "Wallet", "Kitchen", "Shop", "Party", "Round", "Gadgets", "Hub" }
for _, name in ORDER do
	systems[name] = require(Server.Systems[name])
end
for _, name in ORDER do
	systems[name].init()
end
systems.Wallet._debug().useMemory() -- nothing here touches a real wallet
systems.Round._debug().setAllowEmpty(true)
systems.Round._debug().setDone(false) -- every kitchen open, until the test of the locks
for _, name in ORDER do
	if systems[name].start then
		task.spawn(systems[name].start)
	end
end
task.wait(0.3)
local Round, Kitchen, Hub = systems.Round, systems.Kitchen, systems.Hub
local Mode = require(Server.Mode)
local roundState = ReplicatedStorage:WaitForChild("RoundState")

-- The other chefs: just ids, names and seats. In the plaza the test says where they stand.
local ME, BISCUIT, MANGO = 1, 2, 3
local NAMES = { [ME] = "Pepper", [BISCUIT] = "Biscuit", [MANGO] = "Mango" }
local standing = {} -- user id -> position, for the stand-in chefs

-- With no Players the server's party list is empty, so the test publishes the party the
-- client should see (and does so again whenever the server republishes the round).
local partyLeader = ME
local function fakeParty(leader)
	partyLeader = leader or partyLeader
	roundState:SetAttribute("Party", HttpService:JSONEncode({ ME, BISCUIT }))
	roundState:SetAttribute("Leader", partyLeader)
end

-- Stand-in local player ------------------------------------------------------------------
local fakePlayer = Instance.new("Folder")
fakePlayer.Name = "FakePlayer"
fakePlayer:SetAttribute("Held", "")
fakePlayer:SetAttribute("Using", 0)
fakePlayer:SetAttribute("Seat", 1)
fakePlayer:SetAttribute(
	"Best",
	HttpService:JSONEncode({
		diner = { score = 215, stars = 2 },
		market = { score = 96, stars = 1 },
	})
)
fakePlayer.Parent = ReplicatedStorage
-- the stand-in has a wallet and a place in the shop, and counts as a chef in the rounds
systems.Wallet._debug().open(ME, fakePlayer)
systems.Shop._debug().join(ME, fakePlayer)
systems.Round._debug().setStandIns({ ME })

local fakeGui = Instance.new("Folder")
fakeGui.Name = "FakePlayerGui"
fakeGui.Parent = Workspace

local rig
local okRig, rigError = pcall(function()
	rig = Players:CreateHumanoidModelFromDescription(
		Instance.new("HumanoidDescription"),
		Enum.HumanoidRigType.R6
	)
end)
if not okRig or not rig then
	rig = Instance.new("Model")
	local hrp = Instance.new("Part")
	hrp.Name = "HumanoidRootPart"
	hrp.Size = Vector3.new(2, 2, 1)
	hrp.Parent = rig
	Instance.new("Humanoid").Parent = rig
	rig.PrimaryPart = hrp
end
rig.Name = "FakeChef"
local rigRoot = rig:FindFirstChild("HumanoidRootPart")
rigRoot.Anchored = true
rig.PrimaryPart = rigRoot -- older R6 models pivot on the head
rig.Parent = Workspace

local camera = Instance.new("Camera")
camera.Parent = Workspace

local surfaces = {}
local Local = require(Client.Local)
Local.configure({
	userId = ME,
	attributes = fakePlayer,
	gui = fakeGui,
	character = function()
		return rig
	end,
	camera = camera,
	viewport = Vector2.new(VIEW_W, VIEW_H),
	device = DEVICE,
	names = NAMES,
	seats = { [ME] = 1, [BISCUIT] = 2, [MANGO] = 3 },
	screen = function(name, displayOrder)
		local part = Instance.new("Part")
		part.Name = name .. "Host"
		part.Anchored = true
		part.Transparency = 1
		part.Size = Vector3.new(VIEW_W / 100, VIEW_H / 100, 1)
		part.CFrame = CFrame.new(0, -300, 0)
		part.Parent = fakeGui
		local surface = Instance.new("SurfaceGui")
		surface.Name = name
		surface.SizingMode = Enum.SurfaceGuiSizingMode.FixedSize
		surface.CanvasSize = Vector2.new(VIEW_W, VIEW_H)
		surface.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
		surface.Adornee = part
		surface.Parent = part
		surface:SetAttribute("DisplayOrder", displayOrder)
		surfaces[name] = surface
		return surface
	end,
})

-- Client ---------------------------------------------------------------------------------
require(Client.Boot).run()
local State = require(Client.State)
local World = require(Client.Controllers.World)
local Input = require(Client.Controllers.Input)
local Camera = require(Client.Controllers.Camera)
local Hud = require(Client.Controllers.Hud)
local Cinema = require(Client.Controllers.Cinema)
local QuickChat = require(Client.Controllers.QuickChat)
local Menus = require(Client.Controllers.Menus)
local Plaza = require(Client.Controllers.Plaza)
local ShopClient = require(Client.Controllers.Shop)
local ShopView = require(Client.UI.ShopView)
local Twist = require(Client.Controllers.Twist)
local WorldFx = require(Client.Controllers.WorldFx)
task.wait(0.4)

local out = {
	rig = if okRig then "r6" else "fallback: " .. tostring(rigError),
	steps = {},
	dumps = {},
	scenes = {},
	cameras = {},
	aliases = {}, -- snapshot name -> the snapshot whose scene it is drawn over
}

local function describe(item)
	if not item then
		return ""
	end
	if item.kind == "plate" then
		local dirty = if item.dirty then 1 else 0
		return `p:{dirty}:{table.concat(item.contents, ",")}:{item.count}`
	elseif item.kind == "tool" then
		return `t:{item.ingredient}:`
	end
	return `i:{item.ingredient}:{item.state}`
end

-- The server publishes Held/Using on the Player; with no Player, mirror them by hand.
local function mirror()
	local loaded = Kitchen._current()
	local me = loaded and loaded.sim:getPlayer(ME)
	fakePlayer:SetAttribute("Held", if me then describe(me.held) else "")
	fakePlayer:SetAttribute("Using", if me and me.using then me.using else 0)
end

local function sim()
	return Kitchen._current().sim
end

local function find(kind, ingredient, nth)
	local seen = 0
	for _, s in sim().stations do
		if s.kind == kind and s.reachable and (not ingredient or s.ingredient == ingredient) then
			seen += 1
			if seen == (nth or 1) then
				return s
			end
		end
	end
	error("no station " .. kind .. " " .. tostring(ingredient))
end

-- Stand the rig in front of a station, facing it, and let the client notice.
local function standAt(station)
	local model = Kitchen._current().built.stations[station.id]
	local pos, face = model:GetAttribute("Pos"), model:GetAttribute("Face")
	local feet = Vector3.new(pos.X, 3, pos.Z) + face * 3.3
	rig:PivotTo(CFrame.lookAt(feet, Vector3.new(pos.X, 3, pos.Z)))
	task.wait(0.12)
end

local function grab(station, label)
	standAt(station)
	local target = Input.target()
	check(
		label .. ": client targets the station",
		target ~= nil and target.id == station.id,
		target and target.id
	)
	local before = #Net.sent
	Input.grab()
	local sent = Net.sent[#Net.sent]
	check(
		label .. ": Grab request sent",
		#Net.sent == before + 1 and sent.name == "Grab" and sent.args[1] == station.id
	)
	local ok = sim():grab(ME, station.id)
	mirror()
	task.wait(0.1)
	return ok
end

local function run(seconds)
	local t = 0
	while t < seconds do
		sim():step(0.05)
		t += 0.05
	end
	mirror()
end

local function snapshot(name, extras, sceneOf)
	local late = string.find(name, "^perks") ~= nil
		or string.find(name, "^tutorial") ~= nil
		or name == "music"
		or name == "waiting"
		or name == "donate"
		or name == "admin"
	local core = table.find({
		"hub",
		"hub_queue",
		"shop",
		"shop_coins",
		"shop_gadgets",
		"lobby",
		"modes",
		"cooking",
		"playing",
		"served",
		"results",
		"fire",
		"gadgets",
		"shout",
		"twist",
	}, name) ~= nil
	local part = if late then 2 elseif core then 1 else 3 -- 3: the tour of the kitchens
	if SHOT_PASS ~= 0 and SHOT_PASS ~= part then
		return
	end
	local list = {}
	for _, surface in surfaces do
		table.insert(list, surface)
	end
	table.sort(list, function(a, b)
		return a:GetAttribute("DisplayOrder") < b:GetAttribute("DisplayOrder")
	end)
	out.dumps[name] = GuiDump.dumpAll(list, true)

	local billboards = {}
	local folder = fakeGui:FindFirstChild("OrderUpWorld")
	if folder then
		for _, gui in folder:GetChildren() do
			if gui:IsA("BillboardGui") and gui.Enabled and gui.Adornee then
				local adornee = gui.Adornee
				local at = if adornee:IsA("Attachment")
					then adornee.WorldPosition
					else adornee.Position
				at += gui.StudsOffsetWorldSpace
				table.insert(
					billboards,
					{ name = gui.Name, pos = { at.X, at.Y, at.Z }, dump = GuiDump.dump(gui, true) }
				)
			end
		end
	end
	out.dumps[name .. "_billboards"] = billboards

	if sceneOf then
		out.aliases[name] = sceneOf -- same world as that one: no need to send it twice
		return
	end
	local kitchen = Workspace:FindFirstChild("Kitchen")
	local plaza = Workspace:FindFirstChild("Plaza")
	local cf = Camera.goal()
	local world = kitchen or plaza
	if world and cf then
		local theme = Palette.theme(if kitchen then kitchen:GetAttribute("Theme") else "plaza")
		local roots = { world, rig }
		for _, extra in extras or {} do
			table.insert(roots, extra)
		end
		out.scenes[name] = SceneDump.encode(roots, name, theme.backdrop)
		local look = cf.Position + cf.LookVector * 60
		out.cameras[name] = { cf.Position.X, cf.Position.Y, cf.Position.Z, look.X, look.Y, look.Z }
	end
end

-- 0. The plaza --------------------------------------------------------------------------
do
	check("server starts as the plaza", Mode.get() == "hub", Mode.get())
	check("phase hub", State.phase() == "hub", State.phase())
	check("client found the plaza", World.plaza() ~= nil)
	check("no kitchen yet", World.kitchen() == nil)
	local lobbyView = Menus.views()
	check("kitchen picker hidden in the plaza", lobbyView ~= nil and lobbyView.shown == false)
	local hud = Hud.view()
	check("no score or clock in the plaza", not hud.scoreCard.Visible and not hud.timerCard.Visible)

	local hub = Hub._debug()
	local built = hub.built
	hub.deps.positions = function()
		local positions = table.clone(standing)
		positions[ME] = rigRoot.Position
		return positions
	end
	hub.deps.friends = function(a, b)
		return (a == ME and b == BISCUIT) or (a == BISCUIT and b == ME)
	end
	hub.deps.notify = function(userId, code)
		if userId == ME then
			Net.sendAll("Notice", code)
		end
	end

	-- arrive at the spawn: welcome hint up, no queue panel, one sign per queue
	rig:PivotTo(built.spawns[4])
	task.wait(0.5)
	local view = Plaza.view()
	check("plaza screen shown", view ~= nil and view.root.Visible)
	check("welcome hint shown", view.welcome.Visible)
	check("queue panel hidden", view.shown == false)
	check("not in a queue", Plaza.queue() == nil)
	local signCount = 0
	for _ in Plaza._debug().signs do
		signCount += 1
	end
	check("a sign over every queue", signCount == #built.pads, signCount)
	local cf = Camera.goal()
	check("camera frames the plaza", cf ~= nil)

	-- stand-in bodies so the pictures show a busy plaza
	local bodies = {}
	local function body(userId, position)
		local clone = bodies[userId]
		if not clone then
			clone = rig:Clone()
			clone.Name = "Chef" .. userId
			clone.Parent = Workspace
			bodies[userId] = clone
		end
		clone:PivotTo(CFrame.new(position.X, 3, position.Z))
		standing[userId] = Vector3.new(position.X, 3, position.Z)
	end
	local function extras()
		local list = {}
		for _, clone in bodies do
			table.insert(list, clone)
		end
		return list
	end
	local function padOfSize(size, nth)
		local seen = 0
		for _, pad in built.pads do
			if pad.size == size then
				seen += 1
				if seen == (nth or 1) then
					return pad
				end
			end
		end
	end
	local trio, duo, solo = padOfSize(3), padOfSize(2, 2), padOfSize(1, 2)

	-- other chefs fill a couple of queues
	body(MANGO, solo.position)
	body(4, duo.position + Vector3.new(-2, 0, 0))
	body(5, Vector3.new(-6, 0, 12))
	task.wait(0.4)
	check("another chef's queue shows on its pad", solo.model:GetAttribute("Members") == "3")
	snapshot("hub", extras())

	-- a full queue turns me away
	rig:PivotTo(CFrame.new(solo.position.X + 1.5, 3, solo.position.Z + 1))
	task.wait(0.5)
	check(
		"a full table says so",
		view.toast.Visible and view.toastText.Text == "That table is full",
		view.toastText.Text
	)
	check("and does not let me in", Plaza.queue() == nil)

	-- first onto the trio table: I lead it
	rig:PivotTo(CFrame.new(trio.position.X - 1.6, 3, trio.position.Z + 0.6))
	task.wait(0.5)
	local queue = Plaza.queue()
	check("stepping on a table joins its queue", queue ~= nil and queue.id == trio.id)
	check("first in leads", Plaza.leading())
	check("queue panel slides in", view.shown == true)
	check("welcome hint steps aside", not view.welcome.Visible)
	check("panel title", view.title.Text == "TRIO TABLE", view.title.Text)
	check("panel count", view.count.Text == "1 / 3", view.count.Text)
	check("leader sees the buttons", view.lock.root.Visible and view.start.root.Visible)
	check(
		"my row",
		view.rows[1].name.Text == "Pepper (you)" and view.rows[1].hat.Visible,
		view.rows[1].name.Text
	)
	check("open seats listed", view.rows[2].name.Text == "Open seat", view.rows[2].name.Text)

	body(BISCUIT, trio.position + Vector3.new(1.8, 0, 0.4))
	task.wait(0.4)
	check(
		"a second chef appears in the list",
		view.rows[2].name.Text == "Biscuit",
		view.rows[2].name.Text
	)
	check(
		"status counts the missing chef, and the seconds until the table leaves anyway",
		string.match(view.status.Text, "^Waiting for 1 more chef %- starting in %d+$") ~= nil,
		view.status.Text
	)

	-- friends only: the button asks, the server applies, the panel and sign follow
	local before = #Net.sent
	Plaza._debug().toggleLock()
	local sent = Net.sent[#Net.sent]
	check(
		"lock request sent",
		#Net.sent == before + 1 and sent.name == "QueueLock" and sent.args[1] == true
	)
	hub.requestLock(ME, true)
	task.wait(0.4)
	check("panel shows the lock", view.lock.label.Text == "Friends only: On", view.lock.label.Text)
	check("friend stays in a locked queue", view.count.Text == "2 / 3", view.count.Text)
	check("pad sign shows the lock", Plaza._debug().signs[trio.model].lock.Visible)
	snapshot("hub_queue", extras())

	-- start now: short countdown, then this server becomes the party's kitchen server
	before = #Net.sent
	Plaza._debug().startNow()
	check(
		"start request sent",
		#Net.sent == before + 1 and Net.sent[#Net.sent].name == "QueueStart"
	)
	hub.requestStart(ME)
	task.wait(0.4)
	check("panel counts down", string.find(view.status.Text, "Leaving in") ~= nil, view.status.Text)
	check("start button waits", view.start.label.Text == "Starting...", view.start.label.Text)

	local waited = 0
	while Mode.get() ~= "party" and waited < 8 do
		waited += task.wait(0.1)
	end
	check("the queue launched", Mode.get() == "party", Mode.get())
	task.wait(0.5)
	for _, clone in bodies do
		clone:Destroy()
	end
	table.clear(standing)
	check("plaza gone on the client", World.plaza() == nil)
	check("plaza screen hidden", not view.root.Visible)
	check("phase lobby", State.phase() == "lobby", State.phase())
	table.insert(out.steps, "plaza ok")
end

-- 1. Lobby -------------------------------------------------------------------------------
fakeParty(ME)
task.wait(0.2)

-- 1-. Waiting for players: a kitchen server holds the lead until its party has landed
do
	local Waiting = require(Client.Controllers.Waiting)
	local screen = Waiting.view()
	check("no waiting screen once the party is together", not screen.root.Visible)
	roundState:SetAttribute("Expected", HttpService:JSONEncode({ ME, BISCUIT, 77 }))
	roundState:SetAttribute("Leader", 0)
	roundState:SetAttribute("Gathering", true)
	task.wait(0.2)
	check("waiting screen shows while the party gathers", screen.root.Visible and screen.shown)
	check("the kitchen behind it is blurred", Waiting.blur().Size > 10, Waiting.blur().Size)
	check("it counts who is here", screen.count.Text == "2 of 3 chefs here", screen.count.Text)
	check("a face for each chef", screen.faces[3].root.Visible and not screen.faces[4].root.Visible)
	check(
		"arrived chefs are ticked",
		screen.faces[1].tick.Visible and not screen.faces[3].tick.Visible
	)
	check("it names the kitchen", screen.kitchen.Text == State.level().name, screen.kitchen.Text)
	snapshot("waiting", nil, "lobby")
	roundState:SetAttribute("Gathering", false)
	fakeParty(ME)
	task.wait(0.2)
	check("it lifts when everyone has arrived", not screen.root.Visible)
	check("and the blur clears", Waiting.blur().Size == 0, Waiting.blur().Size)
	table.insert(out.steps, "waiting ok")
end

-- 1a. The shop: coins arrive, a boost is bought with them and switched on for the round
do
	local shop = ShopClient.view()
	local server = systems.Shop._debug()
	local lobbyView = Menus.views()
	check("wallet chip shows in the lobby", shop.chip.root.Visible)
	check("the wallet starts empty", shop.chipLabel.Text == "0", shop.chipLabel.Text)
	check("no boosts yet: the switch offers the shop", lobbyView.tray.time.label.Text == "+")

	-- a coin pack, as Roblox reports it
	local pack = Store.products[2]
	local granted = Enum.ProductPurchaseDecision.PurchaseGranted
	local receipt = { PlayerId = ME, PurchaseId = "client-test-1", ProductId = pack.id }
	check("receipt granted", server.processReceipt(receipt) == granted)
	check("the same receipt again is still 'granted'", server.processReceipt(receipt) == granted)
	task.wait(0.2)
	check("coins arrive once", State.coins() == pack.coins, State.coins())
	check("chip follows", shop.chipLabel.Text == ShopView.comma(pack.coins), shop.chipLabel.Text)

	-- a switch with nothing behind it opens the shop on the boosts page
	Menus._debug().toggleBoost("time")
	check("shop opens", shop.open and shop.panel.Visible and shop.pages.Boosts.Visible)
	check("balance in the window", shop.balance.Text == ShopView.comma(pack.coins))
	check("boost is affordable", shop.boosts.time.buy.root.Active)
	local time = Store.boost("time")
	local sentBefore = #Net.sent
	ShopClient._debug().buyBoost("time")
	local sent = Net.sent[#Net.sent]
	check(
		"buying asks the server",
		#Net.sent == sentBefore + 1 and sent.name == "BuyBoost" and sent.args[1] == "time"
	)
	check("the button waits for the answer", shop.boosts.time.buy.label.Text == "...")
	ShopClient._debug().buyBoost("time")
	check("and cannot be pressed twice", #Net.sent == sentBefore + 1)
	server.buyBoost(ME, "time")
	task.wait(0.2)
	check("coins spent", State.coins() == pack.coins - time.cost, State.coins())
	check("boost owned", State.boosts().time == 1)
	check(
		"the card says so",
		shop.boosts.time.owned.Text == "You have 1",
		shop.boosts.time.owned.Text
	)
	check(
		"button shows its price again",
		shop.boosts.time.buy.label.Text == tostring(time.cost),
		shop.boosts.time.buy.label.Text
	)
	task.wait(0.4) -- let the window finish opening
	snapshot("shop", nil, "lobby")

	-- Robux items open Roblox's prompts; nothing is granted on the client
	ShopView.setTab(shop, "Coins")
	check("coins page", shop.pages.Coins.Visible and not shop.pages.Boosts.Visible)
	ShopClient._debug().setPrices({ [pack.id] = pack.price })
	check(
		"price on the button",
		shop.products[pack.key].buy.label.Text == "R$" .. pack.price,
		shop.products[pack.key].buy.label.Text
	)
	check("bigger packs say what they are worth", shop.products[pack.key].value.Visible)
	check(
		"the smallest does not",
		not shop.products[Store.products[1].key].value.Visible,
		shop.products[Store.products[1].key].value.Text
	)
	ShopClient._debug().prompt("product", pack.id)
	check(
		"a product prompt",
		ShopClient.prompted[1].kind == "product" and ShopClient.prompted[1].id == pack.id
	)
	check("no coins from a prompt alone", State.coins() == pack.coins - time.cost)
	task.wait(0.3)
	snapshot("shop_coins", nil, "lobby")

	ShopView.setTab(shop, "Gadgets")
	check(
		"the gadget passes are on their own tab",
		shop.passes.lucky_cat.buy.label.Text == "R$" .. Store.pass("lucky_cat").price
	)
	check(
		"with the charge packs",
		shop.products.gadget_spray ~= nil and shop.products.gadget_bell ~= nil
	)
	task.wait(0.2)
	snapshot("shop_gadgets", nil, "lobby")

	ShopView.setTab(shop, "Passes")
	local vip = Store.pass("vip")
	check("pass for sale", shop.passes.vip.buy.label.Text == "R$" .. vip.price)
	ShopClient._debug().prompt("pass", vip.id)
	check(
		"a pass prompt",
		ShopClient.prompted[2].kind == "pass" and ShopClient.prompted[2].id == vip.id
	)
	check("not owned by asking", State.passes().vip ~= true)
	server.setPass(ME, "vip", true) -- as if Roblox had confirmed the purchase
	task.wait(0.2)
	check("pass owned", State.passes().vip == true)
	check(
		"its button says so and cannot be pressed",
		shop.passes.vip.buy.label.Text == "Owned" and not shop.passes.vip.buy.root.Active,
		shop.passes.vip.buy.label.Text
	)
	check("VIP star in the party list", lobbyView.rows[1].vip.Visible)
	check("but not on the others", not lobbyView.rows[2].vip.Visible)
	-- (no picture of this tab: the session may only hand back 4 MB, and the Gadgets tab above shows the same cards)
	ShopClient.close()
	task.wait(0.3)
	check("shop closed", not shop.open and not shop.panel.Visible)

	-- the lobby switch: on for the next round
	check(
		"switch shows the boost",
		lobbyView.tray.time.label.Text == "x1",
		lobbyView.tray.time.label.Text
	)
	sentBefore = #Net.sent
	Menus._debug().toggleBoost("time")
	sent = Net.sent[#Net.sent]
	check(
		"switching on asks the server",
		#Net.sent == sentBefore + 1
			and sent.name == "Arm"
			and sent.args[1] == "time"
			and sent.args[2] == true
	)
	check("still off until the server says so", lobbyView.tray.time.label.Text == "x1")
	server.arm(ME, "prep", true)
	check("a boost you do not own cannot be switched on", State.armed().prep ~= true)
	server.arm(ME, "time", true)
	task.wait(0.2)
	check("switched on", State.armed().time == true and lobbyView.tray.time.label.Text == "ON")
	table.insert(out.steps, "shop ok")
end
do
	local lobbyView, resultsView = Menus.views()
	check("lobby panel shown", lobbyView ~= nil and lobbyView.shown == true)
	check("results hidden", resultsView ~= nil and resultsView.shown == false)
	check("kitchen known to client", World.kitchen() ~= nil)
	local count = 0
	for _ in World.stations do
		count += 1
	end
	check("client sees every station", count == #sim().stations, count)
	check("camera has a goal", Camera.goal() ~= nil)
	check("practice kitchen is live", World.active())

	-- the party list and the leader's controls
	check("leader title", lobbyView.title.Text == "Pick a kitchen", lobbyView.title.Text)
	check(
		"leader has the start button",
		lobbyView.start.root.Visible and not lobbyView.status.Visible
	)
	check(
		"party row 1",
		lobbyView.rows[1].name.Text == "Pepper (you)" and lobbyView.rows[1].crown.Visible,
		lobbyView.rows[1].name.Text
	)
	check(
		"party row 2",
		lobbyView.rows[2].name.Text == "Biscuit" and not lobbyView.rows[2].crown.Visible,
		lobbyView.rows[2].name.Text
	)
	check("no third row", not lobbyView.rows[3].root.Visible)
	check(
		"each chef's picture is asked for",
		string.find(lobbyView.rows[1].picture.Image, "AvatarHeadShot&id=" .. ME, 1, true) ~= nil
			and string.find(lobbyView.rows[2].picture.Image, "id=" .. BISCUIT, 1, true) ~= nil,
		lobbyView.rows[1].picture.Image
	)
	check(
		"the crown sits above the leader's picture",
		lobbyView.rows[1].crown.AbsolutePosition.Y < lobbyView.rows[1].ring.AbsolutePosition.Y
	)
	check("scaling note", string.find(lobbyView.sub.Text, "2 chefs") ~= nil, lobbyView.sub.Text)
	check(
		"picked kitchen is marked",
		lobbyView.cards.diner.check.Visible and not lobbyView.cards.market.check.Visible
	)
	local buttons = Menus._debug()
	local sentBefore = #Net.sent
	buttons.pick("market")
	check(
		"leader's pick is sent",
		#Net.sent == sentBefore + 1
			and Net.sent[#Net.sent].name == "Pick"
			and Net.sent[#Net.sent].args[1] == "market"
	)
	-- Start! asks for a difficulty first; choosing one sends it with Start
	sentBefore = #Net.sent
	buttons.start()
	local modeView = buttons.modes()
	check("start opens the difficulty card", modeView ~= nil and modeView.open, #Net.sent)
	check("and sends nothing yet", #Net.sent == sentBefore)
	task.wait(0.5)
	check("the kitchen picker steps aside for it", not lobbyView.shown)
	if modeView then
		check("four difficulties", #modeView.choices == 4)
		check(
			"the card names the kitchen",
			string.find(modeView.sub.Text, State.level().name, 1, true) ~= nil,
			modeView.sub.Text
		)
		check("normal is marked as last time", modeView.choices[2].last.Visible)
		local cardAt, cardSize = modeView.card.AbsolutePosition, modeView.card.AbsoluteSize
		check(
			"the card fits on screen",
			cardAt.X >= 0
				and cardAt.Y >= 0
				and cardAt.X + cardSize.X <= VIEW_W
				and cardAt.Y + cardSize.Y <= VIEW_H,
			tostring(cardAt) .. " " .. tostring(cardSize)
		)
		for index, entry in modeView.choices do
			local at, size = entry.button.root.AbsolutePosition, entry.button.root.AbsoluteSize
			check(
				"difficulty " .. index .. " sits inside the card",
				at.X >= cardAt.X
					and at.X + size.X <= cardAt.X + cardSize.X
					and at.Y + size.Y <= cardAt.Y + cardSize.Y,
				tostring(at) .. " " .. tostring(size)
			)
		end
		snapshot("modes", nil, "lobby")
	end
	buttons.back()
	task.wait(0.5)
	check("back closes the card", modeView ~= nil and not modeView.open and #Net.sent == sentBefore)
	check("and brings the picker back", lobbyView.shown)
	buttons.start()
	buttons.choose(3)
	check(
		"leader's start is sent with the difficulty",
		Net.sent[#Net.sent].name == "Start" and Net.sent[#Net.sent].args[1] == 3,
		Net.sent[#Net.sent].name
	)
	check("choosing closes the card", modeView ~= nil and not modeView.open)
	buttons.choose(9)
	check("a difficulty that does not exist is not sent", Net.sent[#Net.sent].args[1] == 3)

	-- someone else leads: no controls, and nothing is sent
	fakeParty(BISCUIT)
	task.wait(0.2)
	check(
		"follower title",
		lobbyView.title.Text == "Biscuit is picking the kitchen",
		lobbyView.title.Text
	)
	check(
		"follower has no start button",
		not lobbyView.start.root.Visible and lobbyView.status.Visible
	)
	check(
		"follower status",
		lobbyView.status.Text == "Waiting for Biscuit to start",
		lobbyView.status.Text
	)
	check(
		"leader's hat moves",
		lobbyView.rows[2].crown.Visible and not lobbyView.rows[1].crown.Visible
	)
	sentBefore = #Net.sent
	buttons.pick("canyon")
	buttons.start()
	buttons.choose(2)
	check("a follower cannot pick or start", #Net.sent == sentBefore)
	check("nor open the difficulty card", not buttons.modes().open)

	-- nobody leads yet: a fresh kitchen server waits for the whole party to arrive
	roundState:SetAttribute("Leader", 0)
	task.wait(0.2)
	check(
		"gathering title",
		lobbyView.title.Text == "Getting the party together",
		lobbyView.title.Text
	)
	check(
		"gathering status",
		lobbyView.status.Visible
			and lobbyView.status.Text == "Waiting for your party to arrive"
			and not lobbyView.start.root.Visible,
		lobbyView.status.Text
	)
	check(
		"nobody wears the hat yet",
		not lobbyView.rows[1].crown.Visible and not lobbyView.rows[2].crown.Visible
	)
	buttons.pick("canyon")
	buttons.start()
	check("nobody can pick or start while gathering", #Net.sent == sentBefore)

	-- notices reach the screen outside the plaza too
	Net.sendAll("Notice", "leave_failed")
	task.wait(0.2)
	do
		local hubView = Plaza.view()
		check(
			"a failed leave is announced in the kitchen",
			hubView.noticeRoot.Visible
				and hubView.toast.Visible
				and string.find(hubView.toastText.Text, "plaza") ~= nil
				and not hubView.root.Visible,
			hubView.toastText.Text
		)
	end
	buttons.leave()
	check("anyone can leave", Net.sent[#Net.sent].name == "Leave")
	fakeParty(ME)
	task.wait(0.2)

	sim():addPlayer(ME)
	local crate = find("crate", "bun")
	standAt(crate)
	local prompt = Input.prompt()
	check("prompt at crate", prompt.grab == "Take", prompt.grab)
	do
		-- the prompt is small and sits past the station, away from the chef
		local station = World.station(crate.id)
		local gui = fakeGui.OrderUpWorld:FindFirstChild("Prompt")
		check("prompt is small", gui.Size.X.Scale <= 4.1 and gui.Size.Y.Scale <= 2.3, gui.Size)
		if Input.device() == "touch" then
			-- touch has its own buttons: no key prompt in the world
			check("no key prompt on touch", gui ~= nil and not gui.Enabled)
		else
			check("prompt shown", gui ~= nil and gui.Enabled)
			local offset = gui.StudsOffsetWorldSpace
			local chef = rigRoot.Position
			local away = (station.pos - chef) * Vector3.new(1, 0, 1)
			check(
				"prompt sits beyond the station",
				offset:Dot(away.Unit) >= 3 and offset.Y < 1,
				offset
			)
		end
		if Input.device() == "keyboard" then
			-- the genre's keys: Space picks up, Ctrl chops (E and F still work)
			local key = gui.Stack.Grab.Key
			check("prompt names the pick-up key", key.Text == "SPACE", key.Text)
			check("and gives a named key a wider cap", key.Size.X.Scale > 0.3, key.Size)
		end
		local side = WorldFx.promptOffset(station, station.pos - Vector3.new(4, 0, 0), false)
		check("prompt goes to the side for a chef at the side", side.X > 3 and side.Z == 0, side)
	end
	check("grab bun", grab(crate, "bun"))
	check("held mirrored", State.held() == "i:bun:raw", State.held())
	local counter = find("counter")
	standAt(counter)
	check("prompt at counter", Input.prompt().grab == "Put down", Input.prompt().grab)
	check("put bun down", grab(counter, "counter"))

	-- chopping: prompt, Use request, progress bar, auto-stop when walking away
	check("take lettuce", grab(find("crate", "lettuce"), "lettuce"))
	local board = find("board")
	check("lettuce on board", grab(board, "board"))
	standAt(board)
	check("chop prompt", Input.prompt().use == "Chop", Input.prompt().use)
	Input.use()
	check("Use request sent", Net.sent[#Net.sent].name == "Use")
	check("server accepts use", sim():use(ME, board.id))
	mirror()
	task.wait(0.5)
	snapshot("lobby")
	standAt(find("crate", "tomato"))
	task.wait(0.5)
	local stopped = false
	for _, sent in Net.sent do
		if sent.name == "StopUse" then
			stopped = true
		end
	end
	check("walking away sends StopUse", stopped)
	sim():stopUse(ME)
	mirror()

	-- no dashing and no jumping
	check("no dash control", Input.dash == nil)
	check("no dash remote", ReplicatedStorage.Remotes:FindFirstChild("Dash") == nil)
	local humanoid = rig:FindFirstChildOfClass("Humanoid")
	check(
		"the chef cannot jump",
		humanoid ~= nil and not humanoid:GetStateEnabled(Enum.HumanoidStateType.Jumping)
	)
	local hud = Hud.view()
	local hintText = {}
	for _, label in hud.hints:GetDescendants() do
		if label:IsA("TextLabel") then
			table.insert(hintText, label.Text)
		end
	end
	if Input.device() == "keyboard" then
		local all = table.concat(hintText, " ")
		check(
			"hints list both sets of keys",
			string.find(all, "SPACE / E", 1, true) ~= nil
				and string.find(all, "CTRL / F", 1, true) ~= nil,
			all
		)
	end
	check(
		"hints do not mention dashing",
		not string.find(table.concat(hintText, " "), "Dash"),
		table.concat(hintText, " ")
	)
	table.insert(out.steps, "lobby ok")
end

-- 2. Countdown and service -----------------------------------------------------------------
local level = Levels.get("diner")
Round._debug().beginRound(level)
fakeParty()
task.wait(0.4)
check("phase countdown", State.phase() == "countdown", State.phase())
do
	local lobbyView = Menus.views()
	check("lobby panel hides", lobbyView.shown == false)
	local hud = Hud.view()
	-- the boost switched on in the lobby went into this round
	check(
		"the boost is at work",
		table.concat(State.roundBoosts(), ",") == "time",
		table.concat(State.roundBoosts(), ",")
	)
	check(
		"the round is longer",
		State.duration() == level.duration + Config.BOOST_TIME,
		State.duration()
	)
	check("the boost is used up", (State.boosts().time or 0) == 0)
	check("and its switch is off again", next(State.armed()) == nil)
	check(
		"boost badge under the clock",
		hud.boostRow.Visible and hud.boostRow:FindFirstChild("time") ~= nil
	)
	check("wallet chip hides during a round", not ShopClient.view().chip.root.Visible)
	ShopClient.open(nil)
	check("and the shop stays shut", not ShopClient.view().open)
	check("hud round widgets visible", hud.scoreCard.Visible and hud.timerCard.Visible)
	check("banner up", hud.banner.Visible, hud.banner.Text)
	check("kitchen frozen", not World.active())
	check("no target while frozen", Input.target() == nil)
end
local waited = 0
while State.phase() ~= "playing" and waited < 8 do
	waited += task.wait(0.1)
end
check("service starts by itself", State.phase() == "playing", State.phase())
check(
	"the clock got its extra time",
	math.abs(State.endsAt() - State.now() - (level.duration + Config.BOOST_TIME)) < 2,
	State.endsAt() - State.now()
)
sim():addPlayer(ME)

waited = 0
while #State.orders() == 0 and waited < 6 do
	waited += task.wait(0.1)
end
check("first order published", #State.orders() >= 1)
task.wait(0.3)
do
	local hud = Hud.view()
	local tickets = 0
	for _ in hud.tickets do
		tickets += 1
	end
	check("ticket on the rail", tickets == #State.orders(), tickets)
	check("clock running", hud.timerLabel.Text ~= "0:00", hud.timerLabel.Text)
end

-- cook the first order through the client's eyes
do
	local order = State.orders()[1]
	local recipe = Recipes.get(order.recipe)
	local spot = find("counter", nil, 3)
	check("take plate", grab(find("rack"), "rack"))
	check("plate down", grab(spot, "plate spot"))
	for _, part in recipe.parts do
		local def = Items.get(part)
		check("take " .. part, grab(find("crate", part), part))
		if def.chopTime then
			local board = find("board")
			grab(board, "board")
			sim():use(ME, board.id)
			run(def.chopTime + 0.3)
			grab(board, "board lift")
		end
		if def.cook then
			local cooker = find(def.cook.station)
			grab(cooker, "cooker")
			run(def.cook.time * 0.5)
			task.wait(0.25)
			snapshot("cooking")
			run(def.cook.time * 0.5 + 0.3)
			grab(cooker, "cooker lift")
		end
		check("plate " .. part, grab(spot, "plating " .. part))
	end
	-- a second order may have arrived; keep the screenshot busy
	task.wait(0.3)
	check("lift dish", grab(spot, "dish"))
	local pass = find("pass")
	standAt(pass)
	check("serve prompt", Input.prompt().grab == "Serve", Input.prompt().grab)
	do
		-- the oldest ticket is flagged: serving it is what builds the tip multiplier
		local ticket = Hud.view().tickets[order.id]
		check(
			"oldest ticket is flagged",
			ticket ~= nil and ticket.card:FindFirstChild("First") ~= nil
		)
		check("no tip chip before the first dish", not Hud.view().streakChip.Visible)
	end
	snapshot("playing")
	local scoreBefore = State.score()
	check("serve", grab(pass, "pass"))
	task.wait(0.4)
	check("score went up", State.score() > scoreBefore, State.score())
	local hud = Hud.view()
	check(
		"score label follows",
		hud.scoreLabel.Text == tostring(State.score()),
		hud.scoreLabel.Text
	)
	check("held cleared", State.held() == "", State.held())
	check("one ticket served in order", State.streak() == 1, State.streak())
	check(
		"tip chip shows the multiplier now at stake",
		hud.streakChip.Visible and hud.streakLabel.Text == "Tip x2",
		hud.streakLabel.Text
	)
	do
		-- the flourish: the chef who served, front on, in the bottom right corner
		local shot = Cinema.current()
		check(
			"a flourish plays for the dish",
			shot ~= nil and shot.recipe == order.recipe,
			shot and shot.recipe
		)
		if shot then
			check("it names the chef", shot.chefName == "Pepper", shot.chefName)
			check("and what the dish earned", shot.points > 0, shot.points)
			check(
				"the chef is copied onto its stage",
				shot.chef ~= nil and shot.chef ~= rig and shot.chef:IsDescendantOf(shot.viewport)
			)
			check("the real chef stays in the kitchen", rig.Parent == Workspace)
			local corner = shot.card.AbsolutePosition + shot.card.AbsoluteSize
			check(
				"bottom right of the screen",
				shot.card.AbsolutePosition.X > VIEW_W / 2
					and corner.X <= VIEW_W
					and corner.Y <= VIEW_H
					and corner.Y > VIEW_H / 2,
				tostring(shot.card.AbsolutePosition) .. " " .. tostring(corner)
			)
			local lens = shot.viewport.CurrentCamera
			local head = shot.chef and shot.chef:FindFirstChild("Head")
			if lens and head then
				local toHead = (head.Position - lens.CFrame.Position).Unit
				local facing = shot.chef:GetPivot().LookVector
				check("the camera looks at the chef", lens.CFrame.LookVector:Dot(toHead) > 0.95)
				check("from the front", facing:Dot(-toHead) > 0.9, facing:Dot(-toHead))
			end
			check("sparkles fly", #shot.sparkles >= 8, #shot.sparkles)
		end
	end
	snapshot("served")
	table.insert(out.steps, "served " .. order.recipe .. " for " .. State.score())
	do
		-- either kind of avatar raises its right arm out over the plate
		for _, kind in { Enum.HumanoidRigType.R6, Enum.HumanoidRigType.R15 } do
			local ok, model = pcall(function()
				return Players:CreateHumanoidModelFromDescription(
					Instance.new("HumanoidDescription"),
					kind
				)
			end)
			if ok and model then
				model.Parent = Workspace
				Cinema.play(model, "Pepper", Recipes.get(order.recipe), 0)
				task.wait(0.25)
				local shot = Cinema.current()
				local arm = shot and shot.arm
				local chef = shot and shot.chef
				local root = chef and chef:FindFirstChild("HumanoidRootPart")
				check(kind.Name .. ": sprinkling arm found", arm ~= nil and root ~= nil)
				if arm and root then
					local reach = root.CFrame:PointToObjectSpace(arm.Position)
					local raised = reach.Z < -0.4 and reach.Y > -0.4
					if kind == Enum.HumanoidRigType.R6 then
						check("R6: arm is raised out in front", raised, tostring(reach))
					else
						-- the game spawns R6; an R15 body is only ever a stand-in here
						table.insert(out.steps, "R15 arm raised: " .. tostring(raised))
					end
				end
				model:Destroy()
			else
				table.insert(out.steps, "no " .. kind.Name .. " rig here: " .. tostring(model))
			end
		end
		task.wait(3.2)
		check("the flourish packs itself away", Cinema.current() == nil)
	end
end

-- 3. Results -----------------------------------------------------------------------------
Round._debug().finish()
fakeParty(BISCUIT)
task.wait(0.3)
check("phase results", State.phase() == "results", State.phase())
task.wait(4.6)
do
	local _, resultsView = Menus.views()
	check("results card shown", resultsView.shown == true)
	check(
		"a follower waits for the leader",
		resultsView.waiting.Visible and not resultsView.retry.root.Visible
	)
	check(
		"and is told who",
		string.find(resultsView.waiting.Text, "Biscuit") ~= nil,
		resultsView.waiting.Text
	)
	local sentBefore = #Net.sent
	Menus._debug().proceed("retry")
	check("a follower cannot continue", #Net.sent == sentBefore)
	fakeParty(ME)
	task.wait(0.2)
	check(
		"the leader gets the buttons",
		resultsView.retry.root.Visible and not resultsView.waiting.Visible
	)
	Menus._debug().proceed("retry")
	check(
		"leader's choice is sent",
		Net.sent[#Net.sent].name == "Continue" and Net.sent[#Net.sent].args[1] == "retry"
	)
	check(
		"results score",
		resultsView.score.Text == tostring(State.score()),
		resultsView.score.Text
	)
	check("buttons unlocked", resultsView.retry.root.Active == true)
	check(
		"the buttons say Next and Retry",
		resultsView.next.label.Text == "Next!" and resultsView.retry.label.Text == "Retry"
	)
	-- coins: the score and the stars, times the VIP pass
	local data = State.results()
	local earned = State.earned()
	local base = State.score() // Config.COINS_SCORE_DIVISOR + Config.COINS_PER_STAR * data.stars
	check(
		"coins earned",
		earned > 0 and earned == math.floor(base * Config.VIP_COINS + 0.5),
		earned
	)
	check(
		"coins on the card",
		resultsView.coins.Visible and resultsView.coinsLabel.Text == "+" .. earned .. " coins",
		resultsView.coinsLabel.Text
	)
	local spent = Store.boost("time").cost
	check(
		"and in the wallet",
		State.coins() == Store.products[2].coins - spent + earned,
		State.coins()
	)
	-- The like card: only after a good round, once, and never in the way
	do
		local Like = require(Client.Controllers.Like)
		local card = Like.view().card
		local invite = require(Client.Controllers.Invite).button()
		check("no invite button outside the plaza", invite ~= nil and not invite.root.Visible)
		local good = State.results().stars >= 2
		check("the like card follows the stars", Like.isOpen() == good, State.results().stars)
		Like._debug().reset()
		local real = State.results
		State.results = function()
			local copy = table.clone(real())
			copy.stars = 2
			return copy
		end
		Like.consider()
		check("two stars bring it up", Like.isOpen() and card.Visible)
		check(
			"it asks, and promises nothing",
			string.find(Like.view().message.Text, "thumbs up", 1, true) ~= nil
				and string.find(string.lower(Like.view().message.Text), "coin", 1, true) == nil
		)
		snapshot("results")
		Like.close()
		check("Got it shuts it", not Like.isOpen())
		Like.consider()
		check("and it does not come back this visit", not Like.isOpen())
		State.results = real
	end
end

-- 4. Back to the lobby, other kitchens -----------------------------------------------------
Round._debug().toLobby()
fakeParty(ME)
task.wait(0.6)
do
	local lobbyView, resultsView = Menus.views()
	check("lobby again", State.phase() == "lobby" and lobbyView.shown == true)
	check("results closed", resultsView.shown == false)
end
-- the leader's pick switches the practice kitchen for everyone
for _, id in { "market", "space" } do
	Round._debug().pickLevel(Levels.get(id))
	fakeParty(ME)
	task.wait(0.6)
	local lobbyView = Menus.views()
	check(
		id .. ": lobby follows the pick",
		State.phase() == "lobby" and State.level().id == id,
		State.level().id
	)
	check(id .. ": card is marked", lobbyView.cards[id].check.Visible)
	local count = 0
	for _ in World.stations do
		count += 1
	end
	check(id .. ": stations re-read after rebuild", count == #sim().stations, count)
	check(id .. ": camera refit", Camera.goal() ~= nil)
	snapshot(id)
end
-- 4b. Plate stacks, a fire and the extinguisher, as the client sees them --------------------
do
	Round._debug().pickLevel(Levels.get("market"))
	fakeParty(ME)
	task.wait(0.5)
	sim():addPlayer(ME)
	mirror()
	local ret, sink = find("return"), find("sink")
	ret.dirty = 3 -- three bowls came back from the dining room
	sim().listener.stationChanged(ret)
	task.wait(0.2)
	standAt(ret)
	check("stack prompt at the return", Input.prompt().grab == "Take all", Input.prompt().grab)
	check("take the stack", grab(ret, "return"))
	check("held is a stack of three", State.held() == "p:1::3", State.held())
	do
		local stack = sim():getPlayer(ME).held
		local model = Kitchen._current().built.items:FindFirstChild("Item_" .. stack.id)
		local bowls = 0
		for _, part in model.Visual:GetChildren() do
			if part.Name == "Bowl" then
				bowls += 1
			end
		end
		check("the carried stack shows three bowls", bowls == 3, bowls)
		check("and says how many it is", model:GetAttribute("Count") == 3)
	end
	standAt(sink)
	check("drop-in prompt", Input.prompt().grab == "Drop in", Input.prompt().grab)
	check("stack into the sink", grab(sink, "sink"))
	check(
		"the sink holds all three",
		World.station(sink.id).model:GetAttribute("Dirty") == 3,
		World.station(sink.id).model:GetAttribute("Dirty")
	)
	check("wash prompt", Input.prompt().use == "Wash", Input.prompt().use)

	-- leave noodles in the pot until they burn
	local pot = find("pot")
	check("take noodles", grab(find("crate", "noodles"), "noodles"))
	check("noodles in the pot", grab(pot, "pot"))
	local cook = Items.get("noodles").cook
	run(cook.time + cook.burn + 0.3)
	task.wait(0.3)
	local potModel = World.station(pot.id).model
	check(
		"the pot is on fire",
		potModel:GetAttribute("Burning") == true and potModel:GetAttribute("Mode") == "fire",
		potModel:GetAttribute("Mode")
	)
	local firePoint = potModel.PrimaryPart:FindFirstChild("FirePoint")
	local flames = firePoint and firePoint:FindFirstChild("Flames")
	check("flames on the pot", flames ~= nil and flames.Enabled)
	local function toolFlag()
		local flag = fakeGui.OrderUpWorld:FindFirstChild("Tool")
		return flag ~= nil and flag.Enabled
	end
	check("the extinguisher is flagged while something burns", toolFlag())
	standAt(pot)
	check(
		"nothing to do there bare-handed",
		Input.prompt().grab == nil and Input.prompt().use == nil,
		Input.prompt().grab
	)

	local home = sim():getStation(sim().tool.holder.id)
	standAt(home)
	check("extinguisher prompt", Input.prompt().grab == "Pick up", Input.prompt().grab)
	check("take the extinguisher", grab(home, "extinguisher"))
	check("held is the extinguisher", State.held() == "t:extinguisher:", State.held())
	standAt(pot)
	check(
		"spray prompt",
		Input.prompt().use == "Spray" and Input.prompt().grab == nil,
		Input.prompt().use
	)
	-- one chef sprays a fire at a time: the prompt does not offer what the server refuses
	potModel:SetAttribute("User", 4242)
	check("no spray prompt while another chef is on it", Input.prompt().use == nil)
	potModel:SetAttribute("User", 0)
	local sentBefore = #Net.sent
	Input.use()
	check(
		"Use request sent for a fire",
		#Net.sent == sentBefore + 1 and Net.sent[#Net.sent].name == "Use"
	)
	check("server accepts the spray", sim():use(ME, pot.id))
	mirror()
	task.wait(0.3)
	snapshot("fire")
	run(Config.DOUSE_TIME + 0.2)
	task.wait(0.3)
	check(
		"the fire is out",
		potModel:GetAttribute("Burning") == false and flames ~= nil and not flames.Enabled,
		potModel:GetAttribute("Mode")
	)
	check("spraying stopped", State.using() == 0, State.using())
	check("the flag goes with the fire", not toolFlag())
	check("put the extinguisher back", grab(home, "extinguisher home"))
	table.insert(out.steps, "stacks and fire ok")
end

-- 4c. The gadgets on the spare counters ------------------------------------------------------
do
	local Catalog = require(Shared.Gadgets)
	local ClientShop = require(Client.Controllers.Shop)
	local shopDebug = systems.Shop._debug()
	local press = systems.Gadgets._debug().press
	local world = fakeGui.OrderUpWorld
	local function tagOf(station)
		for _, gui in world:GetChildren() do
			local adornee = gui:IsA("BillboardGui") and gui.Name == "Gadget" and gui.Adornee
			if adornee and adornee.Name == "Station_" .. station.id then
				return gui.Back.Text.Text, gui.Back.Icon
			end
		end
		return nil
	end
	local function popups()
		local texts = {}
		for _, gui in world:GetChildren() do
			if gui.Name == "Popup" then
				table.insert(texts, gui.Main.Text)
			end
		end
		return table.concat(texts, "|")
	end

	local cat, bell = find("gadget", "cat"), find("gadget", "bell")
	local chicken = find("gadget", "chicken")
	task.wait(0.3)
	for _, gadget in Catalog.list do
		check(gadget.id .. " wears a tag", tagOf(find("gadget", gadget.id)) ~= nil)
	end
	check("a pass gadget says so while locked", tagOf(cat) == "PASS", tagOf(cat))
	check("a charge gadget shows none", tagOf(bell) == "x0", tagOf(bell))

	standAt(cat)
	check("the cat is the target", Input.target() ~= nil and Input.target().id == cat.id)
	check("locked: the prompt offers to unlock", Input.prompt().use == "Unlock", Input.prompt().use)
	check("nothing to pick up there", Input.prompt().grab == nil)
	local before = #Net.sent
	Input.use()
	check(
		"Use request sent for a gadget",
		#Net.sent == before + 1 and Net.sent[#Net.sent].name == "Use"
	)

	-- the server says no: the chef hears why and is offered the pass
	local promptsBefore = #ClientShop.prompted
	Net.sendAll("Fx", "gadget_lock", cat.id, ME)
	task.wait(0.1)
	local offered = ClientShop.prompted[#ClientShop.prompted]
	check(
		"the pass is offered",
		#ClientShop.prompted == promptsBefore + 1
			and offered.kind == "pass"
			and offered.id == Store.pass("lucky_cat").id
	)
	check(
		"and the popup names the gadget",
		string.find(popups(), "Lucky Cat", 1, true) ~= nil,
		popups()
	)
	Net.sendAll("Fx", "gadget_lock", cat.id, 4242)
	task.wait(0.1)
	check(
		"somebody else's locked press offers nothing here",
		#ClientShop.prompted == promptsBefore + 1
	)
	Net.sendAll("Fx", "gadget_lock", bell.id, ME)
	task.wait(0.1)
	offered = ClientShop.prompted[#ClientShop.prompted]
	check("out of charges: the product is offered", offered.kind == "product")

	-- owning them changes the prompt and the tag
	shopDebug.setPass(ME, "lucky_cat", true)
	shopDebug.setPass(ME, "prankster", true)
	for _, product in Store.products do
		if product.key == "gadget_bell" then
			shopDebug.processReceipt({
				PlayerId = ME,
				PurchaseId = "c-bell",
				ProductId = product.id,
			})
		end
	end
	task.wait(0.4)
	check("owned: the prompt says what it does", Input.prompt().use == "Pat", Input.prompt().use)
	check("owned: the tag is ready", tagOf(cat) == "GO", tagOf(cat))
	check("charges show on the tag", tagOf(bell) == "x5", tagOf(bell))
	snapshot("gadgets", nil, "fire") -- (same kitchen: its world is already sent)

	-- the chicken works in the lobby: it rests, and with nobody else about the joke is on you
	check("squeeze the chicken", press(ME, chicken.id, "chicken") == "used")
	fakePlayer:SetAttribute("FlippedUntil", State.now() + Catalog.FLIP)
	Net.sendAll("Fx", "gadget_chicken", chicken.id, ME)
	task.wait(0.5)
	check("controls are flipped", Twist.flipped())
	check(
		"the chicken's tag counts its rest",
		string.find(tagOf(chicken) or "", "s", 1, true) ~= nil,
		tagOf(chicken)
	)
	check("and says so", string.find(popups(), "BAWK", 1, true) ~= nil, popups())
	standAt(chicken)
	check("no prompt while it rests", Input.prompt().use == nil, Input.prompt().use)
	fakePlayer:SetAttribute("FlippedUntil", 0)
	check("and they come back", not Twist.flipped())
	table.insert(out.steps, "gadgets ok")
end

-- 4d. The quick chat, and labels that come back --------------------------------------
do
	-- quick chat: the menu, a call, and the bubble everybody sees
	check("quick chat starts closed", not QuickChat.isOpen())
	QuickChat.open()
	local chat = QuickChat.view()
	check(
		"the menu opens with four calls",
		QuickChat.isOpen() and #chat.buttons == 4,
		#chat.buttons
	)
	check("and is on screen", chat.root.Visible)
	QuickChat.choose(3)
	local sent = Net.sent[#Net.sent]
	check(
		"a call asks the server to shout it",
		sent.name == "Shout" and sent.args[1] == "fire",
		tostring(sent.name) .. " " .. tostring(sent.args[1])
	)
	check("the menu closes behind it", not QuickChat.isOpen() and not chat.root.Visible)
	Net.sendAll("Fx", "shout_fire", 0, ME)
	task.wait(0.2)
	local bubble = QuickChat.bubbleOf(ME)
	check("the chef shouts it", bubble ~= nil and bubble:GetAttribute("Call") == "fire")
	check(
		"over their head",
		bubble ~= nil and bubble.Adornee ~= nil and bubble.Adornee:IsDescendantOf(rig)
	)
	Net.sendAll("Fx", "shout_nonsense", 0, ME)
	task.wait(0.1)
	check("only the four calls exist", QuickChat.bubbleOf(ME) == bubble)
	QuickChat.open()
	task.wait(0.1)
	snapshot("shout", nil, "fire") -- (same kitchen: its world is already sent)
	QuickChat.close()

	-- a label that goes missing is put back within a second or so
	local world = fakeGui.OrderUpWorld
	local function crateLabels()
		local count = 0
		for _, gui in world:GetChildren() do
			if gui.Name == "Crate" then
				count += 1
			end
		end
		return count
	end
	local labels = crateLabels()
	check("crates are labelled", labels > 0, labels)
	world:FindFirstChild("Crate"):Destroy()
	check("one label lost", crateLabels() == labels - 1)
	task.wait(1.6)
	check("and it is back", crateLabels() == labels, crateLabels())
	table.insert(out.steps, "shout and heal ok")
end

-- 5. Twists, as the client sees them ---------------------------------------------------------
local function pickKitchen(id)
	Round._debug().pickLevel(Levels.get(id))
	fakeParty(ME)
	task.wait(0.5)
end
-- Runs the kitchen's clock forward (on top of the real one) to just inside phase `phase`.
local function untilPhase(phase)
	local guard = 0
	while sim().phase ~= phase and guard < 2000 do
		sim():step(0.05)
		guard += 1
	end
	sim():step(0.2)
	task.wait(0.25)
end
do
	local lobbyView = Menus.views()
	check(
		"a card for every kitchen",
		lobbyView.cards.castle ~= nil and lobbyView.cards.beach ~= nil
	)
	check(
		"twist kitchens are tagged",
		lobbyView.cards.harbor.button.face:FindFirstChild("Twist") ~= nil
	)
	check(
		"plain kitchens are not",
		lobbyView.cards.diner.button.face:FindFirstChild("Twist") == nil
	)
	-- the kitchens are a list: a tab per group (three streets of six, then a DLC pack's
	-- three), in order
	check("a tab for every group", #lobbyView.tabs == #Levels.groups, #lobbyView.tabs)
	local tabsEnd = 0
	for index, tab in lobbyView.tabs do
		local rows = 0
		for _, child in tab.page:GetChildren() do
			if child:IsA("GuiButton") and string.sub(child.Name, 1, 6) == "Level_" then
				rows += 1
			end
		end
		local want = #Levels.inGroup(index)
		check("group " .. index .. " lists its kitchens", rows == want and want >= 3, rows)
		local root = tab.button.root
		check(
			"tab " .. index .. " follows the one before",
			root.Position.X.Offset >= tabsEnd,
			root.Position.X.Offset
		)
		tabsEnd = root.Position.X.Offset + root.Size.X.Offset
	end
	check("the tabs fit above the list", tabsEnd <= 18 + 420, tabsEnd)

	-- DLC packs: locked until somebody in the party owns the pass; a tap offers the pack
	do
		local Store = require(Shared.Store)
		local alien = Levels.get("alien_bar")
		local tab = lobbyView.tabs[alien.group]
		local card = lobbyView.cards.alien_bar
		check("nobody owns a pack yet", next(State.packs()) == nil)
		check("a pack's tab wears a padlock", tab.lock ~= nil and tab.lock.Visible)
		check("so do its kitchens", card.lock.Visible and not card.stars[1].Visible)
		check("and it offers the pack", tab.unlock ~= nil and tab.unlock.root.Visible)
		check("street kitchens have no padlock", not lobbyView.cards.diner.lock.Visible)
		-- team kitchens (two chefs or more) are shown to a party that can run them, and to
		-- nobody else
		local teamGroup = Levels.get("team_divide").group
		local enough = #State.party() >= 2
		check(
			"team kitchens are shown to parties of two or more only",
			lobbyView.cards.team_divide.button.root.Visible == enough
				and lobbyView.cards.team_loop.button.root.Visible == enough
				and lobbyView.tabs[teamGroup].button.root.Visible == enough,
			#State.party()
		)
		check("the other tabs are all there", lobbyView.tabs[1].button.root.Visible)
		check(
			"a chef alone could not pick one",
			not Levels.unlocked(Levels.get("team_divide"), State.packs(), nil, 1)
				and Levels.unlocked(Levels.get("team_divide"), State.packs(), nil, 2)
		)
		check(
			"its description says who it is for",
			string.find(Levels.get("team_divide").tagline, "(2 - 4 players)", 1, true) ~= nil
		)
		local pass = Store.pass("pack_alien")
		local prompts, sends = #ShopClient.prompted, #Net.sent
		Menus._debug().pick("alien_bar")
		local asked = 0
		for index = sends + 1, #Net.sent do
			-- (the purchase prompt it leads to says so, for the shop funnel: that is all)
			if Net.sent[index].name ~= "ShopStep" then
				asked += 1
			end
		end
		check("a locked kitchen is not asked for", asked == 0, asked)
		-- (the prompt needs the pass to exist on Roblox: its id is 0 until tools/store.py ran)
		check(
			"it opens the pack's purchase prompt instead",
			#ShopClient.prompted == prompts + (if pass.id > 0 then 1 else 0),
			#ShopClient.prompted - prompts
		)
		if pass.id > 0 then
			local offered = ShopClient.prompted[#ShopClient.prompted]
			check("for that pass", offered.kind == "pass" and offered.id == pass.id)
		end

		-- one chef in the party has the alien pack
		Round._debug().setPacks({ "pack_alien" })
		task.wait(0.3)
		check("the party's pack is published", State.packs().pack_alien == true)
		check("the zombie pack is still locked", State.packs().pack_zombie ~= true)
		check("padlocks come off", not tab.lock.Visible and not card.lock.Visible)
		check("stars come back", card.stars[1].Visible and not tab.unlock.root.Visible)
		check(
			"the other pack keeps its own",
			lobbyView.cards.zombie_graveyard.lock.Visible
				and lobbyView.tabs[Levels.get("zombie_graveyard").group].lock.Visible
		)
		sends = #Net.sent
		Menus._debug().pick("alien_bar")
		local sent = Net.sent[#Net.sent]
		check(
			"an open pack kitchen is picked like any other",
			#Net.sent == sends + 1 and sent.name == "Pick" and sent.args[1] == "alien_bar",
			#Net.sent - sends
		)
		pickKitchen("alien_bar")
		check("the party cooks there", State.level().id == "alien_bar", State.level().id)
		check(
			"the picker shows it",
			lobbyView.tab == alien.group and lobbyView.detail.name.Text == alien.name,
			lobbyView.detail.name.Text
		)
		snapshot("alien_bar")
		-- the owner leaves before the round starts: back to a kitchen everyone has
		Round._debug().setPacks(nil)
		fakeParty(ME)
		task.wait(0.6)
		check(
			"without the pack the party falls back",
			State.level().id == "diner",
			State.level().id
		)
		check("and the padlock is back", tab.lock.Visible and card.lock.Visible)
	end

	-- kitchens open one at a time: one that is not earned says nothing about itself
	do
		local second, third = Levels.list[2], Levels.list[3]
		Round._debug().setDone({})
		task.wait(0.4)
		local row = lobbyView.cards[second.id]
		check(
			"an unearned kitchen hides its name behind a padlock",
			row.name.Text ~= second.name and row.lock.Visible,
			row.name.Text
		)
		check("and its picture", row.thumb.Image == "")
		local told = 0
		for id, other in lobbyView.cards do
			local def = Levels.get(id)
			local hidden = other.button.root:GetAttribute("Secret") == true
			if
				hidden and (other.name.Text == def.name or (other.twist and other.twist.Visible))
			then
				told += 1
			end
		end
		check("no locked row names its kitchen or its twist", told == 0, told)
		check(
			"the first kitchen is open",
			lobbyView.cards.diner.name.Text == Levels.get("diner").name
				and not lobbyView.cards.diner.lock.Visible
		)
		local before = #Net.sent
		Menus._debug().pick(second.id)
		check("a locked kitchen cannot be picked", #Net.sent == before, #Net.sent - before)
		snapshot("locked")
		Round._debug().setDone({ "diner" })
		task.wait(0.4)
		check(
			"finishing the first opens the second",
			row.name.Text == second.name and not row.lock.Visible and row.thumb.Image ~= "",
			row.name.Text
		)
		check("and no further", lobbyView.cards[third.id].name.Text ~= third.name)
		-- streets: the next one is padlocked until every kitchen of this one is done
		local steam = lobbyView.tabs[4]
		check("a later street's tab wears a padlock", steam.lock ~= nil and steam.lock.Visible)
		check("and says what opens it", steam.note ~= nil and steam.note.Visible)
		local cleared = {}
		for group = 1, 3 do
			for _, level in Levels.inGroup(group) do
				table.insert(cleared, level.id)
			end
		end
		table.remove(cleared) -- all but the last of the third street
		Round._debug().setDone(cleared)
		task.wait(0.4)
		check("one kitchen short: still shut", steam.lock.Visible)
		table.insert(cleared, Levels.inGroup(3)[6].id)
		Round._debug().setDone(cleared)
		task.wait(0.4)
		check("the street cleared: the next one opens", not steam.note.Visible)
		check(
			"its first kitchen can be picked",
			lobbyView.cards.foundry_works.name.Text == Levels.get("foundry_works").name
		)
		check(
			"the one after it is still hidden",
			lobbyView.cards.foundry_works.button.root:GetAttribute("Secret") == false
				and lobbyView.cards.subway_line.button.root:GetAttribute("Secret") == true
		)
		check("and the street after that stays shut", lobbyView.tabs[5].lock.Visible)
		-- the padlock breaking: it rattles, cracks and flies apart in two, with sparks
		local LobbyView = require(Client.UI.LobbyView)
		LobbyView.showTab(lobbyView, 4)
		steam.lock.Visible = true
		LobbyView.breakLock(lobbyView, 4)
		task.wait(0.95)
		local halves, sparks = 0, 0
		for _, child in steam.button.root:GetChildren() do
			halves += if child.Name == "LockHalf" then 1 else 0
			sparks += if child.Name == "Spark" then 1 else 0
		end
		check("it breaks in two", halves == 2, halves)
		check("with sparks", sparks >= 6, sparks)
		snapshot("lock_break")
		task.wait(1.2)
		local left = 0
		for _, child in steam.button.root:GetChildren() do
			left += if child.Name == "LockHalf"
					or child.Name == "Spark"
					or child.Name == "Flash"
				then 1
				else 0
		end
		check("and the pieces are cleared away", left == 0 and not steam.lock.Visible, left)
		snapshot("streets")
		Round._debug().setDone(false)
		task.wait(0.4)
		check(
			"the rule off: everything is named again",
			lobbyView.cards[third.id].name.Text == third.name
		)
	end

	-- a rocking deck: status, camera roll, and a push on the chef
	pickKitchen("harbor")
	do
		local harbor = Levels.get("harbor")
		check(
			"picker turns to the pick's group",
			lobbyView.tab == harbor.group and lobbyView.tabs[harbor.group].page.Visible,
			lobbyView.tab
		)
		check(
			"and shows the pick in full",
			lobbyView.detail.name.Text == harbor.name and lobbyView.detail.twist.Visible,
			lobbyView.detail.name.Text
		)
		-- anyone may leaf through the other groups; the next pick brings the list back
		local other = harbor.group % 3 + 1
		check("only the pick's tab is on", not lobbyView.tabs[other].page.Visible)
	end
	check(
		"picker explains the twist",
		string.find(lobbyView.sub.Text, "Twist:") ~= nil,
		lobbyView.sub.Text
	)
	check("harbor: twist known", Twist.kind() == "tilt", Twist.kind())
	local status = Twist.status()
	check(
		"harbor: steady at first",
		status ~= nil and status.line == "Deck is steady",
		status and status.line
	)
	check(
		"harbor: counting down",
		status ~= nil and status.left ~= nil and status.left > 0 and status.left <= 7.1,
		status and status.left
	)
	untilPhase(2)
	check("harbor: leaning", Twist.state().tilt == 1, Twist.state().tilt)
	check("harbor: status follows", Twist.status().line == "Leaning right", Twist.status().line)
	task.wait(1.0)
	check("harbor: camera rolls with the deck", Twist.roll() > math.rad(2), math.deg(Twist.roll()))
	check(
		"harbor: picture leans",
		math.abs(camera.CFrame.RightVector.Y) > 0.03,
		camera.CFrame.RightVector
	)
	local pushed = Twist.steer(Vector3.zero, "tilt", Twist.state(), 0.016)
	check(
		"harbor: the deck pushes an idle chef downhill",
		pushed ~= nil and pushed.X > 0.1 and pushed.X < 0.5,
		pushed
	)
	local uphill = Twist.steer(Vector3.new(-1, 0, 0), "tilt", Twist.state(), 0.016)
	check(
		"harbor: walking uphill is slower",
		uphill ~= nil and uphill.X > -0.9 and uphill.X < -0.6,
		uphill
	)
	check(
		"harbor: a level deck leaves walking alone",
		Twist.steer(Vector3.new(1, 0, 0), "tilt", Levels.twistState(Levels.get("harbor"), 1), 0.016)
			== nil
	)

	-- ice: the legs lag the stick
	pickKitchen("glacier")
	check("glacier: twist known", Twist.kind() == "ice", Twist.kind())
	check("glacier: no countdown", Twist.status().left == nil)
	Twist._debug().reset()
	local calm = Twist.state()
	local first = Twist.steer(Vector3.new(1, 0, 0), "ice", calm, 0.1)
	check("glacier: slow to get going", first.X > 0.05 and first.X < 0.5, first)
	local settled = first
	for _ = 1, 40 do
		settled = Twist.steer(Vector3.new(1, 0, 0), "ice", calm, 0.1)
	end
	check("glacier: gets up to speed", settled.X > 0.95, settled)
	local sliding = Twist.steer(Vector3.zero, "ice", calm, 0.1)
	check("glacier: keeps sliding after letting go", sliding.X > 0.5, sliding)
	for _ = 1, 80 do
		sliding = Twist.steer(Vector3.zero, "ice", calm, 0.1)
	end
	check("glacier: comes to rest", sliding.Magnitude == 0, sliding)

	-- shuffling crates: labels and prompts follow the crates' new contents
	pickKitchen("beach")
	local crate = find("crate", "bun")
	untilPhase(1) -- (a one-phase cycle: this runs one step and settles)
	local before = World.station(crate.id).ingredient
	local guard = 0
	while sim().stations[crate.id].ingredient == before and guard < 600 do
		sim():step(0.05)
		guard += 1
	end
	task.wait(0.3)
	check("beach: crates shuffled", sim().stations[crate.id].ingredient ~= before, before)
	check(
		"beach: client follows the crate",
		World.station(crate.id).ingredient == sim().stations[crate.id].ingredient,
		World.station(crate.id).ingredient
	)

	-- two windows: the shut one says so
	pickKitchen("drivein")
	local open, shut = 0, 0
	for _, station in World.stations do
		if station.kind == "pass" then
			if station.model:GetAttribute("Open") == true then
				open += 1
			elseif station.model:GetAttribute("Open") == false then
				shut += 1
			end
		end
	end
	check("drivein: one window open, one shut", open == 2 and shut == 2, open .. "/" .. shut)

	-- blackout: crate labels go dark with the kitchen
	pickKitchen("bistro")
	untilPhase(2)
	check("bistro: lights out", Twist.state().dark)
	task.wait(0.2)
	local lit, dark = 0, 0
	for _, gui in fakeGui.OrderUpWorld:GetChildren() do
		if gui:IsA("BillboardGui") and gui.Name == "Crate" then
			if gui.Enabled then
				lit += 1
			else
				dark += 1
			end
		end
	end
	check("bistro: crate labels hidden in the dark", lit == 0 and dark > 0, lit .. "/" .. dark)
	check("bistro: status", Twist.status().line == "Lights are out", Twist.status().line)
	untilPhase(1)
	task.wait(0.2)
	local back = 0
	for _, gui in fakeGui.OrderUpWorld:GetChildren() do
		if gui:IsA("BillboardGui") and gui.Name == "Crate" and gui.Enabled then
			back += 1
		end
	end
	check("bistro: labels return with the lights", back > 0, back)

	-- a round in a twist kitchen: the countdown names the twist, the HUD follows it
	Round._debug().beginRound(Levels.get("castle"))
	fakeParty()
	task.wait(0.4)
	local hud = Hud.view()
	check(
		"countdown names the twist",
		hud.bannerSub.Text == "Twist: Drawbridge",
		hud.bannerSub.Text
	)
	local held = 0
	while State.phase() ~= "playing" and held < 8 do
		held += task.wait(0.1)
	end
	sim():addPlayer(ME)
	mirror()
	task.wait(0.5)
	check("twist chip shown in a round", hud.twistCard.Visible, hud.twistName.Text)
	check("twist chip names it", hud.twistName.Text == "Drawbridge", hud.twistName.Text)
	check(
		"twist chip counts down",
		string.find(hud.twistLine.Text, "Bridge is down") ~= nil
			and string.find(hud.twistLine.Text, "%ds") ~= nil,
		hud.twistLine.Text
	)
	standAt(find("crate"))
	snapshot("twist")
	untilPhase(2)
	check(
		"twist chip follows the bridge",
		string.find(hud.twistLine.Text, "Bridge is up") ~= nil,
		hud.twistLine.Text
	)
	Round._debug().toLobby()
	fakeParty(ME)
	task.wait(0.6)
	check("twist chip leaves with the round", not hud.twistCard.Visible)
	table.insert(out.steps, "twists ok")
end

-- 6. Hazards: warned three ways (a glow, a sound, the chip), then they go off -------------
do
	local HazardFx = require(Client.Controllers.Hazards)
	local Hazards = require(Shared.Hazards)
	local level = Levels.get("foundry_works")
	local def = level.hazards[1]
	Round._debug().setDone(false)
	Round._debug().beginRound(level)
	fakeParty()
	local held = 0
	while State.phase() ~= "playing" and held < 8 do
		held += task.wait(0.1)
	end
	sim():addPlayer(ME)
	mirror()
	task.wait(0.3)
	local hud = Hud.view()
	local model = World.kitchen()
	check(
		"hazards: the round's clock is published",
		typeof(model:GetAttribute("HazardStart")) == "number"
	)
	check("hazards: grates on the floor", model:FindFirstChild("HazardFloor") ~= nil)
	local function at(t)
		model:SetAttribute("HazardStart", State.now() - t)
		HazardFx._step()
	end
	local function parts(name)
		local n, biggest = 0, 0
		for _, entry in HazardFx._shown() do
			for _, part in entry.parts do
				if part.Name == name then
					n += 1
					biggest = math.max(biggest, part.Size.Y)
				end
			end
		end
		return n, biggest
	end
	at(1)
	check("hazards: nothing shown while they rest", next(HazardFx._shown()) == nil)
	task.wait(0.15)
	check(
		"hazards: the chip counts down to the next",
		hud.twistName.Text == def.name and string.find(hud.twistLine.Text, "Next in") ~= nil,
		hud.twistLine.Text
	)
	at(Hazards.offset(def) + def.warn * 0.6)
	local rings = parts("Ring")
	check("hazards: a glowing ring over each vent about to blow", rings == def.count, rings)
	task.wait(0.15)
	check(
		"hazards: the chip says it is coming",
		string.find(hud.twistLine.Text, "Incoming") ~= nil,
		hud.twistLine.Text
	)
	snapshot("hazard_warn", { Workspace:FindFirstChild("HazardFx") })
	at(Hazards.offset(def) + def.warn + 0.4)
	local columns, tallest = parts("Column")
	check("hazards: then steam blasts up", columns == def.count and tallest > 4, tallest)
	snapshot("hazard_live", { Workspace:FindFirstChild("HazardFx") })
	at(Hazards.offset(def) + def.warn + def.live + 0.5)
	check("hazards: and clears away", next(HazardFx._shown()) == nil)
	-- a drop: a shadow that grows, then the thing that falls into it
	Round._debug().toLobby()
	fakeParty(ME)
	task.wait(0.4)
	local jungle = Levels.get("jungle_temple")
	Round._debug().beginRound(jungle)
	fakeParty()
	held = 0
	while State.phase() ~= "playing" and held < 8 do
		held += task.wait(0.1)
	end
	task.wait(0.3)
	model = World.kitchen()
	local drop = jungle.hazards[1]
	at(Hazards.offset(drop) + 0.3)
	local _, early = parts("Shadow")
	at(Hazards.offset(drop) + drop.warn - 0.1)
	local shadows, late = parts("Shadow")
	check("hazards: a shadow under each falling thing", shadows == drop.count, shadows)
	check("hazards: it grows as it comes", late > early and early > 0, `{early} -> {late}`)
	snapshot("hazard_drop", { Workspace:FindFirstChild("HazardFx") })
	Round._debug().toLobby()
	fakeParty(ME)
	task.wait(0.4)
	check("hazards: gone with the round", next(HazardFx._shown()) == nil)
	table.insert(out.steps, "hazards ok")
end

-- "Leave" from a kitchen server brings this (test) server back to the plaza
systems.Party._debug().sendHome(nil)
task.wait(0.6)
check("back in the plaza", State.phase() == "hub" and World.plaza() ~= nil, State.phase())
check("kitchen gone", World.kitchen() == nil)
do
	local lobbyView = Menus.views()
	check("picker hidden again", lobbyView.shown == false)
	check("plaza screen back", Plaza.view().root.Visible and Plaza.view().welcome.Visible)
	check("wallet chip shows in the plaza", ShopClient.view().chip.root.Visible)
	local invite = require(Client.Controllers.Invite).button()
	check("invite button shows in the plaza", invite ~= nil and invite.root.Visible)
	if invite then
		local at, size = invite.root.AbsolutePosition, invite.root.AbsoluteSize
		check(
			"invite button is on screen",
			at.X >= 0 and at.Y >= 0 and at.X + size.X <= VIEW_W and at.Y + size.Y <= VIEW_H,
			tostring(at) .. " " .. tostring(size)
		)
		local corner = Local.gui():FindFirstChild("OrderUpPerksButton", true)
		for _, name in { "Open", "OpenPerks" } do
			local other = corner and corner:FindFirstChild(name, true)
			if other and other:IsA("GuiObject") then
				local top, bottom =
					other.AbsolutePosition.Y, other.AbsolutePosition.Y + other.AbsoluteSize.Y
				check(
					"invite button clears " .. name,
					at.Y >= bottom or at.Y + size.Y <= top,
					tostring(at.Y) .. " vs " .. tostring(top) .. ".." .. tostring(bottom)
				)
			else
				check("found " .. name, false)
			end
		end
	end
	ShopClient.open("Coins")
	check(
		"the shop opens in the plaza",
		ShopClient.view().open and ShopClient.view().pages.Coins.Visible
	)
	ShopClient.close()
end

-- The limited Midas Toque: tried on in the plaza, on this chef only
do
	local Limited = require(Server.Systems.Limited)
	Limited.init() -- (makes the try-on sample; the count stays as it is: nothing is read)
	local TryOn = require(Client.Controllers.TryOn)
	local tryOn = TryOn._debug()
	require(Server.Systems.Chefs).dressBody(rig, Color3.fromRGB(226, 56, 48), "toque")
	local outfit = rig:FindFirstChild("ChefOutfit")
	check("the chef is dressed", outfit ~= nil and outfit:GetAttribute("Crown") ~= nil)
	ReplicatedStorage:SetAttribute("Limited_midas", 37)
	tryOn.setTakenOff(false)
	check("the Midas Toque is on", TryOn.wearing())
	local hidden, shown = 0, 0
	for _, part in (outfit and outfit:GetDescendants()) or {} do
		if part:IsA("BasePart") and part:GetAttribute("HatPart") then
			if part.Transparency >= 1 then
				hidden += 1
			else
				shown += 1
			end
		end
	end
	check("their own hat is hidden while it is", hidden > 0 and shown == 0, `{hidden}/{shown}`)
	local copy = rig:FindFirstChild("TryOnHat")
	local main = copy and copy.PrimaryPart
	local head = rig:FindFirstChild("Head")
	if main and head then
		local up = head.CFrame:PointToObjectSpace(main.Position)
		check("it sits on the head", math.abs(up.X) < 0.1 and up.Y > 0.6 and up.Y < 2.2, up)
	else
		check("it has a crown part", false)
	end
	local card = TryOn.card()
	check("the LIMITED card shows", card ~= nil and card.root.Visible)
	if card then
		check("with the real count", card.count.Text == "LIMITED  37/200", card.count.Text)
		check("not on sale before the pass exists", not card.buy.root.Active, card.buy.root.Active)
		local at, size = card.root.AbsolutePosition, card.root.AbsoluteSize
		check(
			"the card is on screen",
			at.X >= 0 and at.Y >= 0 and at.X + size.X <= VIEW_W and at.Y + size.Y <= VIEW_H,
			tostring(at) .. " " .. tostring(size)
		)
	end
	snapshot("perks_tryon", nil)
	ReplicatedStorage:SetAttribute("Limited_midas", 200)
	tryOn.refresh()
	check(
		"sold out at 200",
		card ~= nil and card.buy.label ~= nil and card.buy.label.Text == "SOLD OUT"
	)
	TryOn.toggle()
	check("taken off", not TryOn.wearing() and rig:FindFirstChild("TryOnHat") == nil)
	for _, part in (outfit and outfit:GetDescendants()) or {} do
		if part:IsA("BasePart") and part:GetAttribute("HatPart") and part.Transparency >= 1 then
			check("their own hat is back", false, part.Name)
			break
		end
	end
	TryOn.toggle()
	check("and on again", TryOn.wearing())
	-- an owner wears the real thing: no try-on, no card
	fakePlayer:SetAttribute("Hats", HttpService:JSONEncode({ "midas" }))
	tryOn.refresh()
	check(
		"an owner is not offered it",
		card ~= nil and not card.root.Visible and not TryOn.wearing()
	)
	fakePlayer:SetAttribute("Hats", nil)
	ReplicatedStorage:SetAttribute("Limited_midas", nil)
	tryOn.setTakenOff(true)
	table.insert(out.steps, "tryon ok")
end

-- Music: half volume to begin with, a panel with a slider under the button
do
	local Audio = require(Client.Controllers.Audio)
	local hud = Hud.view()
	check("music starts at half", Audio.musicLevel() == 0.5, Audio.musicLevel())
	check("slider shows half", math.abs(hud.musicFill.Size.X.Scale - 0.5) < 0.01)
	check("panel starts closed", not hud.musicPanel.Visible)
	hud.musicPanel.Visible = true
	Audio.setMusicLevel(0.8)
	check("level is kept", math.abs(Audio.musicLevel() - 0.8) < 0.001)
	Audio.setMusicLevel(7)
	check("and clamped", Audio.musicLevel() == 1)
	Audio.setMusicLevel(0.5)
	snapshot("music", nil, "hub")
	hud.musicPanel.Visible = false
	table.insert(out.steps, "music ok")
end

-- Tips: five of them, a window that says plainly that they buy nothing
do
	local Donate = require(Client.Controllers.Donate)
	local Store = require(Shared.Store)
	local window = Donate.view()
	check("the tip window is built", window ~= nil)
	check("and starts shut", not Donate.isOpen() and not window.card.Visible)
	ShopClient.open("Coins")
	Donate.open()
	check("the tip jar opens it in the plaza", Donate.isOpen() and window.card.Visible)
	check("and shuts the shop, so the two never overlap", not ShopClient.view().open)
	check(
		"it says a tip gives nothing",
		string.find(window.warning.Text, "NOTHING", 1, true) ~= nil,
		window.warning.Text
	)
	local tips = 0
	for _ in window.tips do
		tips += 1
	end
	check("five tips", tips == 5, tips)
	local before = #ShopClient.prompted
	for _, product in Store.donations do
		Donate.tip(product.key)
		local asked = ShopClient.prompted[#ShopClient.prompted]
		check(
			product.key .. " asks Roblox for that tip",
			asked ~= nil and asked.kind == "product" and asked.id == product.id
		)
	end
	check("one prompt each", #ShopClient.prompted == before + 5, #ShopClient.prompted - before)
	snapshot("donate", nil, "hub")
	Donate.close()
	check("and it shuts", not Donate.isOpen() and not window.card.Visible)
	table.insert(out.steps, "donate ok")
end

-- The admin menu: only where the server says there is one
do
	local Admin = require(Client.Controllers.Admin)
	local menu = Admin.view()
	check("no admin button in the public game", not menu.button.root.Visible)
	Admin.setBots(3)
	check("and asking does nothing there", #Admin.sent == 0, #Admin.sent)
	workspace:SetAttribute("OrderUpAdmin", true)
	check("the test experience shows the button", menu.button.root.Visible)
	check("the card starts shut", not menu.card.Visible)
	Admin.toggle()
	check("and opens", menu.card.Visible)
	Admin.setBots(3)
	check(
		"three bots are asked for",
		Admin.sent[#Admin.sent] == 3 and menu.status.Text == "3 bots asked for."
	)
	snapshot("admin", nil, "hub")
	Admin.hide(true)
	check("F8 hides it all", not menu.button.root.Visible and not menu.card.Visible)
	Admin.hide(false)
	Admin.toggle()
	Admin.setBots(0)
	workspace:SetAttribute("OrderUpAdmin", nil)
	check("gone again with the flag", not menu.button.root.Visible)
	table.insert(out.steps, "admin ok")
end

-- Perks: the hat button, the tutorial offer, the window's pages and the group check
do
	local PerksClient = require(Client.Controllers.Perks)
	local Catalog = require(ReplicatedStorage.Shared.Perks)
	local server = require(Server.Systems.Perks)
	server.init()
	local perks = server._debug()
	perks.setMembership(function()
		return false
	end)
	perks.join(ME, fakePlayer)
	task.wait(0.5)
	local opener = PerksClient.button()
	local window, deck = PerksClient.view(), PerksClient.tutorialView()
	check("hat button shows in the plaza", opener ~= nil and opener.root.Visible)
	check("a new chef is offered the tutorial", deck.offered)
	snapshot("tutorial_offer", nil, "hub")
	PerksClient.tutorial()
	check("yes opens the cards", deck.open and not deck.offered)
	snapshot("tutorial", nil, "hub")
	PerksClient._debug().closeTutorial(false)
	check("cards close", not deck.open)

	check("news dot: a daily reward and the group reward wait", PerksClient.hasNews())
	PerksClient.open("Hats")
	check("window opens on hats", window.open and window.pages.Hats.Visible)
	task.wait(0.6) -- the cards finish folding away
	check("cards are out of the way", not deck.deck.Visible and not deck.offer.Visible)
	snapshot("perks_hats", nil, "hub")
	PerksClient.open("Daily")
	check("daily page", window.pages.Daily.Visible)
	local before = State.coins()
	check("daily claim", perks.claimDaily(ME) == "perk_daily")
	task.wait(0.3)
	check("daily coins arrive", State.coins() == before + Catalog.DAILY[1], State.coins())
	check("not ready twice", not PerksClient.dailyReady())
	snapshot("perks_daily", nil, "hub")
	PerksClient.open("Group")
	local code = perks.verifyGroup(ME)
	check("not in the group: not verified", code == "perk_group_no", code)
	PerksClient._debug().onNotice(code, "Group join not verified", 0)
	task.wait(0.1)
	snapshot("perks_group", nil, "hub")
	perks.setMembership(function()
		return true
	end)
	perks.resetCooldown(ME)
	before = State.coins()
	code = perks.verifyGroup(ME)
	task.wait(0.3)
	check("in the group: paid", code == "perk_group_ok", code)
	check("group coins arrive", State.coins() == before + Catalog.GROUP_REWARD, State.coins())
	check("nothing left to collect", not PerksClient.hasNews())
	check("a hat is bought and worn", perks.buyHat(ME, "beret") == "perk_hat_bought")
	task.wait(0.3)
	check("client sees the hat", PerksClient.wearing() == "beret", PerksClient.wearing())
	PerksClient.close()
	table.insert(out.steps, "perks ok")
end

-- Gameplay perks: the Perks tab of the shop window, spins played back from the server's
-- answer, equipping, and the icons a chef sees during a round
do
	local PerksClient = require(Client.Controllers.Perks)
	local PerkBar = require(Client.Controllers.PerkBar)
	local BuffCatalog = require(ReplicatedStorage.Shared.Buffs)
	local server = require(Server.Systems.Buffs)
	server.init()
	local buffs = server._debug()
	buffs.join(ME, fakePlayer)
	task.wait(0.3)
	local client = PerksClient._debug()
	local window = PerksClient.view()
	local page = window.buffs
	local COST, REFUND = BuffCatalog.SPIN_COST, BuffCatalog.DUPLICATE_REFUND
	local function lastSent()
		return Net.sent[#Net.sent]
	end

	check("the window is called Shop", window.panel.Face.Title.Text == "Shop")
	check("it has a Perks tab", window.tabs.Perks ~= nil and window.pages.Perks ~= nil)
	PerksClient.open("Perks")
	check("the perks page opens", window.open and window.tab == "Perks" and page.page.Visible)
	check("nothing won yet", next(PerksClient.perksOwned()) == nil)
	check("a stand-in may buy spins", PerksClient.paidSpins())
	check("a free spin is waiting", PerksClient.freeSpinReady() and page.free.root.Active)
	check("and the tab says so", window.dots.Perks.Visible)
	check("every perk has a card", page.cards.sharp ~= nil and page.cards.overtime ~= nil)
	check("unowned perks cannot be equipped", not page.cards.sharp.equip.root.Active)
	for _, rarity in BuffCatalog.rarities do
		local label = page.odds[rarity]
		check(
			"the odds for " .. rarity .. " are on show",
			label ~= nil
				and string.find(label.Text, BuffCatalog.ODDS[rarity] .. "%", 1, true) ~= nil
		)
	end

	-- the free spin: the client asks, the server decides, the reel lands on its answer
	client.spin(true)
	check("asked for the free spin", lastSent().name == "Spin" and lastSent().args[1] == true)
	check("the reel is turning", page.spinning and client.pending() == "spin")
	local asked = #Net.sent
	client.spin(false)
	check("one spin at a time", #Net.sent == asked)
	buffs.forceSpin("sharp")
	check("the server spins", buffs.spin(ME, true) == "perk_spun")
	task.wait(0.3)
	client.onSpun("sharp", false, 0, true) -- (no client to send to: the answer is handed over)
	check("the reel landed on it", not page.spinning and page.shown == "sharp", page.shown)
	check("nothing is pending", client.pending() == nil)
	check("the perk is theirs", PerksClient.perksOwned().sharp == true)
	check("the free spin is used", not PerksClient.freeSpinReady() and not page.free.root.Active)
	check("it can be equipped", page.cards.sharp.equip.root:GetAttribute("Does") == "on")

	-- a paid spin, and a duplicate
	if State.coins() < COST * 2 then
		systems.Wallet.earn(ME, COST * 2)
		task.wait(0.3)
	end
	local before = State.coins()
	check("the coin spin is on offer", page.spin.root.Active)
	client.spin(false)
	check("asked for a coin spin", lastSent().name == "Spin" and lastSent().args[1] == false)
	buffs.forceSpin("overtime")
	check("the server spins again", buffs.spin(ME, false) == "perk_spun")
	task.wait(0.3)
	client.onSpun("overtime", false, 0, false)
	check("charged", State.coins() == before - COST, State.coins())
	check("two perks", PerksClient.perksOwned().overtime == true)
	client.spin(false)
	check("the same perk again", buffs.spin(ME, false) == "perk_spun")
	task.wait(0.3)
	client.onSpun("overtime", true, REFUND, false)
	check("part of it came back", State.coins() == before - COST * 2 + REFUND, State.coins())
	check(
		"and the window says so",
		string.find(page.result.Text, tostring(REFUND), 1, true) ~= nil,
		page.result.Text
	)

	-- equipping: two slots
	client.equipPerk("sharp", true)
	check(
		"asked to equip",
		lastSent().name == "EquipPerk"
			and lastSent().args[1] == "sharp"
			and lastSent().args[2] == true
	)
	check("the server equips", buffs.equip(ME, "sharp", true) == "perk_equip_on")
	task.wait(0.2)
	client.onNotice("perk_equip_on", "", 0)
	client.equipPerk("overtime", true)
	check("and the other", buffs.equip(ME, "overtime", true) == "perk_equip_on")
	task.wait(0.2)
	client.onNotice("perk_equip_on", "", 0)
	check(
		"the client sees both",
		table.concat(PerksClient.equipped(), ",") == "sharp,overtime",
		table.concat(PerksClient.equipped(), ",")
	)
	check(
		"the card can take it off again",
		page.cards.sharp.equip.root:GetAttribute("Does") == "off"
	)
	check("both slots are counted", page.slots.Text == "Equipped 2/2", page.slots.Text)
	task.wait(0.6)
	snapshot("perks_spin", nil, "hub")

	-- an account Roblox says may not be sold random items
	buffs.setPaidSpins(ME, false)
	task.wait(0.1)
	check("coin spins are shown as unavailable", not page.spin.root.Active and page.blocked.Visible)
	check("and no spins are offered for Robux", not page.buy.root.Visible)
	check("the server refuses a bought spin too", buffs.spin(ME, "bought") == "perk_spin_blocked")
	asked = #Net.sent
	client.spin(false)
	check("and are not asked for", #Net.sent == asked)
	check("the server would refuse anyway", buffs.spin(ME, false) == "perk_spin_blocked")
	buffs.setPaidSpins(ME, true)
	task.wait(0.1)
	check("available again", page.spin.root.Active and not page.blocked.Visible)
	check(
		"spins are offered for Robux beside the free spin",
		page.buy.root.Visible,
		page.buy.label and page.buy.label.Text
	)
	check(
		"the two share the row",
		page.free.root.AbsolutePosition.X + page.free.root.AbsoluteSize.X
			<= page.buy.root.AbsolutePosition.X,
		tostring(page.free.root.AbsoluteSize)
	)
	PerksClient.close()

	-- during a round: an icon for each equipped perk, and a card behind them
	local bar = PerkBar.view()
	check("no perk icons in the plaza", not bar.bar.Visible)
	PerkBar._debug().force(true) -- (as the countdown and the round would)
	check(
		"an icon for each equipped perk",
		bar.bar.Visible and bar.icons[1].root.Visible and bar.icons[2].root.Visible
	)
	check("the first is the knife", bar.icons[1].root:GetAttribute("Perk") == "sharp")
	check("the card starts shut", not bar.card.Visible)
	PerkBar.toggle()
	check("a press opens the card", bar.open and bar.card.Visible)
	check(
		"with a row for each perk",
		bar.cardFace:FindFirstChild("Row_sharp") ~= nil
			and bar.cardFace:FindFirstChild("Row_overtime") ~= nil
	)
	snapshot("perks_bar", nil, "hub")
	PerkBar.toggle()
	check("and another shuts it", not bar.open and not bar.card.Visible)
	PerkBar.toggle()
	PerkBar._debug().force(false)
	check("the icons and the card go with the round", not bar.bar.Visible and not bar.card.Visible)
	buffs.forceSpin(nil)
	table.insert(out.steps, "gameplay perks ok")
end

-- Steady hands: a carrying chef's shoulders ignore the walk animation
do
	local Arms = require(Client.Controllers.Arms)
	local body = Instance.new("Model")
	local torso = Instance.new("Part")
	torso.Name = "Torso"
	torso.Parent = body
	local swing = CFrame.Angles(0, 0, 0.6)
	local joints = {}
	for _, side in { "Right", "Left" } do
		local joint = Instance.new("Motor6D")
		joint.Name = side .. " Shoulder"
		joint.Transform = swing
		joint.Parent = torso
		table.insert(joints, joint)
	end
	body:SetAttribute("Pose", "idle")
	check("empty hands swing as they like", Arms.steady(body) == 0 and joints[1].Transform == swing)
	body:SetAttribute("Pose", "carry")
	check("carrying holds both shoulders", Arms.steady(body) == 2)
	check(
		"and takes the swing out",
		joints[1].Transform == CFrame.identity and joints[2].Transform == CFrame.identity
	)
	body:Destroy()
end

out.failures = failures
out.problems = problems
out.sent = #Net.sent
return out
