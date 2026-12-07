--!strict
-- Steady hands. A chef who is carrying something holds their arms out (the server turns
-- the shoulders, see Chefs.poseBody) - but the walk animation plays on top of that and
-- would swing those arms, and whatever is in them, back and forth. Animations write each
-- joint's Transform just before Stepped fires, and Transform is not replicated, so every
-- client clears it here, each frame, on the shoulders of every chef who is carrying.

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")

local Arms = {}

local STILL: { [string]: boolean } = { carry = true }

-- The shoulder joints of a body: under the Torso on R6, under the upper arms on R15.
local function shoulders(character: Model): { Instance }
	local found = {}
	for _, side in { "Right", "Left" } do
		local torso = character:FindFirstChild("Torso")
		local joint = torso and torso:FindFirstChild(side .. " Shoulder")
		if not joint then
			local upperArm = character:FindFirstChild(side .. "UpperArm")
			joint = upperArm and upperArm:FindFirstChild(side .. "Shoulder")
		end
		if joint then
			table.insert(found, joint)
		end
	end
	return found
end

-- Holds the arms of one body where the pose put them. Returns how many joints it held.
function Arms.steady(character: Model): number
	if not STILL[character:GetAttribute("Pose") :: any] then
		return 0
	end
	local held = 0
	for _, joint in shoulders(character) do
		if joint:IsA("Motor6D") or joint:IsA("AnimationConstraint") then
			joint.Transform = CFrame.identity
			held += 1
		end
	end
	return held
end

function Arms.start()
	RunService.Stepped:Connect(function()
		for _, player in Players:GetPlayers() do
			local character = player.Character
			if character then
				Arms.steady(character)
			end
		end
		-- (stand-in chefs in the test experience)
		for _, body in CollectionService:GetTagged("OrderUpBot") do
			if body:IsA("Model") then
				Arms.steady(body)
			end
		end
	end)
end

return Arms
