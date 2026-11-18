--!nonstrict
-- [도구] 맵 계획 생성 단계별 시간 측정(Lune). 프로젝트 루트(ProjectKaiju)에서 실행한다:
--
--     lune run tools/map/phasetimes
--
-- 게이트(scripts/check)에서 뺀 시간 기준을 여기서 확인한다(기기 부하에 흔들리므로 게이트는 시간을 보지 않는다).
-- 기준: 전체 <= Config.Map.Budget.MaxBuildSeconds, ① geo <= 3, ②b+③b height <= 3, ③ roads <= 4, ②+④+⑤ layout <= 8 (초, 임시값).
-- 기준을 넘으면 종료 코드 1. 조용한 PC 에서 돌릴 것.
local MapPlan = require("../../src/shared/Logic/MapPlan")
local Kit = require("../../tests/support/MapKit")
local TestConfig = require("../../tests/support/MapTestConfig")
local datetime = require("@lune/datetime")
local process = require("@lune/process")

local function now(): number
	return datetime.now().unixTimestampMillis / 1000
end

local cfg = TestConfig.default()
local marks = {}
local startedAt = now()
MapPlan.build(cfg, {
	Kit = Kit,
	Progress = function(phase)
		table.insert(marks, { Phase = phase, At = now() })
	end,
})
local finishedAt = now()
local at = {}
for _, mark in marks do
	table.insert(at, mark.At)
end
table.insert(at, finishedAt)

local groups = {
	{ "① geo", at[2] - at[1], 3 },
	{ "②b+③b height", (at[4] - at[3]) + (at[6] - at[5]), 3 },
	{ "③ roads", at[5] - at[4], 4 },
	{ "②+④+⑤ layout", (at[3] - at[2]) + (at[8] - at[6]), 8 },
	{ "전체", finishedAt - startedAt, cfg.Budget.MaxBuildSeconds },
}
local failed = false
for _, g in groups do
	local ok = g[2] <= g[3]
	failed = failed or not ok
	print(string.format("%-14s %6.2f s (기준 %g) %s", g[1], g[2], g[3], if ok then "OK" else "초과"))
end
if failed then
	process.exit(1)
end
