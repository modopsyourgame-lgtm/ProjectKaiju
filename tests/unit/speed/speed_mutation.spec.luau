--!nonstrict
-- D-383 속도 환산 변이 시험: 핵심 줄을 일부러 망가뜨린 Logic/Speed·Logic/Equipment(speedMultiplier) 사본이 점검 묶음에 "잡히는지" 확인한다(원본은 모두 통과해야 한다).
local Mutate = require("../../support/Mutate")

return function(t)
	local expect = t.expect
	local RealRoster = t.load("shared/Data/EquipmentRoster")
	-- 칸을 모두 비운 명부(진짜 명부는 D-384 이후 채워져 있다)
	local Roster = {}
	for index, entry in RealRoster do
		local copy = table.clone(entry)
		copy.SpeedKmh = nil
		Roster[index] = copy
	end
	local Vehicles = t.load("shared/Data/Vehicles")
	local TableUtil = t.load("shared/Util/TableUtil")
	local SPEED = "src/shared/Logic/Speed.luau"
	local EQUIPMENT = "src/shared/Logic/Equipment.luau"

	-- 섹션 파일 전부를 복사한 확장 전 Config(ItemDetailData 와 같은 읽기)
	local function freshConfig()
		local config = {}
		for _, path in t.listFiles("src/shared/Config", ".luau") do
			local name = string.match(path, "src/shared/Config/([%w_]+)%.luau$")
			if name ~= nil and name ~= "init" then
				config[name] = TableUtil.deepCopy(t.load("shared/Config/" .. name))
			end
		end
		return config
	end

	local function withSpeeds(speeds)
		local roster = table.clone(Roster)
		for index, entry in roster do
			if speeds[entry.Id] ~= nil then
				local copy = table.clone(entry)
				copy.SpeedKmh = speeds[entry.Id]
				roster[index] = copy
			end
		end
		return roster
	end

	local function speedBattery(module)
		local failures = {}
		local function check(name, condition)
			if not condition then
				table.insert(failures, name)
			end
		end
		local ok, err = pcall(function()
			local cfg = t.load("shared/Config/Speed")
			local jet, prop = cfg.Classes.Jet.Ratio, cfg.Classes.Prop.Ratio
			check("toGame = km/h × 비율", math.abs(module.toGame(cfg, "Jet", 100) - 100 * jet) < 1e-9)
			check("toKmh = 게임 속도 ÷ 비율", math.abs(module.toKmh(cfg, "Jet", 100) - 100 / jet) < 1e-9)
			check("왕복", math.abs(module.toKmh(cfg, "Prop", module.toGame(cfg, "Prop", 321)) - 321) < 1e-9)
			check(
				"종류 덮어쓰기가 묶음 기본보다 앞선다",
				module.classOf(cfg, "Eq_Fighter_06", "Fighter") == "Prop"
			)
			check("기본 차량 종류", module.classOf(cfg, "Mil_Tank_T1", nil) == "Tracked")
			check("묶음 기본 종류", module.classOf(cfg, "Eq_Fighter_17", "Fighter") == "Jet")
			check("알 수 없는 종류는 nil", module.classOf(cfg, "Nope", "Nope") == nil)
			check(
				"음수 km/h 는 올바르지 않다",
				module.validKmh(-1) == false and module.toGame(cfg, "Jet", -5) == nil
			)
			check("0 km/h 는 올바르지 않다", module.validKmh(0) == false)
			check("양수 km/h", module.validKmh(5) == true)
			local multiplier, source = module.multiplier(cfg, "Eq_Fighter_06", "Fighter", 700, 220, 0.5)
			check(
				"배율 = km/h × 비율 ÷ 기본 속도",
				math.abs(multiplier - 700 * prop / 220) < 1e-9 and source == "Real"
			)
			local fallback, fallbackSource = module.multiplier(cfg, "Eq_Fighter_06", "Fighter", nil, 220, 0.5)
			check("값이 없으면 단계 배율 그대로", fallback == 0.5 and fallbackSource == "Tier")
			check(
				"가로지르기 = 맵 한 변 ÷ 속도",
				math.abs((module.crossingSeconds(15000, 150) or 0) - 100) < 1e-9
			)
		end)
		if not ok then
			table.insert(failures, "오류: " .. string.sub(tostring(err), 1, 80))
		end
		return failures
	end

	local function equipmentBattery(module)
		local failures = {}
		local function check(name, condition)
			if not condition then
				table.insert(failures, name)
			end
		end
		local ok, err = pcall(function()
			local config = freshConfig()
			module.extendConfig(
				config,
				withSpeeds({
					Eq_Tank_05 = 40,
					Eq_Fighter_06 = 700,
					Eq_Fighter_09 = 1100,
					Eq_Ship_08 = 60,
					Eq_Tank_07 = -5,
					Eq_Tank_08 = 0,
				}),
				Vehicles
			)
			local ratios = config.Speed.Classes
			check(
				"지상 최고 속도 = km/h × 궤도 비율",
				math.abs(config.Vehicle.Stats.Eq_Tank_05.Drive.MaxSpeed - 40 * ratios.Tracked.Ratio) < 1e-9
			)
			check(
				"프로펠러 전투기는 덮어쓴 종류(프로펠러) 비율",
				math.abs(config.Aircraft.Stats.Eq_Fighter_06.MaxSpeed - 700 * ratios.Prop.Ratio) < 1e-9
			)
			check(
				"제트 전투기 최고 속도",
				math.abs(config.Aircraft.Stats.Eq_Fighter_09.MaxSpeed - 1100 * ratios.Jet.Ratio) < 1e-9
			)
			check(
				"함선 최고 속도",
				math.abs(config.Ship.Stats.Eq_Ship_08.MaxSpeed - 60 * ratios.Ship.Ratio) < 1e-9
			)
			local air = config.Aircraft.Stats.Eq_Fighter_09
			local original = config.Aircraft.Stats.Mil_Fighter_T1
			local factor = air.MaxSpeed / original.MaxSpeed
			check(
				"최소 비행 속도가 같은 배율",
				math.abs(air.MinFlightSpeed - original.MinFlightSpeed * factor) < 1e-9
			)
			-- 음수·0 은 올바르지 않은 칸이라 단계 배율(3단계)로 되돌아간다
			local tier3 = config.Vehicle.Stats.Mil_Tank_T1.Drive.MaxSpeed * config.Equipment.Speed[3]
			check("음수 칸은 무시", math.abs(config.Vehicle.Stats.Eq_Tank_07.Drive.MaxSpeed - tier3) < 1e-9)
			check("0 칸은 무시", math.abs(config.Vehicle.Stats.Eq_Tank_08.Drive.MaxSpeed - tier3) < 1e-9)
			-- 값이 없는 기종은 단계 배율 그대로
			local balance = config.Equipment
			local blank = config.Vehicle.Stats.Eq_Tank_06.Drive.MaxSpeed
			check(
				"빈 칸은 단계 배율",
				math.abs(blank - config.Vehicle.Stats.Mil_Tank_T1.Drive.MaxSpeed * balance.Speed[3]) < 1e-9
			)
		end)
		if not ok then
			table.insert(failures, "오류: " .. string.sub(tostring(err), 1, 80))
		end
		return failures
	end

	t.describe("원본은 점검 묶음을 모두 통과한다", function()
		t.test("Logic/Speed", function()
			expect(speedBattery(t.load("shared/Logic/Speed"))).toEqual({})
		end)
		t.test("Logic/Equipment(speedMultiplier)", function()
			expect(equipmentBattery(t.load("shared/Logic/Equipment"))).toEqual({})
		end)
	end)

	t.describe("변이를 잡는다: Logic/Speed", function()
		for _, case in
			{
				{ "toGame 이 곱하지 않고 나눈다", "return kmh * ratio", "return kmh / ratio" },
				{
					"toKmh 가 나누지 않고 곱한다",
					"return studsPerSecond / ratio",
					"return studsPerSecond * ratio",
				},
				{
					"배율이 기본 속도로 나누지 않는다",
					'return game / baseMaxSpeed, "Real"',
					'return game, "Real"',
				},
				{ "값이 없을 때 단계 배율 대신 1", 'return fallback, "Tier"', 'return 1, "Tier"' },
				{
					"종류 덮어쓰기를 무시한다",
					'local found: any = if type(overrides) == "table" then overrides[id] else nil',
					"local found: any = nil",
				},
				{
					"음수 km/h 를 받아들인다",
					'return type(value) == "number" and value == value and value > 0 and value ~= math.huge',
					'return type(value) == "number" and value == value and value ~= math.huge',
				},
				{
					"가로지르기를 거꾸로 계산한다",
					"return mapSize / studsPerSecond",
					"return studsPerSecond / mapSize",
				},
			}
		do
			t.test(case[1], function()
				local module = Mutate.load(SPEED, case[2], case[3])
				expect(#speedBattery(module)).toBeGreaterThan(0)
			end)
		end
	end)

	t.describe("변이를 잡는다: Logic/Equipment.speedMultiplier", function()
		for _, case in
			{
				{ "기본 최고 속도로 나누지 않는다", "return kmh * ratio / baseMax", "return kmh * ratio" },
				{
					"종류 덮어쓰기를 무시한다",
					"speed.ClassOverrides[entry.Id] or speed.BaseClass[entry.Id] or speed.GroupClass[entry.Group]",
					"speed.BaseClass[entry.Id] or speed.GroupClass[entry.Group]",
				},
				{
					"음수·0 km/h 를 받아들인다",
					"or not (kmh > 0 and kmh < math.huge)",
					"or not (kmh < math.huge)",
				},
				{
					"실제 값이 있어도 항상 단계 배율",
					"return kmh * ratio / baseMax",
					"return fallback",
				},
			}
		do
			t.test(case[1], function()
				local module = Mutate.load(EQUIPMENT, case[2], case[3])
				expect(#equipmentBattery(module)).toBeGreaterThan(0)
			end)
		end
	end)
end
