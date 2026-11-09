--!nonstrict
-- 최소 단위 테스트 프레임워크 (Lune 전용).
--
-- 스펙 파일(tests/unit/**/이름.spec.luau)은 함수 하나를 반환한다:
--
--     return function(t)
--         local Rng = t.load("shared/Util/Rng")      -- src/ 아래 모듈을 불러온다(순수 모듈만 가능)
--         t.describe("Rng", function()
--             t.test("같은 시드는 같은 결과", function()
--                 t.expect(Rng.new(1):float()).toBe(Rng.new(1):float())
--             end)
--         end)
--     end
--
-- 사용 가능한 것:  t.describe / t.test(=t.it) / t.beforeEach / t.afterEach / t.expect / t.load
-- expect 매처:  toBe toEqual toBeNear toBeTruthy toBeFalsy toBeNil toBeType toBeGreaterThan toBeLessThan
--               toBeGreaterThanOrEqual toBeLessThanOrEqual toContain toHaveLength toThrow
-- 부정은 expect(x).never.toBe(y) 처럼 never 를 붙인다.

local fs = require("@lune/fs")

local Framework = {}

-- dir 아래의 모든 파일 경로(프로젝트 루트 기준, / 구분)를 재귀적으로 모은다. suffix 가 있으면 그 확장자만.
local function listFiles(dir, suffix, out)
	out = out or {}
	if not fs.isDir(dir) then
		return out
	end
	local entries = fs.readDir(dir)
	table.sort(entries)
	for _, entry in entries do
		local path = dir .. "/" .. entry
		if fs.isDir(path) then
			listFiles(path, suffix, out)
		elseif suffix == nil or string.sub(entry, -#suffix) == suffix then
			table.insert(out, path)
		end
	end
	return out
end

local function pretty(value, depth)
	depth = depth or 0
	local kind = type(value)
	if kind == "string" then
		return string.format("%q", value)
	elseif kind == "table" then
		if depth >= 3 then
			return "{…}"
		end
		local keys = {}
		for k in value do
			table.insert(keys, k)
		end
		table.sort(keys, function(a, b)
			return tostring(a) < tostring(b)
		end)
		local parts = {}
		for _, k in keys do
			local rendered = pretty(value[k], depth + 1)
			if type(k) == "number" then
				table.insert(parts, rendered)
			else
				table.insert(parts, tostring(k) .. " = " .. rendered)
			end
		end
		return "{" .. table.concat(parts, ", ") .. "}"
	end
	return tostring(value)
end

local function deepEqual(a, b)
	if a == b then
		return true
	end
	if type(a) ~= "table" or type(b) ~= "table" then
		return false
	end
	for k, v in a do
		if not deepEqual(v, b[k]) then
			return false
		end
	end
	for k in b do
		if a[k] == nil then
			return false
		end
	end
	return true
end

-- 실패 메시지를 던진다. 반드시 매처 함수에서 직접 호출해야 한다(레벨 3 = 스펙 파일의 expect 호출 줄).
local function fail(message)
	error(message, 3)
end

local function makeMatchers(actual, negate)
	local m = {}

	function m.toBe(expected)
		if rawequal(actual, expected) == negate then
			fail(
				negate and ("값이 " .. pretty(expected) .. " 이면 안 된다")
					or ("기대값 " .. pretty(expected) .. ", 실제값 " .. pretty(actual))
			)
		end
	end

	function m.toEqual(expected)
		if deepEqual(actual, expected) == negate then
			fail(
				negate and ("값이 " .. pretty(expected) .. " 와 같으면 안 된다")
					or ("기대값 " .. pretty(expected) .. ", 실제값 " .. pretty(actual))
			)
		end
	end

	function m.toBeNear(expected, epsilon)
		local eps = epsilon or 1e-6
		local pass = type(actual) == "number" and math.abs(actual - expected) <= eps
		if pass == negate then
			fail(
				negate and (pretty(actual) .. " 가 " .. pretty(expected) .. " 근처면 안 된다")
					or ("기대값 " .. pretty(expected) .. " ± " .. tostring(eps) .. ", 실제값 " .. pretty(actual))
			)
		end
	end

	function m.toBeTruthy()
		if (not not actual) == negate then
			fail("참(truthy)이어야 하는데 " .. pretty(actual))
		end
	end

	function m.toBeFalsy()
		if (not actual) == negate then
			fail("거짓(falsy)이어야 하는데 " .. pretty(actual))
		end
	end

	function m.toBeNil()
		if (actual == nil) == negate then
			fail("nil 이어야 하는데 " .. pretty(actual))
		end
	end

	function m.toBeType(typeName)
		if (type(actual) == typeName) == negate then
			fail("타입 " .. typeName .. " 이어야 하는데 " .. type(actual) .. " (" .. pretty(actual) .. ")")
		end
	end

	function m.toBeGreaterThan(n)
		if (type(actual) == "number" and actual > n) == negate then
			fail(pretty(actual) .. " > " .. pretty(n) .. " 이어야 한다")
		end
	end

	function m.toBeLessThan(n)
		if (type(actual) == "number" and actual < n) == negate then
			fail(pretty(actual) .. " < " .. pretty(n) .. " 이어야 한다")
		end
	end

	function m.toBeGreaterThanOrEqual(n)
		if (type(actual) == "number" and actual >= n) == negate then
			fail(pretty(actual) .. " >= " .. pretty(n) .. " 이어야 한다")
		end
	end

	function m.toBeLessThanOrEqual(n)
		if (type(actual) == "number" and actual <= n) == negate then
			fail(pretty(actual) .. " <= " .. pretty(n) .. " 이어야 한다")
		end
	end

	function m.toContain(item)
		local pass = false
		if type(actual) == "string" then
			pass = type(item) == "string" and string.find(actual, item, 1, true) ~= nil
		elseif type(actual) == "table" then
			pass = table.find(actual, item) ~= nil
		end
		if pass == negate then
			fail(
				pretty(actual)
					.. " 안에 "
					.. pretty(item)
					.. (negate and " 가 있으면 안 된다" or " 가 있어야 한다")
			)
		end
	end

	function m.toHaveLength(n)
		local length = (type(actual) == "table" or type(actual) == "string") and #actual or nil
		if (length == n) == negate then
			fail("길이 " .. tostring(n) .. " 이어야 하는데 " .. tostring(length))
		end
	end

	function m.toThrow(substring)
		local ok, err = pcall(actual)
		local pass = (not ok) and (substring == nil or string.find(tostring(err), substring, 1, true) ~= nil)
		if pass == negate then
			if negate then
				fail("오류가 나면 안 되는데 발생: " .. tostring(err))
			elseif ok then
				fail("오류가 발생해야 하는데 정상 종료")
			else
				fail("오류 메시지에 " .. pretty(substring) .. " 가 있어야 하는데: " .. tostring(err))
			end
		end
	end

	return m
end

function Framework.expect(actual)
	local m = makeMatchers(actual, false)
	m.never = makeMatchers(actual, true)
	return m
end

-- 스펙 하나를 위한 컨텍스트 t 와, 등록된 테스트 목록을 만든다.
function Framework.newContext()
	local tests = {}
	local describeStack = {}
	local hooksStack = { { before = {}, after = {} } }

	local t = {}

	function t.describe(name, fn)
		table.insert(describeStack, name)
		table.insert(hooksStack, { before = {}, after = {} })
		fn()
		table.remove(hooksStack)
		table.remove(describeStack)
	end

	function t.beforeEach(fn)
		table.insert(hooksStack[#hooksStack].before, fn)
	end

	function t.afterEach(fn)
		table.insert(hooksStack[#hooksStack].after, fn)
	end

	function t.test(name, fn)
		local before, after = {}, {}
		for _, level in hooksStack do
			for _, hook in level.before do
				table.insert(before, hook)
			end
		end
		for i = #hooksStack, 1, -1 do
			for _, hook in hooksStack[i].after do
				table.insert(after, hook)
			end
		end
		local prefix = #describeStack > 0 and (table.concat(describeStack, " › ") .. " › ") or ""
		table.insert(tests, { name = prefix .. name, fn = fn, before = before, after = after })
	end

	t.it = t.test
	t.expect = Framework.expect

	-- src/ 아래 모듈을 불러온다. 예) t.load("shared/Util/Rng")  (순수 모듈·Config 섹션·Data 만 가능)
	function t.load(path)
		return require("../src/" .. path)
	end

	-- 프로젝트 루트 기준 파일 도우미(정적 검사 테스트용). 예) t.listFiles("src/shared/Config", ".luau")
	t.listFiles = listFiles

	function t.readFile(path)
		return fs.readFile(path)
	end

	return t, tests
end

-- 등록된 테스트 하나를 실행한다. 성공하면 true, 실패하면 false 와 메시지(+스택).
function Framework.runTest(test)
	local function handler(err)
		return { message = tostring(err), trace = debug.traceback("", 2) }
	end

	local failure = nil
	for _, hook in test.before do
		local ok, err = xpcall(hook, handler)
		if not ok then
			failure = failure or err
			break
		end
	end
	if failure == nil then
		local ok, err = xpcall(test.fn, handler)
		if not ok then
			failure = err
		end
	end
	for _, hook in test.after do
		local ok, err = xpcall(hook, handler)
		if not ok then
			failure = failure or err
		end
	end

	if failure == nil then
		return true, nil
	end
	return false, failure
end

return Framework
