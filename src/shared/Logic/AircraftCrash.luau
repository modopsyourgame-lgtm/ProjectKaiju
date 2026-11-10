--!strict
-- [순수] 항공기 충돌·추락 추정과 피해 계산(6c단계 air-logic). 계약: docs/stages/stage-6c.md §3.3, 결정 D-164. 서버 VehicleService 가 운전자 있는 항공기마다 Config.Aircraft.Check.CheckInterval 마다 속도를 표본 내어 부른다.
-- 사양: "서버 권한: 데미지는 서버에서만 확정". 충돌은 클라이언트 물리라 서버가 직접 볼 수 없다 → 점검 틱 사이의 속도 급감으로 추정한다(Touched 는 클라이언트 소유 어셈블리에서 신뢰할 수 없고 패드·날개 스침마다 울려 쓰지 않는다 — D-164 근거·한계).
-- 이 모듈은 Roblox 를 모른다. cfg = Config.Aircraft.Crash(표), 속도는 { x, y, z }(studs/초, AssemblyLinearVelocity), 시각은 now(서버 시각 초). 입력을 바꾸지 않는다(새 표). 설정 오류는 error, 외부 값(속도)은 안전한 값으로 처리.
--
-- step(cfg, state, input) 규칙(이 순서):
--   1) cfg.Enabled ~= true → 충돌 없음(상태는 갱신). input.Velocity 가 유한하지 않으면 충돌 없음 + 상태를 바꾸지 않는다(복사본).
--   2) dt = Now - state.At 가 0 이하이면 아무것도 하지 않는다(Impact = false, 상태 그대로).
--   3) 허용 변화량 allow = cfg.AllowanceFactor × dt × (Dynamics.MaxDecel + 이전 3차원 속력 × Dynamics.TurnRate) — 정상 제동·선회·강하 회복(급기동)은 충돌로 보지 않는다.
--   4) 수평 손실 lossH = max(0, 이전 수평 속력 - 현재 수평 속력 - allow). 수직 손실: 이전 수직 속도가 음수(아래로)면 raw = max(0, -이전 vy - max(0, -현재 vy)), 양수(위로)면 raw = max(0, 이전 vy - max(0, 현재 vy)), 0 이면 0.
--      lossV = max(0, raw - allow). (아래로 가던 기체가 멈추거나 위로 튕기면 큰 손실, 급강하에서 기수를 드는 정상 회복은 현재 vy 가 아래로 남아 있어 손실이 작다.)
--   5) severity = max(0, lossH - cfg.SafeHorizontalLoss) + max(0, lossV - cfg.SafeVerticalLoss). Impact = severity > 0 ∧ (state.LastImpactAt == nil ∨ Now - LastImpactAt >= cfg.RepeatCooldown).
--      Damage = Impact ? severity × cfg.DamagePerSpeed : 0.
--   6) 새 상태: Velocity = 현재 속도, At = Now, LastImpactAt = Impact ? Now : 이전 값.
-- 한계: 표본 간격(0.25초)보다 짧은 충돌 순서는 못 구분한다. 충돌 직전 표본이 이미 감속된 뒤면(예: 낮은 속도로 접근) 피해가 작게 계산되고, 벽을 스치며 속력을 잃는 완만한 충돌은 SafeHorizontalLoss 이하면 피해가 없다.
--   서버가 PivotTo·속도 0 으로 기체를 직접 움직인 뒤(강제 정지·되돌림)에는 호출자가 newState 로 다시 시작해야 거짓 충돌이 나지 않는다.
-- 구현 메모: Enabled 가 꺼져 있어도 dt <= 0(또는 Now 비유한)이면 상태 그대로다(시계를 되감지 않는다). 쿨다운 안의 충돌은 Impact = false 지만 LossH·LossV·Severity 는 그대로 보고한다(로그용).

local AircraftCrash = {}

export type Vec3 = { x: number, y: number, z: number }
export type State = { Velocity: Vec3, At: number, LastImpactAt: number? }
export type Dynamics = { MaxDecel: number, TurnRate: number } -- AircraftDrive.dynamics 결과(TurnRate = 라디안/초)
export type Input = { Velocity: Vec3, Now: number, Dynamics: Dynamics }
export type Result = {
	Impact: boolean, -- 충돌로 보았는가
	LossH: number, -- 수평 속력 손실(허용 뺀 값, 로그용)
	LossV: number, -- 수직 속력 손실(허용 뺀 값, 로그용)
	Severity: number, -- 안전 한도를 넘은 손실 합
	Damage: number, -- applyDamage 의 Amount(Impact 가 아니면 0)
}

