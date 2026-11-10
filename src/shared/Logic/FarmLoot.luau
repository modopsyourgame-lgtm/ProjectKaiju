--!strict
-- [순수] 파밍 획득 표 굴림(10a단계 farm-logic). 계약: docs/stages/stage-10a.md §3.2, 결정 D-248.
-- 사양: "무기, 민간 차량(임시 2종), 개조 부품은 두 가지 방법으로 얻는다. 맵의 집에서 파밍한 것은 …" — 무엇이 얼마나 자주 나오는지는 Config.Farm.Loot(가중치 표)가 정하고, 난수는 서버가 주입한다.
-- 이 모듈은 Roblox 를 모른다(require 금지, 입력 불변·결정적). 난수는 rand: () -> number(0 이상 1 미만)를 인자로 받는다(서버는 Random:NextNumber, 시험은 고정 열).
--
-- ■ Entry = { Id: string, Kind: string("Weapon" | "Vehicle" | "Mod"), Weight: number, Sort: number }
-- ■ entries(cfg, items) → { Entry }: cfg = Config.Farm.Loot(Weights 표), items = UnlockCatalog.Items(상품 ID → { Kind, Sort, … }). Weights 의 모든 키가 items 에 있고 Kind 가 위 셋 중 하나이고 가중치가 양의 정수여야 한다 — 아니면 error(설정 오류).
--     정렬 = Kind 순서(Weapon, Vehicle, Mod) → Sort 오름차순 → Id 사전순(결정적). Weights 에 없는 상품은 나오지 않는다.
-- ■ excludedIds(cfg, entries, owned) → { [Id]: true }: 이번 굴림에서 뺄 상품. owned = { Unlocked: { [Id]: boolean }, WeaponIds: { string }(지금 소지품의 무기 ID), WeaponSlotsFull: boolean, VehicleCounts: { [Id]: number }, ModCounts: { [Id]: number } }.
--     · 해금한 상품(Unlocked[Id] == true)은 Kind 와 무관하게 뺀다(해금이 파밍을 승격 — 파밍해도 얻을 것이 없다).
--     · Weapon: WeaponIds 에 있거나 WeaponSlotsFull 이면 뺀다(Loadout.give 가 Duplicate/Full 로 거절할 것이므로).
--     · Vehicle/Mod: 각각 VehicleCounts[Id]·ModCounts[Id] >= cfg.MaxPerItem 이면 뺀다(없으면 0).
-- ■ roll(entries, rand, excluded) → Entry?: excluded(nil 가능)에 없는 항목들의 가중치 합 > 0 이면 rand() × 합 로 가중 추첨(앞에서부터 누적, 경계 = 누적합 < 값 이면 다음 칸이라 값이 정확히 누적합이면 다음 항목), 합이 0 이면 nil.
--     rand() 는 항목이 있을 때 정확히 한 번만 부른다(없으면 부르지 않는다). rand 결과가 [0, 1) 밖이면 가장 가까운 끝으로 잘라 쓴다(NaN 이면 error).
-- ■ force(entries, itemId, excluded) → Entry?: Debug.Farm.ForceItemId 용. entries 에 itemId 가 있고 excluded 에 없으면 그 항목, 아니면 nil.

local FarmLoot = {}

export type Entry = { Id: string, Kind: string, Weight: number, Sort: number }
export type Owned = {
	Unlocked: { [string]: boolean },
	WeaponIds: { string },
	WeaponSlotsFull: boolean,
	VehicleCounts: { [string]: number },
	ModCounts: { [string]: number },
}

-- Data/Unlocks Kind 문자열과 같다(farm_config.spec 가 일치를 검사)
FarmLoot.Kinds = { "Weapon", "Vehicle", "Mod" }

local function isFinite(value: any): boolean
	return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

local function kindRank(kind: any): number?
	for index, name in FarmLoot.Kinds do
		if name == kind then
			return index
		end
	end
	return nil
end

