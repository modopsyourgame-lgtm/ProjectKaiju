--!nonstrict
-- DataService.openStore + 공유 gate 스펙. 계약: docs/stages/stage-2b.md §3.6, §9.2 "공유 요청 제한" (D-048).
-- ServiceWorld 가 실제 DataService 소스를 가짜 Roblox 환경에서 실행하고 저장소는 FakeDataStore 다.
-- 2a 동작(세션 잠금 · 저장 · 프로브 · 메모리 대체)이 그대로인지는 tests/unit/data/dataservice_sim.spec 과 나머지 2a 스펙 전체가 지킨다.
local ServiceWorld = require("../../support/ServiceWorld")
local FakeDataStore = require("../../support/FakeDataStore")

return function(t)
	local expect = t.expect
	local ClanConfig = t.load("shared/Config/Clan")
	local DataConfig = t.load("shared/Config/Data")

	local START_EPOCH = 1700000000 -- 가짜 시작 시각(epoch 초)
	local STEP = 0.25 -- ServiceWorld 의 시간 걸음
	local STORE = ClanConfig.StoreName
	local STUDIO_STORE = ClanConfig.StoreName .. ClanConfig.StudioStoreSuffix
	local PROFILE_STUDIO_STORE = DataConfig.StoreName .. DataConfig.StudioStoreSuffix

	-- 서버 한 대(DataService 만). opts: isStudio, manual(Init · Start 를 시험이 직접), config
	local function newServer(opts)
		opts = opts or {}
		local clock = ServiceWorld.newClock({ epoch = START_EPOCH })
		local backend = FakeDataStore.newBackend({ now = clock.now, sleep = clock.wait })
		local world = ServiceWorld.new({
			services = { "DataService" },
			scheduler = true,
			sharedClock = clock,
			dataBackend = backend,
			isStudio = opts.isStudio,
			config = opts.config,
		})
		local server = { world = world, backend = backend, data = world.Services.DataService }
		if not opts.manual then
			expect(world.init()).toBeNil()
			expect(world.start()).toBeNil()
			world.advance(1)
		end
		return server
	end

	-- openStore 를 별도 스레드로 부른다(Pending 이면 멈춘다). 결과는 holder.results(table.pack) 로 나온다.
	local function openAsync(server, baseName, suffix)
		local holder = {}
		server.world.task.spawn(function()
			holder.results = table.pack(server.data.openStore(baseName, suffix))
		end)
		return holder
	end

	local function openNow(server, baseName, suffix)
		local holder = openAsync(server, baseName or STORE, suffix or ClanConfig.StudioStoreSuffix)
		expect(holder.results).never.toBeNil()
		return holder.results[1], holder.results[2]
	end

	local function write(adapter, key, value)
		return adapter.update(key, function()
			return value
		end, {})
	end

	t.describe("openStore", function()
		t.test("저장소가 준비될 때까지(Pending) 기다렸다가 돌려준다", function()
			local server = newServer({ isStudio = true, manual = true })
			server.backend:setLatency(5) -- Studio 프로브(읽기 한 번)가 느려서 한동안 Pending 이다
			expect(server.world.init()).toBeNil()
			expect(server.world.start()).toBeNil()
			expect(server.data.getStoreMode()).toBe("Pending")
			local holder = openAsync(server, STORE, ClanConfig.StudioStoreSuffix)
			expect(holder.results).toBeNil()
			server.world.advance(2)
			expect(holder.results).toBeNil() -- 아직 프로브 중
			server.world.advance(6)
			expect(server.data.getStoreMode()).toBe("DataStore")
			expect(holder.results).never.toBeNil()
			expect(holder.results[2]).toBe("DataStore")
			expect(type(holder.results[1].update)).toBe("function")
			expect(type(holder.results[1].get)).toBe("function")
		end)

		t.test(
			"이름 = baseName(+ Studio 일 때만 접미사) · 같은 이름은 같은 어댑터(캐시)",
			function()
				local studio = newServer({ isStudio = true })
				local studioAdapter, mode = openNow(studio)
				expect(mode).toBe("DataStore")
				expect(write(studioAdapter, "k", { v = 1 })).toBe(true)
				expect(studio.backend:raw(STUDIO_STORE, "k")).toEqual({ v = 1 })
				expect(studio.backend:raw(STORE, "k")).toBeNil() -- 운영 데이터와 분리
				expect(openNow(studio)).toBe(studioAdapter)

				local live = newServer({ isStudio = false })
				local liveAdapter = openNow(live)
				expect(write(liveAdapter, "k", { v = 2 })).toBe(true)
				expect(live.backend:raw(STORE, "k")).toEqual({ v = 2 })
				expect(live.backend:raw(STUDIO_STORE, "k")).toBeNil()
				expect(openNow(live)).toBe(liveAdapter)
				-- 다른 이름은 다른 저장소
				local other = openNow(live, "OtherStore", "_Studio")
				expect(other).never.toBe(liveAdapter)
				expect(write(other, "k", { v = 3 })).toBe(true)
				expect(live.backend:raw("OtherStore", "k")).toEqual({ v = 3 })
				expect(live.backend:raw(STORE, "k")).toEqual({ v = 2 })
				-- 프로필 저장소와도 이름이 다르다
				expect(live.backend:keys(DataConfig.StoreName)).toEqual({})
				expect(PROFILE_STUDIO_STORE).never.toBe(STUDIO_STORE)
			end
		)

		t.test(
			"Studio 에서 API 접근이 막혀 메모리로 대체되면 클랜 저장소도 이름별 메모리 저장소(모드 Memory)",
			function()
				local server = newServer({ isStudio = true, manual = true })
				server.backend:blockApi()
				expect(server.world.init()).toBeNil()
				expect(server.world.start()).toBeNil()
				server.world.advance(1)
				expect(server.data.getStoreMode()).toBe("Memory")
				local adapter, mode = openNow(server)
				expect(mode).toBe("Memory")
				expect(write(adapter, "k", { v = 1 })).toBe(true)
				local ok, value = adapter.get("k")
				expect(ok).toBe(true)
				expect(value).toEqual({ v = 1 })
				expect(openNow(server)).toBe(adapter) -- 이름별로 한 번만
				local other = openNow(server, "OtherStore", "_Studio")
				local _, otherValue = other.get("k")
				expect(otherValue).toBeNil() -- 저장소끼리 섞이지 않는다
				expect(server.backend:raw(STUDIO_STORE, "k")).toBeNil() -- 진짜 DataStore 에는 쓰지 않았다
				expect(server.backend:countCalls("UpdateAsync")).toBe(0)
			end
		)

		t.test(
			"라이브에서는 API 가 막혀도 메모리로 대체하지 않는다(모든 호출이 실패)",
			function()
				local server = newServer({ isStudio = false, manual = true })
				server.backend:blockApi()
				expect(server.world.init()).toBeNil()
				expect(server.world.start()).toBeNil()
				server.world.advance(1)
				expect(server.data.getStoreMode()).toBe("DataStore")
				local adapter, mode = openNow(server)
				expect(mode).toBe("DataStore")
				local ok, err = write(adapter, "k", { v = 1 })
				expect(ok).toBe(false)
				expect(string.find(tostring(err), "403", 1, true)).never.toBeNil()
				expect((adapter.get("k"))).toBe(false)
				server.backend:blockApi(nil, false)
				expect(server.backend:raw(STORE, "k")).toBeNil() -- 메모리에 쓰고 성공한 척하지 않았다
				expect(write(adapter, "k", { v = 2 })).toBe(true) -- 같은 진짜 저장소다(차단이 풀리면 동작)
				expect(server.backend:raw(STORE, "k")).toEqual({ v = 2 })
			end
		)

		t.test(
			"GetDataStore 가 오류면 모든 호출이 같은 오류로 실패하고(대체 없음) 캐시하지 않아 다음 호출이 다시 시도한다",
			function()
				local server = newServer({ isStudio = false })
				local original = server.world.DataStoreService.GetDataStore
				server.world.DataStoreService.GetDataStore = function()
					error("GetDataStore 실패: 서비스 불가", 0)
				end
				local broken, mode = openNow(server)
				expect(mode).toBe("DataStore")
				local updateOk, updateErr = write(broken, "k", { v = 1 })
				local getOk, getErr = broken.get("k")
				expect(updateOk).toBe(false)
				expect(getOk).toBe(false)
				expect(updateErr).toBe(getErr)
				expect(string.find(tostring(updateErr), "서비스 불가", 1, true)).never.toBeNil()
				expect(server.backend:raw(STORE, "k")).toBeNil()

				server.world.DataStoreService.GetDataStore = original
				local healthy = openNow(server)
				expect(healthy).never.toBe(broken)
				expect(write(healthy, "k", { v = 2 })).toBe(true)
				expect(server.backend:raw(STORE, "k")).toEqual({ v = 2 })
			end
		)
	end)

	t.describe(
		"공유 gate(D-048): 프로필 저장소와 openStore 저장소가 DataStore 요청 큐를 함께 쓴다",
		function()
			local function maxInFlight(server)
				local count = 0
				for _, call in server.backend.calls do
					if call.ok == nil then
						count += 1
					end
				end
				return count
			end

			t.test(
				"프로필 불러오기와 클랜 저장소 호출의 동시 요청 합계가 MaxConcurrentRequests 를 넘지 않는다",
				function()
					local server = newServer()
					local adapter = openNow(server)
					server.backend:setLatency(1) -- 호출이 겹쳐서 진행 중인 요청이 쌓인다
					local limit = DataConfig.MaxConcurrentRequests
					local clanDone = 0
					local clanCalls = limit + 5
					for index = 1, clanCalls do
						server.world.task.spawn(function()
							write(adapter, "key" .. index, { v = index })
							clanDone += 1
						end)
					end
					local players = {}
					for index = 1, limit do
						players[index] = server.world.addPlayer("P" .. index) -- 접속마다 프로필 불러오기(저장소 요청)
					end
					local peak = 0
					for _ = 1, 160 do
						server.world.advance(STEP)
						peak = math.max(peak, maxInFlight(server))
						expect(maxInFlight(server) <= limit).toBe(true)
					end
					expect(peak).toBe(limit) -- 한도까지 실제로 찼다(합계로 적용된다는 증거: 각각은 한도보다 적다)
					expect(clanDone).toBe(clanCalls)
					for _, player in players do
						expect(server.data.isLoaded(player)).toBe(true)
					end
					expect(server.world.taskErrors).toEqual({})
				end
			)

			t.test(
				"실패한 호출도 자리를 반납한다(오류가 쌓여도 다음 호출이 막히지 않는다)",
				function()
					local server = newServer()
					local adapter = openNow(server)
					server.backend:failNext("UpdateAsync", DataConfig.MaxConcurrentRequests * 2, "500: 일시 오류")
					local failed, succeeded = 0, 0
					for index = 1, DataConfig.MaxConcurrentRequests * 3 do
						server.world.task.spawn(function()
							if write(adapter, "key" .. index, { v = index }) then
								succeeded += 1
							else
								failed += 1
							end
						end)
					end
					server.world.advance(10)
					expect(failed).toBe(DataConfig.MaxConcurrentRequests * 2)
					expect(succeeded).toBe(DataConfig.MaxConcurrentRequests)
					-- 모두 끝난 뒤에도 정상 동작
					expect(write(adapter, "after", { v = 1 })).toBe(true)
				end
			)

			t.test("프로필 저장 동작은 그대로다: 접속 → 변경 → 저장 → 재접속", function()
				local server = newServer()
				local player = server.world.addPlayer("P", 777)
				for _ = 1, 100 do
					if server.data.isLoaded(player) then
						break
					end
					server.world.advance(STEP)
				end
				expect(server.data.isLoaded(player)).toBe(true)
				expect(server.data.mutate(player, function(profile)
					profile.Points = 5 -- (시험 전용: 창구 안의 변경)
					return true
				end, { Reason = "Test", Priority = true })).toBe(true)
				expect(server.data.saveNow(player)).never.toBeNil()
				server.world.removePlayer(player)
				server.world.advance(3)
				local again = server.world.addPlayer("P", 777)
				for _ = 1, 100 do
					if server.data.isLoaded(again) then
						break
					end
					server.world.advance(STEP)
				end
				expect(server.data.getProfileCopy(again).Points).toBe(5)
				expect(server.backend:keys(DataConfig.StoreName)).toEqual({ DataConfig.KeyPrefix .. "777" })
			end)
		end
	)
end
