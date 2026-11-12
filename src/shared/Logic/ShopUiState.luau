--!strict
-- [순수] 상점 화면·포인트 HUD 의 상태 계산(행 상태, 가격 천 단위 표기, 결과 코드 → 한국어 메시지, 포인트 HUD 문자열). 그리기는 클라이언트 View 가 한다.
-- 계약: docs/stages/stage-2a.md §3.8. 문자열은 Config.Strings 를 인자로 받는다(하드코딩 금지).
-- 서버 값은 표시용이다: 여기서 "구매 가능"으로 계산돼도 확정은 서버가 다시 검증한다(비활성 버튼은 편의일 뿐).
-- 같은 규칙(해금·가격·비용)을 Logic/Shop 이 서버에서 다시 판정한다. 이 모듈은 Logic/Shop 을 require 할 수 없으므로(순수 모듈끼리 금지) 필요한 계산은 직접 한다
-- (스펙이 "화면의 행 상태 == 서버 판정 코드" 일관성을 두 모듈을 함께 불러 검사한다).
--
-- 규칙의 짝(UI 상태 ↔ 서버 코드):
--   상품 Owned ↔ AlreadyOwned / Locked ↔ WrongFaction(또는 팔지 않는 상품: NotFound) / Short ↔ NotEnough / Available ↔ Ok
--   (해금한 타 진영 상품은 Owned 로 보인다 — 서버는 진영 검사가 먼저라 WrongFaction 이지만 어느 쪽이든 버튼은 꺼져 있다)
--   업그레이드 Locked ↔ NotUnlocked / Maxed ↔ MaxLevel / Short ↔ NotEnough / Available ↔ Ok
-- 진영이 없으면(미선택) 서버는 항상 WrongFaction 이므로 상품 행도 업그레이드 행도 만들지 않는다.

local ShopUiState = {}

export type RowState = string -- "Owned"(보유 중·해금됨) | "Available"(구매 가능) | "Short"(포인트 부족) | "Locked"(잠김: 다른 진영 상품 등 지금은 살 수 없음)
export type UpgradeState = string -- "Locked"(그 괴수를 아직 해금하지 않음) | "Maxed"(최대 레벨) | "Available" | "Short"

export type ItemRow = {
	ItemId: string,
	Name: string, -- Strings.Items[StringKey].Name
	Desc: string,
	Kind: string,
	State: RowState,
	PriceText: string, -- Strings.Points.Price 에 formatThousands(가격). 기본 해금·보유 중이면 ""
	ButtonText: string, -- Available/Short: Strings.Shop.Buy, Owned: Strings.Shop.Owned, Locked: Strings.Shop.LockedHint
	HintText: string, -- Short: Strings.Shop.NotEnoughHint, Locked: Strings.Shop.LockedHint, 그 외 ""
	ButtonEnabled: boolean, -- State == "Available"
	EquipmentGroup: string?,
	EquipmentTier: number?,
}

export type UpgradeRow = {
	MonsterId: string,
	UpgradeId: string,
	Name: string, -- Strings.Upgrade[UpgradeId].Name
	Desc: string,
	Level: number,
	MaxLevel: number,
	LevelText: string, -- Strings.Shop.LevelFormat(레벨, 최대) , 최대 레벨이면 Strings.Shop.MaxLevel
	State: UpgradeState,
	CostText: string, -- Available/Short: Strings.Points.Price(다음 비용), Maxed/Locked: ""
	ButtonText: string, -- Available/Short: Strings.Shop.UpgradeButton, Maxed: Strings.Shop.MaxLevel, Locked: Strings.Shop.LockedHint
	ButtonEnabled: boolean, -- State == "Available"
}

export type UpgradeGroup = {
	MonsterId: string,
	Name: string, -- 괴수 표시 이름(Strings.Items[StringKey].Name)
	Owned: boolean, -- 해금 여부
	Rows: { UpgradeRow }, -- Config.Shop.UpgradeOrder 순서
}

