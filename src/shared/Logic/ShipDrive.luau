--!strict
-- [순수] 함선 아케이드 조종(7a단계 ship-logic). 계약: docs/stages/stage-7a.md §3.1, 결정 D-173·D-174·D-177·D-178. 클라이언트 ShipDriveController(운전자 클라이언트 물리)와 서버 VehicleService(소환 자세·점검 한도)가 쓴다.
-- 사양: "함선과 바다형 괴수는 바다와, 폭이 기준값 이상인 강 구간만 항행할 수 있다. 함선은 기준 미만 구간에 진입할 수 없다." "PC·모바일 모두 지원(함선 조종)". 부력·파도는 시뮬레이션하지 않고 수면 높이에 붙잡는다(D-177).
-- 이 모듈은 Roblox 를 모른다. cfg = Config.Ship(섹션 전체: Nav·Surface 를 읽는다), stats = cfg.Stats[함선 ID], scale = 차량 Attr VehicleSpeedScale(유한한 양수, 아니면 1). 길이 studs, 속도 studs/초, 각도는 라디안.
-- 입력 약속(6a VehicleDrive 와 같다): Throttle ∈ [-1, 1](+1 = 전진), Steer ∈ [-1, 1](+1 = 오른쪽). 입력 정리(데드존)는 컨트롤러가 VehicleDrive.sanitizeInput 으로 먼저 하고, step 안은 비유한 → 0·[-1, 1] 클램프만 한다.
-- 외부 값(비유한·범위 밖 입력, 문맥의 좌표)은 오류 대신 안전한 값으로 처리하고, 설정 오류(cfg·stats 키 없음·숫자 아님)는 error 로 드러낸다. 입력·상태·표를 바꾸지 않고 새 표를 돌려준다.
--
-- 좌표·방위 규약: 앞 = 차체 -Z. 명령 방위 yaw 는 CFrame.Angles(0, yaw, 0) 의 Yaw 라서 앞 단위벡터 = (-sin yaw, -cos yaw)(수평). 양수 yaw = 위에서 보아 반시계 = 왼쪽(Roblox). 상태 Yaw 는 (-π, π] 로 정규화한다.
--
-- step(cfg, stats, scale, state, input, ctx, dt) → (State, Output) 규칙(이 순서):
--   0) dt 가 유한하지 않거나 0 이하이면 속도·방위는 상태 그대로(회전·가감속 없음)이고 4)~6)의 출력만 현재 상태로 계산한다.
--   1) 목표 속도: Throttle > 0 → MaxSpeed × scale × Throttle, Throttle < 0 → -(MaxSpeed × scale × ReverseRatio × |Throttle|), 0 → 0.
--   2) 속도 변화율(studs/초²): Throttle == 0 → Deceleration(물 저항, 0 쪽으로), 현재 속도와 목표 속도의 부호가 반대(전진 중 후진 입력 등) → Brake, 그 밖에 |목표| >= |현재| 이면 Acceleration, 아니면 Deceleration.
--      새 속도 = 현재 속도를 목표 쪽으로 rate × dt 만큼 옮기되 목표를 넘지 않는다(6a VehicleDrive 와 같은 규칙, 스텝 크기 dt 에 무관하게 같은 곡선).
--   3) 선회: turnRate(stats, scale, 새 속도) = rad(TurnRate) × (StillTurnRatio + (1 - StillTurnRatio) × min(1, |새 속도| / (MaxSpeed × scale × TurnFullSpeedRatio))) — 정지 중에도 느리게 돌 수 있고 속력에 비례해 커진다.
--      방위 변화 = -Steer × turnRate × direction × dt(direction = 새 속도 < 0 ? -1 : 1 — 후진 중 조타가 뒤집힌다, 6a 차량과 같다). 새 Yaw = 정규화(Yaw + 변화).
--   4) 항행 불가 방향 차단(D-174 (가)): ctx.Navigable 이 함수일 때만. 진행 방향 s = |새 속도| >= cfg.Nav.ProbeMinSpeed 이면 sign(새 속도), 아니면 sign(Throttle)(0 이면 탐침 없음).
--      탐침점 = (ctx.X, ctx.Z) + s × 앞 단위벡터(새 Yaw) × (ctx.HalfLength + cfg.Nav.ProbeMargin). Navigable(탐침점) == false 이면 Blocked = true 이고, 새 속도가 s 방향(새 속도 × s > 0)이면 새 속도를 0 으로 만든다(해안·좁은 강 앞에서 멈춤).
--      반대 방향(후진·선회)은 막지 않는다. ctx.Navigable 이 nil(항행 마스크를 아직 못 받음)이면 막지 않고 Blocked = false(서버 ShipCheck 가 막는다, D-174).
--   5) 수직 속도: ctx.Y 와 ctx.SurfaceY 가 유한하면 clamp((SurfaceY - Y) × cfg.Surface.HoldGain, -MaxVerticalSpeed, MaxVerticalSpeed), 아니면 0(선체를 흘수선에 붙잡는다).
--   6) Velocity = (앞.x × 새 속도, 수직 속도, 앞.z × 새 속도). YawRate = 방위 변화 / dt(dt 가 유효하지 않으면 0, Roblox 부호). Speed = 새 속도, TargetSpeed = 1) 의 값.
--
-- 시험이 고정하는 것: 기종별 가감속(구축함 > 전함 > 항모)·후진 비율·정지 중 선회(느리게)·선회 각속도가 속력에 비례(정지 < 반속도 <= 전권)·선회 부호(오른쪽 = yaw 감소)·후진 조타 반전·scale·비정상 입력·dt <= 0·
--   항행 불가 앞에서 전진 속도 0(후진·선회는 허용)·정지 중 막힌 쪽으로 가속 불가·Navigable nil 이면 막지 않음·수면 높이 P 제어(위·아래·상한)·SurfaceY nil 이면 수직 속도 0.

