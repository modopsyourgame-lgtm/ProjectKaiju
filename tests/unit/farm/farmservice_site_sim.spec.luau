--!nonstrict
-- FarmService 지점·상호작용·재충전 시뮬레이션 스펙(실제 FarmService·FarmSites 소스를 ServiceWorld 의 가짜 세계에서 실행, D-020). 계약: docs/stages/stage-10a.md §3.6·§9, 결정 D-247·D-253·D-254.
-- 사양 문장: "맵의 집에서 파밍한다"(집 하나당 1곳) / "파밍은 민간인만"(서버가 진영·거리·지점 상태·플레이어 쿨다운을 검증) / "파밍 지점은 일정 시간 뒤 다시 채워진다(Config)" / "서버 권한".
-- 순수 규칙(검사 순서·경계)은 farmsite.spec. 여기서는 "연결부가 규칙을 어떤 서버 사실로 부르고 결과를 어떻게 적용하는가"를 본다. 무기·차량·부품 지급은 farmservice_loot_sim.
-- 건물: 집 셋("FarmHouseA·B·C", 서로 60 떨어진 한 줄)과 CityMid 하나(지점이 아님). 집 곁에 선 사람(루트 높이 = 지면 + RootToFoot)은 서버 판정을 통과한다.
return function(t)
	local ServiceWorld = require("../../support/ServiceWorld")
	local FarmWorld = require("../../support/FarmWorld")
	local MapWorld = require("../../support/MapWorld")
	local Vector3 = MapWorld.Vector3
	local expect = t.expect

	local Names = t.load("shared/Names")
	local FarmCfg = t.load("shared/Config/Farm")
	local SERVICES =
		{ "FactionService", "RelationService", "CombatService", "WeaponService", "VehicleService", "FarmService" }
	local HOUSE_A, HOUSE_B, HOUSE_C = FarmWorld.IDS.A, FarmWorld.IDS.B, FarmWorld.IDS.C
	local MID = FarmWorld.IDS.Mid
	local SITE = FarmCfg.Site
	local PISTOL = "Wpn_Pistol_T1"

	local function newWorld(config, farm, services)
		local world = ServiceWorld.new({
			services = services or SERVICES,
			farm = farm == nil and true or farm,
			config = config,
		})
		expect(world.init()).toBeNil()
		world.start()
		return world
	end

	-- 한 번 뒤진다(권총이 뽑히도록 난수를 정한다). 돌려주는 값: 결과 목록(그 사람에게 간 Farm.Result)
	local function loot(world, player, houseId, itemId)
		world.setFarmRandom({ world.farmRandomFor(itemId or PISTOL) })
		world.triggerFarm(player, houseId)
		return world.farmResultsTo(player)
	end

	local function siteOf(world, id)
		for _, site in world.farmSites() do
			if site.Id == id then
				return site
			end
		end
		return nil
	end

	local function partCount(world)
		local count = 0
		for _, instance in world.workspace:GetDescendants() do
			if instance.Size ~= nil and instance.CFrame ~= nil then
				count += 1
			end
		end
		return count
	end

	t.describe("지점 만들기: 집 하나당 1곳", function()
		t.test(
			"집(House)마다 프롬프트 하나와 Tag.FarmSite 가 붙고 CityMid 같은 다른 건물에는 없다",
			function()
				local world = newWorld()
				for _, id in { HOUSE_A, HOUSE_B, HOUSE_C } do
					local proxy = world.proxy(id)
					expect(world.CollectionService:HasTag(proxy, Names.Tag.FarmSite)).toBe(true)
					expect(world.farmPrompt(id).Parent).toBe(proxy)
					expect(world.farmPrompt(id).Name).toBe("FarmPrompt")
				end
				expect(world.proxy(MID):FindFirstChild("FarmPrompt")).toBeNil()
				expect(world.CollectionService:HasTag(world.proxy(MID), Names.Tag.FarmSite)).toBe(false)
				expect(#world.CollectionService:GetTagged(Names.Tag.FarmSite)).toBe(3)
				expect(world.farmCounters().Sites).toBe(3)
				local ids = {}
				for _, site in world.farmSites() do
					table.insert(ids, site.Id)
					expect(site.Phase).toBe("Ready")
					expect(site.RefillAt).toBeNil()
					expect(site.Enabled).toBe(true)
				end
				expect(ids).toEqual({ HOUSE_A, HOUSE_B, HOUSE_C })
			end
		)

		t.test(
			"프롬프트 속성은 Config.Farm.Site·Strings.Farm.Prompt 그대로이고 새 파트는 만들지 않는다",
			function()
				local world = newWorld()
				local prompt = world.farmPrompt(HOUSE_A)
				local strings = world.Config.Strings.Farm.Prompt
				expect(prompt.ActionText).toBe(strings.Action)
				expect(prompt.ObjectText).toBe(strings.Object)
				expect(prompt.HoldDuration).toBe(SITE.PromptHoldSeconds)
				expect(prompt.MaxActivationDistance).toBe(SITE.PromptActivationDistance)
				expect(prompt.RequiresLineOfSight).toBe(SITE.PromptRequiresLineOfSight)
				expect(prompt.KeyboardKeyCode).toBe(world.Enum.KeyCode[SITE.PromptKey])
				expect(prompt.Enabled).toBe(true)
				local without = newWorld(nil, true, { "FactionService", "RelationService" })
				expect(partCount(world)).toBe(partCount(without)) -- 프롬프트는 파트가 아니다: 집 프록시를 그대로 쓴다
			end
		)

		t.test("Config.Farm.Site.MaxSites 를 넘는 지점은 Id 순으로 앞에서부터만 만든다", function()
			local world = newWorld({
				Farm = function(section)
					section.Site.MaxSites = 2
				end,
			})
			expect(world.farmCounters().Sites).toBe(2)
			expect(#world.CollectionService:GetTagged(Names.Tag.FarmSite)).toBe(2)
			expect(world.proxy(HOUSE_C):FindFirstChild("FarmPrompt")).toBeNil()
		end)

		t.test("프록시가 없는 지점은 건너뛰고 경고는 한 번만 남긴다", function()
			local world = newWorld()
			world.proxy(HOUSE_B):Destroy()
			local before = #world.warnings
			world.fakes.MapService.setReady(true)
			expect(world.farmCounters().Sites).toBe(2)
			expect(siteOf(world, HOUSE_B)).toBeNil()
			expect(#world.warnings - before).toBe(1)
			expect(world.warnings[#world.warnings]).toContain(HOUSE_B)
		end)

		t.test(
			"맵 재생성(MapService.Ready 재발화) 시 이전 지점의 프롬프트·태그가 정리되고 새 프록시에 새로 생긴다",
			function()
				local world = newWorld()
				local oldProxy = world.proxy(HOUSE_A)
				local oldPrompt = world.farmPrompt(HOUSE_A)
				world.regenerateBuildings()
				expect(world.proxy(HOUSE_A) ~= oldProxy).toBe(true)
				expect(world.isDestroyed(oldPrompt)).toBe(true)
				expect(world.farmPrompt(HOUSE_A) ~= oldPrompt).toBe(true)
				expect(#world.CollectionService:GetTagged(Names.Tag.FarmSite)).toBe(3)
				expect(world.farmCounters().Sites).toBe(3)
				-- 새 지점은 처음 상태(이전에 비운 지점도 새로 찬다)
				local player = world.addCivilianAt("A", HOUSE_A)
				loot(world, player, HOUSE_A)
				expect(siteOf(world, HOUSE_A).Phase).toBe("Empty")
				world.regenerateBuildings()
				expect(siteOf(world, HOUSE_A).Phase).toBe("Ready")
				expect(siteOf(world, HOUSE_A).Enabled).toBe(true)
			end
		)

		t.test(
			"맵 생성 실패(MapService.Ready(false)) 시 지점·프롬프트·태그가 모두 사라지고 이후 성공하면 다시 생긴다",
			function()
				local world = newWorld()
				local oldPrompt = world.farmPrompt(HOUSE_A)
				local proxy = world.proxy(HOUSE_A)
				world.fakes.MapService.Ready:Fire(false)
				expect(world.farmSites()).toEqual({})
				expect(world.farmCounters().Sites).toBe(0)
				expect(world.isDestroyed(oldPrompt)).toBe(true)
				expect(proxy:FindFirstChild("FarmPrompt")).toBeNil()
				expect(#world.CollectionService:GetTagged(Names.Tag.FarmSite)).toBe(0)
				-- 실패 뒤 다시 성공하면(계획은 남아 있다) 새로 만든다
				world.fakes.MapService.setReady(true)
				expect(world.farmCounters().Sites).toBe(3)
				expect(#world.CollectionService:GetTagged(Names.Tag.FarmSite)).toBe(3)
			end
		)

		t.test(
			"Init 을 다시 불러도 연결이 겹치지 않는다(상호작용 한 번 = 처리 한 번)",
			function()
				local world = newWorld()
				local farm = world.farmService()
				local oldPrompt = world.farmPrompt(HOUSE_A)
				farm.Init(world.ctx)
				farm.Start(world.ctx)
				expect(world.isDestroyed(oldPrompt)).toBe(true)
				expect(#world.CollectionService:GetTagged(Names.Tag.FarmSite)).toBe(3)
				local player = world.addCivilianAt("A", HOUSE_A)
				loot(world, player, HOUSE_A)
				expect(world.farmCounters().Interactions).toBe(1)
				expect(world.farmCounters().Loots.Weapon).toBe(1)
				expect(world.farmCounters().Sites).toBe(3)
			end
		)
	end)

	t.describe(
		"서버가 진영·살아 있음·준비·거리·쿨다운·지점 상태를 검증한다(거절은 지점을 쓰지 않는다)",
		function()
			-- 거절 한 건: 그 코드 카운터가 1 늘고 아무것도 지급되지 않으며 지점 상태(기본 Ready)가 그대로다. 돌려주는 값: 그 사람에게 간 Farm.Result 목록
			local function expectRejected(world, player, houseId, code, phase)
				local before = world.farmCounters()
				local siteBefore = siteOf(world, houseId).Phase
				world.clearFarmSends()
				world.triggerFarm(player, houseId)
				local after = world.farmCounters()
				expect((after.Rejected[code] or 0) - (before.Rejected[code] or 0)).toBe(1)
				expect(siteOf(world, houseId).Phase).toBe(phase or "Ready")
				expect(siteOf(world, houseId).Phase).toBe(siteBefore)
				expect(after.Loots.Weapon).toBe(before.Loots.Weapon)
				return world.farmResultsTo(player)
			end

			t.test(
				"군인·진영 없는 사람은 WrongFaction(군인이 먼저 뒤져도 지점은 그대로)",
				function()
					local world = newWorld()
					local soldier = world.addPlayer("S")
					world.addHuman(soldier, { faction = "Military", position = world.nearHouse(HOUSE_A) })
					-- 민간인이 아닌 사람에게는 Farm.Result 를 보내지 않는다(토스트가 군인 HUD 를 가리지 않게)
					local results = expectRejected(world, soldier, HOUSE_A, "WrongFaction")
					expect(#results).toBe(0)
					local nobody = world.addPlayer("N")
					world.addCharacter(nobody, { position = world.nearHouse(HOUSE_A) })
					expect(#expectRejected(world, nobody, HOUSE_A, "WrongFaction")).toBe(0)
					expect(world.farmCounters().Interactions).toBe(2)
					expect(world.farmCounters().Notices).toBe(0)
				end
			)

			t.test("괴수도 파밍하지 못한다(WrongFaction)", function()
				local world = newWorld()
				local monster = world.addPlayer("M")
				world.spawnMonster(monster, { monsterId = "Bio_Land_T1", position = world.nearHouse(HOUSE_A) })
				expectRejected(world, monster, HOUSE_A, "WrongFaction")
			end)

			t.test("죽은 사람·부활 대기 중인 사람은 NotAlive", function()
				local world = newWorld()
				local player, model = world.addCivilianAt("A", HOUSE_A)
				world.setPhase(player, "Dead")
				expectRejected(world, player, HOUSE_A, "NotAlive")
				world.setPhase(player, "Alive")
				model:FindFirstChildOfClass("Humanoid").Health = 0
				expectRejected(world, player, HOUSE_A, "NotAlive")
			end)

			t.test("맵 계획이 없거나 스폰 게이트가 닫혀 있으면 NotReady", function()
				local world = newWorld()
				local player = world.addCivilianAt("A", HOUSE_A)
				world.setSpawnHeld(true)
				expectRejected(world, player, HOUSE_A, "NotReady")
				world.setSpawnHeld(false)
				local plan = world.fakes.MapService.plan
				world.fakes.MapService.plan = nil
				world.farmForgetSite(HOUSE_A) -- 가짜 DestructionService.getSite 가 계획 없이도 안전하도록(진짜는 사이트가 없으면 nil)
				expectRejected(world, player, HOUSE_A, "NotReady")
				world.fakes.MapService.plan = plan
				world.setFarmRandom({ world.farmRandomFor(PISTOL) })
				world.triggerFarm(player, HOUSE_A)
				expect(world.farmCounters().Loots.Weapon).toBe(1)
			end)

			t.test(
				"거리: 집 중심 수평 MaxDistance 까지는 통과(경계 포함)·조금만 넘어도 TooFar, 높이 차도 MaxHeightGap 이 경계",
				function()
					local world = newWorld()
					local player, model = world.addCivilianAt("A", HOUSE_A, { SITE.MaxDistance + 0.01, 0 })
					expectRejected(world, player, HOUSE_A, "TooFar") -- 서버가 캐릭터 루트를 직접 잰다
					local center = world.buildingCenter(HOUSE_A)
					world.moveCharacter(model, Vector3.new(center.X, center.Y + SITE.MaxHeightGap + 0.01, center.Z))
					expectRejected(world, player, HOUSE_A, "TooFar")
					world.moveCharacter(
						model,
						Vector3.new(center.X + SITE.MaxDistance, world.nearHouse(HOUSE_A).Y, center.Z)
					)
					world.setFarmRandom({ world.farmRandomFor(PISTOL) })
					world.triggerFarm(player, HOUSE_A)
					expect(world.farmCounters().Loots.Weapon).toBe(1) -- 수평 경계 정확히: 통과
					local other, otherModel = world.addCivilianAt("B", HOUSE_B)
					local centerB = world.buildingCenter(HOUSE_B)
					world.moveCharacter(otherModel, Vector3.new(centerB.X, centerB.Y + SITE.MaxHeightGap, centerB.Z))
					world.setFarmRandom({ world.farmRandomFor("Wpn_Smg_T1") })
					world.triggerFarm(other, HOUSE_B)
					expect(world.farmCounters().Loots.Weapon).toBe(2) -- 높이 차 경계 정확히: 통과
				end
			)

			-- D-377 2단계(높이 지형): 산지·고지 마을 집의 프록시는 그 자리 지면 위에 서므로 거리 판정(수평 + 높이 차)은 프록시 위치 기준이어야 한다(평지 GroundY 가정 없음).
			t.test(
				"높이 지형: 고지의 집에서도 집 곁(지면 위)이면 파밍되고, 평지 높이에 서 있으면 TooFar 다",
				function()
					local world = ServiceWorld.new({ services = SERVICES, farm = true })
					world.setRelief(function(x, _z)
						return 150 + math.max(0, x) / 20 -- 산비탈: 집마다 지면 높이가 다르다
					end)
					expect(world.init()).toBeNil()
					world.start()
					local flatY = world.farmGroundY()
					local heights = {}
					for index, id in { HOUSE_A, HOUSE_B, HOUSE_C } do
						local center = world.buildingCenter(id)
						expect(center.Y > flatY + 100).toBe(true) -- 프록시가 고지에 서 있다
						heights[center.Y] = true
						local player, model = world.addCivilianAt("P" .. index, id)
						expect(world.nearHouse(id).Y > flatY + 100).toBe(true)
						-- 평지 높이(그 자리 아래)에 서면 높이 차가 MaxHeightGap 을 넘어 TooFar
						world.moveCharacter(
							model,
							Vector3.new(center.X + 10, flatY + world.Config.Farm.Summon.RootToFoot, center.Z)
						)
						expectRejected(world, player, id, "TooFar")
						-- 집 곁 지면 위(루트 = 지면 + RootToFoot)에 서면 통과
						world.moveCharacter(model, world.nearHouse(id))
						world.setFarmRandom({ world.farmRandomFor(PISTOL) })
						world.triggerFarm(player, id)
						expect(world.farmCounters().Loots.Weapon).toBe(index)
					end
				end
			)

			t.test("다른 집 곁에 서 있으면 그 집의 프롬프트를 눌러도 TooFar", function()
				local world = newWorld()
				local player = world.addCivilianAt("A", HOUSE_A)
				expectRejected(world, player, HOUSE_B, "TooFar")
			end)

			t.test(
				"플레이어 쿨다운: 성공 직후 다른 집은 Cooldown·정확히 Cooldown 초 뒤에는 통과(경계 포함)",
				function()
					local world = newWorld()
					local player, model = world.addCivilianAt("A", HOUSE_A)
					loot(world, player, HOUSE_A)
					expect(world.farmCounters().Loots.Weapon).toBe(1)
					world.moveCharacter(model, world.nearHouse(HOUSE_B))
					expectRejected(world, player, HOUSE_B, "Cooldown")
					world.advance(FarmCfg.Player.Cooldown - 0.01)
					expectRejected(world, player, HOUSE_B, "Cooldown")
					world.advance(0.01)
					world.setFarmRandom({ world.farmRandomFor("Wpn_Smg_T1") })
					world.triggerFarm(player, HOUSE_B)
					expect(world.farmCounters().Loots.Weapon).toBe(2)
				end
			)

			t.test(
				"이미 비운 지점은 Empty(Kind = Empty)로 거절되고 다른 사람의 쿨다운·지점 상태에 영향이 없다",
				function()
					local world = newWorld()
					local first = world.addCivilianAt("A", HOUSE_A)
					loot(world, first, HOUSE_A)
					local second = world.addCivilianAt("B", HOUSE_A)
					local results = expectRejected(world, second, HOUSE_A, "Empty", "Empty")
					expect(results[1]).toEqual({ Kind = "Empty", Code = "Empty" })
					expect(world.farmCounters().Empty).toBe(1)
					expect(world.farmCounters().Loots.Weapon).toBe(1) -- 첫 사람의 파밍 하나뿐
					expect(siteOf(world, HOUSE_B).Phase).toBe("Ready")
				end
			)
		end
	)

	t.describe("거절 안내(Farm.Result)는 NoticeInterval 이상 간격으로만 보낸다", function()
		t.test(
			"연타하면 첫 거절만 보내고 간격이 지나면 다시 보낸다(카운터는 모두 센다)",
			function()
				local world = newWorld()
				local civilian = world.addCivilianAt("S", HOUSE_A)
				world.clearFarmSends()
				for _ = 1, 5 do
					world.triggerFarm(civilian, HOUSE_B) -- 다른 집 프롬프트 = TooFar
				end
				expect(#world.farmResultsTo(civilian)).toBe(1)
				expect(world.farmCounters().Rejected.TooFar).toBe(5)
				expect(world.farmCounters().Notices).toBe(1)
				world.advance(FarmCfg.Player.NoticeInterval - 0.01)
				world.triggerFarm(civilian, HOUSE_B)
				expect(#world.farmResultsTo(civilian)).toBe(1)
				world.advance(0.01)
				world.triggerFarm(civilian, HOUSE_B)
				expect(#world.farmResultsTo(civilian)).toBe(2) -- 경계(>=)에서 보낸다
				expect(world.farmCounters().Notices).toBe(2)
			end
		)

		t.test(
			"군인이 연타해도 WrongFaction 안내는 한 번도 가지 않는다(카운터만 센다)",
			function()
				local world = newWorld()
				local soldier = world.addPlayer("S")
				world.addHuman(soldier, { faction = "Military", position = world.nearHouse(HOUSE_A) })
				world.clearFarmSends()
				for _ = 1, 5 do
					world.triggerFarm(soldier, HOUSE_A)
				end
				world.advance(FarmCfg.Player.NoticeInterval)
				world.triggerFarm(soldier, HOUSE_A)
				expect(#world.farmResultsTo(soldier)).toBe(0)
				expect(world.farmCounters().Rejected.WrongFaction).toBe(6)
				expect(world.farmCounters().Notices).toBe(0)
			end
		)

		t.test("안내는 그 사람에게만 가고 다른 사람의 간격 계산과 섞이지 않는다", function()
			local world = newWorld()
			local a = world.addCivilianAt("A", HOUSE_A)
			local b = world.addCivilianAt("B", HOUSE_B)
			world.clearFarmSends()
			world.triggerFarm(a, HOUSE_B)
			world.triggerFarm(b, HOUSE_A)
			expect(#world.farmResultsTo(a)).toBe(1)
			expect(#world.farmResultsTo(b)).toBe(1)
		end)
	end)

	t.describe("재충전: 비면 프롬프트가 꺼지고 Config 시간 뒤 다시 켜진다", function()
		local function emptyOnce(world)
			local player = world.addCivilianAt("A", HOUSE_A)
			loot(world, player, HOUSE_A)
			return player
		end

		t.test(
			"성공하면 지점이 Empty 가 되고 프롬프트가 꺼진다(RefillAt = 지금 + Refill.Seconds)",
			function()
				local world = newWorld()
				local now = world.workspace:GetServerTimeNow()
				emptyOnce(world)
				local site = siteOf(world, HOUSE_A)
				expect(site.Phase).toBe("Empty")
				expect(site.Enabled).toBe(false)
				expect(world.farmPrompt(HOUSE_A).Enabled).toBe(false)
				expect(site.RefillAt).toBeNear(now + FarmCfg.Refill.Seconds, 1e-6)
				expect(siteOf(world, HOUSE_B).Phase).toBe("Ready") -- 다른 집은 그대로
				expect(siteOf(world, HOUSE_B).Enabled).toBe(true)
			end
		)

		t.test(
			"Refill.Seconds 가 지나기 전에는 꺼진 채이고 지나면 (확인 주기 안에) Ready·프롬프트 켜짐",
			function()
				local world = newWorld()
				emptyOnce(world)
				world.stepFarm(FarmCfg.Refill.Seconds - FarmCfg.Refill.CheckInterval * 2)
				expect(siteOf(world, HOUSE_A).Phase).toBe("Empty")
				expect(world.farmPrompt(HOUSE_A).Enabled).toBe(false)
				world.stepFarm(FarmCfg.Refill.CheckInterval * 3)
				expect(siteOf(world, HOUSE_A).Phase).toBe("Ready")
				expect(siteOf(world, HOUSE_A).RefillAt).toBeNil()
				expect(world.farmPrompt(HOUSE_A).Enabled).toBe(true)
				expect(world.farmCounters().Refills).toBe(1)
			end
		)

		t.test(
			"Debug.Farm.RefillTimeScale 은 지점을 비우는 순간의 재충전 시각 계산에만 곱해진다",
			function()
				local world = newWorld({
					Debug = function(section)
						section.Farm.RefillTimeScale = 0.1
					end,
				})
				emptyOnce(world)
				world.stepFarm(FarmCfg.Refill.Seconds * 0.1 - FarmCfg.Refill.CheckInterval * 2)
				expect(siteOf(world, HOUSE_A).Phase).toBe("Empty")
				world.stepFarm(FarmCfg.Refill.CheckInterval * 3)
				expect(siteOf(world, HOUSE_A).Phase).toBe("Ready")
			end
		)

		t.test("다시 찬 지점은 또 뒤질 수 있다(쿨다운이 지난 같은 사람)", function()
			local world = newWorld()
			local player = emptyOnce(world)
			world.stepFarm(FarmCfg.Refill.Seconds + FarmCfg.Refill.CheckInterval)
			world.setFarmRandom({ world.farmRandomFor("Wpn_Smg_T1") })
			world.triggerFarm(player, HOUSE_A)
			expect(world.farmCounters().Loots.Weapon).toBe(2)
			expect(siteOf(world, HOUSE_A).Phase).toBe("Empty")
		end)

		t.test(
			"forceRefill: 비어 있던 지점만 즉시 채운다(이미 찬 지점·모르는 지점은 false)",
			function()
				local world = newWorld()
				emptyOnce(world)
				local farm = world.farmService()
				expect(farm.forceRefill(HOUSE_B)).toBe(false)
				expect(farm.forceRefill("NoSuchSite")).toBe(false)
				expect(farm.forceRefill(HOUSE_A)).toBe(true)
				expect(siteOf(world, HOUSE_A).Phase).toBe("Ready")
				expect(world.farmPrompt(HOUSE_A).Enabled).toBe(true)
				expect(farm.forceRefill(HOUSE_A)).toBe(false)
			end
		)

		t.test(
			"Heartbeat 누적기는 하나: 빈 지점이 없으면 확인을 건너뛴다(재충전 0)·주기마다만 본다",
			function()
				local world = newWorld()
				world.stepFarm(FarmCfg.Refill.CheckInterval * 20)
				expect(world.farmCounters().Refills).toBe(0)
				local player = emptyOnce(world)
				local interval = FarmCfg.Refill.CheckInterval
				-- 주기보다 짧은 Heartbeat 를 여러 번 쏴도 (경계를 넘은 첫 틱에만) 확인한다
				world.stepFarm(FarmCfg.Refill.Seconds - 1, interval / 4)
				expect(siteOf(world, HOUSE_A).Phase).toBe("Empty")
				world.stepFarm(interval * 2, interval / 4)
				expect(siteOf(world, HOUSE_A).Phase).toBe("Ready")
				expect(player.Name).toBe("A")
			end
		)
	end)
end
