--!strict
-- 키/터치 축을 같은 조종 의도로 변환한다. 카메라 방향은 사용하지 않는다.
local Input = {}
function Input.axes(keys: any, down: { [string]: boolean }, left: { number }?, right: { number }?): any
	local function held(names: { string }): number
		for _, name in names do
			if down[name] then
				return 1
			end
		end
		return 0
	end
	return {
		Lift = math.clamp(held(keys.Ascend) - held(keys.Descend) - (if left then left[2] else 0), -1, 1),
		Steer = math.clamp(held(keys.YawRight) - held(keys.YawLeft) + (if left then left[1] else 0), -1, 1),
		Throttle = math.clamp(held(keys.PitchForward) - held(keys.PitchBack) - (if right then right[2] else 0), -1, 1),
		Strafe = math.clamp(held(keys.RollRight) - held(keys.RollLeft) + (if right then right[1] else 0), -1, 1),
	}
end
function Input.stick(dx: number, dy: number, radius: number): { number }
	local length = math.sqrt(dx * dx + dy * dy)
	local divisor = math.max(radius, length)
	return if divisor > 0 then { dx / divisor, dy / divisor } else { 0, 0 }
end
return Input
