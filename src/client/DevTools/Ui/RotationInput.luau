--!strict
local Input = {}
function Input.rotation(key: string, shift: boolean, settings: any): (string?, number?)
	if key == "Q" or key == "E" then
		return "Yaw",
			(if key == "Q" then -1 else 1) * (if shift then settings.PreciseRotationStep else settings.FineRotationStep)
	end
	local axis = ({ R = "Yaw", T = "Roll", Y = "Pitch" })[key]
	return axis, if axis then (if shift then settings.FineRotationStep else settings.RotationStep) else nil
end
return Input
