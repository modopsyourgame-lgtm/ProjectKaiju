--!strict
-- [서버 서비스 · Priority 10] DataService: 플레이어 프로필의 불러오기 · 자동 저장 · 해제 · 종료 저장과 "프로필을 바꾸는 유일한 창구"(mutate).
-- 계약: docs/stages/stage-2a.md §3.9, §7. 규칙(세션 잠금, 재시도, 저장 시점, 스키마)은 전부 순수 모듈
-- (Logic/DataSession · SaveScheduler · DataStoreAdapter · ProfileSchema)이 하고, 이 파일은 얇은 연결부다:
-- Roblox 이벤트(PlayerAdded · PlayerRemoving · Heartbeat · BindToClose) ↔ 순수 규칙 호출 + 결과 적용(Kick · 시그널 · 로그).
--
-- [핵심 불변식]
--   1) 프로필(Profile 테이블)은 이 파일 밖으로 나가지 않는다. 다른 코드는 mutate(변경) · query(읽기) · getProfileCopy(복사본)만 쓴다(D-030).
--   2) mutate 의 fn 은 yield 하지 않는 하나의 동기 구간이다(검사 → 변경이 끊기지 않아야 같은 틱의 이중 구매 같은 경쟁이 없다).
--   3) 상태가 Loaded 가 아닌 세션은 어떤 쓰기도 하지 않는다(불러오기 실패 · 잠금 상실 때 기존 데이터를 기본값으로 덮어쓰지 않으려고, D-031).
--   4) 라이브 서버에서는 어떤 경우에도 메모리 저장소로 대체하지 않는다. 대체는 Studio 에서 DataStore API 접근이 막혔을 때만이다(D-033).
--   5) Init 에는 yield 가 없다. 저장소 준비(Studio 프로브)와 이미 접속한 플레이어 불러오기는 Start 에서 한다.
--   6) DataStore 요청 큐(종류별 30)는 프로필 저장소와 다른 저장소(2b: 클랜)가 함께 쓰므로 동시 요청 제한(gate)을 하나로 공유한다.
--      다른 서비스가 저장소가 필요하면 DataStoreService 를 직접 만지지 않고 DataService.openStore 로 얻는다(D-048).
--
-- DataStore 는 이 서비스(+ 어댑터)만 부른다. 다른 서비스가 프로필을 직접 고치거나 저장소를 부르지 않는지는
-- tests/unit/data/profile_write_window.spec 이 소스 텍스트로 검사한다.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local DataSession = require(Shared:WaitForChild("Logic"):WaitForChild("DataSession"))
local DataStoreAdapter = require(Shared:WaitForChild("Logic"):WaitForChild("DataStoreAdapter"))
local ProfileSchema = require(Shared:WaitForChild("Logic"):WaitForChild("ProfileSchema"))
local SaveScheduler = require(Shared:WaitForChild("Logic"):WaitForChild("SaveScheduler"))
local Janitor = require(Shared:WaitForChild("Util"):WaitForChild("Janitor"))
local Log = require(Shared:WaitForChild("Util"):WaitForChild("Log"))
local Signal = require(Shared:WaitForChild("Util"):WaitForChild("Signal"))
local TableUtil = require(Shared:WaitForChild("Util"):WaitForChild("TableUtil"))
local Validate = require(Shared:WaitForChild("Util"):WaitForChild("Validate"))

type Context = {
	Config: any,
	Services: { [string]: any },
}

type Profile = ProfileSchema.Profile

export type MutateOptions = {
	Reason: string?, -- ProfileChanged 와 로그에 남는 이유(기본 "Mutate")
	Priority: boolean?, -- true 면 우선 저장(구매처럼 잃으면 안 되는 변경). 기본 false(주기 저장)
	Transactional: boolean?, -- 기본 true: fn 이 오류를 던지면 프로필을 변경 전 복사본으로 되돌린다. false 면 되돌리지 않는다(복사 비용 절약)
}

-- 플레이어 한 명의 저장 기록. 이 테이블과 Profile 은 이 파일 밖으로 나가지 않는다.
type Record = {
	Player: Player,
	UserId: number,
	Name: string, -- 로그용(나간 뒤에도 쓸 수 있게 미리 복사)
	State: string,
	Session: DataSession.Session?,
	Profile: Profile?, -- 살아 있는(변경되는) 프로필. Loaded 일 때만 있다
	Scheduler: SaveScheduler.State?,
	Mutating: boolean, -- mutate 의 fn 이 실행 중인가(중첩 호출 거절용)
	Leaving: boolean, -- 서버를 나가는 중인가(PlayerRemoving 이후)
	Busy: number, -- 진행 중인 백그라운드 작업 수(불러오기 · 저장 · 해제 · abandon)
	ReleaseStarted: boolean,
	Done: boolean, -- 모든 작업이 끝나 정리됐는가(같은 UserId 의 재접속이 기다리는 신호)
	Previous: Record?, -- 같은 UserId 의 직전 기록(그것이 해제 중이면 끝나길 기다린다)
}

local DataService = {}
DataService.Name = "DataService"
DataService.Priority = 10

