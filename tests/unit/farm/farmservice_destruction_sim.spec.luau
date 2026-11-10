--!nonstrict
-- FarmService 9a 건물 파괴 연동 시뮬레이션 스펙(실제 FarmService 소스 + 가짜/진짜 DestructionService, ServiceWorld 의 가짜 세계, D-020). 계약: docs/stages/stage-10a.md §3.6 9a 연동·§9, 결정 D-247.
-- 사양 문장: 9a "파괴된 건물은 30분 뒤 원상 복구한다." — 9a 로 부서진 집은 파밍할 수 없고(상호작용 시 DestructionService.getSite 의 State ~= "Intact" → Damaged), 복구되면 다시 가능하다.
--   PiecesRemoved → 그 지점 프롬프트 끔 · SiteRestored → 프롬프트 켬(지점이 Ready 일 때만). 판정은 항상 상호작용 시 getSite 가 정본이고 프롬프트는 표시용이다.
--   지점 상태(Phase)는 부서짐과 무관하게 유지된다(복구되면 비운 상태도 그대로 이어진다). getSite 가 nil(모르는 건물)이면 규칙은 Intact 로 본다.
return function(t)
	local ServiceWorld = require("../../support/ServiceWorld")
	local FarmWorld = require("../../support/FarmWorld")
	local expect = t.expect

	local FarmCfg = t.load("shared/Config/Farm")
	local DestructionCfg = t.load("shared/Config/Destruction")
	local SERVICES =
		{ "FactionService", "RelationService", "CombatService", "WeaponService", "VehicleService", "FarmService" }
	local REAL_SERVICES = {
		"FactionService",
		"RelationService",
		"CombatService",
		"WeaponService",
		"VehicleService",
		"ProjectileService",
		"BaseService",
		"DestructionService",
		"FarmService",
	}
	local HOUSE_A, HOUSE_B = FarmWorld.IDS.A, FarmWorld.IDS.B
	local PISTOL = "Wpn_Pistol_T1"

	local function newWorld(services)
		local world = ServiceWorld.new({ services = services or SERVICES, farm = true })
		expect(world.init()).toBeNil()
		world.start()
		return world
	end

	local function siteOf(world, id)
		for _, site in world.farmSites() do
			if site.Id == id then
				return site
			end
		end
		return nil
	end

	local function farmOnce(world, player, houseId, itemId)
		world.clearFarmSends()
		world.setFarmRandom({ world.farmRandomFor(itemId or PISTOL) })
		world.triggerFarm(player, houseId)
		return world.farmResultsTo(player)
	end

	t.describe("부서진 집은 파밍할 수 없다", function()
		t.test(
			"PiecesRemoved 에 그 지점 프롬프트가 꺼지고 다른 집은 그대로다(지점 Phase 는 유지)",
			function()
				local world = newWorld()
				world.farmBreak(HOUSE_A)
				expect(world.farmPrompt(HOUSE_A).Enabled).toBe(false)
				expect(siteOf(world, HOUSE_A).Enabled).toBe(false)
				expect(siteOf(world, HOUSE_A).Phase).toBe("Ready")
				expect(world.farmPrompt(HOUSE_B).Enabled).toBe(true)
				world.farmBreak(HOUSE_A) -- 조각이 더 떨어져도 같다
				expect(world.farmPrompt(HOUSE_A).Enabled).toBe(false)
			end
		)

		t.test(
			"프롬프트를 억지로 눌러도(서버 신뢰 경계) Damaged 로 거절하고 지점·쿨다운을 쓰지 않는다",
			function()
				local world = newWorld()
				local player = world.addCivilianAt("A", HOUSE_A)
				world.farmBreak(HOUSE_A)
				world.clearFarmSends()
				world.triggerFarm(player, HOUSE_A)
				expect(world.farmCounters().Rejected.Damaged).toBe(1)
				expect(world.farmResultsTo(player)).toEqual({ { Kind = "Rejected", Code = "Damaged" } })
				expect(siteOf(world, HOUSE_A).Phase).toBe("Ready")
				expect(world.farmCounters().Loots.Weapon).toBe(0)
				-- 쿨다운을 쓰지 않았다: 복구되면 곧바로 성공한다
				world.farmRestore(HOUSE_A)
				world.advance(FarmCfg.Player.NoticeInterval)
				expect(farmOnce(world, player, HOUSE_A)[1].Code).toBe("Ok")
			end
		)

		t.test(
			"부서지는 중(Fracturing)도 부서진 것과 같다(Intact 가 아니면 모두 Damaged)",
			function()
				local world = newWorld()
				local player = world.addCivilianAt("A", HOUSE_A)
				world.farmBreak(HOUSE_A, "Fracturing")
				world.triggerFarm(player, HOUSE_A)
				expect(world.farmCounters().Rejected.Damaged).toBe(1)
			end
		)

		t.test("다른 집은 영향이 없다(그 집 곁에서는 그대로 파밍된다)", function()
			local world = newWorld()
			local player = world.addCivilianAt("A", HOUSE_B)
			world.farmBreak(HOUSE_A)
			expect(farmOnce(world, player, HOUSE_B)[1].Code).toBe("Ok")
		end)
	end)

	t.describe("복구되면 다시 가능하다", function()
		t.test("SiteRestored 에 프롬프트가 켜지고 상호작용이 성공한다", function()
			local world = newWorld()
			local player = world.addCivilianAt("A", HOUSE_A)
			world.farmBreak(HOUSE_A)
			world.farmRestore(HOUSE_A)
			expect(world.farmPrompt(HOUSE_A).Enabled).toBe(true)
			expect(siteOf(world, HOUSE_A).Enabled).toBe(true)
			expect(farmOnce(world, player, HOUSE_A)[1].Code).toBe("Ok")
		end)

		t.test(
			"비운 지점이 부서졌다 복구돼도 비운 상태는 이어진다(프롬프트는 꺼진 채, 재충전 때 켜진다)",
			function()
				local world = newWorld()
				local player = world.addCivilianAt("A", HOUSE_A)
				farmOnce(world, player, HOUSE_A)
				world.farmBreak(HOUSE_A)
				world.farmRestore(HOUSE_A)
				expect(siteOf(world, HOUSE_A).Phase).toBe("Empty")
				expect(world.farmPrompt(HOUSE_A).Enabled).toBe(false)
				world.stepFarm(FarmCfg.Refill.Seconds + FarmCfg.Refill.CheckInterval)
				expect(siteOf(world, HOUSE_A).Phase).toBe("Ready")
				expect(world.farmPrompt(HOUSE_A).Enabled).toBe(true)
			end
		)

		t.test(
			"부서진 채 재충전 시각이 지나면 지점은 Ready 가 되지만 프롬프트는 복구될 때까지 꺼져 있다",
			function()
				local world = newWorld()
				local player = world.addCivilianAt("A", HOUSE_A)
				farmOnce(world, player, HOUSE_A)
				world.farmBreak(HOUSE_A)
				world.stepFarm(FarmCfg.Refill.Seconds + FarmCfg.Refill.CheckInterval)
				expect(siteOf(world, HOUSE_A).Phase).toBe("Ready")
				expect(world.farmPrompt(HOUSE_A).Enabled).toBe(false)
				world.farmRestore(HOUSE_A)
				expect(world.farmPrompt(HOUSE_A).Enabled).toBe(true)
			end
		)

		t.test("forceRefill 도 집이 부서져 있으면 프롬프트를 켜지 않는다", function()
			local world = newWorld()
			local player = world.addCivilianAt("A", HOUSE_A)
			farmOnce(world, player, HOUSE_A)
			world.farmBreak(HOUSE_A)
			expect(world.farmService().forceRefill(HOUSE_A)).toBe(true)
			expect(world.farmPrompt(HOUSE_A).Enabled).toBe(false)
		end)
	end)

	t.describe("모르는 건물·맵 재생성", function()
		t.test("DestructionService 가 모르는 집(getSite = nil)은 온전한 것으로 본다", function()
			local world = newWorld()
			local player = world.addCivilianAt("A", HOUSE_A)
			world.farmBreak(HOUSE_A)
			world.farmForgetSite(HOUSE_A)
			expect(farmOnce(world, player, HOUSE_A)[1].Code).toBe("Ok")
		end)

		t.test("DestructionService 가 없는 세계에서도 파밍은 된다(항상 온전)", function()
			local world = newWorld()
			local player = world.addCivilianAt("A", HOUSE_A)
			world.Services.DestructionService = nil
			world.farmService().Init(world.ctx)
			world.farmService().Start(world.ctx)
			expect(farmOnce(world, player, HOUSE_A)[1].Code).toBe("Ok")
		end)

		t.test(
			"부서진 채로 맵이 재생성되면 새 프롬프트는 꺼진 채 만들어진다(복구 때 켜진다)",
			function()
				local world = newWorld()
				world.farmBreak(HOUSE_A)
				world.regenerateBuildings()
				expect(world.farmPrompt(HOUSE_A).Enabled).toBe(false)
				expect(world.farmPrompt(HOUSE_B).Enabled).toBe(true)
				world.farmRestore(HOUSE_A)
				expect(world.farmPrompt(HOUSE_A).Enabled).toBe(true)
			end
		)
	end)

	t.describe(
		"진짜 DestructionService 와 맞물린다(폭발 → 조각 → PiecesRemoved → 30분 복구 → SiteRestored)",
		function()
			t.test(
				"폭발로 집이 부서지면 프롬프트가 꺼지고 Damaged 로 거절되며, 복구되면 다시 가능하다",
				function()
					local world = newWorld(REAL_SERVICES)
					world.addGround(20)
					local player = world.addCivilianAt("A", HOUSE_A)
					expect(world.farmPrompt(HOUSE_A).Enabled).toBe(true)
					world.explode({ Position = world.buildingCenter(HOUSE_A), Radius = 16 })
					expect(world.siteInfo(HOUSE_A).State).never.toBe("Intact")
					expect(world.farmPrompt(HOUSE_A).Enabled).toBe(false)
					world.triggerFarm(player, HOUSE_A)
					expect(world.farmCounters().Rejected.Damaged).toBe(1)
					world.fastForward(DestructionCfg.RestoreSeconds + 10)
					expect(world.siteInfo(HOUSE_A).State).toBe("Intact")
					expect(world.farmPrompt(HOUSE_A).Enabled).toBe(true)
					world.advance(FarmCfg.Player.NoticeInterval)
					expect(farmOnce(world, player, HOUSE_A)[1].Code).toBe("Ok")
				end
			)
		end
	)
end
