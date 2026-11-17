--!nonstrict
-- CombatDummyService 시뮬레이션 스펙(Studio 확인용 더미 표적). 계약: docs/stages/stage-4.md §3.8, §9.2 / D-086, D-095.
-- 켜짐 조건(Enabled 이고 Studio 전용이면 Studio 에서만), 위치(맵 계획의 스폰 점 근처 / 맵이 없을 때 임시 패드 근처), 태그·앵커·Humanoid,
-- 죽으면 RespawnSeconds 뒤 같은 자리에 새로 생성, 더미는 포인트를 주지 않는다.
-- 더미의 Humanoid 는 Instance.new("Humanoid") 로 만들어지므로 시험 세계의 생성 함수를 감싸서 Died·TakeDamage 를 가진 가짜 Humanoid 로 만든다.
return function(t)
	local ServiceWorld = require("../../support/ServiceWorld")
	local CombatWorld = require("../../support/CombatWorld")
	local MapWorld = require("../../support/MapWorld")
	local Vector3 = MapWorld.Vector3
	local expect = t.expect

	local EPS = 1e-6

	local function installHumanoids(world)
		local original = world.InstanceLib.new
		world.InstanceLib.new = function(className, parent)
			local instance = original(className, parent)
			if className == "Humanoid" then
				instance.Died = world.newSignal()
				instance.TakeDamage = function(self, amount)
					if self.Health > 0 then
						self.Health = math.max(0, self.Health - amount)
						if self.Health <= 0 then
							self.Died:Fire()
						end
					end
				end
			end
			return instance
		end
	end

	-- opts = { config = { Enabled, StudioOnly }, studio = bool, map = nil(기본 계획, 준비됨) | false(MapService 없음) | { ready, failed, plan }, services = {...} }
	local function newWorld(opts)
		opts = opts or {}
		local debugConfig = opts.debug or {}
		local overrides = nil
		if opts.map == false then
			overrides = { MapService = false }
		elseif type(opts.map) == "table" then
			overrides = function(w)
				return { MapService = CombatWorld.newMapService(w, opts.map) }
			end
		end
		local world = ServiceWorld.new({
			services = opts.services or { "CombatDummyService" },
			scheduler = true,
			isStudio = opts.studio ~= false,
			combat = { fakes = opts.fakes or { "MapService" } },
			overrides = overrides,
			config = {
				Debug = function(section)
					for key, value in debugConfig do
						section.CombatDummies[key] = value
					end
				end,
			},
		})
		installHumanoids(world)
		expect(world.init()).toBeNil()
		world.dummyConfig = world.Config.Debug.CombatDummies
		return world
	end

	local function dummies(world)
		local folder = world.workspace:FindFirstChild("CombatDummies")
		if folder == nil then
			return {}
		end
		return folder:GetChildren()
	end

	local function startAndRun(world, seconds)
		expect(world.start()).toBeNil()
		if seconds ~= nil then
			world.advance(seconds)
		end
	end

	-- 지점에서 yaw(도, 0 = 북 = -Z) 방향 앞 distance 의 (x, z)
	local function ahead(x, z, yawDegrees, distance)
		local radians = math.rad(yawDegrees)
		return x - math.sin(radians) * distance, z - math.cos(radians) * distance
	end

	t.describe("켜짐 조건", function()
		local cases = {
			{ "Enabled=false 면 아무것도 만들지 않는다", { Enabled = false }, true, 0 },
			{
				"StudioOnly 이고 Studio 가 아니면(라이브) 만들지 않는다",
				{ Enabled = true, StudioOnly = true },
				false,
				0,
			},
			{ "StudioOnly 이고 Studio 이면 만든다", { Enabled = true, StudioOnly = true }, true, 10 },
			{ "StudioOnly=false 면 라이브에서도 만든다", { Enabled = true, StudioOnly = false }, false, 10 },
		}
		for _, case in cases do
			t.test(case[1], function()
				local world = newWorld({ debug = case[2], studio = case[3] })
				startAndRun(world)
				expect(#dummies(world)).toBe(case[4])
				if case[4] == 0 then
					expect(world.workspace:FindFirstChild("CombatDummies")).toBeNil()
				end
			end)
		end

		t.test("Start 를 다시 불러도 더미가 늘지 않는다", function()
			local world = newWorld()
			startAndRun(world)
			world.Services.CombatDummyService.Start()
			expect(#dummies(world)).toBe(10)
		end)
	end)

	t.describe("위치", function()
		t.test(
			"맵 계획이 있으면: 군 = 기지마다 첫 점부터 PerMilitaryBase 개(부채꼴), 민간 = 앞에서부터 PerCivilianSpawns 개 점, 점의 Yaw 방향 앞",
			function()
				local world = newWorld()
				startAndRun(world)
				local cfg = world.dummyConfig
				local plan = world.Services.MapService.getPlan()
				local expected = {}
				local function fan(index, count)
					if count <= 1 then
						return 0
					end
					return cfg.FanDegrees * ((index - 1) / (count - 1) - 0.5)
				end
				for _, group in { { "BaseA", 3 }, { "BaseB", 2 } } do
					local points = {}
					for _, point in plan.Spawn.Military do
						if point.BaseId == group[1] then
							table.insert(points, point)
						end
					end
					for index = 1, math.min(cfg.PerMilitaryBase, #points) do
						local yaw = points[index].Yaw + fan(index, math.min(cfg.PerMilitaryBase, #points))
						local x, z = ahead(points[index].x, points[index].z, yaw, cfg.DistanceFromSpawn)
						table.insert(expected, { x, z })
					end
					expect(#points).toBe(group[2])
				end
				for index = 1, cfg.PerCivilianSpawns do
					local point = plan.Spawn.Civilian[index]
					local x, z = ahead(point.x, point.z, point.Yaw, cfg.DistanceFromSpawn)
					table.insert(expected, { x, z })
				end
				local children = dummies(world)
				expect(#children).toBe(#expected)
				local bodyHalf = 2 -- Assets/Combat 더미 몸통 높이 4 의 절반
				for index, child in children do
					local position = child:GetPivot().Position
					expect(position.X).toBeNear(expected[index][1], EPS)
					expect(position.Z).toBeNear(expected[index][2], EPS)
					expect(position.Y).toBeNear(plan.GroundY + cfg.HeightOffset + bodyHalf, EPS)
				end
			end
		)

		t.test(
			"맵이 아직 준비되지 않았으면 Ready 를 기다렸다가(MapWaitTimeout 안에서) 계획 기준으로 만든다",
			function()
				local world = newWorld({ map = { ready = false } })
				startAndRun(world, 3)
				expect(#dummies(world)).toBe(0)
				world.Services.MapService.setReady(true)
				world.advance(1)
				expect(#dummies(world)).toBe(10)
				local y = world.Services.MapService.getGroundY() + world.dummyConfig.HeightOffset + 2
				expect(dummies(world)[1]:GetPivot().Position.Y).toBeNear(y, EPS)
			end
		)

		-- D-377 2단계(높이 지형): 더미 높이는 서 있는 자리(x, z)의 지면 높이다. 평지 GroundY 로 재면 고지대 기지 앞 더미가 땅에 묻힌다.
		t.test(
			"높이 지형이면 더미마다 자기 자리의 지면 높이 위에 선다(점의 높이가 아니다)",
			function()
				-- 동쪽으로 갈수록 높아지는 비탈: 높이(GroundY 위) = 0.05 × x (x = -1000 → -50 은 0 으로 자른다) + 30
				local function relief(x, _z)
					return math.max(0, 0.05 * x) + 30
				end
				local world = newWorld({ map = { relief = relief } })
				startAndRun(world)
				local cfg = world.dummyConfig
				local plan = world.Services.MapService.getPlan()
				local children = dummies(world)
				expect(#children).toBe(10)
				local bodyHalf = 2 -- Assets/Combat 더미 몸통 높이 4 의 절반
				local heights = {}
				for _, child in children do
					local position = child:GetPivot().Position
					expect(position.Y).toBeNear(
						plan.GroundY + relief(position.X, position.Z) + cfg.HeightOffset + bodyHalf,
						EPS
					)
					heights[math.floor(position.Y * 1000)] = true
				end
				local distinct = 0
				for _ in heights do
					distinct += 1
				end
				expect(distinct).toBeGreaterThan(1) -- 더미마다 자리가 달라 높이도 다르다(평지 가정이면 전부 같다)
			end
		)

		local fallbacks = {
			{ "MapWaitTimeout 안에 준비되지 않으면", { ready = false }, true },
			{ "맵 생성이 실패했으면", { ready = true, failed = true }, false },
			{ "맵 계획이 없으면", { ready = true, plan = false }, false },
			{ "MapService 자체가 없으면", false, false },
		}
		for _, case in fallbacks do
			t.test(case[1] .. " Config.Spawn.Pads 근처(패드 윗면 위)에 만든다", function()
				local world = newWorld({ map = case[2] })
				startAndRun(world, case[3] and world.dummyConfig.MapWaitTimeout + 2 or 1)
				local cfg = world.dummyConfig
				local children = dummies(world)
				expect(#children).toBe(cfg.PerMilitaryBase + cfg.PerCivilianSpawns)
				local militaryPad = world.Config.Spawn.Pads.Military
				local civilianPad = world.Config.Spawn.Pads.Civilian
				local padSurface = 1 -- 패드(Assets/Spawn) 두께 2 의 절반
				local y = militaryPad[2] + padSurface + cfg.HeightOffset + 2
				for index, child in children do
					local pad = index <= cfg.PerMilitaryBase and militaryPad or civilianPad
					local position = child:GetPivot().Position
					expect(position.Y).toBeNear(y, EPS)
					expect(((position.X - pad[1]) ^ 2 + (position.Z - pad[3]) ^ 2) ^ 0.5).toBeNear(
						cfg.DistanceFromSpawn,
						EPS
					)
				end
			end)
		end
	end)

	t.describe("더미 구성", function()
		t.test(
			"Tag.CombatDummy·모든 파트 Anchored·Humanoid(MaxHealth = Health = Config)이고 Parent 는 마지막에 준다",
			function()
				local world = newWorld()
				local arrivals = {} -- Parent 가 지정되는 순간의 모습(핸들러 안의 단언은 오류로 삼켜져서 값만 모은다)
				local watching = false
				local function watch()
					local folder = world.workspace:FindFirstChild("CombatDummies")
					if folder ~= nil and not watching then
						watching = true
						folder.ChildAdded:Connect(function(model)
							local anchored = true
							for _, descendant in model:GetDescendants() do
								if descendant:IsA("BasePart") and not descendant.Anchored then
									anchored = false
								end
							end
							table.insert(arrivals, {
								Tagged = world.CollectionService:HasTag(model, "CombatDummy"),
								HasHumanoid = model:FindFirstChildOfClass("Humanoid") ~= nil,
								Anchored = anchored,
							})
						end)
					end
				end
				world.workspace.ChildAdded:Connect(watch)
				startAndRun(world)
				expect(#arrivals).toBe(10)
				for _, arrival in arrivals do
					expect(arrival.Tagged).toBe(true) -- 복제되는 순간에 이미 완성돼 있어야 한다
					expect(arrival.HasHumanoid).toBe(true)
					expect(arrival.Anchored).toBe(true)
				end
				for _, model in dummies(world) do
					local humanoid = model:FindFirstChildOfClass("Humanoid")
					expect(humanoid.Health).toBe(world.dummyConfig.Health)
					expect(humanoid.MaxHealth).toBe(world.dummyConfig.Health)
					expect(model:FindFirstChild("Head")).never.toBeNil() -- 머리 배율 확인용 파트
				end
			end
		)

		t.test(
			"더미는 모든 진영의 적이고 포인트를 주지 않는다(CombatService.applyDamage 의 더미 경로)",
			function()
				local world = newWorld({
					services = { "FactionService", "RelationService", "CombatService", "CombatDummyService" },
					fakes = { "MapService", "SpawnService", "PointsService" },
				})
				startAndRun(world)
				local shooter = world.addPlayer("Shooter")
				world.spawnCharacter(shooter, "Military")
				local combat = world.Services.CombatService
				local model = dummies(world)[1]
				expect(combat.isDummy(model)).toBe(true)
				local humanoid = model:FindFirstChildOfClass("Humanoid")
				local result =
					world.call(combat.applyDamage, { Victim = model, Amount = 40, Kind = "Bullet", Attacker = shooter })
				expect(result.Applied).toBe(true)
				expect(humanoid.Health).toBe(world.dummyConfig.Health - 40)
				expect(#world.fakes.PointsService.calls).toBe(0)
				local killed = {}
				combat.Killed:Connect(function(killer, victim)
					table.insert(killed, { killer, victim })
				end)
				world.call(combat.applyDamage, { Victim = model, Amount = 1e6, Kind = "Bullet", Attacker = shooter })
				expect(#killed).toBe(1)
				expect(killed[1][2] == model).toBe(true)
				expect(#world.fakes.PointsService.calls).toBe(0)
			end
		)
	end)

	t.describe("죽으면 RespawnSeconds 뒤 같은 자리에 새로 만든다", function()
		t.test(
			"죽은 더미는 대기 시간 뒤에 Destroy 되고 같은 CFrame 의 새 더미(가득 찬 체력)로 바뀐다. 반복해도 수가 같다",
			function()
				local world = newWorld()
				startAndRun(world)
				local cfg = world.dummyConfig
				local count = #dummies(world)
				local original = dummies(world)[1]
				local pivot = original:GetPivot()
				local humanoid = original:FindFirstChildOfClass("Humanoid")
				humanoid.Health = 0
				humanoid.Died:Fire()
				world.advance(cfg.RespawnSeconds - 1)
				expect(world.isDestroyed(original)).toBe(false)
				expect(#dummies(world)).toBe(count)
				world.advance(2)
				expect(world.isDestroyed(original)).toBe(true)
				expect(#dummies(world)).toBe(count)
				local replacement
				for _, model in dummies(world) do
					if model:GetPivot() == pivot then
						replacement = model
					end
				end
				expect(replacement ~= nil and replacement ~= original).toBe(true)
				local fresh = replacement:FindFirstChildOfClass("Humanoid")
				expect(fresh.Health).toBe(cfg.Health)
				-- 새 더미도 죽으면 다시 만든다
				fresh.Health = 0
				fresh.Died:Fire()
				world.advance(cfg.RespawnSeconds + 1)
				expect(world.isDestroyed(replacement)).toBe(true)
				expect(#dummies(world)).toBe(count)
			end
		)

		t.test("죽기 전에는 새로 만들지 않는다(체력이 남은 더미는 그대로)", function()
			local world = newWorld()
			startAndRun(world, world.dummyConfig.RespawnSeconds * 3)
			expect(#dummies(world)).toBe(10)
			expect(world.waiting()).toBe(0)
		end)
	end)
end
