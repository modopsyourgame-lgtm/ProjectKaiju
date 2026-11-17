--!strict
-- [순수] 항공기 조종 규칙(6c단계 air-logic). 계약: docs/stages/stage-6c.md §3.1, 결정 D-158~D-161. 클라이언트 AircraftDriveController 가 매 프레임 `step` 으로 목표 속도 벡터·목표 자세를 얻어
-- 로컬 LinearVelocity·AlignOrientation 에 쓰고, 서버(VehicleService)는 maxSpeed3D·dynamics 로 점검 한도를 계산한다. 이 모듈은 Roblox 를 모른다(require 금지, 입력 불변·결정적).
-- 사양 연결: "서버 권한"(이 모듈의 값은 클라이언트 조종 의도일 뿐 서버는 AircraftCheck·AircraftCrash 로 따로 점검), "PC·모바일 모두 지원"(입력은 키·스틱·터치 버튼으로 만들며 회전익은 독립 Strafe 축을 더 쓴다).
--
-- ■ 좌표·부호. 월드 {x,y,z}, 앞 = LookVector. yaw(라디안): CFrame.Angles(0, yaw, 0) 와 같다(양수 = 왼쪽으로 돈다). forwardOf(yaw, pitch) = (-sin(yaw)·cos(pitch), sin(pitch), -cos(yaw)·cos(pitch)).
--   pitch(라디안): 양수 = 기수 위. roll(라디안): 양수 = 오른쪽 날개 아래(오른쪽 선회 방향 기울임). 클라이언트는 CFrame.Angles(0, yaw, 0) * CFrame.Angles(pitch, 0, 0) * CFrame.Angles(0, 0, -roll) 로 조립한다.
--   입력 Input = { Throttle, Steer, Lift } 모두 -1~1: Throttle +1 = 추력 올림(전투기 W)·전진(헬기 ↑/패드8), Steer +1 = 오른쪽 요(D), Lift +1 = 기수 올림(전투기 Space)·상승(헬기 W), Strafe +1 = 오른쪽 이동(헬기 →/패드6). 오른쪽 선회는 yaw 를 줄인다(yaw -= Steer·TurnRate·dt).
--   StickBank = true 는 터치 스틱 표시다(아래 폭격기 규칙에서 Steer 를 기울임 명령으로 쓴다. sanitizeInput 은 정확히 true 일 때만 남긴다).
--   설정은 cfg = Config.Aircraft(섹션 전체), model = Data/Vehicles.Info[ID].FlightModel, stats = cfg.Stats[ID]. 각도 설정은 도 → 이 모듈이 라디안으로 바꾼다. scale = Attr VehicleSpeedScale(nil = 1): 속도 종류 값
--   (MaxSpeed·MinFlightSpeed·TakeoffSpeed·ClimbSpeed·DescendSpeed)에만 곱하고 가속·각속도에는 곱하지 않는다. 설정 오류(키 없음·비유한)는 error, 외부 값(입력·문맥)은 안전한 값으로 처리한다.
--
-- ■ step(cfg, model, stats, scale, state, input, ctx, dt) → (State, Output). dt <= 0 이거나 비유한이면 상태 그대로(복사본)와 그 상태로 만든 Output. 입력은 sanitizeInput 으로 먼저 정리한다.
--   ctx = { Clearance: number?(기체 바닥에서 아래 지면·구조물까지 거리, nil = 프로브 안에 없음), Altitude: number?(GroundY 고정 기준면 대비 기체 바닥 높이 — 그 자리 지형 높이가 아니다(D-377 높이 지형에서도 같다), nil = 모름 → 고도 제한 없음),
--           X: number, Z: number(월드 수평 위치), Half: number?(맵 반변 = Config.Map.Size / 2, nil = 경계 없음), IdleSinkSpeed: number?(헬기),
--           Bomber: boolean?(true = 폭격기 기체. 컨트롤러가 Config.Aircraft.Bomber.Bases[EquipmentBase 또는 ID] 로 정한다. 아래 폭격기 규칙은 PC 키 입력(Input.Bank ~= nil)이나
--                   터치 스틱 입력(Input.StickBank == true)일 때 쓴다) }.
--   EngineSpoolSeconds 가 있으면 추력은 시동 입력을 받는 동안 선형으로 오르고, 지상에서 입력을 놓으면 내려간다.
--   고정익은 프레임 평균 추력으로 가속한다. 회전익은 준비가 끝난 뒤에 상승할 수 있다.
--   ■ FixedWing(전투기, 아케이드 고정익):
--     지상 판정: Clearance ~= nil ∧ Clearance <= stats.GroundContactHeight ∧ ¬(Speed >= TakeoffSpeed·scale ∧ pitch > 0) (이륙 속도 이상에서 기수를 들면 뜬다).
--     · 지상(활주): 속도 = Throttle > 0 이면 + Acceleration·Throttle·추력·dt(상한 MaxSpeed·scale), Throttle < 0 이면 - Brake·|Throttle|·dt(하한 0), Throttle == 0 이면 - GroundFriction·dt(하한 0).
--       기수: Speed < TakeoffSpeed·scale 이면 pitch 를 0 으로(음수 불가), 이상이면 Lift > 0 일 때 PitchRate 로 TakeoffPitchLimit 까지만 올린다(내림·입력 없음은 0 쪽으로 AutoLevelRate). 방위: Steer·GroundTurnRate·min(1, Speed / (TakeoffSpeed·scale·GroundTurnFullSpeedRatio)) (정지 중엔 못 돈다). roll 은 0 쪽으로.
--       Velocity = 수평 앞 × Speed + (0, pitch > 0 ? Speed·sin(pitch) : 0, 0)(지면에 박히지 않는다). Grounded = true.
--     · 공중: 속도 = Throttle > 0 이면 + Acceleration·Throttle·추력·dt(상한 MaxSpeed·scale), < 0 이면 - Deceleration·|Throttle|·dt, 0 이면 유지. 하한 MinFlightSpeed·scale(공중에서는 이 아래로 안 내려간다 — 실속 없음).
--       pitch: Lift ≠ 0 이면 pitch += Lift·PitchRate·dt(범위 -PitchDownLimit ~ +PitchUpLimit), Lift == 0 이면 0 쪽으로 AutoLevelRate·dt. 고도 한계: ctx.Altitude >= cfg.Altitude.MaxHeight 이면 pitch 는 0 을 넘어 오르지 못한다(상한 0).
--       yaw -= Steer·TurnRate·dt. roll 은 목표 = Steer·BankAngle 로 RollRate 만큼씩. Velocity = forwardOf(yaw, pitch) × Speed. Grounded = false.
--     · 공중 폭격기 규칙(D-371, 터치 D-372, ctx.Bomber == true ∧ (Input.Bank ~= nil ∨ Input.StickBank == true)): 자세만 cfg.Bomber 를 따른다(속도·최저 비행 속도·지상 활주·마우스 비행·
--       PC 좌석 대체 경로(Bank·StickBank 없음)는 위 그대로). 기울임 명령 B = Input.Bank(PC A/D). Bank 가 없고 StickBank 이면 B = Steer(터치 스틱 좌우)이고 Q/E 수평 회전·Level 은 없다.
--       roll: 시작 roll 을 한 바퀴 안(-π~π)으로 접고 ±MaxBank 로 자른 뒤, Level 이 아니고 B ≠ 0 이면 목표 B·MaxBank 로 RollRate, 아니면 0 으로 LevelRate(놓으면 수평 복귀). |roll| ≤ MaxBank.
--       방위: yaw -= BankTurnRate·(roll / MaxBank)·dt(오른쪽으로 기울면 오른쪽 선회 = yaw 감소)에 PC 키는 전투기 키보드와 같은 Q/E 수평 회전(Steer·TurnRate·Fighter.YawRateMultiplier)을 더한다(터치 스틱은 더하지 않는다).
--       지상 활주에서 StickBank 는 아무 일도 하지 않는다(스틱 좌우 Steer 가 그대로 GroundTurnRate 활주 방향, 전투기 키 배율 없음 = 예전 터치와 같다).
--       pitch: Level 이 아니고 Lift ≠ 0 이면 pitch += Lift·PitchRate·dt(범위 -PitchDownLimit ~ +PitchUpLimit, 기울임으로 나누지 않는다), 아니면 0 으로 PitchLevelRate. TargetPitch 는 쓰지 않는다.
--       고도 한계(하드·부드러운 천장)는 같은 식에 cfg.Bomber 의 PitchRate·PitchUpLimit 를 쓴다. Velocity = forwardOf(yaw, pitch) × Speed(기울여도 수직 성분 0·옆 성분 없음 = 고도를 잃지 않는다).
--   ■ Rotary(헬리콥터, 아케이드 수직이착륙): Speed = 앞 방향 속도(후진 음수), Side = 우측 이동 속도, Vy = 수직 속도. 정지·호버 가능.
--     · 수평 목표 = Throttle > 0 ? MaxSpeed·scale·Throttle : Throttle < 0 ? -MaxSpeed·scale·ReverseRatio·|Throttle| : 0. Speed 는 목표로 접근: 목표 방향이 같고 크기가 크면 Acceleration, 아니면(정지·감속·반대) Deceleration 으로 dt 만큼.
--     · 수직 목표 = Lift > 0 ? ClimbSpeed·scale·Lift : Lift < 0 ? -DescendSpeed·scale·|Lift| : 0. Vy 는 VerticalAcceleration·dt 로 접근. Altitude >= MaxHeight 이면 목표는 0 이하. Clearance <= GroundContactHeight 이면 Vy 는 0 미만이 되지 못한다(땅에 박지 않는다).
--     · yaw -= Steer·TurnRate·dt. 시각 자세: pitch 목표 = -TiltAngle·Throttle, roll 목표 = Strafe·BankAngle. 입력 중 AttitudeRate, 입력을 놓으면 AutoLevelRate로 수평에 접근. 지상(Grounded)에서는 둘 다 0 쪽으로.
--       Velocity = 앞 방향 × Speed + 우측 방향 × Side + 수직 속도. 수평 합성 속도는 MaxSpeed 이내다. Grounded = Clearance ~= nil ∧ Clearance <= GroundContactHeight ∧ Lift <= 0.
--   ■ 공통 후처리(둘 다, 마지막): ctx.Half 가 있고 위치가 가장자리 cfg.Bounds.EdgeMargin 안이면 바깥으로 향하는 수평 속도 성분을 상한 sqrt(2·cfg.Bounds.EdgeBrake·(Half - 바깥 방향 위치))로 자른다(x 와 z 를 따로. 안쪽·평행 성분은 그대로. 가장자리 Half 에서 상한 0).
--     일정 감속 EdgeBrake 로 가장자리에서 딱 멈추는 속도 곡선이다 — 한 프레임에 0 으로 만들면 서버 AircraftCrash 가 급감을 벽 충돌로 오인해 전투기가 즉사한다(stage-6c.md §3.1 수정, 연결 시험 aircraft_edge_crash.spec). 이 처리는 Velocity 만 바꾸고 Speed·상태는 그대로.
--   Output = { Velocity: Vec3(월드 목표 속도), Yaw, Pitch, Roll(라디안, 목표 자세), Speed: number(HUD 대기 속도: FixedWing 은 상태 Speed, Rotary 는 hypot(Speed, Side, Vy)), Grounded: boolean, Altitude: number? }.
-- ■ maxSpeed3D(model, stats, scale) = FixedWing: MaxSpeed·scale / Rotary: hypot(MaxSpeed, max(ClimbSpeed, DescendSpeed))·scale. 서버 AircraftCheck 한도의 기준.
-- ■ dynamics(model, stats, scale) → { MaxDecel, TurnRate }: MaxDecel = 속도가 정상적으로 줄어드는 최대 가속도(FixedWing: max(Brake, Deceleration, GroundFriction), Rotary: max(Deceleration·sqrt(2), VerticalAcceleration); Strafe가 없는 기존 데이터는 이전 한도),
--   TurnRate = 속도 방향이 정상적으로 도는 최대 각속도(라디안/초, FixedWing: max(PitchRate, TurnRate), Rotary: TurnRate). 서버 AircraftCrash 허용 변화량의 기준(scale 은 받지만 곱하지 않는다 — 가속·각속도).
-- ■ newState(model, yaw, pitch, roll, speed): 운전석에 앉은 순간 기체의 실제 자세·속도로 만든 시작 상태({ Speed = speed, Yaw, Pitch, Roll, Vy = 0, Grounded = false }). 클라이언트는 매 프레임 실제 앞 방향 속도로 state.Speed 를 덮어쓴다(벽에 막히면 가속이 이어지지 않게, 6a 와 같다).
-- ■ massProperties(parts) → { Mass, Center, Moments, Principal, Max } (D-371): parts = 루트 축 기준 { Mass, Size: Vec3, Offset: Vec3(파트 중심), X·Y·Z: Vec3?(파트 축을 루트 축으로 나타낸 단위 벡터, 없으면 루트 축. 부호 무관) }.
--   각 파트를 균일한 상자로 보고 질량 중심(Center, 루트 축) 둘레 관성 텐서를 더한다(상자 관성 + 평행축). Moments = 루트 x(피치)·y(요)·z(롤) 축 둘레 관성, Principal = 주축 관성(텐서 고유값, 큰 것부터),
--   Max = Principal[1]. Mass·Size·Offset 이 유한하지 않거나 Mass <= 0 인 항목은 뺀다(남는 것이 없으면 전부 0). 연결부가 Massless 파트를 빼고 넘긴다.
-- ■ constraintLimits(client, mass, inertia) → (MaxForce, MaxTorque) (D-371): client = Config.Aircraft.Client. MaxForce = max(VelocityMaxForce, mass·ForcePerMass), MaxTorque = max(AlignMaxTorque, inertia·TorquePerInertia).
--   mass·inertia(최대 주축 관성)가 유한한 양수가 아니면 0 으로 본다(하한만 남는다). 무거운 기체(폭격기)도 목표 속도·자세를 따라가게 질량·관성에 비례시킨다. 설정 오류는 error.
-- 구현 메모(계약 보강): 전투기의 고도 한계는 Altitude >= MaxHeight 에서 기수 상한 0(계약)에 더해, 그 아래에서도 "수평을 잡는 데 필요한 높이가 남은 높이보다 크지 않게" 기수 상한을 부드럽게 낮춘다(위 공중 pitch 규칙의 천장).
--   이유: 상한 0 으로 갑자기 꺾으면 60도로 오르던 기체의 수직 속도가 한 프레임에 사라져 서버 충돌 추정이 '벽 충돌'로 오인한다(시뮬레이션으로 확인).
-- 구현 메모: 지상 판정은 갱신 전의 속도·기수로 한다(계약 그대로). dt 가 유효하지 않으면 시간을 0 으로 두고 같은 계산을 한 출력만 돌려준다(상태는 복사본 그대로).

