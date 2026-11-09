--!strict
-- [순수] 상점 규칙: 구매(purchase), 괴수 업그레이드(upgrade), 해금 조회(isUnlocked), 업그레이드 레벨·비용. 카탈로그·설정·스키마는 인자로 받는다(env).
-- 계약: docs/stages/stage-2a.md §3.7.
--
-- 원자성(D-029): purchase/upgrade 는 **모든 검사를 먼저** 하고 통과했을 때만 profile 을 한 번에 바꾼다(실패 코드는 profile 을 전혀 바꾸지 않는다).
-- 이 함수들은 yield 하지 않는다. 서버는 DataService.mutate 의 동기 구간 안에서 호출한다 → 같은 틱에 같은 상품을 두 번 요청해도 한 번만 성공한다.
-- 가격·상품 진영·레벨 상한은 전부 env(Catalog, Config.Shop)에서 읽는다(클라이언트가 보낸 값은 상품 ID 문자열뿐).
-- 외부 값(리모트로 받은 문자열, 저장소에서 읽은 프로필)이 이상해도 오류를 던지지 않고 결과 코드로 돌려준다.

local Shop = {}

-- 결과 코드. Config.Strings.Shop.Result 가 이 키 전부 + Throttled 를 덮어야 한다(스펙이 검사).
Shop.Code = {
	Ok = "Ok",
	NotFound = "NotFound", -- 카탈로그/업그레이드 표에 없거나, 문자열이 아님
	AlreadyOwned = "AlreadyOwned", -- 이미 해금(기본 해금 포함)
	NotEnough = "NotEnough", -- 포인트 부족
	WrongFaction = "WrongFaction", -- 현재 진영의 상품이 아니다(Config.Shop.AllowCrossFactionPurchase 가 false 일 때) / 진영 미선택
	MaxLevel = "MaxLevel", -- 업그레이드 최대 레벨
	NotLoaded = "NotLoaded", -- 프로필이 아직 없다(profile == nil)
	NotUnlocked = "NotUnlocked", -- 업그레이드하려는 괴수를 아직 해금하지 않았다
	Invalid = "Invalid", -- 서비스 계층용: 인자 형식이 틀렸다(문자열 아님·너무 김)
	Busy = "Busy", -- 서비스 계층용: 이미 처리 중이다
}

export type Env = {
	Catalog: any, -- UnlockCatalog 모양(Logic/Catalog.Catalog)
	Shop: any, -- Config.Shop
	Schema: any, -- Logic/ProfileSchema (spendPoints 를 쓴다)
}

export type Info = {
	Price: number?, -- purchase/upgrade 성공 또는 NotEnough 일 때 가격(포인트)
	NewLevel: number?, -- upgrade 성공 시 새 레벨
	ItemId: string?,
	MonsterId: string?,
	UpgradeId: string?,
}

-- 괴수 상품의 Kind(Data/Unlocks/Monsters 의 Kind, Logic/Catalog.Kinds 와 같은 문자열). 업그레이드는 이 Kind 의 상품에만 붙는다.
local MONSTER_KIND = "Monster"

-- NaN 이나 ±무한대가 아닌 숫자인가
local function isFiniteNumber(value: any): boolean
	return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

local function isPositiveInteger(value: any): boolean
	return isFiniteNumber(value) and value > 0 and value == math.floor(value)
end

-- 카탈로그에서 상품을 찾는다(문자열 ID 만. 없으면 nil)
local function findItem(env: Env, itemId: any): any
	if type(itemId) ~= "string" then
		return nil
	end
	local items = env.Catalog.Items
	if type(items) ~= "table" then
		return nil
	end
	return items[itemId]
end

-- 카탈로그의 괴수 상품(Kind == "Monster")을 찾는다. 괴수가 아니면 nil
local function findMonster(env: Env, monsterId: any): any
	local item = findItem(env, monsterId)
	if item == nil or item.Kind ~= MONSTER_KIND then
		return nil
	end
	return item
end

-- 업그레이드 정의(Config.Shop.Upgrades[업그레이드ID])를 찾는다. 문자열 ID 가 아니거나 표에 없으면 nil
local function findUpgradeDef(env: Env, upgradeId: any): any
	if type(upgradeId) ~= "string" then
		return nil
	end
	local upgrades = env.Shop.Upgrades
	if type(upgrades) ~= "table" then
		return nil
	end
	local def = upgrades[upgradeId]
	if type(def) ~= "table" then
		return nil
	end
	return def
end

-- 정의의 최대 레벨(정수, 0 이상). 설정이 망가져 있으면 0 으로 본다 — 더 살 수 없는 쪽(안전한 쪽)으로 닫는다.
local function maxLevelOf(def: any): number
	local maxLevel = def.MaxLevel
	if not isFiniteNumber(maxLevel) or maxLevel < 0 then
		return 0
	end
	return math.floor(maxLevel)
end

-- 프로필의 잔액. 숫자가 아니거나 유한하지 않으면 0(손상된 프로필은 아무것도 살 수 없다)
local function balanceOf(profile: any): number
	local points = profile.Points
	if not isFiniteNumber(points) then
		return 0
	end
	return points