-- 상태: None(기록 없음) → Loading → Loaded → Released(해제 시작~끝) / Failed(불러오기 실패 · 잠금 상실)
DataService.State = table.freeze({
	None = "None",
	Loading = "Loading",
	Loaded = "Loaded",
	Failed = "Failed",
	Released = "Released",
})

-- 시그널은 모듈 로드 시점에 만들어 둔다(다른 서비스가 Init 에서 바로 :Connect 해도 된다). 핸들러는 Signal 이 task.spawn 으로 실행한다.
--   ProfileLoaded:    :Connect(function(player: Player, info: { WasNew: boolean, Stole: boolean, Sessions: number }) end)   불러오기 성공 직후(상태 Loaded)
--   ProfileChanged:   :Connect(function(player: Player, reason: string) end)       mutate 가 changed == true 로 끝난 직후
--   ProfileReleasing: :Connect(function(player: Player) end)                        해제 저장 직전(상태는 아직 Loaded). 핸들러는 yield 하기 전에 mutate 를 끝낼 것
--   LoadFailed:       :Connect(function(player: Player, code: string) end)          불러오기 최종 실패(Kick 직전). code = Locked / StoreError / ApiDisabled / Fatal
DataService.ProfileLoaded = Signal.new()
DataService.ProfileChanged = Signal.new()
DataService.ProfileReleasing = Signal.new()
DataService.LoadFailed = Signal.new()

local STATE = DataService.State
local STORE_PENDING = "Pending"
local STORE_DATASTORE = "DataStore"
local STORE_MEMORY = "Memory"
local USER_ID_MAX_DIGITS = 20 -- UserId 를 키에 붙일 때의 최대 자릿수(여유 있게 잡은 길이 검사용 구조 상수)

local cfg = Config.Data
local strings = Config.Strings.Data

local records: { [Player]: Record } = {}
local activeByUser: { [number]: Record } = {} -- UserId → 가장 최근 기록(재접속이 이전 해제를 기다리는 데 쓴다)
local adapter: DataSession.Adapter? = nil
local storeMode = STORE_PENDING
local openedStores: { [string]: DataSession.Adapter } = {} -- 저장소 이름(접미사 포함) → 어댑터(openStore 캐시)
local memoryStores: { [string]: any } = {} -- Studio 메모리 대체 모드에서 이름별로 한 번 만든 메모리 저장소
local cachedJobId: string? = nil
local tickElapsed = 0
local bindToCloseRegistered = false
local janitor = Janitor.new() -- 서비스 수명 동안 유지되는 연결(Init 을 다시 불러도 겹치지 않게 모아 둔다)

----------------------------------------------------------------------
-- 작은 도우미
----------------------------------------------------------------------

local function sleep(seconds: number)
	task.wait(seconds)
end

-- 프로필 저장소와 openStore 가 연 모든 저장소가 함께 쓰는 동시 요청 제한(D-048). 모듈 로드 때 한 번 만든다.
local gate = DataStoreAdapter.newGate(cfg.MaxConcurrentRequests, sleep, cfg.BusyPollInterval)

-- 저장 시계(epoch 초). 서버 간 비교가 가능해야 하는 잠금 시각에만 쓴다.
local function nowEpoch(): number
	return os.time()
end

-- [0, 1) 난수. 재시도 지터 · 첫 주기 저장 흩뜨리기 전용이라(서버들이 같은 순간에 몰리지 않게) 게임플레이 난수(Util/Rng)와 무관하다.
local function randomUnit(): number
	return math.random()
end

local function newGuid(): string
	return game:GetService("HttpService"):GenerateGUID(false)
end

-- 서버 식별자. Studio 는 game.JobId 가 빈 문자열이라 무작위 GUID 를 한 번 만들어 서버 수명 동안 쓴다(D-040).
local function serverJobId(): string
	local existing = cachedJobId
	if existing ~= nil then
		return existing
	end
	local id: string = game.JobId
	if id == "" then
		id = newGuid()
	end
	cachedJobId = id
	return id
end

-- 플레이어가 나가는 중이거나 이미 나갔는가
local function isGone(record: Record): boolean
	return record.Leaving or record.Player.Parent ~= Players
end

-- DataSession 의 로그(level, message)를 프로젝트 로그로 보낸다. message 안의 % 가 서식으로 해석되지 않게 %s 로 넘긴다.
local function forwardLog(name: string, level: string, message: string)
	if level == "Debug" then
		Log.debug("Data", "%s: %s", name, message)
	elseif level == "Info" then
		Log.info("Data", "%s: %s", name, message)
	elseif level == "Warn" then
		Log.warn("Data", "%s: %s", name, message)
	else
		Log.error("Data", "%s: %s", name, message)
	end
end

local function kickPlayer(record: Record, message: string)
	if isGone(record) then
		return
	end
	local ok, err = pcall(record.Player.Kick, record.Player, message)
	if not ok then
		Log.warn("Data", "%s Kick 실패: %s", record.Name, tostring(err))
	end
end

