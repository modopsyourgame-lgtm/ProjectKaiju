--!nonstrict
-- 차량 외형 비율 검사(D-388): 모든 차량의 게임 안 최종 외형 비율(길이:폭:높이)을 원본 모델 비율과 비교한다.
-- 사용: lune run tools/vehicle/auditModels [출력.md]
-- 단계별로 본다: (1) 원본 GLB(assets_raw/meshy/<ID>.glb, 있는 20종만) → 최적화 GLB → 준비 GLB → (2) 게임 모델(assets/equipment/<그룹>/<외형>.rbxm) → (3) 게임 안 최종 크기(EquipmentData.Geometry).
-- 배율이 축마다 다르면(비균일) 외형이 찌그러진다. 비균일 정도 = 세 축 배율(최종/원본)의 최대 ÷ 최소.
local fs = require("@lune/fs")
local process = require("@lune/process")
local ServiceWorld = require("../../tests/support/ServiceWorld")
local ModelExtents = require("./lib/ModelExtents")
local glbExtents, modelExtents = ModelExtents.glbExtents, ModelExtents.modelExtents
local sortedRatios, worstDifference = ModelExtents.sortedRatios, ModelExtents.worstDifference

local world = ServiceWorld.new({ services = {}, vehicle = true, config = { EquipmentDimensions = function() end } })
local EquipmentData = world.load("Shared/EquipmentData")
local Config = world.load("Shared/Config")
local Equipment = world.load("Shared/Logic/Equipment")
local Roster = world.load("Shared/Data/EquipmentRoster")
local Dimensions = Config.EquipmentDimensions

local TURRET_GROUPS = { Tank = true, Artillery = true, Apc = true, Ship = true, Launcher = true }
local function hasTurret(id)
	return not table.find(Config.EquipmentRig.NoTurret, id)
end
local Rigs = world.load("Shared/Data/EquipmentRigs")
local TurretAudit = require("./lib/TurretAudit")
local MergedBarrel = require("./lib/MergedBarrel")

local function rigOf(modelId)
	local correction = Config.EquipmentCorrections[modelId]
	return if correction and correction.Rig
		then correction.Rig
		else Config.EquipmentRig.Measured[modelId] or Rigs[modelId]
end

local function turretAudit(group, modelId, yaw, roll, pitch)
	return TurretAudit.check(
		"assets/equipment/" .. group .. "/" .. modelId .. ".rbxm",
		rigOf(modelId),
		yaw,
		roll,
		pitch,
		{
			PartAttribute = Config.EquipmentRig.PartAttribute,
			MinElongation = Config.EquipmentRig.Barrel.MinElongation,
		}
	)
end

local rows = {}
local seenRows = {}
for _, entry in Roster do
	if entry.Group ~= "Rifle" and not seenRows[entry.Id] then
		seenRows[entry.Id] = true
		local id = entry.Id
		local modelId = EquipmentData.Appearances[id] or Config.Equipment.BaseAppearances[id]
		local geometry = EquipmentData.Geometry[id]
		local row = { Id = id, Group = entry.Group, Model = modelId, Name = entry.Name }
		if modelId and geometry then
			local source = modelExtents("assets/equipment/" .. entry.Group .. "/" .. modelId .. ".rbxm")
			local correction = Config.EquipmentCorrections[modelId]
			local yaw = if correction and correction.Yaw ~= nil
				then correction.Yaw
				else EquipmentData.VisualYaws[modelId]
			yaw = yaw or 0
			local roll, pitch = correction and correction.Roll or 0, correction and correction.Pitch or 0
			if source then
				local oriented = Equipment.orientedSize(source, yaw, roll, pitch)
				local final = geometry.Size
				local fit = { final[1] / oriented[1], final[2] / oriented[2], final[3] / oriented[3] }
				local low, high = math.min(fit[1], fit[2], fit[3]), math.max(fit[1], fit[2], fit[3])
				row.Source = oriented
				row.Final = final
				row.Fit = fit
				row.Uneven = high / low
				row.FitAxes = geometry.FitAxes == true
				row.SourceAspect = { 1, oriented[1] / oriented[3], oriented[2] / oriented[3] }
				row.FinalAspect = { 1, final[1] / final[3], final[2] / final[3] }
				row.Target = Equipment.vehicleSize(Dimensions, id, entry.Group == "Ship")
				-- 원본 GLB 단계 비교(비율만)
				for stage, folder in { Raw = "", Optimized = "optimized/", Prepared = "prepared/" } do
					local glb = glbExtents("assets_raw/meshy/" .. folder .. modelId .. ".glb")
					if glb then
						row[stage] = glb
						row[stage .. "Diff"] = worstDifference(sortedRatios(glb), sortedRatios(source))
					end
				end
				if TURRET_GROUPS[entry.Group] and hasTurret(entry.Id) then
					row.Turret = turretAudit(entry.Group, modelId, yaw, roll, pitch)
					if row.Turret.Status == "미지정" then
						local merged = Config.EquipmentRig.Barrel.Merged
						row.Merged = MergedBarrel.scan(
							"assets/equipment/" .. entry.Group .. "/" .. modelId .. ".rbxm",
							yaw,
							roll,
							pitch,
							{
								PartAttribute = Config.EquipmentRig.PartAttribute,
								MinRatio = merged.MinRatio,
								MaxRatio = merged.MaxRatio,
								MinHullFraction = merged.MinHullFraction,
								MinHeightFraction = merged.MinHeightFraction,
								HullVolumeFraction = merged.HullVolumeFraction,
							}
						)
					end
				end
			else
				row.Note = "게임 모델 파일 없음(플레이스홀더 외형)"
			end
		else
			row.Note = "외형·제원 없음"
		end
		table.insert(rows, row)
	end
