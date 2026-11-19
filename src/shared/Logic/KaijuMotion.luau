--!strict
-- [순수] 괴수 절차적 모션(클라이언트가 서버가 복제한 상태 속성을 보고 재생). Roblox 를 쓰지 않는다(Lune 시험 가능). require 없음.
-- 몸 전체(body)와 관절 조각(segment)의 목표 각도를 계산한다. 계층: 대기 숨쉬기 · 걷기/달리기(이동 속도와 동기화) · 헤엄 · 물속 걷기(Wade, D-379 규칙 연동) ·
--   날기/활공/착륙/이륙(Flight·Glide·Landing·Takeoff) · 기본 공격과 스킬 동작(action + 스킬별 Style) · 피격 반응(Flinch) · 사망(Death).
-- 수치는 전부 Config.KaijuAbilities.Animation(임시값)이다. 게임 효과·충돌 상자·피격 판정은 바꾸지 않는다(표시 전용).
local Motion = {}

export type Pose = {
	Time: number,
	Phase: number,
	Speed: number,
	Flight: number,
	Swimming: number,
	Turn: number,
	Climb: number,
	Wade: number?, -- 0~1 물속 걷기(강·수로·호수·바다 얕은 띠)
	Glide: number?, -- 0~1 날개를 펴고 활공
	Landing: number?, -- 0~1 착륙 날개 펴기(날개를 앞으로 모아 제동)
	Takeoff: number?, -- 0~1 이륙 힘차게 퍼덕임
}

-- 반응 층(없으면 0): Flinch = 피격 반응 세기(0~1), Death = 사망 진행(0~1)
export type Fx = { Flinch: number?, Death: number? }

function Motion.blend(previous: number, target: number, rate: number, dt: number): number
	return previous + (target - previous) * Motion.alpha(rate, dt)
end

function Motion.alpha(rate: number, dt: number): number
	return 1 - math.exp(-rate * math.max(0, dt))
end

function Motion.intensity(previous: number, speed: number, maximum: number, dt: number, cfg: any): number
	return Motion.blend(previous, math.clamp(speed / math.max(1, maximum), 0, 1), cfg.BlendRate, dt)
end

local function smooth(u: number): number
	return u * u * (3 - 2 * u)
end

function Motion.action(cfg: any, action: any, age: number): number
	if age < 0 then
		return 0
	elseif age < action.Windup then
		return -cfg.Recoil * smooth(age / action.Windup)
	end
	age -= action.Windup
	if age < action.Strike then
		return -cfg.Recoil + (1 + cfg.Recoil) * smooth(age / action.Strike)
	end
	age -= action.Strike
	return if age < action.Recover then 1 - smooth(age / action.Recover) else 0
end

----------------------------------------------------------------------
-- 반응 층: 피격·사망·거리별 갱신
----------------------------------------------------------------------

-- 피해 비율(맞은 피해 / 최대 체력) → 피격 반응 세기 0~1. FullAt 이상이면 최대.
function Motion.flinchStrength(cfg: any, damageFraction: number): number
	if damageFraction <= 0 then
		return 0
	end
	return math.clamp(damageFraction / cfg.Flinch.FullAt, cfg.Flinch.MinStrength, 1)
end

-- 맞은 뒤 age 초가 지난 때의 피격 반응(0~1). 빠르게 솟았다가(Rise) 지수로 가라앉는다. MaxSeconds 뒤에는 0.
function Motion.flinch(cfg: any, age: number, strength: number): number
	local f = cfg.Flinch
	if age < 0 or age > f.MaxSeconds or strength <= 0 then
		return 0
	end
	return strength * (1 - math.exp(-f.Rise * age)) * math.exp(-f.Decay * age)
end

-- 사망 후 age 초가 지난 때의 진행 0~1(Seconds 에 걸쳐 부드럽게 쓰러져 마지막 자세에 머문다)
function Motion.death(cfg: any, age: number): number
	if age <= 0 then
		return 0
	end
	return smooth(math.clamp(age / cfg.Death.Seconds, 0, 1))
end

-- 거리별 갱신 간격(초). 0 이면 매 프레임. Steps 는 가까운 순으로 { Distance, Interval }, 마지막 Distance 를 넘으면 BeyondInterval.
function Motion.lodInterval(cfg: any, distance: number): number
	for _, step in cfg.Lod.Steps do
		if distance <= step.Distance then
			return step.Interval
		end
	end
	return cfg.Lod.BeyondInterval
