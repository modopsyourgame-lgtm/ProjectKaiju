--!nonstrict
-- D-383 실제 최고 속도 칸(SpeedKmh)과 종류별 비율(Config.Speed) · 순수 환산(Logic/Speed) · 장비 확장 연결(Logic/Equipment) · 속도 보고서(tests/support/SpeedReport) · docs/SPEEDS.md 일치.
-- 사용자 요청(2026-11-21 2단계): 장비 데이터에 실제 최고 속도(km/h) 칸을 두고(문서에 없으면 비우고 목록으로 보고, 값을 지어내지 않는다) 게임 속도 = 실제 속도 × 종류별 비율(Config).
--   같은 종류 안에서는 순서·비율 유지 · 최소 비행 속도 등 최고 속도에 묶인 값이 같이 맞춰짐 · 가로지르는 시간 표 · 괴수는 지상 비율의 역수로 환산.
-- 확인하는 것: 설정 구조(종류·비율·분류가 명부·기본 차량과 모두 맞는다) · 환산 왕복 · 선형(순서·비율 유지) · 종류별 독립 · 빈 칸은 예전 속도 그대로 · 채운 칸은 그 값 × 비율 · 최고 속도에 묶인 값 동반 · 문서 표가 데이터와 같다.
-- 확인하지 못하는 것: 실제 비행 물리(Studio) → PROGRESS.md 의 사용자 직접 확인 목록.
local ItemDetailData = require("../../support/ItemDetailData")
local SpeedReport = require("../../support/SpeedReport")

