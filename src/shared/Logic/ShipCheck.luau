--!strict
-- [순수] 함선 서버 점검(7a단계 ship-logic). 계약: docs/stages/stage-7a.md §3.2, 결정 D-174·D-176·D-180. 서버 VehicleService 가 운전자 있는 살아 있는 함선마다 공용 점검 틱(Config.Aircraft.Check.CheckInterval)에서 부른다.
-- 사양: "함선은 기준 미만 구간에 진입할 수 없다" · "서버 권한: 클라이언트 요청은 전부 서버에서 검증". 조종은 클라이언트 물리(네트워크 소유권)라서 서버의 방어는 이 점검뿐이다(충돌 피해 추정은 없다, D-181).
-- 6a VehicleCheck(수평 토큰 버킷)·6c AircraftCheck(3차원·낙하 예외)는 건드리지 않고 함선용으로 수면 높이 대역·항행 불가 연속 점검을 더한 별도 모듈이다. 낙하 예외는 없다(수면 높이가 대역 안이어야 한다).
-- 이 모듈은 Roblox 를 모른다. cfg = Config.Ship(섹션 전체: Check 를 읽는다), 위치는 { x, y, z }, 시각은 now(서버 시각 초). 입력을 바꾸지 않는다(새 표). 설정 오류는 error, 외부 값(위치)은 코드로 처리.
--
-- checkStep(cfg, check, input) 규칙(이 순서, 첫 해당에서 결정):
--   1) Position 이 유한하지 않다 → Stop(Invalid), ReturnTo = LastGood.
--   2) elapsed = Now - LastGoodAt 가 0 이하이면 아무것도 하지 않는다(Stop = false, 상태 그대로).
--   3) 수면 높이 대역: input.SurfaceY 가 유한할 때만. Deviation = Position.y - SurfaceY. Deviation > cfg.Check.WaterBand.Above 또는 Deviation < -cfg.Check.WaterBand.Below → Stop(Water)(즉시, 위반 횟수 무관), ReturnTo = LastGood.
--      (배가 날아오르거나 가라앉는 악용. 경계값은 위반이 아니다 — 초과일 때만.)
--   4) 항행 불가: input.Navigable == false 이면 NavTicks + 1, 아니면(true 또는 nil = 점검 생략) NavTicks = 0. NavTicks >= cfg.Check.NavViolationTicks → Stop(Nav), ReturnTo = LastGood(마지막 "항행 가능했던 정상" 위치).
--      Navigable == false 이지만 아직 한도 미만이면 Stop = false 로 돌려주고 이 틱의 위치는 정상으로 받아들이지 않는다(LastGood·LastGoodAt·Budget·Violations 그대로, NavTicks 만 갱신) — 속도 점검 6) 을 건너뛴다.
--   5) 수평 이동 예산(토큰 버킷, 6a VehicleCheck 와 같은 방식): 이동 Δ = Position - LastGood, 수평 거리 dxz(수직은 보지 않는다). 한도 L = input.MaxSpeed(= ShipDrive.maxSpeed, 호출자가 계산) × cfg.Check.SpeedTolerance,
--      예산 = min(max(check.Budget, 0) + L × elapsed, L × cfg.Check.StallAllowanceSeconds). dxz > 예산이면 위반: Violations + 1(LastGood·LastGoodAt·Budget 은 그대로 — 순간 이동이 사라지지 않게 마지막 정상 위치 기준으로 계속 잰다).
--      Violations >= cfg.Check.ViolationTicks → Stop(Speed), 아니면 Stop = false.
--   6) 위반 없음 → Violations = 0, LastGood = Position, LastGoodAt = Now, Budget = 예산 - dxz, NavTicks = 0.
-- 한계(6a·6c 와 같다): 점검 주기 사이의 순간 이동은 예산(한도 × StallAllowanceSeconds)만큼은 못 잡는다. 정지가 StallAllowanceSeconds 를 넘게 이어졌다 몰리면 정상 플레이어도 강제 정지될 수 있다.
-- 구현 메모: Verdict.Speed 는 수평 실제 거리 ÷ elapsed(수면·항행·비유한으로 멈출 때는 0). MaxSpeed 가 유한한 양수가 아니면 error(호출자 버그). Verdict 의 Reason·Speed·Violations·ReturnTo 필드 이름은 6a·6c 와 같아야 VehicleService.forceStop 이 그대로 읽는다.

