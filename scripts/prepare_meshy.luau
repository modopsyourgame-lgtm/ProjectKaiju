--!nonstrict
local fs = require("@lune/fs")
local process = require("@lune/process")
local serde = require("@lune/serde")
local paths = require("../tools/fracture/lib/FractureCli")
local targets = require("../src/shared/Data/EquipmentMeshyTargets")
local settings = require("../src/shared/Config/EquipmentMeshyPreparation")
local kaiju = require("../src/shared/Data/KaijuDesign")
local kaijuSettings = require("../src/shared/Config/KaijuAbilities")
local mode = process.args[1]
assert(mode == nil or mode == "--kaiju", "사용법: lune run scripts/prepare_meshy [--kaiju]")

local function listDir(path)
	return if fs.isDir(path) then fs.readDir(path) else {}
end

local blender
for _, path in paths.candidatePaths(process.env, process.os, listDir) do
	if fs.isFile(path) then
		blender = path
		break
	end
end
assert(blender, "Blender 설치 경로를 찾을 수 없습니다")
fs.writeDir("build")
fs.writeFile(
	"build/meshy-preparation.json",
	serde.encode("json", {
		Targets = targets,
		Settings = settings,
		Kaiju = kaiju,
		KaijuSettings = kaijuSettings.Segmentation,
	})
)
local result = process.exec(blender, {
	"--background",
	"--factory-startup",
	"--python-exit-code",
	"1",
	"--python",
	if mode == "--kaiju" then "tools/equipment/prepare_kaiju.py" else "tools/equipment/prepare_meshy.py",
})
print(result.stdout)
if not result.ok then
	error(result.stderr)
end
