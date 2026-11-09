--!strict
-- [순수] 무기 로드아웃(소지 목록·출처·장착 슬롯) 규칙(4단계 combat-logic). 계약: docs/stages/stage-4.md §3.4.
-- 사양 연결: "군대: 기본 지급 소총" "민간인: 무기는 파밍하거나 포인트로 해금(언제든 다시 꺼내 쓴다), 잃으면 — 사망·진영 전환 — 사라진다".
-- 설정(Config.Combat)·무기 레지스트리(Data/Weapons)·해금 여부는 인자로 받는다. 이 모듈은 무기 한 자루의 탄약 상태를 모른다: Entry.Slot 은 WeaponRules.Slot 을 담는 불투명 값이고,
-- 새 소지품의 슬롯은 호출자가 넘긴 makeSlot(weaponId) 로 만든다(= WeaponRules.newSlot 을 감싼 함수).
--
-- ■ 상태는 호출자(WeaponService)가 소유한다. rebuild 는 새 State 를 돌려주고, give / removeBySource / equip 은 State 를 **제자리에서 바꾸고** 코드·개수를 돌려준다.
-- ■ 슬롯 순서: Entries 는 항상 Registry.Info[id].Sort 오름차순(같으면 무기 ID 사전순)이고 빈틈이 없다(슬롯 번호 = 배열 인덱스, 1 부터). 삽입·삭제 때 Equipped 는 **같은 무기를 계속 가리키도록** 보정한다
--   (장착 무기가 지워지면 가장 가까운 남은 슬롯(같은 인덱스 → 앞쪽), 남은 것이 없으면 nil).
-- ■ rebuild(cfg, registry, faction, isUnlocked, makeSlot): 스폰마다 호출. 대상 = cfg.Loadout.Defaults[faction] 의 무기(출처 Default) + Registry.Info[id].Faction == faction 이고
--   Info.ItemId ~= nil 이며 isUnlocked(ItemId) 가 true 인 무기(출처 Unlocked). 같은 무기가 둘이면 Default 가 이긴다. 레지스트리에 없는 ID 는 건너뛴다. 정렬 후 cfg.MaxSlots 를 넘는 뒤쪽은 버린다.
--   괴수·진영 nil·모르는 진영은 빈 상태. Equipped = cfg.Loadout.AutoEquipOnSpawn 이고 Entries 가 있으면 1, 아니면 nil.
-- ■ give(cfg, registry, state, weaponId, source, makeSlot) 코드: Unknown(레지스트리에 없음) → BadSource(Names.WeaponSource 가 아님) → Duplicate(이미 있음, 변경 없음) → Full(슬롯 상한) → Ok.
--   예외: 이미 있는 항목의 출처가 Farmed 이고 새 출처가 Unlocked/Default 면 출처만 새 출처로 올리고(슬롯·탄약·장착 그대로) Ok(해금 무기가 clearFarmed 로 지워지지 않게).
--   Ok 이고 Equipped 가 nil 이었으면 새 무기를 장착(첫 무기를 얻으면 바로 든다).
-- ■ removeBySource(state, source): 그 출처의 항목을 모두 지우고 개수를 돌려준다(Farmed 정리 — 사망·진영 전환). Equipped 보정은 위 규칙.
-- ■ equip(state, index): BadSlot(정수가 아니거나 1..#Entries 밖) → Ok. 이미 장착 중인 슬롯도 Ok(변화 없음).

local Loadout = {}

export type Entry = { WeaponId: string, Source: string, Slot: any }
export type State = { Entries: { Entry }, Equipped: number? }

export type Registry = {
	List: { string },
	Info: { [string]: { Faction: string?, ItemId: string?, Sort: number } },
}

export type Cfg = {
	MaxSlots: number,
	Loadout: { Defaults: { [string]: { string } }, AutoEquipOnSpawn: boolean },
}

Loadout.Code = {
	Ok = "Ok",
	Unknown = "Unknown",
	BadSource = "BadSource",
	Duplicate = "Duplicate",
	Full = "Full",
	BadSlot = "BadSlot",
}

-- 출처 문자열(Names.WeaponSource 와 같은 값. 순수 모듈은 Names 를 require 할 수 없어서 따로 두고 combat_config.spec 가 같은지 검사한다).
Loadout.Sources = { "Default", "Unlocked", "Farmed" }

function Loadout.newState(): State
	return { Entries = {}, Equipped = nil }
end

-- 슬롯 정렬 키: Registry.Info[id].Sort 오름차순, 같으면 무기 ID 사전순. a 가 b 보다 앞이면 true.
local function sortsBefore(registry: Registry, a: string, b: string): boolean
	local sortA = registry.Info[a].Sort
	local sortB = registry.Info[b].Sort
	if sortA ~= sortB then
		return sortA < sortB
	end
	return a < b
end

local function isSource(source: any): boolean
	return table.find(Loadout.Sources, source) ~= nil
end

function Loadout.rebuild(
	cfg: Cfg,
	registry: Registry,
	faction: string?,
	isUnlocked: (itemId: string) -> boolean,
	makeSlot: (weaponId: string) -> any
): State
	local state = Loadout.newState()
	if faction == nil then
		return state
	end
	local defaults = cfg.Loadout.Defaults[faction]
	if defaults == nil then
		return state
	end

	-- 후보 모으기: 기본 지급 → 해금(같은 무기가 둘이면 Default 가 이긴다)
	local sources: { [string]: string } = {}
	local candidates: { string } = {}
	for _, weaponId in defaults do
		if registry.Info[weaponId] ~= nil and sources[weaponId] == nil then
			sources[weaponId] = "Default"
			table.insert(candidates, weaponId)
		end
	end
	for _, weaponId in registry.List do
		local info = registry.Info[weaponId]
		if info ~= nil and sources[weaponId] == nil and info.Faction == faction then
			local itemId = info.ItemId
			if itemId ~= nil and isUnlocked(itemId) == true then
				sources[weaponId] = "Unlocked"
				table.insert(candidates, weaponId)
			end
		end
	end

	-- 정렬 후 슬롯 상한을 넘는 뒤쪽은 버린다
	table.sort(candidates, function(a, b)
		return sortsBefore(registry, a, b)
	end)
	for index, weaponId in candidates do
		if index > cfg.MaxSlots then
			break
		end
		table.insert(state.Entries, { WeaponId = weaponId, Source = sources[weaponId], Slot = makeSlot(weaponId) })
	end
	if cfg.Loadout.AutoEquipOnSpawn and #state.Entries > 0 then
		state.Equipped = 1
	end
	return state
end

function Loadout.give(
	cfg: Cfg,
	registry: Registry,
	state: State,
	weaponId: string,
	source: string,
	makeSlot: (weaponId: string) -> any
): string
	if type(weaponId) ~= "string" or registry.Info[weaponId] == nil then
		return Loadout.Code.Unknown
	end
	if not isSource(source) then
		return Loadout.Code.BadSource
	end
	local existingIndex = Loadout.indexOf(state, weaponId)
	if existingIndex ~= nil then
		-- 파밍(Farmed)으로 들고 있던 무기를 해금/기본 지급으로 또 얻으면 출처만 올려 준다(탄약·슬롯·장착은 그대로).
		-- 그래야 clearFarmed 가 포인트로 해금한 무기까지 지우지 않는다. 그 밖의 중복(같은 출처, 해금 → 파밍 등)은 변경 없이 Duplicate.
		local entry = state.Entries[existingIndex]
		if entry.Source == "Farmed" and source ~= "Farmed" then
			entry.Source = source
			return Loadout.Code.Ok
		end
		return Loadout.Code.Duplicate
	end
	if #state.Entries >= cfg.MaxSlots then
		return Loadout.Code.Full
	end

	-- 정렬 위치에 끼워 넣는다
	local insertAt = #state.Entries + 1
	for index, entry in state.Entries do
		if sortsBefore(registry, weaponId, entry.WeaponId) then
			insertAt = index
			break
		end
	end
	table.insert(state.Entries, insertAt, { WeaponId = weaponId, Source = source, Slot = makeSlot(weaponId) })

	local equipped = state.Equipped
	if equipped == nil then
		state.Equipped = insertAt -- 첫 무기를 얻으면 바로 든다
	elseif equipped >= insertAt then
		state.Equipped = equipped + 1 -- 같은 무기를 계속 가리키게
	end
	return Loadout.Code.Ok
end

function Loadout.removeBySource(state: State, source: string): number
	local kept: { Entry } = {}
	local equipped = state.Equipped
	local keptBeforeEquipped = 0 -- 장착 슬롯보다 앞에서 남은 항목 수
	local equippedKept = false
	for index, entry in state.Entries do
		if entry.Source ~= source then
			table.insert(kept, entry)
			if equipped ~= nil then
				if index < equipped then
					keptBeforeEquipped += 1
				elseif index == equipped then
					equippedKept = true
				end
			end
		end
	end
	local removed = #state.Entries - #kept
	if removed == 0 then
		return 0
	end

	state.Entries = kept
	if equipped == nil then
		return removed
	end
	if equippedKept or keptBeforeEquipped + 1 <= #kept then
		-- 장착 무기가 남았으면 그 무기, 지워졌으면 그 자리로 밀려 들어온 뒤쪽 슬롯
		state.Equipped = keptBeforeEquipped + 1
	elseif keptBeforeEquipped >= 1 then
		state.Equipped = keptBeforeEquipped -- 뒤쪽이 없으면 앞쪽 슬롯
	else
		state.Equipped = nil
	end
	return removed
end

function Loadout.equip(state: State, index: any): string
	if type(index) ~= "number" or index ~= math.floor(index) or index < 1 or index > #state.Entries then
		return Loadout.Code.BadSlot
	end
	state.Equipped = index
	return Loadout.Code.Ok
end

-- 무기 ID 의 슬롯 번호(없으면 nil).
function Loadout.indexOf(state: State, weaponId: string): number?
	for index, entry in state.Entries do
		if entry.WeaponId == weaponId then
			return index
		end
	end
	return nil
end

-- 장착 중인 항목(없으면 nil).
function Loadout.equipped(state: State): Entry?
	local index = state.Equipped
	if index == nil then
		return nil
	end
	return state.Entries[index]
end

return Loadout
