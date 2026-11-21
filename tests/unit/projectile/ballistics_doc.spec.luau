--!nonstrict
-- docs/BALLISTICS.md 의 자동 생성 표(D-397)가 데이터와 어긋나지 않는지 검사한다. 표는 tests/support/BallisticsData(진짜 Config·레지스트리·Logic/BallisticRules)가 만들고,
-- 어긋나면 `lune run tools/ballistics/printTable --write` 로 문서를 다시 쓴다(새 무기를 데이터에 한 줄 더하면 문서 표에 한 줄이 늘어난다).
local BallisticsData = require("../../support/BallisticsData")

return function(t)
	local expect = t.expect
	local data = BallisticsData.new(t)

	local function normalized(text)
		return (string.gsub(text, "\r\n", "\n"))
	end

	t.describe("docs/BALLISTICS.md", function()
		t.test(
			"자동 생성 표(BALLISTICS-TABLE 표시 사이)가 현재 데이터에서 만든 표와 같다",
			function()
				local text = normalized(t.readFile("docs/BALLISTICS.md"))
				local _, afterBegin = string.find(text, BallisticsData.Begin, 1, true)
				local last = string.find(text, BallisticsData.End, 1, true)
				expect(afterBegin ~= nil and last ~= nil and last > afterBegin).toBe(true)
				local body = string.sub(text, afterBegin + 1, last - 1)
				expect(body).toBe("\n" .. data.Markdown() .. "\n")
			end
		)

		t.test("표에 기본 무기 전부가 한 줄씩 있다(손으로 쓴 목록이 아니라 열거)", function()
			local text = normalized(t.readFile("docs/BALLISTICS.md"))
			for _, row in data.BaseRows() do
				expect(string.find(text, "| `" .. row.Id .. "` |", 1, true) ~= nil).toBe(true)
			end
		end)

		t.test(
			"문서가 규칙과 예외를 말한다(직선·포물선·규칙에 없음·보병 로켓 칸·수평 조사)",
			function()
				local text = normalized(t.readFile("docs/BALLISTICS.md"))
				for _, phrase in { "직선", "포물선", "규칙에 없음", "InfantryRocket", "수평으로만" } do
					expect(string.find(text, phrase, 1, true) ~= nil).toBe(true)
				end
			end
		)
	end)
end
