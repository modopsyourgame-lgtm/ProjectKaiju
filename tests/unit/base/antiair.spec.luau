--!nonstrict
-- 8단계 base-logic: Logic/AntiAir 방공 포탑 판단. 계약: docs/stages/stage-8.md §3.4·§9.2, 결정 D-207~D-212.
-- 사양 문장: "기지마다 기본 방공시설(자동 포탑, 괴수를 자동 조준)이 있다." — 표적은 괴수뿐, 아군 오사 필터를 항상 담는다.
-- 시험이 쓰는 설정은 이 파일 안의 고정값이다(Config 를 조정해도 깨지지 않게). 실제 Config 와의 관계는 base_config·antiair_balance 가 본다.
return function(t)
	local expect = t.expect
	local AntiAir = t.load("shared/Logic/AntiAir")
	local Projectile = t.load("shared/Logic/Projectile")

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
	local TCFG =
		{ Range = 500, MinRange = 20, RequireLineOfSight = false, MaxLosChecks = 3, TargetFactions = { "Monster" } }
	local CFG = { DisableWhenHalfDestroyed = true, Weapon = WCFG, Targeting = TCFG }
	local ORIGIN = { x = 0, y = 0, z = 0 }

	local function cand(id, x, extra)
		local value = {
			Id = id,
			Position = { x = x, y = 0, z = 0 },
			Velocity = { x = 0, y = 0, z = 0 },
			Alive = true,
			IsMonster = true,
		}
		for key, v in extra or {} do
			value[key] = if v == "<nil>" then nil else v
		end
		return value
	end

	local function withLos(extra)
		local copy = table.clone(TCFG)
		copy.RequireLineOfSight = true
		for key, v in extra or {} do
			copy[key] = v
		end
		return copy
	end

	-- 직진(중력 무시) 가짜 launchDirection: 목표 쪽 단위 방향
	local function straight(_speed, _gravity, origin, target)
		local dx, dy, dz = target.x - origin.x, target.y - origin.y, target.z - origin.z
		local length = math.sqrt(dx * dx + dy * dy + dz * dz)
		return { x = dx / length, y = dy / length, z = dz / length }, true
	end
	local STRAIGHT = { launchDirection = straight }

	t.describe("isEnabled: 반파 중 꺼짐은 정확히 HalfDestroyed 일 때만", function()
		t.test("Intact·nil·모르는 문자열은 켜짐, HalfDestroyed 는 꺼짐", function()
			expect(AntiAir.isEnabled(CFG, "Intact", false)).toBe(true)
			expect(AntiAir.isEnabled(CFG, nil, false)).toBe(true)
			expect(AntiAir.isEnabled(CFG, "Whatever", false)).toBe(true)
			expect(AntiAir.isEnabled(CFG, "HalfDestroyed", false)).toBe(false)
		end)

		t.test("DisableWhenHalfDestroyed = false 면 반파여도 켜짐", function()
			expect(AntiAir.isEnabled({ DisableWhenHalfDestroyed = false }, "HalfDestroyed", false)).toBe(true)
		end)

		t.test("디버그 끄기는 모든 상태에서 꺼짐", function()
			expect(AntiAir.isEnabled(CFG, "Intact", true)).toBe(false)
			expect(AntiAir.isEnabled(CFG, nil, true)).toBe(false)
			expect(AntiAir.isEnabled({ DisableWhenHalfDestroyed = false }, "Intact", true)).toBe(false)
		end)
	end)

	t.describe("pickTarget: 표적은 살아 있는 괴수뿐", function()
		t.test(
			"IsMonster 가 정확히 true 가 아니면(인간·차량·더미·nil·1) 후보가 아니다",
			function()
				local candidates = {
					cand("human", 50, { IsMonster = false }),
					cand("vehicle", 40, { IsMonster = "<nil>" }),
					cand("weird", 30, { IsMonster = 1 }),
					cand("monster", 200),
				}
				local picked = AntiAir.pickTarget(TCFG, ORIGIN, candidates, nil)
				expect(picked.Id).toBe("monster")
				expect(AntiAir.pickTarget(TCFG, ORIGIN, { cand("h", 50, { IsMonster = false }) }, nil)).toBeNil()
			end
		)

		t.test("Alive 가 정확히 true 가 아니면 후보가 아니다", function()
			expect(
				AntiAir.pickTarget(
					TCFG,
					ORIGIN,
					{ cand("dead", 50, { Alive = false }), cand("nil", 60, { Alive = "<nil>" }) },
					nil
				)
			).toBeNil()
		end)

		t.test("사거리 경계: MinRange·Range 는 포함, 그 밖은 제외(3D 거리)", function()
			local function pickIds(...)
				local picked = AntiAir.pickTarget(TCFG, ORIGIN, { ... }, nil)
				return picked and picked.Id or nil
			end
			expect(pickIds(cand("min", 20))).toBe("min")
			expect(pickIds(cand("tooClose", 19.99))).toBeNil()
			expect(pickIds(cand("max", 500))).toBe("max")
			expect(pickIds(cand("tooFar", 500.01))).toBeNil()
			-- 3D: 수평 12 + 높이 16 = 거리 20 = MinRange(포함), 수평 12 + 높이 15.9 는 안쪽
			expect(pickIds({
				Id = "v",
				Position = { x = 12, y = 16, z = 0 },
				Velocity = { x = 0, y = 0, z = 0 },
				Alive = true,
				IsMonster = true,
			})).toBe("v")
			expect(pickIds({
				Id = "v",
				Position = { x = 12, y = 15.9, z = 0 },
				Velocity = { x = 0, y = 0, z = 0 },
				Alive = true,
				IsMonster = true,
			})).toBeNil()
		end)

		t.test("가장 가까운 괴수, 거리가 같으면 Id 오름차순, 입력 순서와 무관", function()
			local picked =
				AntiAir.pickTarget(TCFG, ORIGIN, { cand("far", 300), cand("near", 100), cand("mid", 200) }, nil)
			expect(picked.Id).toBe("near")
			local tie = AntiAir.pickTarget(TCFG, ORIGIN, { cand("b", 100), cand("a", 100), cand("c", 100) }, nil)
			expect(tie.Id).toBe("a")
		end)

		t.test("비유한 위치는 후보가 아니고, 후보가 없으면 nil·0 번 검사", function()
			local bad = cand("nan", 100)
			bad.Position.x = 0 / 0
			local picked, checks = AntiAir.pickTarget(TCFG, ORIGIN, { bad }, nil)
			expect({ picked, checks }).toEqual({ nil, 0 })
			expect(AntiAir.pickTarget(TCFG, ORIGIN, {}, nil)).toBeNil()
		end)

		t.test("RequireLineOfSight = false 면 가시선 함수를 부르지 않는다(checks = 0)", function()
			local calls = 0
			local picked, checks = AntiAir.pickTarget(TCFG, ORIGIN, { cand("a", 100) }, function()
				calls += 1
				return false
			end)
			expect({ picked.Id, checks, calls }).toEqual({ "a", 0, 0 })
		end)

		t.test("가시선: 가까운 순서로 검사해 처음 보이는 후보, checks = 부른 횟수", function()
			local order = {}
			local picked, checks = AntiAir.pickTarget(
				withLos(),
				ORIGIN,
				{ cand("c", 300), cand("a", 100), cand("b", 200) },
				function(c)
					table.insert(order, c.Id)
					return c.Id == "b"
				end
			)
			expect({ picked.Id, checks }).toEqual({ "b", 2 })
			expect(order).toEqual({ "a", "b" })
		end)

		t.test("MaxLosChecks 개까지만 검사하고 모두 가려지면 nil", function()
			local candidates = { cand("a", 100), cand("b", 200), cand("c", 300), cand("d", 400) }
			local picked, checks = AntiAir.pickTarget(withLos(), ORIGIN, candidates, function()
				return false
			end)
			expect({ picked, checks }).toEqual({ nil, 3 })
			-- 4 번째(d)는 검사 상한 밖이라 보여도 못 고른다
			local late, lateChecks = AntiAir.pickTarget(withLos(), ORIGIN, candidates, function(c)
				return c.Id == "d"
			end)
			expect({ late, lateChecks }).toEqual({ nil, 3 })
		end)

		t.test(
			"가시선 함수가 오류를 던지면 그 후보는 가려진 것으로 보고 다음 후보로 간다",
			function()
				local picked, checks = AntiAir.pickTarget(
					withLos(),
					ORIGIN,
					{ cand("a", 100), cand("b", 200) },
					function(c)
						if c.Id == "a" then
							error("boom")
						end
						return true
					end
				)
				expect({ picked.Id, checks }).toEqual({ "b", 2 })
			end
		)

		t.test("RequireLineOfSight 인데 hasLineOfSight 가 없으면 error(호출 실수)", function()
			expect(pcall(AntiAir.pickTarget, withLos(), ORIGIN, { cand("a", 100) }, nil)).toBe(false)
		end)

		t.test("입력 후보 표를 바꾸지 않는다", function()
			local candidates = { cand("b", 200), cand("a", 100) }
			AntiAir.pickTarget(TCFG, ORIGIN, candidates, nil)
			expect(candidates[1].Id).toBe("b")
			expect(candidates[2].Id).toBe("a")
		end)
	end)

	t.describe("aim: 선행 조준", function()
		t.test("정지 표적: 목표 지점이 그대로, 방향·속도·포구·방위·고각", function()
			local aim = AntiAir.aim(
				WCFG,
				STRAIGHT,
				{ x = 0, y = 0, z = 0 },
				{ Position = { x = 0, y = 0, z = -100 }, Velocity = { x = 0, y = 0, z = 0 } }
			)
			expect(aim.AimPoint).toEqual({ x = 0, y = 0, z = -100 })
			expect(aim.Direction.z).toBeNear(-1, 1e-9)
			expect(aim.Velocity.z).toBeNear(-100, 1e-9) -- 방향 × Speed
			expect(aim.Muzzle.z).toBeNear(-7, 1e-9) -- 회전 중심 + 방향 × MuzzleLength
			expect(aim.Yaw).toBeNear(0, 1e-9) -- 북 = 0
			expect(aim.Pitch).toBeNear(0, 1e-9)
			expect(aim.Reachable).toBe(true)
			expect(aim.LeadSeconds).toBeNear(1, 1e-9) -- 거리 100 / 속도 100
		end)

		t.test("방위 규약: 서쪽 = +90, 동쪽 = -90, 남쪽 = ±180, 위 = 고각 +90", function()
			local function aimAt(x, y, z)
				return AntiAir.aim(
					WCFG,
					STRAIGHT,
					ORIGIN,
					{ Position = { x = x, y = y, z = z }, Velocity = { x = 0, y = 0, z = 0 } }
				)
			end
			expect(aimAt(-100, 0, 0).Yaw).toBeNear(90, 1e-9)
			expect(aimAt(100, 0, 0).Yaw).toBeNear(-90, 1e-9)
			expect(math.abs(aimAt(0, 0, 100).Yaw)).toBeNear(180, 1e-9)
			expect(aimAt(0, 100, 0).Pitch).toBeNear(90, 1e-9)
			expect(aimAt(0, -100, 0).Pitch).toBeNear(-90, 1e-9)
			expect(aimAt(100, 100, 0).Pitch).toBeNear(45, 1e-9)
		end)

		t.test("이동 표적: LeadIterations 번 반복으로 예상점을 앞으로 당긴다", function()
			local target = { Position = { x = 100, y = 0, z = 0 }, Velocity = { x = 0, y = 0, z = 50 } }
			local aim = AntiAir.aim(WCFG, STRAIGHT, ORIGIN, target)
			-- 반복 1: t = 100/100 = 1, 반복 2: 예상점 z = 50, t = |(100, 50)|/100, 반복 3: 예상점 z = 50 × t2
			local t2 = math.sqrt(100 * 100 + 50 * 50) / 100
			local z3 = 50 * t2
			expect(aim.AimPoint.x).toBeNear(100, 1e-9)
			expect(aim.AimPoint.z).toBeNear(z3, 1e-9)
			expect(aim.LeadSeconds).toBeNear(math.sqrt(100 * 100 + z3 * z3) / 100, 1e-9)
			-- 정지 표적(같은 위치)과 방향이 다르다 = 앞을 쏜다
			local still =
				AntiAir.aim(WCFG, STRAIGHT, ORIGIN, { Position = target.Position, Velocity = { x = 0, y = 0, z = 0 } })
			expect(aim.Direction.z).toBeGreaterThan(still.Direction.z)
		end)

		t.test("선행 시간은 MaxLeadSeconds 를 넘지 않는다", function()
			local aim = AntiAir.aim(
				WCFG,
				STRAIGHT,
				ORIGIN,
				{ Position = { x = 100, y = 0, z = 0 }, Velocity = { x = 0, y = 0, z = 1000 } }
			)
			expect(aim.LeadSeconds).toBe(3)
		end)

		t.test(
			"실제 6b launchDirection: 가까운 표적은 닿고 아주 먼 표적은 Reachable = false(45도)",
			function()
				local deps = { launchDirection = Projectile.launchDirection }
				local near = AntiAir.aim(
					WCFG,
					deps,
					ORIGIN,
					{ Position = { x = 0, y = 0, z = -200 }, Velocity = { x = 0, y = 0, z = 0 } }
				)
				expect(near.Reachable).toBe(true)
				expect(near.Pitch).toBeGreaterThan(0)
				local far = AntiAir.aim(
					WCFG,
					deps,
					ORIGIN,
					{ Position = { x = 0, y = 0, z = -50000 }, Velocity = { x = 0, y = 0, z = 0 } }
				)
				expect(far.Reachable).toBe(false)
				expect(far.Pitch).toBeNear(45, 1e-6)
			end
		)

		t.test("비유한 입력이거나 launchDirection 이 nil 이면 nil", function()
			local still = { Position = { x = 0, y = 0, z = -100 }, Velocity = { x = 0, y = 0, z = 0 } }
			expect(AntiAir.aim(WCFG, STRAIGHT, { x = 0 / 0, y = 0, z = 0 }, still)).toBeNil()
			expect(
				AntiAir.aim(
					WCFG,
					STRAIGHT,
					ORIGIN,
					{ Position = { x = math.huge, y = 0, z = 0 }, Velocity = still.Velocity }
				)
			).toBeNil()
			expect(
				AntiAir.aim(
					WCFG,
					STRAIGHT,
					ORIGIN,
					{ Position = still.Position, Velocity = { x = 0, y = 0 / 0, z = 0 } }
				)
			).toBeNil()
			local none = {
				launchDirection = function()
					return nil, false
				end,
			}
			expect(AntiAir.aim(WCFG, none, ORIGIN, still)).toBeNil()
		end)
	end)

	t.describe("canFire: 코드 4종과 경계", function()
		local fresh = { LastShotAt = nil }

		t.test("처음은 쏜다", function()
			local ok, code = AntiAir.canFire(WCFG, fresh, 0, 0, 0)
			expect({ ok, code }).toEqual({ true, "Ok" })
		end)

		t.test("간격이 정확히 FireInterval 이면 쏘고, 그보다 짧으면 Cooldown", function()
			local state = { LastShotAt = 10 }
			expect({ AntiAir.canFire(WCFG, state, 12.5, 0, 0) }).toEqual({ true, "Ok" })
			expect({ AntiAir.canFire(WCFG, state, 12.49, 0, 0) }).toEqual({ false, "Cooldown" })
		end)

		t.test("포탑·전체 상한: 상한 값 이상이면 거절(경계), 상한 미만이면 통과", function()
			expect({ AntiAir.canFire(WCFG, fresh, 0, 2, 0) }).toEqual({ true, "Ok" })
			expect({ AntiAir.canFire(WCFG, fresh, 0, 3, 0) }).toEqual({ false, "TurretCap" })
			expect({ AntiAir.canFire(WCFG, fresh, 0, 0, 29) }).toEqual({ true, "Ok" })
			expect({ AntiAir.canFire(WCFG, fresh, 0, 0, 30) }).toEqual({ false, "TotalCap" })
		end)

		t.test("검사 순서: BadTime → TurretCap → TotalCap → Cooldown", function()
			local state = { LastShotAt = 10 }
			expect(select(2, AntiAir.canFire(WCFG, state, 0 / 0, 99, 99))).toBe("BadTime")
			expect(select(2, AntiAir.canFire(WCFG, state, math.huge, 0, 0))).toBe("BadTime")
			expect(select(2, AntiAir.canFire(WCFG, state, 10.1, 3, 30))).toBe("TurretCap")
			expect(select(2, AntiAir.canFire(WCFG, state, 10.1, 0, 30))).toBe("TotalCap")
			expect(select(2, AntiAir.canFire(WCFG, state, 10.1, 0, 0))).toBe("Cooldown")
		end)

		t.test("markFired 는 새 상태를 돌려주고 원래 상태는 그대로", function()
			local state = { LastShotAt = 1 }
			local fired = AntiAir.markFired(state, 5)
			expect(fired).toEqual({ LastShotAt = 5 })
			expect(state.LastShotAt).toBe(1)
		end)
	end)

	t.describe("spawnSpec: 포탄 요청 모양(TargetFactions 항상 포함)", function()
		local aim = AntiAir.aim(
			WCFG,
			STRAIGHT,
			ORIGIN,
			{ Position = { x = 0, y = 0, z = -100 }, Velocity = { x = 0, y = 0, z = 0 } }
		)

		t.test("무기 값·방향·속도·포구와 TargetFactions 를 담는다", function()
			local spec = AntiAir.spawnSpec(CFG, aim)
			expect(spec.WeaponId).toBe("AA_Test")
			expect(spec.Kind).toBe("Explosion")
			expect({ spec.Gravity, spec.Lifetime, spec.MaxRange, spec.Speed }).toEqual({ 40, 4, 800, 100 })
			expect(spec.Explosion).toEqual({ Radius = 14, FullRadius = 4, EdgeRatio = 0.4, Damage = 200 })
			expect(spec.Direction).toEqual(aim.Direction)
			expect(spec.Velocity).toEqual(aim.Velocity)
			expect(spec.Origin).toEqual(aim.Muzzle)
			expect(spec.TargetFactions).toEqual({ "Monster" })
		end)

		t.test("복사본이다: spec 을 바꿔도 Config·aim 이 안 바뀐다", function()
			local spec = AntiAir.spawnSpec(CFG, aim)
			table.insert(spec.TargetFactions, "Military")
			spec.Explosion.Damage = 1
			spec.Origin.x = 999
			expect(TCFG.TargetFactions).toEqual({ "Monster" })
			expect(WCFG.Explosion.Damage).toBe(200)
			expect(aim.Muzzle.x).never.toBe(999)
		end)

		t.test("Targeting.TargetFactions 가 없으면 error(필터 없는 발사를 만들지 않는다)", function()
			local broken = { Weapon = WCFG, Targeting = { Range = 500 } }
			expect(pcall(AntiAir.spawnSpec, broken, aim)).toBe(false)
		end)
	end)

	t.describe("barrelUpdate: 포신 CFrame 갱신 스로틀", function()
		local BCFG = { AngleEpsilon = 3, MinInterval = 0.25 }
		local base = { Yaw = 10, Pitch = 5, At = 100 }

		t.test("처음(state = nil)과 force 는 항상 쓴다", function()
			local state, write = AntiAir.barrelUpdate(BCFG, nil, 30, 4, 7, false)
			expect({ write, state }).toEqual({ true, { Yaw = 30, Pitch = 4, At = 7 } })
			local forced, forcedWrite = AntiAir.barrelUpdate(BCFG, base, 10, 5, 100.01, true)
			expect({ forcedWrite, forced }).toEqual({ true, { Yaw = 10, Pitch = 5, At = 100.01 } })
		end)

		t.test(
			"각도 변화가 AngleEpsilon 미만이면 간격이 지나도 안 쓴다(경계 3도는 쓴다)",
			function()
				local same, write = AntiAir.barrelUpdate(BCFG, base, 12.9, 5, 200, false)
				expect({ write, same }).toEqual({ false, base })
				expect(select(2, AntiAir.barrelUpdate(BCFG, base, 13, 5, 200, false))).toBe(true)
				expect(select(2, AntiAir.barrelUpdate(BCFG, base, 10, 2.9, 200, false))).toBe(false)
				expect(select(2, AntiAir.barrelUpdate(BCFG, base, 10, 8, 200, false))).toBe(true) -- 고각만 3도
			end
		)

		t.test("각도가 커도 MinInterval 안이면 안 쓰고(경계 0.25 초는 쓴다)", function()
			expect(select(2, AntiAir.barrelUpdate(BCFG, base, 50, 5, 100.24, false))).toBe(false)
			local state, write = AntiAir.barrelUpdate(BCFG, base, 50, 5, 100.25, false)
			expect({ write, state }).toEqual({ true, { Yaw = 50, Pitch = 5, At = 100.25 } })
		end)

		t.test(
			"방위는 360 도 순환: 179 → -179 는 2도 차(안 씀), 170 → -170 은 20도 차(씀)",
			function()
				expect(select(2, AntiAir.barrelUpdate(BCFG, { Yaw = 179, Pitch = 0, At = 0 }, -179, 0, 10, false))).toBe(
					false
				)
				expect(select(2, AntiAir.barrelUpdate(BCFG, { Yaw = 170, Pitch = 0, At = 0 }, -170, 0, 10, false))).toBe(
					true
				)
			end
		)

		t.test("비유한 입력은 force 여도 안 쓰고 상태 그대로(state nil 이면 0 상태)", function()
			local same, write = AntiAir.barrelUpdate(BCFG, base, 0 / 0, 5, 200, true)
			expect({ write, same }).toEqual({ false, base })
			local zero, zeroWrite = AntiAir.barrelUpdate(BCFG, nil, 10, math.huge, 200, false)
			expect({ zeroWrite, zero }).toEqual({ false, { Yaw = 0, Pitch = 0, At = 0 } })
			expect(select(2, AntiAir.barrelUpdate(BCFG, base, 50, 5, 0 / 0, false))).toBe(false)
		end)
	end)

	t.describe("angleDiff · sustainedDps", function()
		t.test("angleDiff: 0~180 도, 360 순환, 대칭", function()
			expect(AntiAir.angleDiff(0, 0)).toBe(0)
			expect(AntiAir.angleDiff(10, 350)).toBe(20)
			expect(AntiAir.angleDiff(350, 10)).toBe(20)
			expect(AntiAir.angleDiff(-170, 170)).toBe(20)
			expect(AntiAir.angleDiff(0, 180)).toBe(180)
			expect(AntiAir.angleDiff(0, 540)).toBe(180)
			expect(AntiAir.angleDiff(0, 90)).toBe(90)
		end)

		t.test("sustainedDps = 폭발 피해 × 명중률 / 발사 간격 × 포탑 수", function()
			expect(AntiAir.sustainedDps(WCFG, 0.6, 1)).toBeNear(48, 1e-9)
			expect(AntiAir.sustainedDps(WCFG, 0.6, 6)).toBeNear(288, 1e-9)
			expect(AntiAir.sustainedDps(WCFG, 0, 6)).toBe(0)
		end)
	end)
end
