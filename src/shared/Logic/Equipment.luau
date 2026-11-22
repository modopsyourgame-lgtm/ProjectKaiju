--!strict
local Equipment = {}

export type Entry = {
	Id: string,
	Group: string,
	Tier: number,
	Base: string,
	Name: string,
	Appearance: string?,
	AirToAir: number?, -- D-400·D-401: 전투기·지상 발사차(Launcher)가 싣는 공중 표적 유도탄 수량(없으면 싣지 않는다)
	SpeedKmh: number?, -- D-383: 그 기종의 실제 최고 속도(km/h). 없으면 기본 기체 속도 × 단계 배율(Config.Equipment.Speed·ShipSpeed)을 쓴다
}
export type Hull = {
	Size: { number },
	Center: { number },
	Scale: { number },
	Seats: { [string]: { number } }?,
	SeatYaw: { [string]: number }?,
	Windows: { { Offset: { number }, Size: { number } } }?,
	FitAxes: boolean?, -- D-388: 균일 배율로 바뀌어 항상 nil(축별 맞춤 경로는 쓰이지 않는다)
}

local function multiply(values: { number }, factor: number): { number }
	return { values[1] * factor, values[2] * factor, values[3] * factor }
end

-- 회전된 원본 경계의 투영 길이. 미세 각도를 직각으로 반올림하지 않는다.
function Equipment.orientedSize(size: { number }, yaw: number, roll: number?, pitch: number?): { number }
	if (roll or 0) ~= 0 or (pitch or 0) ~= 0 then
		local h, r, p = math.rad(yaw), math.rad(roll or 0), math.rad(pitch or 0)
		local ch, sh, cr, sr, cp, sp = math.cos(h), math.sin(h), math.cos(r), math.sin(r), math.cos(p), math.sin(p)
		local columns = {
			{ ch * cr + sh * sp * sr, cp * sr, -sh * cr + ch * sp * sr },
			{ -ch * sr + sh * sp * cr, cp * cr, sh * sr + ch * sp * cr },
			{ sh * cp, -sp, ch * cp },
		}
		local result = { 0, 0, 0 }
		for axis = 1, 3 do
			for column = 1, 3 do
				result[axis] += math.abs(columns[column][axis]) * size[column]
			end
		end
		return result
	end
	local angle = math.rad(yaw)
	local c, s = math.abs(math.cos(angle)), math.abs(math.sin(angle))
	-- 직각에서 부동소수점 잔여값이 기존 정확한 크기를 바꾸지 않게 한다.
	if yaw % 90 == 0 then
		c, s = if yaw % 180 == 0 then 1 else 0, if yaw % 180 == 0 then 0 else 1
	end
	return { size[1] * c + size[3] * s, size[2], size[1] * s + size[3] * c }
end

function Equipment.lengthStuds(settings: any, entry: Entry): number?
	local length = settings.Length[entry.Id]
	if type(length) ~= "number" or length <= 0 then
		return nil
	end
	return length
		/ settings.ReferenceHeightMeters
		* settings.ReferenceHeightStuds
		* (if entry.Group == "Ship" then settings.ShipScale else 1)
end

-- X=폭(항공기는 날개폭), Y=높이, Z=길이. 미확인 축은 비어 있다.
-- group 을 주면 settings.FitIgnoreAxes[group] 에 적힌 축(외형 모델과 비교할 수 없는 제원, 예: 헬기 폭 = 회전날개 지름)은 뺀다.
function Equipment.vehicleSize(settings: any, id: string, ship: boolean, group: string?): { number }?
	if not settings.VehicleDimensions then
		return nil
	end
	local dimensions = settings.VehicleDimensions[id]
	local length = settings.Length[id]
	if not dimensions and not length then
		return nil
	end
	local ignored = if group and settings.FitIgnoreAxes then settings.FitIgnoreAxes[group] else nil
	local factor = settings.ReferenceHeightStuds
		/ settings.ReferenceHeightMeters
		* (if ship then settings.ShipScale else settings.VehicleScale)
	local size = {}
	for axis = 1, 3 do
		local meters = if dimensions then dimensions[axis] else nil
		if axis == 3 and not meters then
			meters = length
		end
		if meters and not (ignored and table.find(ignored, axis)) then
			size[axis] = meters * factor
		end
	end
	return size
end

