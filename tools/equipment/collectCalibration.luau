--!nonstrict
local fs = require("@lune/fs")
local process = require("@lune/process")
local serde = require("@lune/serde")
local settings = require("../../src/shared/Config/Debug").DevTools.Calibration
local models = require("../../src/shared/Data/EquipmentModels")
local logParser = require("../../src/shared/Logic/CalibrationLog")
local old = require("../../src/shared/Config/EquipmentCorrections")

local rigLogic = require("../../src/shared/Logic/EquipmentRig")
local rigConfig = require("../../src/shared/Config/EquipmentRig")
local function validateRig(value)
	return rigLogic.validate(value, rigConfig)
end
local apply = process.args[1] == "--apply"
assert(not apply or not table.find(process.args, "--fixtures"), "시험 로그는 저장할 수 없습니다")
local source = process.args[if apply then 2 else 1]
if source == "--fixtures" then
	source = nil
end
local directory = source or (assert(process.env.LOCALAPPDATA, "LOCALAPPDATA 없음") .. "/Roblox/logs")
assert(fs.isDir(directory), "Studio 로그 폴더를 찾을 수 없습니다")

local updated = {}
local includeFixtures = table.find(process.args, "--fixtures") ~= nil
local fixture = "[CALIB-FIXTURE]"
local latest = {}
local function decode(raw)
	return serde.decode("json", raw)
end
-- D-390: 최근 LogDays 일 안의 모든 Studio·플레이어 로그(모든 세션, 서버·클라이언트 출력 모두)를 읽고 모델마다 가장 최근 저장을 쓴다.
-- 폴더를 직접 지정하면 기간 제한 없이 그 폴더의 로그 전부를 읽는다. 읽은 파일별 요약과 버려진 줄·저장 거부 기록을 출력한다.
local cutoff = if source then "00000000T000000Z" else os.date("!%Y%m%dT%H%M%SZ", os.time() - settings.LogDays * 86400)
local logFiles = {}
for _, file in fs.readDir(directory) do
	if logParser.isRecent(file, cutoff) then
		table.insert(logFiles, file)
	end