local AircraftDrive = {}

export type Vec3 = { x: number, y: number, z: number }

AircraftDrive.Model = { FixedWing = "FixedWing", Rotary = "Rotary" }

export type State = {
	Speed: number,
	Yaw: number,
	Pitch: number,
	Roll: number,
	Vy: number,
	Grounded: boolean,
	Spool: number?,
	Side: number?,
}
export type Input = {
	Throttle: number,
	Steer: number,
	Lift: number,
	Strafe: number?,
	Bank: number?,
	Level: boolean?,
	TargetPitch: number?,
	StickBank: boolean?,
}
export type Context = {
	Clearance: number?,
	Altitude: number?,
	X: number,
	Z: number,
	Half: number?,
	IdleSinkSpeed: number?,
	Bomber: boolean?,
}
export type Output = {
	Velocity: Vec3,
	Yaw: number,
	Pitch: number,
	Roll: number,
	Speed: number,
	Grounded: boolean,
	Altitude: number?,
}
export type Dynamics = { MaxDecel: number, TurnRate: number }
-- massProperties 의 입력 한 칸(루트 축 기준)과 결과
export type MassPart = { Mass: number, Size: Vec3, Offset: Vec3, X: Vec3?, Y: Vec3?, Z: Vec3? }
export type MassProperties = { Mass: number, Center: Vec3, Moments: Vec3, Principal: { number }, Max: number }

