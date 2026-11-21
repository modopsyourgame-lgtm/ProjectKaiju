--!nonstrict
-- ShopUiState(상점 행 상태·천 단위 표기·메시지·HUD 문자열) 스펙. 계약: docs/stages/stage-2a.md §3.8
--   (화면의 행 상태 == 서버 판정은 stage2a_consistency.spec 이 Logic/Shop 과 함께 불러 검사한다.)
-- 카탈로그·설정·문자열은 실제 Data/Unlocks · Config.Shop · Config.Strings 를 복사해서 쓴다.
return function(t)
	local ShopUiState = t.load("shared/Logic/ShopUiState")
	local Catalog = t.load("shared/Logic/Catalog")
	local Factions = t.load("shared/Data/Factions")
	local ShopConfig = t.load("shared/Config/Shop")
	local Strings = t.load("shared/Config/Strings")
	local TableUtil = t.load("shared/Util/TableUtil")
	local MonstersData = t.load("shared/Data/Unlocks/Monsters")
	local MilitaryData = t.load("shared/Data/Unlocks/Military")
	local CivilianData = t.load("shared/Data/Unlocks/Civilian")

	local NAN = 0 / 0
	local MONSTER, MILITARY, CIVILIAN = "Monster", "Military", "Civilian"
	local PRICES = ShopConfig.Prices
	local UPGRADES = ShopConfig.Upgrades

	local catalog = Catalog.build({
		Monsters = TableUtil.deepCopy(MonstersData),
		Military = TableUtil.deepCopy(MilitaryData),
		Civilian = TableUtil.deepCopy(CivilianData),
	}, Factions, TableUtil.deepCopy(PRICES))
	if catalog == nil then
		error("실제 Data/Unlocks 로 카탈로그를 만들 수 없다", 0)
	end

	local function view(points, unlocked, upgrades)
		return { Seq = 1, Points = points, Unlocked = unlocked or {}, MonsterUpgrades = upgrades or {} }
	end

	local function shopCfg(overrides)
		local copy = TableUtil.deepCopy(ShopConfig)
		for key, value in overrides or {} do
			copy[key] = value
		end
		return copy
	end

	local function compute(profile, faction, overrides, strings)
		return ShopUiState.compute({
			Catalog = catalog,
			Shop = shopCfg(overrides),
			Strings = strings or Strings,
			Profile = profile,
			MyFaction = faction,
		})
	end

	local function rowOf(model, itemId)
		for _, row in model.Items do
			if row.ItemId == itemId then
				return row
			end
		end
		return nil
	end

	local function groupOf(model, monsterId)
		for _, group in model.UpgradeGroups do
			if group.MonsterId == monsterId then
				return group
			end
		end
		return nil
	end

	local function upgradeRowOf(model, monsterId, upgradeId)
		for _, row in groupOf(model, monsterId).Rows do
			if row.UpgradeId == upgradeId then
				return row
			end
		end
		return nil
	end

	local function idsOf(rows)
		local ids = {}
		for _, row in rows do
			table.insert(ids, row.ItemId)
		end
		return ids
	end

	----------------------------------------------------------------------
	-- 문자열
	----------------------------------------------------------------------

	t.describe("가격 천 단위 표기", function()
		t.test("정수는 3자리마다 쉼표", function()
			local cases = {
				{ 1, "1" },
				{ 999, "999" },
				{ 1000, "1,000" },
				{ 12345, "12,345" },
				{ 100000, "100,000" },
				{ 999999, "999,999" },
				{ 1234567, "1,234,567" },
				{ 1000000000, "1,000,000,000" },
				{ 1e15, "1,000,000,000,000,000" },
			}
			for _, case in cases do
				t.expect(ShopUiState.formatThousands(case[1])).toBe(case[2])
			end
		end)

		t.test('소수는 내림, 1 미만·음수·NaN·무한대·숫자 아님은 "0"', function()
			t.expect(ShopUiState.formatThousands(1234.9)).toBe("1,234")
			for _, value in { 0, 0.9, -0, -1, -1000, NAN, math.huge, -math.huge, "1000", true, {} } do
				t.expect(ShopUiState.formatThousands(value)).toBe("0")
			end
			t.expect(ShopUiState.formatThousands(nil)).toBe("0")
		end)
	end)

	t.describe("포인트 HUD 문자열", function()
		t.test("미수신(nil)은 '-', 받았으면 천 단위 쉼표", function()
			t.expect(ShopUiState.pointsHudText(Strings, nil)).toBe(Strings.Points.HudLoading)
			t.expect(ShopUiState.pointsHudText(Strings, 0)).toBe(string.format(Strings.Points.Hud, "0"))
			t.expect(ShopUiState.pointsHudText(Strings, 1234567)).toBe(string.format(Strings.Points.Hud, "1,234,567"))
			t.expect(ShopUiState.pointsHudText(Strings, 1234567)).toContain("1,234,567")
		end)

		t.test("0 은 미수신이 아니다(HUD 가 '-' 로 바뀌지 않는다)", function()
			t.expect(ShopUiState.pointsHudText(Strings, 0)).never.toBe(ShopUiState.pointsHudText(Strings, nil))
		end)

		t.test("문자열 표가 불완전해도 오류 없이 빈 문자열", function()
			t.expect(ShopUiState.pointsHudText({}, 5)).toBe("")
			t.expect(ShopUiState.pointsHudText({}, nil)).toBe("")
			t.expect(ShopUiState.pointsHudText({ Points = { Hud = "잘못된 %d%" } }, 5)).toBe("")
			t.expect(ShopUiState.pointsHudText(nil, 5)).toBe("")
		end)
	end)

	t.describe("결과 코드 → 한국어 메시지", function()
		t.test("Shop.Code 10종 + Throttled 전부 비어 있지 않은 메시지가 있다", function()
			local codes =
				"Ok NotFound AlreadyOwned NotEnough WrongFaction MaxLevel NotLoaded NotUnlocked Invalid Busy Throttled"
			local count = 0
			for code in string.gmatch(codes, "%S+") do
				count += 1
				t.expect(ShopUiState.messageFor(Strings, code)).toBe(Strings.Shop.Result[code])
				t.expect(#ShopUiState.messageFor(Strings, code)).toBeGreaterThan(0)
			end
			t.expect(count).toBe(11)
		end)

		t.test('모르는 코드·문자열이 아닌 값·빈 문자열표는 "" (오류 아님)', function()
			for _, value in { "Nope", "", "ok", 5, true, {} } do
				t.expect(ShopUiState.messageFor(Strings, value)).toBe("")
			end
			t.expect(ShopUiState.messageFor(Strings, nil)).toBe("")
			t.expect(ShopUiState.messageFor({}, "Ok")).toBe("")
			t.expect(ShopUiState.messageFor(nil, "Ok")).toBe("")
		end)
	end)

	----------------------------------------------------------------------
	-- 상품 행 상태
	----------------------------------------------------------------------

	t.describe("행 상태: 잠김·해금됨·구매 가능·포인트 부족", function()
		local function state(profile, itemId, faction, overrides)
			return ShopUiState.itemRowState(shopCfg(overrides), catalog.Items[itemId], profile, faction)
		end

		t.test("Owned: 기본 해금과 구매로 해금한 상품(포인트가 0 이어도)", function()
			t.expect(state(view(0), "Bio_Land_T1", MONSTER)).toBe("Owned")
			t.expect(state(view(0, { Mil_Tank_T1 = true }), "Mil_Tank_T1", MILITARY)).toBe("Owned")
		end)

		t.test("Available: 가격 이상이면 구매 가능(딱 가격만큼이면 경계)", function()
			t.expect(state(view(PRICES.Mil_Tank_T1), "Mil_Tank_T1", MILITARY)).toBe("Available")
			t.expect(state(view(PRICES.Mil_Tank_T1 + 1), "Mil_Tank_T1", MILITARY)).toBe("Available")
		end)

		t.test("Short: 가격보다 1 이라도 적으면 포인트 부족", function()
			t.expect(state(view(PRICES.Mil_Tank_T1 - 1), "Mil_Tank_T1", MILITARY)).toBe("Short")
			t.expect(state(view(0), "Mil_Tank_T1", MILITARY)).toBe("Short")
		end)

		t.test("Locked: 다른 진영 상품·진영 미선택(nil)", function()
			t.expect(state(view(1e9), "Mil_Tank_T1", MONSTER)).toBe("Locked")
			t.expect(state(view(1e9), "NonBio_Land_T1", CIVILIAN)).toBe("Locked")
			t.expect(state(view(1e9), "Mil_Tank_T1", nil)).toBe("Locked")
		end)

		t.test(
			"타 진영 구매 토글을 켜면 다른 진영 상품도 Available/Short, 진영 미선택은 여전히 Locked",
			function()
				local open = { AllowCrossFactionPurchase = true }
				t.expect(state(view(1e9), "Mil_Tank_T1", MONSTER, open)).toBe("Available")
				t.expect(state(view(0), "Mil_Tank_T1", MONSTER, open)).toBe("Short")
				t.expect(state(view(1e9), "Mil_Tank_T1", nil, open)).toBe("Locked")
			end
		)

		t.test("해금한 타 진영 상품은 Owned 로 보인다(진영이 달라도)", function()
			t.expect(state(view(0, { Mil_Tank_T1 = true }), "Mil_Tank_T1", MONSTER)).toBe("Owned")
		end)

		t.test("가격이 없거나 비정상인 상품은 팔지 않는다(Locked)", function()
			for _, bad in { NAN, 0, -5, 1.5, "100" } do
				t.expect(state(view(1e9), "Mil_Tank_T1", MILITARY, { Prices = { Mil_Tank_T1 = bad } })).toBe("Locked")
			end
			t.expect(state(view(1e9), "Mil_Tank_T1", MILITARY, { Prices = {} })).toBe("Locked")
		end)

		t.test(
			"프로필을 아직 못 받았거나 잔액이 비정상이면 잔액 0 으로 본다(Short)",
			function()
				t.expect(state(nil, "Mil_Tank_T1", MILITARY)).toBe("Short")
				t.expect(state(nil, "Bio_Land_T1", MONSTER)).toBe("Owned")
				for _, bad in { NAN, "5000", false, math.huge } do
					t.expect(state(view(bad), "Mil_Tank_T1", MILITARY)).toBe("Short")
				end
			end
		)
	end)

	t.describe("compute — 상품 행", function()
		t.test(
			"현재 진영의 상품만 카탈로그 순서로 보인다(괴수 14·군대 14·민간인 11)",
			function()
				for faction, count in { [MONSTER] = 14, [MILITARY] = 14, [CIVILIAN] = 11 } do
					local model = compute(view(0), faction)
					t.expect(#model.Items).toBe(count)
					t.expect(idsOf(model.Items)).toEqual(catalog.ByFaction[faction])
					for _, row in model.Items do
						t.expect(catalog.Items[row.ItemId].Faction).toBe(faction)
					end
				end
			end
		)

		t.test("진영을 아직 고르지 않았으면 상품도 업그레이드도 없다", function()
			local model = compute(view(1e9), nil)
			t.expect(model.Items).toEqual({})
			-- 다른 진영 행 표시를 켜도 진영이 없으면 비어 있다(서버는 진영이 없으면 항상 WrongFaction)
			t.expect(compute(view(1e9), nil, { ShowOtherFactionRows = true }).Items).toEqual({})
			t.expect(model.ShowUpgrades).toBe(false)
			t.expect(model.UpgradeGroups).toEqual({})
		end)

		t.test("다른 진영 행 표시 토글을 켜면 내 진영 뒤에 Locked 행으로 덧붙인다", function()
			local model = compute(view(1e9), MILITARY, { ShowOtherFactionRows = true })
			t.expect(#model.Items).toBe(39)
			t.expect(table.move(idsOf(model.Items), 1, 14, 1, {})).toEqual(catalog.ByFaction.Military)
			for index = 15, 31 do
				local row = model.Items[index]
				-- 기본 해금 괴수 3종은 보유 중(Owned), 나머지 다른 진영 상품은 잠김
				t.expect(row.State).toBe(catalog.Items[row.ItemId].DefaultUnlocked and "Owned" or "Locked")
				t.expect(row.ButtonEnabled).toBe(false)
			end
			-- 토글을 끄면 보이지 않는다
			t.expect(#compute(view(1e9), MILITARY, { ShowOtherFactionRows = false }).Items).toBe(14)
		end)

		t.test("행 글자: 이름·설명·가격(천 단위)·버튼 문구·힌트가 상태에 맞다", function()
			local model = compute(view(2999, { Mil_Tank_T1 = true }), MONSTER)
			local owned = rowOf(model, "Bio_Land_T1")
			t.expect(owned.State).toBe("Owned")
			t.expect(owned.Name).toBe(Strings.Items.Bio_Land_T1.Name)
			t.expect(owned.Desc).toBe(Strings.Items.Bio_Land_T1.Desc)
			t.expect(owned.Kind).toBe("Monster")
			t.expect(owned.PriceText).toBe("")
			t.expect(owned.ButtonText).toBe(Strings.Shop.Owned)
			t.expect(owned.HintText).toBe("")
			t.expect(owned.ButtonEnabled).toBe(false)

			local short = rowOf(model, "NonBio_Land_T1") -- 가격 3000, 가진 것 2999
			t.expect(short.State).toBe("Short")
			t.expect(short.PriceText).toBe(string.format(Strings.Points.Price, "3,000"))
			t.expect(short.ButtonText).toBe(Strings.Shop.Buy)
			t.expect(short.HintText).toBe(Strings.Shop.NotEnoughHint)
			t.expect(short.ButtonEnabled).toBe(false)

			local available = rowOf(compute(view(3000), MONSTER), "NonBio_Land_T1")
			t.expect(available.State).toBe("Available")
			t.expect(available.ButtonText).toBe(Strings.Shop.Buy)
			t.expect(available.HintText).toBe("")
			t.expect(available.ButtonEnabled).toBe(true)

			local locked = rowOf(compute(view(1e9), MONSTER, { ShowOtherFactionRows = true }), "Mil_Tank_T1")
			t.expect(locked.State).toBe("Locked")
			t.expect(locked.ButtonText).toBe(Strings.Shop.LockedHint)
			t.expect(locked.HintText).toBe(Strings.Shop.LockedHint)
			t.expect(locked.PriceText).toBe(string.format(Strings.Points.Price, "4,200"))
			t.expect(locked.ButtonEnabled).toBe(false)
		end)

		t.test("버튼은 Available 일 때만 켜진다(모든 상태·모든 진영)", function()
			for _, points in { 0, 1500, 1e9 } do
				for _, faction in { MONSTER, MILITARY, CIVILIAN } do
					for _, row in compute(view(points), faction, { ShowOtherFactionRows = true }).Items do
						t.expect(row.ButtonEnabled).toBe(row.State == "Available")
					end
				end
			end
		end)
	end)

	t.describe("compute — 로딩·제목·입력 보호", function()
		t.test(
			"프로필 보기를 아직 못 받았으면 Loading(모든 버튼 꺼짐, '포인트 부족' 힌트 없음)",
			function()
				local model = compute(nil, MONSTER)
				t.expect(model.Loading).toBe(true)
				t.expect(model.LoadingText).toBe(Strings.Shop.Loading)
				t.expect(model.PointsText).toBe(Strings.Points.HudLoading)
				for _, row in model.Items do
					t.expect(row.ButtonEnabled).toBe(false)
					t.expect(row.HintText).never.toBe(Strings.Shop.NotEnoughHint)
				end
				for _, group in model.UpgradeGroups do
					for _, row in group.Rows do
						t.expect(row.ButtonEnabled).toBe(false)
					end
				end
				-- 기본 해금은 로딩 중에도 보유 중으로 보인다
				t.expect(rowOf(model, "Bio_Land_T1").State).toBe("Owned")
			end
		)

		t.test("받았으면 Loading 아님, 포인트 문자열은 HUD 와 같다", function()
			local model = compute(view(12345), MONSTER)
			t.expect(model.Loading).toBe(false)
			t.expect(model.LoadingText).toBe("")
			t.expect(model.PointsText).toBe(ShopUiState.pointsHudText(Strings, 12345))
			t.expect(model.Title).toBe(Strings.Shop.Title)
			t.expect(model.ItemsHeader).toBe(Strings.Shop.ItemsHeader)
			t.expect(model.UpgradesHeader).toBe(Strings.Shop.UpgradesHeader)
			t.expect(model.OpenButtonText).toBe(Strings.Shop.OpenButton)
			t.expect(model.CloseText).toBe(Strings.Shop.Close)
		end)

		t.test("입력을 바꾸지 않는다(얼린 입력으로도 계산된다)", function()
			local input = TableUtil.deepFreeze({
				Catalog = TableUtil.deepCopy(catalog),
				Shop = TableUtil.deepCopy(ShopConfig),
				Strings = TableUtil.deepCopy(Strings),
				Profile = view(5000, { Mil_Tank_T1 = true }, { Bio_Land_T1 = { Regen = 2 } }),
				MyFaction = MONSTER,
			})
			local model = ShopUiState.compute(input)
			t.expect(#model.Items).toBe(14)
			t.expect(#model.UpgradeGroups).toBe(14)
		end)

		t.test('문자열 표가 비어 있어도 오류 없이 계산한다(글자는 "")', function()
			local model = compute(view(5000), MONSTER, nil, {})
			t.expect(#model.Items).toBe(14)
			t.expect(model.Title).toBe("")
			t.expect(model.Items[1].Name).toBe("")
			t.expect(model.PointsText).toBe("")
		end)

		t.test(
			"프로필이 이상해도(Points 없음·Unlocked 가 문자열·업그레이드 표 손상) 오류 없이 계산한다",
			function()
				local broken = { Seq = 1, Unlocked = "x", MonsterUpgrades = 5 }
				local model = compute(broken, MONSTER)
				t.expect(#model.Items).toBe(14)
				t.expect(rowOf(model, "NonBio_Land_T1").State).toBe("Short")
				t.expect(upgradeRowOf(model, "Bio_Land_T1", "MaxHealth").Level).toBe(0)
			end
		)
	end)

	----------------------------------------------------------------------
	-- 업그레이드 행
	----------------------------------------------------------------------

	t.describe("compute — 괴수 업그레이드 행", function()
		t.test("괴수 진영이면 괴수 14종 × 업그레이드 3종(Config.Shop.UpgradeOrder 순서)", function()
			local model = compute(view(0), MONSTER)
			t.expect(model.ShowUpgrades).toBe(true)
			t.expect(#model.UpgradeGroups).toBe(14)
			for index, monster in Catalog.listMonsters(catalog) do
				local group = model.UpgradeGroups[index]
				t.expect(group.MonsterId).toBe(monster.Id)
				t.expect(group.Name).toBe(Strings.Items[monster.StringKey].Name)
				t.expect(#group.Rows).toBe(3)
				for rowIndex, upgradeId in ShopConfig.UpgradeOrder do
					t.expect(group.Rows[rowIndex].UpgradeId).toBe(upgradeId)
					t.expect(group.Rows[rowIndex].MonsterId).toBe(monster.Id)
					t.expect(group.Rows[rowIndex].Name).toBe(Strings.Upgrade[upgradeId].Name)
				end
			end
		end)

		t.test("괴수가 아닌 진영에는 업그레이드 행이 없다(토글을 켜면 보인다)", function()
			for _, faction in { MILITARY, CIVILIAN } do
				local model = compute(view(1e9), faction)
				t.expect(model.ShowUpgrades).toBe(false)
				t.expect(model.UpgradeGroups).toEqual({})
			end
			local open = compute(view(1e9), MILITARY, { AllowCrossFactionPurchase = true })
			t.expect(open.ShowUpgrades).toBe(true)
			t.expect(#open.UpgradeGroups).toBe(14)
		end)

		t.test("Locked: 구매하지 않은 괴수(NonBio)는 업그레이드할 수 없다", function()
			local model = compute(view(1e9), MONSTER)
			t.expect(groupOf(model, "NonBio_Land_T1").Owned).toBe(false)
			t.expect(groupOf(model, "Bio_Land_T1").Owned).toBe(true)
			local row = upgradeRowOf(model, "NonBio_Land_T1", "MaxHealth")
			t.expect(row.State).toBe("Locked")
			t.expect(row.ButtonEnabled).toBe(false)
			t.expect(row.ButtonText).toBe(Strings.Shop.LockedHint)
			t.expect(row.CostText).toBe("")
			-- 구매하면 열린다
			local bought = compute(view(1e9, { NonBio_Land_T1 = true }), MONSTER)
			t.expect(upgradeRowOf(bought, "NonBio_Land_T1", "MaxHealth").State).toBe("Available")
		end)

		t.test("Available/Short: 다음 레벨 비용(천 단위)과 비교, 딱 맞으면 가능(경계)", function()
			local cost = ShopConfig.Upgrades.MaxHealth.BaseCost
			local short = upgradeRowOf(compute(view(cost - 1), MONSTER), "Bio_Land_T1", "MaxHealth")
			t.expect(short.State).toBe("Short")
			t.expect(short.ButtonEnabled).toBe(false)
			t.expect(short.CostText).toBe(string.format(Strings.Points.Price, tostring(cost)))
			t.expect(short.ButtonText).toBe(Strings.Shop.UpgradeButton)
			local enough = upgradeRowOf(compute(view(cost), MONSTER), "Bio_Land_T1", "MaxHealth")
			t.expect(enough.State).toBe("Available")
			t.expect(enough.ButtonEnabled).toBe(true)
			t.expect(enough.LevelText).toBe(string.format(Strings.Shop.LevelFormat, 0, UPGRADES.MaxHealth.MaxLevel))
		end)

		t.test("레벨이 오르면 다음 비용이 오른다(괴수별로 따로 읽는다)", function()
			local model = compute(view(1e9, {}, { Bio_Land_T1 = { MaxHealth = 3 } }), MONSTER)
			local row = upgradeRowOf(model, "Bio_Land_T1", "MaxHealth")
			t.expect(row.Level).toBe(3)
			t.expect(row.MaxLevel).toBe(UPGRADES.MaxHealth.MaxLevel)
			t.expect(row.LevelText).toBe(string.format(Strings.Shop.LevelFormat, 3, UPGRADES.MaxHealth.MaxLevel))
			local expected = math.floor(UPGRADES.MaxHealth.BaseCost * UPGRADES.MaxHealth.CostGrowth ^ 3 + 0.5)
			t.expect(row.CostText).toBe(string.format(Strings.Points.Price, ShopUiState.formatThousands(expected)))
			-- 다른 괴수는 0 레벨
			t.expect(upgradeRowOf(model, "Bio_Sea_T1", "MaxHealth").Level).toBe(0)
		end)

		t.test(
			"Maxed: 최대 레벨이면 '최대'(포인트가 충분해도 버튼 꺼짐), 저장값이 최대를 넘어도 같다",
			function()
				for _, stored in { UPGRADES.Regen.MaxLevel, 99 } do
					local model = compute(view(1e9, {}, { Bio_Air_T1 = { Regen = stored } }), MONSTER)
					local row = upgradeRowOf(model, "Bio_Air_T1", "Regen")
					t.expect(row.State).toBe("Maxed")
					t.expect(row.Level).toBe(UPGRADES.Regen.MaxLevel)
					t.expect(row.LevelText).toBe(Strings.Shop.MaxLevel)
					t.expect(row.ButtonText).toBe(Strings.Shop.MaxLevel)
					t.expect(row.CostText).toBe("")
					t.expect(row.ButtonEnabled).toBe(false)
				end
			end
		)

		t.test("비정상 저장 레벨(음수·소수·NaN·문자열)은 0 레벨로 읽는다", function()
			for _, bad in { -2, 1.5, NAN, "3" } do
				local model = compute(view(1e9, {}, { Bio_Land_T1 = { Regen = bad } }), MONSTER)
				t.expect(upgradeRowOf(model, "Bio_Land_T1", "Regen").Level).toBe(0)
			end
		end)
	end)
end
