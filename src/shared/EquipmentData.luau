--!strict
local shared = script.Parent
local data = shared:WaitForChild("Data")
local config = shared:WaitForChild("Config")
local assets = shared:WaitForChild("Assets")
local specs: { [string]: any } = table.clone(require(assets:WaitForChild("Vehicles")))
for id, spec in require(config:WaitForChild("MilitaryVehiclePlaceholders")) do
	specs[id] = spec
end
specs.Wpn_Rifle_T1 = require(assets:WaitForChild("Combat")).Wpn_Rifle_T1
local rules = require(shared:WaitForChild("Logic"):WaitForChild("Equipment"))

local yaws = table.clone(require(data:WaitForChild("EquipmentAutoYaw")))
for id, grip in require(data:WaitForChild("EquipmentGrips")) do
	if grip.Yaw ~= nil then
		yaws[id] = grip.Yaw
	end
end
local result = rules.registries(
	require(data:WaitForChild("EquipmentRoster")),
	require(data:WaitForChild("Vehicles")),
	require(data:WaitForChild("Weapons")),
	require(data:WaitForChild("VehicleWeapons")),
	require(config:WaitForChild("EquipmentHulls")),
	require(config:WaitForChild("EquipmentDimensions")),
	specs,
	require(data:WaitForChild("EquipmentModels")),
	yaws,
	require(config:WaitForChild("EquipmentCorrections")),
	require(config:WaitForChild("Vehicle")).Windows.Placeholder
)

return result
