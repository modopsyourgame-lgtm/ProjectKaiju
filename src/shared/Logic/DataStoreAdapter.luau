--!strict
-- [순수] DataStore(GlobalDataStore 모양의 객체)를 DataSession 이 쓰는 어댑터로 감싼다 + 메모리 저장소(Studio 대체용).
-- Roblox 전역을 쓰지 않고 객체의 메서드(UpdateAsync/GetAsync)를 부르기만 하므로(오리 타이핑) Lune 에서 tests/support/FakeDataStore 로 그대로 시험한다.
-- 계약: docs/stages/stage-2a.md §3.4.
--
-- 공식 문서로 확인한 의미(2026-11-09, create.roblox.com/docs/reference/engine/classes/GlobalDataStore, DataStoreKeyInfo, cloud-services/data-stores):
--   · UpdateAsync(key, transform) — transform(current, keyInfo) 은 yield 할 수 없다. nil 을 돌려주면 쓰기가 취소되고 값은 그대로다.
--     transform 이 (새 값, userIds, metadata) 를 돌려줄 수 있다. "userIds/metadata 를 돌려주지 않으면 기존 값이 모두 지워진다" → 항상 기존 것을 합쳐서 돌려준다.
--   · keyInfo:GetUserIds() / keyInfo:GetMetadata() 로 기존 값을 읽는다. 키가 없으면 current 도 nil 이다(keyInfo 도 nil 일 수 있으니 방어한다).
--   · 취소했을 때 UpdateAsync 자체가 무엇을 돌려주는지는 문서에 없다 → 이 어댑터는 반환값에 의존하지 않고 변환 함수의 마지막 호출 결과를 직접 기록한다(D-039).
--   · 호출은 네트워크 호출이라 실패할 수 있다 → pcall 로 감싸 (false, 오류)로 돌려준다.
--   · GetAsync 는 서버 로컬에서 4초 캐시된다(문서: "Keys are cached locally for 4 seconds after the first read"). 세션 잠금 판정에는 쓰지 않고 UpdateAsync 만 쓴다.

local DataStoreAdapter = {}

export type UpdateResult = { Written: boolean, Value: any? }
export type Adapter = {
	update: (key: string, transform: (current: any?) -> any?, userIds: { number }) -> (boolean, any),
	get: (key: string) -> (boolean, any),
}

-- 순환 참조도 안전한 깊은 복사(메모리 저장소가 값을 넣고 뺄 때 참조를 공유하지 않으려고)
local function deepCopy(value: any, seen: { [any]: any }?): any
	if type(value) ~= "table" then
		return value
	end
	local visited = seen or {}
	local existing = visited[value]
	if existing ~= nil then
		return existing
	end
	local copy: { [any]: any } = {}
	visited[value] = copy
	for k, v in value do
		copy[deepCopy(k, visited)] = deepCopy(v, visited)
	end
	return copy
end

-- keyInfo 에서 기존 UserIds 를 읽는다(keyInfo 가 nil 이거나 메서드가 없거나 오류를 던지면 빈 배열)
local function readUserIds(keyInfo: any): { any }
	if keyInfo == nil then
		return {}
	end
	local ok, ids = pcall(function()
		return keyInfo:GetUserIds()
	end)
	if ok and type(ids) == "table" then
		return ids
	end
	return {}
end

local function readMetadata(keyInfo: any): { [any]: any }
	if keyInfo == nil then
		return {}
	end
	local ok, metadata = pcall(function()
		return keyInfo:GetMetadata()
	end)
	if ok and type(metadata) == "table" then
		return metadata
	end
	return {}
end

-- 기존 UserIds ∪ 인자 userIds(숫자만, 중복 제거, 기존 것이 앞)
local function mergeUserIds(existing: { any }, added: { any }): { number }
	local merged: { number } = {}
	local seen: { [number]: boolean } = {}
	for _, list in { existing, added } do
		for _, id in list do
			if type(id) == "number" and id == id and not seen[id] then
				seen[id] = true
				table.insert(merged, id)
			end
		end
	end
	return merged
end