end

-- 상품 가격(Config.Shop.Prices[PriceKey]). 양의 정수가 아니면 nil(= 팔지 않는 상품)
local function priceOf(env: Env, item: any): number?
	local prices = env.Shop.Prices
	if type(prices) ~= "table" or type(item.PriceKey) ~= "string" then
		return nil
	end
	local price = prices[item.PriceKey]
	if not isPositiveInteger(price) then
		return nil
	end
	return price
end

-- 이 진영의 플레이어가 그 상품을 살 수 있는 진영인가. 진영이 없으면(미선택) 항상 false, 있으면 상품 진영과 같거나 타 진영 구매 토글이 켜져 있어야 한다.
local function factionAllowed(env: Env, playerFaction: any, item: any): boolean
	if type(playerFaction) ~= "string" then
		return false
	end
	return env.Shop.AllowCrossFactionPurchase == true or item.Faction == playerFaction
end

-- 상품이 해금돼 있는가(카탈로그에 있는 상품만). profile 이 없으면 기본 해금만 본다.
-- itemId 는 카탈로그 키(호출자가 findItem 으로 확인한 문자열)다 — 항목 안의 Id 필드에 기대지 않는다.
local function itemUnlocked(item: any, itemId: string, profile: any): boolean
	if item.DefaultUnlocked == true then
		return true
	end
	if type(profile) ~= "table" then
		return false
	end
	local unlocked = profile.Unlocked
	return type(unlocked) == "table" and unlocked[itemId] == true
end

-- 저장된 업그레이드 레벨을 읽는다: 0 이상의 정수가 아니면 0, 최대 레벨을 넘으면 최대 레벨로 자른다(저장값은 바꾸지 않는다).
local function storedLevel(profile: any, monsterId: string, upgradeId: string, maxLevel: number): number
	local upgrades = profile.MonsterUpgrades
	if type(upgrades) ~= "table" then
		return 0
	end
	local perMonster = upgrades[monsterId]
	if type(perMonster) ~= "table" then
		return 0
	end
	local level = perMonster[upgradeId]
	if not isFiniteNumber(level) or level < 0 or level ~= math.floor(level) then
		return 0
	end
	return math.min(level, maxLevel)
end

-- 상품이 해금돼 있는가: 카탈로그에 있고 (DefaultUnlocked 이거나 profile.Unlocked[id] == true). 카탈로그에 없으면 false. profile 이 nil 이면 DefaultUnlocked 만 본다.
-- 프로필에 있어도 카탈로그에 없는 ID(D-032 로 보존된 알 수 없는 ID)는 해금으로 치지 않는다.
function Shop.isUnlocked(env: Env, profile: any?, itemId: any): boolean
	local item = findItem(env, itemId)
	if item == nil then
		return false
	end
	return itemUnlocked(item, itemId :: string, profile)
end

-- 업그레이드 레벨(정수): profile.MonsterUpgrades[monsterId][upgradeId] 가 0 이상의 정수가 아니면 0, 최대 레벨을 넘으면 최대 레벨로 잘라서 돌려준다
-- (설정에서 최대 레벨을 낮춰도 5단계 능력치 계산이 범위를 벗어난 값을 받지 않게). 모르는 괴수/업그레이드/profile nil 이면 0.
function Shop.getUpgradeLevel(env: Env, profile: any?, monsterId: any, upgradeId: any): number
	if type(profile) ~= "table" then
		return 0
	end
	if findMonster(env, monsterId) == nil then
		return 0
	end
	local def = findUpgradeDef(env, upgradeId)
	if def == nil then
		return 0
	end
	return storedLevel(profile, monsterId :: string, upgradeId :: string, maxLevelOf(def))
end

-- 다음 레벨 비용 = max(1, floor(BaseCost × CostGrowth ^ currentLevel + 0.5)). def = Config.Shop.Upgrades[업그레이드ID]. currentLevel 은 0 이상 정수.
-- 레벨이 비정상(음수·NaN)이면 0 으로 본다. 설정이 망가져 계산이 NaN 이 되면 math.huge 를 돌려준다(아무도 살 수 없는 쪽으로 닫는다 —
-- math.max(1, NaN) 이 1 이 되어 공짜에 가깝게 팔리는 것을 막는다).
function Shop.upgradeCost(def: { MaxLevel: number, BaseCost: number, CostGrowth: number }, currentLevel: number): number
	local level = currentLevel
	if not isFiniteNumber(level) or level < 0 then
		level = 0
	end
	local baseCost, growth = def.BaseCost, def.CostGrowth
	if not isFiniteNumber(baseCost) or not isFiniteNumber(growth) then
		return math.huge
	end
	local raw = baseCost * growth ^ level + 0.5
	if raw ~= raw then
		return math.huge
	end
	return math.max(1, math.floor(raw))
end

