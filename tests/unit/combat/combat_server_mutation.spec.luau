--!nonstrict
-- 4단계 서버 연결부 변이 시험(계약 §9.2): 핵심 줄을 일부러 망가뜨린 CombatService·WeaponService 사본이 "잡히는지" 확인한다.
-- 순수 모듈은 tests/support/Mutate 로 바로 불러지지만 서비스는 Roblox 연결부라서, 변이한 소스를 ServiceWorld 의 가짜 세계에서 world.runSource 로 실행한다
-- (나머지 서비스·순수 모듈은 원본). 각 변이체마다 같은 시나리오를 원본과 변이체에 돌려서 원본은 기대값과 같고 변이체는 달라야 한다.
--   변이 1  applyDamage 의 피아 판정(RelationService.canDamage)을 지운다           → 괴수 → 괴수가 데미지를 입는다
--   변이 2  발사 간격 검사를 지운다(간격을 거의 0 으로 속인다)                       → 간격보다 짧은 연속 발사가 모두 받아들여진다
--   변이 3  서버가 클라이언트가 보낸 원점을 쓴다                                    → 원점이 클라이언트 값이 된다
--   변이 4  거리 감쇠를 무시한다(거리 0 으로 계산)                                  → 먼 거리도 전량 피해
--   변이 5  킬 크레딧 창을 무시한다(시각을 0 으로 비교)                             → 오래된 가해자도 킬을 얻는다
--   변이 6  같은 클랜 동료를 통과하지 않는다(맞은 대상으로 취급)                    → 동료 뒤의 적이 안 맞는다
--   변이 7  사망 때 소지품 정리를 지운다                                            → 죽은 뒤에도 소지품이 남는다
--   변이 8  진영 전환 때 소지품 정리를 지운다                                       → 전환 뒤에도 소지품이 남는다
--   변이 9  clearFarmed 가 아무것도 지우지 않는다(Farmed 제거 삭제)                 → 파밍 무기가 남는다
--   변이 10 유효 데미지를 요청량으로 대체한다                                       → 과잉·ForceField 에서도 요청량 전체
--   변이 11 발사 번호 단조 검사를 지운다                                            → 같은 번호를 다시 받아들인다
--   변이 12 같은 Humanoid 의 사망을 중복 처리한다                                   → Killed 가 두 번
--   변이 13 Humanoid 체력 0 검사를 지운다                                           → 체력 0 인 사격자도 발사
--   변이 14 포인트 대상 판정을 항상 참으로 한다                                     → 인간끼리도 포인트를 부른다
return function(t)
	local ServiceWorld = require("../../support/ServiceWorld")
	local Mutate = require("../../support/Mutate")
	local MapWorld = require("../../support/MapWorld")
	local Vector3 = MapWorld.Vector3
	local expect = t.expect

	local COMBAT_SERVICE = "src/server/Services/CombatService.luau"
	local WEAPON_SERVICE = "src/server/Services/WeaponService.luau"
	local FORWARD = Vector3.new(0, 0, -1)

	-- variant = { CombatService = { {찾을 문자열, 바꿀 문자열}, ... }, WeaponService = { ... } } (없으면 원본)
	local function newWorld(variant)
		variant = variant or {}
		local function mutated(path, edits)
			local source = t.readFile(path)
			for _, edit in edits do
				source = Mutate.source(source, edit[1], edit[2])
			end
			return source
		end
		local world = ServiceWorld.new({
			services = { "FactionService", "RelationService", "WeaponService", "CombatService" },
			combat = { fakes = { "SpawnService", "ShopService", "PointsService" } },
			overrides = function(w)
				local replaced = {}
				if variant.CombatService ~= nil then
					replaced.CombatService =
						w.runSource(mutated(COMBAT_SERVICE, variant.CombatService), w.servicesFolder)
				end
				if variant.WeaponService ~= nil then
					replaced.WeaponService =
						w.runSource(mutated(WEAPON_SERVICE, variant.WeaponService), w.servicesFolder)
				end
				return replaced
			end,
			config = {
				Weapons = function(section)
					for _, cfg in section do
						cfg.Spread, cfg.MovingSpreadAdd, cfg.SpreadPerShot, cfg.MaxSpread = 0, 0, 0, 0
					end
				end,
			},
		})
		expect(world.init()).toBeNil()
		world.Combat = world.Services.CombatService
		world.Weapon = world.Services.WeaponService
		world.seq = 0
		world.killed = {}
		world.Combat.Killed:Connect(function(killer, victim, kind)
			table.insert(world.killed, { killer, victim, kind })
		end)
		return world
	end

	local function human(world, name, faction, position, opts)
		local player = world.addPlayer(name)
		opts = opts or {}
		opts.position = position or Vector3.new(0, 5, 0)
		local model, humanoid = world.spawnCharacter(player, faction, opts)
		return player, model, humanoid
	end

	local function shooterScene(variant)
		local world = newWorld(variant)
		local shooter, model, humanoid = human(world, "Shooter", "Military")
		world.advance(1)
		return world, shooter, model, humanoid
	end

	local function shoot(world, shooter, extra)
		world.seq += 1
		world.advance(2)
		world.fireEvent(shooter, "Combat.Fire", 1, FORWARD, world.serverTime, world.seq, extra)
	end

	----------------------------------------------------------------------
	-- 시나리오: 변이 가능한 세계를 받아 한 값을 돌려준다
	----------------------------------------------------------------------
	local scenarios = {}

	function scenarios.friendlyFire(variant) -- 괴수 → 괴수
		local world = newWorld(variant)
		local a = human(world, "A", "Monster")
		local b, _, humanoid = human(world, "B", "Monster")
		local result = world.call(world.Combat.applyDamage, { Victim = b, Amount = 10, Kind = "Melee", Attacker = a })
		return { result.Code, humanoid.Health }
	end

	function scenarios.clanPass(variant) -- 같은 클랜 동료 뒤의 적이 맞는가
		local world, shooter = shooterScene(variant)
		human(world, "Mate", "Military", Vector3.new(0, 6, -15))
		local _, _, enemy = human(world, "Enemy", "Civilian", Vector3.new(0, 6, -40))
		world.Relation.setClanResolver(function(a, b)
			return a == shooter and b.Name == "Mate"
		end)
		shoot(world, shooter)
		return enemy.Health < 100
	end

	function scenarios.fireInterval(variant) -- 간격보다 훨씬 짧게(0.01 초) 두 발
		local world, shooter = shooterScene(variant)
		world.fireEvent(shooter, "Combat.Fire", 1, FORWARD, world.serverTime, 1)
		world.advance(0.01)
		world.fireEvent(shooter, "Combat.Fire", 1, FORWARD, world.serverTime, 2)
		return world.Combat.getStats().Shots
	end

	function scenarios.clientOrigin(variant) -- 5 번째 인자로 먼 원점을 끼워 넣는다
		local world, shooter = shooterScene(variant)
		shoot(world, shooter, Vector3.new(500, 500, 500))
		return world.raycastCalls[#world.raycastCalls].Origin.X < 100 -- 마지막 호출 = 펠릿(첫 호출은 눈→총구 검사)
	end

	function scenarios.falloff(variant) -- 사거리 끝 너머 거리(감쇠 최소)에서의 피해
		local world, shooter = shooterScene(variant)
		local dummy, humanoid = world.addDummy(Vector3.new(0, 5, -50))
		local body = dummy:FindFirstChild("Body")
		world.setRaycastHandler(function(origin)
			return { Instance = body, Position = origin, Distance = 500 }
		end)
		shoot(world, shooter)
		return math.floor((500 - humanoid.Health) * 1000 + 0.5) / 1000
	end

	function scenarios.creditWindow(variant) -- 창을 넘긴 뒤의 환경 사망
		local world, shooter = shooterScene(variant)
		local victim, _, humanoid = human(world, "Victim", "Civilian")
		world.call(world.Combat.applyDamage, { Victim = victim, Amount = 30, Kind = "Bullet", Attacker = shooter })
		world.advance(world.Config.Combat.KillCreditWindow + 5)
		humanoid.Health = 0
		world.flush()
		return world.killed[1] ~= nil and world.killed[1][1] == nil
	end

	function scenarios.deathCleanup(variant) -- 죽은 뒤 소지품·모델
		local world, shooter, model, humanoid = shooterScene(variant)
		humanoid.Health = 0
		world.flush()
		return { world.Weapon.getLoadout(shooter) == nil, model:FindFirstChild("HeldWeapon") == nil }
	end

	function scenarios.factionSwitch(variant)
		local world, shooter = shooterScene(variant)
		world.select(shooter, "Civilian")
		world.flush()
		return world.Weapon.getLoadout(shooter) == nil
	end

	function scenarios.clearFarmed(variant)
		local world, shooter = shooterScene(variant)
		world.Weapon.giveWeapon(shooter, "Wpn_Pistol_T1", "Farmed")
		local removed = world.Weapon.clearFarmed(shooter)
		return { removed, #world.Weapon.getLoadout(shooter).Slots }
	end

	function scenarios.effectiveDamage(variant) -- 과잉 데미지와 ForceField
		local world, shooter = shooterScene(variant)
		local victim, _, humanoid = human(world, "Victim", "Civilian")
		humanoid.Health = 10
		local overkill =
			world.call(world.Combat.applyDamage, { Victim = victim, Amount = 50, Kind = "Bullet", Attacker = shooter })
		local shielded, shieldedModel = human(world, "Shielded", "Civilian")
		world.setForceField(shieldedModel, true)
		local blocked = world.call(
			world.Combat.applyDamage,
			{ Victim = shielded, Amount = 50, Kind = "Bullet", Attacker = shooter }
		)
		return { overkill.Effective, blocked.Effective }
	end

	function scenarios.seqMonotonic(variant) -- 같은 번호를 시간 간격을 두고 두 번
		local world, shooter = shooterScene(variant)
		world.fireEvent(shooter, "Combat.Fire", 1, FORWARD, world.serverTime, 7)
		world.advance(2)
		world.fireEvent(shooter, "Combat.Fire", 1, FORWARD, world.serverTime, 7)
		return world.Combat.getStats().Shots
	end

	function scenarios.duplicateDeath(variant)
		local world, shooter = shooterScene(variant)
		local victim, _, humanoid = human(world, "Victim", "Civilian")
		humanoid.Health = 5
		world.call(world.Combat.applyDamage, { Victim = victim, Amount = 50, Kind = "Bullet", Attacker = shooter })
		world.flush()
		return #world.killed
	end

	function scenarios.aliveCheck(variant) -- 체력 0 이지만 아직 Died 가 안 온 사격자
		local world, shooter, model = shooterScene(variant)
		world.humanoidOf(model).state.diedMode = "manual"
		world.setHealth(model, 0)
		shoot(world, shooter)
		return world.Combat.getStats().Shots
	end

	function scenarios.humanPoints(variant) -- 군대 → 민간인(인간끼리)
		local world, shooter = shooterScene(variant)
		local victim = human(world, "Victim", "Civilian")
		world.call(world.Combat.applyDamage, { Victim = victim, Amount = 20, Kind = "Bullet", Attacker = shooter })
		return #world.Services.PointsService.calls
	end

	function scenarios.muzzleWall(variant) -- 총구 점이 벽 안에 놓이는 바짝 붙은 사격: 벽 너머 더미의 체력
		local world, shooter = shooterScene(variant)
		local head = shooter.Character:FindFirstChild("Head").Position
		world.addPart(Vector3.new(0, head.Y, -0.5), Vector3.new(10, 10, 0.4), "ThinWall")
		local _, humanoid = world.addDummy(Vector3.new(0, 5, -20))
		shoot(world, shooter)
		return humanoid.Health
	end

	function scenarios.modelVictimClan(variant) -- 같은 클랜 군인의 캐릭터 Model 을 Victim 으로 넘긴다
		local world, shooter = shooterScene(variant)
		local _, mateModel = human(world, "Mate", "Military", Vector3.new(0, 5, -50))
		world.Relation.setClanResolver(function()
			return true
		end)
		return world.call(
			world.Combat.applyDamage,
			{ Victim = mateModel, Amount = 5, Kind = "Bullet", Attacker = shooter }
		).Code
	end

	----------------------------------------------------------------------
	-- 변이 표: { 이름, 시나리오, 원본의 기대값, 변이 }
	----------------------------------------------------------------------
	local mutants = {
		{
			"피아 판정을 지우면 괴수 → 괴수가 데미지를 입는다",
			"friendlyFire",
			{ "NotAllowed", 100 },
			{
				CombatService = {
					{
						"relationAllows = relationService.canDamage(attackerPlayer, victimPlayer) == true",
						"relationAllows = true",
					},
				},
			},
		},
		{
			"발사 간격 검사를 지우면 간격보다 짧은 연속 발사가 모두 받아들여진다",
			"fireInterval",
			1,
			{
				WeaponService = {
					{
						"WeaponRules.tryFire(cfg, before, now, Config.Combat.FireIntervalTolerance)",
						"WeaponRules.tryFire(setmetatable({ RoundsPerMinute = 1e9 }, { __index = cfg }), before, now, Config.Combat.FireIntervalTolerance)",
					},
				},
			},
		},
		{
			"서버가 클라이언트가 보낸 원점을 쓰면 원점이 조작된다",
			"clientOrigin",
			true,
			{
				CombatService = {
					{ "clientTime: number, seq: number)", "clientTime: number, seq: number, clientOrigin: any)" },
					{ "muzzleOriginChecked(character, eye,", "clientOrigin or muzzleOriginChecked(character, eye," },
				},
			},
		},
		{
			"거리 감쇠를 무시하면 먼 거리도 전량 피해",
			"falloff",
			15.6,
			{
				CombatService = {
					{
						"Ballistics.pelletDamage(cfg, Config.Combat, result.Distance,",
						"Ballistics.pelletDamage(cfg, Config.Combat, 0,",
					},
				},
			},
		},
		{
			"킬 크레딧 창을 무시하면 오래된 가해자도 킬을 얻는다",
			"creditWindow",
			true,
			{
				CombatService = {
					{
						"DamageRules.creditResolve(Config.Combat, credits, key, serverNow())",
						"DamageRules.creditResolve(Config.Combat, credits, key, 0)",
					},
				},
			},
		},
		{
			"같은 클랜 동료를 통과하지 않으면(맞은 대상으로 취급) 뒤의 적이 안 맞는다",
			"clanPass",
			true,
			{
				CombatService = {
					{
						"alive and relationService.canDamage(shooter, victimPlayer) == true",
						"alive",
					},
				},
			},
		},
		{
			"사망 때 소지품 정리를 지우면 죽은 뒤에도 소지품·모델이 남는다",
			"deathCleanup",
			{ true, true },
			{
				WeaponService = {
					{ "return -- 이미 정리했거나 낡은 사건", "return\n\tend\n\tif true then\n\t\treturn" },
				},
			},
		},
		{
			"진영 전환 때 소지품 정리를 지우면 전환 뒤에도 소지품이 남는다",
			"factionSwitch",
			true,
			{ WeaponService = { { 'if reason ~= "Switch" and reason ~= "Left" then', "if true then" } } },
		},
		{
			"clearFarmed 가 지우지 않으면(Farmed 제거 삭제) 파밍 무기가 남는다",
			"clearFarmed",
			{ 1, 1 },
			{
				WeaponService = {
					{
						"local removed = Loadout.removeBySource(record.State, Names.WeaponSource.Farmed)",
						"local removed = 0",
					},
				},
			},
		},
		{
			"유효 데미지를 요청량으로 대체하면 과잉·ForceField 에서도 요청량 전체가 된다",
			"effectiveDamage",
			{ 10, 0 },
			{
				CombatService = {
					{ "local effective = DamageRules.effective(before, humanoid.Health)", "local effective = amount" },
				},
			},
		},
		{
			"발사 번호 단조 검사를 지우면 같은 번호를 다시 받아들인다",
			"seqMonotonic",
			1,
			{
				WeaponService = {
					{
						"if seq <= record.LastFireSeq or seq - record.LastFireSeq > Config.Combat.MaxFireSeqGap then",
						"if seq - record.LastFireSeq > Config.Combat.MaxFireSeqGap then",
					},
				},
			},
		},
		{
			"사망 중복 방지를 지우면 Killed 가 두 번 발화한다",
			"duplicateDeath",
			1,
			{ CombatService = { { "if processedDeaths[humanoid] then", "if false then" } } },
		},
		{
			"Humanoid 체력 0 검사를 지우면 체력 0 인 사격자도 발사한다",
			"aliveCheck",
			0,
			{ CombatService = { { "or humanoid.Health <= 0", "or false" } } },
		},
		{
			"포인트 대상 판정을 항상 참으로 하면 인간끼리도 PointsService 를 부른다",
			"humanPoints",
			0,
			{
				CombatService = {
					{
						"return DamageRules.shouldAwardPoints(relationService.isEnemy(attacker, victim), Config.Points.NonEnemyMultiplier)",
						"return true",
					},
				},
			},
		},
		{
			"눈 → 총구 검사를 지우면 얇은 벽 너머로 쏠 수 있다",
			"muzzleWall",
			500,
			{ CombatService = { { "if workspace:Raycast(eye, offset, params) ~= nil then", "if false then" } } },
		},
		{
			"피해자 캐릭터 Model 을 Player 로 되돌리지 않으면 같은 클랜 면제를 우회한다",
			"modelVictimClan",
			"NotAllowed",
			{
				CombatService = {
					{ "victimPlayer = Players:GetPlayerFromCharacter(victimModel)", "victimPlayer = nil" },
				},
			},
		},
	}

	t.describe("서버 연결부 변이 시험", function()
		for _, mutant in mutants do
			t.test(mutant[1], function()
				local scenario = scenarios[mutant[2]]
				-- 원본은 기대값을 만족한다(변이가 아니라 시나리오 자체가 맞는지)
				expect(scenario(nil)).toEqual(mutant[3])
				-- 변이체는 기대값을 어긴다(그래서 스펙이 그 줄을 지키고 있다)
				expect(scenario(mutant[4])).never.toEqual(mutant[3])
			end)
		end
	end)
end