-- D-388: 모델은 한 배율로만 키운다(세 축 모양이 변하지 않는다). 배율 = 제원이 있는 축마다 (제원 ÷ 모델 크기)를 기하평균한 값.
-- 제원이 한 축도 없으면 nil.
function Equipment.fitFactor(oriented: { number }, targetSize: { number }): number?
	local sum, count = 0, 0
	for axis = 1, 3 do
		local goal = targetSize[axis]
		if goal and goal > 0 and oriented[axis] > 0 then
			sum += math.log(goal / oriented[axis])
			count += 1
		end
	end
	if count == 0 then
		return nil
	end
	return math.exp(sum / count)
end

function Equipment.scaleHull(
	hull: Hull?,
	baseSize: { number },
	targetLength: number?,
	correction: any?,
	autoYaw: number?,
	targetSize: { number }?
): Hull?
	if not targetSize and targetLength == nil and correction == nil and autoYaw == nil then
		return hull
	end
	local source: Hull = hull or { Size = baseSize, Center = { 0, 0, 0 }, Scale = { 1, 1, 1 } }
	local yaw = if correction and correction.Yaw ~= nil then correction.Yaw else autoYaw
	local oriented =
		Equipment.orientedSize(source.Size, yaw or 0, correction and correction.Roll, correction and correction.Pitch)
	local factor = (targetLength or oriented[3]) / oriented[3] * (if correction then correction.Scale or 1 else 1)
	local baseline = multiply(oriented, factor)
	local size = baseline
	if targetSize then
		-- 제원이 없는 차량은 기존 길이 기준(baseline)을 쓴다. 제원이 있으면 한 배율로만 맞춘다(D-388: 세 축을 따로 늘리지 않는다).
		local fitted = Equipment.fitFactor(oriented, targetSize)
		if fitted then
			size = multiply(oriented, fitted)
		end
	end
	local function resize(values: { number }): { number }
		return {
			values[1] * size[1] / source.Size[1],
			values[2] * size[2] / source.Size[2],
			values[3] * size[3] / source.Size[3],
		}
	end
	local seats: { [string]: { number } } = {}
	for name, position in source.Seats or {} do
		seats[name] = resize(position)
	end
	if correction and correction.Seats then
		for name, position in correction.Seats do
			seats[name] = {
				position[1] * size[1] / baseline[1],
				position[2] * size[2] / baseline[2],
				position[3] * size[3] / baseline[3],
			}
		end
	end
	local windows = {}
	for _, window in source.Windows or {} do
		table.insert(windows, { Offset = resize(window.Offset), Size = resize(window.Size) })
	end
	return {
		Size = size,
		Center = source.Center,
		Scale = resize(source.Scale),
		Seats = seats,
		Windows = windows,
		SeatYaw = source.SeatYaw,
	}
end

function Equipment.hullPoint(hull: Hull?, point: { number }): { number }
	if hull == nil then
		return point
	end
	local center, scale = hull.Center, hull.Scale
	return {
		(point[1] - center[1]) * scale[1],
		(point[2] - center[2]) * scale[2],
		(point[3] - center[3]) * scale[3],
	}
end

function Equipment.resizeSpec(spec: any, hull: Hull?): any
	local result = table.clone(spec)
	if hull == nil then
		return result
	end
	result.Size = hull.Size
	result.Parts = {}
	for _, item in spec.Parts or {} do
		local part = table.clone(item)
		local seat = if hull.Seats then hull.Seats[part.Name] else nil
		part.Offset = seat or Equipment.hullPoint(hull, item.Offset)
		if seat and hull.SeatYaw then
			part.Yaw = hull.SeatYaw[part.Name]
		end
		if item.Kind == "Part" then
			part.Size = { item.Size[1] * hull.Scale[1], item.Size[2] * hull.Scale[2], item.Size[3] * hull.Scale[3] }
		end
		table.insert(result.Parts, part)
	end
	return result
end

local function deckPositions(points: { any }, hull: Hull): { any }
	local positions = {}
	for _, item in points do
		local position = table.clone(item)
		position.Offset = Equipment.hullPoint(hull, item.Offset)
		table.insert(positions, position)
	end
	return positions
end

local function resizeDeck(deck: any, hull: Hull): any
	return {
		TopY = Equipment.hullPoint(hull, { 0, deck.TopY, 0 })[2],
		Pads = deckPositions(deck.Pads, hull),
		Spawns = deckPositions(deck.Spawns, hull),
	}
