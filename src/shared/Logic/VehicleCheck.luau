--!strict
-- [순수] 지상 차량 서버 속도 점검(6a단계 vehicle-logic). 계약: docs/stages/stage-6a.md §3.3, 결정 D-133. 서버 VehicleService 가 운전자 있는 차량마다 cfg.CheckInterval 마다 부른다.
-- 사양: "서버 권한 ... 클라이언트 요청은 전부 서버에서 검증". 주행은 클라이언트 물리(네트워크 소유권)라서 서버의 유일한 방어는 이 점검이다 — 5b Logic/Flight.checkStep 의 "마지막 정상 위치 기준 거리 예산(토큰 버킷)"을
-- 수평 거리로 옮긴 것이다(Flight 는 건드리지 않는다). 수직 이동(낙하·점프·경사)은 속도 예산에서 빼고 대신 "지면 위 높이" 한도(Height)로만 막는다.
-- 이 모듈은 Roblox 를 모른다. cfg = Config.Vehicle.Check(표), 위치는 { x, y, z }, 시각은 now(서버 시각 초). 입력을 바꾸지 않는다. 설정 오류는 error, 외부 값(위치)은 코드로 처리.
--
-- checkStep(cfg, check, input) 규칙(이 순서):
--   1) Position 이 유한하지 않다 → Stop(Invalid), ReturnTo = LastGood.
--   2) dt = Now - LastGoodAt 가 0 이하이면 아무것도 하지 않는다(Stop = false, 상태 그대로).
--   3) Height = 지면 높이가 유한하면 Position.y - 지면 높이. Height > cfg.MaxHeightAboveGround → Stop(Height), ReturnTo = LastGood. (지면 높이를 모르면 이 검사는 건너뛴다)
--      지면 높이 = input.GroundAt(Position.x, Position.z)(그 자리 받침의 월드 높이: 높이 지형의 언덕·산·고지 기지·다리 상판)가 유한하면 그 값, 아니면 input.BaseY(평지 기준 한 값).
--      높이 지형(D-377)에서는 GroundAt 이 필수다: 산지·구릉·다리(GroundY 위로 최대 약 375·127)에서 평지 GroundY 로 재면 정상 주행 차량이 '공중에 뜸'으로 읽혀 강제 하차된다.
--   4) 거리 예산(토큰 버킷, 수평 거리만). 한도 = MaxSpeed(= VehicleDrive.topSpeed 가 이미 SpeedScale 을 곱한 값, 호출자가 계산) × cfg.SpeedTolerance (studs/초), 상한 = 한도 × cfg.StallAllowanceSeconds.
--      예산 = min(max(check.Budget, 0) + 한도 × dt, 상한), 거리 = 수평 거리(Position, LastGood). 거리 > 예산 → Violations + 1(LastGood·LastGoodAt·Budget 은 그대로 — 순간 이동이 사라지지 않게 마지막 정상 위치 기준으로 계속 잰다).
--      Violations >= cfg.ViolationTicks → Stop(Speed), ReturnTo = LastGood. 그보다 적으면 Stop = false.
--   5) 거리 <= 예산 → Violations = 0, LastGood = Position, LastGoodAt = Now, Budget = 예산 - 거리.
-- 한계(5b 와 같다): 점검 주기 사이의 순간 이동은 예산(한도 × StallAllowanceSeconds)만큼은 못 잡는다. 정지가 StallAllowanceSeconds 를 넘게 이어졌다 몰리면 정상 플레이어도 강제 정지될 수 있다.

local VehicleCheck = {}

local function isFinite(value: any): boolean
	return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

local function numberOf(cfg: any, key: string): number
	local value = if type(cfg) == "table" then cfg[key] else nil
	if not isFinite(value) then
		error("VehicleCheck: cfg." .. key .. " 는 유한한 숫자여야 한다", 3)
	end
	return value
end

export type Vec3 = { x: number, y: number, z: number }
export type Check = { LastGood: Vec3, LastGoodAt: number, Violations: number, Budget: number }

VehicleCheck.Reason = {
	Speed = "Speed", -- 속도 한도를 연속 cfg.ViolationTicks 번 넘음
	Height = "Height", -- 지면 위 높이가 cfg.MaxHeightAboveGround 를 넘음(즉시)
	Invalid = "Invalid", -- 위치가 유한하지 않음(즉시)
}

export type Verdict = {
	Stop: boolean, -- true 면 호출자가 강제 정지(속도 0·ReturnTo 로 되돌림·운전석 해제·잠금)를 한다
	Reason: string?, -- Stop 일 때 VehicleCheck.Reason 값
	Speed: number, -- 이번에 잰 수평 속도(거리 ÷ dt, 로그용 — 판정에는 쓰지 않는다)
	Height: number?, -- 지면 높이(GroundAt, 없으면 BaseY)를 알면 위치 y - 지면 높이
	Violations: number, -- 이번 점검 뒤 연속 위반 횟수
	ReturnTo: Vec3?, -- Stop 일 때 되돌릴 위치 = LastGood
}

