--!nonstrict
-- 12-다 품질 Config 정합 스펙. 사양: "모바일은 그래픽 품질과 표시 거리를 낮추는 설정을 Config로 둔다." / "모든 수치는 Config".
-- 확인하는 것: Config.Platform.Quality 가 QualityRules.validate 를 통과 · 낮은 레벨일수록 값이 줄거나 같다(High = 원래 값 유지 FogEnd 0) ·
--   설정 UI 수치(Config.Quality)·문구(Config.Strings.Quality)가 모든 레벨을 덮는다 · 프리셋이 곱하는 소비자 상한 키가 실제로 있다. 계약: docs/stages/stage-12-13.md §3.4·§4.
return function(t)
	local expect = t.expect
	local QualityRules = t.load("shared/Logic/QualityRules")
	local Platform = t.load("shared/Config/Platform")
	local Quality = t.load("shared/Config/Quality")
	local Strings = t.load("shared/Config/Strings")
	local Ui = t.load("shared/Config/Ui")
	local Combat = t.load("shared/Config/Combat")
	local Projectile = t.load("shared/Config/Projectile")
	local Destruction = t.load("shared/Config/Destruction")
	local CFG = Platform.Quality

	t.describe("프리셋 표", function()
		t.test("QualityRules.validate 를 통과하고 사양대로 모바일 기본 Low·PC 기본 High", function()
			expect(QualityRules.validate(CFG)).toHaveLength(0)
			expect(CFG.Default.Mobile).toBe("Low")
			expect(CFG.Default.Pc).toBe("High")
		end)

		t.test(
			"Order 는 Low → Medium → High 이고 낮을수록 배율·안개 거리가 작거나 같다",
			function()
				expect(CFG.Order).toEqual({ "Low", "Medium", "High" })
				local low, medium, high = CFG.Presets.Low, CFG.Presets.Medium, CFG.Presets.High
				expect(low.DebrisScale).toBeLessThanOrEqual(medium.DebrisScale)
				expect(medium.DebrisScale).toBeLessThanOrEqual(high.DebrisScale)
				expect(low.EffectCapScale).toBeLessThanOrEqual(medium.EffectCapScale)
				expect(medium.EffectCapScale).toBeLessThanOrEqual(high.EffectCapScale)
				expect(low.FogEnd).toBeLessThanOrEqual(medium.FogEnd)
				expect(high.FogEnd).toBe(0) -- 0 = 원래 값 유지(High 에서 복원)
				expect(high.EffectCapScale).toBe(1)
			end
		)

		t.test("Low 는 그림자를 끄고 High 는 켠다(모바일 부담 감소)", function()
			expect(CFG.Presets.Low.ShadowsEnabled).toBe(false)
			expect(CFG.Presets.High.ShadowsEnabled).toBe(true)
		end)

		t.test("지형 장식은 모든 품질 프리셋에서 빠져 있다", function()
			for _, level in CFG.Order do
				expect(CFG.Presets[level].TerrainDecoration).toBeNil()
			end
		end)
	end)

	t.describe("설정 UI 수치·문구", function()
		t.test("Config.Quality 의 층·재시도 수치가 있다(설정 패널이 무전 패널 위)", function()
			expect(Quality.DisplayOrder).toBeGreaterThan(Ui.Radio.DisplayOrder)
			expect(Quality.ButtonDisplayOrder).toBeType("number")
			for _, key in
				{
					"ApplyRetrySeconds",
					"ApplyRetryAttempts",
					"WaitForChildTimeout",
					"RowHeight",
					"RowGap",
					"PanelWidth",
					"Padding",
					"RowHintMinHeight",
				}
			do
				expect(Quality[key]).toBeType("number")
				expect(Quality[key]).toBeGreaterThan(0)
			end
			expect(Ui.Settings.OpenButtonSize[2]).toBeGreaterThanOrEqual(44)
		end)

		t.test("모든 레벨에 이름·설명 문구가 있다", function()
			for _, level in CFG.Order do
				expect(Strings.Quality.Levels[level]).toBeType("string")
				expect(Strings.Quality.LevelHints[level]).toBeType("string")
			end
			expect(Strings.Quality.Current).toContain("%s")
		end)
	end)

	t.describe("소비자 상한 키", function()
		t.test("프리셋 배율이 곱해지는 기본 상한이 정수 1 이상으로 있다", function()
			for _, value in
				{
					Combat.Fx.MaxLiveParts,
					Projectile.Client.MaxLiveProjectiles,
					Projectile.Client.MaxLiveExplosions,
				}
			do
				expect(value).toBeType("number")
				expect(value).toBeGreaterThanOrEqual(1)
				expect(value).toBe(math.floor(value))
			end
			expect(Destruction.Debris).toBeType("table")
		end)

		t.test("옛 Platform.DebrisScale 대체값도 남아 있다(QualityController 가 없을 때)", function()
			expect(Platform.Mobile.DebrisScale).toBeType("number")
			expect(Platform.Pc.DebrisScale).toBeType("number")
		end)
	end)
end