end

local speedFields = {
	"MaxSpeed",
	"MinFlightSpeed",
	"TakeoffSpeed",
	"Acceleration",
	"ClimbSpeed",
	"DescendSpeed",
	"VerticalAcceleration",
}

-- D-383: 속도 배율. 실제 최고 속도(SpeedKmh)가 있으면 max(km/h × 종류 비율, 종류 하한(D-404)) ÷ 기본 기체 최고 속도, 없거나 올바르지 않으면 fallback(단계 배율).
-- 종류 = ClassOverrides[ID] → BaseClass[ID] → GroupClass[묶음]. Logic/Speed.multiplier 와 같은 식이다(tests/unit/speed 가 모든 명부 기종에서 둘이 같음을 확인한다).
local function speedMultiplier(speed: any, entry: Entry, baseMax: any, fallback: number): number
	local kmh: any = entry.SpeedKmh
	if
		type(speed) ~= "table"
		or type(kmh) ~= "number"
		or not (kmh > 0 and kmh < math.huge)
		or type(baseMax) ~= "number"
		or not (baseMax > 0)
	then
		return fallback
	end
	local class: any = speed.ClassOverrides[entry.Id] or speed.BaseClass[entry.Id] or speed.GroupClass[entry.Group]
	local ratio: any = if type(class) == "string" and type(speed.Classes[class]) == "table"
		then speed.Classes[class].Ratio
		else nil
	if type(ratio) ~= "number" or not (ratio > 0) then
		return fallback
	end
	local game = kmh * ratio
	-- D-404: 속도 하한. 하한 = 종류 비율 × 대표 km/h × Config.Speed.FloorRatio(Logic/Speed.floorGame 과 같은 식·같은 계산 순서). 값이 올바르지 않으면 하한 없음.
	local reference: any = speed.Classes[class].ReferenceKmh
	local floorRatio: any = speed.FloorRatio
	if type(reference) == "number" and reference > 0 and type(floorRatio) == "number" and floorRatio > 0 then
		local floorSpeed = ratio * reference * floorRatio
		if floorSpeed > game then
			game = floorSpeed
		end
	end
	return game / baseMax
end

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

-- D-400 공중 표적 유도탄(Names.VehicleWeapon.AirToAir 와 같은 값 — 순수 모듈은 Names 를 require 할 수 없어서 따로 두고 시험이 같은지 검사한다)
Equipment.AirToAirWeapon = "VWpn_AirToAir_T1"

-- D-401 지상 발사차의 공중 표적 유도탄(Names.VehicleWeapon.SurfaceToAir 와 같은 값). 발사차(Launcher 묶음) 기종은 전투기용 대신 이 기본 무기를 쓴다.
Equipment.SurfaceToAirWeapon = "VWpn_SurfaceToAir_T1"

-- 공중 표적 유도탄의 기본 무기 ID: 전투기 = VWpn_AirToAir_T1, 지상 발사차 = VWpn_SurfaceToAir_T1. 다른 묶음은 싣지 않는다(nil).
function Equipment.airToAirBase(entry: Entry): string?
	if entry.Group == "Fighter" then
		return Equipment.AirToAirWeapon
	elseif entry.Group == "Launcher" then
		return Equipment.SurfaceToAirWeapon
	end
	return nil
end

