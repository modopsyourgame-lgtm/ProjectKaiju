--!nonstrict
-- 가짜 TextService(Lune 전용 시험 지원). 계약: docs/stages/stage-2b.md §9.1.
-- 진짜 TextService:FilterStringAsync 의 모양을 따른다: 결과 객체(TextFilterResult)의 메서드를 다시 불러야 문자열이 나온다.
--
--     local text = FakeTextService.new({
--         bannedWords = { "bad" },                       -- 이 단어(대소문자 무시)의 글자를 # 로 바꾼다(글자 수 그대로)
--         presence = function(userId) return true end,   -- 작성자가 이 서버에 있는가(기본 항상 true). false 면 FilterStringAsync 가 오류(문서 확인 사항)
--         sleep = function(seconds) end,                 -- setLatency 에 필요한 대기 함수(예: 세계의 task.wait). 없으면 setLatency 는 오류
--         contexts = Enum.TextFilterContext 모양 테이블,   -- 허용할 컨텍스트 값(기본 FakeTextService.TextFilterContext)
--     })
--     local result = text:FilterStringAsync("hello", 123, FakeTextService.TextFilterContext.PublicChat)
--     result:GetNonChatStringForBroadcastAsync() / result:GetNonChatStringForUserAsync(toUserId) / result:GetChatForUserAsync(toUserId)
--
-- ■ 의미
--   ✔ 작성자(userId)가 서버에 없으면 호출이 오류. 컨텍스트가 Enum.TextFilterContext 값이 아니면 오류. text 는 문자열, userId 는 숫자.
--   ✘ 필터 결과는 받는 사람과 상관없이 같다(받는 사람별 차이는 흉내 내지 않는다). 금지어는 부분 문자열로 찾는다.
-- ■ 주입
--   text:failNext(count, message)         다음 count 번 호출이 오류(결과 객체 없음)
--   text:nilNext(count)                   다음 count 번 호출이 nil 을 돌려준다(오류 없이)
--   text:failResultNext(count, message)   다음 count 번 호출은 결과를 주지만 그 결과 메서드가 오류
--   text:setLatency(seconds | nil)        FilterStringAsync 가 결과를 주기 전에 sleep(seconds) 한다(opts.sleep 필요)
--   text:clearInjections()
-- ■ 검사
--   text.calls = { { text, userId, context }, ... }   인자 검증을 통과한 호출 전부(실패·nil 주입 포함, 인자 오류는 제외)

local FakeTextService = {}

-- Roblox 의 Enum.TextFilterContext 흉내(Name, Value). ServiceWorld 가 이 테이블을 Enum.TextFilterContext 로 주입한다.
FakeTextService.TextFilterContext = {
	PublicChat = { Name = "PublicChat", Value = 1 },
	PrivateChat = { Name = "PrivateChat", Value = 2 },
}

local DEFAULT_FAIL_MESSAGE = "가짜 TextService 오류"
local MASK = "#"

-- 금지어 위치(바이트 범위)를 표시하고, UTF-8 글자 단위로 # 로 바꾼다.
local function mask(text, bannedWords)
	local lowered = string.lower(text)
	local marked = {} -- 바이트 위치 → true
	for _, word in bannedWords do
		local needle = string.lower(word)
		if needle ~= "" then
			local from = 1
			while true do
				local first, last = string.find(lowered, needle, from, true)
				if first == nil then
					break
				end
				for index = first, last do
					marked[index] = true
				end
				from = first + 1
			end
		end
	end
	if next(marked) == nil then
		return text
	end
	local pieces = {}
	local index = 1
	while index <= #text do
		local byte = string.byte(text, index)
		local length = 1
		if byte >= 240 then
			length = 4
		elseif byte >= 224 then
			length = 3
		elseif byte >= 192 then
			length = 2
		end
		length = math.min(length, #text - index + 1)
		if marked[index] then
			table.insert(pieces, MASK)
		else
			table.insert(pieces, string.sub(text, index, index + length - 1))
		end
		index += length
	end
	return table.concat(pieces)
end

function FakeTextService.new(opts)
	opts = opts or {}
	local service = {
		calls = {},
		bannedWords = table.clone(opts.bannedWords or {}),
	}
	local presence = opts.presence or function()
		return true
	end
	local sleep = opts.sleep
	local validContexts = {}
	for _, value in opts.contexts or FakeTextService.TextFilterContext do
		validContexts[value] = true
	end

	local failQueue = {}
	local nilRemaining = 0
	local resultFailQueue = {}
	local latency = nil

	local function takeFrom(queue)
		for _, entry in queue do
			if entry.count > 0 then
				entry.count -= 1
				return entry
			end
		end
		return nil
	end

	local function newResult(text, failMessage)
		local filtered = mask(text, service.bannedWords)
		local result = {}
		local function check(toUserId)
			if failMessage ~= nil then
				error(failMessage, 0)
			end
			if type(toUserId) ~= "number" then
				error("받는 사람 UserId 는 숫자여야 한다", 0)
			end
		end
		function result.GetNonChatStringForBroadcastAsync(_self)
			if failMessage ~= nil then
				error(failMessage, 0)
			end
			return filtered
		end
		function result.GetNonChatStringForUserAsync(_self, toUserId)
			check(toUserId)
			return filtered
		end
		function result.GetChatForUserAsync(_self, toUserId)
			check(toUserId)
			return filtered
		end
		return result
	end

	function service.FilterStringAsync(_self, text, userId, context)
		if type(text) ~= "string" then
			error("FilterStringAsync: text 는 문자열이어야 한다", 0)
		end
		if type(userId) ~= "number" then
			error("FilterStringAsync: userId 는 숫자여야 한다", 0)
		end
		if not validContexts[context] then
			error("FilterStringAsync: context 가 Enum.TextFilterContext 값이 아니다", 0)
		end
		table.insert(service.calls, { text = text, userId = userId, context = context })

		if latency ~= nil then
			sleep(latency)
		end
		local failure = takeFrom(failQueue)
		if failure ~= nil then
			error(failure.message, 0)
		end
		if not presence(userId) then
			error("FilterStringAsync: 작성자가 이 서버에 없다(userId " .. tostring(userId) .. ")", 0)
		end
		if nilRemaining > 0 then
			nilRemaining -= 1
			return nil
		end
		local resultFailure = takeFrom(resultFailQueue)
		return newResult(text, resultFailure ~= nil and resultFailure.message or nil)
	end

	function service:failNext(count, message)
		table.insert(failQueue, { count = count, message = message or DEFAULT_FAIL_MESSAGE })
	end

	function service:nilNext(count)
		nilRemaining += count
	end

	function service:failResultNext(count, message)
		table.insert(resultFailQueue, { count = count, message = message or DEFAULT_FAIL_MESSAGE })
	end

	function service:setLatency(seconds)
		if seconds ~= nil and sleep == nil then
			error("setLatency 는 FakeTextService.new 의 opts.sleep 이 있어야 한다", 2)
		end
		latency = seconds
	end

	function service:setBannedWords(words)
		self.bannedWords = table.clone(words)
	end

	function service:clearInjections()
		failQueue = {}
		nilRemaining = 0
		resultFailQueue = {}
		latency = nil
	end

	return service
end

return FakeTextService
