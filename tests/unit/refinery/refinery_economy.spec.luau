--!nonstrict
-- D-403 4단계: 정제소 경제 보고서(tests/support/RefineryEconomy)와 docs/ECONOMY.md 표.
-- 확인하는 것: 수입 계산(무기 지속 피해·분당 포인트)·모금 시간 공식·표의 차량 목록이 진짜 해금 대상과 같다·임시값 안전선(건설비·해금비·소환비가 민간인 수입에 비해 말이 되는 범위)·문서 표가 데이터와 같다.
-- 확인하지 못하는 것: 실제 플레이에서의 명중률·교전 시간(가정) → PROGRESS.md 의 사용자 직접 확인 목록.
local RefineryEconomy = require("../../support/RefineryEconomy")

return function(t)
	local expect = t.expect
	local report = RefineryEconomy.new(t)
	local config = report.Data.Config
	local Cfg = config.Refinery
	local Refinery = t.load("shared/Logic/Refinery")

	local function scenario(name)
		for _, entry in Cfg.Economy.Scenarios do
			if entry.Name == name then
				return entry
			end
		end
		error("시나리오가 없다: " .. name)
	end

	t.describe("수입 계산", function()
		t.test(
			"무기 지속 피해는 재장전을 포함한다(소총 26 × 탄창 30 ÷ (3초 + 재장전 2.2초) = 150)",
			function()
				local rifle = config.Weapons.Wpn_Rifle_T1
				local expected = rifle.Pellets
					* rifle.Damage
					* rifle.MagazineSize
					/ (rifle.MagazineSize / (rifle.RoundsPerMinute / 60) + rifle.ReloadTime)
				expect(math.abs(report.WeaponDps("Wpn_Rifle_T1") - expected) < 1e-9).toBe(true)
				expect(math.abs(report.WeaponDps("Wpn_Rifle_T1") - 150) < 1e-9).toBe(true)
				-- 산탄총: 펠릿 8 × 9 × 6발 ÷ (6 ÷ (70/60) + 2.6)
				local shotgun = config.Weapons.Wpn_Shotgun_T1
				local cycle = shotgun.MagazineSize / (shotgun.RoundsPerMinute / 60) + shotgun.ReloadTime
				expect(math.abs(report.WeaponDps("Wpn_Shotgun_T1") - 8 * 9 * 6 / cycle) < 1e-9).toBe(true)
			end
		)

		t.test("가장 센 무기를 고른다(지금은 소총)", function()
			local id, dps = report.BestWeapon()
			expect(id).toBe("Wpn_Rifle_T1")
			for _, weaponId in Cfg.Economy.Weapons do
				expect(report.WeaponDps(weaponId) <= dps + 1e-9).toBe(true)
			end
		end)

		t.test(
			"분당 수입 = 지속 피해 × 명중률 × 교전 비율 × 60 × 피해당 포인트 × 모금 비율",
			function()
				local normal = scenario("보통")
				local expected = 150
					* normal.Accuracy
					* normal.Engaged
					* 60
					* config.Points.DamageRate.Civilian
					* Cfg.Economy.DonationShare
				expect(math.abs(report.Income(normal) - expected) < 1e-9).toBe(true)
				-- 시나리오가 좋을수록 수입이 늘어난다
				expect(report.Income(scenario("낮음")) < report.Income(normal)).toBe(true)
				expect(report.Income(normal) < report.Income(scenario("높음"))).toBe(true)
			end
		)

		t.test("모금 시간은 사람 수에 반비례하고 비용에 비례한다", function()
			expect(report.Minutes(12000, 100, 1)).toBe(120)
			expect(report.Minutes(12000, 100, 10)).toBe(12)
			expect(report.Minutes(24000, 100, 10)).toBe(24)
			expect(report.Minutes(12000, 200, 10)).toBe(6)
		end)
	end)

	t.describe("해금 대상 표", function()
		local rows = report.Rows()

		t.test(
			"표의 차량은 서버가 쓰는 해금 대상과 같다(81대, 함선·초계기·기본 차량 없음)",
			function()
				local eligible = Refinery.eligibleList(Cfg, report.Data.Registry.Vehicles)
				expect(#rows).toBe(#eligible)
				local seen = {}
				for _, row in rows do
					seen[row.Id] = true
				end
				for _, id in eligible do
					expect({ id, seen[id] }).toEqual({ id, true })
				end
				for _, row in rows do
					expect(row.Group ~= "Ship" and row.Group ~= "Rifle").toBe(true)
					expect(string.sub(row.Id, 1, 3)).toBe("Eq_")
				end
			end
		)

		t.test("해금비·소환비는 군 해금가에서 Config 배수로 나온다", function()
			for _, row in rows do
				expect(row.Price).toBe(config.Shop.Prices[row.Id])
				expect(row.UnlockCost).toBe(math.max(1, math.floor(row.Price * Cfg.Unlock.PriceMultiplier + 0.5)))
				expect(row.SummonFee).toBe(math.max(1, math.floor(row.Price * Cfg.Summon.PriceFraction + 0.5)))
				expect(row.MilitaryFee).toBe(
					math.max(1, math.floor(row.Price * config.Vehicle.Summon.CostFraction + 0.5))
				)
				expect(row.SummonFee < row.MilitaryFee).toBe(true)
			end
		end)

		t.test("대표 차량은 모두 해금 대상이다", function()
			local seen = {}
			for _, row in rows do
				seen[row.Id] = true
			end
			for _, id in Cfg.Economy.Representatives do
				expect({ id, seen[id] }).toEqual({ id, true })
			end
		end)
	end)

	t.describe("임시값 안전선(고치려면 Config.Refinery 와 docs/ECONOMY.md 를 같이 본다)", function()
		local rows = report.Rows()
		local normal = report.Income(scenario("보통"))
		local high = report.Income(scenario("높음"))

		t.test(
			"건설비는 해금 대상 중 가장 비싼 군 차량 해금가보다 높고 민간 차량의 15배 이상이다",
			function()
				local dearest = 0
				for _, row in rows do
					dearest = math.max(dearest, row.Price)
				end
				expect(Cfg.Build.Cost > dearest).toBe(true)
				expect(
					Cfg.Build.Cost >= 15 * math.max(config.Shop.Prices.Civ_Vehicle_1, config.Shop.Prices.Civ_Vehicle_2)
				).toBe(true)
			end
		)

		t.test(
			"건설비: 숙련 1명(높음)이 2시간 안에, 평균 1명(보통)이 4시간 안에 모은다",
			function()
				expect(report.Minutes(Cfg.Build.Cost, high, 1) <= 120).toBe(true)
				expect(report.Minutes(Cfg.Build.Cost, normal, 1) <= 240).toBe(true)
			end
		)

		t.test(
			"해금비: 평균 10명이 모으면 가장 싼 차량은 15분 안에, 가장 비싼 차량은 3시간 안에 된다",
			function()
				local cheapest, dearest = math.huge, 0
				for _, row in rows do
					cheapest, dearest = math.min(cheapest, row.UnlockCost), math.max(dearest, row.UnlockCost)
				end
				expect(report.Minutes(cheapest, normal, 10) <= 15).toBe(true)
				expect(report.Minutes(dearest, normal, 10) <= 180).toBe(true)
			end
		)

		t.test(
			"해금비는 혼자서는 군인이 사는 값보다 훨씬 비싸고, 인원이 많을수록 1인당 부담이 군인 구매가보다 가벼워진다",
			function()
				expect(Cfg.Unlock.PriceMultiplier >= 5).toBe(true) -- 혼자 모으면 군인 구매의 5배 이상 → 여럿이 모으도록 이끈다
				expect(Cfg.Unlock.PriceMultiplier / math.max(table.unpack(Cfg.Economy.GroupSizes)) < 1).toBe(true)
			end
		)

		t.test(
			"정제소 소환비는 평균 1명이 3분 안에 버는 금액 이하(자주 소환해도 부담이 크지 않다)",
			function()
				for _, row in rows do
					expect(report.Minutes(row.SummonFee, normal, 1) <= 3).toBe(true)
				end
			end
		)
	end)

	t.describe("보고서 글", function()
		local markdown = report.Markdown()

		t.test("건설비·해금 시간·소환비 표와 시나리오가 있다", function()
			for _, text in
				{
					"### 정제소 경제 보고",
					"#### 건설비",
					"#### 해금까지 걸리는 시간",
					"#### 묶음별 해금 시간 범위",
					"#### 소환비",
					"| 보통 |",
					"| 10명 |",
					"Wpn_Rifle_T1",
					"F-22 Raptor",
				}
			do
				expect({ text, string.find(markdown, text, 1, true) ~= nil }).toEqual({ text, true })
			end
		end)

		t.test("배수를 바꾸면 표가 따라 바뀐다(손으로 적은 값이 없다)", function()
			local other = RefineryEconomy.new(t, {})
			expect(other.Markdown()).toBe(markdown) -- 같은 Config 는 같은 글
			local data = other.Data
			data.Config.Refinery.Unlock.PriceMultiplier = 20
			expect(other.Markdown() ~= markdown).toBe(true)
			expect(string.find(other.Markdown(), "× 20", 1, true) ~= nil).toBe(true)
		end)

		t.test(
			"docs/ECONOMY.md 의 표는 지금 데이터와 같다(고치면 lune run tools/economy/refinery --write)",
			function()
				local text = string.gsub(t.readFile("docs/ECONOMY.md"), "\r\n", "\n")
				local first, afterBegin = string.find(text, RefineryEconomy.Begin, 1, true)
				local last = string.find(text, RefineryEconomy.End, 1, true)
				expect(first ~= nil and last ~= nil).toBe(true)
				local inDoc = string.sub(text, afterBegin + 2, last - 2)
				if inDoc ~= markdown then
					error(
						"docs/ECONOMY.md 의 정제소 표가 데이터와 다르다 — lune run tools/economy/refinery --write",
						0
					)
				end
			end
		)
	end)
end
