--!nonstrict
-- 4단계 순수 규칙 Logic/DamageRules 스펙 1/2(계약 docs/stages/stage-4.md §3.3): 적용 판정·진영 상대 배율·유효 데미지·포인트 호출 조건.
-- (킬 크레딧 창·인간 회복은 damagerules_credit.spec.)
-- 사양 문장: "괴수↔인간 적, 괴수↔괴수 항상 데미지 없음, 인간↔인간(군인끼리, 민간인끼리, 군인↔민간인 모두) 공격 가능. 단 같은 클랜이면 데미지 없음."
--           "서버 권한: 데미지는 서버에서만 확정" / 더미 표적은 모든 진영의 적.
-- 피아 표 자체는 RelationService 가 안다 → 이 모듈은 RelationAllows(true/false)를 받아 판정 순서만 책임진다.
return function(t)
	local expect = t.expect
	local DamageRules = t.load("shared/Logic/DamageRules")
	local Combat = t.load("shared/Config/Combat")
	local Names = t.load("shared/Names")
	local Code = DamageRules.Code

	local NIL = {} -- 변경 표에서 "nil 로 만든다" 를 뜻하는 표식

	-- 기본 상황: 플레이어가 살아 있는 다른 플레이어를 총으로 쏜다(피아 판정 허용)
	local function ctx(changes)
		local base = {
			Kind = "Bullet",
			AttackerIsPlayer = true,
			AttackerFaction = "Military",
			VictimIsPlayer = true,
			VictimIsDummy = false,
			VictimAlive = true,
			IsSelf = false,
			RelationAllows = true,
		}
		for key, value in changes or {} do
			if value == NIL then
				base[key] = nil
			else
				base[key] = value
			end
		end
		return base
	end

	local function decide(changes)
		local ok, code = DamageRules.decide(Combat, ctx(changes))
		return { ok, code }
	end

	t.describe(
		"decide: 적용 판정(종류 → 생존 → 자해 → 공격자 없음 → 더미 → 피아)",
		function()
			t.test("피아 판정이 허용하면 적용(인간↔인간·괴수↔인간 공통)", function()
				expect(decide()).toEqual({ true, Code.Ok })
			end)

			t.test(
				"피아 판정이 막으면 NotAllowed(괴수↔괴수·같은 클랜 — RelationAllows = false)",
				function()
					expect(decide({ RelationAllows = false })).toEqual({ false, Code.NotAllowed })
					expect(decide({ RelationAllows = false, AttackerFaction = "Monster", Kind = "Melee" })).toEqual({
						false,
						Code.NotAllowed,
					})
				end
			)

			t.test(
				"데미지 종류는 Names.DamageKind 전부 허용되고, 모르는 종류는 InvalidKind",
				function()
					for _, kind in Names.DamageKind do
						expect(decide({ Kind = kind })[2]).toBe(Code.Ok)
					end
					for _, bad in { "Laser", "", "bullet" } do
						expect(decide({ Kind = bad })).toEqual({ false, Code.InvalidKind })
					end
					expect(decide({ Kind = 5 })).toEqual({ false, Code.InvalidKind })
					expect(decide({ Kind = false })).toEqual({ false, Code.InvalidKind })
				end
			)

			t.test("죽은 대상은 VictimDead", function()
				expect(decide({ VictimAlive = false })).toEqual({ false, Code.VictimDead })
			end)

			t.test("더미 표적은 모든 진영의 적: 피아 판정이 막아도 적용", function()
				for _, faction in { "Monster", "Military", "Civilian" } do
					expect(decide({
						VictimIsDummy = true,
						VictimIsPlayer = false,
						AttackerFaction = faction,
						RelationAllows = false,
					})).toEqual({ true, Code.Ok })
				end
			end)

			t.test("더미라도 죽었으면 VictimDead", function()
				expect(decide({ VictimIsDummy = true, VictimAlive = false })).toEqual({ false, Code.VictimDead })
			end)

			-- 자해: RelationService.canDamage(a, a) 는 항상 false → 종류별로 SelfDamageKinds 가 정한다(피아 판정과 무관)
			for _, case in
				{
					{ "Bullet", false },
					{ "Heavy", false },
					{ "Melee", false },
					{ "Explosion", true },
					{ "Environment", true },
				}
			do
				t.test(string.format("자해(%s): %s", case[1], if case[2] then "허용" else "SelfBlocked"), function()
					local expected = if case[2] then { true, Code.Ok } else { false, Code.SelfBlocked }
					expect(decide({ IsSelf = true, Kind = case[1], RelationAllows = false })).toEqual(expected)
					expect(decide({ IsSelf = true, Kind = case[1], RelationAllows = true })).toEqual(expected)
				end)
			end

			-- 공격자 없음: 환경 피해만. 그 밖의 종류는 피아 판정을 우회하는 호출 실수로 보고 거절
			for _, case in
				{
					{ "Environment", true },
					{ "Bullet", false },
					{ "Heavy", false },
					{ "Melee", false },
					{ "Explosion", false },
				}
			do
				t.test(
					string.format("공격자 없음(%s): %s", case[1], if case[2] then "허용" else "NoAttacker"),
					function()
						local expected = if case[2] then { true, Code.Ok } else { false, Code.NoAttacker }
						expect(decide({
							AttackerIsPlayer = false,
							AttackerFaction = NIL,
							Kind = case[1],
							RelationAllows = false,
						})).toEqual(expected)
					end
				)
			end

			t.test(
				"플레이어 없는 공격자라도 진영이 있으면(방공 포탑 등) 공격자 있음 → 피아 판정을 따른다",
				function()
					expect(decide({ AttackerIsPlayer = false, AttackerFaction = "Military", RelationAllows = true })).toEqual({
						true,
						Code.Ok,
					})
					expect(decide({ AttackerIsPlayer = false, AttackerFaction = "Military", RelationAllows = false })).toEqual({
						false,
						Code.NotAllowed,
					})
				end
			)

			-- 순서: 앞 단계의 실패가 뒤 단계 조건보다 우선한다
			t.test("순서: InvalidKind > VictimDead > 자해 > 공격자 없음 > 더미 > 피아", function()
				-- 모르는 종류 + 죽음 → InvalidKind
				expect(decide({ Kind = "X", VictimAlive = false })[2]).toBe(Code.InvalidKind)
				-- 죽음 + 자해 가능 종류 → VictimDead
				expect(decide({ Kind = "Environment", IsSelf = true, VictimAlive = false })[2]).toBe(Code.VictimDead)
				-- 자해 + 공격자 없음 → 자해 규칙이 먼저(Bullet 은 SelfBlocked)
				expect(decide({ IsSelf = true, AttackerIsPlayer = false, AttackerFaction = NIL })[2]).toBe(
					Code.SelfBlocked
				)
				-- 공격자 없음 + 더미 → 공격자 없음 규칙이 먼저(Bullet 은 NoAttacker)
				expect(decide({ AttackerIsPlayer = false, AttackerFaction = NIL, VictimIsDummy = true })[2]).toBe(
					Code.NoAttacker
				)
			end)

			t.test(
				"설정이 SelfDamageKinds 에 없는 종류는 InvalidKind(표가 허용 종류의 기준)",
				function()
					local cfg = table.clone(Combat)
					cfg.SelfDamageKinds = { Bullet = false }
					local ok, code = DamageRules.decide(cfg, ctx({ Kind = "Melee" }))
					expect({ ok, code }).toEqual({ false, Code.InvalidKind })
				end
			)
		end
	)

	t.describe("sanitizeAmount · finalAmount: 정리한 양 × 진영 상대 배율", function()
		t.test("숫자가 아니거나 NaN·무한대·0 이하는 0", function()
			for _, bad in { "5", true, {}, 0 / 0, math.huge, -math.huge, 0, -1, -0.001 } do
				expect(DamageRules.sanitizeAmount(Combat, bad)).toBe(0)
			end
			expect(DamageRules.sanitizeAmount(Combat, nil)).toBe(0)
		end)

		t.test(
			"정상 값은 그대로, MaxDamagePerRequest 를 넘으면 그 값으로 자른다(경계 포함)",
			function()
				expect(DamageRules.sanitizeAmount(Combat, 26)).toBe(26)
				expect(DamageRules.sanitizeAmount(Combat, 0.001)).toBe(0.001)
				expect(DamageRules.sanitizeAmount(Combat, Combat.MaxDamagePerRequest)).toBe(Combat.MaxDamagePerRequest)
				expect(DamageRules.sanitizeAmount(Combat, Combat.MaxDamagePerRequest + 1)).toBe(
					Combat.MaxDamagePerRequest
				)
				expect(DamageRules.sanitizeAmount(Combat, 1e300)).toBe(Combat.MaxDamagePerRequest)
			end
		)

		local cfg = table.clone(Combat)
		cfg.VersusMultiplier = {
			Military = { Monster = 0.5, Civilian = 1.5 },
			Civilian = { Monster = 0.25 },
			Monster = { Military = 2, Civilian = -1 },
			Broken = { Military = 0 / 0, Civilian = math.huge },
		}
		cfg.DummyMultiplier = 3

		t.test("versusMultiplier: [공격자 진영][피해자 진영] 표를 따른다", function()
			expect(DamageRules.versusMultiplier(cfg, "Military", "Monster", false)).toBe(0.5)
			expect(DamageRules.versusMultiplier(cfg, "Military", "Civilian", false)).toBe(1.5)
			expect(DamageRules.versusMultiplier(cfg, "Monster", "Military", false)).toBe(2)
		end)

		t.test("더미 표적이면 DummyMultiplier(진영 표와 무관)", function()
			expect(DamageRules.versusMultiplier(cfg, "Military", "Monster", true)).toBe(3)
			expect(DamageRules.versusMultiplier(cfg, nil, nil, true)).toBe(3)
		end)

		t.test("진영이 nil 이거나 표에 없으면 1", function()
			expect(DamageRules.versusMultiplier(cfg, nil, "Monster", false)).toBe(1)
			expect(DamageRules.versusMultiplier(cfg, "Military", nil, false)).toBe(1)
			expect(DamageRules.versusMultiplier(cfg, "Nobody", "Monster", false)).toBe(1)
			expect(DamageRules.versusMultiplier(cfg, "Civilian", "Military", false)).toBe(1)
		end)

		t.test("음수·NaN·무한대 설정은 0(피해가 회복으로 바뀌거나 폭주하지 않게)", function()
			expect(DamageRules.versusMultiplier(cfg, "Monster", "Civilian", false)).toBe(0)
			expect(DamageRules.versusMultiplier(cfg, "Broken", "Military", false)).toBe(0)
			expect(DamageRules.versusMultiplier(cfg, "Broken", "Civilian", false)).toBe(0)
			local badDummy = table.clone(cfg)
			badDummy.DummyMultiplier = -2
			expect(DamageRules.versusMultiplier(badDummy, "Military", "Monster", true)).toBe(0)
		end)

		t.test("기본 Config 는 모든 진영 쌍이 1.0 이라 양이 그대로다", function()
			for attacker, row in Combat.VersusMultiplier do
				for victim in row do
					expect(DamageRules.finalAmount(Combat, 40, attacker, victim, false)).toBe(40)
				end
			end
			expect(DamageRules.finalAmount(Combat, 40, "Military", "Monster", true)).toBe(40 * Combat.DummyMultiplier)
		end)

		t.test("finalAmount = 정리한 양 × 배율 (자르기가 먼저)", function()
			expect(DamageRules.finalAmount(cfg, 40, "Military", "Monster", false)).toBe(20)
			expect(DamageRules.finalAmount(cfg, 1e9, "Military", "Monster", false)).toBe(
				Combat.MaxDamagePerRequest * 0.5
			)
			expect(DamageRules.finalAmount(cfg, 40, "Military", "Monster", true)).toBe(120)
		end)

		t.test("finalAmount 는 항상 0 이상 유한: 나쁜 양·나쁜 배율 → 0", function()
			expect(DamageRules.finalAmount(cfg, -5, "Military", "Monster", false)).toBe(0)
			expect(DamageRules.finalAmount(cfg, 0 / 0, "Military", "Monster", false)).toBe(0)
			expect(DamageRules.finalAmount(cfg, "9", "Military", "Monster", false)).toBe(0)
			expect(DamageRules.finalAmount(cfg, 40, "Broken", "Military", false)).toBe(0)
			local overflow = table.clone(cfg)
			overflow.VersusMultiplier = { Military = { Monster = 1e308 } }
			overflow.MaxDamagePerRequest = 1e308
			expect(DamageRules.finalAmount(overflow, 1e308, "Military", "Monster", false)).toBe(0)
		end)
	end)

	t.describe("effective: 유효 데미지 = 적용 전후 체력 차(과잉·ForceField 제외)", function()
		for _, case in
			{
				{ "일반 피해", 100, 60, 40 },
				{ "과잉 피해는 남은 체력만큼(체력이 0 아래로 안 내려간다)", 10, 0, 10 },
				{ "ForceField 등으로 안 깎이면 0", 100, 100, 0 },
				{ "회복(체력이 늘어남)은 0", 50, 70, 0 },
				{ "소수점", 100, 99.5, 0.5 },
				{ "NaN → 0", 0 / 0, 50, 0 },
				{ "무한대 → 0", 100, -math.huge, 0 },
			}
		do
			t.test(case[1], function()
				expect(DamageRules.effective(case[2], case[3])).toBe(case[4])
			end)
		end
	end)

	t.describe(
		"shouldAwardPoints: 적이거나 비적 배율이 0 보다 클 때만 포인트 적립을 호출한다",
		function()
			for _, case in
				{
					{ true, 0, true },
					{ true, 0.5, true },
					{ false, 0, false }, -- 인간↔인간 기본(NonEnemyMultiplier = 0): 호출 안 함
					{ false, -1, false },
					{ false, 0 / 0, false },
					{ false, math.huge, false },
					{ false, 0.25, true },
				}
			do
				t.test(
					string.format(
						"isEnemy=%s, 비적 배율=%s → %s",
						tostring(case[1]),
						tostring(case[2]),
						tostring(case[3])
					),
					function()
						expect(DamageRules.shouldAwardPoints(case[1], case[2])).toBe(case[3])
					end
				)
			end
		end
	)
end
