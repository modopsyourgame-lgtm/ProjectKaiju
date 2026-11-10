--!strict
-- [순수] 지상 차량 아케이드 주행(6a단계 vehicle-logic). 계약: docs/stages/stage-6a.md §3.2, 결정 D-131·D-132. 클라이언트 VehicleDriveController(운전자 클라이언트 물리)가 쓴다.
-- 사양: "PC·모바일 모두 지원", 평평한 지면 → 바퀴 시뮬레이션 대신 목표 속도·각속도를 구동하는 아케이드 방식. 입력은 PC WASD 와 모바일 스틱이 같은 경로(Throttle/Steer)다.
-- 이 모듈은 Roblox 를 모른다. drive = Config.Vehicle.Stats[차량 ID].Drive(표), 속도 단위 studs/초, 각속도는 라디안/초(Roblox AngularVelocity 의 Y 축 부호: 양수 = 위에서 보아 반시계 = 왼쪽으로 돈다).
-- 입력 약속: Throttle ∈ [-1, 1] (+1 = 전진, W / 스틱 위), Steer ∈ [-1, 1] (+1 = 오른쪽, D / 스틱 오른쪽). 외부 값(유한하지 않음·범위 밖)은 오류 대신 안전한 값으로 처리, 설정 오류(drive 키 없음·숫자 아님)는 error.
--
-- step(drive, scale, state, input, dt) 규칙(이 순서):
--   0) dt 가 유한하지 않거나 0 이하이면 상태 그대로(YawRate 는 계산하되 속도 변화 없음). scale = 차량 Attr VehicleSpeedScale(유한한 양수, 아니면 1)
--   1) 목표 속도: Throttle > 0 → MaxSpeed × scale × Throttle, Throttle < 0 → -(MaxSpeed × scale × ReverseRatio × |Throttle|), 0 → 0
--   2) 속도 변화율(studs/초²): Throttle == 0 → Deceleration(0 쪽으로), 현재 속도와 목표 속도의 부호가 반대(전진 중 후진 입력 등) → Brake, 그 밖에 |목표| >= |현재| 이면 Acceleration, 아니면 Deceleration.
--      새 속도 = 현재 속도를 목표 쪽으로 rate × dt 만큼 옮기되 목표를 넘지 않는다.
--   3) 조향 각속도 = -Steer × rad(TurnRate) × pivotFactor × falloff × direction
--      pivotFactor = PivotTurn ? 1 : min(1, |새 속도| / MinTurnSpeed)         (정지 중 일반 차는 못 돈다, 전차는 제자리 회전)
--      falloff = 1 - TurnSpeedFalloff × min(1, |새 속도| / (MaxSpeed × scale))
--      direction = 새 속도 < 0 ? -1 : 1                                       (후진 중에는 조향이 뒤집힌다 — 차 방식)

local VehicleDrive = {}

local function isFinite(value: any): boolean
	return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

-- 드라이브 표 숫자 읽기(설정 오류면 error). positive = true 면 0 초과여야 한다.
local function numberOf(drive: any, key: string, positive: boolean): number
	local value = if type(drive) == "table" then drive[key] else nil
	if not isFinite(value) or (positive and value <= 0) then
		error(
			"VehicleDrive: drive."
				.. key
				.. " 는 유한한 "
				.. (if positive then "양수" else "숫자")
				.. "여야 한다",
			3
		)
	end
	return value
end

-- -0 을 0 으로(부호 없는 영 — 표시·비교용)
local function clean(value: number): number
	return value + 0
end

local function scaleOf(scale: any): number
	if isFinite(scale) and scale > 0 then
		return scale
	end
	return 1
end

-- 방향 벡터 정규화. 길이가 0 이거나 유한하지 않으면 nil.
local function unit(x: number, z: number): (number?, number?)
	if not isFinite(x) or not isFinite(z) then
		return nil, nil
	end
	local length = math.sqrt(x * x + z * z)
	if not isFinite(length) or length <= 0 then
		return nil, nil
	end
	return x / length, z / length
end

export type State = { Speed: number } -- 차량 앞(-Z 방향 = LookVector) 쪽 부호 있는 속도(후진 = 음수)
export type Input = { Throttle: number, Steer: number }
export type Output = {
	Speed: number, -- 새 속도(상태의 Speed 와 같다)
	TargetSpeed: number, -- 이번 입력의 목표 속도
	YawRate: number, -- rad/초(Roblox 부호). AngularVelocity.AngularVelocity = Vector3.new(0, YawRate, 0)
}

function VehicleDrive.newState(): State
	return { Speed = 0 }
end

-- 입력 정리: 유한하지 않으면 0, [-1, 1] 로 자르고, 절댓값이 deadzone 미만이면 0. 반환 (throttle, steer).
function VehicleDrive.sanitizeInput(throttle: any, steer: any, deadzone: number): (number, number)
	local zone = if isFinite(deadzone) and deadzone > 0 then deadzone else 0
	local function clean1(value: any): number
		if not isFinite(value) then
			return 0
		end
		local clamped = math.clamp(value :: number, -1, 1)
		if math.abs(clamped) < zone then
			return 0
		end
		return clean(clamped)
	end
	return clean1(throttle), clean1(steer)
end

