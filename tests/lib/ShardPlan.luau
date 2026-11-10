--!nonstrict
-- [테스트 러너 라이브러리 · 순수] 병렬 테스트 러너(tests/run)의 순수 부분. 파일·프로세스·@lune 모듈에 접근하지 않고
-- 문자열·테이블만 다룬다(그래서 Lune 없이도 시험할 수 있다: tests/unit/tools/testrunner.spec.luau).
--
-- 하는 일
--   1) workerCount  — 코어 수(환경변수 문자열)와 요청값으로 동시에 돌릴 자식 프로세스 수를 정한다.
--   2) order        — 스펙 목록을 "알려진 느린 스펙 먼저, 나머지는 이름순" 으로 결정적으로 정렬한다(꼬리 시간 단축).
--   3) reportLine / findReportLine — 자식이 출력하는 기계용 결과 한 줄(마커 + JSON)을 만들고 stdout 에서 찾는다.
--   4) interpretChild — 자식 한 개의 실행 결과(종료 코드·stdout·stderr·타임아웃)를 스펙 결과로 바꾼다.
--      자식이 크래시·타임아웃·보고 누락이면 "실패"로 기록하고 이유를 남긴다(조용히 건너뛰지 않는다).
--   5) merge        — 스펙 결과들을 합산하고, 수집한 스펙과 보고된 스펙이 어긋나면 오류로 알린다.
-- JSON 인코딩/디코딩은 @lune/serde 가 필요하므로 이 모듈이 하지 않고 호출자가 함수로 넘긴다.

local ShardPlan = {}

-- 자식이 stdout 에 출력하는 결과 줄의 머리표. 스펙이 print 한 다른 줄과 구별한다.
ShardPlan.MARKER = "@@KAIJU-TEST-REPORT@@ "

-- 동시에 돌리는 자식 수의 기본 상한과, 코어 수를 알 수 없을 때의 값.
ShardPlan.DEFAULT_MAX_WORKERS = 12
ShardPlan.FALLBACK_CORES = 4

-- 환경변수 문자열(예: NUMBER_OF_PROCESSORS = "16") → 코어 수. 못 읽으면 nil.
function ShardPlan.parseCores(text: any): number?
	if type(text) == "number" then
		if text >= 1 and text == math.floor(text) then
			return text
		end
		return nil
	end
	if type(text) ~= "string" then
		return nil
	end
	local digits = string.match(text, "^%s*(%d+)%s*$")
	if digits == nil then
		return nil
	end
	local count = tonumber(digits)
	if count == nil or count < 1 then
		return nil
	end
	return count
end

-- 동시 실행 수. requested 가 있으면 그 값(1 이상 정수로 내림), 없으면 min(코어 수, 12)(코어 수를 모르면 4).
-- 어느 쪽이든 스펙 수보다 많을 필요는 없다(specCount 가 주어지면 그 값으로 자른다). 결과는 항상 1 이상.
function ShardPlan.workerCount(requested: number?, cores: number?, specCount: number?): number
	local count
	if type(requested) == "number" and requested >= 1 then
		count = math.floor(requested)
	else
		local available = ShardPlan.parseCores(cores) or ShardPlan.FALLBACK_CORES
		count = math.min(available, ShardPlan.DEFAULT_MAX_WORKERS)
	end
	if type(specCount) == "number" and specCount >= 1 then
		count = math.min(count, math.floor(specCount))
	end
	return math.max(1, count)
end

-- 사용자가 --parallel N 으로 코어 수보다 큰 값을 강제했을 때만 돌려주는 경고 문장(아니면 nil).
-- os.clock 벽시계 상한을 단언하는 성능 시험이 CPU 경쟁으로 간헐 실패할 수 있기 때문이다. 기본 동시 수에서는 나오지 않는다.
function ShardPlan.oversubscribeWarning(requested: number?, cores: number?): string?
	local available = ShardPlan.parseCores(cores)
	if type(requested) ~= "number" or requested < 1 or available == nil then
		return nil
	end
	local count = math.floor(requested)
	if count <= available then
		return nil
	end
	return string.format(
		"주의: 동시 실행 수 %d 가 코어 수 %d 보다 크다. 시간 상한을 단언하는 성능 시험(map/mapplan_budget, map/terrainplan 등)이 간헐적으로 실패할 수 있다.",
		count,
		available
	)
end

-- 스펙 실행 순서. costHints = { [스펙이름] = 대략의 비용(초) }. 힌트가 있는 스펙을 비용 큰 순서로 먼저(같으면 이름순),
-- 힌트가 없는 스펙은 그 뒤에 이름순. 입력 목록은 바꾸지 않고 새 목록을 돌려준다. 결과는 입력 순서와 무관하게 같다(결정적).
function ShardPlan.order(specs: { string }, costHints: { [string]: number }?): { string }
	local hints = costHints or {}
	local sorted = table.clone(specs)
	table.sort(sorted, function(a, b)
		local costA, costB = hints[a], hints[b]
		if costA ~= nil and costB ~= nil then
			if costA ~= costB then
				return costA > costB
			end
			return a < b
		end
		if costA ~= nil then
			return true
		end
		if costB ~= nil then
			return false
		end
		return a < b
	end)
	return sorted