end

local function pct(value)
	return string.format("%.0f%%", value * 100)
end

local lines = {
	"# 차량 외형 검사",
	"",
	"## 1. 외형 비율(찌그러짐)",
	"",
	"축 배율 = 게임 안 최종 크기 / 모델 원본 크기(보정 방향 반영). 세 축이 같으면 균일(찌그러짐 없음). 비균일 = 최대 ÷ 최소.",
	"제원 대비 = 게임 안 최종 크기 / 실제 제원 환산 크기(제원이 없는 축은 -). 원본 GLB↔게임 모델 = 원본 GLB(있는 20종)와 게임 모델의 비율 차이(가져오기 단계에서 모양이 변했는지).",
	"",
	"| ID | 종류 | 외형 | 원본 비율(길이:폭:높이) | 최종 비율 | 축 배율(폭·높이·길이) | 비균일 | 제원 대비(폭·높이·길이) | 원본 GLB↔게임 모델 | 찌그러진 단계 |",
	"| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |",
}
table.sort(rows, function(a, b)
	if (a.Uneven or 0) ~= (b.Uneven or 0) then
		return (a.Uneven or 0) > (b.Uneven or 0)
	end
	return a.Id < b.Id
end)
local uneven, worstUneven = 0, 1
for _, row in rows do
	if row.Uneven then
		local a, b = row.SourceAspect, row.FinalAspect
		local glb, importStage = "", false
		for _, stage in { "Raw", "Optimized", "Prepared" } do
			if row[stage .. "Diff"] then
				glb ..= stage .. " " .. pct(row[stage .. "Diff"]) .. " "
				if row[stage .. "Diff"] > 0.05 then
					importStage = true
				end
			end
		end
		local target = ""
		for axis = 1, 3 do
			local goal = row.Target and row.Target[axis]
			target ..= (if goal then string.format("%.2f", row.Final[axis] / goal) else "-") .. (if axis < 3
				then " · "
				else "")
		end
		local stage = if row.Uneven > 1.1
			then "실제 크기 맞춤"
			elseif importStage then "가져오기·준비"
			else "-"
		table.insert(
			lines,
			string.format(
				"| %s | %s | %s | 1 : %.2f : %.2f | 1 : %.2f : %.2f | %.2f · %.2f · %.2f | **%.2f** | %s | %s | %s |",
				row.Id,
				row.Group,
				row.Model,
				a[2],
				a[3],
				b[2],
				b[3],
				row.Fit[1],
				row.Fit[2],
				row.Fit[3],
				row.Uneven,
				target,
				glb ~= "" and glb or "-",
				stage
			)
		)
		if row.Uneven > 1.1 then
			uneven += 1
		end
		worstUneven = math.max(worstUneven, row.Uneven)
	else
		table.insert(
			lines,
			string.format(
				"| %s | %s | %s | - | - | - | - | - | %s | - |",
				row.Id,
				row.Group,
				row.Model or "-",
				row.Note or ""
			)
		)
	end
