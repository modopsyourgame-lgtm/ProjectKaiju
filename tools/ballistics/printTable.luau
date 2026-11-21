--!nonstrict
-- 탄도 표 출력 도구(D-397). 게임의 모든 발사체(차량 무기·휴대 총기·방공포탄)의 탄도 규칙(직선/포물선/규칙에 없음)을 게임과 같은 순수 규칙(Logic/BallisticRules)과 같은 데이터에서 열거해 마크다운 표로 출력한다.
-- 사용:  lune run tools/ballistics/printTable              기본 무기 표(docs/BALLISTICS.md 가 싣는 것)를 출력
--        lune run tools/ballistics/printTable --all        장비 확장 무기 ID(`<기본 ID>_<그룹>_<단계>`)까지 한 줄씩(ID · 군 · 규칙 · 실제 중력)
--        lune run tools/ballistics/printTable --write      docs/BALLISTICS.md 의 BALLISTICS-TABLE 표시 사이를 현재 데이터로 바꿔 쓴다(문서가 데이터와 어긋났을 때)
-- 출력은 시험(tests/unit/projectile/ballistics_*)이 쓰는 환경(tests/support/BallisticsData: 진짜 Config·레지스트리·규칙 함수)에서 만든다. 손으로 쓴 값이 없다.
local fs = require("@lune/fs")
local process = require("@lune/process")
local framework = require("../../tests/framework")
local BallisticsData = require("../../tests/support/BallisticsData")

local t = framework.newContext()
local data = BallisticsData.new(t)

local DOC = "docs/BALLISTICS.md"

local all, write = false, false
for _, argument in process.args do
	if argument == "--all" then
		all = true
	elseif argument == "--write" then
		write = true
	else
		print("사용: lune run tools/ballistics/printTable [--all | --write]")
		process.exit(2)
	end
end

if write then
	local text = fs.readFile(DOC)
	local crlf = string.find(text, "\r\n", 1, true) ~= nil
	local normalized = string.gsub(text, "\r\n", "\n")
	local first, afterBegin = string.find(normalized, BallisticsData.Begin, 1, true)
	local last = string.find(normalized, BallisticsData.End, 1, true)
	if first == nil or last == nil or last < afterBegin then
		print(DOC .. " 에 " .. BallisticsData.Begin .. " / " .. BallisticsData.End .. " 표시가 없다")
		process.exit(1)
	end
	local result = string.sub(normalized, 1, afterBegin)
		.. "\n"
		.. data.Markdown()
		.. "\n"
		.. string.sub(normalized, last)
	if crlf then
		result = string.gsub(result, "\n", "\r\n")
	end
	fs.writeFile(DOC, result)
	print(DOC .. " 의 표를 갱신했다")
elseif all then
	local rows = data.AllRows()
	for _, row in rows do
		print(
			string.format(
				"%-42s 군 %-12s 규칙 %-9s 중력 %g (설정 %g)",
				row.Id,
				tostring(row.Family),
				tostring(row.Rule),
				row.Effective,
				row.Gravity
			)
		)
	end
	print("발사체 " .. #rows .. "개")
else
	print(data.Markdown())
end
