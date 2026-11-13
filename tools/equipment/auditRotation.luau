--!nonstrict
local fs = require("@lune/fs")
local rb = require("@lune/roblox")
local serde = require("@lune/serde")
local process = require("@lune/process")
local Equipment = require("../../src/shared/Logic/Equipment")
local Rotation = require("../../src/shared/Logic/EquipmentRotation")
local Audit = require("../../src/shared/DevTools/CalibrationAudit")
local config = require("../../src/shared/Config/EquipmentRotationAudit")
local roster = require("../../src/shared/Data/EquipmentRoster")
local models = require("../../src/shared/Data/EquipmentModels")
local auto = require("../../src/shared/Data/EquipmentAutoYaw")
local corrections = require("../../src/shared/Config/EquipmentCorrections")
local grips = require("../../src/shared/Data/EquipmentGrips")
local write = table.find(process.args, "--write") ~= nil
local appearances = {}
for _, entry in roster do
	local model = Equipment.appearance(roster, entry, function(candidate)
		return models[candidate.Id] == true
	end)
	appearances[entry.Id] = model and model.Id
end
local queue = Equipment.calibrationQueue(roster, appearances, auto, corrections, grips)
local report, presets, lines = {}, {}, {}
local changed, inverted = 0, 0
for _, row in queue do
	local entry = row.Model
	local model = rb.deserializeModel(fs.readFile("assets/equipment/" .. entry.Group .. "/" .. entry.Id .. ".rbxm"))[1]
	local points, bottom = {}, {}
	for _, part in model:GetDescendants() do
		if not part:IsA("BasePart") or part.Transparency >= 1 then
			continue
		end
		for _, x in { -1, 1 } do
			for _, y in { -1, 1 } do
				for _, z in { -1, 1 } do
					local p = part.CFrame * (part.Size * rb.Vector3.new(x, y, z) / 2)
					table.insert(points, { p.X, p.Y, p.Z })
				end
			end
		end
		local name = part.Name:lower()
		for _, clue in config.BottomNames do
			if name:find(clue, 1, true) then
				local p = part.CFrame.Position
				table.insert(bottom, { p.X, p.Y, p.Z })
				break
			end
		end
	end
	local result = Audit.inspect(points, bottom, Rotation, config)
	result.Id, result.Name, result.Uses = entry.Id, entry.Name, row.Uses
	if result.Yaw ~= 0 or result.Roll ~= 0 then
		changed += 1
		if result.Roll ~= 0 then
			inverted += 1
		end
		local rotated = {}
		for _, p in points do
			table.insert(rotated, Rotation.point(p, result.Yaw, result.Roll, 0))
		end
		local residual = Rotation.horizontalAxis(rotated)
		assert(not residual or math.abs(residual) <= 1, "principal axis alignment failed: " .. entry.Id)
		result.Residual = residual
		table.insert(
			presets,
			string.format("\t%s = { Yaw = %d, Roll = %d, Pitch = 0 },", entry.Id, result.Yaw, result.Roll)
		)
	end
	local confidence = if result.Confidence >= config.HighConfidence
		then "높음"
		elseif result.Confidence >= config.MediumConfidence then "중간"
		else "낮음"
	local vertical = if result.Vertical == "Upright"
		then "하부 단서 아래쪽"
		elseif result.Vertical == "Inverted" then "하부 단서 위쪽 → 180°"
		else "하부 단서 부족/불일치"
	if entry.Id == "Eq_Artillery_11" then
		vertical = "기존 파일의 180° 복구 유지. Studio 추가 180° 비교 시 역전됨"
	end
	local action = if result.Yaw ~= 0 or result.Roll ~= 0
		then string.format("%d / %d / 0", result.Yaw, result.Roll)
		else "추가 회전 없음"
	table.insert(
		lines,
		string.format(
			"| %s · %s | %s | %.1f° / %.2f (%s) | %s | %s |",
			entry.Id,
			entry.Name,
			table.concat(row.Uses, ", "),
			result.Axis or 0,
			result.Confidence,
			confidence,
			vertical,
			action
		)
	)
	table.insert(report, result)
end
local text = table.concat({
	"## 세 축·미세 회전 자동 조사 (2026-11-14)",
	"",
	string.format(
		"현재 직접 보정 순회 %d개 고유 모델을 실제 파일의 파트 모서리로 조사했다. 수평 사전 정렬 %d개, 추가 뒤집힘 확정 %d개다.",
		#queue,
		changed - inverted,
		inverted
	),
	"사전값은 순회 미리보기에 적용하며 수동 저장값을 덮어쓰지 않는다. 전투 장비의 확정 보정은 기존처럼 CALIB 수집으로 반영한다. 수평 긴 축은 앞뒤 부호나 항공기의 기수와 같다는 보장이 없으므로 화살표 눈 확인 후 저장한다. 10° 이상 어긋나도 거의 원형인 분포는 자동 정렬하지 않는다.",
	"이름이 없는 단일 메시의 바퀴·선체 바닥은 파트 경계만으로 확정할 수 없다. 하부 단서 부족은 정상 판정이 아니다. G6는 이전 복구 파일과 추가 롤 180°를 Studio에서 비교했고, 현재 파일의 바퀴가 아래에 있으므로 추가 반전을 보류했다.",
	"",
	"| 모델 | 이 외형을 쓰는 장비 | 수평 오차 / 축 분리도(확신) | 위아래 조사 | 사전 회전 수평 / 롤 / 피치 |",
	"|---|---|---|---|---|",
	table.concat(lines, "\n"),
	"",
}, "\n")
fs.writeFile("build/rotation-audit.json", serde.encode("json", report, true))
fs.writeFile("build/rotation-audit.md", text)
if write then
	fs.writeFile(
		"src/shared/Config/EquipmentRotationPresets.luau",
		"--!strict\n-- 임시값: 자동 기하 정렬 제안. 순회 미리보기 전용이며 수동 보정 우선.\nreturn {\n"
			.. table.concat(presets, "\n")
			.. "\n}\n"
	)
	local path = "docs/EQUIPMENT_ROSTER.md"
	local docs = fs.readFile(path)
	local marker = "\n## 세 축·미세 회전 자동 조사"
	local start = docs:find(marker, 1, true)
	if start then
		docs = docs:sub(1, start - 1)
	end
	fs.writeFile(path, docs .. "\n\n" .. text)
end
print(string.format("Audit %d models; presets %d; inverted %d", #queue, changed, inverted))