-- 기종별 수량이 다른 무장이라 확장 ID 의 끝 숫자가 단계(Tier)가 아니라 탑재 수량이다: VWpn_AirToAir_T1_Fighter_4 = 4발, VWpn_SurfaceToAir_T1_Launcher_4 = 4발. 같은 수량의 기종은 같은 설정을 쓴다.
function Equipment.airToAirKey(entry: Entry): string?
	local base = Equipment.airToAirBase(entry)
	if base == nil or entry.AirToAir == nil or entry.AirToAir < 1 or entry.AirToAir ~= math.floor(entry.AirToAir) then
		return nil
	end
	return string.format("%s_%s_%d", base, entry.Group, entry.AirToAir)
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
		-- D-383: 실제 최고 속도(SpeedKmh)가 있는 기종은 그 값 × 종류 비율이 최고 속도가 되고, 최고 속도에 묶인 값(최소 비행 속도·이륙 속도·가속·상승 속도 …)이 같은 배율로 같이 변한다.
		if stats.Drive then
			stats.Drive = scaledDrive(
				stats.Drive,
				speedMultiplier(config.Speed, entry, stats.Drive.MaxSpeed, balance.Speed[tier])
			)
		end
		config.Vehicle.Stats[id] = stats
		local air = config.Aircraft.Stats[base]
		if air then
			config.Aircraft.Stats[id] =
				scaledDrive(air, speedMultiplier(config.Speed, entry, air.MaxSpeed, balance.Speed[tier]))
		end
		local ship = config.Ship.Stats[base]
		if ship then
			config.Ship.Stats[id] =
				scaledDrive(ship, speedMultiplier(config.Speed, entry, ship.MaxSpeed, balance.ShipSpeed[tier]))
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
		local airKey, airBase = Equipment.airToAirKey(entry), Equipment.airToAirBase(entry)
		if airKey ~= nil and airBase ~= nil and config.VehicleWeapons[airKey] == nil then
			-- D-400·D-401: 공중 표적 유도탄은 기종별 수량이 탄창이다(탑재한 만큼만, 예비탄 없음). 단계별 피해 배율은 적용하지 않는다(키가 수량이라 같은 수량의 기종이 한 설정을 쓴다)
			local weapon = table.clone(config.VehicleWeapons[airBase])
			weapon.Projectile = table.clone(weapon.Projectile)
			weapon.MagazineSize = entry.AirToAir :: number
			weapon.ReserveAmmo = 0
			config.VehicleWeapons[airKey] = weapon
			config.Strings.VehicleWeapon.Names[airKey] = config.Strings.VehicleWeapon.Names[airBase]
		end
	end
end

local function copyRegistry(registry: any): any
	local copy = table.clone(registry)
	copy.List = table.clone(registry.List)
	copy.Info = table.clone(registry.Info)
	return copy
end

function Equipment.appearance(roster: { Entry }, entry: Entry, hasModel: (Entry) -> boolean): Entry?
	if hasModel(entry) then
		return entry
	end
	if entry.Appearance then
		for _, candidate in roster do
			if candidate.Id == entry.Appearance and candidate.Group == entry.Group and hasModel(candidate) then
				return candidate
			end
		end
	end
	for _, candidate in roster do
		if candidate.Group == entry.Group and candidate.Tier == entry.Tier and hasModel(candidate) then
			return candidate
		end
	end
	return nil
end

