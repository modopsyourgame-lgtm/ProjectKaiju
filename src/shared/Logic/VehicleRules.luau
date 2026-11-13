--!strict
-- [순수] 차량 공통 규칙(6a단계 vehicle-logic). 계약: docs/stages/stage-6a.md §3.1, 결정 D-129~D-140. 서버 VehicleService 가 Roblox 사실(Player·좌석·패드·차량 위치)을 아래 순수 값으로 바꿔 넘긴다.
-- 사양: "소환 규칙: 플레이어마다 가장 최근에 소환한 차량 1대만 남고 이전 소환 차량은 디스폰된다. 예외로 항공모함은 이 규칙으로 사라지지 않는다." "맵에 기본 스폰된 차량은 소환 규칙과 무관하다."
--       "군 차량에 민간인이 탈 수 있고, 민간 차량에 군인이 탈 수 있다." "지상 차량과 항공기는 기지에서 소환한다." "서버 권한: 소환은 서버에서만 확정한다."
-- 이 모듈은 Roblox 를 모른다. 설정은 cfg = Config.Vehicle(섹션 전체), 레지스트리는 registry = Data/Vehicles(`{ List, Classes, PadKinds, Info }`)를 인자로 받는다(require 금지).
-- 위치는 { x, y, z } / { x, z } 순수 테이블, 시각은 now(서버 시각 초). 입력 테이블은 바꾸지 않는다. 외부 값(리모트 인자·Attribute)은 오류 대신 코드/nil 로 처리하고, 설정 오류(cfg 키 누락·숫자 아님)는 error 로 드러낸다.
--
-- checkSummon 검사 순서(첫 실패에서 멈춘다 — VehicleRules.Code 값):
--   1) Invalid        VehicleId 가 문자열이 아니거나 registry.Info 에 없다
--   2) Disabled       cfg.Summon.EnabledClasses[Info.Class] ~= true (6a 는 Ground 만)
--   3) WrongFaction   Faction 이 nil 이거나, cfg.Summon.SummonFactions[Faction] ~= true, 또는 Info.Faction ~= Faction (민간 차량은 6a 에서 SummonFactions.Civilian = false 라 여기서 걸린다)
--   4) NotAlive       Alive == false (사망·부활 대기·스폰 단계가 Alive 가 아님)
--   5) NotReady       Ready == false (스폰 게이트가 닫혔거나 맵 계획이 없다)
--   6) NotUnlocked    Unlocked == false (서버가 ShopService.isUnlocked 로 확인한 값)
--   7) Cooldown       LastSummonAt ~= nil 이고 Now - LastSummonAt < cfg.Summon.Cooldown
--   8) NoPad / PadBusy  pickPad 규칙(아래)
--   9) LimitReached   LiveCount - ReplacedCount >= cfg.Summon.MaxTotalVehicles (새 차량이 대체하는 이전 차량 몫을 뺀 뒤 비교)
-- 통과하면 (Ok, 선택된 패드).
--
-- (7a 추가 — 위 6a 규칙을 바꾸지 않는다. 계약: docs/stages/stage-7a.md §3.5, 결정 D-172·D-179·D-183)
--   · 패드 종류별 소환 범위: 8) 의 범위 = rangeFor(cfg, kind) = cfg.Summon.RangeByKind[kind] 가 유한한 숫자면 그 값, 없으면(RangeByKind 자체가 없어도) cfg.Summon.Range. 다른 종류의 범위는 서로 영향이 없다.
--     함선 소환 지점(해군기지 ShipSpawns, 종류 "Ship")은 앞바다에 있어 기본 Range 로는 부두에서 닿지 않으므로 Ship 만 더 크다(Config.Vehicle.Summon.RangeByKind). pickPad(소환 창 스냅샷의 Pads 상태 포함)가 이 범위를 쓴다.
--   · 함선 하차 위치: deckExitCandidates — 좌석 곁 갑판 위 후보(물에 빠지지 않게). 지상 차량용 exitCandidates 는 그대로다.
--
-- (7b 추가 — 위 6a·7a 규칙을 바꾸지 않는다. 계약: docs/stages/stage-7b.md §3.3, 결정 D-188~D-191. 구현자는 이 머리말이 정본이다. 갑판 필드가 없는 입력(Pad.Deck 없음 등)은 모두 7a 와 똑같이 동작해야 한다)
--   · 갑판 패드: Pad 에 선택 필드 { Y, Deck, Carrier, Moving, Range, MaxVerticalGap } 가 있으면 그 패드는 항모 갑판 항공 패드다(Kind = "Air", 연결부가 CarrierDeck.worldPads 로 만든다). Y = 소환 높이(갑판 윗면 + 패드 두께, 월드 Y),
--     Carrier = 항모 식별자, Moving = 항모가 너무 빨라 지금은 못 쓴다, Range = 이 패드만의 소환 범위(없으면 rangeFor), MaxVerticalGap = 플레이어 루트와 패드 높이 차 허용(CarrierDeck.worldPads 가 Config.Carrier.Deck 값을 실어 보낸다). 점 Point 에는 선택 필드 { y, Id } — y = 플레이어 루트 높이(없으면 높이 검사 생략), Id = 항모 선체 점의 항모 식별자.
--   · pickPad(…, opts?) 의 opts = { ExcludeDeck: boolean? }. 후보 조건(갑판 패드만 추가): Moving ~= true ∧ 수평 거리 <= (pad.Range 또는 rangeFor) ∧ (pad.Y 와 playerPos.y 와 pad.MaxVerticalGap 이 모두 있으면 |pad.Y - playerPos.y| <= pad.MaxVerticalGap, 하나라도 없으면 높이 검사 생략).
--     opts.ExcludeDeck == true 이면 갑판 패드는 후보가 아니다(Size == "Oversized" 소환). 점유 판정: pad.Carrier ~= nil 이고 vehicle.Id == pad.Carrier 인 점(= 그 갑판의 항모 선체)은 점유로 보지 않는다(항모 자신의 Hull 이 자기 갑판 패드를 막지 않게). 다른 차량·다른 항모 선체는 그대로 점유 규칙.
--   · Size 규칙(사양 "Oversized는 갑판 소환을 거부한다"): checkSummon 8) 에서 Info.Size == "Oversized" 이면 pickPad 를 ExcludeDeck 로 부른다. 그 결과가 NoPad 인데 갑판 패드를 허용하면 NoPad 가 아니었을 때(= 갑판 패드만 소환 범위 안에 있다) 코드는 Oversized,
--     그 밖(기지 패드가 범위 안이면 그 패드, 기지 패드가 범위 안인데 모두 사용 중이면 PadBusy, 갑판 패드도 없으면 NoPad)은 그대로. Size 가 "Normal"·nil(항공기가 아님)이면 갑판 패드를 후보에 둔다. 순서·다른 코드는 불변(Oversized 는 NoPad/PadBusy 와 같은 8번째 자리).
--   · deckStatus(cfg, pads, playerPos): 소환 창의 갑판 상태 — "None"(범위 안 갑판 패드 없음) | "Moving"(범위 안 갑판 패드가 모두 Moving) | "Ready"(하나 이상 Moving 아님). Kind = "Air" 인 갑판 패드만 본다.

