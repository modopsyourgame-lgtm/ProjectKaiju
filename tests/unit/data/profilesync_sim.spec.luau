--!nonstrict
-- ProfileSyncService 시뮬레이션 스펙. 계약: docs/stages/stage-2a.md §3.10, §6, §9.2 "클라이언트 복제" (D-035)
-- 프로필 보기(ClientView)는 포인트·해금·업그레이드라서 다른 플레이어에게 보이면 안 된다: 본인에게만(FireClient) 보내고
-- Player Attribute·FireAllClients 로는 복제하지 않는다. 실제 DataService + ProfileSyncService 를 가짜 Roblox 환경에서 그대로 실행한다
-- (tests/support/ServiceWorld · FakeDataStore). 실제 복제 타이밍·네트워크는 범위 밖이다.
local ServiceWorld = require("../../support/ServiceWorld")
local FakeDataStore = require("../../support/FakeDataStore")

return function(t)
	local expect = t.expect
	local Names = t.load("shared/Names")
	local DataConfig = t.load("shared/Config/Data")
	local NetConfig = t.load("shared/Config/Net")

	local START_EPOCH = 1700000000 -- 가짜 시작 시각(epoch 초)
	local STEP = 0.25 -- ServiceWorld 의 시간 걸음(= Heartbeat 간격)
	local CHANGED = Names.Remote.DataProfileChanged
	local GET_PROFILE = Names.Remote.DataGetProfile
	local VIEW_KEYS = { "ClanIds", "MonsterUpgrades", "Points", "Seq", "Unlocked" } -- ClientView 의 필드 전부(정렬)

	-- 서버 한 대. opts: services(기본 DataService + ProfileSyncService), manual(Init·Start 를 시험이 직접)
	local function newServer(opts)
		opts = opts or {}
		local clock = ServiceWorld.newClock({ epoch = START_EPOCH })
		local backend = FakeDataStore.newBackend({ now = clock.now, sleep = clock.wait })
		local world = ServiceWorld.new({
			services = opts.services or { "DataService", "ProfileSyncService" },
			scheduler = true,
			sharedClock = clock,
			dataBackend = backend,
		})
		local server = { world = world, backend = backend, data = world.Services.DataService }
		if not opts.manual then
			expect(world.init()).toBeNil()
			expect(world.start()).toBeNil()
		end
		return server
	end

	local function join(server, name, userId) -- 접속 → 프로필을 불러올 때까지(Loading 을 벗어날 때까지) 시간을 흘림
		local player = server.world.addPlayer(name, userId)
		for _ = 1, 600 do
			if server.data.getState(player) ~= "Loading" then
				break
			end
			server.world.advance(STEP)
		end
		expect(server.data.getState(player)).toBe("Loaded")
		return player
	end

	local function givePoints(server, player, amount)
		server.data.mutate(player, function(profile)
			profile.Points += amount
			return true
		end)
	end

	local function sentTo(server, player) -- 그 플레이어에게 FireClient 로 나간 보기들(순서대로)
		local list = {}
		for _, record in server.world.firedTo(player, CHANGED) do
			table.insert(list, record.args[1])
		end
		return list
	end

	local function sortedKeys(map)
		local keys = {}
		for key in map do
			table.insert(keys, key)
		end
		table.sort(keys)
		return keys
	end

	t.describe("연결", function()
		t.test(
			"Init 에서 두 리모트를 미리 만든다(클라이언트가 기다리지 않게). Init 에는 yield 가 없다",
			function()
				local server = newServer({ manual = true })
				expect(server.world.init()).toBeNil()
				expect(server.world.yieldAttempts).toBe(0)
				expect(server.world.remote(CHANGED)).never.toBeNil()
				expect(server.world.remote(GET_PROFILE)).never.toBeNil()
			end
		)

		t.test(
			"DataService 없이는 Init 이 실패한다(Priority 순서 위반을 부팅 때 드러낸다)",
			function()
				local server = newServer({ manual = true, services = { "ProfileSyncService" } })
				local err = server.world.init()
				expect(err).never.toBeNil()
				expect(string.find(err, "DataService", 1, true)).never.toBeNil()
			end
		)
	end)

	t.describe("Data.GetProfile", function()
		t.test("로드 전에는 nil, 로드 후에는 본인의 보기(필드 5개뿐)", function()
			local server = newServer({ manual = true })
			expect(server.world.init()).toBeNil()
			local player = server.world.addPlayer("p", 10) -- 저장소 준비 전이라 아직 Loading
			expect(server.world.getProfile(player)).toBeNil()
			expect(server.world.start()).toBeNil()
			server.world.advance(1)
			local view = server.world.getProfile(player)
			expect(view).never.toBeNil()
			expect(sortedKeys(view)).toEqual(VIEW_KEYS) -- Stats·Recovered·Version 같은 내부 필드는 없다
			expect(view.Seq).toBeType("number")
			expect(view.Points).toBe(0)
		end)

		t.test("알 수 없는 최상위 필드·내부 필드는 보기에 새지 않는다", function()
			local server = newServer()
			server.backend:poke(DataConfig.StoreName, DataConfig.KeyPrefix .. "10", {
				Format = 1,
				Rev = 1,
				SavedAt = 0,
				Profile = { Version = 1, Points = 5, FutureThing = { 1, 2 }, Secret = "내부" },
			})
			local player = join(server, "p", 10)
			local view = server.world.getProfile(player)
			expect(view.Points).toBe(5)
			expect(sortedKeys(view)).toEqual(VIEW_KEYS)
		end)

		t.test("인자는 무시하고 호출한 본인의 것만 돌려준다", function()
			local server = newServer()
			local rich = join(server, "부자", 11)
			local poor = join(server, "빈털터리", 12)
			givePoints(server, rich, 999)
			expect(server.world.getProfile(rich).Points).toBe(999)
			server.world.advance(2) -- 호출 제한 회복
			expect(server.world.invoke(poor, GET_PROFILE, rich, 11).Points).toBe(0) -- 남의 Player·UserId 를 넘겨도 본인 것
		end)

		t.test(
			"호출 제한(Config.Net)을 넘기면 응답이 없고, 시간이 지나면 다시 응답한다",
			function()
				local server = newServer()
				local player = join(server, "p", 10)
				server.world.advance(10) -- 토큰 충전
				local burst = NetConfig.RateLimitOverrides[GET_PROFILE].Burst
				for _ = 1, burst do
					expect(server.world.getProfile(player)).never.toBeNil()
				end
				expect(server.world.getProfile(player)).toBeNil()
				server.world.advance(1 / NetConfig.RateLimitOverrides[GET_PROFILE].PerSecond + STEP)
				expect(server.world.getProfile(player)).never.toBeNil()
			end
		)
	end)

	t.describe("Data.ProfileChanged", function()
		t.test("본인에게만 보낸다(FireAllClients 도 Player Attribute 도 쓰지 않는다)", function()
			local server = newServer()
			local first = join(server, "첫째", 11)
			local second = join(server, "둘째", 12)
			server.world.advance(1)
			givePoints(server, first, 50)
			server.world.advance(1)
			local toFirst, toSecond = sentTo(server, first), sentTo(server, second)
			expect(toFirst[#toFirst].Points).toBe(50)
			expect(#toSecond >= 1).toBe(true)
			for _, view in toSecond do
				expect(view.Points).toBe(0) -- 첫째의 변경은 둘째에게 가지 않는다
			end
			for _, record in server.world.fired do
				expect(record.all).never.toBe(true)
				expect(record.player == first or record.player == second).toBe(true)
			end
			expect(#server.world.attrLog(first)).toBe(0) -- 다른 플레이어에게 보이는 Attribute 로도 복제하지 않는다
			expect(#server.world.attrLog(second)).toBe(0)
		end)

		t.test(
			"로드 직후 첫 보기는 Seq 1 이고, Seq 는 플레이어별로 전송마다 증가한다",
			function()
				local server = newServer()
				local first = join(server, "첫째", 11)
				local second = join(server, "둘째", 12)
				server.world.advance(1)
				expect(#sentTo(server, first)).toBe(1)
				expect(sentTo(server, first)[1].Seq).toBe(1)
				expect(sentTo(server, second)[1].Seq).toBe(1) -- 플레이어마다 따로 센다
				for _ = 1, 3 do
					givePoints(server, first, 10)
					server.world.advance(1)
				end
				local views = sentTo(server, first)
				expect(#views).toBe(4)
				for index = 2, #views do
					expect(views[index].Seq).toBeGreaterThan(views[index - 1].Seq)
				end
				expect(#sentTo(server, second)).toBe(1) -- 둘째는 변경이 없으니 더 받지 않는다
				expect(server.world.getProfile(first).Seq).toBeGreaterThan(views[4].Seq) -- 조회 응답도 번호를 이어 간다
			end
		)

		t.test("변경은 ClientSyncInterval 로 합쳐 보내고, 변경이 없으면 보내지 않는다", function()
			local interval = DataConfig.ClientSyncInterval
			expect(interval >= 2 * STEP and interval % STEP == 0).toBe(true) -- 경계 시험의 전제(시간 걸음의 배수)
			local server = newServer()
			local player = join(server, "p", 11)
			server.world.advance(2) -- 한동안 조용했다
			local base = #sentTo(server, player)
			givePoints(server, player, 10)
			server.world.advance(STEP) -- 조용했다면 첫 변경은 바로 나간다
			expect(#sentTo(server, player)).toBe(base + 1)
			givePoints(server, player, 20)
			server.world.advance(interval - STEP)
			expect(#sentTo(server, player)).toBe(base + 1) -- 간격 안이라 모은다
			givePoints(server, player, 30)
			server.world.advance(STEP) -- 직전 전송 + 정확히 ClientSyncInterval
			local views = sentTo(server, player)
			expect(#views).toBe(base + 2) -- 두 번의 변경이 한 번의 전송
			expect(views[#views].Points).toBe(60)
			server.world.advance(5)
			expect(#sentTo(server, player)).toBe(base + 2)
		end)

		t.test("나가는 플레이어·해제된 프로필에는 보내지 않고 조회도 nil 이다", function()
			local server = newServer()
			local player = join(server, "p", 11)
			server.world.advance(1)
			local before = #sentTo(server, player)
			givePoints(server, player, 5)
			server.world.removePlayer(player) -- 다음 Heartbeat 전에 나간다
			server.world.advance(3)
			expect(#sentTo(server, player)).toBe(before)
			expect(server.world.getProfile(player)).toBeNil()
			expect(server.world.taskErrors).toEqual({})
		end)

		t.test("보낸 보기·조회한 보기를 바꿔도 프로필은 변하지 않는다(복사본)", function()
			local server = newServer()
			local player = join(server, "p", 11)
			server.world.advance(1)
			local sent = sentTo(server, player)[1]
			sent.Unlocked.Hack = true
			sent.Points = 123456
			local fetched = server.world.getProfile(player)
			fetched.MonsterUpgrades.Hack = { MaxHealth = 9 }
			local copy = server.data.getProfileCopy(player)
			expect(copy.Points).toBe(0)
			expect(copy.Unlocked.Hack).toBeNil()
			expect(copy.MonsterUpgrades.Hack).toBeNil()
		end)
	end)
end
