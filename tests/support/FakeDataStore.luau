--!nonstrict
-- 가짜 DataStore(Lune 전용 시험 지원). GlobalDataStore 의 공식 문서 의미를 따른다. 계약: docs/stages/stage-2a.md §9.1.
-- 순수 모듈(Logic/DataSession · DataStoreAdapter)과 서버 연결부(DataService)를 진짜 Roblox 없이 시험하려고 만든다.
--
--     local backend = FakeDataStore.newBackend({ now = function() return epoch end, cancelReturns = "nil", sleep = wait, keyThrottleSeconds = 6 })
--     local storeA = backend:connect("A", "PlayerData")   -- 서버 "A" 가 보는 저장소. 같은 이름이면 서버끼리 같은 저장소를 공유한다
--     local storeB = backend:connect("B", "PlayerData")
--
-- ■ 의미(문서로 확인한 것은 ✔, 문서에 없어서 임의로 정한 것은 ✘)
--   ✔ GetAsync: 서버(연결)별·키별 로컬 4초 캐시. options.UseCache == false 면 캐시를 우회한다. 같은 연결의 쓰기는 캐시를 즉시 갱신하고 타이머를 다시 시작한다.
--   ✔ UpdateAsync(key, transform): transform(current, keyInfo) → (newValue, userIds, metadata). nil 이면 취소. transform 안에서 yield 하면 오류.
--      userIds·metadata 를 돌려주지 않으면 기존 것이 지워진다. 읽은 뒤 쓰기 전에 다른 서버가 값을 바꾸면 transform 을 다시 부른다.
--   ✔ SetAsync(key, value, userIds, options): userIds 를 생략하면 기존 UserIds 가 지워진다(metadata 는 options.Metadata 또는 options:GetMetadata()).
--   ✔ 값 검증: 함수·NaN·무한대·정수 키 맵·배열 구멍·혼합 키·순환 거부, 직렬화(JSON) 크기 4MB 초과는 105. 값·keyInfo 는 항상 깊은 복사.
--   ✘ UpdateAsync 를 취소했을 때의 반환값(문서에 없음): cancelReturns = "nil" → (nil, nil) / "current" → (현재 값, 현재 keyInfo). 코드는 둘 다에서 같게 동작해야 한다(D-039).
--   ✘ 오류 문구(코드 번호만 실제를 흉내 낸다), 취소된 UpdateAsync 는 캐시를 건드리지 않음, UseCache == false 인 읽기는 캐시를 새로 채움, 지연은 "효과가 나타나기 전" 한 번만 적용.
--
-- ■ 주입(시험이 일부러 만드는 문제)
--   backend:failNext(op?, count, message, server?)    다음 count 번의 호출(op 생략 = 아무 연산, server 생략 = 아무 서버)을 message 오류로 실패시킨다(효과 없음)
--   backend:failAfterWriteNext(op?, count, message, server?)   쓰기는 실제로 일어나고 호출자는 오류를 받는다(응답 유실)
--   backend:throttleNext(op?, count, server?)         스로틀 오류(304, "Throttled"·"queue" 문구)
--   backend:failWhen(fn(call) -> message?)            호출마다 fn 이 문자열을 돌려주면 그 오류로 실패(여러 개 등록 가능). nil 을 넘기면 모두 해제
--   backend:blockApi(server?, blocked?)               Studio API 접근 차단 흉내(403: StudioAccessToApisNotAllowed). server 생략 = 모든 서버
--   backend:setLatency(seconds | fn(call) -> seconds | nil)   모든 호출이 효과가 나타나기 전에 sleep(seconds) 한다(opts.sleep 이 있어야 한다)
--   backend:onRead(fn(call) | nil)                    UpdateAsync 가 transform 을 돌린 직후·쓰기 직전에 불린다(call.attempt = 시도 번호). 여기서 다른 서버의 쓰기를 끼워 넣어 경쟁을 만든다
--   backend:poke(name, key, value, userIds?)          검사 없이 값을 넣는다(손상 데이터 주입, 호출·쓰기 기록에 남지 않음, 다른 서버의 캐시는 그대로)
--   backend:clearInjections()                         failNext/failAfterWriteNext/throttleNext/failWhen/blockApi/setLatency/onRead 를 모두 해제
-- ■ 검사
--   backend:raw(name, key) → 저장된 값(복사본, 캐시 무시) / backend:keyInfo(name, key) / backend:keys(name) → 정렬된 키 목록
--   backend.calls = { { server, store, op, key, ok, error?, time(호출 시작), finishedAt, transformCalls?, attempt? }, ... }   (진행 중이면 ok == nil)
--   backend:writes(name, key) → { { server, op, time, value, userIds, metadata, version }, ... } 실제로 저장소가 바뀐 쓰기만(취소·실패·poke 제외)
--   backend:countCalls(op?, server?) → 개수 / backend:clearHistory() → calls·writes 를 비운다(저장된 값은 그대로)

