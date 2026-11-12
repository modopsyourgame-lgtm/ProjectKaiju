--!strict
-- [순수] 상품 카탈로그의 검증과 색인. Data/Unlocks 섹션들({ [상품ID] = ItemDef })을 합쳐 조회용 구조를 만든다.
-- Roblox 쪽 집계(src/shared/UnlockCatalog.luau)가 섹션을 읽어 build 를 부르고, Lune 스펙은 섹션 파일을 직접 읽어 부른다.
-- 계약: docs/stages/stage-2a.md §3.1.
--
-- build 검증(하나라도 틀리면 nil + 한국어 이유(상품 ID 포함)):
--   · ID 형식 ^[A-Za-z][A-Za-z0-9_]*$ , 40자 이하. 섹션끼리 ID 중복 금지.
--   · Kind ∈ Catalog.Kinds, Faction ∈ registry.List, DefaultUnlocked 는 boolean, StringKey 는 비어 있지 않은 문자열, Sort 는 유한한 숫자.
--   · DefaultUnlocked == true  → PriceKey 가 없어야 한다(기본 해금은 가격이 없다).
--     DefaultUnlocked == false → PriceKey 가 prices 에 있고 값이 양의 정수여야 한다(안 팔리는 비기본 상품 금지).
--   · Kind == "Monster" → Family ∈ {"Bio","NonBio"}, Habitat ∈ {"Land","Sea","Air"}, Tier 는 양의 정수.
--   · 그 밖의 알 수 없는 필드는 거부하지 않고 그대로 둔다(6~8·10단계가 필드를 덧붙인다).
-- Order: Sort 오름차순, 같으면 ID 사전순(결정적). ByFaction[faction]: 그 진영 상품 ID 목록(Order 순서, registry.List 의 모든 진영 키 포함).
--
-- 외부 값(리모트로 받은 문자열 등)은 오류를 던지지 않고 nil/false/빈 배열로 돌려준다. 입력 테이블은 변경하지 않으며,
-- 결과(Items 의 항목)는 입력 ItemDef 의 깊은 복사본이라 호출자가 결과를 얼려도(UnlockCatalog) 섹션 데이터와 섞이지 않는다.

local Catalog = {}

-- 상품 종류. 새 종류는 여기에 추가한다("Weapon" 은 4단계가 데이터만 추가하려고 미리 둔다).
Catalog.Kinds = { "Monster", "Vehicle", "Aircraft", "Ship", "Mod", "Weapon", "Tool" }
Catalog.Families = { "Bio", "NonBio" }
Catalog.Habitats = { "Land", "Sea", "Air" }
Catalog.MAX_ID_LENGTH = 40 -- 상품 ID 최대 글자 수(리모트로 받는 문자열 검증에도 쓴다: Validate.string(id, Catalog.MAX_ID_LENGTH, 1))

export type ItemDef = {
	Kind: string, -- Catalog.Kinds 중 하나
	Faction: string, -- Data/Factions 의 진영 식별자(이 진영의 상품)
	DefaultUnlocked: boolean, -- true 면 누구나 처음부터 해금(저장하지 않는다)
	PriceKey: string?, -- Config.Shop.Prices 의 키(기본 해금이면 nil)
	StringKey: string, -- Config.Strings.Items 의 키
	Sort: number, -- 표시 순서(작을수록 위)
	Family: string?, -- 괴수 전용: "Bio" | "NonBio"
	Habitat: string?, -- 괴수 전용: "Land" | "Sea" | "Air"
	Tier: number?, -- 괴수 전용: 1, 2, ...
}

export type Item = {
	Id: string,
	Kind: string,
	Faction: string,
	DefaultUnlocked: boolean,
	PriceKey: string?,
	StringKey: string,
	Sort: number,
	Family: string?,
	Habitat: string?,
	Tier: number?,
	EquipmentLegacy: boolean?,
	EquipmentGroup: string?,
	EquipmentTier: number?,
}

export type Catalog = {
	Items: { [string]: Item }, -- ID → 항목(Id 필드 채움, 입력 ItemDef 의 복사본)
	Order: { string }, -- 모든 ID(Sort, ID 순)
	ByFaction: { [string]: { string } }, -- 진영 → ID 목록(Order 순서)
}

-- Kind 값 중 괴수 상품을 가리키는 것(Data/Unlocks/Monsters 의 Kind 와 같은 문자열)
local MONSTER_KIND = "Monster"

-- NaN 과 ±무한대를 제외한 숫자인가
local function isFiniteNumber(value: any): boolean
	return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

-- 유한한 양의 정수인가(가격·Tier)
local function isPositiveInteger(value: any): boolean
	return isFiniteNumber(value) and value > 0 and value == math.floor(value)
end

-- value 가 list 에 들어 있는 문자열인가(문자열이 아니면 false)
local function isOneOf(list: { string }, value: any): boolean
	return type(value) == "string" and table.find(list, value) ~= nil
end

