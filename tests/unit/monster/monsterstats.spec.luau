--!nonstrict
-- 5a단계 monster-logic: Logic/MonsterStats(능력치·몸 기하·카메라 줌·밸런스 보조 공식). 계약: docs/stages/stage-5a.md §3.1·§9.2.
-- 사양 문장 "능력치 = 계열 기본값 × 서식지 배율(Config)"·"업그레이드는 괴수마다 따로, 승계되지 않는다"·"Tier 필드로 상위 괴수를 데이터만 추가해 늘린다".
return function(t)
	local expect = t.expect
	local MonsterStats = t.load("shared/Logic/MonsterStats")
	local Habitat = t.load("shared/Logic/Habitat")
	local Config = t.load("shared/Config/Monster")
	local Shop = t.load("shared/Config/Shop")
	local Monsters = t.load("shared/Data/Unlocks/Monsters")

	local ctx = { Config = Config, Upgrades = Shop.Upgrades }
	local Code = MonsterStats.Code

	local function deepCopy(value)
		if type(value) ~= "table" then
			return value
		end
		local copy = {}
		for key, inner in value do
			copy[key] = deepCopy(inner)
		end
		return copy
	end

	local function compute(family, habitat, extra)
		local input = { Family = family, Habitat = habitat, Tier = 1 }
		for key, value in extra or {} do
			input[key] = value
		end
		local stats, code = MonsterStats.compute(ctx, input)
		expect(code).toBeNil()
		return stats
	end

	local function waterEnv()
		return Habitat.environmentMultiplier(Config, "Sea", Habitat.Env.Water)
	end

	local function landEnv()
		return Habitat.environmentMultiplier(Config, "Sea", Habitat.Env.Land)
	end

	t.describe("능력치 = 계열 기본값 × 서식지 배율", function()
		t.test("육지형 Tier1 은 계열 기본값 그대로(배율 1.0)", function()
			local bio = compute("Bio", "Land")
			expect(bio.MaxHealth).toBeNear(Config.Family.Bio.MaxHealth, 1e-9)
			expect(bio.WalkSpeed).toBeNear(Config.Family.Bio.WalkSpeed, 1e-9)
			expect(bio.RegenPerSecond).toBeNear(Config.Family.Bio.RegenPerSecond, 1e-9)
			expect(bio.DetectionRange).toBeNear(Config.Family.Bio.DetectionRange, 1e-9)
			expect(bio.AttackDamage).toBeNear(Config.Family.Bio.AttackDamage, 1e-9)
			expect(bio.AttackRate).toBeNear(1, 1e-9)
			expect(bio.AttackCooldown).toBeNear(Config.Family.Bio.AttackCooldown, 1e-9)
			expect(bio.AttackRange).toBeNear(Config.Melee.Range, 1e-9)
			expect(bio.JumpPower).toBe(Config.Body.JumpPower)
		end)

		t.test("항공형은 서식지 배율을 곱한다(체력 낮음·속도 위주·감지 넓음)", function()
			local land = compute("Bio", "Land")
			local air = compute("Bio", "Air")
			expect(air.MaxHealth).toBeNear(land.MaxHealth * Config.Habitat.Air.MaxHealth, 1e-6)
			expect(air.WalkSpeed).toBeNear(land.WalkSpeed * Config.Habitat.Air.WalkSpeed, 1e-6)
			expect(air.DetectionRange).toBeNear(land.DetectionRange * Config.Habitat.Air.DetectionRange, 1e-6)
			expect(air.WalkSpeed).toBeGreaterThan(land.WalkSpeed)
		end)

		t.test(
			"생물형 = 체력 높음·속도 빠름·감지 좁음 / 비생물형 = 체력 낮음·재생 높음·속도 느림·감지 매우 넓음",
			function()
				for _, habitat in { "Land", "Sea", "Air" } do
					local bio = compute("Bio", habitat)
					local non = compute("NonBio", habitat)
					expect(bio.MaxHealth).toBeGreaterThan(non.MaxHealth)
					expect(bio.WalkSpeed).toBeGreaterThan(non.WalkSpeed)
					expect(bio.DetectionRange).toBeLessThan(non.DetectionRange)
					expect(non.RegenPerSecond).toBeGreaterThan(bio.RegenPerSecond)
					expect(non.DetectionRange).toBeGreaterThanOrEqual(2 * bio.DetectionRange)
				end
			end
		)

		t.test(
			"스캐폴딩 비교표의 값(생물형 육지 60000·비생물형 육지 39000/재생 360/감지 1000)",
			function()
				expect(compute("Bio", "Land").MaxHealth).toBeNear(60000, 1e-6)
				local non = compute("NonBio", "Land")
				expect(non.MaxHealth).toBeNear(39000, 1e-6)
				expect(non.RegenPerSecond).toBeNear(360, 1e-6)
				expect(non.DetectionRange).toBeNear(1000, 1e-6)
			end
		)

		t.test("Tier·서식지·환경·업그레이드 배율이 모두 곱해진다(작은 시험 표)", function()
			local config = deepCopy(Config)
			config.Tier[2] = { MaxHealth = 2, AttackRate = 1.5 }
			config.Habitat.Sea.MaxHealth = 1.25
			local stats, code = MonsterStats.compute({ Config = config, Upgrades = Shop.Upgrades }, {
				Family = "Bio",
				Habitat = "Sea",
				Tier = 2,
				Levels = { MaxHealth = 5 },
				EnvMultiplier = { MaxHealth = 1.4, AttackRate = 2 },
			})
			expect(code).toBeNil()
			-- 60000 × Tier 2 × 서식지 1.25 × 환경 1.4 × (1 + 0.06 × 5)
			expect(stats.MaxHealth).toBeNear(60000 * 2 * 1.25 * 1.4 * 1.3, 1e-6)
			-- 공격속도 = 1 × Tier 1.5 × 서식지 1.0 × 환경 2 → 쿨다운 = 1.2 ÷ 3
			expect(stats.AttackRate).toBeNear(3, 1e-9)
			expect(stats.AttackCooldown).toBeNear(Config.Family.Bio.AttackCooldown / 3, 1e-9)
		end)

		t.test("표에 없는 Stat 키의 배율은 1.0(환경 표가 일부만 있어도)", function()
			local stats = compute("Bio", "Sea", { EnvMultiplier = { AttackRate = 1.4 } })
			expect(stats.MaxHealth).toBeNear(60000, 1e-6)
			expect(stats.AttackCooldown).toBeNear(Config.Family.Bio.AttackCooldown / 1.4, 1e-9)
		end)

		t.test("바다형 사거리는 서식지 배율(1.2)이 곱해진다", function()
			expect(compute("Bio", "Sea").AttackRange).toBeNear(
				Config.Melee.Range * Config.Habitat.Sea.AttackRange,
				1e-9
			)
		end)
	end)

	t.describe(
		"바다형: 물에서는 우월, 육지에서는 공격속도가 크게 느리다(환경 배율)",
		function()
			t.test("물 = 체력·속도·공격속도 모두 육지보다 높다", function()
				local water = compute("Bio", "Sea", { EnvMultiplier = waterEnv() })
				local land = compute("Bio", "Sea", { EnvMultiplier = landEnv() })
				expect(water.MaxHealth).toBeGreaterThan(land.MaxHealth)
				expect(water.WalkSpeed).toBeGreaterThan(land.WalkSpeed)
				expect(water.AttackRate).toBeGreaterThan(land.AttackRate)
				expect(water.AttackCooldown).toBeLessThan(land.AttackCooldown)
			end)

			t.test("육지 공격속도 0.4 → 쿨다운이 2.5 배", function()
				local land = compute("Bio", "Sea", { EnvMultiplier = landEnv() })
				expect(land.AttackCooldown).toBeNear(
					Config.Family.Bio.AttackCooldown / Config.Environment.Sea.Land.AttackRate,
					1e-9
				)
			end)
		end
	)

	t.describe("업그레이드: 괴수마다 따로, 레벨당 선형 효과, 최대 레벨로 자른다", function()
		t.test("최대 체력 5 레벨 = ×(1 + PerLevel × 5), 다른 Stat 은 그대로", function()
			local base = compute("Bio", "Land")
			local up = compute("Bio", "Land", { Levels = { MaxHealth = 5 } })
			expect(up.MaxHealth).toBeNear(base.MaxHealth * (1 + Config.UpgradeEffect.MaxHealth.PerLevel * 5), 1e-6)
			expect(up.RegenPerSecond).toBe(base.RegenPerSecond)
			expect(up.DetectionRange).toBe(base.DetectionRange)
		end)

		t.test("감지 범위·재생력 업그레이드는 각자의 Stat 에만 작용한다", function()
			local base = compute("NonBio", "Land")
			local up = compute("NonBio", "Land", { Levels = { DetectionRange = 2, Regen = 3 } })
			expect(up.DetectionRange).toBeNear(
				base.DetectionRange * (1 + Config.UpgradeEffect.DetectionRange.PerLevel * 2),
				1e-6
			)
			expect(up.RegenPerSecond).toBeNear(
				base.RegenPerSecond * (1 + Config.UpgradeEffect.Regen.PerLevel * 3),
				1e-6
			)
			expect(up.MaxHealth).toBe(base.MaxHealth)
		end)

		t.test(
			"레벨은 Config.Shop 의 최대 레벨로 자른다(최대 레벨 초과·무한대도 최대와 같다)",
			function()
				local atMax = compute("Bio", "Land", { Levels = { MaxHealth = Shop.Upgrades.MaxHealth.MaxLevel } })
				expect(compute("Bio", "Land", { Levels = { MaxHealth = 999 } }).MaxHealth).toBe(atMax.MaxHealth)
				expect(compute("Bio", "Land", { Levels = { MaxHealth = math.huge } }).MaxHealth).toBe(atMax.MaxHealth)
				expect(atMax.MaxHealth).toBeNear(60000 * (1 + Config.UpgradeEffect.MaxHealth.PerLevel * 10), 1e-6)
			end
		)

		t.test("이상한 레벨(문자열·NaN·음수·nil)은 0, 소수는 내림", function()
			local base = compute("Bio", "Land").MaxHealth
			for _, bad in { "5", 0 / 0, -3, -math.huge, true, {} } do
				expect(compute("Bio", "Land", { Levels = { MaxHealth = bad } }).MaxHealth).toBe(base)
			end
			expect(compute("Bio", "Land", { Levels = {} }).MaxHealth).toBe(base)
			local floored = compute("Bio", "Land", { Levels = { MaxHealth = 2.9 } }).MaxHealth
			expect(floored).toBe(compute("Bio", "Land", { Levels = { MaxHealth = 2 } }).MaxHealth)
		end)

		t.test("upgradeMultiplier: 모르는 업그레이드는 1.0, 알면 1 + PerLevel × 레벨", function()
			expect(MonsterStats.upgradeMultiplier(ctx, "Nope", 5)).toBe(1)
			expect(MonsterStats.upgradeMultiplier(ctx, "Regen", 4)).toBeNear(
				1 + Config.UpgradeEffect.Regen.PerLevel * 4,
				1e-12
			)
			expect(MonsterStats.upgradeMultiplier(ctx, "Regen", 0)).toBe(1)
		end)

		t.test(
			"승계 없음: 한 괴수의 레벨은 다른 괴수 계산에 영향이 없다(레벨은 호출마다 입력)",
			function()
				local leveled = compute("Bio", "Land", { Levels = { MaxHealth = 10 } })
				local other = compute("Bio", "Air")
				expect(other.MaxHealth).toBeNear(60000 * Config.Habitat.Air.MaxHealth, 1e-6)
				expect(leveled.MaxHealth).toBeGreaterThan(other.MaxHealth)
				-- 같은 입력을 다시 계산해도 같은 결과(상태 없음)
				expect(compute("Bio", "Air").MaxHealth).toBe(other.MaxHealth)
			end
		)
	end)

	t.describe("Tier 확장: 데이터(행)만 추가하면 상위 괴수가 늘어난다", function()
		t.test("Tier 표에 2 행을 추가하면 Tier 2 가 계산된다, 없는 Tier 는 UnknownTier", function()
			local config = deepCopy(Config)
			config.Tier[2] = { MaxHealth = 2, WalkSpeed = 1.1 }
			local ctx2 = { Config = config, Upgrades = Shop.Upgrades }
			local stats = MonsterStats.compute(ctx2, { Family = "Bio", Habitat = "Land", Tier = 2 })
			expect(stats.MaxHealth).toBeNear(120000, 1e-6)
			expect(stats.WalkSpeed).toBeNear(36 * 1.1, 1e-9)
			local missing, code = MonsterStats.compute(ctx2, { Family = "Bio", Habitat = "Land", Tier = 3 })
			expect(missing).toBeNil()
			expect(code).toBe(Code.UnknownTier)
		end)

		t.test("카탈로그의 모든 괴수(Family·Habitat·Tier)가 계산된다", function()
			local count = 0
			for _, def in Monsters do
				if def.Kind == "Monster" then
					local stats, code =
						MonsterStats.compute(ctx, { Family = def.Family, Habitat = def.Habitat, Tier = def.Tier })
					expect(code).toBeNil()
					expect(stats.MaxHealth).toBeGreaterThan(0)
					count += 1
				end
			end
			expect(count).toBe(14)
		end)
	end)

	t.describe("입력 검증: 외부 값은 오류 없이 (nil, 코드)", function()
		local function codeOf(input)
			local stats, code = MonsterStats.compute(ctx, input)
			expect(stats).toBeNil()
			return code
		end

		t.test("입력이 테이블이 아니거나 문자열 필드가 문자열이 아니면 BadInput", function()
			expect(codeOf(nil)).toBe(Code.BadInput)
			expect(codeOf("Bio")).toBe(Code.BadInput)
			expect(codeOf({ Family = 5, Habitat = "Land", Tier = 1 })).toBe(Code.BadInput)
			expect(codeOf({ Family = "Bio", Habitat = nil, Tier = 1 })).toBe(Code.BadInput)
			expect(codeOf({ Family = "Bio", Habitat = "Land", Tier = 1, Levels = 3 })).toBe(Code.BadInput)
			expect(codeOf({ Family = "Bio", Habitat = "Land", Tier = 1, EnvMultiplier = "x" })).toBe(Code.BadInput)
		end)

		t.test("모르는 계열·서식지·Tier(정수 아님·문자열·NaN 포함)", function()
			expect(codeOf({ Family = "Machine", Habitat = "Land", Tier = 1 })).toBe(Code.UnknownFamily)
			expect(codeOf({ Family = "Bio", Habitat = "Space", Tier = 1 })).toBe(Code.UnknownHabitat)
			for _, tier in { 0, 3, 1.5, "1", 0 / 0, math.huge, -1 } do
				expect(codeOf({ Family = "Bio", Habitat = "Land", Tier = tier })).toBe(Code.UnknownTier)
			end
			expect(codeOf({ Family = "Bio", Habitat = "Land" })).toBe(Code.UnknownTier)
		end)

		t.test("입력을 바꾸지 않고 같은 입력은 같은 결과(결정적)", function()
			local input = {
				Family = "Bio",
				Habitat = "Sea",
				Tier = 1,
				Levels = { Regen = 4 },
				EnvMultiplier = { MaxHealth = 1.4 },
			}
			local frozen = table.freeze(input)
			table.freeze(frozen.Levels)
			table.freeze(frozen.EnvMultiplier)
			local a = MonsterStats.compute(ctx, frozen)
			local b = MonsterStats.compute(ctx, frozen)
			expect(a).toEqual(b)
		end)
	end)

	t.describe("설정이 틀리면 빨리 드러낸다(error)", function()
		t.test("Config 표가 빠졌거나 숫자가 틀리면 error", function()
			local broken = deepCopy(Config)
			broken.Family = nil
			expect(function()
				MonsterStats.compute(
					{ Config = broken, Upgrades = Shop.Upgrades },
					{ Family = "Bio", Habitat = "Land", Tier = 1 }
				)
			end).toThrow("Family")
			local zero = deepCopy(Config)
			zero.Family.Bio.MaxHealth = 0
			expect(function()
				MonsterStats.compute(
					{ Config = zero, Upgrades = Shop.Upgrades },
					{ Family = "Bio", Habitat = "Land", Tier = 1 }
				)
			end).toThrow("MaxHealth")
			local noUpgrade = deepCopy(Shop.Upgrades)
			noUpgrade.Regen = nil
			expect(function()
				MonsterStats.compute(
					{ Config = Config, Upgrades = noUpgrade },
					{ Family = "Bio", Habitat = "Land", Tier = 1 }
				)
			end).toThrow("Regen")
		end)

		t.test("표의 배율이 0 이하이면 error", function()
			local config = deepCopy(Config)
			config.Habitat.Land.WalkSpeed = -1
			expect(function()
				MonsterStats.compute(
					{ Config = config, Upgrades = Shop.Upgrades },
					{ Family = "Bio", Habitat = "Land", Tier = 1 }
				)
			end).toThrow("WalkSpeed")
		end)
	end)

	t.describe("몸 기하·카메라 줌", function()
		local measure = { ModelHeight = 40, RootHeight = 8, RootBottomAboveModelBottom = 12 }

		t.test(
			"HipHeight = 루트 바닥 높이 + 여유, 스폰 높이 = HipHeight + 루트/2 + 여유, 카메라 오프셋 = 높이 × 비율",
			function()
				local geometry = MonsterStats.geometry(Config, measure)
				expect(geometry.HipHeight).toBeNear(12 + Config.Body.HipClearance, 1e-9)
				expect(geometry.SpawnLift).toBeNear(
					12 + Config.Body.HipClearance + 4 + Config.Body.SpawnClearance,
					1e-9
				)
				expect(geometry.CameraOffsetY).toBeNear(40 * Config.Camera.OffsetPerBodyHeight, 1e-9)
			end
		)

		t.test("루트가 몸 바닥과 같으면(0) 여유만, 음수는 0 으로 본다", function()
			expect(
				MonsterStats.geometry(Config, { ModelHeight = 40, RootHeight = 8, RootBottomAboveModelBottom = 0 }).HipHeight
			).toBe(Config.Body.HipClearance)
			expect(
				MonsterStats.geometry(Config, { ModelHeight = 40, RootHeight = 8, RootBottomAboveModelBottom = -5 }).HipHeight
			).toBe(Config.Body.HipClearance)
		end)

		t.test("측정값이 유한한 양수가 아니면 error", function()
			for _, bad in { 0, -1, 0 / 0, math.huge, "5" } do
				expect(function()
					MonsterStats.geometry(Config, { ModelHeight = bad, RootHeight = 8, RootBottomAboveModelBottom = 0 })
				end).toThrow("ModelHeight")
				expect(function()
					MonsterStats.geometry(
						Config,
						{ ModelHeight = 40, RootHeight = bad, RootBottomAboveModelBottom = 0 }
					)
				end).toThrow("RootHeight")
			end
			expect(function()
				MonsterStats.geometry(Config, { ModelHeight = 40, RootHeight = 8, RootBottomAboveModelBottom = 0 / 0 })
			end).toThrow("RootBottomAboveModelBottom")
		end)

		t.test(
			"카메라 줌: Max = 높이 × 비율, Min = 높이 × 비율(Max 를 넘지 않는다), 상한 MaxZoomCap",
			function()
				local distances = MonsterStats.cameraDistances(Config, 40)
				expect(distances.Max).toBeNear(40 * Config.Camera.MaxZoomPerBodyHeight, 1e-9)
				expect(distances.Min).toBeNear(40 * Config.Camera.MinZoomPerBodyHeight, 1e-9)
				local huge = MonsterStats.cameraDistances(Config, 1e6)
				expect(huge.Max).toBe(Config.Camera.MaxZoomCap)
				expect(huge.Min).toBeLessThanOrEqual(huge.Max)
				local tiny = deepCopy(Config)
				tiny.Camera.MinZoomPerBodyHeight = 99
				expect(MonsterStats.cameraDistances(tiny, 10).Min).toBe(MonsterStats.cameraDistances(tiny, 10).Max)
			end
		)

		t.test("카메라 줌: 몸 높이가 유한한 양수가 아니면 error", function()
			for _, bad in { 0, -4, 0 / 0, math.huge } do
				expect(function()
					MonsterStats.cameraDistances(Config, bad)
				end).toThrow("몸 높이")
			end
		end)
	end)

	t.describe("밸런스 보조: humanDps·timeToKill", function()
		local weapon = {
			Damage = 20,
			Pellets = 2,
			RoundsPerMinute = 240,
			MagazineSize = 4,
			ReloadTime = 1,
			FalloffStart = 40,
			FalloffEnd = 140,
			MinDamageRatio = 0.5,
		}
		local combat = {
			DefaultPartGroup = "Torso",
			PartMultiplier = { Head = 2, Torso = 1, Limb = 0.75 },
			PartGroups = { Head = "Head", LeftHand = "Limb" },
			VersusMultiplier = { Military = { Monster = 2 } },
		}
		local function target(extra)
			local result = { Faction = "Military", HitPart = "Body", Distance = 90, HitRatio = 0.5 }
			for key, value in extra or {} do
				result[key] = value
			end
			return result
		end

		t.test(
			"DPS = 피해 × 감쇠 × 펠릿 × 부위 × 진영상대 × 명중률 × 초당 발사 × 사격 비율",
			function()
				-- 20 × 0.75(감쇠 90) × 2 × 1(기본 부위 Torso) × 2 × 0.5 × 4 발/초 × (탄창 1 초 / (1 + 재장전 1 초))
				expect(MonsterStats.humanDps(weapon, combat, target())).toBeNear(
					20 * 0.75 * 2 * 1 * 2 * 0.5 * 4 * 0.5,
					1e-9
				)
			end
		)

		t.test("감쇠: 시작 이하 1.0, 끝 이상 MinDamageRatio, 사이는 선형", function()
			local near = MonsterStats.humanDps(weapon, combat, target({ Distance = 10 }))
			local mid = MonsterStats.humanDps(weapon, combat, target({ Distance = 90 }))
			local far = MonsterStats.humanDps(weapon, combat, target({ Distance = 5000 }))
			expect(mid / near).toBeNear(0.75, 1e-9)
			expect(far / near).toBeNear(0.5, 1e-9)
		end)

		t.test("부위: 표의 부위는 그룹 배율, 표에 없으면 DefaultPartGroup", function()
			local base = MonsterStats.humanDps(weapon, combat, target())
			expect(MonsterStats.humanDps(weapon, combat, target({ HitPart = "Head" })) / base).toBeNear(2, 1e-9)
			expect(MonsterStats.humanDps(weapon, combat, target({ HitPart = "LeftHand" })) / base).toBeNear(0.75, 1e-9)
		end)

		t.test("설정이 틀리면 error(감쇠 끝 <= 시작, 모르는 진영)", function()
			local bad = table.clone(weapon)
			bad.FalloffEnd = 40
			expect(function()
				MonsterStats.humanDps(bad, combat, target())
			end).toThrow("Falloff")
			expect(function()
				MonsterStats.humanDps(weapon, combat, target({ Faction = "Nobody" }))
			end).toThrow("VersusMultiplier")
		end)

		t.test("timeToKill: 순 피해가 있으면 체력 ÷ (DPS - 재생), 없으면 math.huge", function()
			expect(MonsterStats.timeToKill(1000, 100, 200)).toBeNear(10, 1e-9)
			expect(MonsterStats.timeToKill(1000, 100, 100)).toBe(math.huge)
			expect(MonsterStats.timeToKill(1000, 300, 100)).toBe(math.huge)
			expect(MonsterStats.timeToKill(1000, 0, 0 / 0)).toBe(math.huge)
		end)
	end)
end