end

-- 활공 목표 0~1: 날고 있고(flying) 빠르며(속도 비율 >= MinSpeed) 오르지 않을 때(상승 비율 <= MaxClimb)
function Motion.glideTarget(cfg: any, flying: boolean, speedRatio: number, climbRatio: number): number
	if flying and speedRatio >= cfg.Glide.MinSpeed and climbRatio <= cfg.Glide.MaxClimb then
		return 1
	end
	return 0
end

-- 비행 층(Flight 0~1)과 목표(airborne)로 착륙·이륙 전환 세기를 구한다: 내려오는 중(목표 지상, Flight 남음)이 착륙, 올라가는 중이 이륙.
function Motion.flightPhases(flight: number, airborne: boolean): (number, number)
	if airborne then
		return 0, math.clamp(1 - flight, 0, 1)
	end
	return math.clamp(flight, 0, 1), 0
end

-- 물 건너기 상태(서버 Attribute 문자열, Logic/Wading.State) → 목표 0~1. 깊은 바다(Deep)는 서버가 되돌리므로 River 와 같게 본다.
function Motion.wadeTarget(cfg: any, state: any): number
	if state == "River" or state == "Deep" then
		return 1
	elseif state == "Shallow" then
		return cfg.Wade.ShallowFraction
	end
	return 0
end

----------------------------------------------------------------------
-- 몸 전체
----------------------------------------------------------------------

-- 반환 { x, y, z, 피치, 요, 롤 }: x·y·z 는 몸 크기 비율, 각도는 도
function Motion.body(cfg: any, profile: any, pose: Pose, action: any, impact: number, fx: Fx?): { number }
	local wade = pose.Wade or 0
	local flinch = if fx then fx.Flinch or 0 else 0
	local death = if fx then fx.Death or 0 else 0
	local style = profile.Style
	local walk = pose.Speed * (1 - pose.Flight) * (1 - pose.Swimming)
	local breathing = math.sin(pose.Time * cfg.IdleHz * 2 * math.pi)
	local stride, step = math.sin(pose.Phase), math.cos(2 * pose.Phase)
	local swim = math.sin(pose.Phase) * pose.Swimming * pose.Speed
	local flight = pose.Flight
	local flapAmount = 1 - (pose.Glide or 0) * (1 - cfg.Glide.FlapScale) + (pose.Takeoff or 0) * cfg.Glide.TakeoffFlap
	local flap = if profile.Wings then math.sin(pose.Time * cfg.FlapHz * 2 * math.pi) * flight * flapAmount else 0
	local alive = 1 - death
	local squash = if style and style.Squash then style.Squash * math.max(0, impact) else 0
	return {
		0,
		breathing * (cfg.IdleBob + cfg.HoverBob * flight) * alive
			- step * cfg.BodyBob * profile.Weight * walk * alive
			+ impact * action.Lift
			- wade * cfg.Wade.Sink
			- death * cfg.Death.Sink
			- squash
			- flinch * cfg.Flinch.Sink,
		-impact * action.Reach + flinch * cfg.Flinch.Push,
		(stride * walk + flap) * cfg.GaitPitch * alive
			+ pose.Climb * flight * cfg.ClimbPitch
			+ impact * action.Pitch
			+ wade * cfg.Wade.Lean
			- flinch * cfg.Flinch.Pitch
			- (pose.Landing or 0) * cfg.Glide.LandPitch
			+ death * cfg.Death.Pitch,
		swim * cfg.SwimYaw + impact * (action.Yaw or 0) + flinch * cfg.Flinch.Yaw,
		stride * cfg.BodyRoll * walk * alive
			+ pose.Turn * cfg.Bank * math.max(flight, pose.Swimming)
			+ impact * (action.Roll or 0)
			+ death * cfg.Death.Roll,
	}
end

----------------------------------------------------------------------
-- 관절 조각
----------------------------------------------------------------------

