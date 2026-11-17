--!nonstrict
-- MonsterService 스폰 시뮬레이션 스펙. 계약: docs/stages/stage-5a.md §3.6(스폰 공급자·CharacterSpawned·applyStats), 결정 D-103·D-110.
-- 사양: "괴수 6종 = 생물형/비생물형 × 육지/바다/항공" / "능력치 = 계열 기본값 × 서식지 배율(Config)" → 스폰 위치는 서식지별 표면의 점이고(바다형은 바다, 육지·항공형은 육지),
--   스폰하면 능력치가 몸에 적용된다(MaxHealth = Health, 속도, Attribute). 3b MapService 가 Finish 에서 모든 진영 공급자를 덮어쓰므로 Ready 뒤에 다시 등록해야 한다.
-- 실제 MonsterService·MonsterBody·FactionService·CombatService 소스를 ServiceWorld 의 가짜 세계에서 돌린다(D-020).
return function(t)
	local ServiceWorld = require("../../support/ServiceWorld")
	local MapWorld = require("../../support/MapWorld")
	local MonsterWorld = require("../../support/MonsterWorld")
	local Vector3, CFrame = MapWorld.Vector3, MapWorld.CFrame
	local expect = t.expect

	local FAKES = { "SpawnService", "ShopService", "MapService", "PointsService" }
	local MONSTERS = { "Bio_Land_T1", "Bio_Sea_T1", "Bio_Air_T1", "NonBio_Land_T1", "NonBio_Sea_T1", "NonBio_Air_T1" }

	local function newWorld(opts)
		opts = opts or {}
		local world = ServiceWorld.new({
			services = { "FactionService", "RelationService", "CombatService", "MonsterService" },
			monster = { fakes = opts.fakes or FAKES, spawnPoints = opts.spawnPoints or "default" },
			config = opts.config,
		})
		expect(world.init()).toBeNil()
		world.start()
		world.Monster = world.Services.MonsterService
		world.spawnFake = world.fakes.SpawnService
		world.mapFake = world.fakes.MapService
		return world
	end

	local function newMonsterPlayer(world, name, monsterId)
		local player = world.addPlayer(name)
		expect(world.select(player, "Monster")).toBe(true)
		if monsterId ~= nil then
			world.fakes.ShopService.setUnlocked(player, monsterId)
			expect(world.Monster.setSelection(player, monsterId)).toBe(true)
		end
		return player
	end

	-- 진짜 공급자(스폰 위치 → 캐릭터)로 괴수 몸을 만들어 가짜 SpawnService 에 스폰됐다고 알린다. position 을 주면 거기에 둔다
	local function spawnReal(world, player, position)
		local fake = world.spawnFake
		local cframe = fake.provider("Spawn", "Monster")(player)
		local model = fake.provider("Character", "Monster")(player)
		expect(model).never.toBeNil()
		model.Name = player.Name
		model:PivotTo(if position ~= nil then CFrame.new(position) else cframe)
		model.Parent = world.workspace
		player.Character = model
		model:SetAttribute("Faction", "Monster")
		local humanoid = model:FindFirstChildOfClass("Humanoid")
		humanoid.Died:Connect(function()
			fake.died(player, model, "Monster")
		end)
		fake.spawned(player, model, "Monster")
		world.flush()
		return model, humanoid
	end

	-- 기대 능력치(순수 모듈로 계산): env = "Water" | "Land" | "Neutral"
	local function expectedStats(world, monsterId, env, levels)
		local MonsterStats = world.load("Shared/Logic/MonsterStats")
		local Habitat = world.load("Shared/Logic/Habitat")
		local item = world.load("Shared/UnlockCatalog").Items[monsterId]
		local config = world.Config.Monster
		local stats = MonsterStats.compute({ Config = config, Upgrades = world.Config.Shop.Upgrades }, {
			Family = item.Family,
			Habitat = item.Habitat,
			Tier = item.Tier,
			Levels = levels,
			EnvMultiplier = Habitat.environmentMultiplier(config, item.Habitat, env),
		})
		return stats
	end

	-- 몸을 한 번 재서 구한 스폰 높이(루트가 몸 중심이면 몸 높이 / 2 + HipClearance + SpawnClearance)
	local function spawnLift(world, monsterId)
		local body = world.Config.Monster.Body
		local size = world.load("Shared/Assets/Monsters")[monsterId].Size
		return size[2] / 2 + body.HipClearance + body.SpawnClearance
	end

	t.describe("스폰 위치 공급자(서식지별 표면 점)", function()
		t.test("Init·Start 가 괴수 공급자를 등록한다(스폰·캐릭터 둘 다)", function()
			local world = newWorld()
			expect(world.spawnFake.provider("Spawn", "Monster")).toBeType("function")
			expect(world.spawnFake.provider("Character", "Monster")).toBeType("function")
			expect(world.spawnFake.provider("Spawn", "Military")).toBeNil() -- 다른 진영 것은 건드리지 않는다
		end)

		-- { 괴수, 점 표면 }: 바다형은 바다 점, 육지·항공형은 육지 점
		local SURFACES = {
			{ "Bio_Land_T1", "Land" },
			{ "NonBio_Land_T1", "Land" },
			{ "Bio_Sea_T1", "Sea" },
			{ "NonBio_Sea_T1", "Sea" },
			{ "Bio_Air_T1", "Land" }, -- 항공형은 5a 에서 육지 점(비행은 5b)
			{ "NonBio_Air_T1", "Land" },
		}
		for _, case in SURFACES do
			t.test(
				case[1]
					.. " 은 "
					.. case[2]
					.. " 표면의 점에, 표면 높이 + 몸이 서는 높이에 스폰한다",
				function()
					local world = newWorld()
					local player = newMonsterPlayer(world, "A", case[1])
					local cframe = world.spawnFake.provider("Spawn", "Monster")(player)
					local plan = world.mapFake.getPlan()
					local onSurface = false
					for _, point in plan.Spawn.Monster do
						if
							point.Surface == case[2]
							and cframe.Position.X == point.x
							and cframe.Position.Z == point.z
						then
							onSurface = true
						end
					end
					expect(onSurface).toBe(true)
					local baseY = if case[2] == "Sea" then plan.WaterY else plan.GroundY
					expect(cframe.Position.Y).toBeNear(baseY + spawnLift(world, case[1]), 1e-6)
				end
			)
		end

		t.test("점의 Yaw 만큼 회전해서 스폰한다", function()
			local world = newWorld({ spawnPoints = {} })
			world.mapFake.setMonsterSpawns({ MonsterWorld.spawnPoint("K:1", 10, 20, 90, "Land") })
			local player = newMonsterPlayer(world, "A")
			local cframe = world.spawnFake.provider("Spawn", "Monster")(player)
			local look = cframe.LookVector
			local expected = CFrame.Angles(0, math.rad(90), 0).LookVector
			expect(look.X).toBeNear(expected.X, 1e-9)
			expect(look.Z).toBeNear(expected.Z, 1e-9)
			expect(cframe.Position.X).toBe(10)
			expect(cframe.Position.Z).toBe(20)
		end)

		t.test(
			"같은 표면 점이 없으면 다른 표면 점으로 대체하고, 그 점의 높이를 쓴다",
			function()
				local world = newWorld()
				world.mapFake.setMonsterSpawns({ MonsterWorld.spawnPoint("K:1", 50, 60, 0, "Sea") })
				local player = newMonsterPlayer(world, "A", "Bio_Land_T1")
				local cframe = world.spawnFake.provider("Spawn", "Monster")(player)
				expect(cframe.Position.X).toBe(50)
				local plan = world.mapFake.getPlan()
				expect(cframe.Position.Y).toBeNear(plan.WaterY + spawnLift(world, "Bio_Land_T1"), 1e-6) -- 바다 점이므로 수면 기준
			end
		)

		t.test("점이 하나도 없으면 MapService.pickSpawn 의 위치를 쓴다", function()
			local world = newWorld()
			world.mapFake.setMonsterSpawns({})
			world.mapFake.setPickSpawn(function()
				return { x = 7, y = 99, z = 8, Yaw = 0, Surface = "Land" }
			end)
			local player = newMonsterPlayer(world, "A")
			local cframe = world.spawnFake.provider("Spawn", "Monster")(player)
			expect(world.mapFake.pickSpawnCalls).toEqual({ "Monster" })
			expect(cframe.Position.X).toBe(7)
			expect(cframe.Position.Z).toBe(8)
			expect(cframe.Position.Y).toBeNear(world.mapFake.getPlan().GroundY + spawnLift(world, "Bio_Land_T1"), 1e-6) -- 높이는 점이 아니라 몸 기준
		end)

		t.test(
			"플랜이 있으면 절대 nil/NaN 이 아니다: 값이 유한하지 않은 점은 건너뛰고, 점이 전혀 못 쓰이면 폴백 위치(Config.MapBuild.Spawn.FallbackPosition — 새 맵의 (0, 0) 은 내해라 원점이 아니다)",
			function()
				local world = newWorld()
				world.mapFake.setMonsterSpawns({
					MonsterWorld.spawnPoint("K:bad", 0 / 0, 5, 0, "Land"),
					MonsterWorld.spawnPoint("K:inf", 5, math.huge, 0, "Land"),
					MonsterWorld.spawnPoint("K:ok", 31, 32, 0, "Land"),
				})
				local player = newMonsterPlayer(world, "A")
				local cframe = world.spawnFake.provider("Spawn", "Monster")(player)
				expect(cframe.Position.X).toBe(31)
				world.mapFake.setMonsterSpawns({ MonsterWorld.spawnPoint("K:bad", 0 / 0, 5, 0, "Land") })
				world.mapFake.setPickSpawn(function()
					return nil -- 3b 가 약속을 깬 경우의 방어
				end)
				cframe = world.spawnFake.provider("Spawn", "Monster")(player)
				expect(cframe).never.toBeNil()
				expect(MonsterWorld.isFinite(cframe.Position.X)).toBe(true)
				expect(MonsterWorld.isFinite(cframe.Position.Y)).toBe(true)
				expect(MonsterWorld.isFinite(cframe.Position.Z)).toBe(true)
				expect(world.warned("폴백 위치")).toBe(true)
				local fallback = world.Config.MapBuild.Spawn.FallbackPosition
				expect(cframe.Position.X).toBe(fallback.X)
				expect(cframe.Position.Z).toBe(fallback.Z)
			end
		)

		-- D-377 2단계(높이 지형): 육지·항공형 점의 높이 = 그 점의 지면 높이 + 몸이 서는 높이. 산 가장자리·고지대 점이 땅에 묻히지 않는다.
		t.describe("높이 지형", function()
			-- 서쪽으로 갈수록 높아지는 비탈(x = -1000 → GroundY 위 100). 바다 점은 지형과 무관하게 수면이다.
			local function relief(x, _z)
				return math.max(0, -x) / 10
			end

			t.test(
				"육지 점은 그 점의 지면 높이 + 몸이 서는 높이에 스폰한다(평지 GroundY 가 아니다)",
				function()
					local world = newWorld({ spawnPoints = {} })
					world.mapFake.setTerrainRelief(relief)
					world.mapFake.setMonsterSpawns({ MonsterWorld.spawnPoint("K:1", -1000, 40, 90, "Land") })
					local player = newMonsterPlayer(world, "A", "Bio_Land_T1")
					local cframe = world.spawnFake.provider("Spawn", "Monster")(player)
					local plan = world.mapFake.getPlan()
					expect(cframe.Position.Y).toBeNear(plan.GroundY + 100 + spawnLift(world, "Bio_Land_T1"), 1e-6)
					expect(cframe.Position.Y > plan.GroundY + spawnLift(world, "Bio_Land_T1") + 50).toBe(true)
				end
			)

			t.test("항공형도 이륙 전 스폰은 그 점의 지면 높이를 쓴다", function()
				local world = newWorld({ spawnPoints = {} })
				world.mapFake.setTerrainRelief(relief)
				world.mapFake.setMonsterSpawns({ MonsterWorld.spawnPoint("K:1", -2000, 40, 0, "Land") })
				local player = newMonsterPlayer(world, "A", "Bio_Air_T1")
				local cframe = world.spawnFake.provider("Spawn", "Monster")(player)
				expect(cframe.Position.Y).toBeNear(
					world.mapFake.getPlan().GroundY + 200 + spawnLift(world, "Bio_Air_T1"),
					1e-6
				)
			end)

			t.test("바다 점은 지형과 무관하게 수면 기준이다", function()
				local world = newWorld({ spawnPoints = {} })
				world.mapFake.setTerrainRelief(relief)
				world.mapFake.setMonsterSpawns({ MonsterWorld.spawnPoint("K:1", -1000, 40, 0, "Sea") })
				local player = newMonsterPlayer(world, "A", "Bio_Sea_T1")
				local cframe = world.spawnFake.provider("Spawn", "Monster")(player)
				expect(cframe.Position.Y).toBeNear(
					world.mapFake.getPlan().WaterY + spawnLift(world, "Bio_Sea_T1"),
					1e-6
				)
			end)

			t.test(
				"점이 없어 MapService.pickSpawn 의 위치를 쓸 때도 그 위치의 지면 높이를 쓴다",
				function()
					local world = newWorld({ spawnPoints = {} })
					world.mapFake.setTerrainRelief(relief)
					world.mapFake.setMonsterSpawns({})
					world.mapFake.setPickSpawn(function()
						return { x = -500, y = 99, z = 8, Yaw = 0, Surface = "Land" }
					end)
					local player = newMonsterPlayer(world, "A", "Bio_Land_T1")
					local cframe = world.spawnFake.provider("Spawn", "Monster")(player)
					expect(cframe.Position.Y).toBeNear(
						world.mapFake.getPlan().GroundY + 50 + spawnLift(world, "Bio_Land_T1"),
						1e-6
					)
				end
			)

			t.test("폴백 위치에서도 그 위치의 지면 높이를 쓴다", function()
				local world = newWorld({ spawnPoints = {} })
				world.mapFake.setTerrainRelief(function()
					return 77
				end)
				world.mapFake.setMonsterSpawns({})
				world.mapFake.setPickSpawn(function()
					return nil
				end)
				local player = newMonsterPlayer(world, "A", "Bio_Land_T1")
				local cframe = world.spawnFake.provider("Spawn", "Monster")(player)
				expect(cframe.Position.Y).toBeNear(
					world.mapFake.getPlan().GroundY + 77 + spawnLift(world, "Bio_Land_T1"),
					1e-6
				)
			end)
		end)

		t.test("플랜이 없으면 nil(임시 패드가 남아 있다). 맵 서비스가 없어도 nil", function()
			local world = newWorld()
			local player = newMonsterPlayer(world, "A")
			world.mapFake.plan = nil
			expect(world.spawnFake.provider("Spawn", "Monster")(player)).toBeNil()
			local noMap = newWorld({ fakes = { "SpawnService", "ShopService", "PointsService" } })
			local other = newMonsterPlayer(noMap, "B")
			expect(noMap.spawnFake.provider("Spawn", "Monster")(other)).toBeNil()
			expect(noMap.spawnFake.provider("Character", "Monster")(other)).never.toBeNil() -- 캐릭터 공급자는 맵 없이도 만든다
		end)

		t.test(
			"맵이 준비되지 않았으면(플랜은 남아 있어도 생성 실패·진행 중) nil 이다: 괴수도 임시 패드를 쓴다(허공 스폰 방지)",
			function()
				local world = newWorld()
				local player = newMonsterPlayer(world, "A", "Bio_Land_T1")
				-- MapService.failRun: 플랜은 지우지 않고 ready = false, failed = true, Ready(false) 발화 → 괴수 공급자가 다시 등록된다
				world.mapFake.ready = false
				world.mapFake.failed = true
				expect(world.mapFake.getPlan()).never.toBeNil()
				world.mapFake.Ready:Fire(false)
				local provider = world.spawnFake.provider("Spawn", "Monster")
				expect(provider).toBeType("function") -- 공급자는 남아 있다
				expect(provider(player)).toBeNil() -- 그러나 위치는 주지 않는다
				expect(world.mapFake.pickSpawnCalls).toEqual({})
				-- 캐릭터 공급자는 그대로 몸을 만든다(임시 패드에 스폰하는 몸)
				expect(world.spawnFake.provider("Character", "Monster")(player)).never.toBeNil()
				-- 맵이 (다시) 준비되면 계획 위치를 준다
				world.mapFake.ready = true
				world.mapFake.failed = false
				world.mapFake.Ready:Fire(true)
				local cframe = world.spawnFake.provider("Spawn", "Monster")(player)
				expect(cframe).never.toBeNil()
				expect(cframe.Position.Y).toBeNear(
					world.mapFake.getPlan().GroundY + spawnLift(world, "Bio_Land_T1"),
					1e-6
				)
			end
		)

		t.test(
			"맵이 준비되지 않아 nil 을 줘도 선택은 잠근다(캐릭터 공급자와 같은 괴수)",
			function()
				local world = newWorld()
				local player = newMonsterPlayer(world, "A", "Bio_Sea_T1")
				world.mapFake.ready = false
				expect(world.spawnFake.provider("Spawn", "Monster")(player)).toBeNil()
				expect(world.Monster.setSelection(player, "Bio_Air_T1")).toBe(true)
				local model = world.spawnFake.provider("Character", "Monster")(player)
				expect(model:GetAttribute("MonsterId")).toBe("Bio_Sea_T1")
			end
		)

		t.test(
			"맵이 준비됐으면 몸을 재지 못해도(에셋 오류) nil 이 아니라 기본 높이의 유한한 위치를 준다",
			function()
				local world = newWorld()
				local player = newMonsterPlayer(world, "A", "Bio_Land_T1")
				local body = world.load("Server/Monster/MonsterBody")
				local original = body.geometryOf
				body.geometryOf = function()
					return nil -- ModelFactory.create 가 오류를 낸 것처럼
				end
				local cframe = world.spawnFake.provider("Spawn", "Monster")(player)
				body.geometryOf = original
				expect(cframe).never.toBeNil()
				expect(MonsterWorld.isFinite(cframe.Position.X)).toBe(true)
				expect(MonsterWorld.isFinite(cframe.Position.Y)).toBe(true)
				expect(MonsterWorld.isFinite(cframe.Position.Z)).toBe(true)
				local config = world.Config.Monster.Body
				local lift = config.DefaultRootSize[2] / 2 + config.HipClearance + config.SpawnClearance
				expect(cframe.Position.Y).toBeNear(world.mapFake.getPlan().GroundY + lift, 1e-6)
			end
		)

		t.test(
			"선택 기록이 없는 플레이어(카탈로그 항목을 못 찾는 경우)도 맵이 준비됐으면 nil 이 아니다(기본 표면·높이)",
			function()
				local world = newWorld()
				local ghost = world.newInstance("Player", "Ghost")
				local cframe = world.spawnFake.provider("Spawn", "Monster")(ghost)
				expect(cframe).never.toBeNil()
				expect(MonsterWorld.isFinite(cframe.Position.Y)).toBe(true)
			end
		)

		t.test(
			"MapService.Ready 뒤에 괴수 공급자가 다시 등록된다(3b 가 덮어써도 괴수 공급자가 이긴다)",
			function()
				local world = newWorld()
				local player = newMonsterPlayer(world, "A")
				local mine = world.spawnFake.provider("Spawn", "Monster")
				-- 3b MapService 가 Finish 에서 모든 진영의 공급자를 (나중 등록으로) 덮어쓴다
				local function mapProvider()
					return CFrame.new(1, 2, 3)
				end
				world.spawnFake.registerSpawnProvider("Monster", mapProvider)
				world.spawnFake.registerCharacterProvider("Monster", function()
					return nil
				end)
				expect(world.spawnFake.provider("Spawn", "Monster") == mapProvider).toBe(true)
				world.mapFake.Ready:Fire(true) -- MapService.Ready
				local after = world.spawnFake.provider("Spawn", "Monster")
				expect(after == mapProvider).toBe(false)
				local cframe = after(player)
				expect(cframe.Position.X).toBeGreaterThan(100) -- 괴수 스폰 점(육지 200,200)
				expect(world.spawnFake.provider("Character", "Monster")(player)).never.toBeNil()
				expect(mine).never.toBeNil()
			end
		)

		t.test(
			"Start 에서 맵이 이미 준비돼 있으면 다시 등록한다(Init 이후 덮어쓴 경우)",
			function()
				local world = newWorld()
				local function stale()
					return CFrame.new(1, 2, 3)
				end
				world.spawnFake.registerSpawnProvider("Monster", stale)
				world.Monster.Start()
				expect(world.spawnFake.provider("Spawn", "Monster") == stale).toBe(false)
			end
		)
	end)

	t.describe("선택 잠금과 Debug.ForceMonsterId", function()
		t.test(
			"스폰 공급자가 선택을 잠근다: 두 공급자 사이에 선택이 바뀌어도 몸은 잠근 괴수다",
			function()
				local world = newWorld()
				local player = newMonsterPlayer(world, "A", "Bio_Sea_T1")
				world.spawnFake.provider("Spawn", "Monster")(player) -- 잠금
				expect(world.Monster.setSelection(player, "Bio_Air_T1")).toBe(true)
				local model = world.spawnFake.provider("Character", "Monster")(player)
				expect(model:GetAttribute("MonsterId")).toBe("Bio_Sea_T1")
				-- 스폰이 끝나면 잠금이 풀려 다음 스폰은 새 선택을 쓴다
				world.spawnFake.provider("Spawn", "Monster")(player)
				local nextModel = world.spawnFake.provider("Character", "Monster")(player)
				expect(nextModel:GetAttribute("MonsterId")).toBe("Bio_Air_T1")
			end
		)

		t.test("ForceMonsterId 가 있으면 선택·해금 검사를 무시하고 그 괴수로 나온다", function()
			local world = newWorld({
				config = {
					Debug = function(section)
						section.Monster.ForceMonsterId = "NonBio_Sea_T1"
					end,
				},
			})
			local player = newMonsterPlayer(world, "A") -- 선택은 기본(Bio_Land_T1), NonBio_Sea_T1 은 해금하지 않았다
			local cframe = world.spawnFake.provider("Spawn", "Monster")(player)
			local plan = world.mapFake.getPlan()
			expect(cframe.Position.Y).toBeNear(plan.WaterY + spawnLift(world, "NonBio_Sea_T1"), 1e-6)
			local model = world.spawnFake.provider("Character", "Monster")(player)
			expect(model:GetAttribute("MonsterId")).toBe("NonBio_Sea_T1")
		end)

		t.test("알 수 없는 ForceMonsterId 는 무시하고 경고한다", function()
			local world = newWorld({
				config = {
					Debug = function(section)
						section.Monster.ForceMonsterId = "NoSuchMonster"
					end,
				},
			})
			local player = newMonsterPlayer(world, "A")
			local model = world.spawnFake.provider("Character", "Monster")(player)
			expect(model:GetAttribute("MonsterId")).toBe("Bio_Land_T1")
			expect(world.warned("ForceMonsterId")).toBe(true)
		end)
	end)

	t.describe("캐릭터 공급자", function()
		t.test(
			"괴수 몸(부모 없는 Model)을 만든다: 업그레이드·서식지 반영 능력치가 몸 속성에 들어간다",
			function()
				local world = newWorld()
				local player = newMonsterPlayer(world, "A", "Bio_Sea_T1")
				world.fakes.ShopService.setUpgradeLevel(player, "Bio_Sea_T1", "MaxHealth", 4, true)
				local model = world.spawnFake.provider("Character", "Monster")(player)
				expect(model.Parent).toBeNil()
				local stats =
					expectedStats(world, "Bio_Sea_T1", "Water", { MaxHealth = 4, DetectionRange = 0, Regen = 0 })
				local humanoid = model:FindFirstChildOfClass("Humanoid")
				expect(humanoid.MaxHealth).toBeNear(stats.MaxHealth, 1e-6)
				expect(humanoid.Health).toBe(humanoid.MaxHealth)
				expect(humanoid.WalkSpeed).toBeNear(stats.WalkSpeed, 1e-6)
			end
		)

		t.test(
			"record 가 없거나 능력치를 못 만들면 nil + 경고(SpawnService 가 기본 휴머노이드로 대체)",
			function()
				local world = newWorld()
				local ghost = world.newInstance("Player", "Ghost") -- PlayerAdded 를 거치지 않았다
				expect(world.spawnFake.provider("Character", "Monster")(ghost)).toBeNil()
				local broken = newWorld({
					config = {
						Monster = function(section)
							section.Tier = {} -- Tier 표가 비어 UnknownTier
						end,
					},
				})
				local player = newMonsterPlayer(broken, "A")
				expect(broken.spawnFake.provider("Character", "Monster")(player)).toBeNil()
				expect(broken.warned("몸 공급 실패")).toBe(true)
			end
		)
	end)

	t.describe("CharacterSpawned 적용(MaxHealth = Health·속도·Attribute)", function()
		t.test(
			"스폰하면 능력치가 몸에 적용된다. 업그레이드 레벨도 스폰 때 반영된다(괴수마다 따로)",
			function()
				local world = newWorld()
				local player = newMonsterPlayer(world, "A", "Bio_Land_T1")
				world.fakes.ShopService.setUpgradeLevel(player, "Bio_Land_T1", "MaxHealth", 3, true)
				world.fakes.ShopService.setUpgradeLevel(player, "Bio_Land_T1", "DetectionRange", 2, true)
				world.fakes.ShopService.setUpgradeLevel(player, "Bio_Sea_T1", "MaxHealth", 10, true) -- 다른 괴수: 승계되지 않는다
				local seen = {}
				world.Monster.Spawned:Connect(function(who, id, character)
					table.insert(seen, { who, id, character, character:FindFirstChildOfClass("Humanoid").MaxHealth })
				end)
				local model, humanoid = spawnReal(world, player)
				local stats =
					expectedStats(world, "Bio_Land_T1", "Neutral", { MaxHealth = 3, DetectionRange = 2, Regen = 0 })
				expect(humanoid.MaxHealth).toBeNear(stats.MaxHealth, 1e-6)
				expect(humanoid.Health).toBe(humanoid.MaxHealth)
				expect(humanoid.WalkSpeed).toBeNear(stats.WalkSpeed, 1e-6)
				expect(humanoid.JumpPower).toBe(stats.JumpPower)
				expect(model:GetAttribute("DetectionRange")).toBeNear(stats.DetectionRange, 1e-6)
				expect(model:GetAttribute("MonsterAttackCooldown")).toBeNear(stats.AttackCooldown, 1e-9)
				expect(model:GetAttribute("MonsterOffWater")).toBe(false)
				expect(world.Monster.getMonsterId(player)).toBe("Bio_Land_T1")
				local copy = world.Monster.getStats(player)
				expect(copy.MaxHealth).toBeNear(stats.MaxHealth, 1e-6)
				copy.MaxHealth = 1 -- 복사본이라 서버 상태는 그대로
				expect(world.Monster.getStats(player).MaxHealth).toBeNear(stats.MaxHealth, 1e-6)
				-- Spawned 는 능력치 적용이 끝난 직후(핸들러가 읽은 체력이 이미 최종값)
				expect(#seen).toBe(1)
				expect(seen[1][1] == player).toBe(true)
				expect(seen[1][2]).toBe("Bio_Land_T1")
				expect(seen[1][3] == model).toBe(true)
				expect(seen[1][4]).toBeNear(stats.MaxHealth, 1e-6)
			end
		)

		t.test(
			"프로필이 늦게 로드되면(스폰 뒤) 업그레이드가 반영된다: 체력 비율은 유지한다. 몸이 없으면 아무 일도 없다",
			function()
				local world = newWorld({
					fakes = { "SpawnService", "ShopService", "MapService", "PointsService", "DataService" },
				})
				local player = newMonsterPlayer(world, "A", "Bio_Land_T1")
				local _, humanoid = spawnReal(world, player) -- 프로필 로드 전: 업그레이드 레벨 0 으로 스폰
				local before = expectedStats(world, "Bio_Land_T1", "Neutral", {})
				expect(humanoid.MaxHealth).toBeNear(before.MaxHealth, 1e-6)
				-- 프로필이 로드되면서 저장된 레벨이 보이게 된다(UpgradeChanged 는 발화하지 않는다: silent)
				world.fakes.ShopService.setUpgradeLevel(player, "Bio_Land_T1", "MaxHealth", 3, true)
				humanoid.Health = before.MaxHealth / 2
				world.fakes.DataService.loadProfile(player)
				world.flush()
				local after =
					expectedStats(world, "Bio_Land_T1", "Neutral", { MaxHealth = 3, DetectionRange = 0, Regen = 0 })
				expect(after.MaxHealth).toBeGreaterThan(before.MaxHealth)
				expect(humanoid.MaxHealth).toBeNear(after.MaxHealth, 1e-6)
				expect(humanoid.Health / humanoid.MaxHealth).toBeNear(0.5, 1e-6)
				expect(world.Monster.getStats(player).MaxHealth).toBeNear(after.MaxHealth, 1e-6)
				-- 살아 있는 몸이 없는 플레이어의 로드는 무시한다
				local other = newMonsterPlayer(world, "B", "Bio_Land_T1")
				world.fakes.DataService.loadProfile(other)
				expect(world.Monster.getStats(other)).toBeNil()
			end
		)

		for _, monsterId in MONSTERS do
			t.test(
				monsterId
					.. ": 서식지·환경을 반영한 능력치가 그대로 적용된다(바다형은 물에서 우월)",
				function()
					local world = newWorld()
					world.mapFake.setNavigable(true) -- 어디든 물
					local player = newMonsterPlayer(world, "A", monsterId)
					local _, humanoid = spawnReal(world, player)
					local item = world.load("Shared/UnlockCatalog").Items[monsterId]
					local env = if item.Habitat == "Sea" then "Water" else "Neutral"
					local stats = expectedStats(world, monsterId, env, {})
					expect(humanoid.MaxHealth).toBeNear(stats.MaxHealth, 1e-6)
					expect(humanoid.WalkSpeed).toBeNear(stats.WalkSpeed, 1e-6)
					expect(world.Monster.getStats(player).AttackCooldown).toBeNear(stats.AttackCooldown, 1e-9)
				end
			)
		end

		t.test(
			"환경은 공급자의 가정이 아니라 실제 루트 위치로 다시 판정한다(바다형이 육지에 스폰하면 육지 상태)",
			function()
				local world = newWorld()
				world.mapFake.setNavigable(false) -- 어디든 육지
				local player = newMonsterPlayer(world, "A", "Bio_Sea_T1")
				local model, humanoid = spawnReal(world, player)
				local land = expectedStats(world, "Bio_Sea_T1", "Land", {})
				local water = expectedStats(world, "Bio_Sea_T1", "Water", {})
				expect(land.MaxHealth).never.toBe(water.MaxHealth)
				expect(humanoid.MaxHealth).toBeNear(land.MaxHealth, 1e-6)
				expect(humanoid.Health).toBe(humanoid.MaxHealth)
				expect(model:GetAttribute("MonsterOffWater")).toBe(true)
				expect(model:GetAttribute("MonsterAttackCooldown")).toBeNear(land.AttackCooldown, 1e-9)
			end
		)

		t.test("인간 진영의 스폰은 무시한다(괴수 상태·Spawned 없음)", function()
			local world = newWorld()
			local spawned = 0
			world.Monster.Spawned:Connect(function()
				spawned += 1
			end)
			local player = world.addPlayer("S")
			local model = world.spawnCharacter(player, "Military", { position = Vector3.new(0, 5, 0) })
			expect(world.Monster.getMonsterId(player)).toBeNil()
			expect(world.Monster.getStats(player)).toBeNil()
			expect(world.Monster.isMonster(model)).toBe(false)
			expect(spawned).toBe(0)
		end)

		t.test(
			"공급자 실패로 기본 캐릭터가 괴수 진영으로 스폰되면 경고하고 괴수 상태를 만들지 않는다",
			function()
				local world = newWorld()
				local player = world.addPlayer("A")
				local model = world.spawnCharacter(player, "Monster", { position = Vector3.new(0, 5, 0) })
				expect(world.Monster.getMonsterId(player)).toBeNil()
				expect(world.warned("괴수 몸이 아닌")).toBe(true)
				expect(model:GetAttribute("MonsterId")).toBeNil()
			end
		)

		t.test("죽으면·진영을 바꾸면 괴수 상태가 사라진다(선택은 남는다)", function()
			local world = newWorld()
			local player = newMonsterPlayer(world, "A", "Bio_Sea_T1")
			local _, humanoid = spawnReal(world, player)
			expect(world.Monster.getMonsterId(player)).toBe("Bio_Sea_T1")
			humanoid.Health = 0
			world.flush()
			expect(world.Monster.getMonsterId(player)).toBeNil()
			expect(world.Monster.getStats(player)).toBeNil()
			expect(world.Monster.getSelection(player)).toBe("Bio_Sea_T1")
			spawnReal(world, player)
			expect(world.Monster.getMonsterId(player)).toBe("Bio_Sea_T1")
			world.select(player, "Military")
			expect(world.Monster.getMonsterId(player)).toBeNil()
		end)

		t.test("isMonster: Tag.Monster 를 가진 Model 만(죽었어도). 파트·nil·인간은 false", function()
			local world = newWorld()
			local player = newMonsterPlayer(world, "A")
			local model, humanoid = spawnReal(world, player)
			expect(world.Monster.isMonster(model)).toBe(true)
			expect(world.Monster.isMonster(model:FindFirstChild("HumanoidRootPart"))).toBe(false) -- 파트
			expect(world.Monster.isMonster(nil)).toBe(false)
			expect(world.Monster.isMonster({})).toBe(false)
			humanoid.Health = 0
			world.flush()
			expect(world.Monster.isMonster(model)).toBe(true)
			local soldier = world.addPlayer("S")
			expect(world.Monster.isMonster(world.spawnCharacter(soldier, "Military", {}))).toBe(false)
		end)
	end)
end