-- 모든 작업이 끝난 기록을 정리한다(나가는 중이고, 진행 중인 작업이 없고, 종결 상태일 때만).
local function trySettle(record: Record)
	if record.Done or not record.Leaving or record.Busy > 0 then
		return
	end
	if record.State == STATE.Loaded or record.State == STATE.Loading then
		return
	end
	record.Done = true
	if records[record.Player] == record then
		records[record.Player] = nil
	end
	if activeByUser[record.UserId] == record then
		activeByUser[record.UserId] = nil
	end
	record.Session = nil
	record.Profile = nil
	record.Scheduler = nil
	record.Previous = nil
end

-- 백그라운드 작업 하나를 별도 스레드로 시작한다. 진행 중인 작업 수(Busy)를 세서 BindToClose 와 재접속 대기가 끝을 알 수 있게 한다.
-- 예기치 않은 오류는 로그로 남기고(onError 가 있으면 그것도 부른다) 삼키지 않는다.
local function runTracked(record: Record, label: string, work: () -> (), onError: ((err: string) -> ())?)
	record.Busy += 1
	task.spawn(function()
		local ok, err = xpcall(work, debug.traceback)
		if not ok then
			Log.error("Data", "%s %s 중 예기치 않은 오류: %s", record.Name, label, tostring(err))
			if onError ~= nil then
				onError(tostring(err))
			end
		end
		record.Busy -= 1
		trySettle(record)
	end)
end

----------------------------------------------------------------------
-- 저장소 준비(Start): 어댑터 만들기 + Studio 프로브
----------------------------------------------------------------------

-- DataStore 를 얻지 못했을 때(라이브에서는 대체하지 않는다): 모든 호출이 같은 오류로 실패하는 어댑터. 불러오기 실패 → Kick 으로 이어진다.
local function unavailableAdapter(message: string): DataSession.Adapter
	return {
		update = function(_key: string, _transform: (current: any?) -> any?, _userIds: { number }): (boolean, any)
			return false, message
		end,
		get = function(_key: string): (boolean, any)
			return false, message
		end,
	}
end

-- 공유 gate 로 감싼다(프로필 어댑터·openStore 어댑터가 같은 동시 요청 제한을 쓴다).
local function limited(base: DataSession.Adapter): DataSession.Adapter
	return DataStoreAdapter.gated(base, gate)
end

local function prepareStore()
	if storeMode ~= STORE_PENDING then
		return
	end
	local studio = RunService:IsStudio()
	local storeName: string = cfg.StoreName .. (if studio then cfg.StudioStoreSuffix else "")

	local gotStore, storeOrError = pcall(function()
		return game:GetService("DataStoreService"):GetDataStore(storeName)
	end)
	local active: DataSession.Adapter
	if gotStore then
		active = limited(DataStoreAdapter.wrap(storeOrError))
	else
		active = unavailableAdapter(tostring(storeOrError))
	end

	local mode = STORE_DATASTORE
	if studio then
		-- Studio 에서만 API 접근 가능 여부를 확인한다(읽기 한 번). 라이브 서버는 프로브도 하지 않는다: 실패는 곧 불러오기 실패다.
		local probeOk, probeError = active.get(cfg.ProbeKey)
		if not probeOk then
			if DataSession.classifyError(probeError) == "ApiDisabled" then
				if cfg.StudioMemoryFallback then
					active = limited(DataStoreAdapter.wrap(DataStoreAdapter.memory()))
					mode = STORE_MEMORY
					Log.warn(
						"Data",
						"Studio 에서 DataStore API 에 접근할 수 없어 메모리 저장소로 대체한다(저장은 이 Studio 실행 동안만 유지된다). "
							.. "실제 저장소를 쓰려면 게임을 게시한 뒤 File > Experience Settings > Security 에서 "
							.. "'Enable Studio Access to API Services' 를 켜세요. 원인: %s",
						tostring(probeError)
					)
				else
					Log.warn(
						"Data",
						"Studio 에서 DataStore API 에 접근할 수 없고 메모리 대체가 꺼져 있어 접속한 플레이어의 불러오기가 실패한다. 원인: %s",
						tostring(probeError)
					)
				end
			else
				Log.warn(
					"Data",
					"Studio 저장소 프로브가 실패했지만 계속 진행한다(불러오기에서 다시 시도): %s",
					tostring(probeError)
				)
			end
		end
	end

	adapter = active
	storeMode = mode
	if gotStore then
		openedStores[storeName] = active -- 같은 이름을 openStore 로 다시 열면 이 어댑터를 그대로 돌려준다
	end
	Log.info("Data", "저장소 준비 완료: %s (이름 %s)", mode, storeName)
end

