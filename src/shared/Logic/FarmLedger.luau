--!strict
-- [순수] 파밍 장부(파밍한 민간 차량 권리·개조 부품) 규칙(10a단계 farm-logic). 계약: docs/stages/stage-10a.md §3.3, 결정 D-249·D-250.
-- 사양: "맵의 집에서 파밍한 것은 잃으면(사망, 진영 전환, 차량 파괴) 사라진다. 포인트로 해금한 것은 언제든 다시 꺼내 쓸 수 있다." — 장부는 서버 메모리에만 있고(프로필 스키마 불변) 해금(영구)과 무관하다.
-- 무기는 장부에 없다(4단계 Loadout 이 출처 Farmed 로 들고 있고 사망·진영 전환 때 WeaponService 가 지운다).
-- 이 모듈은 Roblox 를 모른다(require 금지). Ledger 는 **제자리에서 바뀌는** 상태다(Loadout 과 같은 방식): add/consume/clear 가 표를 바꾸고 코드·개수를 돌려준다. 외부 값은 오류 없이 코드로.
--
-- ■ Ledger = { Vehicles: { [Id]: number }, Mods: { [Id]: number }, Epoch: number }. 개수는 항상 1 이상 정수(0 이 되면 키를 지운다). Epoch = 세대 번호(newLedger 는 1, clear 가 1 올린다).
--   Epoch 는 "사망 전에 소환한 파밍 차량이 나중에 파괴되어 새 삶의 같은 차량 권리를 지우는" 일을 막는다: 파밍 소환 때 차량에 Attr.VehicleFarmed = Epoch 를 달고, 파괴 때 같은 Epoch 일 때만 권리를 지운다.
-- ■ newLedger() → Ledger.
-- ■ add(cfg, ledger, kind, id) → Code: kind ∈ {"Vehicle", "Mod"}. 순서 BadKind(kind 가 그 둘이 아님) → BadId(id 가 비어 있지 않은 문자열이 아님) → Full(이미 개수 >= cfg.Loot.MaxPerItem, 변경 없음) → Ok(개수 +1).
--     (Unknown ID 판정은 연결부가 한다 — 이 모듈은 어떤 ID 가 유효한지 모른다. 굴림 표가 이미 유효한 것만 낸다.)
-- ■ count(ledger, kind, id) → number: 없으면 0. kind 가 모르는 값이면 0.
-- ■ hasVehicle(ledger, id) → boolean: count(Vehicle) >= 1.
-- ■ consume(ledger, kind, id, epoch) → boolean: epoch ~= nil 이고 ledger.Epoch 와 다르면 false(낡은 세대). 개수 >= 1 이면 1 줄이고(0 이면 키 삭제) true, 아니면 false.
--     epoch 가 nil 이면 세대를 보지 않는다(10b 부품 설치처럼 지금 세대의 권리를 쓰는 호출).
-- ■ clear(ledger) → number: 모든 항목을 지우고 Epoch 를 1 올린다. 지운 항목 개수 합(차량 + 부품, 개수 기준)을 돌려준다(0 이어도 Epoch 는 오른다).
-- ■ snapshot(ledger) → { Vehicles: { [Id]: number }, Mods: { [Id]: number } }: 깊은 복사(원본을 바꿔도 영향 없음). Epoch 는 넣지 않는다(클라이언트는 몰라도 된다).
-- ■ counts(ledger) → (vehicleCounts, modCounts): 굴림 제외 규칙(FarmLoot.excludedIds)에 넘기는 복사본.

local FarmLedger = {}

export type Ledger = { Vehicles: { [string]: number }, Mods: { [string]: number }, Epoch: number }

FarmLedger.Code = { Ok = "Ok", BadKind = "BadKind", BadId = "BadId", Full = "Full" }
FarmLedger.Kind = { Vehicle = "Vehicle", Mod = "Mod" }

local function isFinite(value: any): boolean
	return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

-- kind → 그 표(모르는 kind 면 nil)
local function bucketOf(ledger: Ledger, kind: any): { [string]: number }?
	if kind == FarmLedger.Kind.Vehicle then
		return ledger.Vehicles
	elseif kind == FarmLedger.Kind.Mod then
		return ledger.Mods
	end
	return nil
end

function FarmLedger.newLedger(): Ledger
	return { Vehicles = {}, Mods = {}, Epoch = 1 }
end

function FarmLedger.add(cfg: any, ledger: Ledger, kind: any, id: any): string
	local code = FarmLedger.Code
	local bucket = bucketOf(ledger, kind)
	if bucket == nil then
		return code.BadKind
	end
	if type(id) ~= "string" or id == "" then
		return code.BadId
	end
	local loot: any = if type(cfg) == "table" then cfg.Loot else nil
	local maxPerItem: any = if type(loot) == "table" then loot.MaxPerItem else nil
	if not isFinite(maxPerItem) then
		error("FarmLedger: cfg.Loot.MaxPerItem 은 유한한 숫자여야 한다", 2)
	end
	local current = bucket[id] or 0
	if current >= maxPerItem then
		return code.Full
	end
	bucket[id] = current + 1
	return code.Ok
end

function FarmLedger.count(ledger: Ledger, kind: any, id: any): number
	local bucket = bucketOf(ledger, kind)
	if bucket == nil or type(id) ~= "string" then
		return 0
	end
	return bucket[id] or 0
end

function FarmLedger.hasVehicle(ledger: Ledger, id: any): boolean
	return FarmLedger.count(ledger, FarmLedger.Kind.Vehicle, id) >= 1
end

function FarmLedger.consume(ledger: Ledger, kind: any, id: any, epoch: number?): boolean
	if epoch ~= nil and epoch ~= ledger.Epoch then
		return false -- 낡은 세대(이미 정리된 권리)
	end
	local bucket = bucketOf(ledger, kind)
	if bucket == nil or type(id) ~= "string" then
		return false
	end
	local current = bucket[id] or 0
	if current < 1 then
		return false
	end
	if current == 1 then
		bucket[id] = nil
	else
		bucket[id] = current - 1
	end
	return true
end

function FarmLedger.clear(ledger: Ledger): number
	local removed = 0
	for _, bucket in { ledger.Vehicles, ledger.Mods } do
		for id, amount in bucket do
			removed += amount
			bucket[id] = nil
		end
	end
	ledger.Epoch += 1
	return removed
end

function FarmLedger.snapshot(ledger: Ledger): { Vehicles: { [string]: number }, Mods: { [string]: number } }
	return { Vehicles = table.clone(ledger.Vehicles), Mods = table.clone(ledger.Mods) }
end

function FarmLedger.counts(ledger: Ledger): ({ [string]: number }, { [string]: number })
	return table.clone(ledger.Vehicles), table.clone(ledger.Mods)
end

return FarmLedger
