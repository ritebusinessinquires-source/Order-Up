--!strict
-- Development tool (lives in ServerStorage, never replicated): serialises the visible
-- parts under a root into the JSON scene format that tools/preview/render_scene.mjs
-- draws, so kitchens built in a headless engine session can be looked at.

local Lighting = game:GetService("Lighting")

local SceneDump = {}

export type Label = { text: string, pos: Vector3 }

local function num(value: number): string
	local text = string.format("%.3f", value)
	text = string.gsub(text, "0+$", "")
	text = string.gsub(text, "%.$", "")
	return if text == "-0" then "0" else text
end

local function list(values: { number }): string
	local out = table.create(#values)
	for i, value in values do
		out[i] = num(value)
	end
	return "[" .. table.concat(out, ",") .. "]"
end

local function shapeOf(part: BasePart): (string, string?)
	if part:IsA("MeshPart") then
		local mesh = part:GetAttribute("KitMesh")
		if typeof(mesh) == "string" then
			return "Mesh", mesh
		end
		return "Block", nil
	elseif part:IsA("WedgePart") then
		return "Wedge", nil
	elseif part:IsA("Part") then
		local shape = part.Shape
		if shape == Enum.PartType.Ball then
			return "Ball", nil
		elseif shape == Enum.PartType.Cylinder then
			return "Cylinder", nil
		elseif shape == Enum.PartType.Wedge then
			return "Wedge", nil
		end
	end
	return "Block", nil
end

-- Returns the scene as a JSON string (built by hand to keep numbers short).
function SceneDump.encode(
	roots: { Instance },
	title: string,
	background: Color3?,
	labels: { Label }?
): string
	local parts: { string } = {}
	for _, root in roots do
		for _, d in root:GetDescendants() do
			if d:IsA("BasePart") and d.Transparency < 0.98 then
				local shape, mesh = shapeOf(d)
				local fields = {
					`"shape":"{shape}"`,
					`"size":{list({ d.Size.X, d.Size.Y, d.Size.Z })}`,
					`"cf":{list({ d.CFrame:GetComponents() })}`,
					`"color":{list({ d.Color.R, d.Color.G, d.Color.B })}`,
					`"material":"{d.Material.Name}"`,
				}
				if mesh then
					table.insert(fields, `"mesh":"{mesh}"`)
				end
				if d.Transparency > 0 then
					table.insert(fields, `"transparency":{num(d.Transparency)}`)
				end
				table.insert(parts, "{" .. table.concat(fields, ",") .. "}")
			end
		end
	end

	local sun = Lighting:GetSunDirection()
	local sky = background or Color3.fromRGB(150, 200, 235)
	local labelJson: { string } = {}
	for _, label in labels or {} do
		local text = string.gsub(label.text, '[%c"\\]', " ")
		table.insert(
			labelJson,
			`\{"text":"{text}","pos":{list({ label.pos.X, label.pos.Y, label.pos.Z })}}`
		)
	end

	return table.concat({
		`\{"title":"{title}",`,
		`"lighting":\{"ambient":{list({
			Lighting.Ambient.R,
			Lighting.Ambient.G,
			Lighting.Ambient.B,
		})},`,
		`"sun":{list({ sun.X, sun.Y, sun.Z })},`,
		`"background":{list({ sky.R, sky.G, sky.B })}},`,
		`"labels":[{table.concat(labelJson, ",")}],`,
		`"parts":[{table.concat(parts, ",")}]}`,
	})
end

return SceneDump