local VehicleRules = {}

local function isFinite(value: any): boolean
	return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

-- 설정 표 읽기(설정 오류면 error)
local function sectionOf(cfg: any, name: string): any
	local section = if type(cfg) == "table" then cfg[name] else nil
	if type(section) ~= "table" then
		error("VehicleRules: cfg." .. name .. " 표가 없다", 3)
	end
	return section
end

local function numberOf(tbl: any, key: string, where: string): number
	local value = if type(tbl) == "table" then tbl[key] else nil
	if not isFinite(value) then
		error("VehicleRules: " .. where .. "." .. key .. " 는 유한한 숫자여야 한다", 3)
	end
	return value
end

local function horizontalDistance(ax: number, az: number, bx: number, bz: number): number
	local dx, dz = ax - bx, az - bz
	return math.sqrt(dx * dx + dz * dz)
end

export type Vec3 = { x: number, y: number, z: number }
-- Hull(선택, 차량 점에만): 차량 선체의 수평 상자. HalfX·HalfZ = 선체 로컬 X·Z 방향 반 크기, (AxisX, AxisZ) = 로컬 X 축의 월드 수평 방향(정규화는 규칙이 한다. 로컬 Z 축은 그에 수직). 함선 같은 긴 선체가 중심은 멀어도 패드에 걸치는지 판정하는 pickPad 점유 검사에서만 쓴다.
export type Hull = { HalfX: number, HalfZ: number, AxisX: number, AxisZ: number }
-- (7b) y = 플레이어 루트 높이(갑판 패드 높이 검사용, 차량 점에서는 안 쓴다), Id = 항모 선체 점의 항모 식별자(자기 갑판 패드 점유 제외용)
export type Point = { x: number, z: number, y: number?, Id: string?, Hull: Hull? }

-- (7b) Data/Vehicles.Info[Mil_Carrier_T1].Deck 의 모양: 몸체 중심 기준 로컬 오프셋 { x(오른쪽), y(위), z(앞은 -Z) } 배열, Yaw 는 도(항모 앞 기준)
export type DeckEntry = { Id: string, Offset: { number }, Yaw: number }
export type DeckInfo = { TopY: number, Pads: { DeckEntry }, Spawns: { DeckEntry } }

-- Data/Vehicles.Info[ID] 의 모양
export type VehicleInfo = {
	Class: string, -- "Ground" | "Air" | "Ship"
	Faction: string, -- "Military" | "Civilian"
	SummonPadKind: string, -- "Ground" | "Air" | "Ship"
	KeepOnResummon: boolean,
	EquipmentBase: string?,
	Seats: { Driver: string, Passengers: { string } },
	Size: string?, -- 항공기만
	Sort: number,
	Deck: DeckInfo?, -- (7b) 항공모함만: Data/Vehicles.Info[ID].Deck 의 모양(Logic/CarrierDeck 가 읽는다)
}
export type Registry = { List: { string }, Classes: { string }, PadKinds: { string }, Info: { [string]: VehicleInfo } }

-- 소환 패드 한 칸. 연결부가 3b 계획의 SummonPads(Id, Kind, Center = { x, z }, Yaw)를 이 모양으로 펴서 넘긴다.
-- (7b) 선택 필드(갑판 항공 패드만): Y = 소환 높이(월드), Deck = true, Carrier = 항모 식별자, Moving = 항모가 너무 빨라 지금 못 씀, Range = 이 패드의 소환 범위, MaxVerticalGap = 플레이어와의 높이 차 허용. 머리말 (7b 추가) 참고
export type Pad = {
	Id: string,
	Kind: string,
	x: number,
	z: number,
	Yaw: number,
	Y: number?,
	Deck: boolean?,
	Carrier: string?,
	Moving: boolean?,
	Range: number?,
	MaxVerticalGap: number?,
}

