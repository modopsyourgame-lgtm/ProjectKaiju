--!nonstrict
-- DestructionService 피해 입력 (가) 괴수 근접 · (나) 괴수 접촉 시뮬레이션 스펙(실제 DestructionService 소스를 가짜 세계에서 실행, D-020). 계약: docs/stages/stage-9a.md §3.7(가)·§3.9·§9.2, 결정 D-221·D-224·D-226.
-- 사양 문장: 괴수 "근접 공격을 하고, 지나가는 건물을 파괴한다." / "괴수 접촉 … 시 조각이 떨어져 나간다."
--   근접: 부채꼴 안 조각만 · 밖·방향 반대 무피해 · MaxPiecesPerAttack · MaxSitesPerAttack(가까운 건물부터) · 기지 구조물은 건드리지 않음(이중 피해 금지) · getStats nil 무시.
--   접촉: 괴수 상자와 겹친 조각 · 지나가면 연속으로 뚫림 · 서 있으면 건너뜀 · 상한(다음 틱에 이어서) · 기지 구조물 제외 · 사람·죽은 괴수 무시 · MaxMonsters/MaxSitesPerMonster · Enabled.
-- 건물: Low(24x24, 3층 × 12, 중심 (-300, -300), Yaw 90) · Mid(40x40, 6층, 중심 (-300, 300), Yaw 90). 가짜 지면 윗면 y = 20.
return function(t)
	local ServiceWorld = require("../../support/ServiceWorld")
	local DestructionWorld = require("../../support/DestructionWorld")
	local MapWorld = require("../../support/MapWorld")
	local Vector3 = MapWorld.Vector3
	local expect = t.expect

	local Cfg = t.load("shared/Config/Destruction")
	local MonsterCfg = t.load("shared/Config/Monster")
	local BuildingManifest = t.load("shared/Logic/BuildingManifest")
	local PieceSelect = t.load("shared/Logic/PieceSelect")
	local SERVICES = {
		"FactionService",
		"RelationService",
		"CombatService",
		"VehicleService",
		"ProjectileService",
		"BaseService",
		"DestructionService",
	}
	local GROUND = 20
	local FLOOR = 12 -- Config.Map.Cities.FloorHeight
	local MELEE = MonsterCfg.Melee

	local function newWorld(config, destruction)
		local world = ServiceWorld.new({ services = SERVICES, destruction = destruction or true, config = config })
		expect(world.init()).toBeNil()
		expect(world.start()).toBeNil()
		world.addGround(GROUND)
		world.D = world.Services.DestructionService
		return world
	end

	local function manifestOf(world, id)
		return BuildingManifest.generateBox(Cfg.Grid, BuildingManifest.specOfBuilding(world.buildingRecord(id)))
	end

	local function poseOf(world, id)
		local record = world.buildingRecord(id)
		return { X = record.Center.x, Y = GROUND, Z = record.Center.z, Yaw = record.Yaw }
	end

	-- 사라진 조각 이름 집합(분할 전이면 아무것도 안 사라진 것)
	local function absentNames(world, id)
		local manifest = manifestOf(world, id)
		local present, absent = world.representedPieces(id, manifest), {}
		for _, piece in manifest.Pieces do
			if present[piece.Name] == nil then
				absent[piece.Name] = true
			end
		end
		return absent
	end

	local function count(set)
		local total = 0
		for _ in set do
			total += 1
		end
		return total
	end

	-- 조각 중심의 월드 좌표
	local function worldCenter(world, id, piece)
		return BuildingManifest.toWorld(poseOf(world, id), piece.Center)
	end

	local function spawnMonster(world, position)
		return world.addMonster({ Position = position, MonsterId = "Bio_Land_T1", Health = 60000 })
	end

	local function attack(world, monster, o)
		o.Range = o.Range or MELEE.Range
		return world.monsterAttack(monster, o)
	end

	local function causes(world, siteId)
		local list = {}
		for _, record in world.removedSignals() do
			if siteId == nil or record.SiteId == siteId then
				table.insert(list, record.Cause)
			end
		end
		return list
	end

	-- 접촉 점검 한 번(Contact.TickInterval 0.25 초 이상 흘린다: 0.1 초 걸음 3번 = 0.3 초라 한 번에 틱 한 번)
	local function contactTick(world)
		world.stepDestruction(0.3)
	end

	-- 한 건물만 두 채로 늘어선 세계(Id Low1·Low2): Low1 z 488~512, Low2 z 528~552(x 488~512 같음). 둘 사이 길목 z = 520
	local function twinWorld(config)
		local list = {
			DestructionWorld.building({
				Id = "Low1",
				Kind = "CityLow",
				X = 500,
				Z = 500,
				Yaw = 0,
				W = 24,
				D = 24,
				Floors = 3,
				FloorHeight = FLOOR,
			}, 8),
			DestructionWorld.building({
				Id = "Low2",
				Kind = "CityLow",
				X = 500,
				Z = 540,
				Yaw = 0,
				W = 24,
				D = 24,
				Floors = 3,
				FloorHeight = FLOOR,
			}, 8),
		}
		return newWorld(config, { buildings = list })
	end

	t.describe("(가) 괴수 근접: MonsterService.Attacked 부채꼴 안 조각만 떨어진다", function()
		-- Low 의 동쪽(world +x) 면 x = -288 에서 15 떨어진 곳에서 서쪽(-x)으로 친다
		local ORIGIN = Vector3.new(-273, 26, -300)
		local WEST = Vector3.new(-1, 0, 0)

		t.test(
			"정면 부채꼴 안의 조각이 떨어지고(cause Melee) 건물 반대쪽 벽은 그대로다",
			function()
				local world = newWorld()
				local id = world.buildingId("Low")
				local monster = spawnMonster(world, ORIGIN)
				attack(world, monster, { Origin = ORIGIN, Direction = WEST })
				local absent = absentNames(world, id)
				expect(count(absent)).toBeGreaterThan(0)
				expect(world.siteInfo(id).State).toBe("Fractured")
				expect(causes(world, id)).toEqual({ "Melee" })
				local counters = world.D.getCounters()
				expect(counters.MeleeAttacks).toBe(1)
				for _, piece in manifestOf(world, id).Pieces do
					local center = worldCenter(world, id, piece)
					if center.x < -305 then
						expect(absent[piece.Name]).toBeNil() -- 서쪽 끝 벽(사거리 밖)은 그대로
					end
				end
				local nearest = false
				for _, piece in manifestOf(world, id).Pieces do
					if worldCenter(world, id, piece).x > -295 and absent[piece.Name] then
						nearest = true -- 가까운 동쪽 벽은 떨어졌다
					end
				end
				expect(nearest).toBe(true)
				expect(world.debrisSent()).toEqual({}) -- 근처에 플레이어가 없으면 연출은 아무에게도 안 간다
			end
		)

		t.test(
			"직접 떼는 조각은 순수 규칙(PieceSelect.byFan, 로컬 좌표)이 고른 조각과 같다(Yaw 90 좌표 변환까지)",
			function()
				local world = newWorld()
				local id = world.buildingId("Low") -- Yaw 90
				local monster = spawnMonster(world, ORIGIN)
				attack(world, monster, { Origin = ORIGIN, Direction = WEST })
				local manifest = manifestOf(world, id)
				local index = BuildingManifest.index(manifest)
				local pose = poseOf(world, id)
				local expected = PieceSelect.byFan(index, nil, {
					Origin = BuildingManifest.toLocal(pose, { x = ORIGIN.X, y = ORIGIN.Y, z = ORIGIN.Z }),
					Direction = BuildingManifest.toLocalDir(pose, { x = -1, y = 0, z = 0 }),
					Range = MELEE.Range,
					AngleDegrees = MELEE.AngleDegrees,
					VerticalReach = MELEE.VerticalReach,
				}, Cfg.Melee, Cfg.Melee.MaxPiecesPerAttack)
				expect(#expected).toBeGreaterThan(0)
				local absent = absentNames(world, id)
				for _, hit in expected do
					expect(absent[manifest.Pieces[hit.Index].Name]).toBe(true)
				end
				expect(world.removedSignals()[1].Removed).toBe(#expected)
			end
		)

		t.test(
			"방향이 반대(건물이 등 뒤)이거나 사거리 밖이면 아무것도 안 떨어진다",
			function()
				local world = newWorld()
				local id = world.buildingId("Low")
				local monster = spawnMonster(world, ORIGIN)
				attack(world, monster, { Origin = ORIGIN, Direction = Vector3.new(1, 0, 0) }) -- 반대 방향
				expect(world.siteInfo(id).State).toBe("Intact")
				local far = Vector3.new(-288 + MELEE.Range + Cfg.Melee.RangePadding + 0.5, 26, -300) -- 동쪽 면에서 사거리 + 여유 + 0.5
				attack(world, monster, { Origin = far, Direction = WEST })
				expect(world.siteInfo(id).State).toBe("Intact")
				expect(#world.removedSignals()).toBe(0)
				expect(world.D.getCounters().MeleeAttacks).toBe(2) -- 공격은 셌다
				local edge = Vector3.new(-288 + MELEE.Range + Cfg.Melee.RangePadding, 26, -300) -- 경계(포함)
				attack(world, monster, { Origin = edge, Direction = WEST })
				expect(world.siteInfo(id).State).toBe("Fractured")
			end
		)

		t.test("수직 도달: VerticalReach 를 넘게 높은 곳에서 치면 맞지 않는다", function()
			local world = newWorld()
			local id = world.buildingId("Low")
			local monster = spawnMonster(world, ORIGIN)
			local top = GROUND + 3 * FLOOR
			attack(
				world,
				monster,
				{ Origin = Vector3.new(-273, top + MELEE.VerticalReach + 1, -300), Direction = WEST }
			)
			expect(world.siteInfo(id).State).toBe("Intact")
			attack(world, monster, { Origin = Vector3.new(-273, top + MELEE.VerticalReach, -300), Direction = WEST })
			expect(world.siteInfo(id).State).toBe("Fractured")
		end)

		t.test("한 번의 공격이 떼는 조각은 MaxPiecesPerAttack 이하이다", function()
			local world = newWorld({
				Destruction = function(section)
					section.Melee.MaxPiecesPerAttack = 3
				end,
			})
			local monster = spawnMonster(world, ORIGIN)
			attack(world, monster, { Origin = ORIGIN, Direction = WEST })
			expect(world.removedSignals()[1].Removed).toBe(3)
		end)

		t.test("MaxSitesPerAttack: 사이트 경계에 가까운 건물부터 상한까지만 건드린다", function()
			local origin = Vector3.new(500, 26, 518) -- Low1(z 488~512)에서 6, Low2(z 528~552)에서 10
			for _, case in { { limit = 4, hit = { "Low1", "Low2" } }, { limit = 1, hit = { "Low1" } } } do
				local world = twinWorld({
					Destruction = function(section)
						section.Melee.MaxSitesPerAttack = case.limit
						section.Melee.MaxPiecesPerAttack = 1000 -- 조각 상한이 먼저 걸리지 않게
					end,
				})
				local monster = spawnMonster(world, origin)
				attack(world, monster, { Origin = origin, Direction = Vector3.new(0, 0, -1), AngleDegrees = 360 })
				for _, id in { "Low1", "Low2" } do
					local damaged = table.find(case.hit, id) ~= nil
					expect(world.siteInfo(id).State == "Fractured").toBe(damaged)
				end
			end
		end)

		t.test(
			"기지 구조물은 BaseService 가 한 번만 처리한다: 조각은 HP 비율을 따를 뿐 근접으로 직접 떼지 않는다(이중 피해 금지)",
			function()
				local world = newWorld()
				local hq = "BaseA/Hq"
				local monster = spawnMonster(world, Vector3.new(1000, 40, 1045))
				attack(world, monster, { Origin = Vector3.new(1000, 30, 1045), Direction = Vector3.new(0, 0, -1) })
				local hp, maxHp = world.structureHp(hq)
				expect(hp).toBeLessThan(maxHp) -- BaseService 가 HP 를 깎았다
				local info = world.siteInfo(hq)
				expect(info.State).toBe("Fractured")
				expect(causes(world, hq)).toEqual({ "BaseHp" }) -- 근접(Melee) 직접 파괴 없음
				local ratio = hp / maxHp
				-- 남은 부피 비율이 HP 비율에 가장 가깝다(높은 쪽 오차는 조각 하나의 부피 절반 이내)
				local biggest = 256 / 25600 -- Hq 의 둘레 조각 하나 / 전체 부피
				expect(info.StandingRatio - ratio).toBeLessThanOrEqual(biggest / 2 + 1e-9)
				expect(info.StandingRatio).toBeLessThan(1)
				expect(world.D.getCounters().MeleeAttacks).toBe(1)
			end
		)

		t.test("getStats 가 nil(괴수가 아닌 공격자)이면 무시한다", function()
			local world = newWorld()
			local id = world.buildingId("Low")
			local monster = spawnMonster(world, ORIGIN)
			world.setMonsterStats(monster, nil)
			attack(world, monster, { Origin = ORIGIN, Direction = WEST })
			expect(world.siteInfo(id).State).toBe("Intact")
			expect(world.D.getCounters().MeleeAttacks).toBe(0)
		end)

		t.test("비정상 공격 값(정보 표 없음·비유한 사거리)은 오류 없이 무시한다", function()
			local world = newWorld()
			local id = world.buildingId("Low")
			local fake = world.fakes.MonsterService
			local monster = spawnMonster(world, ORIGIN)
			local player = world.monsterPlayer(monster)
			fake.Attacked:Fire(player, ORIGIN, WEST, 30, nil)
			fake.Attacked:Fire(player, ORIGIN, WEST, 0 / 0, { AngleDegrees = 110, VerticalReach = 40 })
			fake.Attacked:Fire(player, ORIGIN, WEST, 30, { AngleDegrees = math.huge, VerticalReach = 40 })
			expect(world.siteInfo(id).State).toBe("Intact")
			expect(#world.taskErrors).toBe(0)
		end)
	end)

	t.describe("(나) 괴수 접촉: 몸 상자와 겹친 조각이 떨어진다", function()
		-- Mid 중심 (-300, 300), 40x40, Yaw 90: 월드 x -320~-280, z 280~320, y 20~92. 북쪽(작은 z) 벽 z 280~284.
		local BOX = Vector3.new(10, 40, 10)

		-- 월드 AABB(Yaw 90 이라 로컬 x·z 가 바뀐다)가 중심 c, 크기 s 의 상자와 겹치는 조각 이름 집합
		local function overlapping(world, id, c, s, padding)
			local pose = poseOf(world, id)
			local swap = pose.Yaw % 180 == 90
			local set = {}
			for _, piece in manifestOf(world, id).Pieces do
				local center = worldCenter(world, id, piece)
				local sx, sz = piece.Size.x, piece.Size.z
				if swap then
					sx, sz = sz, sx
				end
				local hit = math.abs(center.x - c.X) <= sx / 2 + s.X / 2 + padding
					and math.abs(center.y - c.Y) <= piece.Size.y / 2 + s.Y / 2 + padding
					and math.abs(center.z - c.Z) <= sz / 2 + s.Z / 2 + padding
				if hit then
					set[piece.Name] = true
				end
			end
			return set
		end

		t.test("상자와 겹친 조각이 떨어지고(cause Contact) 멀리 있는 조각은 그대로다", function()
			local world = newWorld()
			local id = world.buildingId("Mid")
			local monster = spawnMonster(world, Vector3.new(-300, 50, 200))
			world.setMonsterBox(monster, BOX)
			contactTick(world) -- 멀리 있다
			expect(world.siteInfo(id).State).toBe("Intact")
			local at = Vector3.new(-300, 50, 282)
			world.moveMonster(monster, at)
			contactTick(world)
			expect(world.siteInfo(id).State).toBe("Fractured")
			expect(causes(world, id)).toEqual({ "Contact" })
			local absent = absentNames(world, id)
			local touching = overlapping(world, id, at, BOX, Cfg.Contact.BoxPadding)
			expect(count(touching)).toBeGreaterThan(0)
			for name in touching do
				expect(absent[name]).toBe(true)
			end
			-- 남쪽 벽(z 316~320)은 그대로
			for _, piece in manifestOf(world, id).Pieces do
				if worldCenter(world, id, piece).z > 314 and not string.find(piece.Name, "Core") then
					expect(absent[piece.Name]).toBeNil()
				end
			end
		end)

		t.test("지나가면 연속으로 뚫린다: 걸어간 길의 조각이 모두 사라진다", function()
			local world = newWorld()
			local id = world.buildingId("Mid")
			local monster = spawnMonster(world, Vector3.new(-300, 50, 200))
			world.setMonsterBox(monster, BOX)
			local path = {}
			local previous = world.siteInfo(id).AliveCount
			for z = 270, 330, 6 do
				local at = Vector3.new(-300, 50, z)
				world.moveMonster(monster, at)
				contactTick(world)
				table.insert(path, at)
				local alive = world.siteInfo(id).AliveCount
				expect(alive).toBeLessThanOrEqual(previous)
				previous = alive
			end
			local absent = absentNames(world, id)
			for _, at in path do
				for name in overlapping(world, id, at, BOX, Cfg.Contact.BoxPadding) do
					expect(absent[name]).toBe(true)
				end
			end
			expect(world.siteInfo(id).AliveCount).toBeLessThan(world.siteInfo(id).PieceCount - 20)
			expect(world.representedPieceCount(id)).toBe(world.siteInfo(id).AliveCount)
		end)

		t.test(
			"서 있으면 점검을 건너뛰고(ContactSkipped) StillMoveEpsilon 보다 크게 움직이면 다시 본다",
			function()
				local world = newWorld()
				local monster = spawnMonster(world, Vector3.new(-300, 50, 200))
				world.setMonsterBox(monster, BOX)
				contactTick(world)
				local counters = world.D.getCounters()
				expect(counters.ContactTicks).toBe(1)
				expect(counters.ContactSkipped).toBe(0)
				contactTick(world)
				contactTick(world)
				expect(world.D.getCounters().ContactSkipped).toBe(2)
				world.moveMonster(monster, Vector3.new(-300, 50, 200 + Cfg.Contact.StillMoveEpsilon / 2)) -- 거의 그대로
				contactTick(world)
				expect(world.D.getCounters().ContactSkipped).toBe(3)
				world.moveMonster(monster, Vector3.new(-300, 50, 200 + Cfg.Contact.StillMoveEpsilon * 4)) -- 움직였다
				contactTick(world)
				expect(world.D.getCounters().ContactSkipped).toBe(3)
				expect(world.D.getCounters().ContactTicks).toBe(5)
			end
		)

		t.test("사라진 괴수의 접촉 캐시는 다른 건물이 복구되기 전에도 정리된다", function()
			local world = newWorld()
			for _ = 1, 10 do
				local monster = spawnMonster(world, Vector3.new(-300, 50, 200))
				contactTick(world)
				expect(world.D.getPendingCounts().ContactCache).toBe(1)
				monster:Destroy()
				contactTick(world)
				expect(world.D.getPendingCounts().ContactCache).toBe(0)
			end
		end)

		t.test(
			"한 틱 합계가 MaxPiecesPerTick 에 닿으면 다음 틱에 서 있어도 이어서 본다",
			function()
				local world = newWorld({
					Destruction = function(section)
						section.Contact.MaxPiecesPerTick = 5
					end,
				})
				local id = world.buildingId("Mid")
				local monster = spawnMonster(world, Vector3.new(-300, 40, 300))
				world.setMonsterBox(monster, Vector3.new(34, 20, 34)) -- 건물 한가운데(많은 조각과 겹친다)
				local totals = {}
				for _ = 1, 4 do
					contactTick(world)
					table.insert(totals, world.D.getCounters().PiecesRemoved)
				end
				expect(totals[1]).toBe(5) -- 상한 딱 그만큼
				expect(totals[2]).toBe(10) -- 서 있어도 건너뛰지 않고 이어서
				expect(totals[3]).toBe(15)
				for _, record in world.removedSignals() do
					expect(record.Removed).toBeLessThanOrEqual(5)
				end
				expect(world.D.getCounters().ContactSkipped).toBe(0)
				expect(world.siteInfo(id).AliveCount).toBeLessThan(world.siteInfo(id).PieceCount)
			end
		)

		t.test("기지 구조물은 접촉 대상이 아니다(HP 도 조각도 그대로)", function()
			local world = newWorld()
			local monster = spawnMonster(world, Vector3.new(1000, 40, 1000)) -- Hq 한가운데
			world.setMonsterBox(monster, Vector3.new(30, 30, 30))
			contactTick(world)
			contactTick(world)
			expect(world.siteInfo("BaseA/Hq").State).toBe("Intact")
			expect(select(1, world.structureHp("BaseA/Hq"))).toBe(4000)
			expect(#world.removedSignals()).toBe(0)
			expect(world.D.getCounters().ContactTicks).toBe(2)
		end)

		t.test("사람(괴수가 아님)과 죽은 괴수는 무시한다", function()
			local world = newWorld()
			local id = world.buildingId("Mid")
			local _, human = world.addPlayerAt("Walker", Vector3.new(-300, 40, 300)) -- 건물 한가운데에 선 사람
			expect(human).never.toBeNil()
			contactTick(world)
			expect(world.siteInfo(id).State).toBe("Intact")
			local monster, humanoid = spawnMonster(world, Vector3.new(-300, 40, 300))
			world.setMonsterBox(monster, Vector3.new(20, 20, 20))
			humanoid.Health = 0 -- 죽었다
			contactTick(world)
			expect(world.siteInfo(id).State).toBe("Intact")
			humanoid.Health = 100 -- 살아나면 점검한다
			contactTick(world)
			expect(world.siteInfo(id).State).toBe("Fractured")
		end)

		t.test("몸 상자가 건물 위(공중)에 있으면 닿지 않는다", function()
			local world = newWorld()
			local id = world.buildingId("Mid")
			local monster = spawnMonster(world, Vector3.new(-300, 400, 300)) -- 건물 꼭대기(y 92) 위
			world.setMonsterBox(monster, Vector3.new(30, 30, 30))
			contactTick(world)
			expect(world.siteInfo(id).State).toBe("Intact")
			world.moveMonster(monster, Vector3.new(-300, 100, 300)) -- 상자 아래 면 85 < 92 + 여유: 윗층과 겹친다
			contactTick(world)
			expect(world.siteInfo(id).State).toBe("Fractured")
		end)

		t.test("MaxMonsters: 앞에서 그 마리 수까지만 점검한다", function()
			local world = twinWorld({
				Destruction = function(section)
					section.Contact.MaxMonsters = 1
				end,
			})
			local first = spawnMonster(world, Vector3.new(500, 40, 500))
			local second = spawnMonster(world, Vector3.new(500, 40, 540))
			world.setMonsterBox(first, Vector3.new(10, 10, 10))
			world.setMonsterBox(second, Vector3.new(10, 10, 10))
			contactTick(world)
			expect(world.siteInfo("Low1").State).toBe("Fractured")
			expect(world.siteInfo("Low2").State).toBe("Intact")
		end)

		t.test(
			"MaxSitesPerMonster: 한 괴수가 한 틱에 건드리는 건물은 가까운 순 상한까지",
			function()
				local world = twinWorld({
					Destruction = function(section)
						section.Contact.MaxSitesPerMonster = 1
					end,
				})
				local monster = spawnMonster(world, Vector3.new(500, 40, 516)) -- 두 건물 사이(Low1 에 더 가깝다)
				world.setMonsterBox(monster, Vector3.new(30, 30, 30)) -- 두 건물 모두 닿는 큰 몸
				contactTick(world)
				expect(world.siteInfo("Low1").State).toBe("Fractured")
				expect(world.siteInfo("Low2").State).toBe("Intact")
				contactTick(world) -- 상한에 걸렸으니 서 있어도 다시 본다: 이번에도 가까운 Low1 만(Low2 는 영영 못 닿는 한계 — 계약 §3.9)
				expect(world.D.getCounters().ContactSkipped).toBe(0)
			end
		)

		t.test("Contact.Enabled = false 면 접촉 점검을 하지 않는다", function()
			local world = newWorld({
				Destruction = function(section)
					section.Contact.Enabled = false
				end,
			})
			local monster = spawnMonster(world, Vector3.new(-300, 40, 300))
			world.setMonsterBox(monster, Vector3.new(20, 20, 20))
			contactTick(world)
			expect(world.siteInfo(world.buildingId("Mid")).State).toBe("Intact")
			expect(world.D.getCounters().ContactTicks).toBe(0)
		end)

		t.test(
			"복구로 건물이 되살아나면 서 있는 괴수와 다시 겹쳐 곧바로 또 떨어진다(접촉 기억 초기화)",
			function()
				local world = newWorld()
				local id = world.buildingId("Mid")
				local monster = spawnMonster(world, Vector3.new(-300, 40, 300))
				world.setMonsterBox(monster, Vector3.new(20, 20, 20))
				contactTick(world)
				expect(world.siteInfo(id).State).toBe("Fractured")
				expect(world.D.getCounters().Fractures).toBe(1)
				world.fastForward(Cfg.RestoreSeconds) -- 같은 Heartbeat 에서 복구 뒤 접촉 점검이 돈다
				expect(#world.restoredSignals()).toBe(1)
				expect(world.D.getCounters().Fractures).toBe(2)
				expect(world.siteInfo(id).State).toBe("Fractured")
			end
		)
	end)
end
