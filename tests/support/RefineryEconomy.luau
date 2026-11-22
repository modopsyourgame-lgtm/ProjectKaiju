--!nonstrict
-- 정제소 경제 보고서 만들기(D-403 4단계): 민간인 수입(분당 포인트)을 어림해서 건설비·해금비를 "민간인 N명이 몇 분 모으면 되는가" 표로 보여 준다.
-- tools/economy/refinery 와 시험(tests/unit/refinery/refinery_economy)이 같은 함수를 쓴다.
--   local RefineryEconomy = require("../../support/RefineryEconomy")
--   local report = RefineryEconomy.new(t)   -- { WeaponDps(id), BestWeapon(), Income(scenario), Minutes(cost, perMinute, people), Rows(), Markdown() }
-- 진짜 Config(Points·Weapons·Shop·Refinery)·장비 레지스트리·Logic/Refinery 로 계산한다. 손으로 적은 가격표가 없다: 가격이나 배수가 바뀌면 표가 따라 바뀐다.
-- 수입 모델(어림): 민간인의 포인트 = 적에게 준 유효 피해 × Config.Points.DamageRate.Civilian.
--   무기 하나의 지속 피해(초당) = 펠릿 × 피해 × 탄창 발수 ÷ (탄창 발수 ÷ 초당 발사 수 + 재장전 시간). 예비 탄·거리 감쇠·부위 배율은 무시한다.
--   분당 포인트 = 지속 피해 × 명중률 × 교전 시간 비율 × 60 × 피해당 포인트 × 모금 비율(Config.Refinery.Economy).

local ItemDetailData = require("./ItemDetailData")

local RefineryEconomy = {}

RefineryEconomy.Begin = "<!-- REFINERY-ECONOMY:BEGIN -->"
RefineryEconomy.End = "<!-- REFINERY-ECONOMY:END -->"

local GROUP_LABELS = {
	Tank = "전차",
	Apc = "장갑차",
	Artillery = "자주포",
	Launcher = "미사일·로켓 발사차량",
	Radar = "레이더 차량",
	Helicopter = "헬리콥터",
	Fighter = "전투기",
	Bomber = "폭격기",
}

local function thousands(value)
	local text = tostring(math.floor(value + 0.5))
	local reversed = string.gsub(string.reverse(text), "(%d%d%d)", "%1,")
	local result = string.reverse(reversed)
	return (string.gsub(result, "^,", ""))
end

local function duration(minutes)
	if minutes == nil or minutes ~= minutes or minutes == math.huge then
		return "-"
	end
	if minutes < 1 then
		return "1분 미만"
	elseif minutes < 120 then
		return string.format("%d분", math.ceil(minutes))
	end
	return string.format("%.1f시간", minutes / 60)
end

