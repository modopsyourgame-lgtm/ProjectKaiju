--!strict
-- [순수] 상점·소환·해금·괴수 선택 화면의 '상세 정보' 줄 목록(D-396). 계약: docs/SHOP_DETAILS.md.
-- 입력: 항목 종류 + ID + 주입된 데이터·Config·규칙 함수(env). 출력: 구역·라벨·값·단위·원본 출처 필드 이름이 있는 줄 목록(Detail). 화면(Ui/ItemDetailView)은 이 출력만 그린다.
--
-- 규칙(사용자 요청):
--   · 모든 값은 데이터와 Config 에서 자동으로 읽는다. 이 파일에는 손으로 적은 게임 수치가 없다(숫자 리터럴은 0·1 같은 구조 값뿐 — 시험이 소스를 읽어 검사한다).
--   · 게임 판정이 쓰는 값은 판정과 같은 함수·필드로 읽는다(그래서 Config 한 값을 바꾸면 화면과 판정이 같이 바뀐다):
--       체력 = VehicleRules.maxHealth / 지상 속도 = VehicleDrive.topSpeed / 함선 속도 = ShipDrive.maxSpeed / 항공 속도 = AircraftDrive.maxSpeed3D·Config.Aircraft.Stats.MaxSpeed·MinFlightSpeed
--       무장 사거리·피해 = VehicleWeapon.projectileSpec(서버가 투사체를 만드는 함수)의 MaxRange·Explosion.Damage / 탑재량 = WeaponRules.newSlot(서버가 탄창을 채우는 함수)
--       쏠 수 있는 좌석 = VehicleWeapon.checkOperator / 휴대 무기 사거리 = Ballistics.effectiveRange / 플레어 = Flare.countFor
--       괴수 = MonsterStats.compute + Habitat.environment·environmentMultiplier + Flight.limits·groundWalkSpeed + Wading.speedFactor(MonsterService 가 쓰는 같은 함수)
--   · 해당 없는 줄은 만들지 않는다(값이 없거나 0 이하이면 숨긴다).
--   · 단위: 1 stud = Config.Game.MetersPerStud(0.28 m). 속도는 studs/초 → m/초 → km/h.
-- 순수 모듈이라 require 가 없다. 호출하는 쪽(src/shared/ItemDetailSource, 시험)이 env 를 만들어 넘긴다.
--
-- env = {
--   Config = 집계 Config 와 같은 모양의 섹션 표(Game, ItemDetail, Strings, Vehicle, Aircraft, Ship, VehicleWeapons, Weapons, Combat, Monster, Shop, Projectile, Flare, Radar, Carrier, Mod, GunReticle, KaijuAbilities, Equipment),
--   Data = { Catalog(Items[ID] 의 Kind·Family·Habitat·Tier 만 읽는다. UnlockCatalog 모양), Vehicles(차량 레지스트리), Weapons(휴대 무기 레지스트리), Habitats, Mods, KaijuDesign },
--   Rules = { VehicleRules, VehicleDrive, ShipDrive, AircraftDrive, VehicleWeapon, WeaponRules, Ballistics, MonsterStats, Habitat, Flight, Wading, Flare, ModRules, GunReticle },
-- }

local ItemDetail = {}

export type Line = {
	Section: string, -- Config.ItemDetail.SectionOrder 의 구역 이름
	Key: string, -- 안정적인 키(예: "Health", "Speed.Air", "Weapon.Range")
	Label: string,
	Value: string, -- 화면에 보이는 값(단위 포함)
	Number: number?, -- 숫자 값(보이는 단위 기준: km/h·m·발 …)
	Raw: number?, -- 원본 숫자(Config 단위: studs/초·studs …). Derived 가 아니면 Source 의 값과 같다
	Unit: string?,
	Source: string, -- 원본 출처 필드 이름("Config.Vehicle.Stats.<ID>.MaxHealth" 처럼 Config./Data. 로 시작하는 점 경로)
	Derived: boolean?, -- true 면 Raw 가 Source 필드를 규칙 함수로 계산한 값(필드 그대로가 아니다)
	Group: string?, -- 무장 줄이면 무장 이름
	WeaponId: string?,
}

export type Detail = {
	Kind: string, -- "Vehicle" | "Monster" | "Weapon" | "Tool" | "Mod"
	Id: string,
	Name: string,
	Lines: { Line },
}

export type Env = {
	Config: any,
	Data: any,
	Rules: any,
}

-- 항목 종류 이름. 카탈로그 Kind(Vehicle·Aircraft·Ship·Weapon·Tool·Mod·Monster)를 화면 종류로 묶는다.
ItemDetail.Kinds = {
	Vehicle = "Vehicle",
	Monster = "Monster",
	Weapon = "Weapon",
	Tool = "Tool",
	Mod = "Mod",
}

local CATALOG_KIND_TO_DETAIL: { [string]: string } = {
	Vehicle = ItemDetail.Kinds.Vehicle,
	Aircraft = ItemDetail.Kinds.Vehicle,
	Ship = ItemDetail.Kinds.Vehicle,
	Monster = ItemDetail.Kinds.Monster,
	Weapon = ItemDetail.Kinds.Weapon,
	Tool = ItemDetail.Kinds.Tool,
	Mod = ItemDetail.Kinds.Mod,
}

-- 차량 종류(Data/Vehicles.Info[ID].Class)
local CLASS_GROUND = "Ground"
local CLASS_AIR = "Air"
local CLASS_SHIP = "Ship"
local MODEL_FIXED_WING = "FixedWing"

-- 괴수 이동 방식(Config.Strings.ItemDetail.Labels 의 키 접미)
local SPEED_KEYS = { Ground = "SpeedGround", Water = "SpeedWater", Air = "SpeedAir" }

-- 무기 투사체의 기준 발사점·방향(길이 1 인 방향만 의미가 있다. 사거리·피해는 이 값과 무관하다)
local ORIGIN = { x = 0, y = 0, z = 0 }
local FORWARD = { x = 0, y = 0, z = 1 }

----------------------------------------------------------------------
-- 환경(env) 검사
----------------------------------------------------------------------

