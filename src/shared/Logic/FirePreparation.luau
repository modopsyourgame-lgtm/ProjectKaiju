--!strict
local Prepare = {}
function Prepare.facing(x: number, z: number, tolerance: number): boolean
	if x ~= x or z ~= z or math.abs(x) == math.huge or math.abs(z) == math.huge then
		return false
	end
	if x * x + z * z < 1e-12 then
		return true
	end
	return math.abs(math.deg(math.atan2(x, -z))) <= tolerance
end
function Prepare.inView(
	view: { x: number, y: number, z: number },
	offset: { x: number, y: number, z: number },
	degrees: number
): boolean
	local distance = math.sqrt(offset.x ^ 2 + offset.y ^ 2 + offset.z ^ 2)
	local dot = view.x * offset.x + view.y * offset.y + view.z * offset.z
	return distance > 0 and dot / distance >= math.cos(math.rad(degrees))
end
function Prepare.transition(state: string, held: number, speed: number, cfg: any): (string?, string?)
	if held < cfg.HoldSeconds then
		return nil, nil
	end
	if state == "Stowed" then
		if speed > cfg.MaxDeploySpeed then
			return nil, "Moving"
		end
		return "Deploying", nil
	elseif state == "Deployed" then
		return "Retracting", nil
	end
	return nil, nil
end
function Prepare.step(state: string, progress: number, dt: number, cfg: any): (string, number)
	if state == "Deploying" then
		progress = math.min(1, progress + dt / cfg.DeploySeconds)
		if progress == 1 then
			state = "Deployed"
		end
	elseif state == "Retracting" then
		progress = math.max(0, progress - dt / cfg.RetractSeconds)
		if progress == 0 then
			state = "Stowed"
		end
	end
	return state, progress
end
return Prepare