-- globalStore: UpdateAsync / GetAsync 메서드를 가진 객체(진짜 GlobalDataStore, FakeDataStore, memory()).
--   update(key, transform, userIds):
--     1) 래퍼 함수 wrapped(current, keyInfo) 를 만든다: 결과 = transform(current)를 부르고 그 반환값을 지역 변수 last 에 기록한다(호출마다 덮어쓴다).
--        결과가 nil 이면 nil 반환(취소). 아니면 (결과, 합친 userIds, 메타데이터) — 합친 userIds = keyInfo 의 기존 UserIds ∪ 인자 userIds(중복 제거, 숫자만),
--        메타데이터 = keyInfo:GetMetadata() 그대로(없으면 빈 테이블). keyInfo 가 nil 이면 인자 userIds 와 빈 메타데이터.
--     2) pcall(globalStore.UpdateAsync, globalStore, key, wrapped). 오류면 (false, 오류값). 성공이면 (true, { Written = last ~= nil, Value = last }).
--     3) transform 이 오류를 던지면(규칙 위반) 그 오류가 UpdateAsync 를 통해 올라오므로 (false, 오류) 가 된다.
--   get(key): pcall(globalStore.GetAsync, globalStore, key) → (true, 값) 또는 (false, 오류값). 캐시를 피할 필요는 없다(프로브 용도).
function DataStoreAdapter.wrap(globalStore: any): Adapter
	local function update(key: string, transform: (current: any?) -> any?, userIds: { number }): (boolean, any)
		local last: any = nil
		local function wrapped(current: any, keyInfo: any): (any, { number }?, { [any]: any }?)
			local result = transform(current)
			last = result -- 호출마다 덮어쓴다: UpdateAsync 가 경쟁으로 transform 을 다시 부르면 마지막 호출의 결과만 남는다
			if result == nil then
				return nil
			end
			return result, mergeUserIds(readUserIds(keyInfo), userIds), readMetadata(keyInfo)
		end
		local ok, err = pcall(globalStore.UpdateAsync, globalStore, key, wrapped)
		if not ok then
			return false, err
		end
		return true, { Written = last ~= nil, Value = last }
	end

	local function get(key: string): (boolean, any)
		local ok, value = pcall(globalStore.GetAsync, globalStore, key)
		if not ok then
			return false, value
		end
		return true, value
	end

	return { update = update, get = get }
end

-- 동시 요청 제한: adapter 의 update/get 호출이 동시에 maxConcurrent 개를 넘지 않게 감싼다(넘으면 sleep(pollInterval)을 반복하며 자리가 날 때까지 기다린 뒤 호출).
-- 공식 문서: Set/Get 요청 큐가 각각 30개까지이고 가득 차면 요청이 버려진다 → 100명이 한꺼번에 저장해도 큐를 넘기지 않으려는 장치다(Config.Data.MaxConcurrentRequests).
-- 호출이 끝나면(성공·실패 모두) 자리를 반납한다. 래퍼는 오류를 던지지 않는다(안쪽 어댑터의 (ok, 값) 규약 그대로). 현재 사용 중인 개수를 시험할 수 있게 limiter.inFlight() 를 함께 돌려준다.
function DataStoreAdapter.limit(
	adapter: Adapter,
	maxConcurrent: number,
	sleep: (seconds: number) -> (),
	pollInterval: number
): (Adapter, { inFlight: () -> number })
	assert(
		type(maxConcurrent) == "number" and maxConcurrent >= 1,
		"DataStoreAdapter.limit: maxConcurrent 는 1 이상이어야 한다"
	)
	local inFlight = 0

	local function acquire()
		while inFlight >= maxConcurrent do
			sleep(pollInterval)
		end
		inFlight += 1
	end

	-- 안쪽 어댑터를 부르고 자리를 반납한다(안쪽이 오류를 던져도 반납하고 (false, 오류)로 바꾼다)
	local function through(call: () -> (boolean, any)): (boolean, any)
		acquire()
		local ok, first, second = pcall(call)
		inFlight -= 1
		if not ok then
			return false, first
		end
		return first, second
	end

	local limited: Adapter = {
		update = function(key, transform, userIds)
			return through(function()
				return adapter.update(key, transform, userIds)
			end)
		end,
		get = function(key)
			return through(function()
				return adapter.get(key)
			end)
		end,
	}
	return limited, {
		inFlight = function(): number
			return inFlight
		end,
	}
end

-- ■ 2b단계 추가(docs/stages/stage-2b.md §3.6, D-048): 프로필 저장소와 클랜 저장소가 DataStore 요청 큐(종류별 30)를 함께 쓰므로 동시 요청 제한을 **공유**해야 한다.
--   limit() 은 호출마다 새 카운터를 만들어서 공유할 수 없다 → 카운터(Gate)를 따로 만들어 여러 어댑터에 씌운다. limit() 은 그대로 둔다(2a 스펙·동작 불변).
--   newGate(maxConcurrent, sleep, pollInterval): Gate. maxConcurrent 는 1 이상(아니면 assert). 상태 = 현재 사용 중인 개수.
--   gated(adapter, gate): Adapter. limit() 과 같은 규칙(update/get 호출 전에 gate 자리가 날 때까지 sleep(pollInterval) 반복 후 자리 차지, 끝나면 성공·실패·오류와 무관하게 반납,
--     안쪽이 오류를 던져도 (false, 오류) 로 바꾼다)이되 카운터를 gate 와 공유한다. 같은 gate 를 씌운 어댑터들의 동시 호출 합이 maxConcurrent 를 넘지 않는다.
export type Gate = { inFlight: () -> number, acquire: () -> (), release: () -> () }

