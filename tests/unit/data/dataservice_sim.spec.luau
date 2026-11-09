--!nonstrict
-- DataService 시뮬레이션 스펙. 계약: docs/stages/stage-2a.md §3.9, §7, §9.2 "DataService 연결부" (D-030 ~ D-033, D-037, D-038, D-040)
-- tests/support/ServiceWorld 가 실제 DataService 소스와 실제 순수 모듈(Logic/DataSession · SaveScheduler · DataStoreAdapter · ProfileSchema)을
-- 가짜 Roblox 환경에서 그대로 실행하고, 저장소는 tests/support/FakeDataStore 다(서버 여러 대는 같은 저장소·같은 시계를 공유한다).
-- 규칙 자체(세션 잠금·재시도·스키마)는 logic-data 스펙이 시험하고, 여기서는 규칙이 이벤트(PlayerAdded · PlayerRemoving · Heartbeat ·
-- BindToClose)와 맞물리는지를 본다. 기대값은 Config 섹션 파일과 사양 문장에서 계산한다. 실제 DataStore·엔진 타이밍은 범위 밖이다.
local ServiceWorld = require("../../support/ServiceWorld")
local FakeDataStore = require("../../support/FakeDataStore")

return function(t)
	local expect = t.expect
	local DataConfig = t.load("shared/Config/Data")
	local Strings = t.load("shared/Config/Strings")

	local START_EPOCH = 1700000000 -- 가짜 시작 시각(epoch 초)
	local STEP = 0.25 -- ServiceWorld 의 시간 걸음
	local USER = 4242 -- 여러 서버·재접속 시험에서 같은 계정으로 쓰는 UserId
	local STORE = DataConfig.StoreName
	local STUDIO_STORE = DataConfig.StoreName .. DataConfig.StudioStoreSuffix
	local SLACK = DataConfig.SchedulerTick + 2 * STEP -- 스케줄러 점검 간격 + 걸음 오차

	-- 서버 한 대. opts: name, clock/backend(서버 여러 대가 공유), isStudio, jobId, config(Config 덮어쓰기), manual(Init·Start 를 시험이 직접)
	local function newServer(opts)
		opts = opts or {}
		local clock = opts.clock or ServiceWorld.newClock({ epoch = START_EPOCH })
		local backend = opts.backend or FakeDataStore.newBackend({ now = clock.now, sleep = clock.wait })
		local world = ServiceWorld.new({
			services = { "DataService" },
			serverName = opts.name or "A",
			jobId = opts.jobId,
			isStudio = opts.isStudio,
			scheduler = true,
			sharedClock = clock,
			dataBackend = backend,
			config = opts.config,
		})
		local server = { world = world, backend = backend, clock = clock, data = world.Services.DataService }
		if not opts.manual then
			expect(world.init()).toBeNil()
			expect(world.start()).toBeNil()
		end
		return server
	end

	local function newPair() -- 서버 둘(같은 저장소·같은 시계): 서버 간 세션 잠금 시험
		local clock = ServiceWorld.newClock({ epoch = START_EPOCH })
		local backend = FakeDataStore.newBackend({ now = clock.now, sleep = clock.wait })
		local a = newServer({ name = "A", clock = clock, backend = backend })
		return a, newServer({ name = "B", clock = clock, backend = backend })
	end

	local function run(servers, seconds) -- 목록의 서버들만 흘린다(목록에 없는 서버는 얼어붙은 것: Heartbeat·저장 없음)
		local worlds = {}
		for _, server in servers do
			table.insert(worlds, server.world)
		end
		ServiceWorld.stepAll(worlds, seconds, STEP)
	end

	local function settle(server, player, servers) -- 불러오기(Loading)가 끝날 때까지 시간을 흘린다
		for _ = 1, 600 do
			if server.data.getState(player) ~= "Loading" then
				return
			end
			run(servers or { server }, STEP)
		end
		error("불러오기가 끝나지 않았다: " .. player.Name, 3)
	end

	local function join(server, name, userId, servers)
		local player = server.world.addPlayer(name, userId)
		settle(server, player, servers)
		return player
	end

	local function keyOf(userId)
		return DataConfig.KeyPrefix .. tostring(userId)
	end

	local function rawRecord(backend, userId, store)
		return backend:raw(store or STORE, keyOf(userId))
	end

	local function writesOf(backend, userId, serverName) -- 저장소가 실제로 바뀐 쓰기(서버 이름으로 거를 수 있다)
		local list = {}
		for _, write in backend:writes(STORE, keyOf(userId)) do
			if serverName == nil or write.server == serverName then
				table.insert(list, write)
			end
		end
		return list
	end

	local function updateCallsOf(backend, userId, serverName)
		local list = {}
		for _, call in backend.calls do
			if
				call.op == "UpdateAsync"
				and call.key == keyOf(userId)
				and (serverName == nil or call.server == serverName)
			then
				table.insert(list, call)
			end
		end
		return list
	end

	local function givePoints(server, player, amount, opts)
		return server.data.mutate(player, function(profile)
			profile.Points += amount
			return true
		end, opts)
	end

	local function pointsOf(server, player)
		local copy = server.data.getProfileCopy(player)
		return copy and copy.Points
	end

	local function canMutate(server, player)
		return (server.data.mutate(player, function()
			return false
		end))
	end

	local function saveNow(server, player) -- yield 할 수 있어서 별도 스레드. 결과는 box.result(끝나기 전에는 nil, box.done == false)
		local box = { done = false }
		server.world.task.spawn(function()
			box.result = server.data.saveNow(player)
			box.done = true
		end)
		return box
	end

	local function expectHealthy(server) -- 예기치 않은 오류(스레드 오류·잡히지 않은 오류 로그)가 없었는가
		expect(server.world.taskErrors).toEqual({})
		expect(server.world.warned("예기치 않은")).toBe(false)
	end

	local function inFlight(backend) -- 지금 진행 중인(끝나지 않은) 저장소 호출 수
		local count = 0
		for _, call in backend.calls do
			count += if call.ok == nil then 1 else 0
		end
		return count
	end

	t.describe("불러오기", function()
		t.test("PlayerAdded·이미 접속한 플레이어를 불러오고 두 번 시작하지 않는다", function()
			local server = newServer({ manual = true })
			local early = server.world.addPlayer("early", 11)
			expect(server.world.init()).toBeNil()
			expect(server.data.getState(early)).toBe("None") -- Init 은 불러오지 않는다(Start 가 한다)
			expect(server.world.start()).toBeNil()
			settle(server, early)
			local late = join(server, "late", 12)
			for _, player in { early, late } do
				expect(server.data.getState(player)).toBe("Loaded")
				expect(rawRecord(server.backend, player.UserId).Lock.JobId).toBe("JOB-A")
			end
			local calls = #updateCallsOf(server.backend, 11)
			server.world.Players.PlayerAdded:Fire(early) -- 같은 플레이어에게 또 알려도
			server.world.advance(2)
			expect(#updateCallsOf(server.backend, 11)).toBe(calls)
		end)

		t.test("Init 에는 yield 가 없고 다시 불러도 연결이 겹치지 않는다", function()
			local server = newServer({ manual = true })
			expect(server.world.init()).toBeNil()
			expect(server.world.init()).toBeNil()
			expect(server.world.yieldAttempts).toBe(0)
			expect(#server.world.bindToCloseCallbacks).toBe(1)
			expect(server.world.Players.PlayerAdded:Count()).toBe(1)
			expect(server.world.Players.PlayerRemoving:Count()).toBe(1)
			expect(server.world.RunService.Heartbeat:Count()).toBe(1)
		end)

		t.test("저장소 준비 전(Pending)에는 저장소를 부르지 않고 기다린다", function()
			local server = newServer({ manual = true })
			expect(server.world.init()).toBeNil()
			expect(server.data.getStoreMode()).toBe("Pending")
			local player = server.world.addPlayer("p", USER)
			server.world.advance(3)
			expect(server.data.getState(player)).toBe("Loading")
			expect(#server.backend.calls).toBe(0)
			expect(server.world.start()).toBeNil()
			settle(server, player)
			expect(server.data.getState(player)).toBe("Loaded")
		end)

		t.test("새 플레이어는 기본 프로필로 시작하고 Loaded 직후 ProfileLoaded", function()
			local server = newServer({ manual = true })
			expect(server.world.init()).toBeNil()
			local seen = {}
			server.data.ProfileLoaded:Connect(function(player, info)
				table.insert(seen, { state = server.data.getState(player), info = info })
			end)
			expect(server.world.start()).toBeNil()
			local player = join(server, "새내기", USER)
			expect(#seen).toBe(1)
			expect(seen[1].state).toBe("Loaded")
			expect(seen[1].info).toEqual({ WasNew = true, Stole = false, Sessions = 1 })
			local copy = server.data.getProfileCopy(player)
			expect(copy.Points).toBe(0)
			expect(copy.Stats.Sessions).toBe(1)
			expect(copy.Stats.FirstJoinAt >= START_EPOCH).toBe(true)
		end)

		t.test("저장에 UserIds 가 붙는다(실제 계정이 아닌 0·음수는 제외)", function()
			local server = newServer()
			local real = join(server, "real", USER)
			join(server, "tester", -1)
			expect(server.backend:keyInfo(STORE, keyOf(USER)).GetUserIds()).toEqual({ USER })
			expect(server.backend:keyInfo(STORE, keyOf(-1)).GetUserIds()).toEqual({})
			givePoints(server, real, 5)
			expect(saveNow(server, real).result.Ok).toBe(true)
			expect(server.backend:keyInfo(STORE, keyOf(USER)).GetUserIds()).toEqual({ USER }) -- 이후 저장에서도 유지
		end)

		t.test("JobId 가 비면(Studio) 무작위 GUID, 세션마다 SessionId 가 다르다", function()
			local server = newServer({ jobId = "" })
			join(server, "a", 21)
			join(server, "b", 22)
			local first, second = rawRecord(server.backend, 21).Lock, rawRecord(server.backend, 22).Lock
			expect(string.find(first.JobId, "^GUID%-A%-")).never.toBeNil()
			expect(first.JobId).toBe(second.JobId)
			expect(first.SessionId).never.toBe(second.SessionId)
			expect(first.JobId).never.toBe(first.SessionId)
		end)
	end)

	t.describe("mutate 와 읽기 창구", function()
		t.test("Loaded 가 아니면 mutate 는 (false, NotLoaded)", function()
			local server = newServer({ manual = true })
			expect(server.world.init()).toBeNil()
			local loading = server.world.addPlayer("loading", USER) -- 저장소 준비 전이라 아직 Loading
			local ok, code = server.data.mutate(loading, function()
				return true
			end)
			expect(ok).toBe(false)
			expect(code).toBe("NotLoaded")
			expect(server.world.start()).toBeNil()
			local player = join(server, "p", 31)
			expect(canMutate(server, player)).toBe(true)
			server.world.removePlayer(player)
			expect(canMutate(server, player)).toBe(false) -- 해제 뒤
			expect(canMutate(server, server.world.newInstance("Player", "낯선 사람"))).toBe(false)
		end)

		t.test("mutate 는 (true, changed, ...) 를 돌려주고 변경이 있을 때만 알린다", function()
			local server = newServer()
			local player = join(server, "p", USER)
			local reasons = {}
			server.data.ProfileChanged:Connect(function(who, reason)
				expect(who).toBe(player)
				table.insert(reasons, reason)
			end)
			local ok, changed, extra = server.data.mutate(player, function(profile)
				profile.Points = 50
				return true, "부가값"
			end, { Reason = "시험" })
			expect(ok).toBe(true)
			expect(changed).toBe(true)
			expect(extra).toBe("부가값")
			givePoints(server, player, 1)
			ok, changed = server.data.mutate(player, function()
				return false
			end, { Reason = "변경 없음" })
			expect(ok).toBe(true)
			expect(changed).toBe(false)
			expect(reasons).toEqual({ "시험", "Mutate" })
			expect(pointsOf(server, player)).toBe(51)
		end)

		t.test("중첩 mutate 는 Busy 이고 fn 이 함수가 아니면 error", function()
			local server = newServer()
			local player = join(server, "p", USER)
			local innerOk, innerCode
			local ok = server.data.mutate(player, function(profile)
				innerOk, innerCode = server.data.mutate(player, function(inner)
					inner.Points = 777
					return true
				end)
				profile.Points = 5
				return true
			end)
			expect(ok).toBe(true)
			expect(innerOk).toBe(false)
			expect(innerCode).toBe("Busy")
			expect(pointsOf(server, player)).toBe(5)
			expect(function()
				server.data.mutate(player, "함수 아님")
			end).toThrow("함수")
		end)

		t.test("fn 이 실패하면 프로필을 되돌리고 (false, Error) 와 오류 로그", function()
			local server = newServer()
			local player = join(server, "p", USER)
			givePoints(server, player, 100)
			local changedEvents = 0
			server.data.ProfileChanged:Connect(function()
				changedEvents += 1
			end)
			local ok, code = server.data.mutate(player, function(profile)
				profile.Points = 1
				profile.Unlocked.Half = true
				error("중간에 실패")
			end, { Reason = "Boom" })
			expect(ok).toBe(false)
			expect(code).toBe("Error")
			expect(server.data.getProfileCopy(player).Unlocked.Half).toBeNil()
			expect(pointsOf(server, player)).toBe(100)
			expect(server.world.warned("mutate(Boom)")).toBe(true)
			expect(changedEvents).toBe(0)
			ok = server.data.mutate(player, function(profile)
				profile.Points = 42
				error("실패")
			end, { Transactional = false }) -- 되돌리지 않는다(호출자 책임)
			expect(ok).toBe(false)
			expect(pointsOf(server, player)).toBe(42)
			expect(givePoints(server, player, 1)).toBe(true) -- 오류 뒤에도 정상 동작
		end)

		t.test("query·getProfileCopy 는 복사본만 돌려주고 해제 뒤에는 비어 있다", function()
			local server = newServer()
			local player = join(server, "p", USER)
			givePoints(server, player, 30)
			local ok, value = server.data.query(player, function(profile)
				return profile.Points
			end)
			expect(ok).toBe(true)
			expect(value).toBe(30)
			local _, leaked = server.data.query(player, function(profile)
				return profile.Unlocked -- 실수로 내부 테이블을 돌려줘도
			end)
			leaked.Hacked = true
			local copy = server.data.getProfileCopy(player)
			copy.Points = 999999
			copy.Unlocked.Cheat = true
			expect(saveNow(server, player).result.Ok).toBe(true)
			local saved = rawRecord(server.backend, USER).Profile
			expect(saved.Points).toBe(30) -- 복사본을 바꿔도 프로필·저장 값은 그대로
			expect(saved.Unlocked.Hacked).toBeNil()
			expect(saved.Unlocked.Cheat).toBeNil()
			server.world.removePlayer(player)
			ok, value = server.data.query(player, function(profile)
				return profile.Points
			end)
			expect(ok).toBe(false)
			expect(value).toBeNil()
			expect(server.data.getProfileCopy(player)).toBeNil()
		end)
	end)

	t.describe("저장", function()
		t.test("변경이 없어도 AutoSaveInterval 마다 쓴다(잠금 갱신 겸용)", function()
			local server = newServer()
			local player = join(server, "p", USER)
			local joinedAt = server.clock.epoch
			server.backend:clearHistory()
			givePoints(server, player, 25) -- 우선이 아닌 변경은 주기 저장 전에는 쓰지 않는다
			server.world.advance(DataConfig.AutoSaveInterval * 0.4)
			expect(#writesOf(server.backend, USER)).toBe(0)
			server.world.advance(DataConfig.AutoSaveInterval * 3 + 5)
			local list = writesOf(server.backend, USER)
			expect(#list >= 3).toBe(true)
			expect(list[1].value.Profile.Points).toBe(25) -- 다음 주기 저장에 실렸다
			-- 첫 주기 저장은 접속 + AutoSaveInterval × (0.5 ~ 1) 사이(플레이어들이 같은 순간에 몰리지 않게 흩뜨린다)
			expect(list[1].time - joinedAt >= DataConfig.AutoSaveInterval * 0.5 - STEP).toBe(true)
			expect(list[1].time - joinedAt <= DataConfig.AutoSaveInterval + SLACK).toBe(true)
			for index = 2, #list do
				local gap = list[index].time - list[index - 1].time
				expect(gap >= DataConfig.AutoSaveInterval).toBe(true)
				expect(gap <= DataConfig.AutoSaveInterval + SLACK).toBe(true)
			end
			local last = list[#list]
			expect(last.value.Lock.RefreshedAt).toBe(math.floor(last.time)) -- 잠금 갱신 시각
			expect(last.value.Profile.Stats.Sessions).toBe(1) -- 로드 직후의 접속 횟수도 저장됐다
			expectHealthy(server)
		end)

		t.test("우선 저장은 합쳐서 한 번만 쓰고 쓰기 사이는 MinWriteInterval 이상", function()
			local server = newServer()
			local player = join(server, "구매자", USER)
			server.backend:clearHistory()
			for _ = 1, 3 do
				givePoints(server, player, 10, { Priority = true, Reason = "Purchase" })
				server.world.advance(STEP)
			end
			expect(#writesOf(server.backend, USER)).toBe(0) -- 합치는 중(PriorityCoalesceDelay)
			server.world.advance(DataConfig.PriorityCoalesceDelay + SLACK)
			local list = writesOf(server.backend, USER)
			expect(#list).toBe(1) -- 세 번의 구매가 한 번의 쓰기
			expect(list[1].value.Profile.Points).toBe(30)
			-- 직후의 또 다른 우선 저장 요청: 마지막 쓰기 + MinWriteInterval 전에는 쓰지 않는다
			givePoints(server, player, 5, { Priority = true, Reason = "Purchase" })
			server.world.advance(list[1].time + DataConfig.MinWriteInterval - 0.5 - server.clock.epoch)
			expect(#writesOf(server.backend, USER)).toBe(1)
			server.world.advance(DataConfig.MinWriteInterval)
			list = writesOf(server.backend, USER)
			expect(#list).toBe(2)
			expect(list[2].time - list[1].time >= DataConfig.MinWriteInterval).toBe(true)
			expect(list[2].value.Profile.Points).toBe(35)
			server.data.requestSave(player) -- 저장할 것이 없으면 requestSave 는 효과가 없다
			server.world.advance(DataConfig.MinWriteInterval + DataConfig.PriorityCoalesceDelay + SLACK)
			expect(#writesOf(server.backend, USER)).toBe(2)
		end)

		t.test("requestSave 는 변경(Dirty)이 있으면 우선 저장하고, saveNow 는 바로 쓴다", function()
			local server = newServer()
			local player = join(server, "p", USER)
			server.backend:clearHistory()
			givePoints(server, player, 8)
			server.data.requestSave(player)
			server.world.advance(DataConfig.PriorityCoalesceDelay + SLACK)
			expect(rawRecord(server.backend, USER).Profile.Points).toBe(8)
			givePoints(server, player, 77)
			local box = saveNow(server, player) -- 방금 썼어도 MinWriteInterval 을 기다리지 않는다
			expect(box.done).toBe(true)
			expect(box.result.Ok).toBe(true)
			expect(rawRecord(server.backend, USER).Profile.Points).toBe(85)
			expect(server.data.saveNow(server.world.newInstance("Player", "낯선 사람"))).toBeNil()
		end)

		t.test("저장은 호출 시점의 스냅샷을 쓴다(저장 중 변경은 다음 저장에)", function()
			local server = newServer()
			local player = join(server, "p", USER)
			givePoints(server, player, 10)
			server.backend:setLatency(3)
			local box = saveNow(server, player)
			server.world.advance(1)
			expect(box.done).toBe(false) -- 아직 저장 중
			givePoints(server, player, 5)
			server.world.advance(3)
			expect(box.result.Ok).toBe(true)
			expect(rawRecord(server.backend, USER).Profile.Points).toBe(10) -- 저장을 시작한 때의 값
			expect(pointsOf(server, player)).toBe(15)
			server.backend:setLatency(nil)
			expect(saveNow(server, player).result.Ok).toBe(true)
			expect(rawRecord(server.backend, USER).Profile.Points).toBe(15)
		end)

		t.test("저장 실패가 이어져도 Kick 없이 상태를 유지하다 다시 쓴다", function()
			local server = newServer()
			local player = join(server, "p", USER)
			givePoints(server, player, 40, { Priority = true })
			server.backend:failWhen(function()
				return "503: 저장소 일시 장애"
			end)
			server.world.advance(DataConfig.RetryMaxDelay * 3)
			expect(server.data.getState(player)).toBe("Loaded")
			expect(#server.world.kicks).toBe(0)
			expect(rawRecord(server.backend, USER).Profile.Points).toBe(0)
			server.backend:failWhen(nil)
			server.world.advance(DataConfig.RetryMaxDelay * 3)
			expect(rawRecord(server.backend, USER).Profile.Points).toBe(40)
			expect(server.data.getState(player)).toBe("Loaded")
			expectHealthy(server)
		end)

		t.test("MaxProfileBytes 를 넘는 프로필은 저장하지 않고 Kick 도 없다", function()
			local server = newServer({
				config = {
					Data = function(section)
						section.MaxProfileBytes = 2000 -- 시험용으로 작게
					end,
				},
			})
			local player = join(server, "p", USER)
			local writesBefore = #writesOf(server.backend, USER)
			server.data.mutate(player, function(profile)
				profile.Recovered.Big = string.rep("x", 5000)
				return true
			end)
			local result = saveNow(server, player).result
			expect(result.Ok).toBe(false)
			expect(result.Code).toBe("TooLarge")
			expect(#writesOf(server.backend, USER)).toBe(writesBefore)
			expect(server.world.warned("너무 커서")).toBe(true)
			expect(server.data.getState(player)).toBe("Loaded")
			expect(#server.world.kicks).toBe(0)
		end)
	end)

	t.describe("세션 잠금(서버 둘)", function()
		t.test("멈췄다 깨어난 서버는 잠금 상실을 알고 Kick 하며 더는 쓰지 않는다", function()
			local a, b = newPair()
			local playerA = join(a, "원래 서버", USER)
			expect(#writesOf(a.backend, USER, "A")).toBe(1)
			run({ b }, DataConfig.LockTimeout + 10) -- A 가 얼어붙는다(Heartbeat 도 잠금 갱신도 없다)
			local playerB = join(b, "다른 서버", USER)
			expect(b.data.getState(playerB)).toBe("Loaded")
			run({ a, b }, DataConfig.AutoSaveInterval + 5) -- A 가 깨어난다
			expect(a.data.getState(playerA)).toBe("Failed")
			expect(#a.world.kicks).toBe(1)
			expect(a.world.kicks[1].player).toBe(playerA)
			expect(a.world.kicks[1].message).toBe(Strings.Data.KickLockLost)
			expect(canMutate(a, playerA)).toBe(false)
			a.world.removePlayer(playerA) -- 나간 뒤에도 A 는 저장소를 쓰지 않는다(잠금 상실 뒤 쓰기 금지)
			run({ a, b }, DataConfig.AutoSaveInterval * 2)
			expect(#writesOf(a.backend, USER, "A")).toBe(1)
			expect(rawRecord(b.backend, USER).Lock.JobId).toBe("JOB-B") -- B 의 잠금은 그대로
			expectHealthy(a)
		end)

		t.test("신선한 잠금은 LoadMaxWait 동안 기다리다 Kick, 만료되면 탈취", function()
			local a, b = newPair()
			join(a, "원래 서버", USER) -- 이 서버는 이후 죽는다(Heartbeat 없음)
			local codes, infos = {}, {}
			b.data.LoadFailed:Connect(function(_, code)
				table.insert(codes, code)
			end)
			b.data.ProfileLoaded:Connect(function(_, info)
				table.insert(infos, info)
			end)
			local first = b.world.addPlayer("접속1", USER)
			run({ b }, DataConfig.LoadMaxWait - 5)
			expect(b.data.getState(first)).toBe("Loading") -- 신선한 잠금이라 기다리는 중
			run({ b }, 15)
			expect(b.data.getState(first)).toBe("Failed")
			expect(codes).toEqual({ "Locked" })
			expect(b.world.kicks[1].message).toBe(Strings.Data.KickLocked)
			expect(#writesOf(b.backend, USER, "B")).toBe(0)
			run({ b }, DataConfig.LockTimeout) -- LockTimeout 이 지난 뒤 다시 접속하면
			local second = join(b, "접속2", USER)
			expect(b.data.getState(second)).toBe("Loaded")
			expect(#infos).toBe(1)
			expect(infos[1].Stole).toBe(true)
		end)

		t.test("잠금을 기다리다 나가면 시도를 멈추고 아무것도 쓰지 않는다", function()
			local a, b = newPair()
			join(a, "원래 서버", USER)
			local playerB = b.world.addPlayer("다른 서버", USER)
			run({ a, b }, 5)
			local leftAt = b.clock.epoch
			b.world.removePlayer(playerB)
			run({ a, b }, DataConfig.LoadMaxWait + 20)
			for _, call in updateCallsOf(b.backend, USER, "B") do
				expect(call.time <= leftAt).toBe(true) -- 나간 뒤에는 더 시도하지 않는다
			end
			expect(#writesOf(b.backend, USER, "B")).toBe(0)
		end)

		t.test("서버 A 종료 후 B 접속: 구매·포인트·업그레이드가 그대로다", function()
			local a, b = newPair()
			local playerA = join(a, "구매자", USER)
			a.data.mutate(playerA, function(profile)
				profile.Points = 1234
				profile.Unlocked.NonBio_Land_T1 = true
				profile.MonsterUpgrades.Bio_Land_T1 = { MaxHealth = 2 }
				return true
			end, { Priority = true, Reason = "Purchase" })
			expect(a.world.shutdown().finished).toBe(true)
			expect(rawRecord(a.backend, USER).Lock).toBeNil()
			local infos = {}
			b.data.ProfileLoaded:Connect(function(_, info)
				table.insert(infos, info)
			end)
			local playerB = join(b, "구매자(다른 서버)", USER)
			local copy = b.data.getProfileCopy(playerB)
			expect(copy.Points).toBe(1234)
			expect(copy.Unlocked.NonBio_Land_T1).toBe(true)
			expect(copy.MonsterUpgrades.Bio_Land_T1.MaxHealth).toBe(2)
			expect(infos[1]).toEqual({ WasNew = false, Stole = false, Sessions = 2 })
			expect(#updateCallsOf(b.backend, USER, "B")).toBe(1) -- 해제됐으니 기다림 없이 한 번에
		end)
	end)

	t.describe("불러오기 실패", function()
		local CASES = {
			{ code = "StoreError", kick = Strings.Data.KickStoreError },
			{ code = "ApiDisabled", kick = Strings.Data.KickApiDisabled },
			{ code = "Fatal", kick = Strings.Data.KickFatal },
		}

		local function breakStore(backend, code)
			if code == "ApiDisabled" then
				backend:blockApi()
			elseif code == "Fatal" then
				backend:failNext("UpdateAsync", 1, "105: 값이 너무 크다")
			else
				backend:failWhen(function()
					return "503: 저장소 장애"
				end)
			end
		end

		for _, case in CASES do
			t.test(case.code .. ": 한국어 안내 Kick, LoadFailed, 저장소 무쓰기", function()
				local server = newServer()
				local failures = {}
				server.data.LoadFailed:Connect(function(_, code)
					table.insert(failures, code)
				end)
				breakStore(server.backend, case.code)
				local player = join(server, "p", USER)
				expect(server.data.getState(player)).toBe("Failed")
				expect(failures).toEqual({ case.code })
				expect(#server.world.kicks).toBe(1)
				expect(server.world.kicks[1].message).toBe(case.kick)
				expect(canMutate(server, player)).toBe(false)
				server.world.advance(DataConfig.LockTimeout) -- 한참 지나도 기본값으로 덮어쓰지 않는다(D-031)
				expect(#writesOf(server.backend, USER)).toBe(0)
				expect(#server.world.kicks).toBe(1)
			end)
		end

		t.test("응답 유실 뒤 최종 실패는 abandon 으로 잠금만 풀고 데이터는 둔다", function()
			local server = newServer()
			-- 쓰기는 일어나는데 호출자는 오류를 받는다(첫 시도 + MaxRetries 번 모두)
			server.backend:failAfterWriteNext("UpdateAsync", DataConfig.MaxRetries + 1, "503: 응답 유실")
			local player = join(server, "p", USER)
			expect(server.data.getState(player)).toBe("Failed")
			expect(server.world.kicks[1].message).toBe(Strings.Data.KickStoreError)
			server.world.advance(10)
			local record = rawRecord(server.backend, USER)
			expect(record).never.toBeNil()
			expect(record.Lock).toBeNil() -- 내 잠금을 풀었다(다른 서버가 LockTimeout 을 기다리지 않아도 된다)
			expect(record.Profile.Points).toBe(0)
		end)

		t.test("API 차단은 메모리로 대체하지 않고 Kick(라이브, Studio 대체 끔)", function()
			-- 라이브는 프로브도 하지 않는다. Studio 라도 StudioMemoryFallback 이 꺼져 있으면 대체하지 않는다.
			local noFallback = {
				Data = function(section)
					section.StudioMemoryFallback = false
				end,
			}
			for _, variant in { { studio = false, probes = 0 }, { studio = true, probes = 1, config = noFallback } } do
				local server = newServer({ manual = true, isStudio = variant.studio, config = variant.config })
				server.backend:blockApi()
				expect(server.world.init()).toBeNil()
				expect(server.world.start()).toBeNil()
				expect(server.data.getStoreMode()).toBe("DataStore")
				expect(server.backend:countCalls("GetAsync")).toBe(variant.probes)
				local player = join(server, "p", USER)
				expect(server.data.getState(player)).toBe("Failed")
				expect(server.world.kicks[1].message).toBe(Strings.Data.KickApiDisabled)
				expect(server.data.getStoreMode()).toBe("DataStore")
				expect(#writesOf(server.backend, USER)).toBe(0)
			end
		end)
	end)

	t.describe("Studio 저장소", function()
		t.test("Studio 는 저장소 이름에 접미사를 붙이고 프로브한다(라이브는 없음)", function()
			local studio = newServer({ isStudio = true })
			join(studio, "p", USER)
			expect(rawRecord(studio.backend, USER, STUDIO_STORE)).never.toBeNil()
			expect(studio.backend:keys(STORE)).toEqual({})
			expect(studio.backend:countCalls("GetAsync")).toBe(1)
			expect(studio.backend.calls[1].key).toBe(DataConfig.ProbeKey) -- 첫 호출 = 프로브
			expect(studio.backend.calls[1].store).toBe(STUDIO_STORE)
			local live = newServer({ isStudio = false })
			join(live, "p", USER)
			expect(rawRecord(live.backend, USER, STORE)).never.toBeNil()
			expect(live.backend:keys(STUDIO_STORE)).toEqual({})
		end)

		t.test("Studio API 차단이면 메모리로 대체하고 경고하며 재접속에도 유지된다", function()
			local server = newServer({ manual = true, isStudio = true })
			server.backend:blockApi()
			expect(server.world.init()).toBeNil()
			expect(server.world.start()).toBeNil()
			expect(server.data.getStoreMode()).toBe("Memory")
			expect(server.world.warned("메모리 저장소")).toBe(true)
			local player = join(server, "p", USER)
			expect(server.data.getState(player)).toBe("Loaded")
			givePoints(server, player, 500, { Priority = true })
			server.world.removePlayer(player)
			server.world.advance(2)
			local again = join(server, "p 재접속", USER)
			expect(pointsOf(server, again)).toBe(500)
			expect(#server.world.kicks).toBe(0)
			expect(server.backend:keys(STUDIO_STORE)).toEqual({}) -- 진짜 저장소에는 아무것도 쓰지 않았다
		end)
	end)

	t.describe("해제", function()
		t.test("PlayerRemoving 은 마지막 변경까지 저장하고 잠금을 지운다", function()
			local server = newServer()
			local states = {}
			server.data.ProfileReleasing:Connect(function(player)
				table.insert(states, server.data.getState(player)) -- 상태는 아직 Loaded
				givePoints(server, player, 7, { Reason = "Release" })
			end)
			local player = join(server, "p", USER)
			givePoints(server, player, 100)
			server.backend:clearHistory()
			server.world.removePlayer(player)
			server.world.removePlayer(player) -- 이중 해제
			expect(canMutate(server, player)).toBe(false) -- 해제가 시작되면 더 바꿀 수 없다
			server.world.advance(2)
			expect(states).toEqual({ "Loaded" })
			local record = rawRecord(server.backend, USER)
			expect(record.Lock).toBeNil()
			expect(record.Profile.Points).toBe(107)
			expect(#writesOf(server.backend, USER)).toBe(1)
			expect(server.data.getState(player)).toBe("None") -- 정리됐다
			server.world.advance(DataConfig.AutoSaveInterval * 3) -- 해제 뒤에는 더 쓰지 않는다
			expect(#writesOf(server.backend, USER)).toBe(1)
		end)

		t.test("로딩 중 나가면 얻은 잠금을 풀고 ProfileLoaded·Kick 은 없다", function()
			local server = newServer()
			local loaded = 0
			server.data.ProfileLoaded:Connect(function()
				loaded += 1
			end)
			server.backend:setLatency(5)
			local player = server.world.addPlayer("p", USER)
			server.world.advance(1)
			expect(server.data.getState(player)).toBe("Loading")
			server.world.removePlayer(player)
			server.world.advance(20)
			expect(loaded).toBe(0)
			expect(#server.world.kicks).toBe(0)
			expect(server.data.getState(player)).toBe("None")
			local record = rawRecord(server.backend, USER)
			expect(record == nil or record.Lock == nil).toBe(true) -- 잠금을 얻었다면 반드시 풀렸다
			server.backend:setLatency(nil)
			local again = join(server, "p 재접속", USER)
			expect(server.data.getState(again)).toBe("Loaded") -- 다음 접속이 잠금에 막히지 않는다
		end)

		t.test("같은 UserId 재접속은 이전 세션의 해제 저장이 끝나길 기다린다", function()
			local server = newServer()
			local first = join(server, "p", USER)
			givePoints(server, first, 25)
			server.backend:setLatency(2)
			server.world.removePlayer(first)
			local second = server.world.addPlayer("p 재접속", USER) -- 해제가 진행 중인 채로 바로 재접속
			settle(server, second)
			expect(server.data.getState(second)).toBe("Loaded")
			local calls = updateCallsOf(server.backend, USER)
			expect(#calls).toBe(3) -- 불러오기, 해제 저장, 재접속 불러오기(잠금 때문에 헛돌지 않았다)
			expect(calls[3].time >= calls[2].finishedAt).toBe(true)
			expect(pointsOf(server, second)).toBe(25)
		end)
	end)

	t.describe("서버 종료 저장", function()
		local function joinMany(server, count)
			local players = {}
			for index = 1, count do
				players[index] = join(server, "p" .. index)
				givePoints(server, players[index], index * 10)
			end
			return players
		end

		t.test("BindToClose 는 모든 플레이어를 병렬로 해제 저장한다", function()
			local server = newServer()
			local players = joinMany(server, 8)
			local latency = 3
			server.backend:setLatency(latency)
			local result = server.world.shutdown()
			expect(result.finished).toBe(true)
			expect(result.elapsed <= latency + 1).toBe(true) -- 직렬이면 8 × 3 = 24초
			for index, player in players do
				local record = rawRecord(server.backend, player.UserId)
				expect(record.Lock).toBeNil()
				expect(record.Profile.Points).toBe(index * 10)
			end
		end)

		t.test("동시 저장소 요청은 MaxConcurrentRequests 를 넘지 않는다", function()
			local server = newServer()
			local players = joinMany(server, DataConfig.MaxConcurrentRequests + 5)
			server.backend:setLatency(2)
			for _, callback in server.world.bindToCloseCallbacks do
				server.world.task.spawn(callback)
			end
			local peak = 0
			for _ = 1, 40 do -- 10초 동안 걸음마다 진행 중인 호출 수를 센다
				server.world.advance(STEP)
				peak = math.max(peak, inFlight(server.backend))
			end
			expect(peak).toBe(DataConfig.MaxConcurrentRequests)
			for _, player in players do
				expect(rawRecord(server.backend, player.UserId).Lock).toBeNil() -- 나눠서라도 전부 끝낸다
			end
		end)

		t.test("예산을 넘기면 경고를 남기고 Roblox 한도(30초) 안에 돌아온다", function()
			local server = newServer()
			local player = join(server, "p", USER)
			givePoints(server, player, 5)
			server.backend:setLatency(100) -- 저장소가 거의 응답하지 않는다
			local result = server.world.shutdown()
			expect(result.finished).toBe(true)
			expect(result.elapsed >= DataConfig.BindToCloseBudget - 1).toBe(true)
			expect(result.elapsed < 30).toBe(true)
			expect(server.world.warned("예산")).toBe(true)
			expect(rawRecord(server.backend, USER).Lock).never.toBeNil() -- 못 푼 잠금은 LockTimeout 뒤 만료된다
		end)
	end)
end
