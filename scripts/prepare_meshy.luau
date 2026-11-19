--!nonstrict
local fs = require("@lune/fs")
local process = require("@lune/process")
local serde = require("@lune/serde")
local paths = require("../tools/fracture/lib/FractureCli")
local targets = require("../src/shared/Data/EquipmentMeshyTargets")
local settings = require("../src/shared/Config/EquipmentMeshyPreparation")
local kaiju = require("../src/shared/Data/KaijuDesign")
local kaijuSettings = require("../src/shared/Config/KaijuAbilities")
local kaijuTemplates = require("../src/shared/Config/KaijuTemplates")
local kaijuCutOverrides = require("../src/shared/Data/KaijuCutOverrides")
local mode = process.args[1]
assert(
	mode == nil or mode == "--kaiju" or mode == "--selftest",
	"사용법: lune run scripts/prepare_meshy [--kaiju|--selftest]"
)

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
		KaijuTemplates = (function()
			local merged = table.clone(kaijuTemplates)
			merged.CutOverrides = kaijuCutOverrides
			return merged
		end)(),
	})
)
local result = process.exec(blender, {
	"--background",
	"--factory-startup",
	"--python-exit-code",
	"1",
	"--python",
	if mode == "--kaiju"
		then "tools/equipment/prepare_kaiju.py"
		elseif mode == "--selftest" then "tools/equipment/prepare_meshy_selftest.py"
		else "tools/equipment/prepare_meshy.py",
})
print(result.stdout)
if not result.ok then
	error(result.stderr)
end

if mode == "--kaiju" then
	-- 절단 결과를 추적되는 데이터로 남긴다(assets_raw 는 저장소에 없어서 시험이 이 파일을 읽는다)
	local report = serde.decode("json", fs.readFile("assets_raw/meshy/kaiju/prepared/verification.json"))
	local ids = {}
	for id in report do
		table.insert(ids, id)
	end
	table.sort(ids)
	local lines = {
		"--!strict",
		"-- [Data: KaijuPieces] 괴수 외형별 Blender 절단 결과(D-384). `lune run scripts/prepare_meshy --kaiju` 가 만든다. 직접 고치지 않는다.",
		"-- Template = 몸 구조 템플릿, Cut = 템플릿 구역으로 잘랐는가(Other 는 false), Pieces = 조각 이름(정렬), MaxTriangles = 조각 중 가장 큰 삼각형 수, Review = 사람이 확인해야 하는 조각.",
		"return {",
	}
	local function quoted(list)
		local items = {}
		for _, item in list do
			table.insert(items, string.format("%q", item))
		end
		return "{ " .. table.concat(items, ", ") .. " }"
	end
	for _, id in ids do
		local row = report[id]
		local names, most = {}, 0
		for name, count in row.Triangles do
			table.insert(names, name)
			most = math.max(most, count)
		end
		table.sort(names)
		local review = table.clone(row.Review)
		table.sort(review)
		table.insert(
			lines,
			string.format(
				"\t%s = { Template = %q, Cut = %s, MaxTriangles = %d, Pieces = %s, Review = %s },",
				id,
				row.Template,
				tostring(row.Cut),
				most,
				quoted(names),
				quoted(review)
			)
		)
	end
	table.insert(lines, "}")
	table.insert(lines, "")
	fs.writeFile("src/shared/Data/KaijuPieces.luau", table.concat(lines, "\n"))
	print("src/shared/Data/KaijuPieces.luau 를 갱신했습니다")
end