local function isFinite(value: any): boolean
	return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

-- 설정 숫자 읽기(설정 오류면 error)
local function numberOf(tbl: any, key: string, where: string): number
	local value = if type(tbl) == "table" then tbl[key] else nil
	if not isFinite(value) then
		error("AircraftDrive: " .. where .. "." .. key .. " 는 유한한 숫자여야 한다", 3)
	end
	return value
end

local function scaleOf(scale: any): number
	if isFinite(scale) and scale > 0 then
		return scale
	end
	return 1
end

local function finiteOr(value: any, fallback: number): number
	if isFinite(value) then
		return value
	end
	return fallback
end

local function checkModel(model: any)
	if model ~= AircraftDrive.Model.FixedWing and model ~= AircraftDrive.Model.Rotary then
		error("AircraftDrive: 알 수 없는 FlightModel: " .. tostring(model), 3)
	end
end

-- current 에서 target 으로 최대 maxStep 만큼 다가간다(넘지 않는다). maxStep <= 0 이면 그대로.
-- 부드러운 천장에서 기수가 상한을 따라 내려오는 최대 속도 = PitchRate 의 이 배수(상한이 한 프레임씩 이산 계산돼 PitchRate 보다 조금 빠르게 줄기 때문, 알고리즘 상수)
local CEILING_DESCENT_FACTOR = 2

local function approach(current: number, target: number, maxStep: number): number
	if maxStep <= 0 then
		return current
	end
	if current < target then
		return math.min(current + maxStep, target)
	end
	return math.max(current - maxStep, target)
