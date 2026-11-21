--!nonstrict
-- 속도 보고 도구(D-383). 프로젝트 루트에서 실행한다:
--   lune run tools/speed/report            종류별 비율·맵 가로지르는 시간 표와 실제 최고 속도가 비어 있는 기종 목록을 출력
--   lune run tools/speed/report --write    docs/SPEEDS.md 의 SPEED-REPORT 표시 사이를 현재 데이터로 바꿔 쓴다(문서가 데이터와 같아야 한다 — 시험이 비교한다)
-- 진짜 Config·장비 명부·Logic/Speed 로 계산한다(tests/support/SpeedReport). 손으로 적은 목록이 없다.
local fs = require("@lune/fs")
local process = require("@lune/process")
local framework = require("../../tests/framework")
local SpeedReport = require("../../tests/support/SpeedReport")

local DOC = "docs/SPEEDS.md"

local write = false
for _, argument in process.args do
	if argument == "--write" then
		write = true
	else
		print("사용: lune run tools/speed/report [--write]")
		process.exit(2)
	end
end

local report = SpeedReport.new(framework.newContext())

if write then
	local text = fs.readFile(DOC)
	local crlf = string.find(text, "\r\n", 1, true) ~= nil
	local normalized = string.gsub(text, "\r\n", "\n")
	local first, afterBegin = string.find(normalized, SpeedReport.Begin, 1, true)
	local last = string.find(normalized, SpeedReport.End, 1, true)
	if first == nil or last == nil or last < afterBegin then
		print(DOC .. " 에 " .. SpeedReport.Begin .. " / " .. SpeedReport.End .. " 표시가 없다")
		process.exit(1)
	end
	local result = string.sub(normalized, 1, afterBegin)
		.. "\n"
		.. report.Markdown()
		.. "\n"
		.. string.sub(normalized, last)
	if crlf then
		result = string.gsub(result, "\n", "\r\n")
	end
	fs.writeFile(DOC, result)
	print(DOC .. " 의 표를 갱신했다")
else
	print(report.Markdown())
end
