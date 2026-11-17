--!nonstrict
-- [도구] 맵 계획 PNG 미리보기(3a단계 plan). 프로젝트 루트(ProjectKaiju)에서 실행한다:
--
--     lune run tools/map/preview                       Config.Map 기본값으로 docs/map/map-preview.png 를 만든다
--     lune run tools/map/preview -- --out 경로.png      출력 경로 지정
--     lune run tools/map/preview -- --seed 123          시드 바꿔서(Config 는 건드리지 않는다)
--     lune run tools/map/preview -- --fast              시험용 축소 설정(빠름, 불변식 검사는 생략)
--     lune run tools/map/preview -- --no-validate       불변식 검사를 건너뛰고 그림만 만든다(개발 중 확인용)
--     lune run tools/map/preview -- --no-relief         높이 표현(음영·등고선·해저 깊이) 없이 그린다
--
-- 하는 일: tests/support/MapKit + MapPlan.build(cfg, { Kit }) → tools/map/lib/Preview.render → Png.encode(serde.compress("zlib")) → 파일 쓰기.
-- 끝에 계획 해시와 통계 요약(건물·마을·나무·도로·기지 HP)을 출력한다. 게이트(scripts/check)에는 넣지 않는다(느릴 수 있음).
-- 미리보기 PNG 는 사용자가 스케치와 비교하는 용도다(범례: docs/map/README.md).

local fs = require("@lune/fs")
local process = require("@lune/process")
local serde = require("@lune/serde")

local Png = require("./lib/Png")
local Preview = require("./lib/Preview")
local MapPlan = require("../../src/shared/Logic/MapPlan")
local Kit = require("../../tests/support/MapKit")
local TestConfig = require("../../tests/support/MapTestConfig")

local DEFAULT_OUT = "docs/map/map-preview.png"

local function fatal(message: string)
	print("preview: " .. message)
	process.exit(2)
end

-- 인자 해석: --out 경로 / --seed 숫자 / --fast
local outPath = DEFAULT_OUT
local seed: number? = nil
local fast = false
local noRelief = false -- --no-relief: 높이 표현(음영·등고선·해저 깊이) 없이 옛 그림으로
local skipValidate = false -- --no-validate: 불변식 위반이 있어도 그림은 만든다(개발 중 확인용)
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
		elseif arg == "--seed" then
			seed = tonumber(args[i + 1])
			if seed == nil then
				fatal("--seed 뒤에 숫자가 필요하다")
			end
			i += 1
		elseif arg == "--fast" then
			fast = true
		elseif arg == "--no-validate" then
			skipValidate = true
		elseif arg == "--no-relief" then
			noRelief = true
		elseif arg ~= "--" then -- `lune run 도구 -- 인자` 형태의 구분자 "--" 는 건너뛴다
			fatal(
				"알 수 없는 인자: "
					.. tostring(arg)
					.. "  (사용법: lune run tools/map/preview -- [--out 경로] [--seed N] [--fast])"
			)
		end
		i += 1
	end
end

local cfg = if fast then TestConfig.fast() else TestConfig.default()
if seed ~= nil then
	cfg = TestConfig.withSeed(cfg, seed)
end

print(`맵 계획 생성 중... (시드 {cfg.Seed}{if fast then ", 축소 설정" else ""})`)
local startedAt = os.clock()
local plan = MapPlan.build(cfg, {
	Kit = Kit,
	Validate = not fast and not skipValidate, -- 축소 설정은 굵은 격자라 불변식(좁은 지류·도로 물 판정)이 어긋날 수 있어 검사하지 않는다
	Progress = function(phase)
		print("  - " .. phase)
	end,
})
local builtAt = os.clock()

local image = Preview.render(plan, cfg, { Relief = not noRelief, MapHeight = Kit.MapHeight })
local png = Png.encode(image.Width, image.Height, image.Pixels, function(raw)
	return serde.compress("zlib", raw)
end)
fs.writeFile(outPath, png)
local doneAt = os.clock()

local stats = plan.Stats
print(
	`계획 해시: {plan.Hash}  (생성 {string.format("%.1f", builtAt - startedAt)}초, 그림 {string.format(
		"%.1f",
		doneAt - builtAt
	)}초)`
)
print(
	`건물 {stats.Buildings.Total}채(예상 파트 {stats.Buildings.EstimatedParts}) / 마을 {stats.Towns.Count}곳·집 {stats.Towns.Houses}채 / 나무 {stats.Trees}그루`
)
print(
	`도로 선분 {stats.Roads.Segments}개·{string.format("%.0f", stats.Roads.LengthStuds)} studs / 다리 {stats.Roads.Bridges}개(최장 {string.format(
		"%.0f",
		stats.Roads.LongestBridge
	)}) / 숲 비율 {string.format("%.2f", stats.ForestAreaFraction)}`
)
local baseIds = {}
for id in stats.Bases.ByBase do
	table.insert(baseIds, id)
end
table.sort(baseIds)
local hpParts = {}
for _, id in baseIds do
	table.insert(hpParts, id .. "=" .. stats.Bases.ByBase[id])
end
print(`기지 {stats.Bases.Count}곳 HP 합계 {stats.Bases.TotalMaxHp} ({table.concat(hpParts, ", ")})`)
print(
	`스폰 점: 군 {stats.Spawn.Military} / 민간 {stats.Spawn.Civilian} / 괴수 {stats.Spawn.Monster} / 차량 {stats.Spawn.Vehicles}`
)
for _, warning in plan.Warnings do
	print("경고: " .. warning)
end
print(`저장: {outPath} ({image.Width}x{image.Height}, {#png} bytes)`)