end

-- JSON 으로 안전하게 인코딩할 수 있는 문자열로 만든다. 올바른 UTF-8(한글 등)은 그대로 두고,
-- 깨진 바이트만 "\xNN" 이스케이프 글자(4글자)로 바꾼다. 그래서 바이너리가 섞인 비교 메시지에서도 실패 원인이 읽힌다.
function ShardPlan.sanitizeText(text: any): string
	local value = tostring(text)
	local length = utf8.len(value)
	if length ~= nil then
		return value
	end
	local parts = {}
	local position = 1
	while position <= #value do
		local validLength, invalidAt = utf8.len(value, position)
		if validLength ~= nil then
			table.insert(parts, string.sub(value, position))
			break
		end
		-- invalidAt 은 처음 만나는 깨진 바이트의 위치. 그 앞은 올바른 UTF-8 이다.
		table.insert(parts, string.sub(value, position, invalidAt - 1))
		table.insert(parts, string.format("\\x%02X", string.byte(value, invalidAt)))
		position = invalidAt + 1
	end
	return table.concat(parts)
end

-- 자식이 출력할 결과 한 줄. report 는 JSON 으로 인코딩할 수 있는 표, encode 는 그 인코더.
function ShardPlan.reportLine(report: any, encode: (any) -> string): string
	return ShardPlan.MARKER .. encode(report)
end

-- stdout 전체에서 결과 줄(마지막으로 나온 것)의 JSON 부분을 찾는다. 없으면 nil.
function ShardPlan.findReportLine(stdout: string?): string?
	if type(stdout) ~= "string" then
		return nil
	end
	local found = nil
	local markerLength = #ShardPlan.MARKER
	for line in string.gmatch(stdout .. "\n", "([^\n]*)\n") do
		local trimmed = string.gsub(line, "\r$", "")
		if string.sub(trimmed, 1, markerLength) == ShardPlan.MARKER then
			found = string.sub(trimmed, markerLength + 1)
		end
	end
	return found
end

