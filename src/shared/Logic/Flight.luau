--!strict
-- [순수] 항공형 비행·착륙 규칙(5b단계). 계약: docs/stages/stage-5b.md §3.3, 결정 D-123~D-125. 서버 FlightService(토글 판정·속도/고도 점검), 클라이언트 FlightController(목표 속도), MonsterService(지상 속도)가 쓴다.
-- 사양: "항공형: 속도 위주. 비행과 착륙(지상 이동)을 전환할 수 있다." 이동 자체는 클라이언트 물리(네트워크 소유권)이므로 서버의 유일한 방어는 이 모듈의 점검 규칙(checkStep)이다.
-- 이 모듈은 Roblox 를 모른다. 설정은 cfg = Config.Monster.Flight(표), 위치·속도는 { x, y, z }, 시각은 now(서버 시각, 초). 상태 테이블은 호출자가 소유하고 이 모듈은 새 테이블을 돌려준다(입력 변경 없음).
-- 외부 값(Attribute 원본·입력 축·위치)은 오류 대신 안전한 값/코드로 처리하고, 설정 오류(cfg 키가 없거나 숫자가 아님)는 error 로 빨리 드러낸다.

local Flight = {}

local function isFinite(value: any): boolean
	return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

-- 설정 값 읽기: cfg[key] 가 유한한 숫자가 아니면 설정 오류로 error
local function numberOf(cfg: any, key: string): number
	local value = cfg[key]
	if not isFinite(value) then
		error("Flight: cfg." .. key .. " 는 유한한 숫자여야 한다", 3)
	end
	return value
end

export type Vec3 = { x: number, y: number, z: number }

-- 서버가 괴수마다 가지는 비행 상태. Flying = 지금 비행 중(Character Attribute MonsterFlying 의 근원), LastToggleAt = 마지막 전환 성공 시각, LockedUntil = 이 시각 전에는 이륙 불가(강제 착륙 뒤)
export type State = { Flying: boolean, LastToggleAt: number?, LockedUntil: number? }

-- 토글 판정 입력. 서버가 자기 상태에서 만든다(클라이언트 값은 없다).
export type ToggleInput = {
	HasBody: boolean, -- 접속 중이고 살아 있는 괴수 몸(MonsterService.getMonsterId ~= nil)이 있다
	Faction: string?, -- FactionService.getFaction
	MonsterFaction: string, -- Names.Faction.Monster
	Alive: boolean, -- SpawnService.getPhase == "Alive" 이고 Humanoid.Health > 0
	SpawnHeld: boolean, -- SpawnService.isSpawnHeld()(맵 생성 중 전역 스폰 열쇠가 닫힘)
	CanFly: boolean, -- Data/Habitats.Info[그 괴수의 서식지].CanFly
	Now: number,
}

-- 토글 판정 코드. 검사 순서 = 이 표의 순서: NoBody → WrongFaction → NotAlive → SpawnHeld → Disabled → NotFlyer → Locked → Cooldown → Ok.
Flight.Code = {
	Ok = "Ok", -- 전환했다(비행 ↔ 착륙)
	NoBody = "NoBody", -- 접속·괴수 몸 없음
	WrongFaction = "WrongFaction", -- 괴수 진영이 아님
	NotAlive = "NotAlive", -- 살아 있지 않음(사망·부활 대기)
	SpawnHeld = "SpawnHeld", -- 스폰 게이트가 닫혀 있음(맵 생성 중)
	Disabled = "Disabled", -- cfg.Enabled ~= true
	NotFlyer = "NotFlyer", -- 비행 불가 서식지(육지·바다)
	Locked = "Locked", -- 강제 착륙 뒤 잠금 중(이륙만 막는다. 착륙은 언제나 가능)
	Cooldown = "Cooldown", -- 마지막 전환 뒤 cfg.ToggleCooldown 이 안 지남(이륙·착륙 모두)
}

-- 서버 점검 상태. LastGood = 마지막으로 "정상"이라고 받아들인 위치, LastGoodAt = 그 시각, Violations = 연속 위반 횟수,
-- Budget = LastGoodAt 시점에 모아 둔 이동 거리 예산(studs, 토큰 버킷. 클라이언트 패킷이 잠깐 멈췄다가 따라붙는 정상 플레이를 받아 주는 몫).
export type Check = { LastGood: Vec3, LastGoodAt: number, Violations: number, Budget: number }
Flight.Reason = {
	Speed = "Speed", -- 속도 한도를 연속 cfg.ViolationTicks 번 넘음
	Altitude = "Altitude", -- 고도가 cfg.MaxAltitude + cfg.AltitudeMargin 을 넘음(즉시)
	Invalid = "Invalid", -- 위치가 유한하지 않음(즉시)
}
export type Verdict = {
	ForceLand: boolean, -- true 면 호출자가 강제 착륙(Attribute 해제 + ReturnTo 로 되돌림)을 한다
	Reason: string?, -- ForceLand 일 때 Flight.Reason 값
	Speed: number, -- 이번에 잰 속도(studs/초, LastGood 기준)
	Altitude: number?, -- BaseY 가 있으면 위치 y - BaseY
	Violations: number, -- 이번 점검 뒤 연속 위반 횟수
	ReturnTo: Vec3?, -- ForceLand 일 때 되돌릴 위치 = LastGood
}