-- 위 규칙대로 한 걸음. 입력·상태·표를 바꾸지 않고 새 상태와 출력을 돌려준다. input 은 sanitizeInput 을 거친 값이라고 가정하되 자체적으로도 [-1, 1] 로 자른다.
function VehicleDrive.step(drive: any, scale: any, state: State, input: Input, dt: number): (State, Output)
	local maxSpeed = numberOf(drive, "MaxSpeed", true) * scaleOf(scale)
	local reverseRatio = numberOf(drive, "ReverseRatio", false)
	local acceleration = numberOf(drive, "Acceleration", false)
	local deceleration = numberOf(drive, "Deceleration", false)
	local brake = numberOf(drive, "Brake", false)
	local turnRate = numberOf(drive, "TurnRate", false)
	local falloffRate = numberOf(drive, "TurnSpeedFalloff", false)
	local pivotTurn = if type(drive) == "table" then drive.PivotTurn else nil
	if type(pivotTurn) ~= "boolean" then
		error("VehicleDrive: drive.PivotTurn 은 불리언이어야 한다", 2)
	end
	local minTurnSpeed = if pivotTurn then 0 else numberOf(drive, "MinTurnSpeed", true)

	local throttle, steer = VehicleDrive.sanitizeInput(input.Throttle, input.Steer, 0)
	local speed = if isFinite(state.Speed) then state.Speed else 0

	-- 1) 목표 속도
	local target = 0
	if throttle > 0 then
		target = maxSpeed * throttle
	elseif throttle < 0 then
		target = -(maxSpeed * reverseRatio * -throttle)
	end

	-- 2) 속도 변화
	local newSpeed = speed
	if isFinite(dt) and dt > 0 then
		local rate = deceleration -- 입력 없음, 또는 같은 방향으로 목표가 현재보다 느린 경우
		if throttle ~= 0 then
			if speed * target < 0 then
				rate = brake
			elseif math.abs(target) >= math.abs(speed) then
				rate = acceleration
			end
		end
		local step = rate * dt
		if speed < target then
			newSpeed = math.min(speed + step, target)
		elseif speed > target then
			newSpeed = math.max(speed - step, target)
		end
	end

	-- 3) 조향
	local absSpeed = math.abs(newSpeed)
	local pivotFactor = if pivotTurn then 1 else math.min(1, absSpeed / minTurnSpeed)
	local falloff = 1 - falloffRate * math.min(1, absSpeed / maxSpeed)
	local direction = if newSpeed < 0 then -1 else 1
	local yaw = 0
	if steer ~= 0 then
		yaw = clean(-steer * math.rad(turnRate) * pivotFactor * falloff * direction)
	end

	return { Speed = newSpeed }, { Speed = newSpeed, TargetSpeed = clean(target), YawRate = yaw }
end

-- 앞쪽 속도 투영: 실제 수평 속도(velX, velZ)를 차량 앞 방향(lookX, lookZ, 길이는 자동 정규화)에 투영한 부호 있는 값. 앞 방향 길이가 0 이거나 유한하지 않으면 0.
-- 컨트롤러는 매 프레임 state.Speed 를 이 값으로 다시 맞춘 뒤 step 한다(벽에 부딪혀 멈추면 가속이 이어지지 않게).
function VehicleDrive.forwardSpeed(velX: number, velZ: number, lookX: number, lookZ: number): number
	local fx, fz = unit(lookX, lookZ)
	if fx == nil or fz == nil or not isFinite(velX) or not isFinite(velZ) then
		return 0
	end
	return clean(velX * fx + velZ * fz)
end

-- 수평 속도 벡터 = (lookX, lookZ) 단위 방향 × speed → { x, z }. LinearVelocity 의 목표(Plane 모드의 PlaneVelocity 또는 Vector 모드의 x·z). 방향 길이가 0 이면 { 0, 0 }.
function VehicleDrive.velocity(speed: number, lookX: number, lookZ: number): { x: number, z: number }
	local fx, fz = unit(lookX, lookZ)
	if fx == nil or fz == nil or not isFinite(speed) then
		return { x = 0, z = 0 }
	end
	return { x = clean(fx * speed), z = clean(fz * speed) }
end

-- InputSource = "MoveDirection" 일 때: 카메라 기준 이동 방향(moveX, moveZ, 길이 0~1)을 차량 방향으로 분해한다.
--   throttle = dot(move, forward), steer = dot(move, right), right = (-forward.z, forward.x). forward 는 길이를 정규화해서 쓴다(0 이면 (0, 0)).
function VehicleDrive.inputFromMove(moveX: number, moveZ: number, lookX: number, lookZ: number): (number, number)
	local fx, fz = unit(lookX, lookZ)
	if fx == nil or fz == nil or not isFinite(moveX) or not isFinite(moveZ) then
		return 0, 0
	end
	return clean(moveX * fx + moveZ * fz), clean(moveX * -fz + moveZ * fx)
end

-- 전진·후진 중 더 큰 최고 속도 × scale(유한한 양수가 아니면 1). 서버 속도 점검(VehicleCheck)의 기준 속도.
function VehicleDrive.topSpeed(drive: any, scale: any): number
	local maxSpeed = numberOf(drive, "MaxSpeed", true)
	local reverseRatio = numberOf(drive, "ReverseRatio", false)
	return math.max(maxSpeed, maxSpeed * reverseRatio) * scaleOf(scale)
end

return VehicleDrive
