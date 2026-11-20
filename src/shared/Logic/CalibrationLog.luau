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
	Launcher: { string }?,
	LauncherPitch: number?,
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
	local launcher = nil
	if raw.Launcher ~= nil then
		-- D-391: 미사일 발사관 지정 = 발사관 부품 ID 목록(pNNN)과 전개 각도
		if type(raw.Launcher) ~= "table" or #raw.Launcher == 0 or not numberIn(raw.LauncherPitch, 1, 90) then
			return nil
		end
		launcher = {}
		for _, partId in raw.Launcher do
			if type(partId) ~= "string" or not partId:match("^p%d+$") then
				return nil
			end
			table.insert(launcher, partId)
		end
	end
	return {
		Launcher = launcher,
		LauncherPitch = if launcher then raw.LauncherPitch else nil,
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

-- ■ 로그 파일 선택(D-390): Studio 로그(`_Studio_`)와 플레이어 로그(`_Player_`)를 모두 읽는다(크래시 핸들러 로그는 제외).
--   파일 이름의 시각(예 ..._20261120T092614Z_...)이 cutoff("YYYYMMDDTHHMMSSZ") 이상인 파일만(최근 Config LogDays 일).
function CalibrationLog.fileStamp(name: string): string?
	if not name:match("%.log$") or name:find("CrashHandler", 1, true) then
		return nil
	end
	if not (name:find("_Studio_", 1, true) or name:find("_Player_", 1, true)) then
		return nil
	end
	return name:match("_(%d%d%d%d%d%d%d%dT%d%d%d%d%d%dZ)_")
end

function CalibrationLog.isRecent(name: string, cutoff: string): boolean
	local stamp = CalibrationLog.fileStamp(name)
	return stamp ~= nil and stamp >= cutoff
end

-- ■ 한 파일의 저장 기록 요약(보고용): 받아들인 줄 수, 형식이 틀려 버려진 줄(모델·시각), 저장 거부 줄([CALIB-SKIP]).
export type Scan = {
	Accepted: number,
	Rejected: { { Id: string, Time: string } },
	Skipped: { { Id: string, Time: string, Reason: string } },
}

function CalibrationLog.scan(
	text: string,
	models: { [string]: boolean },
	settings: any,
	decode: (string) -> any,
	validateRig: ((any) -> boolean)?
): Scan
	local result: Scan = { Accepted = 0, Rejected = {}, Skipped = {} }
	for line in text:gmatch("[^\r\n]+") do
		local time = line:match("^(%d%d%d%d%-%d%d%-%d%dT%d%d:%d%d:%d%d%.%d+Z),")
		if not time or not line:find("[FLog::CreatorOutput]", 1, true) then
			continue
		end
		local skipId, reason = line:match("%[CALIB%-SKIP%] (Eq_[%w_]+) (.*)$")
		if skipId then
			table.insert(result.Skipped, { Id = skipId, Time = time, Reason = reason })
			continue
		end
		local id = line:match("%[CALIB%] (Eq_[%w_]+) ")
		if not id then
			continue
		end
		if CalibrationLog.parse(line, models, settings, decode, validateRig) then
			result.Accepted += 1
		else
			table.insert(result.Rejected, { Id = id, Time = time })
		end
	end
	return result
end

-- ■ F8 "저장" 화면 문구(D-390): 눌렀을 때 무엇이 어디에 남았는지/왜 안 남았는지 바로 보이게 한다. 거부는 [CALIB-SKIP] 줄로 Output 에도 남긴다.
function CalibrationLog.savedMessage(id: string, values: any): string
	local rig = values.Rig
	local groups = if rig and rig.Groups then #rig.Groups else 0
	return string.format("저장됨: %s · 포탑 %d개 · Output 에 [CALIB] 기록", id, groups)
end

function CalibrationLog.refusedMessage(reason: string): string
	return "저장 안 됨: " .. reason
end

function CalibrationLog.skipLine(id: string, reason: string): string
	return "[CALIB-SKIP] " .. id .. " " .. reason
end

return CalibrationLog
