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
			-- D-404 속도 하한: 궤도 비율 0.8 · 대표 65 km/h · 하한 비율 0.4 → 하한 20.8
			check(
				"종류 하한 = 비율 × 대표 km/h × 하한 비율",
				math.abs((module.floorGame(cfg, "Tracked") or 0) - 20.8) < 1e-9
			)
			check(
				"느린 실제 속도는 하한으로 올라간다",
				math.abs((module.gameSpeed(cfg, "Tracked", 7) or 0) - 20.8) < 1e-9
			)
			check(
				"빠른 실제 속도는 하한과 무관하다",
				math.abs((module.gameSpeed(cfg, "Tracked", 60) or 0) - 48) < 1e-9
			)
			check(
				"하한에 걸리는지",
				module.isFloored(cfg, "Tracked", 7) == true and module.isFloored(cfg, "Tracked", 60) == false
			)
			local floored = module.multiplier(cfg, "Eq_Tank_01", "Tank", 7, 45, 0.5)
			check("배율도 하한 적용 속도 ÷ 기본 속도", math.abs(floored - 20.8 / 45) < 1e-9)
			check(
				"상점 상세 km/h 는 하한과 무관하게 실제 속도",
				math.abs((module.displayKmh(cfg, "Tracked", 20.8, 7) or 0) - 7) < 1e-9
					and math.abs((module.displayKmh(cfg, "Tracked", 48, 60) or 0) - 60) < 1e-9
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
			-- D-404 속도 하한: Renault FT 7 km/h(5.6 → 하한 20.8)·프로펠러 135 km/h(33.75 → 하한 70)는 하한으로 올라가고, 하한 위는 그대로
			local floorConfig = freshConfig()
			module.extendConfig(
				floorConfig,
				withSpeeds({ Eq_Tank_01 = 7, Eq_Bomber_02 = 135, Eq_Tank_04 = 53 }),
				Vehicles
			)
			check(
				"느린 지상 기종은 종류 하한",
				math.abs(floorConfig.Vehicle.Stats.Eq_Tank_01.Drive.MaxSpeed - 20.8) < 1e-9
			)
			check(
				"느린 프로펠러기는 종류 하한",
				math.abs(floorConfig.Aircraft.Stats.Eq_Bomber_02.MaxSpeed - 70) < 1e-9
			)
			check(
				"하한 위 기종은 실제 × 비율 그대로",
				math.abs(floorConfig.Vehicle.Stats.Eq_Tank_04.Drive.MaxSpeed - 53 * 0.8) < 1e-9
			)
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
				{
					"하한을 적용하지 않는다",
					"if floor ~= nil and floor > game then",
					"if false then",
				},
				{
					"하한이 아니라 상한으로 쓴다",
					"if floor ~= nil and floor > game then",
					"if floor ~= nil and floor < game then",
				},
				{
					"하한 계산이 하한 비율을 빼먹는다",
					"return ratio * reference * floorRatio",
					"return ratio * reference",
				},
				{
					"하한에 걸렸는지를 거꾸로 판정한다",
					"return game ~= nil and floor ~= nil and floor > game",
					"return game ~= nil and floor ~= nil and floor < game",
				},
				{
					"상점 상세가 하한에 걸린 기종의 환산 속도를 실제 속도로 되돌리지 않는다",
					"return studsPerSecond * realKmh / game",
					"return studsPerSecond / (Speed.ratio(cfg, class) or 1)",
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
				{ "기본 최고 속도로 나누지 않는다", "return game / baseMax", "return game" },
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
					"return game / baseMax",
					"return fallback",
				},
				{ "하한을 적용하지 않는다", "if floorSpeed > game then", "if false then" },
				{ "하한이 아니라 상한으로 쓴다", "if floorSpeed > game then", "if floorSpeed < game then" },
				{
					"하한 계산이 하한 비율을 빼먹는다",
					"local floorSpeed = ratio * reference * floorRatio",
					"local floorSpeed = ratio * reference",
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
