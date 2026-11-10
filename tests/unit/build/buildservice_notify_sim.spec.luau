--!nonstrict
-- BuildService 경보 알림 시뮬레이션 스펙(실제 BuildService·FactionService·RelationService 소스를 ServiceWorld 의 가짜 세계에서 실행, D-020). 계약: docs/stages/stage-10b.md §3.7 알림·§6 Build.Alarm·§9, 결정 D-272.
-- 사양 문장: "경보가 울리면 설치자와 같은 클랜원에게 알림과 소리를 보낸다." — 수신자 = 설치자 + 같은 클랜 온라인 멤버(클랜이 없으면 설치자만), 수신자별 NotifyMinInterval 이상 간격(도배 방지),
--   페이로드 { DeviceId, Kind, X, Z, ServerTime }(소리는 클라이언트가 Config.Build.Alarm.Sounds 로 낸다 — 서버는 소리를 모른다), Alarmed 신호는 알림 전송 직전.
-- 발동 판정은 buildservice_alarm_sim. 토스트·소리 표시는 클라이언트 시험(client_build_alarm_sim).
-- 주의: toEqual 은 가짜 Instance(빈 표)끼리 항상 같다고 보므로 인스턴스 비교는 toBe 로 한다.
return function(t)
	local ServiceWorld = require("../../support/ServiceWorld")
	local BuildWorld = require("../../support/BuildWorld")
	local expect = t.expect

	local BuildCfg = t.load("shared/Config/Build")
	local PLACE = BuildCfg.Place
	local ALARM = BuildCfg.Alarm

	local SERVICES =
		{ "FactionService", "RelationService", "CombatService", "VehicleService", "ProjectileService", "BuildService" }
	local SX, SZ = BuildWorld.SITE[1], BuildWorld.SITE[2]
	local PX, PZ = SX + 6, SZ -- 첫 감압판
	local TX, TZ = SX + 6, SZ + 20 -- 트립와이어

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

	local function put(world, owner, kind, x, z)
		wait(world)
		world.standAt(owner, x, z + 8)
		local ok, code, id = world.buildPlace(owner, kind, x, z, 0)
		expect({ ok, code }).toEqual({ true, "Ok" })
		return id
	end

	-- 낯선 사람 stranger 가 (x, z) 에 서서 점검 한 번 → 거기 있는 장치를 울린다
	local function trigger(world, stranger, x, z)
		world.standAt(stranger, x, z)
		world.stepBuild()
	end

	-- 설치자 O + 같은 클랜(ClanA) 친구 F1·F2 + 다른 클랜(ClanB) R + 클랜 없는 L, 감압판 하나, 낯선 사람 S(진영 Military)
	local function clanWorld(extra)
		local world = newWorld(extra)
		local owner = world.addBuilder("O")
		local friend1 = world.addBuilder("F1", 0, 60)
		local friend2 = world.addBuilder("F2", 0, 90)
		local rival = world.addBuilder("R", 0, 120)
		local loner = world.addBuilder("L", 0, 150)
		for _, player in { owner, friend1, friend2 } do
			world.setClan(player, "ClanA")
		end
		world.setClan(rival, "ClanB")
		local plate = put(world, owner, "PressurePlate", PX, PZ)
		local stranger = world.addSoldier("S", 6, 200)
		world.clearBuildSends()
		return world,
			{ Owner = owner, Friend1 = friend1, Friend2 = friend2, Rival = rival, Loner = loner, Stranger = stranger },
			plate
	end

	t.describe("수신자: 설치자 + 같은 클랜 온라인 멤버만", function()
		t.test(
			"클랜원 모두와 설치자에게 한 번씩, 다른 클랜·클랜 없는 사람·낯선 사람에게는 가지 않는다",
			function()
				local world, who, plate = clanWorld()
				trigger(world, who.Stranger, PX, PZ)
				for _, player in { who.Owner, who.Friend1, who.Friend2 } do
					expect(#world.buildAlarmsTo(player)).toBe(1)
				end
				for _, player in { who.Rival, who.Loner, who.Stranger } do
					expect(#world.buildAlarmsTo(player)).toBe(0)
				end
				expect(#world.buildSends()).toBe(3)
				expect(world.buildCounters().AlarmNotices).toBe(3)
				expect(world.buildAlarmsTo(who.Owner)[1].DeviceId).toBe(plate)
			end
		)

		t.test("설치자가 클랜 목록에도 들어 있어도 한 번만 받는다(중복 제거)", function()
			local world, who = clanWorld()
			trigger(world, who.Stranger, PX, PZ)
			expect(#world.buildAlarmsTo(who.Owner)).toBe(1)
		end)

		t.test("클랜이 없으면 설치자에게만 간다", function()
			local world = newWorld()
			local owner = world.addBuilder("O")
			local other = world.addBuilder("X", 0, 60)
			put(world, owner, "PressurePlate", PX, PZ)
			local stranger = world.addSoldier("S", 6, 200)
			trigger(world, stranger, PX, PZ)
			expect(#world.buildAlarmsTo(owner)).toBe(1)
			expect(#world.buildAlarmsTo(other)).toBe(0)
			expect(#world.buildSends()).toBe(1)
		end)

		t.test("나간 클랜원에게는 보내지 않는다(온라인 멤버만) — 오류 없이", function()
			local world, who = clanWorld()
			world.removePlayer(who.Friend2)
			trigger(world, who.Stranger, PX, PZ)
			expect(#world.buildAlarmsTo(who.Owner)).toBe(1)
			expect(#world.buildAlarmsTo(who.Friend1)).toBe(1)
			expect(#world.buildAlarmsTo(who.Friend2)).toBe(0)
			expect(#world.buildSends()).toBe(2)
		end)

		t.test("같은 클랜의 낯선 사람이 밟으면 발동 자체가 안 된다(알림도 없음)", function()
			local world, who = clanWorld()
			trigger(world, who.Friend1, PX, PZ)
			expect(#world.buildSends()).toBe(0)
			expect(world.buildCounters().AlarmTriggers).toBe(0)
		end)

		t.test(
			"다른 클랜의 설치자가 두면 그 클랜원에게만 간다(장치마다 설치자 기준)",
			function()
				local world, who = clanWorld()
				wait(world)
				world.standAt(who.Rival, TX, TZ + 8)
				local ok = world.buildPlace(who.Rival, "Tripwire", TX, TZ, 0)
				expect(ok).toBe(true)
				world.clearBuildSends()
				world.standAt(who.Stranger, TX, TZ - 10)
				world.stepBuild()
				world.standAt(who.Stranger, TX, TZ + 10)
				world.stepBuild()
				expect(#world.buildAlarmsTo(who.Rival)).toBe(1)
				expect(#world.buildAlarmsTo(who.Owner)).toBe(0) -- ClanA 는 ClanB 장치와 무관
				expect(world.buildAlarmsTo(who.Rival)[1].Kind).toBe("Tripwire")
			end
		)
	end)

	t.describe("페이로드: { DeviceId, Kind, X, Z, ServerTime } 뿐(소리 정보 없음)", function()
		t.test("감압판: 종류·장치 중심 좌표·서버 시각", function()
			local world, who, plate = clanWorld()
			local before = world.workspace:GetServerTimeNow()
			trigger(world, who.Stranger, PX, PZ)
			local payload = world.buildAlarmsTo(who.Owner)[1]
			expect(payload.DeviceId).toBe(plate)
			expect(payload.Kind).toBe("PressurePlate")
			expect(payload.X).toBeNear(PX, 1e-9)
			expect(payload.Z).toBeNear(PZ, 1e-9)
			expect(payload.ServerTime).toBeGreaterThan(before - 1e-9)
			expect(payload.ServerTime).toBeLessThan(world.workspace:GetServerTimeNow() + 1e-9)
			local keys = {}
			for key in payload do
				table.insert(keys, key)
			end
			table.sort(keys)
			expect(keys).toEqual({ "DeviceId", "Kind", "ServerTime", "X", "Z" })
		end)

		t.test("트립와이어는 Kind Tripwire 와 선 중심 좌표", function()
			local world = newWorld()
			local owner = world.addBuilder("O")
			put(world, owner, "Tripwire", TX, TZ)
			local stranger = world.addSoldier("S", 6, 10)
			world.clearBuildSends()
			world.crossPath(stranger, TX, TZ - 10, TX, TZ + 10)
			local payload = world.buildAlarmsTo(owner)[1]
			expect(payload.Kind).toBe("Tripwire")
			expect(payload.X).toBeNear(TX, 1e-9)
			expect(payload.Z).toBeNear(TZ, 1e-9)
		end)

		t.test(
			"수신자마다 따로 만든 표다(한 수신자 표를 고쳐도 다른 수신자 것에 영향 없다)",
			function()
				local world, who = clanWorld()
				trigger(world, who.Stranger, PX, PZ)
				local first = world.buildAlarmsTo(who.Owner)[1]
				local second = world.buildAlarmsTo(who.Friend1)[1]
				expect(first).never.toBe(second)
				first.X = 0
				expect(second.X).toBeNear(PX, 1e-9)
			end
		)

		t.test(
			"Alarmed 신호는 알림 전송 직전에 나간다(그 시점에 Build.Alarm 은 아직 0 건)",
			function()
				local world, who, plate = clanWorld()
				local seen = {}
				world.buildService().Alarmed:Connect(function(ownerUserId, deviceId, kind)
					table.insert(seen, { #world.buildSends(), ownerUserId, deviceId, kind })
				end)
				trigger(world, who.Stranger, PX, PZ)
				expect(seen).toEqual({ { 0, who.Owner.UserId, plate, "PressurePlate" } })
				expect(#world.buildSends()).toBe(3)
			end
		)
	end)

	t.describe(
		"수신자별 간격: NotifyMinInterval 안에 또 울려도 같은 수신자에게는 보내지 않는다",
		function()
			-- 감압판 둘(PX, PZ)·(PX + 12, PZ), 낯선 사람 둘이 번갈아 밟는다
			local function twoPlates(world, who)
				local second = put(world, who.Owner, "PressurePlate", PX + 12, PZ)
				world.clearBuildSends()
				return second
			end

			t.test(
				"간격 안의 둘째 경보는 모든 수신자에게 막히고(Throttled) Alarmed 는 나간다",
				function()
					local world, who = clanWorld()
					twoPlates(world, who)
					local second = world.addSoldier("S2", 6, 260)
					local alarmed = record(world.buildService().Alarmed)
					trigger(world, who.Stranger, PX, PZ) -- 첫 경보: 3 명에게
					world.standAt(who.Stranger, PX + 60, PZ + 60) -- 발판에서 비켜선다
					world.stepBuildTime(ALARM.NotifyMinInterval - 1) -- 간격 안
					trigger(world, second, PX + 12, PZ) -- 둘째 장치가 울린다
					expect(#alarmed).toBe(2)
					expect(#world.buildSends()).toBe(3) -- 둘째는 아무에게도 안 감
					expect(world.buildCounters().AlarmNotices).toBe(3)
					expect(world.buildCounters().AlarmThrottled).toBe(3)
				end
			)

			t.test("간격이 지나면(경계 포함) 다시 보낸다", function()
				local world, who = clanWorld()
				twoPlates(world, who)
				local second = world.addSoldier("S2", 6, 260)
				trigger(world, who.Stranger, PX, PZ)
				world.standAt(who.Stranger, PX + 60, PZ + 60)
				world.stepBuildTime(ALARM.NotifyMinInterval - 0.25) -- 직전 알림 이후 정확히 NotifyMinInterval - 0.25(둘째 틱이 3.0 초째가 되도록)
				world.standAt(second, PX + 12, PZ)
				world.stepBuild()
				expect(#world.buildSends()).toBe(6) -- 3 + 3: now - last >= NotifyMinInterval 이면 보낸다
				expect(world.buildCounters().AlarmThrottled).toBe(0)
			end)

			t.test(
				"수신자별로 센다: 서로 다른 설치자의 장치가 한 틱에 같이 울리면 각자 자기 알림을 받는다",
				function()
					local world = newWorld()
					local first = world.addBuilder("A")
					local second = world.addBuilder("B", 0, 60)
					put(world, first, "PressurePlate", PX, PZ)
					put(world, second, "PressurePlate", PX + 12, PZ)
					local stranger = world.addSoldier("S", 6, 200)
					world.clearBuildSends()
					world.crossPath(stranger, PX - 8, PZ, PX + 20, PZ) -- 한 틱에 두 장치를 지난다
					expect(#world.buildAlarmsTo(first)).toBe(1)
					expect(#world.buildAlarmsTo(second)).toBe(1)
					expect(world.buildCounters().AlarmThrottled).toBe(0)
				end
			)

			t.test(
				"한 설치자의 두 장치가 한 틱에 같이 울리면 그 설치자는 한 번만 받는다",
				function()
					local world, who = clanWorld()
					twoPlates(world, who)
					world.crossPath(who.Stranger, PX - 8, PZ, PX + 20, PZ)
					expect(#world.buildAlarmsTo(who.Owner)).toBe(1)
					expect(world.buildCounters().AlarmTriggers).toBe(2)
					expect(world.buildCounters().AlarmThrottled).toBe(3) -- 둘째 장치의 수신자 3 명이 막혔다
				end
			)

			t.test(
				"같은 장치는 쿨다운 뒤 다시 울리면 다시 알린다(간격 NotifyMinInterval 은 이미 지났다)",
				function()
					local world, who = clanWorld()
					trigger(world, who.Stranger, PX, PZ)
					world.stepBuildTime(ALARM.DeviceCooldown) -- 쿨다운 끝, 낯선 사람은 계속 발판 위
					expect(#world.buildAlarmsTo(who.Owner)).toBe(2)
					expect(#world.buildSends()).toBe(6)
				end
			)
		end
	)
end