local ShipDrive = {}

export type Vec3 = { x: number, y: number, z: number }
export type State = { Speed: number, Yaw: number } -- Speed = 앞(-Z) 쪽 부호 있는 속도(후진 = 음수), Yaw = 명령 방위(라디안, 정규화)
export type Input = { Throttle: number, Steer: number }
export type Context = {
	X: number, -- 선체 중심(PrimaryPart) 월드 x
	Z: number,
	Y: number?, -- 선체 중심 높이(없으면 수직 속도 0)
	SurfaceY: number?, -- 목표 선체 중심 높이 = hullCenterY(waterY, stats, 반높이)
	HalfLength: number, -- 선체 반길이(= 몸체 Size.Z / 2)
	Navigable: ((x: number, z: number) -> boolean)?, -- 항행 가능 판정(클라이언트 = NavPack.isNavigable 를 묶은 함수). nil = 아직 모름
}
export type Output = {
	Velocity: Vec3, -- LinearVelocity.VectorVelocity
	Yaw: number, -- 목표 방위(= 새 상태의 Yaw). AlignOrientation.CFrame = CFrame.Angles(0, Yaw, 0)
	YawRate: number, -- 라디안/초(Roblox 부호). 표시·시험용
	Speed: number, -- 새 속도(상태의 Speed 와 같다)
	TargetSpeed: number,
	Blocked: boolean, -- 4) 에서 항행 불가 때문에 막혔는가(HUD '항행 불가 구간' 경고)
}

local TWO_PI = 2 * math.pi

local function isFinite(value: any): boolean
	return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

-- -0 을 0 으로(부호 없는 영 — 표시·비교용)
local function clean(value: number): number
	return value + 0
end

-- 설정 숫자 읽기(설정 오류면 error). positive = true 면 0 초과여야 한다.
local function numberOf(tbl: any, key: string, where: string, positive: boolean): number
	local value = if type(tbl) == "table" then tbl[key] else nil
	if not isFinite(value) or (positive and value <= 0) then
		error(
			"ShipDrive: "
				.. where
				.. "."
				.. key
				.. " 는 유한한 "
				.. (if positive then "양수" else "숫자")
				.. "여야 한다",
			3
		)
	end
	return value
end

local function sectionOf(cfg: any, key: string): any
	local value = if type(cfg) == "table" then cfg[key] else nil
	if type(value) ~= "table" then
		error("ShipDrive: cfg." .. key .. " 표가 없다", 3)
	end
	return value
end

local function scaleOf(scale: any): number
	if isFinite(scale) and scale > 0 then
		return scale
	end
	return 1