local FakeDataStore = {}

-- Roblox 고정 한도(게임플레이 수치가 아니라 저장소 규격이므로 Config 가 아니라 여기에 둔다)
local CACHE_SECONDS = 4
local MAX_KEY_LENGTH = 50
local MAX_VALUE_BYTES = 4194304
local MAX_UPDATE_ATTEMPTS = 100 -- 경쟁이 끝없이 이어지는 시험 실수를 잡는 안전장치

local OPS = { GetAsync = true, SetAsync = true, UpdateAsync = true, RemoveAsync = true }

----------------------------------------------------------------------
-- 작은 도구
----------------------------------------------------------------------

local function fail(code, text)
	error(string.format("%d: %s", code, text), 0)
end

local function deepCopy(value, seen)
	if type(value) ~= "table" then
		return value
	end
	seen = seen or {}
	if seen[value] ~= nil then
		return seen[value]
	end
	local copy = {}
	seen[value] = copy
	for k, v in value do
		copy[deepCopy(k, seen)] = deepCopy(v, seen)
	end
	return copy
end

-- 값이 저장 가능한지 검사한다. 문제가 있으면 오류 문구를 돌려주고, 없으면 nil.
local function checkValue(value, path, visiting)
	local kind = type(value)
	if kind == "string" then
		if utf8.len(value) == nil then
			return "Can't store invalid UTF-8 string at " .. path
		end
		return nil
	elseif kind == "number" then
		if value ~= value or value == math.huge or value == -math.huge then
			return "Can't store NaN or infinity at " .. path
		end
		return nil
	elseif kind == "boolean" then
		return nil
	elseif kind ~= "table" then
		return "Can't store " .. kind .. " in DataStore at " .. path
	end
	if visiting[value] then
		return "Can't store cyclic table at " .. path
	end
	visiting[value] = true
	local count, maxIndex, hasNumber, hasString = 0, 0, false, false
	for k in value do
		count += 1
		if type(k) == "number" then
			hasNumber = true
			if k ~= math.floor(k) or k < 1 then
				visiting[value] = nil
				return "Can't store table with non-positive-integer key at " .. path
			end
			maxIndex = math.max(maxIndex, k)
		elseif type(k) == "string" then
			hasString = true
		else
			visiting[value] = nil
			return "Can't store table with " .. type(k) .. " key at " .. path
		end
	end
	if hasNumber and hasString then
		visiting[value] = nil
		return "Can't store table with mixed keys at " .. path
	end
	if hasNumber and maxIndex ~= count then
		visiting[value] = nil
		return "Can't store array with holes (or integer-key map) at " .. path
	end
	for k, v in value do
		local problem = checkValue(v, path .. "." .. tostring(k), visiting)
		if problem ~= nil then
			visiting[value] = nil
			return problem
		end
	end
	visiting[value] = nil
	return nil
end