end

-- -0 을 0 으로
local function clean(value: number): number
	return value + 0
end

-- 입력 정리: 비유한은 0, -1~1 로 자르고 절댓값이 deadzone 미만이면 0. 새 표.
function AircraftDrive.sanitizeInput(input: any, deadzone: number): Input
	local zone = if isFinite(deadzone) and deadzone > 0 then deadzone else 0
	local function one(key: string): number
		local raw: any = if type(input) == "table" then input[key] else nil
		if not isFinite(raw) then
			return 0
		end
		local clamped = math.clamp(raw :: number, -1, 1)
		if math.abs(clamped) < zone then
			return 0
		end
		return clean(clamped)
	end
	local result: Input = { Throttle = one("Throttle"), Steer = one("Steer"), Lift = one("Lift") }
	if type(input) == "table" and input.Strafe ~= nil then
		result.Strafe = one("Strafe")
	end
	if type(input) == "table" and input.Bank ~= nil then
		result.Bank = one("Bank")
		result.Level = input.Level == true
	end
	if type(input) == "table" and isFinite(input.TargetPitch) then
		result.TargetPitch = math.clamp(input.TargetPitch, -math.pi / 2, math.pi / 2)
	end
	if type(input) == "table" and input.StickBank == true then
		result.StickBank = true
	end
	return result
end

function AircraftDrive.forwardOf(yaw: number, pitch: number): Vec3
	local horizontal = math.cos(pitch)
	return {
		x = clean(-math.sin(yaw) * horizontal),
		y = clean(math.sin(pitch)),
		z = clean(-math.cos(yaw) * horizontal),
	}
end

function AircraftDrive.newState(model: string, yaw: number, pitch: number, roll: number, speed: number): State
	checkModel(model)
	return {
		Speed = finiteOr(speed, 0),
		Yaw = finiteOr(yaw, 0),
		Pitch = finiteOr(pitch, 0),
		Roll = finiteOr(roll, 0),
		Vy = 0,
		Grounded = false,
	}
end

-- 실제 속도 (vx, vy, vz)에서 상태 Speed 로 되먹일 속력을 잰다. 기준 방향은 실제 자세(LookVector)가 아니라 직전 목표 자세(state 의 Yaw·Pitch)다:
-- LinearVelocity 는 목표 자세 방향으로 즉시 속도를 내고 실제 자세는 AlignOrientation 으로 늦게 따라오므로, 실제 자세로 투영하면 선회·기수 조작 중에 두 방향이 어긋난 만큼(cos 배)
-- 추력 입력이 없어도 속도가 프레임마다 줄어든다. 목표 자세로 투영하면 자유 비행에서 |속도| 그대로이고, 벽·지면에 막혀 멈춘 속도는 그대로 낮게 읽힌다.
--   · 전투기 공중: 앞 방향 forwardOf(yaw, pitch) 와의 내적. 전투기 지상(활주): Velocity 가 수평 앞 × Speed 라 수평 방향(-sin yaw, -cos yaw) 투영.
--   · 헬기: 수평 앞(방위 yaw) 방향 부호 있는 속도(후진 음수).
function AircraftDrive.measuredSpeed(model: string, state: State, vx: number, vy: number, vz: number): number
	checkModel(model)
	local yaw = finiteOr(state.Yaw, 0)
	local horizontal = vx * -math.sin(yaw) + vz * -math.cos(yaw)
	if model == AircraftDrive.Model.Rotary or state.Grounded == true then
		return clean(horizontal)
	end
	local forward = AircraftDrive.forwardOf(yaw, finiteOr(state.Pitch, 0))
	return clean(vx * forward.x + vy * forward.y + vz * forward.z)
end

function AircraftDrive.maxSpeed3D(model: string, stats: any, scale: number?): number
	checkModel(model)
	local maxSpeed = numberOf(stats, "MaxSpeed", "stats")
	if model == AircraftDrive.Model.FixedWing then
		return maxSpeed * scaleOf(scale)
	end
	local vertical = math.max(numberOf(stats, "ClimbSpeed", "stats"), numberOf(stats, "DescendSpeed", "stats"))
	return math.sqrt(maxSpeed * maxSpeed + vertical * vertical) * scaleOf(scale)
end

function AircraftDrive.dynamics(model: string, stats: any, _scale: number?): Dynamics
	checkModel(model)
	if model == AircraftDrive.Model.FixedWing then
		return {
			MaxDecel = math.max(
				numberOf(stats, "Brake", "stats"),
				numberOf(stats, "Deceleration", "stats"),
				numberOf(stats, "GroundFriction", "stats")
			),
			TurnRate = math.rad(math.max(numberOf(stats, "PitchRate", "stats"), numberOf(stats, "TurnRate", "stats"))),
		}
	end
	return {
		MaxDecel = math.max(
			numberOf(stats, "Deceleration", "stats") * (if stats.StrafeRatio then math.sqrt(2) else 1),
			numberOf(stats, "VerticalAcceleration", "stats")
		),
		TurnRate = math.rad(numberOf(stats, "TurnRate", "stats")),
	}
end

local function isVec(value: any): boolean
	return type(value) == "table" and isFinite(value.x) and isFinite(value.y) and isFinite(value.z)
end

local ROOT_AXES: { Vec3 } = { { x = 1, y = 0, z = 0 }, { x = 0, y = 1, z = 0 }, { x = 0, y = 0, z = 1 } }

