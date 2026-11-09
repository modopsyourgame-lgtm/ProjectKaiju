--!nonstrict
-- 단위 테스트 러너. 프로젝트 루트에서 실행한다:
--     lune run tests/run                 전체 실행
--     lune run tests/run util/rng        경로에 "util/rng" 가 들어간 스펙만 실행
--     lune run tests/run -- -v           모든 테스트 이름까지 출력(--verbose)
-- 실패가 하나라도 있으면 종료 코드 1.

local fs = require("@lune/fs")
local process = require("@lune/process")
local Framework = require("./framework")

local filter = nil
local verbose = false
for _, arg in process.args do
	if arg == "-v" or arg == "--verbose" then
		verbose = true
	else
		filter = arg
	end
end

local UNIT_DIR = "tests/unit"
if not fs.isDir(UNIT_DIR) then
	print(
		"tests/unit 폴더를 찾을 수 없다. 프로젝트 루트(ProjectKaiju)에서 실행하세요:  lune run tests/run"
	)
	process.exit(2)
end

-- tests/unit 아래의 *.spec.luau 를 재귀적으로 모은다("util/rng.spec" 형태, 확장자 .luau 제외).
local function collectSpecs(dir, prefix, out)
	for _, entry in fs.readDir(dir) do
		local path = dir .. "/" .. entry
		if fs.isDir(path) then
			collectSpecs(path, prefix .. entry .. "/", out)
		elseif string.sub(entry, -10) == ".spec.luau" then
			table.insert(out, prefix .. string.sub(entry, 1, -6))
		end
	end
end

local specs = {}
collectSpecs(UNIT_DIR, "", specs)
table.sort(specs)

local startedAt = os.clock()
local passed, failed, specCount = 0, 0, 0
local failures = {}

for _, rel in specs do
	if filter == nil or string.find(rel, filter, 1, true) ~= nil then
		specCount += 1
		local specName = UNIT_DIR .. "/" .. rel
		local loaded, specFn = pcall(function()
			return require("./unit/" .. rel)
		end)
		if not loaded or type(specFn) ~= "function" then
			failed += 1
			table.insert(failures, {
				name = specName .. " (스펙 로드)",
				message = loaded and "스펙 파일은 function(t) ... end 를 반환해야 한다" or tostring(specFn),
			})
		else
			local t, tests = Framework.newContext()
			local registered, registerErr = pcall(specFn, t)
			if not registered then
				failed += 1
				table.insert(failures, { name = specName .. " (테스트 등록)", message = tostring(registerErr) })
			else
				local specFailed = 0
				for _, test in tests do
					local ok, failure = Framework.runTest(test)
					if ok then
						passed += 1
						if verbose then
							print("  PASS  " .. specName .. " › " .. test.name)
						end
					else
						failed += 1
						specFailed += 1
						table.insert(failures, {
							name = specName .. " › " .. test.name,
							message = failure.message,
							trace = failure.trace,
						})
					end
				end
				if verbose or specFailed > 0 then
					print(string.format("  %s  %s (%d개)", specFailed == 0 and "ok  " or "FAIL", specName, #tests))
				end
			end
		end
	end
end

for _, failure in failures do
	print("")
	print("FAIL  " .. failure.name)
	print("      " .. string.gsub(failure.message, "\n", "\n      "))
	if verbose and failure.trace then
		print(failure.trace)
	end
end

print("")
print(
	string.format(
		"테스트 결과: 통과 %d, 실패 %d (스펙 %d개, %.2f초)",
		passed,
		failed,
		specCount,
		os.clock() - startedAt
	)
)

-- 실행된 스펙/테스트가 하나도 없으면 실패로 본다(경로 오류로 "아무것도 안 돌았는데 통과"가 되는 것을 막는다).
if specCount == 0 then
	print("실행된 스펙이 없다. 필터(" .. tostring(filter) .. ")나 tests/unit 폴더를 확인하세요.")
	process.exit(1)
end
if passed + failed == 0 then
	print("실행된 테스트가 하나도 없다.")
	process.exit(1)
end

if failed > 0 then
	process.exit(1)
end
