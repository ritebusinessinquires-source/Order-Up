--!strict
-- Starts the client. Two phases: every controller wires itself up in init() before any
-- of them begins running in start(). Kept in a module (rather than in the LocalScript)
-- so a headless test session can start the same client after Local.configure().

local Client = script.Parent
local State = require(Client.State)

local ORDER = {
	"World",
	"Twist",
	"Audio",
	"Camera",
	"Input",
	"WorldFx",
	"Hazards",
	"Backdrop",
	"Plaza",
	"Shop",
	"Hud",
	"Menus",
	"Cinema",
	"QuickChat",
	"Arms",
	"Donate",
	"Like",
	"Admin",
	"Waiting",
	"Perks",
	"Invite",
	"TryOn",
	"PerkBar",
}

local Boot = {}

function Boot.run()
	State.init()

	local controllers: { any } = {}
	for _, name in ORDER do
		local module = Client.Controllers:FindFirstChild(name)
		assert(module and module:IsA("ModuleScript"), "missing controller " .. name)
		table.insert(controllers, require(module) :: any)
	end
	for _, controller in controllers do
		if typeof(controller.init) == "function" then
			controller.init()
		end
	end
	for _, controller in controllers do
		if typeof(controller.start) == "function" then
			task.spawn(controller.start)
		end
	end
end

return Boot
