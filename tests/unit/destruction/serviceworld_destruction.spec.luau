--!nonstrict
-- 시험 지원 ServiceWorld 의 9a단계 확장 스펙: opts.destruction(8단계 기지 부품 자동 켜기·기본 동작 불변)·가짜 plan.Buildings 와 프록시 파트·world.explode(Exploded 발화)·
-- 괴수 상자(moveMonster·setMonsterBox)·시계(stepDestruction·fastForward)·조각 읽기(pieces·pieceCount·siteInfo)·기록(removedSignals·debrisSent)·실제 모델 훅(installBuildingModel·JSONDecode).
-- 건물 파괴 서버 시뮬레이션 스펙(destructionservice_*·destruction_flow_sim)이 이 훅을 믿고 쓰므로 훅이 약속대로 도는지 확인한다.
-- (계약: docs/stages/stage-9a.md §9.1. 세계와 무관한 부분은 destructionworld.spec, 클라이언트는 clientworld_destruction.spec.)
-- 이 스펙은 DestructionService 구현에 기대지 않는다(서비스 없이 훅만 본다. 서비스가 하는 일은 가짜 서비스로 흉내 낸다).
-- 주의: toEqual 은 가짜 Instance(빈 표)끼리 항상 같다고 보므로 인스턴스 비교는 toBe 로 한다.
return function(t)
	local ServiceWorld = require("../../support/ServiceWorld")
	local DestructionWorld = require("../../support/DestructionWorld")
	local BaseWorld = require("../../support/BaseWorld")
	local MapWorld = require("../../support/MapWorld")
	local Vector3 = MapWorld.Vector3
	local expect = t.expect

	local SERVICES = { "FactionService", "RelationService", "CombatService", "VehicleService", "ProjectileService" }
	local HELPERS = {
		"setBuildings",
		"installBuildings",
		"regenerateBuildings",
		"proxy",
		"buildingRecord",
		"buildingCenter",
		"buildingId",
		"pieces",
		"pieceCount",
		"siteInfo",
		"removedSignals",
		"restoredSignals",
		"debrisSent",
		"clearDestructionLog",
		"explode",
		"moveMonster",
		"setMonsterBox",
		"addPlayerAt",
		"stepDestruction",
		"useBuildingModel",
		"installBuildingModel",
		"destructionOpts",
	}
	local Names = t.load("shared/Names")
	local VehicleWeapons = t.load("shared/Config/VehicleWeapons")

	local function newWorld(extra, destruction)
		local opts = { services = SERVICES, destruction = destruction == nil and true or destruction }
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

	local function countHeartbeats(world)
		local counter = { count = 0 }
		world.RunService.Heartbeat:Connect(function()
			counter.count += 1
		end)
		return counter
	end

	-- DestructionService 를 흉내 내는 가짜(PiecesRemoved·SiteRestored·getSite 만)
	local function fakeDestruction(world)
		return {
			DestructionService = {
				Name = "DestructionService",
				Priority = 85,
				PiecesRemoved = world.newSignal(),
				SiteRestored = world.newSignal(),
				getSite = function(siteId)
					if siteId == "Known" then
						return { Id = "Known", State = "Intact" }
					end
					return nil
				end,
			},
		}
	end

	local MANIFEST = {
		Version = 1,
		Name = "Tiny",
		Size = { x = 8, y = 4, z = 8 },
		Floors = 1,
		FloorHeight = 4,
		Pieces = {
			{
				Name = "Tiny_00_01",
				Center = { x = -2, y = 2, z = 0 },
				Size = { x = 4, y = 4, z = 8 },
				Volume = 128,
				Floor = 0,
				Neighbors = { "Tiny_00_02" },
				SupportedBy = {},
			},
			{
				Name = "Tiny_00_02",
				Center = { x = 2, y = 2, z = 0 },
				Size = { x = 4, y = 4, z = 8 },
				Volume = 128,
				Floor = 0,
				Neighbors = { "Tiny_00_01" },
				SupportedBy = {},
			},
		},
	}

	t.describe("opts.destruction 을 켜지 않으면 아무것도 바뀌지 않는다", function()
		t.test("9a 도우미·가짜 건물·프록시 폴더가 없다(8단계만 켠 세계 포함)", function()
			for _, opts in
				{
					{ services = {} },
					{ services = {}, base = true },
					{ services = {}, destruction = false },
					{ services = {}, base = false, destruction = false },
				}
			do
				local world = ServiceWorld.new(opts)
				for _, key in HELPERS do
					expect(world[key]).toBeNil()
				end
				if world.fakes ~= nil and world.fakes.MapService ~= nil and world.fakes.MapService.plan ~= nil then
					expect(world.fakes.MapService.plan.Buildings).toBeNil()
				end
				local map = world.workspace:FindFirstChild("Map")
				if map ~= nil then
					expect(map:FindFirstChild(Names.Folder.MapBuildings)).toBeNil()
				end
				expect(world.fakes == nil or world.fakes.ProjectileService == nil).toBe(true)
				expect(world.HttpService.JSONDecode).toBeNil() -- 가짜 JSON 도 옵션을 켤 때만 생긴다
			end
		end)
	end)

	t.describe("opts.destruction 은 8단계 부품을 같이 켠다", function()
		t.test("9a 도우미와 하위 부품의 도우미·가짜 서비스가 있다", function()
			local world = newWorld()
			for _, key in HELPERS do
				expect(world[key]).never.toBeNil()
			end
			expect(type(world.installBases)).toBe("function") -- 8
			expect(type(world.addTarget)).toBe("function") -- 6b
			expect(type(world.addHuman)).toBe("function") -- 5b
			expect(world.scheduler).toBe(true) -- 작업 스레드(분할·삭제)가 가짜 시계로 돈다
			expect(world.fakes.MapService).never.toBeNil()
			expect(world.Services.MonsterService).toBe(world.fakes.MonsterService)
			expect(world.baseOpts).never.toBeNil()
		end)

		t.test("opts.base = false 와는 함께 못 쓴다", function()
			expect(function()
				ServiceWorld.new({ services = {}, destruction = true, base = false })
			end).toThrow("opts.base")
		end)

		t.test("destruction.base 표는 8단계 옵션으로 넘어간다", function()
			local custom = { BaseWorld.defaultBases()[1] }
			local world = ServiceWorld.new({ services = {}, destruction = { base = { bases = custom } } })
			expect(#world.fakes.MapService.plan.Bases).toBe(1)
			expect(world.fakes.MapService.plan.Bases[1].Id).toBe(BaseWorld.IDS.Ground)
			local direct = ServiceWorld.new({ services = {}, destruction = true, base = { bases = custom } })
			expect(#direct.fakes.MapService.plan.Bases).toBe(1)
		end)
	end)

	t.describe("가짜 계획의 건물과 프록시 파트", function()
		t.test("getPlan().Buildings = world.buildings = 기본 4채(Id 는 DestructionWorld.IDS)", function()
			local world = newWorld()
			local plan = world.fakes.MapService.getPlan()
			expect(#plan.Buildings).toBe(4)
			expect(world.buildings).toBe(plan.Buildings)
			for key, id in DestructionWorld.IDS do
				expect(world.buildingId(key)).toBe(id)
				expect(world.buildingRecord(id).Id).toBe(id)
			end
		end)

		t.test("프록시: Tag.MapBuilding + Attr.BuildingId, Map.Buildings.<Zone> 아래", function()
			local world = newWorld()
			local tagged = world.CollectionService:GetTagged(Names.Tag.MapBuilding)
			expect(#tagged).toBe(4)
			for _, record in world.buildings do
				local proxy = world.proxy(record.Id)
				expect(proxy.Name).toBe(record.Id)
				expect(world.CollectionService:HasTag(proxy, Names.Tag.MapBuilding)).toBe(true)
				expect(proxy:GetAttribute(Names.Attr.BuildingId)).toBe(record.Id)
				local zone = proxy.Parent
				expect(zone.Name).toBe(record.Zone)
				expect(zone.Parent.Name).toBe(Names.Folder.MapBuildings)
				expect(zone.Parent.Parent.Name).toBe(Names.Folder.Map)
				expect(zone.Parent.Parent.Parent).toBe(world.workspace)
				expect(table.find(tagged, proxy)).never.toBeNil()
			end
		end)

		t.test("크기 = (w, Height, d), 중심 y = 지면 + Height/2, 위치 = 중심(x, z)", function()
			local world = newWorld()
			local groundY = world.fakes.MapService.getGroundY()
			for _, record in world.buildings do
				local proxy = world.proxy(record.Id)
				near(proxy.Size, record.Size.w, record.Height, record.Size.d)
				near(proxy.CFrame.Position, record.Center.x, groundY + record.Height / 2, record.Center.z)
				near(world.buildingCenter(record.Id), record.Center.x, groundY + record.Height / 2, record.Center.z)
			end
		end)

		-- 높이 지형(D-377 2단계): 프록시는 건물마다 자기 자리의 지면(가짜 MapService.getGroundYAt) 위에 선다(진짜 MapBuildPlan 과 같다).
		t.test(
			"높이 지형: 중심 y = 자기 자리의 지면 + Height/2 (setRelief 가 프록시를 다시 만든다)",
			function()
				local world = newWorld()
				local groundY = world.fakes.MapService.getGroundY()
				local before = world.proxy(world.buildingId("Mid"))
				world.setRelief(function(x, z)
					return if x < 0 and z > 0 then 90 else 0 -- Mid(-300, 300)만 고지대
				end)
				expect(world.proxy(world.buildingId("Mid"))).never.toBe(before) -- 새 프록시
				for _, record in world.buildings do
					local rise = if record.Id == world.buildingId("Mid") then 90 else 0
					near(
						world.buildingCenter(record.Id),
						record.Center.x,
						groundY + rise + record.Height / 2,
						record.Center.z
					)
				end
				world.setRelief(nil)
				near(
					world.buildingCenter(world.buildingId("Mid")),
					-300,
					groundY + world.buildingRecord(world.buildingId("Mid")).Height / 2,
					300
				)
			end
		)

		t.test("높이 지형: destruction.base.relief 로 처음부터 줄 수 있다", function()
			local world = newWorld(nil, {
				base = {
					relief = function()
						return 50
					end,
				},
			})
			local record = world.buildingRecord(world.buildingId("House"))
			near(
				world.buildingCenter(record.Id),
				record.Center.x,
				world.fakes.MapService.getGroundY() + 50 + record.Height / 2,
				record.Center.z
			)
		end)

		t.test("Yaw 는 CFrame.Angles(0, rad(Yaw), 0) 로 놓인다(Yaw 90 이면 로컬 +X 가 월드 -Z)", function()
			local world = newWorld()
			local mid = world.proxy(world.buildingId("Mid")) -- Yaw 90
			near(mid.CFrame:VectorToWorldSpace(Vector3.new(1, 0, 0)), 0, 0, -1)
			local house = world.proxy(world.buildingId("House")) -- Yaw 0
			near(house.CFrame:VectorToWorldSpace(Vector3.new(1, 0, 0)), 1, 0, 0)
		end)

		t.test("프록시는 앵커·충돌·질의·접촉을 켠 채 보인다(Transparency 0)", function()
			local world = newWorld()
			for _, record in world.buildings do
				local proxy = world.proxy(record.Id)
				expect(proxy.Anchored).toBe(true)
				expect(proxy.CanCollide).toBe(true)
				expect(proxy.CanQuery).toBe(true)
				expect(proxy.CanTouch).toBe(true)
				expect(proxy.CastShadow).toBe(true)
				expect(proxy.Transparency).toBe(0)
			end
		end)

		t.test("종류가 다르면 프록시 색이 다르다", function()
			local world = newWorld()
			local seen = {}
			for _, record in world.buildings do
				local color = world.proxy(record.Id).Color
				local key = string.format("%.4f,%.4f,%.4f", color.R, color.G, color.B)
				expect(seen[key]).toBeNil()
				seen[key] = true
			end
		end)

		t.test("destruction.buildings 로 건물 목록을 바꾼다", function()
			local custom = {
				DestructionWorld.building(
					{ Id = "Solo", Kind = "CityLow", X = 50, Z = -60, W = 24, D = 24, Floors = 3, FloorHeight = 12 },
					8
				),
			}
			local world = newWorld(nil, { buildings = custom })
			expect(#world.buildings).toBe(1)
			expect(world.proxy("Solo").Name).toBe("Solo")
			expect(function()
				world.proxy(DestructionWorld.IDS.Mid)
			end).toThrow("건물 프록시")
			local empty = newWorld(nil, { buildings = {} })
			expect(#empty.CollectionService:GetTagged(Names.Tag.MapBuilding)).toBe(0)
		end)

		t.test("모르는 건물·기본 키는 오류", function()
			local world = newWorld()
			expect(function()
				world.buildingRecord("Nope")
			end).toThrow("계획에 없는 건물")
			expect(function()
				world.buildingId("Nope")
			end).toThrow("기본 건물 키")
		end)

		t.test("setBuildings 는 계획 Buildings 만 바꾼다(Hash·프록시 그대로)", function()
			local world = newWorld()
			local hash = world.fakes.MapService.plan.Hash
			local proxy = world.proxy(world.buildingId("Mid"))
			world.setBuildings({ world.buildings[1] })
			expect(#world.fakes.MapService.plan.Buildings).toBe(1)
			expect(world.fakes.MapService.plan.Hash).toBe(hash)
			expect(world.proxy(world.buildingId("Mid"))).toBe(proxy)
			expect(function()
				world.setBuildings(nil)
			end).toThrow("건물 목록")
		end)

		t.test("8단계 setBases·rehash 가 계획을 복사해도 Buildings 가 유지된다", function()
			local world = newWorld()
			world.fakes.MapService.setBases(world.fakes.MapService.plan.Bases)
			expect(#world.fakes.MapService.plan.Buildings).toBe(4)
			world.rehashPlan()
			expect(#world.fakes.MapService.plan.Buildings).toBe(4)
		end)

		t.test("installBuildings 는 프록시를 새로 만들고 옛 것을 파괴한다", function()
			local world = newWorld()
			local oldProxy = world.proxy(world.buildingId("Mid"))
			world.installBuildings()
			local newProxy = world.proxy(world.buildingId("Mid"))
			expect(newProxy).never.toBe(oldProxy)
			expect(world.isDestroyed(oldProxy)).toBe(true)
			expect(#world.CollectionService:GetTagged(Names.Tag.MapBuilding)).toBe(4)
			world.installBuildings({ world.buildings[2] })
			expect(#world.CollectionService:GetTagged(Names.Tag.MapBuilding)).toBe(1)
			expect(#world.fakes.MapService.plan.Buildings).toBe(1)
		end)

		t.test("regenerateBuildings 는 installBuildings + MapService.Ready 재발화(맵 재생성 흉내)", function()
			local world = newWorld()
			local readyCount = 0
			world.fakes.MapService.Ready:Connect(function(ok)
				expect(ok).toBe(true)
				readyCount += 1
			end)
			local oldProxy = world.proxy(world.buildingId("High"))
			world.regenerateBuildings()
			expect(readyCount).toBe(1)
			expect(world.proxy(world.buildingId("High"))).never.toBe(oldProxy)
			expect(world.isDestroyed(oldProxy)).toBe(true)
		end)
	end)

	t.describe("world.explode = ProjectileService.Exploded 발화", function()
		local function record(signal)
			local calls = {}
			signal:Connect(function(...)
				table.insert(calls, table.pack(...))
			end)
			return calls
		end

		t.test("진짜 ProjectileService 가 없으면 Exploded 신호만 가진 가짜가 든다", function()
			local world = ServiceWorld.new({ services = {}, destruction = true })
			expect(world.fakes.ProjectileService).never.toBeNil()
			expect(world.Services.ProjectileService).toBe(world.fakes.ProjectileService)
			local calls = record(world.Services.ProjectileService.Exploded)
			world.explode({ Position = Vector3.new(1, 2, 3) })
			expect(#calls).toBe(1)
		end)

		t.test("진짜 ProjectileService 를 올리면 진짜 Exploded 를 쏜다", function()
			local world = newWorld()
			expect(world.fakes.ProjectileService).toBeNil()
			local calls = record(world.Services.ProjectileService.Exploded)
			world.explode({ Position = Vector3.new(1, 2, 3) })
			expect(#calls).toBe(1)
		end)

		t.test("인자 순서와 기본값(중화기·무기 반경)", function()
			local world = newWorld()
			local calls = record(world.Services.ProjectileService.Exploded)
			local position = Vector3.new(10, 20, 30)
			local result = world.explode({ Position = position })
			local call = calls[1]
			expect(call[1]).toBeNil() -- attacker
			expect(call[2]).toBe(position)
			expect(call[3]).toBe(VehicleWeapons.VWpn_TankCannon_T1.Projectile.ExplosionRadius)
			expect(call[4]).toBe("Heavy")
			expect(call[5]).toBe("VWpn_TankCannon_T1")
			expect(call[6]).toBeNil() -- hitInstance
			expect(call[7]).toBeNil() -- attackerFaction
			expect(result.Radius).toBe(call[3])
			expect(result.Kind).toBe("Heavy")
		end)

		t.test("옵션은 그대로 넘어가고 공격자 진영은 Faction Attribute 를 따른다", function()
			local world = newWorld()
			local calls = record(world.Services.ProjectileService.Exploded)
			local attacker = world.addPlayer("Shooter")
			attacker:SetAttribute(Names.Attr.Faction, "Military")
			local hit = world.workspace
			world.explode({
				Position = Vector3.new(0, 0, 0),
				Radius = 7.5,
				Kind = "Explosion",
				WeaponId = "VWpn_Anything",
				Attacker = attacker,
				HitInstance = hit,
			})
			local call = calls[1]
			expect(call[1]).toBe(attacker)
			expect(call[3]).toBe(7.5)
			expect(call[4]).toBe("Explosion")
			expect(call[5]).toBe("VWpn_Anything")
			expect(call[6]).toBe(hit)
			expect(call[7]).toBe("Military")
			world.explode({ Position = Vector3.new(0, 0, 0), Attacker = attacker, AttackerFaction = "Civilian" })
			expect(calls[2][7]).toBe("Civilian")
		end)

		t.test("핸들러는 explode 가 돌아오기 전에 실행된다(동기)", function()
			local world = newWorld()
			local order = {}
			world.Services.ProjectileService.Exploded:Connect(function()
				table.insert(order, "handler")
			end)
			world.explode({ Position = Vector3.new(0, 0, 0) })
			table.insert(order, "after")
			expect(order).toEqual({ "handler", "after" })
		end)

		t.test("Position 이 없거나 반경을 알 수 없으면 오류", function()
			local world = newWorld()
			expect(function()
				world.explode({})
			end).toThrow("Position")
			expect(function()
				world.explode(nil)
			end).toThrow("Position")
			expect(function()
				world.explode({ Position = Vector3.new(0, 0, 0), WeaponId = "VWpn_Nope" })
			end).toThrow("Radius")
		end)
	end)

	t.describe("괴수 상자와 사람", function()
		t.test("moveMonster 는 GetBoundingBox 가 되는 괴수 몸 전체를 옮긴다", function()
			local world = newWorld()
			local monster =
				world.addMonster({ Position = Vector3.new(0, 40, 0), Health = 1000, MonsterId = "Bio_Land_T1" })
			local box0, size0 = monster:GetBoundingBox()
			near(box0.Position, 0, 40, 0)
			world.moveMonster(monster, Vector3.new(120, 45, -80))
			local box1, size1 = monster:GetBoundingBox()
			near(box1.Position, 120, 45, -80)
			expect(size1.X).toBeGreaterThan(0)
			expect(size0.X).toBeNear(size1.X, 1e-9) -- 크기는 그대로
			for _, descendant in monster:GetDescendants() do
				if descendant:IsA("BasePart") then
					near(descendant.CFrame.Position, 120, 45, -80)
				end
			end
		end)

		t.test("setMonsterBox 가 몸의 모든 파트 크기를 바꿔 접촉 상자를 정한다", function()
			local world = newWorld()
			local monster =
				world.addMonster({ Position = Vector3.new(0, 40, 0), Health = 1000, MonsterId = "Bio_Land_T1" })
			world.setMonsterBox(monster, Vector3.new(30, 50, 20))
			local _, size = monster:GetBoundingBox()
			near(size, 30, 50, 20)
			world.moveMonster(monster, Vector3.new(7, 8, 9))
			local box, sizeAfter = monster:GetBoundingBox()
			near(box.Position, 7, 8, 9)
			near(sizeAfter, 30, 50, 20)
		end)

		t.test("괴수가 아닌 것·잘못된 값은 오류", function()
			local world = newWorld()
			local monster =
				world.addMonster({ Position = Vector3.new(0, 40, 0), Health = 1000, MonsterId = "Bio_Land_T1" })
			expect(function()
				world.moveMonster(world.workspace.Terrain, Vector3.new(0, 0, 0))
			end).toThrow("Model")
			expect(function()
				world.moveMonster(monster, { X = 0, Y = 0, Z = 0 })
			end).toThrow("Vector3")
			expect(function()
				world.setMonsterBox(monster, 5)
			end).toThrow("Vector3")
			expect(function()
				world.setMonsterBox(nil, Vector3.new(1, 1, 1))
			end).toThrow("Model")
		end)

		t.test("addPlayerAt: 그 위치에 캐릭터가 있는 플레이어", function()
			local world = newWorld()
			local player, model = world.addPlayerAt("Near", Vector3.new(300, 25, 300))
			expect(player.Character).toBe(model)
			near(model.PrimaryPart.CFrame.Position, 300, 25, 300)
			expect(table.find(world.Players:GetPlayers(), player)).never.toBeNil()
			local other = world.addPlayerAt("Default")
			expect(other.Character).never.toBeNil()
		end)
	end)

	t.describe("조각 읽기: pieces·pieceCount·siteInfo", function()
		local function addPieces(world, siteId, names)
			local root = world.workspace:FindFirstChild(Names.Folder.BuildingPieces)
			if root == nil then
				root = world.newInstance("Folder", Names.Folder.BuildingPieces)
				root.Parent = world.workspace
			end
			local folder = world.newInstance("Folder", siteId)
			folder.Parent = root
			local parts = {}
			for _, name in names do
				local part = world.newInstance("Part", name)
				part.Parent = folder
				table.insert(parts, part)
			end
			return folder, parts
		end

		t.test("폴더가 없으면 조각 0·빈 집합", function()
			local world = newWorld()
			expect(world.pieceCount(world.buildingId("Mid"))).toBe(0)
			expect(next(world.pieces(world.buildingId("Mid")))).toBeNil()
			addPieces(world, "Other", { "X" })
			expect(world.pieceCount(world.buildingId("Mid"))).toBe(0) -- 다른 사이트 폴더는 세지 않는다
		end)

		t.test("BuildingPieces/<siteId> 자식의 이름 집합과 수(파괴하면 줄어든다)", function()
			local world = newWorld()
			local _, parts = addPieces(world, "TestMid", { "A", "B", "C" })
			addPieces(world, "TestLow", { "Z" })
			expect(world.pieceCount("TestMid")).toBe(3)
			expect(world.pieces("TestMid")).toEqual({ A = true, B = true, C = true })
			expect(world.pieces("TestLow")).toEqual({ Z = true })
			parts[2]:Destroy()
			expect(world.pieceCount("TestMid")).toBe(2)
			expect(world.pieces("TestMid")).toEqual({ A = true, C = true })
		end)

		t.test("siteInfo: 서비스가 없으면 nil, 있으면 getSite 의 값", function()
			local world = newWorld()
			expect(world.siteInfo("Known")).toBeNil()
			local withService = newWorld({ overrides = fakeDestruction })
			expect(withService.siteInfo("Known").State).toBe("Intact")
			expect(withService.siteInfo("Nope")).toBeNil()
		end)
	end)

	t.describe("기록: removedSignals·restoredSignals·debrisSent", function()
		t.test("PiecesRemoved·SiteRestored 발화를 순서대로 기록한다(시각·번호 포함)", function()
			local world = newWorld({ overrides = fakeDestruction })
			local service = world.Services.DestructionService
			expect(#world.removedSignals()).toBe(0)
			service.PiecesRemoved:Fire("TestMid", 3, 5, "Blast")
			world.advance(2)
			service.PiecesRemoved:Fire("TestLow", 1, 0, "Contact")
			service.SiteRestored:Fire("TestMid")
			local removed = world.removedSignals()
			expect(#removed).toBe(2)
			expect(removed[1].SiteId).toBe("TestMid")
			expect(removed[1].Removed).toBe(3)
			expect(removed[1].Collapsed).toBe(5)
			expect(removed[1].Cause).toBe("Blast")
			expect(removed[1].Index).toBe(1)
			expect(removed[2].Index).toBe(2)
			expect(removed[2].Time - removed[1].Time).toBeNear(2, 1e-6)
			local restored = world.restoredSignals()
			expect(#restored).toBe(1)
			expect(restored[1].SiteId).toBe("TestMid")
		end)

		t.test("DestructionService 가 없어도 기록 도우미는 빈 목록을 준다", function()
			local world = newWorld()
			expect(#world.removedSignals()).toBe(0)
			expect(#world.restoredSignals()).toBe(0)
			expect(#world.debrisSent()).toBe(0)
		end)

		t.test("debrisSent: Net 으로 나간 Destruction.Debris 를 한 줄로 읽는다", function()
			local world = newWorld()
			local Net = world.load("Shared/Net")
			local near1 = world.addPlayerAt("A", Vector3.new(0, 5, 0))
			local near2 = world.addPlayerAt("B", Vector3.new(5, 5, 0))
			local payload = DestructionWorld.payload({ count = 2 })
			Net.fireClients(Names.Remote.DestructionDebris, { near1, near2 }, payload)
			Net.fireClient("Other.Event", near1, { unrelated = true }) -- 다른 리모트는 기록에 안 섞인다
			local sent = world.debrisSent()
			expect(#sent).toBe(1)
			expect(sent[1].Index).toBe(1)
			expect(#sent[1].Players).toBe(2)
			expect(sent[1].Players[1]).toBe(near1)
			expect(sent[1].Players[2]).toBe(near2)
			expect(sent[1].Payload.Total).toBe(2)
			expect(sent[1].Payload).toBe(payload)
			expect(sent[1].Time).toBe(world.serverTime)
		end)

		t.test("clearDestructionLog 는 세 기록을 모두 비운다", function()
			local world = newWorld({ overrides = fakeDestruction })
			local Net = world.load("Shared/Net")
			local player = world.addPlayerAt("A", Vector3.new(0, 5, 0))
			world.Services.DestructionService.PiecesRemoved:Fire("TestMid", 1, 0, "Melee")
			world.Services.DestructionService.SiteRestored:Fire("TestMid")
			Net.fireClient(Names.Remote.DestructionDebris, player, DestructionWorld.payload())
			expect(#world.debrisSent()).toBe(1)
			world.clearDestructionLog()
			expect(#world.removedSignals()).toBe(0)
			expect(#world.restoredSignals()).toBe(0)
			expect(#world.debrisSent()).toBe(0)
			world.Services.DestructionService.PiecesRemoved:Fire("TestMid", 1, 0, "Melee")
			expect(#world.removedSignals()).toBe(1) -- 구독은 유지된다
		end)
	end)

	t.describe("시계: stepDestruction·fastForward", function()
		t.test("stepDestruction(초): 서버 시계를 흘리고 Heartbeat 를 0.1초 걸음으로 쏜다", function()
			local world = newWorld()
			local beats = countHeartbeats(world)
			local before = world.serverTime
			world.stepDestruction(1)
			expect(world.serverTime - before).toBeNear(1, 1e-6)
			expect(beats.count).toBe(10) -- 0.1 초 걸음(Debris.FlushInterval, Contact.TickInterval 0.25 보다 작다)
		end)

		t.test("기본 걸음은 Debris.FlushInterval 과 Contact.TickInterval 중 작은 값", function()
			local world = newWorld({
				config = {
					Destruction = function(section)
						section.Debris.FlushInterval = 0.5
						section.Contact.TickInterval = 0.25
					end,
				},
			})
			local beats = countHeartbeats(world)
			world.stepDestruction(1)
			expect(beats.count).toBe(4)
		end)

		t.test("0 초는 아무 일도 없고 음수·NaN·무한대·숫자가 아니면 오류", function()
			local world = newWorld()
			local beats = countHeartbeats(world)
			world.stepDestruction(0)
			expect(beats.count).toBe(0)
			for _, bad in { -1, 0 / 0, math.huge, "1" } do
				expect(function()
					world.stepDestruction(bad)
				end).toThrow("world.stepDestruction")
			end
		end)

		t.test("fastForward 의 기본 걸음은 Config.Destruction.CheckInterval", function()
			local world = newWorld({
				config = {
					Destruction = function(section)
						section.CheckInterval = 2
					end,
				},
			})
			local beats = countHeartbeats(world)
			local before = world.serverTime
			world.fastForward(8)
			expect(world.serverTime - before).toBeNear(8, 1e-6)
			expect(beats.count).toBe(4)
			world.fastForward(1, 0.5)
			expect(beats.count).toBe(6) -- 걸음을 주면 그 걸음
		end)

		t.test("fastForward(1800) 도 걸음 1초로 1800 번 만에 끝난다(복구 30분)", function()
			local world = newWorld()
			local beats = countHeartbeats(world)
			world.fastForward(world.Config.Destruction.RestoreSeconds)
			expect(beats.count).toBe(1800)
		end)
	end)

	t.describe("실제 모델 훅: installBuildingModel·useBuildingModel·JSONDecode", function()
		t.test("Models/<ModelsFolder>/<이름> 에 StringValue Manifest(JSON)가 있다", function()
			local world = newWorld()
			local Data = world.load("Shared/Data/BuildingModels")
			local model = world.installBuildingModel("Tiny", MANIFEST)
			local folder = world.ServerStorage:FindFirstChild("Models"):FindFirstChild(Data.ModelsFolder)
			expect(folder:FindFirstChild("Tiny")).toBe(model)
			expect(model.ClassName).toBe("Model")
			local value = model:FindFirstChild(Data.ManifestInstanceName)
			expect(value.ClassName).toBe("StringValue")
			expect(type(value.Value)).toBe("string")
			local decoded = world.HttpService:JSONDecode(value.Value)
			expect(decoded.Name).toBe("Tiny")
			expect(decoded.Version).toBe(1)
			expect(#decoded.Pieces).toBe(2)
			expect(decoded.Pieces[1].Name).toBe("Tiny_00_01")
			expect(decoded.Pieces[2].Center.x).toBe(2)
			expect(decoded.Pieces[1].Neighbors).toEqual({ "Tiny_00_02" })
			expect(decoded.Pieces[1].SupportedBy).toEqual({})
		end)

		t.test("manifest 조각마다 MeshPart(이름·크기·로컬 위치·앵커)를 둔다", function()
			local world = newWorld()
			local model = world.installBuildingModel("Tiny", MANIFEST)
			for _, piece in MANIFEST.Pieces do
				local part = model:FindFirstChild(piece.Name)
				expect(part.ClassName).toBe("MeshPart")
				near(part.Size, piece.Size.x, piece.Size.y, piece.Size.z)
				near(part.CFrame.Position, piece.Center.x, piece.Center.y, piece.Center.z)
				expect(part.Anchored).toBe(true)
			end
			near(model:GetPivot().Position, 0, 0, 0) -- 모델 피벗 = 건물 로컬 원점
		end)

		t.test("o.parts = false 면 조각 파트를 두지 않는다(Manifest 만)", function()
			local world = newWorld()
			local model = world.installBuildingModel("Tiny", MANIFEST, { parts = false })
			expect(#model:GetChildren()).toBe(1)
			expect(model:FindFirstChild("Tiny_00_01")).toBeNil()
		end)

		t.test("문자열 manifest 는 그대로 저장한다(깨진 JSON 시험용)", function()
			local world = newWorld()
			local model = world.installBuildingModel("Broken", "{ not json")
			expect(model:FindFirstChild("Manifest").Value).toBe("{ not json")
			expect(#model:GetChildren()).toBe(1)
			expect(function()
				world.HttpService:JSONDecode("{ not json")
			end).toThrow()
		end)

		t.test("같은 이름을 다시 설치하면 옛 모델은 파괴되고 하나만 남는다", function()
			local world = newWorld()
			local first = world.installBuildingModel("Tiny", MANIFEST)
			local second = world.installBuildingModel("Tiny", MANIFEST, { parts = false })
			expect(world.isDestroyed(first)).toBe(true)
			expect(second.Parent).never.toBeNil()
			expect(#second.Parent:GetChildren()).toBe(1)
		end)

		t.test("JSONDecode/JSONEncode 가짜: 왕복·문자열이 아니면 오류", function()
			local world = newWorld()
			local text = world.HttpService:JSONEncode({ a = 1, list = { 1, 2, 3 }, nested = { ok = true } })
			local back = world.HttpService:JSONDecode(text)
			expect(back.a).toBe(1)
			expect(back.list).toEqual({ 1, 2, 3 })
			expect(back.nested.ok).toBe(true)
			expect(function()
				world.HttpService:JSONDecode(5)
			end).toThrow("문자열")
		end)

		t.test("조각 플레이스홀더를 Placeholder.buildPart 로 만들 수 있다", function()
			local world = newWorld()
			local Placeholder = world.load("Shared/Util/Placeholder")
			local Data = world.load("Shared/Data/BuildingModels")
			local spec = world.load("Shared/Assets/Destruction")[Data.PieceAsset]
			local part = Placeholder.buildPart(Data.PieceAsset, spec, { Size = Vector3.new(6, 7, 8), Labels = false })
			near(part.Size, 6, 7, 8)
			expect(part:FindFirstChildOfClass("BillboardGui")).toBeNil() -- 이름표 없음
		end)

		t.test("destruction.models 는 Data/BuildingModels 를 그 세계에서만 바꾼다", function()
			local world = newWorld(nil, { models = { CityLow = "Tiny" } })
			local data = world.load("Shared/Data/BuildingModels")
			expect(data.Buildings.CityLow.Source).toBe("Model")
			expect(data.Buildings.CityLow.ModelName).toBe("Tiny")
			expect(data.Buildings.CityMid.Source).toBe("Generated")
			local plain = newWorld()
			expect(plain.load("Shared/Data/BuildingModels").Buildings.CityLow.Source).toBe("Generated")
		end)

		t.test("useBuildingModel 도 같다(없는 종류는 오류)", function()
			local world = newWorld()
			world.useBuildingModel("House", "TinyHouse")
			local data = world.load("Shared/Data/BuildingModels")
			expect(data.Buildings.House.Source).toBe("Model")
			expect(data.Buildings.House.ModelName).toBe("TinyHouse")
			expect(function()
				world.useBuildingModel("Castle", "X")
			end).toThrow("Castle")
		end)
	end)
end
