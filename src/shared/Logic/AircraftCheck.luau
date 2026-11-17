--!strict
-- [순수] 항공기 서버 점검(6c단계 air-logic). 계약: docs/stages/stage-6c.md §3.2, 결정 D-162·D-163. 서버 VehicleService 가 운전자 있는 항공기마다 cfg.Check.CheckInterval 마다 부른다.
-- 사양: "서버 권한 ... 클라이언트 요청은 전부 서버에서 검증". 조종은 클라이언트 물리(네트워크 소유권)라서 서버의 방어는 이 점검(+ AircraftCrash 충돌 추정)뿐이다.
-- 6a VehicleCheck(수평 거리 예산 + 지면 위 높이)는 건드리지 않고 항공용으로 3차원 예산·고도 하한·맵 경계·낙하 예외를 더한 별도 모듈이다(5b Flight.checkStep·6a VehicleCheck 와 같은 토큰 버킷 방식).
-- 이 모듈은 Roblox 를 모른다. cfg = Config.Aircraft(섹션 전체: Altitude·Bounds·Check 를 읽는다), 위치는 { x, y, z }, 시각은 now(서버 시각 초). 입력을 바꾸지 않는다(새 표). 설정 오류는 error, 외부 값(위치)은 코드로 처리.
--
-- checkStep(cfg, check, input) 규칙(이 순서, 첫 해당에서 결정):
--   1) Position 이 유한하지 않다 → Stop(Invalid), ReturnTo = LastGood.
--   2) elapsed = Now - LastGoodAt 가 0 이하면 아무것도 하지 않는다(Stop = false, 상태 그대로).
--   3) 고도: height = Position.y - BaseY(BaseY 가 유한할 때만). height > cfg.Altitude.MaxHeight + MaxMargin 또는 height < cfg.Altitude.MinHeight → Stop(Altitude)(즉시, 위반 횟수 무관), ReturnTo = LastGood.
--      BaseY = GroundY 고정 기준면(datum)이다(높이 지형 D-377에서도 그대로): 지상 차량 점검(VehicleCheck)과 달리 위치별 지형 높이를 쓰지 않는다. 고도 한계는 최고봉·도시 건물 지붕 위로 날 수 있게 정해져 있고
--      (Config.Aircraft.Altitude 주석·Config.Map.Heights.PeakMargin), 산 속(지형 아래)은 물리 충돌이 막으며, 하한은 기준면 아래로 빠지는 악용만 막는다.
--   4) 맵 경계: input.Half(맵 반변)가 유한하면 |x| 또는 |z| > Half + cfg.Bounds.ServerMargin → Stop(Bounds)(즉시), ReturnTo = LastGood.
--   5) 이동 예산(토큰 버킷 두 개). 이동 Δ = Position - LastGood, 수평 dxz, 위로 up = max(0, Δy), 아래로 down = max(0, -Δy).
--      · 3차원 예산: 낙하 예외 — downCharged = max(0, down - cfg.Check.FallSpeed·elapsed)(중력 낙하·급강하로 아래로 이동한 거리 중 FallSpeed 까지는 예산에서 뺀다). d3 = sqrt(dxz² + up² + downCharged²).
--        한도 L = MaxSpeed(= AircraftDrive.maxSpeed3D, 호출자가 계산) × cfg.Check.SpeedTolerance, 예산 = min(max(check.Budget, 0) + L·elapsed, L·cfg.Check.StallAllowanceSeconds). d3 > 예산이면 위반.
--      · 낙하 예산: 한도 F = cfg.Check.FallSpeed × SpeedTolerance, 예산 = min(max(check.FallBudget, 0) + F·elapsed, F·StallAllowanceSeconds). down > 예산이면 위반(낙하 속도 상한도 있다 — 중력보다 빠르게 내리꽂는 값은 못 만든다).
--      · 위반이 하나라도 있으면 Violations + 1(LastGood·LastGoodAt·예산은 그대로 — 순간 이동이 사라지지 않게 마지막 정상 위치 기준으로 계속 잰다). Violations >= cfg.Check.ViolationTicks → Stop(Speed), 아니면 Stop = false.
--   6) 위반 없음 → Violations = 0, LastGood = Position, LastGoodAt = Now, Budget = 3차원 예산 - d3, FallBudget = 낙하 예산 - down.
-- 한계(6a·5b 와 같다): 점검 주기 사이의 순간 이동은 예산(한도 × StallAllowanceSeconds)만큼은 못 잡는다. 정지가 StallAllowanceSeconds 를 넘게 이어졌다 몰리면 정상 플레이어도 강제 정지될 수 있다.
-- 구현 메모: Verdict.Speed 는 3차원 실제 거리 ÷ elapsed(고도·경계·비유한으로 즉시 멈출 때는 6a 처럼 0). MaxSpeed 가 유한한 양수가 아니면 error(호출자 버그).

