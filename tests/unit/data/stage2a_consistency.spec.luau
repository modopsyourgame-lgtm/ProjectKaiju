--!nonstrict
-- 2a단계 정합 스펙: 설계자가 둔 Config / Data / Names / Strings / Net 스캐폴딩이 서로, 그리고 순수 로직(Catalog, Points, Shop, ShopUiState)과
-- 맞물리는지 검사한다(docs/stages/stage-2a.md §3~§6, §9). 상품·업그레이드·진영을 하나 추가할 때 빠뜨린 곳(가격, 문자열, 이름 …)을 여기서 잡는다.
-- 가장 중요한 것: "화면의 행 상태 == 서버 판정"(ShopUiState 와 Shop 을 같은 입력으로 함께 불러 비교한다).
-- Config 는 집계본(Roblox 전용)이 아니라 섹션 파일을 직접 불러서 검사한다(docs/ARCHITECTURE.md §2).
return function(t)
	local Names = t.load("shared/Names")
	local Factions = t.load("shared/Data/Factions")
	local DataConfig = t.load("shared/Config/Data")
	local PointsConfig = t.load("shared/Config/Points")
	local ShopConfig = t.load("shared/Config/Shop")
	local DebugConfig = t.load("shared/Config/Debug")
	local Strings = t.load("shared/Config/Strings")
	local NetConfig = t.load("shared/Config/Net")
	local UiConfig = t.load("shared/Config/Ui")
	local HudConfig = t.load("shared/Config/Hud")
	local TableUtil = t.load("shared/Util/TableUtil")
	local Catalog = t.load("shared/Logic/Catalog")
	local Points = t.load("shared/Logic/Points")
	local Shop = t.load("shared/Logic/Shop")
	local ShopUiState = t.load("shared/Logic/ShopUiState")
	local FactionRules = t.load("shared/Logic/FactionRules")
	local MonstersData = t.load("shared/Data/Unlocks/Monsters")
	local MilitaryData = t.load("shared/Data/Unlocks/Military")
	local CivilianData = t.load("shared/Data/Unlocks/Civilian")

	local MONSTER, MILITARY, CIVILIAN = "Monster", "Military", "Civilian"
	local PRICES = ShopConfig.Prices
	local UPGRADES = ShopConfig.Upgrades
	local MAX_KEY = 50 -- DataStore 키·저장소 이름 최대 길이(Roblox 한도)
	local USER_ID_DIGITS = 20 -- UserId 를 문자열로 쓸 때의 최대 자리 수(여유 있게)

	local sections = {
		Monsters = TableUtil.deepCopy(MonstersData),
		Military = TableUtil.deepCopy(MilitaryData),
		Civilian = TableUtil.deepCopy(CivilianData),
	}
	local catalog, buildReason = Catalog.build(sections, Factions, TableUtil.deepCopy(PRICES))
	if catalog == nil then
		error("실제 Data/Unlocks 로 카탈로그를 만들 수 없다: " .. tostring(buildReason), 0)
	end

	----------------------------------------------------------------------
	-- 도우미(실패하면 어느 항목이 문제인지 이름이 보이도록 error 로 메시지를 만든다)
	----------------------------------------------------------------------

	local function sortedCopyOf(list)
		local copy = table.clone(list)
		table.sort(copy)
		return copy
	end

	local function sortedKeys(tbl)
		local keys = {}
		for key in tbl do
			table.insert(keys, key)
		end
		table.sort(keys)
		return keys
	end

	local function sortedValues(tbl)
		local values = {}
		for _, value in tbl do
			table.insert(values, value)
		end
		table.sort(values)
		return values
	end

	local function expectSameKeys(label, tbl, expectedKeys)
		t.expect({ label, table.concat(sortedKeys(tbl), ",") }).toEqual({ label, table.concat(expectedKeys, ",") })
	end

	local function isPositiveInteger(value)
		return type(value) == "number" and value > 0 and value == math.floor(value) and value < math.huge
	end

	local function isNonEmptyString(value)
		return type(value) == "string" and value ~= ""
	end

	----------------------------------------------------------------------
	-- Names ↔ 카탈로그 ↔ Config.Shop ↔ Strings
	----------------------------------------------------------------------

	t.describe("상품 ID·가격·문자열이 서로 맞는다", function()
		t.test(
			"Names.Item == 카탈로그 상품 ID 집합(키 = 값, 39종: 신규 괴수와 변이체·로켓 발사기 포함)",
			function()
				t.expect(sortedValues(Names.Item)).toEqual(sortedKeys(catalog.Items))
				t.expect(TableUtil.count(Names.Item)).toBe(39)
				for key, value in Names.Item do
					t.expect(value).toBe(key)
				end
			end
		)

		t.test(
			"Config.Shop.Prices 가 모든 비기본 상품을 덮고(양의 정수) 쓰지 않는 가격 키가 없다",
			function()
				local used = {}
				for id, item in catalog.Items do
					if item.DefaultUnlocked then
						t.expect(PRICES[id]).toBeNil()
					else
						t.expect({ id, isPositiveInteger(PRICES[item.PriceKey]) }).toEqual({ id, true })
						used[item.PriceKey] = true
					end
				end
				expectSameKeys("가격 키", PRICES, sortedKeys(used))
			end
		)

		t.test(
			"모든 가격은 잔액 상한 이하이고, Studio 시작 포인트로 어떤 상품이든 살 수 있다",
			function()
				for key, price in PRICES do
					t.expect({ key, price <= PointsConfig.MaxBalance }).toEqual({ key, true })
				end
				t.expect(DebugConfig.StudioStartPoints).toBeLessThanOrEqual(PointsConfig.MaxBalance)
				for key, price in PRICES do
					t.expect({ key, price <= DebugConfig.StudioStartPoints }).toEqual({ key, true })
				end
			end
		)

		t.test("Strings.Items 가 모든 StringKey 를 덮는다(이름·설명이 비어 있지 않다)", function()
			for id, item in catalog.Items do
				local entry = Strings.Items[item.StringKey]
				t.expect({ id, type(entry) }).toEqual({ id, "table" })
				t.expect({ id, isNonEmptyString(entry.Name) }).toEqual({ id, true })
				t.expect({ id, isNonEmptyString(entry.Desc) }).toEqual({ id, true })
			end
			-- 쓰지 않는 문자열 키가 없다(상품을 지우고 문자열을 남기는 실수)
			local used = {}
			for _, item in catalog.Items do
				used[item.StringKey] = true
			end
			expectSameKeys("Strings.Items", Strings.Items, sortedKeys(used))
		end)

		t.test("Strings.Upgrade 가 Names.Upgrade 전부를 덮는다", function()
			expectSameKeys("Strings.Upgrade", Strings.Upgrade, sortedKeys(Names.Upgrade))
			for id, entry in Strings.Upgrade do
				t.expect({ id, isNonEmptyString(entry.Name) and isNonEmptyString(entry.Desc) }).toEqual({ id, true })
			end
		end)

		t.test("Strings.Shop.Result 가 Shop.Code 전부 + Throttled 를 덮는다", function()
			local expected = sortedValues(Shop.Code)
			table.insert(expected, "Throttled")
			table.sort(expected)
			expectSameKeys("Strings.Shop.Result", Strings.Shop.Result, expected)
			for code, text in Strings.Shop.Result do
				t.expect({ code, isNonEmptyString(text) }).toEqual({ code, true })
			end
		end)

		t.test("화면이 쓰는 문자열 키가 모두 있고 형식 문자열이 맞다", function()
			for _, key in
				{
					"Title",
					"OpenButton",
					"Close",
					"Loading",
					"ItemsHeader",
					"UpgradesHeader",
					"Buy",
					"Owned",
					"MaxLevel",
					"UpgradeButton",
					"LockedHint",
					"NotEnoughHint",
				}
			do
				t.expect({ key, isNonEmptyString(Strings.Shop[key]) }).toEqual({ key, true })
			end
			t.expect(string.format(Strings.Shop.LevelFormat, 3, 10)).toContain("3")
			t.expect(string.format(Strings.Points.Hud, "1,000")).toContain("1,000")
			t.expect(string.format(Strings.Points.Price, "1,000")).toContain("1,000")
			t.expect(isNonEmptyString(Strings.Points.HudLoading)).toBe(true)
		end)

		t.test("상품 ID 가 기존 작품 이름과 무관하다(임시 ID 형식뿐)", function()
			for id in catalog.Items do
				local ok = string.match(id, "^Bio_%a+_T%d+$")
					or string.match(id, "^NonBio_%a+_T%d+$")
					or string.match(id, "^Mech_%a+_T%d+$")
					or string.match(id, "^Mil_%a+_T%d+$")
					or string.match(id, "^Civ_Vehicle_%d+$")
					or string.match(id, "^Mod_%a+$")
					or string.match(id, "^Wpn_%a+_T%d+$")
				t.expect({ id, ok ~= nil }).toEqual({ id, true })
			end
		end)

		t.test(
			"사양의 상품 수: 괴수 6(기본 3 + 구매 3)·군 14(차량 12 + 망원경 + 로켓 발사기)·민간 차량 2·개조 5·무기 4(4단계)",
			function()
				local counts = {}
				for _, item in catalog.Items do
					local key = item.Faction .. "/" .. item.Kind
					counts[key] = (counts[key] or 0) + 1
				end
				t.expect(counts).toEqual({
					["Monster/Monster"] = 14,
					["Military/Vehicle"] = 5,
					["Military/Aircraft"] = 4,
					["Military/Ship"] = 3,
					["Military/Tool"] = 1,
					["Military/Weapon"] = 1, -- D-399 로켓 발사기
					["Civilian/Vehicle"] = 2,
					["Civilian/Mod"] = 5,
					["Civilian/Weapon"] = 4,
				})
			end
		)
	end)

	t.describe("업그레이드 설정이 Names·문자열과 맞는다", function()
		t.test(
			"Config.Shop.Upgrades 가 Names.Upgrade 전부이고 UpgradeOrder 가 같은 집합(중복 없음)",
			function()
				expectSameKeys("Config.Shop.Upgrades", UPGRADES, sortedKeys(Names.Upgrade))
				t.expect(sortedCopyOf(ShopConfig.UpgradeOrder)).toEqual(sortedKeys(Names.Upgrade))
				t.expect(#ShopConfig.UpgradeOrder).toBe(3)
			end
		)

		t.test(
			"각 업그레이드: 최대 레벨·기본 비용은 양의 정수, 성장 배율 ≥ 1, 비용이 레벨마다 늘고 잔액 상한 이하",
			function()
				for id, def in UPGRADES do
					t.expect({ id, isPositiveInteger(def.MaxLevel) }).toEqual({ id, true })
					t.expect({ id, isPositiveInteger(def.BaseCost) }).toEqual({ id, true })
					t.expect({ id, type(def.CostGrowth) == "number" and def.CostGrowth >= 1 }).toEqual({ id, true })
					local previous = 0
					for level = 0, def.MaxLevel - 1 do
						local cost = Shop.upgradeCost(def, level)
						t.expect({ id, level, cost > previous and cost <= PointsConfig.MaxBalance })
							.toEqual({ id, level, true })
						previous = cost
					end
				end
			end
		)
	end)

	----------------------------------------------------------------------
	-- Data / Points / Net 관계
	----------------------------------------------------------------------

	t.describe("Config.Data 관계", function()
		t.test(
			"LockTimeout > 2 × AutoSaveInterval (잠금 갱신이 한 번 늦어도 정상 서버의 잠금을 빼앗지 않는다)",
			function()
				t.expect(DataConfig.LockTimeout).toBeGreaterThan(2 * DataConfig.AutoSaveInterval)
			end
		)

		t.test("BindToCloseBudget < 30, MaxProfileBytes < MaxValueBytes, MaxConcurrentRequests < 30", function()
			t.expect(DataConfig.BindToCloseBudget).toBeLessThan(30)
			t.expect(DataConfig.MaxProfileBytes).toBeLessThan(DataConfig.MaxValueBytes)
			t.expect(DataConfig.MaxConcurrentRequests).toBeLessThan(30)
			t.expect(DataConfig.MaxValueBytes).toBe(4194304)
		end)

		t.test("저장소 이름·키 길이가 50자 이하(Studio 접미사·20자리 UserId 포함)", function()
			t.expect(DataConfig.MaxKeyLength).toBe(MAX_KEY)
			t.expect(#(DataConfig.StoreName .. DataConfig.StudioStoreSuffix)).toBeLessThanOrEqual(MAX_KEY)
			t.expect(#DataConfig.StoreName).toBeLessThanOrEqual(MAX_KEY)
			t.expect(#(DataConfig.KeyPrefix .. string.rep("9", USER_ID_DIGITS))).toBeLessThanOrEqual(MAX_KEY)
			t.expect(#DataConfig.ProbeKey).toBeLessThanOrEqual(MAX_KEY)
			t.expect(DataConfig.ProbeKey).never.toBe(DataConfig.KeyPrefix)
			t.expect(string.sub(DataConfig.ProbeKey, 1, #DataConfig.KeyPrefix)).never.toBe(DataConfig.KeyPrefix) -- 플레이어 키와 겹치지 않는다
		end)

		t.test(
			"Kick 문구는 500바이트 이하(한글은 글자당 3바이트)이고 불러오기·저장 실패 코드를 모두 덮는다",
			function()
				t.expect(DataConfig.MaxKickMessageBytes).toBe(500)
				for _, code in { "Locked", "StoreError", "ApiDisabled", "Fatal", "LockLost" } do
					local text = Strings.Data["Kick" .. code]
					t.expect({ code, isNonEmptyString(text) }).toEqual({ code, true })
					t.expect({ code, #text <= DataConfig.MaxKickMessageBytes }).toEqual({ code, true })
				end
				for key, text in Strings.Data do
					t.expect({ key, #text <= DataConfig.MaxKickMessageBytes }).toEqual({ key, true })
				end
			end
		)

		t.test(
			"시간 값의 순서: 재시도 첫 대기 ≤ 상한, 합치기 < 저장 주기, 불러오기 대기 > 잠금 재시도 간격",
			function()
				t.expect(DataConfig.RetryBaseDelay).toBeLessThanOrEqual(DataConfig.RetryMaxDelay)
				t.expect(DataConfig.ThrottleBaseDelay).toBeLessThanOrEqual(DataConfig.ThrottleMaxDelay)
				t.expect(DataConfig.RetryJitter >= 0 and DataConfig.RetryJitter < 1).toBe(true)
				t.expect(DataConfig.PriorityCoalesceDelay).toBeLessThan(DataConfig.AutoSaveInterval)
				t.expect(DataConfig.MinWriteInterval).toBeLessThan(DataConfig.AutoSaveInterval)
				t.expect(DataConfig.SchedulerTick).toBeLessThanOrEqual(DataConfig.MinWriteInterval)
				t.expect(DataConfig.LoadMaxWait).toBeGreaterThan(DataConfig.LockRetryInterval)
				t.expect(DataConfig.BusyPollInterval).toBeLessThan(DataConfig.ReleaseBusyWait)
				t.expect(DataConfig.MaxRecoveredBytes).toBeLessThan(DataConfig.MaxProfileBytes)
				t.expect(DataConfig.MaxRecoveredEntries * DataConfig.MaxRecoveredBytes)
					.toBeLessThan(DataConfig.MaxProfileBytes)
			end
		)
	end)

	t.describe("Config.Points 관계", function()
		t.test(
			"KillReward·DamageRate 가 Data/Factions 의 모든 진영 키를 갖고 값은 0 이상의 유한한 수",
			function()
				expectSameKeys("KillReward", PointsConfig.KillReward, sortedCopyOf(Factions.List))
				expectSameKeys("DamageRate", PointsConfig.DamageRate, sortedCopyOf(Factions.List))
				for _, map in { PointsConfig.KillReward, PointsConfig.DamageRate } do
					for faction, value in map do
						t.expect({ faction, type(value) == "number" and value >= 0 and value < math.huge })
							.toEqual({ faction, true })
					end
				end
			end
		)

		t.test(
			"사양: 괴수는 처치로, 군대·민간인은 데미지로 번다(D-008: 인간↔인간 배율은 기본 0)",
			function()
				t.expect(PointsConfig.KillReward.Monster).toBeGreaterThan(0)
				t.expect(PointsConfig.DamageRate.Monster).toBe(0)
				for _, faction in { MILITARY, CIVILIAN } do
					t.expect(PointsConfig.DamageRate[faction]).toBeGreaterThan(0)
					t.expect(PointsConfig.KillReward[faction]).toBe(0)
				end
				t.expect(PointsConfig.NonEnemyMultiplier).toBe(0)
			end
		)

		t.test(
			"잔액 상한은 양의 정수, 한 번의 적립 상한은 양수이며 잔액 상한 이하의 보상만 나온다",
			function()
				t.expect(isPositiveInteger(PointsConfig.MaxBalance)).toBe(true)
				t.expect(PointsConfig.MaxDamagePerAward).toBeGreaterThan(0)
				local biggest = PointsConfig.MaxDamagePerAward
					* math.max(PointsConfig.DamageRate.Military, PointsConfig.DamageRate.Civilian)
				t.expect(biggest).toBeLessThanOrEqual(PointsConfig.MaxBalance)
				t.expect(PointsConfig.KillReward.Monster).toBeLessThanOrEqual(PointsConfig.MaxBalance)
			end
		)
	end)

	t.describe("Net · Ui 와 새 리모트·화면 배치", function()
		t.test(
			"Net.RateLimitOverrides 가 새 리모트 이름(Shop.Purchase / Shop.Upgrade / Data.GetProfile)과 일치한다",
			function()
				for _, name in { Names.Remote.ShopPurchase, Names.Remote.ShopUpgrade, Names.Remote.DataGetProfile } do
					local limit = NetConfig.RateLimitOverrides[name]
					t.expect({ name, type(limit) }).toEqual({ name, "table" })
					t.expect({ name, isPositiveInteger(limit.PerSecond) and isPositiveInteger(limit.Burst) })
						.toEqual({ name, true })
					t.expect({ name, limit.Burst >= limit.PerSecond }).toEqual({ name, true })
				end
				-- 모든 override 키는 존재하는 리모트 이름이다
				local remotes = {}
				for _, name in Names.Remote do
					remotes[name] = true
				end
				for name in NetConfig.RateLimitOverrides do
					t.expect({ name, remotes[name] }).toEqual({ name, true })
				end
				t.expect({
					Names.Remote.ShopPurchase,
					Names.Remote.ShopUpgrade,
					Names.Remote.DataGetProfile,
					Names.Remote.DataProfileChanged,
				}).toEqual({
					"Shop.Purchase",
					"Shop.Upgrade",
					"Data.GetProfile",
					"Data.ProfileChanged",
				})
			end
		)

		t.test(
			"상점 UI: 터치 버튼 크기(구매 버튼 150×64 이상, 행 100px 이상, 열기 버튼 Hud.MinButtonPx 이상)와 HUD 세로 위치",
			function()
				local shopUi = UiConfig.Shop
				t.expect(shopUi.BuyButtonSize[1]).toBeGreaterThanOrEqual(150)
				t.expect(shopUi.BuyButtonSize[2]).toBeGreaterThanOrEqual(64)
				t.expect(shopUi.RowHeight).toBeGreaterThanOrEqual(100)
				t.expect(shopUi.OpenButtonSize[2]).toBeGreaterThanOrEqual(HudConfig.MinButtonPx)
				t.expect(UiConfig.PointsHud.AnchorY > 0 and UiConfig.PointsHud.AnchorY <= 1).toBe(true)
				t.expect(shopUi.DisplayOrder).toBeGreaterThan(UiConfig.PointsHud.DisplayOrder)
				t.expect(shopUi.DisplayOrder).toBeLessThan(UiConfig.FactionSelect.DisplayOrder) -- 진영 선택(모달) 뒤: 열기 버튼이 막을 뚫고 눌리지 않는다
				t.expect(shopUi.ProfileRetrySeconds)
					.toBeGreaterThan(1 / NetConfig.RateLimitOverrides["Data.GetProfile"].PerSecond)
			end
		)
	end)

	----------------------------------------------------------------------
	-- 순수 모듈끼리 따로 가진 같은 문자열(require 금지라서 복사해 둔 값)의 일치
	----------------------------------------------------------------------

	t.describe("순수 모듈이 따로 둔 상수가 Names·Data 와 일치한다", function()
		t.test("Points 의 인간 그룹 문자열 == FactionRules.Group.Human (Data/Factions 의 Group)", function()
			t.expect(FactionRules.Group.Human).toBe("Human")
			local on = TableUtil.deepCopy(PointsConfig)
			on.NonEnemyMultiplier = 1
			t.expect(Points.multiplier(on, Factions, MILITARY, CIVILIAN, false)).toBe(1)
			t.expect(Points.multiplier(on, Factions, MONSTER, MONSTER, false)).toBe(0)
			for faction, info in Factions.Info do
				t.expect({ faction, info.Group == FactionRules.Group.Human })
					.toEqual({ faction, faction ~= Names.Faction.Monster })
			end
		end)

		t.test(
			"ShopUiState 의 괴수 진영·괴수 Kind 문자열 == Names.Faction.Monster · Catalog.Kinds",
			function()
				t.expect(Names.Faction.Monster).toBe(MONSTER)
				t.expect(table.find(Catalog.Kinds, "Monster")).never.toBeNil()
				local model = ShopUiState.compute({
					Catalog = catalog,
					Shop = ShopConfig,
					Strings = Strings,
					Profile = { Seq = 1, Points = 0, Unlocked = {}, MonsterUpgrades = {} },
					MyFaction = Names.Faction.Monster,
				})
				t.expect(model.ShowUpgrades).toBe(true)
				t.expect(#model.UpgradeGroups).toBe(#Catalog.listMonsters(catalog))
				for _, item in catalog.Items do
					t.expect({ item.Id, item.Kind == "Monster" })
						.toEqual({ item.Id, item.Faction == Names.Faction.Monster })
				end
			end
		)
	end)

	----------------------------------------------------------------------
	-- 화면의 행 상태 == 서버 판정 (두 모듈을 같은 입력으로 함께 불러 비교)
	----------------------------------------------------------------------

	-- ProfileSchema.spendPoints 와 같은 계약의 가짜 Schema(차감 + PointsSpent)
	local Schema = {
		spendPoints = function(profile, amount)
			if not isPositiveInteger(amount) or type(profile.Points) ~= "number" or profile.Points < amount then
				return false
			end
			profile.Points -= amount
			profile.Stats.PointsSpent += amount
			return true
		end,
	}

	local function newProfile(points, unlocked, upgrades)
		return {
			Version = 1,
			Points = points,
			Unlocked = TableUtil.deepCopy(unlocked or {}),
			MonsterUpgrades = TableUtil.deepCopy(upgrades or {}),

			Stats = { Sessions = 1, FirstJoinAt = 0, LastSeenAt = 0, PointsEarned = 0, PointsSpent = 0 },
			Recovered = {},
		}
	end

	-- 서버가 쓰는 모양(ClientView)으로: 화면은 이 값만 본다
	local function viewOf(profile)
		return {
			Seq = 1,
			Points = profile.Points,
			Unlocked = TableUtil.deepCopy(profile.Unlocked),
			MonsterUpgrades = TableUtil.deepCopy(profile.MonsterUpgrades),
		}
	end

	local function shopConfig(overrides)
		local copy = TableUtil.deepCopy(ShopConfig)
		for key, value in overrides or {} do
			copy[key] = value
		end
		return copy
	end

	-- 잔액 후보: 0, 큰 값, 모든 가격·업그레이드 비용의 바로 아래·딱 맞는 값(경계)
	local function pointCandidates()
		local seen = { [0] = true, [1e9] = true }
		for _, price in PRICES do
			seen[price] = true
			seen[price - 1] = true
		end
		for _, def in UPGRADES do
			for level = 0, def.MaxLevel - 1 do
				local cost = Shop.upgradeCost(def, level)
				seen[cost] = true
				seen[cost - 1] = true
			end
		end
		return sortedKeys(seen)
	end

	local POINTS = pointCandidates()
	local FACTIONS = { MONSTER, MILITARY, CIVILIAN, false } -- false = 진영 미선택(nil)
	local ITEM_STATE_TO_CODES = {
		Owned = { AlreadyOwned = true, WrongFaction = true }, -- 해금한 타 진영 상품: 서버는 진영 검사가 먼저
		Locked = { WrongFaction = true, NotFound = true },
		Short = { NotEnough = true },
		Available = { Ok = true },
	}
	local CODE_TO_ITEM_STATES = {
		Ok = { Available = true },
		NotEnough = { Short = true },
		AlreadyOwned = { Owned = true },
		WrongFaction = { Locked = true, Owned = true },
		NotFound = { Locked = true },
	}

	t.describe("화면의 상품 행 상태와 서버 구매 판정이 일치한다", function()
		t.test(
			"모든 상품 × 진영(미선택 포함) × 타 진영 토글 × 잔액 경계 × 해금 여부",
			function()
				local checked = 0
				for _, crossToggle in { false, true } do
					local cfg = shopConfig({ AllowCrossFactionPurchase = crossToggle })
					local env = { Catalog = catalog, Shop = cfg, Schema = Schema }
					for _, faction in FACTIONS do
						local myFaction = faction or nil
						for _, points in POINTS do
							for _, unlockedSet in
								{ {}, { Mil_Tank_T1 = true, NonBio_Land_T1 = true, Civ_Vehicle_1 = true } }
							do
								local profile = newProfile(points, unlockedSet)
								local view = viewOf(profile)
								for id, item in catalog.Items do
									local state = ShopUiState.itemRowState(cfg, item, view, myFaction)
									local trial = TableUtil.deepCopy(profile)
									local _, code = Shop.purchase(env, trial, myFaction, id)
									local label = string.format(
										"%s 진영=%s 토글=%s 포인트=%d",
										id,
										tostring(myFaction),
										tostring(crossToggle),
										points
									)
									if ITEM_STATE_TO_CODES[state] == nil or not ITEM_STATE_TO_CODES[state][code] then
										error(
											string.format("%s: 화면 %s ↔ 서버 %s 불일치", label, state, code),
											0
										)
									end
									if CODE_TO_ITEM_STATES[code] == nil or not CODE_TO_ITEM_STATES[code][state] then
										error(
											string.format("%s: 서버 %s ↔ 화면 %s 불일치", label, code, state),
											0
										)
									end
									-- 화면에서 버튼이 켜진다 == 서버가 받아 준다
									if (state == "Available") ~= (code == "Ok") then
										error(label .. ": 버튼 활성과 서버 성공이 다르다", 0)
									end
									checked += 1
								end
							end
						end
					end
				end
				t.expect(checked).toBeGreaterThan(5000)
			end
		)

		t.test(
			"가격 설정이 망가진 상품(없음·0·NaN)은 화면 Locked ↔ 서버 NotFound(팔지 않음)",
			function()
				for _, bad in { 0, -1, 0 / 0, "100" } do
					local cfg = shopConfig({ Prices = { Mil_Tank_T1 = bad } })
					local env = { Catalog = catalog, Shop = cfg, Schema = Schema }
					local profile = newProfile(1e9)
					local state = ShopUiState.itemRowState(cfg, catalog.Items.Mil_Tank_T1, viewOf(profile), MILITARY)
					local _, code = Shop.purchase(env, profile, MILITARY, "Mil_Tank_T1")
					t.expect({ tostring(bad), state, code }).toEqual({ tostring(bad), "Locked", "NotFound" })
				end
			end
		)

		t.test("화면의 compute 행도 같은 상태를 쓴다(진영별 행 목록 × 서버 판정)", function()
			for _, faction in { MONSTER, MILITARY, CIVILIAN } do
				for _, points in { 0, 1500, 1e9 } do
					local cfg = shopConfig({ ShowOtherFactionRows = true })
					local env = { Catalog = catalog, Shop = cfg, Schema = Schema }
					local profile = newProfile(points, { Mil_Fighter_T1 = true })
					local model = ShopUiState.compute({
						Catalog = catalog,
						Shop = cfg,
						Strings = Strings,
						Profile = viewOf(profile),
						MyFaction = faction,
					})
					t.expect(#model.Items).toBe(39)
					for _, row in model.Items do
						local _, code = Shop.purchase(env, TableUtil.deepCopy(profile), faction, row.ItemId)
						t.expect({ row.ItemId, row.ButtonEnabled }).toEqual({ row.ItemId, code == "Ok" })
					end
				end
			end
		end)
	end)

	t.describe("화면의 업그레이드 행 상태와 서버 업그레이드 판정이 일치한다", function()
		-- 저장된 레벨 후보: 0, 1, 최대-1, 최대, 최대 초과
		local function levelFor(def, variant)
			return ({ 0, 1, def.MaxLevel - 1, def.MaxLevel, def.MaxLevel + 50 })[variant]
		end

		t.test(
			"모든 괴수 × 업그레이드 × 진영 × 토글 × 레벨 × 잔액 경계 × 괴수 해금 여부",
			function()
				local checked = 0
				local nonBio = { NonBio_Land_T1 = true, NonBio_Sea_T1 = true, NonBio_Air_T1 = true }
				for _, crossToggle in { false, true } do
					local cfg = shopConfig({ AllowCrossFactionPurchase = crossToggle })
					local env = { Catalog = catalog, Shop = cfg, Schema = Schema }
					for _, faction in FACTIONS do
						local myFaction = faction or nil
						for variant = 1, 5 do
							local upgrades = {}
							for _, monster in Catalog.listMonsters(catalog) do
								upgrades[monster.Id] = {}
								for upgradeId, def in UPGRADES do
									upgrades[monster.Id][upgradeId] = levelFor(def, variant)
								end
							end
							for _, points in POINTS do
								for _, unlockedSet in { {}, nonBio } do
									local profile = newProfile(points, unlockedSet, upgrades)
									local model = ShopUiState.compute({
										Catalog = catalog,
										Shop = cfg,
										Strings = Strings,
										Profile = viewOf(profile),
										MyFaction = myFaction,
									})
									for _, monster in Catalog.listMonsters(catalog) do
										local group = nil
										for _, candidate in model.UpgradeGroups do
											if candidate.MonsterId == monster.Id then
												group = candidate
											end
										end
										for upgradeId in UPGRADES do
											local _, code = Shop.upgrade(
												env,
												TableUtil.deepCopy(profile),
												myFaction,
												monster.Id,
												upgradeId
											)
											local label = string.format(
												"%s/%s 진영=%s 토글=%s 레벨형=%d 포인트=%d",
												monster.Id,
												upgradeId,
												tostring(myFaction),
												tostring(crossToggle),
												variant,
												points
											)
											if group == nil then
												-- 행이 없다 == 서버가 진영으로 거절한다
												if code ~= "WrongFaction" then
													error(label .. ": 행이 없는데 서버 코드가 " .. code, 0)
												end
											else
												local row = nil
												for _, candidate in group.Rows do
													if candidate.UpgradeId == upgradeId then
														row = candidate
													end
												end
												local expectedCode = ({
													Locked = "NotUnlocked",
													Maxed = "MaxLevel",
													Short = "NotEnough",
													Available = "Ok",
												})[row.State]
												if expectedCode ~= code then
													error(
														string.format(
															"%s: 화면 %s ↔ 서버 %s 불일치",
															label,
															row.State,
															code
														),
														0
													)
												end
												if row.ButtonEnabled ~= (code == "Ok") then
													error(label .. ": 버튼 활성과 서버 성공이 다르다", 0)
												end
											end
											checked += 1
										end
									end
								end
							end
						end
					end
				end
				t.expect(checked).toBeGreaterThan(5000)
			end
		)
	end)

	----------------------------------------------------------------------
	-- 실제 ProfileSchema 와 함께(logic-data 패키지가 만든 모듈)
	----------------------------------------------------------------------

	t.describe("실제 ProfileSchema 와 함께 구매·업그레이드가 동작한다", function()
		t.test("Schema.spendPoints 로 차감되고 결과 프로필은 직렬화 가능하다", function()
			local RealSchema = t.load("shared/Logic/ProfileSchema")
			local env = { Catalog = catalog, Shop = shopConfig(), Schema = RealSchema }
			local profile = RealSchema.new(0)
			RealSchema.creditPoints(profile, 100000, PointsConfig.MaxBalance)
			local before = profile.Points
			local changed, code = Shop.purchase(env, profile, MONSTER, "NonBio_Land_T1")
			t.expect({ changed, code }).toEqual({ true, "Ok" })
			t.expect(profile.Points).toBe(before - PRICES.NonBio_Land_T1)
			t.expect(profile.Unlocked.NonBio_Land_T1).toBe(true)
			t.expect(profile.Stats.PointsSpent).toBe(PRICES.NonBio_Land_T1)
			changed, code = Shop.upgrade(env, profile, MONSTER, "NonBio_Land_T1", "Regen")
			t.expect({ changed, code }).toEqual({ true, "Ok" })
			t.expect(Shop.getUpgradeLevel(env, profile, "NonBio_Land_T1", "Regen")).toBe(1)
			t.expect((RealSchema.isSerializable(profile))).toBe(true)
			-- 구매·업그레이드가 만든 프로필은 sanitize 를 거쳐도 그대로다(저장 → 불러오기에서 값이 바뀌지 않는다)
			local sanitized = RealSchema.sanitize(TableUtil.deepCopy(profile), {
				Now = 0,
				MaxBalance = PointsConfig.MaxBalance,
				MaxRecoveredEntries = DataConfig.MaxRecoveredEntries,
				MaxRecoveredBytes = DataConfig.MaxRecoveredBytes,
			})
			t.expect(sanitized.Unlocked).toEqual(profile.Unlocked)
			t.expect(sanitized.MonsterUpgrades).toEqual(profile.MonsterUpgrades)
			t.expect(sanitized.Points).toBe(profile.Points)
		end)
	end)
end