local ShipCheck = {}

export type Vec3 = { x: number, y: number, z: number }
export type Check = { LastGood: Vec3, LastGoodAt: number, Violations: number, NavTicks: number, Budget: number }

ShipCheck.Reason = {
	Speed = "Speed", -- 수평 속도 한도를 연속 cfg.Check.ViolationTicks 번 넘음
	Nav = "Nav", -- 선체 중심이 항행 불가인 점검 틱이 연속 cfg.Check.NavViolationTicks 번
	Water = "Water", -- 선체 중심 높이가 목표 높이에서 WaterBand 를 벗어남(즉시)
	Invalid = "Invalid", -- 위치가 유한하지 않음(즉시)
}

export type Input = {
	Position: Vec3, -- 지금 차량 PrimaryPart 위치
	Now: number,
	MaxSpeed: number, -- ShipDrive.maxSpeed(stats, VehicleSpeedScale)(유한한 양수)
	SurfaceY: number?, -- ShipDrive.hullCenterY(MapService.getWaterY(), stats, 반높이). 모르면 nil → 수면 점검 건너뜀
	Navigable: boolean?, -- 선체 중심이 항행 가능한가(MapService.isNavigable(x, z)). nil → 항행 점검 건너뜀(맵 계획 없음·Debug.Ship.DisableNavCheck)
}

export type Verdict = {
	Stop: boolean, -- true 면 호출자가 강제 정지(속도 0·ReturnTo 로 되돌림·운전석 해제·잠금)를 한다
	Reason: string?, -- Stop 일 때 ShipCheck.Reason 값
	Speed: number, -- 이번에 잰 수평 속력(거리 ÷ elapsed, 로그용 — 판정에는 쓰지 않는다)
	Deviation: number?, -- SurfaceY 가 있으면 Position.y - SurfaceY
	Violations: number, -- 이번 점검 뒤 연속 속도 위반 횟수
	NavTicks: number, -- 이번 점검 뒤 연속 항행 불가 틱 수
	ReturnTo: Vec3?, -- Stop 일 때 되돌릴 위치 = LastGood
}

local function isFinite(value: any): boolean
	return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

local function numberOf(tbl: any, key: string, where: string): number
	local value = if type(tbl) == "table" then tbl[key] else nil
	if not isFinite(value) then
		error("ShipCheck: " .. where .. "." .. key .. " 는 유한한 숫자여야 한다", 3)
	end
	return value
end

local function tableOf(parent: any, key: string, where: string): any
	local value = if type(parent) == "table" then parent[key] else nil
	if type(value) ~= "table" then
		error("ShipCheck: " .. where .. "." .. key .. " 표가 없다", 3)
	end
	return value
end

local function copyCheck(check: Check): Check
	return {
		LastGood = { x = check.LastGood.x, y = check.LastGood.y, z = check.LastGood.z },
		LastGoodAt = check.LastGoodAt,
		Violations = check.Violations,
		NavTicks = check.NavTicks,
		Budget = check.Budget,
	}
end

-- 점검 시작(운전자가 앉은 순간·강제 정지 뒤 다시 시작할 때). position = 그때 차량 위치. Violations = NavTicks = Budget = 0.
function ShipCheck.newCheck(position: Vec3, now: number): Check
	return {
		LastGood = { x = position.x, y = position.y, z = position.z },
		LastGoodAt = now,
		Violations = 0,
		NavTicks = 0,
		Budget = 0,
	}
end