local AircraftCheck = {}

export type Vec3 = { x: number, y: number, z: number }
export type Check = { LastGood: Vec3, LastGoodAt: number, Violations: number, Budget: number, FallBudget: number }

AircraftCheck.Reason = {
	Speed = "Speed", -- 3차원 속도 또는 낙하 속도 한도를 연속 cfg.Check.ViolationTicks 번 넘음
	Altitude = "Altitude", -- 지면 대비 높이가 cfg.Altitude 의 상한(MaxHeight + MaxMargin) 초과 또는 하한(MinHeight) 미만(즉시)
	Bounds = "Bounds", -- 맵 경계를 cfg.Bounds.ServerMargin 넘게 벗어남(즉시)
	Invalid = "Invalid", -- 위치가 유한하지 않음(즉시)
}

export type Input = {
	Position: Vec3, -- 지금 차량 PrimaryPart 위치
	Now: number,
	MaxSpeed: number, -- AircraftDrive.maxSpeed3D(model, stats, VehicleSpeedScale)(유한한 양수)
	BaseY: number?, -- 고도 기준면 = GroundY(MapService.getGroundY(), 지형 높이가 아니다. 모르면 nil → 고도 검사 건너뜀)
	Half: number?, -- 맵 반변(Config.Map.Size / 2, 모르면 nil → 경계 검사 건너뜀)
}

export type Verdict = {
	Stop: boolean, -- true 면 호출자가 강제 정지(속도 0·ReturnTo 로 되돌림·운전석 해제·잠금)를 한다
	Reason: string?, -- Stop 일 때 AircraftCheck.Reason 값
	Speed: number, -- 이번에 잰 3차원 속력(거리 ÷ elapsed, 로그용 — 판정에는 쓰지 않는다)
	Height: number?, -- BaseY 가 있으면 위치 y - BaseY
	Violations: number, -- 이번 점검 뒤 연속 위반 횟수
	ReturnTo: Vec3?, -- Stop 일 때 되돌릴 위치 = LastGood
}

local function isFinite(value: any): boolean
	return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

local function numberOf(tbl: any, key: string, where: string): number
	local value = if type(tbl) == "table" then tbl[key] else nil
	if not isFinite(value) then
		error("AircraftCheck: " .. where .. "." .. key .. " 는 유한한 숫자여야 한다", 3)
	end
	return value
end

local function tableOf(parent: any, key: string): any
	local value = if type(parent) == "table" then parent[key] else nil
	if type(value) ~= "table" then
		error("AircraftCheck: cfg." .. key .. " 표가 없다", 3)
	end
	return value
end

local function copyCheck(check: Check): Check
	return {
		LastGood = { x = check.LastGood.x, y = check.LastGood.y, z = check.LastGood.z },
		LastGoodAt = check.LastGoodAt,
		Violations = check.Violations,
		Budget = check.Budget,
		FallBudget = check.FallBudget,
	}
end

-- 점검 시작(운전자가 앉은 순간·강제 정지 뒤 다시 시작할 때). position = 그때 차량 위치. Budget = FallBudget = 0.
function AircraftCheck.newCheck(position: Vec3, now: number): Check
	return {
		LastGood = { x = position.x, y = position.y, z = position.z },
		LastGoodAt = now,
		Violations = 0,
		Budget = 0,
		FallBudget = 0,
	}
end