return function(t)
	local expect = t.expect
	local Speed = t.load("shared/Logic/Speed")
	local Config = t.load("shared/Config/Speed")
	local RealRoster = t.load("shared/Data/EquipmentRoster")
	-- 시험용: 실제 최고 속도 칸(SpeedKmh)을 모두 비운 명부(D-384 이후 진짜 명부는 칸이 채워져 있다 — 값을 채우기 전 규칙·예전 속도 유지 시험용)
	local function stripped(roster)
		local out = {}
		for index, entry in roster do
			local copy = table.clone(entry)
			copy.SpeedKmh = nil
			out[index] = copy
		end
		return out
	end
	local Roster = stripped(RealRoster)
	local base = ItemDetailData.new(t, { Roster = Roster })

	local function entryOf(id)
		for _, entry in Roster do
			if entry.Id == id then
				return entry
			end
		end
		error("명부에 없다: " .. id)
	end

	-- 명부 복사본에서 몇 기종의 실제 최고 속도 칸을 채운다(시험용 값. 실제 데이터가 아니다)
	local function withSpeeds(speeds)
		local roster = table.clone(Roster)
		for index, entry in roster do
			if speeds[entry.Id] ~= nil then
				local copy = table.clone(entry)
				copy.SpeedKmh = speeds[entry.Id]
				roster[index] = copy
			end
		end
		return ItemDetailData.new(t, { Roster = roster })
	end

	local function gameSpeed(data, id)
		local stats = data.Config.Vehicle.Stats[id]
		local air = data.Config.Aircraft.Stats[id]
		local ship = data.Config.Ship.Stats[id]
		if ship ~= nil then
			return ship.MaxSpeed
		elseif air ~= nil then
			return air.MaxSpeed
		end
		return stats.Drive.MaxSpeed
	end

	t.describe("설정 구조(Config.Speed)", function()
		t.test("종류 6개마다 양수 비율·대표 속도가 있고 Order 와 같다", function()
			local seen = {}
			for _, class in Config.Order do
				seen[class] = true
				local entry = Config.Classes[class]
				expect(type(entry.Ratio) == "number" and entry.Ratio > 0).toBe(true)
				expect(type(entry.ReferenceKmh) == "number" and entry.ReferenceKmh > 0).toBe(true)
			end
			for class in Config.Classes do
				expect({ class, seen[class] }).toEqual({ class, true })
			end
			expect(#Config.Order).toBe(6)
		end)

		t.test("묶음·기종·기본 차량·괴수의 종류 이름은 모두 실제 종류다", function()
			for _, tables in { Config.GroupClass, Config.ClassOverrides, Config.BaseClass } do
				for key, class in tables do
					expect({ key, Config.Classes[class] ~= nil }).toEqual({ key, true })
				end
			end
			expect(Config.Classes[Config.MonsterClass] ~= nil).toBe(true)
		end)

		t.test("소총을 뺀 모든 명부 기종과 모든 기본 차량이 종류를 가진다", function()
			for _, entry in Roster do
				if entry.Group ~= "Rifle" then
					expect({ entry.Id, Speed.classOf(Config, entry.Id, entry.Group) ~= nil }).toEqual({ entry.Id, true })
				else
					expect(Speed.classOf(Config, entry.Id, entry.Group)).toBeNil()
				end
			end
			for _, id in t.load("shared/Data/Vehicles").List do
				expect({ id, Speed.classOf(Config, id, nil) ~= nil }).toEqual({ id, true })
			end
		end)

		t.test("종류 덮어쓰기 대상은 모두 명부에 있고 묶음 기본과 다른 값이다", function()
			for id, class in Config.ClassOverrides do
				local entry = entryOf(id)
				expect({ id, Config.GroupClass[entry.Group] ~= class }).toEqual({ id, true })
			end
		end)

		t.test(
			"실제 최고 속도 칸(SpeedKmh)은 비어 있거나 0 보다 큰 수다 — 값은 출처가 있는 82개만 채우고 나머지 7개는 비워 둔다(값을 지어내지 않는다)",
			function()
				local filled = 0
				for _, entry in RealRoster do
					if entry.SpeedKmh ~= nil then
						filled += 1
						expect({ entry.Id, Speed.validKmh(entry.SpeedKmh) }).toEqual({ entry.Id, true })
					end
				end
				expect(filled).toBe(82)
				expect(#SpeedReport.new(t).Blank()).toBe(#SpeedReport.new(t).Rows() - 82)
			end
		)
	end)

	t.describe("Logic/Speed: 환산 규칙", function()
		local cfg = Config

		t.test("classOf: 기종 덮어쓰기 → 기본 차량 → 묶음 순서, 알 수 없으면 nil", function()
			expect(Speed.classOf(cfg, "Eq_Fighter_17", "Fighter")).toBe("Jet")
			expect(Speed.classOf(cfg, "Eq_Fighter_06", "Fighter")).toBe("Prop") -- 덮어쓰기
			expect(Speed.classOf(cfg, "Eq_Apc_04", "Apc")).toBe("Tracked") -- 덮어쓰기
			expect(Speed.classOf(cfg, "Eq_Apc_05", "Apc")).toBe("Wheeled") -- 묶음 기본
			expect(Speed.classOf(cfg, "Mil_Tank_T1", nil)).toBe("Tracked") -- 기본 차량
			expect(Speed.classOf(cfg, "Nope", nil)).toBeNil()
			expect(Speed.classOf(cfg, "Nope", "Nope")).toBeNil()
			expect(Speed.classOf(nil, "Eq_Fighter_17", "Fighter")).toBeNil()
		end)

		t.test("toGame·toKmh 는 서로 역이고 비율만큼 곱하고 나눈다", function()
			for _, class in cfg.Order do
				local ratio = cfg.Classes[class].Ratio
				expect(Speed.toGame(cfg, class, 100)).toBeNear(100 * ratio, 1e-9)
				expect(Speed.toKmh(cfg, class, 100)).toBeNear(100 / ratio, 1e-9)
				expect(Speed.toKmh(cfg, class, Speed.toGame(cfg, class, 123.4))).toBeNear(123.4, 1e-9)
			end
		end)

		t.test("올바르지 않은 입력(0·음수·NaN·무한대·문자·없는 종류)은 nil", function()
			for _, bad in { 0, -5, 0 / 0, math.huge, "100", true } do
				expect(Speed.toGame(cfg, "Jet", bad)).toBeNil()
				expect(Speed.toKmh(cfg, "Jet", bad)).toBeNil()
				expect(Speed.validKmh(bad)).toBe(false)
			end
			expect(Speed.toGame(cfg, "Nope", 100)).toBeNil()
			expect(Speed.toGame(cfg, nil, 100)).toBeNil()
			expect(Speed.ratio(cfg, "Nope")).toBeNil()
			local zero = table.clone(cfg)
			zero.Classes = { Jet = { Ratio = 0 } }
			expect(Speed.toGame(zero, "Jet", 100)).toBeNil()
			expect(Speed.validKmh(1)).toBe(true)
		end)

		t.test(
			"multiplier: 실제 속도가 있으면 (km/h × 비율) ÷ 기본 최고 속도, 없으면 fallback",
			function()
				local multiplier, source = Speed.multiplier(cfg, "Eq_Fighter_17", "Fighter", 2000, 220, 0.5)
				expect(multiplier).toBeNear(2000 * cfg.Classes.Jet.Ratio / 220, 1e-9)
				expect(source).toBe("Real")
				local fallback, fallbackSource = Speed.multiplier(cfg, "Eq_Fighter_17", "Fighter", nil, 220, 0.5)
				expect(fallback).toBe(0.5)
				expect(fallbackSource).toBe("Tier")
				expect((Speed.multiplier(cfg, "Eq_Fighter_17", "Fighter", 2000, 0, 0.5))).toBe(0.5) -- 기본 속도가 올바르지 않으면 fallback
				expect((Speed.multiplier(cfg, "Nope", nil, 2000, 220, 0.5))).toBe(0.5) -- 종류를 모르면 fallback
			end
		)

		t.test("crossingSeconds: 맵 한 변 ÷ 속도", function()
			expect(Speed.crossingSeconds(15000, 150)).toBe(100)
			expect(Speed.crossingSeconds(15000, 0)).toBeNil()
			expect(Speed.crossingSeconds(0, 150)).toBeNil()
		end)
	end)

	t.describe("장비 확장 연결: 값이 있으면 그 값 × 비율, 없으면 예전 속도 그대로", function()
		t.test(
			"칸이 비어 있으면 게임 속도는 D-383 이전과 같다(기본 기체 × 단계 배율)",
			function()
				local balance = base.Config.Equipment
				local fighter = entryOf("Eq_Fighter_09") -- 3단계
				expect(gameSpeed(base, fighter.Id)).toBeNear(
					base.Config.Aircraft.Stats.Mil_Fighter_T1.MaxSpeed * balance.Speed[fighter.Tier],
					1e-9
				)
				local tank = entryOf("Eq_Tank_05")
				expect(gameSpeed(base, tank.Id)).toBeNear(
					base.Config.Vehicle.Stats.Mil_Tank_T1.Drive.MaxSpeed * balance.Speed[tank.Tier],
					1e-9
				)
				local ship = entryOf("Eq_Ship_08")
				expect(gameSpeed(base, ship.Id)).toBeNear(
					base.Config.Ship.Stats[ship.Base].MaxSpeed * balance.ShipSpeed[ship.Tier],
					1e-9
				)
			end
		)

		t.test("채운 칸: 최고 속도 = 실제 km/h × 종류 비율(지상·항공·함선 모두)", function()
			local data = withSpeeds({
				Eq_Tank_05 = 40,
				Eq_Fighter_17 = 2400,
				Eq_Fighter_06 = 700,
				Eq_Ship_08 = 60,
				Eq_Helicopter_05 = 280,
			})
			local ratios = data.Config.Speed.Classes
			expect(gameSpeed(data, "Eq_Tank_05")).toBeNear(40 * ratios.Tracked.Ratio, 1e-9)
			expect(gameSpeed(data, "Eq_Fighter_17")).toBeNear(2400 * ratios.Jet.Ratio, 1e-9)
			expect(gameSpeed(data, "Eq_Fighter_06")).toBeNear(700 * ratios.Prop.Ratio, 1e-9)
			expect(gameSpeed(data, "Eq_Ship_08")).toBeNear(60 * ratios.Ship.Ratio, 1e-9)
			expect(gameSpeed(data, "Eq_Helicopter_05")).toBeNear(280 * ratios.Helicopter.Ratio, 1e-9)
		end)

		t.test("같은 종류 안에서는 실제 속도의 순서와 비율이 그대로다(선형)", function()
			local data = withSpeeds({ Eq_Fighter_08 = 1075, Eq_Fighter_11 = 2300, Eq_Fighter_17 = 2410 })
			local a, b, c =
				gameSpeed(data, "Eq_Fighter_08"), gameSpeed(data, "Eq_Fighter_11"), gameSpeed(data, "Eq_Fighter_17")
			expect(a < b and b < c).toBe(true)
			expect(b / a).toBeNear(2300 / 1075, 1e-9)
			expect(c / b).toBeNear(2410 / 2300, 1e-9)
		end)

		t.test("종류가 다르면 같은 실제 속도도 다른 게임 속도다(종류별 비율)", function()
			local data = withSpeeds({ Eq_Fighter_17 = 500, Eq_Fighter_06 = 500 }) -- 제트기와 프로펠러기에 같은 값(시험)
			expect(gameSpeed(data, "Eq_Fighter_17") / gameSpeed(data, "Eq_Fighter_06")).toBeNear(
				data.Config.Speed.Classes.Jet.Ratio / data.Config.Speed.Classes.Prop.Ratio,
				1e-9
			)
		end)

		t.test(
			"최고 속도에 묶인 값(최소 비행·이륙·가속·상승 속도)이 최고 속도와 같은 배율로 같이 변한다",
			function()
				local data = withSpeeds({ Eq_Fighter_09 = 1100, Eq_Bomber_10 = 1000, Eq_Bomber_03 = 400 })
				for _, id in { "Eq_Fighter_09", "Eq_Bomber_10", "Eq_Bomber_03" } do
					local scaled = data.Config.Aircraft.Stats[id]
					local original = base.Config.Aircraft.Stats[entryOf(id).Base]
					local factor = scaled.MaxSpeed / original.MaxSpeed
					-- 가속(Acceleration·VerticalAcceleration)은 장비 확장 뒤 차량 동역학(질량)이 한 번 더 바꾸므로 정확한 비례를 비교하지 않는다
					for _, field in
						{
							"MinFlightSpeed",
							"TakeoffSpeed",
							"ClimbSpeed",
							"DescendSpeed",
						}
					do
						if original[field] ~= nil then
							expect({ id, field, scaled[field] }).toEqual({ id, field, original[field] * factor })
						end
					end
					expect(scaled.MinFlightSpeed < scaled.TakeoffSpeed and scaled.TakeoffSpeed < scaled.MaxSpeed).toBe(
						true
					)
				end
			end
		)

		t.test(
			"Logic/Speed.multiplier 와 같은 값이다(명부 모든 비소총 기종에 값을 채워 비교)",
			function()
				local fill = {}
				for _, entry in Roster do
					if entry.Group ~= "Rifle" then
						fill[entry.Id] = 123
					end
				end
				local data = withSpeeds(fill)
				for _, entry in Roster do
					if entry.Group ~= "Rifle" then
						local baseMax
						if entry.Group == "Ship" then
							baseMax = base.Config.Ship.Stats[entry.Base].MaxSpeed
						elseif base.Config.Aircraft.Stats[entry.Base] ~= nil then
							baseMax = base.Config.Aircraft.Stats[entry.Base].MaxSpeed
						else
							baseMax = base.Config.Vehicle.Stats[entry.Base].Drive.MaxSpeed
						end
						local multiplier = Speed.multiplier(data.Config.Speed, entry.Id, entry.Group, 123, baseMax, -1)
						expect({ entry.Id, gameSpeed(data, entry.Id) }).toEqual({ entry.Id, baseMax * multiplier })
					end
				end
			end
		)

		t.test("올바르지 않은 칸 값(0·음수·문자)은 무시하고 예전 속도를 쓴다", function()
			local data = withSpeeds({ Eq_Tank_05 = -3, Eq_Fighter_09 = 0, Eq_Ship_08 = "fast" })
			for _, id in { "Eq_Tank_05", "Eq_Fighter_09", "Eq_Ship_08" } do
				expect({ id, gameSpeed(data, id) }).toEqual({ id, gameSpeed(base, id) })
			end
		end)
	end)

	t.describe("속도 보고서와 docs/SPEEDS.md", function()
		t.test(
			"종류별 표는 설정에서 계산한다(대표 게임 속도 = 비율 × 대표 속도, 가로지르기 = 맵 한 변 ÷ 속도)",
			function()
				local markdown = SpeedReport.new(t).Markdown()
				local size = base.Config.Map.Size
				for _, class in Config.Order do
					local entry = Config.Classes[class]
					local row = string.format(
						"| %s | %.2f | %d | %.1f |",
						class,
						entry.Ratio,
						entry.ReferenceKmh,
						entry.Ratio * entry.ReferenceKmh
					)
					expect({ class, string.find(markdown, row, 1, true) ~= nil }).toEqual({ class, true })
				end
				expect(size).toBe(15000)
				expect(string.find(markdown, "68초 (1분 08초)", 1, true) ~= nil).toBe(true) -- 제트기 220 studs/초 로 15000 을 가로지른다
			end
		)

		t.test("비어 있는 기종 목록은 데이터와 같고 값을 채우면 목록에서 빠진다", function()
			local report = SpeedReport.new(t)
			expect(#report.Blank()).toBe(7)
			local filled = SpeedReport.new(t, {
				Roster = (function()
					local roster = table.clone(RealRoster)
					for index, entry in roster do
						if entry.Id == "Eq_Radar_06" then
							local copy = table.clone(entry)
							copy.SpeedKmh = 40
							roster[index] = copy
						end
					end
					return roster
				end)(),
			})
			expect(#filled.Blank()).toBe(6)
			expect(string.find(report.Markdown(), "`Eq_Radar_06`", 1, true) ~= nil).toBe(true)
			expect(string.find(filled.Markdown(), "`Eq_Radar_06`", 1, true)).toBeNil()
		end)

		t.test(
			"docs/SPEEDS.md 의 표는 지금 데이터와 같다(고치면 lune run tools/speed/report --write)",
			function()
				local text = string.gsub(t.readFile("docs/SPEEDS.md"), "\r\n", "\n")
				local first, afterBegin = string.find(text, SpeedReport.Begin, 1, true)
				local last = string.find(text, SpeedReport.End, 1, true)
				expect(first ~= nil and last ~= nil).toBe(true)
				local inDoc = string.sub(text, afterBegin + 2, last - 2)
				if inDoc ~= SpeedReport.new(t).Markdown() then
					error("docs/SPEEDS.md 의 표가 데이터와 다르다 — lune run tools/speed/report --write", 0)
				end
			end
		)
	end)
end
