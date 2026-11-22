--!nonstrict
-- D-403 정제소 순수 규칙(Logic/Refinery)과 Config.Refinery 시험 + 변이 시험.
-- 확인하는 것: 설정 구조·대상 차량(군 지상 차량·헬기·전투기·폭격기만, 함선·항모·초계기·기본 차량 제외)·비용 계산·장부(개수 상한·중복·제거)·모금(여러 명 기부·동시 기부 잘림·목표 도달 해금·최소 기부·정제소별 독립)·
--   파괴 시 정리(해금·모금·북마크·마지막 사용)·북마크(상한·중복·마지막 사용 교체·진영 변경 정리)·소환 허용·부지 규칙. 변이 시험은 핵심 줄을 망가뜨린 사본이 점검 묶음에 잡히는지 확인한다.
local Mutate = require("../../support/Mutate")
local ItemDetailData = require("../../support/ItemDetailData")

return function(t)
	local expect = t.expect
	local Cfg = t.load("shared/Config/Refinery")
	local Refinery = t.load("shared/Logic/Refinery")
	local VehicleConfig = t.load("shared/Config/Vehicle")
	local SOURCE = "src/shared/Logic/Refinery.luau"
	local data = ItemDetailData.new(t)
	local registry = data.Registry.Vehicles
	local prices = data.Config.Shop.Prices

	local function donation(patch)
		local input = {
			RefineryId = "R1",
			VehicleId = "Eq_Tank_05",
			UserKey = "100",
			Amount = 1000,
			Target = 10000,
			Eligible = true,
		}
		for key, value in patch or {} do
			input[key] = value
		end
		return input
	end

	-- 장부·모금·북마크·부지·비용 점검 묶음. module = 원본 또는 변이 사본. 실패한 항목 이름의 목록을 돌려준다.
	local function battery(module)
		local failures = {}
		local function check(name, condition)
			if not condition then
				table.insert(failures, name)
			end
		end
		local ok, err = pcall(function()
			-- 장부: 개수 상한·중복·잘못된 Id·제거
			local ledger = module.new()
			check("처음에는 0개", module.count(ledger) == 0 and #module.ids(ledger) == 0)
			check("잘못된 Id", module.add(Cfg, ledger, "") == "BadId" and module.add(Cfg, ledger, 5) == "BadId")
			for index = 1, Cfg.Build.MaxCount do
				check("상한까지 추가 " .. index, module.add(Cfg, ledger, "R" .. index) == "Ok")
			end
			check(
				"상한을 넘으면 MaxCount",
				module.add(Cfg, ledger, "R99") == "MaxCount" and module.canAdd(Cfg, ledger) == "MaxCount"
			)
			check("중복 Id", module.add(Cfg, ledger, "R1") == "Duplicate")
			check("has", module.has(ledger, "R1") and not module.has(ledger, "R99") and not module.has(ledger, 7))
			check("ids 오름차순", module.ids(ledger)[1] == "R1" and #module.ids(ledger) == Cfg.Build.MaxCount)
			check(
				"없는 정제소 제거는 nil",
				module.remove(ledger, "R99") == nil and module.remove(ledger, nil) == nil
			)
			check(
				"제거하면 개수가 준다",
				module.remove(ledger, "R4") ~= nil
					and module.count(ledger) == Cfg.Build.MaxCount - 1
					and module.canAdd(Cfg, ledger) == "Ok"
			)

			-- 모금: 여러 명 기부·잘림·해금·정제소별 독립
			local l = module.new()
			module.add(Cfg, l, "R1")
			module.add(Cfg, l, "R2")
			local code, accepted, unlocked = module.donate(Cfg, l, donation({ Amount = 6000 }))
			check("첫 기부", code == "Ok" and accepted == 6000 and unlocked == false)
			local p = module.progress(l, "R1", "Eq_Tank_05")
			check("진행률", p ~= nil and p.Total == 6000 and p.DonorCount == 1)
			check(
				"quote 는 장부를 바꾸지 않는다",
				(select(2, module.quote(Cfg, l, donation({ UserKey = "200", Amount = 6000 })))) == 4000
					and module.progress(l, "R1", "Eq_Tank_05").Total == 6000
			)
			code, accepted, unlocked = module.donate(Cfg, l, donation({ UserKey = "200", Amount = 6000 }))
			check(
				"두 번째 기부는 남은 금액으로 잘린다",
				code == "Ok" and accepted == 4000 and unlocked == true
			)
			check("해금", module.isUnlocked(l, "R1", "Eq_Tank_05") and module.unlockedCount(l, "R1") == 1)
			check("해금되면 모금 기록이 지워진다", module.progress(l, "R1", "Eq_Tank_05") == nil)
			check(
				"다른 정제소는 해금되지 않았다",
				not module.isUnlocked(l, "R2", "Eq_Tank_05") and module.unlockedCount(l, "R2") == 0
			)
			check(
				"이미 해금된 차량 기부",
				(module.donate(Cfg, l, donation({ UserKey = "300" }))) == "AlreadyUnlocked"
			)
			local c2 = module.donate(Cfg, l, donation({ RefineryId = "R2", Amount = 500 }))
			check(
				"새 정제소는 처음부터 다시 모금",
				c2 == "Ok" and module.progress(l, "R2", "Eq_Tank_05").Total == 500
			)
			-- 동시 기부(같은 동기 구간에서 둘 다 목표 근처): 합이 목표를 넘지 않는다
			local m = module.new()
			module.add(Cfg, m, "R1")
			local _, a1 = module.donate(Cfg, m, donation({ Amount = 7000, UserKey = "1" }))
			local _, a2, u2 = module.donate(Cfg, m, donation({ Amount = 7000, UserKey = "2" }))
			local _, a3 = module.donate(Cfg, m, donation({ Amount = 7000, UserKey = "3" }))
			check("동시 기부 합 = 목표", a1 + a2 == 10000 and u2 == true and a3 == 0)
			-- 기부자 순서(많이 낸 순, 같으면 키 순)
			local n = module.new()
			module.add(Cfg, n, "R1")
			module.donate(Cfg, n, donation({ UserKey = "3", Amount = 500 }))
			module.donate(Cfg, n, donation({ UserKey = "1", Amount = 500 }))
			module.donate(Cfg, n, donation({ UserKey = "2", Amount = 2000 }))
			module.donate(Cfg, n, donation({ UserKey = "1", Amount = 100 }))
			local donors = module.donorsOf(n, "R1", "Eq_Tank_05")
			check(
				"기부자 순서",
				#donors == 3
					and donors[1].UserKey == "2"
					and donors[2].UserKey == "1"
					and donors[2].Amount == 600
					and donors[3].UserKey == "3"
			)
			check("기부자 상한", #module.donorsOf(n, "R1", "Eq_Tank_05", 2) == 2)
			check("기부자 수", module.progress(n, "R1", "Eq_Tank_05").DonorCount == 3)

			-- 기부 검사 순서·코드
			local v = module.new()
			module.add(Cfg, v, "R1")
			local function codeOf(patch)
				return (module.donate(Cfg, v, donation(patch)))
			end
			check("BadUser", codeOf({ UserKey = "" }) == "BadUser" and codeOf({ UserKey = 5 }) == "BadUser")
			check("NoRefinery", codeOf({ RefineryId = "R9" }) == "NoRefinery")
			check("BadVehicle", codeOf({ VehicleId = 5 }) == "BadVehicle")
			check(
				"NotEligible",
				codeOf({ Eligible = false }) == "NotEligible" and codeOf({ Eligible = "yes" }) == "NotEligible"
			)
			check(
				"BadTarget",
				codeOf({ Target = 0 }) == "BadTarget"
					and codeOf({ Target = 1.5 }) == "BadTarget"
					and codeOf({ Target = 0 / 0 }) == "BadTarget"
			)
			check(
				"BadAmount",
				codeOf({ Amount = 0 }) == "BadAmount"
					and codeOf({ Amount = -5 }) == "BadAmount"
					and codeOf({ Amount = 2.5 }) == "BadAmount"
					and codeOf({ Amount = math.huge }) == "BadAmount"
			)
			check("TooSmall", codeOf({ Amount = Cfg.Unlock.MinDonation - 1 }) == "TooSmall")
			check("최소 기부는 통과", codeOf({ Amount = Cfg.Unlock.MinDonation }) == "Ok")
			check(
				"실패한 기부는 장부를 바꾸지 않는다",
				module.progress(v, "R1", "Eq_Tank_05").Total == Cfg.Unlock.MinDonation
			)
			-- 남은 금액이 최소 기부보다 작으면 남은 금액 전부는 낼 수 있다
			local w = module.new()
			module.add(Cfg, w, "R1")
			module.donate(Cfg, w, donation({ Amount = 950, Target = 1000 }))
			local lc, la, lu = module.donate(Cfg, w, donation({ Amount = 50, Target = 1000, UserKey = "2" }))
			check("남은 금액이 최소보다 작을 때", lc == "Ok" and la == 50 and lu == true)

			-- 파괴 시 정리
			local d = module.new()
			module.add(Cfg, d, "R1")
			module.add(Cfg, d, "R2")
			module.donate(Cfg, d, donation({ Target = 1000, Amount = 1000 })) -- R1 해금
			module.donate(Cfg, d, donation({ VehicleId = "Eq_Tank_06", UserKey = "7", Amount = 400 })) -- R1 모금 중
			module.donate(Cfg, d, donation({ RefineryId = "R2", Target = 1000, Amount = 1000 }))
			module.bookmark(Cfg, d, "100", "R1")
			module.bookmark(Cfg, d, "100", "R2")
			module.touchLastUsed(d, "200", "R1")
			module.bookmark(Cfg, d, "300", "R1")
			local removal = module.remove(d, "R1")
			check(
				"제거 기록",
				removal ~= nil and removal.Id == "R1" and #removal.Unlocked == 1 and removal.Unlocked[1] == "Eq_Tank_05"
			)
			check(
				"제거 기록: 모금",
				removal ~= nil
					and #removal.Funding == 1
					and removal.Funding[1].VehicleId == "Eq_Tank_06"
					and removal.Funding[1].Total == 400
			)
			check(
				"제거 기록: 북마크한 사람·기부자",
				removal ~= nil
					and #removal.Bookmarkers == 3
					and removal.Bookmarkers[1] == "100"
					and #removal.Donors == 1
					and removal.Donors[1] == "7"
			)
			check(
				"제거 뒤 해금·모금이 없다",
				not module.isUnlocked(d, "R1", "Eq_Tank_05")
					and module.progress(d, "R1", "Eq_Tank_06") == nil
					and not module.has(d, "R1")
			)
			check(
				"제거 뒤 북마크가 사라진다",
				not module.isBookmarked(d, "100", "R1")
					and not module.isBookmarked(d, "200", "R1")
					and not module.isBookmarked(d, "300", "R1")
			)
			check(
				"다른 정제소의 북마크·해금은 그대로",
				module.isBookmarked(d, "100", "R2") and module.isUnlocked(d, "R2", "Eq_Tank_05")
			)
			module.add(Cfg, d, "R1") -- 같은 Id 로 다시 지어도 처음부터
			check(
				"같은 Id 로 다시 지으면 비어 있다",
				module.unlockedCount(d, "R1") == 0
					and module.progress(d, "R1", "Eq_Tank_06") == nil
					and not module.isBookmarked(d, "100", "R1")
			)

			-- 북마크
			local b = module.new()
			local wide = table.clone(Cfg) -- 북마크 시험은 정제소가 5개 필요해서 개수 상한을 넓힌 설정 사본을 쓴다
			wide.Build = table.clone(Cfg.Build)
			wide.Build.MaxCount = 10
			for index = 1, 5 do
				module.add(wide, b, "R" .. index)
			end
			check("북마크 추가", module.bookmark(Cfg, b, "1", "R1") == "Ok")
			check("북마크 중복", module.bookmark(Cfg, b, "1", "R1") == "AlreadyBookmarked")
			check("없는 정제소 북마크", module.bookmark(Cfg, b, "1", "R9") == "NoRefinery")
			check("BadUser 북마크", module.bookmark(Cfg, b, "", "R1") == "BadUser")
			for index = 2, Cfg.Bookmarks.MaxPerPlayer do
				module.bookmark(Cfg, b, "1", "R" .. index)
			end
			check("북마크 상한", module.bookmark(Cfg, b, "1", "R5") == "BookmarkLimit")
			check("다른 사람은 따로 센다", module.bookmark(Cfg, b, "2", "R5") == "Ok")
			check(
				"마지막 사용은 상한에 포함되지 않는다",
				module.touchLastUsed(b, "1", "R5") == "Ok" and module.isBookmarked(b, "1", "R5")
			)
			local list = module.bookmarksOf(b, "1")
			check(
				"북마크 목록(직접 순서 + 마지막 사용)",
				#list == Cfg.Bookmarks.MaxPerPlayer + 1
					and list[1].Id == "R1"
					and list[1].Saved == true
					and list[#list].Id == "R5"
					and list[#list].Last == true
					and list[#list].Saved == false
			)
			module.touchLastUsed(b, "1", "R4")
			check(
				"마지막 사용은 교체된다",
				not module.isBookmarked(b, "1", "R5") and module.isBookmarked(b, "1", "R4")
			)
			module.touchLastUsed(b, "1", "R3")
			local flagged = module.bookmarksOf(b, "1")
			check(
				"직접 북마크이면서 마지막 사용",
				flagged[#flagged].Id == "R3"
					and flagged[#flagged].Saved
					and flagged[#flagged].Last
					and #flagged == Cfg.Bookmarks.MaxPerPlayer
			)
			check(
				"touch 오류",
				module.touchLastUsed(b, "1", "R9") == "NoRefinery" and module.touchLastUsed(b, "", "R1") == "BadUser"
			)
			check(
				"북마크 해제",
				module.unbookmark(b, "1", "R1") == "Ok"
					and module.unbookmark(b, "1", "R1") == "NotBookmarked"
					and not module.isBookmarked(b, "1", "R1")
			)
			check("해제하면 다시 북마크할 수 있다", module.bookmark(Cfg, b, "1", "R5") == "Ok")
			check(
				"진영 변경 정리",
				module.clearUser(b, "1") >= 1 and #module.bookmarksOf(b, "1") == 0 and module.isBookmarked(b, "2", "R5")
			)
			check("clearUser BadUser", module.clearUser(b, nil) == 0)

			-- 소환 허용
			local s = module.new()
			module.add(Cfg, s, "R1")
			module.donate(Cfg, s, donation({ Target = 1000, Amount = 1000 }))
			local function can(patch)
				local input = { UserKey = "1", RefineryId = "R1", VehicleId = "Eq_Tank_05", AtRefinery = false }
				for key, value in patch or {} do
					input[key] = value
				end
				return module.canSummon(s, input)
			end
			check("북마크도 아니고 그 자리도 아니면 NotAccessible", can() == "NotAccessible")
			check("정제소 앞이면 Ok", can({ AtRefinery = true }) == "Ok")
			module.bookmark(Cfg, s, "1", "R1")
			check("북마크하면 어디서든 Ok", can() == "Ok")
			check("해금되지 않은 차량", can({ VehicleId = "Eq_Tank_06", AtRefinery = true }) == "NotUnlocked")
			check("없는 정제소", can({ RefineryId = "R9" }) == "NoRefinery")
			check("BadUser 소환", can({ UserKey = "" }) == "BadUser")

			-- 부지
			local good = {
				BaseDistance = Cfg.Build.MinBaseDistance,
				RefineryDistance = math.huge,
				Heights = { 10, 10, 10, 10, 10 },
			}
			local function site(patch)
				local input = table.clone(good)
				for key, value in patch do
					input[key] = value
				end
				return module.checkSite(Cfg, input)
			end
			check("부지 Ok(경계 포함)", site({}) == "Ok")
			check("기지에 가까움", site({ BaseDistance = Cfg.Build.MinBaseDistance - 1 }) == "TooCloseBase")
			check(
				"정제소에 가까움",
				site({ RefineryDistance = Cfg.Build.MinRefinerySpacing - 1 }) == "TooCloseRefinery"
			)
			check("정제소와 딱 간격이면 Ok", site({ RefineryDistance = Cfg.Build.MinRefinerySpacing }) == "Ok")
			check(
				"평탄하지 않음",
				site({ Heights = { 10, 10, 10, 10, 10 + Cfg.Build.MaxHeightDelta + 0.1 } }) == "NotFlat"
			)
			check(
				"높이 차가 정확히 한계면 Ok",
				site({ Heights = { 10, 10, 10, 10, 10 + Cfg.Build.MaxHeightDelta } }) == "Ok"
			)
			check("표본이 부족", site({ Heights = { 10, 10, 10, 10 } }) == "NotFlat")
			check("표본이 비유한", site({ Heights = { 10, 10, 10, 10, 0 / 0 } }) == "NotFlat")
			check("입력이 표가 아님", module.checkSite(Cfg, nil) == "NotFlat")
			check(
				"기지 검사가 먼저",
				site({ BaseDistance = 0, RefineryDistance = 0, Heights = {} }) == "TooCloseBase"
			)

			-- 비용
			check(
				"해금가 = 군 해금가 × 배수",
				module.unlockCost(Cfg, 1200) == 1200 * Cfg.Unlock.PriceMultiplier
			)
			check(
				"소환비 = 군 해금가 × 비율(반올림)",
				module.summonFee(Cfg, 1200) == math.floor(1200 * Cfg.Summon.PriceFraction + 0.5)
			)
			check("소환비 최소 1", module.summonFee(Cfg, 10) == 1)
			check(
				"잘못된 가격",
				module.unlockCost(Cfg, 0) == nil
					and module.unlockCost(Cfg, -5) == nil
					and module.unlockCost(Cfg, "a") == nil
					and module.summonFee(Cfg, 0 / 0) == nil
			)

			-- 대상 차량
			check("eligible: 군 전차", module.eligible(Cfg, { Faction = "Military", Group = "Tank" }) == true)
			check("eligible: 함선 제외", module.eligible(Cfg, { Faction = "Military", Group = "Ship" }) == false)
			check(
				"eligible: 민간 차량 제외",
				module.eligible(Cfg, { Faction = "Civilian", Group = "Tank" }) == false
			)
			check(
				"eligible: 묶음 없음(기본 차량)",
				module.eligible(Cfg, { Faction = "Military" }) == false and module.eligible(Cfg, nil) == false
			)
		end)
		if not ok then
			table.insert(failures, "오류: " .. string.sub(tostring(err), 1, 100))
		end
		return failures
	end

	t.describe("설정(Config.Refinery)", function()
		t.test("수치가 올바르다(양수·정수·비율·상한)", function()
			local function positive(value)
				return type(value) == "number" and value == value and value > 0 and value < math.huge
			end
			for _, value in
				{
					Cfg.Build.Cost,
					Cfg.Build.MaxCount,
					Cfg.Build.PerPlayerMax,
					Cfg.Build.MinBaseDistance,
					Cfg.Build.MinRefinerySpacing,
					Cfg.Build.FlatSampleOffset,
					Cfg.Build.MaxHeightDelta,
					Cfg.Unlock.PriceMultiplier,
					Cfg.Unlock.MinDonation,
					Cfg.Unlock.MaxDonorsShown,
					Cfg.Summon.PriceFraction,
					Cfg.Summon.NearbyReach,
					Cfg.Bookmarks.MaxPerPlayer,
					Cfg.Interact.MaxDistance,
					Cfg.Interact.PromptActivationDistance,
					Cfg.Server.BroadcastMinInterval,
					Cfg.Client.SnapshotPollSeconds,
				}
			do
				expect(positive(value)).toBe(true)
			end
			expect(Cfg.Build.MaxCount).toBe(4) -- 사용자 확정(임시 4)
			expect(Cfg.Build.MaxCount == math.floor(Cfg.Build.MaxCount)).toBe(true)
			expect(Cfg.Unlock.PriceMultiplier > 1).toBe(true)
			expect(#Cfg.Unlock.DonationSteps >= 1).toBe(true)
			for _, step in Cfg.Unlock.DonationSteps do
				expect(step >= Cfg.Unlock.MinDonation and step == math.floor(step)).toBe(true)
			end
		end)

		t.test(
			"건설비는 민간 차량 해금가보다 훨씬 높고, 소환비 비율은 군인(5%)보다 훨씬 낮다",
			function()
				expect(Cfg.Build.Cost >= 30 * math.max(prices.Civ_Vehicle_1, prices.Civ_Vehicle_2)).toBe(true)
				expect(Cfg.Summon.PriceFraction <= VehicleConfig.Summon.CostFraction / 2).toBe(true)
			end
		)

		t.test("대상 묶음에 함선·소총이 없고, 묶음 순서가 대상 묶음과 같다", function()
			expect(Cfg.Groups.Ship).toBeNil()
			expect(Cfg.Groups.Rifle).toBeNil()
			local seen = 0
			for _, group in Cfg.GroupOrder do
				expect(Cfg.Groups[group]).toBe(true)
				seen += 1
			end
			local total = 0
			for _ in Cfg.Groups do
				total += 1
			end
			expect(seen).toBe(total)
		end)
	end)

	t.describe("대상 차량(장비 명부 기준)", function()
		local list = Refinery.eligibleList(Cfg, registry)
		local set = {}
		for _, id in list do
			set[id] = true
		end

		t.test("군 지상 차량·헬기·전투기·폭격기가 들어 있다", function()
			for _, id in
				{
					"Eq_Tank_05",
					"Eq_Apc_04",
					"Eq_Artillery_06",
					"Eq_Launcher_10",
					"Eq_Radar_06",
					"Eq_Helicopter_15",
					"Eq_Fighter_17",
					"Eq_Bomber_14",
				}
			do
				expect({ id, set[id] }).toEqual({ id, true })
			end
		end)

		t.test(
			"함선·항모·초계기·기본 군 차량·민간 차량은 제외된다(문서에 적은 제외 사실)",
			function()
				for _, id in registry.List do
					local info = registry.Info[id]
					if info.Class == "Ship" or string.sub(id, 1, 7) == "Eq_Ship" then
						expect({ id, set[id] }).toEqual({ id, nil })
					end
				end
				for _, id in
					{
						"Mil_PatrolPlane_T1",
						"Mil_Tank_T1",
						"Mil_Carrier_T1",
						"Mil_Destroyer_T1",
						"Civ_Vehicle_1",
						"Civ_Vehicle_2",
					}
				do
					expect({ id, set[id] }).toEqual({ id, nil })
				end
			end
		)

		t.test("대상은 81대이고 모두 군 차량이며 값이 있는 해금가를 가진다", function()
			expect(#list).toBe(81)
			for _, id in list do
				expect(registry.Info[id].Faction).toBe("Military")
				expect({ id, type(prices[id]) }).toEqual({ id, "number" })
				expect(Refinery.unlockCost(Cfg, prices[id]) ~= nil).toBe(true)
			end
		end)

		t.test(
			"해금 비용은 군 해금가의 배수이고 소환비는 군인 소환비(5%)보다 싸다",
			function()
				for _, id in list do
					local price = prices[id]
					local soldierFee = math.floor(price * VehicleConfig.Summon.CostFraction + 0.5)
					expect({ id, Refinery.unlockCost(Cfg, price) > price }).toEqual({ id, true })
					expect({ id, Refinery.summonFee(Cfg, price) < soldierFee }).toEqual({ id, true })
				end
			end
		)
	end)

	t.describe("원본은 점검 묶음을 모두 통과한다", function()
		t.test("Logic/Refinery", function()
			expect(battery(Refinery)).toEqual({})
		end)
	end)

	t.describe("변이를 잡는다", function()
		for _, case in
			{
				{ "상한 검사 삭제", "if (ledger :: any).Count >= limit then", "if false then" },
				{
					"중복 Id 검사 삭제",
					"if refineries(ledger)[id] ~= nil then\n\t\treturn CODE.Duplicate",
					"if false then\n\t\treturn CODE.Duplicate",
				},
				{
					"기부가 남은 금액으로 잘리지 않는다",
					"math.min(input.Amount, remaining)",
					"input.Amount",
				},
				{
					"목표 도달해도 해금하지 않는다",
					"entry.Unlocked[vehicleId] = true\n\t\tentry.Funding[vehicleId] = nil",
					"entry.Funding[vehicleId] = nil",
				},
				{
					"해금되어도 모금 기록을 지우지 않는다",
					"entry.Unlocked[vehicleId] = true\n\t\tentry.Funding[vehicleId] = nil",
					"entry.Unlocked[vehicleId] = true",
				},
				{
					"이미 해금된 차량에도 기부를 받는다",
					"if entry.Unlocked[input.VehicleId] == true then",
					"if false then",
				},
				{
					"최소 기부 검사 삭제",
					"if input.Amount < minimum and input.Amount < remaining then",
					"if false then",
				},
				{
					"남은 금액이 작을 때도 최소 기부를 요구",
					"if input.Amount < minimum and input.Amount < remaining then",
					"if input.Amount < minimum then",
				},
				{ "대상이 아닌 차량도 기부를 받는다", "if input.Eligible ~= true then", "if false then" },
				{ "제거가 북마크를 지우지 않는다", "saved[userKey] = kept", "saved[userKey] = list" },
				{
					"제거가 마지막 사용을 지우지 않는다",
					"last[userKey] = nil\n\t\t\tbookmarkSet[userKey] = true",
					"bookmarkSet[userKey] = true",
				},
				{ "제거가 모금을 알리지 않는다", "table.insert(funding, {", "table.insert({}, {" },
				{ "북마크 상한 검사 삭제", "if #list >= limit then", "if false then" },
				{
					"북마크 중복 검사 삭제",
					"if table.find(list, refineryId) ~= nil then\n\t\treturn CODE.AlreadyBookmarked",
					"if false then\n\t\treturn CODE.AlreadyBookmarked",
				},
				{
					"소환 허용이 북마크를 안 본다",
					"if input.AtRefinery ~= true and not Refinery.isBookmarked(ledger, input.UserKey, input.RefineryId) then",
					"if false then",
				},
				{
					"소환 허용이 해금을 안 본다",
					"if not Refinery.isUnlocked(ledger, input.RefineryId, input.VehicleId) then",
					"if false then",
				},
				{
					"마지막 사용을 북마크로 치지 않는다",
					"or (ledger :: any).Last[userKey] == refineryId",
					"",
				},
				{ "부지 기지 거리 검사 삭제", "baseDistance < baseMin", "false" },
				{ "부지 평탄 검사 삭제", "if high - low > maxDelta then", "if false then" },
				{
					"부지 간격 경계가 포함이 아니다",
					"refineryDistance < spacing",
					"refineryDistance <= spacing",
				},
				{
					"해금 비용이 배수를 안 쓴다",
					'"PriceMultiplier", "Config.Refinery.Unlock"',
					'"MinDonation", "Config.Refinery.Unlock"',
				},
				{
					"소환비 최소 1 이 없다",
					"return math.max(1, math.floor(price * factor + 0.5))",
					"return math.floor(price * factor + 0.5)",
				},
				{ "군 진영 검사 삭제", "info.Faction ~= FACTION_MILITARY or ", "" },
			}
		do
			t.test(case[1], function()
				local module = Mutate.load(SOURCE, case[2], case[3])
				expect(#battery(module)).toBeGreaterThan(0)
			end)
		end
	end)
end
