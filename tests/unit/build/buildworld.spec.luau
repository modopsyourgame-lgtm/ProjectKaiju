--!nonstrict
-- 시험 지원 BuildWorld 의 순수 도우미 스펙(10b단계): 리모트 이름 일치·건설 시험 자리(기본 계획의 집·기지·스폰 점에서 멀다)·simpleBase·edgePoint·스냅샷·경보 페이로드·가짜 ClanService.
-- 건설·경보 서버 시뮬레이션 스펙(buildservice_*·build_flow_sim)과 클라이언트 스펙(client_build_*)이 이 도우미를 믿고 쓰므로 도우미가 약속대로 도는지 확인한다.
-- (계약: docs/stages/stage-10b.md §3.7·§6·§9. 세계에 설치되는 부분은 serviceworld_build.spec / clientworld_build.spec.)
-- 이 스펙은 BuildService 같은 구현에 기대지 않는다.
return function(t)
	local BuildWorld = require("../../support/BuildWorld")
	local BaseWorld = require("../../support/BaseWorld")
	local CombatWorld = require("../../support/CombatWorld")
	local MonsterWorld = require("../../support/MonsterWorld")
	local VehicleWorld = require("../../support/VehicleWorld")
	local FarmWorld = require("../../support/FarmWorld")
	local expect = t.expect

	local Names = t.load("shared/Names")
	local BuildCfg = t.load("shared/Config/Build")
	local MapCfg = t.load("shared/Config/Map")

	local SITE_X, SITE_Z = BuildWorld.SITE[1], BuildWorld.SITE[2]

	-- 회전 없는 기지 Footprint 직사각형까지의 수평 최단 거리(안이면 0)
	local function rectDistance(base, x, z)
		local dx = math.max(math.abs(x - base.Center.x) - base.Footprint.w / 2, 0)
		local dz = math.max(math.abs(z - base.Center.z) - base.Footprint.d / 2, 0)
		return math.sqrt(dx * dx + dz * dz)
	end

	local function distance(x, z)
		return math.sqrt((x - SITE_X) ^ 2 + (z - SITE_Z) ^ 2)
	end

	t.describe("리모트 이름", function()
		t.test("도우미가 쓰는 이름이 Names.Remote 와 같다", function()
			expect(BuildWorld.REMOTE_GET_STATE).toBe(Names.Remote.BuildGetState)
			expect(BuildWorld.REMOTE_PLACE).toBe(Names.Remote.BuildPlace)
			expect(BuildWorld.REMOTE_REMOVE).toBe(Names.Remote.BuildRemove)
			expect(BuildWorld.REMOTE_ALARM).toBe(Names.Remote.BuildAlarm)
		end)
	end)

	t.describe("건설 시험 자리(BuildWorld.SITE)", function()
		-- 건설 시험은 "금지 반경 없는 빈 땅"을 기본 자리로 쓴다. 자리 곁 MaxDistance 안에 서서 설치해도 기지·스폰 점 금지 반경과 겹치면 안 된다.
		local reach = BuildCfg.Place.MaxDistance

		t.test(
			"모든 스폰 점(군·민간·괴수·차량)에서 SpawnKeepOut + MaxDistance 보다 멀다",
			function()
				local points = {}
				for _, faction in CombatWorld.defaultMapPlan().Spawn do
					for _, point in faction do
						table.insert(points, point)
					end
				end
				for _, point in MonsterWorld.defaultSpawnPoints() do
					table.insert(points, point)
				end
				for _, point in VehicleWorld.defaultVehiclePoints() do
					table.insert(points, point)
				end
				expect(#points).toBeGreaterThan(10)
				for _, point in points do
					expect(distance(point.x, point.z)).toBeGreaterThan(BuildCfg.Place.SpawnKeepOut + reach)
				end
			end
		)

		t.test("모든 기본 기지의 Footprint 에서 BaseKeepOut + MaxDistance 보다 멀다", function()
			local bases = BaseWorld.defaultBases()
			expect(#bases).toBe(3)
			for _, base in bases do
				expect(rectDistance(base, SITE_X, SITE_Z)).toBeGreaterThan(BuildCfg.Place.BaseKeepOut + reach)
			end
		end)

		t.test(
			"기본 건물(집·CityMid)과 겹치지 않는다(MaxDistance 와 건물 변 길이를 더해도 멀다)",
			function()
				for _, building in FarmWorld.defaultBuildings({ Map = MapCfg }) do
					local half = math.max(building.Size.w, building.Size.d)
					expect(distance(building.Center.x, building.Center.z)).toBeGreaterThan(reach + half)
				end
			end
		)
	end)

	t.describe("simpleBase", function()
		t.test("Id·Kind·Center·Yaw·Footprint 를 담고 구조물·방공 자리는 비어 있다", function()
			local base = BuildWorld.simpleBase("TestBase", 120, -40, { yaw = 90, w = 70, d = 50, kind = "Air" })
			expect(base.Id).toBe("TestBase")
			expect(base.Kind).toBe("Air")
			expect(base.Center.x).toBe(120)
			expect(base.Center.z).toBe(-40)
			expect(base.Yaw).toBe(90)
			expect(base.Footprint.w).toBe(70)
			expect(base.Footprint.d).toBe(50)
			expect(#base.Structures).toBe(0)
			expect(#base.AntiAirSlots).toBe(0)
		end)

		t.test("옵션을 생략하면 지상 기지·BuildWorld.SIMPLE_BASE_SIZE·Yaw 0", function()
			local base = BuildWorld.simpleBase("B", 0, 0)
			expect(base.Kind).toBe("Ground")
			expect(base.Footprint.w).toBe(BuildWorld.SIMPLE_BASE_SIZE[1])
			expect(base.Footprint.d).toBe(BuildWorld.SIMPLE_BASE_SIZE[2])
			expect(base.Yaw).toBe(0)
		end)

		t.test("얼려 있어 계획에 그대로 넣어도 시험 중 바뀌지 않는다", function()
			expect(table.isfrozen(BuildWorld.simpleBase("B", 0, 0))).toBe(true)
		end)
	end)

	t.describe("edgePoint: 기지 Footprint 직사각형 변 바깥의 점", function()
		local base = BuildWorld.simpleBase("B", 1000, 500, { w = 100, d = 60 })

		t.test(
			"Yaw 0: East 는 +x 쪽·West 는 -x 쪽·North 는 -z 쪽·South 는 +z 쪽, 변에서 gap 만큼",
			function()
				local x, z = BuildWorld.edgePoint(base, 10, "East")
				expect(x).toBe(1000 + 50 + 10)
				expect(z).toBe(500)
				x, z = BuildWorld.edgePoint(base, 10, "West")
				expect(x).toBe(1000 - 50 - 10)
				expect(z).toBe(500)
				x, z = BuildWorld.edgePoint(base, 10, "North")
				expect(x).toBe(1000)
				expect(z).toBe(500 - 30 - 10)
				x, z = BuildWorld.edgePoint(base, 10, "South")
				expect(x).toBe(1000)
				expect(z).toBe(500 + 30 + 10)
			end
		)

		t.test("side 를 생략하면 East", function()
			local x, z = BuildWorld.edgePoint(base, 7)
			expect(x).toBe(1000 + 50 + 7)
			expect(z).toBe(500)
		end)

		t.test(
			"그 점에서 Footprint 까지의 거리가 정확히 gap 이다(금지 반경 경계 시험용)",
			function()
				for _, side in { "East", "West", "North", "South" } do
					for _, gap in { 0, 1, 39.5, 40 } do
						local x, z = BuildWorld.edgePoint(base, gap, side)
						expect(rectDistance(base, x, z)).toBeNear(gap, 1e-9)
					end
				end
			end
		)

		t.test("기지 Yaw 만큼 돈다: Yaw 90 이면 로컬 +X(East)가 월드 -z 쪽이다", function()
			local turned = BuildWorld.simpleBase("T", 0, 0, { yaw = 90, w = 100, d = 60 })
			local x, z = BuildWorld.edgePoint(turned, 10, "East")
			expect(x).toBeNear(0, 1e-9)
			expect(z).toBeNear(-60, 1e-9)
			x, z = BuildWorld.edgePoint(turned, 10, "North") -- 로컬 -Z → 월드 -x
			expect(x).toBeNear(-40, 1e-9)
			expect(z).toBeNear(0, 1e-9)
		end)

		t.test("모르는 side·Footprint 없는 기지·비유한 gap 은 오류", function()
			expect(function()
				BuildWorld.edgePoint(base, 5, "Up")
			end).toThrow("side")
			expect(function()
				BuildWorld.edgePoint({ Center = { x = 0, z = 0 } }, 5)
			end).toThrow("Footprint")
			expect(function()
				BuildWorld.edgePoint(base, 0 / 0)
			end).toThrow("gap")
		end)
	end)

	t.describe("Build.GetState 스냅샷 표", function()
		t.test("기본값: Seq 1·빈 Counts·CooldownEndsAt 0", function()
			expect(BuildWorld.snapshot()).toEqual({ Seq = 1, Counts = {}, CooldownEndsAt = 0 })
		end)

		t.test("주어진 값을 담고 Counts 는 복사한다(원본을 나중에 바꿔도 그대로)", function()
			local counts = { Wall = 2 }
			local snapshot = BuildWorld.snapshot({ Seq = 7, Counts = counts, CooldownEndsAt = 12.5 })
			counts.Wall = 9
			expect(snapshot.Seq).toBe(7)
			expect(snapshot.Counts).toEqual({ Wall = 2 })
			expect(snapshot.CooldownEndsAt).toBe(12.5)
		end)
	end)

	t.describe("Build.Alarm 페이로드", function()
		t.test("기본 = 감압판 B1·(0, 0)·서버 시각은 호출자가 준 값", function()
			expect(BuildWorld.alarmPayload(nil, 5005)).toEqual({
				DeviceId = "B1",
				Kind = Names.BuildKind.PressurePlate,
				X = 0,
				Z = 0,
				ServerTime = 5005,
			})
			expect(BuildWorld.alarmPayload().ServerTime).toBe(0)
		end)

		t.test("주어진 필드가 기본값을 덮는다(ServerTime 도)", function()
			local payload = BuildWorld.alarmPayload(
				{ DeviceId = "B9", Kind = Names.BuildKind.Tripwire, X = 3, Z = -4, ServerTime = 7 },
				5005
			)
			expect(payload).toEqual({ DeviceId = "B9", Kind = "Tripwire", X = 3, Z = -4, ServerTime = 7 })
		end)
	end)

	t.describe("가짜 ClanService(newClanService)", function()
		local function players(...)
			local list = { ... }
			return { Players = {
				GetPlayers = function()
					return list
				end,
			} }
		end

		t.test("Name·Priority 는 진짜 ClanService 와 같다", function()
			local fake = BuildWorld.newClanService(players())
			expect(fake.Name).toBe("ClanService")
			expect(fake.Priority).toBe(48)
		end)

		t.test(
			"같은 clanId 끼리만 같은 클랜이다(클랜 없음끼리는 같은 클랜이 아니다)",
			function()
				local a, b, c, d = { Name = "a" }, { Name = "b" }, { Name = "c" }, { Name = "d" }
				local fake = BuildWorld.newClanService(players(a, b, c, d))
				fake.setClan(a, "X")
				fake.setClan(b, "X")
				fake.setClan(c, "Y")
				expect(fake.areSameClan(a, b)).toBe(true)
				expect(fake.areSameClan(b, a)).toBe(true)
				expect(fake.areSameClan(a, c)).toBe(false)
				expect(fake.areSameClan(c, d)).toBe(false)
				expect(fake.areSameClan(d, d)).toBe(false) -- 클랜이 없으면 자기 자신과도 "같은 클랜"이 아니다
				fake.setClan(b, nil)
				expect(fake.areSameClan(a, b)).toBe(false)
			end
		)

		t.test("getActiveClanId·getClanId 는 그 사람의 clanId, 없으면 nil", function()
			local a, b = {}, {}
			local fake = BuildWorld.newClanService(players(a, b))
			fake.setClan(a, "X")
			expect(fake.getActiveClanId(a)).toBe("X")
			expect(fake.getClanId(a, "Civilian")).toBe("X")
			expect(fake.getActiveClanId(b)).toBeNil()
		end)

		t.test(
			"getOnlineMembers: 접속 중인 그 클랜 사람만 접속 순서로(clanId nil 이면 빈 목록)",
			function()
				local a, b, c, left = { Name = "a" }, { Name = "b" }, { Name = "c" }, { Name = "left" }
				local world = players(a, b, c) -- left 는 접속 목록에 없다(나갔다)
				local fake = BuildWorld.newClanService(world)
				fake.setClan(a, "X")
				fake.setClan(b, "Y")
				fake.setClan(c, "X")
				fake.setClan(left, "X")
				local members = fake.getOnlineMembers("X", true)
				expect(#members).toBe(2)
				expect(members[1]).toBe(a)
				expect(members[2]).toBe(c)
				expect(#fake.getOnlineMembers("Z")).toBe(0)
				expect(#fake.getOnlineMembers(nil)).toBe(0)
			end
		)

		t.test(
			"Init: RelationService.setClanResolver 에 areSameClan 을 건다(없으면 조용히 넘어간다)",
			function()
				local fake = BuildWorld.newClanService(players())
				local given = nil
				fake.Init({
					Services = {
						RelationService = {
							setClanResolver = function(fn)
								given = fn
							end,
						},
					},
				})
				expect(given).toBe(fake.areSameClan)
				fake.Init({ Services = {} })
				fake.Init({})
			end
		)
	end)
end
