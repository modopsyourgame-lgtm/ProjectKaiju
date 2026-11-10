--!nonstrict
-- 반파 중 방공 포탑 꺼짐 시뮬레이션 스펙(실제 BaseService·AntiAirService·ProjectileService 소스를 가짜 세계에서 실행, D-020). 계약: docs/stages/stage-8.md §3.9·§9.2, 결정 D-208.
-- 사양 문장: "기지 구조물 HP 합계가 50% 이하가 되면 반파로 판정하고, 30분 뒤 기지 전체를 원상 재건한다."(반파 중 포탑이 꺼지는 것은 사양 외 결정 D-208 — Config.AntiAir.DisableWhenHalfDestroyed)
--   반파 → 같은 상황에서 발사 없음(DisabledTicks)·재건 → 다시 발사·DisableWhenHalfDestroyed = false 면 반파여도 발사·다른 기지 포탑 무영향.
-- 기지 A(지상, 중심 (1000, 1000)) 방공 4자리, 기지 C(해군, (1000, 4000)) 방공 4자리. 괴수 A 는 기지 A 북쪽 (1000, 40, 800), 괴수 C 는 기지 C 북쪽 (1000, 40, 3800)
-- — 각각 자기 기지 포탑 4대의 사거리(500) 안이고 다른 기지 포탑에는 닿지 않는다. 구조물·패드는 CanQuery = false 로 둬서 가시선을 가리지 않는다.
return function(t)
	local ServiceWorld = require("../../support/ServiceWorld")
	local BaseWorld = require("../../support/BaseWorld")
	local MapWorld = require("../../support/MapWorld")
	local Vector3 = MapWorld.Vector3
	local expect = t.expect

	local Names = t.load("shared/Names")
	local BaseCfg = t.load("shared/Config/Base")
	local SERVICES = {
		"FactionService",
		"RelationService",
		"CombatService",
		"VehicleService",
		"ProjectileService",
		"BaseService",
		"AntiAirService",
	}
	local SOURCE = { Kind = "Melee" }
	local MONSTER_HEALTH = 60000
	local REBUILD = BaseCfg.RebuildSeconds

	local function newWorld(config)
		local world = ServiceWorld.new({
			services = SERVICES,
			base = { bases = BaseWorld.defaultBases(), queryable = false },
			config = config,
		})
		expect(world.init()).toBeNil()
		world.start()
		world.addGround(20)
		world.AntiAir = world.Services.AntiAirService
		world.Base = world.Services.BaseService
		return world
	end

	local function monsterNear(world, x, z)
		return world.addMonster({ Position = Vector3.new(x, 40, z), MonsterId = "Bio_Land_T1", Health = MONSTER_HEALTH })
	end

	-- 기지 A 합계를 정확히 절반(6150/12300)까지 깎아 반파로 만든다
	local function halfDestroyA(world)
		world.Base.damageStructure("BaseA/Hq", 4000, SOURCE)
		world.Base.damageStructure("BaseA/BarracksA", 2000, SOURCE)
		world.Base.damageStructure("BaseA/Garage", 150, SOURCE)
		expect(world.Base.getBaseStatus("BaseA").State).toBe(Names.BaseState.HalfDestroyed)
	end

	-- 발사한 포탑 Id(OwnerKey 의 "AntiAir:" 뒤)를 정렬해서
	local function shooters(world)
		local ids = {}
		for _, shot in world.shots() do
			table.insert(ids, string.sub(shot.OwnerKey, #"AntiAir:" + 1))
		end
		table.sort(ids)
		return ids
	end

	t.describe("반파된 기지의 포탑은 꺼진다", function()
		t.test("온전한 기지는 괴수가 사거리 안이면 포탑 4대가 모두 쏜다(대조)", function()
			local world = newWorld()
			monsterNear(world, 1000, 800)
			world.stepAntiAir()
			expect(shooters(world)).toEqual({ "BaseA/AA1", "BaseA/AA2", "BaseA/AA3", "BaseA/AA4" })
		end)

		t.test(
			"반파가 되면 같은 상황에서 발사가 없다(DisabledTicks)·포탑 Enabled = false",
			function()
				local world = newWorld()
				monsterNear(world, 1000, 800)
				halfDestroyA(world)
				world.stepAntiAir(4)
				expect(#world.shots()).toBe(0)
				local counters = world.AntiAir.getCounters()
				expect(counters.DisabledTicks).toBe(4 * 4) -- 기지 A 포탑 4대 × 4틱
				expect(counters.Targeted).toBe(0) -- 꺼진 포탑은 표적도 고르지 않는다
				for _, turret in world.AntiAir.getTurrets() do
					expect(turret.Enabled).toBe(turret.BaseId ~= "BaseA")
				end
			end
		)

		t.test("반파 도중에 꺼진다: 쏘던 포탑이 반파 진입 다음 틱부터 멈춘다", function()
			local world = newWorld()
			monsterNear(world, 1000, 800)
			world.stepAntiAir()
			expect(#world.shots()).toBe(4)
			halfDestroyA(world)
			world.stepAntiAir(20) -- 발사 주기(2.5초)보다 길게
			expect(#world.shots()).toBe(4)
		end)

		t.test("꺼진 포탑은 포신도 돌리지 않는다", function()
			local world = newWorld()
			monsterNear(world, 1000, 800)
			halfDestroyA(world)
			local barrel = world.AntiAir.getTurrets()[1].Model:FindFirstChild("Barrel", true)
			local before = barrel.CFrame
			world.stepAntiAir(4)
			expect(barrel.CFrame == before).toBe(true)
		end)
	end)

	t.describe("재건되면 다시 쏜다", function()
		t.test("반파 → 30분 → 재건 → 같은 괴수에게 다시 발사(LastShotAt 기록)", function()
			local world = newWorld()
			monsterNear(world, 1000, 800)
			halfDestroyA(world)
			world.fastForward(REBUILD - 1)
			expect(#world.shots()).toBe(0)
			expect(world.Base.getBaseStatus("BaseA").State).toBe(Names.BaseState.HalfDestroyed)
			world.stepBase() -- 재건 시각
			expect(world.Base.getBaseStatus("BaseA").State).toBe(Names.BaseState.Intact)
			world.stepAntiAir()
			expect(shooters(world)).toEqual({ "BaseA/AA1", "BaseA/AA2", "BaseA/AA3", "BaseA/AA4" })
			for _, turret in world.AntiAir.getTurrets() do
				expect(turret.Enabled).toBe(true)
			end
			expect(world.AntiAir.getTurrets()[1].LastShotAt).never.toBeNil()
		end)
	end)

	t.describe("DisableWhenHalfDestroyed = false", function()
		t.test("반파여도 쏜다(꺼짐 조건이 설정 하나에 달려 있다)", function()
			local world = newWorld({
				AntiAir = function(section)
					section.DisableWhenHalfDestroyed = false
				end,
			})
			monsterNear(world, 1000, 800)
			halfDestroyA(world)
			world.stepAntiAir()
			expect(#world.shots()).toBe(4)
			expect(world.AntiAir.getCounters().DisabledTicks).toBe(0)
		end)
	end)

	t.describe("다른 기지 포탑은 영향이 없다", function()
		t.test("기지 A 가 반파여도 기지 C 포탑은 자기 괴수에게 쏜다", function()
			local world = newWorld()
			monsterNear(world, 1000, 800) -- 기지 A 쪽
			monsterNear(world, 1000, 3800) -- 기지 C 쪽
			halfDestroyA(world)
			world.stepAntiAir()
			expect(shooters(world)).toEqual({ "BaseC/AA1", "BaseC/AA2", "BaseC/AA3", "BaseC/AA4" })
			-- 기지 C 가 반파되면 이번엔 C 가 멈춘다(A 는 재건 전이라 그대로 꺼짐)
			world.Base.damageStructure("BaseC/Hq", 4000, SOURCE)
			world.Base.damageStructure("BaseC/Barracks", 2000, SOURCE)
			world.Base.damageStructure("BaseC/Depot", 1800, SOURCE)
			expect(world.Base.getBaseStatus("BaseC").State).toBe(Names.BaseState.HalfDestroyed)
			world.stepAntiAir(20)
			expect(#world.shots()).toBe(4)
		end)

		t.test("반파는 그 기지 포탑만 끈다: 기지 A 반파 때 B·C 포탑은 Enabled", function()
			local world = newWorld()
			monsterNear(world, 1000, 800)
			halfDestroyA(world)
			world.stepAntiAir()
			for _, turret in world.AntiAir.getTurrets() do
				expect(turret.Enabled).toBe(turret.BaseId ~= "BaseA")
			end
		end)
	end)
end
