--!nonstrict
-- src/shared/Config/*.luau 섹션 전체를 검사한다.
--  1) 각 섹션을 Lune 에서 로드할 수 있다(= 순수 데이터다)
--  2) 수치를 대입하는 모든 줄에 "임시값"(조정 대상) 또는 "고정값"(사양으로 정해진 상수) 표시가 있다.
--     표시는 같은 줄 주석이거나, 같은 덩어리(빈 줄 없이 이어진 줄들) 위쪽 주석 줄에 있으면 된다.
return function(t)
	local function sectionFiles()
		local files = {}
		for _, path in t.listFiles("src/shared/Config", ".luau") do
			if string.match(path, "/init%.luau$") == nil then
				table.insert(files, path)
			end
		end
		return files
	end

	local function hasMarker(text)
		return string.find(text, "임시값", 1, true) ~= nil or string.find(text, "고정값", 1, true) ~= nil
	end

	-- 수치 리터럴을 대입하는 코드 줄인가
	local function assignsNumber(code)
		return string.find(code, "=%s*%-?%d") ~= nil or string.find(code, "=%s*{[%s%-%d%.,]+}") ~= nil
	end

	t.describe("Config 섹션", function()
		t.test("섹션 파일이 하나 이상 있다", function()
			t.expect(#sectionFiles()).toBeGreaterThan(0)
		end)

		t.test("모든 섹션이 테이블을 반환한다(순수 데이터)", function()
			for _, path in sectionFiles() do
				local moduleName = string.match(path, "src/(.+)%.luau$")
				local section = t.load(moduleName)
				if type(section) ~= "table" then
					error(path .. ": 섹션은 테이블을 반환해야 한다", 0)
				end
			end
		end)

		t.test("모든 수치 줄에 임시값/고정값 표시가 있다", function()
			local problems = {}
			for _, path in sectionFiles() do
				local blockMarked = false
				local lineNo = 0
				for line in string.gmatch(t.readFile(path) .. "\n", "(.-)\r?\n") do
					lineNo += 1
					local trimmed = string.match(line, "^%s*(.-)%s*$")
					if trimmed == "" then
						blockMarked = false
					elseif string.sub(trimmed, 1, 2) == "--" then
						if hasMarker(trimmed) then
							blockMarked = true
						end
					else
						local code = string.gsub(trimmed, "%s*%-%-.*$", "")
						if assignsNumber(code) and not (blockMarked or hasMarker(trimmed)) then
							table.insert(problems, string.format("%s:%d  %s", path, lineNo, trimmed))
						end
					end
				end
			end
			if #problems > 0 then
				error("'임시값' 주석이 없는 수치:\n  " .. table.concat(problems, "\n  "), 0)
			end
		end)
	end)
end
