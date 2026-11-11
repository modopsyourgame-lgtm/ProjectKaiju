--!strict
-- [순수] 성능 측정값 → 예산 대비 비율·상위 병목 순위·경고 문구·한 줄 로그(13-가). 계약: docs/stages/stage-12-13.md §3.5. 구현: perf 패키지.
-- 사양: "13. 성능 점검: 파트 수와 스크립트 부하를 로그로 측정하고 상위 병목을 보고"
-- Roblox 를 모르고 require 도 없다. 측정값은 서버·클라이언트 연결부(PerfService·PerfController)가 모은 평평한 표 { [키] = 숫자 } 로 넘긴다.
-- 키 = Config.Perf.Budgets 의 키(예산이 있는 항목) 또는 임의의 이름(예산 없는 참고 항목: 카운터 증가량 등).

local PerfReport = {}

export type Level = "Ok" | "Warn" | "Over"

export type Entry = {
	Key: string,
	Value: number,
	Budget: number?, -- 예산이 없으면 nil
	Ratio: number?, -- Value / Budget (Budget 이 없거나 0 이하면 nil)
	Level: Level, -- Ratio 가 nil 이면 "Ok"
}

export type Levels = { Warn: number, Over: number } -- Config.Perf.Levels

export type Samples = { Count: number, Avg: number, Max: number, P95: number, Slow: number }

local DEFAULT_MAX_DEPTH = 4 -- 구조적 상수: flatten 기본 깊이(서비스.키.하위키.값 까지)
local P95_FRACTION = 0.95 -- 고정값: 95 백분위

local function isFiniteNumber(value: any): boolean
	return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

local function lastElement(key: string): string
	return string.match(key, "([^%.]+)$") or key
end

local function sortedKeys<T>(tbl: { [string]: T }): { string }
	local keys = {}
	for key in tbl do
		table.insert(keys, key)
	end
	table.sort(keys)
	return keys
end

-- 값 하나를 한 줄 로그·경고에 쓰는 글자로(공백·줄바꿈은 _ 로, 정수는 %d 꼴, 아니면 %.2f)
local function formatValue(value: any): string
	local kind = type(value)
	if kind == "number" then
		if value ~= value then
			return "nan"
		elseif value == math.huge then
			return "inf"
		elseif value == -math.huge then
			return "-inf"
		elseif value == math.floor(value) then
			return string.format("%.0f", value)
		end
		return string.format("%.2f", value)
	elseif kind == "boolean" then
		return if value then "true" else "false"
	elseif kind == "string" then
		local text = string.gsub(value, "%s+", "_")
		if text == "" then
			return "_"
		end
		return text
	end
	return (string.gsub(tostring(value), "%s+", "_"))
end

-- 중첩 표의 숫자 잎을 "A.B.C" 키로 펼친다(NaN·무한대·불리언·문자열·함수는 버린다, 깊이 maxDepth 초과는 버린다). prefix 는 모든 키 앞에 붙는다("서비스." 등).
function PerfReport.flatten(tbl: any, prefix: string?, maxDepth: number?): { [string]: number }
	local out: { [string]: number } = {}
	if type(tbl) ~= "table" then
		return out
	end
	local limit = maxDepth or DEFAULT_MAX_DEPTH
	local head = prefix or ""
	local function walk(node: any, path: string, depth: number)
		if depth > limit then
			return
		end
		for key, value in node do
			local keyText = tostring(key)
			local full = if path == "" then keyText else path .. "." .. keyText
			if type(value) == "table" then
				walk(value, full, depth + 1)
			elseif isFiniteNumber(value) then
				out[head .. full] = value
			end
		end
	end
	walk(tbl, "", 1)
	return out
end

-- 카운터 증가량 → 초당 증가율. gaugeKeys(마지막 경로 요소 기준)에 속한 키는 "지금 값"이라 cur 값 그대로. prev 에 없는 키는 prev = 0 으로 본다. seconds <= 0 이면 빈 표.
-- 카운터가 되돌아가(prev > cur: 재시작·초기화) 음수가 되면 0 으로 자른다.
function PerfReport.rates(
	prev: { [string]: number },
	cur: { [string]: number },
	seconds: number,
	gaugeKeys: { string }
): { [string]: number }
	local out: { [string]: number } = {}
	if not isFiniteNumber(seconds) or seconds <= 0 then
		return out
	end
	local gauges: { [string]: boolean } = {}
	for _, name in gaugeKeys do
		gauges[name] = true
	end
	for key, value in cur do
		if gauges[lastElement(key)] then
			out[key] = value
		else
			out[key] = math.max(0, value - (prev[key] or 0)) / seconds
		end
	end
	return out
