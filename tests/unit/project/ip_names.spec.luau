--!nonstrict
-- 사양의 "기존 영화·게임 괴수를 닮은 이름 금지" 규칙을 자동으로 지킨다.
-- src / tools / scripts / models / data 아래의 텍스트 파일에 금지 단어가 없어야 한다. (괴수 이름은 Bio_Land_T1 같은 임시 ID만)
-- 이 목록은 "대표적인 기존 작품 이름"이며, 새 이름이 떠오르면 여기에 추가한다.
return function(t)
	local FORBIDDEN = {
		"godzilla",
		"gojira",
		"mothra",
		"rodan",
		"ghidorah",
		"mechagodzilla",
		"gamera",
		"megalon",
		"anguirus",
		"biollante",
		"destoroyah",
		"kingkong",
		"king kong",
		"cloverfield",
		"jaeger",
		"evangelion",
		"pacific rim",
		"고질라",
		"고지라",
		"모스라",
		"킹콩",
		"가메라",
	}

	local TEXT_SUFFIXES = { ".luau", ".lua", ".json", ".py", ".md", ".toml" }

	local function isText(path)
		for _, suffix in TEXT_SUFFIXES do
			if string.sub(path, -#suffix) == suffix then
				return true
			end
		end
		return false
	end

	t.describe("기존 작품 이름 금지", function()
		t.test("금지 단어가 코드/데이터에 없다", function()
			local problems = {}
			for _, dir in { "src", "tools", "scripts", "models", "data" } do
				for _, path in t.listFiles(dir) do
					if isText(path) then
						local lowered = string.lower(t.readFile(path))
						for _, word in FORBIDDEN do
							if string.find(lowered, word, 1, true) then
								table.insert(problems, path .. ": '" .. word .. "'")
							end
						end
					end
				end
			end
			if #problems > 0 then
				error("금지된 이름 발견:\n  " .. table.concat(problems, "\n  "), 0)
			end
		end)
	end)
end
