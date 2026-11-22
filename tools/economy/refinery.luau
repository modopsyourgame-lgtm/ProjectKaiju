--!nonstrict
-- 정제소 경제 보고 도구(D-403). 프로젝트 루트에서 실행한다:
--   lune run tools/economy/refinery            건설비·해금비·소환비를 민간인 수입과 비교한 표를 출력
--   lune run tools/economy/refinery --write    docs/ECONOMY.md 의 REFINERY-ECONOMY 표시 사이를 현재 데이터로 바꿔 쓴다(문서가 데이터와 같아야 한다 — 시험이 비교한다)
-- 진짜 Config·장비 명부·Logic/Refinery 로 계산한다(tests/support/RefineryEconomy). 손으로 적은 가격표가 없다.
local fs = require("@lune/fs")
local process = require("@lune/process")
local framework = require("../../tests/framework")
local RefineryEconomy = require("../../tests/support/RefineryEconomy")

local DOC = "docs/ECONOMY.md"

local write = false
for _, argument in process.args do
	if argument == "--write" then
		write = true
	else
		print("사용: lune run tools/economy/refinery [--write]")
		process.exit(2)
	end
end

local report = RefineryEconomy.new(framework.newContext())

if write then
	local text = fs.readFile(DOC)
	local crlf = string.find(text, "\r\n", 1, true) ~= nil
	local normalized = string.gsub(text, "\r\n", "\n")
	local first, afterBegin = string.find(normalized, RefineryEconomy.Begin, 1, true)
	local last = string.find(normalized, RefineryEconomy.End, 1, true)
	if first == nil or last == nil or last < afterBegin then
		print(DOC .. " 에 " .. RefineryEconomy.Begin .. " / " .. RefineryEconomy.End .. " 표시가 없다")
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