end

-- 값 배열(밀리초 등)의 요약. 빈 배열이면 전부 0. P95 = 정렬 후 ceil(0.95 × n) 번째. Slow = slowThreshold 를 넘는 개수(slowThreshold 가 nil 이면 0).
function PerfReport.summarize(values: { number }, slowThreshold: number?): Samples
	local count = #values
	if count == 0 then
		return { Count = 0, Avg = 0, Max = 0, P95 = 0, Slow = 0 }
	end
	local sorted = table.clone(values)
	table.sort(sorted)
	local sum, slow = 0, 0
	for _, value in values do
		sum += value
		if slowThreshold ~= nil and value > slowThreshold then
			slow += 1
		end
	end
	local index = math.min(count, math.max(1, math.ceil(P95_FRACTION * count)))
	return { Count = count, Avg = sum / count, Max = sorted[count], P95 = sorted[index], Slow = slow }
end

local function levelOf(ratio: number?, levels: Levels): Level
	if ratio == nil then
		return "Ok"
	elseif ratio >= levels.Over then
		return "Over"
	elseif ratio >= levels.Warn then
		return "Warn"
	end
	return "Ok"
end

-- 측정값을 예산과 짝지어 비율 내림차순(같으면 키 사전순)으로 정렬. 예산이 없는 키는 맨 뒤(키 사전순). levels = Config.Perf.Levels.
function PerfReport.rank(measured: { [string]: number }, budgets: { [string]: number }, levels: Levels): { Entry }
	local withRatio: { Entry } = {}
	local without: { Entry } = {}
	for _, key in sortedKeys(measured) do
		local value = measured[key]
		local budget: number? = budgets[key]
		local ratio: number? = nil
		if budget ~= nil and isFiniteNumber(budget) and budget > 0 then
			ratio = value / budget
		end
		local entry: Entry =
			{ Key = key, Value = value, Budget = budget, Ratio = ratio, Level = levelOf(ratio, levels) }
		table.insert(if ratio ~= nil then withRatio else without, entry)
	end
	table.sort(withRatio, function(a: Entry, b: Entry)
		local ra, rb = a.Ratio :: number, b.Ratio :: number
		if ra ~= rb then
			return ra > rb
		end
		return a.Key < b.Key
	end)
	for _, entry in without do
		table.insert(withRatio, entry)
	end
	return withRatio
end

-- 상위 병목 limit 개(Level ~= "Ok" 우선, 모자라면 비율 큰 순으로 채운다. limit 가 0 이하면 빈 배열). 비율이 없는(예산 없는) 항목은 병목이 아니라서 넣지 않는다.
function PerfReport.top(ranked: { Entry }, limit: number): { Entry }
	local out: { Entry } = {}
	if limit <= 0 then
		return out
	end
	for _, entry in ranked do
		if entry.Level ~= "Ok" and #out < limit then
			table.insert(out, entry)
		end
	end
	for _, entry in ranked do
		if #out >= limit then
			break
		end
		if entry.Level == "Ok" and entry.Ratio ~= nil then
			table.insert(out, entry)
		end
	end
	return out
end

-- 경고 문구 목록(Level 이 Warn·Over 인 항목만, 순위 순서). strings = Config.Strings.Perf (WarnLine·OverLine·Labels). 라벨이 없으면 키를 그대로 쓴다.
function PerfReport.warnings(ranked: { Entry }, strings: any): { string }
	local out: { string } = {}
	for _, entry in ranked do
		if entry.Level ~= "Ok" and entry.Ratio ~= nil then
			local template: string = if entry.Level == "Over" then strings.OverLine else strings.WarnLine
			local labels: any = strings.Labels
			local label: string = if type(labels) == "table" and type(labels[entry.Key]) == "string"
				then labels[entry.Key]
				else entry.Key
			local percent = math.floor(entry.Ratio * 100 + 0.5)
			table.insert(
				out,
				(string.format(template, label, formatValue(entry.Value), formatValue(entry.Budget or 0), percent))
			)
		end
	end
	return out
end

-- 한 줄 로그: prefix .. " " .. scope .. " " .. "키=값 키=값 ..."  (키는 주어진 순서, 값은 정수면 %d 꼴, 아니면 %.2f, 문자열은 그대로, 공백은 _ 로). 줄바꿈이 없다.
function PerfReport.formatLine(prefix: string, scope: string, fields: { { Key: string, Value: any } }): string
	local parts: { string } = { formatValue(prefix), formatValue(scope) }
	for _, field in fields do
		table.insert(parts, formatValue(field.Key) .. "=" .. formatValue(field.Value))
	end
	return table.concat(parts, " ")
end

return PerfReport