local REQUIRED_CONFIG = {
	"Game",
	"ItemDetail",
	"Strings",
	"Vehicle",
	"Aircraft",
	"Ship",
	"VehicleWeapons",
	"Weapons",
	"Combat",
	"Monster",
	"Shop",
	"Projectile",
	"Flare",
	"Radar",
	"Carrier",
	"Mod",
	"GunReticle",
	"KaijuAbilities",
	"Speed",
}
local REQUIRED_DATA = { "Catalog", "Vehicles", "Weapons", "Habitats", "Mods", "KaijuDesign" }
local REQUIRED_RULES = {
	"VehicleRules",
	"VehicleDrive",
	"ShipDrive",
	"AircraftDrive",
	"VehicleWeapon",
	"WeaponRules",
	"Ballistics",
	"MonsterStats",
	"Habitat",
	"Flight",
	"Wading",
	"Flare",
	"ModRules",
	"GunReticle",
	"Speed",
}

-- env 가 가져야 하는 조각 이름(시험이 실제 연결 src/shared/ItemDetailSource 와 시험용 환경이 같은 이름을 채우는지 비교한다)
ItemDetail.Required = { Config = REQUIRED_CONFIG, Data = REQUIRED_DATA, Rules = REQUIRED_RULES }

-- 필요한 조각이 다 있는지 확인하고 같은 표를 돌려준다(빠진 것이 있으면 error — 설정·연결 실수는 빨리 드러낸다).
function ItemDetail.newEnv(parts: any): Env
	if type(parts) ~= "table" then
		error("ItemDetail.newEnv: env 가 표가 아니다", 0)
	end
	local groups = {
		{ Name = "Config", Required = REQUIRED_CONFIG },
		{ Name = "Data", Required = REQUIRED_DATA },
		{ Name = "Rules", Required = REQUIRED_RULES },
	}
	for _, spec in groups do
		local group = parts[spec.Name]
		if type(group) ~= "table" then
			error("ItemDetail.newEnv: env." .. spec.Name .. " 표가 없다", 0)
		end
		for _, name in spec.Required do
			if type(group[name]) ~= "table" then
				error("ItemDetail.newEnv: env." .. spec.Name .. "." .. name .. " 가 없다", 0)
			end
		end
	end
	return parts :: Env
end

----------------------------------------------------------------------
-- 숫자 표기·단위
----------------------------------------------------------------------

local function isFinite(value: any): boolean
	return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

local function isPositive(value: any): boolean
	return isFinite(value) and value > 0
end

-- 1234567 → "1,234,567"(정수 부분만 묶는다)
local function groupDigits(digits: string, size: number): string
	local parts: { string } = {}
	local length = #digits
	local head = length % size
	if head > 0 then
		table.insert(parts, string.sub(digits, 1, head))
	end
	for start = head + 1, length, size do
		table.insert(parts, string.sub(digits, start, start + size - 1))
	end
	return table.concat(parts, ",")
end

-- 소수 자리 decimals 로 반올림하고 천 단위 쉼표를 붙인 글자
local function formatNumber(env: Env, value: number, decimals: number): string
	local text = string.format("%." .. tostring(decimals) .. "f", value)
	local sign, integer, rest = string.match(text, "^(%-?)(%d+)(.*)$")
	if integer == nil then
		return text
	end
	-- 소수 끝의 0 은 뗀다("36.0" → "36", "1.50" → "1.5")
	local fraction = string.gsub(rest :: string, "0+$", "")
	if fraction == "." then
		fraction = ""
	end
	return (sign :: string) .. groupDigits(integer, env.Config.ItemDetail.Format.GroupSize) .. fraction
end

-- 문구 틀(%s …)에 값을 넣는다. 틀이 틀려도 화면이 멈추지 않게 ""(시험이 빈 값을 잡는다)
local function safeFormat(template: any, ...: any): string
	if type(template) ~= "string" then
		return ""
	end
	local ok, text = pcall(string.format, template, ...)
	if ok and type(text) == "string" then
		return text
	end
	return ""
end

-- 판정 함수가 설정 오류로 error 를 던져도 화면 전체가 멈추지 않게 한다: 그 값은 없는 것으로 보고 그 줄만 숨긴다(전수 시험이 빠진 줄을 잡는다).
local function try(fn: any, ...: any): any
	local ok, value = pcall(fn, ...)
	if ok then
		return value
	end
	return nil
end

-- studs → m (1 stud = Config.Game.MetersPerStud)
function ItemDetail.meters(env: Env, studs: number): number
	return studs * env.Config.Game.MetersPerStud
end

-- studs/초 → km/h (m/초 × 3600 ÷ 1000)
function ItemDetail.kmh(env: Env, studsPerSecond: number): number
	local units = env.Config.ItemDetail.Units
	return ItemDetail.meters(env, studsPerSecond) * units.SecondsPerHour / units.MetersPerKilometer
end

local function stringsOf(env: Env): any
	return env.Config.Strings.ItemDetail
end

local function countText(env: Env, value: number): string
	return formatNumber(env, value, env.Config.ItemDetail.Format.CountDecimals)
end

local function meterText(env: Env, studs: number): string
	return formatNumber(env, ItemDetail.meters(env, studs), env.Config.ItemDetail.Format.DistanceDecimals)
end

local function secondsText(env: Env, seconds: number): string
	return formatNumber(env, seconds, env.Config.ItemDetail.Format.SecondsDecimals)
end

local function percentText(env: Env, fraction: number): string
	local format = env.Config.ItemDetail.Format
	return formatNumber(env, fraction * env.Config.ItemDetail.Units.PercentFactor, format.PercentDecimals)
end

----------------------------------------------------------------------
-- 줄 모으기
----------------------------------------------------------------------

type Spec = {
	Section: string,
	Key: string,
	Label: string,
	Value: string,
	Number: number?,
	Raw: number?,
	Unit: string?,
	Source: string,
	Derived: boolean?,
	Group: string?,
	WeaponId: string?,
}

type Context = {
	Env: Env,
	Id: string,
	Kind: string,
	Name: string,
	Lines: { Line },
	Item: any, -- 카탈로그 항목(없으면 nil)
	Info: any, -- 차량 레지스트리 항목(없으면 nil)
	Base: string?, -- 장비의 기본 ID(EquipmentBase)
}

local function add(ctx: Context, spec: Spec)
	local line: Line = {
		Section = spec.Section,
		Key = spec.Key,
		Label = spec.Label,
		Value = spec.Value,
		Number = spec.Number,
		Raw = spec.Raw,
		Unit = spec.Unit,
		Source = spec.Source,
		Derived = spec.Derived,
		Group = spec.Group,
		WeaponId = spec.WeaponId,
	}
	table.insert(ctx.Lines, line)
end

local function label(ctx: Context, key: string): string
	local text = stringsOf(ctx.Env).Labels[key]
	return if type(text) == "string" then text else ""