-- 직렬화(JSON) 크기를 바이트로 센다(문자열을 만들지 않는다). 검증을 통과한 값에만 쓴다.
local function jsonSize(value)
	local kind = type(value)
	if kind == "string" then
		local size = #value + 2
		for i = 1, #value do
			local byte = string.byte(value, i)
			if byte == 34 or byte == 92 then
				size += 1
			elseif byte < 32 then
				size += 5
			end
		end
		return size
	elseif kind == "number" then
		return #tostring(value)
	elseif kind == "boolean" then
		return value and 4 or 5
	end
	-- 표: 배열이든 맵이든 괄호 2 + 항목 사이 쉼표
	local size, count = 2, 0
	for k, v in value do
		count += 1
		if type(k) == "string" then
			size += jsonSize(k) + 1
		end
		size += jsonSize(v)
	end
	if count > 1 then
		size += count - 1
	end
	return size
end

local function checkUserIds(userIds)
	if userIds == nil then
		return
	end
	if type(userIds) ~= "table" then
		fail(106, "UserIds must be an array of numbers")
	end
	local count = 0
	for k, v in userIds do
		count += 1
		if type(k) ~= "number" or type(v) ~= "number" or v ~= v then
			fail(106, "UserIds must be an array of numbers")
		end
	end
	if count ~= #userIds then
		fail(106, "UserIds must be an array of numbers")
	end
end

local function checkMetadata(metadata)
	if metadata == nil then
		return
	end
	if type(metadata) ~= "table" then
		fail(104, "Metadata must be a table")
	end
	local problem = checkValue(metadata, "metadata", {})
	if problem ~= nil then
		fail(104, problem)
	end
end

local function checkKey(key)
	if type(key) ~= "string" then
		fail(101, "Key name must be a string")
	end
	if key == "" then
		fail(101, "Key name can't be empty")
	end
	if #key > MAX_KEY_LENGTH then
		fail(102, "Key name exceeds the " .. MAX_KEY_LENGTH .. " character limit")
	end
end

local function checkNewValue(value, userIds, metadata)
	local problem = checkValue(value, "value", {})
	if problem ~= nil then
		fail(104, problem)
	end
	checkUserIds(userIds)
	checkMetadata(metadata)
	if jsonSize(value) > MAX_VALUE_BYTES then
		fail(105, "Serialized value exceeds the 4MB limit")
	end
end

local function throttleMessage(key)
	return "304: Throttled: DataStore request was added to queue. If request queue fills, further requests will be dropped. Key = "
		.. tostring(key)
end

----------------------------------------------------------------------
-- 백엔드(저장소 본체 · 서버 여러 대가 공유)
----------------------------------------------------------------------

local Backend = {}
Backend.__index = Backend

local function storeOf(backend, name)
	local store = backend._stores[name]
	if store == nil then
		store = { entries = {}, stamps = {}, lastWrite = {}, writes = {} }
		backend._stores[name] = store
	end
	return store
end

local function makeKeyInfo(entry)
	local userIds = deepCopy(entry.userIds)
	local metadata = deepCopy(entry.metadata)
	return {
		Version = entry.version,
		CreatedTime = entry.created,
		UpdatedTime = entry.updated,
		GetUserIds = function()
			return deepCopy(userIds)
		end,
		GetMetadata = function()
			return deepCopy(metadata)
		end,
	}
end

-- 저장소에 쓴다(검증은 끝난 값). 돌려주는 것은 새 항목.
local function commit(backend, name, key, server, op, value, userIds, metadata)
	local store = storeOf(backend, name)
	local now = backend.now()
	local stamp = (store.stamps[key] or 0) + 1
	store.stamps[key] = stamp
	local old = store.entries[key]
	local entry = {
		value = deepCopy(value),
		userIds = deepCopy(userIds or {}),
		metadata = deepCopy(metadata or {}),
		version = string.format("%016d", stamp),
		created = old and old.created or math.floor(now * 1000),
		updated = math.floor(now * 1000),
	}
	store.entries[key] = entry
	store.lastWrite[key] = now
	store.writes[key] = store.writes[key] or {}
	table.insert(store.writes[key], {
		server = server,
		op = op,
		time = now,
		value = deepCopy(value),
		userIds = deepCopy(entry.userIds),
		metadata = deepCopy(entry.metadata),
		version = entry.version,
	})
	return entry