-- 상품 ID 형식: 영문자로 시작하고 영문·숫자·_ 만, MAX_ID_LENGTH 이하(에셋 ID 규칙과 같다: docs/ARCHITECTURE.md §8)
local function isValidId(id: any): boolean
	return type(id) == "string" and #id <= Catalog.MAX_ID_LENGTH and string.match(id, "^[A-Za-z][A-Za-z0-9_]*$") ~= nil
end

-- 테이블을 깊게 복사한다(메타테이블 없음 — 순수 데이터용). Data 섹션의 값이 결과와 같은 테이블을 가리키지 않게 한다.
local function deepCopy(value: any): any
	if type(value) ~= "table" then
		return value
	end
	local copy: { [any]: any } = {}
	for key, child in value :: { [any]: any } do
		copy[key] = deepCopy(child)
	end
	return copy
end

-- 문자열 키를 오름차순으로 모은다. 키가 하나라도 문자열이 아니면 nil(정렬할 수 없고 ID/섹션 이름일 수도 없다).
local function sortedStringKeys(tbl: { [any]: any }): { string }?
	local keys: { string } = {}
	for key in tbl do
		if type(key) ~= "string" then
			return nil
		end
		table.insert(keys, key)
	end
	table.sort(keys)
	return keys
end

-- 상품 하나를 검사하고 결과 항목(복사본)을 만든다. 실패하면 nil, "이유"(한국어, 상품 ID 포함).
local function buildItem(
	id: string,
	def: any,
	factionSet: { [string]: boolean },
	prices: { [string]: any }
): (Item?, string?)
	if type(def) ~= "table" then
		return nil, string.format("상품 '%s': 정의가 테이블이 아니다(실제 타입: %s)", id, type(def))
	end
	local fields = def :: { [string]: any }

	local kind = fields.Kind
	if not isOneOf(Catalog.Kinds, kind) then
		return nil,
			string.format(
				"상품 '%s': Kind '%s' 는 %s 중 하나여야 한다",
				id,
				tostring(kind),
				table.concat(Catalog.Kinds, ", ")
			)
	end

	local faction = fields.Faction
	if type(faction) ~= "string" or factionSet[faction] ~= true then
		return nil,
			string.format("상품 '%s': Faction '%s' 는 Data/Factions 에 없는 진영이다", id, tostring(faction))
	end

	local defaultUnlocked = fields.DefaultUnlocked
	if type(defaultUnlocked) ~= "boolean" then
		return nil,
			string.format(
				"상품 '%s': DefaultUnlocked 는 boolean 이어야 한다(실제: %s)",
				id,
				tostring(defaultUnlocked)
			)
	end

	local stringKey = fields.StringKey
	if type(stringKey) ~= "string" or stringKey == "" then
		return nil,
			string.format(
				"상품 '%s': StringKey 는 비어 있지 않은 문자열이어야 한다(실제: %s)",
				id,
				tostring(stringKey)
			)
	end

	if not isFiniteNumber(fields.Sort) then
		return nil,
			string.format("상품 '%s': Sort 는 유한한 숫자여야 한다(실제: %s)", id, tostring(fields.Sort))
	end

	local priceKey = fields.PriceKey
	if defaultUnlocked then
		-- 기본 해금 상품은 팔지 않는다: 가격 키가 있으면 데이터 실수(해금 규칙이 둘이 된다)
		if priceKey ~= nil then
			return nil,
				string.format(
					"상품 '%s': 기본 해금 상품에는 PriceKey 가 없어야 한다(가격이 없다)",
					id
				)
		end
	else
		if type(priceKey) ~= "string" or priceKey == "" then
			return nil,
				string.format(
					"상품 '%s': 기본 해금이 아닌 상품에는 PriceKey(Config.Shop.Prices 의 키)가 있어야 한다",
					id
				)
		end
		local price = prices[priceKey]
		if not isPositiveInteger(price) then
			return nil,
				string.format(
					"상품 '%s': Config.Shop.Prices['%s'] 가 양의 정수여야 한다(실제: %s)",
					id,
					priceKey,
					tostring(price)
				)
		end
	end

	if kind == MONSTER_KIND then
		if not isOneOf(Catalog.Families, fields.Family) then
			return nil,
				string.format(
					"상품 '%s': 괴수의 Family '%s' 는 %s 중 하나여야 한다",
					id,
					tostring(fields.Family),
					table.concat(Catalog.Families, ", ")
				)
		end
		if not isOneOf(Catalog.Habitats, fields.Habitat) then
			return nil,
				string.format(
					"상품 '%s': 괴수의 Habitat '%s' 는 %s 중 하나여야 한다",
					id,
					tostring(fields.Habitat),
					table.concat(Catalog.Habitats, ", ")
				)
		end
		if not isPositiveInteger(fields.Tier) then
			return nil,
				string.format(
					"상품 '%s': 괴수의 Tier 는 양의 정수여야 한다(실제: %s)",
					id,
					tostring(fields.Tier)
				)
		end
	end

	-- 알 수 없는 필드도 그대로 복사한다(6~8·10단계가 Size 같은 필드를 덧붙인다). Id 는 키가 정한다.
	local item: { [string]: any } = {}
	for key, value in fields do
		item[key] = deepCopy(value)
	end
	item.Id = id
	return item :: any, nil
end