export type Limits = { Horizontal: number, Vertical: number, Total: number }

export type VelocityInput = {
	MoveX: number, -- 월드 좌표 수평 이동 입력(Humanoid.MoveDirection.X). 길이 0~1(카메라 기준 WASD·스틱 모두)
	MoveZ: number,
	Up: number, -- -1(하강) ~ 1(상승)
	Speed: number, -- 수평 최고 속도(studs/초) = Character Attribute MonsterFlightSpeed(서버가 이륙 때 limits(cfg, 능력치 WalkSpeed).Horizontal 로 설정). 지상 속도 배율과 무관하게 서버 점검 한도와 같은 근원이다
	Altitude: number?, -- 지면 대비 고도(모르면 nil = 고도 제한 없음)
}

function Flight.newState(): State
	return { Flying = false, LastToggleAt = nil, LockedUntil = nil }
end

-- 토글 판정. 코드 순서는 Flight.Code 표. Ok 이면 (Ok, Flying 이 뒤집히고 LastToggleAt = Now 인 새 상태), 아니면 (코드, 입력 상태 그대로의 복사본).
-- Locked 는 "지금 착륙 상태(Flying == false)이고 LockedUntil ~= nil 이고 Now < LockedUntil" 일 때만. Cooldown 은 LastToggleAt ~= nil 이고 Now - LastToggleAt < cfg.ToggleCooldown.
function Flight.tryToggle(cfg: any, state: State, input: ToggleInput): (string, State)
	local function reject(code: string): (string, State)
		return code, table.clone(state)
	end
	if not input.HasBody then
		return reject(Flight.Code.NoBody)
	end
	if input.Faction == nil or input.Faction ~= input.MonsterFaction then
		return reject(Flight.Code.WrongFaction)
	end
	if not input.Alive then
		return reject(Flight.Code.NotAlive)
	end
	if input.SpawnHeld then
		return reject(Flight.Code.SpawnHeld)
	end
	if cfg.Enabled ~= true then
		return reject(Flight.Code.Disabled)
	end
	if not input.CanFly then
		return reject(Flight.Code.NotFlyer)
	end
	local lockedUntil = state.LockedUntil
	if not state.Flying and lockedUntil ~= nil and input.Now < lockedUntil then
		return reject(Flight.Code.Locked)
	end
	local lastToggleAt = state.LastToggleAt
	if lastToggleAt ~= nil and input.Now - lastToggleAt < numberOf(cfg, "ToggleCooldown") then
		return reject(Flight.Code.Cooldown)
	end
	return Flight.Code.Ok, { Flying = not state.Flying, LastToggleAt = input.Now, LockedUntil = lockedUntil }
end

-- 강제 착륙한 뒤의 새 상태: Flying = false, LastToggleAt = now, LockedUntil = now + cfg.ForcedLockSeconds.
function Flight.forceLand(cfg: any, _state: State, now: number): State
	return { Flying = false, LastToggleAt = now, LockedUntil = now + numberOf(cfg, "ForcedLockSeconds") }
end

-- 속도 한도. Horizontal = min(max(walkSpeed, 0) × cfg.SpeedMultiplier, cfg.MaxSpeed), Vertical = cfg.VerticalSpeed, Total = 두 값의 피타고라스 합(√(H²+V²)). walkSpeed 가 유한하지 않으면 0 으로 본다.
function Flight.limits(cfg: any, walkSpeed: number): Limits
	local walk = if isFinite(walkSpeed) then math.max(walkSpeed, 0) else 0
	local horizontal = math.min(walk * numberOf(cfg, "SpeedMultiplier"), numberOf(cfg, "MaxSpeed"))
	local vertical = numberOf(cfg, "VerticalSpeed")
	return {
		Horizontal = horizontal,
		Vertical = vertical,
		Total = math.sqrt(horizontal * horizontal + vertical * vertical),
	}
end