end

local function checkKeyThrottle(backend, name, key)
	local seconds = backend.keyThrottleSeconds
	if seconds == nil then
		return
	end
	local last = storeOf(backend, name).lastWrite[key]
	if last ~= nil and backend.now() - last < seconds then
		error("306: Throttled: KeyThrottled, the same key was written too recently. Key = " .. key, 0)
	end
end

-- 다음 호출에 적용할 주입 하나를 꺼낸다. 돌려주는 값: (message, afterWrite) 또는 nil
local function takeInjection(backend, call)
	for _, rule in backend._rules do
		if
			rule.remaining > 0
			and (rule.op == nil or rule.op == call.op)
			and (rule.server == nil or rule.server == call.server)
		then
			rule.remaining -= 1
			if rule.throttle then
				return throttleMessage(call.key), false
			end
			return rule.message, rule.afterWrite
		end
	end
	for _, predicate in backend._predicates do
		local message = predicate(call)
		if message ~= nil then
			return tostring(message), false
		end
	end
	return nil
end

local function applyLatency(backend, call)
	local latency = backend._latency
	if latency == nil then
		return
	end
	local seconds = type(latency) == "function" and latency(call) or latency
	if type(seconds) == "number" and seconds > 0 then
		backend.sleep(seconds)
	end
end

-- 모든 연산의 공통 흐름: 기록 → 입력 검증 → (API 차단) → 지연 → 주입 → 효과 → (응답 유실)
local function perform(connection, op, key, validate, effect)
	local backend = connection._backend
	local call = { server = connection.server, store = connection.name, op = op, key = key, time = backend.now() }
	table.insert(backend.calls, call)
	local packed = table.pack(pcall(function()
		checkKey(key)
		if validate ~= nil then
			validate()
		end
		if backend._blocked[connection.server] or backend._blocked["*"] then
			error("403: StudioAccessToApisNotAllowed. Studio access to APIs is not allowed.", 0)
		end
		applyLatency(backend, call)
		local message, afterWrite = takeInjection(backend, call)
		if message ~= nil and not afterWrite then
			error(message, 0)
		end
		local results = table.pack(effect(call))
		if message ~= nil then
			error(message, 0)
		end
		return table.unpack(results, 1, results.n)
	end))
	call.finishedAt = backend.now()
	if packed[1] then
		call.ok = true
		return table.unpack(packed, 2, packed.n)
	end
	call.ok = false
	call.error = tostring(packed[2])
	error(packed[2], 0)
end

----------------------------------------------------------------------
-- 연결(서버 한 대가 보는 저장소 하나)
----------------------------------------------------------------------

local Connection = {}
Connection.__index = Connection

local function cacheFill(connection, key, entry)
	local now = connection._backend.now()
	connection._cache[key] = {
		value = entry and deepCopy(entry.value),
		keyInfo = entry and makeKeyInfo(entry),
		time = now,
	}
end

function Connection:GetAsync(key, options)
	local useCache = not (type(options) == "table" and options.UseCache == false)
	return perform(self, "GetAsync", key, nil, function()
		local backend = self._backend
		if useCache then
			local hit = self._cache[key]
			if hit ~= nil and backend.now() - hit.time < CACHE_SECONDS then
				return deepCopy(hit.value), hit.keyInfo
			end
		end
		local entry = storeOf(backend, self.name).entries[key]
		cacheFill(self, key, entry)
		if entry == nil then
			return nil, nil
		end
		return deepCopy(entry.value), makeKeyInfo(entry)
	end)
end

function Connection:SetAsync(key, value, userIds, options)
	local metadata = nil
	if type(options) == "table" then
		metadata = options.Metadata
		if metadata == nil and type(options.GetMetadata) == "function" then
			metadata = options:GetMetadata()
		end
	end
	return perform(self, "SetAsync", key, function()
		checkNewValue(value, userIds, metadata)
	end, function()
		checkKeyThrottle(self._backend, self.name, key)
		local entry = commit(self._backend, self.name, key, self.server, "SetAsync", value, userIds, metadata)
		cacheFill(self, key, entry)
		return entry.version
	end)
