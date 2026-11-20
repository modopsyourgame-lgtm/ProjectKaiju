--!strict
-- [순수] 전투기·폭격기 플레어 규칙(D-394). Roblox 를 쓰지 않는다(require·전역 API 없음). 모든 수치는 Config.Flare(임시값), 난수는 호출한 쪽이 넣는다(roll: () -> [0, 1)).
-- 사용하는 곳: 서버 Services/FlareService(개수·재사용 대기 검사 → 쫓는 미사일 고르기 → 연출 수신자), 클라이언트 Controllers/FlareController(남은 개수·대기 문구).
--
-- 상태(State): { Count 남은 개수, Max 최대 개수, ReadyAt 다음에 쏠 수 있는 서버 시각 }. 상태는 바뀌지 않고 새 표를 돌려준다. 시각은 호출한 쪽이 같은 시계로 넣는다.
-- 효과: 기체를 쫓는 미사일(Missile = { Id, Position = { x, y, z }, WeaponId? })마다 Effect.Radius 안이고 탐색기 종류가 맞으면 BreakChance 로 한 번 굴린다. 굴림이 통과하면 그 미사일은 속는다.
-- 탐색기 종류: Config.Flare.SeekerKinds[무기 ID] 가 있으면 AffectedSeeker 인 무기만 속는다. 종류가 적혀 있지 않은 무기(지금은 전부)는 모두 속는다.

local Flare = {}

export type Vec3 = { x: number, y: number, z: number }
export type State = { Count: number, Max: number, ReadyAt: number }
export type Missile = { Id: any, Position: Vec3, WeaponId: string? }
export type Result = { Broken: { any }, Kept: { any }, Rolled: number }
export type Display = {
	Supported: boolean,
	Count: number,
	Max: number,
	Cooldown: number, -- 다음 플레어까지 남은 초(0 = 대기 없음)
	Ready: boolean, -- 지금 쏠 수 있다(남은 개수 > 0 이고 대기가 끝남)
	Empty: boolean, -- 남은 개수 0
}

Flare.Code = { Ok = "Ok", Empty = "Empty", Cooldown = "Cooldown" }
Flare.Seeker = { Infrared = "Infrared", Radar = "Radar", Unknown = "Unknown" }

local function isFinite(value: any): boolean
	return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

local function numberOf(tbl: any, key: string, where: string): number
	local value = if type(tbl) == "table" then tbl[key] else nil
	if not isFinite(value) then
		error(where .. "." .. key .. " 는 유한한 숫자여야 한다", 3)
	end
	return value
end

local function isVec(value: any): boolean
	return type(value) == "table" and isFinite(value.x) and isFinite(value.y) and isFinite(value.z)
end

----------------------------------------------------------------------
-- 대상 기종·개수
----------------------------------------------------------------------

-- 이 기체가 플레어를 쓰는 기종인가(장비는 EquipmentBase 로 본다)
function Flare.supports(cfg: any, vehicleId: string?, equipmentBase: string?): boolean
	if type(cfg) ~= "table" or cfg.Enabled ~= true or type(cfg.Bases) ~= "table" then
		return false
	end
	local base = equipmentBase or vehicleId
	return base ~= nil and cfg.Bases[base] == true
end

-- 기체당 최대 개수. 장비 ID 별 CountOverrides 가 먼저, 없으면 기본 ID(EquipmentBase)의 Counts. 대상 기종이 아니면 nil.
function Flare.countFor(cfg: any, vehicleId: string?, equipmentBase: string?): number?
	if not Flare.supports(cfg, vehicleId, equipmentBase) then
		return nil
	end
	local overrides: any = cfg.CountOverrides
	if vehicleId ~= nil and type(overrides) == "table" and overrides[vehicleId] ~= nil then
		return math.max(0, math.floor(numberOf(overrides, vehicleId, "Config.Flare.CountOverrides")))
	end
	return math.max(0, math.floor(numberOf(cfg.Counts, (equipmentBase or vehicleId) :: string, "Config.Flare.Counts")))
end

-- 가득 찬 새 상태(소환·재소환·재보급). 대상 기종이 아니면 nil. ReadyAt = 0(바로 쏠 수 있다).
function Flare.newState(cfg: any, vehicleId: string?, equipmentBase: string?): State?
	local max = Flare.countFor(cfg, vehicleId, equipmentBase)
	if max == nil then
		return nil
	end
	return { Count = max, Max = max, ReadyAt = 0 }
end

-- 가득 채운다(재보급). 재사용 대기는 그대로 둔다.
function Flare.refill(state: State): State
	return { Count = state.Max, Max = state.Max, ReadyAt = state.ReadyAt }
end

-- 다음 플레어까지 남은 초(0 이상)
function Flare.cooldownLeft(state: State, now: number): number
	return math.max(0, state.ReadyAt - now)
end

-- 한 발을 쏜다. 돌려주는 값 (코드, 새 상태): 거절이면 상태는 그대로다.
--   Empty = 남은 개수 0 · Cooldown = 재사용 대기 중 · Ok = 개수 -1, ReadyAt = now + Cooldown
function Flare.tryLaunch(cfg: any, state: State, now: number): (string, State)
	if state.Count <= 0 then
		return Flare.Code.Empty, state
	end
	if now < state.ReadyAt then
		return Flare.Code.Cooldown, state
	end
	local cooldown = math.max(0, numberOf(cfg, "Cooldown", "Config.Flare"))
	return Flare.Code.Ok, { Count = state.Count - 1, Max = state.Max, ReadyAt = now + cooldown }
end

----------------------------------------------------------------------
-- 화면 표시(클라이언트): 서버가 차량 Attribute 로 알려 준 개수·재사용 시각을 읽는다. 값이 없으면 가득·대기 없음으로 본다(서버가 아직 쓰기 전).
----------------------------------------------------------------------

