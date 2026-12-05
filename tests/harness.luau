--!nocheck
-- Loads the Rojo-built place in Lune and lets tests `require` its ModuleScripts
-- exactly as the engine would (script-relative paths, game:GetService, ...).
-- Only pure-logic modules are expected to run here; anything engine-dependent is
-- covered by the in-engine tests under tests/engine.

local fs = require("@lune/fs")
local luau = require("@lune/luau")
local process = require("@lune/process")
local roblox = require("@lune/roblox")
local task = require("@lune/task")

local PLACE = "build/OrderUp.rbxl"

local harness = {}

-- Always build first: a place left over from an earlier build would quietly run the
-- tests against old code.
do
	if not fs.isDir("build") then
		fs.writeDir("build")
	end
	local built = process.exec("rojo", { "build", "default.project.json", "-o", PLACE })
	if not built.ok then
		error("rojo build failed:\n" .. built.stderr .. built.stdout)
	end
end

pcall(function()
	roblox.implementMethod("Instance", "WaitForChild", function(self, name)
		local child = self:FindFirstChild(name)
		if not child then
			error(`WaitForChild: {name} not found under {self:GetFullName()}`, 2)
		end
		return child
	end)
end)

local game = roblox.deserializePlace(fs.readFile(PLACE))
harness.game = game

local cache = {}

local function requireModule(module)
	assert(
		typeof(module) == "Instance" and module.ClassName == "ModuleScript",
		"require expects a ModuleScript"
	)
	local hit = cache[module]
	if hit then
		return hit.value
	end
	local env = {
		game = game,
		workspace = game:GetService("Workspace"),
		script = module,
		task = task,
		require = requireModule,
		warn = function(...)
			print("[warn]", ...)
		end,
	}
	for name, value in roblox do
		if type(name) == "string" and string.match(name, "^%u") then
			env[name] = value
		end
	end
	local chunk = luau.load(module.Source, {
		debugName = module:GetFullName(),
		environment = env,
	})
	local value = chunk()
	cache[module] = { value = value }
	return value
end

harness.require = requireModule

function harness.path(path: string)
	local node = game
	for _, part in string.split(path, "/") do
		local nextNode = if node == game
				and pcall(function()
					return game:GetService(part)
				end)
			then game:GetService(part)
			else node:FindFirstChild(part)
		assert(nextNode, `no instance at {path} (missing {part})`)
		node = nextNode
	end
	return node
end

-- Tiny test runner --------------------------------------------------------------

local passed, failed = 0, 0

function harness.test(name: string, fn: () -> ())
	local ok, err = xpcall(fn, debug.traceback)
	if ok then
		passed += 1
		print(`  ok    {name}`)
	else
		failed += 1
		print(`  FAIL  {name}\n{err}`)
	end
end

function harness.eq(actual, expected, label: string?)
	if actual ~= expected then
		error(`{label or "value"}: expected {tostring(expected)}, got {tostring(actual)}`, 2)
	end
end

function harness.truthy(value, label: string?)
	if not value then
		error(`{label or "value"} should be truthy`, 2)
	end
end

function harness.finish(): number
	print(`\n{passed} passed, {failed} failed`)
	return if failed > 0 then 1 else 0
end

return harness
