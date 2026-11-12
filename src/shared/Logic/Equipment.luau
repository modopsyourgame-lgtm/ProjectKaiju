--!strict
local Equipment = {}

export type Entry = { Id: string, Group: string, Tier: number, Base: string, Name: string }

local speedFields = {
	"MaxSpeed",
	"MinFlightSpeed",
	"TakeoffSpeed",
	"Acceleration",
	"ClimbSpeed",
	"DescendSpeed",
	"VerticalAcceleration",
}

local function scaledDrive(base: any, multiplier: number): any
	local drive = table.clone(base)
	for _, field in speedFields do
		if base[field] ~= nil then
			drive[field] = base[field] * multiplier
		end
	end
	return drive
end

local function weaponKey(entry: Entry, base: string): string
	return string.format("%s_%s_%d", base, entry.Group, entry.Tier)
end

function Equipment.extendConfig(config: any, roster: { Entry }, vehicles: any)
	local balance = config.Equipment
	if #roster > 0 then
		config.Shop.Prices.Mil_Binoculars_T1 = balance.Price.Rifle[1]
	end
	for _, entry in roster do
		local id, tier, base = entry.Id, entry.Tier, entry.Base
		config.Shop.Prices[id] = balance.Price[entry.Group][tier]
		config.Strings.Items[id] = {
			Name = entry.Name,
			Desc = string.format("%s · %s", balance.Labels[entry.Group], string.format(balance.StageLabel, tier)),
		}
		local damage = balance.Damage[tier]
		if entry.Group == "Rifle" then
			local rifle = table.clone(config.Weapons[base])
			rifle.Damage *= damage
			config.Weapons[id] = rifle
			continue
		end
		local stats = table.clone(config.Vehicle.Stats[base])
		stats.MaxHealth = math.floor(stats.MaxHealth * balance.Health[tier] + 0.5)
		if stats.Drive then
			stats.Drive = scaledDrive(stats.Drive, balance.Speed[tier])
		end
		config.Vehicle.Stats[id] = stats
		local air = config.Aircraft.Stats[base]
		if air then
			config.Aircraft.Stats[id] = scaledDrive(air, balance.Speed[tier])
		end
		local ship = config.Ship.Stats[base]
		if ship then
			config.Ship.Stats[id] = scaledDrive(ship, balance.ShipSpeed[tier])
		end
		for _, slot in vehicles.Info[base].Weapons or {} do
			local key = weaponKey(entry, slot.WeaponId)
			if config.VehicleWeapons[key] == nil then
				local weapon = table.clone(config.VehicleWeapons[slot.WeaponId])
				weapon.Projectile = table.clone(weapon.Projectile)
				weapon.Projectile.ExplosionDamage *= damage
				config.VehicleWeapons[key] = weapon
				config.Strings.VehicleWeapon.Names[key] = config.Strings.VehicleWeapon.Names[slot.WeaponId]
			end
		end
	end
end

local function copyRegistry(registry: any): any
	local copy = table.clone(registry)
	copy.List = table.clone(registry.List)
	copy.Info = table.clone(registry.Info)
	return copy
end

function Equipment.registries(
	roster: { Entry },
	baseVehicles: any,
	baseRifles: any,
	baseWeapons: any
): { [string]: any }
	local vehicles, rifles, weapons = copyRegistry(baseVehicles), copyRegistry(baseRifles), copyRegistry(baseWeapons)
	local items, byId, legacy = {}, {}, {}
	for index, entry in roster do
		local id = entry.Id
		local rifle = entry.Group == "Rifle"
		local base = if rifle then baseRifles.Info[entry.Base] else baseVehicles.Info[entry.Base]
		local info = table.clone(base)
		info.Sort = index
		info.EquipmentBase = entry.Base
		local kind
		if rifle then
			kind = "Weapon"
			info.Faction, info.AssetId, info.ItemId, info.StringKey = "Military", id, id, id
			rifles.Info[id] = info
			table.insert(rifles.List, id)
		else
			legacy[entry.Base] = true
			info.EquipmentTier = entry.Tier
			kind = if info.Class == "Air" then "Aircraft" elseif info.Class == "Ship" then "Ship" else "Vehicle"
			if info.Weapons then
				local slots = {}
				for _, slot in info.Weapons do
					local key = weaponKey(entry, slot.WeaponId)
					if weapons.Info[key] == nil then
						weapons.Info[key] = baseWeapons.Info[slot.WeaponId]
						table.insert(weapons.List, key)
					end
					table.insert(slots, { Slot = slot.Slot, WeaponId = key })
				end
				info.Weapons = slots
			end
			vehicles.Info[id] = info
			table.insert(vehicles.List, id)
		end
		byId[id] = entry
		items[id] = {
			Kind = kind,
			Faction = "Military",
			DefaultUnlocked = false,
			PriceKey = id,
			StringKey = id,
			Sort = index,
			EquipmentGroup = entry.Group,
			EquipmentTier = entry.Tier,
		}
	end
	return { Vehicles = vehicles, Rifles = rifles, Weapons = weapons, Items = items, ById = byId, Legacy = legacy }
end

function Equipment.appearance(roster: { Entry }, entry: Entry, hasModel: (Entry) -> boolean): Entry?
	if hasModel(entry) then
		return entry
	end
	for _, candidate in roster do
		if candidate.Group == entry.Group and candidate.Tier == entry.Tier and hasModel(candidate) then
			return candidate
		end
	end
	return nil
end

export type DetailCandidate = { Key: any, Distance: number, Parts: number, Active: boolean }

function Equipment.selectDetail(candidates: { DetailCandidate }, config: any): { [any]: boolean }
	local ordered = {}
	for index, candidate in candidates do
		local range = if candidate.Active then config.ExitDistance else config.EnterDistance
		if candidate.Distance <= range then
			table.insert(ordered, { Candidate = candidate, Index = index })
		end
	end
	table.sort(ordered, function(a, b)
		local da, db = a.Candidate.Distance, b.Candidate.Distance
		return da < db or (da == db and a.Index < b.Index)
	end)
	local selected, remaining = {}, config.MaxLiveParts
	for _, item in ordered do
		local candidate = item.Candidate
		if candidate.Parts <= remaining then
			selected[candidate.Key] = true
			remaining -= candidate.Parts
		end
	end
	return selected
end

-- 한 축에 맞춘 뒤 가장 큰 비율 차이를 최소화한다. 세 축에 같은 배율을 적용한다.
function Equipment.fit(source: { number }, target: { number }, tolerance: number): (number?, number)
	local smallest, largest = math.huge, 0
	for axis, dimension in target do
		if dimension <= 0 or source[axis] <= 0 then
			return nil, math.huge
		end
		local ratio = source[axis] / dimension
		smallest, largest = math.min(smallest, ratio), math.max(largest, ratio)
	end
	local scale = 2 / (smallest + largest)
	local difference = largest * scale - 1
	return if difference < tolerance then scale else nil, difference
end

return Equipment
