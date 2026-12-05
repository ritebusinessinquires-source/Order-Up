-- Engine check (python3 tools/oc.py run tests/engine/client.luau --timeout 240 --out client.json)
--
-- Boots the real server systems AND the real client controllers in one headless
-- session and plays through lobby -> countdown -> service -> results. There is no
-- player in a Luau Execution session, so the client is pointed at stand-ins through
-- Local.configure: a folder for the player's attributes, SurfaceGuis for its screens,
-- and a rig for its character. Returns: checks that failed, every error or warning the
-- engine logged, and UI + scene dumps for tools/preview.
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
local Items = require(Shared.Items)
local Levels = require(Shared.Levels)
local Net = require(Shared.Net)
local Palette = require(Shared.Palette)
local Recipes = require(Shared.Recipes)
local GuiDump = require(ServerStorage.Dev.GuiDump)
local SceneDump = require(ServerStorage.Dev.SceneDump)

-- Server ---------------------------------------------------------------------------------
Net.setup()
local systems = {}
local ORDER = { "Chefs", "Data", "Kitchen", "Round" }
for _, name in ORDER do
	systems[name] = require(Server.Systems[name])
end
for _, name in ORDER do
	systems[name].init()
end
systems.Round._debug().setAllowEmpty(true)
for _, name in ORDER do
	task.spawn(systems[name].start)
end
task.wait(0.3)
local Round, Kitchen = systems.Round, systems.Kitchen

-- Stand-in local player ------------------------------------------------------------------
local ME = 1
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

local fakeGui = Instance.new("Folder")
fakeGui.Name = "FakePlayerGui"
fakeGui.Parent = Workspace

local rig
local okRig, rigError = pcall(function()
	rig = Players:CreateHumanoidModelFromDescription(
		Instance.new("HumanoidDescription"),
		Enum.HumanoidRigType.R15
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
local Menus = require(Client.Controllers.Menus)
task.wait(0.4)

local out = {
	rig = if okRig then "r15" else "fallback: " .. tostring(rigError),
	steps = {},
	dumps = {},
	scenes = {},
	cameras = {},
}

local function describe(item)
	if not item then
		return ""
	end
	if item.kind == "plate" then
		return `p:{if item.dirty then 1 else 0}:{table.concat(item.contents, ",")}`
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

local function snapshot(name)
	local list = {}
	for _, surface in surfaces do
		table.insert(list, surface)
	end
	table.sort(list, function(a, b)
		return a:GetAttribute("DisplayOrder") < b:GetAttribute("DisplayOrder")
	end)
	out.dumps[name] = GuiDump.dumpAll(list)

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
					{ name = gui.Name, pos = { at.X, at.Y, at.Z }, dump = GuiDump.dump(gui) }
				)
			end
		end
	end
	out.dumps[name .. "_billboards"] = billboards

	local kitchen = Workspace:FindFirstChild("Kitchen")
	local cf = Camera.goal()
	if kitchen and cf then
		local theme = Palette.theme(kitchen:GetAttribute("Theme"))
		out.scenes[name] = SceneDump.encode({ kitchen, rig }, name, theme.backdrop)
		local look = cf.Position + cf.LookVector * 60
		out.cameras[name] = { cf.Position.X, cf.Position.Y, cf.Position.Z, look.X, look.Y, look.Z }
	end
end

-- 1. Lobby -------------------------------------------------------------------------------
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

	sim():addPlayer(ME)
	local crate = find("crate", "bun")
	standAt(crate)
	local prompt = Input.prompt()
	check("prompt at crate", prompt.grab == "Take bun", prompt.grab)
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

	local before = #Net.sent
	Input.dash()
	check("dash request sent", #Net.sent == before + 1 and Net.sent[#Net.sent].name == "Dash")
	check("dash on cooldown", not Input.dashReady())
	table.insert(out.steps, "lobby ok")
end

-- 2. Countdown and service -----------------------------------------------------------------
local level = Levels.get("diner")
Round._debug().beginRound(level)
task.wait(0.4)
check("phase countdown", State.phase() == "countdown", State.phase())
do
	local lobbyView = Menus.views()
	check("lobby panel hides", lobbyView.shown == false)
	local hud = Hud.view()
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
	snapshot("served")
	table.insert(out.steps, "served " .. order.recipe .. " for " .. State.score())
end

-- 3. Results -----------------------------------------------------------------------------
Round._debug().finish()
task.wait(0.3)
check("phase results", State.phase() == "results", State.phase())
task.wait(4.6)
do
	local _, resultsView = Menus.views()
	check("results card shown", resultsView.shown == true)
	check(
		"results score",
		resultsView.score.Text == tostring(State.score()),
		resultsView.score.Text
	)
	check("buttons unlocked", resultsView.retry.root.Active == true)
	snapshot("results")
end

-- 4. Back to the lobby, other kitchens -----------------------------------------------------
Round._debug().toLobby()
task.wait(0.6)
do
	local lobbyView, resultsView = Menus.views()
	check("lobby again", State.phase() == "lobby" and lobbyView.shown == true)
	check("results closed", resultsView.shown == false)
end
for _, id in { "market", "canyon" } do
	Round._debug().beginRound(Levels.get(id))
	task.wait(0.5)
	local count = 0
	for _ in World.stations do
		count += 1
	end
	check(id .. ": stations re-read after rebuild", count == #sim().stations, count)
	check(id .. ": camera refit", Camera.goal() ~= nil)
	snapshot(id)
end
Round._debug().toLobby()
task.wait(0.3)

out.failures = failures
out.problems = problems
out.sent = #Net.sent
return out
