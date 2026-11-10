--!strict
-- [순수] 항공모함의 아군 함선 수리 계획(7b단계 deck-logic). 계약: docs/stages/stage-7b.md §3.2, 결정 D-196~D-199. 서버 VehicleService 의 수리 틱이 쓴다.
-- 사양: "항모는 반경 안의 아군 함선 체력을 주기적으로 수리·회복한다(반경과 회복량은 Config)." — 이 모듈은 "누가 누구를 얼마나 고치는가"만 정한다. 실제 회복(VehicleHealth Attribute 갱신)은 VehicleService.repair 가 한다.
-- 이 모듈은 Roblox 를 모른다(require 금지, 입력 불변·결정적). cfg = Config.Carrier.Repair(하위 표). 설정 오류(키 누락·비유한)는 error, 외부 값(위치·체력)이 유한하지 않으면 그 항목을 건너뛴다.
--
-- ■ 입력 모양(연결부가 VehicleService 의 차량 장부에서 만든다). 입력 순서가 곧 결정 순서다(연결부가 차량 생성 순서로 준다).
--   Carrier = { Key: any(불투명 참조), Faction: string, OwnerUserId: number?, X: number, Z: number }   항모 중심 수평 위치. 살아 있는 항모만 넘긴다.
--   Ship    = { Key: any, Faction: string, OwnerUserId: number?, X: number, Z: number, Health: number, MaxHealth: number, Alive: boolean }   Info.Class == "Ship" 인 모든 함선(항모 포함).
-- ■ isAlly(mode, carrier, ship) → boolean — 아군 판정을 Config 로 바꿀 수 있게 분리한 순수 함수(사양이 '인간끼리 공격 가능'이라 아군이 모호해 군대 진영 전체를 아군으로 본다, D-198).
--     mode == "Faction": carrier.Faction == ship.Faction(소유자·클랜·소유자 유무와 무관). mode == "Owner": 항모와 함선 모두 OwnerUserId 가 있고 같다(소유자 없는 항모는 아무도 안 고친다). 그 밖의 mode 는 error.
-- ■ amountFor(cfg, maxHealth) → number: 틱 한 번의 회복량 = maxHealth × cfg.AmountRatio. maxHealth 가 유한한 양수가 아니면 0. cfg.AmountRatio 가 유한한 양수가 아니면 error.
-- ■ plan(cfg, carriers, ships) → { Order }: Order = { Key: any(함선), Amount: number, Carrier: any(항모 Key) }. 규칙(모두 만족해야 주문이 생긴다):
--     · 항모는 입력 순서로 앞의 cfg.MaxCarriersPerTick 척만, 함선 후보는 입력 순서로 앞의 cfg.MaxShipsConsidered 척만 본다(비용 = 항모 수 × 함선 수 상한). 주문은 항모 순서 → 함선 순서로 만든다.
--     · 함선이 Alive 이고 Health < MaxHealth(가득이면 주문 없음)이고 MaxHealth·Health·X·Z 가 유한. 항모 자신은 cfg.IncludeSelf ~= true 이면 제외(Key 가 같으면 자기 자신). 다른 항모는 포함.
--     · isAlly(cfg.AllyMode, 항모, 함선). 수평 거리 sqrt((dx)^2 + (dz)^2) <= cfg.Radius(경계 포함).
--     · Amount = min(amountFor(cfg, ship.MaxHealth), ship.MaxHealth - ship.Health)(최대 체력 초과 금지). 파괴된 함선(Alive == false 또는 Health <= 0)은 회복 불가.
--     · cfg.AllowStacking ~= true 이면 한 함선은 한 틱에 한 번만(먼저 닿은 항모의 주문만). true 이면 항모마다 주문(같은 함선 Key 가 여러 번 나올 수 있고, 각 주문의 Amount 는 그 시점 남은 부족분(이전 주문을 뺀 값)으로 자른다).
--     · 주문 총수가 cfg.MaxRepairsPerTick 에 닿으면 거기서 멈춘다(입력 순서 뒤쪽은 다음 틱).

local CarrierRepair = {}

export type Carrier = { Key: any, Faction: string, OwnerUserId: number?, X: number, Z: number }
export type Ship = {
	Key: any,
	Faction: string,
	OwnerUserId: number?,
	X: number,
	Z: number,
	Health: number,
	MaxHealth: number,
	Alive: boolean,
}
export type Order = { Key: any, Amount: number, Carrier: any }

