--!nonstrict
-- 시험 지원 ServiceWorld 의 10a단계 확장 스펙: opts.farm(9a 건물 부품 자동 켜기·기본 동작 불변)·가짜 plan.Buildings 와 집 프록시·가짜 DestructionService(getSite·farmBreak·farmRestore·
-- farmForgetSite)·지면 Raycast 주입(setFarmGround)·난수 주입(setFarmRandom·farmRandomFor)·민간인 도우미(nearHouse·addCivilianAt)·프롬프트 발사(triggerFarm)·시계(stepFarm)·
-- 본인에게 간 Farm.Result·Farm.State 읽기·Farm.GetState 호출.
-- 파밍 서버 시뮬레이션 스펙(farmservice_*·vehicleservice_civilian_*·farm_flow_sim)이 이 훅을 믿고 쓰므로 훅이 약속대로 도는지 확인한다.
-- (계약: docs/stages/stage-10a.md §3.6·§3.7·§9. 세계와 무관한 부분은 farmworld.spec, 클라이언트는 clientworld_farm.spec.)
-- 이 스펙은 FarmService·VehicleService 민간 분기·Farm* 순수 모듈 구현에 기대지 않는다(서비스 없이 훅만 본다. 서비스가 하는 일은 손으로 만든 가짜로 흉내 낸다).
-- 주의: toEqual 은 가짜 Instance(빈 표)끼리 항상 같다고 보므로 인스턴스 비교는 toBe 로 한다.
return function(t)
	local ServiceWorld = require("../../support/ServiceWorld")
	local FarmWorld = require("../../support/FarmWorld")
	local MapWorld = require("../../support/MapWorld")
	local Vector3 = MapWorld.Vector3
	local expect = t.expect

	local SERVICES = { "FactionService", "RelationService", "CombatService", "VehicleService", "ProjectileService" }
	local HELPERS = {
		"farmOpts",
		"farmState",
		"farmService",
		"farmSites",
		"farmCounters",
		"farmInventory",
		"grantFarm",
		"farmHouseId",
		"farmPrompt",
		"triggerFarm",
		"nearHouse",
		"addCivilian",
		"addCivilianAt",
		"stepFarm",
		"setFarmGround",
		"farmGroundY",
		"setFarmRandom",
		"farmRandomCalls",
		"farmRandomFor",
		"farmBreak",
		"farmRestore",
		"farmForgetSite",
		"farmGetState",
		"farmResultsTo",
		"farmStatesTo",
		"clearFarmSends",
	}
	local Names = t.load("shared/Names")
	local FarmCfg = t.load("shared/Config/Farm")
	local HOUSE_A = FarmWorld.IDS.A
	local HOUSE_B = FarmWorld.IDS.B
	local MID = FarmWorld.IDS.Mid

	local function newWorld(extra, farm)
		local opts = { services = SERVICES, farm = farm == nil and true or farm }
		for key, value in extra or {} do
			opts[key] = value
		end
		local world = ServiceWorld.new(opts)
		expect(world.init()).toBeNil()
		world.start()
		return world
	end

	local function near(vector, x, y, z)
		expect(vector.X).toBeNear(x, 1e-6)
		expect(vector.Y).toBeNear(y, 1e-6)
		expect(vector.Z).toBeNear(z, 1e-6)
	end

	local function ray(world, origin, direction)
		return world.workspace:Raycast(origin, direction, world.newRaycastParams())
	end

	-- FarmService 의 공개 API 모양만 가진 가짜(setRandom 이 받은 함수를 잡아 둔다). 서비스 구현에 기대지 않고 도우미를 시험한다.
	local function fakeFarmService()
		local fake = {
			Name = "FarmService",
			Priority = 86,
			randomFn = nil,
			randomSets = 0,
			granted = {},
		}
		function fake.setRandom(fn)
			fake.randomFn = fn
			fake.randomSets += 1
		end
		function fake.getSites()
			return { { Id = "S", Phase = "Ready", Enabled = true } }
		end
		function fake.getCounters()
			return { Sites = 1 }
		end
		function fake.getInventory(player)
			return { Vehicles = { Who = player.Name }, Mods = {} }
		end
		function fake.grantForTest(player, kind, itemId)
			table.insert(fake.granted, { player, kind, itemId })
			return true, "Ok"
		end
		return fake
	end

	t.describe("opts.farm 을 켜지 않으면 아무것도 바뀌지 않는다", function()
		t.test(
			"10a 도우미·집 프록시·가짜 DestructionService 가 없다(9a 만 켠 세계 포함)",
			function()
				for _, opts in
					{
						{ services = {} },
						{ services = SERVICES, destruction = true },
						{ services = SERVICES, farm = false },
					}
				do
					local world = ServiceWorld.new(opts)
					for _, name in HELPERS do
						expect(world[name]).toBeNil()
					end
					expect(world.Services.DestructionService).toBeNil()
					if opts.destruction then
						expect(function()
							world.proxy(HOUSE_A)
						end).toThrow("건물 프록시")
						expect(world.proxy(world.buildingId("House"))).never.toBeNil() -- 9a 기본 건물은 그대로
					end
				end
			end
		)

		t.test(
			"farm = true 가 아닌 세계의 raycast 는 지면 주입이 없다(9a 만 켠 세계는 박스 표적뿐)",
			function()
				local world = ServiceWorld.new({ services = SERVICES, destruction = true })
				expect(ray(world, Vector3.new(0, 50, 0), Vector3.new(0, -100, 0))).toBeNil()
			end
		)
	end)

	t.describe("opts.farm = true: 9a 건물 부품을 같이 켠다", function()
		t.test("destruction 옵션을 자동으로 켜고(world.destructionOpts) farmOpts 를 담는다", function()
			local world = newWorld()
			expect(world.destructionOpts).never.toBeNil()
			expect(world.farmOpts).toBeType("table")
			expect(world.proxy).toBeType("function")
		end)

		t.test("opts.destruction = false 와는 함께 쓸 수 없다(오류 메시지에 이유)", function()
			expect(function()
				ServiceWorld.new({ services = SERVICES, farm = true, destruction = false })
			end).toThrow("opts.destruction")
		end)

		t.test("farm 옵션 표는 그대로 world.farmOpts 로 남는다", function()
			local farm = { fakeDestruction = false }
			local world = ServiceWorld.new({ services = SERVICES, farm = farm })
			expect(world.farmOpts).toBe(farm)
		end)
	end)

	t.describe("가짜 plan.Buildings 와 집 프록시", function()
		t.test(
			"기본 = 집 셋 + CityMid: 프록시마다 Tag.MapBuilding·Attr.BuildingId·종류별 파트(플랜 Id 와 같다)",
			function()
				local world = newWorld()
				local ids = {}
				for _, record in world.buildings do
					table.insert(ids, record.Id)
					local proxy = world.proxy(record.Id)
					expect(world.CollectionService:HasTag(proxy, Names.Tag.MapBuilding)).toBe(true)
					expect(proxy:GetAttribute(Names.Attr.BuildingId)).toBe(record.Id)
				end
				expect(ids).toEqual({ FarmWorld.IDS.A, FarmWorld.IDS.B, FarmWorld.IDS.C, FarmWorld.IDS.Mid })
				expect(world.buildingRecord(MID).Kind).toBe("CityMid")
				expect(world.buildingRecord(HOUSE_A).Kind).toBe(FarmCfg.Site.Kind)
				expect(world.farmHouseId("B")).toBe(HOUSE_B)
			end
		)

		t.test(
			"가짜 MapService 계획의 Buildings 가 같은 목록이다(FarmSite.sitesFromPlan 이 읽는 곳)",
			function()
				local world = newWorld()
				expect(world.fakes.MapService.getPlan().Buildings).toBe(world.buildings)
			end
		)

		t.test("우선순위: farm.buildings > destruction.buildings > 기본", function()
			local DestructionWorld = require("../../support/DestructionWorld")
			local config = { Map = t.load("shared/Config/Map") }
			local function one(id)
				return {
					DestructionWorld.building({
						Id = id,
						Kind = "House",
						X = 300,
						Z = 300,
						W = 13,
						D = 15,
						Floors = 2,
						FloorHeight = config.Map.Towns.HouseFloorHeight,
					}),
				}
			end
			local both = newWorld(
				{ destruction = { buildings = one("FromDestruction") } },
				{ buildings = one("FromFarm") }
			)
			expect(#both.buildings).toBe(1)
			expect(both.buildings[1].Id).toBe("FromFarm")
			local onlyDestruction = newWorld({ destruction = { buildings = one("FromDestruction") } })
			expect(onlyDestruction.buildings[1].Id).toBe("FromDestruction")
			expect(#onlyDestruction.buildings).toBe(1)
		end)

		t.test(
			"farm.buildings 는 얼려서 쓴다(원본 목록을 나중에 바꿔도 계획은 그대로)",
			function()
				local DestructionWorld = require("../../support/DestructionWorld")
				local list = FarmWorld.defaultBuildings({ Map = t.load("shared/Config/Map") })
				local world = newWorld(nil, { buildings = list })
				table.remove(list, 1)
				expect(#world.buildings).toBe(4)
				expect(DestructionWorld.IDS).never.toBeNil()
			end
		)

		t.test(
			"regenerateBuildings: 새 프록시 인스턴스 + 가짜 MapService.Ready 재발화(맵 재생성 흉내)",
			function()
				local world = newWorld()
				local before = world.proxy(HOUSE_A)
				local ready = 0
				world.fakes.MapService.Ready:Connect(function()
					ready += 1
				end)
				world.regenerateBuildings()
				expect(ready).toBe(1)
				expect(world.proxy(HOUSE_A) ~= before).toBe(true)
			end
		)

		t.test("farmHouseId: A·B·C·Mid 만 받고 그 밖은 오류", function()
			local world = newWorld()
			expect(world.farmHouseId("C")).toBe(FarmWorld.IDS.C)
			expect(function()
				world.farmHouseId("D")
			end).toThrow("A·B·C·Mid")
		end)
	end)

	t.describe("가짜 DestructionService", function()
		t.test(
			"서비스 목록에 없으면 Name·Priority 85 의 가짜가 ctx.Services 에 들어간다(getSite·두 시그널)",
			function()
				local world = newWorld()
				local service = world.Services.DestructionService
				expect(service.Name).toBe("DestructionService")
				expect(service.Priority).toBe(85)
				expect(service.getSite).toBeType("function")
				expect(service.PiecesRemoved.Connect).toBeType("function")
				expect(service.SiteRestored.Connect).toBeType("function")
				expect(world.ctx.Services.DestructionService).toBe(service)
			end
		)

		t.test(
			"getSite: 계획에 있는 건물은 Intact 레코드(진짜 getSite 와 같은 필드), 계획에 없는 Id 는 nil",
			function()
				local world = newWorld()
				local site = world.siteInfo(HOUSE_A)
				expect(site.Id).toBe(HOUSE_A)
				expect(site.Kind).toBe("House")
				expect(site.State).toBe("Intact")
				expect(site.IsBase).toBe(false)
				expect(site.StandingRatio).toBe(1)
				expect(site.PieceCount).toBe(world.buildingRecord(HOUSE_A).EstParts)
				expect(site.AliveCount).toBe(site.PieceCount)
				expect(world.siteInfo("NoSuchHouse")).toBeNil()
			end
		)

		t.test(
			"farmBreak: 상태가 Fractured(또는 준 값)로 바뀌고 PiecesRemoved(id, 1, 0, Blast)가 한 번 발화·기록된다",
			function()
				local world = newWorld()
				world.farmBreak(HOUSE_A)
				expect(world.siteInfo(HOUSE_A).State).toBe("Fractured")
				expect(world.siteInfo(HOUSE_B).State).toBe("Intact") -- 다른 집은 그대로
				local removed = world.removedSignals()
				expect(#removed).toBe(1)
				expect(removed[1].SiteId).toBe(HOUSE_A)
				expect(removed[1].Removed).toBe(1)
				expect(removed[1].Collapsed).toBe(0)
				expect(removed[1].Cause).toBe("Blast")
				world.farmBreak(HOUSE_B, "Fracturing")
				expect(world.siteInfo(HOUSE_B).State).toBe("Fracturing")
				expect(#world.removedSignals()).toBe(2)
			end
		)

		t.test("farmRestore: Intact 로 되돌리고 SiteRestored(id)가 한 번 발화·기록된다", function()
			local world = newWorld()
			world.farmBreak(HOUSE_A)
			world.farmRestore(HOUSE_A)
			expect(world.siteInfo(HOUSE_A).State).toBe("Intact")
			expect(#world.restoredSignals()).toBe(1)
			expect(world.restoredSignals()[1].SiteId).toBe(HOUSE_A)
		end)

		t.test("신호를 직접 구독한 서비스도 받는다(FarmService 가 하는 방식)", function()
			local world = newWorld()
			local seen = {}
			local service = world.Services.DestructionService
			service.PiecesRemoved:Connect(function(siteId, removed, collapsed, cause)
				table.insert(seen, { "Removed", siteId, removed, collapsed, cause })
			end)
			service.SiteRestored:Connect(function(siteId)
				table.insert(seen, { "Restored", siteId })
			end)
			world.farmBreak(HOUSE_B)
			world.farmRestore(HOUSE_B)
			expect(seen).toEqual({ { "Removed", HOUSE_B, 1, 0, "Blast" }, { "Restored", HOUSE_B } })
		end)

		t.test(
			"farmForgetSite: getSite 가 nil(모르는 건물 → 규칙은 Intact 로 본다). 다시 부수면 돌아온다",
			function()
				local world = newWorld()
				world.farmForgetSite(HOUSE_A)
				expect(world.siteInfo(HOUSE_A)).toBeNil()
				expect(world.siteInfo(HOUSE_B)).never.toBeNil()
				world.farmBreak(HOUSE_A)
				expect(world.siteInfo(HOUSE_A).State).toBe("Fractured")
			end
		)

		t.test("fakeDestruction = false: 서비스가 없고 조작 도우미는 이유를 말하며 오류", function()
			local world = newWorld(nil, { fakeDestruction = false })
			expect(world.Services.DestructionService).toBeNil()
			expect(world.siteInfo(HOUSE_A)).toBeNil()
			expect(function()
				world.farmBreak(HOUSE_A)
			end).toThrow("가짜 DestructionService")
		end)

		t.test(
			"진짜 DestructionService 가 목록에 있으면 가짜를 두지 않고(진짜가 getSite 를 준다) 도우미는 world.explode 를 안내한다",
			function()
				local world = newWorld({
					services = {
						"FactionService",
						"RelationService",
						"CombatService",
						"VehicleService",
						"ProjectileService",
						"BaseService",
						"DestructionService",
					},
				})
				expect(world.farmState.fakeDestruction).toBeNil()
				expect(world.siteInfo(HOUSE_A).State).toBe("Intact")
				expect(function()
					world.farmBreak(HOUSE_A)
				end).toThrow("world.explode")
			end
		)
	end)

	t.describe("지면 Raycast 주입", function()
		local DOWN = Vector3.new(0, -100, 0)

		t.test(
			"기본 = 계획 GroundY 의 평면: 위에서 아래로 쏘면 법선 위·재질 Plastic·거리·위치가 맞다",
			function()
				local world = newWorld()
				local ground = world.farmGroundY()
				local hit = ray(world, Vector3.new(30, ground + 30, -20), DOWN)
				near(hit.Position, 30, ground, -20)
				near(hit.Normal, 0, 1, 0)
				expect(hit.Distance).toBeNear(30, 1e-6)
				expect(hit.Material).toBe(world.Enum.Material.Plastic)
				expect(hit.Instance.Name).toBe("FarmGround")
			end
		)

		t.test(
			"선분 길이 안에서만 맞는다: 길이가 모자라면(경계 정확히 닿으면 맞고, 조금 모자라면 못 맞는다)",
			function()
				local world = newWorld()
				local ground = world.farmGroundY()
				expect(ray(world, Vector3.new(0, ground + 30, 0), Vector3.new(0, -30, 0))).never.toBeNil()
				expect(ray(world, Vector3.new(0, ground + 30, 0), Vector3.new(0, -29.9, 0))).toBeNil()
			end
		)

		t.test(
			"시작점이 지면 아래거나 위·옆으로 쏘면 지면은 맞지 않는다(기존 박스 표적으로 계속)",
			function()
				local world = newWorld()
				local ground = world.farmGroundY()
				expect(ray(world, Vector3.new(0, ground - 1, 0), DOWN)).toBeNil()
				expect(ray(world, Vector3.new(0, ground + 30, 0), Vector3.new(0, 100, 0))).toBeNil()
				expect(ray(world, Vector3.new(0, ground + 30, 0), Vector3.new(100, 0, 0))).toBeNil()
			end
		)

		t.test(
			"setFarmGround(숫자): 그 높이의 평면 · nil: 기본으로 · false: 주입 끄기(아무것도 안 맞는다)",
			function()
				local world = newWorld()
				world.setFarmGround(55)
				near(ray(world, Vector3.new(0, 80, 0), DOWN).Position, 0, 55, 0)
				world.setFarmGround(false)
				expect(ray(world, Vector3.new(0, 80, 0), DOWN)).toBeNil()
				world.setFarmGround(nil)
				near(ray(world, Vector3.new(0, 80, 0), DOWN).Position, 0, world.farmGroundY(), 0)
				expect(function()
					world.setFarmGround("높다")
				end).toThrow("world.setFarmGround")
				expect(function()
					world.setFarmGround(0 / 0)
				end).toThrow("유한")
			end
		)

		t.test(
			"표 { Y, Normal, Material }: 법선(급경사)과 물 재질(이름 또는 Enum 항목)이 결과에 그대로 실린다",
			function()
				local world = newWorld()
				local slope = FarmWorld.slopeNormal(60)
				world.setFarmGround({ Y = 40, Normal = slope, Material = "Water" })
				local hit = ray(world, Vector3.new(0, 70, 0), DOWN)
				expect(hit.Normal).toBe(slope)
				expect(hit.Material).toBe(world.Enum.Material.Water)
				world.setFarmGround({ Y = 40, Material = world.Enum.Material.Grass })
				hit = ray(world, Vector3.new(0, 70, 0), DOWN)
				expect(hit.Material).toBe(world.Enum.Material.Grass)
				near(hit.Normal, 0, 1, 0)
			end
		)

		t.test(
			"함수(x, z): 위치마다 높이·표·nil(박스 표적으로 계속)·false(맞는 것 없음)를 고른다",
			function()
				local world = newWorld()
				world.setFarmGround(function(x, _z)
					if x < 0 then
						return false
					elseif x < 100 then
						return 30
					elseif x < 200 then
						return { Y = 10, Material = "Water" }
					end
					return nil
				end)
				expect(ray(world, Vector3.new(-5, 90, 0), DOWN)).toBeNil() -- false
				near(ray(world, Vector3.new(50, 90, 0), DOWN).Position, 50, 30, 0)
				local water = ray(world, Vector3.new(150, 90, 0), DOWN)
				near(water.Position, 150, 10, 0)
				expect(water.Material).toBe(world.Enum.Material.Water)
				expect(ray(world, Vector3.new(250, 90, 0), DOWN)).toBeNil() -- nil 이면 박스 표적(없음)
				local block = world.addPart(Vector3.new(250, 60, 0), Vector3.new(10, 2, 10), "Roof")
				world.addTarget(block)
				expect(ray(world, Vector3.new(250, 90, 0), DOWN).Instance).toBe(block)
			end
		)

		t.test(
			"world.setRaycastHandler 로 정한 핸들러가 지면보다 먼저다(nil 이면 지면으로 계속)",
			function()
				local world = newWorld()
				world.setRaycastHandler(function(origin)
					if origin.X > 500 then
						return false
					end
					return nil
				end)
				expect(ray(world, Vector3.new(600, 90, 0), DOWN)).toBeNil()
				expect(ray(world, Vector3.new(0, 90, 0), DOWN)).never.toBeNil()
			end
		)

		t.test(
			"지면 파트는 CanQuery·CanCollide 가 꺼져 있어 점검 상자(GetPartBoundsInBox)에 안 잡힌다",
			function()
				local world = newWorld()
				local ground = world.farmGroundY()
				local hit = ray(world, Vector3.new(0, ground + 30, 0), DOWN)
				expect(hit.Instance.CanQuery).toBe(false)
				expect(hit.Instance.CanCollide).toBe(false)
				local found = world.workspace:GetPartBoundsInBox(
					MapWorld.CFrame.new(0, ground + 1, 0),
					Vector3.new(10, 4, 10),
					world.OverlapParams.new()
				)
				expect(#found).toBe(0)
			end
		)

		t.test("farm.ground 옵션: false 면 처음부터 주입이 꺼져 있고 숫자면 그 높이다", function()
			local off = newWorld(nil, { ground = false })
			expect(ray(off, Vector3.new(0, 90, 0), DOWN)).toBeNil()
			local high = newWorld(nil, { ground = 33 })
			near(ray(high, Vector3.new(0, 90, 0), DOWN).Position, 0, 33, 0)
		end)

		t.test("호출은 기존 world.raycastCalls 에 남는다(IgnoreWater 포함)", function()
			local world = newWorld()
			local params = world.newRaycastParams()
			params.IgnoreWater = false
			world.workspace:Raycast(Vector3.new(0, 90, 0), DOWN, params)
			local call = world.raycastCalls[#world.raycastCalls]
			expect(call.IgnoreWater).toBe(false)
			expect(call.Hit).never.toBeNil()
		end)
	end)

	t.describe("민간인 도우미", function()
		t.test(
			"nearHouse: 프록시 중심 수평 + 오프셋, 높이 = 지면 + RootToFoot(Vector3·{x,z} 오프셋 둘 다)",
			function()
				local world = newWorld()
				local center = world.buildingCenter(HOUSE_A)
				local ground = world.farmGroundY()
				local rootY = ground + world.Config.Farm.Summon.RootToFoot
				near(
					world.nearHouse(HOUSE_A),
					center.X + FarmWorld.NEAR_OFFSET[1],
					rootY,
					center.Z + FarmWorld.NEAR_OFFSET[2]
				)
				near(world.nearHouse(HOUSE_A, { 3, -4 }), center.X + 3, rootY, center.Z - 4)
				near(world.nearHouse(HOUSE_A, Vector3.new(7, 99, 8)), center.X + 7, rootY, center.Z + 8)
			end
		)

		t.test(
			"기본 자리는 서버 판정(MaxDistance·MaxHeightGap)을 통과하는 곳이다(수평·높이 차 계산이 계약 식과 같다)",
			function()
				local world = newWorld()
				local proxy = world.proxy(HOUSE_A)
				local stand = world.nearHouse(HOUSE_A)
				local horizontal = math.sqrt((stand.X - proxy.Position.X) ^ 2 + (stand.Z - proxy.Position.Z) ^ 2)
				expect(horizontal).toBeLessThanOrEqual(FarmCfg.Site.MaxDistance)
				expect(math.abs(stand.Y - proxy.Position.Y)).toBeLessThanOrEqual(FarmCfg.Site.MaxHeightGap)
			end
		)

		t.test(
			"addCivilianAt: 진영 Civilian·살아 있는 캐릭터가 그 자리에 선다 / addCivilian 기본은 집 A 곁",
			function()
				local world = newWorld()
				local player, model = world.addCivilianAt("A", HOUSE_B)
				expect(world.Faction.getFaction(player)).toBe(Names.Faction.Civilian)
				near(
					model:GetPivot().Position,
					world.nearHouse(HOUSE_B).X,
					world.nearHouse(HOUSE_B).Y,
					world.nearHouse(HOUSE_B).Z
				)
				expect(model:FindFirstChildOfClass("Humanoid").Health).toBeGreaterThan(0)
				local other, otherModel = world.addCivilian("B")
				expect(world.Faction.getFaction(other)).toBe(Names.Faction.Civilian)
				near(
					otherModel:GetPivot().Position,
					world.nearHouse(HOUSE_A).X,
					world.nearHouse(HOUSE_A).Y,
					world.nearHouse(HOUSE_A).Z
				)
				local custom = world.addCivilian("C", Vector3.new(1, 25, 2))
				near(custom.Character:GetPivot().Position, 1, 25, 2)
			end
		)
	end)

	t.describe("프롬프트 발사", function()
		-- FarmService 가 만들 프롬프트를 손으로 만든다(이름 FarmPrompt, 집 프록시의 자식)
		local function addPrompt(world, houseId, handler)
			local prompt = world.newInstance("ProximityPrompt", FarmWorld.PROMPT_NAME)
			prompt.Parent = world.proxy(houseId)
			local seen = {}
			prompt.Triggered:Connect(function(player)
				table.insert(seen, player)
				if handler ~= nil then
					handler(player)
				end
			end)
			return prompt, seen
		end

		t.test("farmPrompt: 프록시의 FarmPrompt 를 돌려주고 없으면 이유를 말하며 오류", function()
			local world = newWorld()
			expect(function()
				world.farmPrompt(HOUSE_A)
			end).toThrow("FarmPrompt")
			local prompt = addPrompt(world, HOUSE_A)
			expect(world.farmPrompt(HOUSE_A)).toBe(prompt)
			expect(function()
				world.farmPrompt("NoSuchHouse")
			end).toThrow()
		end)

		t.test(
			"triggerFarm: Triggered(player)를 쏜다 / strict 면 꺼진(Enabled = false) 프롬프트는 쏘지 않는다",
			function()
				local world = newWorld()
				local prompt, seen = addPrompt(world, HOUSE_A)
				local player = world.addCivilianAt("A", HOUSE_A)
				expect(world.triggerFarm(player, HOUSE_A)).toBe(true)
				expect(#seen).toBe(1)
				expect(seen[1]).toBe(player)
				prompt.Enabled = false
				expect(world.triggerFarm(player, HOUSE_A, { strict = true })).toBe(false)
				expect(#seen).toBe(1)
				expect(world.triggerFarm(player, HOUSE_A)).toBe(true) -- 기본은 서버 신뢰 경계 시험용으로 꺼져 있어도 쏜다
				expect(#seen).toBe(2)
			end
		)

		t.test("핸들러가 yield 하면(동기 구간 위반) 시험 오류", function()
			local world = newWorld()
			addPrompt(world, HOUSE_A, function()
				world.task.wait(1)
			end)
			local player = world.addCivilianAt("A", HOUSE_A)
			expect(function()
				world.triggerFarm(player, HOUSE_A)
			end).toThrow("yield")
		end)
	end)

	t.describe("난수 주입(FarmService.setRandom)", function()
		local function worldWithFake()
			local fake = fakeFarmService()
			local world = newWorld({ overrides = { FarmService = fake } })
			return world, fake
		end

		t.test("FarmService 가 없으면 이유를 말하며 오류", function()
			local world = newWorld()
			expect(function()
				world.setFarmRandom({ 0.1 })
			end).toThrow("FarmService")
			expect(world.farmRandomCalls()).toBe(0)
		end)

		t.test(
			"목록: setRandom 에 함수가 들어가고 부를 때마다 다음 값·횟수가 센다·다 쓰면 오류",
			function()
				local world, fake = worldWithFake()
				world.setFarmRandom({ 0.1, 0.9 })
				expect(fake.randomSets).toBe(1)
				expect(world.farmRandomCalls()).toBe(0)
				expect(fake.randomFn()).toBe(0.1)
				expect(fake.randomFn()).toBe(0.9)
				expect(world.farmRandomCalls()).toBe(2)
				expect(function()
					fake.randomFn()
				end).toThrow("다 썼다")
			end
		)

		t.test("숫자 하나는 항상 같은 값(횟수만 센다)이고 [0, 1) 밖은 만들 때 오류", function()
			local world, fake = worldWithFake()
			world.setFarmRandom(0.5)
			expect(fake.randomFn()).toBe(0.5)
			expect(fake.randomFn()).toBe(0.5)
			expect(world.farmRandomCalls()).toBe(2)
			expect(function()
				world.setFarmRandom(1)
			end).toThrow("[0, 1)")
			expect(function()
				world.setFarmRandom({ 0.2, -0.1 })
			end).toThrow("2 번째")
			expect(fake.randomSets).toBe(1) -- 잘못된 값은 서비스에 닿지 않는다
		end)

		t.test(
			"함수: 부를 때마다 센다·범위 밖 반환은 시험 오류·nil 은 기본으로 되돌리고 횟수를 0 으로",
			function()
				local world, fake = worldWithFake()
				local value = 0.3
				world.setFarmRandom(function()
					return value
				end)
				expect(fake.randomFn()).toBe(0.3)
				expect(world.farmRandomCalls()).toBe(1)
				value = 1
				expect(function()
					fake.randomFn()
				end).toThrow("[0, 1)")
				world.setFarmRandom(nil)
				expect(fake.randomFn).toBeNil()
				expect(world.farmRandomCalls()).toBe(0)
				expect(function()
					world.setFarmRandom("0.5")
				end).toThrow("world.setFarmRandom")
			end
		)

		t.test(
			"farmRandomFor: FarmLoot.entries 순서·가중치로 그 상품이 뽑히는 난수(제외 표 반영)를 계산한다",
			function()
				local world, fake = worldWithFake()
				-- FarmLoot 구현에 기대지 않도록 entries 를 주입한다(patches 는 모듈을 읽은 직후 반환 표를 고친다)
				local patched = ServiceWorld.new({
					services = SERVICES,
					farm = true,
					overrides = { FarmService = fake },
					patches = {
						["Shared/Logic/FarmLoot"] = function(module)
							module.entries = function()
								return { { Id = "X", Weight = 1 }, { Id = "Y", Weight = 3 } }
							end
						end,
					},
				})
				expect(patched.farmRandomFor("X")).toBeNear(0.125, 1e-12)
				expect(patched.farmRandomFor("Y")).toBeNear(0.625, 1e-12)
				expect(patched.farmRandomFor("Y", { X = true })).toBeNear(0.5, 1e-12)
				expect(function()
					patched.farmRandomFor("Z")
				end).toThrow("제외")
				expect(world.farmRandomFor).toBeType("function")
			end
		)
	end)

	t.describe("가짜 FarmService 를 통한 읽기 도우미", function()
		t.test(
			"farmSites·farmCounters·farmInventory·grantFarm 은 서비스 공개 API 를 그대로 부른다",
			function()
				local fake = fakeFarmService()
				local world = newWorld({ overrides = { FarmService = fake } })
				local player = world.addCivilianAt("A", HOUSE_A)
				expect(world.farmService()).toBe(fake)
				expect(world.farmSites()[1].Id).toBe("S")
				expect(world.farmCounters().Sites).toBe(1)
				expect(world.farmInventory(player).Vehicles.Who).toBe("A")
				local ok, code = world.grantFarm(player, "Vehicle", "Civ_Vehicle_1")
				expect(ok).toBe(true)
				expect(code).toBe("Ok")
				expect(fake.granted[1][1]).toBe(player)
				expect(fake.granted[1][2]).toBe("Vehicle")
				expect(fake.granted[1][3]).toBe("Civ_Vehicle_1")
			end
		)

		t.test("서비스가 없으면 읽기 도우미는 FarmService 가 없다고 말하며 오류", function()
			local world = newWorld()
			for _, call in
				{
					function()
						world.farmSites()
					end,
					function()
						world.farmCounters()
					end,
					function()
						world.grantFarm(nil, "Vehicle", "X")
					end,
				}
			do
				expect(call).toThrow("FarmService")
			end
		end)
	end)

	t.describe("시계(stepFarm)", function()
		local function countHeartbeats(world)
			local counter = { count = 0, total = 0 }
			world.RunService.Heartbeat:Connect(function(dt)
				counter.count += 1
				counter.total += dt
			end)
			return counter
		end

		t.test(
			"서버 시계를 초만큼 흘리고 걸음 기본값은 Config.Farm.Refill.CheckInterval 이다",
			function()
				local world = newWorld()
				local counter = countHeartbeats(world)
				local before = world.workspace:GetServerTimeNow()
				local interval = world.Config.Farm.Refill.CheckInterval
				world.stepFarm(interval * 5)
				expect(world.workspace:GetServerTimeNow() - before).toBeNear(interval * 5, 1e-6)
				expect(counter.count).toBe(5)
				expect(counter.total).toBeNear(interval * 5, 1e-6)
			end
		)

		t.test("걸음을 줄 수 있고 음수·NaN 시간은 오류", function()
			local world = newWorld()
			local counter = countHeartbeats(world)
			world.stepFarm(3, 1)
			expect(counter.count).toBe(3)
			expect(function()
				world.stepFarm(-1)
			end).toThrow("world.stepFarm")
			expect(function()
				world.stepFarm(0 / 0)
			end).toThrow("world.stepFarm")
		end)
	end)

	t.describe("본인에게 간 리모트 읽기·Farm.GetState 호출", function()
		-- 서비스 대신 시험이 Net 으로 리모트를 만든다(FarmService.Init 이 하는 일)
		t.test(
			"farmResultsTo·farmStatesTo: 본인에게 간 페이로드만 보낸 순서대로, clearFarmSends 로 비운다",
			function()
				local world = newWorld()
				local Net = world.load("Shared/Net")
				local a = world.addCivilianAt("A", HOUSE_A)
				local b = world.addCivilianAt("B", HOUSE_B)
				Net.fireClient(Names.Remote.FarmResult, a, { Kind = "Weapon", ItemId = "Wpn_Pistol_T1", Code = "Ok" })
				Net.fireClient(Names.Remote.FarmResult, b, { Kind = "Mod", ItemId = "Mod_Health", Code = "Ok" })
				Net.fireClient(Names.Remote.FarmResult, a, { Kind = "Rejected", Code = "Cooldown" })
				Net.fireClient(Names.Remote.FarmState, a, { Seq = 4 })
				Net.fireClient(Names.Remote.FarmState, b, { Seq = 5 })
				local resultsA = world.farmResultsTo(a)
				expect(#resultsA).toBe(2)
				expect(resultsA[1].ItemId).toBe("Wpn_Pistol_T1")
				expect(resultsA[2].Code).toBe("Cooldown")
				expect(#world.farmResultsTo(b)).toBe(1)
				expect(world.farmStatesTo(a)[1].Seq).toBe(4)
				expect(world.farmStatesTo(b)[1].Seq).toBe(5)
				world.clearFarmSends()
				expect(#world.farmResultsTo(a)).toBe(0)
				expect(#world.farmStatesTo(b)).toBe(0)
			end
		)

		t.test(
			"farmGetState: Farm.GetState 서버 콜백을 서버 규약(yield 금지)대로 부르고 추가 인자도 그대로 넘긴다",
			function()
				local world = newWorld()
				local Net = world.load("Shared/Net")
				local received = {}
				Net.onServerInvoke(Names.Remote.FarmGetState, function(player, ...)
					table.insert(received, table.pack(player, ...))
					return { Seq = 9 }
				end)
				local player = world.addCivilianAt("A", HOUSE_A)
				expect(world.farmGetState(player).Seq).toBe(9)
				world.farmGetState(player, "무시될 인자")
				expect(#received).toBe(2)
				expect(received[1][1]).toBe(player)
				expect(received[2].n).toBeGreaterThanOrEqual(2) -- 클라이언트 인자를 무시하는 것은 서비스의 일이다
			end
		)

		t.test("Farm.GetState 가 아직 없으면 시험 오류(서비스를 안 올린 세계)", function()
			local world = newWorld()
			local player = world.addCivilianAt("A", HOUSE_A)
			expect(function()
				world.farmGetState(player)
			end).toThrow("원격 호출 대상 없음")
		end)
	end)
end