-- 구매. 검사 순서(고정 — 테스트가 순서를 본다):
--   0) profile == nil → NotLoaded
--   1) itemId 가 문자열이고 카탈로그에 있는가, 아니면 NotFound
--   2) 진영: env.Shop.AllowCrossFactionPurchase 가 true 이거나 item.Faction == playerFaction 이어야 한다(playerFaction nil 이면 항상 WrongFaction), 아니면 WrongFaction
--   3) 이미 해금(기본 해금 포함) → AlreadyOwned
--   4) 가격 = env.Shop.Prices[item.PriceKey] 가 양의 정수가 아니면 NotFound(팔지 않는 상품), profile.Points < 가격 → NotEnough (Info.Price 포함)
--   5) 통과: Schema.spendPoints(profile, 가격) + profile.Unlocked[id] = true → (true, Ok, {Price, ItemId})
-- 반환: (changed: boolean, code, info). changed 는 profile 을 바꿨는지(= code == "Ok").
function Shop.purchase(env: Env, profile: any?, playerFaction: string?, itemId: any): (boolean, string, Info)
	if type(profile) ~= "table" then
		return false, Shop.Code.NotLoaded, {}
	end
	local data: any = profile
	local item = findItem(env, itemId)
	if item == nil then
		return false, Shop.Code.NotFound, {}
	end
	local id = itemId :: string
	if not factionAllowed(env, playerFaction, item) then
		return false, Shop.Code.WrongFaction, {}
	end
	if itemUnlocked(item, id, data) then
		return false, Shop.Code.AlreadyOwned, {}
	end
	local price = priceOf(env, item)
	if price == nil then
		return false, Shop.Code.NotFound, {}
	end
	if balanceOf(data) < price then
		return false, Shop.Code.NotEnough, { Price = price }
	end

	-- 검사가 모두 끝났다. 차감이 거절되면(= 위 검사와 어긋남) 아무것도 바꾸지 않고 포인트 부족으로 돌려준다(spendPoints 는 실패 시 변경이 없다).
	if not env.Schema.spendPoints(data, price) then
		return false, Shop.Code.NotEnough, { Price = price }
	end
	local unlocked = data.Unlocked
	if type(unlocked) ~= "table" then
		unlocked = {}
		data.Unlocked = unlocked
	end
	unlocked[id] = true
	return true, Shop.Code.Ok, { Price = price, ItemId = id }
end

-- 괴수 업그레이드. 검사 순서(고정):
--   0) profile == nil → NotLoaded
--   1) monsterId 가 카탈로그의 Kind == "Monster" 항목이고 upgradeId 가 env.Shop.Upgrades 에 있는가, 아니면 NotFound
--   2) 진영: AllowCrossFactionPurchase 이거나 playerFaction == item.Faction, 아니면 WrongFaction
--   3) 그 괴수를 해금했는가(isUnlocked), 아니면 NotUnlocked
--   4) 현재 레벨(getUpgradeLevel) >= MaxLevel → MaxLevel
--   5) 비용 = upgradeCost(def, 현재 레벨), profile.Points < 비용 → NotEnough (Info.Price)
--   6) 통과: spendPoints + profile.MonsterUpgrades[monsterId][upgradeId] = 현재 레벨 + 1 (테이블이 없으면 만든다. 다른 괴수의 레벨은 건드리지 않는다)
--      → (true, Ok, {Price, NewLevel, MonsterId, UpgradeId})
function Shop.upgrade(
	env: Env,
	profile: any?,
	playerFaction: string?,
	monsterId: any,
	upgradeId: any
): (boolean, string, Info)
	if type(profile) ~= "table" then
		return false, Shop.Code.NotLoaded, {}
	end
	local data: any = profile
	local monster = findMonster(env, monsterId)
	local def = findUpgradeDef(env, upgradeId)
	if monster == nil or def == nil then
		return false, Shop.Code.NotFound, {}
	end
	local monsterKey = monsterId :: string
	local upgradeKey = upgradeId :: string
	if not factionAllowed(env, playerFaction, monster) then
		return false, Shop.Code.WrongFaction, {}
	end
	if not itemUnlocked(monster, monsterKey, data) then
		return false, Shop.Code.NotUnlocked, {}
	end
	local maxLevel = maxLevelOf(def)
	local level = storedLevel(data, monsterKey, upgradeKey, maxLevel)
	if level >= maxLevel then
		return false, Shop.Code.MaxLevel, {}
	end
	local cost = Shop.upgradeCost(def, level)
	if balanceOf(data) < cost then
		return false, Shop.Code.NotEnough, { Price = cost }
	end

	-- 검사가 모두 끝났다(차감이 거절되면 아무것도 바꾸지 않는다 — spendPoints 는 실패 시 변경이 없다)
	if not env.Schema.spendPoints(data, cost) then
		return false, Shop.Code.NotEnough, { Price = cost }
	end
	local upgrades = data.MonsterUpgrades
	if type(upgrades) ~= "table" then
		upgrades = {}
		data.MonsterUpgrades = upgrades
	end
	local perMonster = upgrades[monsterKey]
	if type(perMonster) ~= "table" then
		perMonster = {}
		upgrades[monsterKey] = perMonster
	end
	local newLevel = level + 1
	perMonster[upgradeKey] = newLevel
	return true, Shop.Code.Ok, { Price = cost, NewLevel = newLevel, MonsterId = monsterKey, UpgradeId = upgradeKey }
end

return Shop
