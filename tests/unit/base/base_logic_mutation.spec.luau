--!nonstrict
-- 8단계 base-logic 변이 시험(계약 §9.2): 핵심 줄을 일부러 망가뜨린 사본(tests/support/Mutate)이 "잡히는지" 확인한다.
--   BaseStatus   : 반파 경계(<=)를 <로 · 재진입 허용(반파 중 추가 피해가 타이머를 늘림) · 재건 경계(>=)를 >로
--   BaseLedger   : 클램프 삭제 · kindAllowed 가 Bullet 허용 · kindAllowed 가 모르는 종류 허용(닫는 쪽 실패 삭제) · publishDecision 스로틀 삭제 · quantize 의 0 보호 삭제
--   StructureMelee: Alive 검사 삭제 · 수직 도달 검사 삭제 · 부채꼴 (b) 검사 삭제 · 상한 삭제
--   AntiAir      : 표적에서 IsMonster 검사 삭제 · isEnabled 의 반파 꺼짐 삭제 · spawnSpec 의 TargetFactions 삭제 · 쿨다운 경계(<)를 <=로
--   BaseUiState  : minutesLeft 올림을 내림으로 · dedupKey 에서 RebuildAt 삭제
--   Projectile   : victimAllowed 가 항상 true · 목록 비교 삭제 · nil 목록이 false
-- 각 검사(check)는 모듈을 받아 사양 규칙 하나를 확인한다. 원본은 모든 검사를 통과하고, 변이체는 지정한 검사에서 실패해야 한다(오류로 죽는 것도 실패로 센다).
-- 시험이 쓰는 설정 표는 이 파일 안의 고정값이다(Config 를 조정해도 변이 시험이 깨지지 않게).
local Mutate = require("../../support/Mutate")

