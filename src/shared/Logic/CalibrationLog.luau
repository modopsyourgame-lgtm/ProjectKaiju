--!strict
local CalibrationLog = {}

export type Record = {
	Model: string,
	Yaw: number,
	Roll: number,
	Pitch: number,
	Scale: number,
	Seats: { [string]: { number } }?,
	Rig: any?,
	Grip: { number }?,
}

local function numberIn(value: any, low: number, high: number): boolean
	return type(value) == "number" and value >= low and value <= high
end

function CalibrationLog.parse(
	line: string,
	models: { [string]: boolean },
	settings: any,
	decode: (string) -> any,
	validateRig: ((any) -> boolean)?
): Record?
	local id, payload = line:match("^.*%[CALIB%] (Eq_[%w_]+) (%b{})%s*$")
	if not id or not models[id] then
		return nil
	end
	local ok, raw = pcall(decode, payload)
	if
		not ok
		or type(raw) ~= "table"
		or not numberIn(raw.Yaw, 0, 359)
		or raw.Yaw % 1 ~= 0
		or not numberIn(raw.Scale, settings.MinScale, settings.MaxScale)
	then
		return nil
	end
	for _, axis in { "Roll", "Pitch" } do
		if raw[axis] == nil then
			raw[axis] = 0
		end
		if not numberIn(raw[axis], 0, 359) or raw[axis] % 1 ~= 0 then
			return nil
		end
	end
	local seats = nil
	if raw.Seats ~= nil then
		if type(raw.Seats) ~= "table" then
			return nil
		end
		seats = {}
		for name, point in raw.Seats do
			if
				type(name) ~= "string"
				or (name ~= "SeatDriver" and not name:match("^SeatP%d+$"))
				or type(point) ~= "table"
				or #point ~= 3
			then
				return nil
			end
			for index = 1, 3 do
				if not numberIn(point[index], -settings.MaxSeatOffset, settings.MaxSeatOffset) then
					return nil
				end
			end
			seats[name] = { point[1], point[2], point[3] }
		end
	end
	if raw.Rig ~= nil and (not validateRig or not validateRig(raw.Rig)) then
		return nil
	end
	if raw.Grip ~= nil then
		if type(raw.Grip) ~= "table" or #raw.Grip ~= 3 then
			return nil
		end
		for _, v in raw.Grip do
			if not numberIn(v, -settings.MaxGripOffset, settings.MaxGripOffset) then
				return nil
			end
		end
	end
	return {
		Grip = raw.Grip,
		Model = id,
		Yaw = raw.Yaw,
		Roll = raw.Roll,
		Pitch = raw.Pitch,
		Scale = raw.Scale,
		Seats = seats,
		Rig = raw.Rig,
	}
end

function CalibrationLog.latest(
	text: string,
	models: { [string]: boolean },
	settings: any,
	decode: (string) -> any,
	selected: { [string]: { Record: Record, Time: string, File: string } },
	file: string,
	validateRig: ((any) -> boolean)?
)
	for line in text:gmatch("[^\r\n]+") do
		local time = line:match("^(%d%d%d%d%-%d%d%-%d%dT%d%d:%d%d:%d%d%.%d+Z),")
		if not time or not line:find("[FLog::CreatorOutput]", 1, true) then
			continue
		end
		local record = CalibrationLog.parse(line, models, settings, decode, validateRig)
		if not record then
			continue
		end
		local previous = selected[record.Model]
		if not previous or time > previous.Time or (time == previous.Time and file >= previous.File) then
			selected[record.Model] = { Record = record, Time = time, File = file }
		end
	end
end

return CalibrationLog
