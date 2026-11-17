--!nonstrict
-- BaseService 괴수 근접 → 구조물 피해 시뮬레이션 스펙(실제 BaseService 소스를 가짜 세계에서 실행, D-020). 계약: docs/stages/stage-8.md §3.8(근접 피해)·§9.2, 결정 D-204.
-- 사양 문장: 괴수 "근접 공격을 하고, 지나가는 건물을 파괴한다"(기지 구조물의 HP 만 이번 단계).
--   MonsterService.Attacked 신호 → 부채꼴 안 구조물에 AttackDamage × 1.5 · 범위 밖·방향 반대는 무피해 · 가까운 순 상한 3 · HP 0 인 구조물은 건너뜀 ·
--   getStats 가 nil 이면 무시 · 여러 번 공격으로 반파까지 · 회전한 구조물·수직 도달·사거리 경계 · 카운터.
-- 기지 A: Hq 중심 (1000, 1000)·40×40×16(수평 x·z 980~1020, 높이 20~36).
return function(t)
	local ServiceWorld = require("../../support/ServiceWorld")
	local BaseWorld = require("../../support/BaseWorld")
	local MapWorld = require("../../support/MapWorld")
	local Vector3 = MapWorld.Vector3
	local expect = t.expect

	local Names = t.load("shared/Names")
	local BaseCfg = t.load("shared/Config/Base")
	local MonsterCfg = t.load("shared/Config/Monster")
	local SERVICES =
		{ "FactionService", "RelationService", "CombatService", "VehicleService", "ProjectileService", "BaseService" }
	local GROUND = 20 -- 가짜 계획의 지면 높이(Config.Map.GroundY)
	local MELEE = MonsterCfg.Melee
	local ATTACK = MonsterCfg.Family.Bio.AttackDamage -- 괴수 기본 근접 공격력(AttackDamage)
	local HIT = ATTACK * BaseCfg.Melee.DamageMultiplier -- 구조물이 한 번에 받는 피해

	local function newWorld(opts, started)
		local options = { services = SERVICES, base = true }
		for key, value in opts or {} do
			options[key] = value
		end
		local world = ServiceWorld.new(options)
		expect(world.init()).toBeNil()
		if started ~= false then
			world.start()
		end
		world.Base = world.Services.BaseService
		world.monster = world.addMonster({ Position = Vector3.new(500, GROUND + 15, 500), MonsterId = "Bio_Land_T1" })
		return world
	end

	-- 한 줄로 늘어선 작은 구조물 5개(북쪽(-Z)으로 10 간격, 4×4×6, HP 1000). 합계 5000·절반 2500.
	local function rowBase()
		local specs = {}
		for index = 0, 4 do
			table.insert(
				specs,
				{ Id = "S" .. index, Kind = "Hq", X = 0, Z = -10 * index, W = 4, D = 4, H = 6, Hp = 1000 }
			)
		end
		return BaseWorld.base("Row", "Ground", 0, 0, 0, specs, {})
	end

	local function attack(world, o)
		return world.monsterAttack(world.monster, o)
	end

	t.describe("부채꼴 안 구조물은 AttackDamage × DamageMultiplier 를 받는다", function()
		t.test("정면 25 studs: Hq 만 135(= 90 × 1.5) 피해, StructureDamaged 인자·카운터", function()
			local world = newWorld()
			local seen = {}
			world.Base.StructureDamaged:Connect(function(id, before, after, source)
				table.insert(seen, { id, before, after, source })
			end)
			attack(
				world,
				{ Origin = Vector3.new(1000, 30, 1045), Direction = Vector3.new(0, 0, -1), Range = MELEE.Range }
			)
			expect(HIT).toBe(135)
			expect(world.Base.getStructureHp("BaseA/Hq")).toBe(4000 - HIT)
			expect(#seen).toBe(1)
			expect(seen[1][1]).toBe("BaseA/Hq")
			expect(seen[1][4].Kind).toBe(Names.DamageKind.Melee)
			expect(seen[1][4].Attacker).toBe(world.monsterPlayer(world.monster))
			expect(seen[1][4].Detail).toBe("Bio_Land_T1")
			local counters = world.Base.getCounters()
			expect(counters.MeleeAttacks).toBe(1)
			expect(counters.MeleeHits).toBe(1)
			expect(counters.DamageTotal).toBe(HIT)
			-- 다른 구조물은 그대로
			expect(world.Base.getStructureHp("BaseA/Depot")).toBe(1800)
		end)

		t.test("공격력은 괴수의 getStats(AttackDamage) 를 따른다(500 → 750)", function()
			local world = newWorld()
			attack(world, {
				Origin = Vector3.new(1000, 30, 1045),
				Direction = Vector3.new(0, 0, -1),
				Range = MELEE.Range,
				AttackDamage = 500,
			})
			expect(world.Base.getStructureHp("BaseA/Hq")).toBe(4000 - 750)
		end)

		t.test(
			"Debug.Base.StructureDamageMultiplier 는 근접 경로에도 한 번만 곱해진다(2배 → 270)",
			function()
				local world = newWorld({
					config = {
						Debug = function(section)
							section.Base.StructureDamageMultiplier = 2
						end,
					},
				})
				attack(
					world,
					{ Origin = Vector3.new(1000, 30, 1045), Direction = Vector3.new(0, 0, -1), Range = MELEE.Range }
				)
				expect(world.Base.getStructureHp("BaseA/Hq")).toBe(4000 - HIT * 2)
			end
		)

		t.test(
			"구조물 박스는 계획(Center·Yaw·Size)으로 계산한다 — 인스턴스를 옮겨도 판정은 그대로",
			function()
				local world = newWorld()
				world.structurePart("BaseA/Hq").CFrame = MapWorld.CFrame.new(5000, 50, 5000)
				attack(
					world,
					{ Origin = Vector3.new(1000, 30, 1045), Direction = Vector3.new(0, 0, -1), Range = MELEE.Range }
				)
				expect(world.Base.getStructureHp("BaseA/Hq")).toBe(4000 - HIT)
			end
		)
	end)

	t.describe("범위 밖·방향 반대는 피해 없음(사거리 경계 포함)", function()
		-- Hq 남쪽 면 z = 1020. 사거리 = Range(30) + RangePadding(2) = 32.
		t.test("사거리 경계: 거리 32 는 맞고 32.5 는 안 맞는다", function()
			local reach = MELEE.Range + BaseCfg.Melee.RangePadding
			for _, case in { { 1020 + reach, true }, { 1020 + reach + 0.5, false } } do
				local world = newWorld()
				attack(world, {
					Origin = Vector3.new(1000, 30, case[1]),
					Direction = Vector3.new(0, 0, -1),
					Range = MELEE.Range,
				})
				expect(world.Base.getStructureHp("BaseA/Hq") < 4000).toBe(case[2])
				local counters = world.Base.getCounters()
				expect(counters.MeleeAttacks).toBe(1) -- 대상이 없어도 공격은 센다
				expect(counters.MeleeHits).toBe(if case[2] then 1 else 0)
			end
		end)

		t.test("방향이 반대(구조물이 등 뒤)면 맞지 않는다", function()
			local world = newWorld()
			attack(
				world,
				{ Origin = Vector3.new(1000, 30, 1045), Direction = Vector3.new(0, 0, 1), Range = MELEE.Range }
			)
			expect(world.Base.getStructureHp("BaseA/Hq")).toBe(4000)
			expect(world.Base.getCounters().MeleeAttacks).toBe(1)
		end)

		t.test(
			"수직 도달 경계: 구조물 윗면(36)에서 VerticalReach 위까지 맞고 그 위는 안 맞는다",
			function()
				local top = GROUND + 16
				for _, case in { { top + MELEE.VerticalReach, true }, { top + MELEE.VerticalReach + 1, false } } do
					local world = newWorld()
					attack(world, {
						Origin = Vector3.new(1000, case[1], 1045),
						Direction = Vector3.new(0, 0, -1),
						Range = MELEE.Range,
					})
					expect(world.Base.getStructureHp("BaseA/Hq") < 4000).toBe(case[2])
				end
			end
		)

		t.test("원점이 구조물 안이면 방향과 상관없이 맞는다", function()
			local world = newWorld()
			attack(world, { Origin = Vector3.new(1000, 30, 1000), Direction = Vector3.new(1, 0, 0), Range = 1 })
			expect(world.Base.getStructureHp("BaseA/Hq")).toBe(4000 - HIT)
		end)

		t.test("회전한 구조물(Yaw 90)의 직사각형으로 판정한다", function()
			-- 로컬 X 100 × Z 10 인 벽을 Yaw 90 으로 돌리면 월드에서 z ±50, x ±5. 동쪽 (30, 40)에서 서쪽(-X)을 보면 모서리 면까지 25.
			local turned = BaseWorld.base("Rot", "Ground", 0, 0, 90, {
				{ Id = "Wall", Kind = "Hq", X = 0, Z = 0, W = 100, D = 10, H = 6, Hp = 1000 },
			}, {})
			local world = newWorld({ base = { bases = { turned } } })
			attack(
				world,
				{ Origin = Vector3.new(30, GROUND + 3, 40), Direction = Vector3.new(-1, 0, 0), Range = MELEE.Range }
			)
			expect(world.Base.getStructureHp("Rot/Wall")).toBe(1000 - HIT)
			-- 같은 점에서 회전 안 한 구조물이라면(x ±50, z ±5) 거리 35 로 안 맞는다 — 판정이 Yaw 를 무시하지 않았다는 증거
		end)
	end)

	-- 높이 지형(D-377 2단계): 기지는 고지대 평탄지에 서므로 구조물 판정 상자의 높이 구간은 그 자리의 지면(MapService.getGroundYAt)에서 시작한다.
	-- 기지 A(중심 (1000, 1000)) 일대는 GroundY + 150 의 평탄지, 기지 B(중심 (-3000, 1000))는 낮은 땅(GroundY 그대로).
	t.describe("고지대 기지의 구조물 상자는 그 자리 지면에서 시작한다", function()
		local ELEVATION = 150
		local function highlands(x, z)
			if math.abs(x - 1000) <= 400 and math.abs(z - 1000) <= 400 then
				return ELEVATION
			end
			return 0
		end
		local TOP = GROUND + ELEVATION + 16 -- 고지대 Hq 윗면(구조물 높이 16)

		t.test(
			"가짜 지형이 구조물 파트를 고지대에 놓는다(진짜 MapBuildPlan 과 같은 중심 y = 자리 지면 + h/2)",
			function()
				local world = newWorld({ base = { relief = highlands } })
				expect(world.structureCenter("BaseA/Hq").Y).toBe(GROUND + ELEVATION + 8)
				expect(world.structureCenter("BaseB/Hq").Y).toBe(GROUND + 8)
				expect(world.mapGroundYAt(1000, 1000)).toBe(GROUND + ELEVATION)
			end
		)

		t.test(
			"고지대 Hq 는 고지대 높이에서 친 근접 공격에 맞는다(평지 높이 가정이면 수직 도달 밖이라 못 맞는다)",
			function()
				local world = newWorld({ base = { relief = highlands } })
				attack(world, {
					Origin = Vector3.new(1000, GROUND + ELEVATION + 10, 1045),
					Direction = Vector3.new(0, 0, -1),
					Range = MELEE.Range,
				})
				expect(world.Base.getStructureHp("BaseA/Hq")).toBe(4000 - HIT)
				expect(world.Base.getCounters().MeleeHits).toBe(1)
			end
		)

		t.test(
			"고지대 Hq 는 평지 높이(아래쪽)에서 친 공격에는 맞지 않는다 — 상자가 실제 높이에 있다",
			function()
				local world = newWorld({ base = { relief = highlands } })
				attack(world, {
					Origin = Vector3.new(1000, GROUND + 10, 1045),
					Direction = Vector3.new(0, 0, -1),
					Range = MELEE.Range,
				})
				expect(world.Base.getStructureHp("BaseA/Hq")).toBe(4000)
				expect(world.Base.getCounters().MeleeHits).toBe(0)
			end
		)

		t.test(
			"수직 도달 경계가 고지대 윗면에서 잰다(윗면 + VerticalReach 는 맞고 +1 은 안 맞는다)",
			function()
				for _, case in { { TOP + MELEE.VerticalReach, true }, { TOP + MELEE.VerticalReach + 1, false } } do
					local world = newWorld({ base = { relief = highlands } })
					attack(world, {
						Origin = Vector3.new(1000, case[1], 1045),
						Direction = Vector3.new(0, 0, -1),
						Range = MELEE.Range,
					})
					expect(world.Base.getStructureHp("BaseA/Hq") < 4000).toBe(case[2])
				end
			end
		)

		t.test(
			"아래쪽 경계도 고지대 지면에서 잰다(지면 - VerticalReach 는 맞고 -1 은 안 맞는다)",
			function()
				local floor = GROUND + ELEVATION
				for _, case in { { floor - MELEE.VerticalReach, true }, { floor - MELEE.VerticalReach - 1, false } } do
					local world = newWorld({ base = { relief = highlands } })
					attack(world, {
						Origin = Vector3.new(1000, case[1], 1045),
						Direction = Vector3.new(0, 0, -1),
						Range = MELEE.Range,
					})
					expect(world.Base.getStructureHp("BaseA/Hq") < 4000).toBe(case[2])
				end
			end
		)

		t.test(
			"구조물마다 자기 자리의 지면을 쓴다 — 같은 맵의 낮은 기지 B 는 평지 높이에서 맞는다",
			function()
				local world = newWorld({ base = { relief = highlands } })
				-- 기지 B 의 Hq 자리는 계획에서 읽는다
				local hq = nil
				for _, structure in world.fakes.MapService.getBase("BaseB").Structures do
					if structure.Id == "BaseB/Hq" then
						hq = structure
					end
				end
				expect(hq ~= nil).toBe(true)
				attack(world, {
					Origin = Vector3.new(hq.Center.x, GROUND + 5, hq.Center.z + hq.Size.d / 2 + 10),
					Direction = Vector3.new(0, 0, -1),
					Range = MELEE.Range,
				})
				expect(world.Base.getStructureHp("BaseB/Hq")).toBe(4000 - HIT)
				expect(world.Base.getStructureHp("BaseA/Hq")).toBe(4000)
			end
		)

		t.test(
			"기본(평지) 가짜 지형이면 전과 같다 — 윗면 36 에서 VerticalReach 위까지 맞는다",
			function()
				local world = newWorld()
				expect(world.mapGroundYAt(1000, 1000)).toBe(GROUND)
				expect(world.fakes.MapService.getHeightGrid()).toBeNil()
				attack(world, {
					Origin = Vector3.new(1000, GROUND + 16 + MELEE.VerticalReach, 1045),
					Direction = Vector3.new(0, 0, -1),
					Range = MELEE.Range,
				})
				expect(world.Base.getStructureHp("BaseA/Hq") < 4000).toBe(true)
			end
		)
	end)

	t.describe("가까운 순 상한과 HP 0 구조물", function()
		t.test("후보가 5개여도 가까운 3개만 맞는다(MaxStructuresPerAttack)", function()
			local world = newWorld({ base = { bases = { rowBase() } } })
			attack(world, {
				Origin = Vector3.new(0, GROUND + 3, 10),
				Direction = Vector3.new(0, 0, -1),
				Range = 100,
				AttackDamage = 100,
			})
			for index, hp in { 850, 850, 850, 1000, 1000 } do
				expect(world.Base.getStructureHp("Row/S" .. (index - 1))).toBe(hp)
			end
			expect(world.Base.getCounters().MeleeHits).toBe(BaseCfg.Melee.MaxStructuresPerAttack)
		end)

		t.test("HP 가 0 인 구조물은 후보에서 빠지고 다음으로 가까운 것이 맞는다", function()
			local world = newWorld({ base = { bases = { rowBase() } } })
			world.Base.damageStructure("Row/S0", 1000, { Kind = "Melee" }) -- 가장 가까운 것을 먼저 0 으로
			attack(world, {
				Origin = Vector3.new(0, GROUND + 3, 10),
				Direction = Vector3.new(0, 0, -1),
				Range = 100,
				AttackDamage = 100,
			})
			expect(world.Base.getStructureHp("Row/S0")).toBe(0)
			for index, hp in { 0, 850, 850, 850, 1000 } do
				expect(world.Base.getStructureHp("Row/S" .. (index - 1))).toBe(hp)
			end
			expect(world.Base.getCounters().Ignored.Dead or 0).toBe(0) -- 죽은 구조물은 아예 고르지 않았다
		end)
	end)

	t.describe("여러 번 공격하면 장부가 쌓여 반파까지 간다", function()
		t.test(
			"두 번의 공격(구조물 3개 × 600)으로 합계 5000 의 절반 이하 → 반파 한 번",
			function()
				local world = newWorld({ base = { bases = { rowBase() } } })
				local halves = 0
				world.Base.BaseHalfDestroyed:Connect(function()
					halves += 1
				end)
				local o = {
					Origin = Vector3.new(0, GROUND + 3, 10),
					Direction = Vector3.new(0, 0, -1),
					Range = 100,
					AttackDamage = 400, -- 구조물 피해 600
				}
				attack(world, o)
				expect(world.Base.getBaseStatus("Row").Ratio).toBeNear(1 - 1800 / 5000, 1e-9)
				expect(halves).toBe(0)
				attack(world, o) -- 남은 400 × 3(클램프)
				expect(world.Base.getBaseStatus("Row").Ratio).toBeNear(0.4, 1e-9)
				expect(world.Base.getBaseStatus("Row").State).toBe(Names.BaseState.HalfDestroyed)
				expect(halves).toBe(1)
				attack(world, o)
				expect(halves).toBe(1)
				local counters = world.Base.getCounters()
				expect(counters.MeleeAttacks).toBe(3)
				expect(counters.HalfDestroyed).toBe(1)
			end
		)

		t.test(
			"진짜 기지: 괴수가 Hq 를 계속 때리면 0 까지 내려가고 그 뒤 공격은 맞출 구조물이 없다",
			function()
				local world = newWorld()
				local o =
					{ Origin = Vector3.new(1000, 30, 1045), Direction = Vector3.new(0, 0, -1), Range = MELEE.Range }
				for _ = 1, math.ceil(4000 / HIT) do
					attack(world, o)
				end
				expect(world.Base.getStructureHp("BaseA/Hq")).toBe(0)
				local hits = world.Base.getCounters().MeleeHits
				attack(world, o)
				expect(world.Base.getCounters().MeleeHits).toBe(hits)
				expect(world.Base.getCounters().MeleeAttacks).toBe(math.ceil(4000 / HIT) + 1)
			end
		)
	end)

	t.describe("무시하는 경우", function()
		t.test("괴수 능력치(getStats)가 nil 이면 공격으로 세지도 않고 피해도 없다", function()
			local world = newWorld()
			local player = world.monsterPlayer(world.monster)
			local o = { Origin = Vector3.new(1000, 30, 1045), Direction = Vector3.new(0, 0, -1), Range = MELEE.Range }
			attack(world, o)
			world.setMonsterStats(player, nil)
			world.fakes.MonsterService.Attacked:Fire(player, o.Origin, o.Direction, o.Range, {
				MonsterId = "X",
				AngleDegrees = MELEE.AngleDegrees,
				VerticalReach = MELEE.VerticalReach,
			})
			expect(world.Base.getStructureHp("BaseA/Hq")).toBe(4000 - HIT) -- 첫 공격만
			expect(world.Base.getCounters().MeleeAttacks).toBe(1)
		end)

		t.test("맵 준비 전에는 무시한다", function()
			local world = newWorld(nil, false)
			attack(
				world,
				{ Origin = Vector3.new(1000, 30, 1045), Direction = Vector3.new(0, 0, -1), Range = MELEE.Range }
			)
			expect(world.Base.getCounters().MeleeAttacks).toBe(0)
			world.start()
			expect(world.Base.getStructureHp("BaseA/Hq")).toBe(4000)
		end)

		t.test("소총 같은 Bullet 은 근접 경로가 아니다 — 근접은 항상 Kind = Melee", function()
			local world = newWorld()
			local kinds = {}
			world.Base.StructureDamaged:Connect(function(_, _, _, source)
				table.insert(kinds, source.Kind)
			end)
			attack(
				world,
				{ Origin = Vector3.new(1000, 30, 1045), Direction = Vector3.new(0, 0, -1), Range = MELEE.Range }
			)
			expect(kinds).toEqual({ "Melee" })
		end)
	end)

	t.describe("Init 재호출", function()
		t.test("Attacked 연결이 겹치지 않는다(공격 한 번에 피해 한 번)", function()
			local world = newWorld()
			world.Base.Init(world.ctx)
			world.Base.Init(world.ctx)
			attack(
				world,
				{ Origin = Vector3.new(1000, 30, 1045), Direction = Vector3.new(0, 0, -1), Range = MELEE.Range }
			)
			expect(world.Base.getStructureHp("BaseA/Hq")).toBe(4000 - HIT)
			expect(world.Base.getCounters().MeleeAttacks).toBe(1)
		end)
	end)
end