end
table.sort(logFiles)
local unreadable, rejected, skipped = {}, {}, {}
print(string.format("읽을 로그 %d개 (기간 %s 이후)", #logFiles, cutoff))
for _, file in logFiles do
	local path = directory .. "/" .. file
	local readable, contents = pcall(fs.readFile, path)
	if not readable then
		table.insert(unreadable, file)
		warn("읽지 못한 로그 " .. file)
		continue
	end
	if (contents:find(fixture, 1, true) ~= nil) ~= includeFixtures then
		continue
	end
	logParser.latest(contents, models, settings, decode, latest, file, validateRig)
	local summary = logParser.scan(contents, models, settings, decode, validateRig)
	if summary.Accepted + #summary.Rejected + #summary.Skipped > 0 then
		print(
			string.format(
				"  %s: 저장 %d · 형식 오류 %d · 저장 거부 %d",
				file,
				summary.Accepted,
				#summary.Rejected,
				#summary.Skipped
			)
		)
	end
	for _, item in summary.Rejected do
		table.insert(rejected, item.Id .. " " .. item.Time .. " (" .. file .. ")")
	end
	for _, item in summary.Skipped do
		table.insert(skipped, item.Id .. " " .. item.Time .. " " .. item.Reason)
	end
end
if #unreadable > 0 then
	warn(
		string.format(
			"읽지 못한 로그 %d개(Studio 가 쓰는 중일 수 있음): %s",
			#unreadable,
			table.concat(unreadable, ", ")
		)
	)
end
for _, item in rejected do
	warn("형식이 맞지 않아 버려진 저장 기록: " .. item)
end
for _, item in skipped do
	print("저장 거부 기록: " .. item)
end

local merged = table.clone(old)
local pickPath = "assets/equipment-analysis/pick-decisions.json"
local appliedPicks = if fs.isFile(pickPath) then serde.decode("json", fs.readFile(pickPath)) else {}
local ids = {}
for id, entry in latest do
	local previous = merged[id]
	local pick = appliedPicks[id]
	if pick and pick.Decision == "Pick" and pick.Time >= entry.Time then
		continue
	end
	if previous and previous.SavedAt and previous.SavedAt >= entry.Time then
		continue
	end
	merged[id] = {
		Yaw = entry.Record.Yaw,
		Roll = entry.Record.Roll,
		Pitch = entry.Record.Pitch,
		Scale = entry.Record.Scale,
		Seats = entry.Record.Seats,
		Grip = entry.Record.Grip or (previous and previous.Grip),
		Rig = entry.Record.Rig or (previous and previous.Rig),
		Launcher = entry.Record.Launcher or (previous and previous.Launcher),
		LauncherPitch = entry.Record.LauncherPitch or (previous and previous.LauncherPitch),
		SavedAt = entry.Time,
	}
	table.insert(updated, id)
end
table.sort(updated)
for id in merged do
	table.insert(ids, id)
end
table.sort(ids)
for _, id in updated do
	local record = merged[id]
	print(
		string.format(
			"%s Yaw=%d Roll=%d Pitch=%d Scale=%.3f %s",
			id,
			record.Yaw,
			record.Roll or 0,
			record.Pitch or 0,
			record.Scale,
			record.SavedAt
		)
	)
end
print(string.format("최근 보정값 %d개", #updated))
if not apply or #updated == 0 then
	return
end
local lines =
	{ "--!strict", "-- Studio 보정 저장값. lune run tools/equipment/collectCalibration --apply", "return {" }
for _, id in ids do
	local record = merged[id]
	table.insert(lines, string.format("\t%s = {", id))
	table.insert(lines, string.format("\t\tYaw = %d, -- 고정값(수동 보정)", record.Yaw))
	for _, axis in { "Roll", "Pitch" } do
		table.insert(lines, string.format("\t\t%s = %d, -- 고정값(수동 보정)", axis, record[axis] or 0))
	end
	if record.Scale ~= nil then
		table.insert(lines, string.format("\t\tScale = %.3f, -- 고정값(수동 보정)", record.Scale))
	end
	if record.SavedAt then
		table.insert(lines, string.format("\t\tSavedAt = %q,", record.SavedAt))
	end
	if record.Rig then
		table.insert(lines, "\t\tRig = { Groups = {")
		for _, group in record.Rig.Groups do
			table.insert(lines, "\t\t\t{")
			for _, field in { "Turret", "Barrel" } do
				local partIds = {}
				for _, part in group[field] do
					table.insert(partIds, string.format("%q", part))
				end
				table.insert(lines, "\t\t\t\t" .. field .. " = {" .. table.concat(partIds, ",") .. "},")
			end
			for _, field in { "YawPivot", "PitchPivot" } do
				table.insert(
					lines,
					string.format(
						"\t\t\t\t%s = {%.7f, %.7f, %.7f}, -- 고정값(수동 보정)",
						field,
						table.unpack(group[field])
					)
				)
			end
			table.insert(lines, "\t\t\t},")
		end
		table.insert(lines, "\t\t} },")
	end
	if record.Launcher then
		local partIds = {}
		for _, part in record.Launcher do
			table.insert(partIds, string.format("%q", part))
		end
		table.insert(lines, "\t\tLauncher = {" .. table.concat(partIds, ",") .. "},")
		table.insert(lines, string.format("\t\tLauncherPitch = %d, -- 고정값(수동 보정)", record.LauncherPitch))
	end
	if record.Grip then
		table.insert(
			lines,
			string.format("\t\tGrip = { %.5f, %.5f, %.5f }, -- 고정값(수동 보정)", table.unpack(record.Grip))
		)
	end
	if record.Seats then
		table.insert(lines, "\t\tSeats = {")
		local names = {}
		for name in record.Seats do
			table.insert(names, name)
		end
		table.sort(names)
		for _, name in names do
			local point = record.Seats[name]
			table.insert(
				lines,
				string.format(
					"\t\t\t%s = { %.3f, %.3f, %.3f }, -- 고정값(수동 보정)",
					name,
					point[1],
					point[2],
					point[3]
				)
			)
		end
		table.insert(lines, "\t\t},")
	end
	table.insert(lines, "\t},")
end
table.insert(lines, "}")
fs.writeFile("src/shared/Config/EquipmentCorrections.luau", table.concat(lines, "\n") .. "\n")