export type ViewModel = {
	Title: string,
	PointsText: string, -- 포인트 HUD 와 같은 문자열(pointsHudText)
	Loading: boolean, -- 프로필 보기를 아직 못 받았다(모든 버튼 비활성)
	LoadingText: string, -- Loading 이면 Strings.Shop.Loading, 아니면 ""
	ItemsHeader: string,
	Items: { ItemRow }, -- 현재 진영의 상품(Catalog 순서). ShowOtherFactionRows 가 true 면 다른 진영 상품을 뒤에 Locked 로 덧붙인다. 진영이 nil 이면 빈 배열
	ShowUpgrades: boolean, -- MyFaction == "Monster" (또는 AllowCrossFactionPurchase 가 true 일 때도 true)
	UpgradesHeader: string,
	UpgradeGroups: { UpgradeGroup }, -- ShowUpgrades 일 때 Catalog 의 괴수(Kind == "Monster") 순서, 아니면 빈 배열
	OpenButtonText: string, -- Strings.Shop.OpenButton
	CloseText: string,
}

export type Input = {
	Catalog: any, -- UnlockCatalog
	Shop: any, -- Config.Shop
	Strings: any, -- Config.Strings
	Profile: any?, -- Logic/ProfileSchema.ClientView (아직 못 받았으면 nil)
	MyFaction: string?, -- 내 Player Attribute Faction
}

-- 행 상태 값. View 가 상태별로 색을 정할 때 같은 문자열을 쓴다.
ShopUiState.RowStates = {
	Owned = "Owned",
	Available = "Available",
	Short = "Short",
	Locked = "Locked",
}

ShopUiState.UpgradeStates = {
	Locked = "Locked",
	Maxed = "Maxed",
	Available = "Available",
	Short = "Short",
}

-- 업그레이드 화면을 보여 주는 진영(Names.Faction.Monster 와 같은 문자열)과 괴수 상품의 Kind(Logic/Catalog.Kinds 의 "Monster").
-- 순수 모듈끼리는 require 할 수 없어서 같은 문자열을 따로 두고, tests/unit/data/stage2a_consistency.spec 가 일치를 검사한다.
local MONSTER_FACTION = "Monster"
local MONSTER_KIND = "Monster"

-- 천 단위 묶음 글자 수
local THOUSANDS_GROUP = 3

-- NaN 과 ±무한대를 제외한 숫자인가
local function isFinite(value: any): boolean
	return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

local function isPositiveInteger(value: any): boolean
	return isFinite(value) and value > 0 and value == math.floor(value)
end

-- root[경로...] 문자열을 안전하게 꺼낸다(예: textAt(Strings, "Shop", "Result", code)). 중간 표나 값이 없거나 문자열이 아니면 "".
-- 문자열 표가 불완전해도(Config 실수) 화면 전체가 오류로 멈추지 않게 한다. 누락은 스펙(정합 검사)이 잡는다.
local function textAt(root: any, ...: any): string
	local node: any = root
	for _, key in { ... } do
		if type(node) ~= "table" or type(key) ~= "string" then
			return ""
		end
		node = (node :: { [string]: any })[key]
	end
	if type(node) ~= "string" then
		return ""
	end
	return node
end

-- string.format 이 형식 오류로 멈추지 않게 한다(문구에 잘못된 % 가 있으면 "" — 누락·오타는 스펙이 잡는다)
local function safeFormat(template: string, ...: any): string
	if template == "" then
		return ""
	end
	local ok, text = pcall(string.format, template, ...)
	if ok and type(text) == "string" then
		return text
	end
	return ""
end

-- 상품이 해금돼 있는가(DefaultUnlocked 이거나 profile.Unlocked[id] == true)
local function itemOwned(item: any, profile: any): boolean
	if item.DefaultUnlocked == true then
		return true
	end
	if type(profile) ~= "table" then
		return false
	end
	local unlocked = (profile :: { [string]: any }).Unlocked
	return type(unlocked) == "table" and (unlocked :: { [string]: any })[item.Id] == true
end

-- 잔액. 프로필이 없거나 값이 비정상이면 0
local function balanceOf(profile: any): number
	if type(profile) ~= "table" then
		return 0
	end
	local points = (profile :: { [string]: any }).Points
	if not isFinite(points) then
		return 0
	end
	return points
end

