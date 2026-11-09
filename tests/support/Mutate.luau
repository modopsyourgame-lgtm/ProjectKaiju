--!nonstrict
-- 변이 시험 도우미(Lune): 순수 Logic 모듈의 "핵심 줄"을 일부러 망가뜨린 사본을 만들어 스펙이 그것을 잡는지 확인한다.
--   local Mutate = require("../../support/Mutate")
--   local Mutant = Mutate.load("src/shared/Logic/Coast.luau", "x > shoreX", "x < shoreX")   -- 바꿀 문자열은 소스에 정확히 한 번 있어야 한다
--   t.expect(mutantFails(Mutant)).toBe(true)                                                  -- 스펙 본문을 함수로 만들어 변이체에 적용
-- 규칙: 순수 모듈은 require 가 없어서 luau.load 한 줄로 불러진다. 원본 파일은 건드리지 않는다.
-- 바꿀 문자열이 없거나 둘 이상이면 오류(스펙이 소스 변경에 조용히 무뎌지는 것을 막는다).

local fs = require("@lune/fs")
local luau = require("@lune/luau")

local Mutate = {}

-- 소스 문자열에서 find(평문)를 정확히 한 번 replace 로 바꾼 새 소스
function Mutate.source(source, find, replace)
	local first, last = string.find(source, find, 1, true)
	if first == nil then
		error("Mutate: 바꿀 문자열을 소스에서 찾지 못했다: " .. find, 2)
	end
	if string.find(source, find, last + 1, true) ~= nil then
		error("Mutate: 바꿀 문자열이 소스에 둘 이상 있다(더 길게 지정): " .. find, 2)
	end
	return string.sub(source, 1, first - 1) .. replace .. string.sub(source, last + 1)
end

-- path(프로젝트 루트 기준 "src/shared/Logic/X.luau")의 변이 모듈을 불러온다(모듈이 반환한 값).
function Mutate.load(path, find, replace)
	local mutated = Mutate.source(fs.readFile(path), find, replace)
	local chunk = luau.load(mutated, { debugName = "@mutant:" .. path })
	return chunk()
end

-- 원본 모듈(변이 없음)도 같은 방식으로 불러서 "변이체와 원본이 다르게 동작한다"를 비교할 때 쓴다.
function Mutate.original(path)
	local chunk = luau.load(fs.readFile(path), { debugName = "@orig:" .. path })
	return chunk()
end

return Mutate