-- 출력의 끝부분(마지막 count 줄)만 잘라서 보여 준다.
local function tailOf(text: string?, count: number): string
	if type(text) ~= "string" or text == "" then
		return ""
	end
	local lines = {}
	for line in string.gmatch(text .. "\n", "(.-)\r?\n") do
		table.insert(lines, line)
	end
	while #lines > 0 and lines[#lines] == "" do
		table.remove(lines)
	end
	local first = math.max(1, #lines - count + 1)
	return table.concat(lines, "\n", first, #lines)
end

local UNIT_PREFIX = "tests/unit/"

local function crashResult(spec: string, reason: string, outcome: any)
	local detail = reason
	local stderrTail = tailOf(outcome and outcome.stderr, 15)
	local stdoutTail = tailOf(outcome and outcome.stdout, 8)
	if stderrTail ~= "" then
		detail ..= "\n[stderr 끝부분]\n" .. stderrTail
	end
	if stdoutTail ~= "" then
		detail ..= "\n[stdout 끝부분]\n" .. stdoutTail
	end
	return {
		spec = spec,
		crashed = true,
		reportedSpecs = 0,
		passed = 0,
		failed = 1,
		failures = { { name = UNIT_PREFIX .. spec .. " (자식 프로세스)", message = detail } },
		passedNames = {},
	}
end

-- 자식 한 개의 실행 결과를 스펙 결과로 바꾼다.
--   spec    : 이 자식에게 맡긴 스펙 이름(예: "util/rng.spec")
--   outcome : { ok = 종료 코드 0 인가, code = 종료 코드, stdout, stderr, timedOut = 시간 초과로 죽였는가, spawnError = 실행 못 한 이유 }
--   decode  : JSON 문자열 → 표(오류를 던지면 "보고 해석 실패"로 본다)
-- 돌려주는 표: { spec, crashed, reportedSpecs, passed, failed, failures = {{name,message,trace?}}, passedNames }
-- 종료 코드가 1 인 것은 "시험 실패가 있다" 는 정상 신호라 크래시가 아니다(보고 줄이 있으면 그 내용을 쓴다).
function ShardPlan.interpretChild(spec: string, outcome: any, decode: (string) -> any)
	if outcome == nil then
		return crashResult(spec, "자식 프로세스 결과가 없다", nil)
	end
	if outcome.spawnError ~= nil then
		return crashResult(
			spec,
			"자식 프로세스를 시작하지 못했다: " .. tostring(outcome.spawnError),
			outcome
		)
	end
	if outcome.timedOut then
		return crashResult(spec, "시간 초과로 강제 종료했다", outcome)
	end
	local line = ShardPlan.findReportLine(outcome.stdout)
	if line == nil then
		return crashResult(
			spec,
			"자식이 결과 줄을 내지 않고 종료했다(종료 코드 "
				.. tostring(outcome.code)
				.. "). 크래시이거나 로드 실패일 수 있다",
			outcome
		)
	end
	local decoded, report = pcall(decode, line)
	if not decoded or type(report) ~= "table" then
		return crashResult(spec, "자식의 결과 줄을 해석하지 못했다: " .. tostring(report), outcome)
	end
	if
		type(report.passed) ~= "number"
		or type(report.failed) ~= "number"
		or type(report.specs) ~= "number"
		or type(report.failures) ~= "table"
	then
		return crashResult(spec, "자식의 결과 줄 형식이 올바르지 않다", outcome)
	end
	-- 맡긴 스펙이 아닌 다른 스펙을 실행했다면(--exact 해석 오류 등) 결과를 믿을 수 없다
	if type(report.specNames) == "table" and #report.specNames == 1 and report.specNames[1] ~= UNIT_PREFIX .. spec then
		return crashResult(spec, "자식이 다른 스펙을 실행했다: " .. tostring(report.specNames[1]), outcome)
	end
	local failures = {}
	for _, failure in report.failures do
		if type(failure) ~= "table" then
			return crashResult(spec, "자식의 실패 목록 형식이 올바르지 않다", outcome)
		end
		table.insert(failures, {
			name = tostring(failure.name),
			message = tostring(failure.message),
			trace = type(failure.trace) == "string" and failure.trace or nil,
		})
	end
	-- 보고한 실패 수와 목록 길이가 어긋나면 어딘가 유실된 것이다
	if report.failed ~= #failures then
		return crashResult(
			spec,
			string.format(
				"자식이 보고한 실패 수(%d)와 실패 목록(%d)이 다르다",
				report.failed,
				#failures
			),
			outcome
		)
	end
	-- 종료 코드가 0 이 아닌데 실패가 0개로 보고했다면(예: 보고 후 비정상 종료) 성공으로 칠 수 없다(실패가 있으면 자식은 1 로 끝난다)
	if report.failed == 0 and outcome.ok == false then
		return crashResult(
			spec,
			"자식이 보고는 했지만 비정상 종료했다(종료 코드 " .. tostring(outcome.code) .. ")",
			outcome
		)
	end
	local passedNames = {}
	if type(report.passedNames) == "table" then
		for _, name in report.passedNames do
			table.insert(passedNames, tostring(name))
		end
	end
	return {
		spec = spec,
		crashed = false,
		reportedSpecs = report.specs,
		passed = report.passed,
		failed = report.failed,
		failures = failures,
		passedNames = passedNames,
	}
end

-- 스펙 결과들을 합산한다.
--   collected : 수집한(실행하기로 한) 스펙 이름 목록
--   results   : interpretChild 결과 목록(완료 순서 그대로여도 된다)
-- 돌려주는 표: { passed, failed, specCount, failures, errors, ordered }
--   specCount = 수집한 스펙 수. failures 는 스펙 이름순(스펙 안에서는 보고 순서).
--   errors 는 "집계 자체가 어긋났다" 는 문장 목록(스펙 누락·중복·예상 밖 스펙·자식이 보고한 스펙 수 ≠ 1). 비어 있어야 정상.
function ShardPlan.merge(collected: { string }, results: { any })
	local errors = {}
	local bySpec = {}
	local expected = {}
	for _, spec in collected do
		expected[spec] = true
	end

	local passed, failed = 0, 0
	for _, result in results do
		if not expected[result.spec] then
			table.insert(errors, "수집하지 않은 스펙의 결과가 왔다: " .. tostring(result.spec))
		elseif bySpec[result.spec] ~= nil then
			table.insert(errors, "같은 스펙의 결과가 두 번 왔다: " .. result.spec)
		else
			bySpec[result.spec] = result
		end
	end

	local names = table.clone(collected)
	table.sort(names)
	local failures = {}
	local ordered = {}
	local reportedTotal = 0
	for _, spec in names do
		local result = bySpec[spec]
		if result == nil then
			table.insert(errors, "스펙의 결과가 없다(실행되지 않았다): " .. spec)
		else
			table.insert(ordered, result)
			passed += result.passed
			failed += result.failed
			reportedTotal += result.reportedSpecs
			for _, failure in result.failures do
				table.insert(failures, failure)
			end
			if not result.crashed and result.reportedSpecs ~= 1 then
				table.insert(
					errors,
					string.format(
						"자식이 스펙 %d개를 실행했다고 보고했다(1개여야 한다): %s",
						result.reportedSpecs,
						spec
					)
				)
			end
		end
	end

	-- 전체 합계 점검: 크래시 자식은 보고가 없으므로 스펙 1개로 센다
	local crashed = 0
	for _, result in ordered do
		if result.crashed then
			crashed += 1
		end
	end
	if reportedTotal + crashed ~= #collected and #errors == 0 then
		table.insert(
			errors,
			string.format(
				"보고된 스펙 수(%d)와 수집한 스펙 수(%d)가 다르다",
				reportedTotal + crashed,
				#collected
			)
		)
	end

	return {
		passed = passed,
		failed = failed,
		specCount = #collected,
		failures = failures,
		errors = errors,
		ordered = ordered,
	}
end

return ShardPlan