-- 상품 가격(양의 정수). 없거나 비정상이면 nil(= 팔지 않는 상품)
local function priceOf(shopCfg: any, item: any): number?
	local prices = if type(shopCfg) == "table" then (shopCfg :: { [string]: any }).Prices else nil
	if type(prices) ~= "table" or type(item.PriceKey) ~= "string" then
		return nil
	end
	local price = (prices :: { [string]: any })[item.PriceKey]
	if not isPositiveInteger(price) then
		return nil
	end
	return price
end

-- 서버의 factionAllowed 와 같은 규칙: 진영이 없으면 항상 false, 있으면 상품 진영과 같거나 타 진영 구매 토글이 켜져 있어야 한다
local function factionAllowed(shopCfg: any, item: any, myFaction: any): boolean
	if type(myFaction) ~= "string" then
		return false
	end
	return shopCfg.AllowCrossFactionPurchase == true or item.Faction == myFaction
end

-- 저장된 업그레이드 레벨(0 이상 정수가 아니면 0, 최대 레벨로 자른다). Logic/Shop.getUpgradeLevel 과 같은 규칙.
local function storedLevel(profile: any, monsterId: string, upgradeId: string, maxLevel: number): number
	if type(profile) ~= "table" then
		return 0
	end
	local upgrades = (profile :: { [string]: any }).MonsterUpgrades
	if type(upgrades) ~= "table" then
		return 0
	end
	local perMonster = (upgrades :: { [string]: any })[monsterId]
	if type(perMonster) ~= "table" then
		return 0
	end
	local level = (perMonster :: { [string]: any })[upgradeId]
	if not isFinite(level) or level < 0 or level ~= math.floor(level) then
		return 0
	end
	return math.min(level, maxLevel)
end

-- 정의의 최대 레벨(정수, 0 이상). 설정이 망가져 있으면 0
local function maxLevelOf(def: any): number
	local maxLevel = def.MaxLevel
	if not isFinite(maxLevel) or maxLevel < 0 then
		return 0
	end
	return math.floor(maxLevel)
end

-- 다음 레벨 비용. Logic/Shop.upgradeCost 와 같은 식: max(1, floor(BaseCost × CostGrowth ^ 레벨 + 0.5)), 계산이 안 되면 math.huge
local function upgradeCost(def: any, level: number): number
	local baseCost, growth = def.BaseCost, def.CostGrowth
	if not isFinite(baseCost) or not isFinite(growth) then
		return math.huge
	end
	local raw = baseCost * growth ^ level + 0.5
	if raw ~= raw then
		return math.huge
	end
	return math.max(1, math.floor(raw))
end

-- 1234567 → "1,234,567". 정수로 내림, 음수·NaN·무한대·숫자 아님 → "0". 아주 큰 값(1e15 이상)도 지수 표기 없이("%.0f" 는 모든 크기에서 자릿수 전체를 쓴다).
function ShopUiState.formatThousands(n: any): string
	-- 1 미만(0·소수·-0 포함)은 내림하면 0 이다
	if not isFinite(n) or n < 1 then
		return "0"
	end
	local digits = string.format("%.0f", math.floor(n))
	local length = #digits
	local parts: { string } = {}
	local head = length % THOUSANDS_GROUP
	if head > 0 then
		table.insert(parts, string.sub(digits, 1, head))
	end
	for start = head + 1, length, THOUSANDS_GROUP do
		table.insert(parts, string.sub(digits, start, start + THOUSANDS_GROUP - 1))
	end
	return table.concat(parts, ",")
end

-- 포인트 HUD 문자열: points == nil(미수신)이면 Strings.Points.HudLoading, 아니면 Strings.Points.Hud 에 formatThousands(points).
function ShopUiState.pointsHudText(strings: any, points: any): string
	if points == nil then
		return textAt(strings, "Points", "HudLoading")
	end
	return safeFormat(textAt(strings, "Points", "Hud"), ShopUiState.formatThousands(points))
end

-- 결과 코드 → 메시지: Strings.Shop.Result[code], 없거나 문자열이 아니면 "".
function ShopUiState.messageFor(strings: any, code: any): string
	if type(code) ~= "string" then
		return ""
	end
	return textAt(strings, "Shop", "Result", code)