end
table.insert(lines, "")
table.insert(
	lines,
	string.format("비균일 1.10 초과: %d / %d대, 가장 큰 비균일 %.2f", uneven, #rows, worstUneven)
)
table.insert(lines, "")
table.insert(lines, "## 2. 포탑·포신 분리")
table.insert(lines, "")
table.insert(
	lines,
	'방향을 맞춘 뒤(앞 = -Z) 포신 부품들의 경계 상자로 잰다. 길쭉함 = 앞뒤 길이 ÷ 폭·높이 중 큰 값. 미지정 = F8 "포탑 지정"으로 아직 포탑·포신 부품을 고르지 않은 차량.'
)
table.insert(lines, "")
table.insert(
	lines,
	"| ID | 종류 | 외형 | 포탑 부품 | 포신 부품 | 겹침 | 포신 크기(폭·높이·길이) | 길쭉함 | 끝 방향 | 판정 |"
)
table.insert(lines, "| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |")
local turretCounts = {}
table.sort(rows, function(a, b)
	if a.Group ~= b.Group then
		return a.Group < b.Group
	end
	return a.Id < b.Id
end)
for _, row in rows do
	local result = row.Turret
	if result then
		turretCounts[result.Status] = (turretCounts[result.Status] or 0) + 1
		table.insert(
			lines,
			string.format(
				"| %s | %s | %s | %s | %s | %s | %s | %s | %s | %s |",
				row.Id,
				row.Group,
				row.Model,
				result.Turret and string.format("%d (모델에 %d)", result.Turret, result.TurretFound) or "-",
				result.Barrel and string.format("%d (모델에 %d)", result.Barrel, result.BarrelFound) or "-",
				result.Overlap or "-",
				result.Extent
						and string.format("%.1f · %.1f · %.1f", result.Extent[1], result.Extent[2], result.Extent[3])
					or "-",
				result.Elongation and string.format("%.1f", result.Elongation) or "-",
				result.TipForward == nil and "-" or (if result.TipForward then "앞" else "뒤"),
				result.Status
			)
		)
	end
end
table.insert(lines, "")
local summary = {}
for status, count in turretCounts do
	table.insert(summary, status .. " " .. count)
end
table.sort(summary)
table.insert(lines, "포탑 검사 집계: " .. table.concat(summary, " · "))
table.insert(lines, "")
table.insert(lines, "## 3. 포탑·포신이 한 메시로 붙은 의심 (포탑 지정이 없는 외형)")
table.insert(lines, "")
table.insert(
	lines,
	"메시 안쪽은 읽을 수 없어 부품 경계 상자로만 본다: 차체가 아닌 위쪽 부품이 앞으로 길게(길이 ÷ 굵기 Merged.MinRatio~MaxRatio) 튀어나오면 의심. 확정은 OBJ 로 내려받아 `lune run scripts/split_barrel` 로 자를 때 나온다. 포탑 지정이 있는 외형은 포신이 따로 있어(2절 '정상') 제외했다."
)
table.insert(lines, "")
table.insert(lines, "| 외형 | 쓰는 장비 | 의심 부품 | 자르기 등록 |")
table.insert(lines, "| --- | --- | --- | --- |")
local byModel, modelOrder = {}, {}
for _, row in rows do
	if row.Merged and #row.Merged.Suspects > 0 then
		if not byModel[row.Model] then
			byModel[row.Model] = { Users = {}, Merged = row.Merged }
			table.insert(modelOrder, row.Model)
		end
		table.insert(byModel[row.Model].Users, row.Id)
	end
end
table.sort(modelOrder)
for _, model in modelOrder do
	local item = byModel[model]
	table.sort(item.Users)
	local parts = {}
	for _, suspect in item.Merged.Suspects do
		table.insert(
			parts,
			string.format(
				"%s %s %.1f×%.1f×%.1f (길이/굵기 %.1f, 차체 길이의 %.0f%%)",
				tostring(suspect.PartId),
				suspect.Class,
				suspect.Extent[1],
				suspect.Extent[2],
				suspect.Extent[3],
				suspect.Ratio,
				suspect.HullFraction * 100
			)
		)
	end
	local registered = Config.EquipmentMeshyPreparation.BarrelSplit[model]
	table.insert(
		lines,
		string.format(
			"| %s | %s | %s | %s |",
			model,
			table.concat(item.Users, " "),
			table.concat(parts, "<br>"),
			if registered then "등록(" .. registered.Part .. ")" else "-"
		)
	)
end
table.insert(lines, "")
table.insert(lines, "### 참고: 포신이 따로 지정돼 있지만 포탑 부품 자체가 앞뒤로 긴 외형")
table.insert(lines, "")
table.insert(
	lines,
	"포탑 부품들의 경계 상자 길이/굵기가 Merged.TurretRatio 이상이다. 포신은 따로 있으므로(2절 '정상') 같은 문제는 아니지만, 포탑 안에 포신 밑동·덮개가 같이 들어 있을 수 있어 눈으로 볼 후보다. Meshy 7종은 Blender 로 메시 안쪽까지 확인했다(`MESHY_BARREL_DRY=1 lune run scripts/prepare_meshy`: 남은 포신 없음)."
)
table.insert(lines, "")
table.insert(lines, "| 외형 | 포탑 크기(폭·높이·길이) | 길이/굵기 |")
table.insert(lines, "| --- | --- | --- |")
local longTurrets, seenTurret = {}, {}
for _, row in rows do
	local result = row.Turret
	if result and result.TurretExtent and not seenTurret[row.Model] then
		seenTurret[row.Model] = true
		local extent = result.TurretExtent
		local ratio = extent[3] / math.max(extent[1], extent[2], 1e-9)
		if ratio >= Config.EquipmentRig.Barrel.Merged.TurretRatio then
			table.insert(longTurrets, { Model = row.Model, Extent = extent, Ratio = ratio })
		end
	end
end
table.sort(longTurrets, function(a, b)
	return a.Model < b.Model
end)
for _, item in longTurrets do
	table.insert(
		lines,
		string.format(
			"| %s | %.1f · %.1f · %.1f | %.2f |",
			item.Model,
			item.Extent[1],
			item.Extent[2],
			item.Extent[3],
			item.Ratio
		)
	)
end
table.insert(lines, "")
local text = table.concat(lines, "\n")
local out = process.args[1]
if out then
	fs.writeFile(out, text)
	print(out .. " 저장")
else
	print(text)
end
