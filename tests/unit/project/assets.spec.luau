--!nonstrict
-- src/shared/Assets/*.luau 섹션 전체를 검사한다: 모든 에셋이 명세 규칙을 지키고, ID 가 섹션끼리 겹치지 않는다.
return function(t)
	local AssetSpec = t.load("shared/Logic/AssetSpec")

	local function sectionFiles()
		local files = {}
		for _, path in t.listFiles("src/shared/Assets", ".luau") do
			if string.match(path, "/init%.luau$") == nil then
				table.insert(files, path)
			end
		end
		return files
	end

	t.describe("Assets 섹션", function()
		t.test("모든 에셋 명세가 유효하고 ID 가 유일하다", function()
			local seen = {}
			for _, path in sectionFiles() do
				local moduleName = string.match(path, "src/(.+)%.luau$")
				local section = t.load(string.sub(moduleName, 1))
				t.expect(type(section)).toBe("table")
				for id, spec in section do
					local ok, reason = AssetSpec.validate(id, spec)
					if not ok then
						error(path .. ": " .. tostring(reason), 0)
					end
					if seen[id] then
						error("에셋 ID 중복: " .. id .. " (" .. seen[id] .. " 와 " .. path .. ")", 0)
					end
					seen[id] = path
				end
			end
		end)
	end)
end