end

-- 상품 행 상태(문자열): 카탈로그에 없으면 호출하지 않는다. 규칙(우선순위 순):
--   해금됨(DefaultUnlocked 이거나 profile.Unlocked[id]) → "Owned"
--   진영이 다르고 AllowCrossFactionPurchase 가 false → "Locked" (진영이 없어도 항상 Locked: 서버가 WrongFaction 으로 거절한다)
--   팔지 않는 상품(가격이 없음) → "Locked"
--   포인트 < 가격 → "Short"
--   그 외 → "Available"
function ShopUiState.itemRowState(shopCfg: any, item: any, profile: any, myFaction: string?): RowState
	if itemOwned(item, profile) then
		return ShopUiState.RowStates.Owned
	end
	if not factionAllowed(shopCfg, item, myFaction) then
		return ShopUiState.RowStates.Locked
	end
	local price = priceOf(shopCfg, item)
	if price == nil then
		return ShopUiState.RowStates.Locked
	end
	if balanceOf(profile) < price then
		return ShopUiState.RowStates.Short
	end
	return ShopUiState.RowStates.Available
end

-- 상품 행 하나. loading(프로필을 아직 못 받음)이면 잔액을 모르므로 '포인트 부족' 힌트는 지운다(버튼은 어차피 꺼져 있다).
local function buildItemRow(input: Input, item: any, profile: any, loading: boolean): ItemRow
	local strings = input.Strings
	local state = ShopUiState.itemRowState(input.Shop, item, profile, input.MyFaction)
	local rowStates = ShopUiState.RowStates

	local priceText = ""
	if state ~= rowStates.Owned then
		local price = priceOf(input.Shop, item)
		if price ~= nil then
			priceText = safeFormat(textAt(strings, "Points", "Price"), ShopUiState.formatThousands(price))
		end
	end

	local buttonText = textAt(strings, "Shop", "Buy")
	local hintText = ""
	if state == rowStates.Owned then
		buttonText = textAt(strings, "Shop", "Owned")
	elseif state == rowStates.Locked then
		buttonText = textAt(strings, "Shop", "LockedHint")
		hintText = textAt(strings, "Shop", "LockedHint")
	elseif state == rowStates.Short and not loading then
		hintText = textAt(strings, "Shop", "NotEnoughHint")
	end

	return {
		ItemId = item.Id,
		Name = textAt(strings, "Items", item.StringKey, "Name"),
		Desc = textAt(strings, "Items", item.StringKey, "Desc"),
		Kind = item.Kind,
		State = state,
		PriceText = priceText,
		ButtonText = buttonText,
		HintText = hintText,
		ButtonEnabled = state == rowStates.Available,
		EquipmentGroup = item.EquipmentGroup,
		EquipmentTier = item.EquipmentTier,
	}
end

-- 업그레이드 행 하나(괴수 monster, 업그레이드 정의 def). 서버 Logic/Shop.upgrade 의 검사 순서를 따른다: 미해금 → 최대 레벨 → 포인트.
local function buildUpgradeRow(
	input: Input,
	monster: any,
	owned: boolean,
	upgradeId: string,
	def: any,
	profile: any
): UpgradeRow
	local strings = input.Strings
	local upgradeStates = ShopUiState.UpgradeStates
	local maxLevel = maxLevelOf(def)
	local level = storedLevel(profile, monster.Id, upgradeId, maxLevel)

	local state = upgradeStates.Available
	local cost = 0
	if not owned then
		state = upgradeStates.Locked
	elseif level >= maxLevel then
		state = upgradeStates.Maxed
	else
		cost = upgradeCost(def, level)
		if balanceOf(profile) < cost then
			state = upgradeStates.Short
		end
	end

	local costText = ""
	local buttonText = textAt(strings, "Shop", "UpgradeButton")
	if state == upgradeStates.Locked then
		buttonText = textAt(strings, "Shop", "LockedHint")
	elseif state == upgradeStates.Maxed then
		buttonText = textAt(strings, "Shop", "MaxLevel")
	else
		costText = safeFormat(textAt(strings, "Points", "Price"), ShopUiState.formatThousands(cost))
	end

	local levelText = textAt(strings, "Shop", "MaxLevel")
	if level < maxLevel then
		levelText = safeFormat(textAt(strings, "Shop", "LevelFormat"), level, maxLevel)
	end

	return {
		MonsterId = monster.Id,
		UpgradeId = upgradeId,
		Name = textAt(strings, "Upgrade", upgradeId, "Name"),
		Desc = textAt(strings, "Upgrade", upgradeId, "Desc"),
		Level = level,
		MaxLevel = maxLevel,
		LevelText = levelText,
		State = state,
		CostText = costText,
		ButtonText = buttonText,
		ButtonEnabled = state == upgradeStates.Available,
	}
