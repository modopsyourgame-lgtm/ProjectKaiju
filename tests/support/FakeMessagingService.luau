--!nonstrict
-- 가짜 MessagingService(Lune 전용 시험 지원). 계약: docs/stages/stage-2b.md §9.1.
-- 서버 여러 대가 하나의 "허브"를 공유하고, 서버마다 hub:connect("A") 로 MessagingService 모양 객체를 받는다.
--
--     local hub = FakeMessagingService.newHub({
--         schedule = function(seconds, fn) end,   -- 지연 전달에만 필요(seconds 뒤에 fn 을 별도 스레드로 실행). 없으면 setDelay 는 오류
--         selfDelivery = true,                    -- 발행한 서버 자신도 받는가(문서에 없어서 설정으로 둔다. 기본 true, hub.selfDelivery 로 도중에 바꿀 수 있다)
--         maxMessageBytes = 1024,                 -- Roblox 고정 한도(메시지 1kB). 기본 1024
--         spawn = function(fn, ...) end,          -- 구독 콜백을 시작하는 방법(기본: 새 코루틴, 오류는 hub.errors)
--         now = function() return epochSeconds end,  -- 메시지 Sent 시각(기본 os.time)
--     })
--     local a = hub:connect("A")                  -- 서버 "A" 가 보는 MessagingService (같은 이름이면 같은 객체)
--     local conn = a:SubscribeAsync("Topic", function(message) --[[ message = { Data, Sent } ]] end)   -- conn.Connected, conn:Disconnect()
--     a:PublishAsync("Topic", data)
--
-- ■ 의미(문서로 확인한 것은 ✔, 문서에 없어서 임의로 정한 것은 ✘)
--   ✔ 토픽 이름은 1~80자 문자열이 아니면 SubscribeAsync·PublishAsync 모두 오류. 메시지는 직렬화 크기 1kB 초과면 PublishAsync 오류(문자열은 바이트 수, 그 밖은 JSON 길이).
--   ✔ 구독 콜백은 { Data, Sent } 메시지를 별도 스레드로 받는다. 순서·전달은 보장되지 않는다(아래 주입으로 흉내).
--   ✘ 자기 서버 수신 여부(selfDelivery), 구독 이전에 발행된 메시지는 받지 않는다(발행 시점의 구독자에게만 전달), 해제된 연결에는 지연 중이어도 전달하지 않는다.
--   ✘ 데이터는 발행 시 깊은 복사(수신자마다 따로 복사): 받은 쪽이 고쳐도 다른 수신자·기록에 영향이 없다.
--
-- ■ 주입(시험이 일부러 만드는 문제) — 낱개 주입은 "발행" 단위, dropWhen·setDelay 는 "수신자별 전달" 단위다
--   hub:dropNext(count, topic?)        다음 count 개의 발행을 모든 수신자에게서 유실시킨다(topic 을 주면 그 토픽만 센다)
--   hub:dropWhen(fn)                   fn({ from, to, topic, Data }) 이 true 면 그 전달을 유실시킨다(여러 개 등록 가능, clearInjections 로 해제)
--   hub:setDelay(seconds | fn(info)->seconds | nil)   전달을 seconds 뒤로 미룬다(schedule 필요). info 는 dropWhen 과 같은 모양
--   hub:duplicateNext(count)           다음 count 개의 발행을 수신자마다 두 번 전달한다
--   hub:reorderNext(count)             다음 count 개의 발행을 모았다가 count 개가 차면 역순으로 전달한다(hub:flush() 는 모인 것을 지금 역순 전달)
--   hub:failNext(op, count, message, server?)   다음 count 번의 op("PublishAsync"|"SubscribeAsync", nil = 아무 연산)를 message 오류로 실패시킨다(효과 없음)
--   hub:clearInjections()              위 주입을 모두 해제한다(모아 둔 reorder 메시지는 역순으로 내보낸다)
-- ■ 검사
--   hub.published = { { server, topic, Data, time }, ... }    성공한 발행 전부(유실·지연된 것 포함, 실패·검증 거절은 제외)
--   hub.delivered = { { server, topic, Data, Sent }, ... }    구독 콜백이 시작된 전달 기록
--   hub:subscriptionCount(server?, topic?) / hub:deliveredCount(server?, topic?) / hub:droppedCount() / hub.errors(콜백 오류 문자열)

local serde = require("@lune/serde")

local FakeMessagingService = {}

