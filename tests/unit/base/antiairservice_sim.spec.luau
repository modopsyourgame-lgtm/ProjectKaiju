--!nonstrict
-- AntiAirService 시뮬레이션 스펙(실제 AntiAirService·ProjectileService·CombatService 소스를 가짜 세계에서 실행, D-020). 계약: docs/stages/stage-8.md §3.9·§9.2, 결정 D-209~D-213.
-- 사양 문장: "기지마다 기본 방공시설(자동 포탑, 괴수를 자동 조준)이 있다."
--   슬롯마다 포탑 생성(이름 = 슬롯 Id·Tag.AntiAirTurret·패드 위 높이·BaseId/PadId·Tag.BaseStructure 아님·HP 없음)·패드 없으면 건너뜀(MissingPads)·맵 재생성 시 다시 만듦 ·
--   괴수 사거리 안에서 ProjectileService.spawn(AttackerFaction = Military·OwnerKey·TargetFactions) · 사거리 밖·MinRange 안쪽·가장 가까운 괴수 · 주기(FireInterval) ·
--   포탄 상한(TurretCap/TotalCap) · 가시선 가림(벽 파트) · 인간·차량·더미는 표적이 아님 · 포신 갱신 임계값 · Debug.Disabled.
-- 한 포탑 시험용 기지 "Solo"(슬롯 하나, 포탑 회전 중심 = (0, 26, 0)): 지면 윗면 y = 20, 패드 윗면 22, 받침 중심 23.5, 회전 중심 26.
-- 주의: toEqual 은 가짜 Instance(빈 표)끼리 항상 같다고 보므로 인스턴스 비교는 toBe 로 한다.
return function(t)
	local ServiceWorld = require("../../support/ServiceWorld")
	local BaseWorld = require("../../support/BaseWorld")
	local MapWorld = require("../../support/MapWorld")
	local Vector3 = MapWorld.Vector3
	local expect = t.expect

	local Names = t.load("shared/Names")
	local AntiAirCfg = t.load("shared/Config/AntiAir")
	local AssetsAntiAir = t.load("shared/Assets/AntiAir")
	local SERVICES = {
		"FactionService",
		"RelationService",
		"CombatService",
		"VehicleService",
		"ProjectileService",
		"BaseService",
		"AntiAirService",
	}
	local GROUND = 20
	local MONSTER_HEALTH = 60000 -- 포탄 몇 발에 죽지 않는 괴수 체력(시험 편의 값)
	local PIVOT_Y = GROUND + 2 + 3 / 2 + AntiAirCfg.Turret.PivotOffset[2] -- 패드 윗면 + 받침 높이/2 + 회전 중심 오프셋 = 26
	local WEAPON = AntiAirCfg.Weapon
	local BARREL_LENGTH = AssetsAntiAir.AntiAir_Turret_T1.Parts[1].Size[3] -- 포신 박스 길이(Assets)
	local TARGETING = AntiAirCfg.Targeting

	local function soloBase(yaw)
		return BaseWorld.base("Solo", "Ground", 0, 0, yaw or 0, {
			{ Id = "Hq", Kind = "Hq", X = 300, Z = 0, W = 10, D = 10, H = 4, Hp = 1000 },
		}, { { X = 0, Z = 0 } })
	end

	-- opts: base(기지 목록 또는 nil = Solo), config(Config 덮어쓰기), services, queryable
	local function newWorld(opts)
		opts = opts or {}
		local world = ServiceWorld.new({
			services = opts.services or SERVICES,
			base = { bases = opts.bases or { soloBase() }, queryable = opts.queryable },
			config = opts.config,
		})
		expect(world.init()).toBeNil()
		world.start()
		world.addGround(GROUND)
		world.AntiAir = world.Services.AntiAirService
		world.Projectile = world.Services.ProjectileService
		return world
	end

	-- 포탑 회전 중심(0, 26, 0)에서 x 만큼 동쪽·같은 높이에 괴수 루트를 둔다
	local function monsterAt(world, x, y, z, extra)
		local spec =
			{ Position = Vector3.new(x, y or PIVOT_Y, z or 0), MonsterId = "Bio_Land_T1", Health = MONSTER_HEALTH }
		for key, value in extra or {} do
			spec[key] = value
		end
		return world.addMonster(spec)
	end

	local function near(vector, x, y, z, epsilon)
		expect(vector.X).toBeNear(x, epsilon or 1e-6)
		expect(vector.Y).toBeNear(y, epsilon or 1e-6)
		expect(vector.Z).toBeNear(z, epsilon or 1e-6)
	end

	local function length(vector)
		return math.sqrt(vector.X ^ 2 + vector.Y ^ 2 + vector.Z ^ 2)
	end

	t.test(
		"아군 피해는 무효, 적 공격으로 파괴되며 타이머와 기지 재건으로 복구한다",
		function()
			local world = newWorld()
			local service, combat = world.AntiAir, world.Services.CombatService
			local base = world.Services.BaseService
			local turret = service.getTurrets()[1]
			local full = AntiAirCfg.Turret.Health
			local hp = Names.Attr.AntiAirHealth
			local position = turret.Model:GetPivot().Position
			expect(turret.Model:GetAttribute(hp)).toBe(full)
			local function hit(model, faction, kind, amount)
				return combat.applyDamage({ Victim = model, AttackerFaction = faction, Kind = kind, Amount = amount })
			end
			expect(hit(turret.Model, "Military", "Explosion", full).Applied).toBe(false)
			expect(hit(turret.Model, "Civilian", "Bullet", 100).Effective).toBe(100)
			expect(hit(turret.Model, "Monster", "Melee", full).Killed).toBe(true)
			expect(turret.Model.Parent).toBeNil()
			expect(service.getCounters().Turrets).toBe(0)
			expect(service.getTurretOf(turret.Model)).toBeNil()
			world.serverTime += AntiAirCfg.Turret.RespawnSeconds - 1
			world.advance(AntiAirCfg.TickInterval)
			expect(service.getTurrets()[1].Model).toBe(turret.Model)
			world.advance(1)
			local revived = service.getTurrets()[1].Model
			expect(revived).never.toBe(turret.Model)
			expect(revived:GetPivot().Position).toEqual(position)
			expect(revived:GetAttribute(hp)).toBe(full)
			expect(hit(revived, "Monster", "Melee", full).Killed).toBe(true)
			base.BaseRebuilt:Fire(turret.BaseId)
			local rebuilt = service.getTurrets()[1].Model
			expect(rebuilt).never.toBe(revived)
			expect(rebuilt:GetAttribute(hp)).toBe(full)
			expect(service.getCounters().Turrets).toBe(1)
		end
	)

	t.describe("포탑 생성", function()
		t.test(
			"방공 자리마다 포탑 Model 하나: 이름 = 슬롯 Id·Tag.AntiAirTurret·BaseId/PadId·부모 폴더",
			function()
				local world = newWorld({ bases = BaseWorld.defaultBases() })
				local list = world.AntiAir.getTurrets()
				expect(#list).toBe(4 + 6 + 4)
				local folder = world.workspace:FindFirstChild(Names.Folder.AntiAir)
				expect(folder).never.toBeNil()
				expect(#folder:GetChildren()).toBe(14)
				local expected = {}
				for _, base in world.fakes.MapService.getPlan().Bases do
					for _, slot in base.AntiAirSlots do
						table.insert(expected, { base.Id, slot.Id })
					end
				end
				for index, turret in list do
					expect(turret.Id).toBe(expected[index][2]) -- 계획 기지·슬롯 순서
					expect(turret.BaseId).toBe(expected[index][1])
					expect(turret.Model.Name).toBe(turret.Id)
					expect(turret.Model.Parent).toBe(folder)
					expect(turret.Model:GetAttribute(Names.Attr.BaseId)).toBe(turret.BaseId)
					expect(turret.Model:GetAttribute(Names.Attr.PadId)).toBe(turret.Id)
					expect(world.CollectionService:HasTag(turret.Model, Names.Tag.AntiAirTurret)).toBe(true)
					expect(turret.Enabled).toBe(true)
					expect(turret.LastShotAt).toBeNil()
				end
				expect(world.AntiAir.getCounters().Turrets).toBe(14)
				expect(world.AntiAir.getCounters().MissingPads).toBe(0)
			end
		)

		t.test(
			"포탑은 독립 HP를 가지며 기지 구조물이 아니다(Tag.BaseStructure 아님·구조물 장부에 안 들어감)",
			function()
				local world = newWorld({ bases = BaseWorld.defaultBases() })
				expect(#world.CollectionService:GetTagged(Names.Tag.BaseStructure)).toBe(16) -- 포탑을 더해도 그대로
				for _, turret in world.AntiAir.getTurrets() do
					expect(world.CollectionService:HasTag(turret.Model, Names.Tag.BaseStructure)).toBe(false)
					expect(turret.Model:FindFirstChildOfClass("Humanoid")).toBeNil()
					expect(turret.Model:GetAttribute(Names.Attr.StructureId)).toBeNil()
					expect(world.Services.BaseService.getStructureHp(turret.Id)).toBeNil()
				end
				for _, structure in world.Services.BaseService.getStructures("BaseA") do
					expect(string.find(structure.Id, "/AA", 1, true)).toBeNil()
				end
			end
		)

		t.test(
			"받침 중심 y = 패드 윗면 + 받침 높이/2, 수평 위치 = 패드, 방향 = 슬롯 Yaw",
			function()
				local world = newWorld({ bases = { soloBase(90) } })
				local turret = world.AntiAir.getTurrets()[1]
				local pad = world.padPart("Solo/AA1")
				local body = turret.Model:FindFirstChild("Body")
				near(
					body.CFrame.Position,
					pad.CFrame.Position.X,
					world.padTop("Solo/AA1").Y + 3 / 2,
					pad.CFrame.Position.Z
				)
				expect(AssetsAntiAir.AntiAir_Turret_T1.Size[2]).toBe(3)
				-- Yaw 90: 앞(-Z)이 서쪽(-X)을 본다
				local look = turret.Model:GetPivot().LookVector
				near(look, -1, 0, 0)
			end
		)

		t.test(
			"모든 파트가 앵커되고 Barrel 의 WeldConstraint 는 지워진다(포신만 따로 돈다)",
			function()
				local world = newWorld()
				local model = world.AntiAir.getTurrets()[1].Model
				local parts, welds = 0, 0
				for _, descendant in model:GetDescendants() do
					if descendant:IsA("BasePart") then
						parts += 1
						expect(descendant.Anchored).toBe(true)
					elseif descendant:IsA("WeldConstraint") then
						welds += 1
					end
				end
				expect(parts).toBeGreaterThan(1) -- 받침 + 포신
				expect(welds).toBe(0)
				expect(model:FindFirstChild("Barrel", true)).never.toBeNil()
			end
		)

		t.test("패드가 없는 자리는 건너뛰고 경고한다(MissingPads)", function()
			local world = newWorld({ bases = BaseWorld.defaultBases() })
			world.padPart("BaseA/AA1"):Destroy()
			world.padPart("BaseB/AA3"):Destroy()
			world.fakes.MapService.setReady(true)
			expect(#world.AntiAir.getTurrets()).toBe(12)
			expect(world.AntiAir.getCounters().MissingPads).toBe(2)
			expect(world.warned("방공 패드")).toBe(true)
			for _, turret in world.AntiAir.getTurrets() do
				expect(turret.Id).never.toBe("BaseA/AA1")
				expect(turret.Id).never.toBe("BaseB/AA3")
			end
		end)

		t.test(
			"패드가 실제 Model 로 교체돼도 포탑이 생긴다(위치 = GetPivot, 윗면 = GetBoundingBox 윗면)",
			function()
				local world = newWorld({ bases = { soloBase() } })
				world.padPart("Solo/AA1"):Destroy()
				-- 실제 모델 패드: 높이 6 의 상자 하나(중심 (10, 23, -5), 윗면 y = 26)
				local pad = world.newInstance("Model", "MapPad_AntiAir")
				local body = world.newInstance("Part", "Base")
				body.Size = Vector3.new(8, 6, 8)
				body.CFrame = MapWorld.CFrame.new(10, 23, -5)
				body.Anchored = true
				body.Parent = pad
				pad.PrimaryPart = body
				pad:SetAttribute(Names.Attr.PadId, "Solo/AA1")
				world.CollectionService:AddTag(pad, Names.Tag.BasePad)
				pad.Parent = world.workspace
				world.fakes.MapService.setReady(true)
				expect(world.AntiAir.getCounters().MissingPads).toBe(0)
				expect(#world.AntiAir.getTurrets()).toBe(1)
				local turretBody = world.AntiAir.getTurrets()[1].Model:FindFirstChild("Body")
				near(turretBody.CFrame.Position, 10, 26 + 3 / 2, -5)
			end
		)

		t.test(
			"패드가 Part·Model 이 아니면 건너뛰고 (MissingPads 와 구분되는) 경고를 남긴다",
			function()
				local world = newWorld({ bases = { soloBase() } })
				world.padPart("Solo/AA1"):Destroy()
				local folder = world.newInstance("Folder", "NotAPad")
				folder:SetAttribute(Names.Attr.PadId, "Solo/AA1")
				world.CollectionService:AddTag(folder, Names.Tag.BasePad)
				folder.Parent = world.workspace
				world.fakes.MapService.setReady(true)
				expect(#world.AntiAir.getTurrets()).toBe(0)
				expect(world.AntiAir.getCounters().MissingPads).toBe(1)
				expect(world.warned("Part·Model 이 아니라")).toBe(true)
			end
		)

		t.test("맵 재생성(Ready)은 이전 포탑을 지우고 새 패드 위에 다시 만든다", function()
			local world = newWorld({ bases = BaseWorld.defaultBases() })
			local oldModel = world.AntiAir.getTurrets()[1].Model
			world.regenerateMap()
			local list = world.AntiAir.getTurrets()
			expect(#list).toBe(14)
			expect(world.isDestroyed(oldModel)).toBe(true)
			expect(list[1].Model).never.toBe(oldModel)
			expect(#world.workspace:FindFirstChild(Names.Folder.AntiAir):GetChildren()).toBe(14) -- 겹쳐 쌓이지 않는다
			-- 새 기지 목록이면 그 기지의 포탑만
			world.regenerateMap({ soloBase() })
			expect(#world.AntiAir.getTurrets()).toBe(1)
			expect(world.AntiAir.getTurrets()[1].Id).toBe("Solo/AA1")
		end)

		t.test("Ready(false)(맵 생성 실패)면 포탑을 비운다", function()
			local world = newWorld()
			world.fakes.MapService.Ready:Fire(false)
			expect(#world.AntiAir.getTurrets()).toBe(0)
			expect(#world.workspace:FindFirstChild(Names.Folder.AntiAir):GetChildren()).toBe(0)
		end)

		t.test("Start 를 다시 불러도 같은 계획이면 포탑을 새로 만들지 않는다(멱등)", function()
			local world = newWorld()
			local model = world.AntiAir.getTurrets()[1].Model
			world.AntiAir.Start()
			expect(world.AntiAir.getTurrets()[1].Model).toBe(model)
		end)

		t.test("getTurrets 는 사본이다", function()
			local world = newWorld()
			local list = world.AntiAir.getTurrets()
			list[1].Enabled = false
			table.clear(list)
			expect(#world.AntiAir.getTurrets()).toBe(1)
			expect(world.AntiAir.getTurrets()[1].Enabled).toBe(true)
		end)
	end)

	t.describe("괴수가 사거리 안이면 쏜다", function()
		t.test(
			"ProjectileService.spawn 요청: Military·포탑별 OwnerKey·TargetFactions·포탑 Model 무시·포구에서 출발",
			function()
				local world = newWorld()
				monsterAt(world, 200)
				world.stepAntiAir()
				local shots = world.shots()
				expect(#shots).toBe(1)
				local shot = shots[1]
				expect(type(shot.Id)).toBe("number")
				expect(shot.Code).toBe("Ok")
				expect(shot.AttackerFaction).toBe(Names.Faction.Military)
				expect(shot.Attacker).toBeNil()
				expect(shot.OwnerKey).toBe("AntiAir:Solo/AA1")
				expect(shot.WeaponId).toBe(WEAPON.Id)
				expect(shot.Kind).toBe(WEAPON.Kind)
				expect(shot.TargetFactions).toEqual({ Names.Faction.Monster })
				expect(shot.Gravity).toBe(WEAPON.Gravity)
				expect(shot.Lifetime).toBe(WEAPON.Lifetime)
				expect(shot.MaxRange).toBe(WEAPON.MaxRange)
				expect(shot.Explosion).toEqual(WEAPON.Explosion)
				expect(#shot.IgnoreInstances).toBe(1)
				expect(shot.IgnoreInstances[1]).toBe(world.AntiAir.getTurrets()[1].Model)
				expect(length(shot.Velocity)).toBeNear(WEAPON.Speed, 1e-6)
				expect(length(shot.Origin - Vector3.new(0, PIVOT_Y, 0))).toBeNear(WEAPON.MuzzleLength, 1e-6)
				-- 포신 앞 끝에서 나가고(원점 = 회전 중심 + 방향 × MuzzleLength) 괴수(동쪽) 쪽을 향한다
				expect(shot.Velocity.X).toBeGreaterThan(0)
				expect(math.abs(shot.Velocity.Z)).toBeLessThan(1e-6)
				local counters = world.AntiAir.getCounters()
				expect(counters.Shots).toBe(1)
				expect(counters.Targeted).toBe(1)
				expect(world.AntiAir.getTurrets()[1].LastShotAt).toBe(world.serverTime)
			end
		)

		t.test("선행 조준: 움직이는 괴수는 현재 위치보다 앞을 겨눈다", function()
			local still = newWorld()
			monsterAt(still, 300, nil, 0)
			still.stepAntiAir()
			local walker = newWorld()
			monsterAt(walker, 300, nil, 0, { Velocity = Vector3.new(0, 0, 40) }) -- 남쪽(+Z)으로 이동
			walker.stepAntiAir()
			expect(math.abs(still.shots()[1].Velocity.Z)).toBeLessThan(1e-6)
			expect(walker.shots()[1].Velocity.Z).toBeGreaterThan(1) -- 앞(이동 방향)을 겨눈다
		end)

		t.test("사거리 경계: 거리 500 은 쏘고 500.5 는 안 쏜다(회전 중심에서 3D 거리)", function()
			for _, case in { { TARGETING.Range, true }, { TARGETING.Range + 0.5, false } } do
				local world = newWorld()
				monsterAt(world, case[1])
				world.stepAntiAir()
				expect(#world.shots()).toBe(if case[2] then 1 else 0)
				expect(world.AntiAir.getCounters().Targeted).toBe(if case[2] then 1 else 0)
			end
		end)

		t.test("MinRange 경계: 거리 20 은 쏘고 19.5 는 안 쏜다", function()
			for _, case in { { TARGETING.MinRange, true }, { TARGETING.MinRange - 0.5, false } } do
				local world = newWorld()
				monsterAt(world, case[1])
				world.stepAntiAir()
				expect(#world.shots()).toBe(if case[2] then 1 else 0)
			end
		end)

		t.test("가장 가까운 괴수를 겨눈다(먼 괴수는 동쪽, 가까운 괴수는 북쪽)", function()
			local world = newWorld()
			monsterAt(world, 300, nil, 0) -- 거리 300(동)
			monsterAt(world, 0, nil, -120) -- 거리 120(북)
			world.stepAntiAir()
			local shot = world.shots()[1]
			expect(shot.Velocity.Z).toBeLessThan(-1)
			expect(math.abs(shot.Velocity.X)).toBeLessThan(1e-6)
			expect(#world.shots()).toBe(1) -- 한 틱에 한 발(표적 하나)
		end)

		t.test("죽은 괴수는 표적이 아니다", function()
			local world = newWorld()
			local _, humanoid = monsterAt(world, 200)
			humanoid.Health = 0
			world.stepAntiAir(4)
			expect(#world.shots()).toBe(0)
		end)

		t.test("닿을 수 없는 표적은 쏘지 않는다(포탄 속도·중력으로 못 가는 거리)", function()
			local world = newWorld({
				config = {
					AntiAir = function(section)
						section.Weapon.Speed = 100 -- 같은 높이 최대 도달 거리 = 속도² / 중력 = 250
					end,
				},
			})
			monsterAt(world, 300) -- 사거리(500) 안이지만 250 을 넘어 닿지 않는다
			world.stepAntiAir(4)
			expect(#world.shots()).toBe(0)
			expect(world.AntiAir.getCounters().Targeted).toBeGreaterThan(0) -- 표적으로는 잡았다
			local closeWorld = newWorld({
				config = {
					AntiAir = function(section)
						section.Weapon.Speed = 100
					end,
				},
			})
			monsterAt(closeWorld, 200) -- 닿는 거리면 쏜다
			closeWorld.stepAntiAir()
			expect(#closeWorld.shots()).toBe(1)
		end)
	end)

	t.describe("발사 주기와 포탄 상한", function()
		t.test(
			"FireInterval(2.5초)마다 한 발: 10틱째는 대기, 11틱째(정확히 2.5초)에 다시 쏜다",
			function()
				local world = newWorld()
				monsterAt(world, 480) -- 멀리: 포탄이 오래 난다
				world.stepAntiAir()
				expect(#world.shots()).toBe(1)
				world.stepAntiAir(9)
				expect(#world.shots()).toBe(1)
				world.stepAntiAir()
				expect(#world.shots()).toBe(2)
				expect(world.shots()[2].Time - world.shots()[1].Time).toBeNear(WEAPON.FireInterval, 1e-9)
			end
		)

		t.test(
			"포탑당 동시 포탄 상한(TurretCap): 막힌 틱은 CapBlocked 로 세고 발사 시각은 그대로",
			function()
				local world = newWorld({
					config = {
						AntiAir = function(section)
							section.Weapon.FireInterval = 0.25 -- 틱마다 쏘려고 한다
						end,
					},
				})
				monsterAt(world, 480)
				world.stepAntiAir(8)
				local counters = world.AntiAir.getCounters()
				expect(counters.Shots).toBe(WEAPON.MaxLivePerTurret)
				expect(#world.shots()).toBe(WEAPON.MaxLivePerTurret) -- 상한에 걸린 틱은 spawn 을 부르지도 않는다
				expect(counters.CapBlocked).toBeGreaterThan(0)
				expect(world.Projectile.getLiveCount("AntiAir:Solo/AA1")).toBe(WEAPON.MaxLivePerTurret)
				local last = world.shots()[WEAPON.MaxLivePerTurret].Time
				expect(world.AntiAir.getTurrets()[1].LastShotAt).toBe(last)
			end
		)

		t.test("전체 동시 포탄 상한(TotalCap): MaxLiveTotal 개까지만", function()
			local world = newWorld({
				config = {
					AntiAir = function(section)
						section.Weapon.FireInterval = 0.25
						section.Weapon.MaxLiveTotal = 2
					end,
				},
			})
			monsterAt(world, 480)
			world.stepAntiAir(8)
			expect(world.AntiAir.getCounters().Shots).toBe(2)
			expect(world.AntiAir.getCounters().CapBlocked).toBeGreaterThan(0)
		end)

		t.test("포탄이 사라지면(폭발) 상한이 풀려 다시 쏜다", function()
			local world = newWorld({
				config = {
					AntiAir = function(section)
						section.Weapon.FireInterval = 0.25
						section.Weapon.MaxLivePerTurret = 1
					end,
				},
			})
			monsterAt(world, 100) -- 가까워서 포탄이 금방 맞는다
			world.stepAntiAir(1)
			expect(world.AntiAir.getCounters().Shots).toBe(1)
			world.stepAntiAir(20)
			expect(world.AntiAir.getCounters().Shots).toBeGreaterThan(1)
		end)

		t.test("spawn 이 거절하면 ShotRejected 로 세고 발사 시각은 그대로", function()
			local world = newWorld()
			monsterAt(world, 200)
			local inner = world.Projectile.spawn
			world.Projectile.spawn = function()
				return nil, "OwnerCap"
			end
			world.stepAntiAir(2)
			local counters = world.AntiAir.getCounters()
			expect(counters.Shots).toBe(0)
			expect(counters.ShotRejected.OwnerCap).toBe(2)
			expect(world.AntiAir.getTurrets()[1].LastShotAt).toBeNil()
			world.Projectile.spawn = inner
			world.stepAntiAir()
			expect(world.AntiAir.getCounters().Shots).toBe(1)
		end)
	end)

	t.describe("가시선: 벽이 가리면 쏘지 않는다", function()
		local function wallBetween(world)
			return world.addPart(Vector3.new(100, PIVOT_Y, 0), Vector3.new(4, 60, 60), "Wall")
		end

		t.test(
			"벽 파트가 포신 끝과 표적 사이를 막으면 안 쏘고(LosBlocked), 벽이 없어지면 쏜다",
			function()
				local world = newWorld()
				monsterAt(world, 200)
				local wall = wallBetween(world)
				world.stepAntiAir(2)
				expect(#world.shots()).toBe(0)
				local counters = world.AntiAir.getCounters()
				expect(counters.LosChecks).toBe(2)
				expect(counters.LosBlocked).toBe(2)
				expect(counters.Targeted).toBe(0)
				wall:Destroy()
				world.stepAntiAir()
				expect(#world.shots()).toBe(1)
			end
		)

		t.test("가시선 Raycast 는 포탑 Model 과 그 표적 괴수를 제외한다", function()
			local world = newWorld()
			local monster = monsterAt(world, 200)
			world.stepAntiAir()
			expect(#world.shots()).toBe(1)
			local segment = world.raycastSegments()[1]
			expect(table.find(segment.Filter, world.AntiAir.getTurrets()[1].Model)).never.toBeNil()
			expect(table.find(segment.Filter, monster)).never.toBeNil()
			expect(segment.IgnoreWater).toBe(world.Config.Projectile.Collision.IgnoreWater)
			-- 포구(회전 중심에서 MuzzleLength)에서 표적 위치까지
			expect(segment.From.X).toBeNear(WEAPON.MuzzleLength, 1e-6)
			expect(segment.To.X).toBeNear(200, 1e-6)
		end)

		t.test("RequireLineOfSight = false 면 벽 너머도 쏜다(Raycast 도 안 한다)", function()
			local world = newWorld({
				config = {
					AntiAir = function(section)
						section.Targeting.RequireLineOfSight = false
					end,
				},
			})
			monsterAt(world, 200)
			wallBetween(world)
			world.stepAntiAir()
			expect(#world.shots()).toBe(1)
			expect(world.AntiAir.getCounters().LosChecks).toBe(0)
		end)

		t.test(
			"가시선 검사는 한 틱에 MaxLosChecks 개까지(가까운 순): 가려진 표적 뒤의 보이는 표적은 못 본다",
			function()
				local config = {
					AntiAir = function(section)
						section.Targeting.MaxLosChecks = 1
					end,
				}
				local world = newWorld({ config = config })
				monsterAt(world, 200, nil, 0) -- 가까운 표적: 벽 뒤
				monsterAt(world, 0, nil, -300) -- 먼 표적: 북쪽 트인 곳
				wallBetween(world)
				world.stepAntiAir()
				expect(#world.shots()).toBe(0)
				expect(world.AntiAir.getCounters().LosChecks).toBe(1)
				-- 한도가 2 이면 둘째(트인 표적)까지 본다
				local wide = newWorld({
					config = {
						AntiAir = function(section)
							section.Targeting.MaxLosChecks = 2
						end,
					},
				})
				monsterAt(wide, 200, nil, 0)
				monsterAt(wide, 0, nil, -300)
				wallBetween(wide)
				wide.stepAntiAir()
				expect(#wide.shots()).toBe(1)
				expect(wide.shots()[1].Velocity.Z).toBeLessThan(0)
			end
		)

		-- 인간·차량은 포탄이 통과하므로(D-211) 가시선도 가리지 않는다. 세계 파트만 가림막이다.
		t.test("포구와 괴수 사이의 군인·민간인은 가림막이 아니다(쏘고 LosBlocked 0)", function()
			local world = newWorld()
			monsterAt(world, 200)
			world.addTarget({ Kind = "Character", Faction = "Military", Position = Vector3.new(100, PIVOT_Y, 0) })
			world.addTarget({ Kind = "Character", Faction = "Civilian", Position = Vector3.new(60, PIVOT_Y, 0) })
			world.stepAntiAir()
			expect(#world.shots()).toBe(1)
			local counters = world.AntiAir.getCounters()
			expect(counters.LosBlocked).toBe(0)
			expect(counters.Targeted).toBe(1)
			-- 맞은 사람을 제외 목록에 넣고 다시 쐈다(첫 쏘기 + 사람 수만큼)
			expect(#world.raycastSegments()).toBeGreaterThan(1)
		end)

		t.test("포구와 괴수 사이의 차량도 가림막이 아니다", function()
			local world = newWorld()
			monsterAt(world, 200)
			world.addTarget({ Kind = "Vehicle", VehicleId = "Mil_Tank_T1", Position = Vector3.new(100, PIVOT_Y, 0) })
			world.stepAntiAir()
			expect(#world.shots()).toBe(1)
			expect(world.AntiAir.getCounters().LosBlocked).toBe(0)
		end)

		t.test("사람이 서 있어도 그 뒤 벽은 여전히 가림막이다", function()
			local world = newWorld()
			monsterAt(world, 200)
			world.addTarget({ Kind = "Character", Faction = "Military", Position = Vector3.new(60, PIVOT_Y, 0) })
			wallBetween(world)
			world.stepAntiAir()
			expect(#world.shots()).toBe(0)
			expect(world.AntiAir.getCounters().LosBlocked).toBe(1)
		end)

		t.test(
			"통과 횟수는 Projectile.Collision.MaxPassThrough 까지: 그보다 많이 줄 서면 가려진 것으로 본다",
			function()
				local world = newWorld()
				monsterAt(world, 200)
				local limit = world.Config.Projectile.Collision.MaxPassThrough
				for index = 1, limit + 1 do
					world.addTarget({
						Kind = "Character",
						Faction = "Military",
						Position = Vector3.new(20 + index * 20, PIVOT_Y, 0),
					})
				end
				world.stepAntiAir()
				expect(#world.shots()).toBe(0)
				expect(world.AntiAir.getCounters().LosBlocked).toBe(1)
			end
		)
	end)

	t.describe("인간·차량·더미는 표적이 아니다", function()
		t.test(
			"사거리 안의 군인·민간인·군 차량·민간 차량·더미·진영 없는 사람만 있으면 쏘지 않는다",
			function()
				local world = newWorld()
				world.addTarget({ Kind = "Character", Faction = "Military", Position = Vector3.new(100, PIVOT_Y, 0) })
				world.addTarget({ Kind = "Character", Faction = "Civilian", Position = Vector3.new(120, PIVOT_Y, 30) })
				world.addTarget({ Kind = "Vehicle", VehicleId = "Mil_Tank_T1", Position = Vector3.new(0, PIVOT_Y, 100) })
				world.addTarget({
					Kind = "Vehicle",
					VehicleId = "Civ_Vehicle_1",
					Position = Vector3.new(0, PIVOT_Y, 140),
				})
				world.addTarget({ Kind = "Dummy", Position = Vector3.new(-100, PIVOT_Y, 0) })
				world.addHuman(world.addPlayer("Nobody"), { position = Vector3.new(0, PIVOT_Y, -100) }) -- 진영 미선택
				world.stepAntiAir(6)
				expect(#world.shots()).toBe(0)
				local counters = world.AntiAir.getCounters()
				expect(counters.Targeted).toBe(0)
				expect(counters.Shots).toBe(0)
			end
		)

		t.test(
			"Tag.Monster 가 붙었지만 MonsterService 가 괴수로 인정하지 않는 Model 은 표적이 아니다",
			function()
				local world = newWorld()
				local fake = world.fakes.MonsterService
				local impostor = world.addTarget({
					Kind = "Character",
					Faction = "Civilian",
					Position = Vector3.new(100, PIVOT_Y, 0),
				})
				world.CollectionService:AddTag(impostor.Model, Names.Tag.Monster)
				fake.isMonster = function()
					return false
				end
				world.stepAntiAir(4)
				expect(#world.shots()).toBe(0)
				fake.isMonster = function(model)
					return model == impostor.Model
				end
				world.stepAntiAir()
				expect(#world.shots()).toBe(1) -- 인정하면 쏜다(검사가 그 한 곳에 있다는 증거)
			end
		)

		t.test(
			"괴수와 인간이 같이 있으면 괴수만 겨눈다(더 가까운 인간은 건너뛴다)",
			function()
				local world = newWorld()
				world.addTarget({ Kind = "Character", Faction = "Military", Position = Vector3.new(0, PIVOT_Y, 50) }) -- 가까운 군인(남)
				monsterAt(world, 250, nil, 0) -- 먼 괴수(동)
				world.stepAntiAir()
				local shot = world.shots()[1]
				expect(shot.Velocity.X).toBeGreaterThan(1)
				expect(math.abs(shot.Velocity.Z)).toBeLessThan(1e-6)
			end
		)
	end)

	t.describe("포신 갱신(포탑 Barrel 파트 CFrame)", function()
		local function barrelOf(world)
			return world.AntiAir.getTurrets()[1].Model:FindFirstChild("Barrel", true)
		end

		t.test(
			"발사 때 포신이 조준 방향으로 돈다: 앞이 발사 방향·중심 = 회전 중심 + 방향 × 3",
			function()
				local world = newWorld()
				monsterAt(world, 200, nil, 0)
				local before = barrelOf(world).CFrame
				world.stepAntiAir()
				local shot = world.shots()[1]
				local direction = shot.Velocity / length(shot.Velocity)
				local barrel = barrelOf(world)
				expect(barrel.CFrame == before).toBe(false)
				near(barrel.CFrame.LookVector, direction.X, direction.Y, direction.Z, 1e-6)
				local pivot = Vector3.new(0, PIVOT_Y, 0)
				local expectedCenter = pivot + direction * (WEAPON.MuzzleLength - BARREL_LENGTH / 2) -- 포신 중심 = 포구 끝에서 포신 길이의 절반 뒤
				near(barrel.CFrame.Position, expectedCenter.X, expectedCenter.Y, expectedCenter.Z, 1e-6)
			end
		)

		t.test(
			"각도 변화가 AngleEpsilon 미만이면 다시 쓰지 않고, 그 이상이면 쓴다(쿨다운 중에도)",
			function()
				local world = newWorld()
				local monster = monsterAt(world, 300, nil, 0)
				world.stepAntiAir() -- 발사(강제 쓰기)
				local written = barrelOf(world).CFrame
				-- 약 1°(sin 1° × 300 ≈ 5.2): 임계값 3° 미만 → 그대로
				monster.PrimaryPart.CFrame = MapWorld.CFrame.new(300, PIVOT_Y, 5.2)
				world.stepAntiAir()
				expect(barrelOf(world).CFrame == written).toBe(true)
				-- 약 10°(300 × tan 10° ≈ 52.9): 임계값 이상 → 갱신
				monster.PrimaryPart.CFrame = MapWorld.CFrame.new(300, PIVOT_Y, 52.9)
				world.stepAntiAir()
				expect(barrelOf(world).CFrame == written).toBe(false)
				local counters = world.AntiAir.getCounters()
				expect(counters.Shots).toBe(1) -- 쿨다운 중이라 쏘지는 않았다
			end
		)

		t.test("표적이 없으면 포신은 그대로", function()
			local world = newWorld()
			local before = barrelOf(world).CFrame
			world.stepAntiAir(4)
			expect(barrelOf(world).CFrame == before).toBe(true)
		end)
	end)

	t.describe("Debug.AntiAir.Disabled", function()
		t.test(
			"켜면 모든 포탑이 쏘지 않고 DisabledTicks 가 센다(표적 선택 전에 건너뛴다)",
			function()
				local world = newWorld({
					config = {
						Debug = function(section)
							section.AntiAir.Disabled = true
						end,
					},
					bases = BaseWorld.defaultBases(),
				})
				monsterAt(world, 200, nil, 0)
				world.stepAntiAir(3)
				expect(#world.shots()).toBe(0)
				local counters = world.AntiAir.getCounters()
				expect(counters.DisabledTicks).toBe(14 * 3)
				expect(counters.Targeted).toBe(0)
				expect(counters.LosChecks).toBe(0)
				for _, turret in world.AntiAir.getTurrets() do
					expect(turret.Enabled).toBe(false)
				end
			end
		)
	end)

	t.describe("연결", function()
		t.test("BaseService 가 없어도(상태 모름) 쏜다", function()
			local world = newWorld({
				services = {
					"FactionService",
					"RelationService",
					"CombatService",
					"VehicleService",
					"ProjectileService",
					"AntiAirService",
				},
			})
			monsterAt(world, 200)
			world.stepAntiAir()
			expect(#world.shots()).toBe(1)
		end)

		t.test("Init 을 다시 불러도 Heartbeat 가 겹치지 않는다(틱 한 번에 한 발)", function()
			local world = newWorld()
			world.AntiAir.Init(world.ctx)
			world.AntiAir.Init(world.ctx)
			monsterAt(world, 200)
			local before = world.AntiAir.getCounters().Ticks
			world.stepAntiAir(2)
			expect(world.AntiAir.getCounters().Ticks - before).toBe(2)
			expect(#world.shots()).toBe(1)
		end)

		t.test("틱은 TickInterval 마다: 짧은 Heartbeat 는 모아서 한 번", function()
			local world = newWorld()
			local before = world.AntiAir.getCounters().Ticks
			world.step(AntiAirCfg.TickInterval / 5, AntiAirCfg.TickInterval / 5)
			expect(world.AntiAir.getCounters().Ticks).toBe(before)
			world.step(AntiAirCfg.TickInterval, AntiAirCfg.TickInterval / 5)
			expect(world.AntiAir.getCounters().Ticks - before).toBe(1)
		end)
	end)
	t.describe("Debug.AntiAir.VerboseLog", function()
		t.test(
			"켜면 포탑 생성·발사·거절을 로그로 남기고(오류 없이), 꺼져 있으면 아무것도 남기지 않는다",
			function()
				for _, on in { true, false } do
					local world = newWorld({
						config = {
							Debug = function(section)
								section.AntiAir.VerboseLog = on
							end,
						},
					})
					local Log = world.load("Shared/Util/Log")
					Log.setLevel("Debug")
					local lines = {}
					Log.setSink(function(_, message)
						table.insert(lines, message)
					end)
					world.regenerateMap() -- 포탑 생성 로그
					monsterAt(world, 200)
					world.stepAntiAir() -- 발사 로그
					local inner = world.Projectile.spawn
					world.Projectile.spawn = function()
						return nil, "OwnerCap"
					end
					world.stepAntiAir(10) -- 거절 로그
					world.Projectile.spawn = inner
					local joined = table.concat(lines, "\n")
					expect(string.find(joined, "[AntiAir]", 1, true) ~= nil).toBe(on)
					if on then
						for _, word in { "포탑 1 대 생성", "발사 →", "발사 거절" } do
							expect(string.find(joined, word, 1, true)).never.toBeNil()
						end
					end
				end
			end
		)
	end)
end
