--!nonstrict
-- CombatService.applyDamage 시뮬레이션 스펙: 데미지 단일 창구의 순서·결과 코드·피아·자해·진영 상대 배율·유효 데미지·시그널·사망 한 번·킬 크레딧.
-- 계약: docs/stages/stage-4.md §3.7(applyDamage ①~⑦, Humanoid.Died 처리), §8, §9.2 / D-084, D-088, D-089.
-- 사양 문장: "피아 판정: 괴수↔인간 적, 괴수↔괴수 항상 데미지 없음, 인간↔인간(군인끼리, 민간인끼리, 군인↔민간인 모두) 공격 가능. 단 같은 클랜이면 데미지 없음." /
--   "같은 클랜끼리는 데미지가 없다." / "서버 권한: 데미지는 서버에서만 확정한다."
return function(t)
	local ServiceWorld = require("../../support/ServiceWorld")
	local MapWorld = require("../../support/MapWorld")
	local Vector3 = MapWorld.Vector3
	local expect = t.expect

	local function newWorld(extraConfig)
		local world = ServiceWorld.new({
			services = { "FactionService", "RelationService", "CombatService" },
			combat = { fakes = { "SpawnService", "PointsService" } },
			config = extraConfig,
		})
		expect(world.init()).toBeNil()
		world.Combat = world.Services.CombatService
		world.damaged, world.killed = {}, {}
		world.Combat.Damaged:Connect(function(attacker, victim, amount, effective, kind, info)
			table.insert(world.damaged, { attacker, victim, amount, effective, kind, info })
		end)
		world.Combat.Killed:Connect(function(killer, victim, kind)
			table.insert(world.killed, { killer, victim, kind })
		end)
		return world
	end

	local function human(world, name, faction, opts)
		local player = world.addPlayer(name)
		opts = opts or {}
		opts.position = opts.position or Vector3.new(0, 5, 0)
		local model, humanoid = world.spawnCharacter(player, faction, opts)
		return player, model, humanoid
	end

	local function apply(world, req)
		return world.call(world.Combat.applyDamage, req)
	end

	local function newActors()
		local world = newWorld()
		local a = {}
		a.world = world
		a.M1, a.M1Model, a.M1Humanoid = human(world, "M1", "Military")
		a.M2, a.M2Model, a.M2Humanoid = human(world, "M2", "Military")
		a.C1, a.C1Model, a.C1Humanoid = human(world, "C1", "Civilian")
		a.C2, a.C2Model, a.C2Humanoid = human(world, "C2", "Civilian")
		a.MON1, a.MON1Model, a.MON1Humanoid = human(world, "MON1", "Monster")
		a.MON2, a.MON2Model, a.MON2Humanoid = human(world, "MON2", "Monster")
		a.Dummy, a.DummyHumanoid = world.addDummy(Vector3.new(50, 5, 0))
		-- 진영을 고르지 않은 플레이어(캐릭터만 있다)
		a.U = world.addPlayer("U")
		a.UModel, a.UHumanoid = world.addCharacter(a.U, {})
		return a
	end

	t.describe("요청 형식 검증(①)과 결과 코드", function()
		local a = newActors()
		local world = a.world

		local invalid = {
			{ "req 가 표가 아니다", "문자열" },
			{ "Victim 이 없다", { Amount = 5, Kind = "Bullet", Attacker = a.M1 } },
			{
				"Victim 이 Player·Model 이 아니다",
				{ Victim = "C1", Amount = 5, Kind = "Bullet", Attacker = a.M1 },
			},
			{
				"Humanoid 없는 Model",
				{ Victim = world.newInstance("Model", "Empty"), Amount = 5, Kind = "Bullet", Attacker = a.M1 },
			},
			{ "Amount 가 숫자가 아니다", { Victim = a.C1, Amount = "5", Kind = "Bullet", Attacker = a.M1 } },
			{
				"Kind 가 Names.DamageKind 가 아니다",
				{ Victim = a.C1, Amount = 5, Kind = "Laser", Attacker = a.M1 },
			},
			{ "Kind 가 없다", { Victim = a.C1, Amount = 5, Attacker = a.M1 } },
			{ "Attacker 가 Player 가 아니다", { Victim = a.C1, Amount = 5, Kind = "Bullet", Attacker = "M1" } },
			{
				"AttackerFaction 이 문자열이 아니다",
				{ Victim = a.C1, Amount = 5, Kind = "Bullet", AttackerFaction = 3 },
			},
		}
		for _, case in invalid do
			t.test("Invalid: " .. case[1], function()
				local result = apply(world, case[2])
				expect(result.Applied).toBe(false)
				expect(result.Code).toBe("Invalid")
				expect(result.Effective).toBe(0)
				expect(result.Killed).toBe(false)
			end)
		end

		t.test("NoHumanoid: 캐릭터가 없는 플레이어", function()
			local nobody = world.addPlayer("Nobody")
			expect(apply(world, { Victim = nobody, Amount = 5, Kind = "Bullet", Attacker = a.M1 }).Code).toBe(
				"NoHumanoid"
			)
		end)

		t.test("NoEffect: 피해량이 0·음수·NaN 이면 체력은 그대로", function()
			for _, amount in { 0, -5, 0 / 0 } do
				local result = apply(world, { Victim = a.C1, Amount = amount, Kind = "Bullet", Attacker = a.M1 })
				expect(result.Code).toBe("NoEffect")
				expect(result.Applied).toBe(false)
			end
			expect(a.C1Humanoid.Health).toBe(100)
			expect(#world.humanoidCalls).toBe(0)
		end)

		t.test("피해량은 MaxDamagePerRequest 로 잘린다", function()
			local capped = newWorld({
				Combat = function(section)
					section.MaxDamagePerRequest = 40
				end,
			})
			local m = human(capped, "M", "Military")
			local c, _, humanoid = human(capped, "C", "Civilian")
			local result = apply(capped, { Victim = c, Amount = 1e9, Kind = "Bullet", Attacker = m })
			expect(result.Effective).toBe(40)
			expect(humanoid.Health).toBe(60)
		end)
	end)

	t.describe("피아·자해·공격자 없음(③)", function()
		local a = newActors()
		local world = a.world

		-- { 이름, 공격자(액터 키 또는 nil), 피해자(액터 키), 종류, 기대 코드, AttackerFaction }
		local rows = {
			{ "군대 → 민간인", "M1", "C1", "Bullet", "Ok" },
			{ "민간인 → 민간인", "C1", "C2", "Bullet", "Ok" },
			{ "군대 → 군대(군인끼리)", "M1", "M2", "Bullet", "Ok" },
			{ "괴수 → 인간", "MON1", "M1", "Melee", "Ok" },
			{ "인간 → 괴수", "C1", "MON1", "Bullet", "Ok" },
			{ "괴수 → 괴수는 항상 데미지 없음", "MON1", "MON2", "Melee", "NotAllowed" },
			{ "진영을 고르지 않은 공격자는 데미지 없음", "U", "M1", "Bullet", "NotAllowed" },
			{ "진영을 고르지 않은 피해자는 데미지 없음", "M1", "U", "Bullet", "NotAllowed" },
			{ "자해 Bullet 은 막는다", "M1", "M1", "Bullet", "SelfBlocked" },
			{ "자해 Heavy 는 막는다", "M1", "M1", "Heavy", "SelfBlocked" },
			{ "자해 Melee 는 막는다", "MON1", "MON1", "Melee", "SelfBlocked" },
			{ "자해 Explosion 은 받는다(포인트·킬 크레딧 없음)", "M1", "M1", "Explosion", "Ok" },
			{ "자해 Environment 는 받는다", "C1", "C1", "Environment", "Ok" },
			{ "공격자 없는 Environment 는 받는다", nil, "C2", "Environment", "Ok" },
			{ "공격자 없는 Bullet 은 NoAttacker", nil, "C2", "Bullet", "NoAttacker" },
			{ "공격자 없는 Heavy 는 NoAttacker", nil, "C2", "Heavy", "NoAttacker" },
			{ "공격자 없는 Explosion 은 NoAttacker", nil, "C2", "Explosion", "NoAttacker" },
			{ "더미는 모든 진영의 적(군대)", "M1", "Dummy", "Bullet", "Ok" },
			{ "더미는 모든 진영의 적(괴수)", "MON1", "Dummy", "Melee", "Ok" },
			{ "공격자 없는 Bullet 은 더미에게도 NoAttacker", nil, "Dummy", "Bullet", "NoAttacker" },
			{ "AttackerFaction 만 있는 군대 포탑 → 괴수", "FactionMilitary", "MON1", "Heavy", "Ok" },
			{
				"AttackerFaction 만 있는 군대 포탑 → 민간인(인간끼리)",
				"FactionMilitary",
				"C1",
				"Bullet",
				"Ok",
			},
			{
				"AttackerFaction 이 괴수인 공격 → 괴수는 데미지 없음",
				"FactionMonster",
				"MON1",
				"Melee",
				"NotAllowed",
			},
		}
		for _, row in rows do
			t.test(row[1], function()
				local request = { Amount = 1, Kind = row[4] }
				local victimKey = row[3]
				if victimKey == "Dummy" then
					request.Victim = a.Dummy
				elseif victimKey == "U" then
					request.Victim = a.U
				else
					request.Victim = a[victimKey]
				end
				local attackerKey = row[2]
				if attackerKey ~= nil and string.sub(attackerKey, 1, 7) == "Faction" then
					request.AttackerFaction = string.sub(attackerKey, 8)
				elseif attackerKey ~= nil then
					request.Attacker = a[attackerKey]
				end
				local result = apply(world, request)
				expect(result.Code).toBe(row[5])
				expect(result.Applied).toBe(row[5] == "Ok")
				expect(result.Effective > 0).toBe(row[5] == "Ok")
			end)
		end

		t.test(
			"같은 클랜이면 군인끼리도 NotAllowed(체력 변화 없음). 클랜이 달라지면 다시 Ok",
			function()
				local before = a.M2Humanoid.Health
				world.Relation.setClanResolver(function()
					return true
				end)
				local result = apply(world, { Victim = a.M2, Amount = 5, Kind = "Bullet", Attacker = a.M1 })
				expect(result.Code).toBe("NotAllowed")
				expect(a.M2Humanoid.Health).toBe(before)
				world.Relation.setClanResolver(function()
					return false
				end)
				expect(apply(world, { Victim = a.M2, Amount = 5, Kind = "Bullet", Attacker = a.M1 }).Code).toBe("Ok")
			end
		)

		t.test(
			"같은 클랜이어도 괴수 ↔ 인간은 데미지가 들어간다(ClanProtected 칸이 아니다)",
			function()
				world.Relation.setClanResolver(function()
					return true
				end)
				expect(apply(world, { Victim = a.M1, Amount = 5, Kind = "Melee", Attacker = a.MON1 }).Code).toBe("Ok")
				world.Relation.setClanResolver(nil)
			end
		)

		t.test("죽은 대상은 VictimDead", function()
			local dead, _, humanoid = human(world, "Dead", "Civilian")
			humanoid.Health = 0
			world.flush()
			expect(apply(world, { Victim = dead, Amount = 5, Kind = "Environment" }).Code).toBe("VictimDead")
		end)
	end)

	t.describe(
		"피해자를 플레이어 캐릭터 Model 로 넘겨도 Player 와 같은 길을 탄다(②)",
		function()
			t.test("같은 클랜 면제: Model 로 넘겨도 NotAllowed(체력 변화 없음)", function()
				local a = newActors()
				local world = a.world
				world.Relation.setClanResolver(function()
					return true
				end)
				local before = a.M2Humanoid.Health
				local result = apply(world, { Victim = a.M2Model, Amount = 5, Kind = "Bullet", Attacker = a.M1 })
				expect(result.Code).toBe("NotAllowed")
				expect(a.M2Humanoid.Health).toBe(before)
				expect(#world.damaged).toBe(0)
			end)

			t.test(
				"자해 표: 자기 캐릭터 Model 을 Bullet·Heavy 로 넘기면 SelfBlocked, Explosion 은 받는다",
				function()
					local a = newActors()
					local world = a.world
					expect(apply(world, { Victim = a.M1Model, Amount = 5, Kind = "Bullet", Attacker = a.M1 }).Code).toBe(
						"SelfBlocked"
					)
					expect(apply(world, { Victim = a.M1Model, Amount = 5, Kind = "Heavy", Attacker = a.M1 }).Code).toBe(
						"SelfBlocked"
					)
					expect(apply(world, { Victim = a.M1Model, Amount = 5, Kind = "Explosion", Attacker = a.M1 }).Code).toBe(
						"Ok"
					)
				end
			)

			t.test(
				"Damaged·Killed 의 victim 은 Player, 포인트·킬 크레딧·회복 지연도 Player 로 넘길 때와 같다",
				function()
					local a = newActors()
					local world = a.world
					local points = world.Services.PointsService
					a.MON1Humanoid.Health = 10
					local result = apply(world, { Victim = a.MON1Model, Amount = 50, Kind = "Bullet", Attacker = a.M1 })
					expect(result.Applied).toBe(true)
					expect(result.Killed).toBe(true)
					expect(world.damaged[1][2] == a.MON1).toBe(true)
					expect(world.killed[1][1] == a.M1).toBe(true)
					expect(world.killed[1][2] == a.MON1).toBe(true)
					expect(#points.damages).toBe(1) -- awardDamage(공격자, 피해자 Player, 유효 데미지)
					expect(points.damages[1].Player == a.M1).toBe(true)
					expect(points.damages[1].Victim == a.MON1).toBe(true)
					expect(#points.kills).toBe(1)
					expect(points.kills[1].Victim == a.MON1).toBe(true)
				end
			)
		end
	)

	t.describe("진영 상대 배율·유효 데미지(④⑤)", function()
		t.test(
			"VersusMultiplier[공격자][피해자] 와 DummyMultiplier 를 모든 종류에 곱한다. Damaged.amount 는 배율 적용 후",
			function()
				local world = newWorld({
					Combat = function(section)
						section.VersusMultiplier.Military.Monster = 0.5
						section.VersusMultiplier.Monster.Civilian = 3
						section.DummyMultiplier = 2
					end,
				})
				local military = human(world, "M", "Military")
				local monster, _, monsterHumanoid = human(world, "Mon", "Monster")
				local civilian, _, civilianHumanoid = human(world, "C", "Civilian")
				local dummy, dummyHumanoid = world.addDummy(Vector3.new(50, 5, 0))
				monsterHumanoid.MaxHealth = 1000
				monsterHumanoid.Health = 1000
				expect(apply(world, { Victim = monster, Amount = 20, Kind = "Bullet", Attacker = military }).Effective).toBe(
					10
				)
				expect(apply(world, { Victim = monster, Amount = 20, Kind = "Heavy", Attacker = military }).Effective).toBe(
					10
				)
				expect(monsterHumanoid.Health).toBe(980)
				expect(apply(world, { Victim = civilian, Amount = 10, Kind = "Melee", Attacker = monster }).Effective).toBe(
					30
				)
				expect(civilianHumanoid.Health).toBe(70)
				expect(apply(world, { Victim = dummy, Amount = 10, Kind = "Bullet", Attacker = military }).Effective).toBe(
					20
				)
				expect(dummyHumanoid.Health).toBe(480)
				expect(world.damaged[1][3]).toBe(10)
				expect(world.damaged[#world.damaged][3]).toBe(20)
			end
		)

		t.test("배율이 0 이면 NoEffect", function()
			local world = newWorld({
				Combat = function(section)
					section.VersusMultiplier.Military.Civilian = 0
				end,
			})
			local military = human(world, "M", "Military")
			local civilian = human(world, "C", "Civilian")
			expect(apply(world, { Victim = civilian, Amount = 10, Kind = "Bullet", Attacker = military }).Code).toBe(
				"NoEffect"
			)
		end)

		t.test("유효 데미지 = 적용 전후 체력 차: 과잉 데미지는 제외", function()
			local world = newWorld()
			local m = human(world, "M", "Military")
			local c, _, humanoid = human(world, "C", "Civilian")
			humanoid.Health = 10
			local result = apply(world, { Victim = c, Amount = 50, Kind = "Bullet", Attacker = m })
			expect(result.Effective).toBe(10)
			expect(result.Killed).toBe(true)
			expect(world.damaged[1][3]).toBe(50) -- amount 는 배율 적용 후 요청량
			expect(world.damaged[1][4]).toBe(10) -- effective 는 실제로 깎인 체력
		end)

		t.test(
			"ForceField 처럼 TakeDamage 가 깎지 않으면 유효 0: Damaged·크레딧·킬이 없다(Applied 는 true)",
			function()
				local world = newWorld()
				local m = human(world, "M", "Military")
				local c, model, humanoid = human(world, "C", "Civilian")
				world.setForceField(model, true)
				local result = apply(world, { Victim = c, Amount = 500, Kind = "Bullet", Attacker = m })
				expect(result.Applied).toBe(true)
				expect(result.Effective).toBe(0)
				expect(result.Killed).toBe(false)
				expect(humanoid.Health).toBe(100)
				expect(#world.damaged).toBe(0)
				expect(#world.killed).toBe(0)
				expect(#world.humanoidCalls).toBe(1) -- 직접 Health 대입이 아니라 TakeDamage 로만 적용한다
				expect(world.humanoidCalls[1].ForceField).toBe(true)
			end
		)
	end)

	t.describe("시그널 인자", function()
		t.test(
			"Damaged(attacker, victim, amount, effective, kind, info) — 플레이어 피해자는 Player, 더미는 Model",
			function()
				local a = newActors()
				local world = a.world
				apply(world, {
					Victim = a.C1,
					Amount = 12,
					Kind = "Bullet",
					Attacker = a.M1,
					Source = "Wpn_Rifle_T1",
					HitPos = Vector3.new(1, 2, 3),
					Headshot = true,
				})
				local event = world.damaged[1]
				expect(event[1] == a.M1).toBe(true)
				expect(event[2] == a.C1).toBe(true)
				expect(event[3]).toBe(12)
				expect(event[4]).toBe(12)
				expect(event[5]).toBe("Bullet")
				expect(event[6].Source).toBe("Wpn_Rifle_T1")
				expect(event[6].HitPos == Vector3.new(1, 2, 3)).toBe(true)
				expect(event[6].Headshot).toBe(true)
				apply(world, { Victim = a.Dummy, Amount = 5, Kind = "Bullet", Attacker = a.M1 })
				expect(world.damaged[2][2] == a.Dummy).toBe(true)
				expect(world.damaged[2][6].Headshot).toBe(false)
			end
		)

		t.test("처치: Killed(killer, victim, kind) 한 번과 Killed 결과, 더미는 Model", function()
			local a = newActors()
			local world = a.world
			a.C1Humanoid.Health = 5
			local result = apply(world, { Victim = a.C1, Amount = 50, Kind = "Heavy", Attacker = a.M1 })
			expect(result.Killed).toBe(true)
			expect(#world.killed).toBe(1)
			expect(world.killed[1][1] == a.M1).toBe(true)
			expect(world.killed[1][2] == a.C1).toBe(true)
			expect(world.killed[1][3]).toBe("Heavy")
			a.DummyHumanoid.Health = 5
			apply(world, { Victim = a.Dummy, Amount = 50, Kind = "Bullet", Attacker = a.M1 })
			expect(world.killed[2][2] == a.Dummy).toBe(true)
			expect(world.Combat.getStats().Kills).toBe(2)
		end)
	end)

	t.describe(
		"사망은 한 번만 처리한다(applyDamage 가 먼저, Humanoid.Died 는 defer 후 중복 건너뜀)",
		function()
			for _, mode in { "immediate", "deferred" } do
				t.test("Died " .. mode .. ": applyDamage 로 죽여도 Killed 는 한 번", function()
					local world = newWorld()
					local m = human(world, "M", "Military")
					local c, _, humanoid = human(world, "C", "Civilian", { diedMode = mode })
					humanoid.Health = 5
					apply(world, { Victim = c, Amount = 50, Kind = "Bullet", Attacker = m })
					world.flush()
					expect(#world.killed).toBe(1)
					expect(world.Combat.getStats().Kills).toBe(1)
				end)

				t.test(
					"Died "
						.. mode
						.. ": applyDamage 를 거치지 않은 사망(낙하·환경)도 크레딧 창 안의 가해자에게 귀속한다",
					function()
						local world = newWorld()
						local m = human(world, "M", "Military")
						local c, _, humanoid = human(world, "C", "Civilian", { diedMode = mode })
						apply(world, { Victim = c, Amount = 30, Kind = "Bullet", Attacker = m })
						world.advance(3)
						humanoid.Health = 0 -- 환경 사망: 직접 체력 0
						world.flush()
						expect(#world.killed).toBe(1)
						expect(world.killed[1][1] == m).toBe(true)
						expect(world.killed[1][2] == c).toBe(true)
						expect(world.killed[1][3]).toBe("Bullet") -- 크레딧 기록의 종류
					end
				)
			end

			t.test(
				"applyDamage 가 죽인 뒤 같은 Humanoid 에 또 applyDamage 하면 VictimDead(킬 중복 없음)",
				function()
					local world = newWorld()
					local m = human(world, "M", "Military")
					local c, _, humanoid = human(world, "C", "Civilian")
					humanoid.Health = 5
					apply(world, { Victim = c, Amount = 50, Kind = "Bullet", Attacker = m })
					expect(apply(world, { Victim = c, Amount = 50, Kind = "Bullet", Attacker = m }).Code).toBe(
						"VictimDead"
					)
					expect(#world.killed).toBe(1)
				end
			)
		end
	)

	t.describe(
		"킬 크레딧: 마지막으로 의미 있는 피해를 준 플레이어에게 창 안에서만",
		function()
			local function scene(extraConfig)
				local world = newWorld(extraConfig)
				local a = human(world, "A", "Military")
				local b = human(world, "B", "Military")
				local victim, _, humanoid = human(world, "V", "Civilian")
				return world, a, b, victim, humanoid
			end

			t.test("마지막 가해자가 킬을 얻는다(마지막 일격이 환경이어도)", function()
				local world, a, b, victim, humanoid = scene()
				apply(world, { Victim = victim, Amount = 30, Kind = "Bullet", Attacker = a })
				world.advance(2)
				apply(world, { Victim = victim, Amount = 30, Kind = "Bullet", Attacker = b })
				world.advance(2)
				humanoid.Health = 3
				apply(world, { Victim = victim, Amount = 99, Kind = "Environment" })
				expect(world.killed[1][1] == b).toBe(true)
				expect(world.killed[1][3]).toBe("Environment") -- applyDamage 경로는 마지막 일격의 종류
			end)

			t.test("KillCreditWindow 가 지나면 킬러는 nil(귀속하지 않는다)", function()
				local world, a, _, victim, humanoid = scene()
				apply(world, { Victim = victim, Amount = 30, Kind = "Bullet", Attacker = a })
				world.advance(world.Config.Combat.KillCreditWindow + 1)
				humanoid.Health = 0
				world.flush()
				expect(#world.killed).toBe(1)
				expect(world.killed[1][1]).toBeNil()
				expect(world.killed[1][3]).toBe("Environment")
			end)

			t.test("창의 경계(정확히 KillCreditWindow 초)는 아직 귀속한다", function()
				local world, a, _, victim, humanoid = scene()
				apply(world, { Victim = victim, Amount = 30, Kind = "Bullet", Attacker = a })
				world.advance(world.Config.Combat.KillCreditWindow)
				humanoid.Health = 0
				world.flush()
				expect(world.killed[1][1] == a).toBe(true)
			end)

			t.test(
				"의미 없는 피해(유효 데미지 < MeaningfulDamageMin)는 크레딧을 덮지 않는다",
				function()
					local world, a, b, victim, humanoid = scene()
					apply(world, { Victim = victim, Amount = 30, Kind = "Bullet", Attacker = a })
					apply(world, {
						Victim = victim,
						Amount = world.Config.Combat.MeaningfulDamageMin - 0.5,
						Kind = "Bullet",
						Attacker = b,
					})
					humanoid.Health = 0
					world.flush()
					expect(world.killed[1][1] == a).toBe(true)
				end
			)

			t.test("자해(Explosion)는 크레딧을 만들지 않는다", function()
				local world, _, _, victim, humanoid = scene()
				apply(world, { Victim = victim, Amount = 30, Kind = "Explosion", Attacker = victim })
				expect(#world.damaged).toBe(1)
				humanoid.Health = 0
				world.flush()
				expect(world.killed[1][1]).toBeNil()
			end)

			t.test("킬러가 나간 뒤의 사망은 귀속하지 않는다", function()
				local world, a, _, victim, humanoid = scene()
				apply(world, { Victim = victim, Amount = 30, Kind = "Bullet", Attacker = a })
				world.removePlayer(a)
				humanoid.Health = 0
				world.flush()
				expect(#world.killed).toBe(1)
				expect(world.killed[1][1]).toBeNil()
			end)

			t.test("새 캐릭터(리스폰)는 이전 캐릭터의 크레딧을 물려받지 않는다", function()
				local world, a, _, victim, humanoid = scene()
				apply(world, { Victim = victim, Amount = 30, Kind = "Bullet", Attacker = a })
				humanoid.Health = 0
				world.flush()
				local _, fresh = world.spawnCharacter(victim, "Civilian", { skipSelect = true })
				fresh.Health = 0
				world.flush()
				expect(#world.killed).toBe(2)
				expect(world.killed[2][1]).toBeNil()
			end)
		end
	)
end