VehicleRules.Code = {
	Ok = "Ok",
	Invalid = "Invalid",
	Disabled = "Disabled",
	WrongFaction = "WrongFaction",
	NotAlive = "NotAlive",
	NotReady = "NotReady",
	NotUnlocked = "NotUnlocked",
	NotEnoughPoints = "NotEnoughPoints",
	Cooldown = "Cooldown",
	NoPad = "NoPad",
	PadBusy = "PadBusy",
	LimitReached = "LimitReached",
	CategoryLimit = "CategoryLimit",
	Failed = "Failed", -- 모델 생성 실패 등 서버 내부 실패(규칙은 돌려주지 않고 연결부가 쓴다)
	Oversized = "Oversized", -- (7b) 항공기 Size 가 Oversized 인데 갑판 패드만 소환 범위 안에 있다(checkSummon 8번째 자리, NoPad/PadBusy 와 같은 자리)
}

function VehicleRules.hideOccupants(cfg: any, id: string, info: any?): boolean
	local occupants = cfg.Occupants
	return occupants ~= nil and occupants.HiddenByBase[(if info then info.EquipmentBase else nil) or id] == true
end

function VehicleRules.capacityCategory(info: VehicleInfo): string
	return if info.Class == "Air" and info.Size == "Oversized" then "Bomber" else info.Class
end

function VehicleRules.categoryFull(limits: { [string]: number }?, category: string, occupied: number): boolean
	local limit = if limits then limits[category] else nil
	return limit ~= nil and occupied >= limit
end

-- 패드 상태(소환 창 스냅샷): Ready = 쓸 수 있는 자유 패드가 범위 안에 있다, NoPad = 이 종류 패드가 범위 안에 없다, Busy = 있지만 모두 다른 차량이 점유
VehicleRules.PadStatus = { Ready = "Ready", NoPad = "NoPad", Busy = "Busy" }

export type SummonInput = {
	VehicleId: any, -- 클라이언트가 보낸 값 그대로(문자열이 아닐 수 있다)
	Faction: string?, -- FactionService.getFaction
	Alive: boolean, -- SpawnService.getPhase == "Alive" 이고 Humanoid.Health > 0
	Ready: boolean, -- not SpawnService.isSpawnHeld() 이고 MapService.getPlan() ~= nil
	Unlocked: boolean, -- ShopService.isUnlocked(player, VehicleId) (VehicleId 가 올바를 때만 의미)
	Now: number,
	LastSummonAt: number?, -- 이 플레이어의 마지막 성공 소환 시각
	PlayerPos: Point?, -- 플레이어 루트의 수평 위치(없으면 패드를 못 찾는다 = NoPad)
	Pads: { Pad }, -- 플랜의 모든 기지 SummonPads(종류 필터는 규칙이 한다)
	Vehicles: { Point }, -- 지금 살아 있는 모든 차량의 PrimaryPart 수평 위치(패드 점유 판정). 함선은 선체 상자 Hull 을 함께 넘긴다(occupiesPad)
	LiveCount: number, -- 지금 살아 있는 차량 수(소환 + 기본)
	ReplacedCount: number, -- 이번 소환으로 대체(디스폰)될 이 플레이어의 이전 차량 수(planResummon 결과 길이)
	AllowField: boolean?, -- 패드가 없거나 차 있으면 서버가 현장 배치를 추가 검사한다
	PreferField: boolean?, -- 고정익이 활주로 위에 있으면 활주로 방향으로 현장 배치한다
}

-- 소환 가능 여부. 순서는 머리말. 반환 (코드, 패드). 패드는 Ok 일 때만 있다.
function VehicleRules.checkSummon(cfg: any, registry: Registry, input: SummonInput): (string, Pad?)
	local summon = sectionOf(cfg, "Summon")
	local code = VehicleRules.Code

	-- 1) Invalid
	local vehicleId: any = input.VehicleId
	local info = if type(vehicleId) == "string" then registry.Info[vehicleId] else nil
	if info == nil then
		return code.Invalid, nil
	end
	-- 2) Disabled
	local enabled: any = summon.EnabledClasses
	if type(enabled) ~= "table" or enabled[info.Class] ~= true then
		return code.Disabled, nil
	end
	-- 3) WrongFaction
	local factions: any = summon.SummonFactions
	local faction = input.Faction
	if faction == nil or type(factions) ~= "table" or factions[faction] ~= true or info.Faction ~= faction then
		return code.WrongFaction, nil
	end
	-- 4) NotAlive
	if input.Alive ~= true then
		return code.NotAlive, nil
	end
	-- 5) NotReady
	if input.Ready ~= true then
		return code.NotReady, nil
	end
	-- 6) NotUnlocked
	if input.Unlocked ~= true then
		return code.NotUnlocked, nil
	end
	-- 7) Cooldown
	if VehicleRules.cooldownLeft(cfg, input.Now, input.LastSummonAt) > 0 then
		return code.Cooldown, nil
	end
	-- 8) NoPad / PadBusy
	-- (7b) Size == "Oversized" 는 갑판 패드를 뺀 패드만 본다. 그것이 NoPad 인데 갑판 패드는 범위 안에 있으면 Oversized
	local oversized = info.Size == "Oversized"
	local status, pad = VehicleRules.pickPad(
		cfg,
		info.SummonPadKind,
		input.Pads,
		input.PlayerPos,
		input.Vehicles,
		if oversized then { ExcludeDeck = true } else nil
	)
	if status == VehicleRules.PadStatus.NoPad then
		if oversized then
			local withDeck =
				VehicleRules.pickPad(cfg, info.SummonPadKind, input.Pads, input.PlayerPos, input.Vehicles, nil)
			if withDeck ~= VehicleRules.PadStatus.NoPad then
				return code.Oversized, nil
			end
		end
		if not input.AllowField then
			return code.NoPad, nil
		end
	elseif status == VehicleRules.PadStatus.Busy then
		if not input.AllowField then
			return code.PadBusy, nil
		end
	end
	-- 9) LimitReached
	if input.LiveCount - input.ReplacedCount >= numberOf(summon, "MaxTotalVehicles", "Summon") then
		return code.LimitReached, nil
	end
	return code.Ok, if input.PreferField then nil else pad