function FarmLoot.entries(cfg: any, items: { [string]: any }): { Entry }
	local weights: any = if type(cfg) == "table" then cfg.Weights else nil
	if type(weights) ~= "table" then
		error("FarmLoot: cfg.Weights 표가 없다", 2)
	end
	local list: { Entry } = {}
	local rank: { [string]: number } = {}
	for id, weight in weights do
		if type(id) ~= "string" then
			error("FarmLoot: Weights 의 키는 상품 ID 문자열이어야 한다", 2)
		end
		local item = items[id]
		if type(item) ~= "table" then
			error("FarmLoot: Weights 의 상품이 Unlocks 에 없다: " .. id, 2)
		end
		local kindIndex = kindRank(item.Kind)
		if kindIndex == nil then
			error("FarmLoot: 상품 종류가 Weapon/Vehicle/Mod 가 아니다: " .. id, 2)
		end
		if not isFinite(weight) or weight <= 0 or weight ~= math.floor(weight) then
			error("FarmLoot: 가중치는 양의 정수여야 한다: " .. id, 2)
		end
		if not isFinite(item.Sort) then
			error("FarmLoot: 상품 Sort 는 유한한 숫자여야 한다: " .. id, 2)
		end
		rank[id] = kindIndex
		table.insert(list, { Id = id, Kind = item.Kind, Weight = weight, Sort = item.Sort })
	end
	table.sort(list, function(a, b)
		if rank[a.Id] ~= rank[b.Id] then
			return rank[a.Id] < rank[b.Id]
		end
		if a.Sort ~= b.Sort then
			return a.Sort < b.Sort
		end
		return a.Id < b.Id
	end)
	return list
end

function FarmLoot.excludedIds(cfg: any, entries: { Entry }, owned: Owned): { [string]: boolean }
	local maxPerItem: any = if type(cfg) == "table" then cfg.MaxPerItem else nil
	if not isFinite(maxPerItem) then
		error("FarmLoot: cfg.MaxPerItem 은 유한한 숫자여야 한다", 2)
	end
	local unlocked: { [string]: boolean } = owned.Unlocked or {}
	local held: { [string]: boolean } = {}
	for _, weaponId in owned.WeaponIds or {} do
		held[weaponId] = true
	end
	local vehicleCounts = owned.VehicleCounts or {}
	local modCounts = owned.ModCounts or {}

	local excluded: { [string]: boolean } = {}
	for _, entry in entries do
		local id = entry.Id
		if unlocked[id] == true then
			excluded[id] = true
		elseif entry.Kind == "Weapon" then
			if held[id] == true or owned.WeaponSlotsFull == true then
				excluded[id] = true
			end
		elseif entry.Kind == "Vehicle" then
			if (vehicleCounts[id] or 0) >= maxPerItem then
				excluded[id] = true
			end
		elseif entry.Kind == "Mod" then
			if (modCounts[id] or 0) >= maxPerItem then
				excluded[id] = true
			end
		end
	end
	return excluded
end

function FarmLoot.roll(entries: { Entry }, rand: () -> number, excluded: { [string]: boolean }?): Entry?
	local skip: { [string]: boolean } = excluded or {}
	local total = 0
	local last: Entry? = nil
	for _, entry in entries do
		if skip[entry.Id] ~= true then
			total += entry.Weight
			last = entry
		end
	end
	if total <= 0 or last == nil then
		return nil
	end

	local value = rand()
	if value ~= value then
		error("FarmLoot: rand() 가 NaN 을 돌려줬다", 2)
	end
	local target = value * total -- [0, 1) 밖이면 앞·뒤 끝 항목으로 자연히 잘린다
	local cumulative = 0
	for _, entry in entries do
		if skip[entry.Id] ~= true then
			cumulative += entry.Weight
			if target < cumulative then
				return entry
			end
		end
	end
	return last -- rand 가 1 로 잘린 경우(target == total)
end

function FarmLoot.force(entries: { Entry }, itemId: string, excluded: { [string]: boolean }?): Entry?
	if excluded ~= nil and excluded[itemId] == true then
		return nil
	end
	for _, entry in entries do
		if entry.Id == itemId then
			return entry
		end
	end
	return nil
end

return FarmLoot