-- 반환 { 피치, 요, 롤 }(도). style = 스킬 Style(특수 공격 중에만 넘긴다), fx = 피격·사망 층.
function Motion.segment(
	cfg: any,
	pose: Pose,
	kind: string,
	index: number,
	side: number,
	depth: number,
	impact: number,
	fx: Fx?,
	style: any?
): { number }
	local wade = pose.Wade or 0
	local flinch = if fx then fx.Flinch or 0 else 0
	local death = if fx then fx.Death or 0 else 0
	local offset = (index - 1) * cfg.PhaseOffset + (depth - 1) * cfg.PhaseOffset
	local swing = cfg.Swing * (if depth > 1 then cfg.ChainSwing else 1)
	local alive = 1 - death
	if kind == "Leg" or kind == "Arm" then
		local phase = pose.Phase - offset + (if side < 0 then math.pi else 0)
		local step = math.sin(phase)
		local lift = math.max(0, math.cos(phase)) * (1 + wade * cfg.Wade.LiftBoost) -- 물속에서는 다리를 더 높이 든다
		local strength = pose.Speed * (1 - pose.Flight) * (1 - pose.Swimming)
		local attack = if kind == "Arm" then -impact else impact * cfg.ChainSwing
		local raise = 0
		if style and kind == "Arm" then
			-- 스킬 동작: 준비(음수 impact) 동안 팔을 들고 타격(양수)에서 내려친다
			raise = (style.ArmRaise or 0) * -math.min(0, impact) + (style.ArmSlam or 0) * math.max(0, impact)
		end
		return {
			((step + lift * cfg.ChainSwing) * swing * strength + attack * swing) * alive
				+ raise * swing
				+ death * cfg.Death.Curl * (if depth > 1 then 1.4 else 1),
			0,
			(side * lift * swing * strength * cfg.ChainSwing) * alive + side * death * cfg.Death.Spread,
		}
	elseif kind == "Wing" then
		local glide = pose.Glide or 0
		local amplitude = 1 - glide * (1 - cfg.Glide.FlapScale) + (pose.Takeoff or 0) * cfg.Glide.TakeoffFlap
		local flap = math.sin(pose.Time * cfg.FlapHz * 2 * math.pi - offset) * amplitude
		local spread = glide * cfg.Glide.Spread * pose.Flight
		local tuck = if style then (style.WingTuck or 0) * math.max(0, impact) else 0
		return {
			(-impact * swing * cfg.ChainSwing - (pose.Landing or 0) * cfg.Glide.LandFlare) * alive
				+ death * cfg.Death.Droop * 0.4,
			0,
			side * ((flap * pose.Flight + impact) * swing * alive + spread - tuck * swing + death * cfg.Death.Droop),
		}
	elseif kind == "Ring" then
		local boost = if style then (style.RingBoost or 0) * math.max(0, impact) else 0
		return { impact * swing, (pose.Time * cfg.RingVelocity * (-1) ^ index + boost * 90) % 360, 0 }
	elseif kind == "Head" or kind == "Neck" then
		local dip = if style then (style.HeadDip or 0) * impact else 0
		return {
			-impact * swing * cfg.ChainSwing
				+ dip * swing * cfg.ChainSwing
				- flinch * cfg.Flinch.Whip * swing * cfg.ChainSwing
				+ death * cfg.Death.Droop * (if kind == "Head" then 1 else 0.6),
			pose.Turn * swing * cfg.ChainSwing,
			0,
		}
	elseif kind == "Jaw" then
		return { math.max(0, impact) * swing + flinch * cfg.Flinch.JawOpen + death * cfg.Death.JawOpen, 0, 0 }
	elseif kind == "Tail" then
		local wave = math.sin(pose.Phase - offset) * pose.Speed
		local coil = if style then (style.TailCoil or 0) * impact * (if index % 2 == 0 then -1 else 1) else 0
		return {
			impact * swing * cfg.ChainSwing
				+ wade * cfg.Wade.TailLift
				+ flinch * cfg.Flinch.Whip * swing * cfg.ChainSwing,
			(wave - pose.Turn + coil) * swing * alive + death * cfg.Death.TailLimp * (if index % 2 == 0 then -1 else 1),
			0,
		}
	elseif kind == "Tendril" or kind == "Cloth" then
		local flare = if style then 1 + (style.ClothFlare or 0) * math.max(0, impact) else 1
		local ripple = pose.Time * cfg.IdleHz * 2 * math.pi - offset
		return {
			(math.sin(ripple) * swing * cfg.ChainSwing + impact * swing) * flare,
			0,
			math.cos(ripple) * swing * cfg.ChainSwing * flare,
		}
	end
	return { 0, 0, 0 }
end

return Motion
