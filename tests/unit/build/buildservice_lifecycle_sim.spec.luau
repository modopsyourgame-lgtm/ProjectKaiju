--!nonstrict
-- BuildService 철거·수명 시뮬레이션 스펙(실제 BuildService·FactionService·RelationService 소스를 ServiceWorld 의 가짜 세계에서 실행, D-020). 계약: docs/stages/stage-10b.md §3.7 철거·정리·Net·§6 Build.Remove/Build.GetState·§9, 결정 D-270.
-- 사양 문장: "철거는 설치자만" / "설치자가 나가거나 진영을 바꾸면 그의 건설물 전부 제거(사망은 유지), 영속 저장 없음" / 맵 재생성(MapService.Ready)이면 전부 정리(멱등) / Init 을 다시 불러도 연결이 겹치지 않는다.
-- 설치 검증은 buildservice_place_sim, 피해·HP 0 제거는 buildservice_damage_sim.
-- 주의: toEqual 은 가짜 Instance(빈 표)끼리 항상 같다고 보므로 인스턴스 비교는 toBe 로 한다.
return function(t)
	local ServiceWorld = require("../../support/ServiceWorld")
	local BuildWorld = require("../../support/BuildWorld")
	local MapWorld = require("../../support/MapWorld")
	local Vector3 = MapWorld.Vector3
	local expect = t.expect

	local BuildCfg = t.load("shared/Config/Build")
	local PLACE = BuildCfg.Place
	local CODE = t.load("shared/Logic/BuildPlacement").RemoveCode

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

	-- 설치자 곁(SX + 6, SZ + dz)에 벽을 하나 세운다. 돌려주는 값: 건설물 Id
	local function wall(world, player, dz)
		wait(world)
		local ok, code, id = world.buildPlace(player, "Wall", SX + 6, SZ + (dz or 0), 0)
		expect({ ok, code }).toEqual({ true, "Ok" })
		return id
	end

	-- 한 사람이 벽 2·감압판 1·트립와이어 1 을 세운 세계(설치자 A, 구경꾼 B 는 멀리서 따로 벽 1)
	local function furnished(world)
		local a = world.addBuilder("A")
		local b = world.addBuilder("B", 0, 200)
		local ids = {
			wall(world, a, 0),
			wall(world, a, 12),
		}
		wait(world)
		table.insert(ids, (select(3, world.buildPlace(a, "PressurePlate", SX + 6, SZ - 10, 0))))
		wait(world)
		table.insert(ids, (select(3, world.buildPlace(a, "Tripwire", SX + 6, SZ + 20, 0))))
		local other = wall(world, b, 200)
		return a, b, ids, other
	end

	t.describe("철거: 설치자만, 사거리 안에서(Build.Remove)", function()
		t.test(
			"설치자는 (true, Ok): 모델·격자·장부에서 사라지고 Removed(Demolished)가 나간다",
			function()
				local world = newWorld()
				local player = world.addBuilder("A")
				local id = wall(world, player)
				local model = world.buildModel(id)
				local removed = record(world.buildService().Removed)
				expect({ world.buildRemove(player, id) }).toEqual({ true, "Ok" })
				expect(world.isDestroyed(model)).toBe(true)
				expect(world.buildModel(id)).toBeNil()
				expect(world.buildService().getStructure(id)).toBeNil()
				expect(removed).toEqual({ { id, "Wall", player.UserId, "Demolished" } })
				expect(world.buildCounters().Removed).toBe(1)
				expect(world.buildCounters().Structures).toBe(0)
				expect(world.buildGetState(player).Counts.Wall).toBe(0)
			end
		)

		t.test("철거한 자리에 다시 세울 수 있다(격자에서도 지워졌다)", function()
			local world = newWorld()
			local player = world.addBuilder("A")
			local id = wall(world, player)
			world.buildRemove(player, id)
			expect(wall(world, player)).toBe("B2")
		end)

		t.test("남의 건설물은 NotOwner(같은 클랜이어도) — 건설물은 그대로", function()
			local world = newWorld()
			local owner = world.addBuilder("A")
			local friend = world.addBuilder("B", 0, 5)
			world.setClan(owner, "ClanA")
			world.setClan(friend, "ClanA")
			local id = wall(world, owner)
			expect({ world.buildRemove(friend, id) }).toEqual({ false, CODE.NotOwner })
			expect(world.buildService().getStructure(id)).never.toBeNil()
			expect(world.buildCounters().RemoveRejected.NotOwner).toBe(1)
			expect(world.buildCounters().Removed).toBe(0)
		end)

		t.test("군인은 WrongFaction, 죽은 사람은 NotAlive, 없는 Id 는 NotFound", function()
			local world = newWorld()
			local owner, ownerModel = world.addBuilder("A")
			local soldier = world.addSoldier("S", 0, 5)
			local id = wall(world, owner)
			expect({ world.buildRemove(soldier, id) }).toEqual({ false, CODE.WrongFaction })
			expect({ world.buildRemove(owner, "B99") }).toEqual({ false, CODE.NotFound })
			ownerModel:FindFirstChildOfClass("Humanoid").Health = 0
			expect({ world.buildRemove(owner, id) }).toEqual({ false, CODE.NotAlive })
			expect(world.buildService().getStructure(id)).never.toBeNil()
		end)

		t.test("검사 순서: Invalid → WrongFaction → NotAlive → NotFound → NotOwner → TooFar", function()
			local world = newWorld()
			local owner = world.addBuilder("A")
			local other = world.addBuilder("B", 0, 200)
			local soldier = world.addSoldier("S", 0, 5)
			local id = wall(world, owner)
			expect({ world.buildRemove(soldier, 42) }).toEqual({ false, CODE.Invalid }) -- 모양이 먼저
			expect({ world.buildRemove(soldier, "B99") }).toEqual({ false, CODE.WrongFaction }) -- 진영이 존재 여부보다 먼저
			expect({ world.buildRemove(other, "B99") }).toEqual({ false, CODE.NotFound }) -- 존재가 소유보다 먼저
			expect({ world.buildRemove(other, id) }).toEqual({ false, CODE.NotOwner }) -- 소유가 거리보다 먼저(둘 다 어긋남)
		end)

		t.test("Id 모양이 어긋나면 Invalid(숫자·빈 문자열·너무 긴 문자열·nil)", function()
			local world = newWorld()
			local player = world.addBuilder("A")
			for _, bad in { 42, "", string.rep("B", BuildCfg.Client.MaxIdLength + 1), { "B1" }, false } do
				world.stepBuildTime(1)
				expect({ world.buildRemove(player, bad) }).toEqual({ false, CODE.Invalid })
			end
			expect({ world.buildRemove(player) }).toEqual({ false, CODE.Invalid })
		end)

		t.test(
			"사거리: 건설물 중심까지 수평 Remove.MaxDistance 까지 통과(경계 포함), 넘으면 TooFar",
			function()
				local world = newWorld()
				local player = world.addBuilder("A")
				local id = wall(world, player) -- 중심 (SX + 6, SZ)
				local limit = BuildCfg.Remove.MaxDistance
				world.standAt(player, SX + 6 + limit + 0.5, SZ)
				expect({ world.buildRemove(player, id) }).toEqual({ false, CODE.TooFar })
				world.standAt(player, SX + 6 + limit, SZ)
				expect({ world.buildRemove(player, id) }).toEqual({ true, "Ok" })
			end
		)

		t.test("철거는 설치 쿨다운과 무관하다(설치 직후에도 철거된다)", function()
			local world = newWorld()
			local player = world.addBuilder("A")
			local id = wall(world, player)
			expect({ world.buildRemove(player, id) }).toEqual({ true, "Ok" })
		end)
	end)

	t.describe("이탈: 설치자가 서버를 나가면 그의 건설물 전부 제거", function()
		t.test(
			"나간 사람의 건설물만 모델·장부에서 사라지고 Removed(OwnerLeft)가 건설물마다 나간다",
			function()
				local world = newWorld()
				local a, _, ids, other = furnished(world)
				local removed = record(world.buildService().Removed)
				local models = {}
				for _, id in ids do
					models[id] = world.buildModel(id)
				end
				world.removePlayer(a)
				expect(#world.structures(a)).toBe(0)
				for _, id in ids do
					expect(world.isDestroyed(models[id])).toBe(true)
					expect(world.buildModel(id)).toBeNil()
				end
				expect(world.buildService().getStructure(other)).never.toBeNil() -- 다른 사람의 것은 남는다
				expect(#removed).toBe(#ids)
				for _, entry in removed do
					expect(entry[4]).toBe("OwnerLeft")
					expect(entry[3]).toBe(a.UserId)
				end
				expect(world.buildCounters().Devices).toBe(0) -- 경보 장치 캐시도 비었다
				expect(world.buildCounters().Structures).toBe(1)
			end
		)

		t.test("같은 사용자가 다시 들어오면 빈 손으로 시작한다(영속 저장 없음)", function()
			local world = newWorld()
			local first = world.addBuilder("A")
			wall(world, first)
			world.removePlayer(first)
			local again = world.addPlayer("A", first.UserId)
			world.addHuman(again, { faction = "Civilian", position = world.buildRoot(SX, SZ) })
			expect(#world.structures(again)).toBe(0)
			expect(world.buildGetState(again).Counts.Wall).toBe(0)
		end)

		t.test("건설물이 없는 사람이 나가도 아무 일도 없다", function()
			local world = newWorld()
			local player = world.addBuilder("A")
			local removed = record(world.buildService().Removed)
			world.removePlayer(player)
			expect(#removed).toBe(0)
		end)
	end)

	t.describe("진영 전환: 민간인이 아니게 되면 전부 제거(Removed Faction)", function()
		t.test("군인으로 전환하면 모델·장부·경보 장치가 사라진다", function()
			local world = newWorld()
			local a, _, ids, other = furnished(world)
			local removed = record(world.buildService().Removed)
			expect({ world.select(a, "Military") }).toEqual({ true, "Ok" })
			expect(#world.structures(a)).toBe(0)
			for _, id in ids do
				expect(world.buildModel(id)).toBeNil()
			end
			expect(#removed).toBe(#ids)
			for _, entry in removed do
				expect(entry[4]).toBe("Faction")
			end
			expect(world.buildCounters().Devices).toBe(0)
			expect(world.buildService().getStructure(other)).never.toBeNil()
		end)

		t.test("다시 민간인이 돼도 이전 건설물은 돌아오지 않는다", function()
			local world = newWorld()
			local a = world.addBuilder("A")
			wall(world, a)
			world.select(a, "Military")
			world.select(a, "Civilian")
			expect(#world.structures(a)).toBe(0)
		end)

		t.test("같은 진영을 다시 고르는 것(Same)은 아무것도 지우지 않는다", function()
			local world = newWorld()
			local a = world.addBuilder("A")
			wall(world, a)
			world.select(a, "Civilian")
			expect(#world.structures(a)).toBe(1)
		end)
	end)

	t.describe("사망은 유지: 죽어도 건설물은 그대로(건설물은 파밍품이 아니다)", function()
		t.test(
			"사망 뒤에도 장부·모델이 남고 다시 태어나면 철거·개수 상한이 이어진다",
			function()
				local world = newWorld()
				local a, aModel = world.addBuilder("A")
				local id = wall(world, a)
				local removed = record(world.buildService().Removed)
				aModel:FindFirstChildOfClass("Humanoid").Health = 0
				expect(#world.structures(a)).toBe(1)
				expect(world.buildModel(id)).never.toBeNil()
				expect(#removed).toBe(0)
				world.addHuman(a, { faction = "Civilian", position = world.buildRoot(SX, SZ) })
				expect(world.buildGetState(a).Counts.Wall).toBe(1) -- 개수는 이어진다
				expect({ world.buildRemove(a, id) }).toEqual({ true, "Ok" })
			end
		)
	end)

	t.describe(
		"맵 재생성(MapService.Ready): 모든 건설물을 Map 으로 지우고 정적 자료를 다시 만든다",
		function()
			t.test("모든 소유자의 건설물이 사라지고 Id 번호는 이어진다", function()
				local world = newWorld()
				local a, b, ids, other = furnished(world)
				local removed = record(world.buildService().Removed)
				world.regenerateMap()
				expect(#world.structures()).toBe(0)
				expect(#world.buildModels()).toBe(0)
				expect(#removed).toBe(#ids + 1)
				for _, entry in removed do
					expect(entry[4]).toBe("Map")
				end
				expect(world.buildService().getStructure(other)).toBeNil()
				expect(world.buildGetState(a).Counts.Wall).toBe(0)
				expect(world.buildGetState(b).Counts.Wall).toBe(0)
				wait(world)
				expect(wall(world, a)).toBe("B6") -- 5 개를 세웠으므로
			end)

			t.test(
				"Ready 를 여러 번 받아도 안전하다(멱등) / 맵 생성 실패(false)도 정리한다",
				function()
					local world = newWorld()
					local a = world.addBuilder("A")
					wall(world, a)
					world.regenerateMap()
					world.regenerateMap()
					expect(#world.structures()).toBe(0)
					wall(world, a)
					world.fakes.MapService.Ready:Fire(false)
					expect(#world.structures()).toBe(0)
				end
			)

			t.test("맵이 다시 만들어지면 겹침 질의용 정적 자료도 새 계획을 따른다", function()
				local world = newWorld({
					config = {
						Debug = function(section)
							section.Build.IgnoreKeepOut = true
						end,
					},
				})
				local a = world.addBuilder("A")
				local hq = world.structureCenter("BaseA/Hq")
				world.standAt(a, hq.X + 20, hq.Z)
				expect((select(2, world.buildPlace(a, "PressurePlate", hq.X, hq.Z, 0)))).toBe("Blocked")
				world.regenerateMap({ BuildWorld.simpleBase("Elsewhere", SX + 800, SZ + 800, { w = 20, d = 20 }) })
				wait(world)
				expect((select(2, world.buildPlace(a, "PressurePlate", hq.X, hq.Z, 0)))).toBe("Ok")
			end)
		end
	)

	t.describe("서비스 수명: clearOwner·Init 재호출·getStructures", function()
		t.test(
			"clearOwner(소유자, 이유): 그 소유자만 지우고 지운 수를 돌려준다(Removed 에 그 이유)",
			function()
				local world = newWorld()
				local a, _, ids = furnished(world)
				local removed = record(world.buildService().Removed)
				expect(world.buildService().clearOwner(a.UserId, "Server")).toBe(#ids)
				expect(#world.structures(a)).toBe(0)
				expect(#world.structures()).toBe(1)
				for _, entry in removed do
					expect(entry[4]).toBe("Server")
				end
				expect(world.buildService().clearOwner(a.UserId, "Server")).toBe(0) -- 두 번째는 할 일이 없다
				expect(world.buildService().clearOwner(424242, "Server")).toBe(0)
			end
		)

		t.test("getStructures 는 Id 번호 순(B2 가 B10 앞)이고 소유자로 거른다", function()
			local world = newWorld({
				config = {
					Build = function(section)
						section.Limits.PerPlayerKind.Wall = 12
					end,
				},
			})
			local a = world.addBuilder("A")
			for index = 1, 10 do
				wait(world)
				world.standAt(a, SX, SZ + index * 10)
				expect((world.buildPlace(a, "Wall", SX + 6, SZ + index * 10, 0))).toBe(true)
			end
			local list = world.buildService().getStructures()
			expect(#list).toBe(10)
			expect(list[2].Id).toBe("B2")
			expect(list[10].Id).toBe("B10")
			expect(#world.buildService().getStructures(a.UserId)).toBe(10)
			expect(#world.buildService().getStructures(1)).toBe(0)
		end)

		t.test(
			"Init 을 다시 불러도 연결이 겹치지 않는다(경보 점검 1 틱 = 점검 1 회, 피해 신호 1 회), 이전 모델은 치워진다",
			function()
				local world = newWorld()
				local a = world.addBuilder("A")
				local before = wall(world, a)
				local model = world.buildModel(before)
				local service = world.buildService()
				service.Init(world.ctx)
				service.Init(world.ctx)
				service.Start(world.ctx)
				expect(world.isDestroyed(model)).toBe(true) -- 다시 Init 하면 이전 상태를 비운다
				expect(#world.structures()).toBe(0)
				wait(world)
				local plate = select(3, world.buildPlace(a, "PressurePlate", SX + 6, SZ, 0))
				expect(plate).toBe("B2") -- Id 번호는 Init 뒤에도 이어진다
				local scans = service.getCounters().AlarmScans
				world.stepBuild(1)
				expect(service.getCounters().AlarmScans).toBe(scans + 1) -- 누적기 연결이 하나다
				-- 괴수 근접 연결도 하나다: 한 번 치면 한 번만 깎인다
				local monster = world.addBuildMonster(SX + 6, SZ + 30)
				world.monsterAttack(monster, {
					Origin = Vector3.new(SX + 6, world.buildGroundY() + 15, SZ + 8),
					Range = 30,
					AttackDamage = 20,
				})
				expect(service.getStructure(plate).Hp).toBe(
					BuildCfg.Structures.PressurePlate.Hp - 20 * BuildCfg.Melee.DamageMultiplier
				)
				expect(service.getCounters().Damaged).toBe(1)
			end
		)
	end)

	t.describe("Build.GetState: 내 종류별 개수·쿨다운(민간인·살아 있을 때만)", function()
		t.test(
			"Counts(모든 종류, 0 포함)·CooldownEndsAt(마지막 성공 설치 + Cooldown)·Seq 단조 증가",
			function()
				local world = newWorld()
				local player = world.addBuilder("A")
				local first = world.buildGetState(player)
				expect(first.Counts).toEqual({ Wall = 0, PressurePlate = 0, Tripwire = 0, Refinery = 0 })
				expect(first.CooldownEndsAt).toBe(0)
				wait(world)
				local now = world.workspace:GetServerTimeNow()
				world.buildPlace(player, "Wall", SX + 6, SZ, 0)
				local second = world.buildGetState(player)
				expect(second.Counts).toEqual({ Wall = 1, PressurePlate = 0, Tripwire = 0, Refinery = 0 })
				expect(second.CooldownEndsAt).toBeNear(now + PLACE.Cooldown, 1e-6)
				expect(second.Seq).toBeGreaterThan(first.Seq)
				expect(world.buildGetState(player).Seq).toBeGreaterThan(second.Seq)
			end
		)

		t.test("남의 건설물은 내 개수에 세지 않는다 / 인자는 무시된다", function()
			local world = newWorld()
			local a = world.addBuilder("A")
			local b = world.addBuilder("B", 0, 100)
			wall(world, a)
			expect(world.buildGetState(b, "A", 1, 2).Counts.Wall).toBe(0)
			expect(world.buildGetState(a).Counts.Wall).toBe(1)
		end)

		t.test("군인·괴수·죽은 사람·진영 없는 사람은 nil", function()
			local world = newWorld()
			local soldier = world.addSoldier("S")
			local _, _, monster = world.addBuildMonster(SX + 50, SZ)
			local dead, deadModel = world.addBuilder("D", 0, 30)
			local nobody = world.addPlayer("N")
			deadModel:FindFirstChildOfClass("Humanoid").Health = 0
			for _, who in { soldier, monster, dead, nobody } do
				world.stepBuildTime(1)
				expect(world.buildGetState(who)).toBeNil()
			end
		end)

		t.test("Service.getSnapshot 도 같은 규칙이다(서버 코드용)", function()
			local world = newWorld()
			local player = world.addBuilder("A")
			expect(world.buildService().getSnapshot(player).Counts.Wall).toBe(0)
			local soldier = world.addSoldier("S")
			expect(world.buildService().getSnapshot(soldier)).toBeNil()
		end)
	end)
end
