--!nonstrict
-- 시험 지원 ServiceWorld 의 8단계 확장 스펙: opts.base(6b 투사체 부품 자동 켜기·기본 동작 불변)·가짜 기지 인스턴스(구조물·방공 패드·기지 폴더)·가짜 MapService 계획(Hash)·
-- 가짜 괴수(addMonster 표 형태)·가짜 MonsterService·monsterAttack·시계 도우미·ProjectileService.spawn/CombatService.Damaged 기록·Base.StatusChanged 기록.
-- 기지 서버 시뮬레이션 스펙(baseservice_*·antiairservice_*·base_flow_sim)이 이 훅을 믿고 쓰므로 훅이 약속대로 도는지 확인한다.
-- (계약: docs/stages/stage-8.md §9.1. 세계와 무관한 부분은 baseworld.spec, 클라이언트는 clientworld_base.spec.)
-- 이 스펙은 BaseService·AntiAirService 구현에 기대지 않는다(서비스 없이 훅만 본다).
-- 주의: toEqual 은 가짜 Instance(빈 표)끼리 항상 같다고 보므로 인스턴스 비교는 toBe 로 한다.
return function(t)
	local ServiceWorld = require("../../support/ServiceWorld")
	local BaseWorld = require("../../support/BaseWorld")
	local MapWorld = require("../../support/MapWorld")
	local Vector3 = MapWorld.Vector3
	local expect = t.expect

	local SERVICES = { "FactionService", "RelationService", "CombatService", "VehicleService", "ProjectileService" }
	local HELPERS = {
		"installBases",
		"regenerateMap",
		"baseFolder",
		"structurePart",
		"padPart",
		"structureCenter",
		"padTop",
		"stepBase",
		"stepAntiAir",
		"fastForward",
		"structureHp",
		"baseFolderAttrs",
		"structureAttr",
		"statusEvents",
		"clearStatusEvents",
		"shots",
		"clearShots",
		"damageLog",
		"clearDamageLog",
		"monsterPlayer",
		"setMonsterStats",
		"monsterAttack",
		"baseOpts",
		"setRelief",
		"mapGroundYAt",
	}
	local Names = t.load("shared/Names")
	local MonsterCfg = t.load("shared/Config/Monster")
	local BaseCfg = t.load("shared/Config/Base")
	local AntiAirCfg = t.load("shared/Config/AntiAir")
	local AssetsMap = t.load("shared/Assets/Map")
	local PAD = AssetsMap.MapPad_AntiAir.Size -- { 8, 2, 8 }

	local function newWorld(extra)
		local opts = { services = SERVICES, base = true }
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

	local function tagged(world, tag)
		return world.CollectionService:GetTagged(tag)
	end

	local function groundY(world)
		return world.fakes.MapService.getGroundY()
	end

	t.describe("opts.base 를 켜지 않으면 아무것도 바뀌지 않는다", function()
		t.test(
			"8단계 도우미가 없고 가짜 MonsterService·기지 폴더도 없다(6b 부품만 켠 세계 포함)",
			function()
				for _, opts in
					{
						{ services = {} },
						{ services = {}, projectile = true },
						{ services = {}, vehicle = true },
						{ services = {}, base = false },
					}
				do
					local world = ServiceWorld.new(opts)
					for _, key in HELPERS do
						expect(world[key]).toBeNil()
					end
					if world.fakes ~= nil then
						expect(world.fakes.MonsterService).toBeNil()
					end
					expect(world.workspace:FindFirstChild("Map")).toBeNil()
				end
			end
		)

		t.test("옵션을 켜지 않은 세계의 world.addMonster 는 5a 형태(player, o) 그대로다", function()
			local world = ServiceWorld.new({ services = { "FactionService" }, monster = true })
			local player = world.addPlayer("M")
			local model = world.addMonster(player, { monsterId = "Bio_Land_T1", position = Vector3.new(0, 30, 0) })
			expect(model:GetAttribute(Names.Attr.MonsterId)).toBe("Bio_Land_T1")
			expect(player.Character).toBe(model)
		end)
	end)

	t.describe("opts.base 는 6b 투사체 부품(→ 차량·감지·괴수·전투)을 같이 켠다", function()
		t.test("하위 부품의 도우미와 가짜 서비스가 있다", function()
			local world = newWorld()
			for _, key in HELPERS do
				expect(world[key]).never.toBeNil()
			end
			expect(type(world.addTarget)).toBe("function")
			expect(type(world.addDrivenVehicle)).toBe("function") -- 6b
			expect(type(world.addHuman)).toBe("function") -- 5b
			expect(world.scheduler).toBe(true)
			expect(world.fakes.MapService).never.toBeNil()
			expect(world.fakes.MonsterService).never.toBeNil()
			expect(world.Services.MonsterService).toBe(world.fakes.MonsterService) -- ctx 에도 들어간다
		end)

		t.test("opts.projectile = false 와는 함께 못 쓴다", function()
			expect(function()
				ServiceWorld.new({ services = {}, base = true, projectile = false })
			end).toThrow("opts.projectile")
		end)

		t.test("가짜 목록에 MapService 가 없으면 오류", function()
			expect(function()
				ServiceWorld.new({ services = {}, base = { fakes = { "SpawnService" } } })
			end).toThrow("MapService")
		end)

		t.test("fakeMonster = false 면 가짜 MonsterService 를 만들지 않는다", function()
			local world = ServiceWorld.new({ services = {}, base = { fakeMonster = false } })
			expect(world.fakes.MonsterService).toBeNil()
			expect(function()
				world.monsterAttack(world.workspace, {})
			end).toThrow("MonsterService")
		end)

		t.test("opts.services 에 MonsterService 가 있어도 가짜가 우선한다", function()
			local services = table.clone(SERVICES)
			table.insert(services, "MonsterService")
			local world = ServiceWorld.new({ services = services, base = true })
			expect(world.Services.MonsterService).toBe(world.fakes.MonsterService)
		end)
	end)

	t.describe("가짜 MapService 계획: 3a BaseLayout.Base 모양의 기지", function()
		t.test("기본 기지 셋과 계획 필드(GroundY·WaterY·Hash)", function()
			local world = newWorld()
			local map = world.fakes.MapService
			local plan = map.getPlan()
			expect(#plan.Bases).toBe(3)
			expect(plan.GroundY).toBe(map.getGroundY())
			expect(plan.WaterY).toBe(map.getWaterY())
			expect(type(plan.Hash)).toBe("string")
			expect(map.isReady()).toBe(true)
			expect(map.hasFailed()).toBe(false)
			expect(map.getBase("BaseA")).toBe(plan.Bases[1])
			expect(map.getBase("없는기지")).toBeNil()
		end)

		t.test("opts.base.bases 로 기지를 바꿀 수 있다", function()
			local only = BaseWorld.base("Solo", "Ground", 0, 0, 0, {
				{ Id = "Hq", Kind = "Hq", X = 0, Z = 0, W = 10, D = 10, H = 4, Hp = 100 },
			}, { { X = 50, Z = 0 } })
			local world = newWorld({ base = { bases = { only } } })
			expect(#world.fakes.MapService.getPlan().Bases).toBe(1)
			expect(world.structureHp("Solo/Hq")).toBeNil() -- 서비스 없음 → nil
			expect(world.baseFolder("Solo")).never.toBeNil()
			expect(#tagged(world, Names.Tag.BaseStructure)).toBe(1)
			expect(#tagged(world, Names.Tag.BasePad)).toBe(1)
		end)

		t.test("계획을 바꾸는 도우미(setBases·setSummonPads)는 새 Hash 를 준다", function()
			local world = newWorld()
			local map = world.fakes.MapService
			local first = map.getPlan().Hash
			map.setSummonPads("BaseA", {})
			local second = map.getPlan().Hash
			expect(second).never.toBe(first)
			map.setBases({ map.getPlan().Bases[1] })
			expect(map.getPlan().Hash).never.toBe(second)
			expect(#map.getPlan().Bases).toBe(1)
		end)

		t.test("setReady(true) 는 Ready:Fire(true) 를 쏜다", function()
			local world = newWorld()
			local got = {}
			world.fakes.MapService.Ready:Connect(function(...)
				table.insert(got, { ... })
			end)
			world.fakes.MapService.setReady(true)
			expect(#got).toBe(1)
			expect(got[1][1]).toBe(true)
		end)
	end)

	-- 높이 지형(D-377 2단계): 가짜 MapService 에도 진짜와 같은 getGroundYAt(x, z)·getHeightGrid() 가 있다(기본 평지).
	t.describe(
		"가짜 MapService 높이 지형: getGroundYAt·getHeightGrid(기본 평지) · world.setRelief",
		function()
			local MapHeight = t.load("shared/Logic/MapHeight")

			-- 칸 20 의 작은 격자 4 x 4: 높이 값 = 열 번호 × 40(0, 40, 80, 120). 원점 (0, 0).
			local function rampGrid()
				local H, Water = {}, {}
				for row = 0, 3 do
					for col = 0, 3 do
						H[row * 4 + col + 1] = col * 40
						Water[row * 4 + col + 1] = false
					end
				end
				return MapHeight.pack(
					{ OriginX = 0, OriginZ = 0, CellSize = 20, Cols = 4, Rows = 4, H = H, Water = Water },
					0.25
				)
			end

			t.test("기본은 평지: getGroundYAt = GroundY 어디서나, getHeightGrid = nil", function()
				local world = newWorld()
				local map = world.fakes.MapService
				for _, point in { { 0, 0 }, { 1000, 1000 }, { -3000, 1000 }, { 12345, -6789 } } do
					expect(map.getGroundYAt(point[1], point[2])).toBe(map.getGroundY())
					expect(world.mapGroundYAt(point[1], point[2])).toBe(map.getGroundY())
				end
				expect(map.getHeightGrid()).toBeNil()
			end)

			t.test(
				"함수 지형: getGroundYAt = GroundY + 함수(x, z), 격자는 없다. nil 로 평지로 되돌린다",
				function()
					local world = newWorld()
					local map = world.fakes.MapService
					world.setRelief(function(x, z)
						return x / 10 + z / 100
					end)
					expect(map.getGroundYAt(100, 200)).toBe(map.getGroundY() + 10 + 2)
					expect(map.getHeightGrid()).toBeNil()
					world.setRelief(nil)
					expect(map.getGroundYAt(100, 200)).toBe(map.getGroundY())
				end
			)

			t.test(
				"격자 지형: 진짜 MapHeight.at 으로 질의하고 getHeightGrid 가 그 격자를 준다",
				function()
					local world = newWorld()
					local map = world.fakes.MapService
					local grid = rampGrid()
					world.setRelief(grid)
					expect(map.getHeightGrid()).toBe(grid)
					-- 칸 중심 (10, 10) = 열 0 → 0, (30, 10) = 열 1 → 40, (70, 50) = 열 3 → 120, 칸 중심 사이는 쌍선형(20 → 20)
					expect(map.getGroundYAt(10, 10)).toBe(map.getGroundY() + 0)
					expect(map.getGroundYAt(30, 10)).toBe(map.getGroundY() + 40)
					expect(map.getGroundYAt(70, 50)).toBe(map.getGroundY() + 120)
					expect(map.getGroundYAt(20, 10)).toBeNear(map.getGroundY() + 20, 1e-6)
					world.setRelief(nil)
					expect(map.getHeightGrid()).toBeNil()
				end
			)

			t.test("잘못된 지형 값(숫자·문자열)은 오류", function()
				local world = newWorld()
				expect(function()
					world.setRelief(5)
				end).toThrow()
				expect(function()
					world.setRelief("hill")
				end).toThrow()
			end)

			t.test(
				"setRelief 는 구조물·방공 패드 인스턴스를 자기 자리 지면 높이로 다시 만든다(중심 y = 지면 + h/2)",
				function()
					local world = newWorld()
					local function highlands(x)
						return if x > 0 then 100 else 0 -- 기지 A·C(x = 1000 일대)는 고지대, 기지 B(x = -3000)는 평지
					end
					world.setRelief(function(x)
						return highlands(x)
					end)
					local ground = groundY(world)
					near(world.structureCenter("BaseA/Hq"), 1000, ground + 100 + 8, 1000) -- Hq 40x40x16
					near(world.structureCenter("BaseB/Hq"), -3520, ground + 8, 900)
					local aa = world.padPart("BaseA/AA1").CFrame.Position
					expect(aa.Y).toBeNear(ground + 100 + PAD[2] / 2, 1e-6)
					world.setRelief(nil)
					near(world.structureCenter("BaseA/Hq"), 1000, ground + 8, 1000)
				end
			)

			t.test("opts.base.relief 로 처음부터 지형을 줄 수 있다", function()
				local world = newWorld({
					base = {
						relief = function()
							return 30
						end,
					},
				})
				near(world.structureCenter("BaseA/Hq"), 1000, groundY(world) + 30 + 8, 1000)
				expect(world.mapGroundYAt(0, 0)).toBe(groundY(world) + 30)
			end)
		end
	)

	t.describe("가짜 기지 인스턴스: 진짜 MapBuilder 와 같은 모양", function()
		t.test("Workspace.Map.Bases.<BaseId> 폴더 3개, 구조물 16개·방공 패드 14개", function()
			local world = newWorld()
			local bases = world.workspace:FindFirstChild("Map"):FindFirstChild("Bases")
			expect(#bases:GetChildren()).toBe(3)
			for _, id in { "BaseA", "BaseB", "BaseC" } do
				expect(world.baseFolder(id)).toBe(bases:FindFirstChild(id))
			end
			expect(#tagged(world, Names.Tag.BaseStructure)).toBe(5 + 6 + 5)
			expect(#tagged(world, Names.Tag.BasePad)).toBe(4 + 6 + 4)
			expect(#tagged(world, Names.Tag.AntiAirTurret)).toBe(0) -- 포탑은 AntiAirService 가 만든다
		end)

		t.test(
			"구조물 파트: 이름·Attribute·태그·크기·위치(중심 y = 지면 + h/2)·앵커",
			function()
				local world = newWorld()
				local hq = world.structurePart("BaseA/Hq")
				expect(hq.Name).toBe("Hq")
				expect(hq.Parent).toBe(world.baseFolder("BaseA"))
				expect(hq:GetAttribute(Names.Attr.BaseId)).toBe("BaseA")
				expect(hq:GetAttribute(Names.Attr.StructureId)).toBe("BaseA/Hq")
				expect(world.CollectionService:HasTag(hq, Names.Tag.BaseStructure)).toBe(true)
				expect(world.CollectionService:HasTag(hq, Names.Tag.BasePad)).toBe(false)
				expect(hq.Anchored).toBe(true)
				near(hq.Size, 40, 16, 40) -- (w, h, d)
				near(world.structureCenter("BaseA/Hq"), 1000, groundY(world) + 8, 1000)
				-- 로컬 오프셋: BarracksA = 기지 중심 + (-110, -80)
				near(world.structureCenter("BaseA/BarracksA"), 890, groundY(world) + 5, 920)
				near(world.structurePart("BaseA/BarracksA").Size, 50, 10, 24)
			end
		)

		t.test(
			"방공 패드 파트: Tag.BasePad·Attr.PadId·Assets/Map 크기·중심 y = 지면 + 높이/2",
			function()
				local world = newWorld()
				local pad = world.padPart("BaseA/AA1")
				expect(pad.Name).toBe("AA1")
				expect(pad:GetAttribute(Names.Attr.PadId)).toBe("BaseA/AA1")
				expect(pad:GetAttribute(Names.Attr.BaseId)).toBe("BaseA")
				expect(world.CollectionService:HasTag(pad, Names.Tag.BasePad)).toBe(true)
				expect(world.CollectionService:HasTag(pad, Names.Tag.BaseStructure)).toBe(false)
				near(pad.Size, PAD[1], PAD[2], PAD[3])
				near(pad.CFrame.Position, 810, groundY(world) + PAD[2] / 2, 850)
				near(world.padTop("BaseA/AA1"), 810, groundY(world) + PAD[2], 850)
				expect(world.padPart("BaseB/AA6")).never.toBeNil()
			end
		)

		t.test("기지 Yaw 90 이면 오프셋이 돌고 CFrame 이 회전한다", function()
			local turned = BaseWorld.base("T", "Ground", 100, 100, 90, {
				{ Id = "A", Kind = "Hq", X = 50, Z = 0, W = 10, D = 4, H = 6, Hp = 10 },
			}, {})
			local world = newWorld({ base = { bases = { turned } } })
			-- yaw 90: 로컬 +X(동) 오프셋 50 → 월드 (0, -50) 방향(북, -Z)
			near(world.structureCenter("T/A"), 100, groundY(world) + 3, 50)
			-- 로컬 +X 축이 월드 -Z 를 향한다
			local right = world.structurePart("T/A").CFrame.RightVector
			expect(right.X).toBeNear(0, 1e-6)
			expect(right.Z).toBeNear(-1, 1e-6)
		end)

		t.test("없는 기지·구조물·패드는 오류", function()
			local world = newWorld()
			expect(function()
				world.baseFolder("X")
			end).toThrow("기지 폴더")
			expect(function()
				world.structurePart("BaseA/없음")
			end).toThrow("구조물 파트")
			expect(function()
				world.padPart("BaseA/AA9")
			end).toThrow("방공 패드")
		end)

		t.test(
			"queryable = false 면 파트가 CanQuery = false, 기본은 true(선분·폭발 질의에 걸린다)",
			function()
				local blocked = newWorld({ base = { queryable = false } })
				expect(blocked.structurePart("BaseA/Hq").CanQuery).toBe(false)
				expect(blocked.padPart("BaseA/AA1").CanQuery).toBe(false)
				local normal = newWorld()
				expect(normal.structurePart("BaseA/Hq").CanQuery).toBe(true)
			end
		)

		t.test("구조물 파트는 선분·폭발 질의에 걸린다(queryable = false 면 안 걸린다)", function()
			for _, queryable in { true, false } do
				local world = newWorld({ base = { queryable = queryable } })
				local top = world.structureCenter("BaseA/Hq") + Vector3.new(0, 50, 0)
				local hit = world.workspace:Raycast(top, Vector3.new(0, -100, 0))
				local inside = world.workspace:GetPartBoundsInRadius(world.structureCenter("BaseA/Hq"), 5)
				if queryable then
					expect(hit).never.toBeNil()
					expect(hit.Instance).toBe(world.structurePart("BaseA/Hq"))
					expect(table.find(inside, world.structurePart("BaseA/Hq")) ~= nil).toBe(true)
				else
					expect(hit).toBeNil()
					expect(#inside).toBe(0)
				end
			end
		end)

		t.test(
			"ModelFactory 가 방공 포탑 에셋(Body·Barrel·WeldConstraint)을 이 세계에서 만든다(AntiAirService 의 경로)",
			function()
				local world = newWorld()
				local model = world.load("Shared/ModelFactory").create(AntiAirCfg.Turret.AssetId)
				expect(model:FindFirstChild("Body")).never.toBeNil()
				expect(model:FindFirstChild("Barrel", true)).never.toBeNil()
				expect(model:FindFirstChild("WeldConstraint", true)).never.toBeNil()
			end
		)

		t.test("installBases(목록) 는 계획과 인스턴스를 바꾼다(이전 파트는 사라진다)", function()
			local world = newWorld()
			local oldPart = world.structurePart("BaseA/Hq")
			local only = BaseWorld.base("Solo", "Ground", 0, 0, 0, {
				{ Id = "Hq", Kind = "Hq", X = 0, Z = 0, W = 10, D = 10, H = 4, Hp = 100 },
			}, {})
			world.installBases({ only })
			expect(#world.fakes.MapService.getPlan().Bases).toBe(1)
			expect(#tagged(world, Names.Tag.BaseStructure)).toBe(1)
			expect(world.isDestroyed(oldPart)).toBe(true)
			expect(function()
				world.baseFolder("BaseA")
			end).toThrow("기지 폴더")
			-- 목록 없이 부르면 지금 계획으로 다시 만든다
			world.installBases()
			expect(#tagged(world, Names.Tag.BaseStructure)).toBe(1)
		end)

		t.test("regenerateMap 은 installBases 뒤 Ready(true) 를 쏜다", function()
			local world = newWorld()
			local readyCount = 0
			world.fakes.MapService.Ready:Connect(function(ok)
				if ok == true then
					readyCount += 1
				end
			end)
			world.regenerateMap()
			expect(readyCount).toBe(1)
			expect(#tagged(world, Names.Tag.BaseStructure)).toBe(16)
		end)
	end)

	t.describe("가짜 괴수와 가짜 MonsterService", function()
		t.test("addMonster(표): Tag.Monster·Faction·체력·속도·플레이어·능력치", function()
			local world = newWorld()
			local model, humanoid, player = world.addMonster({
				Position = Vector3.new(1000, 60, 700),
				Velocity = Vector3.new(0, 0, -20),
				Health = 5000,
				MonsterId = "Bio_Land_T1",
			})
			local fake = world.fakes.MonsterService
			expect(world.CollectionService:HasTag(model, Names.Tag.Monster)).toBe(true)
			expect(model:GetAttribute(Names.Attr.Faction)).toBe(Names.Faction.Monster)
			expect(model:GetAttribute(Names.Attr.MonsterId)).toBe("Bio_Land_T1")
			expect(humanoid.Health).toBe(5000)
			expect(humanoid.MaxHealth).toBe(5000)
			near(model.PrimaryPart.CFrame.Position, 1000, 60, 700)
			near(model.PrimaryPart.AssemblyLinearVelocity, 0, 0, -20)
			expect(world.monsterPlayer(model)).toBe(player)
			expect(player.Character).toBe(model)
			expect(fake.isMonster(model)).toBe(true)
			expect(fake.getMonsterId(player)).toBe("Bio_Land_T1")
			local stats = fake.getStats(player)
			expect(stats.AttackDamage).toBe(MonsterCfg.Family.Bio.AttackDamage)
			expect(stats.AttackRange).toBe(MonsterCfg.Melee.Range)
			expect(world.workspace:FindFirstChild(player.Name)).toBe(model)
			-- 괴수 진영: FactionService 가 있으면 진영을 골랐다(알림 대상이 아니다)
			expect(world.Services.FactionService.getFaction(player)).toBe(Names.Faction.Monster)
		end)

		t.test("addMonster(표) 기본값: 위치 = 지면 + 높이, 이름·플레이어를 줄 수 있다", function()
			local world = newWorld()
			local model, _, player = world.addMonster({})
			expect(model.PrimaryPart.CFrame.Position.Y).toBeGreaterThan(groundY(world))
			local other = world.addPlayer("Given")
			local model2, _, player2 = world.addMonster({ Player = other, AttackDamage = 777 })
			expect(player2).toBe(other)
			expect(world.fakes.MonsterService.getStats(other).AttackDamage).toBe(777)
			expect(model2).never.toBe(model)
			expect(player).never.toBe(other)
		end)

		t.test("isMonster 는 Tag.Monster 가 있는 Model 만 참(인간·파트·nil 은 거짓)", function()
			local world = newWorld()
			local fake = world.fakes.MonsterService
			local monster = world.addMonster({})
			local human = world.addHuman(world.addPlayer("H"), { faction = "Military" })
			expect(fake.isMonster(monster)).toBe(true)
			expect(fake.isMonster(human)).toBe(false)
			expect(fake.isMonster(monster.PrimaryPart)).toBe(false)
			expect(fake.isMonster(nil)).toBe(false)
			expect(fake.isMonster("Model")).toBe(false)
		end)

		t.test("setMonsterStats: 합치기·nil 이면 getStats 가 nil(근접 무시 시험용)", function()
			local world = newWorld()
			local fake = world.fakes.MonsterService
			local model, _, player = world.addMonster({})
			world.setMonsterStats(model, { AttackDamage = 123 })
			expect(fake.getStats(player).AttackDamage).toBe(123)
			expect(fake.getStats(player).AttackRange).toBe(MonsterCfg.Melee.Range) -- 나머지는 그대로
			fake.getStats(player).AttackDamage = 1 -- 복사본이라 원본에 영향 없음
			expect(fake.getStats(player).AttackDamage).toBe(123)
			world.setMonsterStats(player, nil)
			expect(fake.getStats(player)).toBeNil()
			expect(fake.getMonsterId(player)).toBeNil()
		end)

		t.test(
			"addMonster(player, o)(Instance 가 첫 인자)는 5a 동작 그대로 — 가짜 능력치를 만들지 않는다",
			function()
				local world = newWorld()
				local player = world.addPlayer("Old")
				local model = world.addMonster(player, { monsterId = "Bio_Sea_T1", position = Vector3.new(0, 30, 0) })
				expect(model:GetAttribute(Names.Attr.MonsterId)).toBe("Bio_Sea_T1")
				expect(world.fakes.MonsterService.getStats(player)).toBeNil()
				expect(function()
					world.monsterPlayer(model)
				end).toThrow("addMonster")
			end
		)

		t.test("괴수 몸은 레이캐스트 표적이다(5a addMonster 와 같다)", function()
			local world = newWorld()
			world.addGround(groundY(world))
			local model = world.addMonster({ Position = Vector3.new(0, groundY(world) + 20, 0) })
			local hit = world.workspace:Raycast(Vector3.new(0, groundY(world) + 80, 0), Vector3.new(0, -100, 0))
			expect(hit).never.toBeNil()
			expect(hit.Instance:IsDescendantOf(model)).toBe(true)
		end)
	end)

	t.describe("monsterAttack: MonsterService.Attacked 를 쏜다", function()
		local function listen(world)
			local calls = {}
			world.fakes.MonsterService.Attacked:Connect(function(player, origin, direction, range, info)
				table.insert(
					calls,
					{ Player = player, Origin = origin, Direction = direction, Range = range, Info = info }
				)
			end)
			return calls
		end

		t.test(
			"기본값: 괴수 루트 위치·앞 -Z·능력치 사거리·Config.Monster.Melee 부채꼴",
			function()
				local world = newWorld()
				local calls = listen(world)
				local model, _, player =
					world.addMonster({ Position = Vector3.new(10, 50, 20), MonsterId = "Bio_Land_T1" })
				local fired = world.monsterAttack(model)
				expect(#calls).toBe(1)
				expect(calls[1].Player).toBe(player)
				near(calls[1].Origin, 10, 50, 20)
				near(calls[1].Direction, 0, 0, -1)
				expect(calls[1].Range).toBe(MonsterCfg.Melee.Range)
				expect(calls[1].Info.MonsterId).toBe("Bio_Land_T1")
				expect(calls[1].Info.AngleDegrees).toBe(MonsterCfg.Melee.AngleDegrees)
				expect(calls[1].Info.VerticalReach).toBe(MonsterCfg.Melee.VerticalReach)
				expect(fired.Player).toBe(player)
			end
		)

		t.test(
			"방향은 수평 단위 벡터로(y = 0) 바뀌어 나간다(진짜 MonsterService 와 같다)",
			function()
				local world = newWorld()
				local calls = listen(world)
				local model = world.addMonster({})
				world.monsterAttack(model, { Direction = Vector3.new(3, 5, 4) })
				near(calls[1].Direction, 0.6, 0, 0.8)
			end
		)

		t.test(
			"옵션이 기본값을 덮는다: Origin·Range·AngleDegrees·VerticalReach·MonsterId·AttackDamage",
			function()
				local world = newWorld()
				local calls = listen(world)
				local model, _, player = world.addMonster({})
				world.monsterAttack(model, {
					Origin = Vector3.new(1, 2, 3),
					Range = 11,
					AngleDegrees = 60,
					VerticalReach = 9,
					MonsterId = "X",
					AttackDamage = 500,
				})
				near(calls[1].Origin, 1, 2, 3)
				expect(calls[1].Range).toBe(11)
				expect(calls[1].Info.AngleDegrees).toBe(60)
				expect(calls[1].Info.VerticalReach).toBe(9)
				expect(calls[1].Info.MonsterId).toBe("X")
				expect(world.fakes.MonsterService.getStats(player).AttackDamage).toBe(500) -- 발화 전에 반영된다
			end
		)

		t.test("플레이어를 줘도 된다. 수평 성분이 0 이거나 괴수가 아니면 오류", function()
			local world = newWorld()
			local calls = listen(world)
			local model, _, player = world.addMonster({})
			world.monsterAttack(player, {})
			expect(#calls).toBe(1)
			expect(function()
				world.monsterAttack(model, { Direction = Vector3.new(0, 1, 0) })
			end).toThrow("수평 성분")
			expect(function()
				world.monsterAttack(world.workspace, {})
			end).toThrow("괴수")
			expect(function()
				world.monsterAttack(world.addPlayer("Plain"), {}) -- 몸이 없는 플레이어: Origin 이 필요
			end).toThrow("Origin")
			expect(#calls).toBe(1)
		end)
	end)

	t.describe("시계 도우미", function()
		local function countHeartbeats(world)
			local count = { n = 0, sum = 0 }
			world.RunService.Heartbeat:Connect(function(dt)
				count.n += 1
				count.sum += dt
			end)
			return count
		end

		t.test("stepBase 는 CheckInterval 만큼(Heartbeat 한 번), stepAntiAir 는 TickInterval 만큼", function()
			local world = newWorld()
			local beats = countHeartbeats(world)
			local before = world.serverTime
			world.stepBase()
			expect(beats.n).toBe(1)
			expect(beats.sum).toBeNear(BaseCfg.CheckInterval, 1e-9)
			expect(world.serverTime - before).toBeNear(BaseCfg.CheckInterval, 1e-9)
			world.stepAntiAir()
			expect(beats.n).toBe(2)
			expect(beats.sum).toBeNear(BaseCfg.CheckInterval + AntiAirCfg.TickInterval, 1e-9)
			world.stepAntiAir(3)
			expect(beats.n).toBe(5)
		end)

		t.test("fastForward(초) 는 걸음 CheckInterval(또는 주어진 걸음)으로 흘린다", function()
			local world = newWorld()
			local beats = countHeartbeats(world)
			local before = world.serverTime
			world.fastForward(10)
			expect(beats.n).toBe(10 / BaseCfg.CheckInterval)
			expect(world.serverTime - before).toBeNear(10, 1e-9)
			world.fastForward(10, 5)
			expect(beats.n).toBe(10 / BaseCfg.CheckInterval + 2)
		end)

		t.test("횟수·시간이 이상하면 오류", function()
			local world = newWorld()
			expect(function()
				world.stepBase(-1)
			end).toThrow("횟수")
			expect(function()
				world.stepAntiAir(1.5)
			end).toThrow("횟수")
			expect(function()
				world.fastForward(-1)
			end).toThrow("시간")
			expect(function()
				world.fastForward(0 / 0)
			end).toThrow("시간")
		end)
	end)

	t.describe("기록: ProjectileService.spawn·CombatService.Damaged·Base.StatusChanged", function()
		local function validRequest(overrides)
			local request = {
				AttackerFaction = Names.Faction.Military,
				OwnerKey = "AntiAir:BaseA/AA1",
				WeaponId = AntiAirCfg.Weapon.Id,
				Kind = AntiAirCfg.Weapon.Kind,
				Origin = Vector3.new(0, 100, 0),
				Velocity = Vector3.new(0, 0, -100),
				Gravity = AntiAirCfg.Weapon.Gravity,
				Lifetime = AntiAirCfg.Weapon.Lifetime,
				MaxRange = AntiAirCfg.Weapon.MaxRange,
				Explosion = table.clone(AntiAirCfg.Weapon.Explosion),
			}
			for key, value in overrides or {} do
				request[key] = value
			end
			return request
		end

		t.test(
			"shots(): spawn 호출마다 요청 필드·Id·Code 가 남고 결과는 그대로 돌아간다",
			function()
				local world = newWorld()
				world.fakes.MapService.setReady(true)
				local projectile = world.Services.ProjectileService
				local request = validRequest({ TargetFactions = { Names.Faction.Monster } })
				local id, code = projectile.spawn(request)
				expect(type(id)).toBe("number")
				expect(code).toBe("Ok")
				local invalidId, invalidCode = projectile.spawn(validRequest({ Speed = 1, Gravity = "x" }))
				expect(invalidId).toBeNil()
				expect(invalidCode).toBe("Invalid")
				local shots = world.shots()
				expect(#shots).toBe(2)
				expect(shots[1].Index).toBe(1)
				expect(shots[1].Request).toBe(request)
				expect(shots[1].Id).toBe(id)
				expect(shots[1].Code).toBe("Ok")
				expect(shots[1].AttackerFaction).toBe(Names.Faction.Military)
				expect(shots[1].OwnerKey).toBe("AntiAir:BaseA/AA1")
				expect(shots[1].TargetFactions).toEqual({ Names.Faction.Monster })
				expect(shots[1].Time).toBe(world.serverTime)
				expect(shots[2].Id).toBeNil()
				expect(shots[2].Code).toBe("Invalid")
				world.clearShots()
				expect(#world.shots()).toBe(0)
			end
		)

		t.test("shots() 는 사본을 준다(고쳐도 기록이 안 바뀐다)", function()
			local world = newWorld()
			world.fakes.MapService.setReady(true)
			world.Services.ProjectileService.spawn(validRequest())
			local shots = world.shots()
			table.clear(shots)
			expect(#world.shots()).toBe(1)
		end)

		t.test("damageLog(): CombatService.Damaged 가 남는다(피해자·종류·실제 피해)", function()
			local world = newWorld()
			local model = world.addMonster({ Health = 1000 })
			local applied = world.Services.CombatService.applyDamage({
				AttackerFaction = Names.Faction.Military,
				Victim = model,
				Amount = 300,
				Kind = "Explosion",
			})
			expect(applied.Code).toBe("Ok")
			local log = world.damageLog()
			expect(#log).toBe(1)
			expect(log[1].Victim).toBe(world.monsterPlayer(model)) -- 플레이어 몸이면 피해자는 Player(진짜 CombatService 규칙)
			expect(log[1].Amount).toBe(300)
			expect(log[1].Effective).toBe(300)
			expect(log[1].Kind).toBe("Explosion")
			expect(log[1].Index).toBe(1)
			world.clearDamageLog()
			expect(#world.damageLog()).toBe(0)
		end)

		t.test(
			"statusEvents(): Base.StatusChanged 발화가 수신자·페이로드·시각과 함께 남는다(같은 페이로드는 한 줄)",
			function()
				local world = newWorld()
				local Net = world.load("Shared/Net")
				local soldier = world.addPlayer("S")
				local other = world.addPlayer("O")
				local payload = { BaseId = "BaseA", Event = "HalfDestroyed", RebuildAt = 1, ServerTime = 2 }
				Net.fireClients(Names.Remote.BaseStatusChanged, { soldier, other }, payload)
				Net.fireClient("Other.Remote", soldier, { x = 1 }) -- 다른 리모트는 안 섞인다
				local events = world.statusEvents()
				expect(#events).toBe(1)
				expect(events[1].Index).toBe(1)
				expect(#events[1].Players).toBe(2)
				expect(events[1].Players[1]).toBe(soldier)
				expect(rawequal(events[1].Payload, payload)).toBe(true)
				expect(events[1].Time).toBe(world.serverTime)
				world.clearStatusEvents()
				expect(#world.statusEvents()).toBe(0)
			end
		)
	end)

	t.describe("서비스 없이도 훅이 안전하다", function()
		t.test(
			"ProjectileService·CombatService·BaseService 가 없으면 기록은 비고 structureHp 는 nil",
			function()
				local world = ServiceWorld.new({ services = {}, base = true })
				expect(world.init()).toBeNil()
				expect(#world.shots()).toBe(0)
				expect(#world.damageLog()).toBe(0)
				expect(world.structureHp("BaseA/Hq")).toBeNil()
			end
		)

		t.test(
			"기지 폴더 Attribute·구조물 Attribute 읽기(서비스가 쓰는 값은 서비스 시험이 확인)",
			function()
				local world = newWorld()
				expect(world.baseFolderAttrs("BaseA")).toEqual({})
				expect(world.structureAttr("BaseA/Hq", Names.Attr.StructureHpRatio)).toBeNil()
				world.baseFolder("BaseA"):SetAttribute(Names.Attr.BaseState, "Intact")
				world.structurePart("BaseA/Hq"):SetAttribute(Names.Attr.StructureHpRatio, 0.5)
				expect(world.baseFolderAttrs("BaseA")[Names.Attr.BaseState]).toBe("Intact")
				expect(world.structureAttr("BaseA/Hq", Names.Attr.StructureHpRatio)).toBe(0.5)
			end
		)
	end)
end