end

-- 값 하나(체력처럼 단위 없는 숫자). 값이 없거나 0 이하이면 줄을 만들지 않는다.
local function addCount(
	ctx: Context,
	section: string,
	key: string,
	labelKey: string,
	value: any,
	source: string,
	derived: boolean?
)
	if not isPositive(value) then
		return
	end
	add(ctx, {
		Section = section,
		Key = key,
		Label = label(ctx, labelKey),
		Value = countText(ctx.Env, value),
		Number = value,
		Raw = value,
		Source = source,
		Derived = derived,
	})
end

-- 속도 줄. D-383: 종류(speedClass)를 알면 게임 속도(studs/초)를 그 종류의 비율로 되돌린 km/h 로 보인다(Logic/Speed.toKmh) — 실제 최고 속도가 있는 기종은 그 값과 같다.
-- 실제 값이 아니라 환산이면(realKmh == nil) 라벨에 "(환산)"을 붙인 키(labelKey .. "Est")를 쓴다. 종류를 모르면 예전처럼 studs/초 → m/초 → km/h 로 보인다.
-- D-404: realKmh = 그 기종의 실제 최고 속도 칸 값(없으면 nil). 속도 하한(Config.Speed.FloorRatio)에 걸린 기종도 상점 상세는 하한과 무관하게 실제 값을 보인다(Logic/Speed.displayKmh).
-- derived = Raw 가 Source 필드 그대로가 아니라 규칙 함수로 계산한 값. Raw 는 언제나 Config 단위(studs/초)다.
local function addSpeed(
	ctx: Context,
	key: string,
	labelKey: string,
	studsPerSecond: any,
	source: string,
	derived: boolean?,
	speedClass: string?,
	realKmh: number?
)
	if not isPositive(studsPerSecond) then
		return
	end
	local env = ctx.Env
	local strings = stringsOf(env)
	local converted: number? = nil
	if speedClass ~= nil then
		converted = env.Rules.Speed.displayKmh(env.Config.Speed, speedClass, studsPerSecond, realKmh)
	end
	local kmh: number = if converted ~= nil then converted else ItemDetail.kmh(env, studsPerSecond)
	add(ctx, {
		Section = "Speed",
		Key = key,
		Label = label(ctx, if converted ~= nil and realKmh == nil then labelKey .. "Est" else labelKey),
		Value = safeFormat(
			strings.Values.WithUnit,
			formatNumber(env, kmh, env.Config.ItemDetail.Format.SpeedDecimals),
			strings.Units.Kmh
		),
		Number = kmh,
		Raw = studsPerSecond,
		Unit = strings.Units.Kmh,
		Source = source,
		Derived = derived,
	})
end

----------------------------------------------------------------------
-- 무장
----------------------------------------------------------------------

-- 무장 한 개의 이름·사거리·1발 피해·탑재량·좌석 줄. 값이 없는 줄은 만들지 않는다. cfg = 무기 설정, spec = 서버가 투사체를 만드는 함수가 돌려준 표(사거리·피해)
type WeaponFacts = {
	Id: string,
	Name: string,
	Range: number?, -- studs
	RangeSource: string,
	RangeDerived: boolean?,
	Damage: number?,
	DamageSource: string,
	DamageLabel: string?, -- 피해 줄 라벨 키(기본 WeaponDamage. 괴수 근접 공격은 MeleeDamage)
	DamageDerived: boolean?,
	Pellets: number?,
	Magazine: number?,
	Reserve: number?,
	AmmoSource: string,
	Seats: { string },
}

local function addWeapon(ctx: Context, facts: WeaponFacts)
	local env = ctx.Env
	local strings = stringsOf(env)
	local values = strings.Values
	local group = facts.Name
	if group == "" then
		return
	end
	local function weaponLine(key: string, labelKey: string, value: string, source: string, extra: any?)
		local line: Spec = {
			Section = "Weapons",
			Key = key,
			Label = label(ctx, labelKey),
			Value = value,
			Source = source,
			Group = group,
			WeaponId = facts.Id,
		}
		if extra ~= nil then
			line.Number = extra.Number
			line.Raw = extra.Raw
			line.Unit = extra.Unit
			line.Derived = extra.Derived
		end
		add(ctx, line)
	end
	local range = facts.Range
	if range ~= nil and isPositive(range) then
		weaponLine(
			"Weapon.Range",
			"WeaponRange",
			safeFormat(values.WithUnit, meterText(env, range), strings.Units.Meter),
			facts.RangeSource,
			{
				Number = ItemDetail.meters(env, range),
				Raw = range,
				Unit = strings.Units.Meter,
				Derived = facts.RangeDerived,
			}
		)
	end
	local damage = facts.Damage
	if damage ~= nil and isPositive(damage) then
		local pellets = facts.Pellets
		local text = countText(env, damage)
		if pellets ~= nil and pellets > 1 then
			text = safeFormat(values.Pellets, countText(env, damage * pellets), countText(env, pellets), text)
		end
		weaponLine(
			"Weapon.Damage",
			facts.DamageLabel or "WeaponDamage",
			text,
			facts.DamageSource,
			{ Number = damage, Raw = damage, Derived = facts.DamageDerived }
		)
	end
	local magazine, reserve = facts.Magazine, facts.Reserve
	if magazine ~= nil and isPositive(magazine) then
		local carried = magazine + (if reserve ~= nil and isFinite(reserve) then reserve else 0)
		weaponLine(
			"Weapon.Ammo",
			"WeaponAmmo",
			safeFormat(
				values.Ammo,
				countText(env, carried),
				countText(env, magazine),
				countText(env, carried - magazine)
			),
			facts.AmmoSource,
			{ Number = carried, Raw = carried, Derived = true }
		)
	end
	if #facts.Seats > 0 then
		weaponLine(
			"Weapon.Seat",
			"WeaponSeat",
			table.concat(facts.Seats, values.ListSeparator),
			"Config.Projectile.Vehicle.DriverOnly"
		)
	end
end

-- 이 무장을 쏠 수 있는 좌석 이름 목록(서버 판정 VehicleWeapon.checkOperator 와 같은 함수)
local function seatNamesFor(env: Env, weaponId: string): { string }
	local settings = env.Config.ItemDetail
	local vehicleStrings = env.Config.Strings.Vehicle
	local names: { string } = {}
	for _, role in settings.SeatRoleOrder do
		local code = env.Rules.VehicleWeapon.checkOperator({
			SeatRole = role,
			VehicleAlive = true,
			WeaponId = weaponId,
			DriverOnly = env.Config.Projectile.Vehicle.DriverOnly,
		})
		if code == env.Rules.VehicleWeapon.Code.Ok then
			local text = vehicleStrings[settings.SeatRoleText[role]]
			if type(text) == "string" then
				table.insert(names, text)
			end
		end
	end
	return names