end

function Connection:UpdateAsync(key, transform)
	return perform(self, "UpdateAsync", key, function()
		if type(transform) ~= "function" then
			fail(104, "UpdateAsync needs a transform function")
		end
	end, function(call)
		local backend = self._backend
		local store = storeOf(backend, self.name)
		local attempt = 0
		while true do
			attempt += 1
			call.attempt = attempt
			if attempt > MAX_UPDATE_ATTEMPTS then
				fail(503, "UpdateAsync gave up after too many conflicting writes")
			end
			local entry = store.entries[key]
			local stampBefore = store.stamps[key] or 0
			local current = entry and deepCopy(entry.value)
			local info = entry and makeKeyInfo(entry)
			call.transformCalls = (call.transformCalls or 0) + 1

			-- transform 은 별도 코루틴에서 돌려서 yield 를 잡아낸다(실제 Roblox 는 yield 를 오류로 취급)
			local thread = coroutine.create(transform)
			local packed = table.pack(coroutine.resume(thread, current, info))
			if not packed[1] then
				error(packed[2], 0)
			end
			if coroutine.status(thread) ~= "dead" then
				coroutine.close(thread)
				fail(503, "Can't yield in UpdateAsync transform function")
			end
			local newValue, userIds, metadata = packed[2], packed[3], packed[4]
			if newValue == nil then
				if backend.cancelReturns == "current" then
					-- transform 이 받은 복사본을 고쳤을 수 있으니 새로 복사해서 돌려준다
					return entry and deepCopy(entry.value), entry and makeKeyInfo(entry)
				end
				return nil, nil
			end
			checkNewValue(newValue, userIds, metadata)

			if backend._onRead ~= nil then
				backend._onRead(call)
			end
			if (store.stamps[key] or 0) == stampBefore then
				checkKeyThrottle(backend, self.name, key)
				local written = commit(backend, self.name, key, self.server, "UpdateAsync", newValue, userIds, metadata)
				cacheFill(self, key, written)
				return deepCopy(newValue), makeKeyInfo(written)
			end
			-- 읽은 뒤 다른 쓰기가 끼어들었다: 처음부터(다시 읽고 transform 을 다시 부른다)
		end
	end)
end

function Connection:RemoveAsync(key)
	return perform(self, "RemoveAsync", key, nil, function()
		local backend = self._backend
		local store = storeOf(backend, self.name)
		local entry = store.entries[key]
		if entry == nil then
			cacheFill(self, key, nil)
			return nil, nil
		end
		checkKeyThrottle(backend, self.name, key)
		store.entries[key] = nil
		store.stamps[key] = (store.stamps[key] or 0) + 1
		local now = backend.now()
		store.lastWrite[key] = now
		store.writes[key] = store.writes[key] or {}
		table.insert(store.writes[key], {
			server = self.server,
			op = "RemoveAsync",
			time = now,
			value = nil,
			userIds = {},
			metadata = {},
			version = string.format("%016d", store.stamps[key]),
		})
		cacheFill(self, key, nil)
		return deepCopy(entry.value), makeKeyInfo(entry)
	end)
end

----------------------------------------------------------------------
-- 백엔드 공개 API
----------------------------------------------------------------------

function FakeDataStore.newBackend(opts)
	opts = opts or {}
	assert(
		type(opts.now) == "function",
		"FakeDataStore.newBackend: opts.now(epoch 초를 돌려주는 함수)가 필요하다"
	)
	local cancelReturns = opts.cancelReturns or "nil"
	assert(cancelReturns == "nil" or cancelReturns == "current", "cancelReturns 는 'nil' 또는 'current'")
	return setmetatable({
		now = opts.now,
		sleep = opts.sleep,
		cancelReturns = cancelReturns,
		keyThrottleSeconds = opts.keyThrottleSeconds,
		calls = {},
		_stores = {},
		_connections = {},
		_rules = {},
		_predicates = {},
		_blocked = {},
		_latency = nil,
		_onRead = nil,
	}, Backend)