-- 다른 서비스(2b: ClanService)가 쓸 저장소를 연다(yield 가능). 프로필 저장소와 같은 공유 gate 를 씌워 동시 요청 합계가 MaxConcurrentRequests 를 넘지 않게 한다(D-048).
--   · prepareStore(Studio 프로브)가 끝날 때까지(getStoreMode() ~= "Pending") 기다린다.
--   · 이름 = baseName .. (Studio 면 studioSuffix). 같은 이름은 한 번만 열고 캐시한다.
--   · 모드 "DataStore": 진짜 DataStore. GetDataStore 가 오류를 던지면 모든 호출이 같은 오류로 실패하는 어댑터를 돌려준다(라이브에서는 메모리로 대체하지 않는다, 캐시하지 않아 다음 호출이 다시 시도한다).
--   · 모드 "Memory": Studio 에서 DataStore API 접근이 막혀 프로필 저장소가 메모리로 대체된 경우에만. 이름별로 메모리 저장소를 한 번 만든다.
-- 반환: (어댑터, "DataStore" | "Memory")
function DataService.openStore(baseName: string, studioSuffix: string): (DataSession.Adapter, string)
	while storeMode == STORE_PENDING do
		task.wait(cfg.BusyPollInterval)
	end
	local mode = storeMode
	local name: string = baseName .. (if RunService:IsStudio() then studioSuffix else "")
	local existing = openedStores[name]
	if existing ~= nil then
		return existing, mode
	end

	local opened: DataSession.Adapter
	if mode == STORE_MEMORY then
		local memory = memoryStores[name]
		if memory == nil then
			memory = DataStoreAdapter.memory()
			memoryStores[name] = memory
		end
		opened = limited(DataStoreAdapter.wrap(memory))
	else
		local gotStore, storeOrError = pcall(function()
			return game:GetService("DataStoreService"):GetDataStore(name)
		end)
		if not gotStore then
			Log.error(
				"Data",
				"저장소 %s 를 열지 못했다(모든 호출이 실패한다): %s",
				name,
				tostring(storeOrError)
			)
			return unavailableAdapter(tostring(storeOrError)), mode
		end
		opened = limited(DataStoreAdapter.wrap(storeOrError))
	end
	openedStores[name] = opened
	Log.info("Data", "저장소 열림: %s (%s)", name, mode)
	return opened, mode
end

----------------------------------------------------------------------
-- 불러오기
----------------------------------------------------------------------

local function newSession(record: Record, active: DataSession.Adapter): DataSession.Session
	-- 삭제 요청(UserIds)에는 실제 계정 ID 만 붙인다. Studio 시험 계정의 음수·0 ID 는 실제 계정과 겹칠 수 있어서 붙이지 않는다.
	local userIds: { number } = {}
	if Validate.userId(record.UserId) then
		table.insert(userIds, record.UserId)
	end
	return DataSession.new({
		Config = cfg,
		Adapter = active,
		Schema = ProfileSchema,
		Key = cfg.KeyPrefix .. tostring(record.UserId),
		UserIds = userIds,
		JobId = serverJobId(),
		SessionId = newGuid(),
		MaxBalance = Config.Points.MaxBalance,
		Now = nowEpoch,
		Sleep = sleep,
		Random = randomUnit,
		ShouldCancel = function(): boolean
			return isGone(record)
		end,
		Log = function(level: string, message: string)
			forwardLog(record.Name, level, message)
		end,
	})
end

-- 저장소가 준비될 때까지(Studio 프로브 포함) 기다린다. 기다리는 동안 플레이어가 나가면 false.
local function waitForStore(record: Record): boolean
	while storeMode == STORE_PENDING do
		if isGone(record) then
			return false
		end
		task.wait(cfg.BusyPollInterval)
	end
	return true
end

-- 같은 UserId 의 이전 기록이 나가는 중이면(해제 저장이 아직 진행 중) 끝나길 기다린다(최대 LoadMaxWait).
-- 기다리지 않으면 새 세션이 이전 세션의 신선한 잠금을 만나 LockRetryInterval 단위로 더 오래 기다리게 된다.
local function waitForPreviousSession(record: Record)
	local previous = record.Previous
	record.Previous = nil
	if previous == nil or not previous.Leaving then
		return
	end
	local startedAt = os.clock()
	while not previous.Done and os.clock() - startedAt < cfg.LoadMaxWait and not isGone(record) do
		task.wait(cfg.BusyPollInterval)
	end
	if not previous.Done then
		Log.warn(
			"Data",
			"%s: 이전 세션의 정리가 끝나지 않았지만 불러오기를 계속한다(세션 잠금 규칙에 맡긴다)",
			record.Name
		)
	end
end

-- DataSession.LoadResult.Report 의 복구 내역을 운영자가 볼 수 있게 남긴다.
local function logReport(record: Record, report: any)
	if type(report) ~= "table" then
		return
	end
	if type(report.Repaired) == "table" and #report.Repaired > 0 then
		Log.warn(
			"Data",
			"%s 프로필의 손상된 값을 안전한 값으로 대체했다(원본은 Recovered 에 보존): %s",
			record.Name,
			table.concat(report.Repaired, ", ")
		)
	end
	if report.FutureVersion == true then
		Log.warn(
			"Data",
			"%s 프로필은 더 새로운 버전의 서버가 쓴 데이터다(다운그레이드하지 않고 그대로 보존한다)",
			record.Name
		)
	end
	if type(report.RecoveredDropped) == "number" and report.RecoveredDropped > 0 then
		Log.warn(
			"Data",
			"%s 프로필: Recovered 보존 한도 때문에 %d 항목을 남기지 못했다",
			record.Name,
			report.RecoveredDropped
		)
	end
end