end

-- 방위를 (-π, π] 로. 이미 범위 안이면 그대로(부동소수 오차를 만들지 않는다)
local function normalizeYaw(yaw: number): number
	if yaw > -math.pi and yaw <= math.pi then
		return yaw
	end
	local wrapped = yaw - TWO_PI * math.floor((yaw + math.pi) / TWO_PI)
	if wrapped <= -math.pi then
		wrapped += TWO_PI
	end
	return wrapped
end

local function sanitizeAxis(value: any): number
	if not isFinite(value) then
		return 0
	end
	return clean(math.clamp(value :: number, -1, 1))
end

-- 새 상태(운전석에 앉은 순간): yaw = 차체의 현재 방위(라디안), speed = 앞쪽 실제 속도(없으면 0).
function ShipDrive.newState(yaw: number, speed: number): State
	return {
		Speed = if isFinite(speed) then speed else 0,
		Yaw = if isFinite(yaw) then normalizeYaw(yaw) else 0,
	}
end

-- 속력 speed 에서의 선회 각속도 상한 = rad(TurnRate) × (StillTurnRatio + (1 - StillTurnRatio) × min(1, |speed| / (MaxSpeed × scale × TurnFullSpeedRatio)))
local function turnRateOf(stats: any, scale: any, speed: number): number
	local maxSpeed = numberOf(stats, "MaxSpeed", "stats", true) * scaleOf(scale)
	local turnRate = numberOf(stats, "TurnRate", "stats", false)
	local still = numberOf(stats, "StillTurnRatio", "stats", false)
	local fullRatio = numberOf(stats, "TurnFullSpeedRatio", "stats", true)
	local absSpeed = if isFinite(speed) then math.abs(speed) else 0
	return math.rad(turnRate) * (still + (1 - still) * math.min(1, absSpeed / (maxSpeed * fullRatio)))
end

function ShipDrive.turnRate(stats: any, scale: any, speed: number): number
	return turnRateOf(stats, scale, speed)
end

-- 점검(서버 ShipCheck)·한도 계산용 수평 최고 속력 = stats.MaxSpeed × scale(scale 이 유한한 양수가 아니면 1).
function ShipDrive.maxSpeed(stats: any, scale: any): number
	return numberOf(stats, "MaxSpeed", "stats", true) * scaleOf(scale)
end

-- Roblox caps actuator force and torque. Large hulls need the solver to track the drive targets directly.
function ShipDrive.largeHullConstraints(cfg: any, mass: number?, size: Vec3, gravity: number): (boolean, boolean)
	if not isFinite(mass) then
		return false, false
	end
	local weight = (mass :: number) * gravity
	-- The sum of the three squared dimensions bounds the moment about any principal axis.
	local inertia = (mass :: number) * (size.x ^ 2 + size.y ^ 2 + size.z ^ 2) / 12
	return weight * cfg.ForceGravityMargin > cfg.VelocityMaxForce,
		inertia * math.rad(cfg.AlignAccelerationDegrees) > cfg.AlignMaxTorque
end

-- Allow a small gap between the drive target and the physical speed under water resistance.
function ShipDrive.trackSpeed(commanded: number, measured: number, maxLead: number): number
	return math.clamp(commanded, measured - maxLead, measured + maxLead)
end

-- 선체 중심 목표 높이 = waterY - stats.Draft + halfHeight
function ShipDrive.hullCenterY(waterY: number, stats: any, halfHeight: number): number
	return waterY - numberOf(stats, "Draft", "stats", false) + halfHeight
end

-- 실제 수평 속도(vx, vz)를 상태 Yaw 의 앞 단위벡터 (-sin, -cos) 에 투영한 부호 있는 속력. 비유한이면 0.
function ShipDrive.measuredSpeed(state: State, vx: number, vz: number): number
	if not isFinite(vx) or not isFinite(vz) or not isFinite(state.Yaw) then
		return 0
	end
	return clean(-math.sin(state.Yaw) * vx - math.cos(state.Yaw) * vz)
end

