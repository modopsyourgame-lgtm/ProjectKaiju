--!nonstrict
-- 12-다 QualityRules 스펙. 사양: "모바일은 그래픽 품질과 표시 거리를 낮추는 설정을 Config로 둔다." / 12단계: "모바일 자동 감지 시 기본 Low, PC 는 High".
-- 확인하는 것: validate(설정 오류 문구) · defaultLevel(모바일 Low·PC High) · isValidLevel·resolve(복사본)·levels(복사본) · changedKeys(처음은 전부·바뀐 것만) ·
--   scaledCap(max(MinEffectCap, floor(base × scale)), 경계: base < 1·음수·NaN·무한·배율 0). 계약: docs/stages/stage-12-13.md §3.4.
return function(t)
	local expect = t.expect
	local QualityRules = t.load("shared/Logic/QualityRules")
	local Platform = t.load("shared/Config/Platform")
	local CFG = Platform.Quality

	local function copyCfg()
		local cfg = table.clone(CFG)
		cfg.Presets = {}
		for level, preset in CFG.Presets do
			cfg.Presets[level] = table.clone(preset)
		end
		cfg.Order = table.clone(CFG.Order)
		cfg.Default = table.clone(CFG.Default)
		return cfg
	end

	t.describe("기본 레벨", function()
		t.test("모바일 기본은 Low, PC 기본은 High", function()
			expect(QualityRules.defaultLevel(CFG, true)).toBe("Low")
			expect(QualityRules.defaultLevel(CFG, false)).toBe("High")
		end)

		t.test(
			"기본 레벨은 Config.Platform.Quality.Default 를 따른다(코드에 직접 쓰지 않는다)",
			function()
				local cfg = copyCfg()
				cfg.Default = { Mobile = "Medium", Pc = "Low" }
				expect(QualityRules.defaultLevel(cfg, true)).toBe("Medium")
				expect(QualityRules.defaultLevel(cfg, false)).toBe("Low")
			end
		)
	end)

	t.describe("validate", function()
		t.test("실제 설정은 문제가 없다", function()
			expect(QualityRules.validate(CFG)).toHaveLength(0)
		end)

		-- 이름 → 설정을 망가뜨리는 함수. 각각 문제가 하나 이상 나와야 한다.
		local broken = {
			["Order 가 비었다"] = function(cfg)
				cfg.Order = {}
			end,
			["Order 의 레벨이 Presets 에 없다"] = function(cfg)
				cfg.Presets.Medium = nil
			end,
			["Order 에 같은 레벨이 두 번"] = function(cfg)
				cfg.Order = { "Low", "Low", "High" }
			end,
			["불리언 자리에 숫자"] = function(cfg)
				cfg.Presets.Low.ShadowsEnabled = 1
			end,
			["FogEnd 음수"] = function(cfg)
				cfg.Presets.Low.FogEnd = -1
			end,
			["FogEnd NaN"] = function(cfg)
				cfg.Presets.Low.FogEnd = 0 / 0
			end,
			["DebrisScale 0"] = function(cfg)
				cfg.Presets.High.DebrisScale = 0
			end,
			["EffectCapScale 무한"] = function(cfg)
				cfg.Presets.High.EffectCapScale = math.huge
			end,
			["키 누락(TerrainDecoration)"] = function(cfg)
				cfg.Presets.Low.TerrainDecoration = nil
			end,
			["MinEffectCap 음수"] = function(cfg)
				cfg.MinEffectCap = -1
			end,
			["Default 가 Order 밖"] = function(cfg)
				cfg.Default.Mobile = "Ultra"
			end,
		}
		for name, mutate in broken do
			t.test("설정 오류를 잡는다: " .. name, function()
				local cfg = copyCfg()
				mutate(cfg)
				expect(#QualityRules.validate(cfg)).toBeGreaterThan(0)
			end)
		end

		t.test("표가 없으면(nil) 문제로 보고한다", function()
			expect(#QualityRules.validate(nil)).toBeGreaterThan(0)
		end)

		t.test("경계값: FogEnd 0 과 아주 작은 양수 배율은 통과", function()
			local cfg = copyCfg()
			cfg.Presets.High.FogEnd = 0
			cfg.Presets.Low.DebrisScale = 1e-9
			expect(QualityRules.validate(cfg)).toHaveLength(0)
		end)
	end)

	t.describe("레벨 조회", function()
		t.test("isValidLevel: Order 에 있는 문자열만 참", function()
			for _, level in CFG.Order do
				expect(QualityRules.isValidLevel(CFG, level)).toBe(true)
			end
			for _, bad in { "Ultra", "low", "", 1, true } do
				expect(QualityRules.isValidLevel(CFG, bad)).toBe(false)
			end
			expect(QualityRules.isValidLevel(CFG, nil)).toBe(false)
		end)

		t.test(
			"resolve: 프리셋 복사본을 주고 고쳐도 원본은 그대로, 모르는 레벨은 nil",
			function()
				local preset = QualityRules.resolve(CFG, "Low")
				expect(preset.FogEnd).toBe(CFG.Presets.Low.FogEnd)
				preset.FogEnd = 1
				expect(CFG.Presets.Low.FogEnd).never.toBe(1)
				expect(QualityRules.resolve(CFG, "Ultra")).toBeNil()
			end
		)

		t.test("levels: Order 복사본(순서 유지, 고쳐도 원본 그대로)", function()
			local list = QualityRules.levels(CFG)
			expect(list).toEqual({ "Low", "Medium", "High" })
			table.remove(list, 1)
			expect(#CFG.Order).toBe(3)
		end)
	end)

	t.describe("changedKeys", function()
		local low = CFG.Presets.Low
		local medium = CFG.Presets.Medium

		t.test("처음 적용(이전 nil)이면 모든 키", function()
			local changed = QualityRules.changedKeys(nil, low)
			local count = 0
			for key, value in changed do
				count += 1
				expect(value).toBe(low[key])
			end
			expect(count).toBe(5)
		end)

		t.test("같은 프리셋이면 바뀐 키가 없다", function()
			expect(next(QualityRules.changedKeys(low, table.clone(low)))).toBeNil()
		end)

		t.test("값이 다른 키만, 새 값으로", function()
			local changed = QualityRules.changedKeys(low, medium)
			expect(changed.ShadowsEnabled).toBe(true) -- false → true
			expect(changed.FogEnd).toBe(medium.FogEnd)
			expect(changed.DebrisScale).toBe(medium.DebrisScale)
			expect(changed.TerrainDecoration).toBeNil() -- 둘 다 false
		end)

		t.test("false 로 바뀐 불리언도 바뀐 키다(값이 거짓이어도 누락되지 않는다)", function()
			local changed = QualityRules.changedKeys(medium, low)
			expect(changed.ShadowsEnabled).toBe(false)
		end)
	end)

	t.describe("scaledCap = max(MinEffectCap, floor(base × scale))", function()
		local MIN = CFG.MinEffectCap

		t.test("보통 값", function()
			expect(QualityRules.scaledCap(CFG, 100, 0.5)).toBe(50)
			expect(QualityRules.scaledCap(CFG, 100, 1)).toBe(100)
			expect(QualityRules.scaledCap(CFG, 7, 0.75)).toBe(5) -- floor(5.25)
		end)

		t.test(
			"배율이 아주 작아도 최소 상한 아래로 내려가지 않는다(이펙트가 통째로 사라지지 않게)",
			function()
				expect(QualityRules.scaledCap(CFG, 10, 0.01)).toBe(MIN)
				expect(QualityRules.scaledCap(CFG, 10, 0)).toBe(MIN)
				expect(QualityRules.scaledCap(CFG, 10, -3)).toBe(MIN)
				local cfg = copyCfg()
				cfg.MinEffectCap = 4
				expect(QualityRules.scaledCap(cfg, 10, 0.1)).toBe(4)
				expect(QualityRules.scaledCap(cfg, 100, 0.5)).toBe(50)
			end
		)

		t.test("경계: base 1 은 곱하고, base 1 미만은 그대로", function()
			expect(QualityRules.scaledCap(CFG, 1, 0.5)).toBe(MIN)
			expect(QualityRules.scaledCap(CFG, 0.5, 0.5)).toBe(0.5)
			expect(QualityRules.scaledCap(CFG, 0, 0.5)).toBe(0)
		end)

		t.test("base 가 음수·NaN·숫자 아님이면 1", function()
			expect(QualityRules.scaledCap(CFG, -5, 0.5)).toBe(1)
			expect(QualityRules.scaledCap(CFG, 0 / 0, 0.5)).toBe(1)
			expect(QualityRules.scaledCap(CFG, "x", 0.5)).toBe(1)
		end)

		t.test("배율이 NaN·무한이면 base 그대로, base 가 무한이어도 그대로", function()
			expect(QualityRules.scaledCap(CFG, 40, 0 / 0)).toBe(40)
			expect(QualityRules.scaledCap(CFG, 40, math.huge)).toBe(40)
			expect(QualityRules.scaledCap(CFG, math.huge, 0.5)).toBe(math.huge)
		end)
	end)
end
