--!nonstrict
-- D-383 폭격기 비행 합격 기준 재확인(Lune 순수 규칙): 실제 최고 속도로 폭격기의 속도가 바뀌어도(최고·최소 비행·이륙 속도가 같은 배율로 같이 변해도) 기울임 한도 45°·놓으면 3초 안에 수평·
-- 최저 비행 속도 아래로 내려가지 않음·최고 속도를 넘지 않음이 그대로 지켜진다. 이 기준은 각도·시간·속도 한도 규칙이라 속도 값과 무관하게 지켜져야 한다(docs/BOMBER_FLIGHT.md 합격 기준).
-- 시험 속도 값(1000·400 km/h)은 규칙을 확인하려는 가짜 값이고 장비 데이터가 아니다(명부는 지금 모두 비어 있다).
-- 확인하지 못하는 것: Studio 물리(제약·질량·자세 따라가기)에서의 롤·수평 복귀 측정 → PROGRESS.md 의 사용자 직접 확인 목록(bomber-measure 도구로 다시 잰다).
local ItemDetailData = require("../../support/ItemDetailData")

return function(t)
	local expect = t.expect
	local AircraftDrive = t.load("shared/Logic/AircraftDrive")
	local Roster = t.load("shared/Data/EquipmentRoster")

	local MODEL = "FixedWing"
	local DT = 1 / 60

	local function dataWith(speeds)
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

	local function keys(bank)
		return { Throttle = 0, Steer = 0, Lift = 0, Bank = bank or 0, Level = false }
	end

	local function air()
		return { Clearance = nil, Altitude = 200, X = 0, Z = 0, Bomber = true }
	end

	local function run(cfg, stats, state, input, seconds, onStep)
		local output
		for _ = 1, math.floor(seconds / DT + 0.5) do
			state, output = AircraftDrive.step(cfg, MODEL, stats, nil, state, input, air(), DT)
			if onStep then
				onStep(state, output)
			end
		end
		return state, output
	end

	-- D-384: 진짜 명부(실제 최고 속도가 채워진 폭격기 13기 + 칸이 빈 B-21)로 확인한다. dataWith 는 가짜 속도 시험용으로 남겨 둔다.
	local data = ItemDetailData.new(t)
	local _ = dataWith
	local original = data.Config.Aircraft.Stats.Mil_Bomber_T1

	t.describe("속도가 바뀐 폭격기에서도 합격 기준이 그대로다", function()
		for _, id in
			{
				"Eq_Bomber_01",
				"Eq_Bomber_02",
				"Eq_Bomber_03",
				"Eq_Bomber_06",
				"Eq_Bomber_17",
				"Eq_Bomber_10",
				"Eq_Bomber_11",
				"Eq_Bomber_13",
				"Eq_Bomber_14",
				"Eq_Bomber_15",
				"Eq_Bomber_16",
			}
		do
			local stats = data.Config.Aircraft.Stats[id]
			local cfg = data.Config.Aircraft
			-- 최저 비행 속도와 최고 속도 사이(1초 가속해도 최고 속도 아래)에서 시작한다
			local speed = stats.MinFlightSpeed + (stats.MaxSpeed - stats.MinFlightSpeed) * 0.4

			t.test(
				id .. ": 최고·최저 비행·이륙 속도가 서로 맞는다(최저 < 이륙 < 최고)",
				function()
					expect(stats.MinFlightSpeed < stats.TakeoffSpeed).toBe(true)
					expect(stats.TakeoffSpeed < stats.MaxSpeed).toBe(true)
					-- 기본 폭격기와 최저/최고 비율이 같다(같은 배율로 변했다)
					expect(stats.MinFlightSpeed / stats.MaxSpeed).toBeNear(
						original.MinFlightSpeed / original.MaxSpeed,
						1e-9
					)
					expect(stats.TakeoffSpeed / stats.MaxSpeed).toBeNear(
						original.TakeoffSpeed / original.MaxSpeed,
						1e-9
					)
				end
			)

			t.test(
				id
					.. ": D·A 를 오래 눌러도 기울임은 45° 이하이고, 놓으면 3초 안에 1° 미만으로 수평이다",
				function()
					for _, bank in { 1, -1 } do
						local largest = 0
						local state = AircraftDrive.newState(MODEL, 0, 0, 0, speed)
						state = run(cfg, stats, state, keys(bank), 10, function(next)
							largest = math.max(largest, math.abs(next.Roll))
						end)
						expect(largest).toBeLessThanOrEqual(math.rad(cfg.Bomber.MaxBank) + 1e-12)
						expect(math.deg(math.abs(state.Roll))).toBeNear(cfg.Bomber.MaxBank, 1e-6)
						state = run(cfg, stats, state, keys(0), 3)
						expect(math.abs(state.Roll)).toBeLessThan(math.rad(1))
					end
				end
			)

			t.test(
				id
					.. ": 감속을 계속해도 최저 비행 속도 아래로 내려가지 않고 가속해도 최고 속도를 넘지 않는다",
				function()
					local slow = AircraftDrive.newState(MODEL, 0, 0, 0, speed)
					local lowest = math.huge
					run(
						cfg,
						stats,
						slow,
						{ Throttle = -1, Steer = 0, Lift = 0, Bank = 0, Level = false },
						40,
						function(_, output)
							lowest = math.min(lowest, output.Speed)
						end
					)
					expect(lowest).toBeGreaterThanOrEqual(stats.MinFlightSpeed - 1e-9)
					local fast = AircraftDrive.newState(MODEL, 0, 0, 0, speed)
					local highest = 0
					run(
						cfg,
						stats,
						fast,
						{ Throttle = 1, Steer = 0, Lift = 0, Bank = 0, Level = false },
						40,
						function(_, output)
							highest = math.max(highest, output.Speed)
						end
					)
					expect(highest).toBeLessThanOrEqual(stats.MaxSpeed + 1e-9)
					expect(highest).toBeGreaterThan(speed) -- 실제로 가속했다
				end
			)
		end
	end)
end