-- 클라이언트 목표 속도 벡터(월드 좌표). 수평 = (MoveX, MoveZ) 를 길이 1 이하로 정규화(대각선이 √2 배로 빨라지지 않게, 유한하지 않은 값은 0)해 min(max(Speed, 0), cfg.MaxSpeed)를 곱하고(Speed 가 유한하지 않으면 0),
-- 수직 = clamp(Up, -1, 1)(유한하지 않으면 0) × cfg.VerticalSpeed. Altitude ~= nil 이고 Altitude >= cfg.MaxAltitude 이면 위쪽 성분(양수)은 0(고도 제한, 내려가는 것은 허용).
function Flight.targetVelocity(cfg: any, input: VelocityInput): Vec3
	local moveX = if isFinite(input.MoveX) then input.MoveX else 0
	local moveZ = if isFinite(input.MoveZ) then input.MoveZ else 0
	local length = math.sqrt(moveX * moveX + moveZ * moveZ)
	if length > 1 then
		moveX, moveZ = moveX / length, moveZ / length
	end
	local speed = if isFinite(input.Speed) then math.min(math.max(input.Speed, 0), numberOf(cfg, "MaxSpeed")) else 0
	local up = if isFinite(input.Up) then math.clamp(input.Up, -1, 1) else 0
	local vertical = up * numberOf(cfg, "VerticalSpeed")
	local altitude = input.Altitude
	if altitude ~= nil and altitude >= numberOf(cfg, "MaxAltitude") and vertical > 0 then
		vertical = 0
	end
	return { x = moveX * speed, y = vertical, z = moveZ * speed }
end

-- 고도 = rootY - baseY. 둘 중 하나라도 유한하지 않으면 nil.
function Flight.altitude(rootY: number, baseY: number?): number?
	if not isFinite(rootY) or not isFinite(baseY) then
		return nil
	end
	return rootY - (baseY :: number)
end

-- (x, z) 를 길이 1 로 정규화한 수평 방향. 길이가 minLength 보다 짧거나 유한하지 않으면 nil(방향 없음 — 거의 수직인 카메라 시선에서 몸이 튀지 않게 호출자가 이전 방향을 유지).
function Flight.flatDirection(x: number, z: number, minLength: number): { x: number, z: number }?
	if not isFinite(x) or not isFinite(z) or not isFinite(minLength) then
		return nil
	end
	local length = math.sqrt(x * x + z * z)
	if length == 0 or length < minLength then
		return nil
	end
	return { x = x / length, z = z / length }
end

-- 점검 시작(이륙 순간). position 은 이륙 때 루트 위치.
function Flight.newCheck(position: Vec3, now: number): Check
	return {
		LastGood = { x = position.x, y = position.y, z = position.z },
		LastGoodAt = now,
		Violations = 0,
		Budget = 0,
	}
end

