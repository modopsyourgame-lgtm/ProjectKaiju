--!nonstrict
-- Shop(구매·괴수 업그레이드·해금 조회·비용) 스펙. 계약: docs/stages/stage-2a.md §3.7, 결정 D-029(원자적 구매)·D-036(결과 코드)
--   사양: "기본 해금: 생물형 육지·바다·항공 Tier1 3종. 비생물형 3종은 포인트로 구매한다."
--         "업그레이드 3종(최대 체력, 감지 범위, 재생력)은 괴수마다 따로 사고 따로 저장한다. 다른 괴수로 승계되지 않는다."
-- 카탈로그·가격은 실제 Data/Unlocks 와 Config.Shop 을 쓰고, 포인트 차감은 계약대로 동작하는 가짜 Schema(spendPoints)로 한다
-- (실제 ProfileSchema 와 함께 도는지는 stage2a_consistency.spec 이 본다).
return function(t)
	local Shop = t.load("shared/Logic/Shop")
	local Catalog = t.load("shared/Logic/Catalog")
	local Factions = t.load("shared/Data/Factions")
	local ShopConfig = t.load("shared/Config/Shop")
	local TableUtil = t.load("shared/Util/TableUtil")
	local MonstersData = t.load("shared/Data/Unlocks/Monsters")
	local MilitaryData = t.load("shared/Data/Unlocks/Military")
	local CivilianData = t.load("shared/Data/Unlocks/Civilian")

	local NAN = 0 / 0
	local MONSTER, MILITARY, CIVILIAN = "Monster", "Military", "Civilian"
	local Code = Shop.Code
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

	-- ProfileSchema.spendPoints 와 같은 계약: 양의 정수이고 잔액이 충분하면 차감(+PointsSpent), 아니면 아무것도 바꾸지 않고 false
	local FakeSchema = {}
	function FakeSchema.spendPoints(profile, amount)
		if type(amount) ~= "number" or amount ~= amount or amount <= 0 or amount ~= math.floor(amount) then
			return false
		end
		if type(profile.Points) ~= "number" or profile.Points < amount then
			return false
		end
		profile.Points -= amount
		profile.Stats.PointsSpent += amount
		return true
	end

	-- 매번 새 env(설정 토글이 다른 시험으로 새지 않게)
	local function newEnv(shopOverrides, schema)
		local shop = TableUtil.deepCopy(ShopConfig)
		for key, value in shopOverrides or {} do
			shop[key] = value
		end
		return { Catalog = catalog, Shop = shop, Schema = schema or FakeSchema }
	end

	local function newProfile(points)
		return {
			Version = 1,
			Points = points,
			Unlocked = {},
			MonsterUpgrades = {},
			ClanIds = {},
			Stats = { Sessions = 1, FirstJoinAt = 0, LastSeenAt = 0, PointsEarned = 0, PointsSpent = 0 },
			Recovered = {},
			FutureField = { keep = "me" }, -- 알 수 없는 필드는 건드리지 않는다
		}
	end

	local function upgradeBase(id)
		return UPGRADES[id].BaseCost
	end

	-- 현재 레벨에서 다음 레벨 비용(설정 곡선 그대로)
	local function costOf(upgradeId, level)
		return Shop.upgradeCost(UPGRADES[upgradeId], level)
	end

	-- 실패 코드는 프로필을 전혀 바꾸지 않는다(깊은 비교). 코드가 기대와 같은지도 본다.
	local function expectPurchase(label, env, profile, faction, itemId, expectedCode)
		local before = TableUtil.deepCopy(profile)
		local changed, code, info = Shop.purchase(env, profile, faction, itemId)
		if code ~= expectedCode then
			error(string.format("%s: 코드 기대 %s, 실제 %s", label, expectedCode, tostring(code)), 0)
		end
		if changed ~= (code == Code.Ok) then
			error(label .. ": changed 는 code == Ok 와 같아야 한다", 0)
		end
		if type(info) ~= "table" then
			error(label .. ": info 는 항상 테이블이다", 0)
		end
		if code ~= Code.Ok then
			t.expect(profile).toEqual(before)
		else
			t.expect(profile.FutureField).toEqual({ keep = "me" }) -- 성공해도 알 수 없는 필드는 건드리지 않는다
		end
		return info
	end

	-- 설정(Config.Shop 일부)을 바꾼 env 로, 포인트가 넉넉한 프로필에 구매·업그레이드
	local function expectPurchaseCfg(label, overrides, faction, itemId, expectedCode)
		return expectPurchase(label, newEnv(overrides), newProfile(1e9), faction, itemId, expectedCode)
	end

	local function expectUpgrade(label, env, profile, faction, monsterId, upgradeId, expectedCode)
		local before = TableUtil.deepCopy(profile)
		local changed, code, info = Shop.upgrade(env, profile, faction, monsterId, upgradeId)
		if code ~= expectedCode then
			error(string.format("%s: 코드 기대 %s, 실제 %s", label, expectedCode, tostring(code)), 0)
		end
		if changed ~= (code == Code.Ok) then
			error(label .. ": changed 는 code == Ok 와 같아야 한다", 0)
		end
		if code ~= Code.Ok then
			t.expect(profile).toEqual(before)
		end
		return info
	end

	-- 짧게 쓰는 업그레이드 시험(기본: 포인트가 넉넉한 새 프로필, 기본 설정)
	local function upgradeAs(label, code, faction, monsterId, upgradeId, profile, env)
		return expectUpgrade(label, env or newEnv(), profile or newProfile(1e9), faction, monsterId, upgradeId, code)
	end

	----------------------------------------------------------------------
	-- 해금 조회
	----------------------------------------------------------------------

	t.describe("isUnlocked — 기본 해금과 구매 해금", function()
		t.test("기본 해금은 Bio_*_T1 3종뿐이고 프로필이 없어도 해금이다", function()
			local env = newEnv()
			for _, id in { "Bio_Land_T1", "Bio_Sea_T1", "Bio_Air_T1" } do
				t.expect(Shop.isUnlocked(env, nil, id)).toBe(true)
				t.expect(Shop.isUnlocked(env, newProfile(0), id)).toBe(true)
			end
			local unlockedByDefault = 0
			for id in catalog.Items do
				if Shop.isUnlocked(env, nil, id) then
					unlockedByDefault += 1
				end
			end
			t.expect(unlockedByDefault).toBe(3)
		end)

		t.test("NonBio_*_T1 3종은 구매 전에는 해금 아님", function()
			local env = newEnv()
			for _, id in { "NonBio_Land_T1", "NonBio_Sea_T1", "NonBio_Air_T1" } do
				t.expect(Shop.isUnlocked(env, newProfile(1e9), id)).toBe(false)
				t.expect(Shop.isUnlocked(env, nil, id)).toBe(false)
			end
		end)

		t.test("프로필의 Unlocked 에 있으면 해금(true 일 때만)", function()
			local env = newEnv()
			local profile = newProfile(0)
			profile.Unlocked.Mil_Tank_T1 = true
			profile.Unlocked.Mil_Fighter_T1 = false
			profile.Unlocked.Mil_Heli_T1 = "yes"
			t.expect(Shop.isUnlocked(env, profile, "Mil_Tank_T1")).toBe(true)
			t.expect(Shop.isUnlocked(env, profile, "Mil_Fighter_T1")).toBe(false)
			t.expect(Shop.isUnlocked(env, profile, "Mil_Heli_T1")).toBe(false)
		end)

		t.test(
			"카탈로그에 없는 ID 는 프로필에 있어도 해금이 아니다(보존된 알 수 없는 ID, D-032)·문자열이 아니면 false",
			function()
				local env = newEnv()
				local profile = newProfile(0)
				profile.Unlocked.Future_Item = true
				t.expect(Shop.isUnlocked(env, profile, "Future_Item")).toBe(false)
				for _, value in { 5, true, {}, NAN } do
					t.expect(Shop.isUnlocked(env, profile, value)).toBe(false)
				end
				t.expect(Shop.isUnlocked(env, profile, nil)).toBe(false)
			end
		)
	end)

	----------------------------------------------------------------------
	-- 구매
	----------------------------------------------------------------------

	t.describe("purchase — 구매하면 해금되고 포인트가 차감된다", function()
		t.test("정확히 가격만큼 가지고 있으면 구매되고 잔액 0 (경계)", function()
			local env = newEnv()
			local price = PRICES.NonBio_Land_T1
			local profile = newProfile(price)
			local info = expectPurchase("경계", env, profile, MONSTER, "NonBio_Land_T1", Code.Ok)
			t.expect(profile.Points).toBe(0)
			t.expect(profile.Unlocked.NonBio_Land_T1).toBe(true)
			t.expect(profile.Stats.PointsSpent).toBe(price)
			t.expect(info.Price).toBe(price)
			t.expect(info.ItemId).toBe("NonBio_Land_T1")
			t.expect(Shop.isUnlocked(env, profile, "NonBio_Land_T1")).toBe(true)
		end)

		t.test("가격보다 1 적으면 NotEnough 이고 가격을 알려 준다(경계)", function()
			local env = newEnv()
			local profile = newProfile(PRICES.NonBio_Land_T1 - 1)
			local info = expectPurchase("경계-1", env, profile, MONSTER, "NonBio_Land_T1", Code.NotEnough)
			t.expect(info.Price).toBe(PRICES.NonBio_Land_T1)
		end)

		t.test("가격은 상품의 PriceKey 로 서버 설정에서 읽는다(상품마다 다른 가격)", function()
			local env = newEnv()
			for itemId, faction in { Mil_Tank_T1 = MILITARY, Civ_Vehicle_2 = CIVILIAN, NonBio_Air_T1 = MONSTER } do
				local profile = newProfile(1e6)
				expectPurchase(itemId, env, profile, faction, itemId, Code.Ok)
				t.expect(profile.Points).toBe(1e6 - PRICES[itemId])
			end
			-- 설정을 바꾸면 가격이 따라간다
			local pricey = newEnv({ Prices = { Mil_Tank_T1 = 7 } })
			local profile = newProfile(7)
			expectPurchase("가격 7", pricey, profile, MILITARY, "Mil_Tank_T1", Code.Ok)
			t.expect(profile.Points).toBe(0)
		end)

		t.test(
			"같은 상품을 연달아 사면 두 번째는 AlreadyOwned — 이중 차감·이중 해금 없음",
			function()
				local env = newEnv()
				local profile = newProfile(PRICES.Mil_Tank_T1 * 5)
				expectPurchase("1회", env, profile, MILITARY, "Mil_Tank_T1", Code.Ok)
				local afterFirst = TableUtil.deepCopy(profile)
				expectPurchase("2회", env, profile, MILITARY, "Mil_Tank_T1", Code.AlreadyOwned)
				t.expect(profile).toEqual(afterFirst)
				t.expect(profile.Points).toBe(PRICES.Mil_Tank_T1 * 4)
			end
		)

		t.test("포인트가 한 상품 분뿐이면 서로 다른 두 상품 중 하나만 성공한다", function()
			local env = newEnv()
			local profile = newProfile(PRICES.Mil_Tank_T1)
			expectPurchase("첫 번째", env, profile, MILITARY, "Mil_Tank_T1", Code.Ok)
			expectPurchase("두 번째", env, profile, MILITARY, "Mil_Heli_T1", Code.NotEnough)
			t.expect(profile.Points).toBe(0)
			t.expect(TableUtil.count(profile.Unlocked)).toBe(1)
		end)

		t.test("기본 해금 상품은 살 수 없다(AlreadyOwned, 차감 없음)", function()
			local env = newEnv()
			for _, id in { "Bio_Land_T1", "Bio_Sea_T1", "Bio_Air_T1" } do
				expectPurchase(id, env, newProfile(1e6), MONSTER, id, Code.AlreadyOwned)
			end
		end)

		t.test("Unlocked 표가 없는 손상된 프로필도 오류 없이 표를 만들어 해금한다", function()
			local env = newEnv()
			local profile = newProfile(1e6)
			profile.Unlocked = nil
			expectPurchase("Unlocked 없음", env, profile, MILITARY, "Mil_Tank_T1", Code.Ok)
			t.expect(profile.Unlocked).toEqual({ Mil_Tank_T1 = true })
		end)
	end)

	t.describe("purchase — 결과 코드 하나씩", function()
		t.test("NotLoaded: 프로필이 없다(nil·테이블 아님)", function()
			local env = newEnv()
			for _, value in { false, "x", 5 } do
				local changed, code = Shop.purchase(env, value, MILITARY, "Mil_Tank_T1")
				t.expect(changed).toBe(false)
				t.expect(code).toBe(Code.NotLoaded)
			end
			local changed, code = Shop.purchase(env, nil, MILITARY, "Mil_Tank_T1")
			t.expect(changed).toBe(false)
			t.expect(code).toBe(Code.NotLoaded)
		end)

		t.test("NotFound: 없는 상품·문자열이 아닌 값·대소문자 다름", function()
			local env = newEnv()
			for _, value in { "Nope", "", "mil_tank_t1", " Mil_Tank_T1", 5, true, {}, NAN } do
				expectPurchase("id=" .. tostring(value), env, newProfile(1e6), MILITARY, value, Code.NotFound)
			end
			expectPurchase("id=nil", env, newProfile(1e6), MILITARY, nil, Code.NotFound)
		end)

		t.test("WrongFaction: 다른 진영의 상품·진영 미선택(nil)·알 수 없는 진영", function()
			local env = newEnv()
			expectPurchase("괴수가 군 상품", env, newProfile(1e6), MONSTER, "Mil_Tank_T1", Code.WrongFaction)
			expectPurchase("군이 괴수 상품", env, newProfile(1e6), MILITARY, "NonBio_Land_T1", Code.WrongFaction)
			expectPurchase("군이 민간 상품", env, newProfile(1e6), MILITARY, "Mod_Camo", Code.WrongFaction)
			expectPurchase("민간이 군 상품", env, newProfile(1e6), CIVILIAN, "Mil_Tank_T1", Code.WrongFaction)
			expectPurchase("진영 없음", env, newProfile(1e6), nil, "Mil_Tank_T1", Code.WrongFaction)
			expectPurchase("알 수 없는 진영", env, newProfile(1e6), "Aliens", "Mil_Tank_T1", Code.WrongFaction)
			expectPurchase("진영이 숫자", env, newProfile(1e6), 5, "Mil_Tank_T1", Code.WrongFaction)
		end)

		t.test(
			"기본은 현재 진영의 상품만, 토글을 켜면 타 진영도(진영 미선택은 여전히 불가)",
			function()
				local open = { AllowCrossFactionPurchase = true }
				expectPurchaseCfg("토글 켬", open, MONSTER, "Mil_Tank_T1", Code.Ok)
				expectPurchaseCfg("토글 켬 진영 없음", open, nil, "Mil_Tank_T1", Code.WrongFaction)
				expectPurchaseCfg(
					"토글 끔",
					{ AllowCrossFactionPurchase = false },
					MONSTER,
					"Mil_Tank_T1",
					Code.WrongFaction
				)
				-- true 가 아닌 값(문자열 "true" 등)은 켜진 것으로 보지 않는다
				expectPurchaseCfg(
					"토글이 문자열",
					{ AllowCrossFactionPurchase = "true" },
					MONSTER,
					"Mil_Tank_T1",
					Code.WrongFaction
				)
			end
		)

		t.test("AlreadyOwned: 구매로 해금한 상품", function()
			local profile = newProfile(1e6)
			profile.Unlocked.Mil_Tank_T1 = true
			expectPurchase("보유", newEnv(), profile, MILITARY, "Mil_Tank_T1", Code.AlreadyOwned)
		end)

		t.test(
			"NotFound: 가격이 없거나 비정상인 상품은 팔지 않는다(공짜로 팔리지 않는다)",
			function()
				for _, bad in { NAN, 0, -5, 1.5, math.huge, "100", false } do
					expectPurchaseCfg(
						"가격=" .. tostring(bad),
						{ Prices = { Mil_Tank_T1 = bad } },
						MILITARY,
						"Mil_Tank_T1",
						Code.NotFound
					)
				end
				expectPurchaseCfg("가격표 없음", { Prices = {} }, MILITARY, "Mil_Tank_T1", Code.NotFound)
				expectPurchaseCfg("가격표가 문자열", { Prices = "x" }, MILITARY, "Mil_Tank_T1", Code.NotFound)
			end
		)

		t.test("NotEnough: 손상된 잔액(NaN·문자열·없음·음수)은 0 으로 본다", function()
			for _, bad in { "1000000", false, -5 } do
				local profile = newProfile(1e6)
				profile.Points = bad
				expectPurchase("Points=" .. tostring(bad), newEnv(), profile, MILITARY, "Mil_Tank_T1", Code.NotEnough)
			end
			local nanProfile = newProfile(1e6)
			nanProfile.Points = NAN
			t.expect(select(2, Shop.purchase(newEnv(), nanProfile, MILITARY, "Mil_Tank_T1"))).toBe(Code.NotEnough)
			t.expect(nanProfile.Unlocked).toEqual({})
			local profile = newProfile(1e6)
			profile.Points = nil
			expectPurchase("Points 없음", newEnv(), profile, MILITARY, "Mil_Tank_T1", Code.NotEnough)
		end)

		t.test("차감이 거절되면(Schema 가 false) 아무것도 바꾸지 않고 NotEnough", function()
			local refusing = {
				spendPoints = function()
					return false
				end,
			}
			local profile = newProfile(1e6)
			expectPurchase("거절", newEnv(nil, refusing), profile, MILITARY, "Mil_Tank_T1", Code.NotEnough)
			t.expect(profile.Unlocked).toEqual({})
		end)
	end)

	t.describe("purchase — 검사 순서(NotFound → WrongFaction → AlreadyOwned → NotEnough)", function()
		t.test("여러 실패가 겹치면 앞선 검사의 코드가 나온다", function()
			local env = newEnv()
			-- 없는 상품 + 진영 없음 → NotFound
			expectPurchase("NotFound > WrongFaction", env, newProfile(0), nil, "Nope", Code.NotFound)
			-- 군 상품을 이미 가진 괴수 진영 + 포인트 0 → WrongFaction (AlreadyOwned·NotEnough 보다 먼저)
			local owned = newProfile(0)
			owned.Unlocked.Mil_Tank_T1 = true
			expectPurchase("WrongFaction > AlreadyOwned", env, owned, MONSTER, "Mil_Tank_T1", Code.WrongFaction)
			-- 이미 가진 상품 + 포인트 0 → AlreadyOwned (NotEnough 보다 먼저)
			expectPurchase("AlreadyOwned > NotEnough", env, owned, MILITARY, "Mil_Tank_T1", Code.AlreadyOwned)
			expectPurchase("기본 해금 + 포인트 0", env, newProfile(0), MONSTER, "Bio_Land_T1", Code.AlreadyOwned)
			-- 프로필 없음이 가장 먼저
			local changed, code = Shop.purchase(env, nil, nil, "Nope")
			t.expect(changed).toBe(false)
			t.expect(code).toBe(Code.NotLoaded)
		end)
	end)

	----------------------------------------------------------------------
	-- 업그레이드 비용·레벨 읽기
	----------------------------------------------------------------------

	t.describe("upgradeCost / getUpgradeLevel", function()
		t.test(
			"비용 곡선: 첫 레벨은 BaseCost, 레벨이 오를수록 비싸다(max(1, floor(Base × Growth^레벨 + 0.5)))",
			function()
				for upgradeId, def in UPGRADES do
					t.expect(costOf(upgradeId, 0)).toBe(math.max(1, math.floor(def.BaseCost + 0.5)))
					for level = 0, def.MaxLevel - 1 do
						t.expect(costOf(upgradeId, level + 1)).toBeGreaterThan(costOf(upgradeId, level))
						t.expect(costOf(upgradeId, level))
							.toBe(math.max(1, math.floor(def.BaseCost * def.CostGrowth ^ level + 0.5)))
					end
				end
			end
		)

		t.test("비용은 항상 양의 정수(반올림 경계 포함)", function()
			t.expect(Shop.upgradeCost({ MaxLevel = 5, BaseCost = 0.4, CostGrowth = 1 }, 0)).toBe(1)
			t.expect(Shop.upgradeCost({ MaxLevel = 5, BaseCost = 0.5, CostGrowth = 1 }, 0)).toBe(1)
			t.expect(Shop.upgradeCost({ MaxLevel = 5, BaseCost = 100, CostGrowth = 1.5 }, 2)).toBe(225)
			t.expect(Shop.upgradeCost({ MaxLevel = 5, BaseCost = 10, CostGrowth = 1.55 }, 1)).toBe(16) -- 15.5 + 0.5 = 16
		end)

		t.test("레벨이 비정상(음수·NaN·무한대)이면 0 레벨로 본다", function()
			local def = UPGRADES.MaxHealth
			for _, bad in { -1, NAN, -math.huge, math.huge } do
				t.expect(Shop.upgradeCost(def, bad)).toBe(costOf("MaxHealth", 0))
			end
		end)

		t.test(
			"설정이 망가지면 아무도 살 수 없는 비용(math.huge) — 공짜로 팔리지 않는다",
			function()
				for _, bad in { NAN, math.huge, -math.huge, "5" } do
					t.expect(Shop.upgradeCost({ MaxLevel = 5, BaseCost = bad, CostGrowth = 1.5 }, 1)).toBe(math.huge)
					t.expect(Shop.upgradeCost({ MaxLevel = 5, BaseCost = 100, CostGrowth = bad }, 1)).toBe(math.huge)
				end
				-- 0 × ∞ 처럼 계산이 NaN 이 되는 경우
				t.expect(Shop.upgradeCost({ MaxLevel = 5, BaseCost = 0, CostGrowth = 1e308 }, 3)).toBe(math.huge)
			end
		)

		t.test("getUpgradeLevel: 저장된 레벨을 읽고, 없으면 0", function()
			local env = newEnv()
			local profile = newProfile(0)
			t.expect(Shop.getUpgradeLevel(env, profile, "Bio_Land_T1", "MaxHealth")).toBe(0)
			profile.MonsterUpgrades.Bio_Land_T1 = { MaxHealth = 4 }
			t.expect(Shop.getUpgradeLevel(env, profile, "Bio_Land_T1", "MaxHealth")).toBe(4)
			t.expect(Shop.getUpgradeLevel(env, profile, "Bio_Land_T1", "Regen")).toBe(0)
			t.expect(Shop.getUpgradeLevel(env, profile, "Bio_Sea_T1", "MaxHealth")).toBe(0)
		end)

		t.test(
			"업그레이드 레벨 읽기는 최대 레벨로 잘린다(설정에서 최대 레벨을 낮춰도)",
			function()
				local env = newEnv()
				local profile = newProfile(0)
				profile.MonsterUpgrades.Bio_Land_T1 =
					{ MaxHealth = 99, DetectionRange = UPGRADES.DetectionRange.MaxLevel }
				t.expect(Shop.getUpgradeLevel(env, profile, "Bio_Land_T1", "MaxHealth"))
					.toBe(UPGRADES.MaxHealth.MaxLevel)
				t.expect(Shop.getUpgradeLevel(env, profile, "Bio_Land_T1", "DetectionRange"))
					.toBe(UPGRADES.DetectionRange.MaxLevel)
				t.expect(profile.MonsterUpgrades.Bio_Land_T1.MaxHealth).toBe(99) -- 읽기는 저장값을 바꾸지 않는다
				local lowered = newEnv({ Upgrades = { MaxHealth = { MaxLevel = 2, BaseCost = 10, CostGrowth = 1 } } })
				profile.MonsterUpgrades.Bio_Land_T1.MaxHealth = 7
				t.expect(Shop.getUpgradeLevel(lowered, profile, "Bio_Land_T1", "MaxHealth")).toBe(2)
			end
		)

		t.test(
			"비정상 저장값(음수·소수·NaN·문자열)·모르는 괴수/업그레이드·프로필 없음은 0",
			function()
				local env = newEnv()
				for _, bad in { -1, 1.5, NAN, math.huge, "3", true } do
					local profile = newProfile(0)
					profile.MonsterUpgrades.Bio_Land_T1 = { MaxHealth = bad }
					t.expect(Shop.getUpgradeLevel(env, profile, "Bio_Land_T1", "MaxHealth")).toBe(0)
				end
				local profile = newProfile(0)
				profile.MonsterUpgrades =
					{ Bio_Land_T1 = { MaxHealth = 3 }, Mil_Tank_T1 = { MaxHealth = 3 }, Future = { MaxHealth = 3 } }
				t.expect(Shop.getUpgradeLevel(env, profile, "Mil_Tank_T1", "MaxHealth")).toBe(0) -- 괴수가 아니다
				t.expect(Shop.getUpgradeLevel(env, profile, "Future", "MaxHealth")).toBe(0)
				t.expect(Shop.getUpgradeLevel(env, profile, "Bio_Land_T1", "Nope")).toBe(0)
				t.expect(Shop.getUpgradeLevel(env, profile, 5, "MaxHealth")).toBe(0)
				t.expect(Shop.getUpgradeLevel(env, profile, "Bio_Land_T1", nil)).toBe(0)
				t.expect(Shop.getUpgradeLevel(env, nil, "Bio_Land_T1", "MaxHealth")).toBe(0)
				for _, broken in { {}, { MonsterUpgrades = "x" }, { MonsterUpgrades = { Bio_Land_T1 = 5 } } } do
					t.expect(Shop.getUpgradeLevel(env, broken, "Bio_Land_T1", "MaxHealth")).toBe(0)
				end
			end
		)
	end)

	----------------------------------------------------------------------
	-- 업그레이드
	----------------------------------------------------------------------

	t.describe("upgrade — 괴수마다 따로 사고 따로 저장한다", function()
		t.test("구매하면 레벨이 1 오르고 비용이 차감된다(첫 레벨 = BaseCost)", function()
			local env = newEnv()
			local profile = newProfile(upgradeBase("MaxHealth"))
			local info = expectUpgrade("1레벨", env, profile, MONSTER, "Bio_Land_T1", "MaxHealth", Code.Ok)
			t.expect(Shop.getUpgradeLevel(env, profile, "Bio_Land_T1", "MaxHealth")).toBe(1)
			t.expect(profile.Points).toBe(0)
			t.expect(profile.Stats.PointsSpent).toBe(costOf("MaxHealth", 0))
			t.expect(info.NewLevel).toBe(1)
			t.expect(info.Price).toBe(costOf("MaxHealth", 0))
			t.expect(info.MonsterId).toBe("Bio_Land_T1")
			t.expect(info.UpgradeId).toBe("MaxHealth")
		end)

		t.test("한 괴수의 업그레이드는 다른 괴수에 영향이 없다(승계되지 않는다)", function()
			local env = newEnv()
			local profile = newProfile(1e6)
			expectUpgrade("육지 체력", env, profile, MONSTER, "Bio_Land_T1", "MaxHealth", Code.Ok)
			expectUpgrade("육지 체력", env, profile, MONSTER, "Bio_Land_T1", "MaxHealth", Code.Ok)
			expectUpgrade("육지 재생", env, profile, MONSTER, "Bio_Land_T1", "Regen", Code.Ok)
			t.expect(Shop.getUpgradeLevel(env, profile, "Bio_Land_T1", "MaxHealth")).toBe(2)
			t.expect(Shop.getUpgradeLevel(env, profile, "Bio_Land_T1", "Regen")).toBe(1)
			for _, other in { "Bio_Sea_T1", "Bio_Air_T1" } do
				for _, upgradeId in { "MaxHealth", "DetectionRange", "Regen" } do
					t.expect(Shop.getUpgradeLevel(env, profile, other, upgradeId)).toBe(0)
				end
			end
			-- 바다 괴수는 처음 레벨 비용부터 다시 시작한다
			local before = profile.Points
			expectUpgrade("바다 체력", env, profile, MONSTER, "Bio_Sea_T1", "MaxHealth", Code.Ok)
			t.expect(before - profile.Points).toBe(costOf("MaxHealth", 0))
			t.expect(Shop.getUpgradeLevel(env, profile, "Bio_Land_T1", "MaxHealth")).toBe(2)
		end)

		t.test("업그레이드 3종이 각각 따로 저장된다(레벨 표가 괴수 × 업그레이드)", function()
			local env = newEnv()
			local profile = newProfile(1e6)
			for _, upgradeId in { "MaxHealth", "DetectionRange", "Regen" } do
				expectUpgrade(upgradeId, env, profile, MONSTER, "Bio_Air_T1", upgradeId, Code.Ok)
			end
			t.expect(profile.MonsterUpgrades).toEqual({ Bio_Air_T1 = { MaxHealth = 1, DetectionRange = 1, Regen = 1 } })
		end)

		t.test(
			"최대 레벨까지 사면 그 다음은 MaxLevel(포인트가 충분해도) — 총비용은 레벨별 비용의 합",
			function()
				for upgradeId, def in UPGRADES do
					local env = newEnv()
					local profile = newProfile(1e9)
					local expectedTotal = 0
					for level = 0, def.MaxLevel - 1 do
						expectedTotal += costOf(upgradeId, level)
						expectUpgrade(
							upgradeId .. " " .. level,
							env,
							profile,
							MONSTER,
							"Bio_Land_T1",
							upgradeId,
							Code.Ok
						)
					end
					t.expect(Shop.getUpgradeLevel(env, profile, "Bio_Land_T1", upgradeId)).toBe(def.MaxLevel)
					t.expect(1e9 - profile.Points).toBe(expectedTotal)
					upgradeAs(upgradeId .. " 최대", Code.MaxLevel, MONSTER, "Bio_Land_T1", upgradeId, profile, env)
					t.expect(Shop.getUpgradeLevel(env, profile, "Bio_Land_T1", upgradeId)).toBe(def.MaxLevel)
				end
			end
		)

		t.test(
			"저장된 레벨이 최대를 넘어 있어도 MaxLevel 이고 저장값은 늘지 않는다",
			function()
				local profile = newProfile(1e9)
				profile.MonsterUpgrades.Bio_Land_T1 = { MaxHealth = 99 }
				expectUpgrade("초과", newEnv(), profile, MONSTER, "Bio_Land_T1", "MaxHealth", Code.MaxLevel)
			end
		)

		t.test("비정상 저장 레벨(음수·소수·NaN)은 0 레벨로 보고 1 레벨로 올린다", function()
			for _, bad in { -3, 1.5, NAN, "2" } do
				local profile = newProfile(1e9)
				profile.MonsterUpgrades.Bio_Land_T1 = { MaxHealth = bad }
				local info =
					upgradeAs("레벨=" .. tostring(bad), Code.Ok, MONSTER, "Bio_Land_T1", "MaxHealth", profile)
				t.expect(info.NewLevel).toBe(1)
				t.expect(profile.MonsterUpgrades.Bio_Land_T1.MaxHealth).toBe(1)
			end
		end)

		t.test("MonsterUpgrades 표가 없는 손상된 프로필도 오류 없이 만든다", function()
			local profile = newProfile(1e9)
			profile.MonsterUpgrades = nil
			expectUpgrade("표 없음", newEnv(), profile, MONSTER, "Bio_Land_T1", "Regen", Code.Ok)
			t.expect(profile.MonsterUpgrades).toEqual({ Bio_Land_T1 = { Regen = 1 } })
		end)
	end)

	t.describe("upgrade — 결과 코드와 검사 순서", function()
		t.test("NotLoaded: 프로필이 없다", function()
			local changed, code = Shop.upgrade(newEnv(), nil, MONSTER, "Bio_Land_T1", "MaxHealth")
			t.expect(changed).toBe(false)
			t.expect(code).toBe(Code.NotLoaded)
		end)

		t.test(
			"NotFound: 괴수가 아닌 상품·없는 괴수·모르는 업그레이드·문자열이 아닌 값",
			function()
				local env = newEnv()
				local cases = {
					{ "Mil_Tank_T1", "MaxHealth" },
					{ "Nope", "MaxHealth" },
					{ "Bio_Land_T1", "Nope" },
					{ "Bio_Land_T1", "maxhealth" },
					{ 5, "MaxHealth" },
					{ "Bio_Land_T1", 5 },
					{ true, {} },
				}
				for index, case in cases do
					expectUpgrade("#" .. index, env, newProfile(1e9), MONSTER, case[1], case[2], Code.NotFound)
				end
				expectUpgrade("괴수 nil", env, newProfile(1e9), MONSTER, nil, "MaxHealth", Code.NotFound)
				expectUpgrade("업그레이드 nil", env, newProfile(1e9), MONSTER, "Bio_Land_T1", nil, Code.NotFound)
			end
		)

		t.test(
			"WrongFaction: 괴수 진영이 아니면 업그레이드할 수 없다(토글을 켜면 가능, 진영 미선택은 불가)",
			function()
				upgradeAs("군인", Code.WrongFaction, MILITARY, "Bio_Land_T1", "MaxHealth")
				upgradeAs("진영 없음", Code.WrongFaction, nil, "Bio_Land_T1", "MaxHealth")
				local open = newEnv({ AllowCrossFactionPurchase = true })
				upgradeAs("토글 켬", Code.Ok, MILITARY, "Bio_Land_T1", "MaxHealth", nil, open)
				upgradeAs("토글 켬 진영 없음", Code.WrongFaction, nil, "Bio_Land_T1", "MaxHealth", nil, open)
			end
		)

		t.test(
			"NotUnlocked: 구매하지 않은 괴수(NonBio)는 업그레이드할 수 없다 — 구매하면 가능",
			function()
				local env = newEnv()
				local profile = newProfile(1e9)
				expectUpgrade("미해금", env, profile, MONSTER, "NonBio_Land_T1", "MaxHealth", Code.NotUnlocked)
				expectPurchase("구매", env, profile, MONSTER, "NonBio_Land_T1", Code.Ok)
				expectUpgrade("해금 뒤", env, profile, MONSTER, "NonBio_Land_T1", "MaxHealth", Code.Ok)
				-- 기본 해금 괴수는 처음부터 가능
				expectUpgrade("기본 해금", env, newProfile(1e9), MONSTER, "Bio_Sea_T1", "MaxHealth", Code.Ok)
			end
		)

		t.test(
			"NotEnough: 비용보다 1 적으면 거부하고 비용을 알려 준다, 정확히 있으면 성공(경계)",
			function()
				local cost = costOf("DetectionRange", 0)
				local info =
					upgradeAs("부족", Code.NotEnough, MONSTER, "Bio_Land_T1", "DetectionRange", newProfile(cost - 1))
				t.expect(info.Price).toBe(cost)
				local profile = newProfile(cost)
				upgradeAs("딱 맞음", Code.Ok, MONSTER, "Bio_Land_T1", "DetectionRange", profile)
				t.expect(profile.Points).toBe(0)
				-- 다음 레벨은 더 비싸다
				local nextInfo =
					upgradeAs("다음 레벨", Code.NotEnough, MONSTER, "Bio_Land_T1", "DetectionRange", profile)
				t.expect(nextInfo.Price).toBe(costOf("DetectionRange", 1))
			end
		)

		t.test("검사 순서(NotFound → WrongFaction → NotUnlocked → MaxLevel → NotEnough)", function()
			local env = newEnv()
			-- 없는 업그레이드 + 진영 틀림 → NotFound
			expectUpgrade("NotFound > WrongFaction", env, newProfile(0), MILITARY, "Bio_Land_T1", "Nope", Code.NotFound)
			-- 미해금 괴수 + 진영 틀림 → WrongFaction
			expectUpgrade(
				"WrongFaction > NotUnlocked",
				env,
				newProfile(0),
				MILITARY,
				"NonBio_Land_T1",
				"MaxHealth",
				Code.WrongFaction
			)
			-- 미해금 + 포인트 0 → NotUnlocked
			expectUpgrade(
				"NotUnlocked > NotEnough",
				env,
				newProfile(0),
				MONSTER,
				"NonBio_Land_T1",
				"MaxHealth",
				Code.NotUnlocked
			)
			-- 최대 레벨 + 포인트 0 → MaxLevel (NotEnough 보다 먼저)
			local maxed = newProfile(0)
			maxed.MonsterUpgrades.Bio_Land_T1 = { Regen = UPGRADES.Regen.MaxLevel }
			expectUpgrade("MaxLevel > NotEnough", env, maxed, MONSTER, "Bio_Land_T1", "Regen", Code.MaxLevel)
		end)

		t.test("차감이 거절되면(Schema 가 false) 아무것도 바꾸지 않는다", function()
			local refusing = {
				spendPoints = function()
					return false
				end,
			}
			local profile = newProfile(1e9)
			expectUpgrade("거절", newEnv(nil, refusing), profile, MONSTER, "Bio_Land_T1", "Regen", Code.NotEnough)
			t.expect(profile.MonsterUpgrades).toEqual({})
		end)

		t.test(
			"설정이 망가져 비용을 계산할 수 없으면 살 수 없다(공짜 업그레이드 금지)",
			function()
				local broken = newEnv({ Upgrades = { Regen = { MaxLevel = 5, BaseCost = NAN, CostGrowth = 1.5 } } })
				expectUpgrade("비용 NaN", broken, newProfile(1e9), MONSTER, "Bio_Land_T1", "Regen", Code.NotEnough)
				local noMax = newEnv({ Upgrades = { Regen = { MaxLevel = NAN, BaseCost = 10, CostGrowth = 1.5 } } })
				expectUpgrade(
					"최대 레벨 NaN",
					noMax,
					newProfile(1e9),
					MONSTER,
					"Bio_Land_T1",
					"Regen",
					Code.MaxLevel
				)
			end
		)
	end)

	----------------------------------------------------------------------
	-- 공통 안전성
	----------------------------------------------------------------------

	t.describe("공통 — 코드 표·입력 보호", function()
		t.test(
			"카탈로그와 설정은 읽기만 한다(얼린 입력으로도 구매·업그레이드가 동작한다)",
			function()
				local env = {
					Catalog = TableUtil.deepFreeze(TableUtil.deepCopy(catalog)),
					Shop = TableUtil.deepFreeze(TableUtil.deepCopy(ShopConfig)),
					Schema = FakeSchema,
				}
				local profile = newProfile(1e9)
				local changed, code = Shop.purchase(env, profile, MILITARY, "Mil_Tank_T1")
				t.expect(code).toBe(Code.Ok)
				t.expect(changed).toBe(true)
				changed, code = Shop.upgrade(env, profile, MONSTER, "Bio_Land_T1", "Regen")
				t.expect(code).toBe(Code.Ok)
				t.expect(changed).toBe(true)
			end
		)

		t.test("결과 코드 10종은 이름 = 값이다(Ok NotFound AlreadyOwned … Busy)", function()
			local names = {}
			for name in
				string.gmatch(
					"Ok NotFound AlreadyOwned NotEnough WrongFaction MaxLevel NotLoaded NotUnlocked Invalid Busy",
					"%S+"
				)
			do
				table.insert(names, name)
				t.expect(Code[name]).toBe(name)
			end
			t.expect(TableUtil.count(Code)).toBe(#names)
		end)

		t.test(
			"이상한 입력(손상된 프로필·이상한 ID·이상한 진영)에도 오류를 던지지 않는다",
			function()
				local env = newEnv()
				local broken =
					{ {}, { Points = "x" }, { Points = NAN, Unlocked = 5, MonsterUpgrades = true }, newProfile(1e9) }
				local weird =
					{ 5, true, {}, "", "Nope", "Mil_Tank_T1", "Bio_Land_T1", "MaxHealth", NAN, math.huge, false }
				for _, profile in broken do
					for index, value in weird do
						local other = weird[(index % #weird) + 1]
						for _, faction in { MONSTER, MILITARY, "Aliens", 5, false } do
							local ok, err = pcall(function()
								Shop.purchase(env, table.clone(profile), faction, value)
								Shop.upgrade(env, table.clone(profile), faction, value, other)
								Shop.upgrade(env, table.clone(profile), faction, "Bio_Land_T1", value)
								Shop.isUnlocked(env, profile, value)
								Shop.getUpgradeLevel(env, profile, value, other)
							end)
							if not ok then
								error("오류가 났다: " .. tostring(err), 0)
							end
						end
					end
				end
			end
		)
	end)
end