function RefineryEconomy.new(t, options)
	local data = ItemDetailData.new(t, options)
	local Refinery = t.load("shared/Logic/Refinery")
	local config = data.Config
	local economy = config.Refinery.Economy

	local report = { Data = data }

	-- 무기 하나의 지속 피해(초당, 재장전 포함)
	function report.WeaponDps(weaponId)
		local weapon = config.Weapons[weaponId]
		local perSecond = weapon.RoundsPerMinute / 60
		local magazine = weapon.MagazineSize
		local cycle = magazine / perSecond + weapon.ReloadTime
		return weapon.Pellets * weapon.Damage * magazine / cycle
	end

	-- 민간인 무기 중 지속 피해가 가장 큰 것: id, dps
	function report.BestWeapon()
		local bestId, best = nil, -1
		for _, id in economy.Weapons do
			local dps = report.WeaponDps(id)
			if dps > best then
				bestId, best = id, dps
			end
		end
		return bestId, best
	end

	-- 시나리오 하나의 민간인 1명 수입(분당 포인트)
	function report.Income(scenario)
		local _, dps = report.BestWeapon()
		return dps
			* scenario.Accuracy
			* scenario.Engaged
			* 60
			* config.Points.DamageRate.Civilian
			* economy.DonationShare
	end

	-- 비용 cost 를 민간인 people 명(1명 수입 perMinute 포인트/분)이 모으는 데 걸리는 분
	function report.Minutes(cost, perMinute, people)
		return cost / (perMinute * people)
	end

	-- 해금 대상 차량 한 줄씩(묶음 순서 → 명부 순서): { Id, Name, Group, Price, UnlockCost, SummonFee, MilitaryFee }
	function report.Rows()
		local rows = {}
		local eligible = {}
		for _, id in Refinery.eligibleList(config.Refinery, data.Registry.Vehicles) do
			eligible[id] = true
		end
		local fraction = config.Vehicle.Summon.CostFraction
		for _, group in config.Refinery.GroupOrder do
			for _, entry in data.Roster do
				if entry.Group == group and eligible[entry.Id] and config.Shop.Prices[entry.Id] ~= nil then
					local price = config.Shop.Prices[entry.Id]
					table.insert(rows, {
						Id = entry.Id,
						Name = entry.Name,
						Group = group,
						Price = price,
						UnlockCost = Refinery.unlockCost(config.Refinery, price),
						SummonFee = Refinery.summonFee(config.Refinery, price),
						MilitaryFee = math.max(1, math.floor(price * fraction + 0.5)),
					})
				end
			end
		end
		return rows
	end

	function report.Markdown()
		local lines = {}
		local function add(text)
			table.insert(lines, text)
		end
		local rows = report.Rows()
		local weaponId, dps = report.BestWeapon()
		local rate = config.Points.DamageRate.Civilian
		local build = config.Refinery.Build.Cost
		local cheapestCivilian = config.Shop.Prices.Civ_Vehicle_1

		add("### 정제소 경제 보고 (D-403, 임시값 비교)")
		add("")
		add(
			string.format(
				"민간인의 수입은 적(괴수·군인)에게 준 유효 피해 × %.2f P/피해(Config.Points.DamageRate.Civilian)뿐이다. 파밍은 포인트를 주지 않는다. 민간인 무기 중 지속 피해가 가장 큰 `%s`는 재장전을 포함해 초당 %.0f 피해이고, 명중률·교전 시간 비율은 아래 시나리오의 **가정**이다(실제 플레이로 맞춰야 한다).",
				rate,
				weaponId,
				dps
			)
		)
		add("")
		add("| 시나리오 | 명중률 | 교전 시간 비율 | 민간인 1명 수입(P/분) |")
		add("|---|---:|---:|---:|")
		local incomes = {}
		for index, scenario in economy.Scenarios do
			incomes[index] = report.Income(scenario)
			add(
				string.format(
					"| %s | %d%% | %d%% | %s |",
					scenario.Name,
					scenario.Accuracy * 100 + 0.5,
					scenario.Engaged * 100 + 0.5,
					thousands(incomes[index])
				)
			)
		end
		add("")
		add(string.format("모금에 쓰는 비율(가정): %d%%.", economy.DonationShare * 100 + 0.5))
		add("")

		add(
			string.format(
				"#### 건설비 %sP (가장 싼 민간 차량 해금가 %sP의 %.0f배)",
				thousands(build),
				thousands(cheapestCivilian),
				build / cheapestCivilian
			)
		)
		add("")
		local header = "| 모으는 민간인 수 |"
		local divider = "|---:|"
		for _, scenario in economy.Scenarios do
			header = header .. " " .. scenario.Name .. " |"
			divider = divider .. "---:|"
		end
		add(header)
		add(divider)
		for _, people in economy.GroupSizes do
			local line = string.format("| %d명 |", people)
			for index in economy.Scenarios do
				line = line .. " " .. duration(report.Minutes(build, incomes[index], people)) .. " |"
			end
			add(line)
		end
		add("")

		add(
			string.format(
				"#### 해금까지 걸리는 시간 (해금비 = 군 해금가 × %d, 같은 정제소 안에서 모금)",
				config.Refinery.Unlock.PriceMultiplier
			)
		)
		add("")
		add(
			'각 칸은 "보통" 시나리오로 그 인원이 번 포인트를 전부 모금에 쓸 때 걸리는 시간이다(낮음·높음은 아래 시나리오 표).'
		)
		add("")
		local normal = incomes[2] or incomes[1]
		local sizeHeader = "| 대표 차량 | 군 해금가 | 정제소 해금비 |"
		local sizeDivider = "|---|---:|---:|"
		for _, people in economy.GroupSizes do
			sizeHeader = sizeHeader .. " " .. people .. "명 |"
			sizeDivider = sizeDivider .. "---:|"
		end
		add(sizeHeader)
		add(sizeDivider)
		local byId = {}
		for _, row in rows do
			byId[row.Id] = row
		end
		for _, id in economy.Representatives do
			local row = byId[id]
			if row ~= nil then
				local line = string.format(
					"| %s (%s) | %sP | %sP |",
					row.Name,
					GROUP_LABELS[row.Group] or row.Group,
					thousands(row.Price),
					thousands(row.UnlockCost)
				)
				for _, people in economy.GroupSizes do
					line = line .. " " .. duration(report.Minutes(row.UnlockCost, normal, people)) .. " |"
				end
				add(line)
			end
		end
		add("")

		add('#### 묶음별 해금 시간 범위 ("보통" 시나리오, 가장 싼 차량 ~ 가장 비싼 차량)')
		add("")
		local rangeHeader = "| 묶음 | 차량 수 | 해금비 범위 |"
		local rangeDivider = "|---|---:|---:|"
		for _, people in economy.GroupSizes do
			rangeHeader = rangeHeader .. " " .. people .. "명 |"
			rangeDivider = rangeDivider .. "---:|"
		end
		add(rangeHeader)
		add(rangeDivider)
		for _, group in config.Refinery.GroupOrder do
			local count, lo, hi = 0, math.huge, 0
			for _, row in rows do
				if row.Group == group then
					count += 1
					lo, hi = math.min(lo, row.UnlockCost), math.max(hi, row.UnlockCost)
				end
			end
			if count > 0 then
				local line = string.format(
					"| %s | %d | %sP ~ %sP |",
					GROUP_LABELS[group] or group,
					count,
					thousands(lo),
					thousands(hi)
				)
				for _, people in economy.GroupSizes do
					line = line
						.. " "
						.. duration(report.Minutes(lo, normal, people))
						.. " ~ "
						.. duration(report.Minutes(hi, normal, people))
						.. " |"
				end
				add(line)
			end
		end
		add("")

		local cheapest, dearest = math.huge, 0
		for _, row in rows do
			cheapest, dearest = math.min(cheapest, row.UnlockCost), math.max(dearest, row.UnlockCost)
		end
		add(
			string.format(
				"#### 전체 %d대 중 가장 싼 것(%sP)과 가장 비싼 것(%sP)의 시나리오별 시간",
				#rows,
				thousands(cheapest),
				thousands(dearest)
			)
		)
		add("")
		local lastHeader = "| 시나리오 |"
		local lastDivider = "|---|"
		for _, people in economy.GroupSizes do
			lastHeader = lastHeader .. " " .. people .. "명 |"
			lastDivider = lastDivider .. "---:|"
		end
		add(lastHeader)
		add(lastDivider)
		for index, scenario in economy.Scenarios do
			local line = "| " .. scenario.Name .. " |"
			for _, people in economy.GroupSizes do
				line = line
					.. " "
					.. duration(report.Minutes(cheapest, incomes[index], people))
					.. " ~ "
					.. duration(report.Minutes(dearest, incomes[index], people))
					.. " |"
			end
			add(line)
		end
		add("")

		add(
			string.format(
				"#### 소환비 (정제소 %d%% vs 군인·기지 %d%%)",
				config.Refinery.Summon.PriceFraction * 100 + 0.5,
				config.Vehicle.Summon.CostFraction * 100 + 0.5
			)
		)
		add("")
		add(
			"| 대표 차량 | 군인 소환비 | 정제소 소환비 | 정제소 소환비를 버는 시간(보통, 1명) |"
		)
		add("|---|---:|---:|---:|")
		for _, id in economy.Representatives do
			local row = byId[id]
			if row ~= nil then
				add(
					string.format(
						"| %s | %sP | %sP | %s |",
						row.Name,
						thousands(row.MilitaryFee),
						thousands(row.SummonFee),
						duration(report.Minutes(row.SummonFee, normal, 1))
					)
				)
			end
		end
		return table.concat(lines, "\n")
	end

	return report
end

return RefineryEconomy