-- 대칭 3x3 행렬 [[xx, xy, xz], [xy, yy, yz], [xz, yz, zz]] 의 고유값(큰 것부터). 비대각이 0 이면 대각을 정렬하고, 아니면 삼각 함수 닫힌 식.
local function symmetricEigenvalues(xx: number, yy: number, zz: number, xy: number, xz: number, yz: number): { number }
	local off = xy * xy + xz * xz + yz * yz
	if off == 0 then
		local values = { xx, yy, zz }
		table.sort(values, function(a: number, b: number): boolean
			return a > b
		end)
		return values
	end
	local q = (xx + yy + zz) / 3
	local p = math.sqrt(((xx - q) ^ 2 + (yy - q) ^ 2 + (zz - q) ^ 2 + 2 * off) / 6)
	-- B = (A - q·I) / p 일 때 det(B) / 2 = cos(3φ)
	local a, b, c = (xx - q) / p, (yy - q) / p, (zz - q) / p
	local d, e, f = xy / p, xz / p, yz / p
	local half = (a * (b * c - f * f) - d * (d * c - f * e) + e * (d * f - b * e)) / 2
	local phi = math.acos(math.clamp(half, -1, 1)) / 3
	local largest = q + 2 * p * math.cos(phi)
	local smallest = q + 2 * p * math.cos(phi + 2 * math.pi / 3)
	return { largest, 3 * q - largest - smallest, math.max(smallest, 0) }
end

function AircraftDrive.massProperties(parts: { MassPart }): MassProperties
	local list: { MassPart } = {}
	local total, sumX, sumY, sumZ = 0, 0, 0, 0
	for _, part: any in if type(parts) == "table" then parts else {} do
		if
			type(part) == "table"
			and isFinite(part.Mass)
			and part.Mass > 0
			and isVec(part.Size)
			and isVec(part.Offset)
		then
			table.insert(list, part)
			total += part.Mass
			sumX += part.Mass * part.Offset.x
			sumY += part.Mass * part.Offset.y
			sumZ += part.Mass * part.Offset.z
		end
	end
	if total <= 0 then
		return {
			Mass = 0,
			Center = { x = 0, y = 0, z = 0 },
			Moments = { x = 0, y = 0, z = 0 },
			Principal = { 0, 0, 0 },
			Max = 0,
		}
	end
	local cx, cy, cz = sumX / total, sumY / total, sumZ / total
	local xx, yy, zz, xy, xz, yz = 0, 0, 0, 0, 0, 0
	for _, part in list do
		local mass, size = part.Mass, part.Size
		-- 파트 축 둘레의 상자 관성을 루트 축으로 돌린다: R·diag·Rᵀ = Σ 관성_k · 축_k·축_kᵀ (축 부호는 결과에 영향이 없다)
		local axes = if isVec(part.X)
				and isVec(part.Y)
				and isVec(part.Z)
			then { part.X :: Vec3, part.Y :: Vec3, part.Z :: Vec3 }
			else ROOT_AXES
		local moments = {
			mass * (size.y ^ 2 + size.z ^ 2) / 12,
			mass * (size.x ^ 2 + size.z ^ 2) / 12,
			mass * (size.x ^ 2 + size.y ^ 2) / 12,
		}
		for index, moment in moments do
			local axis = axes[index]
			xx += moment * axis.x * axis.x
			yy += moment * axis.y * axis.y
			zz += moment * axis.z * axis.z
			xy += moment * axis.x * axis.y
			xz += moment * axis.x * axis.z
			yz += moment * axis.y * axis.z
		end
		-- 평행축: 질량 중심에서 떨어진 만큼 m(|d|²·E - d·dᵀ)
		local dx, dy, dz = part.Offset.x - cx, part.Offset.y - cy, part.Offset.z - cz
		xx += mass * (dy * dy + dz * dz)
		yy += mass * (dx * dx + dz * dz)
		zz += mass * (dx * dx + dy * dy)
		xy -= mass * dx * dy
		xz -= mass * dx * dz
		yz -= mass * dy * dz
	end
	local principal = symmetricEigenvalues(xx, yy, zz, xy, xz, yz)
	return {
		Mass = total,
		Center = { x = cx, y = cy, z = cz },
		Moments = { x = xx, y = yy, z = zz },
		Principal = principal,
		Max = principal[1],
	}
end

function AircraftDrive.constraintLimits(client: any, mass: number?, inertia: number?): (number, number)
	local forceFloor = numberOf(client, "VelocityMaxForce", "client")
	local perMass = numberOf(client, "ForcePerMass", "client")
	local torqueFloor = numberOf(client, "AlignMaxTorque", "client")
	local perInertia = numberOf(client, "TorquePerInertia", "client")
	local safeMass = if isFinite(mass) and (mass :: number) > 0 then mass :: number else 0
	local safeInertia = if isFinite(inertia) and (inertia :: number) > 0 then inertia :: number else 0
	return math.max(forceFloor, safeMass * perMass), math.max(torqueFloor, safeInertia * perInertia)
end

local function copyState(state: State): State
	return {
		Speed = finiteOr(state.Speed, 0),
		Yaw = finiteOr(state.Yaw, 0),
		Pitch = finiteOr(state.Pitch, 0),
		Roll = finiteOr(state.Roll, 0),
		Vy = finiteOr(state.Vy, 0),
		Grounded = state.Grounded == true,
		Spool = state.Spool,
		Side = state.Side,
	}
end

-- 바깥 방향 속력 outward(>= 0)를 상한 sqrt(2 × brake × 가장자리까지 남은 거리)로 자른다(일정 감속 brake 로 가장자리에서 딱 멈추는 속도 곡선).
-- 남은 거리 <= 0(가장자리 밖)이면 상한 0.
local function capOutward(outward: number, remaining: number, brake: number): number
	return math.min(outward, math.sqrt(2 * brake * math.max(remaining, 0)))
end

