--!nonstrict
-- [도구] 정적 성능 예산 보고서 생성(13-나). 프로젝트 루트(ProjectKaiju)에서 실행한다:
--
--     lune run tools/perf/budget                       docs/PERF_REPORT.md 를 만든다(이미 있으면 5절 붙여넣기 칸의 내용은 보존)
--     lune run tools/perf/budget -- --out 경로.md       출력 경로 지정
--     lune run tools/perf/budget -- --fast              시험용 축소 맵 설정(빠름, 맵 수치는 실제와 다르다)
--
-- 하는 일: tests/support/MapKit + MapPlan.build(tools/map/preview 와 같은 방식)로 계획을 만들고, src/shared/Config 의 모든 섹션·Names.Remote·Assets 에서 센 파트 수를
-- Logic/PerfBudget.estimate 에 넣어 Logic/PerfBudget.renderMarkdown 으로 문서를 쓴다. 수치는 바꾸지 않는다(보고·권고만). 게이트(scripts/check)에는 넣지 않는다(맵 계획 생성이 수 초).

local fs = require("@lune/fs")
local process = require("@lune/process")

local MapPlan = require("../../src/shared/Logic/MapPlan")
local BuildingManifest = require("../../src/shared/Logic/BuildingManifest")
local PerfBudget = require("../../src/shared/Logic/PerfBudget")
local VehicleRules = require("../../src/shared/Logic/VehicleRules")
local Names = require("../../src/shared/Names")
local BuildKinds = require("../../src/shared/Data/BuildKinds")
local AssetsVehicles = table.clone(require("../../src/shared/Assets/Vehicles"))
for id, spec in require("../../src/shared/Config/MilitaryVehiclePlaceholders") do
	AssetsVehicles[id] = spec
end
local AssetsBuild = require("../../src/shared/Assets/Build")
local Vehicles = require("../../src/shared/Data/Vehicles")
local EquipmentRoster = require("../../src/shared/Data/EquipmentRoster")
local Kit = require("../../tests/support/MapKit")
local TestConfig = require("../../tests/support/MapTestConfig")
local AssetParts = require("./lib/AssetParts")
local Preserve = require("./lib/Preserve")

local DEFAULT_OUT = "docs/PERF_REPORT.md"
local CONFIG_DIR = "src/shared/Config"

local function vehiclePartsByCategory(config)
	local maxima = {}
	local windows = config.Vehicle.Windows
	local mount = AssetParts.partsOf(AssetsBuild[config.Mod.WeaponMount.VisualAsset])
	for id, spec in AssetsVehicles do
		local info = Vehicles.Info[id]
		local category = VehicleRules.capacityCategory(info)
		local count = AssetParts.partsOf(spec)
		if windows[info.Faction] then
			count += #(windows.Placeholder[id] or {})
		end
		if info.Faction == "Civilian" then
			count += mount
		end
		maxima[category] = math.max(maxima[category] or 0, count)
	end
	for _, entry in EquipmentRoster do
		local info = Vehicles.Info[entry.Base]
		local hulls = config.EquipmentHulls
		local hull = hulls.Shapes[hulls.Sources[entry.Id] or entry.Id]
		if info then
			local count = AssetParts.partsOf(AssetsVehicles[entry.Base])
			if hull and windows[info.Faction] then
				count += #(hull.Windows or {})
			end
			local collision = config.EquipmentCollisionModels[hulls.Sources[entry.Id] or entry.Id]
			if collision then
				count += #collision.Boxes
			end
			local category = VehicleRules.capacityCategory(info)
			maxima[category] = math.max(maxima[category] or 0, count)
		end
	end
	return maxima
end

local function fatal(message: string)
	print("budget: " .. message)
	process.exit(2)
end

local outPath = DEFAULT_OUT
local fast = false
do
	local args = process.args
	local i = 1
	while i <= #args do
		local arg = args[i]
		if arg == "--out" then
			outPath = args[i + 1]
			if outPath == nil then
				fatal("--out 뒤에 경로가 필요하다")
			end
			i += 1
		elseif arg == "--fast" then
			fast = true
		elseif arg ~= "--" then
			fatal(`알 수 없는 인자: {arg}  (사용법: lune run tools/perf/budget -- [--out 경로] [--fast])`)
		end
		i += 1
	end
end

-- Config 섹션 모음(init.luau 는 Roblox 전용이라 섹션 파일을 직접 읽는다)
local config = {}
for _, entry in fs.readDir(CONFIG_DIR) do
	if entry ~= "init.luau" and string.sub(entry, -5) == ".luau" then
		local name = string.sub(entry, 1, -6)
		config[name] = require("../../" .. CONFIG_DIR .. "/" .. name)
	end
end

local mapConfig = if fast then TestConfig.fast() else TestConfig.default()
if fast then
	config.Map = mapConfig
end

print(`맵 계획 생성 중...{if fast then " (축소 설정)" else ""}`)
local startedAt = os.clock()
local plan = MapPlan.build(mapConfig, { Kit = Kit, Validate = false })
print(`  계획 완료 ({string.format("%.1f", os.clock() - startedAt)}초, 건물 {plan.Stats.Buildings.Total}채)`)

local remotes = {}
for _, name in Names.Remote do
	table.insert(remotes, name)
end

local estimate = PerfBudget.estimate({
	Plan = plan,
	Config = config,
	Manifest = BuildingManifest,
	Remotes = remotes,
	PartFacts = {
		VehiclePartsByCategory = vehiclePartsByCategory(config),
		BuildKindParts = AssetParts.byBuildKind(BuildKinds.Info, AssetsBuild),
	},
})

local newText = PerfBudget.renderMarkdown(estimate)
local oldText = nil
if fs.isFile(outPath) then
	oldText = fs.readFile(outPath)
end
fs.writeFile(outPath, Preserve.merge(oldText, newText, PerfBudget.PASTE_BEGIN, PerfBudget.PASTE_END))

print(`저장: {outPath}`)
for _, bottleneck in estimate.Bottlenecks do
	print(`  {bottleneck.Rank}. {bottleneck.Title} 점수 {string.format("%.2f", bottleneck.Score)}`)
end