-- 불러오기 성공: 프로필을 채택하고(접속 횟수 · 마지막 접속 시각) 상태를 Loaded 로 바꾼 뒤 ProfileLoaded 를 발화한다.
-- 프로필 수정은 이 로드 직후에만 직접 한다(아직 아무도 이 프로필을 볼 수 없다). 그 뒤의 모든 변경은 mutate 로만 한다.
local function adoptProfile(record: Record, result: DataSession.LoadResult)
	local profile: Profile = result.Profile
	profile.Stats.Sessions += 1
	profile.Stats.LastSeenAt = nowEpoch()

	local scheduler = SaveScheduler.new(cfg, os.clock(), randomUnit())
	SaveScheduler.markDirty(scheduler) -- 접속 횟수·마지막 접속 시각이 바뀌었다(다음 주기 저장에 실린다)
	record.Profile = profile
	record.Scheduler = scheduler
	record.State = STATE.Loaded

	Log.info(
		"Data",
		"%s 프로필 불러옴(신규=%s, 잠금 탈취=%s, 접속 %d회, 시도 %d회)",
		record.Name,
		tostring(result.WasNew),
		tostring(result.Stole),
		profile.Stats.Sessions,
		result.Attempts
	)
	logReport(record, result.Report)
	DataService.ProfileLoaded:Fire(record.Player, {
		WasNew = result.WasNew,
		Stole = result.Stole,
		Sessions = profile.Stats.Sessions,
	})
end

-- 불러오기 최종 실패: 상태 Failed, LoadFailed, 한국어 안내와 함께 Kick(사용자가 먼저 안내를 받게 abandon 보다 앞선다).
-- 응답이 유실돼서 잠금을 얻었을 수도 있는 StoreError 만 abandon 으로 잠금을 풀어 준다(프로필 데이터는 건드리지 않는다).
local function failLoad(record: Record, session: DataSession.Session?, code: string, message: string?)
	record.State = STATE.Failed
	Log.error("Data", "%s 프로필 불러오기 실패(%s): %s", record.Name, code, tostring(message))
	if not isGone(record) then
		DataService.LoadFailed:Fire(record.Player, code)
		local kickKey = "Kick" .. code
		local text = strings[kickKey]
		if type(text) ~= "string" then
			text = strings.KickStoreError
		end
		kickPlayer(record, text)
	end
	if session ~= nil and code == "StoreError" then
		local abandoned = session:abandon()
		if not abandoned.Ok then
			Log.warn("Data", "%s 잠금 정리(abandon) 실패: %s", record.Name, tostring(abandoned.Message))
		end
	end
end

-- 불러오는 도중에 나갔는데 이미 잠금을 얻었다: 프로필 그대로 해제 저장으로 잠금을 풀어 준다.
local function releaseAcquiredAfterLeaving(record: Record, session: DataSession.Session, profile: Profile)
	record.State = STATE.Released
	local released = session:release(profile)
	if not released.Ok then
		Log.warn(
			"Data",
			"%s 로딩 중 이탈 뒤 잠금 해제 실패(%s): %s",
			record.Name,
			released.Code,
			tostring(released.Message)
		)
	end
end

local function runLoad(record: Record)
	if not waitForStore(record) then
		record.State = STATE.Released
		return
	end
	waitForPreviousSession(record)
	if isGone(record) then
		record.State = STATE.Released
		return
	end
	local active = adapter
	if active == nil then
		error("DataService: 저장소 어댑터가 준비되지 않았다")
	end

	local session = newSession(record, active)
	record.Session = session
	local result = session:load()

	if result.Ok and result.Profile ~= nil then
		if isGone(record) then
			releaseAcquiredAfterLeaving(record, session, result.Profile)
		else
			adoptProfile(record, result)
		end
	elseif result.Code == "Cancelled" then
		-- 세션이 이미 잠금 정리까지 했다(DataSession.load 규칙)
		record.State = STATE.Released
	else
		failLoad(record, session, result.Code, result.Message)
	end
end

local function beginLoad(player: Player)
	if records[player] ~= nil or player.Parent ~= Players then
		return
	end
	local record: Record = {
		Player = player,
		UserId = player.UserId,
		Name = player.Name,
		State = STATE.Loading,
		Session = nil,
		Profile = nil,
		Scheduler = nil,
		Mutating = false,
		Leaving = false,
		Busy = 0,
		ReleaseStarted = false,
		Done = false,
		Previous = activeByUser[player.UserId],
	}
	records[player] = record
	activeByUser[record.UserId] = record
	runTracked(record, "불러오기", function()
		runLoad(record)
	end, function(err: string)
		-- 불러오는 중에 예기치 않은 오류: 플레이어가 영원히 Loading 에 갇히지 않게 실패로 처리한다
		if record.State == STATE.Loading then
			failLoad(record, record.Session, "StoreError", err)
		end
	end)
end

----------------------------------------------------------------------
-- 저장(주기 · 우선 · saveNow)
----------------------------------------------------------------------