-- 맵 가장자리 후처리: 가장자리 EdgeMargin 안에서 바깥으로 향하는 수평 속도 성분을 가장자리까지 남은 거리로 정한 상한으로 자른다(x·z 따로).
-- 한 프레임에 0 으로 만들면 서버가 0.25초 간격으로 보는 속력이 급감해 AircraftCrash 가 벽 충돌로 오인한다(전투기 즉사) → 일정 감속(EdgeBrake)으로 서서히 멈춘다.
local function limitEdges(cfg: any, ctx: Context, velocity: Vec3): Vec3
	local half = ctx.Half
	if not isFinite(half) or not isFinite(ctx.X) or not isFinite(ctx.Z) then
		return velocity
	end
	local inner = (half :: number) - numberOf(cfg.Bounds, "EdgeMargin", "cfg.Bounds")
	local brake = numberOf(cfg.Bounds, "EdgeBrake", "cfg.Bounds")
	local vx, vz = velocity.x, velocity.z
	if (ctx.X >= inner and vx > 0) or (ctx.X <= -inner and vx < 0) then
		if vx > 0 then
			vx = capOutward(vx, (half :: number) - ctx.X, brake)
		else
			vx = clean(-capOutward(-vx, (half :: number) + ctx.X, brake))
		end
	end
	if (ctx.Z >= inner and vz > 0) or (ctx.Z <= -inner and vz < 0) then
		if vz > 0 then
			vz = capOutward(vz, (half :: number) - ctx.Z, brake)
		else
			vz = clean(-capOutward(-vz, (half :: number) + ctx.Z, brake))
		end
	end
	return { x = vx, y = velocity.y, z = vz }
end

local function spoolOf(stats: any, state: State, running: boolean, dt: number): (number, number)
	local seconds = stats.EngineSpoolSeconds
	if not isFinite(seconds) or seconds <= 0 then
		return 1, 1
	end
	local previous = math.clamp(finiteOr(state.Spool, 0), 0, 1)
	local nextSpool = approach(previous, if running then 1 else 0, dt / seconds)
	local average = (previous + nextSpool) * 0.5
	-- If the ramp reached full speed within this frame, count the remainder at full thrust.
	if running and nextSpool == 1 and dt > 0 then
		average = 1 - (1 - previous) ^ 2 * seconds / (2 * dt)
	end
	return nextSpool, average
end

