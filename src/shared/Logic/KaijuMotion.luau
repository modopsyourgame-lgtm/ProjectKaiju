--!strict
local Motion = {}
function Motion.intensity(previous: number, speed: number, maximum: number, dt: number, cfg: any): number
	local target = math.clamp(speed / math.max(1, maximum), 0, 1)
	return previous + (target - previous) * (1 - math.exp(-cfg.BlendRate * math.max(0, dt)))
end
function Motion.body(
	cfg: any,
	id: string,
	phase: number,
	strength: number,
	flying: boolean,
	time: number,
	age: number
): { number }
	local sea = string.find(id, "Sea", 1, true) ~= nil
	local hover = flying or string.find(id, "Veil", 1, true) ~= nil
	local action = if age >= 0 and age < cfg.ActionDuration then math.sin(math.pi * age / cfg.ActionDuration) else 0
	return {
		0,
		if hover
			then math.sin(time * cfg.GaitHz) * cfg.IdleBob
			elseif sea then 0
			else math.abs(math.sin(phase)) * cfg.BodyBob * strength,
		-action * cfg.AttackReach,
		-action * cfg.AttackPitch,
		if sea then math.sin(phase) * cfg.SwimYaw * strength else 0,
		math.sin(phase) * cfg.BodyRoll * strength,
	}
end
function Motion.segment(
	cfg: any,
	kind: string,
	index: number,
	side: number,
	phase: number,
	strength: number,
	flying: boolean,
	time: number,
	age: number
): { number }
	local wave = math.sin(phase - index * cfg.PhaseOffset) * cfg.Swing
	local action = if age >= 0 and age < cfg.ActionDuration then math.sin(math.pi * age / cfg.ActionDuration) else 0
	if kind == "Leg" or kind == "Arm" then
		return { wave * side * strength - action * cfg.Swing, 0, 0 }
	elseif kind == "Wing" then
		return { 0, 0, if flying then math.sin(time * cfg.GaitHz * 2 * math.pi) * cfg.Swing * side else 0 }
	elseif kind == "Ring" then
		return { 0, (time * cfg.RingVelocity * (-1) ^ index) % 360, 0 }
	elseif kind == "Head" then
		return { -action * cfg.Swing, 0, 0 }
	elseif kind == "Tail" or kind == "Tendril" or kind == "Cloth" then
		return { 0, wave, 0 }
	end
	return { 0, 0, 0 }
end
return Motion