end

-- (7b) 갑판 패드의 소환 범위: pad.Range 가 유한하면 그 값, 아니면 defaultRange(갑판 패드가 아니면 항상 defaultRange)
local function deckRangeOf(pad: Pad, defaultRange: number): number
	if pad.Deck == true and isFinite(pad.Range) then
		return pad.Range :: number
	end
	return defaultRange
end

-- (7b) 높이 검사: pad.Y·playerPos.y·pad.MaxVerticalGap 이 모두 유한하면 |pad.Y - playerPos.y| <= pad.MaxVerticalGap, 하나라도 아니면 생략(통과)
local function deckHeightOk(pad: Pad, playerPos: Point): boolean
	local padY, playerY, gap = pad.Y, playerPos.y, pad.MaxVerticalGap
	if isFinite(padY) and isFinite(playerY) and isFinite(gap) then
		return math.abs((padY :: number) - (playerY :: number)) <= (gap :: number)
	end
	return true
end

-- (7b) 갑판 패드가 후보인가: ExcludeDeck 가 아니고, 정지(Moving ~= true)이며, 수평 거리 <= 패드 범위, 높이 검사 통과. distance = 플레이어와 패드의 수평 거리, defaultRange = 이 종류의 기본 범위.
local function deckPadUsable(
	pad: Pad,
	playerPos: Point,
	distance: number,
	defaultRange: number,
	excludeDeck: boolean
): boolean
	if excludeDeck then
		return false
	end
	return pad.Moving ~= true and distance <= deckRangeOf(pad, defaultRange) and deckHeightOk(pad, playerPos)
end

-- 더 좋은 자유 패드인가: 아직 없거나, 더 가깝거나, 거리가 같고 Id 가 사전순으로 앞
local function isBetterPad(best: Pad?, bestDistance: number, pad: Pad, distance: number): boolean
	return best == nil or distance < bestDistance or (distance == bestDistance and pad.Id < best.Id)
end

-- 패드 선택/상태. kind 종류의 패드 중 playerPos 와의 수평 거리 <= cfg.Summon.Range 인 것만 후보.
--   후보 없음 → (NoPad, nil). 후보 중 "자유"(vehicles 중 occupiesPad 가 참인 차량이 없음 = 패드 중심과의 수평 거리 <= cfg.Summon.PadOccupyRadius 인 차량도, 선체 상자 Hull 이 있으면 패드 중심 둘레 PadOccupyRadius 원에 닿는 차량도 없음)인 것이 없음 → (Busy, nil).
--   (7a 보강) Hull 이 있는 차량(함선: 구축함 90·전함 120·항모 200 studs 길이)은 중심이 멀어도 선체가 패드 위에 걸치면 그 패드를 사용 중으로 본다. 상자는 방향을 따르므로 나란한 지점(Z 간격 90)의 옆 선체는 막지 않는다. 지상·항공은 Hull 을 안 넘기므로 6a 규칙 그대로다.
--   playerPos 가 nil 이면 (NoPad, nil). 자유 후보가 있으면 (Ready, 플레이어에 가장 가까운 자유 패드 — 거리가 같으면 Id 사전순).
--   (7b) opts = { ExcludeDeck } 와 갑판 패드(Pad.Deck == true) 후보 조건은 머리말 "(7b 추가)" 참고. opts 가 없고 갑판 패드가 없으면 7a 와 똑같다.
export type PickOptions = { ExcludeDeck: boolean? }
function VehicleRules.pickPad(
	cfg: any,
	kind: string,
	pads: { Pad },
	playerPos: Point?,
	vehicles: { Point },
	opts: PickOptions?
): (string, Pad?)
	local summon = sectionOf(cfg, "Summon")
	local range = VehicleRules.rangeFor(cfg, kind)
	local occupyRadius = numberOf(summon, "PadOccupyRadius", "Summon")
	local status = VehicleRules.PadStatus
	if playerPos == nil or not isFinite(playerPos.x) or not isFinite(playerPos.z) then
		return status.NoPad, nil
	end
	local excludeDeck = opts ~= nil and opts.ExcludeDeck == true

	local anyCandidate = false
	local best: Pad? = nil
	local bestDistance = math.huge
	for _, pad in pads do
		if pad.Kind == kind then
			local distance = horizontalDistance(playerPos.x, playerPos.z, pad.x, pad.z)
			local candidate = false
			if pad.Deck == true then
				candidate = deckPadUsable(pad, playerPos, distance, range, excludeDeck)
			elseif distance <= range then
				candidate = true
			end
			if candidate then
				anyCandidate = true
				local occupied = false
				for _, vehicle in vehicles do
					local ownHull = pad.Carrier ~= nil and vehicle.Id == pad.Carrier -- (7b) 자기 갑판의 항모 선체는 점유가 아니다
					if not ownHull and VehicleRules.occupiesPad(vehicle, pad.x, pad.z, occupyRadius) then
						occupied = true
						break
					end
				end
				if not occupied then
					if isBetterPad(best, bestDistance, pad, distance) then
						best, bestDistance = pad, distance
					end
				end
			end
		end
	end
	if best ~= nil then
		return status.Ready, best
	end
	if anyCandidate then
		return status.Busy, nil
	end
	return status.NoPad, nil
end

