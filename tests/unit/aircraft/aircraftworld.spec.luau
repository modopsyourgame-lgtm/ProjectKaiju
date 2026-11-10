--!nonstrict
-- 6c 시험 지원 AircraftWorld 의 세계와 무관한 부분 스펙: 가짜 계획(공군기지 Air 패드 4곳·지상 기지)·옵션 변환·지면 Raycast 교차 계산·가짜 ContextActionService(바인딩 순서·Sink 판정).
-- 항공 서버·클라이언트 시험(vehicleservice_air_*·client_aircraft_*)이 이 부품을 믿고 쓰므로 약속대로 도는지 확인한다.
-- (계약: docs/stages/stage-6c.md §9.1. 세계에 설치되는 부분은 serviceworld_aircraft·clientworld_aircraft 스펙.)
-- 주의: toEqual 은 가짜 Instance(빈 표)끼리 항상 같다고 보므로 인스턴스 비교는 toBe 로 한다.
return function(t)
	local AircraftWorld = require("../../support/AircraftWorld")
	local MapWorld = require("../../support/MapWorld")
	local Vector3 = MapWorld.Vector3
	local expect = t.expect
	local VehicleCfg = t.load("shared/Config/Vehicle")

	local function airPads(base)
		local out = {}
		for _, pad in base.SummonPads do
			if pad.Kind == "Air" then
				table.insert(out, pad)
			end
		end
		return out
	end

	local function horizontal(stand, pad)
		return math.sqrt((stand.x - pad.Center.x) ^ 2 + (stand.z - pad.Center.z) ^ 2)
	end

	t.describe(
		"가짜 계획: 공군기지 Air 패드 4곳 + 지상 패드, 지상 기지는 지상 패드만",
		function()
			local bases = AircraftWorld.defaultBases()
			local byId = {}
			for _, base in bases do
				byId[base.Id] = base
			end

			t.test("기지는 GroundBase 와 AirBase 둘이고 얼어 있다", function()
				expect(#bases).toBe(2)
				expect(byId.GroundBase.Kind).toBe("Ground")
				expect(byId.AirBase.Kind).toBe("Air")
				expect(table.isfrozen(byId.AirBase)).toBe(true)
				expect(table.isfrozen(byId.AirBase.SummonPads)).toBe(true)
			end)

			t.test("공군기지에는 Air 패드가 정확히 4곳, 지상 패드가 1곳 있다", function()
				expect(#airPads(byId.AirBase)).toBe(4)
				expect(#byId.AirBase.SummonPads).toBe(5)
			end)

			t.test("지상 기지에는 Air 패드가 없다(거기서는 항공기를 못 소환한다)", function()
				expect(#airPads(byId.GroundBase)).toBe(0)
				expect(#byId.GroundBase.SummonPads).toBeGreaterThan(0)
			end)

			t.test("패드 Id 는 <기지>/SMnn 이고 전체에서 겹치지 않는다", function()
				local seen = {}
				for _, base in bases do
					for _, pad in base.SummonPads do
						expect(string.match(pad.Id, "^" .. base.Id .. "/SM%d%d$")).never.toBeNil()
						expect(seen[pad.Id]).toBeNil()
						seen[pad.Id] = true
					end
				end
			end)

			t.test("Air 패드는 40x40 이고 서로·지상 패드와 겹치지 않는다(주기장)", function()
				local pads = byId.AirBase.SummonPads
				for index, pad in pads do
					if pad.Kind == "Air" then
						expect(pad.Size).toEqual({ w = 40, d = 40 })
					end
					for other = index + 1, #pads do
						local o = pads[other]
						local gapX = math.abs(pad.Center.x - o.Center.x) - (pad.Size.w + o.Size.w) / 2
						local gapZ = math.abs(pad.Center.z - o.Center.z) - (pad.Size.d + o.Size.d) / 2
						expect(math.max(gapX, gapZ)).toBeGreaterThanOrEqual(0)
					end
				end
			end)

			t.test("AIR_STAND 에서 공군기지의 모든 패드가 소환 범위 안이다(Summon.Range)", function()
				for _, pad in byId.AirBase.SummonPads do
					expect(horizontal(AircraftWorld.AIR_STAND, pad)).toBeLessThanOrEqual(VehicleCfg.Summon.Range)
				end
			end)

			t.test(
				"GROUND_STAND 는 지상 패드 곁이고 어떤 Air 패드에서도 소환 범위 밖이다",
				function()
					for _, pad in byId.GroundBase.SummonPads do
						expect(horizontal(AircraftWorld.GROUND_STAND, pad)).toBeLessThanOrEqual(VehicleCfg.Summon.Range)
					end
					for _, pad in airPads(byId.AirBase) do
						expect(horizontal(AircraftWorld.GROUND_STAND, pad)).toBeGreaterThan(VehicleCfg.Summon.Range)
					end
				end
			)
		end
	)

	t.describe("opts.aircraft → opts.projectile 변환", function()
		t.test("bases 를 안 주면 기본 기지를 채우고 나머지 옵션은 그대로 넘긴다", function()
			local given = { fakeRelation = true, diedMode = "x", skipDefaultVehicles = false, randomSequence = { 0.5 } }
			local out = AircraftWorld.projectileOptions(given)
			expect(#out.vehicle.bases).toBe(2)
			expect(out.fakeRelation).toBe(true)
			expect(out.diedMode).toBe("x")
			expect(out.skipDefaultVehicles).toBe(false)
			expect(out.randomSequence[1]).toBe(0.5)
			expect(given.vehicle).toBeNil() -- 입력은 바뀌지 않는다
		end)

		t.test("직접 준 bases 는 그대로 두고 plan = false 면 기지를 채우지 않는다", function()
			local mine = { AircraftWorld.groundBase() }
			local kept = AircraftWorld.projectileOptions({ vehicle = { bases = mine, fakeModelFactory = true } })
			expect(kept.vehicle.bases).toBe(mine)
			expect(kept.vehicle.fakeModelFactory).toBe(true)
			expect(AircraftWorld.projectileOptions({ vehicle = { plan = false } }).vehicle.bases).toBeNil()
		end)
	end)

	t.describe("지면 Raycast 교차 계산(groundHit)", function()
		local function hit(oy, dy, top)
			return AircraftWorld.groundHit(Vector3.new(5, oy, 7), Vector3.new(0, dy, 0), top)
		end

		t.test("아래로 쏜 선분이 윗면에 닿으면 위치·거리·법선을 돌려준다", function()
			local result = hit(100, -200, 20)
			expect(result.Position.X).toBeNear(5, 1e-9)
			expect(result.Position.Y).toBeNear(20, 1e-9)
			expect(result.Position.Z).toBeNear(7, 1e-9)
			expect(result.Distance).toBeNear(80, 1e-9)
			expect(result.Normal.Y).toBe(1)
		end)

		t.test("선분 끝이 정확히 윗면이면 닿고 1 이라도 모자라면 안 닿는다(경계)", function()
			expect(hit(100, -80, 20)).never.toBeNil()
			expect(hit(100, -79.9, 20)).toBeNil()
		end)

		t.test("위·수평으로 향한 선분과 윗면 아래에서 시작한 선분은 안 닿는다", function()
			expect(hit(100, 50, 20)).toBeNil()
			expect(hit(100, 0, 20)).toBeNil()
			expect(hit(19.9, -50, 20)).toBeNil()
		end)

		t.test("윗면 위에서 시작하면 거리 0 으로 닿는다", function()
			expect(hit(20, -5, 20).Distance).toBeNear(0, 1e-9)
		end)

		t.test("기울어진 선분은 길이 전체를 거리로 잰다", function()
			local result = AircraftWorld.groundHit(Vector3.new(0, 30, 0), Vector3.new(30, -40, 0), 0)
			expect(result.Position.X).toBeNear(22.5, 1e-9)
			expect(result.Distance).toBeNear(37.5, 1e-9)
		end)
	end)

	t.describe("가짜 ContextActionService", function()
		local Enum = AircraftWorld.openEnum()
		local SINK = Enum.ContextActionResult.Sink
		local PASS = Enum.ContextActionResult.Pass

		local function sink()
			return SINK
		end

		t.test("잘못된 인자는 오류다(이름·핸들러·터치 버튼 여부·우선순위·키)", function()
			local service = AircraftWorld.newActionService(Enum)
			expect(function()
				service:BindActionAtPriority("", sink, false, 1, Enum.KeyCode.Space)
			end).toThrow("이름")
			expect(function()
				service:BindActionAtPriority("A", nil, false, 1, Enum.KeyCode.Space)
			end).toThrow("핸들러")
			expect(function()
				service:BindActionAtPriority("A", sink, nil, 1, Enum.KeyCode.Space)
			end).toThrow("createTouchButton")
			expect(function()
				service:BindActionAtPriority("A", sink, false, 0 / 0, Enum.KeyCode.Space)
			end).toThrow("우선순위")
			expect(function()
				service:BindActionAtPriority("A", sink, false, "High", Enum.KeyCode.Space)
			end).toThrow("우선순위")
			expect(function()
				service:BindActionAtPriority("A", sink, false, 1, nil)
			end).toThrow("키가 nil")
			expect(function()
				service:UnbindAction(5)
			end).toThrow("이름")
		end)

		t.test(
			"바인딩은 우선순위 높은 순(같으면 나중에 건 것 먼저)으로 나열되고 호출이 기록된다",
			function()
				local service, control = AircraftWorld.newActionService(Enum)
				service:BindActionAtPriority("Low", sink, false, 1000, Enum.KeyCode.Space)
				service:BindActionAtPriority("HighA", sink, true, 3000, Enum.KeyCode.Space, Enum.KeyCode.LeftControl)
				service:BindActionAtPriority("HighB", sink, false, 3000, Enum.KeyCode.Space)
				local names = {}
				for _, binding in control.bindings() do
					table.insert(names, binding.Name)
				end
				expect(names).toEqual({ "HighB", "HighA", "Low" })
				expect(control.binding("HighA").CreateTouchButton).toBe(true)
				expect(control.binding("HighA").Keys).toEqual({ Enum.KeyCode.Space, Enum.KeyCode.LeftControl })
				expect(control.binding("Nope")).toBeNil()
				expect(#control.bindCalls).toBe(3)
				expect(control.bindCalls[2].Priority).toBe(3000)
			end
		)

		t.test(
			"같은 이름을 다시 바인딩하면 바꿔 끼우고 UnbindAction 은 지운다(없는 이름도 오류 없이 기록)",
			function()
				local service, control = AircraftWorld.newActionService(Enum)
				service:BindActionAtPriority("A", sink, false, 1, Enum.KeyCode.Space)
				service:BindActionAtPriority("A", sink, false, 2, Enum.KeyCode.LeftControl)
				expect(#control.bindings()).toBe(1)
				expect(control.binding("A").Priority).toBe(2)
				service:UnbindAction("A")
				service:UnbindAction("A")
				expect(#control.bindings()).toBe(0)
				expect(control.unbindCalls[1].Found).toBe(true)
				expect(control.unbindCalls[2].Found).toBe(false)
			end
		)

		t.test(
			"pressSunk: Sink 를 돌려주는 바인딩이 있는 키는 먹히고 없는 키는 안 먹힌다",
			function()
				local service, control = AircraftWorld.newActionService(Enum)
				service:BindActionAtPriority("Sink", sink, false, 3000, Enum.KeyCode.Space, Enum.KeyCode.LeftControl)
				local sunk, info = control.pressSunk("Space")
				expect(sunk).toBe(true)
				expect(info.Action).toBe("Sink")
				expect(info.Returned).toBe(SINK)
				expect(control.pressSunk("LeftControl")).toBe(true)
				expect(control.pressSunk(Enum.KeyCode.Space)).toBe(true) -- Enum 값으로도 된다
				local other, otherInfo = control.pressSunk("X")
				expect(other).toBe(false)
				expect(otherInfo.Called).toEqual({})
				service:UnbindAction("Sink")
				expect(control.pressSunk("Space")).toBe(false) -- 해제하면 다시 안 먹힌다
			end
		)

		t.test(
			"반환값이 없는 핸들러도 입력을 먹는다(실제 엔진과 같다), Pass 만 통과시킨다",
			function()
				local service, control = AircraftWorld.newActionService(Enum)
				local order = {}
				service:BindActionAtPriority("Low", function()
					table.insert(order, "Low")
					return SINK
				end, false, 1000, Enum.KeyCode.Space)
				service:BindActionAtPriority("Mid", function()
					table.insert(order, "Mid")
					return PASS
				end, false, 2000, Enum.KeyCode.Space)
				service:BindActionAtPriority("High", function()
					table.insert(order, "High")
					return nil
				end, false, 3000, Enum.KeyCode.Space)
				local sunk, info = control.pressSunk("Space")
				expect(sunk).toBe(true)
				expect(info.Action).toBe("High") -- nil 반환 = Sink
				expect(info.Returned).toBeNil()
				expect(order).toEqual({ "High" })
				service:UnbindAction("High")
				sunk, info = control.pressSunk("Space")
				expect(sunk).toBe(true)
				expect(info.Action).toBe("Low") -- Mid 는 Pass 라서 다음 바인딩까지 내려간다
				expect(info.Called).toEqual({ "Mid", "Low" })
				service:UnbindAction("Low")
				expect(control.pressSunk("Space")).toBe(false) -- 모두 Pass 면 안 먹힌다
			end
		)

		t.test(
			"핸들러는 (이름, 입력 상태, 입력 객체)로 불리고 state 옵션이 상태를 정한다",
			function()
				local service, control = AircraftWorld.newActionService(Enum)
				local seen = nil
				service:BindActionAtPriority("A", function(...)
					seen = table.pack(...)
					return SINK
				end, false, 1, Enum.KeyCode.Space)
				control.pressSunk("Space")
				expect(seen[1]).toBe("A")
				expect(seen[2]).toBe(Enum.UserInputState.Begin)
				expect(seen[3].KeyCode).toBe(Enum.KeyCode.Space)
				expect(seen[3].UserInputType).toBe(Enum.UserInputType.Keyboard)
				expect(seen[3].UserInputState).toBe(Enum.UserInputState.Begin)
				control.pressSunk("Space", { state = "End" })
				expect(seen[2]).toBe(Enum.UserInputState.End)
			end
		)
	end)
end