end

-- 서버 server 가 보는 저장소 name. 같은 (server, name) 은 같은 연결(같은 캐시)을 돌려준다.
function Backend:connect(server, name)
	assert(type(server) == "string" and type(name) == "string", "connect(server, name): 둘 다 문자열")
	self._connections[server] = self._connections[server] or {}
	local existing = self._connections[server][name]
	if existing ~= nil then
		return existing
	end
	storeOf(self, name)
	local connection = setmetatable({ server = server, name = name, _backend = self, _cache = {} }, Connection)
	self._connections[server][name] = connection
	return connection
end

local function parseOpArgs(op, count, ...)
	if type(op) == "number" then
		-- op 를 생략한 호출: (count, ...)
		return nil, op, count, ...
	end
	return op, count, ...
end

local function checkOp(op)
	if op ~= nil and not OPS[op] then
		error("알 수 없는 연산: " .. tostring(op), 3)
	end
end

function Backend:failNext(...)
	local op, count, message, server = parseOpArgs(...)
	checkOp(op)
	assert(type(count) == "number" and type(message) == "string", "failNext(op?, count, message, server?)")
	table.insert(self._rules, { op = op, remaining = count, message = message, server = server, afterWrite = false })
end

function Backend:failAfterWriteNext(...)
	local op, count, message, server = parseOpArgs(...)
	checkOp(op)
	assert(type(count) == "number" and type(message) == "string", "failAfterWriteNext(op?, count, message, server?)")
	table.insert(self._rules, { op = op, remaining = count, message = message, server = server, afterWrite = true })
end

function Backend:throttleNext(...)
	local op, count, server = parseOpArgs(...)
	checkOp(op)
	assert(type(count) == "number", "throttleNext(op?, count, server?)")
	table.insert(self._rules, { op = op, remaining = count, throttle = true, server = server, afterWrite = false })
end

function Backend:failWhen(predicate)
	if predicate == nil then
		self._predicates = {}
		return
	end
	table.insert(self._predicates, predicate)
end

function Backend:blockApi(server, blocked)
	self._blocked[server or "*"] = if blocked == nil then true else blocked
end

function Backend:setLatency(latency)
	if latency ~= nil and self.sleep == nil then
		error("setLatency 를 쓰려면 newBackend 에 opts.sleep 을 넘겨야 한다", 2)
	end
	self._latency = latency
end

function Backend:onRead(fn)
	self._onRead = fn
end

function Backend:clearInjections()
	self._rules = {}
	self._predicates = {}
	self._blocked = {}
	self._latency = nil
	self._onRead = nil
end

function Backend:poke(name, key, value, userIds)
	local store = storeOf(self, name)
	local now = self.now()
	local stamp = (store.stamps[key] or 0) + 1
	store.stamps[key] = stamp
	local old = store.entries[key]
	store.entries[key] = {
		value = deepCopy(value),
		userIds = deepCopy(userIds or {}),
		metadata = {},
		version = string.format("%016d", stamp),
		created = old and old.created or math.floor(now * 1000),
		updated = math.floor(now * 1000),
	}
end

function Backend:raw(name, key)
	local entry = storeOf(self, name).entries[key]
	return entry and deepCopy(entry.value)
end

function Backend:keyInfo(name, key)
	local entry = storeOf(self, name).entries[key]
	return entry and makeKeyInfo(entry)
end

function Backend:keys(name)
	local list = {}
	for key in storeOf(self, name).entries do
		table.insert(list, key)
	end
	table.sort(list)
	return list
end

function Backend:writes(name, key)
	return table.clone(storeOf(self, name).writes[key] or {})
end

function Backend:countCalls(op, server)
	local count = 0
	for _, call in self.calls do
		if (op == nil or call.op == op) and (server == nil or call.server == server) then
			count += 1
		end
	end
	return count
end

function Backend:clearHistory()
	table.clear(self.calls)
	for _, store in self._stores do
		store.writes = {}
	end
end

return FakeDataStore