local function stepFixedWing(
	cfg: any,
	stats: any,
	scale: number,
	state: State,
	input: Input,
	ctx: Context,
	dt: number
): (State, Output)
	local maxSpeed = numberOf(stats, "MaxSpeed", "stats") * scale
	local minFlight = numberOf(stats, "MinFlightSpeed", "stats") * scale
	local takeoff = numberOf(stats, "TakeoffSpeed", "stats") * scale
	local acceleration = numberOf(stats, "Acceleration", "stats")
	local deceleration = numberOf(stats, "Deceleration", "stats")
	local friction = numberOf(stats, "GroundFriction", "stats")
	local brake = numberOf(stats, "Brake", "stats")
	local pitchRate = math.rad(numberOf(stats, "PitchRate", "stats"))
	local pitchUp = math.rad(numberOf(stats, "PitchUpLimit", "stats"))
	local pitchDown = math.rad(numberOf(stats, "PitchDownLimit", "stats"))
	local autoLevel = math.rad(numberOf(stats, "AutoLevelRate", "stats"))
	local turnRate = math.rad(numberOf(stats, "TurnRate", "stats"))
	local bank = math.rad(numberOf(stats, "BankAngle", "stats"))
	local rollRate = math.rad(numberOf(stats, "RollRate", "stats"))
	local groundTurn = math.rad(numberOf(stats, "GroundTurnRate", "stats"))
	local keyboardFighter = input.Bank ~= nil
	local targetPitch = if input.Level then 0 else input.TargetPitch
	local targetPitchRate = if input.Level then autoLevel else pitchRate
	if keyboardFighter then
		local yawRateMultiplier = numberOf(cfg.Fighter, "YawRateMultiplier", "cfg.Fighter")
		turnRate *= yawRateMultiplier
		groundTurn *= yawRateMultiplier
	end
	local groundTurnFull = numberOf(stats, "GroundTurnFullSpeedRatio", "stats")
	if groundTurnFull <= 0 then
		error("AircraftDrive: stats.GroundTurnFullSpeedRatio 는 0 보다 커야 한다", 2)
	end
	local takeoffPitch = math.rad(numberOf(stats, "TakeoffPitchLimit", "stats"))
	local contact = numberOf(stats, "GroundContactHeight", "stats")

	local speed = math.max(state.Speed, 0)
	local pitch, roll, yaw = state.Pitch, state.Roll, state.Yaw
	local clearance = ctx.Clearance
	local grounded = isFinite(clearance) and (clearance :: number) <= contact and not (speed >= takeoff and pitch > 0)

	local spool, thrust = spoolOf(stats, state, input.Throttle > 0 or not grounded, dt)
	local velocity: Vec3
	if grounded then
		-- 지상 활주
		if input.Throttle > 0 then
			speed = speed + acceleration * input.Throttle * thrust * dt
		elseif input.Throttle < 0 then
			speed = speed - brake * -input.Throttle * dt
		else
			speed = speed - friction * dt
		end
		speed = math.min(math.max(speed, 0), maxSpeed)
		if speed < takeoff then
			pitch = 0
		elseif targetPitch ~= nil then
			pitch = approach(pitch, math.clamp(targetPitch, 0, takeoffPitch), targetPitchRate * dt)
		elseif input.Lift > 0 then
			pitch = math.min(pitch + pitchRate * input.Lift * dt, takeoffPitch)
		elseif not keyboardFighter or input.Lift < 0 then
			pitch = approach(pitch, 0, autoLevel * dt)
		end
		yaw = yaw - input.Steer * groundTurn * math.min(1, speed / (takeoff * groundTurnFull)) * dt
		roll = approach(roll, 0, rollRate * dt)
		velocity = {
			x = -math.sin(yaw) * speed,
			y = if pitch > 0 then speed * math.sin(pitch) else 0,
			z = -math.cos(yaw) * speed,
		}
	else
		-- 공중
		if input.Throttle > 0 then
			speed = speed + acceleration * input.Throttle * thrust * dt
		elseif input.Throttle < 0 then
			speed = speed - deceleration * -input.Throttle * dt
		end
		speed = math.min(math.max(speed, minFlight), maxSpeed)
		local bankInput = input.Bank
		-- 마지막에 더하는 수평 회전(요) 입력: PC 키는 Q/E, 좌석·마우스는 선회 입력 그대로. 터치 폭격기는 스틱 좌우가 기울임 명령이라 0 이다.
		local flatSteer = input.Steer
		if ctx.Bomber == true and bankInput == nil and input.StickBank == true then
			bankInput, flatSteer = input.Steer, 0 -- 터치 폭격기(D-372): 스틱 좌우를 PC 의 A/D 처럼 쓴다
		end
		if bankInput ~= nil and ctx.Bomber == true then
			-- 폭격기(cfg.Bomber, D-371·D-372, PC A/D·터치 스틱): ±MaxBank 안에서 목표 기울임으로 가고 입력을 놓거나 Level 이면 수평으로 돌아온다.
			local profile = cfg.Bomber
			local maxBank = math.rad(numberOf(profile, "MaxBank", "cfg.Bomber"))
			if maxBank <= 0 then
				error("AircraftDrive: cfg.Bomber.MaxBank 는 0 보다 커야 한다", 2)
			end
			-- 앉는 순간 더 기울어 있었어도 한 바퀴 안으로 접고 범위 안으로 자른다
			roll = math.clamp((roll + math.pi) % (2 * math.pi) - math.pi, -maxBank, maxBank)
			if input.Level or bankInput == 0 then
				roll = approach(roll, 0, math.rad(numberOf(profile, "LevelRate", "cfg.Bomber")) * dt)
			else
				local rollSpeed = math.rad(numberOf(profile, "RollRate", "cfg.Bomber"))
				roll = approach(roll, bankInput * maxBank, rollSpeed * dt)
			end
			-- 기운 만큼 방위가 돈다(오른쪽 날개 아래 = roll 양수 = 오른쪽 선회 = yaw 감소, 전투기 선회와 같은 부호)
			yaw -= math.rad(numberOf(profile, "BankTurnRate", "cfg.Bomber")) * (roll / maxBank) * dt
			-- W/S 는 기울임과 상관없이 기수만 바꾸고 놓으면 수평으로 돌아온다. 아래 고도 한계도 폭격기 기수 값으로 계산한다.
			pitchRate = math.rad(numberOf(profile, "PitchRate", "cfg.Bomber"))
			pitchUp = math.rad(numberOf(profile, "PitchUpLimit", "cfg.Bomber"))
			pitchDown = math.rad(numberOf(profile, "PitchDownLimit", "cfg.Bomber"))
			if input.Lift ~= 0 and not input.Level then
				pitch = math.clamp(pitch + input.Lift * pitchRate * dt, -pitchDown, pitchUp)
			else
				pitch = approach(pitch, 0, math.rad(numberOf(profile, "PitchLevelRate", "cfg.Bomber")) * dt)
			end
		else
			if input.Level then
				roll = approach(roll, 0, rollRate * dt)
			elseif bankInput == nil then
				roll = approach(roll, input.Steer * bank, rollRate * dt)
			elseif bankInput ~= 0 then
				-- 키를 놓으면 마지막 롤 각도를 유지하고, 회전 중에는 각도를 한 바퀴 안에 저장한다.
				roll = (roll + bankInput * rollRate * dt + math.pi) % (2 * math.pi) - math.pi
			end
			if targetPitch ~= nil then
				pitch = approach(pitch, math.clamp(targetPitch, -pitchDown, pitchUp), targetPitchRate * dt)
			elseif input.Lift ~= 0 then
				local pull = input.Lift * pitchRate * dt
				if keyboardFighter then
					-- 기체가 기운 만큼 기수 조작을 수직·수평 회전으로 나눈다.
					-- 경사진 비행 경로에서는 같은 수평 방향 변화에 필요한 방위 각도가 커진다.
					local horizontal = math.cos(math.clamp(pitch, -pitchDown, pitchUp))
					yaw -= pull * math.sin(roll) / horizontal
					pull *= math.cos(roll)
				end
				pitch = math.clamp(pitch + pull, -pitchDown, pitchUp)
			elseif not keyboardFighter then
				pitch = approach(pitch, 0, autoLevel * dt)
			end
		end
		if isFinite(ctx.Altitude) then
			local remaining = numberOf(cfg.Altitude, "MaxHeight", "cfg.Altitude") - (ctx.Altitude :: number)
			if remaining <= 0 then
				pitch = math.min(pitch, 0) -- 최고 고도: 기수를 0 이상으로 못 올린다(계약)
			else
				-- 부드러운 천장: 지금 기수에서 PitchRate 로 수평을 잡아도 남은 높이 안에 끝나는 기수까지만 허용한다
				-- (수평을 잡는 동안 오르는 높이 = 속도 / PitchRate × (1 - cos 기수)). 이 상한은 오르는 동안 PitchRate 로 줄어들어
				-- 서버 충돌 추정(AircraftCrash)이 천장을 '벽 충돌'로 오인할 만큼 갑자기 수직 속도가 사라지지 않게 한다.
				local capCos = 1 - remaining * pitchRate / math.max(speed, 1e-6)
				local cap = if capCos <= -1 then pitchUp else math.min(pitchUp, math.acos(math.min(capCos, 1)))
				pitch = math.min(pitch, math.max(cap, state.Pitch - CEILING_DESCENT_FACTOR * pitchRate * dt))
			end
		end
		yaw = yaw - flatSteer * turnRate * dt
		local forward = AircraftDrive.forwardOf(yaw, pitch)
		velocity = { x = forward.x * speed, y = forward.y * speed, z = forward.z * speed }
	end

	local nextState: State = {
		Speed = speed,
		Yaw = yaw,
		Pitch = pitch,
		Roll = roll,
		Vy = 0,
		Grounded = grounded,
		Spool = spool,
	}
	return nextState,
		{
			Velocity = limitEdges(cfg, ctx, velocity),
			Yaw = yaw,
			Pitch = pitch,
			Roll = roll,
			Speed = speed,
			Grounded = grounded,
			Altitude = ctx.Altitude,
		}
end

