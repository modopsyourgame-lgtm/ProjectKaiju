--!strict
-- [순수] 차량 개조 장부(10b단계 bm-logic): 차량 인스턴스에 붙은 개조 기록. 계약: docs/stages/stage-10b.md §3.4, 결정 D-273.
-- 사양: "개조는 그 차량 인스턴스에 붙고, 차량이 사라지면 함께 사라진다." 서버 ModService 가 서버 메모리에 장부 하나를 두고 VehicleService.Despawned·Destroyed 에서 그 차량의 기록을 지운다(소모된 파밍 부품은 돌려주지 않는다).
-- 이 모듈은 Roblox 를 모른다(require 금지). Ledger 는 **제자리에서 바뀌는** 상태 객체다: add/remove 만 그것을 바꾼다. 차량 키 vehicleKey 는 문자열(서비스가 차량 인스턴스마다 붙이는 서버 내부 번호 "V<번호>", 클라이언트에는 노출하지 않는다). 외부 값은 오류 없이 코드로 돌려준다.
-- registry = Data/Mods(List·Info).
--
-- ■ new() → Ledger.
-- ■ add(registry, ledger, vehicleKey, modId, entry) → Code: entry = { Source: "Unlocked"|"Farmed", Option: string? }(Option = 무기 거치의 차량 무기 ID). 순서 BadKey(vehicleKey 가 비어 있지 않은 문자열이 아님) → BadMod(modId 가 문자열이 아니거나 registry.Info 에 없음) →
--     BadSource(entry.Source 가 둘 중 하나가 아님) → Already(그 차량에 그 개조가 이미 있다 — 한 차량에 종류별 1개) → Ok. Ok 가 아니면 장부는 그대로다.
-- ■ has(ledger, vehicleKey, modId) → boolean. get(ledger, vehicleKey, modId) → Entry?(복사본: { Source, Option }).
-- ■ list(registry, ledger, vehicleKey) → { string }: 그 차량의 개조 ID 를 registry.List 순서로(Data/Mods.List 에 없는 것은 나오지 않는다). 차량 기록이 없으면 빈 목록.
-- ■ remove(ledger, vehicleKey) → { string }: 그 차량의 기록을 통째로 지우고 지운 개조 ID 를 사전순으로 돌려준다(없으면 빈 목록 — 두 번 불러도 안전하다).
-- ■ vehicleCount(ledger) → number: 개조가 하나라도 붙은 차량 수. modCount(ledger) → number: 전체 개조 개수. keys(ledger) → { string }: 차량 키 사전순 복사본.

local ModLedger = {}

export type Entry = { Source: string, Option: string? }
export type Ledger = { [string]: any } -- 불투명 상태 객체(내부 구조는 구현자가 정한다)

ModLedger.Code = { Ok = "Ok", BadKey = "BadKey", BadMod = "BadMod", BadSource = "BadSource", Already = "Already" }
ModLedger.Source = { Unlocked = "Unlocked", Farmed = "Farmed" } -- FarmSummon.SourceKind 와 같은 문자열

local function vehiclesOf(ledger: Ledger): { [string]: { [string]: Entry } }
	return (ledger :: any).Vehicles
end

local function isKey(value: any): boolean
	return type(value) == "string" and #value >= 1
end

local function sortedKeys(tbl: { [string]: any }): { string }
	local list: { string } = {}
	for key in tbl do
		table.insert(list, key)
	end
	table.sort(list)
	return list
end

function ModLedger.new(): Ledger
	return { Vehicles = {} }
end

function ModLedger.add(registry: any, ledger: Ledger, vehicleKey: any, modId: any, entry: any): string
	local code = ModLedger.Code
	if not isKey(vehicleKey) then
		return code.BadKey
	end
	if type(modId) ~= "string" or type(registry.Info[modId]) ~= "table" then
		return code.BadMod
	end
	local source = if type(entry) == "table" then entry.Source else nil
	if source ~= ModLedger.Source.Unlocked and source ~= ModLedger.Source.Farmed then
		return code.BadSource
	end
	local vehicles = vehiclesOf(ledger)
	local mods = vehicles[vehicleKey]
	if mods ~= nil and mods[modId] ~= nil then
		return code.Already
	end
	if mods == nil then
		mods = {}
		vehicles[vehicleKey] = mods
	end
	mods[modId] = { Source = source, Option = if type(entry.Option) == "string" then entry.Option else nil }
	return code.Ok
end

function ModLedger.has(ledger: Ledger, vehicleKey: any, modId: any): boolean
	if type(vehicleKey) ~= "string" or type(modId) ~= "string" then
		return false
	end
	local mods = vehiclesOf(ledger)[vehicleKey]
	return mods ~= nil and mods[modId] ~= nil
end

function ModLedger.get(ledger: Ledger, vehicleKey: any, modId: any): Entry?
	if type(vehicleKey) ~= "string" or type(modId) ~= "string" then
		return nil
	end
	local mods = vehiclesOf(ledger)[vehicleKey]
	local entry = if mods ~= nil then mods[modId] else nil
	if entry == nil then
		return nil
	end
	return { Source = entry.Source, Option = entry.Option }
end

function ModLedger.list(registry: any, ledger: Ledger, vehicleKey: any): { string }
	local result: { string } = {}
	if type(vehicleKey) ~= "string" then
		return result
	end
	local mods = vehiclesOf(ledger)[vehicleKey]
	if mods == nil then
		return result
	end
	for _, modId in registry.List do
		if mods[modId] ~= nil then
			table.insert(result, modId)
		end
	end
	return result
end

function ModLedger.remove(ledger: Ledger, vehicleKey: any): { string }
	if type(vehicleKey) ~= "string" then
		return {}
	end
	local vehicles = vehiclesOf(ledger)
	local mods = vehicles[vehicleKey]
	if mods == nil then
		return {}
	end
	vehicles[vehicleKey] = nil
	return sortedKeys(mods)
end

function ModLedger.vehicleCount(ledger: Ledger): number
	local total = 0
	for _ in vehiclesOf(ledger) do
		total += 1
	end
	return total
end

function ModLedger.modCount(ledger: Ledger): number
	local total = 0
	for _, mods in vehiclesOf(ledger) do
		for _ in mods do
			total += 1
		end
	end
	return total
end

function ModLedger.keys(ledger: Ledger): { string }
	return sortedKeys(vehiclesOf(ledger))
end

return ModLedger