-- (7a) 차량 점 vehicle 이 패드 (padX, padZ)(둘레 occupyRadius 원)를 점유하는가. 차량 중심이 원 안(경계 포함)이거나, vehicle.Hull 이 유효하면 선체 상자가 원에 닿을 때(경계 포함) true.
--   Hull 이 없거나 값이 유한하지 않거나 반 크기가 음수면 중심 거리만 본다. 축 길이가 0 이거나 유한하지 않으면 방향을 모르므로 상자의 수평 대각선 반을 반경으로 하는 원(어느 방향이든 덮는 보수적 값)으로 본다.
function VehicleRules.occupiesPad(vehicle: Point, padX: number, padZ: number, occupyRadius: number): boolean
	local dx, dz = padX - vehicle.x, padZ - vehicle.z
	if horizontalDistance(vehicle.x, vehicle.z, padX, padZ) <= occupyRadius then
		return true
	end
	local hull: any = vehicle.Hull
	if
		type(hull) ~= "table"
		or not isFinite(hull.HalfX)
		or not isFinite(hull.HalfZ)
		or hull.HalfX < 0
		or hull.HalfZ < 0
	then
		return false
	end
	local halfX, halfZ = hull.HalfX :: number, hull.HalfZ :: number
	local ax, az = hull.AxisX, hull.AxisZ
	local axisLength = if isFinite(ax) and isFinite(az) then math.sqrt(ax * ax + az * az) else 0
	if not (axisLength > 0) then
		local circle = math.sqrt(halfX * halfX + halfZ * halfZ) + occupyRadius
		return dx * dx + dz * dz <= circle * circle
	end
	ax, az = ax / axisLength, az / axisLength
	local localX = math.abs(dx * ax + dz * az)
	local localZ = math.abs(-dx * az + dz * ax)
	local outX, outZ = math.max(0, localX - halfX), math.max(0, localZ - halfZ)
	return outX * outX + outZ * outZ <= occupyRadius * occupyRadius
end

-- (7a) 패드 종류 kind 의 소환 범위(studs). cfg.Summon.RangeByKind[kind] 가 유한한 숫자면 그 값, 아니면 cfg.Summon.Range(유한한 숫자여야 함, 아니면 error). pickPad 가 이 함수로 범위를 읽는다.
-- 프로필의 잔액 단위는 정수다. 소수 포인트는 가장 가까운 정수로 반올림한다.
function VehicleRules.summonCost(price: number, fraction: number): number
	return math.floor(price * fraction + 0.5)
end

function VehicleRules.rangeFor(cfg: any, kind: string): number
	local summon = sectionOf(cfg, "Summon")
	local byKind: any = summon.RangeByKind
	if type(byKind) == "table" then
		local specific = byKind[kind]
		if isFinite(specific) then
			return specific
		end
	end
	return numberOf(summon, "Range", "Summon")
end

-- (7b) 소환 창의 갑판 상태. pads 중 Deck == true ∧ Kind == "Air" 인 패드만 보고, playerPos 와의 수평 거리 <= (pad.Range 또는 rangeFor(cfg, "Air")) ∧ (높이 검사 조건이 되면) 높이 차 이내인 것을 '범위 안'으로 센다.
--   범위 안 갑판 패드 없음 → "None", 있는데 모두 Moving → "Moving", 하나라도 Moving 이 아님 → "Ready". playerPos 가 nil·비유한이면 "None". 점유(PadBusy)는 보지 않는다(pickPad 상태가 맡는다).
VehicleRules.DeckStatus = { None = "None", Moving = "Moving", Ready = "Ready" }
function VehicleRules.deckStatus(cfg: any, pads: { Pad }, playerPos: Point?): string
	local defaultRange = VehicleRules.rangeFor(cfg, "Air")
	local result = VehicleRules.DeckStatus
	if playerPos == nil or not isFinite(playerPos.x) or not isFinite(playerPos.z) then
		return result.None
	end
	local anyInReach = false
	for _, pad in pads do
		if pad.Deck == true and pad.Kind == "Air" then
			local distance = horizontalDistance(playerPos.x, playerPos.z, pad.x, pad.z)
			if distance <= deckRangeOf(pad, defaultRange) and deckHeightOk(pad, playerPos) then
				if pad.Moving ~= true then
					return result.Ready
				end
				anyInReach = true
			end
		end
	end
	return if anyInReach then result.Moving else result.None
end

-- 소환 쿨다운이 남은 시간(초, 0 이상). lastSummonAt == nil 이면 0.
function VehicleRules.cooldownLeft(cfg: any, now: number, lastSummonAt: number?): number
	local cooldown = numberOf(sectionOf(cfg, "Summon"), "Cooldown", "Summon")
	if lastSummonAt == nil or not isFinite(lastSummonAt) or not isFinite(now) then
		return 0
	end
	return math.max(0, cooldown - (now - lastSummonAt))
end

-- 소환 규칙 "플레이어당 가장 최근 1대". owned = 이 플레이어가 소유한 살아 있는 차량 목록(Key = 호출자의 불투명 참조, VehicleId). 새로 vehicleId 를 소환할 때 디스폰할 Key 들(입력 순서).
--   새 차량의 KeepOnResummon == false  → owned 중 KeepOnResummon == false 인 것 전부(항모는 남는다)
--   새 차량의 KeepOnResummon == true   → owned 중 KeepOnResummon == true 이고 VehicleId 가 같은 것만(플레이어당 항모 1척 — 새 항모는 이전 항모만 교체, 다른 차량은 건드리지 않는다)
--   registry 에 없는 owned 항목은 건드리지 않는다. vehicleId 가 registry 에 없으면 빈 목록.
export type Owned = { Key: any, VehicleId: string }
function VehicleRules.planResummon(registry: Registry, owned: { Owned }, vehicleId: string): { any }
	local newInfo = registry.Info[vehicleId]
	local keys: { any } = {}
	if newInfo == nil then
		return keys
	end
	for _, entry in owned do
		local info = registry.Info[entry.VehicleId]
		if info ~= nil then
			local replaced
			if newInfo.KeepOnResummon then
				replaced = info.KeepOnResummon
					and (info.EquipmentBase or entry.VehicleId) == (newInfo.EquipmentBase or vehicleId)
			else
				replaced = not info.KeepOnResummon
			end
			if replaced then
				table.insert(keys, entry.Key)
			end
		end
	end
	return keys