local function stepRotary(
	cfg: any,
	stats: any,
	scale: number,
	state: State,
	input: Input,
	ctx: Context,
	dt: number
): (State, Output)
	local maxSpeed = numberOf(stats, "MaxSpeed", "stats") * scale
	local reverse = numberOf(stats, "ReverseRatio", "stats")
	local acceleration = numberOf(stats, "Acceleration", "stats")
	local deceleration = numberOf(stats, "Deceleration", "stats")
	local climb = numberOf(stats, "ClimbSpeed", "stats") * scale
	local descend = numberOf(stats, "DescendSpeed", "stats") * scale
	local vertical = numberOf(stats, "VerticalAcceleration", "stats")
	local turnRate = math.rad(numberOf(stats, "TurnRate", "stats"))
	local tilt = math.rad(numberOf(stats, "TiltAngle", "stats"))
	local bank = math.rad(numberOf(stats, "BankAngle", "stats"))
	local attitudeRate = math.rad(numberOf(stats, "AttitudeRate", "stats"))
	local contact = numberOf(stats, "GroundContactHeight", "stats")

	local clearance = ctx.Clearance
	local touching = isFinite(clearance) and (clearance :: number) <= contact
	local atCeiling = isFinite(ctx.Altitude)
		and (ctx.Altitude :: number) >= numberOf(cfg.Altitude, "MaxHeight", "cfg.Altitude")

	local strafe = input.Strafe or 0
	local spool, thrust =
		spoolOf(stats, state, not touching or input.Lift > 0 or input.Throttle ~= 0 or strafe ~= 0, dt)
	local ready = not touching or spool >= 1
	-- 수평(앞 방향 부호 있는 속도)
	local speed = state.Speed
	local targetSpeed = 0
	if input.Throttle > 0 then
		targetSpeed = maxSpeed * input.Throttle * thrust
	elseif input.Throttle < 0 then
		targetSpeed = -maxSpeed * reverse * -input.Throttle * thrust
	end
	local targetSide = strafe * maxSpeed * (stats.StrafeRatio or 0) * thrust
	local magnitude = math.sqrt(targetSpeed * targetSpeed + targetSide * targetSide)
	if magnitude > maxSpeed then
		targetSpeed *= maxSpeed / magnitude
		targetSide *= maxSpeed / magnitude
	end
	local side = finiteOr(state.Side, 0)
	local sideSpeeding = targetSide ~= 0
		and (side == 0 or (side > 0) == (targetSide > 0))
		and math.abs(targetSide) > math.abs(side)
	side = approach(side, targetSide, (if sideSpeeding then acceleration * thrust else deceleration) * dt)
	local speeding = targetSpeed ~= 0
		and (speed == 0 or (speed > 0) == (targetSpeed > 0))
		and math.abs(targetSpeed) > math.abs(speed)
	speed = approach(speed, targetSpeed, (if speeding then acceleration * thrust else deceleration) * dt)

	local horizontal = math.sqrt(speed * speed + side * side)
	if horizontal > maxSpeed then
		speed *= maxSpeed / horizontal
		side *= maxSpeed / horizontal
	end
	-- 수직
	local targetVy = if touching then 0 else -math.clamp(ctx.IdleSinkSpeed or 0, 0, descend)
	if input.Lift > 0 and ready then
		targetVy = climb * input.Lift
	elseif input.Lift < 0 then
		targetVy = -descend * -input.Lift
	end
	if atCeiling then
		targetVy = math.min(targetVy, 0)
	end
	local vy = approach(state.Vy, targetVy, vertical * dt)
	if touching then
		vy = math.max(vy, 0)
	end

	local yaw = state.Yaw - input.Steer * turnRate * dt
	local grounded = touching and (not ready or input.Lift <= 0)
	local pitch, roll
	if grounded then
		pitch = approach(state.Pitch, 0, attitudeRate * dt)
		roll = approach(state.Roll, 0, attitudeRate * dt)
	else
		local levelRate = math.rad(stats.AutoLevelRate or stats.AttitudeRate)
		pitch = approach(
			state.Pitch,
			-tilt * input.Throttle,
			(if input.Throttle == 0 then levelRate else attitudeRate) * dt
		)
		roll = approach(state.Roll, strafe * bank, (if strafe == 0 then levelRate else attitudeRate) * dt)
	end

	local velocity: Vec3 =
		{ x = -math.sin(yaw) * speed + math.cos(yaw) * side, y = vy, z = -math.cos(yaw) * speed - math.sin(yaw) * side }
	local nextState: State = {
		Speed = speed,
		Yaw = yaw,
		Pitch = pitch,
		Roll = roll,
		Vy = vy,
		Grounded = grounded,
		Spool = spool,
		Side = side,
	}
	return nextState,
		{
			Velocity = limitEdges(cfg, ctx, velocity),
			Yaw = yaw,
			Pitch = pitch,
			Roll = roll,
			Speed = math.sqrt(speed * speed + side * side + vy * vy),
			Grounded = grounded,
			Altitude = ctx.Altitude,
		}
end

function AircraftDrive.step(
	cfg: any,
	model: string,
	stats: any,
	scale: number?,
	state: State,
	input: Input,
	ctx: Context,
	dt: number
): (State, Output)
	checkModel(model)
	local cleaned = AircraftDrive.sanitizeInput(input, 0)
	local safeScale = scaleOf(scale)
	local start = copyState(state)
	-- dt 가 0 이하이거나 비유한이면 시간을 흘리지 않는다(상태는 그대로, 출력만 그 상태로 만든다)
	local valid = isFinite(dt) and dt > 0
	local stepDt = if valid then dt else 0
	local nextState: State, output: Output
	if model == AircraftDrive.Model.FixedWing then
		nextState, output = stepFixedWing(cfg, stats, safeScale, start, cleaned, ctx, stepDt)
	else
		nextState, output = stepRotary(cfg, stats, safeScale, start, cleaned, ctx, stepDt)
	end
	if not valid then
		return start, output
	end
	return nextState, output
end

return AircraftDrive
