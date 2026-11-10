--!nonstrict
-- DetectionService 감지 계산 시뮬레이션 스펙. 계약: docs/stages/stage-5b.md §3.5(한 틱 순서·대상 해석), 결정 D-120.
-- 사양: "어떤 괴수든 감지 범위 안에 인간이 들어오면 그 인간(차량에 타고 있으면 차량 전체)에 ... 어떤 괴수의 감지 범위에도 없게 되면 유지 시간(Config, 임시 3초) 뒤 사라진다.
--       반사판 개조 차량은 감지 거리 배율이 적용된다."
-- 실제 DetectionService·MonsterService·FactionService·RelationService 소스를 ServiceWorld 의 가짜 세계에서 돌린다(D-020). 전송은 detectionservice_send_sim.spec.
return function(t)
	local ServiceWorld = require("../../support/ServiceWorld")
	local MapWorld = require("../../support/MapWorld")
	local Vector3 = MapWorld.Vector3
	local expect = t.expect

	local RANGE = 100 -- 시험용 감지 범위(Attribute 로 직접 정한다)
	local HEIGHT = 20

	local function newWorld(config)
		local world = ServiceWorld.new({
			services = { "FactionService", "RelationService", "MonsterService", "DetectionService" },
			detectflight = true,
			config = config,
		})
		expect(world.init()).toBeNil()
		world.start()
		world.Detection = world.Services.DetectionService
		return world
	end

	local function at(x, y, z)
		return Vector3.new(x, y or HEIGHT, z or 0)
	end

	-- 괴수(원점) 한 마리. 능력치가 Attribute 를 덮어쓰므로 스폰 뒤에 범위를 정한다
	local function addMonster(world, name, position, range)
		local player = world.addPlayer(name)
		local model = world.spawnMonster(player, { monsterId = "Bio_Land_T1", position = position or at(0) })
		world.setDetectionRange(model, range or RANGE)
		return player, model
	end

	local function addHuman(world, name, position, faction, userId)
		local player = world.addPlayer(name, userId)
		local model, humanoid = world.addHuman(player, { faction = faction, position = position })
		return player, model, humanoid
	end

	local function ids(list)
		local out = {}
		for _, target in list do
			table.insert(out, target.Id)
		end
		return out
	end

	t.describe("범위 안의 인간이 감지 대상이 된다", function()
		t.test('범위 안 인간 = 대상(Key "P<UserId>", Instance = 캐릭터). 범위 밖은 아니다', function()
			local world = newWorld()
			addMonster(world, "M")
			local _, near = addHuman(world, "Near", at(60), "Military", 1001)
			addHuman(world, "Far", at(500), "Civilian", 1002)
			world.step(0.25)
			local list = world.Detection.getDetected()
			expect(#list).toBe(1)
			expect(list[1].Id).toBe("P1001")
			expect(list[1].Instance == near).toBe(true)
			expect(list[1].IsVehicle).toBe(false)
			expect(world.Detection.isDetected(near)).toBe(true)
		end)

		t.test("경계는 포함(거리 == 범위), 조금만 넘으면 제외. 거리는 3차원이다", function()
			local world = newWorld()
			addMonster(world, "M", at(0, 20, 0))
			local _, onEdge = addHuman(world, "Edge", at(RANGE, 20, 0), "Military", 1001)
			local _, justOut = addHuman(world, "Out", at(-RANGE - 0.01, 20, 0), "Military", 1002)
			local _, tall = addHuman(world, "Tall", at(0, 20 + 60, 80), "Military", 1003) -- 수평 80 + 높이 60 = 100
			local _, tallOut = addHuman(world, "TallOut", at(0, 20 + 61, 80), "Military", 1004)
			world.step(0.25)
			expect(world.Detection.isDetected(onEdge)).toBe(true)
			expect(world.Detection.isDetected(justOut)).toBe(false)
			expect(world.Detection.isDetected(tall)).toBe(true)
			expect(world.Detection.isDetected(tallOut)).toBe(false)
		end)

		t.test(
			"감지 집합은 모든 괴수가 공유한다(어느 한 괴수의 범위에만 들어도 대상, 한 대상으로 합쳐진다)",
			function()
				local world = newWorld()
				addMonster(world, "A", at(0))
				addMonster(world, "B", at(1000))
				local _, nearA = addHuman(world, "H1", at(50), "Military", 1001)
				local _, nearB = addHuman(world, "H2", at(1050), "Civilian", 1002)
				local _, both = addHuman(world, "H3", at(500), "Civilian", 1003) -- 두 괴수 다 범위 밖
				world.step(0.25)
				expect(ids(world.Detection.getDetected())).toEqual({ "P1001", "P1002" })
				expect(world.Detection.isDetected(nearA) and world.Detection.isDetected(nearB)).toBe(true)
				expect(world.Detection.isDetected(both)).toBe(false)
				world.moveCharacter(nearA, at(1040)) -- 두 괴수의 범위에 다 든다
				world.step(0.25)
				expect(#world.Detection.getDetected()).toBe(2)
			end
		)

		t.test(
			"괴수끼리는 감지하지 않는다. 괴수 몸이 없는 괴수 진영(죽음·대기)은 감지하지 않는다",
			function()
				local world = newWorld()
				local _, monsterA = addMonster(world, "A", at(0))
				local playerB = addMonster(world, "B", at(10))
				addHuman(world, "H", at(80), "Military", 1001)
				world.step(0.25)
				expect(world.Detection.isDetected(monsterA)).toBe(false)
				expect(#world.Detection.getDetected()).toBe(1)
				expect(world.Detection.getCounters().LastSources).toBe(2)
				world.setHealth(playerB.Character, 0) -- B 가 죽는다: 살아 있는 몸이 아니다
				world.flush()
				world.step(0.25)
				expect(world.Detection.getCounters().LastSources).toBe(1)
			end
		)

		t.test(
			"괴수가 한 마리도 없으면 아무도 감지되지 않는다. 범위 Attribute 가 숫자가 아니거나 0 이하면 그 괴수는 감지하지 않는다",
			function()
				local world = newWorld()
				local _, monster = addMonster(world, "M")
				addHuman(world, "H", at(10), "Military", 1001)
				for _, bad in { 0, -5, "100", 0 / 0 } do
					world.setDetectionRange(monster, bad)
					world.step(0.25)
					expect(#world.Detection.getDetected()).toBe(0)
				end
				world.setDetectionRange(monster, RANGE)
				world.step(0.25)
				expect(#world.Detection.getDetected()).toBe(1)
			end
		)

		t.test("죽은 인간·진영을 고르지 않은 사람은 대상이 아니다", function()
			local world = newWorld()
			addMonster(world, "M")
			local _, _, dying = addHuman(world, "Dead", at(10), "Military", 1001)
			world.setHealth(dying.Parent, 0)
			local nobody = world.addPlayer("NoFaction", 1002)
			world.addHuman(nobody, { position = at(20), notify = false, skipSelect = true }) -- 진영 선택 없음
			world.flush()
			world.step(0.25)
			expect(#world.Detection.getDetected()).toBe(0)
			expect(world.Detection.getCounters().LastSubjects).toBe(0)
		end)
	end)

	t.describe("차량에 타면 차량 전체가 한 대상(Tag.Vehicle)", function()
		t.test(
			'차량 Key "V<n>", Instance = 차량 Model, IsVehicle. 같은 차량의 두 탑승자는 한 대상',
			function()
				local world = newWorld()
				addMonster(world, "M")
				local vehicle, seats = world.addVehicle({ position = at(500), seats = 2 })
				local riderA, _, _ = addHuman(world, "RA", at(60), "Military", 1001)
				local riderB = addHuman(world, "RB", at(500), "Civilian", 1002)
				world.seat(riderA, seats[1])
				world.seat(riderB, seats[2])
				world.step(0.25)
				-- 탑승자 A 만 범위 안이어도 차량 전체가 대상이다
				local list = world.Detection.getDetected()
				expect(#list).toBe(1)
				expect(list[1].IsVehicle).toBe(true)
				expect(list[1].Instance == vehicle).toBe(true)
				expect(string.sub(list[1].Id, 1, 1)).toBe("V")
				expect(world.Detection.isDetected(vehicle)).toBe(true)
				expect(world.Detection.isDetected(riderA.Character)).toBe(false) -- 캐릭터는 대상이 아니라 차량이 대상
			end
		)

		t.test(
			"좌석이 차량 Model 의 하위 모델 안이어도 차량 전체(가까운 태그 Model)가 대상",
			function()
				local world = newWorld()
				addMonster(world, "M")
				local vehicle, seats = world.addVehicle({ position = at(40), nested = true, seatClass = "VehicleSeat" })
				local rider = addHuman(world, "R", at(40), "Military", 1001)
				world.seat(rider, seats[1])
				world.step(0.25)
				expect(world.Detection.getDetected()[1].Instance == vehicle).toBe(true)
			end
		)

		t.test(
			"차량 태그가 없는 좌석(차량이 아님)·독립 좌석은 걸어 다니는 인간과 같다",
			function()
				local world = newWorld()
				addMonster(world, "M")
				local _, seats = world.addVehicle({ position = at(40), tagged = false })
				local riderA, modelA = addHuman(world, "A", at(40), "Military", 1001)
				local riderB, modelB = addHuman(world, "B", at(41), "Military", 1002)
				world.seat(riderA, seats[1])
				world.seat(riderB, world.addSeat(at(41)))
				world.step(0.25)
				expect(ids(world.Detection.getDetected())).toEqual({ "P1001", "P1002" })
				expect(world.Detection.isDetected(modelA) and world.Detection.isDetected(modelB)).toBe(true)
			end
		)

		t.test(
			"내리면 차량 대상은 즉시 사라지고(유지 시간 없음) 걸어 다니는 인간이 대상이 된다",
			function()
				local world = newWorld()
				addMonster(world, "M")
				local vehicle, seats = world.addVehicle({ position = at(40) })
				local rider, riderModel = addHuman(world, "R", at(40), "Military", 1001)
				world.seat(rider, seats[1])
				world.step(0.25)
				expect(world.Detection.isDetected(vehicle)).toBe(true)
				world.unseat(rider)
				world.step(0.25)
				expect(ids(world.Detection.getDetected())).toEqual({ "P1001" })
				expect(world.Detection.isDetected(riderModel)).toBe(true)
				expect(world.Detection.isDetected(vehicle)).toBe(false)
			end
		)

		t.test("차량이 파괴되면 대상에서 즉시 빠진다", function()
			local world = newWorld()
			addMonster(world, "M")
			local vehicle, seats = world.addVehicle({ position = at(40) })
			local rider = addHuman(world, "R", at(40), "Military", 1001)
			world.seat(rider, seats[1])
			world.step(0.25)
			expect(#world.Detection.getDetected()).toBe(1)
			world.destroyVehicle(vehicle) -- 탑승자는 내린다
			world.step(0.25)
			-- 차량 대상은 즉시 빠지고(유지 시간 없음), 내린 인간이 같은 자리라 걸어 다니는 대상으로 남는다
			expect(ids(world.Detection.getDetected())).toEqual({ "P1001" })
			expect(world.Detection.isDetected(vehicle)).toBe(false)
		end)
	end)

	t.describe("반사판 개조 차량은 감지 거리 배율이 적용된다(Attr.DetectionScale)", function()
		t.test(
			"배율 0.5: 범위의 절반(경계 포함)까지 가까워야 걸린다. 차량은 차량 Model 의 배율을 쓴다",
			function()
				local world = newWorld()
				addMonster(world, "M")
				local vehicle, seats = world.addVehicle({ position = at(0), scale = 0.5 })
				local rider = addHuman(world, "R", at(51), "Military", 1001)
				world.seat(rider, seats[1])
				world.step(0.25)
				expect(world.Detection.isDetected(vehicle)).toBe(false) -- 51 > 100 × 0.5
				world.moveCharacter(rider.Character, at(50))
				world.step(0.25)
				expect(world.Detection.isDetected(vehicle)).toBe(true) -- 경계 포함
			end
		)

		t.test(
			"걸어 다니는 인간은 캐릭터 Model 의 배율을 쓴다(차량 배율은 상관없다)",
			function()
				local world = newWorld()
				addMonster(world, "M")
				local _, seatsVehicleOnly = world.addVehicle({ position = at(900), scale = 0.1 })
				expect(#seatsVehicleOnly).toBe(1)
				local _, model = addHuman(world, "H", at(70), "Military", 1001)
				world.setDetectionScale(model, 0.5)
				world.step(0.25)
				expect(world.Detection.isDetected(model)).toBe(false)
				world.setDetectionScale(model, 0.7)
				world.step(0.25)
				expect(world.Detection.isDetected(model)).toBe(true)
			end
		)

		t.test(
			"배율은 [ScaleMin, ScaleMax] 로 잘린다(1 초과는 1, 하한 미만은 하한). 숫자가 아니면 1",
			function()
				local world = newWorld()
				addMonster(world, "M")
				local _, model = addHuman(world, "H", at(0), "Military", 1001)
				local cfg = world.Config.Detection
				local reachAt = function(scale, distance)
					world.moveCharacter(model, at(900)) -- 이전 감지가 남지 않게 멀리 보내 유지 시간을 흘린다
					world.step(cfg.Linger + 1)
					world.setDetectionScale(model, scale)
					world.moveCharacter(model, at(distance))
					world.step(0.25)
					return world.Detection.isDetected(model)
				end
				-- 감지를 더 쉽게 만드는 배율은 없다: 5 → 1
				expect(reachAt(5, RANGE + 1)).toBe(false)
				expect(reachAt(5, RANGE)).toBe(true)
				-- 하한: 0.01 → ScaleMin
				expect(reachAt(0.01, RANGE * cfg.ScaleMin + 1)).toBe(false)
				expect(reachAt(0.01, RANGE * cfg.ScaleMin)).toBe(true)
				-- 숫자가 아닌 값(문자열·NaN) = 배율 없음(1)
				for _, bad in { "0.5", 0 / 0 } do
					expect(reachAt(bad, RANGE)).toBe(true)
					expect(reachAt(bad, RANGE + 1)).toBe(false)
				end
			end
		)
	end)

	t.describe("유지 시간(Linger)과 즉시 제거", function()
		t.test(
			"범위를 벗어나면 마지막으로 보인 뒤 유지 시간(3초)이 지나는 순간 사라진다(경계 포함)",
			function()
				local world = newWorld()
				addMonster(world, "M")
				local _, model = addHuman(world, "H", at(50), "Military", 1001)
				world.step(0.25) -- 마지막으로 보인 시각
				expect(world.Detection.isDetected(model)).toBe(true)
				world.moveCharacter(model, at(900))
				world.step(world.Config.Detection.Linger - 0.25) -- 경과 2.75 초
				expect(world.Detection.isDetected(model)).toBe(true)
				world.step(0.25) -- 경과 3 초 = Linger
				expect(world.Detection.isDetected(model)).toBe(false)
			end
		)

		t.test("유지 시간 안에 범위로 다시 들어오면 유지 시간이 새로 시작된다", function()
			local world = newWorld()
			addMonster(world, "M")
			local _, model = addHuman(world, "H", at(50), "Military", 1001)
			world.step(0.25)
			world.moveCharacter(model, at(900))
			world.step(2)
			world.moveCharacter(model, at(50)) -- 다시 범위 안
			world.step(0.25)
			world.moveCharacter(model, at(900))
			world.step(2.5) -- 처음 이탈 기준이면 이미 지났지만 새 기준으로는 아직
			expect(world.Detection.isDetected(model)).toBe(true)
			world.step(0.5)
			expect(world.Detection.isDetected(model)).toBe(false)
		end)

		t.test(
			"대상이 사라지면(죽음·퇴장·진영 전환) 유지 시간 없이 다음 틱에 빠진다",
			function()
				local world = newWorld()
				addMonster(world, "M")
				local _, dyingModel = addHuman(world, "Dying", at(10), "Military", 1001)
				local leaving = addHuman(world, "Leaving", at(20), "Military", 1002)
				local switching, switchingModel = addHuman(world, "Switching", at(30), "Military", 1003)
				world.step(0.25)
				expect(#world.Detection.getDetected()).toBe(3)
				world.setHealth(dyingModel, 0)
				world.flush()
				world.removePlayer(leaving)
				expect(world.select(switching, "Civilian")).toBe(true) -- 다른 인간 진영: 계속 대상
				world.step(0.25)
				expect(ids(world.Detection.getDetected())).toEqual({ "P1003" })
				expect(world.Detection.isDetected(switchingModel)).toBe(true)
				expect(world.Detection.isDetected(dyingModel)).toBe(false)
				-- 괴수 진영으로 바꾸면 더 이상 인간이 아니다
				expect(world.select(switching, "Monster")).toBe(true)
				world.step(0.25)
				expect(#world.Detection.getDetected()).toBe(0)
			end
		)

		t.test(
			"마지막 괴수가 사라져도 남은 대상은 유지 시간 뒤에 빠진다(괴수 0 마리도 갱신은 정상)",
			function()
				local world = newWorld()
				local monster = addMonster(world, "M")
				local _, model = addHuman(world, "H", at(50), "Military", 1001)
				world.step(0.25)
				world.removePlayer(monster)
				world.step(2.5)
				expect(world.Detection.isDetected(model)).toBe(true)
				world.step(0.5)
				expect(world.Detection.isDetected(model)).toBe(false)
			end
		)
	end)

	t.describe("Studio 더미(Debug.Detection.IncludeDummies)", function()
		t.test(
			'켜져 있으면 Tag.CombatDummy 더미가 대상(Key "D<n>", IsVehicle = false). 죽은 더미는 아니다',
			function()
				local world = newWorld()
				addMonster(world, "M")
				local dummy = world.addDummy(at(40), 100)
				local dead = world.addDummy(at(30), 100)
				world.setHealth(dead, 0)
				world.step(0.25)
				local list = world.Detection.getDetected()
				expect(#list).toBe(1)
				expect(list[1].Instance == dummy).toBe(true)
				expect(string.sub(list[1].Id, 1, 1)).toBe("D")
				expect(list[1].IsVehicle).toBe(false)
			end
		)

		t.test("끄면 더미는 대상이 아니다", function()
			local world = newWorld({
				Debug = function(section)
					section.Detection.IncludeDummies = false
				end,
			})
			addMonster(world, "M")
			world.addDummy(at(40), 100)
			world.step(0.25)
			expect(#world.Detection.getDetected()).toBe(0)
		end)
	end)

	t.describe("Changed·getDetected·isDetected·카운터", function()
		t.test(
			"집합이 바뀔 때만 Changed 가 나가고(추가·제거), 인자는 Id 사전순 목록이다",
			function()
				local world = newWorld()
				addMonster(world, "M")
				local changes = {}
				world.Detection.Changed:Connect(function(targets)
					table.insert(changes, ids(targets))
				end)
				local _, second = addHuman(world, "H2", at(20), "Military", 1002)
				addHuman(world, "H1", at(10), "Military", 1001)
				world.step(0.25)
				expect(changes).toEqual({ { "P1001", "P1002" } })
				world.step(1) -- 변화 없음
				expect(#changes).toBe(1)
				world.setHealth(second, 0)
				world.flush()
				world.step(0.25)
				expect(changes[2]).toEqual({ "P1001" })
			end
		)

		t.test("getDetected 는 복사본이다(바꿔도 서비스 상태는 그대로)", function()
			local world = newWorld()
			addMonster(world, "M")
			addHuman(world, "H", at(10), "Military", 1001)
			world.step(0.25)
			local list = world.Detection.getDetected()
			table.remove(list, 1)
			expect(#world.Detection.getDetected()).toBe(1)
			expect(world.Detection.isDetected(nil)).toBe(false)
		end)

		t.test("틱은 TickInterval 마다(그 전의 Heartbeat 는 무시). 카운터가 쌍을 센다", function()
			local world = newWorld()
			addMonster(world, "M")
			addHuman(world, "A", at(10), "Military", 1001)
			addHuman(world, "B", at(900), "Civilian", 1002)
			world.heartbeat(0.1)
			world.heartbeat(0.1)
			expect(world.Detection.getCounters().Ticks).toBe(0)
			world.heartbeat(world.Config.Detection.TickInterval)
			local counters = world.Detection.getCounters()
			expect(counters.Ticks).toBe(1)
			expect(counters.LastSources).toBe(1)
			expect(counters.LastSubjects).toBe(2)
			expect(counters.LastActive).toBe(1)
		end)
	end)

	t.describe("Heartbeat 연결·Init", function()
		t.test("Heartbeat 연결은 하나이고 Init 을 다시 불러도 겹치지 않는다", function()
			local world = newWorld()
			local before = world.RunService.Heartbeat:Count()
			world.Services.DetectionService.Init(world.ctx)
			world.Services.DetectionService.Init(world.ctx)
			expect(world.RunService.Heartbeat:Count()).toBe(before)
			local without = ServiceWorld.new({
				services = { "FactionService", "RelationService", "MonsterService" },
				detectflight = true,
			})
			expect(without.init()).toBeNil()
			expect(before - without.RunService.Heartbeat:Count()).toBe(1)
		end)

		t.test("Init 을 다시 불러도 틱은 한 번만 돈다(대상 하나에 Changed 한 번)", function()
			local world = newWorld()
			world.Services.DetectionService.Init(world.ctx)
			addMonster(world, "M")
			addHuman(world, "H", at(10), "Military", 1001)
			local fired = 0
			world.Detection.Changed:Connect(function()
				fired += 1
			end)
			world.step(0.25)
			expect(fired).toBe(1)
			expect(world.Detection.getCounters().Ticks).toBe(1)
		end)

		t.test("FactionService·RelationService 가 없으면 Init 이 분명한 오류를 낸다", function()
			local world = ServiceWorld.new({ services = { "DetectionService" }, detectflight = true })
			local err = world.init()
			expect(err ~= nil).toBe(true)
			expect(string.find(err, "FactionService", 1, true) ~= nil).toBe(true)
		end)
	end)
end