end

-- 탑승 판정 코드(Triggered 서버 검증). Locked 는 (Now < ReseatLockedUntil) 이거나 (Role == "Driver" ∧ Now < DriveLockedUntil) 일 때. 검사 순서(첫 실패에서 멈춘다):
--   NoBody → WrongFaction → NotAlive → SpawnHeld → Destroyed → AlreadySeated → Locked → TooFar → Occupied → DriverReserved → Ok
VehicleRules.BoardCode = {
	Ok = "Ok",
	NoBody = "NoBody", -- 접속·캐릭터·Humanoid 없음
	WrongFaction = "WrongFaction", -- Faction == nil 이거나 cfg.Board.AllowedFactions[Faction] ~= true (괴수 불가. 군↔민간 교차 탑승은 허용)
	NotAlive = "NotAlive", -- 사망·부활 대기
	SpawnHeld = "SpawnHeld", -- 스폰 게이트가 닫힘
	Destroyed = "Destroyed", -- 차량이 이미 파괴됨(내구도 0)
	AlreadySeated = "AlreadySeated", -- 이미 다른 좌석에 앉아 있다
	Locked = "Locked", -- ReseatLockedUntil 까지(서버가 방금 내려놓은 사람, 모든 좌석) 또는 운전석만 DriveLockedUntil 까지(속도 점검 위반) 잠김
	TooFar = "TooFar", -- Distance > cfg.Board.MaxDistance
	Occupied = "Occupied", -- 좌석이 비어 있지 않다
	DriverReserved = "DriverReserved", -- 운전석만: cfg.Board.DriverOwnerOnly 이고 차량에 소유자가 있는데 요청자가 소유자가 아니다
}
export type BoardInput = {
	HasBody: boolean,
	Faction: string?,
	Alive: boolean,
	SpawnHeld: boolean,
	VehicleAlive: boolean, -- VehicleHealth > 0
	Distance: number, -- 플레이어 루트와 좌석 파트의 3차원 거리(유한하지 않으면 TooFar)
	Role: string, -- "Driver" | "Passenger" (좌석 파트의 Attr VehicleSeatRole — 서버가 만든 값)
	SeatOccupied: boolean, -- seat.Occupant ~= nil
	AlreadySeated: boolean, -- humanoid.SeatPart ~= nil
	DriveLockedUntil: number?, -- 이 플레이어의 운전 잠금 만료 시각(속도 점검 위반 뒤, 운전석만 막는다)
	ReseatLockedUntil: number?, -- 이 플레이어의 재탑승 잠금 만료 시각(서버가 강제로 내려놓은 뒤 Config.Board.ReseatLockSeconds, 모든 좌석)
	Now: number,
	PlayerUserId: number,
	OwnerUserId: number?, -- 차량의 소유자(맵 기본 차량은 nil)
}
function VehicleRules.canBoard(cfg: any, input: BoardInput): string
	local board = sectionOf(cfg, "Board")
	local code = VehicleRules.BoardCode
	local now = input.Now

	if input.HasBody ~= true then
		return code.NoBody
	end
	local allowed: any = board.AllowedFactions
	local faction = input.Faction
	if faction == nil or type(allowed) ~= "table" or allowed[faction] ~= true then
		return code.WrongFaction
	end
	if input.Alive ~= true then
		return code.NotAlive
	end
	if input.SpawnHeld == true then
		return code.SpawnHeld
	end
	if input.VehicleAlive ~= true then
		return code.Destroyed
	end
	if input.AlreadySeated == true then
		return code.AlreadySeated
	end
	local reseatLock = input.ReseatLockedUntil
	local driveLock = input.DriveLockedUntil
	if reseatLock ~= nil and now < reseatLock then
		return code.Locked
	end
	if input.Role == "Driver" and driveLock ~= nil and now < driveLock then
		return code.Locked
	end
	if not isFinite(input.Distance) or input.Distance > numberOf(board, "MaxDistance", "Board") then
		return code.TooFar
	end
	if input.SeatOccupied == true then
		return code.Occupied
	end
	if
		input.Role == "Driver"
		and board.DriverOwnerOnly == true
		and input.OwnerUserId ~= nil
		and input.OwnerUserId ~= input.PlayerUserId
	then
		return code.DriverReserved
	end
	return code.Ok
end