function ShipCheck.checkStep(cfg: any, check: Check, input: Input): (Check, Verdict)
	local rules = tableOf(cfg, "Check", "cfg")
	local band = tableOf(rules, "WaterBand", "cfg.Check")
	local above = numberOf(band, "Above", "cfg.Check.WaterBand")
	local below = numberOf(band, "Below", "cfg.Check.WaterBand")
	local tolerance = numberOf(rules, "SpeedTolerance", "cfg.Check")
	local stallSeconds = numberOf(rules, "StallAllowanceSeconds", "cfg.Check")
	local violationTicks = numberOf(rules, "ViolationTicks", "cfg.Check")
	local navViolationTicks = numberOf(rules, "NavViolationTicks", "cfg.Check")

	local position = input.Position
	local lastGood = check.LastGood
	local surfaceY = input.SurfaceY
	local deviation: number? = nil
	if isFinite(surfaceY) and isFinite(position.y) then
		deviation = position.y - (surfaceY :: number)
	end

	local function stop(reason: string, kept: Check, speed: number): (Check, Verdict)
		return kept,
			{
				Stop = true,
				Reason = reason,
				Speed = speed,
				Deviation = deviation,
				Violations = kept.Violations,
				NavTicks = kept.NavTicks,
				ReturnTo = { x = lastGood.x, y = lastGood.y, z = lastGood.z },
			}
	end

	-- 1) 위치가 유한하지 않다
	if not (isFinite(position.x) and isFinite(position.y) and isFinite(position.z)) then
		return stop(ShipCheck.Reason.Invalid, copyCheck(check), 0)
	end

	-- 2) 경과 시간이 없으면(또는 시계가 거꾸로 가면) 아무것도 하지 않는다
	local elapsed = input.Now - check.LastGoodAt
	if not (elapsed > 0) then
		return copyCheck(check),
			{
				Stop = false,
				Speed = 0,
				Deviation = deviation,
				Violations = check.Violations,
				NavTicks = check.NavTicks,
			}
	end

	-- 3) 수면 높이 대역(즉시, 경계는 위반이 아니다)
	if deviation ~= nil and (deviation > above or deviation < -below) then
		return stop(ShipCheck.Reason.Water, copyCheck(check), 0)
	end

	-- 4) 항행 불가 연속(이 틱의 위치는 정상으로 받지 않는다)
	local navTicks = 0
	if input.Navigable == false then
		navTicks = check.NavTicks + 1
		local kept = copyCheck(check)
		kept.NavTicks = navTicks
		if navTicks >= navViolationTicks then
			return stop(ShipCheck.Reason.Nav, kept, 0)
		end
		local dx, dz = position.x - lastGood.x, position.z - lastGood.z
		return kept,
			{
				Stop = false,
				Speed = math.sqrt(dx * dx + dz * dz) / elapsed,
				Deviation = deviation,
				Violations = kept.Violations,
				NavTicks = navTicks,
			}
	end

	-- 5) 수평 이동 예산(토큰 버킷, 수직은 보지 않는다)
	local maxSpeed = input.MaxSpeed
	if not isFinite(maxSpeed) or maxSpeed <= 0 then
		error("ShipCheck.checkStep: MaxSpeed 는 유한한 양수여야 한다", 2)
	end
	local dx, dz = position.x - lastGood.x, position.z - lastGood.z
	local distance = math.sqrt(dx * dx + dz * dz)
	local speed = distance / elapsed
	local limit = maxSpeed * tolerance
	local credit = math.min(math.max(check.Budget, 0) + limit * elapsed, limit * stallSeconds)

	if distance > credit then
		local kept = copyCheck(check)
		kept.Violations = check.Violations + 1
		kept.NavTicks = 0
		if kept.Violations >= violationTicks then
			return stop(ShipCheck.Reason.Speed, kept, speed)
		end
		return kept,
			{
				Stop = false,
				Speed = speed,
				Deviation = deviation,
				Violations = kept.Violations,
				NavTicks = 0,
			}
	end

	-- 6) 정상
	local accepted: Check = {
		LastGood = { x = position.x, y = position.y, z = position.z },
		LastGoodAt = input.Now,
		Violations = 0,
		NavTicks = 0,
		Budget = credit - distance,
	}
	return accepted, { Stop = false, Speed = speed, Deviation = deviation, Violations = 0, NavTicks = 0 }
end

return ShipCheck