-- 섹션들을 합쳐 카탈로그를 만든다. registry = Data/Factions({ List: {string} }), prices = Config.Shop.Prices.
-- 입력 테이블은 변경하지 않는다. 실패하면 nil, "이유"(한국어).
function Catalog.build(
	sections: { [string]: { [string]: any } },
	registry: { List: { string } },
	prices: { [string]: any }
): (Catalog?, string?)
	if type(sections) ~= "table" then
		return nil, "상품 섹션 표가 테이블이 아니다(실제 타입: " .. type(sections) .. ")"
	end
	if type(registry) ~= "table" or type((registry :: any).List) ~= "table" then
		return nil, "진영 레지스트리(Data/Factions)에 List 가 없다"
	end
	if type(prices) ~= "table" then
		return nil, "가격표(Config.Shop.Prices)가 테이블이 아니다(실제 타입: " .. type(prices) .. ")"
	end

	local factionSet: { [string]: boolean } = {}
	for _, faction in registry.List do
		if type(faction) == "string" then
			factionSet[faction] = true
		end
	end

	-- 같은 입력이면 같은 오류 메시지가 나오도록 섹션과 ID 를 이름순으로 훑는다
	local sectionNames = sortedStringKeys(sections)
	if sectionNames == nil then
		return nil, "상품 섹션 이름은 문자열이어야 한다"
	end

	local items: { [string]: Item } = {}
	local sectionOf: { [string]: string } = {}
	for _, sectionName in sectionNames do
		local section = sections[sectionName]
		if type(section) ~= "table" then
			return nil,
				string.format(
					"상품 섹션 '%s' 가 테이블이 아니다(실제 타입: %s)",
					sectionName,
					type(section)
				)
		end
		local ids = sortedStringKeys(section)
		if ids == nil then
			return nil, string.format("상품 섹션 '%s' 의 상품 ID 는 문자열이어야 한다", sectionName)
		end
		for _, id in ids do
			if not isValidId(id) then
				return nil,
					string.format(
						"상품 ID '%s'(섹션 '%s') 는 영문자로 시작하고 영문·숫자·_ 만 쓰는 %d자 이하여야 한다",
						id,
						sectionName,
						Catalog.MAX_ID_LENGTH
					)
			end
			if sectionOf[id] ~= nil then
				return nil,
					string.format(
						"상품 ID '%s' 가 섹션 '%s' 와 '%s' 에 중복돼 있다",
						id,
						sectionOf[id],
						sectionName
					)
			end
			local item, reason = buildItem(id, section[id], factionSet, prices)
			if item == nil then
				return nil, reason
			end
			sectionOf[id] = sectionName
			items[id] = item
		end
	end

	-- Sort 오름차순, 같으면 ID 사전순
	local order: { string } = {}
	for id in items do
		table.insert(order, id)
	end
	table.sort(order, function(a: string, b: string): boolean
		local itemA, itemB = items[a], items[b]
		if itemA.Sort ~= itemB.Sort then
			return itemA.Sort < itemB.Sort
		end
		return a < b
	end)

	-- 진영 키는 registry.List 전부(상품이 없는 진영은 빈 목록)
	local byFaction: { [string]: { string } } = {}
	for faction in factionSet do
		byFaction[faction] = {}
	end
	for _, id in order do
		table.insert(byFaction[items[id].Faction], id)
	end

	return { Items = items, Order = order, ByFaction = byFaction }, nil
end

-- 상품 ID 로 항목을 찾는다. 문자열이 아니거나 없으면 nil(오류를 던지지 않는다: 클라이언트가 보낸 값일 수 있다).
function Catalog.get(catalog: Catalog, itemId: any): Item?
	if type(itemId) ~= "string" then
		return nil
	end
	return catalog.Items[itemId]
end

function Catalog.has(catalog: Catalog, itemId: any): boolean
	return Catalog.get(catalog, itemId) ~= nil
end

-- 그 진영 상품 목록(Order 순서의 새 배열. 항목 자체는 카탈로그의 것이다 — 읽기 전용). 알 수 없는 진영이면 빈 배열.
function Catalog.listForFaction(catalog: Catalog, faction: any): { Item }
	local list: { Item } = {}
	if type(faction) ~= "string" then
		return list
	end
	local ids = catalog.ByFaction[faction]
	if ids == nil then
		return list
	end
	for _, id in ids do
		table.insert(list, catalog.Items[id])
	end
	return list
end

-- 괴수 상품 목록(Kind == "Monster", Order 순서의 새 배열). 업그레이드 화면이 쓴다.
function Catalog.listMonsters(catalog: Catalog): { Item }
	local list: { Item } = {}
	for _, id in catalog.Order do
		local item = catalog.Items[id]
		if item.Kind == MONSTER_KIND then
			table.insert(list, item)
		end
	end
	return list
end

-- 기본 해금 상품 ID 집합 { [id] = true } (새 테이블)
function Catalog.defaultUnlocked(catalog: Catalog): { [string]: boolean }
	local set: { [string]: boolean } = {}
	for id, item in catalog.Items do
		if item.DefaultUnlocked then
			set[id] = true
		end
	end
	return set
end

return Catalog