-- 안전한 하차 위치 후보(순서 = cfg.Exit.Candidates). center = 차량 중심(월드), forward = 차량이 앞을 향하는 수평 단위 벡터(x, z), half = 차체 반 크기 { w(폭), h(높이), l(길이) }.
--   right = (-forward.z, forward.x). Right/Left: 중심 ± right × (half.w + cfg.Exit.Clearance), Back/Front: 중심 ∓ forward × (half.l + Clearance), 이 네 후보의 y = center.y - half.h + cfg.Exit.GroundDrop,
--   Top: 수평 중심, y = center.y + half.h + cfg.Exit.TopLift. cfg.Exit.Candidates 에 모르는 이름이 있으면 error.
--   (forward 가 단위가 아니면 정규화하고, 길이가 0 이거나 유한하지 않으면 Roblox 기본 앞 방향 (0, -1) 로 본다.)
export type ExitCandidate = { Name: string, Position: Vec3 }
function VehicleRules.exitCandidates(
	cfg: any,
	center: Vec3,
	forward: Point,
	half: { w: number, h: number, l: number }
): { ExitCandidate }
	local exit = sectionOf(cfg, "Exit")
	local names: any = exit.Candidates
	if type(names) ~= "table" then
		error("VehicleRules.exitCandidates: cfg.Exit.Candidates 표가 없다", 2)
	end
	local clearance = numberOf(exit, "Clearance", "Exit")
	local topLift = numberOf(exit, "TopLift", "Exit")
	local groundDrop = numberOf(exit, "GroundDrop", "Exit")

	local fx, fz = forward.x, forward.z
	local length = math.sqrt(fx * fx + fz * fz)
	if isFinite(length) and length > 0 then
		fx, fz = fx / length, fz / length
	else
		fx, fz = 0, -1
	end
	local rx, rz = -fz, fx
	local sideY = center.y - half.h + groundDrop
	local sideReach = half.w + clearance
	local endReach = half.l + clearance

	local result: { ExitCandidate } = {}
	for _, name in names do
		local position: Vec3
		if name == "Right" then
			position = { x = center.x + rx * sideReach, y = sideY, z = center.z + rz * sideReach }
		elseif name == "Left" then
			position = { x = center.x - rx * sideReach, y = sideY, z = center.z - rz * sideReach }
		elseif name == "Back" then
			position = { x = center.x - fx * endReach, y = sideY, z = center.z - fz * endReach }
		elseif name == "Front" then
			position = { x = center.x + fx * endReach, y = sideY, z = center.z + fz * endReach }
		elseif name == "Top" then
			position = { x = center.x, y = center.y + half.h + topLift, z = center.z }
		else
			error("VehicleRules.exitCandidates: 모르는 하차 후보 이름: " .. tostring(name), 2)
		end
		table.insert(result, { Name = name, Position = position })
	end
	return result
end

-- (7a) 함선 하차 후보(좌석 곁 갑판 위). seatPos = 내리는 좌석 파트의 월드 위치, forward = 차량이 앞을 향하는 수평 단위 벡터(x, z). shipExitCfg = Config.Ship.Exit.
--   right = (-forward.z, forward.x)(exitCandidates 와 같다. forward 가 단위가 아니면 정규화, 길이 0·비유한이면 (0, -1)). 후보 이름은 shipExitCfg.Candidates 순서:
--   Right = 좌석 + right × SideOffset, Left = 좌석 - right × SideOffset, Back = 좌석 - forward × SideOffset, Front = 좌석 + forward × SideOffset. 모든 후보의 y = seatPos.y + shipExitCfg.Lift.
--   모르는 후보 이름·숫자 아닌 SideOffset/Lift 는 error. 입력 불변. 반환 모양은 exitCandidates 와 같다(ExitCandidate). 연결부는 순서대로 비어 있는지(GetPartBoundsInBox) 보고 첫 빈 후보, 모두 막혔으면 마지막 후보를 쓴다.
function VehicleRules.deckExitCandidates(shipExitCfg: any, seatPos: Vec3, forward: Point): { ExitCandidate }
	local names: any = if type(shipExitCfg) == "table" then shipExitCfg.Candidates else nil
	if type(names) ~= "table" then
		error("VehicleRules.deckExitCandidates: shipExitCfg.Candidates 표가 없다", 2)
	end
	local sideOffset = numberOf(shipExitCfg, "SideOffset", "Ship.Exit")
	local lift = numberOf(shipExitCfg, "Lift", "Ship.Exit")

	local fx, fz = forward.x, forward.z
	local length = math.sqrt(fx * fx + fz * fz)
	if isFinite(length) and length > 0 then
		fx, fz = fx / length, fz / length
	else
		fx, fz = 0, -1
	end
	local rx, rz = -fz, fx
	local y = seatPos.y + lift

	local result: { ExitCandidate } = {}
	for _, name in names do
		local position: Vec3
		if name == "Right" then
			position = { x = seatPos.x + rx * sideOffset, y = y, z = seatPos.z + rz * sideOffset }
		elseif name == "Left" then
			position = { x = seatPos.x - rx * sideOffset, y = y, z = seatPos.z - rz * sideOffset }
		elseif name == "Back" then
			position = { x = seatPos.x - fx * sideOffset, y = y, z = seatPos.z - fz * sideOffset }
		elseif name == "Front" then
			position = { x = seatPos.x + fx * sideOffset, y = y, z = seatPos.z + fz * sideOffset }
		else
			error("VehicleRules.deckExitCandidates: 모르는 하차 후보 이름: " .. tostring(name), 2)
		end
		table.insert(result, { Name = name, Position = position })
	end
	return result
end

