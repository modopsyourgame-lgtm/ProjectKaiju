--!nonstrict
-- 4단계 순수 규칙 Logic/Ballistics 스펙(계약 docs/stages/stage-4.md §3.2): 방향 검증·총구 위치·퍼짐·원뿔 표본·거리 감쇠·부위 배율·펠릿 피해.
-- 사양 문장: "서버가 총구 위치에서 방향에 서버 난수 산탄(무기별 퍼짐, 이동·연사 보정)을 더해 쏜다" /
--           "데미지 = 기본 피해 × 거리 감쇠 × 부위 배율 × 펠릿"(머리 배율, R15·R6 부위 이름, 모르는 부위는 몸통).
return function(t)
	local expect = t.expect
	local Ballistics = t.load("shared/Logic/Ballistics")
	local Combat = t.load("shared/Config/Combat")
	local Weapons = t.load("shared/Config/Weapons")
	local Rng = t.load("shared/Util/Rng")

	local function vec(x, y, z)
		return { x = x, y = y, z = z }
	end

	local function dot(a, b)
		return a.x * b.x + a.y * b.y + a.z * b.z
	end

	local function length(v)
		return math.sqrt(dot(v, v))
	end

	local function angleDeg(a, b)
		return math.deg(math.acos(math.clamp(dot(a, b), -1, 1)))
	end

	local function expectVec(actual, x, y, z, eps)
		eps = eps or 1e-9
		expect(math.abs(actual.x - x) <= eps and math.abs(actual.y - y) <= eps and math.abs(actual.z - z) <= eps).toBe(
			true
		)
	end

	local weapon = {
		Damage = 20,
		Pellets = 1,
		Range = 300,
		Spread = 1,
		MovingSpreadAdd = 2,
		MaxSpread = 4,
		FalloffStart = 40,
		FalloffEnd = 140,
		MinDamageRatio = 0.5,
		MuzzleOffset = { 0.4, -0.3, 0.6 },
	}

	t.describe("validDirection · normalize", function()
		t.test("길이가 1 ± tolerance 안이면 정규화한 단위 벡터와 true", function()
			local ok, unit = Ballistics.validDirection(vec(0, 0, -1), 0.05)
			expect(ok).toBe(true)
			expectVec(unit, 0, 0, -1)
			-- 길이 1.04(허용 안) → 정규화되어 길이 1
			local ok2, unit2 = Ballistics.validDirection(vec(0, 1.04, 0), 0.05)
			expect(ok2).toBe(true)
			expect(math.abs(length(unit2) - 1) < 1e-12).toBe(true)
		end)

		t.test("길이 경계: 1 ± tolerance 는 통과, 그 밖은 (false, nil)", function()
			expect((Ballistics.validDirection(vec(0, 0, 1.0499), 0.05))).toBe(true)
			expect((Ballistics.validDirection(vec(0, 0, 0.9501), 0.05))).toBe(true)
			for _, bad in { 1.06, 0.94, 2, 0.5, 0 } do
				local ok, unit = Ballistics.validDirection(vec(0, 0, bad), 0.05)
				expect({ bad, ok }).toEqual({ bad, false })
				expect(unit).toBeNil()
			end
		end)

		t.test("성분이 NaN·무한대·숫자 아님이거나 표가 아니면 거절", function()
			for _, bad in
				{
					vec(0 / 0, 0, 1),
					vec(0, math.huge, 0),
					vec(0, 0, -math.huge),
					vec("1", 0, 0),
					{ x = 1, y = 0 },
					"north",
					123,
				}
			do
				local ok, unit = Ballistics.validDirection(bad, 0.05)
				expect(ok).toBe(false)
				expect(unit).toBeNil()
			end
			expect((Ballistics.validDirection(nil, 0.05))).toBe(false)
		end)

		t.test("tolerance 가 음수·NaN 이면 0 으로 본다(정확히 단위 길이만)", function()
			expect((Ballistics.validDirection(vec(0, 0, 1.001), -1))).toBe(false)
			expect((Ballistics.validDirection(vec(0, 0, 1.001), 0 / 0))).toBe(false)
			expect((Ballistics.validDirection(vec(0, 0, 1), 0 / 0))).toBe(true)
		end)

		t.test("normalize: 단위화, 길이 0·비유한이면 nil", function()
			expectVec(Ballistics.normalize(vec(3, 0, 4)), 0.6, 0, 0.8)
			expect(Ballistics.normalize(vec(0, 0, 0))).toBeNil()
			expect(Ballistics.normalize(vec(0 / 0, 0, 1))).toBeNil()
			expect(Ballistics.normalize(vec(math.huge, 0, 0))).toBeNil()
			expect(Ballistics.normalize(vec(1e200, 1e200, 0))).toBeNil() -- 길이 제곱이 넘쳐 무한대
		end)
	end)

	t.describe("퍼짐: 기본 + 이동 + 연사 누적, 상한", function()
		t.test("currentSpread = min(MaxSpread, Spread + (이동 중이면 MovingSpreadAdd) + bloom)", function()
			expect(Ballistics.currentSpread(weapon, 0, false)).toBe(1)
			expect(Ballistics.currentSpread(weapon, 0, true)).toBe(3)
			expect(Ballistics.currentSpread(weapon, 0.5, false)).toBe(1.5)
			expect(Ballistics.currentSpread(weapon, 0.5, true)).toBe(3.5)
			expect(Ballistics.currentSpread(weapon, 5, true)).toBe(4) -- 상한
			expect(Ballistics.currentSpread(weapon, 3, false)).toBe(4) -- 경계
		end)

		t.test("bloom 이 음수·NaN·무한대가 아닌 값이면 무시(0 으로 본다)", function()
			expect(Ballistics.currentSpread(weapon, -2, false)).toBe(1)
			expect(Ballistics.currentSpread(weapon, 0 / 0, false)).toBe(1)
			expect(Ballistics.currentSpread(weapon, math.huge, false)).toBe(1)
		end)

		t.test("isMoving: 수평 속도 > MovingSpeedThreshold (경계는 이동 아님)", function()
			local threshold = Combat.MovingSpeedThreshold
			expect(Ballistics.isMoving(Combat, threshold)).toBe(false)
			expect(Ballistics.isMoving(Combat, threshold + 0.01)).toBe(true)
			expect(Ballistics.isMoving(Combat, 0)).toBe(false)
			expect(Ballistics.isMoving(Combat, 0 / 0)).toBe(false)
		end)

		t.test("실제 Config: 모든 무기의 서 있을 때 퍼짐 < 이동 중 퍼짐 <= MaxSpread", function()
			for id, cfg in Weapons do
				local standing = Ballistics.currentSpread(cfg, 0, false)
				local moving = Ballistics.currentSpread(cfg, 0, true)
				expect({ id, standing < moving }).toEqual({ id, true })
				expect({ id, moving <= cfg.MaxSpread }).toEqual({ id, true })
			end
		end)
	end)

	t.describe("sampleCone: 원뿔 안 균등 표본 (각도 = 퍼짐 × √u1, 방위 = 2π × u2)", function()
		local north = vec(0, 0, -1) -- 오른쪽 = +x, 위 = +y

		t.test("퍼짐 0 이면 dir 그대로", function()
			local result = Ballistics.sampleCone(north, 0, 0.7, 0.3)
			expect(result).toEqual(north)
			expect(Ballistics.sampleCone(north, -3, 0.7, 0.3)).toEqual(north)
		end)

		t.test("u1 = 0 이면 중심선(각도 0)", function()
			expectVec(Ballistics.sampleCone(north, 10, 0, 0.77), 0, 0, -1)
		end)

		t.test(
			"u1 = 1 이면 가장자리(각도 = 퍼짐), 방위 0 = 오른쪽, 0.25 = 위, 0.5 = 왼쪽, 0.75 = 아래",
			function()
				local s, c = math.sin(math.rad(10)), math.cos(math.rad(10))
				expectVec(Ballistics.sampleCone(north, 10, 1, 0), s, 0, -c)
				expectVec(Ballistics.sampleCone(north, 10, 1, 0.25), 0, s, -c)
				expectVec(Ballistics.sampleCone(north, 10, 1, 0.5), -s, 0, -c)
				expectVec(Ballistics.sampleCone(north, 10, 1, 0.75), 0, -s, -c)
			end
		)

		t.test("각도는 √u1 에 비례: u1 = 0.25 이면 퍼짐의 절반", function()
			local result = Ballistics.sampleCone(north, 8, 0.25, 0.1)
			expect(math.abs(angleDeg(result, north) - 4) < 1e-9).toBe(true)
		end)

		t.test(
			"결과는 항상 단위 벡터이고 퍼짐 각도 안(여러 방향, 고정 시드 → 결정적)",
			function()
				local rng = Rng.new(12345)
				local dirs = {
					north,
					vec(1, 0, 0),
					vec(0, 1, 0),
					vec(0, -1, 0),
					vec(0.6, 0.64, 0.48),
					vec(0, 0.9999999, 0.0004),
				}
				for _, dir in dirs do
					local unit = Ballistics.normalize(dir)
					for _ = 1, 100 do
						local sample = Ballistics.sampleCone(unit, 6, rng:float(), rng:float())
						expect(math.abs(length(sample) - 1) < 1e-9).toBe(true)
						expect(angleDeg(sample, unit) <= 6 + 1e-6).toBe(true)
					end
				end
			end
		)

		t.test("원뿔 안 균등: 각도 <= 퍼짐/√2 인 표본이 절반 정도(면적 비율)", function()
			local rng = Rng.new(777)
			local inner = 0
			local total = 2000
			for _ = 1, total do
				local sample = Ballistics.sampleCone(north, 10, rng:float(), rng:float())
				if angleDeg(sample, north) <= 10 / math.sqrt(2) then
					inner += 1
				end
			end
			expect(inner / total > 0.45 and inner / total < 0.55).toBe(true)
		end)
	end)

	t.describe("pelletDirections: 펠릿마다 rand() 를 u1, u2 순서로 두 번씩", function()
		local north = vec(0, 0, -1)

		t.test(
			"고정 수열을 주면 (u1, u2) 쌍이 순서대로 쓰이고 호출 횟수는 펠릿 수 × 2",
			function()
				local sequence = { 0.25, 0.5, 1, 0, 0.64, 0.25 }
				local calls = 0
				local function rand()
					calls += 1
					return sequence[calls]
				end
				local dirs = Ballistics.pelletDirections(north, 10, 3, rand)
				expect(calls).toBe(6)
				expect(#dirs).toBe(3)
				expect(dirs[1]).toEqual(Ballistics.sampleCone(north, 10, 0.25, 0.5))
				expect(dirs[2]).toEqual(Ballistics.sampleCone(north, 10, 1, 0))
				expect(dirs[3]).toEqual(Ballistics.sampleCone(north, 10, 0.64, 0.25))
			end
		)

		t.test("펠릿 1 개여도 같은 규칙(rand 두 번)", function()
			local calls = 0
			local dirs = Ballistics.pelletDirections(north, 5, 1, function()
				calls += 1
				return 0.3
			end)
			expect(calls).toBe(2)
			expect(#dirs).toBe(1)
		end)

		t.test("같은 시드면 같은 결과(결정적), 다른 시드면 다른 결과", function()
			local function run(seed)
				local rng = Rng.new(seed)
				return Ballistics.pelletDirections(north, 4.5, 8, function()
					return rng:float()
				end)
			end
			expect(run(1)).toEqual(run(1))
			expect(run(1)).never.toEqual(run(2))
		end)

		t.test("펠릿 수가 1 미만·정수 아님·NaN 이면 error(설정 실수)", function()
			for _, bad in { 0, -1, 1.5, 0 / 0, math.huge } do
				expect(function()
					Ballistics.pelletDirections(north, 4, bad, function()
						return 0.5
					end)
				end).toThrow("pellets")
			end
		end)
	end)

	t.describe(
		"muzzleOrigin: 눈 + 오른쪽·위·앞 오프셋(조준 방향 기준), 서버가 아는 눈 위치만 쓴다",
		function()
			local eye = vec(10, 5, 20)

			t.test("북쪽(0,0,-1): 오른쪽 = +x, 위 = +y, 앞 = -z", function()
				expectVec(Ballistics.muzzleOrigin(eye, vec(0, 0, -1), { 0.4, -0.3, 0.6 }), 10.4, 4.7, 19.4)
			end)

			t.test("동쪽(1,0,0): 오른쪽 = +z, 앞 = +x", function()
				expectVec(Ballistics.muzzleOrigin(eye, vec(1, 0, 0), { 0.4, -0.3, 0.6 }), 10.6, 4.7, 20.4)
			end)

			t.test("남쪽(0,0,1): 오른쪽 = -x", function()
				expectVec(Ballistics.muzzleOrigin(eye, vec(0, 0, 1), { 0.4, 0, 0 }), 9.6, 5, 20)
			end)

			t.test(
				"거의 수직(|y| >= 1 - 1e-6): 오른쪽 = (1,0,0) 로 고정해 특이점을 피한다",
				function()
					expectVec(Ballistics.muzzleOrigin(eye, vec(0, 1, 0), { 0.4, 0, 0.6 }), 10.4, 5.6, 20)
					expectVec(Ballistics.muzzleOrigin(eye, vec(0, -1, 0), { 0.4, 0, 0.6 }), 10.4, 4.4, 20)
				end
			)

			t.test(
				"어느 방향이든 앞 성분 = 방향 쪽으로 offset[3], 전체 거리 = 오프셋 길이",
				function()
					local rng = Rng.new(5)
					local offset = { 0.4, -0.3, 0.9 }
					local expectedDistance = math.sqrt(0.4 ^ 2 + 0.3 ^ 2 + 0.9 ^ 2)
					for _ = 1, 50 do
						local dir = Ballistics.normalize(vec(rng:range(-1, 1), rng:range(-1, 1), rng:range(-1, 1)))
						local origin = Ballistics.muzzleOrigin(eye, dir, offset)
						local delta = vec(origin.x - eye.x, origin.y - eye.y, origin.z - eye.z)
						expect(math.abs(dot(delta, dir) - 0.9) < 1e-9).toBe(true)
						expect(math.abs(length(delta) - expectedDistance) < 1e-9).toBe(true)
					end
				end
			)

			t.test("오프셋 0 이면 눈 위치 그대로, 오프셋이 비정상이면 error", function()
				expectVec(Ballistics.muzzleOrigin(eye, vec(0, 0, -1), { 0, 0, 0 }), 10, 5, 20)
				expect(function()
					Ballistics.muzzleOrigin(eye, vec(0, 0, -1), { 0.4, 0 / 0, 0.6 })
				end).toThrow("offset")
				expect(function()
					Ballistics.muzzleOrigin(eye, vec(0, 0, -1), { 0.4, 0 })
				end).toThrow("offset")
			end)

			t.test("실제 Config: 모든 무기의 총구 앞 오프셋이 MaxMuzzleForward 이하", function()
				for id, cfg in Weapons do
					expect({ id, cfg.MuzzleOffset[3] <= Combat.MaxMuzzleForward }).toEqual({ id, true })
				end
			end)
		end
	)

	t.describe("effectiveRange · falloff: 거리 감쇠(선형)", function()
		t.test("effectiveRange = min(Range, Config.Combat.MaxRange)", function()
			expect(Ballistics.effectiveRange(weapon, Combat)).toBe(300)
			expect(Ballistics.effectiveRange(weapon, { MaxRange = 120 })).toBe(120)
			expect(Ballistics.effectiveRange(weapon, { MaxRange = 300 })).toBe(300)
		end)

		for _, case in
			{
				{ "시작 거리 이하는 1", 0, 1 },
				{ "음수 거리도 1", -5, 1 },
				{ "정확히 FalloffStart 는 1", 40, 1 },
				{ "시작 직후는 선형으로 줄어든다", 41, 1 - 0.5 * 1 / 100 },
				{ "중간(90)은 0.75", 90, 0.75 },
				{ "끝 직전", 139, 0.5 + 0.5 * 1 / 100 },
				{ "정확히 FalloffEnd 는 MinDamageRatio", 140, 0.5 },
				{ "끝을 넘으면 MinDamageRatio 로 고정", 5000, 0.5 },
			}
		do
			t.test("falloff: " .. case[1], function()
				expect(Ballistics.falloff(weapon, case[2])).toBeNear(case[3], 1e-12)
			end)
		end

		t.test(
			"NaN 거리는 MinDamageRatio(가장 약하게), FalloffEnd <= FalloffStart 는 error(설정 실수)",
			function()
				expect(Ballistics.falloff(weapon, 0 / 0)).toBe(0.5)
				for _, bad in { { FalloffStart = 50, FalloffEnd = 50 }, { FalloffStart = 60, FalloffEnd = 10 } } do
					local cfg = table.clone(weapon)
					cfg.FalloffStart, cfg.FalloffEnd = bad.FalloffStart, bad.FalloffEnd
					expect(function()
						Ballistics.falloff(cfg, 10)
					end).toThrow("FalloffEnd")
				end
			end
		)

		t.test(
			"실제 Config: 감쇠는 거리에 따라 줄지 않는 쪽으로 뒤집히지 않는다(단조 비증가)",
			function()
				for id, cfg in Weapons do
					local previous = 1
					for distance = 0, cfg.FalloffEnd + 50, 5 do
						local ratio = Ballistics.falloff(cfg, distance)
						expect({ id, distance, ratio <= previous + 1e-12 }).toEqual({ id, distance, true })
						previous = ratio
					end
				end
			end
		)
	end)

	t.describe("부위 배율: R15·R6 부위 이름 → 그룹 → 배율, 모르는 부위는 몸통", function()
		local R15 = {
			Head = "Head",
			UpperTorso = "Torso",
			LowerTorso = "Torso",
			HumanoidRootPart = "Torso",
			LeftUpperArm = "Limb",
			LeftLowerArm = "Limb",
			LeftHand = "Limb",
			RightUpperArm = "Limb",
			RightLowerArm = "Limb",
			RightHand = "Limb",
			LeftUpperLeg = "Limb",
			LeftLowerLeg = "Limb",
			LeftFoot = "Limb",
			RightUpperLeg = "Limb",
			RightLowerLeg = "Limb",
			RightFoot = "Limb",
		}
		local R6 = {
			Head = "Head",
			Torso = "Torso",
			["Left Arm"] = "Limb",
			["Right Arm"] = "Limb",
			["Left Leg"] = "Limb",
			["Right Leg"] = "Limb",
		}

		t.test("R15 부위 이름 전부: 그룹과 배율(머리 2.0 · 몸통 1.0 · 팔다리 0.75)", function()
			for name, group in R15 do
				expect({ name, Ballistics.partGroup(Combat, name) }).toEqual({ name, group })
				expect({ name, Ballistics.partMultiplier(Combat, name) }).toEqual({ name, Combat.PartMultiplier[group] })
			end
		end)

		t.test("R6 부위 이름 전부", function()
			for name, group in R6 do
				expect({ name, Ballistics.partGroup(Combat, name) }).toEqual({ name, group })
				expect({ name, Ballistics.partMultiplier(Combat, name) }).toEqual({ name, Combat.PartMultiplier[group] })
			end
		end)

		t.test("머리 > 몸통 > 팔다리 순으로 배율이 크다(사양의 부위별 피해)", function()
			local head = Ballistics.partMultiplier(Combat, "Head")
			local torso = Ballistics.partMultiplier(Combat, "UpperTorso")
			local limb = Ballistics.partMultiplier(Combat, "LeftFoot")
			expect(head > torso and torso > limb and limb > 0).toBe(true)
		end)

		t.test("모르는 부위(액세서리 Handle 등)·nil 은 DefaultPartGroup(몸통)", function()
			for _, name in { "Handle", "", "head", "Accessory" } do
				expect(Ballistics.partGroup(Combat, name)).toBe(Combat.DefaultPartGroup)
				expect(Ballistics.partMultiplier(Combat, name)).toBe(Combat.PartMultiplier[Combat.DefaultPartGroup])
			end
			expect(Ballistics.partGroup(Combat, nil)).toBe(Combat.DefaultPartGroup)
		end)

		t.test("isHead: 그룹이 Head 인 부위만", function()
			expect(Ballistics.isHead(Combat, "Head")).toBe(true)
			for _, name in { "UpperTorso", "Torso", "LeftHand", "Right Arm", "Handle", "head" } do
				expect(Ballistics.isHead(Combat, name)).toBe(false)
			end
			expect(Ballistics.isHead(Combat, nil)).toBe(false)
		end)

		t.test(
			"그룹이 PartMultiplier 표에 없으면 배율 1 (설정이 그룹을 더 늘려도 안전)",
			function()
				local cfg =
					{ DefaultPartGroup = "Torso", PartMultiplier = { Torso = 1.5 }, PartGroups = { Wing = "Exotic" } }
				expect(Ballistics.partMultiplier(cfg, "Wing")).toBe(1)
				expect(Ballistics.partMultiplier(cfg, "Other")).toBe(1.5)
			end
		)
	end)

	t.describe("pelletDamage = Damage × 거리 감쇠 × 부위 배율", function()
		t.test("머리·몸통·팔다리 × 거리(시작·중간·끝)", function()
			-- 20 × 감쇠(0 → 1, 90 → 0.75, 140 → 0.5) × 부위(2.0 · 1.0 · 0.75)
			expect(Ballistics.pelletDamage(weapon, Combat, 0, "Head")).toBeNear(40, 1e-9)
			expect(Ballistics.pelletDamage(weapon, Combat, 0, "UpperTorso")).toBeNear(20, 1e-9)
			expect(Ballistics.pelletDamage(weapon, Combat, 0, "LeftHand")).toBeNear(15, 1e-9)
			expect(Ballistics.pelletDamage(weapon, Combat, 90, "Head")).toBeNear(30, 1e-9)
			expect(Ballistics.pelletDamage(weapon, Combat, 90, "Torso")).toBeNear(15, 1e-9)
			expect(Ballistics.pelletDamage(weapon, Combat, 140, "Right Leg")).toBeNear(7.5, 1e-9)
			expect(Ballistics.pelletDamage(weapon, Combat, 9999, "Head")).toBeNear(20, 1e-9)
		end)

		t.test("모르는 부위는 몸통 배율", function()
			expect(Ballistics.pelletDamage(weapon, Combat, 0, "Handle")).toBeNear(20, 1e-9)
			expect(Ballistics.pelletDamage(weapon, Combat, 0, nil)).toBeNear(20, 1e-9)
		end)

		t.test("거리가 NaN·무한대이면 0, 결과는 항상 0 이상 유한", function()
			expect(Ballistics.pelletDamage(weapon, Combat, 0 / 0, "Head")).toBe(0)
			expect(Ballistics.pelletDamage(weapon, Combat, math.huge, "Head")).toBe(0)
			local negative = table.clone(weapon)
			negative.Damage = -5
			expect(Ballistics.pelletDamage(negative, Combat, 0, "Head")).toBe(0)
			local huge = table.clone(weapon)
			huge.Damage = 1e308
			local wild = table.clone(Combat)
			wild.PartMultiplier = { Head = 1e308, Torso = 1 }
			expect(Ballistics.pelletDamage(huge, wild, 0, "Head")).toBe(0)
		end)

		t.test(
			"산탄: 펠릿 8 개가 모두 맞으면 합계 = 펠릿 피해 × 8 (합산은 서비스가 한다)",
			function()
				local shotgun = Weapons.Wpn_Shotgun_T1
				local per = Ballistics.pelletDamage(shotgun, Combat, 5, "UpperTorso")
				expect(per).toBeNear(shotgun.Damage, 1e-9)
				expect(per * shotgun.Pellets).toBeNear(shotgun.Damage * shotgun.Pellets, 1e-9)
			end
		)

		t.test("실제 Config: 사거리 끝에서도 피해가 0 이 되지 않는다(MinDamageRatio > 0)", function()
			for id, cfg in Weapons do
				local end_ = Ballistics.pelletDamage(cfg, Combat, Ballistics.effectiveRange(cfg, Combat), "LeftFoot")
				expect({ id, end_ > 0 }).toEqual({ id, true })
			end
		end)
	end)
end