function Flare.display(
	cfg: any,
	vehicleId: string?,
	equipmentBase: string?,
	count: any,
	readyAt: any,
	now: number
): Display
	local max = Flare.countFor(cfg, vehicleId, equipmentBase)
	if max == nil then
		return { Supported = false, Count = 0, Max = 0, Cooldown = 0, Ready = false, Empty = false }
	end
	local remaining = if isFinite(count) then math.clamp(math.floor(count), 0, max) else max
	local cooldown = 0
	if isFinite(readyAt) and isFinite(now) then
		-- 서버가 준 시각이 이상하게 먼 미래여도 설정한 재사용 대기 이상으로는 보이지 않는다
		cooldown = math.clamp(readyAt - now, 0, math.max(0, numberOf(cfg, "Cooldown", "Config.Flare")))
	end
	return {
		Supported = true,
		Count = remaining,
		Max = max,
		Cooldown = cooldown,
		Ready = remaining > 0 and cooldown <= 0,
		Empty = remaining <= 0,
	}
end

-- 화면 문구. strings = Config.Strings.Flare, touch = 터치 UI 인가, keyName = PC 키 이름(터치 문구에는 쓰지 않는다)
function Flare.label(strings: any, display: Display, touch: boolean, keyName: string): string
	-- PC 문구는 앞에 키 이름(%s)이 들어가고, 터치 문구는 들어가지 않는다
	local prefix = if touch then "Touch" else "Pc"
	local state = if display.Empty then "Empty" elseif display.Cooldown > 0 then "Cooling" else "Ready"
	local template: string = strings[prefix .. state]
	local values: { any } = {}
	if not touch then
		table.insert(values, keyName)
	end
	if state ~= "Empty" then
		table.insert(values, display.Count)
	end
	if state == "Cooling" then
		table.insert(values, display.Cooldown)
	end
	return string.format(template, table.unpack(values))
end

----------------------------------------------------------------------
-- 효과(서버): 쫓는 미사일 고르기
----------------------------------------------------------------------

-- 이 무기의 탐색기 종류. SeekerKinds 에 없으면 Unknown(= 데이터에 탐색기 종류가 없다).
function Flare.seekerOf(cfg: any, weaponId: string?): string
	local kinds: any = if type(cfg) == "table" then cfg.SeekerKinds else nil
	local kind: any = if type(kinds) == "table" and weaponId ~= nil then kinds[weaponId] else nil
	if kind == Flare.Seeker.Infrared or kind == Flare.Seeker.Radar then
		return kind
	end
	return Flare.Seeker.Unknown
end

-- 이 무기의 미사일이 플레어에 속을 수 있는가: 종류가 적혀 있지 않으면 모두, 적혀 있으면 AffectedSeeker 만
function Flare.affects(cfg: any, weaponId: string?): boolean
	local kind = Flare.seekerOf(cfg, weaponId)
	return kind == Flare.Seeker.Unknown or kind == cfg.AffectedSeeker
end

-- 쏜 자리 아래 속은 미사일이 향할 지점
function Flare.decoyPoint(cfg: any, origin: Vec3): Vec3
	local drop = math.max(0, numberOf(cfg.Effect, "DecoyDrop", "Config.Flare.Effect"))
	return { x = origin.x, y = origin.y - drop, z = origin.z }
end

-- 쫓는 미사일 중 추적이 끊기는 것을 고른다. origin = 플레어를 쏜 기체 위치, missiles = 그 기체를 쫓는 미사일(입력 순서가 곧 굴리는 순서).
-- 반경(Effect.Radius, 경계 포함) 밖이거나 탐색기 종류가 안 맞거나 위치가 비정상이면 굴리지 않고 Kept 에 둔다. 굴린 미사일은 roll() < BreakChance 이면 Broken, 아니면 Kept.
-- Rolled = 실제로 굴린 횟수(시험·집계용).
function Flare.pickBroken(cfg: any, origin: Vec3, missiles: { Missile }, roll: () -> number): Result
	local effect: any = cfg.Effect
	local radius = numberOf(effect, "Radius", "Config.Flare.Effect")
	local chance = numberOf(effect, "BreakChance", "Config.Flare.Effect")
	local result: Result = { Broken = {}, Kept = {}, Rolled = 0 }
	if not isVec(origin) then
		for _, missile in missiles do
			table.insert(result.Kept, missile.Id)
		end
		return result
	end
	for _, missile in missiles do
		local position = missile.Position
		local inRange = false
		if isVec(position) then
			local dx, dy, dz = position.x - origin.x, position.y - origin.y, position.z - origin.z
			inRange = math.sqrt(dx * dx + dy * dy + dz * dz) <= radius
		end
		if inRange and Flare.affects(cfg, missile.WeaponId) then
			result.Rolled += 1
			if roll() < chance then
				table.insert(result.Broken, missile.Id)
			else
				table.insert(result.Kept, missile.Id)
			end
		else
			table.insert(result.Kept, missile.Id)
		end
	end
	return result
end

----------------------------------------------------------------------
-- 연출 수신자(서버): 기체에서 Fx.Radius(경계 포함) 안에 있는 사람의 번호(positions 의 인덱스)
----------------------------------------------------------------------

function Flare.recipients(origin: Vec3, positions: { Vec3 }, radius: number): { number }
	local result: { number } = {}
	if not isVec(origin) or not isFinite(radius) then
		return result
	end
	for index, position in positions do
		if isVec(position) then
			local dx, dy, dz = position.x - origin.x, position.y - origin.y, position.z - origin.z
			if math.sqrt(dx * dx + dy * dy + dz * dz) <= radius then
				table.insert(result, index)
			end
		end
	end
	return result
end

return Flare