end

-- 차량 무기 한 개의 사실(서버가 같은 값을 읽는 함수로)
local function vehicleWeaponFacts(env: Env, weaponId: string): WeaponFacts?
	local cfg = env.Config.VehicleWeapons[weaponId]
	if type(cfg) ~= "table" then
		return nil
	end
	local spec = try(env.Rules.VehicleWeapon.projectileSpec, cfg, ORIGIN, FORWARD)
	if spec == nil then
		return nil
	end
	local slot = try(env.Rules.WeaponRules.newSlot, cfg, weaponId, 0)
	local name = env.Config.Strings.VehicleWeapon.Names[weaponId]
	return {
		Id = weaponId,
		Name = if type(name) == "string" then name else weaponId,
		Range = spec.MaxRange,
		RangeSource = "Config.VehicleWeapons." .. weaponId .. ".Projectile.MaxRange",
		Damage = spec.Explosion.Damage,
		DamageSource = "Config.VehicleWeapons." .. weaponId .. ".Projectile.ExplosionDamage",
		Magazine = if slot ~= nil then slot.Mag else nil,
		Reserve = if slot ~= nil then slot.Reserve else nil,
		AmmoSource = "Config.VehicleWeapons." .. weaponId .. ".MagazineSize",
		Seats = seatNamesFor(env, weaponId),
	}
end

----------------------------------------------------------------------
-- 기능 표(기능 ID → 데이터를 보고 참/거짓을 정하는 함수). 손으로 항목별 기능을 적지 않는다.
-- Test(ctx) 는 해당 없으면 nil, 해당하면 { { Args = { 글자 … }, Source = "출처", Raw = 숫자? } … }(보통 한 개, 무기마다 하나씩 나오는 기능은 여러 개)를 돌려준다.
-- 문구(라벨·값 틀)는 Config.Strings.ItemDetail.Features[Id]. 새 기능은 여기와 그 문구만 더하면 된다.
----------------------------------------------------------------------

type FeatureResult = { Args: { string }, Source: string, Raw: number? }

-- 차량의 무장 목록(서버가 슬롯을 만드는 같은 함수: VehicleWeapon.weaponsOfMounted)
local function vehicleWeapons(ctx: Context): { any }
	if ctx.Info == nil then
		return {}
	end
	return ctx.Env.Rules.VehicleWeapon.weaponsOfMounted(ctx.Env.Data.Vehicles, ctx.Id, nil)
end

-- 무장마다 한 결과를 만드는 도우미. build(weaponCfg, weaponName, weaponId) 가 nil 이면 그 무장은 건너뛴다.
local function perWeapon(
	ctx: Context,
	weaponIds: { string },
	build: (any, string, string) -> FeatureResult?
): { FeatureResult }?
	local results: { FeatureResult } = {}
	local names = ctx.Env.Config.Strings.VehicleWeapon.Names
	for _, weaponId in weaponIds do
		local cfg = ctx.Env.Config.VehicleWeapons[weaponId]
		if type(cfg) == "table" then
			local name = names[weaponId]
			local result = build(cfg, if type(name) == "string" then name else weaponId, weaponId)
			if result ~= nil then
				table.insert(results, result)
			end
		end
	end
	if #results == 0 then
		return nil
	end
	return results
end

local function weaponIdsOf(ctx: Context): { string }
	local ids: { string } = {}
	for _, slot in vehicleWeapons(ctx) do
		table.insert(ids, slot.WeaponId)
	end
	return ids
end

-- 승객석 수: 서버가 좌석을 만드는 규칙(VehicleBody.setupSeats)과 같다 — 운전석이 1번, 그 뒤 승객석은 SeatCapacity 를 넘으면 쓰지 않는다
local function passengerCount(ctx: Context): number
	local env = ctx.Env
	local rules = env.Rules.VehicleRules
	local capacity = nil
	local stats = env.Config.Vehicle.Stats[ctx.Id]
	if type(stats) == "table" then
		capacity = stats.SeatCapacity
	end
	local count = 0
	for index, name in rules.seatNames(env.Data.Vehicles, ctx.Id) do
		local role = rules.seatRole(env.Data.Vehicles, ctx.Id, name)
		if role ~= nil and role ~= env.Config.ItemDetail.DriverRole and (capacity == nil or index <= capacity) then
			count += 1
		end
	end
	return count
end