end

-- 화면 전체 상태. 입력을 변경하지 않는다. Strings 표가 불완전해도 오류로 멈추지 않는다(문자열 ""로 대체; 누락은 스펙이 잡는다).
function ShopUiState.compute(input: Input): ViewModel
	local strings = input.Strings
	local shopCfg = input.Shop
	local catalog = input.Catalog
	local myFaction = input.MyFaction
	local profile: any = if type(input.Profile) == "table" then input.Profile else nil
	local loading = profile == nil
	local allowCross = shopCfg.AllowCrossFactionPurchase == true

	-- 상품 행: 내 진영 상품(Catalog 순서) 뒤에, ShowOtherFactionRows 가 켜져 있으면 다른 진영 상품. 진영이 없으면 비어 있다.
	local items: { ItemRow } = {}
	if type(myFaction) == "string" then
		for _, id in catalog.Order do
			local item = catalog.Items[id]
			if item.Faction == myFaction and (item.EquipmentLegacy ~= true or itemOwned(item, profile)) then
				table.insert(items, buildItemRow(input, item, profile, loading))
			end
		end
		if shopCfg.ShowOtherFactionRows == true then
			for _, id in catalog.Order do
				local item = catalog.Items[id]
				if item.Faction ~= myFaction and item.EquipmentLegacy ~= true then
					table.insert(items, buildItemRow(input, item, profile, loading))
				end
			end
		end
	end

	-- 업그레이드: 서버가 허용하는 진영(괴수 진영, 또는 타 진영 구매 토글)일 때만, 서버가 허용하는 괴수에 대해서만
	local showUpgrades = type(myFaction) == "string" and (myFaction == MONSTER_FACTION or allowCross)
	local groups: { UpgradeGroup } = {}
	if showUpgrades then
		local order = if type(shopCfg.UpgradeOrder) == "table" then shopCfg.UpgradeOrder else {}
		local defs = if type(shopCfg.Upgrades) == "table" then shopCfg.Upgrades else {}
		for _, id in catalog.Order do
			local monster = catalog.Items[id]
			if monster.Kind == MONSTER_KIND and (allowCross or monster.Faction == myFaction) then
				local owned = itemOwned(monster, profile)
				local rows: { UpgradeRow } = {}
				for _, upgradeId in order do
					local def = if type(upgradeId) == "string" then defs[upgradeId] else nil
					if type(def) == "table" then
						table.insert(rows, buildUpgradeRow(input, monster, owned, upgradeId, def, profile))
					end
				end
				table.insert(groups, {
					MonsterId = monster.Id,
					Name = textAt(strings, "Items", monster.StringKey, "Name"),
					Owned = owned,
					Rows = rows,
				})
			end
		end
	end

	return {
		Title = textAt(strings, "Shop", "Title"),
		PointsText = ShopUiState.pointsHudText(strings, if profile ~= nil then profile.Points else nil),
		Loading = loading,
		LoadingText = if loading then textAt(strings, "Shop", "Loading") else "",
		ItemsHeader = textAt(strings, "Shop", "ItemsHeader"),
		Items = items,
		ShowUpgrades = showUpgrades,
		UpgradesHeader = textAt(strings, "Shop", "UpgradesHeader"),
		UpgradeGroups = groups,
		OpenButtonText = textAt(strings, "Shop", "OpenButton"),
		CloseText = textAt(strings, "Shop", "Close"),
	}
end

return ShopUiState