function DataStoreAdapter.newGate(maxConcurrent: number, sleep: (seconds: number) -> (), pollInterval: number): Gate
	assert(
		type(maxConcurrent) == "number" and maxConcurrent >= 1,
		"DataStoreAdapter.newGate: maxConcurrent 는 1 이상이어야 한다"
	)
	local inFlight = 0
	return {
		inFlight = function(): number
			return inFlight
		end,
		acquire = function()
			while inFlight >= maxConcurrent do
				sleep(pollInterval)
			end
			inFlight += 1
		end,
		release = function()
			assert(inFlight > 0, "DataStoreAdapter.gate: acquire 하지 않은 자리를 반납했다")
			inFlight -= 1
		end,
	}
end

function DataStoreAdapter.gated(adapter: Adapter, gate: Gate): Adapter
	-- 안쪽 어댑터를 부르고 자리를 반납한다(안쪽이 오류를 던져도 반납하고 (false, 오류)로 바꾼다)
	local function through(call: () -> (boolean, any)): (boolean, any)
		gate.acquire()
		local ok, first, second = pcall(call)
		gate.release()
		if not ok then
			return false, first
		end
		return first, second
	end

	return {
		update = function(key, transform, userIds)
			return through(function()
				return adapter.update(key, transform, userIds)
			end)
		end,
		get = function(key)
			return through(function()
				return adapter.get(key)
			end)
		end,
	}
end

-- 메모리 저장소: GlobalDataStore 의 필요한 부분(GetAsync/SetAsync/UpdateAsync/RemoveAsync, 같은 의미)을 흉내 내는 객체.
-- Studio 에서 DataStore API 접근이 막혀 있을 때만(DataService 가 판단) 대체용으로 쓴다. 값은 저장/조회 때 깊은 복사한다(참조 공유 금지).
--   UpdateAsync(key, transform): transform(현재값 또는 nil, keyInfo 또는 nil) 을 한 번 부른다. nil 반환 = 취소(저장소 그대로, 반환 nil, nil). 아니면 저장하고 (새 값, keyInfo) 반환.
--   keyInfo = { GetUserIds = function() -> {number}, GetMetadata = function() -> {} } 형태의 표(마지막 쓰기의 값).
--   transform 이 오류를 던지면 오류를 그대로 전파한다(어댑터가 pcall 로 잡는다). 별도의 지연·오류 주입은 없다(그런 시험은 tests/support/FakeDataStore).
function DataStoreAdapter.memory(): any
	local entries: { [string]: { Value: any, UserIds: { any }, Metadata: { [any]: any }, Version: number } } = {}
	local versionCounter = 0
	local store = {}

	local function keyInfoOf(entry: { Value: any, UserIds: { any }, Metadata: { [any]: any }, Version: number }): any
		local userIds = deepCopy(entry.UserIds)
		local metadata = deepCopy(entry.Metadata)
		return {
			Version = tostring(entry.Version),
			GetUserIds = function(): { any }
				return deepCopy(userIds)
			end,
			GetMetadata = function(): { [any]: any }
				return deepCopy(metadata)
			end,
		}
	end

	local function checkKey(key: any)
		if type(key) ~= "string" or key == "" then
			error("메모리 저장소: 키는 비어 있지 않은 문자열이어야 한다", 3)
		end
	end

	local function put(key: string, value: any, userIds: { any }?, metadata: { [any]: any }?): any
		versionCounter += 1
		local entry = {
			Value = deepCopy(value),
			UserIds = deepCopy(userIds or {}),
			Metadata = deepCopy(metadata or {}),
			Version = versionCounter,
		}
		entries[key] = entry
		return entry
	end

	function store.GetAsync(_self: any, key: string): (any, any)
		checkKey(key)
		local entry = entries[key]
		if entry == nil then
			return nil, nil
		end
		return deepCopy(entry.Value), keyInfoOf(entry)
	end

	function store.SetAsync(_self: any, key: string, value: any, userIds: { any }?, _options: any): string
		checkKey(key)
		if value == nil then
			error("메모리 저장소: SetAsync 의 값은 nil 일 수 없다", 2)
		end
		return tostring(put(key, value, userIds, nil).Version)
	end

	function store.UpdateAsync(
		_self: any,
		key: string,
		transform: (any, any) -> (any, { any }?, { [any]: any }?)
	): (any, any)
		checkKey(key)
		if type(transform) ~= "function" then
			error("메모리 저장소: UpdateAsync 의 transform 은 함수여야 한다", 2)
		end
		local entry = entries[key]
		local newValue, userIds, metadata
		if entry == nil then
			newValue, userIds, metadata = transform(nil, nil)
		else
			newValue, userIds, metadata = transform(deepCopy(entry.Value), keyInfoOf(entry))
		end
		if newValue == nil then
			return nil, nil -- 취소: 저장소는 그대로
		end
		local written = put(key, newValue, userIds, metadata) -- userIds·metadata 를 안 돌려주면 지워진다(실제 의미)
		return deepCopy(newValue), keyInfoOf(written)
	end

	function store.RemoveAsync(_self: any, key: string): (any, any)
		checkKey(key)
		local entry = entries[key]
		if entry == nil then
			return nil, nil
		end
		entries[key] = nil
		return deepCopy(entry.Value), keyInfoOf(entry)
	end

	return store
end

return DataStoreAdapter
