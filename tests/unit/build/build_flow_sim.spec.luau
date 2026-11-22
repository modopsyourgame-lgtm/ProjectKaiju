--!nonstrict
-- BuildService 종단 시나리오 시뮬레이션 스펙(실제 BuildService·FactionService·RelationService·ProjectileService 소스를 ServiceWorld 의 가짜 세계에서 실행, D-020). 계약: docs/stages/stage-10b.md §3.7·§6·§7·§9.
-- 사양 문장: "건설(민간인만): 벽, 경보 장치 2종 …" / "서버 권한: 건설은 서버에서만 확정한다" — 클라이언트(리모트)가 할 수 있는 것은 종류·(x, z, yaw)·철거 Id 를 보내는 일뿐이고, 결과(y·HP·소유자·쿨다운·개수·경보·수신자)는 전부 서버가 정한다.
-- 한 시나리오: 설치 → 상태 조회 → 낯선 사람이 건드려 경보(설치자·클랜원 알림) → 괴수가 벽을 부숨 → 철거 → 설치자가 나가서 정리. 리모트는 전부 world.invoke 를 거친다(서버 콜백이 yield 하면 시험 오류 = 동기 구간 위반).
-- Init 에 대기가 없는지는 정적 스펙(tests/unit/data/profile_write_window)이 잡고, 여기서는 world.init() 이 오류 없이 끝나는 것으로 확인한다.
return function(t)
	local ServiceWorld = require("../../support/ServiceWorld")
	local BuildWorld = require("../../support/BuildWorld")
	local MapWorld = require("../../support/MapWorld")
	local Vector3 = MapWorld.Vector3
	local expect = t.expect

	local Names = t.load("shared/Names")
	local BuildCfg = t.load("shared/Config/Build")
	local PLACE = BuildCfg.Place

	local SERVICES =
		{ "FactionService", "RelationService", "CombatService", "VehicleService", "ProjectileService", "BuildService" }
	local SX, SZ = BuildWorld.SITE[1], BuildWorld.SITE[2]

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

	t.describe("리모트 준비: Init 이 만든 것", function()
		t.test("Build.GetState·Place·Remove 서버 콜백과 Build.Alarm 이벤트가 Init 직후 있다", function()
			local world = newWorld()
			for _, name in { Names.Remote.BuildGetState, Names.Remote.BuildPlace, Names.Remote.BuildRemove } do
				expect(world.remote(name)).never.toBeNil()
				expect(world.remote(name).OnServerInvoke).never.toBeNil()
			end
			expect(world.remote(Names.Remote.BuildAlarm)).never.toBeNil()
			expect(world.remote(Names.Remote.BuildAlarm).ClassName).toBe("RemoteEvent")
		end)

		t.test("서비스 이름·우선순위·시그널은 모듈 로드 시점에 있다", function()
			local world = ServiceWorld.new({ services = SERVICES, build = true })
			local service = world.Services.BuildService
			expect(service.Name).toBe("BuildService")
			expect(service.Priority).toBe(88)
			for _, name in { "Placed", "Removed", "Alarmed", "Damaged" } do
				expect(service[name]).never.toBeNil() -- Init 전에도 :Connect 할 수 있다
				expect(service[name].Connect).never.toBeNil()
			end
		end)
	end)

	t.describe("한 사람의 하루: 설치 → 경보 → 파괴 → 철거 → 이탈", function()
		t.test(
			"리모트만으로 끝까지 흘러가고 각 단계의 서버 장부·알림·신호가 맞는다",
			function()
				local world = newWorld()
				local owner = world.addBuilder("A")
				local friend = world.addBuilder("F", 0, 100)
				local stranger = world.addSoldier("S", 6, 200)
				world.setClan(owner, "ClanA")
				world.setClan(friend, "ClanA")
				local service = world.buildService()
				local placed, removed = record(service.Placed), record(service.Removed)

				-- ① 상태 조회: 아무것도 없다
				local state = world.buildGetState(owner)
				expect(state.Counts).toEqual({ Wall = 0, PressurePlate = 0, Tripwire = 0, Refinery = 0 })
				expect(state.CooldownEndsAt).toBe(0)

				-- ② 설치 3 종(리모트가 보내는 값은 종류·x·z·yaw 뿐)
				local wall = select(3, world.buildPlace(owner, "Wall", SX + 6, SZ, 0))
				wait(world)
				local plate = select(3, world.buildPlace(owner, "PressurePlate", SX + 6, SZ + 12, 0))
				wait(world)
				local wire = select(3, world.buildPlace(owner, "Tripwire", SX + 6, SZ - 14, 0))
				expect({ wall, plate, wire }).toEqual({ "B1", "B2", "B3" })
				expect(#placed).toBe(3)
				local after = world.buildGetState(owner)
				expect(after.Counts).toEqual({ Wall = 1, PressurePlate = 1, Tripwire = 1, Refinery = 0 })
				expect(after.CooldownEndsAt).toBeGreaterThan(world.workspace:GetServerTimeNow())
				expect(after.Seq).toBeGreaterThan(state.Seq)

				-- ③ 낯선 사람이 트립와이어를 넘는다: 설치자와 클랜원에게 알림, 낯선 사람에게는 없음
				world.clearBuildSends()
				world.crossPath(stranger, SX + 6, SZ - 24, SX + 6, SZ - 4)
				expect(#world.buildAlarmsTo(owner)).toBe(1)
				expect(#world.buildAlarmsTo(friend)).toBe(1)
				expect(#world.buildAlarmsTo(stranger)).toBe(0)
				expect(world.buildAlarmsTo(friend)[1].DeviceId).toBe(wire)
				expect(world.buildAlarmsTo(friend)[1].Kind).toBe("Tripwire")

				-- ④ 괴수가 벽을 부순다(공격력 100 × 1.5 = 150 씩, 벽 HP 600 → 4 번)
				local monster = world.addBuildMonster(SX + 6, SZ + 40)
				for _ = 1, 4 do
					world.monsterAttack(monster, {
						Origin = Vector3.new(SX + 6, world.buildGroundY() + 15, SZ + 8),
						Range = 12, -- 벽(앞 7.25)만 닿고 뒤의 감압판·앞쪽 멀리 트립와이어는 닿지 않는다
						AttackDamage = BuildCfg.Structures.Wall.Hp / 4 / BuildCfg.Melee.DamageMultiplier,
					})
				end
				expect(world.buildService().getStructure(wall)).toBeNil()
				expect(removed[1]).toEqual({ wall, "Wall", owner.UserId, "Destroyed" })
				expect(world.buildGetState(owner).Counts.Wall).toBe(0)

				-- ⑤ 남의 것은 못 지우고 내 것은 지운다
				world.standAt(friend, SX + 6, SZ + 20)
				expect({ world.buildRemove(friend, plate) }).toEqual({ false, "NotOwner" })
				expect({ world.buildRemove(owner, plate) }).toEqual({ true, "Ok" })
				expect(removed[2][4]).toBe("Demolished")

				-- ⑥ 설치자가 나가면 남은 것(트립와이어)도 사라지고 더는 울리지 않는다
				world.removePlayer(owner)
				expect(removed[3]).toEqual({ wire, "Tripwire", owner.UserId, "OwnerLeft" })
				expect(#world.structures()).toBe(0)
				world.clearBuildSends()
				world.crossPath(stranger, SX + 6, SZ - 24, SX + 6, SZ - 4)
				expect(#world.buildSends()).toBe(0)
				expect(#world.buildModels()).toBe(0)
			end
		)
	end)

	t.describe("서버 권한: 클라이언트가 결과를 정하지 못한다", function()
		t.test("리모트 인자에 y·HP·소유자·크기를 끼워 보내도 무시된다", function()
			local world = newWorld()
			local owner = world.addBuilder("A")
			local victim = world.addBuilder("V", 0, 100)
			local ok, code, id =
				world.buildPlace(owner, "Wall", SX + 6, SZ, 0, 9999, 1, victim.UserId, { 100, 100, 100 })
			expect({ ok, code }).toEqual({ true, "Ok" })
			local info = world.buildService().getStructure(id)
			expect(info.OwnerUserId).toBe(owner.UserId)
			expect(info.Hp).toBe(BuildCfg.Structures.Wall.Hp)
			expect(info.Box.MinY).toBeNear(world.buildGroundY(), 1e-9)
			expect(info.Box.W).toBe(BuildCfg.Structures.Wall.Footprint.w)
			expect(world.buildModel(id):GetAttribute(Names.Attr.OwnerUserId)).toBe(owner.UserId)
		end)

		t.test(
			"남의 건설물을 철거하려 해도·존재하지 않는 Id 를 보내도 장부는 그대로다",
			function()
				local world = newWorld()
				local owner = world.addBuilder("A")
				local other = world.addBuilder("B", 0, 5)
				local id = select(3, world.buildPlace(owner, "Wall", SX + 6, SZ, 0))
				expect({ world.buildRemove(other, id) }).toEqual({ false, "NotOwner" })
				expect({ world.buildRemove(other, "B999") }).toEqual({ false, "NotFound" })
				expect({ world.buildRemove(other, 123) }).toEqual({ false, "Invalid" })
				expect(world.buildService().getStructure(id)).never.toBeNil()
			end
		)

		t.test("민간인이 아니면 어떤 호출도 장부를 바꾸지 못한다(군인·괴수)", function()
			local world = newWorld()
			local soldier = world.addSoldier("S")
			local _, _, monster = world.addBuildMonster(SX, SZ + 50)
			for _, who in { soldier, monster } do
				expect((world.buildPlace(who, "Wall", SX + 6, SZ, 0))).toBe(false)
				expect({ world.buildRemove(who, "B1") }).toEqual({ false, "WrongFaction" })
				expect(world.buildGetState(who)).toBeNil()
				world.stepBuildTime(1)
			end
			expect(#world.structures()).toBe(0)
		end)

		t.test(
			"Build.Place 호출 제한(2/초·여유 4): 한꺼번에 퍼부으면 초과분은 응답이 없다(nil)",
			function()
				local world = newWorld()
				local player = world.addBuilder("A")
				local answered = 0
				for _ = 1, 8 do
					if world.buildPlace(player, "Nope", SX, SZ, 0) ~= nil then
						answered += 1
					end
				end
				expect(answered).toBeLessThan(8) -- 일부는 서버 콜백까지 오지 못했다
				expect(answered).toBeGreaterThan(0)
				world.stepBuildTime(2)
				expect(world.buildPlace(player, "Nope", SX, SZ, 0)).toBe(false) -- 시간이 지나면 다시 응답한다
			end
		)

		t.test(
			"모든 리모트 콜백이 동기 구간이다(yield 없음) — 설치·철거·조회·경보·피해 한 바퀴",
			function()
				local world = newWorld()
				local owner = world.addBuilder("A")
				local stranger = world.addSoldier("S", 6, 200)
				local id = select(3, world.buildPlace(owner, "PressurePlate", SX + 6, SZ, 0))
				world.buildGetState(owner)
				world.crossPath(stranger, SX + 6 - 20, SZ, SX + 6 + 20, SZ)
				world.buildService().damageStructure(id, 1, { Kind = "Melee" })
				expect({ world.buildRemove(owner, id) }).toEqual({ true, "Ok" })
			end
		)
	end)
end