local function isFinite(value: any): boolean
	return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

local function numberOf(tbl: any, key: string, where: string): number
	local value = if type(tbl) == "table" then tbl[key] else nil
	if not isFinite(value) then
		error("AircraftCrash: " .. where .. "." .. key .. " 는 유한한 숫자여야 한다", 3)
	end
	return value
end

local function finiteVec(value: any): boolean
	return type(value) == "table" and isFinite(value.x) and isFinite(value.y) and isFinite(value.z)
end

local function copyState(state: State): State
	return {
		Velocity = { x = state.Velocity.x, y = state.Velocity.y, z = state.Velocity.z },
		At = state.At,
		LastImpactAt = state.LastImpactAt,
	}
end

local function noImpact(): Result
	return { Impact = false, LossH = 0, LossV = 0, Severity = 0, Damage = 0 }
end

-- 표본 시작(운전자가 앉은 순간·서버가 기체를 직접 움직인 뒤). LastImpactAt = nil.
function AircraftCrash.newState(velocity: Vec3, now: number): State
	local safe = finiteVec(velocity)
	return {
		Velocity = if safe then { x = velocity.x, y = velocity.y, z = velocity.z } else { x = 0, y = 0, z = 0 },
		At = now,
		LastImpactAt = nil,
	}
end

function AircraftCrash.step(cfg: any, state: State, input: Input): (State, Result)
	local enabled = type(cfg) == "table" and cfg.Enabled == true
	local velocity = input.Velocity
	-- 1) 속도가 유한하지 않다 → 상태 그대로
	if not finiteVec(velocity) then
		return copyState(state), noImpact()
	end
	-- 2) 경과 시간이 없다(또는 시계가 거꾸로 간다)
	local now = input.Now
	if not isFinite(now) or not (now - state.At > 0) then
		return copyState(state), noImpact()
	end
	local nextVelocity: Vec3 = { x = velocity.x, y = velocity.y, z = velocity.z }
	if not enabled then
		return { Velocity = nextVelocity, At = now, LastImpactAt = state.LastImpactAt }, noImpact()
	end

	local allowanceFactor = numberOf(cfg, "AllowanceFactor", "cfg")
	local safeH = numberOf(cfg, "SafeHorizontalLoss", "cfg")
	local safeV = numberOf(cfg, "SafeVerticalLoss", "cfg")
	local damagePerSpeed = numberOf(cfg, "DamagePerSpeed", "cfg")
	local cooldown = numberOf(cfg, "RepeatCooldown", "cfg")
	local maxDecel = numberOf(input.Dynamics, "MaxDecel", "Dynamics")
	local turnRate = numberOf(input.Dynamics, "TurnRate", "Dynamics")

	local previous = state.Velocity
	local dt = now - state.At
	local previousSpeed3 = math.sqrt(previous.x * previous.x + previous.y * previous.y + previous.z * previous.z)
	local allow = allowanceFactor * dt * (maxDecel + previousSpeed3 * turnRate)

	local previousH = math.sqrt(previous.x * previous.x + previous.z * previous.z)
	local currentH = math.sqrt(velocity.x * velocity.x + velocity.z * velocity.z)
	local lossH = math.max(0, previousH - currentH - allow)

	local raw = 0
	if previous.y < 0 then
		raw = math.max(0, -previous.y - math.max(0, -velocity.y))
	elseif previous.y > 0 then
		raw = math.max(0, previous.y - math.max(0, velocity.y))
	end
	local lossV = math.max(0, raw - allow)

	local severity = math.max(0, lossH - safeH) + math.max(0, lossV - safeV)
	local lastImpactAt = state.LastImpactAt
	local impact = severity > 0 and (lastImpactAt == nil or now - lastImpactAt >= cooldown)
	local result: Result = {
		Impact = impact,
		LossH = lossH,
		LossV = lossV,
		Severity = severity,
		Damage = if impact then severity * damagePerSpeed else 0,
	}
	return { Velocity = nextVelocity, At = now, LastImpactAt = if impact then now else lastImpactAt }, result
end

return AircraftCrash