function Equipment.registries(
	roster: { Entry },
	baseVehicles: any,
	baseRifles: any,
	baseWeapons: any,
	hulls: any?,
	dimensions: any?,
	specs: any?,
	models: { [string]: boolean }?,
	autoYaw: { [string]: number }?,
	corrections: any?,
	baseWindows: any?
): { [string]: any }
	local vehicles, rifles, weapons = copyRegistry(baseVehicles), copyRegistry(baseRifles), copyRegistry(baseWeapons)
	local items, byId, legacy, geometry, appearances = {}, {}, {}, {}, {}
	if specs and dimensions and dimensions.VehicleDimensions then
		for _, id in baseVehicles.List do
			local spec = specs[id]
			if not spec then
				continue
			end
			local source = {
				Size = spec.Size,
				Center = { 0, 0, 0 },
				Scale = { 1, 1, 1 },
				Windows = if baseWindows then baseWindows[id] else nil,
			}
			local ship = baseVehicles.Info[id].Class == "Ship"
			local targetSize = Equipment.vehicleSize(dimensions, id, ship, baseVehicles.Info[id].Class)
			local hull = Equipment.scaleHull(source, spec.Size, nil, nil, nil, targetSize)
			if not hull then
				continue
			end
			local info = table.clone(baseVehicles.Info[id])
			info.Geometry = hull
			if info.Deck then
				info.Deck = resizeDeck(info.Deck, hull)
			end
			vehicles.Info[id], geometry[id] = info, hull
		end
	end
	for index, entry in roster do
		local id = entry.Id
		local rifle = entry.Group == "Rifle"
		local base = if rifle then baseRifles.Info[entry.Base] else baseVehicles.Info[entry.Base]
		local info = table.clone(base)
		info.Sort = index
		info.EquipmentBase = entry.Base
		info.Group = entry.Group -- D-383: 속도 종류(Config.Speed.GroupClass)를 정한다
		info.SpeedKmh = entry.SpeedKmh -- D-383: 상점 상세가 읽는 실제 최고 속도(없으면 nil)
		local appearance = if models
			then Equipment.appearance(roster, entry, function(candidate)
				return models[candidate.Id] == true
			end)
			else nil
		local modelId = if appearance then appearance.Id else nil
		appearances[id] = modelId
		local hull = if hulls then hulls.Shapes[modelId or hulls.Sources[id] or id] else nil
		if dimensions and specs then
			local targetSize = if rifle
				then nil
				else Equipment.vehicleSize(dimensions, id, entry.Group == "Ship", entry.Group)
			local correction = if modelId then (corrections or {})[modelId] else nil
			if correction and modelId == entry.Appearance then
				-- 지정한 공유 외형의 방향은 빌리되 장비 자체의 길이를 사용한다.
				correction = table.clone(correction)
				correction.Scale = nil
			end
			hull = Equipment.scaleHull(
				hull,
				specs[entry.Base].Size,
				Equipment.lengthStuds(dimensions, entry),
				correction,
				if modelId and autoYaw then autoYaw[modelId] else nil,
				targetSize
			)
		end
		geometry[id] = hull
		local kind
		if rifle then
			kind = "Weapon"
			info.Faction, info.AssetId, info.ItemId, info.StringKey = "Military", id, id, id
			rifles.Info[id] = info
			table.insert(rifles.List, id)
		else
			legacy[entry.Base] = true
			info.EquipmentTier = entry.Tier
			info.Geometry = hull
			if hull and info.Deck then
				info.Deck = resizeDeck(info.Deck, hull)
			end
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
				local airKey, airBase = Equipment.airToAirKey(entry), Equipment.airToAirBase(entry)
				if airKey ~= nil and airBase ~= nil and (info.Class == "Air" or info.Class == "Ground") then
					if weapons.Info[airKey] == nil then
						weapons.Info[airKey] = baseWeapons.Info[airBase]
						table.insert(weapons.List, airKey)
					end
					table.insert(slots, { Slot = #slots + 1, WeaponId = airKey }) -- D-400: 전투기 슬롯 3, D-401: 지상 발사차 슬롯 2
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
	return {
		Vehicles = vehicles,
		Rifles = rifles,
		Weapons = weapons,
		Items = items,
		ById = byId,
		Legacy = legacy,
		Geometry = geometry,
		Appearances = appearances,
		VisualYaws = autoYaw or {},
	}
end

export type CalibrationEntry = { Model: Entry, Uses: { string } }

local function calibrationModels(
	roster: { Entry },
	appearances: { [string]: string },
	needsWork: (Entry) -> boolean,
	eligibleUse: ((Entry) -> boolean)?
): { CalibrationEntry }
	local uses: { [string]: { string } } = {}
	for _, entry in roster do
		local modelId = appearances[entry.Id]
		if modelId and (not eligibleUse or eligibleUse(entry)) then
			local names = uses[modelId] or {}
			table.insert(names, entry.Name)
			uses[modelId] = names
		end
	end
	local queue = {}
	for _, entry in roster do
		local names = uses[entry.Id]
		if names and needsWork(entry) then
			table.insert(queue, { Model = entry, Uses = names })
		end
	end
	table.sort(queue, function(a, b)
		return a.Model.Id < b.Model.Id
	end)
	return queue
end

function Equipment.calibrationQueue(
	roster: { Entry },
	appearances: { [string]: string },
	autoYaw: any,
	corrections: any,
	grips: any?
): { CalibrationEntry }
	return calibrationModels(roster, appearances, function(entry)
		local correction = corrections[entry.Id]
		local needsYaw = autoYaw[entry.Id] == nil and (not correction or correction.Yaw == nil)
		local needsGrip = grips ~= nil
			and entry.Group == "Rifle"
			and not (correction and correction.Grip)
			and not (grips[entry.Id] and grips[entry.Id].Point)
		return needsYaw or needsGrip
	end)
end

function Equipment.hasPrimaryBarrel(rig: any): boolean
	local primary = rig and rig.Groups and rig.Groups[1]
	return primary ~= nil and primary.Barrel ~= nil and #primary.Barrel > 0
end

function Equipment.turretCalibrationQueue(
	roster: { Entry },
	appearances: { [string]: string },
	eligibleUse: (Entry) -> boolean,
	definition: (string) -> any
): { CalibrationEntry }
	return calibrationModels(roster, appearances, function(model)
		return not Equipment.hasPrimaryBarrel(definition(model.Id))
	end, eligibleUse)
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

return Equipment