-- Roblox 고정 한도(게임플레이 수치가 아니라 서비스 규격이므로 Config 가 아니라 여기에 둔다)
local DEFAULT_MAX_MESSAGE_BYTES = 1024
local TOPIC_MIN_LENGTH = 1
local TOPIC_MAX_LENGTH = 80
local MAX_COPY_DEPTH = 32
local DEFAULT_FAIL_MESSAGE = "가짜 MessagingService 오류"

local OPS = { PublishAsync = true, SubscribeAsync = true }

local function deepCopy(value, depth)
	depth = depth or 0
	if depth > MAX_COPY_DEPTH then
		error("메시지가 너무 깊거나 순환한다", 0)
	end
	local kind = type(value)
	if kind == "table" then
		local copy = {}
		for key, inner in value do
			copy[key] = deepCopy(inner, depth + 1)
		end
		return copy
	elseif kind == "function" or kind == "thread" or kind == "userdata" then
		error("직렬화할 수 없는 값(" .. kind .. ")", 0)
	end
	return value
end

local function serializedSize(data)
	if type(data) == "string" then
		return #data
	end
	local ok, encoded = pcall(serde.encode, "json", data)
	if not ok then
		error("직렬화할 수 없는 메시지", 0)
	end
	return #encoded
end

local function checkTopic(topic)
	if type(topic) ~= "string" or #topic < TOPIC_MIN_LENGTH or #topic > TOPIC_MAX_LENGTH then
		error(
			string.format("토픽 이름은 %d~%d자 문자열이어야 한다", TOPIC_MIN_LENGTH, TOPIC_MAX_LENGTH),
			0
		)
	end
end

local function defaultNow()
	return os.time()
end

