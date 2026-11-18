--!nonstrict
-- 육지 괴수 물 건너기(D-379): 순수 규칙(Logic/Wading)과 MonsterService 연결(속도 감소·깊은 바다 되돌림).
-- 규칙: 육지형은 강·수로·호수를 걸어서 건너고(속도 감소), 바다는 해안 얕은 띠까지만 들어가며(속도 감소) 그 너머 깊은 바다는 금지(마지막 안전 위치로 되돌림).
-- 바다형·항공형은 바뀌지 않는다. 발이 수면보다 SurfaceMargin 이상 높으면(다리 위) 물에 든 것이 아니다.
return function(t)
	local Wading = t.load("shared/Logic/Wading")
	local Monster = t.load("shared/Config/Monster")
	local ServiceWorld = require("../../support/ServiceWorld")
	local MapWorld = require("../../support/MapWorld")
	local Vector3, CFrame = MapWorld.Vector3, MapWorld.CFrame
	local expect = t.expect
	local cfg = Monster.Wading
	local S = Wading.State

	t.describe("Wading.classify: 물 격자 클래스·해안 거리·발 높이 → 상태", function()
		t.test("육지(0)·모름(nil)은 Dry, 강·수로·호수(2·3)는 River, 속도 배율은 Config", function()
			expect(Wading.classify(cfg, 0, nil, 0)).toBe(S.Dry)
			expect(Wading.classify(cfg, nil, nil, 0)).toBe(S.Dry)
			expect(Wading.classify(cfg, 2, nil, 0)).toBe(S.River)
			expect(Wading.classify(cfg, 3, nil, 0)).toBe(S.River)
			expect(Wading.speedFactor(cfg, S.River)).toBe(cfg.RiverSpeed)
			expect(Wading.speedFactor(cfg, S.Dry)).toBe(1)
			expect(cfg.RiverSpeed < 1 and cfg.SeaShallowSpeed < 1).toBe(true)
		end)

		t.test(
			"바다(1): 해안 거리 <= SeaShoreBand 는 Shallow(허용), 넘으면 Deep(금지). 경계 포함",
			function()
				expect(Wading.classify(cfg, 1, cfg.SeaShoreBand, 0)).toBe(S.Shallow)
				expect(Wading.classify(cfg, 1, cfg.SeaShoreBand + 0.01, 0)).toBe(S.Deep)
				expect(Wading.classify(cfg, 1, nil, 0)).toBe(S.Deep) -- 거리를 모르면 안전하게 금지
				expect(Wading.isForbidden(S.Deep)).toBe(true)
				expect(Wading.isForbidden(S.Shallow)).toBe(false)
				expect(Wading.isForbidden(S.River)).toBe(false)
				expect(Wading.speedFactor(cfg, S.Shallow)).toBe(cfg.SeaShallowSpeed)
			end
		)

		t.test(
			"발이 수면보다 SurfaceMargin 넘게 높으면(다리 위·점프) 물이 아니다. 경계 포함",
			function()
				expect(Wading.classify(cfg, 2, nil, cfg.SurfaceMargin)).toBe(S.River)
				expect(Wading.classify(cfg, 2, nil, cfg.SurfaceMargin + 0.01)).toBe(S.Dry)
				expect(Wading.classify(cfg, 1, 1e6, 100)).toBe(S.Dry)
				expect(Wading.footAboveWater(30, 3, 2, 16)).toBe(9)
			end
		)

		t.test("꺼 두면(Enabled = false) 항상 Dry 이고, 규칙은 육지형에만 적용된다", function()
			local off = table.clone(cfg)
			off.Enabled = false
			expect(Wading.classify(off, 1, 1e6, 0)).toBe(S.Dry)
			expect(Wading.appliesTo(off, "Land")).toBe(false)
			expect(Wading.appliesTo(cfg, "Land")).toBe(true)
			expect(Wading.appliesTo(cfg, "Sea")).toBe(false)
			expect(Wading.appliesTo(cfg, "Air")).toBe(false)
		end)

		t.test(
			"passable: 경로 검증용(육지·강·바다 얕은 띠는 지날 수 있고 깊은 바다는 못 지난다)",
			function()
				expect(Wading.passable(cfg, 0, nil)).toBe(true)
				expect(Wading.passable(cfg, 2, nil)).toBe(true)
				expect(Wading.passable(cfg, 1, 10)).toBe(true)
				expect(Wading.passable(cfg, 1, cfg.SeaShoreBand + 1)).toBe(false)
			end
		)
	end)

	local FAKES = { "SpawnService", "ShopService", "MapService", "PointsService" }

	local function newWorld()
		local world = ServiceWorld.new({
			services = { "FactionService", "RelationService", "CombatService", "MonsterService" },
			monster = { fakes = FAKES, spawnPoints = "default" },
			config = {
				Monster = function(section)
					section.Family.Bio.RegenPerSecond = 0
					section.Family.NonBio.RegenPerSecond = 0
				end,
			},
		})
		expect(world.init()).toBeNil()
		world.start()
		world.Monster = world.Services.MonsterService
		world.mapFake = world.fakes.MapService
		return world
	end

	local function spawnReal(world, monsterId, name)
		local player = world.addPlayer(name)
		expect(world.select(player, "Monster")).toBe(true)
		world.fakes.ShopService.setUnlocked(player, monsterId)
		expect(world.Monster.setSelection(player, monsterId)).toBe(true)
		local fake = world.fakes.SpawnService
		local cframe = fake.provider("Spawn", "Monster")(player)
		local model = fake.provider("Character", "Monster")(player)
		model.Name = player.Name
		model:PivotTo(cframe or CFrame.new(Vector3.new(0, 30, 0)))
		model.Parent = world.workspace
		player.Character = model
		model:SetAttribute("Faction", "Monster")
		local humanoid = model:FindFirstChildOfClass("Humanoid")
		humanoid.Died:Connect(function()
			fake.died(player, model, "Monster")
		end)
		fake.spawned(player, model, "Monster")
		world.flush()
		return player, model, humanoid
	end

	local function tick(world)
		local dt = world.Config.Monster.EnvTickInterval
		world.advance(dt)
		world.heartbeat(dt)
	end

	-- 발이 수면에서 delta 만큼 위가 되도록 x 에 놓는다
	local function placeFoot(world, model, humanoid, x, delta)
		local root = model:FindFirstChild("HumanoidRootPart")
		local y = world.mapFake.getWaterY() + delta + humanoid.HipHeight + root.Size.Y / 2
		world.moveCharacter(model, Vector3.new(x, y, 0))
	end

	-- 물 모양: x < 0 은 강(클래스 2), 0 <= x < 100 은 육지, x >= 100 은 바다(해안 거리 = x - 100)
	local function shape(world)
		world.mapFake.setWater(function(x)
			if x < 0 then
				return 2
			elseif x < 100 then
				return 0
			end
			return 1
		end, function(x)
			return math.max(0, x - 100)
		end)
	end

	t.describe("MonsterService: 육지 괴수 물 건너기", function()
		t.test("강 안에서는 걷는 속도가 Config 배율로 줄고, 나오면 돌아온다", function()
			local world = newWorld()
			shape(world)
			local _, model, humanoid = spawnReal(world, "Bio_Land_T1")
			placeFoot(world, model, humanoid, 50, -1)
			tick(world)
			local dry = humanoid.WalkSpeed
			expect(dry > 0).toBe(true)
			placeFoot(world, model, humanoid, -50, -1)
			tick(world)
			expect(humanoid.WalkSpeed).toBeNear(dry * cfg.RiverSpeed, 1e-9)
			placeFoot(world, model, humanoid, 50, -1)
			tick(world)
			expect(humanoid.WalkSpeed).toBeNear(dry, 1e-9)
		end)

		t.test(
			"다리 위(발이 수면 위 SurfaceMargin 넘게 높음)에서는 강 위여도 느려지지 않는다",
			function()
				local world = newWorld()
				shape(world)
				local _, model, humanoid = spawnReal(world, "Bio_Land_T1")
				placeFoot(world, model, humanoid, 50, -1)
				tick(world)
				local dry = humanoid.WalkSpeed
				placeFoot(world, model, humanoid, -50, 100) -- 상판 높이
				tick(world)
				expect(humanoid.WalkSpeed).toBeNear(dry, 1e-9)
			end
		)

		t.test(
			"바다 얕은 띠는 들어갈 수 있고(속도 감소) 깊은 바다에 들어가면 마지막 안전 위치로 되돌아온다",
			function()
				local world = newWorld()
				shape(world)
				local _, model, humanoid = spawnReal(world, "Bio_Land_T1")
				placeFoot(world, model, humanoid, 50, -1)
				tick(world)
				local dry = humanoid.WalkSpeed
				local safeX = 100 + cfg.SeaShoreBand - 5
				placeFoot(world, model, humanoid, safeX, -1) -- 얕은 띠
				tick(world)
				expect(humanoid.WalkSpeed).toBeNear(dry * cfg.SeaShallowSpeed, 1e-9)
				expect(math.abs(model:GetPivot().Position.X - safeX) < 1e-6).toBe(true)
				placeFoot(world, model, humanoid, 100 + cfg.SeaShoreBand + 200, -1) -- 깊은 바다
				tick(world)
				expect(math.abs(model:GetPivot().Position.X - safeX) < 1e-6).toBe(true) -- 마지막 안전 위치
			end
		)

		t.test(
			"바다형·항공형은 같은 물에서도 영향이 없다(깊은 바다 되돌림·강 속도 감소 없음)",
			function()
				for _, id in { "Bio_Sea_T1", "Bio_Air_T1" } do
					local world = newWorld()
					shape(world)
					local _, model, humanoid = spawnReal(world, id)
					placeFoot(world, model, humanoid, 300, -1) -- 깊은 바다
					tick(world)
					expect(math.abs(model:GetPivot().Position.X - 300) < 1e-6).toBe(true)
				end
			end
		)

		t.test("맵 정보가 없으면(계획 없음) 영향이 없다", function()
			local world = newWorld()
			local _, _, humanoid = spawnReal(world, "Bio_Land_T1")
			local base = humanoid.WalkSpeed
			tick(world)
			expect(humanoid.WalkSpeed).toBeNear(base, 1e-9)
		end)
	end)
end