function AircraftCheck.checkStep(cfg: any, check: Check, input: Input): (Check, Verdict)
	local altitude = tableOf(cfg, "Altitude")
	local bounds = tableOf(cfg, "Bounds")
	local rules = tableOf(cfg, "Check")
	local maxHeight = numberOf(altitude, "MaxHeight", "cfg.Altitude")
	local maxMargin = numberOf(altitude, "MaxMargin", "cfg.Altitude")
	local minHeight = numberOf(altitude, "MinHeight", "cfg.Altitude")
	local serverMargin = numberOf(bounds, "ServerMargin", "cfg.Bounds")
	local fallSpeed = numberOf(rules, "FallSpeed", "cfg.Check")
	local tolerance = numberOf(rules, "SpeedTolerance", "cfg.Check")
	local stallSeconds = numberOf(rules, "StallAllowanceSeconds", "cfg.Check")
	local violationTicks = numberOf(rules, "ViolationTicks", "cfg.Check")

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
		return stop(AircraftCheck.Reason.Invalid, 0, nil, check.Violations, copyCheck(check))
	end

	-- 2) 경과 시간이 없으면(또는 시계가 거꾸로 가면) 아무것도 하지 않는다
	local baseY = input.BaseY
	local height = if isFinite(baseY) then position.y - (baseY :: number) else nil
	local elapsed = input.Now - check.LastGoodAt
	if not (elapsed > 0) then
		return copyCheck(check), { Stop = false, Speed = 0, Height = height, Violations = check.Violations }
	end

	-- 3) 고도 상한·하한(즉시)
	if height ~= nil and (height > maxHeight + maxMargin or height < minHeight) then
		return stop(AircraftCheck.Reason.Altitude, 0, height, check.Violations, copyCheck(check))
	end

	-- 4) 맵 경계(즉시)
	local half = input.Half
	if isFinite(half) then
		local limit = (half :: number) + serverMargin
		if math.abs(position.x) > limit or math.abs(position.z) > limit then
			return stop(AircraftCheck.Reason.Bounds, 0, height, check.Violations, copyCheck(check))
		end
	end

	-- 5) 이동 예산 두 개(마지막 정상 위치 기준)
	local maxSpeed = input.MaxSpeed
	if not isFinite(maxSpeed) or maxSpeed <= 0 then
		error("AircraftCheck.checkStep: MaxSpeed 는 유한한 양수여야 한다", 2)
	end
	local dx, dy, dz = position.x - lastGood.x, position.y - lastGood.y, position.z - lastGood.z
	local horizontal2 = dx * dx + dz * dz
	local up = math.max(0, dy)
	local down = math.max(0, -dy)
	local downCharged = math.max(0, down - fallSpeed * elapsed)
	local distance3 = math.sqrt(horizontal2 + up * up + downCharged * downCharged)
	local speed = math.sqrt(horizontal2 + dy * dy) / elapsed

	local limit = maxSpeed * tolerance
	local credit = math.min(math.max(check.Budget, 0) + limit * elapsed, limit * stallSeconds)
	local fallLimit = fallSpeed * tolerance
	local fallCredit = math.min(math.max(check.FallBudget, 0) + fallLimit * elapsed, fallLimit * stallSeconds)

	if distance3 > credit or down > fallCredit then
		local violations = check.Violations + 1
		local kept: Check = {
			LastGood = { x = lastGood.x, y = lastGood.y, z = lastGood.z },
			LastGoodAt = check.LastGoodAt,
			Violations = violations,
			Budget = check.Budget,
			FallBudget = check.FallBudget,
		}
		if violations >= violationTicks then
			return stop(AircraftCheck.Reason.Speed, speed, height, violations, kept)
		end
		return kept, { Stop = false, Speed = speed, Height = height, Violations = violations }
	end

	-- 6) 정상
	local accepted: Check = {
		LastGood = { x = position.x, y = position.y, z = position.z },
		LastGoodAt = input.Now,
		Violations = 0,
		Budget = credit - distance3,
		FallBudget = fallCredit - down,
	}
	return accepted, { Stop = false, Speed = speed, Height = height, Violations = 0 }
end

return AircraftCheck
