--!nonstrict
-- Catalog(상품 카탈로그 검증·색인) 스펙. 계약: docs/stages/stage-2a.md §3.1
--   사양: "기본 해금: 생물형 육지·바다·항공 Tier1 3종. 비생물형 3종은 포인트로 구매한다." (괴수 섹션)
--         "포인트 해금(영구): 전차, 전투기, 헬리콥터, 미사일 발사기, 구축함, 전함, 항공모함." (군대 섹션)
--         "무기, 민간 차량(임시 2종), 개조 부품 … 포인트로 해금한 것은 언제든 다시 꺼내 쓸 수 있다." (민간인 섹션)
--         "데이터 레지스트리에 Tier 필드를 둬서 상위 괴수를 데이터만 추가해 늘릴 수 있게 한다." (괴수 섹션)
-- 앞부분은 실제 Data/Unlocks 섹션이 사양을 담고 있는지, 뒷부분은 build 의 검증 규칙과 조회 함수를 가짜 데이터로 검사한다.
return function(t)
	local Catalog = t.load("shared/Logic/Catalog")
	local TableUtil = t.load("shared/Util/TableUtil")
	local Factions = t.load("shared/Data/Factions")
	local ShopConfig = t.load("shared/Config/Shop")
	local MonstersData = t.load("shared/Data/Unlocks/Monsters")
	local MilitaryData = t.load("shared/Data/Unlocks/Military")
	local CivilianData = t.load("shared/Data/Unlocks/Civilian")

	local NAN = 0 / 0

	-- Data/Unlocks 의 실제 섹션(깊은 복사: 시험이 원본 테이블을 바꾸지 않게). 섹션 이름은 파일 이름과 같다.
	local function realSections()
		return {
			Monsters = TableUtil.deepCopy(MonstersData),
			Military = TableUtil.deepCopy(MilitaryData),
			Civilian = TableUtil.deepCopy(CivilianData),
		}
	end

	local function realPrices()
		return TableUtil.deepCopy(ShopConfig.Prices)
	end

	-- 실제 데이터로 만든 카탈로그(성공해야 한다)
	local function buildReal()
		local built, reason = Catalog.build(realSections(), Factions, realPrices())
		if built == nil then
			error("실제 Data/Unlocks 로 카탈로그를 만들 수 없다: " .. tostring(reason), 0)
		end
		return built
	end

	-- 올바른 민간인 개조 상품 정의(새 테이블). 검증 시험에서 한 필드만 망가뜨려 쓴다.
	local function validDef()
		return {
			Kind = "Mod",
			Faction = "Civilian",
			DefaultUnlocked = false,
			PriceKey = "Mod_Health",
			StringKey = "Mod_Health",
			Sort = 999,
		}
	end

	-- 검증이 실패해야 하는 입력: (nil, 이유) 이고, 이유에 상품 ID(있으면)와 핵심 단어(있으면)가 들어 있어야 한다.
	local function expectFails(label, sections, registry, prices, idText, keyword)
		local built, reason = Catalog.build(sections, registry, prices)
		if built ~= nil then
			error(label .. ": 실패해야 하는데 카탈로그가 만들어졌다", 0)
		end
		if type(reason) ~= "string" or reason == "" then
			error(label .. ": 실패 이유(한국어 문자열)가 없다: " .. tostring(reason), 0)
		end
		if idText ~= nil and string.find(reason, idText, 1, true) == nil then
			error(string.format("%s: 이유에 상품 ID '%s' 가 없다: %s", label, idText, reason), 0)
		end
		if keyword ~= nil and string.find(reason, keyword, 1, true) == nil then
			error(string.format("%s: 이유에 '%s' 가 없다: %s", label, keyword, reason), 0)
		end
	end

	-- 실제 섹션에 상품 하나(id → def)를 덧붙이거나 고쳐서 검증을 시험한다
	local function expectItemFails(label, id, mutateDef, keyword, extraPrices)
		local sections = realSections()
		local def = validDef()
		mutateDef(def)
		sections.Civilian[id] = def
		local prices = realPrices()
		for key, value in extraPrices or {} do
			prices[key] = value
		end
		expectFails(label, sections, Factions, prices, id, keyword)
	end

	local function expectItemBuilds(label, id, mutateDef, extraPrices)
		local sections = realSections()
		local def = validDef()
		mutateDef(def)
		sections.Civilian[id] = def
		local prices = realPrices()
		for key, value in extraPrices or {} do
			prices[key] = value
		end
		local built, reason = Catalog.build(sections, Factions, prices)
		if built == nil then
			error(label .. ": 만들어져야 하는데 실패했다: " .. tostring(reason), 0)
		end
		return built
	end

	-- 올바른 괴수 상품으로 만든다(괴수 전용 필드 시험용)
	local function prepareMonster(def)
		def.Kind = "Monster"
		def.Faction = "Monster"
		def.Family = "Bio"
		def.Habitat = "Land"
		def.Tier = 1
	end

	-- 필드 하나에 잘못된 값들(과 "없음")을 넣으면 모두 그 필드 이름을 대며 거부해야 한다
	local function expectFieldRejects(field, badValues, prepare)
		local id = "Bad_" .. field
		local function make(value)
			return function(def)
				if prepare ~= nil then
					prepare(def)
				end
				def[field] = value
			end
		end
		for _, value in badValues do
			expectItemFails(field .. "=" .. tostring(value), id, make(value), field)
		end
		expectItemFails(field .. " 없음", id, make(nil), field)
	end

	local function idsOf(items)
		local ids = {}
		for _, item in items do
			table.insert(ids, item.Id)
		end
		return ids
	end

	----------------------------------------------------------------------
	-- 실제 데이터가 사양을 담고 있는가
	----------------------------------------------------------------------

	t.describe("실제 Data/Unlocks 가 사양을 담는다", function()
		t.test("실제 섹션 3개와 Config.Shop.Prices로 상품 30종의 카탈로그를 만든다", function()
			local catalog = buildReal()
			t.expect(#catalog.Order).toBe(30)
			t.expect(TableUtil.count(catalog.Items)).toBe(30)
		end)

		t.test("기본 해금은 Bio_*_T1 3종뿐", function()
			local catalog = buildReal()
			t.expect(Catalog.defaultUnlocked(catalog)).toEqual({
				Bio_Land_T1 = true,
				Bio_Sea_T1 = true,
				Bio_Air_T1 = true,
			})
			for id, item in catalog.Items do
				t.expect(item.DefaultUnlocked).toBe(string.sub(id, 1, 4) == "Bio_")
			end
		end)

		t.test(
			"NonBio_*_T1 3종은 구매 전에는 해금 아님(기본 해금이 아니고 가격 키가 있다)",
			function()
				local catalog = buildReal()
				for _, id in { "NonBio_Land_T1", "NonBio_Sea_T1", "NonBio_Air_T1" } do
					local item = catalog.Items[id]
					t.expect(item).never.toBeNil()
					t.expect(item.Kind).toBe("Monster")
					t.expect(item.DefaultUnlocked).toBe(false)
					t.expect(type(item.PriceKey)).toBe("string")
					t.expect(ShopConfig.Prices[item.PriceKey]).toBeGreaterThan(0)
				end
			end
		)

		t.test("괴수 6종 = 생물형/비생물형 × 육지/바다/항공, 지금은 Tier1 6종뿐", function()
			local catalog = buildReal()
			local monsters = Catalog.listMonsters(catalog)
			t.expect(#monsters).toBe(6)
			local seen = {}
			for _, monster in monsters do
				t.expect(monster.Tier).toBe(1)
				local key = monster.Family .. "/" .. monster.Habitat
				t.expect(seen[key]).toBeNil() -- 같은 조합이 둘 있으면 안 된다
				seen[key] = true
				-- 괴수 상품은 괴수 진영의 상품이다
				t.expect(monster.Faction).toBe("Monster")
			end
			for _, family in { "Bio", "NonBio" } do
				for _, habitat in { "Land", "Sea", "Air" } do
					t.expect(seen[family .. "/" .. habitat]).toBe(true)
				end
			end
		end)

		t.test("군 상품 목록에 망원경과 차량 12종이 설정 순서로 표시된다", function()
			local catalog = buildReal()
			t.expect(idsOf(Catalog.listForFaction(catalog, "Military"))).toEqual({
				"Mil_Binoculars_T1",
				"Mil_Tank_T1",
				"Mil_Fighter_T1",
				"Mil_Heli_T1",
				"Mil_MissileLauncher_T1",
				"Mil_Destroyer_T1",
				"Mil_Battleship_T1",
				"Mil_Carrier_T1",
				"Mil_Apc_T1",
				"Mil_Artillery_T1",
				"Mil_RadarTruck_T1",
				"Mil_PatrolPlane_T1",
				"Mil_Bomber_T1",
			})
			-- 전부 포인트 해금 상품이다(기본 지급은 소총·무전기뿐이고 상품이 아니다)
			for _, item in Catalog.listForFaction(catalog, "Military") do
				t.expect(item.DefaultUnlocked).toBe(false)
			end
		end)

		t.test("군 상품을 장비, 지상 차량, 항공기, 함선으로 분류한다", function()
			local catalog = buildReal()
			local expected = {
				Mil_Tank_T1 = "Vehicle",
				Mil_Fighter_T1 = "Aircraft",
				Mil_Heli_T1 = "Aircraft",
				Mil_MissileLauncher_T1 = "Vehicle",
				Mil_Destroyer_T1 = "Ship",
				Mil_Battleship_T1 = "Ship",
				Mil_Carrier_T1 = "Ship",
				Mil_Binoculars_T1 = "Tool",
				Mil_Apc_T1 = "Vehicle",
				Mil_Artillery_T1 = "Vehicle",
				Mil_RadarTruck_T1 = "Vehicle",
				Mil_PatrolPlane_T1 = "Aircraft",
				Mil_Bomber_T1 = "Aircraft",
			}
			for id, kind in expected do
				t.expect(catalog.Items[id].Kind).toBe(kind)
			end
		end)

		t.test("민간 차량 2종·개조 5종", function()
			local catalog = buildReal()
			local civilians = Catalog.listForFaction(catalog, "Civilian")
			t.expect(#civilians).toBe(11) -- 차량 2 + 개조 5 + 4단계 무기 4
			local vehicles, mods = {}, {}
			for _, item in civilians do
				if item.Kind == "Vehicle" then
					table.insert(vehicles, item.Id)
				elseif item.Kind == "Mod" then
					table.insert(mods, item.Id)
				end
				t.expect(item.DefaultUnlocked).toBe(false)
			end
			t.expect(vehicles).toEqual({ "Civ_Vehicle_1", "Civ_Vehicle_2" })
			t.expect(mods).toEqual({ "Mod_Health", "Mod_Speed", "Mod_WeaponMount", "Mod_Reflector", "Mod_Camo" })
		end)

		t.test(
			"ByFaction 은 Data/Factions 의 모든 진영 키를 갖고 상품을 빠짐없이 한 번씩 나눠 담는다",
			function()
				local catalog = buildReal()
				local keys = {}
				for faction in catalog.ByFaction do
					table.insert(keys, faction)
				end
				table.sort(keys)
				local expectedKeys = table.clone(Factions.List)
				table.sort(expectedKeys)
				t.expect(keys).toEqual(expectedKeys)
				local total = 0
				for faction, ids in catalog.ByFaction do
					for _, id in ids do
						t.expect(catalog.Items[id].Faction).toBe(faction)
					end
					total += #ids
				end
				t.expect(total).toBe(#catalog.Order)
			end
		)

		t.test("Order 는 Sort 오름차순이고 모든 상품이 한 번씩 있다", function()
			local catalog = buildReal()
			local seen = {}
			local previous = -math.huge
			for _, id in catalog.Order do
				t.expect(seen[id]).toBeNil()
				seen[id] = true
				t.expect(catalog.Items[id].Sort).toBeGreaterThanOrEqual(previous)
				previous = catalog.Items[id].Sort
			end
			t.expect(TableUtil.count(seen)).toBe(TableUtil.count(catalog.Items))
		end)

		t.test("각 상품 항목은 입력 정의의 복사본이고 Id 가 채워진다", function()
			local catalog = buildReal()
			for id, item in catalog.Items do
				t.expect(item.Id).toBe(id)
				local source = MonstersData[id] or MilitaryData[id] or CivilianData[id]
				t.expect(source).never.toBeNil()
				local withoutId = TableUtil.deepCopy(item)
				withoutId.Id = nil
				t.expect(withoutId).toEqual(source)
				t.expect(rawequal(item, source)).toBe(false)
			end
		end)
	end)

	----------------------------------------------------------------------
	-- build 검증(오류 경로)
	----------------------------------------------------------------------

	t.describe("Catalog.build — ID 형식과 중복", function()
		t.test("영문자로 시작하고 영문·숫자·_ 만, 40자 이하의 ID 는 받는다", function()
			for _, id in { "A", "a1_b2", "Weapon_Pistol_1", string.rep("A", Catalog.MAX_ID_LENGTH), "X_" } do
				expectItemBuilds("ID " .. id, id, function() end)
			end
		end)

		t.test(
			"ID 형식이 틀리면 거부한다(숫자·_ 로 시작, 하이픈·공백·점·한글·빈 문자열·41자)",
			function()
				local invalid = {
					"1abc",
					"_abc",
					"bad-id",
					"bad id",
					"bad.id",
					"한글ID",
					"",
					string.rep("A", Catalog.MAX_ID_LENGTH + 1),
					"Id\n",
				}
				for _, id in invalid do
					local sections = realSections()
					sections.Civilian[id] = validDef()
					expectFails("ID '" .. id .. "'", sections, Factions, realPrices(), nil, "ID")
				end
			end
		)

		t.test("섹션끼리 ID 가 겹치면 거부하고 두 섹션 이름을 알려 준다", function()
			local sections = realSections()
			sections.Civilian.Bio_Land_T1 = validDef()
			expectFails("섹션 간 중복", sections, Factions, realPrices(), "Bio_Land_T1", "Civilian")
			expectFails("섹션 간 중복", sections, Factions, realPrices(), "Bio_Land_T1", "Monsters")
		end)

		t.test(
			"ID 가 문자열이 아니거나 섹션이 테이블이 아니면 오류 없이 거부한다",
			function()
				local numericKey = realSections()
				numericKey.Civilian[1] = validDef()
				expectFails("숫자 키 ID", numericKey, Factions, realPrices(), nil, "문자열")

				local arraySections = { realSections().Monsters }
				expectFails("섹션 이름이 숫자", arraySections, Factions, realPrices(), nil, "문자열")

				local notTable = realSections()
				notTable.Broken = "x"
				expectFails("섹션이 문자열", notTable, Factions, realPrices(), nil, "Broken")
			end
		)
	end)

	t.describe("Catalog.build — 필드 검증", function()
		t.test("Kind 는 Catalog.Kinds 중 하나여야 한다(없음·모르는 값·문자열 아님)", function()
			expectFieldRejects("Kind", { "Spaceship", "monster", "", 5, true })
		end)

		t.test("Kind 7종(Monster Vehicle Aircraft Ship Mod Weapon Tool)을 모두 받는다", function()
			t.expect(Catalog.Kinds).toEqual({ "Monster", "Vehicle", "Aircraft", "Ship", "Mod", "Weapon", "Tool" })
			for _, kind in { "Vehicle", "Aircraft", "Ship", "Mod", "Weapon", "Tool" } do
				expectItemBuilds("Kind=" .. kind, "Ok_" .. kind, function(def)
					def.Kind = kind
				end)
			end
			expectItemBuilds("Kind=Monster", "Ok_Monster", function(def)
				prepareMonster(def)
				def.Tier = 2
			end)
		end)

		t.test("Faction 은 Data/Factions 의 진영이어야 한다", function()
			expectFieldRejects("Faction", { "Aliens", "military", "", 5 })
		end)

		t.test("DefaultUnlocked 는 boolean 이어야 한다", function()
			expectFieldRejects("DefaultUnlocked", { "true", 1, 0 })
		end)

		t.test("StringKey 는 비어 있지 않은 문자열이어야 한다", function()
			expectFieldRejects("StringKey", { "", 5, true })
		end)

		t.test(
			"Sort 는 유한한 숫자여야 한다(NaN·무한대·문자열·없음 거부, 음수·소수 허용)",
			function()
				expectFieldRejects("Sort", { NAN, math.huge, -math.huge, "10" })
				for _, value in { -5, 0, 0.5, 1e9 } do
					expectItemBuilds("Sort=" .. tostring(value), "Ok_Sort", function(def)
						def.Sort = value
					end)
				end
			end
		)

		t.test("정의가 테이블이 아니면 오류 없이 거부한다", function()
			for _, value in { "text", 5, true } do
				local sections = realSections()
				sections.Civilian.Bad_Def = value
				expectFails("정의=" .. tostring(value), sections, Factions, realPrices(), "Bad_Def", "테이블")
			end
		end)
	end)

	t.describe("Catalog.build — 기본 해금과 가격", function()
		t.test(
			"기본 해금(DefaultUnlocked == true) 상품에 PriceKey 가 있으면 거부한다(기본 해금은 가격이 없다)",
			function()
				expectItemFails("기본 해금 + PriceKey", "Free_Priced", function(def)
					def.DefaultUnlocked = true
				end, "PriceKey")
			end
		)

		t.test("기본 해금 상품은 PriceKey 없이 받는다", function()
			expectItemBuilds("기본 해금", "Free_Item", function(def)
				def.DefaultUnlocked = true
				def.PriceKey = nil
			end)
		end)

		t.test(
			"기본 해금이 아닌 상품은 PriceKey 가 있어야 한다(안 팔리는 비기본 상품 금지)",
			function()
				expectItemFails("PriceKey 없음", "No_Price_Key", function(def)
					def.PriceKey = nil
				end, "PriceKey")
				for _, value in { "", 5, true } do
					expectItemFails("PriceKey=" .. tostring(value), "Bad_Price_Key", function(def)
						def.PriceKey = value
					end, "PriceKey")
				end
			end
		)

		t.test("PriceKey 가 prices 에 없으면 거부한다", function()
			expectItemFails("가격표에 없음", "Unlisted", function(def)
				def.PriceKey = "Nowhere"
			end, "Nowhere")
		end)

		t.test("가격은 양의 정수여야 한다(0·음수·소수·NaN·무한대·문자열 거부)", function()
			for _, value in { 0, -1, 1.5, 0.5, NAN, math.huge, "100", true } do
				expectItemFails("가격=" .. tostring(value), "Bad_Price", function(def)
					def.PriceKey = "Bad_Price"
				end, "Bad_Price", { Bad_Price = value })
			end
			-- 경계: 1 은 양의 정수다
			expectItemBuilds("가격 1", "One_Point", function(def)
				def.PriceKey = "One_Point"
			end, { One_Point = 1 })
		end)

		t.test("가격이 없는 기본 해금 상품은 가격표에 키가 없어도 된다", function()
			local sections = realSections()
			-- 기본 해금 3종은 원래 가격표에도 없다
			local prices = table.clone(ShopConfig.Prices)
			t.expect(prices.Bio_Land_T1).toBeNil()
			local built = Catalog.build(sections, Factions, prices)
			t.expect(built).never.toBeNil()
		end)
	end)

	t.describe("Catalog.build — 괴수 전용 필드", function()
		t.test(
			"괴수는 Family(Bio/NonBio)·Habitat(Land/Sea/Air)·Tier(양의 정수)가 있어야 한다",
			function()
				expectItemBuilds("올바른 괴수", "Good_Monster", prepareMonster)
				expectFieldRejects("Family", { "bio", "Other", "", 5 }, prepareMonster)
				expectFieldRejects("Habitat", { "land", "Space", "", 5 }, prepareMonster)
			end
		)

		t.test(
			"Tier 는 양의 정수여야 한다(0·음수·소수·NaN·문자열·없음 거부, 2 이상은 허용)",
			function()
				expectFieldRejects("Tier", { 0, -1, 1.5, NAN, math.huge, "1" }, prepareMonster)
				expectItemBuilds("Tier 2", "Good_Tier_2", function(def)
					prepareMonster(def)
					def.Tier = 2
				end)
			end
		)

		t.test("괴수가 아닌 상품의 Family/Habitat/Tier 는 검사하지 않는다(그대로 둔다)", function()
			local catalog = expectItemBuilds("비괴수 + 괴수 필드", "Odd_Mod", function(def)
				def.Family = "Whatever"
				def.Habitat = 5
				def.Tier = "x"
			end)
			t.expect(catalog.Items.Odd_Mod.Family).toBe("Whatever")
		end)

		t.test(
			"상위 괴수(Tier 2)는 데이터만 추가해서 늘릴 수 있다 — 코드 변경 없이 괴수 목록이 늘어난다",
			function()
				local sections = realSections()
				sections.Monsters.Bio_Land_T2 = {
					Kind = "Monster",
					Faction = "Monster",
					DefaultUnlocked = false,
					PriceKey = "Bio_Land_T2",
					StringKey = "Bio_Land_T2",
					Sort = 15,
					Family = "Bio",
					Habitat = "Land",
					Tier = 2,
				}
				local prices = realPrices()
				prices.Bio_Land_T2 = 9000
				local catalog = Catalog.build(sections, Factions, prices)
				t.expect(catalog).never.toBeNil()
				local monsters = Catalog.listMonsters(catalog)
				t.expect(#monsters).toBe(7)
				-- Sort 15 라서 Bio_Land_T1(10)과 Bio_Sea_T1(20) 사이에 들어간다
				t.expect(monsters[2].Id).toBe("Bio_Land_T2")
			end
		)
	end)

	t.describe("Catalog.build — 알 수 없는 필드와 입력 보호", function()
		t.test(
			"알 수 없는 필드는 거부하지 않고 그대로 둔다(6~8·10단계가 Size 같은 필드를 덧붙인다)",
			function()
				local sections = realSections()
				sections.Military.Mil_Fighter_T1.Size = "Oversized"
				sections.Military.Mil_Fighter_T1.Extra = { Deep = { Value = 7 } }
				local catalog = Catalog.build(sections, Factions, realPrices())
				t.expect(catalog).never.toBeNil()
				t.expect(catalog.Items.Mil_Fighter_T1.Size).toBe("Oversized")
				t.expect(catalog.Items.Mil_Fighter_T1.Extra.Deep.Value).toBe(7)
				-- 중첩 테이블도 복사본이다(섹션 데이터와 같은 테이블을 가리키지 않는다)
				t.expect(rawequal(catalog.Items.Mil_Fighter_T1.Extra, sections.Military.Mil_Fighter_T1.Extra))
					.toBe(false)
				sections.Military.Mil_Fighter_T1.Extra.Deep.Value = 99
				t.expect(catalog.Items.Mil_Fighter_T1.Extra.Deep.Value).toBe(7)
			end
		)

		t.test("얼린 입력으로도 만들어지고 입력을 바꾸지 않는다", function()
			local sections = TableUtil.deepFreeze(realSections())
			local registry = TableUtil.deepFreeze(TableUtil.deepCopy(Factions))
			local prices = TableUtil.deepFreeze(realPrices())
			local frozenCopy = TableUtil.deepCopy(sections)
			local built, reason = Catalog.build(sections, registry, prices)
			t.expect(reason).toBeNil()
			t.expect(built).never.toBeNil()
			t.expect(sections).toEqual(frozenCopy)
			t.expect(built).toEqual(buildReal())
		end)

		t.test(
			"결과를 얼려도(UnlockCatalog) 섹션 데이터는 얼지 않고 조회 함수가 그대로 동작한다",
			function()
				local sections = realSections()
				local built = Catalog.build(sections, Factions, realPrices())
				TableUtil.deepFreeze(built)
				t.expect(table.isfrozen(sections.Monsters.Bio_Land_T1)).toBe(false)
				t.expect(Catalog.get(built, "Bio_Land_T1").Id).toBe("Bio_Land_T1")
				t.expect(#Catalog.listForFaction(built, "Military")).toBe(13)
				t.expect(#Catalog.listMonsters(built)).toBe(6)
			end
		)

		t.test(
			"같은 입력은 같은 결과(결정적) — 섹션을 어떻게 나눠도 Order 와 ByFaction 이 같다",
			function()
				local split = Catalog.build(realSections(), Factions, realPrices())
				local merged = {}
				for _, section in realSections() do
					for id, def in section do
						merged[id] = def
					end
				end
				local together = Catalog.build({ All = merged }, Factions, realPrices())
				t.expect(together.Order).toEqual(split.Order)
				t.expect(together.ByFaction).toEqual(split.ByFaction)
				t.expect(buildReal()).toEqual(buildReal())
			end
		)

		t.test(
			"입력이 테이블이 아니거나 모양이 틀려도 오류를 던지지 않고 (nil, 이유)",
			function()
				expectFails("sections nil", nil, Factions, realPrices(), nil, "섹션")
				expectFails("sections 문자열", "x", Factions, realPrices(), nil, "섹션")
				expectFails("registry nil", realSections(), nil, realPrices(), nil, "List")
				expectFails("registry 에 List 없음", realSections(), {}, realPrices(), nil, "List")
				expectFails("registry.List 가 문자열", realSections(), { List = "x" }, realPrices(), nil, "List")
				expectFails("prices nil", realSections(), Factions, nil, nil, "가격표")
				expectFails("prices 문자열", realSections(), Factions, "x", nil, "가격표")
			end
		)

		t.test(
			"상품이 없는 빈 섹션도 올바른 빈 카탈로그가 된다(모든 진영 키는 빈 목록)",
			function()
				local catalog = Catalog.build({}, Factions, {})
				t.expect(catalog).never.toBeNil()
				t.expect(catalog.Items).toEqual({})
				t.expect(catalog.Order).toEqual({})
				t.expect(catalog.ByFaction).toEqual({ Monster = {}, Military = {}, Civilian = {} })
				t.expect(Catalog.listMonsters(catalog)).toEqual({})
				t.expect(Catalog.defaultUnlocked(catalog)).toEqual({})
			end
		)

		t.test(
			"진영 레지스트리가 바뀌면 그 진영 키가 따라간다(상품이 없는 진영은 빈 목록)",
			function()
				local registry = { List = { "Military", "Civilian", "Extra" } }
				local sections = { Only = { Civ_One = validDef() } }
				sections.Only.Civ_One.PriceKey = "Civ_One"
				local catalog = Catalog.build(sections, registry, { Civ_One = 100 })
				t.expect(catalog).never.toBeNil()
				t.expect(catalog.ByFaction).toEqual({ Military = {}, Civilian = { "Civ_One" }, Extra = {} })
				-- 레지스트리에 없는 진영의 상품은 거부
				local monsters = { Only = { M = validDef() } }
				monsters.Only.M.Faction = "Monster"
				monsters.Only.M.PriceKey = "M"
				expectFails("레지스트리에 없는 진영", monsters, registry, { M = 1 }, "M", "Faction")
			end
		)
	end)

	----------------------------------------------------------------------
	-- Order 정렬
	----------------------------------------------------------------------

	t.describe("Catalog.build — Order(Sort 오름차순, 같으면 ID 사전순)", function()
		local function modSection(entries)
			local section = {}
			local prices = {}
			for id, sort in entries do
				section[id] = {
					Kind = "Mod",
					Faction = "Civilian",
					DefaultUnlocked = false,
					PriceKey = id,
					StringKey = id,
					Sort = sort,
				}
				prices[id] = 100
			end
			return { Mods = section }, prices
		end

		t.test("Sort 가 작을수록 앞이고 음수·소수도 순서대로 정렬된다", function()
			local sections, prices = modSection({ C = 2, A = 0.5, B = -1, D = 1e6 })
			local catalog = Catalog.build(sections, Factions, prices)
			t.expect(catalog.Order).toEqual({ "B", "A", "C", "D" })
		end)

		t.test("Sort 가 같으면 ID 사전순이다(결정적)", function()
			local sections, prices = modSection({ B = 5, A = 5, C = 5, a = 5, A2 = 5 })
			local catalog = Catalog.build(sections, Factions, prices)
			t.expect(catalog.Order).toEqual({ "A", "A2", "B", "C", "a" })
			-- 진영별 목록도 같은 순서
			t.expect(catalog.ByFaction.Civilian).toEqual(catalog.Order)
		end)
	end)

	----------------------------------------------------------------------
	-- 조회 함수
	----------------------------------------------------------------------

	t.describe("Catalog.get / has", function()
		t.test("상품 ID 로 항목을 찾는다(같은 테이블)", function()
			local catalog = buildReal()
			local item = Catalog.get(catalog, "Mil_Tank_T1")
			t.expect(item).never.toBeNil()
			t.expect(rawequal(item, catalog.Items.Mil_Tank_T1)).toBe(true)
			t.expect(item.Faction).toBe("Military")
			t.expect(Catalog.has(catalog, "Mil_Tank_T1")).toBe(true)
		end)

		t.test(
			"없는 ID·문자열이 아닌 값은 오류 없이 nil/false(클라이언트가 보낸 값일 수 있다)",
			function()
				local catalog = buildReal()
				local weird =
					{ nil, 5, true, {}, "", "nope", "mil_tank_t1", " Mil_Tank_T1", "Mil_Tank_T1 ", "Items", NAN }
				for index = 1, 11 do
					local value = weird[index]
					if Catalog.get(catalog, value) ~= nil then
						error(string.format("get(#%d) 가 nil 이 아니다", index), 0)
					end
					if Catalog.has(catalog, value) ~= false then
						error(string.format("has(#%d) 가 false 가 아니다", index), 0)
					end
				end
				t.expect(Catalog.get(catalog, nil)).toBeNil()
				t.expect(Catalog.has(catalog, nil)).toBe(false)
			end
		)
	end)

	t.describe("Catalog.listForFaction / listMonsters / defaultUnlocked", function()
		t.test("진영별 상품 수: 괴수 6, 군대 13, 민간인 11(차량 2 + 개조 5 + 무기 4)", function()
			local catalog = buildReal()
			t.expect(#Catalog.listForFaction(catalog, "Monster")).toBe(6)
			t.expect(#Catalog.listForFaction(catalog, "Military")).toBe(13)
			t.expect(#Catalog.listForFaction(catalog, "Civilian")).toBe(11)
		end)

		t.test(
			"알 수 없는 진영·문자열이 아닌 값은 빈 배열(오류 아님, 대소문자 구분)",
			function()
				local catalog = buildReal()
				for _, value in { "Aliens", "monster", "", 5, true } do
					t.expect(Catalog.listForFaction(catalog, value)).toEqual({})
				end
				t.expect(Catalog.listForFaction(catalog, nil)).toEqual({})
				t.expect(Catalog.listForFaction(catalog, {})).toEqual({})
			end
		)

		t.test("호출할 때마다 새 배열이다(결과를 고쳐도 다음 호출에 영향이 없다)", function()
			local catalog = buildReal()
			local first = Catalog.listForFaction(catalog, "Military")
			table.remove(first)
			table.insert(first, 1, { Id = "Fake" })
			local second = Catalog.listForFaction(catalog, "Military")
			t.expect(#second).toBe(13)
			t.expect(second[1].Id).toBe("Mil_Binoculars_T1")
			t.expect(rawequal(first, second)).toBe(false)

			local monsters = Catalog.listMonsters(catalog)
			table.clear(monsters)
			t.expect(#Catalog.listMonsters(catalog)).toBe(6)

			local defaults = Catalog.defaultUnlocked(catalog)
			defaults.Mil_Tank_T1 = true
			t.expect(Catalog.defaultUnlocked(catalog).Mil_Tank_T1).toBeNil()
		end)

		t.test("listMonsters 는 Kind 가 Monster 인 상품만 Order 순서로 돌려준다", function()
			local sections = realSections()
			-- 괴수 진영의 비괴수 상품과, 다른 진영의 괴수 종류 상품: 목록은 진영이 아니라 Kind 로 고른다
			sections.Monsters.Monster_Mod = {
				Kind = "Mod",
				Faction = "Monster",
				DefaultUnlocked = true,
				StringKey = "Monster_Mod",
				Sort = 5,
			}
			sections.Military.Odd_Monster = {
				Kind = "Monster",
				Faction = "Military",
				DefaultUnlocked = true,
				StringKey = "Odd_Monster",
				Sort = 105,
				Family = "Bio",
				Habitat = "Land",
				Tier = 1,
			}
			local catalog = Catalog.build(sections, Factions, realPrices())
			t.expect(catalog).never.toBeNil()
			local monsters = idsOf(Catalog.listMonsters(catalog))
			t.expect(table.find(monsters, "Monster_Mod")).toBeNil()
			t.expect(table.find(monsters, "Odd_Monster")).never.toBeNil()
			t.expect(#monsters).toBe(7)
			t.expect(monsters[1]).toBe("Bio_Land_T1")
			t.expect(monsters[#monsters]).toBe("Odd_Monster") -- Sort 105 는 NonBio_Air_T1(60) 보다 뒤
		end)

		t.test("defaultUnlocked 는 DefaultUnlocked 인 모든 상품(진영 무관)의 집합이다", function()
			local sections = realSections()
			sections.Civilian.Free_Civ = {
				Kind = "Mod",
				Faction = "Civilian",
				DefaultUnlocked = true,
				StringKey = "Free_Civ",
				Sort = 1,
			}
			local catalog = Catalog.build(sections, Factions, realPrices())
			t.expect(Catalog.defaultUnlocked(catalog)).toEqual({
				Bio_Land_T1 = true,
				Bio_Sea_T1 = true,
				Bio_Air_T1 = true,
				Free_Civ = true,
			})
		end)
	end)
end
