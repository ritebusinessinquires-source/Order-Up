--!strict
-- Order Up! server entry point. Two-phase bootstrap: init() every system (wire
-- dependencies, create remotes), then start() every system (loops, first kitchen).

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Net = require(ReplicatedStorage:WaitForChild("Shared").Net)

Net.setup()

local Systems = script:WaitForChild("Systems")

-- Explicit order: later systems depend on earlier ones.
local ORDER = {
	"Analytics",
	"Chefs",
	"Data",
	"Wallet",
	"Kitchen",
	"Shop",
	"Perks",
	"Limited",
	"Buffs",
	"Party",
	"Round",
	"Gadgets",
	"Hub",
	"Boards",
	"Bots",
}

local loaded: { { name: string, system: any } } = {}
for _, name in ORDER do
	local module = Systems:FindFirstChild(name)
	assert(module and module:IsA("ModuleScript"), `missing system {name}`)
	table.insert(loaded, { name = name, system = require(module) :: any })
end

for _, entry in loaded do
	if typeof(entry.system.init) == "function" then
		entry.system.init()
	end
end

for _, entry in loaded do
	if typeof(entry.system.start) == "function" then
		task.spawn(entry.system.start)
	end
end

print("[OrderUp] server started")
