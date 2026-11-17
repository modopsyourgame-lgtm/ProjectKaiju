--!nonstrict
-- BuildService 설치 시뮬레이션 스펙(실제 BuildService·FactionService·RelationService 소스를 ServiceWorld 의 가짜 세계에서 실행, D-020). 계약: docs/stages/stage-10b.md §3.7 설치·§6 Build.Place·§9, 결정 D-267·D-268·D-270.
-- 사양 문장: "건설(민간인만)" / "군대는 건설과 개조를 할 수 없다" / "서버 권한: 건설은 서버에서만 확정한다" — 군인·괴수·죽은 사람·준비 전·먼 거리·쿨다운·개수 상한 거절(장부·월드 불변),
--   클라이언트가 y·HP·소유자를 정하지 못함(인자는 종류·x·z·yaw 뿐, y 는 서버 지면 Raycast), 지면·물·경사·높이 차·기지 곁·스폰 점 곁·겹침·벽 캐릭터 끼임 거절, 방향은 YawStep 배수로.
-- 철거·수명(이탈·진영·사망·맵 재생성)은 buildservice_lifecycle_sim, 피해는 buildservice_damage_sim, 경보는 buildservice_alarm_sim·buildservice_notify_sim.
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

	local SERVICES =
		{ "FactionService", "RelationService", "CombatService", "VehicleService", "ProjectileService", "BuildService" }
	local SX, SZ = BuildWorld.SITE[1], BuildWorld.SITE[2]
	local CODE = t.load("shared/Logic/BuildPlacement").Code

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

	-- 건설 자리(SX, SZ) 기준 상대 좌표로 설치 요청
	local function place(world, player, kind, dx, dz, yaw)
		return world.buildPlace(player, kind, SX + dx, SZ + dz, yaw or 0)
	end

	-- 쿨다운·호출 제한이 풀리도록 시간을 흘린다
	local function wait(world)
		world.stepBuildTime(PLACE.Cooldown + 0.5)
	end

	local function near(vector, x, y, z)
		expect(vector.X).toBeNear(x, 1e-6)
		expect(vector.Y).toBeNear(y, 1e-6)
		expect(vector.Z).toBeNear(z, 1e-6)
	end

	local function record(signal)
		local list = {}
		signal:Connect(function(...)
			table.insert(list, { ... })
		end)
		return list
	end

	-- 거절은 장부·월드를 바꾸지 않는다(건설물 0, 모델 0, 설치 카운터 0)
	local function expectUntouched(world)
		expect(#world.structures()).toBe(0)
		expect(#world.buildModels()).toBe(0)
		expect(world.buildCounters().Placed).toBe(0)
	end

	t.describe("설치 성공: 서버가 모델·Attribute·태그·장부를 확정한다", function()
		t.test("벽: (true, Ok, B1) · Workspace.PlayerBuilds 아래 Model · Attribute·태그·앵커", function()
			local world = newWorld()
			local player = world.addBuilder("A")
			local placed = record(world.buildService().Placed)
			local ok, code, id = place(world, player, "Wall", 6, 0)
			expect(ok).toBe(true)
			expect(code).toBe("Ok")
			expect(id).toBe("B1")
			local model = world.buildModel("B1")
			expect(model.Parent).toBe(world.buildFolder())
			expect(model.Parent.Name).toBe(Names.Folder.PlayerBuilds)
			expect(model.Parent.Parent).toBe(world.workspace)
			expect(model:GetAttribute(Names.Attr.BuildId)).toBe("B1")
			expect(model:GetAttribute(Names.Attr.BuildKind)).toBe("Wall")
			expect(model:GetAttribute(Names.Attr.OwnerUserId)).toBe(player.UserId)
			expect(model:GetAttribute(Names.Attr.BuildHpRatio)).toBe(1)
			expect(world.CollectionService:HasTag(model, Names.Tag.PlayerBuild)).toBe(true)
			-- 9a 건물 파괴 대상이 아니다
			expect(world.CollectionService:HasTag(model, Names.Tag.MapBuilding)).toBe(false)
			expect(world.CollectionService:HasTag(model, Names.Tag.BaseStructure)).toBe(false)
			for _, part in model:GetDescendants() do
				if part:IsA("BasePart") then
					expect(part.Anchored).toBe(true)
				end
			end
			expect(#placed).toBe(1)
			expect(placed[1][1]).toBe(player)
			expect(placed[1][2]).toBe("B1")
			expect(placed[1][3]).toBe("Wall")
			near(placed[1][4], SX + 6, world.buildGroundY(), SZ)
			expect(world.buildCounters().Placed).toBe(1)
		end)

		t.test(
			"장부: 소유자·HP·최대 HP·상자(발자국)가 Config 값이다 / getStructure 는 복사본",
			function()
				local world = newWorld()
				local player = world.addBuilder("A")
				place(world, player, "Wall", 6, 0)
				local info = world.buildService().getStructure("B1")
				expect(info.Kind).toBe("Wall")
				expect(info.OwnerUserId).toBe(player.UserId)
				expect(info.Hp).toBe(BuildCfg.Structures.Wall.Hp)
				expect(info.MaxHp).toBe(BuildCfg.Structures.Wall.Hp)
				expect(info.Instance).toBe(world.buildModel("B1"))
				local footprint = BuildCfg.Structures.Wall.Footprint
				expect(info.Box.W).toBe(footprint.w)
				expect(info.Box.D).toBe(footprint.d)
				expect(info.Box.MinY).toBeNear(world.buildGroundY(), 1e-9)
				expect(info.Box.MaxY).toBeNear(world.buildGroundY() + footprint.h, 1e-9)
				info.Box.W = 999
				expect(world.buildService().getStructure("B1").Box.W).toBe(footprint.w)
				expect(world.buildService().getStructure("B9")).toBeNil()
				expect(world.buildService().getStructure(42)).toBeNil()
			end
		)

		t.test(
			"모델 피벗 = 지면 + PivotHeight, 종류마다 에셋 이름이 다르다(회색 박스 플레이스홀더)",
			function()
				local world = newWorld()
				local player = world.addBuilder("A")
				for index, kind in { "Wall", "PressurePlate", "Tripwire" } do
					wait(world)
					local dz = (index - 2) * 10
					local ok, _, id = place(world, player, kind, 6, dz)
					expect(ok).toBe(true)
					local model = world.buildModel(id)
					expect(model.Name).toBe("Build_" .. kind)
					near(
						model:GetPivot().Position,
						SX + 6,
						world.buildGroundY() + BuildCfg.Structures[kind].PivotHeight,
						SZ + dz
					)
				end
			end
		)

		t.test(
			"경보 장치는 충돌이 없고(밟을 수 있다) 벽은 충돌이 있다 / 트립와이어는 기둥 둘이 달린다",
			function()
				local world = newWorld()
				local player = world.addBuilder("A")
				local _, _, wall = place(world, player, "Wall", 6, 0)
				wait(world)
				local _, _, plate = place(world, player, "PressurePlate", 6, 10)
				wait(world)
				local _, _, wire = place(world, player, "Tripwire", 6, 20)
				for _, part in world.buildModel(wall):GetDescendants() do
					if part:IsA("BasePart") then
						expect(part.CanCollide).never.toBe(false)
					end
				end
				for _, id in { plate, wire } do
					for _, part in world.buildModel(id):GetDescendants() do
						if part:IsA("BasePart") then
							expect(part.CanCollide).toBe(false)
						end
					end
				end
				expect(world.buildModel(wire):FindFirstChild("PostA")).never.toBeNil()
				expect(world.buildModel(wire):FindFirstChild("PostB")).never.toBeNil()
				expect(world.buildCounters().Devices).toBe(2)
				expect(world.buildCounters().Structures).toBe(3)
			end
		)

		t.test(
			"Id 는 서버 전역 단조 증가(B1, B2, …)이고 철거 뒤에도 재사용되지 않는다",
			function()
				local world = newWorld()
				local first = world.addBuilder("A")
				local second = world.addBuilder("B", 0, 40)
				local _, _, a = place(world, first, "Wall", 6, 0)
				local _, _, b = place(world, second, "Wall", 6, 40)
				expect({ a, b }).toEqual({ "B1", "B2" })
				wait(world)
				expect(world.buildRemove(first, a)).toBe(true)
				local _, _, c = place(world, first, "Wall", 6, 0)
				expect(c).toBe("B3")
			end
		)

		t.test(
			"방향은 YawStep 배수로 맞춰진다(0.5 는 위로, 음수·360 이상은 [0, 360) 로)",
			function()
				local world = newWorld()
				local player = world.addBuilder("A")
				local cases =
					{ { 0, 0 }, { 7, 0 }, { 8, 15 }, { 22, 15 }, { 23, 30 }, { -10, 345 }, { 365, 0 }, { 7.5, 15 } }
				for _, case in cases do
					wait(world)
					local ok, _, id = place(world, player, "PressurePlate", 6, 0, case[1])
					expect(ok).toBe(true)
					expect(world.buildService().getStructure(id).Box.Yaw).toBeNear(case[2], 1e-9)
					world.buildRemove(player, id) -- 같은 자리를 다시 쓴다
				end
			end
		)
	end)

	t.describe("서버 권한: 클라이언트는 y·HP·소유자를 정하지 못한다", function()
		t.test("남는 인자(y·HP·소유자 흉내)는 무시된다 — 높이는 서버 지면 Raycast", function()
			local world = newWorld()
			local player = world.addBuilder("A")
			world.setBuildGround(world.buildGroundY() + 4) -- 발밑보다 4 높은 지면(높이 차 허용 안)
			local ok, _, id = world.buildPlace(player, "Wall", SX + 6, SZ, 0, 5000, 1, "다른사람")
			expect(ok).toBe(true)
			near(
				world.buildModel(id):GetPivot().Position,
				SX + 6,
				world.buildGroundY() + 4 + BuildCfg.Structures.Wall.PivotHeight,
				SZ
			)
			expect(world.buildService().getStructure(id).OwnerUserId).toBe(player.UserId)
			expect(world.buildService().getStructure(id).Hp).toBe(BuildCfg.Structures.Wall.Hp)
		end)

		t.test("소유자는 항상 요청한 사람이다(남의 UserId 를 정할 방법이 없다)", function()
			local world = newWorld()
			local a = world.addBuilder("A")
			local b = world.addBuilder("B", 0, 40)
			place(world, a, "Wall", 6, 0)
			place(world, b, "Wall", 6, 40)
			expect(#world.structures(a)).toBe(1)
			expect(#world.structures(b)).toBe(1)
			expect(world.structures(a)[1].OwnerUserId).toBe(a.UserId)
			expect(world.structures(b)[1].OwnerUserId).toBe(b.UserId)
		end)

		t.test("인자 모양이 어긋나면 Invalid(장부 불변): 종류·좌표·방향", function()
			local world = newWorld()
			local player = world.addBuilder("A")
			local bad = {
				{ 123, SX, SZ, 0 },
				{ "Nope", SX, SZ, 0 },
				{ "Wall", "a", SZ, 0 },
				{ "Wall", SX, nil, 0 },
				{ "Wall", SX, SZ, 0 / 0 },
				{ "Wall", math.huge, SZ, 0 },
				{ "Wall", SX, SZ, -math.huge },
				{ string.rep("W", BuildCfg.Client.MaxIdLength + 1), SX, SZ, 0 },
				{ { "Wall" }, SX, SZ, 0 },
			}
			for _, args in bad do
				world.stepBuildTime(1) -- 호출 제한 토큰
				local ok, code = world.buildPlace(player, args[1], args[2], args[3], args[4])
				expect(ok).toBe(false)
				expect(code).toBe(CODE.Invalid)
			end
			expectUntouched(world)
			expect(world.buildCounters().Rejected.Invalid).toBe(#bad)
		end)

		t.test(
			"잘못된 인자 모양을 군인이 보내도 먼저 Invalid(검사 순서: 모양 → 진영)",
			function()
				local world = newWorld()
				local soldier = world.addSoldier("S")
				expect({ world.buildPlace(soldier, "Nope", SX, SZ, 0) }).toEqual({ false, CODE.Invalid })
				expect({ world.buildPlace(soldier, "Wall", SX, SZ, 0) }).toEqual({ false, CODE.WrongFaction })
			end
		)
	end)

	t.describe("민간인만: 군인·괴수·죽은 사람·준비 전은 거절한다(장부 불변)", function()
		t.test("군인은 WrongFaction", function()
			local world = newWorld()
			local soldier = world.addSoldier("S")
			expect({ place(world, soldier, "Wall", 6, 0) }).toEqual({ false, CODE.WrongFaction })
			expect(world.buildCounters().Rejected.WrongFaction).toBe(1)
			expectUntouched(world)
		end)

		t.test("괴수는 WrongFaction", function()
			local world = newWorld()
			local _, _, monster = world.addBuildMonster(SX, SZ)
			expect({ place(world, monster, "Wall", 6, 0) }).toEqual({ false, CODE.WrongFaction })
			expectUntouched(world)
		end)

		t.test("진영을 고르지 않은 사람은 WrongFaction", function()
			local world = newWorld()
			local player = world.addPlayer("Nobody")
			expect({ place(world, player, "Wall", 6, 0) }).toEqual({ false, CODE.WrongFaction })
		end)

		t.test("죽은 사람은 NotAlive", function()
			local world = newWorld()
			local player, model = world.addBuilder("A")
			model:FindFirstChildOfClass("Humanoid").Health = 0
			expect({ place(world, player, "Wall", 6, 0) }).toEqual({ false, CODE.NotAlive })
			expectUntouched(world)
		end)

		t.test("스폰 단계가 Alive 가 아니면(대기 중) NotAlive", function()
			local world = newWorld()
			local player = world.addBuilder("A")
			world.setPhase(player, "Waiting")
			expect({ place(world, player, "Wall", 6, 0) }).toEqual({ false, CODE.NotAlive })
			world.setPhase(player, "Alive")
			expect(place(world, player, "Wall", 6, 0)).toBe(true)
		end)

		t.test("스폰이 막혀 있는 동안(맵 준비 전)은 NotReady, 풀리면 설치된다", function()
			local world = newWorld()
			local player = world.addBuilder("A")
			world.setSpawnHeld(true)
			expect({ place(world, player, "Wall", 6, 0) }).toEqual({ false, CODE.NotReady })
			world.setSpawnHeld(false)
			expect(place(world, player, "Wall", 6, 0)).toBe(true)
		end)

		t.test("맵 계획이 없으면 NotReady", function()
			local world = newWorld()
			local player = world.addBuilder("A")
			local saved = world.fakes.MapService.plan
			world.fakes.MapService.plan = nil
			expect({ place(world, player, "Wall", 6, 0) }).toEqual({ false, CODE.NotReady })
			world.fakes.MapService.plan = saved
			expect(place(world, player, "Wall", 6, 0)).toBe(true)
		end)

		t.test("캐릭터가 없는 플레이어는 NotAlive", function()
			local world = newWorld()
			local player = world.addPlayer("Ghost")
			world.select(player, "Civilian")
			expect({ place(world, player, "Wall", 6, 0) }).toEqual({ false, CODE.NotAlive })
		end)
	end)

	t.describe("사거리·쿨다운·개수 상한", function()
		t.test("수평 거리: MaxDistance 까지 통과(경계 포함), 넘으면 TooFar", function()
			local world = newWorld()
			local player = world.addBuilder("A")
			local limit = PLACE.MaxDistance
			expect({ place(world, player, "PressurePlate", limit + 0.5, 0) }).toEqual({ false, CODE.TooFar })
			expect((place(world, player, "PressurePlate", limit, 0))).toBe(true)
			wait(world)
			expect((place(world, player, "PressurePlate", 0, -limit))).toBe(true)
			wait(world)
			expect({ place(world, player, "PressurePlate", 0, limit + 1) }).toEqual({ false, CODE.TooFar })
			expect(world.buildCounters().Placed).toBe(2)
		end)

		t.test("성공한 설치 뒤 Cooldown 동안은 Cooldown, 지나면 다시 설치", function()
			local world = newWorld()
			local player = world.addBuilder("A")
			expect((place(world, player, "Wall", 6, 0))).toBe(true)
			world.stepBuildTime(PLACE.Cooldown - 0.5)
			expect({ place(world, player, "Wall", 6, 14) }).toEqual({ false, CODE.Cooldown })
			world.stepBuildTime(0.5)
			expect((place(world, player, "Wall", 6, 14))).toBe(true)
			expect(world.buildCounters().Rejected.Cooldown).toBe(1)
		end)

		t.test("실패한 요청은 쿨다운을 쓰지 않는다(마지막 성공 시각 기준)", function()
			local world = newWorld()
			local player = world.addBuilder("A")
			expect((place(world, player, "Wall", 6, 0))).toBe(true)
			wait(world)
			expect({ place(world, player, "Wall", 6, 0) }).toEqual({ false, CODE.Blocked }) -- 같은 자리
			expect((place(world, player, "Wall", 6, 14))).toBe(true) -- 실패 직후라도 쿨다운이 아니다
		end)

		t.test("쿨다운은 플레이어마다 따로다", function()
			local world = newWorld()
			local a = world.addBuilder("A")
			local b = world.addBuilder("B", 0, 40)
			expect((place(world, a, "Wall", 6, 0))).toBe(true)
			expect((place(world, b, "Wall", 6, 40))).toBe(true)
		end)

		t.test(
			"종류별 상한(PerPlayerKind): 상한 개수까지 되고 다음은 KindLimit, 철거하면 다시 된다",
			function()
				local world = newWorld()
				local player = world.addBuilder("A")
				local limit = BuildCfg.Limits.PerPlayerKind.PressurePlate
				local ids = {}
				for index = 1, limit do
					wait(world)
					local ok, _, id = place(world, player, "PressurePlate", index * 5, 8)
					expect(ok).toBe(true)
					table.insert(ids, id)
				end
				wait(world)
				expect({ place(world, player, "PressurePlate", 20, 8) }).toEqual({ false, CODE.KindLimit })
				expect((place(world, player, "Tripwire", 6, -10))).toBe(true) -- 다른 종류는 아직 여유
				world.buildRemove(player, ids[1])
				wait(world)
				expect((place(world, player, "PressurePlate", 20, 8))).toBe(true)
				expect(world.buildCounters().Rejected.KindLimit).toBe(1)
			end
		)

		t.test("상한은 소유자마다 따로다(다른 사람 몫을 쓰지 않는다)", function()
			local world = newWorld()
			local a = world.addBuilder("A")
			local b = world.addBuilder("B", 0, 100)
			for index = 1, BuildCfg.Limits.PerPlayerKind.PressurePlate do
				wait(world)
				place(world, a, "PressurePlate", index * 5, 8)
			end
			wait(world)
			expect((place(world, b, "PressurePlate", 6, 100))).toBe(true)
		end)

		t.test(
			"경보 장치 전체 상한(MaxAlarmTotal)·건설물 전체 상한(MaxTotal) — 순서 KindLimit → AlarmLimit → TotalLimit",
			function()
				local world = newWorld({
					config = {
						Build = function(section)
							section.Limits.MaxAlarmTotal = 2
							section.Limits.MaxTotal = 3
						end,
					},
				})
				local players = {}
				for index = 1, 4 do
					players[index] = world.addBuilder("P" .. index, 0, index * 60)
				end
				local function put(index, kind)
					return world.buildPlace(players[index], kind, SX + 6, SZ + index * 60, 0)
				end
				expect((put(1, "PressurePlate"))).toBe(true)
				expect((put(2, "Tripwire"))).toBe(true)
				expect({ put(3, "PressurePlate") }).toEqual({ false, CODE.AlarmLimit }) -- 경보 장치 2 개가 찼다
				expect((put(3, "Wall"))).toBe(true) -- 벽은 경보 상한과 무관(전체 3 개째)
				expect({ put(4, "Wall") }).toEqual({ false, CODE.TotalLimit }) -- 전체 상한
				expect({ put(4, "PressurePlate") }).toEqual({ false, CODE.AlarmLimit }) -- AlarmLimit 이 TotalLimit 보다 먼저
				expect(world.buildCounters().Structures).toBe(3)
			end
		)
	end)

	t.describe("지면: Raycast 결과로 거절한다(NoGround → Water → Steep → TooFar(높이))", function()
		t.test("지면이 안 맞으면 NoGround", function()
			local world = newWorld()
			local player = world.addBuilder("A")
			world.setBuildGround(false)
			expect({ place(world, player, "Wall", 6, 0) }).toEqual({ false, CODE.NoGround })
			expectUntouched(world)
		end)

		t.test("물 위는 Water", function()
			local world = newWorld()
			local player = world.addBuilder("A")
			world.setBuildGround({ Y = world.buildGroundY(), Material = "Water" })
			expect({ place(world, player, "Wall", 6, 0) }).toEqual({ false, CODE.Water })
			expectUntouched(world)
		end)

		t.test("경사: 법선 Y 가 MinNormalY 미만이면 Steep(경계 포함 통과)", function()
			local world = newWorld()
			local player = world.addBuilder("A")
			world.setBuildGround({ Y = world.buildGroundY(), Normal = Vector3.new(0.6, PLACE.MinNormalY - 0.01, 0) })
			expect({ place(world, player, "Wall", 6, 0) }).toEqual({ false, CODE.Steep })
			world.setBuildGround({ Y = world.buildGroundY(), Normal = Vector3.new(0.4, PLACE.MinNormalY, 0) })
			wait(world)
			expect((place(world, player, "Wall", 6, 0))).toBe(true)
		end)

		t.test(
			"지면이 발밑과 MaxHeightGap 넘게 다르면 TooFar(높게도 낮게도, 경계 포함 통과)",
			function()
				local world = newWorld()
				local player = world.addBuilder("A")
				local foot = world.buildGroundY()
				local gap = PLACE.MaxHeightGap
				world.setBuildGround(foot + gap + 0.5)
				expect({ place(world, player, "PressurePlate", 6, 0) }).toEqual({ false, CODE.TooFar })
				world.setBuildGround(foot - gap - 0.5)
				expect({ place(world, player, "PressurePlate", 6, 0) }).toEqual({ false, CODE.TooFar })
				world.setBuildGround(foot + gap)
				expect((place(world, player, "PressurePlate", 6, 0))).toBe(true)
				wait(world)
				world.setBuildGround(foot - gap)
				expect((place(world, player, "PressurePlate", 6, 20))).toBe(true)
			end
		)

		t.test(
			"Raycast: 설치 지점 위 RayStartHeight 에서 아래로 RayLength, 물을 무시하지 않고 건설물 폴더·모든 캐릭터를 제외한다",
			function()
				local world = newWorld()
				local player, model = world.addBuilder("A")
				local other, otherModel = world.addBuilder("B", 0, 60)
				place(world, player, "Wall", 6, 0) -- 첫 설치가 건설물 폴더를 만든다
				wait(world)
				local before = #world.raycastCalls
				expect((place(world, player, "PressurePlate", 6, 12))).toBe(true)
				expect(#world.raycastCalls).toBe(before + 1) -- 설치 1회 = 지면 Raycast 1회
				local call = world.raycastCalls[#world.raycastCalls]
				near(call.Origin, SX + 6, model.PrimaryPart.Position.Y + PLACE.RayStartHeight, SZ + 12)
				expect(call.Direction.X).toBe(0)
				expect(call.Direction.Y).toBeNear(-PLACE.RayLength, 1e-9)
				expect(call.Direction.Z).toBe(0)
				expect(call.IgnoreWater).toBe(false)
				expect(table.find(call.Filter, world.buildFolder())).never.toBeNil()
				expect(table.find(call.Filter, model)).never.toBeNil()
				expect(table.find(call.Filter, otherModel)).never.toBeNil()
				expect(other.Character).toBe(otherModel)
			end
		)

		t.test("값싼 검사에서 걸러지는 요청은 Raycast 를 하지 않는다(2단계 구조)", function()
			local world = newWorld()
			local soldier = world.addSoldier("S")
			local far = world.addBuilder("F", 0, 100)
			local before = #world.raycastCalls
			world.buildPlace(soldier, "Wall", SX + 6, SZ, 0) -- WrongFaction
			world.buildPlace(far, "Wall", SX + 6, SZ, 0) -- TooFar
			world.buildPlace(far, "Nope", SX, SZ + 100, 0) -- Invalid
			expect(#world.raycastCalls).toBe(before)
		end)
	end)

	t.describe(
		"겹침: 맵 건물·기지 구조물·다른 건설물과 겹치면 Blocked, 벽은 캐릭터 끼임도 막는다",
		function()
			t.test("같은 자리는 Blocked(장부 불변), 철거하면 다시 설치된다", function()
				local world = newWorld()
				local player = world.addBuilder("A")
				expect((place(world, player, "Wall", 6, 0))).toBe(true)
				wait(world)
				expect({ place(world, player, "Wall", 6, 0) }).toEqual({ false, CODE.Blocked })
				expect(#world.structures()).toBe(1)
				expect(world.buildCounters().Rejected.Blocked).toBe(1)
			end)

			t.test(
				"옆 벽과의 간격: 여유(OverlapMargin 의 두 배) 안이면 Blocked, 이상이면 설치(맞닿음은 통과)",
				function()
					local world = newWorld()
					local player = world.addBuilder("A")
					local width = BuildCfg.Structures.Wall.Footprint.w
					local gap = BuildCfg.Place.OverlapMargin * 2
					expect((place(world, player, "Wall", 6, 0))).toBe(true)
					wait(world)
					expect({ place(world, player, "Wall", 6 + width + gap - 0.1, 0) }).toEqual({ false, CODE.Blocked })
					expect((place(world, player, "Wall", 6 + width + gap + 0.1, 0))).toBe(true)
				end
			)

			t.test(
				"회전한 벽도 정확한 직사각형으로 비교한다(대각 방향으로 비켜 놓으면 통과)",
				function()
					local world = newWorld()
					local player = world.addBuilder("A")
					expect((place(world, player, "Wall", 6, 0, 0))).toBe(true) -- X 방향 가로 벽
					wait(world)
					expect({ place(world, player, "Wall", 6, 3, 90) }).toEqual({ false, CODE.Blocked }) -- 십자로 겹침
					wait(world)
					expect((place(world, player, "Wall", 6, 7, 90))).toBe(true) -- 세로 벽(길이 8)이 가로 벽 끝에서 비켜 서 있다
				end
			)

			t.test("벽·감압판·트립와이어는 종류와 무관하게 서로 겹치지 않는다", function()
				local world = newWorld()
				local player = world.addBuilder("A")
				expect((place(world, player, "Wall", 6, 0))).toBe(true)
				wait(world)
				expect({ place(world, player, "PressurePlate", 6, 0) }).toEqual({ false, CODE.Blocked })
				expect((place(world, player, "PressurePlate", 6, 6))).toBe(true)
				wait(world)
				expect({ place(world, player, "Tripwire", 6, 6) }).toEqual({ false, CODE.Blocked })
			end)

			t.test(
				"맵 건물과 겹치면 Blocked, 비켜 놓으면 설치된다(금지 반경은 끈 상태로 겹침만 본다)",
				function()
					local world = newWorld({
						config = {
							Debug = function(section)
								section.Build.IgnoreKeepOut = true
							end,
						},
					})
					local player = world.addBuilder("A")
					local center = world.buildingCenter("FarmHouseA") -- 13 x 15 집(Yaw 0)
					local function build(dx, dz)
						world.standAt(player, center.X, center.Z + 20)
						return world.buildPlace(player, "Wall", center.X + dx, center.Z + dz, 0)
					end
					expect({ build(0, 0) }).toEqual({ false, CODE.Blocked })
					local reach = 13 / 2 + BuildCfg.Structures.Wall.Footprint.w / 2 + BuildCfg.Place.OverlapMargin * 2
					expect({ build(reach - 0.2, 0) }).toEqual({ false, CODE.Blocked })
					wait(world)
					expect((build(reach + 0.2, 0))).toBe(true)
				end
			)

			t.test("기지 구조물과 겹쳐도 Blocked(금지 반경을 끄고 구조물 위에 요청)", function()
				local world = newWorld({
					config = {
						Debug = function(section)
							section.Build.IgnoreKeepOut = true
						end,
					},
				})
				local player = world.addBuilder("A")
				local hq = world.structureCenter("BaseA/Hq")
				world.standAt(player, hq.X + 20, hq.Z)
				expect({ world.buildPlace(player, "PressurePlate", hq.X, hq.Z, 0) }).toEqual({ false, CODE.Blocked })
			end)

			t.test(
				"벽은 캐릭터 루트가 CharacterClearance 안이면 Blocked(끼임 방지, 경계 안쪽)",
				function()
					local world = newWorld()
					local player = world.addBuilder("A")
					local bystander = world.addBuilder("B", 20, 0)
					local half = BuildCfg.Structures.Wall.Footprint.d / 2
					local clearance = BuildCfg.Place.CharacterClearance
					-- 구경꾼이 벽 상자 바로 뒤(+Z 쪽)에 선다: 상자까지 수평 거리 = clearance - 0.1 → 끼임
					world.standAt(bystander, SX + 6, SZ + half + clearance - 0.1)
					expect({ place(world, player, "Wall", 6, 0) }).toEqual({ false, CODE.Blocked })
					world.standAt(bystander, SX + 6, SZ + half + clearance + 0.1) -- 조금 더 멀면 통과
					expect((place(world, player, "Wall", 6, 0))).toBe(true)
				end
			)

			t.test("설치자 자신의 몸도 끼임으로 센다(벽을 발밑에 요청하면 Blocked)", function()
				local world = newWorld()
				local player = world.addBuilder("A")
				expect({ world.buildPlace(player, "Wall", SX, SZ, 0) }).toEqual({ false, CODE.Blocked })
			end)

			t.test(
				"경보 장치는 캐릭터가 서 있어도 설치된다(밟게 하려는 것) — 몸 위·곁 모두",
				function()
					local world = newWorld()
					local player = world.addBuilder("A")
					world.addBuilder("B", 6, 0)
					expect((place(world, player, "PressurePlate", 6, 0))).toBe(true) -- 구경꾼 발밑
					wait(world)
					expect((world.buildPlace(player, "Tripwire", SX, SZ - 8, 0))).toBe(true)
					expect(#world.structures(player)).toBe(2)
				end
			)

			t.test(
				"높이가 겹치지 않으면(상자가 위·아래로 떨어져 있으면) 겹침이 아니다 — 지면이 높아진 곳",
				function()
					local world = newWorld()
					local player = world.addBuilder("A")
					expect((place(world, player, "Wall", 6, 0))).toBe(true) -- 지면 ~ 지면 + 6
					wait(world)
					world.setBuildGround(world.buildGroundY() + BuildCfg.Structures.Wall.Footprint.h + 1) -- 벽 윗면 위의 지면(발밑 높이 차 허용 안)
					expect((place(world, player, "PressurePlate", 6, 0))).toBe(true)
				end
			)
		end
	)

	t.describe("금지 반경: 기지 곁·스폰 점 곁에는 짓지 못한다", function()
		-- 설치자는 (x, z + 12) 에 서고 (x, z) 에 짓는다(벽이 자기 몸 곁이 아니게)
		local function buildAt(world, player, kind, x, z)
			world.standAt(player, x, z + 12)
			return world.buildPlace(player, kind, x, z, 0)
		end

		t.test("기지 영역 곁 BaseKeepOut 이내는 KeepOut, 밖이면 설치된다", function()
			local world = newWorld()
			local player = world.addBuilder("A")
			local x, z = world.baseEdge("BaseA", PLACE.BaseKeepOut - 0.5)
			expect({ buildAt(world, player, "Wall", x, z) }).toEqual({ false, CODE.KeepOut })
			x, z = world.baseEdge("BaseA", PLACE.BaseKeepOut + 0.5)
			local ok, code = buildAt(world, player, "Wall", x, z)
			expect({ ok, code }).toEqual({ true, "Ok" })
			expect(world.buildCounters().Rejected.KeepOut).toBe(1)
		end)

		t.test("기지 어느 변이든 같다(서쪽·북쪽)", function()
			local world = newWorld()
			local player = world.addBuilder("A")
			for _, side in { "West", "North" } do
				local x, z = world.baseEdge("BaseA", 10, side)
				expect({ buildAt(world, player, "PressurePlate", x, z) }).toEqual({ false, CODE.KeepOut })
			end
		end)

		t.test("스폰 점(민간·군·괴수·차량) 곁 SpawnKeepOut 이내는 KeepOut", function()
			local world = newWorld()
			local player = world.addBuilder("A")
			-- 계획의 스폰 점이 건설 시험 자리에서 멀어 서 있을 수 있게 지면은 어디나 평지다
			for _, entry in { { "Civilian", 1 }, { "Monster", 1 }, { "Vehicles", 1 } } do
				local x, z = world.spawnXZ(entry[1], entry[2])
				wait(world)
				expect({ buildAt(world, player, "PressurePlate", x + PLACE.SpawnKeepOut - 1, z) }).toEqual({
					false,
					CODE.KeepOut,
				})
			end
			local x, z = world.spawnXZ("Monster", 3) -- (-300, -300): 다른 스폰 점·기지·건물과 멀다
			wait(world)
			expect({ buildAt(world, player, "PressurePlate", x + PLACE.SpawnKeepOut + 5, z + 5) }).toEqual({
				true,
				"Ok",
				"B1",
			})
		end)

		t.test(
			"Debug.Build.IgnoreKeepOut = true 면 금지 반경 검사를 건너뛴다(겹침 등은 그대로)",
			function()
				local world = newWorld({
					config = {
						Debug = function(section)
							section.Build.IgnoreKeepOut = true
						end,
					},
				})
				local player = world.addBuilder("A")
				local x, z = world.baseEdge("BaseA", 10)
				expect({ buildAt(world, player, "Wall", x, z) }).toEqual({ true, "Ok", "B1" })
			end
		)

		t.test("계획이 바뀌면(맵 재생성) 금지 영역도 새 계획을 따른다", function()
			local world = newWorld()
			local player = world.addBuilder("A")
			local oldX, oldZ = world.baseEdge("BaseA", 10)
			expect({ buildAt(world, player, "PressurePlate", oldX, oldZ) }).toEqual({ false, CODE.KeepOut })
			world.regenerateMap({ BuildWorld.simpleBase("Far", SX + 500, SZ + 500, { w = 20, d = 20 }) })
			wait(world)
			expect({ buildAt(world, player, "PressurePlate", oldX, oldZ) }).toEqual({ true, "Ok", "B1" }) -- 옛 기지 자리는 이제 빈 땅
			local newX, newZ = world.baseEdge("Far", 10)
			wait(world)
			expect({ buildAt(world, player, "PressurePlate", newX, newZ) }).toEqual({ false, CODE.KeepOut })
		end)
	end)

	-- 높이 지형(D-377 2단계): 건설물의 지면은 서버 Raycast 가 정하고(평지 가정 없음), 맵 건물·기지 구조물 상자는 자기 자리의 지면 높이에서 시작한다.
	-- 가짜 지형: 집 A(FarmHouseA) 둘레(±30)는 지면 + 80 의 평탄지, 기지 A 일대(중심 (1000, 1000) ±400)는 지면 + 150, 나머지는 평지.
	t.describe(
		"높이 지형: 건설물은 자기 자리 지면에 서고 고지대 맵 건물·구조물과 겹치면 막힌다",
		function()
			local HOUSE_ELEVATION = 80
			local BASE_ELEVATION = 150
			local IGNORE_KEEP_OUT = {
				Debug = function(section)
					section.Build.IgnoreKeepOut = true
				end,
			}

			local function newReliefWorld(config)
				local opts = { services = SERVICES, build = true, config = config }
				local world = ServiceWorld.new(opts)
				local house = world.buildingRecord("FarmHouseA").Center
				world.setBuildRelief(function(x, z)
					if math.abs(x - house.x) <= 30 and math.abs(z - house.z) <= 30 then
						return HOUSE_ELEVATION
					elseif math.abs(x - 1000) <= 400 and math.abs(z - 1000) <= 400 then
						return BASE_ELEVATION
					end
					return 0
				end)
				expect(world.init()).toBeNil()
				world.start()
				return world
			end

			t.test(
				"고지대에 설치하면 모델·장부 상자·Placed 위치가 Raycast 지면 높이를 따른다(GroundY 평지가 아니다)",
				function()
					local world = newReliefWorld(IGNORE_KEEP_OUT)
					local house = world.buildingRecord("FarmHouseA").Center
					local player = world.addBuilder("A")
					local ground = world.buildGroundAt(house.x, house.z + 20)
					expect(ground).toBe(world.buildGroundY() + HOUSE_ELEVATION)
					local placed = record(world.buildService().Placed)
					world.standAt(player, house.x, house.z + 20)
					local ok, code, id = world.buildPlace(player, "PressurePlate", house.x + 12, house.z + 20, 0)
					expect({ ok, code, id }).toEqual({ true, "Ok", "B1" })
					near(
						world.buildModel("B1"):GetPivot().Position,
						house.x + 12,
						ground + BuildCfg.Structures.PressurePlate.PivotHeight,
						house.z + 20
					)
					near(placed[1][4], house.x + 12, ground, house.z + 20)
					local info = world.buildService().getStructure("B1")
					expect(info.Box.MinY).toBeNear(ground, 1e-9)
					expect(info.Box.MaxY).toBeNear(ground + BuildCfg.Structures.PressurePlate.Footprint.h, 1e-9)
				end
			)

			t.test(
				"고지대 맵 건물 위로 요청하면 Blocked, 비켜 놓으면 설치된다(상자 높이가 그 집의 지면에서 시작한다)",
				function()
					local world = newReliefWorld(IGNORE_KEEP_OUT)
					local player = world.addBuilder("A")
					local center = world.buildingCenter("FarmHouseA") -- 13 x 15 집(Yaw 0), 지면 + 80 평탄지 위
					local function build(dx, dz)
						world.standAt(player, center.X, center.Z + 20)
						return world.buildPlace(player, "Wall", center.X + dx, center.Z + dz, 0)
					end
					expect({ build(0, 0) }).toEqual({ false, CODE.Blocked })
					local reach = 13 / 2 + BuildCfg.Structures.Wall.Footprint.w / 2 + BuildCfg.Place.OverlapMargin * 2
					expect({ build(reach - 0.2, 0) }).toEqual({ false, CODE.Blocked })
					wait(world)
					expect((build(reach + 0.2, 0))).toBe(true)
				end
			)

			t.test(
				"고지대 기지 구조물 위로 요청해도 Blocked(구조물 상자가 평지 높이에 있지 않다)",
				function()
					local world = newReliefWorld(IGNORE_KEEP_OUT)
					local player = world.addBuilder("A")
					local hq = world.structureCenter("BaseA/Hq")
					expect(hq.Y).toBeNear(world.buildGroundY() + BASE_ELEVATION + 8, 1e-6) -- 구조물도 고지대(h 16)
					world.standAt(player, hq.X + 20, hq.Z)
					expect({ world.buildPlace(player, "PressurePlate", hq.X, hq.Z, 0) }).toEqual({ false, CODE.Blocked })
				end
			)

			t.test(
				"플레이어보다 훨씬 높은 절벽 위(지면 + 80)로는 설치되지 않는다 — 거절 코드는 NoGround 또는 TooFar",
				function()
					local world = newReliefWorld(IGNORE_KEEP_OUT)
					local house = world.buildingRecord("FarmHouseA").Center
					local player = world.addBuilder("A")
					-- 플레이어는 집 평탄지 밖(±30)의 평지에 서고, 평탄지 안쪽(지면 + 80)에 설치를 요청한다: 높이 차 80 > MaxHeightGap(10)
					world.standAt(player, house.x + 40, house.z + 20)
					local ok, code = world.buildPlace(player, "PressurePlate", house.x + 22, house.z + 20, 0)
					expect(ok).toBe(false)
					expect(code == CODE.NoGround or code == CODE.TooFar).toBe(true)
					expectUntouched(world)
				end
			)
		end
	)
end
