--!strict
local OccupantVisibility = {}

function OccupantVisibility.hide(character: Model, humanoid: Humanoid): () -> ()
	local transparency: { [BasePart | Decal | Texture]: number } = {}
	local function hidePart(item: Instance)
		if (item:IsA("BasePart") or item:IsA("Decal") or item:IsA("Texture")) and transparency[item] == nil then
			transparency[item] = item.Transparency
			item.Transparency = 1
		end
	end

	local previousDisplay = humanoid.DisplayDistanceType
	humanoid.DisplayDistanceType = Enum.HumanoidDisplayDistanceType.None
	local added = character.DescendantAdded:Connect(hidePart)
	local removing = character.DescendantRemoving:Connect(function(item)
		if item:IsA("BasePart") or item:IsA("Decal") or item:IsA("Texture") then
			local previous = transparency[item]
			if previous ~= nil then
				item.Transparency = previous
				transparency[item] = nil
			end
		end
	end)
	for _, item in character:GetDescendants() do
		hidePart(item)
	end

	return function()
		added:Disconnect()
		removing:Disconnect()
		for item, previous in transparency do
			item.Transparency = previous
		end
		table.clear(transparency)
		humanoid.DisplayDistanceType = previousDisplay
	end
end

return OccupantVisibility
