-- Engine script: funnel steps are numbered once, counted once, and only for players.
local ServerScriptService = game:GetService("ServerScriptService")
local Analytics = require(ServerScriptService.Server.Systems.Analytics)

local out = { failures = {}, steps = {} }
local function check(label, ok, detail)
	if not ok then
		table.insert(
			out.failures,
			label .. (if detail ~= nil then " (" .. tostring(detail) .. ")" else "")
		)
	end
end

local function keysUnique(steps)
	local seen = {}
	for _, step in steps do
		if seen[step.key] or step.name == "" then
			return false
		end
		seen[step.key] = true
	end
	return true
end
check("onboarding steps are distinct", keysUnique(Analytics.ONBOARDING))
check("onboarding has steps", #Analytics.ONBOARDING >= 5 and #Analytics.ONBOARDING <= 100)
for name, steps in Analytics.FUNNELS do
	check(name .. " steps are distinct", keysUnique(steps))
end
table.insert(out.steps, "tables")

-- nobody is here: a bot's id, or a chef who left, logs nothing and breaks nothing
local before = #Analytics.log
Analytics.onboard(-1, "joined")
Analytics.roundPicked({ -1, -2, 12345 })
Analytics.roundStarted({ -1, 12345 })
Analytics.served({ -1 })
Analytics.roundFinished({ -1, 12345 }, 3)
Analytics.shop(-1, "open")
Analytics.shop(12345, "prompt")
Analytics.shop(12345, "bought")
Analytics.step(-1, "Nope", "x")
Analytics.begin(-1, "Nope")
check("nothing is logged for somebody who is not here", #Analytics.log == before, #Analytics.log)
table.insert(out.steps, "absent")

-- with a chef here (a stand-in: the real service refuses it, which must not matter)
local real = Analytics._present
local stand = Instance.new("Folder")
Analytics._present = function(userId)
	return if userId == 7 or userId == 8 then stand :: any else nil
end
Analytics._reset()

local function logged(funnel, userId)
	local steps = {}
	for _, entry in Analytics.log do
		if entry.funnel == funnel and entry.userId == userId then
			table.insert(steps, entry.step)
		end
	end
	return table.concat(steps, ",")
end
local function sessions(funnel, userId)
	local seen, count = {}, 0
	for _, entry in Analytics.log do
		if entry.funnel == funnel and entry.userId == userId and not seen[entry.session] then
			seen[entry.session] = true
			count += 1
		end
	end
	return count
end

Analytics.onboard(7, "joined")
Analytics.onboard(7, "joined")
Analytics.onboard(7, "queued")
check("an onboarding step counts once", logged("Onboarding", 7) == "1,3", logged("Onboarding", 7))

-- a round with two stars, served twice
Analytics.roundPicked({ 7, 8, -1 })
Analytics.roundStarted({ 7, 8, -1 })
Analytics.served({ 7, 8 })
Analytics.served({ 7, 8 })
Analytics.roundFinished({ 7, 8 }, 2)
check("a round runs through its steps", logged("Round", 7) == "1,2,3,4,5,6", logged("Round", 7))
check("for each chef", logged("Round", 8) == "1,2,3,4,5,6", logged("Round", 8))
check(
	"and onboarding follows it",
	logged("Onboarding", 7) == "1,3,4,5,6,7,8",
	logged("Onboarding", 7)
)
table.insert(out.steps, "round")

-- a second round, nothing served, no stars
Analytics.roundPicked({ 7 })
Analytics.roundStarted({ 7 })
Analytics.roundFinished({ 7 }, 0)
check(
	"a second round is a run of its own",
	logged("Round", 7) == "1,2,3,4,5,6,1,2,4" and sessions("Round", 7) == 2,
	logged("Round", 7)
)
check(
	"and is the last onboarding step",
	logged("Onboarding", 7) == "1,3,4,5,6,7,8,9",
	logged("Onboarding", 7)
)
table.insert(out.steps, "again")

-- the shop: looked and left; looked, asked, bought; asked again at a gadget
Analytics.shop(7, "open")
Analytics.shop(7, "open")
Analytics.shop(7, "prompt")
Analytics.shop(7, "bought")
check("a shop trip ends in a purchase", logged("Shop", 7) == "1,1,2,3", logged("Shop", 7))
Analytics.shop(7, "prompt")
check(
	"a prompt after that is a new trip",
	logged("Shop", 7) == "1,1,2,3,1,2" and sessions("Shop", 7) == 3,
	logged("Shop", 7)
)
Analytics.shop(8, "bought")
check("a grant with no prompt seen is not a trip", logged("Shop", 8) == "", logged("Shop", 8))
table.insert(out.steps, "shop")

Analytics._present = real
Analytics._reset()
stand:Destroy()

return out
