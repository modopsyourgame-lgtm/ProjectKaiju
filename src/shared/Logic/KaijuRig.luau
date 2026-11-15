--!strict
local Rig = {}

function Rig.segment(name: string): (string?, number, number)
	if name == "Head" then
		return "Head", 1, 1
	end
	local kind, side, index = string.match(name, "^(%a+)_([LR])(%d*)$")
	if kind == "Leg" or kind == "Arm" or kind == "Wing" then
		return kind, tonumber(index) or 1, if side == "R" then -1 else 1
	end
	local group, number = string.match(name, "^(%a+)_(%d+)$")
	if group == "Tail" or group == "Tendril" or group == "Ring" or group == "Cloth" then
		return group, tonumber(number) or 1, 1
	end
	return nil, 0, 0
end

return Rig
