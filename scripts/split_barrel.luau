--!nonstrict
-- 포탑과 포신이 한 메시로 붙은 부품을 자르고(Blender) Studio 에 올린 결과를 외형 모델에 등록한다(D-389). 절차: docs/BARREL_SPLIT.md
--   lune run scripts/split_barrel                    Blender 로 OBJ 를 잘라 assets_raw/meshy/reupload/ 에 GLB·보고를 만든다
--   lune run scripts/split_barrel --selftest         Blender 자체 시험(가짜 OBJ 로 자르기·방향·보고 확인)
--   lune run scripts/split_barrel --register <Studio.rbxl> [--dry-run]   Studio 에 올린 Turret·Barrel 메시로 외형 모델 파일을 바꾼다
local fs = require("@lune/fs")
local process = require("@lune/process")
local rb = require("@lune/roblox")
local serde = require("@lune/serde")
local paths = require("../tools/fracture/lib/FractureCli")
local SplitBarrel = require("../tools/equipment/lib/SplitBarrel")
local settings = require("../src/shared/Config/EquipmentMeshyPreparation")
local corrections = require("../src/shared/Config/EquipmentCorrections")
local autoYaw = require("../src/shared/Data/EquipmentAutoYaw")
local rigConfig = require("../src/shared/Config/EquipmentRig")

local mode = process.args[1]
assert(
	mode == nil
		or mode == "--selftest"
		or mode == "--register"
		or mode == "--launcher"
		or mode == "--selftest-launcher"
		or mode == "--register-launcher",
	"사용법: lune run scripts/split_barrel [--selftest | --register <Studio.rbxl> [--dry-run] | --launcher | --register-launcher <Studio.rbxl> [--dry-run]]"
)

local CFrame, Vector3 = rb.CFrame, rb.Vector3

-- 부품 좌표에서 본 '차량 앞' 방향. 게임 앞(-Z)을 방향 보정(Yaw·Pitch·Roll)과 부품 회전으로 되돌린다.
local function forwardOf(model, group, part)
	local correction = corrections[model]
	local yaw = if correction and correction.Yaw ~= nil then correction.Yaw else (autoYaw[model] or 0)
	local roll, pitch = correction and correction.Roll or 0, correction and correction.Pitch or 0
	local rotation = CFrame.Angles(0, math.rad(yaw), 0) * CFrame.Angles(math.rad(pitch), 0, math.rad(roll))
	local raw = rotation:Inverse():VectorToWorldSpace(Vector3.new(0, 0, -1))
	local source = rb.deserializeModel(fs.readFile("assets/equipment/" .. group .. "/" .. model .. ".rbxm"))[1]
	for _, item in source:GetDescendants() do
		if item:IsA("BasePart") and item:GetAttribute(rigConfig.PartAttribute) == part then
			local frame = item.CFrame
			local local_ = (frame - frame.Position):Inverse():VectorToWorldSpace(raw)
			return { local_.X, local_.Y, local_.Z }, { item.Size.X, item.Size.Y, item.Size.Z }
		end
	end
	error(model .. ": 부품 " .. part .. " 를 찾을 수 없음")
end

local function targets()
	local list = {}
	local names = {}
	for model in settings.BarrelSplit do
		table.insert(names, model)
	end
	table.sort(names)
	for _, model in names do
		local entry = settings.BarrelSplit[model]
		local forward, size = forwardOf(model, entry.Group, entry.Part)
		table.insert(list, { Model = model, Group = entry.Group, PartId = entry.Part, Forward = forward, Size = size })
	end
	return list
end

local function blender()
	local function listDir(path)
		return if fs.isDir(path) then fs.readDir(path) else {}
	end
	for _, path in paths.candidatePaths(process.env, process.os, listDir) do
		if fs.isFile(path) then
			return path
		end
	end
	error("Blender 설치 경로를 찾을 수 없습니다")
end

local function runBlender(script)
	local result =
		process.exec(blender(), { "--background", "--factory-startup", "--python-exit-code", "1", "--python", script })
	print(result.stdout)
	if not result.ok then
		error(result.stderr)
	end
end