-- 저장 결과를 처리한다. 잠금 상실은 더 쓰지 않고 내보낸다. 크기 초과 · 직렬화 불가는 쓰지 않고 오류를 남긴다(Kick 하지 않는다).
-- 일시 실패(StoreError 등)는 상태를 유지한다: SaveScheduler 가 Dirty 를 되돌려서 다음 시도에 다시 실린다.
local function handleSaveResult(record: Record, result: DataSession.SaveResult)
	if result.Ok then
		return
	end
	local code = result.Code
	if code == "LockLost" then
		if record.State == STATE.Loaded then
			record.State = STATE.Failed
			record.Profile = nil
			Log.error(
				"Data",
				"%s 저장 중 세션 잠금을 잃었다(다른 서버가 같은 계정을 불러왔다). 더 쓰지 않고 내보낸다",
				record.Name
			)
			kickPlayer(record, strings.KickLockLost)
		end
	elseif code == "TooLarge" then
		Log.error(
			"Data",
			"%s 프로필이 너무 커서 저장하지 않았다(MaxProfileBytes %d). Kick 하지 않고 다음 주기에 다시 확인한다",
			record.Name,
			cfg.MaxProfileBytes
		)
	elseif code == "Invalid" then
		Log.error(
			"Data",
			"%s 프로필에 직렬화할 수 없는 값이 있어 저장하지 않았다: %s",
			record.Name,
			tostring(result.Message)
		)
	elseif code == "Busy" or code == "NotLoaded" or code == "Superseded" then
		-- Superseded: 해제가 끼어들어 재시도를 멈춘 정상 경로(해제가 최신 스냅샷을 쓴다)
		Log.debug("Data", "%s 저장을 건너뜀(%s)", record.Name, code)
	else
		Log.warn("Data", "%s 저장 실패(%s): %s", record.Name, code, tostring(result.Message))
	end
end

-- 스냅샷(호출 시점의 깊은 복사)을 만들어 session:save 로 쓴다. yield. 스케줄러에는 시작과 끝을 알린다.
local function doSave(record: Record): DataSession.SaveResult?
	local session = record.Session
	local scheduler = record.Scheduler
	local profile = record.Profile
	if record.State ~= STATE.Loaded or session == nil or scheduler == nil or profile == nil then
		return nil
	end
	local snapshot = TableUtil.deepCopy(profile)
	SaveScheduler.onWriteStarted(cfg, scheduler, os.clock())
	local ok, result = xpcall(function()
		return session:save(snapshot)
	end, debug.traceback)
	if not ok then
		SaveScheduler.onWriteFinished(cfg, scheduler, os.clock(), false)
		Log.error("Data", "%s 저장 중 예기치 않은 오류: %s", record.Name, tostring(result))
		return nil
	end
	local saved: DataSession.SaveResult = result
	-- TooLarge/Invalid 는 재시도해도 같은 결과라 성공으로 끝내 짧은 주기 재시도·로그 반복을 막는다(다음 주기 저장에서 다시 확인).
	local finishedOk = saved.Ok or saved.Code == "TooLarge" or saved.Code == "Invalid"
	SaveScheduler.onWriteFinished(cfg, scheduler, os.clock(), finishedOk)
	handleSaveResult(record, saved)
	return saved
end

local function startSave(record: Record)
	runTracked(record, "저장", function()
		doSave(record)
	end, nil)
end

----------------------------------------------------------------------
-- 해제(PlayerRemoving · BindToClose)
----------------------------------------------------------------------

-- 해제 저장을 시작한다(이중 시작 무해). 상태가 Loaded 일 때만 의미가 있다.
-- ProfileReleasing 핸들러가 mutate 를 끝낸 뒤(발화는 첫 yield 까지 동기) 마지막 스냅샷을 뜨고, 그 직후 상태를 Released 로 바꾼다.
local function startRelease(record: Record, deadline: number?)
	if record.ReleaseStarted or record.State ~= STATE.Loaded then
		return
	end
	record.ReleaseStarted = true
	DataService.ProfileReleasing:Fire(record.Player)

	local session = record.Session
	local profile = record.Profile
	if session == nil or profile == nil or record.State ~= STATE.Loaded then
		return
	end
	local snapshot = TableUtil.deepCopy(profile)
	record.State = STATE.Released
	record.Profile = nil
	record.Scheduler = nil

	runTracked(record, "해제 저장", function()
		local options: { Deadline: number? }? = nil
		if deadline ~= nil then
			options = { Deadline = deadline }
		end
		local result = session:release(snapshot, options)
		if not result.Ok then
			-- 서버가 곧 사라지므로 할 수 있는 것은 로그뿐이다(잠금은 LockTimeout 뒤 만료된다)
			Log.warn("Data", "%s 해제 저장 실패(%s): %s", record.Name, result.Code, tostring(result.Message))
		else
			Log.debug("Data", "%s 해제 저장 완료(건너뜀=%s)", record.Name, tostring(result.Skipped))
		end
	end, nil)
end

local function onPlayerRemoving(player: Player)
	local record = records[player]
	if record == nil then
		return
	end
	record.Leaving = true
	if record.State == STATE.Loaded then
		startRelease(record, nil)
	end
	-- Loading: runLoad 가 ShouldCancel 로 알아채고 정리한다. Failed·Released: 쓸 것이 없다(진행 중인 작업이 끝나면 정리).
	trySettle(record)
end