-- 맵 기본 차량 스폰 점 고르기: points 에서 n 개를 "고르게"(인덱스 floor((k - 1) × #points / n) + 1, k = 1..n, 결정적) 뽑는다. n >= #points 이면 전부(입력 순서). n <= 0 또는 빈 목록이면 빈 목록. 입력 불변.
function VehicleRules.pickDefaultPoints(points: { any }, n: number): { any }
	local total = #points
	local picked: { any } = {}
	if total == 0 or n ~= n or n <= 0 then
		return picked
	end
	if n >= total then
		for _, point in points do
			table.insert(picked, point)
		end
		return picked
	end
	local count = math.floor(n)
	for k = 1, count do
		table.insert(picked, points[math.floor((k - 1) * total / count) + 1])
	end
	return picked
end

-- k 번째(1부터) 기본 차량의 모델 ID = models[(k - 1) % #models + 1](번갈아). models 가 비면 error.
function VehicleRules.defaultModelFor(models: { string }, k: number): string
	if #models == 0 then
		error("VehicleRules.defaultModelFor: models 가 비어 있다", 2)
	end
	if not isFinite(k) or k < 1 or k ~= math.floor(k) then
		error("VehicleRules.defaultModelFor: k 는 1 이상의 정수여야 한다", 2)
	end
	return models[(k - 1) % #models + 1]
end

-- 맵 기본 차량 방치·리스폰 타이머(Config.Vehicle.Default). 차량마다 상태 하나를 연결부가 들고 있다가 CheckInterval 마다 step 을 부른다.
--   Phase "Active": 차량이 살아 있다. Phase "Down": 파괴되어 새로 생기기를 기다린다(DownSince).
--   Active 에서 Destroyed == true → Down(DownSince = Now), 동작 "None"(제거·잔해는 VehicleService 가 한다).
--   Active 에서 Occupied == true → EmptySince = nil. Occupied == false 이면 EmptySince 가 nil 일 때 Now 로 두고,
--     Now - EmptySince >= cfg.Default.AbandonSeconds 이면: DistanceFromHome >= cfg.Default.ReturnMinDistance → 동작 "ReturnHome", 아니면 "None" — 어느 쪽이든 EmptySince = Now(주기적으로 다시 센다).
--   Down 에서 Now - DownSince >= cfg.Default.RespawnSeconds → 동작 "Respawn", Phase "Active"(EmptySince = nil). 그 전에는 "None".
export type DefaultState = { Phase: string, EmptySince: number?, DownSince: number? }
export type DefaultInput = { Now: number, Occupied: boolean, Destroyed: boolean, DistanceFromHome: number }
VehicleRules.DefaultAction = { None = "None", ReturnHome = "ReturnHome", Respawn = "Respawn" }
function VehicleRules.newDefaultState(): DefaultState
	return { Phase = "Active", EmptySince = nil, DownSince = nil }
end
function VehicleRules.defaultStep(cfg: any, state: DefaultState, input: DefaultInput): (DefaultState, string)
	local default = sectionOf(cfg, "Default")
	local action = VehicleRules.DefaultAction
	local now = input.Now

	if state.Phase == "Active" then
		if input.Destroyed == true then
			return { Phase = "Down", EmptySince = nil, DownSince = now }, action.None
		end
		if input.Occupied == true then
			return { Phase = "Active", EmptySince = nil, DownSince = nil }, action.None
		end
		local emptySince = state.EmptySince or now
		if now - emptySince >= numberOf(default, "AbandonSeconds", "Default") then
			local result = if input.DistanceFromHome >= numberOf(default, "ReturnMinDistance", "Default")
				then action.ReturnHome
				else action.None
			return { Phase = "Active", EmptySince = now, DownSince = nil }, result
		end
		return { Phase = "Active", EmptySince = emptySince, DownSince = nil }, action.None
	elseif state.Phase == "Down" then
		local downSince = state.DownSince or now
		if now - downSince >= numberOf(default, "RespawnSeconds", "Default") then
			return { Phase = "Active", EmptySince = nil, DownSince = nil }, action.Respawn
		end
		return { Phase = "Down", EmptySince = nil, DownSince = downSince }, action.None
	end
	error("VehicleRules.defaultStep: 모르는 Phase: " .. tostring(state.Phase), 2)
end

-- 조회 도우미. 모르는 ID 면 nil.
-- 좌석 역할: partName 이 Info.Seats.Driver 면 "Driver", Passengers 에 있으면 "Passenger", 아니면 nil.
function VehicleRules.seatRole(registry: Registry, vehicleId: string, partName: string): string?
	local info = registry.Info[vehicleId]
	if info == nil then
		return nil
	end
	if partName == info.Seats.Driver then
		return "Driver"
	end
	if table.find(info.Seats.Passengers, partName) ~= nil then
		return "Passenger"
	end
	return nil
end
-- 좌석 이름 전부(운전석 먼저, 승객석은 목록 순서). 모르는 ID 면 빈 목록.
function VehicleRules.seatNames(registry: Registry, vehicleId: string): { string }
	local info = registry.Info[vehicleId]
	local names: { string } = {}
	if info == nil then
		return names
	end
	table.insert(names, info.Seats.Driver)
	for _, name in info.Seats.Passengers do
		table.insert(names, name)
	end
	return names
end
-- cfg.Stats[vehicleId].MaxHealth. 없으면 nil.
function VehicleRules.maxHealth(cfg: any, vehicleId: string): number?
	local stats = sectionOf(cfg, "Stats")[vehicleId]
	if type(stats) ~= "table" or not isFinite(stats.MaxHealth) then
		return nil
	end
	return stats.MaxHealth
end
-- cfg.Stats[vehicleId].Drive(지상 차량만). 없으면 nil.
function VehicleRules.driveStats(cfg: any, vehicleId: string): any?
	local stats = sectionOf(cfg, "Stats")[vehicleId]
	if type(stats) ~= "table" or type(stats.Drive) ~= "table" then
		return nil
	end
	return stats.Drive
end
-- 소환 창에 보여 줄 차량 ID 목록: registry.List 순서에서 Info.Faction == faction 인 것(진영이 nil 이면 빈 목록).
function VehicleRules.summonList(registry: Registry, faction: string?): { string }
	local list: { string } = {}
	if faction == nil then
		return list
	end
	for _, vehicleId in registry.List do
		local info = registry.Info[vehicleId]
		if info ~= nil and info.Faction == faction then
			table.insert(list, vehicleId)
		end
	end
	return list
end
-- 차량 모델의 Roblox 파트 수 추정 = 1(Body) + Spec.Parts 중 Kind 가 Attachment 가 아닌 것(spec = Assets 명세 { Parts: { { Kind } }? }). 13단계 예산 보고·기본 차량 파트 예산 시험이 쓴다.
function VehicleRules.partCount(spec: any): number
	local count = 1
	local parts: any = if type(spec) == "table" then spec.Parts else nil
	if type(parts) == "table" then
		for _, part in parts do
			if type(part) == "table" and part.Kind ~= "Attachment" then
				count += 1
			end
		end
	end
	return count
end

return VehicleRules