-- 발사관 분리 등록(D-391 후속): 올린 Body·Launcher 메시로 통짜 외형 부품(p001)을 바꾼다.
if mode == "--register-launcher" then
	local file = process.args[2]
	local dryRun = process.args[3] == "--dry-run"
	assert(file and fs.isFile(file), "lune run scripts/split_barrel --register-launcher <Studio.rbxl> [--dry-run]")
	local report = serde.decode("json", fs.readFile("assets_raw/meshy/reupload/launcher_report.json"))
	local workspace = rb.deserializePlace(fs.readFile(file)):GetService("Workspace")
	local done = 0
	for model in settings.LauncherSplit do
		local found = workspace:FindFirstChild(model)
		if not found then
			print(model .. ": Studio 사본의 Workspace 에 '" .. model .. "' 모델이 없어 건너뜀")
			continue
		end
		local uploaded = {}
		for _, item in found:GetDescendants() do
			if item:IsA("MeshPart") and (item.Name == "Body" or item.Name == "Launcher") then
				uploaded[item.Name] = item
			end
		end
		local path = "assets/equipment/Launcher/" .. model .. ".rbxm"
		local root = rb.deserializeModel(fs.readFile(path))[1]
		local newId = SplitBarrel.applyScaled(root, "p001", uploaded, report[model], {
			PartAttribute = rigConfig.PartAttribute,
			SizeTolerance = settings.BarrelSplitSizeTolerance,
			Names = { "Body", "Launcher" },
			CopyMesh = function(dst, src)
				dst.MeshContent = src.MeshContent
			end,
		})
		if not dryRun then
			fs.writeFile(path, rb.serializeModel({ root }))
		end
		done += 1
		print(
			string.format(
				"%s: 차체 p001 · 발사관 %s 로 등록%s. F8 포탑 지정(발사관 모드)으로 Launcher_1 을 지정하세요.",
				model,
				newId,
				if dryRun then "(저장 안 함)" else ""
			)
		)
	end
	assert(done > 0, "등록할 모델이 없습니다")
	return
end

if mode == "--launcher" or mode == "--selftest-launcher" then
	local zones = {}
	for model, zone in settings.LauncherSplit do
		zones[model] = {
			H0 = zone.H0,
			Slope = zone.Slope,
			FMax = zone.FMax,
			MinFraction = settings.LauncherSplitLimits.MinFraction,
			MaxFraction = settings.LauncherSplitLimits.MaxFraction,
			MaxSeamFraction = settings.LauncherSplitLimits.MaxSeamFraction,
		}
	end
	fs.writeDir("build")
	fs.writeFile("build/split-launcher.json", serde.encode("json", { Zones = zones }))
	runBlender(
		if mode == "--launcher"
			then "tools/equipment/split_launcher.py"
			else "tools/equipment/split_launcher_selftest.py"
	)
	return
end

if mode == "--register" then
	local file = process.args[2]
	local dryRun = process.args[3] == "--dry-run"
	assert(file and fs.isFile(file), "lune run scripts/split_barrel --register <Studio.rbxl> [--dry-run]")
	local report = serde.decode("json", fs.readFile("assets_raw/meshy/reupload/split_report.json"))
	local workspace = rb.deserializePlace(fs.readFile(file)):GetService("Workspace")
	local done = 0
	for _, target in targets() do
		local key = target.Model .. "_" .. target.PartId
		local found = workspace:FindFirstChild(key)
		if not found then
			print(key .. ": Studio 사본의 Workspace 에 '" .. key .. "' 모델이 없어 건너뜀")
			continue
		end
		local uploaded = {}
		for _, item in found:GetDescendants() do
			if item:IsA("MeshPart") and (item.Name == "Turret" or item.Name == "Barrel") then
				uploaded[item.Name] = item
			end
		end
		local path = "assets/equipment/" .. target.Group .. "/" .. target.Model .. ".rbxm"
		local model = rb.deserializeModel(fs.readFile(path))[1]
		local newId = SplitBarrel.apply(model, target.PartId, uploaded, report[key], {
			PartAttribute = rigConfig.PartAttribute,
			StudioYaw = settings.StudioYaw,
			SizeTolerance = settings.BarrelSplitSizeTolerance,
			CopyMesh = function(dst, src)
				dst.MeshContent = src.MeshContent
			end,
		})
		if not dryRun then
			fs.writeFile(path, rb.serializeModel({ model }))
		end
		done += 1
		print(
			string.format(
				"%s: 포탑 %s · 새 포신 %s 로 등록%s. F8 포탑 지정으로 다시 지정하세요.",
				target.Model,
				target.PartId,
				newId,
				if dryRun then "(저장 안 함)" else ""
			)
		)
	end
	assert(done > 0, "등록할 모델이 없습니다")
	return
end

fs.writeDir("build")
fs.writeFile("build/split-barrel.json", serde.encode("json", { Targets = targets(), Settings = settings }))
runBlender(
	if mode == "--selftest" then "tools/equipment/split_barrel_selftest.py" else "tools/equipment/split_barrel.py"
)