-- 서버 종료: 모든 Loaded 세션을 병렬로 해제 저장한다(동시 요청은 어댑터가 MaxConcurrentRequests 로 제한).
-- 공식 한도(30초)보다 작은 BindToCloseBudget 안에서 끝나지 않으면 남은 것은 로그만 남기고 돌아간다(잠금은 LockTimeout 뒤 만료).
local function onBindToClose()
	local startedAt = os.clock()
	local deadline = nowEpoch() + cfg.BindToCloseBudget

	local snapshotList: { Record } = {}
	for _, record in records do
		table.insert(snapshotList, record)
	end
	for _, record in snapshotList do
		if record.State == STATE.Loaded then
			startRelease(record, deadline)
		elseif record.State == STATE.Loading then
			record.Leaving = true -- 불러오기 루프가 멈추고, 이미 잠금을 얻었다면 풀어 준다
		end
	end

	local function pendingCount(): number
		local count = 0
		for _, record in records do
			if record.Busy > 0 or record.State == STATE.Loading or record.State == STATE.Loaded then
				count += 1
			end
		end
		return count
	end

	while pendingCount() > 0 and os.clock() - startedAt < cfg.BindToCloseBudget do
		task.wait(cfg.BusyPollInterval)
	end
	local remaining = pendingCount()
	if remaining > 0 then
		Log.warn(
			"Data",
			"서버 종료 저장 예산(%s초) 안에 끝나지 않은 플레이어가 %d명 있다(해당 잠금은 LockTimeout 뒤 만료된다)",
			tostring(cfg.BindToCloseBudget),
			remaining
		)
	else
		Log.info("Data", "서버 종료 저장 완료(%s초)", string.format("%.2f", os.clock() - startedAt))
	end
end

-- Heartbeat 한 곳에서 SchedulerTick 마다 Loaded 플레이어를 훑어 저장할 때가 된 사람만 별도 스레드로 저장한다.
local function onHeartbeat(deltaTime: number)
	tickElapsed += deltaTime
	if tickElapsed < cfg.SchedulerTick then
		return
	end
	tickElapsed = 0

	local now = os.clock()
	local due: { Record } = {}
	for _, record in records do
		local scheduler = record.Scheduler
		if record.State == STATE.Loaded and scheduler ~= nil then
			if SaveScheduler.decide(cfg, scheduler, now).Action == "Save" then
				table.insert(due, record)
			end
		end
	end
	-- 저장 스레드는 바깥 코드(Kick 등)를 부를 수 있으므로 records 를 순회하는 중에는 시작하지 않는다.
	for _, record in due do
		startSave(record)
	end
end

----------------------------------------------------------------------
-- 공개 API
----------------------------------------------------------------------

function DataService.getState(player: Player): string
	local record = records[player]
	if record == nil then
		return STATE.None
	end
	return record.State
end

function DataService.isLoaded(player: Player): boolean
	return DataService.getState(player) == STATE.Loaded
end

-- "Pending"(준비 전) | "DataStore"(진짜 DataStore) | "Memory"(Studio 한정 메모리 대체)
function DataService.getStoreMode(): string
	return storeMode
end

-- 프로필을 바꾸는 유일한 창구(D-030). fn(profile) 은 yield 하지 않는 동기 구간이고 (changed: boolean, ...) 를 돌려줘야 한다.
-- 반환: (true, changed, ...) | (false, "NotLoaded" | "Busy" | "Error").
--   · 상태가 Loaded 가 아니면 (false, "NotLoaded"). fn 이 실행 중에 다시 mutate 를 부르면(같은 플레이어) (false, "Busy").
--   · fn 이 오류를 던지거나 boolean 을 돌려주지 않으면 Log.error + (false, "Error"). Transactional(기본 true)이면 프로필을 변경 전 복사본으로 되돌린다.
--   · changed == true 면 스케줄러에 dirty(Priority 면 우선 저장 요청)를 알리고 ProfileChanged 를 발화한다.
function DataService.mutate(
	player: Player,
	fn: (profile: Profile) -> (boolean, ...any),
	opts: MutateOptions?
): (boolean, ...any)
	if type(fn) ~= "function" then
		error("DataService.mutate: fn 은 함수여야 한다", 2)
	end
	local record = records[player]
	if record == nil or record.State ~= STATE.Loaded or record.Profile == nil or record.Scheduler == nil then
		return false, "NotLoaded"
	end
	if record.Mutating then
		return false, "Busy"
	end

	local reason = "Mutate"
	local priority = false
	local transactional = true
	if opts ~= nil then
		if opts.Reason ~= nil then
			reason = opts.Reason
		end
		priority = opts.Priority == true
		transactional = opts.Transactional ~= false
	end

	local profile: Profile = record.Profile
	local backup: Profile? = nil
	if transactional then
		backup = TableUtil.deepCopy(profile)
	end

	record.Mutating = true
	local packed = table.pack(pcall(fn, profile))
	record.Mutating = false

	local changed = packed[2]
	if not packed[1] or type(changed) ~= "boolean" then
		if packed[1] then
			Log.error(
				"Data",
				"%s mutate(%s): fn 이 changed(boolean)를 돌려주지 않았다(%s)",
				record.Name,
				reason,
				typeof(changed)
			)
		else
			Log.error("Data", "%s mutate(%s) 오류: %s", record.Name, reason, tostring(packed[2]))
		end
		if backup ~= nil then
			record.Profile = backup -- 변경 전으로 되돌린다(오류 난 fn 이 만진 테이블은 버린다)
		else
			SaveScheduler.markDirty(record.Scheduler) -- 되돌리지 않았으니 일부만 바뀌었을 수 있다
		end
		return false, "Error"
	end

	if changed then
		if priority then
			SaveScheduler.requestPriority(record.Scheduler, os.clock())
		else
			SaveScheduler.markDirty(record.Scheduler)
		end
		DataService.ProfileChanged:Fire(player, reason)
	end
	return true, table.unpack(packed, 2, packed.n)
