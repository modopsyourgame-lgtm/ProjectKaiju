--!nonstrict
-- 5a 서버 연결부 변이 시험(계약 §9.2): 핵심 줄을 일부러 망가뜨린 MonsterService 사본이 "잡히는지" 확인한다.
-- 서비스는 Roblox 연결부라서 변이한 소스를 ServiceWorld 의 가짜 세계에서 world.runSource 로 실행한다(나머지 서비스·순수 모듈은 원본, combat_server_mutation 과 같은 방식).
-- 각 변이체마다 같은 시나리오를 원본과 변이체에 돌려서 원본은 기대값과 같고 변이체는 달라야 한다.
--   변이 1  해금 확인(ShopService.isUnlocked)을 지운다               → 해금하지 않은 비생물형도 선택된다
--   변이 2  쿨다운 검사를 지운다                                      → 같은 시각의 연속 공격이 모두 받아들여진다
--   변이 3  환경 드레인을 지운다                                      → 육지의 바다형이 체력을 잃지 않는다
--   변이 4  업그레이드 즉시 적용을 지운다                             → UpgradeChanged 에도 살아 있는 몸이 그대로
--   변이 5  피아 판정(RelationService.canDamage)을 지운다             → 괴수 ↔ 괴수도 대상이 된다
--   변이 6  선택 창 게이트를 지운다                                   → 선택 창 동안에도 스폰이 열린다
--   변이 7  클라이언트가 보낸 쿨다운을 믿는다                         → 클라이언트가 쿨다운을 줄여 연사한다
--   변이 8  업그레이드·환경 전환의 체력 비율 유지를 지운다            → 물↔육지에서 체력 비율이 바뀐다
--   변이 9  스폰 공급자의 선택 잠금을 지운다                          → 두 공급자 사이에 선택이 바뀌면 다른 괴수가 나온다
--   변이 10 MapService.Ready 뒤 공급자 재등록을 지운다                → 3b 가 덮어쓴 공급자가 이긴다
return function(t)
	local ServiceWorld = require("../../support/ServiceWorld")
	local Mutate = require("../../support/Mutate")
	local MapWorld = require("../../support/MapWorld")
	local Vector3, CFrame = MapWorld.Vector3, MapWorld.CFrame
	local expect = t.expect

	local SERVICE = "src/server/Services/MonsterService.luau"
	local FORWARD = Vector3.new(0, 0, -1)

	-- edits = { {찾을 문자열, 바꿀 문자열}, ... } (없으면 원본)
	local function newWorld(edits)
		local world = ServiceWorld.new({
			services = { "FactionService", "RelationService", "CombatService", "MonsterService" },
			monster = {
				fakes = { "SpawnService", "ShopService", "MapService", "PointsService" },
				spawnPoints = "default",
			},
			config = {
				Monster = function(section)
					-- 체력 비율을 정확히 보려고 재생을 끈다
					section.Family.Bio.RegenPerSecond = 0
					section.Family.NonBio.RegenPerSecond = 0
				end,
			},
			overrides = function(w)
				if edits == nil then
					return {}
				end
				local source = t.readFile(SERVICE)
				for _, edit in edits do
					source = Mutate.source(source, edit[1], edit[2])
				end
				return { MonsterService = w.runSource(source, w.servicesFolder) }
			end,
		})
		expect(world.init()).toBeNil()
		world.start()
		world.Monster = world.Services.MonsterService
		world.Combat = world.Services.CombatService
		world.spawnFake = world.fakes.SpawnService
		return world
	end

	local function spawnMonster(world, monsterId, name, position)
		local player = world.addPlayer(name or "M")
		expect(world.select(player, "Monster")).toBe(true)
		world.fakes.ShopService.setUnlocked(player, monsterId)
		expect(world.Monster.setSelection(player, monsterId)).toBe(true)
		local fake = world.spawnFake
		local cframe = fake.provider("Spawn", "Monster")(player)
		local model = fake.provider("Character", "Monster")(player)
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
		return player, model, humanoid
	end

	local function step(world, seconds)
		world.advance(seconds)
		world.heartbeat(seconds)
	end

	local function attack(world, player, ...)
		world.fireEvent(player, "Monster.Attack", FORWARD, ...)
	end

	-- 시나리오: world → 관찰값. 원본의 값(expected)과 변이체의 값이 달라야 한다.
	local SCENARIOS = {
		unlockCheck = {
			expected = "NotUnlocked",
			run = function(world)
				local player = world.addPlayer("A")
				world.select(player, "Monster")
				local _, code = world.invoke(player, "Monster.Select", "NonBio_Land_T1") -- 해금하지 않았다
				return code
			end,
		},
		cooldownCheck = {
			expected = 1,
			run = function(world)
				local player = spawnMonster(world, "Bio_Land_T1", "M", Vector3.new(0, 30, 0))
				attack(world, player)
				attack(world, player) -- 같은 시각: 쿨다운 안
				return world.Monster.getCounters().Attacks
			end,
		},
		drain = {
			expected = true,
			run = function(world)
				world.fakes.MapService.setNavigable(false) -- 육지
				local _, _, humanoid = spawnMonster(world, "Bio_Sea_T1", "M")
				for _ = 1, 8 do
					step(world, world.Config.Monster.EnvTickInterval)
				end
				return humanoid.Health < humanoid.MaxHealth
			end,
		},
		upgradeApplied = {
			expected = true,
			run = function(world)
				local player, _, humanoid = spawnMonster(world, "Bio_Land_T1", "M")
				local before = humanoid.MaxHealth
				world.fakes.ShopService.setUpgradeLevel(player, "Bio_Land_T1", "MaxHealth", 5)
				return humanoid.MaxHealth > before
			end,
		},
		relationCheck = {
			expected = 0,
			run = function(world)
				local player = spawnMonster(world, "Bio_Land_T1", "M", Vector3.new(0, 30, 0))
				spawnMonster(world, "Bio_Sea_T1", "M2", Vector3.new(0, 30, -10)) -- 앞에 있는 다른 괴수
				local hits = -1
				world.Monster.Attacked:Connect(function(_, _, _, _, info)
					hits = #info.Hits
				end)
				attack(world, player)
				return hits
			end,
		},
		pickGate = {
			expected = true,
			run = function(world)
				local player = world.addPlayer("A")
				world.select(player, "Monster")
				return world.spawnFake.gatesHold(player, "Monster")
			end,
		},
		clientCooldown = {
			expected = 1,
			run = function(world)
				local player = spawnMonster(world, "Bio_Land_T1", "M", Vector3.new(0, 30, 0))
				attack(world, player, 0.0001) -- 클라이언트가 쿨다운을 0 에 가깝게 속인다
				world.advance(0.05)
				attack(world, player, 0.0001)
				return world.Monster.getCounters().Attacks
			end,
		},
		healthRatio = {
			expected = 0.5,
			run = function(world)
				world.fakes.MapService.setNavigable(function(x)
					return x < 0 -- 서쪽이 물
				end)
				local _, model, humanoid = spawnMonster(world, "Bio_Sea_T1", "M", Vector3.new(-50, 30, 0))
				step(world, world.Config.Monster.EnvTickInterval)
				humanoid.Health = humanoid.MaxHealth / 2
				world.moveCharacter(model, Vector3.new(50, 30, 0)) -- 육지로: 최대 체력이 줄어든다
				step(world, world.Config.Monster.EnvTickInterval)
				return math.floor(humanoid.Health / humanoid.MaxHealth * 1000 + 0.5) / 1000
			end,
		},
		spawnLock = {
			expected = "Bio_Sea_T1",
			run = function(world)
				local player = world.addPlayer("A")
				world.select(player, "Monster")
				world.Monster.setSelection(player, "Bio_Sea_T1")
				world.spawnFake.provider("Spawn", "Monster")(player)
				world.Monster.setSelection(player, "Bio_Air_T1") -- 두 공급자 사이에 선택이 바뀐다
				return world.spawnFake.provider("Character", "Monster")(player):GetAttribute("MonsterId")
			end,
		},
		providerReregister = {
			expected = false,
			run = function(world)
				local function mapProvider()
					return CFrame.new(1, 2, 3)
				end
				world.spawnFake.registerSpawnProvider("Monster", mapProvider) -- 3b 가 Finish 에서 덮어쓴다
				world.fakes.MapService.Ready:Fire(true)
				return world.spawnFake.provider("Spawn", "Monster") == mapProvider
			end,
		},
	}

	-- { 이름, 시나리오, 편집 목록 }
	local MUTANTS = {
		{
			"해금 확인 삭제",
			"unlockCheck",
			{ { "unlocked = shopService.isUnlocked(player, monsterId) == true", "unlocked = true" } },
		},
		{ "쿨다운 검사 삭제", "cooldownCheck", { { "if code ~= MonsterMelee.Code.Ok then", "if false then" } } },
		{ "환경 드레인 삭제", "drain", { { "if amount > 0 and combatService ~= nil then", "if false then" } } },
		{
			"업그레이드 즉시 적용 삭제",
			"upgradeApplied",
			{ { "if body ~= nil and body.MonsterId == monsterId then", "if false then" } },
		},
		{
			"피아 판정 삭제",
			"relationCheck",
			{ { "relationService ~= nil and relationService.canDamage(player, victimPlayer) == true", "true" } },
		},
		{
			"선택 창 게이트 삭제",
			"pickGate",
			{ { "return MonsterSelectState.isHolding(pick, serverNow())", "return false" } },
		},
		{
			"클라이언트 쿨다운 신뢰",
			"clientCooldown",
			{
				{
					"local function onAttack(player: Player, direction: Vector3)",
					"local function onAttack(player: Player, direction: Vector3, clientCooldown: number?)",
				},
				{
					"serverNow(), stats.AttackCooldown, melee.CooldownTolerance",
					"serverNow(), clientCooldown or stats.AttackCooldown, melee.CooldownTolerance",
				},
			},
		},
		{
			"체력 비율 유지 삭제",
			"healthRatio",
			{ { "newHealth = HabitatRules.rescaleHealth(oldMax, stats.MaxHealth, health)", "newHealth = health" } },
		},
		{
			"스폰 공급자의 선택 잠금 삭제",
			"spawnLock",
			{ { "record.LockedId = id", "record.LockedId = nil" } },
		},
		{
			"Ready 뒤 공급자 재등록 삭제",
			"providerReregister",
			{
				{
					"serviceJanitor:Add(mapService.Ready:Connect(registerProviders))",
					"local _unused = registerProviders",
				},
			},
		},
	}

	t.describe("원본은 시나리오의 기대값을 낸다", function()
		for name, scenario in SCENARIOS do
			t.test(name, function()
				expect(scenario.run(newWorld())).toEqual(scenario.expected)
			end)
		end
	end)

	t.describe("변이체는 잡힌다(시나리오 결과가 원본과 달라진다)", function()
		for _, mutant in MUTANTS do
			t.test(mutant[1], function()
				local scenario = SCENARIOS[mutant[2]]
				local observed = scenario.run(newWorld(mutant[3]))
				expect(observed).never.toEqual(scenario.expected)
			end)
		end
	end)
end
