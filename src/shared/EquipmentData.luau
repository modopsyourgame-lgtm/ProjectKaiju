--!strict
local shared = script.Parent
local data = shared:WaitForChild("Data")
local rules = require(shared:WaitForChild("Logic"):WaitForChild("Equipment"))

return rules.registries(
	require(data:WaitForChild("EquipmentRoster")),
	require(data:WaitForChild("Vehicles")),
	require(data:WaitForChild("Weapons")),
	require(data:WaitForChild("VehicleWeapons")),
	require(shared:WaitForChild("Config"):WaitForChild("EquipmentHulls"))
)
