local AvatarEditorService = game:GetService("AvatarEditorService")
local Players = game:GetService("Players")
local out = {}
local function try(label, fn)
	local ok, value = pcall(fn)
	out[label] = if ok then value else "ERR " .. tostring(value)
end
for _, kind in { "Hair", "Hat", "Shirt", "Pants", "Face", "TShirt" } do
	try(kind, function()
		local params = CatalogSearchParams.new()
		params.CreatorName = "Roblox"
		params.AssetTypes =
			{ Enum.AvatarAssetType[kind .. (if kind == "Hair" then "Accessory" else "")] }
		params.SortType = Enum.CatalogSortType.MostFavorited
		local pages = AvatarEditorService:SearchCatalog(params)
		local list = {}
		for _, item in pages:GetCurrentPage() do
			table.insert(list, { item.Id, item.Name, item.Price or -1, item.CreatorName })
			if #list >= 24 then
				break
			end
		end
		return list
	end)
end
try("desc1", function()
	local d = Players:GetHumanoidDescriptionFromUserId(1)
	return { d.Shirt, d.Pants, d.Face, d.HatAccessory, d.HairAccessory }
end)
return out