-- 위 규칙대로 한 걸음. 입력·상태·표를 바꾸지 않고 새 상태와 출력을 돌려준다.
function ShipDrive.step(
	cfg: any,
	stats: any,
	scale: any,
	state: State,
	input: Input,
	ctx: Context,
	dt: number
): (State, Output)
	local nav = sectionOf(cfg, "Nav")
	local surface = sectionOf(cfg, "Surface")
	local probeMargin = numberOf(nav, "ProbeMargin", "cfg.Nav", false)
	local probeMinSpeed = numberOf(nav, "ProbeMinSpeed", "cfg.Nav", false)
	local holdGain = numberOf(surface, "HoldGain", "cfg.Surface", false)
	local maxVertical = numberOf(surface, "MaxVerticalSpeed", "cfg.Surface", false)

	local maxSpeed = numberOf(stats, "MaxSpeed", "stats", true) * scaleOf(scale)
	local reverseRatio = numberOf(stats, "ReverseRatio", "stats", false)
	local acceleration = numberOf(stats, "Acceleration", "stats", false)
	local deceleration = numberOf(stats, "Deceleration", "stats", false)
	local brake = numberOf(stats, "Brake", "stats", false)

	local throttle = sanitizeAxis(input.Throttle)
	local steer = sanitizeAxis(input.Steer)
	local speed = if isFinite(state.Speed) then state.Speed else 0
	local yaw = if isFinite(state.Yaw) then normalizeYaw(state.Yaw) else 0
	local validDt = isFinite(dt) and dt > 0

	-- 1) 목표 속도
	local target = 0
	if throttle > 0 then
		target = maxSpeed * throttle
	elseif throttle < 0 then
		target = -(maxSpeed * reverseRatio * -throttle)
	end

	-- 2) 속도 변화
	local newSpeed = speed
	if validDt then
		local rate = deceleration -- 입력 없음, 또는 같은 방향으로 목표가 현재보다 느린 경우(물 저항)
		if throttle ~= 0 then
			if speed * target < 0 then
				rate = brake
			elseif math.abs(target) >= math.abs(speed) then
				rate = acceleration
			end
		end
		local delta = rate * dt
		if speed < target then
			newSpeed = math.min(speed + delta, target)
		elseif speed > target then
			newSpeed = math.max(speed - delta, target)
		end
	end

	-- 3) 선회(정지 중에도 느리게, 속력에 비례)
	local change = 0
	if validDt and steer ~= 0 then
		local direction = if newSpeed < 0 then -1 else 1
		change = -steer * turnRateOf(stats, scale, newSpeed) * direction * dt
		yaw = normalizeYaw(yaw + change)
	end
	local forwardX, forwardZ = -math.sin(yaw), -math.cos(yaw)

	-- 4) 항행 불가 방향 차단(진행 방향 앞쪽 탐침 1점)
	local blocked = false
	local navigable = ctx.Navigable
	if navigable ~= nil and isFinite(ctx.X) and isFinite(ctx.Z) and isFinite(ctx.HalfLength) then
		local direction = 0
		if math.abs(newSpeed) >= probeMinSpeed and newSpeed ~= 0 then
			direction = if newSpeed > 0 then 1 else -1
		elseif throttle > 0 then
			direction = 1
		elseif throttle < 0 then
			direction = -1
		end
		if direction ~= 0 then
			local reach = direction * (ctx.HalfLength + probeMargin)
			if navigable(ctx.X + forwardX * reach, ctx.Z + forwardZ * reach) == false then
				blocked = true
				if newSpeed * direction > 0 then
					newSpeed = 0
				end
			end
		end
	end

	-- 5) 수직 속도(수면 높이 P 제어)
	local vertical = 0
	if isFinite(ctx.Y) and isFinite(ctx.SurfaceY) then
		vertical = math.clamp(((ctx.SurfaceY :: number) - (ctx.Y :: number)) * holdGain, -maxVertical, maxVertical)
	end

	-- 6) 출력
	newSpeed = clean(newSpeed)
	return { Speed = newSpeed, Yaw = yaw }, {
		Velocity = { x = clean(forwardX * newSpeed), y = clean(vertical), z = clean(forwardZ * newSpeed) },
		Yaw = yaw,
		YawRate = if validDt then clean(change / dt) else 0,
		Speed = newSpeed,
		TargetSpeed = clean(target),
		Blocked = blocked,
	}
end

return ShipDrive