function FakeMessagingService.newHub(opts)
	opts = opts or {}
	local hub = {
		published = {},
		delivered = {},
		errors = {},
		selfDelivery = opts.selfDelivery ~= false,
	}
	local maxBytes = opts.maxMessageBytes or DEFAULT_MAX_MESSAGE_BYTES
	local now = opts.now or defaultNow
	local schedule = opts.schedule

	local servers = {} -- 이름 → MessagingService 모양 객체
	local subscriptions = {} -- 연결 목록(해제돼도 기록은 남긴다)
	local droppedTotal = 0

	-- 주입 상태
	local dropCounts = {} -- { { count, topic } }
	local dropFns = {}
	local delaySetting = nil
	local duplicateRemaining = 0
	local reorderRemaining = 0
	local reorderBuffer = {}
	local failures = {} -- { { op, count, message, server } }

	local function spawn(fn, ...)
		if opts.spawn ~= nil then
			return opts.spawn(fn, ...)
		end
		local thread = coroutine.create(fn)
		local ok, err = coroutine.resume(thread, ...)
		if not ok then
			table.insert(hub.errors, tostring(err))
		end
		return thread
	end

	local function checkInjectedFailure(op, server)
		for _, entry in failures do
			if
				entry.count > 0
				and (entry.op == nil or entry.op == op)
				and (entry.server == nil or entry.server == server)
			then
				entry.count -= 1
				error(entry.message, 0)
			end
		end
	end

	local function delayFor(info)
		if delaySetting == nil then
			return 0
		end
		if type(delaySetting) == "function" then
			return delaySetting(info) or 0
		end
		return delaySetting
	end

	-- 구독자 한 명에게 전달(해제 여부는 실제 전달 순간에 본다)
	local function deliver(sub, message, seconds)
		local function run()
			if not sub.Connected then
				return
			end
			local copy = { Data = deepCopy(message.Data), Sent = message.Sent }
			table.insert(
				hub.delivered,
				{ server = sub.server, topic = sub.topic, Data = deepCopy(message.Data), Sent = message.Sent }
			)
			spawn(sub.callback, copy)
		end
		if seconds > 0 then
			schedule(seconds, run)
		else
			run()
		end
	end

	local function dispatch(envelope)
		for _ = 1, envelope.copies do
			for _, sub in envelope.targets do
				local info = {
					from = envelope.message.server,
					to = sub.server,
					topic = envelope.message.topic,
					Data = envelope.message.Data,
				}
				local dropped = false
				for _, fn in dropFns do
					if fn(deepCopy(info)) == true then
						dropped = true
						break
					end
				end
				if dropped then
					droppedTotal += 1
				else
					deliver(sub, envelope.message, delayFor(deepCopy(info)))
				end
			end
		end
	end

	local function releaseReorder()
		local pending = reorderBuffer
		reorderBuffer = {}
		reorderRemaining = 0
		for index = #pending, 1, -1 do
			dispatch(pending[index])
		end
	end

	local function publish(server, topic, data)
		checkTopic(topic)
		local copy = deepCopy(data)
		local size = serializedSize(copy)
		if size > maxBytes then
			error(string.format("메시지가 너무 크다(%d > %d 바이트)", size, maxBytes), 0)
		end
		checkInjectedFailure("PublishAsync", server)

		local message = { server = server, topic = topic, Data = copy, Sent = now() }
		table.insert(hub.published, { server = server, topic = topic, Data = deepCopy(copy), time = message.Sent })

		-- 발행 시점의 구독자만 받는다
		local targets = {}
		for _, sub in subscriptions do
			if sub.Connected and sub.topic == topic and (hub.selfDelivery or sub.server ~= server) then
				table.insert(targets, sub)
			end
		end

		for _, entry in dropCounts do
			if entry.count > 0 and (entry.topic == nil or entry.topic == topic) then
				entry.count -= 1
				droppedTotal += 1
				return
			end
		end

		local copies = 1
		if duplicateRemaining > 0 then
			duplicateRemaining -= 1
			copies = 2
		end
		local envelope = { message = message, targets = targets, copies = copies }
		if reorderRemaining > 0 then
			table.insert(reorderBuffer, envelope)
			reorderRemaining -= 1
			if reorderRemaining == 0 then
				releaseReorder()
			end
			return
		end
		dispatch(envelope)
	end

	local function subscribe(server, topic, callback)
		checkTopic(topic)
		if type(callback) ~= "function" then
			error("SubscribeAsync: 콜백은 함수여야 한다", 0)
		end
		checkInjectedFailure("SubscribeAsync", server)
		local sub = { server = server, topic = topic, callback = callback, Connected = true }
		function sub.Disconnect(self)
			self.Connected = false
		end
		table.insert(subscriptions, sub)
		return sub
	end

	-- 서버 한 대가 보는 MessagingService
	function hub:connect(serverName)
		assert(type(serverName) == "string", "hub:connect(서버이름)")
		local existing = servers[serverName]
		if existing ~= nil then
			return existing
		end
		local service = {}
		function service.SubscribeAsync(_self, topic, callback)
			return subscribe(serverName, topic, callback)
		end
		function service.PublishAsync(_self, topic, data)
			publish(serverName, topic, data)
		end
		servers[serverName] = service
		return service
	end

	----------------------------------------------------------------
	-- 주입
	----------------------------------------------------------------
	function hub:dropNext(count, topic)
		table.insert(dropCounts, { count = count, topic = topic })
	end

	function hub:dropWhen(fn)
		assert(type(fn) == "function", "dropWhen(fn)")
		table.insert(dropFns, fn)
	end

	function hub:setDelay(delay)
		if delay ~= nil and schedule == nil then
			error("setDelay 는 newHub 의 opts.schedule 이 있어야 한다", 2)
		end
		delaySetting = delay
	end

	function hub:duplicateNext(count)
		duplicateRemaining += count
	end

	function hub:reorderNext(count)
		reorderRemaining += count
	end

	function hub:flush()
		releaseReorder()
	end

	function hub:failNext(op, count, message, server)
		if type(op) == "number" then -- op 생략형: failNext(count, message, server?)
			op, count, message, server = nil, op, count, message
		end
		assert(op == nil or OPS[op], "failNext: op 는 PublishAsync | SubscribeAsync | nil")
		assert(type(count) == "number", "failNext(op, count, message, server?)")
		table.insert(failures, { op = op, count = count, message = message or DEFAULT_FAIL_MESSAGE, server = server })
	end

	function hub:clearInjections()
		dropCounts = {}
		dropFns = {}
		delaySetting = nil
		duplicateRemaining = 0
		failures = {}
		releaseReorder()
	end

	----------------------------------------------------------------
	-- 검사
	----------------------------------------------------------------
	function hub:subscriptionCount(server, topic)
		local count = 0
		for _, sub in subscriptions do
			if sub.Connected and (server == nil or sub.server == server) and (topic == nil or sub.topic == topic) then
				count += 1
			end
		end
		return count
	end

	function hub:deliveredCount(server, topic)
		local count = 0
		for _, record in hub.delivered do
			if (server == nil or record.server == server) and (topic == nil or record.topic == topic) then
				count += 1
			end
		end
		return count
	end

	function hub:droppedCount()
		return droppedTotal
	end

	return hub
end

return FakeMessagingService