return function(t)
	local expect = t.expect
	local LOGIC = "src/shared/Logic/"

	local function passes(check, module)
		local ok, result = pcall(check, module)
		return ok and result == true
	end

	-- 원본은 통과하고 변이체는 실패해야 한다
	local function expectKilled(file, find, replace, check)
		expect(passes(check, Mutate.original(LOGIC .. file))).toBe(true)
		expect(passes(check, Mutate.load(LOGIC .. file, find, replace))).toBe(false)
	end

	local function near(a, b)
		return math.abs(a - b) < 1e-6
	end

	----------------------------------------------------------------------
	-- BaseStatus
	----------------------------------------------------------------------
	local STATUS_CFG = { HalfDestroyedRatio = 0.5, RebuildSeconds = 1800 }

	t.describe("BaseStatus 변이", function()
		t.test("반파 경계 포함(<=)을 <로 바꾸면 정확히 50% 가 반파가 아니게 된다", function()
			expectKilled(
				"BaseStatus.luau",
				"ratio <= cfg.HalfDestroyedRatio then",
				"ratio < cfg.HalfDestroyedRatio then",
				function(S)
					local after, event = S.onRatio(STATUS_CFG, S.new(), 0.5, 100)
					local over, overEvent = S.onRatio(STATUS_CFG, S.new(), 0.5000001, 100)
					return event == "HalfDestroyed"
						and after.RebuildAt == 1900
						and overEvent == nil
						and over.State == "Intact"
				end
			)
		end)

		t.test(
			"재진입 허용(Intact 검사 삭제): 반파 중 추가 피해가 재건 타이머를 늘린다",
			function()
				expectKilled(
					"BaseStatus.luau",
					"if status.State ~= BaseStatus.State.Intact then",
					"if false then",
					function(S)
						local half = S.onRatio(STATUS_CFG, S.new(), 0.5, 100)
						local again, event = S.onRatio(STATUS_CFG, half, 0.1, 900)
						return event == nil and again.RebuildAt == 1900 and again.EnteredAt == 100
					end
				)
			end
		)

		t.test("재건 경계(>=)를 >로 바꾸면 정확히 RebuildAt 에 재건되지 않는다", function()
			expectKilled("BaseStatus.luau", "if now >= rebuildAt then", "if now > rebuildAt then", function(S)
				local half = S.onRatio(STATUS_CFG, S.new(), 0.2, 100)
				local rebuilt, event = S.check(STATUS_CFG, half, 1900)
				local early, earlyEvent = S.check(STATUS_CFG, half, 1899.9)
				return event == "Rebuilt"
					and rebuilt.State == "Intact"
					and earlyEvent == nil
					and early.State == "HalfDestroyed"
			end)
		end)
	end)

	----------------------------------------------------------------------
	-- BaseLedger
	----------------------------------------------------------------------
	local function ledgerOf(L)
		return L.new({ { Id = "A", Structures = { { Id = "A/x", MaxHp = 100 }, { Id = "A/y", MaxHp = 100 } } } })
	end

	t.describe("BaseLedger 변이", function()
		t.test("클램프 삭제: 과한 피해가 HP 를 0 아래로 내리고 Applied 가 부풀려진다", function()
			expectKilled(
				"BaseLedger.luau",
				"local applied = math.min(amount, before)",
				"local applied = amount",
				function(L)
					local ledger = ledgerOf(L)
					local result = L.damage(ledger, "A/x", 1e9)
					return result.Applied == 100
						and result.HpAfter == 0
						and L.hp(ledger, "A/x") == 0
						and L.ratio(ledger, "A") == 0.5
				end
			)
		end)

		local KINDS = { Bullet = false, Melee = true, Heavy = true, Environment = false }
		local function kindCheck(L)
			return L.kindAllowed(KINDS, "Bullet") == false
				and L.kindAllowed(KINDS, "Environment") == false
				and L.kindAllowed(KINDS, "Melee") == true
				and L.kindAllowed(KINDS, "Nope") == false
				and L.kindAllowed(KINDS, nil) == false
		end

		t.test("kindAllowed 가 항상 true: 소총(Bullet)이 구조물을 파괴한다", function()
			expectKilled("BaseLedger.luau", "return kinds[kind] == true", "return true", kindCheck)
		end)

		t.test(
			"kindAllowed 가 false 만 거른다: 모르는 종류가 허용된다(닫는 쪽 실패 삭제)",
			function()
				expectKilled("BaseLedger.luau", "return kinds[kind] == true", "return kinds[kind] ~= false", kindCheck)
			end
		)

		t.test("publishDecision 스로틀 삭제: 값이 바뀔 때마다 즉시 쓴다", function()
			expectKilled("BaseLedger.luau", "if now - last.At >= cfg.MinInterval then", "if true then", function(L)
				local cfg = { RatioStep = 0.05, MinInterval = 1 }
				local last = { Value = 0.5, At = 10 }
				local early = L.publishDecision(cfg, last, 0.3, 10.5, false)
				local later = L.publishDecision(cfg, last, 0.3, 11, false)
				return early == false and later == true
			end)
		end)

		t.test("quantize 의 0 보호 삭제: 0 초과인데 0 으로 표시된다", function()
			expectKilled("BaseLedger.luau", "if index <= 0 then", "if false then", function(L)
				return near(L.quantize(0.001, 0.05), 0.05) and L.quantize(0, 0.05) == 0
			end)
		end)
	end)

	----------------------------------------------------------------------
	-- StructureMelee
	----------------------------------------------------------------------
	local MELEE_CFG = { DamageMultiplier = 1.5, MaxStructuresPerAttack = 2, RangePadding = 2 }
	local function meleeBox(id, x, z, extra)
		local value = { Id = id, X = x, Z = z, Yaw = 0, W = 4, D = 4, MinY = 0, MaxY = 10 }
		for key, v in extra or {} do
			value[key] = v
		end
		return value
	end
	local function meleeAttack(extra)
		local value = {
			Origin = { x = 0, y = 1, z = 0 },
			Direction = { x = 0, y = 0, z = -1 },
			Range = 10,
			AngleDegrees = 90,
			VerticalReach = 8,
		}
		for key, v in extra or {} do
			value[key] = v
		end
		return value
	end

	t.describe("StructureMelee 변이", function()
		t.test("Alive 검사 삭제: 이미 HP 0 인 구조물이 다시 맞는다", function()
			expectKilled("StructureMelee.luau", "and box.Alive ~= false", "and true", function(M)
				return #M.select(MELEE_CFG, meleeAttack(), { meleeBox("dead", 0, -6, { Alive = false }) }) == 0
					and #M.select(MELEE_CFG, meleeAttack(), { meleeBox("live", 0, -6) }) == 1
			end)
		end)

		t.test("수직 도달 검사 삭제: 높이 차가 큰 구조물도 맞는다", function()
			expectKilled(
				"StructureMelee.luau",
				"if verticalGap > attack.VerticalReach then",
				"if false then",
				function(M)
					local high = meleeAttack({ Origin = { x = 0, y = 30, z = 0 } })
					return #M.select(MELEE_CFG, high, { meleeBox("S", 0, -6) }) == 0
						and #M.select(MELEE_CFG, meleeAttack(), { meleeBox("S", 0, -6) }) == 1
				end
			)
		end)

		t.test(
			"부채꼴 (b) 검사 삭제: 뒤쪽 구조물도 맞는다(나머지 (c)(d) 는 방향이 없는 뒤쪽에는 닿지 않는다)",
			function()
				expectKilled(
					"StructureMelee.luau",
					"inside = withinAngle(nearX - ox, nearZ - oz, ldx, ldz, cosHalf)",
					"inside = true",
					function(M)
						return #M.select(MELEE_CFG, meleeAttack(), { meleeBox("behind", 0, 7) }) == 0
							and #M.select(MELEE_CFG, meleeAttack(), { meleeBox("front", 0, -7) }) == 1
					end
				)
			end
		)

		t.test("상한 삭제: 한 번의 공격이 구조물 상한보다 많이 맞힌다", function()
			expectKilled("StructureMelee.luau", "if #result >= cap then", "if false then", function(M)
				local boxes = { meleeBox("A", 0, -4), meleeBox("B", 0, -6), meleeBox("C", 0, -8) }
				local hits = M.select(MELEE_CFG, meleeAttack(), boxes)
				return #hits == 2 and hits[1].Id == "A" and hits[2].Id == "B"
			end)
		end)
	end)

	----------------------------------------------------------------------
	-- AntiAir
	----------------------------------------------------------------------
	local TCFG =
		{ Range = 500, MinRange = 20, RequireLineOfSight = false, MaxLosChecks = 3, TargetFactions = { "Monster" } }
	local WCFG = {
		Id = "AA_Test",
		Kind = "Explosion",
		FireInterval = 2.5,
		Speed = 100,
		Gravity = 40,
		Lifetime = 4,
		MaxRange = 800,
		Explosion = { Radius = 14, FullRadius = 4, EdgeRatio = 0.4, Damage = 200 },
		MuzzleLength = 7,
		LeadIterations = 3,
		MaxLeadSeconds = 3,
		MaxLivePerTurret = 3,
		MaxLiveTotal = 30,
	}
	local AA_CFG = { DisableWhenHalfDestroyed = true, Weapon = WCFG, Targeting = TCFG }
	local function aaCandidate(id, x, isMonster)
		return {
			Id = id,
			Position = { x = x, y = 0, z = 0 },
			Velocity = { x = 0, y = 0, z = 0 },
			Alive = true,
			IsMonster = isMonster,
		}
	end

	t.describe("AntiAir 변이", function()
		t.test("표적에서 IsMonster 검사 삭제: 더 가까운 인간이 표적이 된다", function()
			expectKilled("AntiAir.luau", "and candidate.IsMonster == true", "and true", function(A)
				local picked = A.pickTarget(
					TCFG,
					{ x = 0, y = 0, z = 0 },
					{ aaCandidate("human", 50, false), aaCandidate("monster", 200, true) },
					nil
				)
				local onlyHuman = A.pickTarget(TCFG, { x = 0, y = 0, z = 0 }, { aaCandidate("human", 50, false) }, nil)
				return picked ~= nil and picked.Id == "monster" and onlyHuman == nil
			end)
		end)

		t.test("isEnabled 의 반파 꺼짐 삭제: 반파된 기지의 포탑이 계속 쏜다", function()
			expectKilled("AntiAir.luau", "baseState == HALF_DESTROYED", "false", function(A)
				return A.isEnabled(AA_CFG, "HalfDestroyed", false) == false
					and A.isEnabled(AA_CFG, "Intact", false) == true
					and A.isEnabled(AA_CFG, nil, false) == true
			end)
		end)

		t.test(
			"spawnSpec 의 TargetFactions 삭제: 포탑 폭발이 아군에게 들어간다(아군 오사)",
			function()
				expectKilled(
					"AntiAir.luau",
					"TargetFactions = table.clone(factions),",
					"TargetFactions = nil,",
					function(A)
						local aim = {
							Direction = { x = 0, y = 0, z = -1 },
							Velocity = { x = 0, y = 0, z = -100 },
							Muzzle = { x = 0, y = 0, z = -7 },
							Yaw = 0,
							Pitch = 0,
							Reachable = true,
							LeadSeconds = 1,
							AimPoint = { x = 0, y = 0, z = -100 },
						}
						local spec = A.spawnSpec(AA_CFG, aim)
						return type(spec.TargetFactions) == "table"
							and #spec.TargetFactions == 1
							and spec.TargetFactions[1] == "Monster"
					end
				)
			end
		)

		t.test("쿨다운 경계(<)를 <=로 바꾸면 정확히 FireInterval 에 쏘지 못한다", function()
			expectKilled("AntiAir.luau", "now - last < numberOf(wcfg", "now - last <= numberOf(wcfg", function(A)
				local state = { LastShotAt = 10 }
				local ok, code = A.canFire(WCFG, state, 12.5, 0, 0)
				local early, earlyCode = A.canFire(WCFG, state, 12.4, 0, 0)
				return ok == true and code == "Ok" and early == false and earlyCode == "Cooldown"
			end)
		end)
	end)

	----------------------------------------------------------------------
	-- BaseUiState
	----------------------------------------------------------------------
	t.describe("BaseUiState 변이", function()
		t.test("minutesLeft 올림을 내림으로 바꾸면 남은 분이 1 분 적게 보인다", function()
			expectKilled(
				"BaseUiState.luau",
				"math.ceil(remainingSeconds / 60)",
				"math.floor(remainingSeconds / 60)",
				function(U)
					return U.minutesLeft(1801) == 31 and U.minutesLeft(61) == 2 and U.minutesLeft(60) == 1
				end
			)
		end)

		t.test(
			"dedupKey 에서 RebuildAt 삭제: 재건 뒤의 새 반파 알림이 중복으로 버려진다",
			function()
				expectKilled(
					"BaseUiState.luau",
					'"%s|%s|%.0f", event.BaseId, event.Event, math.floor(event.RebuildAt)',
					'"%s|%s|%.0f", event.BaseId, event.Event, 0',
					function(U)
						local seen = {}
						local first = { BaseId = "B", Event = "HalfDestroyed", RebuildAt = 2000, ServerTime = 1 }
						local second = { BaseId = "B", Event = "HalfDestroyed", RebuildAt = 3800, ServerTime = 2000 }
						return U.accept(seen, first) == true
							and U.accept(seen, first) == false
							and U.accept(seen, second) == true
					end
				)
			end
		)
	end)

	----------------------------------------------------------------------
	-- Projectile.victimAllowed
	----------------------------------------------------------------------
	local function victimCheck(P)
		return P.victimAllowed(nil, "Military") == true
			and P.victimAllowed({ "Monster" }, "Monster") == true
			and P.victimAllowed({ "Monster" }, "Military") == false
			and P.victimAllowed({ "Monster" }, "Civilian") == false
			and P.victimAllowed({ "Monster" }, nil) == false
			and P.victimAllowed({}, "Monster") == false
	end

	t.describe("Projectile.victimAllowed 변이", function()
		t.test("필터가 항상 true: 포탑 폭발이 아군·민간인에게 들어간다", function()
			expectKilled("Projectile.luau", "if allowedFactions == nil then", "if true then", victimCheck)
		end)

		t.test("목록 비교 삭제: 목록에 없는 진영도 허용된다", function()
			expectKilled("Projectile.luau", "if faction == victimFaction then", "if true then", victimCheck)
		end)

		t.test(
			"nil 목록이 false: 필터를 요청하지 않은 6b 발사가 아무도 못 맞힌다(동작 보존 위반)",
			function()
				expectKilled(
					"Projectile.luau",
					"return true -- 필터를 요청하지 않은 발사: 6b 동작 그대로",
					"return false -- 필터를 요청하지 않은 발사: 6b 동작 그대로",
					victimCheck
				)
			end
		)
	end)
end