CarrierRepair.AllyMode = { Faction = "Faction", Owner = "Owner" }

local function isFinite(value: any): boolean
	return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

local function configNumber(cfg: any, key: string): number
	local value: any = if type(cfg) == "table" then cfg[key] else nil
	if not isFinite(value) then
		error("CarrierRepair: cfg." .. key .. " 는 유한한 숫자여야 한다", 3)
	end
	return value
end

function CarrierRepair.isAlly(mode: string, carrier: Carrier, ship: Ship): boolean
	if mode == CarrierRepair.AllyMode.Faction then
		return carrier.Faction == ship.Faction
	elseif mode == CarrierRepair.AllyMode.Owner then
		return carrier.OwnerUserId ~= nil and carrier.OwnerUserId == ship.OwnerUserId
	end
	error("CarrierRepair.isAlly: 모르는 AllyMode: " .. tostring(mode), 2)
end

function CarrierRepair.amountFor(cfg: any, maxHealth: number): number
	local ratio = configNumber(cfg, "AmountRatio")
	if ratio <= 0 then
		error("CarrierRepair: cfg.AmountRatio 는 양수여야 한다", 2)
	end
	if not isFinite(maxHealth) or maxHealth <= 0 then
		return 0
	end
	return maxHealth * ratio
end

-- 상한 값(0 미만·비정수는 내림해서 0 이상 정수로)
local function limitOf(cfg: any, key: string): number
	return math.max(0, math.floor(configNumber(cfg, key)))
end

function CarrierRepair.plan(cfg: any, carriers: { Carrier }, ships: { Ship }): { Order }
	local radius = configNumber(cfg, "Radius")
	local maxCarriers = limitOf(cfg, "MaxCarriersPerTick")
	local maxShips = limitOf(cfg, "MaxShipsConsidered")
	local maxRepairs = limitOf(cfg, "MaxRepairsPerTick")
	local mode: any = if type(cfg) == "table" then cfg.AllyMode else nil
	if mode ~= CarrierRepair.AllyMode.Faction and mode ~= CarrierRepair.AllyMode.Owner then
		error("CarrierRepair.plan: cfg.AllyMode 는 Faction 또는 Owner 여야 한다", 2)
	end
	configNumber(cfg, "AmountRatio") -- 설정 오류는 대상이 없어도 드러낸다
	local includeSelf = cfg.IncludeSelf == true
	local stacking = cfg.AllowStacking == true

	local orders: { Order } = {}
	local used: { [any]: number } = {} -- 함선 Key → 이번 틱에 이미 계획한 회복량(스태킹 부족분 계산, 비스태킹이면 한 번 표시)
	for carrierIndex = 1, math.min(#carriers, maxCarriers) do
		local carrier = carriers[carrierIndex]
		if isFinite(carrier.X) and isFinite(carrier.Z) then
			for shipIndex = 1, math.min(#ships, maxShips) do
				if #orders >= maxRepairs then
					return orders
				end
				local ship = ships[shipIndex]
				if
					ship.Alive == true
					and ship.Key ~= nil
					and isFinite(ship.Health)
					and isFinite(ship.MaxHealth)
					and isFinite(ship.X)
					and isFinite(ship.Z)
					and ship.Health > 0
					and ship.Health < ship.MaxHealth
					and (includeSelf or ship.Key ~= carrier.Key)
					and CarrierRepair.isAlly(mode, carrier, ship)
					and (stacking or used[ship.Key] == nil)
				then
					local dx, dz = ship.X - carrier.X, ship.Z - carrier.Z
					if math.sqrt(dx * dx + dz * dz) <= radius then
						local missing = ship.MaxHealth - ship.Health - (used[ship.Key] or 0)
						local amount = math.min(CarrierRepair.amountFor(cfg, ship.MaxHealth), missing)
						if amount > 0 then
							used[ship.Key] = (used[ship.Key] or 0) + amount
							table.insert(orders, { Key = ship.Key, Amount = amount, Carrier = carrier.Key })
						end
					end
				end
			end
		end
	end
	return orders
end

return CarrierRepair