-- 서버 점검 한 번(cfg.CheckInterval 마다). input = { Position = 지금 루트 위치, Now, WalkSpeed = 서버가 아는 능력치 WalkSpeed, BaseY = Attr.MonsterFlightBaseY 값(없으면 nil) }.
-- 규칙(이 순서):
--   1) Position 이 유한하지 않다 → ForceLand(Invalid), ReturnTo = LastGood.
--   2) dt = Now - LastGoodAt 가 0 이하면 아무것도 하지 않는다(ForceLand = false, 상태 그대로).
--   3) Altitude = Flight.altitude(Position.y, BaseY). Altitude ~= nil 이고 Altitude > cfg.MaxAltitude + cfg.AltitudeMargin → ForceLand(Altitude), ReturnTo = LastGood.
--   4) 거리 예산(토큰 버킷). 한도 = limits(cfg, WalkSpeed).Total × cfg.SpeedTolerance(studs/초), 상한 = 한도 × cfg.StallAllowanceSeconds.
--      예산 = min(check.Budget + 한도 × dt, 상한), 거리 = 거리(Position, LastGood). 거리 > 예산 → Violations + 1(LastGood·LastGoodAt·Budget 은 그대로 —
--      순간 이동이 사라지지 않게 "마지막 정상 위치" 기준으로 계속 잰다. 위반 중에도 dt 가 쌓여 예산은 상한까지 늘어난다).
--      Violations >= cfg.ViolationTicks → ForceLand(Speed), ReturnTo = LastGood. 그보다 적으면 ForceLand = false.
--   5) 거리 <= 예산 → Violations = 0, LastGood = Position, LastGoodAt = Now, Budget = 예산 - 거리.
--      (Verdict.Speed 는 로그용 참고값 = 거리 ÷ dt 이고 판정에는 쓰지 않는다.)
-- 한계: 점검 주기 사이의 순간 이동은 예산만큼은 못 잡는다. 오래 얌전히 날면 예산이 상한(한도 × StallAllowanceSeconds)까지 차므로 한 번에 그만큼(Config 기준 약 314 studs)은 순간 이동할 수 있고,
--      그 뒤 다시 차는 속도는 한도(초당)다. 반대로 클라이언트 패킷 지연·서버 지연으로 위치가 StallAllowanceSeconds 이내로 멈췄다가 한꺼번에 따라붙는 정상 플레이는 예산으로 받아 주어 착륙시키지 않는다.
function Flight.checkStep(
	cfg: any,
	check: Check,
	input: { Position: Vec3, Now: number, WalkSpeed: number, BaseY: number? }
): (Check, Verdict)
	local position = input.Position
	local lastGood = check.LastGood
	local function forceLand(reason: string, speed: number, altitude: number?): (Check, Verdict)
		return table.clone(check),
			{
				ForceLand = true,
				Reason = reason,
				Speed = speed,
				Altitude = altitude,
				Violations = check.Violations,
				ReturnTo = { x = lastGood.x, y = lastGood.y, z = lastGood.z },
			}
	end

	-- 1) 위치가 유한하지 않다
	if not (isFinite(position.x) and isFinite(position.y) and isFinite(position.z)) then
		return forceLand(Flight.Reason.Invalid, 0, nil)
	end

	-- 2) 경과 시간이 없으면(또는 시계가 거꾸로 가면) 아무것도 하지 않는다
	local altitude = Flight.altitude(position.y, input.BaseY)
	local elapsed = input.Now - check.LastGoodAt
	if not (elapsed > 0) then
		return table.clone(check), { ForceLand = false, Speed = 0, Altitude = altitude, Violations = check.Violations }
	end

	-- 3) 고도
	if altitude ~= nil and altitude > numberOf(cfg, "MaxAltitude") + numberOf(cfg, "AltitudeMargin") then
		return forceLand(Flight.Reason.Altitude, 0, altitude)
	end

	-- 4) 거리 예산(마지막 정상 위치 기준). 예산 = 모아 둔 몫 + 한도 × 경과 시간, 상한 = 한도 × StallAllowanceSeconds
	local dx, dy, dz = position.x - lastGood.x, position.y - lastGood.y, position.z - lastGood.z
	local distance = math.sqrt(dx * dx + dy * dy + dz * dz)
	local speed = distance / elapsed
	local limit = Flight.limits(cfg, input.WalkSpeed).Total * numberOf(cfg, "SpeedTolerance")
	local credit = math.min(math.max(check.Budget, 0) + limit * elapsed, limit * numberOf(cfg, "StallAllowanceSeconds"))
	if distance > credit then
		local violations = check.Violations + 1
		local kept: Check =
			{ Budget = check.Budget, LastGood = lastGood, LastGoodAt = check.LastGoodAt, Violations = violations }
		if violations >= numberOf(cfg, "ViolationTicks") then
			return kept,
				{
					ForceLand = true,
					Reason = Flight.Reason.Speed,
					Speed = speed,
					Altitude = altitude,
					Violations = violations,
					ReturnTo = { x = lastGood.x, y = lastGood.y, z = lastGood.z },
				}
		end
		return kept, { ForceLand = false, Speed = speed, Altitude = altitude, Violations = violations }
	end

	-- 5) 정상
	local accepted: Check = {
		LastGood = { x = position.x, y = position.y, z = position.z },
		LastGoodAt = input.Now,
		Violations = 0,
		Budget = credit - distance,
	}
	return accepted, { ForceLand = false, Speed = speed, Altitude = altitude, Violations = 0 }
end

-- 착륙해 걷는 동안의 지상 속도 = (cfg.Enabled == true 이고 canFly)이면 walkSpeed × cfg.GroundSpeedMultiplier, 아니면 walkSpeed 그대로. MonsterService.writeStats 가 Humanoid.WalkSpeed 에 쓴다.
function Flight.groundWalkSpeed(cfg: any, canFly: boolean, walkSpeed: number): number
	if cfg.Enabled == true and canFly then
		return walkSpeed * numberOf(cfg, "GroundSpeedMultiplier")
	end
	return walkSpeed
end

-- 클라이언트가 비행 제약을 유지해야 하는가 = flag(Attribute MonsterFlying 원본)이 true 이고 alive 이고 hasBody. 그 밖(nil·false·문자열 포함)은 false.
function Flight.shouldBeFlying(flag: any, alive: boolean, hasBody: boolean): boolean
	return flag == true and alive and hasBody
end

return Flight