ItemDetail.Features = {
	-- ■ 차량
	{
		Id = "Passengers",
		Kind = "Vehicle",
		Test = function(ctx: Context): { FeatureResult }?
			local count = passengerCount(ctx)
			if count <= 0 then
				return nil
			end
			return {
				{
					Args = { countText(ctx.Env, count) },
					Source = "Data.Vehicles.Info." .. ctx.Id .. ".Seats.Passengers",
					Raw = count,
				},
			}
		end,
	},
	{
		Id = "Flare",
		Kind = "Vehicle",
		Test = function(ctx: Context): { FeatureResult }?
			local count = ctx.Env.Rules.Flare.countFor(ctx.Env.Config.Flare, ctx.Id, ctx.Base)
			if count == nil or count <= 0 then
				return nil
			end
			return {
				{
					Args = { countText(ctx.Env, count) },
					Source = "Config.Flare.Counts." .. (ctx.Base or ctx.Id),
					Raw = count,
				},
			}
		end,
	},
	{
		Id = "Radar",
		Kind = "Vehicle",
		Test = function(ctx: Context): { FeatureResult }?
			local info = ctx.Info
			local kind = if info ~= nil then info.Radar else nil
			if kind == nil then
				return nil
			end
			-- 서버 RadarService 와 같은 식: 종류별 반경 × (장비 단계가 있으면) Config.Equipment.RadarRange[단계]
			local radius = ctx.Env.Config.Radar.Radius[kind]
			if not isPositive(radius) then
				return nil
			end
			local tier = if info ~= nil then info.EquipmentTier else nil
			local equipment = ctx.Env.Config.Equipment
			if tier ~= nil and type(equipment) == "table" and type(equipment.RadarRange) == "table" then
				radius *= equipment.RadarRange[tier]
			end
			return {
				{
					Args = { meterText(ctx.Env, radius) },
					Source = "Config.Radar.Radius." .. kind,
					Raw = radius,
				},
			}
		end,
	},
	{
		Id = "DeckSummon",
		Kind = "Vehicle",
		Test = function(ctx: Context): { FeatureResult }?
			local deck = if ctx.Info ~= nil then ctx.Info.Deck else nil
			if type(deck) ~= "table" or type(deck.Pads) ~= "table" or #deck.Pads == 0 then
				return nil
			end
			return {
				{
					Args = { countText(ctx.Env, #deck.Pads) },
					Source = "Data.Vehicles.Info." .. ctx.Id .. ".Deck.Pads",
					Raw = #deck.Pads,
				},
			}
		end,
	},
	{
		Id = "DeckSpawn",
		Kind = "Vehicle",
		Test = function(ctx: Context): { FeatureResult }?
			local deck = if ctx.Info ~= nil then ctx.Info.Deck else nil
			if type(deck) ~= "table" or type(deck.Spawns) ~= "table" or #deck.Spawns == 0 then
				return nil
			end
			return {
				{
					Args = { countText(ctx.Env, #deck.Spawns) },
					Source = "Data.Vehicles.Info." .. ctx.Id .. ".Deck.Spawns",
					Raw = #deck.Spawns,
				},
			}
		end,
	},
	{
		Id = "CarrierRepair",
		Kind = "Vehicle",
		Test = function(ctx: Context): { FeatureResult }?
			-- 서버는 갑판이 있는 함선(항모)만 수리 틱을 돌린다(VehicleService: record.CarrierId ~= nil ⇔ Info.Deck ~= nil)
			if ctx.Info == nil or ctx.Info.Deck == nil then
				return nil
			end
			local repair = ctx.Env.Config.Carrier.Repair
			if
				not isPositive(repair.Radius)
				or not isPositive(repair.AmountRatio)
				or not isPositive(repair.Interval)
			then
				return nil
			end
			return {
				{
					Args = {
						meterText(ctx.Env, repair.Radius),
						secondsText(ctx.Env, repair.Interval),
						percentText(ctx.Env, repair.AmountRatio),
					},
					Source = "Config.Carrier.Repair.Radius",
					Raw = repair.Radius,
				},
			}
		end,
	},
	{
		Id = "GunReticle",
		Kind = "Vehicle",
		Test = function(ctx: Context): { FeatureResult }?
			if not ctx.Env.Rules.GunReticle.supports(ctx.Env.Config.GunReticle, ctx.Id, ctx.Base) then
				return nil
			end
			return { { Args = {}, Source = "Config.GunReticle.Bases." .. (ctx.Base or ctx.Id) } }
		end,
	},
	{
		Id = "CoordinateFire",
		Kind = "Vehicle",
		Test = function(ctx: Context): { FeatureResult }?
			-- 서버 VehicleWeaponService: 좌표 사격(Coordinate) 요청은 무기에 Targeting 표가 있어야 받고, 목표는 Targeting.Range 안이어야 한다
			return perWeapon(ctx, weaponIdsOf(ctx), function(cfg, name, weaponId)
				local targeting = cfg.Targeting
				if type(targeting) ~= "table" or not isPositive(targeting.Range) then
					return nil
				end
				return {
					Args = { name, meterText(ctx.Env, targeting.Range) },
					Source = "Config.VehicleWeapons." .. weaponId .. ".Targeting.Range",
					Raw = targeting.Range,
				}
			end)
		end,
	},
	{
		Id = "GuidedLock",
		Kind = "Vehicle",
		Test = function(ctx: Context): { FeatureResult }?
			-- 서버 VehicleWeaponService: 레이더 락온(Radar) 유도 사격은 Targeting.TurnRate 가 있는 무기만 받는다(목표 = RadarService 가 잠근 괴수)
			return perWeapon(ctx, weaponIdsOf(ctx), function(cfg, name, weaponId)
				local targeting = cfg.Targeting
				if type(targeting) ~= "table" or not isPositive(targeting.TurnRate) then
					return nil
				end
				return {
					Args = { name },
					Source = "Config.VehicleWeapons." .. weaponId .. ".Targeting.TurnRate",
					Raw = targeting.TurnRate,
				}
			end)
		end,
	},
	-- ■ 괴수
	{
		Id = "Flight",
		Kind = "Monster",
		Test = function(ctx: Context): { FeatureResult }?
			local item = ctx.Item
			local info = if item ~= nil then ctx.Env.Data.Habitats.Info[item.Habitat] else nil
			if info == nil or info.CanFly ~= true or ctx.Env.Config.Monster.Flight.Enabled ~= true then
				return nil
			end
			return { { Args = {}, Source = "Data.Habitats.Info." .. tostring(ctx.Item.Habitat) .. ".CanFly" } }
		end,
	},
	{
		Id = "WaterBound",
		Kind = "Monster",
		Test = function(ctx: Context): { FeatureResult }?
			local item = ctx.Item
			local info = if item ~= nil then ctx.Env.Data.Habitats.Info[item.Habitat] else nil
			if info == nil or info.WaterDependent ~= true then
				return nil
			end
			local rules = ctx.Env.Config.Monster.Environment[item.Habitat]
			if type(rules) ~= "table" or not isPositive(rules.DrainInterval) or not isPositive(rules.DrainFraction) then
				return nil
			end
			return {
				{
					Args = { secondsText(ctx.Env, rules.DrainInterval), percentText(ctx.Env, rules.DrainFraction) },
					Source = "Config.Monster.Environment." .. item.Habitat .. ".DrainFraction",
					Raw = rules.DrainFraction,
				},
			}
		end,
	},
	{
		Id = "Ability",
		Kind = "Monster",
		Test = function(ctx: Context): { FeatureResult }?
			local design = ctx.Env.Data.KaijuDesign[ctx.Id]
			local ability = if type(design) == "table" then design.Ability else nil
			local settings = if ability ~= nil then ctx.Env.Config.KaijuAbilities[ability] else nil
			if type(settings) ~= "table" or not isPositive(settings.Cooldown) then
				return nil
			end
			local names = ctx.Env.Config.Strings.Items[ctx.Id]
			return {
				{
					Args = {
						if type(names) == "table" and type(names.Desc) == "string" then names.Desc else ability,
						secondsText(ctx.Env, settings.Cooldown),
					},
					Source = "Config.KaijuAbilities." .. ability .. ".Cooldown",
					Raw = settings.Cooldown,
				},
			}
		end,
	},
	-- ■ 휴대 무기
	{
		Id = "FireMode",
		Kind = "Weapon",
		Test = function(ctx: Context): { FeatureResult }?
			local cfg = ctx.Env.Config.Weapons[ctx.Id]
			local mode = if type(cfg) == "table" then cfg.FireMode else nil
			local text = if mode ~= nil then stringsOf(ctx.Env).FireModes[mode] else nil
			if type(text) ~= "string" then
				return nil
			end
			return { { Args = { text }, Source = "Config.Weapons." .. ctx.Id .. ".FireMode" } }
		end,
	},
	-- ■ 도구(망원경)
	{
		Id = "Zoom",
		Kind = "Tool",
		Test = function(ctx: Context): { FeatureResult }?
			local binoculars = ctx.Env.Config.Radar.Binoculars
			if type(binoculars) ~= "table" or not isPositive(binoculars.MaxZoom) then
				return nil
			end
			return {
				{
					Args = { countText(ctx.Env, binoculars.MaxZoom) },
					Source = "Config.Radar.Binoculars.MaxZoom",
					Raw = binoculars.MaxZoom,
				},
			}
		end,
	},
	{
		Id = "CoordinateShare",
		Kind = "Tool",
		Test = function(ctx: Context): { FeatureResult }?
			local binoculars = ctx.Env.Config.Radar.Binoculars
			if type(binoculars) ~= "table" or type(binoculars.SendKey) ~= "string" then
				return nil
			end
			return { { Args = {}, Source = "Config.Radar.Binoculars.SendKey" } }
		end,
	},
	-- ■ 개조 부품(서버 ModRules.effects 가 읽는 같은 효과)
	{
		Id = "Camo",
		Kind = "Mod",
		Test = function(ctx: Context): { FeatureResult }?
			local effects = ctx.Env.Rules.ModRules.effects(ctx.Env.Config.Mod, ctx.Env.Data.Mods, { ctx.Id }, nil)
			if effects.Camo ~= true then
				return nil
			end
			return { { Args = {}, Source = "Data.Mods.Info." .. ctx.Id .. ".Effect" } }
		end,
	},
	{
		Id = "WeaponMount",
		Kind = "Mod",
		Test = function(ctx: Context): { FeatureResult }?
			local info = ctx.Env.Data.Mods.Info[ctx.Id]
			if type(info) ~= "table" or info.Effect ~= "WeaponMount" then
				return nil
			end
			local names: { string } = {}
			for itemId in ctx.Env.Config.Mod.WeaponMount.Allowed do
				local item = ctx.Env.Config.Strings.Items[itemId]
				table.insert(names, if type(item) == "table" and type(item.Name) == "string" then item.Name else itemId)
			end
			table.sort(names)
			if #names == 0 then
				return nil
			end
			return {
				{
					Args = { table.concat(names, stringsOf(ctx.Env).Values.ListSeparator) },
					Source = "Config.Mod.WeaponMount.Allowed",
				},
			}
		end,
	},
}

local function addFeatures(ctx: Context)
	local env = ctx.Env
	local strings = stringsOf(env)
	for _, feature in ItemDetail.Features do
		if feature.Kind == ctx.Kind then
			local results = feature.Test(ctx)
			local text = strings.Features[feature.Id]
			if results ~= nil and type(text) == "table" then
				for index, result in results do
					add(ctx, {
						Section = "Features",
						Key = "Feature." .. feature.Id .. (if index > 1 then "." .. tostring(index) else ""),
						Label = text.Label,
						Value = safeFormat(text.Value, table.unpack(result.Args)),
						Number = result.Raw,
						Raw = result.Raw,
						Source = result.Source,
						Derived = true, -- 기능 줄의 숫자는 판정 함수(개수·반경·사거리 …)가 준 값이라 출처 필드 그대로가 아닐 수 있다
					})
				end
			end
		end
	end
end

----------------------------------------------------------------------
-- 종류별 상세
----------------------------------------------------------------------

local function buildVehicle(ctx: Context)
	local env = ctx.Env
	local info = ctx.Info
	if info == nil then
		return
	end
	local id = ctx.Id
	local config = env.Config
	local rules = env.Rules

	-- 체력: 서버 VehicleService 가 읽는 VehicleRules.maxHealth
	addCount(
		ctx,
		"Basic",
		"Health",
		"Health",
		rules.VehicleRules.maxHealth(config.Vehicle, id),
		"Config.Vehicle.Stats." .. id .. ".MaxHealth"
	)

	-- 최대 이동 속도(km/h). D-383: 종류(제트기·프로펠러기·헬기·궤도·바퀴·함선)의 비율로 되돌린 값, 실제 최고 속도(SpeedKmh)가 있는 기종은 그 값이다.
	local speedClass = rules.Speed.classOf(config.Speed, id, info.Group)
	local realSpeed: number? = if rules.Speed.validKmh(info.SpeedKmh) then info.SpeedKmh else nil
	if info.Class == CLASS_GROUND then
		local drive = rules.VehicleRules.driveStats(config.Vehicle, id)
		if drive ~= nil then
			addSpeed(
				ctx,
				"MaxSpeed",
				"MaxSpeed",
				try(rules.VehicleDrive.topSpeed, drive, nil),
				"Config.Vehicle.Stats." .. id .. ".Drive.MaxSpeed",
				nil,
				speedClass,
				realSpeed
			)
		end
	elseif info.Class == CLASS_SHIP then
		local stats = config.Ship.Stats[id]
		if stats ~= nil then
			addSpeed(
				ctx,
				"MaxSpeed",
				"MaxSpeed",
				try(rules.ShipDrive.maxSpeed, stats, nil),
				"Config.Ship.Stats." .. id .. ".MaxSpeed",
				nil,
				speedClass,
				realSpeed
			)
		end
	elseif info.Class == CLASS_AIR then
		local stats = config.Aircraft.Stats[id]
		if stats ~= nil then
			local speed = stats.MaxSpeed
			if info.FlightModel == MODEL_FIXED_WING then
				-- 고정익: 서버 속도 점검의 기준 AircraftDrive.maxSpeed3D 가 MaxSpeed 와 같다. 회전익은 수평 최고 속도 MaxSpeed(수직 속도는 따로)
				speed = try(rules.AircraftDrive.maxSpeed3D, info.FlightModel, stats, nil)
			end
			addSpeed(
				ctx,
				"MaxSpeed",
				"MaxSpeed",
				speed,
				"Config.Aircraft.Stats." .. id .. ".MaxSpeed",
				nil,
				speedClass,
				realSpeed
			)
			-- 최소 비행 속도: 고정익만(공중에서 이 아래로 내려가지 않는다). 헬기는 해당 없음
			if info.FlightModel == MODEL_FIXED_WING then
				addSpeed(
					ctx,
					"MinFlightSpeed",
					"MinFlightSpeed",
					stats.MinFlightSpeed,
					"Config.Aircraft.Stats." .. id .. ".MinFlightSpeed",
					nil,
					speedClass,
					realSpeed
				)
			end
		end
	end

	-- 무장(서버가 슬롯을 만드는 같은 목록)
	for _, slot in vehicleWeapons(ctx) do
		local facts = vehicleWeaponFacts(env, slot.WeaponId)
		if facts ~= nil then
			addWeapon(ctx, facts)
		end
	end
end

local function buildWeapon(ctx: Context)
	local env = ctx.Env
	local id = ctx.Id
	local cfg = env.Config.Weapons[id]
	if type(cfg) ~= "table" then
		return
	end
	local slot = try(env.Rules.WeaponRules.newSlot, cfg, id, 0)
	local range = try(env.Rules.Ballistics.effectiveRange, cfg, env.Config.Combat)
	addWeapon(ctx, {
		Id = id,
		Name = ctx.Name,
		Range = range,
		RangeSource = "Config.Weapons." .. id .. ".Range",
		RangeDerived = range ~= nil and range ~= cfg.Range,
		Damage = cfg.Damage,
		DamageSource = "Config.Weapons." .. id .. ".Damage",
		Pellets = cfg.Pellets,
		Magazine = if slot ~= nil then slot.Mag else nil,
		Reserve = if slot ~= nil then slot.Reserve else nil,
		AmmoSource = "Config.Weapons." .. id .. ".MagazineSize",
		Seats = {},
	})
end

-- 개조 효과 줄: 배율 → 증감 퍼센트(서버 ModRules.effects 가 읽는 같은 값)
local function buildMod(ctx: Context)
	local env = ctx.Env
	local strings = stringsOf(env)
	local effects = env.Rules.ModRules.effects(env.Config.Mod, env.Data.Mods, { ctx.Id }, nil)
	local function scaleLine(key: string, labelKey: string, scale: any, source: string)
		if not isFinite(scale) or scale == 1 then
			return
		end
		local change = scale - 1
		local text = if change > 0
			then safeFormat(strings.Values.PercentUp, percentText(env, change))
			else safeFormat(strings.Values.PercentDown, percentText(env, -change))
		add(ctx, {
			Section = "Effects",
			Key = key,
			Label = label(ctx, labelKey),
			Value = text,
			Number = change * env.Config.ItemDetail.Units.PercentFactor,
			Raw = scale,
			Source = source,
		})
	end
	scaleLine("Effect.Health", "EffectHealth", effects.HealthScale, "Config.Mod.Effects.HealthScale")
	scaleLine("Effect.Speed", "EffectSpeed", effects.SpeedScale, "Config.Mod.Effects.SpeedScale")
	scaleLine("Effect.Detection", "EffectDetection", effects.DetectionScale, "Config.Mod.Effects.DetectionScale")

	-- 무기 거치: 거치할 수 있는 무기마다 사거리·피해·탑재량·좌석(운전석에서 쏜다)
	local info = env.Data.Mods.Info[ctx.Id]
	if type(info) == "table" and info.Effect == "WeaponMount" then
		-- 거치 무기 순서 = 휴대 무기 레지스트리 순서(권총 → 기관단총 → 산탄총 → 소총)
		local allowed = env.Config.Mod.WeaponMount.Allowed
		for _, itemId in env.Data.Weapons.List do
			local weaponId = allowed[itemId]
			local facts = if weaponId ~= nil then vehicleWeaponFacts(env, weaponId) else nil
			if facts ~= nil then
				addWeapon(ctx, facts)
			end
		end
	end
end

-- 괴수: 계열·서식지·단계로 체력·속도·근접 공격을 계산한다(서버 MonsterService.computeStats 와 같은 함수·같은 환경 배율, 업그레이드 0)
local function buildMonster(ctx: Context)
	local env = ctx.Env
	local item = ctx.Item
	if item == nil then
		return
	end
	local rules = env.Rules
	local monster = env.Config.Monster
	local habitats = env.Data.Habitats
	local habitatInfo = habitats.Info[item.Habitat]
	if habitatInfo == nil then
		return
	end
	local function statsIn(environment: string): any
		return try(rules.MonsterStats.compute, { Config = monster, Upgrades = env.Config.Shop.Upgrades }, {
			Family = item.Family,
			Habitat = item.Habitat,
			Tier = item.Tier,
			EnvMultiplier = rules.Habitat.environmentMultiplier(monster, item.Habitat, environment),
		})
	end
	-- 서식지가 물에 의존하면 물·육지 두 환경이 있고, 아니면 중립 하나다(Habitat.environment 가 서버와 같은 판정)
	local homeEnv = rules.Habitat.environment(habitats, item.Habitat, true, true)
	local offEnv = rules.Habitat.environment(habitats, item.Habitat, true, false)
	local home, off = statsIn(homeEnv), statsIn(offEnv)
	if home == nil or off == nil then
		return
	end
	local envs = rules.Habitat.Env
	local healthKeys = { [envs.Neutral] = "Health", [envs.Water] = "HealthWater", [envs.Land] = "HealthLand" }
	local familyPath = "Config.Monster.Family." .. item.Family .. ".MaxHealth"
	if homeEnv == offEnv or home.MaxHealth == off.MaxHealth then
		addCount(ctx, "Basic", "Health", "Health", home.MaxHealth, familyPath, true)
	else
		for _, each in { { Env = homeEnv, Stats = home }, { Env = offEnv, Stats = off } } do
			local key = healthKeys[each.Env]
			addCount(ctx, "Basic", key, key, each.Stats.MaxHealth, familyPath, true)
		end
	end

	-- 속도: 지상(걷기) · 물 · 공중
	local flight = monster.Flight
	local canFly = habitatInfo.CanFly == true
	local walkPath = "Config.Monster.Family." .. item.Family .. ".WalkSpeed"
	local ground = rules.Flight.groundWalkSpeed(flight, canFly, off.WalkSpeed)
	-- D-383: 괴수는 실제 속도가 없다. 지상(궤도 차량) 비율의 역수로 환산해 전차와 같은 km/h 로 비교한다(Config.Speed.MonsterClass).
	local monsterClass: string? = env.Config.Speed.MonsterClass
	addSpeed(ctx, "Speed.Ground", SPEED_KEYS.Ground, ground, walkPath, true, monsterClass)
	if homeEnv ~= offEnv then
		addSpeed(
			ctx,
			"Speed.Water",
			SPEED_KEYS.Water,
			rules.Flight.groundWalkSpeed(flight, canFly, home.WalkSpeed),
			walkPath,
			true,
			monsterClass
		)
	elseif rules.Wading.appliesTo(monster.Wading, item.Habitat) then
		-- 육지형은 강·호수를 걸어서 건너며 느려진다(서버 Wading.speedFactor)
		addSpeed(
			ctx,
			"Speed.Water",
			SPEED_KEYS.Water,
			ground * rules.Wading.speedFactor(monster.Wading, rules.Wading.State.River),
			"Config.Monster.Wading.RiverSpeed",
			true,
			monsterClass
		)
	end
	if canFly and flight.Enabled == true then
		addSpeed(
			ctx,
			"Speed.Air",
			SPEED_KEYS.Air,
			rules.Flight.limits(flight, off.WalkSpeed).Horizontal,
			"Config.Monster.Flight.MaxSpeed",
			true,
			monsterClass
		)
	end

	-- 근접 공격(괴수의 무장): 사거리 · 1회 피해. 탑재량·좌석은 해당 없음
	addWeapon(ctx, {
		Id = ctx.Id,
		Name = label(ctx, "MeleeName"),
		Range = home.AttackRange,
		RangeSource = "Config.Monster.Melee.Range",
		RangeDerived = true,
		Damage = home.AttackDamage,
		DamageSource = "Config.Monster.Family." .. item.Family .. ".AttackDamage",
		DamageLabel = "MeleeDamage",
		DamageDerived = true,
		Seats = {},
	})
end

----------------------------------------------------------------------
-- 공개 API
----------------------------------------------------------------------

-- 항목 종류를 데이터로 정한다: 카탈로그 Kind → 화면 종류. 카탈로그에 없으면 차량·개조·휴대 무기 레지스트리를 본다.
function ItemDetail.kindOf(env: Env, id: string): string?
	local item = env.Data.Catalog.Items[id]
	if type(item) == "table" and CATALOG_KIND_TO_DETAIL[item.Kind] ~= nil then
		return CATALOG_KIND_TO_DETAIL[item.Kind]
	end
	if env.Data.Vehicles.Info[id] ~= nil then
		return ItemDetail.Kinds.Vehicle
	end
	if env.Data.Mods.Info[id] ~= nil then
		return ItemDetail.Kinds.Mod
	end
	if env.Data.Weapons.Info[id] ~= nil then
		return ItemDetail.Kinds.Weapon
	end
	return nil
end

-- 상세 정보. kind 는 카탈로그 Kind(또는 ItemDetail.Kinds 값)이고 nil 이면 데이터로 정한다. 알 수 없는 항목이면 nil.
function ItemDetail.build(env: Env, kind: string?, id: string): Detail?
	if type(id) ~= "string" then
		return nil
	end
	local detailKind: string? = nil
	if kind ~= nil then
		detailKind = CATALOG_KIND_TO_DETAIL[kind]
	end
	if detailKind == nil then
		detailKind = ItemDetail.kindOf(env, id)
	end
	if detailKind == nil then
		return nil
	end
	local names = env.Config.Strings.Items[id]
	local name = if type(names) == "table" and type(names.Name) == "string" then names.Name else id
	local ctx: Context = {
		Env = env,
		Id = id,
		Kind = detailKind,
		Name = name,
		Lines = {},
		Item = env.Data.Catalog.Items[id],
		Info = env.Data.Vehicles.Info[id],
		Base = nil,
	}
	if ctx.Info ~= nil then
		ctx.Base = ctx.Info.EquipmentBase
	end
	if detailKind == ItemDetail.Kinds.Vehicle then
		if ctx.Info == nil then
			return nil
		end
		buildVehicle(ctx)
	elseif detailKind == ItemDetail.Kinds.Monster then
		if ctx.Item == nil then
			return nil
		end
		buildMonster(ctx)
	elseif detailKind == ItemDetail.Kinds.Weapon then
		buildWeapon(ctx)
	elseif detailKind == ItemDetail.Kinds.Mod then
		if env.Data.Mods.Info[id] == nil then
			return nil
		end
		buildMod(ctx)
	end
	addFeatures(ctx)

	-- 구역 순서대로 정렬(같은 구역 안은 만든 순서 그대로)
	local order: { [string]: number } = {}
	for index, section in env.Config.ItemDetail.SectionOrder do
		order[section] = index
	end
	local indexed: { { Index: number, Line: Line } } = {}
	for index, line in ctx.Lines do
		table.insert(indexed, { Index = index, Line = line })
	end
	table.sort(indexed, function(a, b)
		local sa, sb = order[a.Line.Section] or 0, order[b.Line.Section] or 0
		if sa ~= sb then
			return sa < sb
		end
		return a.Index < b.Index
	end)
	local lines: { Line } = {}
	for _, entry in indexed do
		table.insert(lines, entry.Line)
	end
	return { Kind = detailKind, Id = id, Name = name, Lines = lines }
end

-- 구역 이름(Config.Strings.ItemDetail.Sections)
function ItemDetail.sectionTitle(env: Env, section: string): string
	local text = stringsOf(env).Sections[section]
	return if type(text) == "string" then text else ""
end

-- 사람이 읽는 글자(여러 줄). 시험·보고용 — 화면과 같은 줄 목록을 구역·무장 묶음 순으로 이어 붙인다.
function ItemDetail.toText(env: Env, detail: Detail): string
	local out: { string } = { string.format("%s (%s)", detail.Name, detail.Id) }
	local section: string? = nil
	local group: string? = nil
	for _, line in detail.Lines do
		if line.Section ~= section then
			section = line.Section
			group = nil
			table.insert(out, "[" .. ItemDetail.sectionTitle(env, line.Section) .. "]")
		end
		if line.Group ~= nil and line.Group ~= group then
			group = line.Group
			table.insert(out, "  " .. line.Group)
		end
		table.insert(out, (if line.Group ~= nil then "    " else "  ") .. line.Label .. ": " .. line.Value)
	end
	return table.concat(out, "\n")
end

return ItemDetail
