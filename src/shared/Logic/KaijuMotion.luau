--!strict
local Motion = {}

export type Pose = {
	Time: number,
	Phase: number,
	Speed: number,
	Flight: number,
	Swimming: number,
	Turn: number,
	Climb: number,
}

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

function Motion.body(cfg: any, profile: any, pose: Pose, action: any, impact: number): { number }
	local walk = pose.Speed * (1 - pose.Flight) * (1 - pose.Swimming)
	local breathing = math.sin(pose.Time * cfg.IdleHz * 2 * math.pi)
	local stride, step = math.sin(pose.Phase), math.cos(2 * pose.Phase)
	local swim = math.sin(pose.Phase) * pose.Swimming * pose.Speed
	local flight = pose.Flight
	local flap = if profile.Wings then math.sin(pose.Time * cfg.FlapHz * 2 * math.pi) * flight else 0
	return {
		0,
		breathing * (cfg.IdleBob + cfg.HoverBob * flight)
			- step * cfg.BodyBob * profile.Weight * walk
			+ impact * action.Lift,
		-impact * action.Reach,
		(stride * walk + flap) * cfg.GaitPitch + pose.Climb * flight * cfg.ClimbPitch + impact * action.Pitch,
		swim * cfg.SwimYaw + impact * (action.Yaw or 0),
		stride * cfg.BodyRoll * walk
			+ pose.Turn * cfg.Bank * math.max(flight, pose.Swimming)
			+ impact * (action.Roll or 0),
	}
end

function Motion.segment(
	cfg: any,
	pose: Pose,
	kind: string,
	index: number,
	side: number,
	depth: number,
	impact: number
): { number }
	local offset = (index - 1) * cfg.PhaseOffset + (depth - 1) * cfg.PhaseOffset
	local swing = cfg.Swing * (if depth > 1 then cfg.ChainSwing else 1)
	if kind == "Leg" or kind == "Arm" then
		local phase = pose.Phase - offset + (if side < 0 then math.pi else 0)
		local step = math.sin(phase)
		local lift = math.max(0, math.cos(phase))
		local strength = pose.Speed * (1 - pose.Flight) * (1 - pose.Swimming)
		local attack = if kind == "Arm" then -impact else impact * cfg.ChainSwing
		return {
			(step + lift * cfg.ChainSwing) * swing * strength + attack * swing,
			0,
			side * lift * swing * strength * cfg.ChainSwing,
		}
	elseif kind == "Wing" then
		local flap = math.sin(pose.Time * cfg.FlapHz * 2 * math.pi - offset)
		return { -impact * swing * cfg.ChainSwing, 0, side * (flap * pose.Flight + impact) * swing }
	elseif kind == "Ring" then
		return { impact * swing, (pose.Time * cfg.RingVelocity * (-1) ^ index) % 360, 0 }
	elseif kind == "Head" or kind == "Neck" then
		return { -impact * swing * cfg.ChainSwing, pose.Turn * swing * cfg.ChainSwing, 0 }
	elseif kind == "Jaw" then
		return { math.max(0, impact) * swing, 0, 0 }
	elseif kind == "Tail" then
		local wave = math.sin(pose.Phase - offset) * pose.Speed
		return { impact * swing * cfg.ChainSwing, (wave - pose.Turn) * swing, 0 }
	elseif kind == "Tendril" or kind == "Cloth" then
		local ripple = pose.Time * cfg.IdleHz * 2 * math.pi - offset
		return {
			math.sin(ripple) * swing * cfg.ChainSwing + impact * swing,
			0,
			math.cos(ripple) * swing * cfg.ChainSwing,
		}
	end
	return { 0, 0, 0 }
end

return Motion
