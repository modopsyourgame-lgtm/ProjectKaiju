--!strict
local CollectionService = game:GetService("CollectionService")
local Shared = game:GetService("ReplicatedStorage"):WaitForChild("Shared")
local Names = require(Shared:WaitForChild("Names"))

local Nameplates = {}

function Nameplates.new(): (boolean) -> ()
	local tag = Names.Tag.PlaceholderNameplate
	local visible = false

	local function apply(instance: Instance)
		if instance:IsA("BillboardGui") then
			instance.Enabled = visible
		end
	end

	CollectionService:GetInstanceAddedSignal(tag):Connect(apply)
	return function(show: boolean)
		visible = show
		for _, instance in CollectionService:GetTagged(tag) do
			apply(instance)
		end
	end
end

return Nameplates
