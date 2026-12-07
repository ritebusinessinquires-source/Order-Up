-- Engine script (python3 tools/previews.py runs it): builds the plaza and every kitchen
-- in a real engine session and returns each as a scene dump, with the camera the client
-- would frame it with. tools/previews.py renders them into the picker's preview sheet.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")
local ServerStorage = game:GetService("ServerStorage")
local StarterPlayer = game:GetService("StarterPlayer")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage.Shared
local Server = ServerScriptService.Server
local Client = StarterPlayer.StarterPlayerScripts.Client
local Levels = require(Shared.Levels)
local Palette = require(Shared.Palette)
local LevelBuilder = require(Server.World.LevelBuilder)
local PlazaBuilder = require(Server.World.PlazaBuilder)
local SceneDump = require(ServerStorage.Dev.SceneDump)
local Camera = require(Client.Controllers.Camera)

-- The whole set is more than one session may return, so it comes in parts:
-- tools/previews.py rewrites this line for each.
local PART, PARTS = 1, 1

local PREVIEW = Vector2.new(1024, 512)
local out = { scenes = {}, cameras = {} }

local function shot(name, world, width, depth, backdrop, back)
	local cf = Camera.fit(width, depth, PREVIEW, { 0.02, 0.05, 0.02, 0.03 }, back)
	out.scenes[name] = SceneDump.encode({ world }, name, backdrop)
	local look = cf.Position + cf.LookVector * 60
	out.cameras[name] = { cf.Position.X, cf.Position.Y, cf.Position.Z, look.X, look.Y, look.Z }
end

if PART == 1 then
	local plaza = PlazaBuilder.build(Workspace)
	shot("plaza", plaza.model, plaza.width, plaza.depth, Palette.theme("plaza").backdrop, 9)
	plaza.model:Destroy()
end

for index, level in Levels.list do
	if index % PARTS ~= PART - 1 then
		continue
	end
	local built = LevelBuilder.build(level, Workspace)
	shot(
		level.id,
		built.model,
		built.model:GetAttribute("Width"),
		built.model:GetAttribute("Depth"),
		Palette.theme(level.theme).backdrop
	)
	built.model:Destroy()
end

return out