end

-- 읽기 전용 창구. fn(profile) 의 결과를 (true, 결과) 로 돌려준다. 상태가 Loaded 가 아니면 (false, nil).
-- fn 은 읽기만 하고 스칼라나 새 테이블만 돌려줘야 한다. 실수로 프로필 내부 테이블을 돌려줘도 호출자는 깊은 복사본을 받는다(내부 테이블이 새지 않는다).
function DataService.query(player: Player, fn: (profile: Profile) -> any): (boolean, any)
	local record = records[player]
	if record == nil or record.State ~= STATE.Loaded or record.Profile == nil then
		return false, nil
	end
	local ok, result = pcall(fn, record.Profile)
	if not ok then
		Log.error("Data", "%s query 오류: %s", record.Name, tostring(result))
		return false, nil
	end
	return true, TableUtil.deepCopy(result)
end

-- 프로필의 깊은 복사본(바꿔도 저장되지 않는다). 상태가 Loaded 가 아니면 nil.
function DataService.getProfileCopy(player: Player): Profile?
	local record = records[player]
	if record == nil or record.State ~= STATE.Loaded or record.Profile == nil then
		return nil
	end
	return TableUtil.deepCopy(record.Profile)
end

-- 우선 저장 요청. 저장되지 않은 변경(Dirty)이 있을 때만 효과가 있다.
function DataService.requestSave(player: Player)
	local record = records[player]
	if record == nil or record.State ~= STATE.Loaded then
		return
	end
	local scheduler = record.Scheduler
	if scheduler ~= nil and scheduler.Dirty then
		SaveScheduler.requestPriority(scheduler, os.clock())
	end
end

-- 스케줄러(주기 · 합치기 · 최소 쓰기 간격)를 무시하고 지금 저장한다(yield). 시험 · 운영용.
-- 진행 중인 저장이 있으면 끝나길 기다린 뒤(최대 ReleaseBusyWait) 저장한다. 저장하지 못하면 nil, 했으면 DataSession.SaveResult.
function DataService.saveNow(player: Player): any?
	local record = records[player]
	if record == nil or record.State ~= STATE.Loaded then
		return nil
	end
	local startedAt = os.clock()
	while record.Scheduler ~= nil and record.Scheduler.Writing do
		if os.clock() - startedAt >= cfg.ReleaseBusyWait then
			return nil
		end
		task.wait(cfg.BusyPollInterval)
		if record.State ~= STATE.Loaded then
			return nil
		end
	end
	record.Busy += 1
	local result = doSave(record)
	record.Busy -= 1
	trySettle(record)
	return result
end

----------------------------------------------------------------------
-- 수명주기
----------------------------------------------------------------------

function DataService.Init(_ctx: Context)
	-- 저장소 이름·키 길이는 Roblox 한도(50자)를 넘으면 모든 저장이 실패하므로 시작할 때 크게 알린다.
	assert(
		#cfg.StoreName + #cfg.StudioStoreSuffix <= cfg.MaxKeyLength,
		string.format(
			"Config.Data: 저장소 이름(StoreName + StudioStoreSuffix)이 %d자를 넘는다",
			cfg.MaxKeyLength
		)
	)
	assert(
		#cfg.KeyPrefix + USER_ID_MAX_DIGITS <= cfg.MaxKeyLength,
		string.format("Config.Data: 키(KeyPrefix + UserId)가 %d자를 넘을 수 있다", cfg.MaxKeyLength)
	)

	janitor:Cleanup()
	janitor:Add(Players.PlayerAdded:Connect(beginLoad))
	janitor:Add(Players.PlayerRemoving:Connect(onPlayerRemoving))
	janitor:Add(RunService.Heartbeat:Connect(onHeartbeat))
	if not bindToCloseRegistered then
		-- BindToClose 는 등록 해제가 없으므로 한 번만 등록한다(Init 을 다시 불러도 중복되지 않게)
		bindToCloseRegistered = true
		game:BindToClose(onBindToClose)
	end
end

function DataService.Start(_ctx: Context)
	prepareStore()
	-- Init 과 Start 사이에 들어온 플레이어는 PlayerAdded 로 이미 시작됐다(beginLoad 는 같은 플레이어에게 두 번 시작하지 않는다).
	for _, player in Players:GetPlayers() do
		beginLoad(player)
	end
end

return DataService
