--!strict
local Rig = {}

function Rig.segment(name: string): (string?, number, number, number)
	if name == "Head" or name == "Neck" or name == "Jaw" then
		return name, 1, 1, 1
	end
	local kind, side, index, depth = string.match(name, "^(%a+)_([LR])(%d*)_(%d+)$")
	if not kind then
		kind, side, index = string.match(name, "^(%a+)_([LR])(%d*)$")
	end
	if kind == "Leg" or kind == "Arm" or kind == "Wing" then
		return kind, tonumber(index) or 1, if side == "R" then -1 else 1, tonumber(depth) or 1
	end
	local group, number = string.match(name, "^(%a+)_(%d+)$")
	if group == "Tail" or group == "Tendril" or group == "Ring" or group == "Cloth" then
		return group, tonumber(number) or 1, 1, 1
	end
	return nil, 0, 0, 0
end

function Rig.parentName(name: string): string?
	if name == "Head" then
		return "Neck"
	elseif name == "Jaw" then
		return "Head"
	end
	local kind, index, _, depth = Rig.segment(name)
	if depth > 1 then
		local limb = string.match(name, "^(.*)_%d+$") :: string
		return if depth == 2 then limb else limb .. "_" .. tostring(depth - 1)
	elseif (kind == "Tail" or kind == "Tendril" or kind == "Cloth") and index > 1 then
		return kind .. "_" .. tostring(index - 1)
	end
	return nil
end

return Rig
