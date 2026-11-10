--!nonstrict
-- BuildService 경보 점검 시뮬레이션 스펙(실제 BuildService·FactionService·RelationService 소스를 ServiceWorld 의 가짜 세계에서 실행, D-020). 계약: docs/stages/stage-10b.md §3.7 경보 점검·§9, 결정 D-271·D-272.
-- 사양 문장: "경보 장치 2종(밟으면 울리는 감압판, 지나가면 울리는 레이저 트립와이어)" — 서버 낮은 빈도 점검(Heartbeat 누적기 하나)이 직전·현재 위치 선분(swept)으로 판정:
--   감압판 = 발판(후보 반경만큼 부풀림)을 밟으면, 트립와이어 = 선을 가로지를 때만(서 있다고 다시 울리지 않음) / 설치자·같은 클랜원은 발동시키지 않음 / 장치마다 재발동 쿨다운 /
--   순간이동(부활·전송)은 선분을 잇지 않음 / 비행 중인 괴수 제외 / 후보 종류별 몸 크기·높이 / 비용: 장치가 없으면 점검 생략, 근처 후보만 질의(Checked).
-- 알림 수신자·간격은 buildservice_notify_sim.
-- 주의: toEqual 은 가짜 Instance(빈 표)끼리 항상 같다고 보므로 인스턴스 비교는 toBe 로 한다.
return function(t)
	local ServiceWorld = require("../../support/ServiceWorld")
	local BuildWorld = require("../../support/BuildWorld")
	local MapWorld = require("../../support/MapWorld")
	local Vector3 = MapWorld.Vector3
	local expect = t.expect

	local Names = t.load("shared/Names")
	local BuildCfg = t.load("shared/Config/Build")
	local PLACE = BuildCfg.Place
	local ALARM = BuildCfg.Alarm
	local PLATE = BuildCfg.Structures.PressurePlate.Footprint
	local WIRE = BuildCfg.Structures.Tripwire
	local HUMAN = ALARM.Candidates.Human

	local SERVICES =
		{ "FactionService", "RelationService", "CombatService", "VehicleService", "ProjectileService", "BuildService" }
	local SX, SZ = BuildWorld.SITE[1], BuildWorld.SITE[2]
	local PX, PZ = SX + 6, SZ -- 감압판 중심
	local TX, TZ = SX + 6, SZ + 20 -- 트립와이어 중심(선은 월드 X 방향, 길이 = Footprint.w - 2 × PostInset)
	local HALF_WIRE = WIRE.Footprint.w / 2 - WIRE.PostInset

	local function newWorld(extra)
		local opts = { services = SERVICES, build = true }
		for key, value in extra or {} do
			opts[key] = value
		end
		local world = ServiceWorld.new(opts)
		expect(world.init()).toBeNil()
		world.start()
		return world
	end

	local function wait(world)
		world.stepBuildTime(PLACE.Cooldown + 0.5)
	end

	local function record(signal)
		local list = {}
		signal:Connect(function(...)
			table.insert(list, { ... })
		end)
		return list
	end

	-- 설치자가 (x, z + 8) 에 서서 (x, z) 에 짓는다. 돌려주는 값: 건설물 Id
	local function put(world, owner, kind, x, z)
		wait(world)
		world.standAt(owner, x, z + 8)
		local ok, code, id = world.buildPlace(owner, kind, x, z, 0)
		expect({ ok, code }).toEqual({ true, "Ok" })
		return id
	end

	-- 설치자 + 감압판 하나(PX, PZ)가 있는 세계. 돌려주는 값: 세계, 설치자, 감압판 Id, Alarmed 기록
	local function plateWorld(extra)
		local world = newWorld(extra)
		local owner = world.addBuilder("O")
		local id = put(world, owner, "PressurePlate", PX, PZ)
		return world, owner, id, record(world.buildService().Alarmed)
	end

	-- 설치자 + 트립와이어 하나(TX, TZ)
	local function wireWorld(extra)
		local world = newWorld(extra)
		local owner = world.addBuilder("O")
		local id = put(world, owner, "Tripwire", TX, TZ)
		return world, owner, id, record(world.buildService().Alarmed)
	end

	-- (SX + dx, SZ + dz) 에 서 있는 민간인(이름 name)
	local function walker(world, name, dx, dz)
		local player, model = world.addBuilder(name, dx, dz)
		return player, model
	end

	t.describe("감압판: 밟으면 울린다(발판 + 후보 반경, 선분 판정)", function()
		t.test(
			"틱 사이에 달려서 발판을 가로질러도 놓치지 않는다(직전·현재 선분) — Alarmed 한 번",
			function()
				local world, owner, plate, alarmed = plateWorld()
				local runner = walker(world, "R", -24, 0) -- 발판 왼쪽 30 studs
				world.crossPath(runner, PX - 30, PZ, PX + 30, PZ) -- 한 틱에 60 studs 를 지나쳐 발판 건너편에 선다
				expect(#alarmed).toBe(1)
				expect(alarmed[1][1]).toBe(owner.UserId)
				expect(alarmed[1][2]).toBe(plate)
				expect(alarmed[1][3]).toBe("PressurePlate")
				expect(alarmed[1][4].X).toBeNear(PX, 1e-9)
				expect(alarmed[1][4].Z).toBeNear(PZ, 1e-9)
				expect(alarmed[1][5]).toBe(runner)
				expect(world.buildCounters().AlarmTriggers).toBe(1)
			end
		)

		t.test("발판에서 멀리 떨어진 곳을 지나가면 울리지 않는다", function()
			local world, _, _, alarmed = plateWorld()
			local runner = walker(world, "R", -24, 20)
			world.crossPath(runner, PX - 30, PZ + 20, PX + 30, PZ + 20) -- 발판에서 20 떨어진 평행선
			expect(#alarmed).toBe(0)
		end)

		t.test("발판 가장자리 + 후보 반경 안은 울리고 밖은 울리지 않는다(정지 중)", function()
			local world, _, _, alarmed = plateWorld()
			local half = PLATE.w / 2
			local inside = walker(world, "In", 6 + half + HUMAN.Radius - 0.2, 20) -- 반경 안쪽(바깥으로 반경만큼 부풀린 직사각형 안)
			world.standAt(inside, PX + half + HUMAN.Radius - 0.2, PZ)
			world.stepBuild()
			expect(#alarmed).toBe(1)
			world.standAt(inside, PX + 30, PZ + 30) -- 안쪽이던 사람이 비켜선다
			local outside = walker(world, "Out", 6 + half + HUMAN.Radius + 0.4, 40)
			world.standAt(outside, PX + half + HUMAN.Radius + 0.4, PZ) -- 반경 바로 밖
			world.stepBuildTime(ALARM.DeviceCooldown + 1) -- 쿨다운이 끝나 다시 울릴 수 있는 상태
			expect(#alarmed).toBe(1) -- 밖에 선 사람은 울리지 못한다
			world.standAt(outside, PX + half + HUMAN.Radius - 0.4, PZ) -- 반경 안으로 들어선다
			world.stepBuild()
			expect(#alarmed).toBe(2)
		end)

		t.test(
			"서 있기만 해도 울린다(발판 위 정지) — 쿨다운 동안은 다시 울리지 않고 끝나면 다시 울린다",
			function()
				local world, _, _, alarmed = plateWorld()
				local standing = walker(world, "S", 6, 0)
				world.standAt(standing, PX + 1, PZ + 1)
				world.stepBuild()
				expect(#alarmed).toBe(1)
				world.stepBuildTime(ALARM.DeviceCooldown - 0.5) -- 아직 쿨다운 중
				expect(#alarmed).toBe(1)
				world.stepBuildTime(1) -- 쿨다운이 지났다
				expect(#alarmed).toBe(2)
				expect(world.buildCounters().AlarmTriggers).toBe(2)
			end
		)

		t.test(
			"높이: 발판 윗면 + ReachAbove 까지 울리고 그 위나 ReachBelow 아래는 울리지 않는다",
			function()
				local world, _, _, alarmed = plateWorld()
				local mover = walker(world, "M", 6, 0)
				local ground = world.buildGroundY()
				local top = ground + PLATE.h
				-- 같은 높이로 옆에서 발판 위로 걸어 들어온다(접촉 높이 = 그 높이)
				local function approach(y)
					world.standAt(mover, PX + 30, PZ, y)
					world.stepBuild()
					world.standAt(mover, PX, PZ, y)
					world.stepBuild()
					world.standAt(mover, PX + 30, PZ, y) -- 다음 시도를 위해 다시 비켜선다
					world.stepBuild()
				end
				approach(top + HUMAN.ReachAbove + 1)
				expect(#alarmed).toBe(0) -- 너무 높다(공중)
				approach(ground - HUMAN.ReachBelow - 1)
				expect(#alarmed).toBe(0) -- 너무 낮다(땅속)
				approach(top + HUMAN.ReachAbove - 0.5)
				expect(#alarmed).toBe(1) -- 허용 높이 안
			end
		)

		t.test("죽은 캐릭터·진영 없는 사람은 후보가 아니다", function()
			local world, _, _, alarmed = plateWorld()
			local dead, deadModel = walker(world, "D", 6, 0)
			deadModel:FindFirstChildOfClass("Humanoid").Health = 0
			world.standAt(dead, PX, PZ)
			world.stepBuild(2)
			expect(#alarmed).toBe(0)
			local nobody = world.addPlayer("Nobody") -- 진영도 캐릭터도 없다
			world.stepBuild()
			expect(#alarmed).toBe(0)
			expect(nobody.Character).toBeNil()
		end)

		t.test("군인도 발동시킨다(설치자·같은 클랜원만 제외)", function()
			local world, _, _, alarmed = plateWorld()
			local soldier = world.addSoldier("S", 6, 0)
			world.standAt(soldier, PX, PZ)
			world.stepBuild()
			expect(#alarmed).toBe(1)
			expect(alarmed[1][5]).toBe(soldier)
		end)

		t.test("장치마다 따로 울린다: 두 감압판을 한 틱에 지나면 둘 다 울린다", function()
			local world, owner, plate, alarmed = plateWorld()
			local second = put(world, owner, "PressurePlate", PX + 12, PZ)
			local runner = walker(world, "R", -24, 0)
			world.crossPath(runner, PX - 30, PZ, PX + 40, PZ)
			expect(#alarmed).toBe(2)
			expect(alarmed[1][2]).toBe(plate) -- Id 순
			expect(alarmed[2][2]).toBe(second)
		end)
	end)

	t.describe(
		"트립와이어: 선을 가로지를 때만 울린다(서 있어도 다시 울리지 않는다)",
		function()
			t.test("선을 가로지르면 울린다(두 기둥 사이)", function()
				local world, owner, wire, alarmed = wireWorld()
				local runner = walker(world, "R", 6, 10)
				world.crossPath(runner, TX, TZ - 10, TX, TZ + 10)
				expect(#alarmed).toBe(1)
				expect(alarmed[1][1]).toBe(owner.UserId)
				expect(alarmed[1][2]).toBe(wire)
				expect(alarmed[1][3]).toBe("Tripwire")
				expect(alarmed[1][5]).toBe(runner)
			end)

			t.test(
				"선의 한쪽에서만 움직이면(평행·접근) 울리지 않는다 / 선 위에서 떠나도 울리지 않는다",
				function()
					local world, _, _, alarmed = wireWorld()
					local walkerA = walker(world, "A", 6, 12)
					world.crossPath(walkerA, TX - 20, TZ - 3, TX + 20, TZ - 3) -- 선과 평행, 앞쪽(−Z)
					world.crossPath(walkerA, TX, TZ - 10, TX, TZ - 1) -- 선 앞까지 다가갔다가 멈춘다
					expect(#alarmed).toBe(0)
					local onLine = walker(world, "L", 6, 20)
					world.standAt(onLine, TX, TZ) -- 선 바로 위
					world.stepBuild()
					world.standAt(onLine, TX, TZ + 10) -- 선에서 뒤쪽으로 떠난다: 반대편으로 가로지른 것이 아니다
					world.stepBuild()
					expect(#alarmed).toBe(0)
				end
			)

			t.test(
				"가로지른 뒤 건너편에 서 있어도 다시 울리지 않는다(쿨다운이 끝난 뒤에도)",
				function()
					local world, _, _, alarmed = wireWorld()
					local runner = walker(world, "R", 6, 10)
					world.crossPath(runner, TX, TZ - 10, TX, TZ + 10)
					expect(#alarmed).toBe(1)
					world.stepBuildTime(ALARM.DeviceCooldown * 3)
					expect(#alarmed).toBe(1)
				end
			)

			t.test(
				"선 끝은 후보 반경만큼 연장되어 울린다 / 그보다 멀리 비켜 지나가면 울리지 않는다",
				function()
					local world, _, _, alarmed = wireWorld()
					local beyond = walker(world, "B", 6, 10)
					local endX = TX + HALF_WIRE
					world.crossPath(beyond, endX + HUMAN.Radius + 1, TZ - 10, endX + HUMAN.Radius + 1, TZ + 10) -- 기둥 + 반경 밖
					expect(#alarmed).toBe(0)
					local near = walker(world, "N", 6, 10)
					world.crossPath(near, endX + HUMAN.Radius - 0.5, TZ - 10, endX + HUMAN.Radius - 0.5, TZ + 10) -- 기둥 + 반경 안
					expect(#alarmed).toBe(1)
				end
			)

			t.test(
				"높이: 선 높이(윗면) + ReachAbove 를 넘어 날아 지나가면 울리지 않는다",
				function()
					local world, _, _, alarmed = wireWorld()
					local flyer = walker(world, "F", 6, 10)
					local ceiling = world.buildGroundY() + WIRE.Footprint.h + HUMAN.ReachAbove + 2
					world.standAt(flyer, TX, TZ - 10, ceiling)
					world.stepBuild()
					world.standAt(flyer, TX, TZ + 10, ceiling)
					world.stepBuild()
					expect(#alarmed).toBe(0)
				end
			)

			t.test(
				"회전한 트립와이어: yaw 90 이면 선이 월드 Z 방향이라 X 방향으로 가로질러야 울린다",
				function()
					local world = newWorld()
					local owner = world.addBuilder("O")
					wait(world)
					world.standAt(owner, TX + 8, TZ)
					local ok, _, id = world.buildPlace(owner, "Tripwire", TX, TZ, 90)
					expect(ok).toBe(true)
					local alarmed = record(world.buildService().Alarmed)
					local runner = walker(world, "R", 9, 10)
					world.crossPath(runner, TX + 3, TZ - 10, TX + 3, TZ + 10) -- 선과 평행하게(선에서 3 떨어져) 달린다 → 울리지 않는다
					expect(#alarmed).toBe(0)
					world.crossPath(runner, TX + 10, TZ, TX - 10, TZ) -- 선(월드 Z 방향)을 X 방향으로 가로지른다
					expect(#alarmed).toBe(1)
					expect(alarmed[1][2]).toBe(id)
				end
			)
		end
	)

	t.describe("설치자·같은 클랜원은 발동시키지 않는다", function()
		t.test(
			"설치자 본인이 밟아도 울리지 않고, 쿨다운도 쓰지 않는다(바로 다음 낯선 사람이 울린다)",
			function()
				local world, owner, _, alarmed = plateWorld()
				world.standAt(owner, PX, PZ)
				world.stepBuild(3)
				expect(#alarmed).toBe(0)
				local stranger = walker(world, "X", 6, 0)
				world.standAt(stranger, PX, PZ)
				world.stepBuild()
				expect(#alarmed).toBe(1)
				expect(alarmed[1][5]).toBe(stranger)
			end
		)

		t.test("같은 클랜원은 울리지 않고 다른 클랜·클랜 없는 사람은 울린다", function()
			local world, owner, _, alarmed = plateWorld()
			local friend = walker(world, "F", 6, 20)
			local rival = walker(world, "R", 6, 30)
			local loner = walker(world, "L", 6, 40)
			world.setClan(owner, "ClanA")
			world.setClan(friend, "ClanA")
			world.setClan(rival, "ClanB")
			world.standAt(friend, PX, PZ)
			world.stepBuild(2)
			expect(#alarmed).toBe(0)
			world.standAt(friend, PX + 40, PZ + 40)
			world.standAt(rival, PX, PZ)
			world.stepBuild()
			expect(#alarmed).toBe(1)
			expect(alarmed[1][5]).toBe(rival)
			world.standAt(rival, PX + 40, PZ + 40) -- 다른 클랜이 비켜서고
			world.stepBuildTime(ALARM.DeviceCooldown + 1) -- 쿨다운이 끝난 뒤
			world.standAt(loner, PX, PZ) -- 클랜 없는 사람이 밟는다
			world.stepBuild()
			expect(#alarmed).toBe(2)
			expect(alarmed[2][5]).toBe(loner)
		end)

		t.test(
			"설치자가 같은 발판에 서 있어도 낯선 사람이 있으면 낯선 사람 때문에 울린다",
			function()
				local world, owner, _, alarmed = plateWorld()
				local stranger = walker(world, "X", 6, 20)
				world.standAt(owner, PX, PZ)
				world.standAt(stranger, PX + 1, PZ)
				world.stepBuild()
				expect(#alarmed).toBe(1)
				expect(alarmed[1][5]).toBe(stranger)
			end
		)

		t.test(
			"클랜원 판정은 설치자 기준이다(구경꾼끼리 같은 클랜이어도 설치자와 다르면 울린다)",
			function()
				local world, owner, _, alarmed = plateWorld()
				local one = walker(world, "One", 6, 20)
				local two = walker(world, "Two", 6, 30)
				world.setClan(one, "ClanB")
				world.setClan(two, "ClanB")
				world.setClan(owner, "ClanA")
				world.standAt(one, PX, PZ)
				world.stepBuild()
				expect(#alarmed).toBe(1)
			end
		)
	end)

	t.describe("장치 쿨다운(DeviceCooldown × Debug.Build.AlarmCooldownScale)", function()
		t.test("쿨다운 동안 다른 사람이 밟아도 울리지 않는다(장치마다)", function()
			local world, _, _, alarmed = plateWorld()
			local first = walker(world, "A", 6, 20)
			local second = walker(world, "B", 6, 30)
			world.standAt(first, PX, PZ)
			world.stepBuild()
			expect(#alarmed).toBe(1)
			world.standAt(first, PX + 40, PZ + 40)
			world.standAt(second, PX, PZ)
			world.stepBuildTime(ALARM.DeviceCooldown - 1)
			expect(#alarmed).toBe(1)
			world.stepBuildTime(1.5)
			expect(#alarmed).toBe(2)
			expect(alarmed[2][5]).toBe(second)
		end)

		t.test(
			"AlarmCooldownScale 이 쿨다운에 곱해진다(0.25 → 2 초) / 잘못된 값은 1 로 본다",
			function()
				local function scaled(scale)
					local world, _, _, list = plateWorld({
						config = {
							Debug = function(section)
								section.Build.AlarmCooldownScale = scale
							end,
						},
					})
					local stander = walker(world, "S", 6, 0)
					world.standAt(stander, PX, PZ)
					world.stepBuild()
					return world, list
				end
				local world, alarmed = scaled(0.25)
				expect(#alarmed).toBe(1)
				world.stepBuildTime(ALARM.DeviceCooldown * 0.25 - 0.5) -- 쿨다운 2 초가 끝나기 직전
				expect(#alarmed).toBe(1)
				world.stepBuildTime(0.75)
				expect(#alarmed).toBe(2)
				-- 음수·NaN 배율은 규칙을 깨지 않게 1 로 본다
				for _, bad in { -3, 0 / 0, math.huge } do
					local world2, list2 = scaled(bad)
					world2.stepBuildTime(ALARM.DeviceCooldown - 1)
					expect(#list2).toBe(1)
					world2.stepBuildTime(1.5)
					expect(#list2).toBe(2)
				end
			end
		)
	end)

	t.describe(
		"순간이동 보정: 한 점검 사이 TeleportDistance 넘게 움직이면 선분을 잇지 않는다",
		function()
			t.test(
				"TeleportDistance 안이면 이어서 발판을 지나갔다고 본다 / 넘으면(부활·전송) 안 본다",
				function()
					local world, _, _, alarmed = plateWorld()
					local limit = ALARM.TeleportDistance
					local half = limit / 2 - 1 -- 발판 양쪽 half 씩: 이동 거리 2 × half = limit - 2 < limit
					local near = walker(world, "Near", 6 - half, 0)
					world.crossPath(near, PX - half, PZ, PX + half, PZ)
					expect(#alarmed).toBe(1)
					world.standAt(near, PX + 200, PZ + 200) -- 발판에서 멀리 비켜서고 쿨다운이 끝나기를 기다린다
					world.stepBuildTime(ALARM.DeviceCooldown + 1)
					local before = #alarmed
					local far = limit / 2 + 1 -- 이동 거리 limit + 2 > limit
					local jumper = walker(world, "Jumper", 6 - far, 0)
					world.crossPath(jumper, PX - far, PZ, PX + far, PZ)
					expect(#alarmed).toBe(before) -- 점프로 보아 선분을 잇지 않았다(도착점은 발판 밖)
				end
			)

			t.test(
				"죽었다 다시 태어나면 죽기 전 위치와 선분을 잇지 않는다(가까운 부활 자리라도)",
				function()
					local world, _, _, alarmed = plateWorld()
					local runner, model = walker(world, "R", -24, 0)
					world.standAt(runner, PX - 20, PZ)
					world.stepBuild() -- 발판 왼쪽에 서 있는 것이 기록된다
					model:FindFirstChildOfClass("Humanoid").Health = 0
					world.stepBuild() -- 죽은 동안 직전 위치 기록이 지워진다
					world.addHuman(runner, { faction = "Civilian", position = world.buildRoot(PX + 20, PZ) })
					world.stepBuild() -- 발판 오른쪽에서 태어남: 죽기 전 위치와 이으면 발판을 가로지른 것처럼 보인다
					expect(#alarmed).toBe(0)
				end
			)
		end
	)

	t.describe("괴수: 몸이 커서 더 멀리서 닿고, 비행 중이면 후보가 아니다", function()
		t.test("지상 괴수는 발판을 밟으면 울린다(Monster 반경 · 높은 루트)", function()
			local world, _, _, alarmed = plateWorld()
			local model, _, player = world.addBuildMonster(PX, PZ)
			expect(model).never.toBeNil()
			world.stepBuild()
			expect(#alarmed).toBe(1)
			expect(alarmed[1][5]).toBe(player)
		end)

		t.test("괴수 반경은 인간보다 커서 발판 가장자리에서 더 멀리 서도 울린다", function()
			local world, _, _, alarmed = plateWorld()
			local monsterReach = ALARM.Candidates.Monster.Radius
			local half = PLATE.w / 2
			expect(monsterReach).toBeGreaterThan(HUMAN.Radius)
			world.addBuildMonster(PX + half + monsterReach - 0.5, PZ) -- 인간이라면 닿지 않는 거리
			world.stepBuild()
			expect(#alarmed).toBe(1)
		end)

		t.test(
			"비행 중인 괴수는 후보가 아니다(IgnoreFlyingMonsters) — 착륙하면 후보가 된다",
			function()
				local world, _, _, alarmed = plateWorld()
				local model = world.addBuildMonster(PX, PZ, { flying = true })
				world.stepBuild(3)
				expect(#alarmed).toBe(0)
				model:SetAttribute(Names.Attr.MonsterFlying, false)
				world.stepBuild()
				expect(#alarmed).toBe(1)
			end
		)

		t.test("IgnoreFlyingMonsters = false 면 비행 중인 괴수도 후보다", function()
			local world, _, _, alarmed = plateWorld({
				config = {
					Build = function(section)
						section.Alarm.IgnoreFlyingMonsters = false
					end,
				},
			})
			world.addBuildMonster(PX, PZ, { flying = true })
			world.stepBuild()
			expect(#alarmed).toBe(1)
		end)

		t.test("괴수가 트립와이어를 가로질러도 울린다", function()
			local world, _, _, alarmed = wireWorld()
			local _, _, player = world.addBuildMonster(TX, TZ - 12)
			world.standAt(player, TX, TZ - 12, world.buildGroundY() + 15)
			world.stepBuild()
			world.standAt(player, TX, TZ + 12, world.buildGroundY() + 15)
			world.stepBuild()
			expect(#alarmed).toBe(1)
			expect(alarmed[1][5]).toBe(player)
		end)
	end)

	t.describe(
		"점검 비용: 장치가 없으면 생략하고 근처 후보만 질의한다(전수 비교 없음)",
		function()
			t.test(
				"장치가 없으면 점검을 하지 않는다(AlarmScans 0) — 설치하면 시작한다",
				function()
					local world = newWorld()
					local owner = world.addBuilder("O")
					walker(world, "R", 40, 0)
					world.stepBuild(10)
					expect(world.buildCounters().AlarmScans).toBe(0)
					put(world, owner, "PressurePlate", PX, PZ)
					local scans = world.buildCounters().AlarmScans
					world.stepBuild(4)
					expect(world.buildCounters().AlarmScans).toBe(scans + 4)
				end
			)

			t.test(
				"장치가 없는 동안에도 직전 위치는 갱신된다(나중에 설치돼도 그 위치에서 이어진다)",
				function()
					local world = newWorld()
					local owner = world.addBuilder("O")
					local runner = walker(world, "R", -24, 0)
					world.standAt(runner, PX - 30, PZ)
					world.stepBuild(3) -- 장치가 없는 동안 (PX - 30, PZ) 가 기록된다
					put(world, owner, "PressurePlate", PX, PZ) -- put 의 대기 중에도 제자리
					world.standAt(runner, PX + 30, PZ)
					world.stepBuild()
					expect(world.buildCounters().AlarmTriggers).toBe(1)
				end
			)

			t.test(
				"먼 후보는 질의에 잡히지 않는다: Checked 는 근처 (장치, 후보) 쌍만 센다",
				function()
					local world, _, _, alarmed = plateWorld()
					for index = 1, 5 do
						walker(world, "Far" .. index, 200 + index * 30, 300) -- 장치에서 수백 studs 밖
					end
					local checkedBefore = world.buildCounters().AlarmChecked
					world.stepBuild(5)
					expect(world.buildCounters().AlarmChecked).toBe(checkedBefore) -- 먼 후보 5 명은 한 번도 비교되지 않았다
					expect(#alarmed).toBe(0)
					local near = walker(world, "Near", 6, 20)
					world.standAt(near, PX + 5, PZ) -- 후보 선분이 장치 질의 범위(발판 + 최대 반경)에 걸리지만 발판(반경 포함 3) 밖
					world.stepBuild()
					expect(world.buildCounters().AlarmChecked).toBe(checkedBefore + 1)
					expect(#alarmed).toBe(0)
				end
			)

			t.test(
				"설치자(제외 대상)는 질의에 잡혀도 비교하지 않는다(Checked 에 세지 않는다)",
				function()
					local world, owner = plateWorld()
					world.standAt(owner, PX, PZ)
					local before = world.buildCounters().AlarmChecked
					world.stepBuild(3)
					expect(world.buildCounters().AlarmChecked).toBe(before)
				end
			)

			t.test("쿨다운 중인 장치는 후보와 비교하지 않는다", function()
				local world, _, _, alarmed = plateWorld()
				local stander = walker(world, "S", 6, 0)
				world.standAt(stander, PX, PZ)
				world.stepBuild()
				expect(#alarmed).toBe(1)
				local checked = world.buildCounters().AlarmChecked
				world.stepBuild(4) -- 쿨다운 중(8 초)
				expect(world.buildCounters().AlarmChecked).toBe(checked)
			end)

			t.test(
				"Heartbeat 누적기 하나: CheckInterval 이 찰 때만 점검한다(짧은 프레임은 모은다)",
				function()
					local world = newWorld()
					local owner = world.addBuilder("O")
					put(world, owner, "PressurePlate", PX, PZ)
					local scans = world.buildCounters().AlarmScans
					world.step(0.1, 0.1)
					world.step(0.1, 0.1)
					expect(world.buildCounters().AlarmScans).toBe(scans) -- 0.2 < 0.25
					world.step(0.1, 0.1)
					expect(world.buildCounters().AlarmScans).toBe(scans + 1)
				end
			)
		end
	)

	t.describe("철거·파괴된 장치는 더 울리지 않는다", function()
		t.test("철거한 감압판은 밟아도 울리지 않는다", function()
			local world, owner, plate, alarmed = plateWorld()
			world.standAt(owner, PX, PZ + 8)
			expect(world.buildRemove(owner, plate)).toBe(true)
			local stander = walker(world, "S", 6, 0)
			world.standAt(stander, PX, PZ)
			world.stepBuild(3)
			expect(#alarmed).toBe(0)
			expect(world.buildCounters().Devices).toBe(0)
		end)

		t.test(
			"설치자가 나가면 그 장치는 사라져 울리지 않는다(나간 뒤 점검은 장치가 없다)",
			function()
				local world, owner, _, alarmed = plateWorld()
				local stander = walker(world, "S", 6, 0)
				world.removePlayer(owner)
				world.standAt(stander, PX, PZ)
				world.stepBuild(3)
				expect(#alarmed).toBe(0)
			end
		)
	end)
end