local function copyCheck(check: Check): Check
	return {
		LastGood = { x = check.LastGood.x, y = check.LastGood.y, z = check.LastGood.z },
		LastGoodAt = check.LastGoodAt,
		Violations = check.Violations,
		Budget = check.Budget,
	}
end

-- 점검 시작(운전자가 앉은 순간·강제 정지 뒤 다시 시작할 때). position = 그때 차량 위치.
function VehicleCheck.newCheck(position: Vec3, now: number): Check
	return {
		LastGood = { x = position.x, y = position.y, z = position.z },
		LastGoodAt = now,
		Violations = 0,
		Budget = 0,
	}
end

-- 점검 한 번. input = { Position = 지금 차량 PrimaryPart 위치, Now, MaxSpeed = VehicleDrive.topSpeed(drive, VehicleSpeedScale)(studs/초),
--   GroundAt = (x, z) → 그 자리 받침의 월드 높이(nil 이나 유한하지 않은 값이면 모름. 서버는 높이 격자 지면과 다리 상판 중 높은 쪽),
--   BaseY = GroundAt 이 없거나 모를 때 쓰는 평지 지면 높이(MapService.getGroundY(), 모르면 nil) }.
function VehicleCheck.checkStep(
	cfg: any,
	check: Check,
	input: {
		Position: Vec3,
		Now: number,
		MaxSpeed: number,
		BaseY: number?,
		GroundAt: ((x: number, z: number) -> number?)?,
	}
): (Check, Verdict)
	local maxHeight = numberOf(cfg, "MaxHeightAboveGround")
	local tolerance = numberOf(cfg, "SpeedTolerance")
	local stallSeconds = numberOf(cfg, "StallAllowanceSeconds")
	local violationTicks = numberOf(cfg, "ViolationTicks")
	local position = input.Position
	local lastGood = check.LastGood
	local function stop(
		reason: string,
		speed: number,
		height: number?,
		violations: number,
		kept: Check
	): (Check, Verdict)
		return kept,
			{
				Stop = true,
				Reason = reason,
				Speed = speed,
				Height = height,
				Violations = violations,
				ReturnTo = { x = lastGood.x, y = lastGood.y, z = lastGood.z },
			}
	end

	-- 1) 위치가 유한하지 않다
	if not (isFinite(position.x) and isFinite(position.y) and isFinite(position.z)) then
		return stop(VehicleCheck.Reason.Invalid, 0, nil, check.Violations, copyCheck(check))
	end

	-- 2) 경과 시간이 없으면(또는 시계가 거꾸로 가면) 아무것도 하지 않는다
	local baseY = input.BaseY
	local groundAt = input.GroundAt
	if groundAt ~= nil then
		local here = groundAt(position.x, position.z)
		if isFinite(here) then
			baseY = here
		end
	end
	local height = if isFinite(baseY) then position.y - (baseY :: number) else nil
	local elapsed = input.Now - check.LastGoodAt
	if not (elapsed > 0) then
		return copyCheck(check), { Stop = false, Speed = 0, Height = height, Violations = check.Violations }
	end

	-- 3) 지면 위 높이
	if height ~= nil and height > maxHeight then
		return stop(VehicleCheck.Reason.Height, 0, height, check.Violations, copyCheck(check))
	end

	-- 4) 수평 거리 예산(마지막 정상 위치 기준)
	local maxSpeed = input.MaxSpeed
	if not isFinite(maxSpeed) or maxSpeed <= 0 then
		error("VehicleCheck.checkStep: MaxSpeed 는 유한한 양수여야 한다", 2)
	end
	local dx, dz = position.x - lastGood.x, position.z - lastGood.z
	local distance = math.sqrt(dx * dx + dz * dz)
	local speed = distance / elapsed
	local limit = maxSpeed * tolerance
	local credit = math.min(math.max(check.Budget, 0) + limit * elapsed, limit * stallSeconds)
	if distance > credit then
		local violations = check.Violations + 1
		local kept: Check = {
			LastGood = { x = lastGood.x, y = lastGood.y, z = lastGood.z },
			LastGoodAt = check.LastGoodAt,
			Violations = violations,
			Budget = check.Budget,
		}
		if violations >= violationTicks then
			return stop(VehicleCheck.Reason.Speed, speed, height, violations, kept)
		end
		return kept, { Stop = false, Speed = speed, Height = height, Violations = violations }
	end

	-- 5) 정상
	local accepted: Check = {
		LastGood = { x = position.x, y = position.y, z = position.z },
		LastGoodAt = input.Now,
		Violations = 0,
		Budget = credit - distance,
	}
	return accepted, { Stop = false, Speed = speed, Height = height, Violations = 0 }
end

return VehicleCheck
