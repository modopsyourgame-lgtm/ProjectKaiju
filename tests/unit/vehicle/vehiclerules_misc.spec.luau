--!nonstrict
-- 6a단계 vehicle-logic: Logic/VehicleRules 나머지(하차 후보·기본 차량 점 고르기·번갈아 모델·방치/리스폰 상태 기계·조회). 계약: docs/stages/stage-6a.md §3.1·§9.2.
return function(t)
	local expect = t.expect
	local Rules = t.load("shared/Logic/VehicleRules")
	local Registry = t.load("shared/Data/Vehicles")
	local Config = t.load("shared/Config/Vehicle")
	local AssetsVehicles = t.load("shared/Assets/Vehicles")
	local TableUtil = t.load("shared/Util/TableUtil")

	local EXIT = Config.Exit
	local DEFAULT = Config.Default

	t.describe("안전한 하차 위치 후보 exitCandidates", function()
		local center = { x = 10, y = 5, z = 20 }
		local half = { w = 5, h = 2, l = 8 }
		local function byName(list)
			local map = {}
			for _, candidate in list do
				map[candidate.Name] = candidate.Position
			end
			return map
		end

		t.test("순서는 Config.Exit.Candidates 그대로(Right, Left, Back, Front, Top)", function()
			local list = Rules.exitCandidates(Config, center, { x = 0, z = -1 }, half)
			local names = {}
			for _, candidate in list do
				table.insert(names, candidate.Name)
			end
			expect(names).toEqual(EXIT.Candidates)
		end)

		t.test(
			"앞이 -Z 인 차: Right = +X, Left = -X, Back = +Z, Front = -Z, 옆 후보 높이 = 바닥 + GroundDrop",
			function()
				local pos = byName(Rules.exitCandidates(Config, center, { x = 0, z = -1 }, half))
				local side = half.w + EXIT.Clearance
				local reach = half.l + EXIT.Clearance
				local floorY = center.y - half.h + EXIT.GroundDrop
				expect(pos.Right).toEqual({ x = center.x + side, y = floorY, z = center.z })
				expect(pos.Left).toEqual({ x = center.x - side, y = floorY, z = center.z })
				expect(pos.Back).toEqual({ x = center.x, y = floorY, z = center.z + reach })
				expect(pos.Front).toEqual({ x = center.x, y = floorY, z = center.z - reach })
			end
		)

		t.test("Top: 수평 중심, 높이 = 중심 + 반 높이 + TopLift", function()
			local pos = byName(Rules.exitCandidates(Config, center, { x = 0, z = -1 }, half))
			expect(pos.Top).toEqual({ x = center.x, y = center.y + half.h + EXIT.TopLift, z = center.z })
		end)

		t.test("차가 +X 를 향하면 right = (-fz, fx) = +Z 쪽으로 돈다", function()
			local pos = byName(Rules.exitCandidates(Config, center, { x = 1, z = 0 }, half))
			local side = half.w + EXIT.Clearance
			local reach = half.l + EXIT.Clearance
			expect(pos.Right.x).toBeNear(center.x, 1e-9)
			expect(pos.Right.z).toBeNear(center.z + side, 1e-9)
			expect(pos.Front.x).toBeNear(center.x + reach, 1e-9)
			expect(pos.Back.x).toBeNear(center.x - reach, 1e-9)
		end)

		t.test("앞 방향이 단위가 아니어도 정규화한다 · 길이 0 이면 기본 앞(-Z)", function()
			local unit = byName(Rules.exitCandidates(Config, center, { x = 0, z = -1 }, half))
			local scaled = byName(Rules.exitCandidates(Config, center, { x = 0, z = -7 }, half))
			expect(scaled.Right.x).toBeNear(unit.Right.x, 1e-9)
			expect(scaled.Front.z).toBeNear(unit.Front.z, 1e-9)
			local zero = byName(Rules.exitCandidates(Config, center, { x = 0, z = 0 }, half))
			expect(zero.Front.z).toBeNear(unit.Front.z, 1e-9)
		end)

		t.test("후보 이름을 바꾸면 그 순서·개수대로 나온다 · 모르는 이름은 error", function()
			local custom = TableUtil.deepCopy(Config)
			custom.Exit.Candidates = { "Top", "Left" }
			local list = Rules.exitCandidates(custom, center, { x = 0, z = -1 }, half)
			expect(#list).toBe(2)
			expect(list[1].Name).toBe("Top")
			expect(list[2].Name).toBe("Left")
			custom.Exit.Candidates = { "Right", "Sideways" }
			expect(function()
				Rules.exitCandidates(custom, center, { x = 0, z = -1 }, half)
			end).toThrow("Sideways")
		end)

		t.test("입력 불변", function()
			local forward = { x = 0, z = -3 }
			local snapshot = TableUtil.deepCopy({ center, forward, half })
			Rules.exitCandidates(Config, center, forward, half)
			expect({ center, forward, half }).toEqual(snapshot)
		end)
	end)

	t.describe("기본 차량 점 고르기 pickDefaultPoints", function()
		local function points(count)
			local list = {}
			for index = 1, count do
				table.insert(list, { Id = index })
			end
			return list
		end
		local function ids(list)
			local result = {}
			for _, point in list do
				table.insert(result, point.Id)
			end
			return result
		end

		t.test("n 개를 고르게(인덱스 floor((k-1)·#점/n)+1) 뽑는다", function()
			expect(ids(Rules.pickDefaultPoints(points(10), 5))).toEqual({ 1, 3, 5, 7, 9 })
			expect(ids(Rules.pickDefaultPoints(points(10), 3))).toEqual({ 1, 4, 7 })
			expect(ids(Rules.pickDefaultPoints(points(10), 1))).toEqual({ 1 })
			expect(ids(Rules.pickDefaultPoints(points(7), 6))).toEqual({ 1, 2, 3, 4, 5, 6 })
		end)

		t.test("n >= 점 수 이면 전부(입력 순서)", function()
			expect(ids(Rules.pickDefaultPoints(points(4), 4))).toEqual({ 1, 2, 3, 4 })
			expect(ids(Rules.pickDefaultPoints(points(4), 60))).toEqual({ 1, 2, 3, 4 })
			expect(ids(Rules.pickDefaultPoints(points(4), math.huge))).toEqual({ 1, 2, 3, 4 })
		end)

		t.test("n <= 0 · NaN · 빈 목록이면 빈 목록", function()
			expect(Rules.pickDefaultPoints(points(5), 0)).toEqual({})
			expect(Rules.pickDefaultPoints(points(5), -3)).toEqual({})
			expect(Rules.pickDefaultPoints(points(5), 0 / 0)).toEqual({})
			expect(Rules.pickDefaultPoints({}, 5)).toEqual({})
		end)

		t.test("결정적 · 서로 다른 점만 · 입력 불변(결과는 같은 점 참조)", function()
			local list = points(37)
			local snapshot = TableUtil.deepCopy(list)
			local first = Rules.pickDefaultPoints(list, 12)
			expect(ids(first)).toEqual(ids(Rules.pickDefaultPoints(list, 12)))
			expect(#first).toBe(12)
			for index = 2, #first do
				expect(first[index].Id).toBeGreaterThan(first[index - 1].Id)
			end
			expect(first[1]).toBe(list[1])
			expect(list).toEqual(snapshot)
		end)
	end)

	t.describe("번갈아 모델 defaultModelFor", function()
		t.test("k 번째 = models[(k-1) % #models + 1]", function()
			local models = { "A", "B" }
			expect(Rules.defaultModelFor(models, 1)).toBe("A")
			expect(Rules.defaultModelFor(models, 2)).toBe("B")
			expect(Rules.defaultModelFor(models, 3)).toBe("A")
			expect(Rules.defaultModelFor({ "A", "B", "C" }, 7)).toBe("A")
			expect(Rules.defaultModelFor({ "only" }, 5)).toBe("only")
		end)
		t.test("models 가 비었거나 k 가 1 이상의 정수가 아니면 error", function()
			expect(function()
				Rules.defaultModelFor({}, 1)
			end).toThrow()
			for _, bad in { 0, -1, 1.5, 0 / 0 } do
				expect(function()
					Rules.defaultModelFor({ "A" }, bad)
				end).toThrow()
			end
		end)
		t.test("Config.Default.Models 는 두 모델을 번갈아 낸다", function()
			expect(Rules.defaultModelFor(DEFAULT.Models, 1)).never.toBe(Rules.defaultModelFor(DEFAULT.Models, 2))
			expect(Rules.defaultModelFor(DEFAULT.Models, 1)).toBe(Rules.defaultModelFor(DEFAULT.Models, 3))
		end)
	end)

	t.describe("맵 기본 차량 방치·리스폰 defaultStep", function()
		local Action = Rules.DefaultAction
		local ABANDON, RETURN_MIN, RESPAWN = DEFAULT.AbandonSeconds, DEFAULT.ReturnMinDistance, DEFAULT.RespawnSeconds
		local FAR, NEAR = RETURN_MIN + 10, RETURN_MIN - 1

		local function step(state, now, extra)
			local data = { Now = now, Occupied = false, Destroyed = false, DistanceFromHome = FAR }
			for key, value in extra or {} do
				data[key] = value
			end
			return Rules.defaultStep(Config, state, data)
		end

		t.test("새 상태는 Active, 타이머 없음", function()
			expect(Rules.newDefaultState()).toEqual({ Phase = "Active" })
		end)

		t.test(
			"빈 채로 AbandonSeconds 가 지나면(경계 포함) 멀리 있는 차량은 제자리로 돌려보낸다",
			function()
				local state, action = step(Rules.newDefaultState(), 1000)
				expect(action).toBe(Action.None)
				expect(state.EmptySince).toBe(1000)
				state, action = step(state, 1000 + ABANDON - 0.01)
				expect(action).toBe(Action.None)
				expect(state.EmptySince).toBe(1000)
				state, action = step(state, 1000 + ABANDON)
				expect(action).toBe(Action.ReturnHome)
				expect(state.Phase).toBe("Active")
			end
		)

		t.test(
			"제자리에서 ReturnMinDistance 미만이면 가만히 둔다(경계: 같으면 돌려보낸다) — 어느 쪽이든 다시 센다",
			function()
				local state = step(Rules.newDefaultState(), 0)
				local kept, action = step(state, ABANDON, { DistanceFromHome = NEAR })
				expect(action).toBe(Action.None)
				expect(kept.EmptySince).toBe(ABANDON)
				local _, edge = step(state, ABANDON, { DistanceFromHome = RETURN_MIN })
				expect(edge).toBe(Action.ReturnHome)
				-- 다시 센다: 바로 다음 점검은 None, 한 주기 더 지나야 다시 판단
				local _, soon = step(kept, ABANDON + 1, { DistanceFromHome = FAR })
				expect(soon).toBe(Action.None)
				local _, later = step(kept, ABANDON * 2, { DistanceFromHome = FAR })
				expect(later).toBe(Action.ReturnHome)
			end
		)

		t.test("누가 타면 타이머가 리셋된다(내린 뒤 처음부터 다시 센다)", function()
			local state = step(Rules.newDefaultState(), 0)
			state = step(state, ABANDON - 5, { Occupied = true })
			expect(state.EmptySince).toBeNil()
			local _, whileSeated = step(state, ABANDON * 3, { Occupied = true })
			expect(whileSeated).toBe(Action.None)
			state = step(state, ABANDON * 3 + 1)
			expect(state.EmptySince).toBe(ABANDON * 3 + 1)
			local _, tooSoon = step(state, ABANDON * 3 + ABANDON)
			expect(tooSoon).toBe(Action.None)
			local _, due = step(state, ABANDON * 3 + 1 + ABANDON)
			expect(due).toBe(Action.ReturnHome)
		end)

		t.test(
			"파괴되면 Down(그 순간 DownSince), RespawnSeconds 뒤(경계 포함) Respawn 하고 Active 로 돌아온다",
			function()
				local state, action = step(Rules.newDefaultState(), 50, { Destroyed = true })
				expect(action).toBe(Action.None)
				expect(state.Phase).toBe("Down")
				expect(state.DownSince).toBe(50)
				state, action = step(state, 50 + RESPAWN - 0.01, { Destroyed = true })
				expect(action).toBe(Action.None)
				expect(state.Phase).toBe("Down")
				state, action = step(state, 50 + RESPAWN, { Destroyed = false })
				expect(action).toBe(Action.Respawn)
				expect(state.Phase).toBe("Active")
				expect(state.EmptySince).toBeNil()
				expect(state.DownSince).toBeNil()
			end
		)

		t.test(
			"파괴가 탑승·방치보다 우선하고, Down 중에는 입력과 상관없이 시간만 본다",
			function()
				local state = step(Rules.newDefaultState(), 0, { Destroyed = true, Occupied = true })
				expect(state.Phase).toBe("Down")
				local still, action = step(state, 10, { Occupied = true, DistanceFromHome = FAR })
				expect(action).toBe(Action.None)
				expect(still.DownSince).toBe(0)
			end
		)

		t.test("상태·입력 불변, 모르는 Phase 는 error", function()
			local state = { Phase = "Active", EmptySince = 5 }
			local snapshot = TableUtil.deepCopy(state)
			step(state, 5 + ABANDON)
			expect(state).toEqual(snapshot)
			expect(function()
				step({ Phase = "Zombie" }, 1)
			end).toThrow("Zombie")
		end)
	end)

	t.describe("조회 함수", function()
		t.test(
			"seatRole: 운전석 이름 → Driver, 승객석 → Passenger, 그 밖·모르는 차량 → nil",
			function()
				expect(Rules.seatRole(Registry, "Mil_Tank_T1", "SeatDriver")).toBe("Driver")
				expect(Rules.seatRole(Registry, "Mil_Tank_T1", "SeatP1")).toBe("Passenger")
				expect(Rules.seatRole(Registry, "Mil_Tank_T1", "SeatP2")).toBeNil()
				expect(Rules.seatRole(Registry, "Mil_Tank_T1", "Body")).toBeNil()
				expect(Rules.seatRole(Registry, "Civ_Vehicle_2", "SeatP5")).toBe("Passenger")
				expect(Rules.seatRole(Registry, "Nope", "SeatDriver")).toBeNil()
			end
		)

		t.test("seatNames: 운전석 먼저, 승객석은 목록 순서, 모르는 차량은 빈 목록", function()
			expect(Rules.seatNames(Registry, "Mil_Tank_T1")).toEqual({ "SeatDriver", "SeatP1" })
			expect(Rules.seatNames(Registry, "Civ_Vehicle_2")).toEqual({
				"SeatDriver",
				"SeatP1",
				"SeatP2",
				"SeatP3",
				"SeatP4",
				"SeatP5",
			})
			expect(Rules.seatNames(Registry, "Mil_Fighter_T1")).toEqual({ "SeatDriver" })
			expect(Rules.seatNames(Registry, "Nope")).toEqual({})
		end)

		t.test(
			"maxHealth·driveStats: Config.Stats 그대로, 없으면 nil(항공·함선은 Drive 없음)",
			function()
				expect(Rules.maxHealth(Config, "Mil_Tank_T1")).toBe(Config.Stats.Mil_Tank_T1.MaxHealth)
				expect(Rules.maxHealth(Config, "Mil_Carrier_T1")).toBe(Config.Stats.Mil_Carrier_T1.MaxHealth)
				expect(Rules.maxHealth(Config, "Nope")).toBeNil()
				expect(Rules.driveStats(Config, "Civ_Vehicle_1")).toBe(Config.Stats.Civ_Vehicle_1.Drive)
				expect(Rules.driveStats(Config, "Mil_Fighter_T1")).toBeNil()
				expect(Rules.driveStats(Config, "Nope")).toBeNil()
			end
		)

		t.test(
			"summonList: 진영의 차량을 레지스트리 순서로, 진영이 없거나 모르면 빈 목록",
			function()
				expect(Rules.summonList(Registry, "Military")).toEqual({
					"Mil_Tank_T1",
					"Mil_Fighter_T1",
					"Mil_Heli_T1",
					"Mil_MissileLauncher_T1",
					"Mil_Destroyer_T1",
					"Mil_Battleship_T1",
					"Mil_Carrier_T1",
					"Mil_Apc_T1",
					"Mil_Artillery_T1",
					"Mil_RadarTruck_T1",
					"Mil_PatrolPlane_T1",
					"Mil_Bomber_T1",
				})
				expect(Rules.summonList(Registry, "Civilian")).toEqual({ "Civ_Vehicle_1", "Civ_Vehicle_2" })
				expect(Rules.summonList(Registry, nil)).toEqual({})
				expect(Rules.summonList(Registry, "Monster")).toEqual({})
			end
		)

		t.test("partCount = 1(Body) + Attachment 가 아닌 파트 수", function()
			expect(Rules.partCount(AssetsVehicles.Mil_Tank_T1)).toBe(4) -- Body + SeatDriver + SeatP1 + Turret(6b) (Muzzle 은 Attachment)
			expect(Rules.partCount(AssetsVehicles.Civ_Vehicle_2)).toBe(7)
			expect(Rules.partCount({})).toBe(1)
			expect(Rules.partCount({ Parts = {} })).toBe(1)
			expect(Rules.partCount(nil)).toBe(1)
		end)
	end)
end
