--!strict
local VehicleDynamics = {}

local orderedClasses = { "Light", "Medium", "Heavy", "VeryHeavy" }

function VehicleDynamics.class(config: any, entry: any?, id: string, dimensions: any): string?
	local override = config.Overrides[id]
	if override then
		return override
	end
	if entry then
		local length = dimensions.Length[id]
		local bands = config.LengthBands[entry.Group]
		if type(length) == "number" and bands then
			for _, class in orderedClasses do
				if bands[class] and length <= bands[class] then
					return class
				end
			end
			return if bands.Heavy then "VeryHeavy" else "Heavy"
		end
		return config.BaseClass[entry.Base]
	end
	return config.BaseClass[id]
end

-- v(t) is quadratic during the thrust ramp and linear after reaching full thrust.
function VehicleDynamics.runway(speed: number, acceleration: number, spool: number): number
	if spool <= 0 then
		return speed * speed / (2 * acceleration)
	end
	local rampSpeed = acceleration * spool / 2
	if speed <= rampSpeed then
		local time = math.sqrt(2 * speed * spool / acceleration)
		return acceleration * time ^ 3 / (6 * spool)
	end
	local time = (speed - rampSpeed) / acceleration
	return acceleration * spool ^ 2 / 6 + rampSpeed * time + acceleration * time ^ 2 / 2
end

function VehicleDynamics.mass(config: any?, id: string?): any?
	local class = if config and id then config.ClassById[id] else nil
	return if class then config.Mass[class] else nil
end

function VehicleDynamics.turretRate(config: any?, id: string?): number?
	local mass = VehicleDynamics.mass(config, id)
	return if mass and config.BaseTurretDegrees > 0 then config.BaseTurretDegrees * mass.Turret else nil
end

local function applyStats(stats: any, mass: any): any
	local result = table.clone(stats)
	local fields = {
		Acceleration = mass.Accel,
		VerticalAcceleration = mass.Accel,
		Deceleration = mass.Decel,
		GroundFriction = mass.Decel,
		Brake = mass.Decel,
		TurnRate = mass.Turn,
		GroundTurnRate = mass.Turn,
	}
	for field, multiplier in fields do
		if result[field] then
			result[field] *= multiplier
		end
	end
	return result
end

function VehicleDynamics.apply(config: any, roster: { any })
	local settings = config.VehicleDynamics
	if not settings then
		return
	end
	local entries = {}
	for _, entry in roster do
		if entry.Group ~= "Rifle" then
			entries[entry.Id] = entry
		end
	end
	local classes = {}
	for id, stats in config.Vehicle.Stats do
		local entry = entries[id]
		local class = VehicleDynamics.class(settings, entry, id, config.EquipmentDimensions)
		if not class then
			continue
		end
		classes[id] = class
		local mass = settings.Mass[class]
		if stats.Drive then
			local vehicle = table.clone(stats)
			vehicle.Drive = applyStats(stats.Drive, mass)
			config.Vehicle.Stats[id] = vehicle
		end
		local air = config.Aircraft.Stats[id]
		if air then
			local updated = applyStats(air, mass)
			local base = if entry then entry.Base else id
			updated.EngineSpoolSeconds = settings.EngineSpoolSeconds[id] or settings.EngineSpoolSeconds[base]
			if updated.TakeoffSpeed then
				updated.MinTakeoffDistance = math.ceil(
					VehicleDynamics.runway(updated.TakeoffSpeed, updated.Acceleration, updated.EngineSpoolSeconds)
						* settings.RunwayMargin
				)
			end
			config.Aircraft.Stats[id] = updated
		end
		local ship = config.Ship.Stats[id]
		if ship then
			config.Ship.Stats[id] = applyStats(ship, mass)
		end
	end
	settings.ClassById = classes
end

return VehicleDynamics
