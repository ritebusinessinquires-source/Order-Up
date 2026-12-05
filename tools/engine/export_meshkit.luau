-- Run with: python3 tools/fetch_meshkit.py
-- Loads the uploaded mesh-kit Model, flattens every MeshPart into a folder of templates
-- and returns it serialised (base64 .rbxm), plus a raycast fingerprint of each mesh so
-- the caller can confirm sizes and orientation against the source .glb.
local EncodingService = game:GetService("EncodingService")
local InsertService = game:GetService("InsertService")
local SerializationService = game:GetService("SerializationService")
local Workspace = game:GetService("Workspace")

local ASSET_ID = 0 -- replaced by fetch_meshkit.py
local GRID = 16 -- keep in step with tools/meshkit/fingerprint.py

local model = InsertService:LoadAsset(ASSET_ID)
local folder = Instance.new("Folder")
folder.Name = "MeshKit"

-- Fingerprint the originals (they need collision geometry in the world to be raycast).
local probes: { [string]: MeshPart } = {}
local spacing = 0
for _, d in model:GetDescendants() do
	if d:IsA("MeshPart") then
		local probe = d:Clone()
		probe.Anchored = true
		probe.CanCollide = true
		probe.CanQuery = true
		probe.CFrame = CFrame.new(spacing, 200, 0)
		probe.Parent = Workspace
		probes[d.Name] = probe
		spacing += 24

		local part = d:Clone()
		part.Anchored = true
		part.CanCollide = false
		part.CanQuery = false
		part.CanTouch = false
		part.Massless = true
		part.Material = Enum.Material.SmoothPlastic
		part.Color = Color3.fromRGB(255, 255, 255)
		part.CFrame = CFrame.identity
		part.Parent = folder
	end
end
task.wait(2)

local AXES = { X = Vector3.xAxis, Y = Vector3.yAxis, Z = Vector3.zAxis }
local OTHERS = { X = { "Y", "Z" }, Y = { "X", "Z" }, Z = { "X", "Y" } }

local facts = {}
for name, probe in probes do
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Include
	params.FilterDescendantsInstances = { probe }
	local size = probe.Size
	local casts = {}
	for axis, unit in AXES do
		local a, b = AXES[OTHERS[axis][1]], AXES[OTHERS[axis][2]]
		local sum, hits = Vector3.zero, 0
		for i = 1, GRID do
			for j = 1, GRID do
				local offset = a * ((i - 0.5) / GRID - 0.5) * size:Dot(a)
					+ b * ((j - 0.5) / GRID - 0.5) * size:Dot(b)
				local reach = size:Dot(unit)
				local hit = Workspace:Raycast(
					probe.Position + offset + unit * reach,
					unit * -2 * reach,
					params
				)
				if hit then
					hits += 1
					sum += hit.Position - probe.Position
				end
			end
		end
		local mean = if hits > 0 then sum / hits else Vector3.zero
		casts[axis] = { mean.X, mean.Y, mean.Z }
	end
	facts[name] = { size = { size.X, size.Y, size.Z }, casts = casts }
	probe:Destroy()
end

local buf = SerializationService:SerializeInstancesAsync({ folder })
return {
	rbxm = buffer.tostring(EncodingService:Base64Encode(buf)),
	bytes = buffer.len(buf),
	facts = facts,
}
