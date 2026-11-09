--!nonstrict
-- ClanService 시뮬레이션 스펙(서버 한 대). 계약: docs/stages/stage-2b.md §3.7, §6, §7, §9.2 "ClanService" (D-042 ~ D-053).
-- ServiceWorld 가 실제 서비스 소스(DataService · FactionService · RelationService · ClanService)와 실제 순수 모듈을 가짜 Roblox 환경에서 그대로 실행한다(D-020).
-- 저장소 · 메시징 · 필터는 FakeDataStore · FakeMessagingService · FakeTextService. 규칙 자체는 각 Logic 스펙이 시험하고 여기서는 이벤트(ProfileLoaded · FactionChanged · Heartbeat · 리모트)와의 연결을 본다.
-- 기대값은 Config 섹션 파일과 사양 문장에서 계산한다. 서버 두 대 시나리오(메시지 유실 · 삭제 · TTL)와 복제·정리는 clanservice_scenarios.spec 이 맡는다.
local ServiceWorld = require("../../support/ServiceWorld")
local FakeDataStore = require("../../support/FakeDataStore")

return function(t)
	local expect = t.expect
	local ClanConfig = t.load("shared/Config/Clan")
	local DataConfig = t.load("shared/Config/Data")
	local NetConfig = t.load("shared/Config/Net")
	local Names = t.load("shared/Names")
	local ClanRules = t.load("shared/Logic/ClanRules")
	local ProfileSchema = t.load("shared/Logic/ProfileSchema")

	local START_EPOCH = 1700000000 -- 가짜 시작 시각(epoch 초)
	local STEP = 0.25 -- ServiceWorld 의 시간 걸음
	local SERVICES = { "DataService", "FactionService", "RelationService", "ClanService" }
	local Code = ClanRules.Code
	local Civilian, Military, Monster = Names.Faction.Civilian, Names.Faction.Military, Names.Faction.Monster
	local VERIFY_WAIT = ClanConfig.TickInterval + 2 * STEP -- 접속 직후 첫 재조회가 끝나 포인터가 검증되기까지
	local STORE = ClanConfig.StoreName

	-- 서버 한 대(Init · Start 까지). opts: config(Config 섹션 덮어쓰기), hub(메시징 허브), isStudio, manual(Init · Start 를 시험이 직접)
	local function newServer(opts)
		opts = opts or {}
		local clock = opts.clock or ServiceWorld.newClock({ epoch = START_EPOCH })
		local backend = opts.backend or FakeDataStore.newBackend({ now = clock.now, sleep = clock.wait })
		local world = ServiceWorld.new({
			services = SERVICES,
			serverName = opts.name or "A",
			scheduler = true,
			sharedClock = clock,
			dataBackend = backend,
			messagingHub = opts.hub,
			config = opts.config,
			isStudio = opts.isStudio,
		})
		local server = {
			world = world,
			backend = backend,
			clock = clock,
			data = world.Services.DataService,
			faction = world.Services.FactionService,
			relation = world.Services.RelationService,
			clan = world.Services.ClanService,
		}
		if not opts.manual then
			expect(world.init()).toBeNil()
			expect(world.start()).toBeNil()
			world.advance(1) -- Start(저장소 열기 · 구독)가 끝나도록
		end
		return server
	end

	-- 접속 → 프로필 로드까지 시간을 흘림 → (선택) 진영 선택. userId 를 주면 그 UserId 로 접속한다(재접속).
	local function join(server, name, faction, userId)
		local world = server.world
		local player = world.addPlayer(name, userId)
		for _ = 1, 400 do
			if server.data.isLoaded(player) then
				break
			end
			world.advance(STEP)
		end
		expect(server.data.isLoaded(player)).toBe(true)
		if faction ~= nil then
			expect((world.select(player, faction))).toBe(true)
		end
		return player
	end

	-- 나가고 저장이 끝나도록 시간을 흘린다
	local function leaveServer(server, player)
		server.world.removePlayer(player)
		server.world.advance(3)
	end

	local function call(server, player, remote, ...)
		return server.world.clanCall(player, remote, ...)
	end

	-- 레이트 리밋(리모트별 버스트)에 걸리지 않게 시간을 흘린 뒤 부른다(인자를 많이 바꿔 가며 부르는 시험용)
	local function pacedCall(server, player, remote, ...)
		server.world.advance(math.max(1.1, ClanConfig.StoreOpRefill)) -- 리모트 버스트 + 플레이어별 저장소 작업 토큰 충전
		return server.world.clanCall(player, remote, ...)
	end

	-- 저장소별 응답 지연(초): 프로필 저장소와 클랜 저장소를 따로 느리게 만든다
	local function slowStores(server, profileSeconds, clanSeconds)
		server.backend:setLatency(function(info)
			if info.store == STORE then
				return clanSeconds
			elseif info.store == DataConfig.StoreName then
				return profileSeconds
			end
			return 0
		end)
	end

	-- 만들기 성공을 확인하고 클랜 ID 를 돌려준다(같은 플레이어의 앞선 만들기 쿨다운이 지나도록 시간을 흘린다)
	local function createClan(server, player, faction, name)
		server.world.advance(ClanConfig.CreateCooldown + 1)
		local ok, code = call(server, player, "Create", faction, name)
		expect(code).toBe(Code.Ok)
		expect(ok).toBe(true)
		local clanId = server.clan.getClanId(player, faction)
		expect(clanId).never.toBeNil()
		return clanId
	end

	local function joinClan(server, player, faction, clanId)
		local ok, code = call(server, player, "Join", faction, clanId)
		expect(code).toBe(Code.Ok)
		expect(ok).toBe(true)
	end

	local function recordSignal(signal)
		local fired = {}
		signal:Connect(function(...)
			table.insert(fired, table.pack(...))
		end)
		return fired
	end

	local function pointerOf(server, player, faction)
		local profile = server.data.getProfileCopy(player)
		return profile and profile.ClanIds[faction] or nil
	end

	-- 포인터(프로필 ClanIds)를 시험이 직접 심는다(DataService 창구로만 바꾼다)
	local function plantPointer(server, player, faction, clanId)
		local ok = server.data.mutate(player, function(profile)
			local setOk, changed = ProfileSchema.setClanId(profile, faction, nil, clanId)
			return changed, setOk
		end, { Reason = "TestPlant", Priority = true })
		expect(ok).toBe(true)
	end

	local function bogusClanId(seed)
		return ClanConfig.RecordKeyPrefix .. string.rep(seed, ClanConfig.GuidLength)
	end

	-- 클랜 하나를 만든 서버의 저장소에서 레코드를 읽는다(시험 검사용)
	local function rawRecord(server, clanId)
		return server.backend:raw(STORE, clanId)
	end

	----------------------------------------------------------------------
	t.describe("인자 검증 · 로드 · 남용 방지(D-050)", function()
		t.test(
			"진영 문자열은 3값만(그 밖은 Invalid) · 이름·클랜 ID·채널 ID 형식도 먼저 거른다",
			function()
				local server = newServer()
				local player = join(server, "P", Civilian)
				local badFactions = { "Foo", "civilian", "", 5, true, {}, "Civilian\0" }
				for _, faction in badFactions do
					for _, remote in { "Create", "JoinByName", "AddChannel" } do
						expect(select(2, pacedCall(server, player, remote, faction, "이름"))).toBe(Code.Invalid)
					end
					for _, remote in { "Leave", "Delete" } do
						expect(select(2, pacedCall(server, player, remote, faction))).toBe(Code.Invalid)
					end
					expect(select(2, pacedCall(server, player, "Join", faction, bogusClanId("a")))).toBe(Code.Invalid)
					expect(select(2, pacedCall(server, player, "RemoveChannel", faction, "Ch1"))).toBe(Code.Invalid)
				end
				local tooLong = string.rep("a", ClanConfig.MaxInputBytes + 1)
				for _, name in { tooLong, 7, true, {} } do
					expect(select(2, pacedCall(server, player, "Create", Civilian, name))).toBe(Code.Invalid)
					expect(select(2, pacedCall(server, player, "JoinByName", Civilian, name))).toBe(Code.Invalid)
				end
				expect(select(2, pacedCall(server, player, "AddChannel", Civilian, tooLong))).toBe(Code.Invalid)
				for _, clanId in { "", "Clan_", "NotAClan", 5, {}, string.rep("x", 200), bogusClanId("a") .. "!" } do
					expect(select(2, pacedCall(server, player, "Join", Civilian, clanId))).toBe(Code.Invalid)
				end
				for _, channelId in { "", "Ch", "Chx", "ch1", 3, {}, "Ch" .. string.rep("1", 40) } do
					expect(select(2, pacedCall(server, player, "RemoveChannel", Civilian, channelId))).toBe(
						Code.Invalid
					)
				end
				expect(server.world.taskErrors).toEqual({})
			end
		)

		t.test(
			"프로필 미로드·이탈 중 요청은 NotLoaded(GetState 는 nil), 로드 뒤에는 상태가 온다",
			function()
				local server = newServer()
				server.backend:setLatency(30) -- 저장소 응답이 느려서 접속은 했지만 프로필은 아직 없다
				local player = server.world.addPlayer("느린접속")
				server.backend:setLatency(0)
				server.world.advance(1)
				expect(server.data.isLoaded(player)).toBe(false)
				expect(select(2, call(server, player, "Create", Civilian, "알파팀"))).toBe(Code.NotLoaded)
				expect(select(2, call(server, player, "Join", Civilian, bogusClanId("a")))).toBe(Code.NotLoaded)
				expect(select(2, call(server, player, "Leave", Civilian))).toBe(Code.NotLoaded)
				expect(server.world.clanState(player)).toBeNil()
				for _ = 1, 200 do
					server.world.advance(STEP)
				end
				expect(server.data.isLoaded(player)).toBe(true)
				local state = server.world.clanState(player)
				expect(type(state)).toBe("table")
				expect(state.Slots).toEqual({})
				for _, faction in { Civilian, Military, Monster } do
					expect(state.Lists[faction]).toEqual({})
				end

				server.world.removePlayer(player)
				expect(select(2, call(server, player, "Create", Civilian, "알파팀"))).toBe(Code.NotLoaded)
			end
		)

		t.test("리모트마다 레이트 리밋: 버스트를 넘기면 응답 없음(nil)", function()
			local server = newServer()
			local player = join(server, "P", Civilian)
			local burst = NetConfig.RateLimitOverrides["Clan.Leave"].Burst
			for _ = 1, burst do
				expect(select(2, call(server, player, "Leave", Civilian))).toBe(Code.NotInClan)
			end
			expect(call(server, player, "Leave", Civilian)).toBeNil()
			server.world.advance(2) -- 토큰이 다시 찬다
			expect(select(2, call(server, player, "Leave", Civilian))).toBe(Code.NotInClan)
			local stateBurst = NetConfig.RateLimitOverrides["Clan.GetState"].Burst
			for _ = 1, stateBurst do
				expect(type(server.world.clanState(player))).toBe("table")
			end
			expect(server.world.clanState(player)).toBeNil()
		end)

		t.test(
			"같은 플레이어의 클랜 작업은 하나씩(진행 중이면 Busy), 끝나면 다시 된다",
			function()
				local server = newServer()
				local player = join(server, "P", Civilian)
				server.backend:setLatency(1) -- 저장소가 느려서 만들기가 한동안 진행 중이다
				local first = server.world.clanCallAsync(player, "Create", Civilian, "알파팀")
				expect(first.done).toBe(false)
				expect(select(2, call(server, player, "Leave", Civilian))).toBe(Code.Busy)
				expect(select(2, call(server, player, "Leave", Military))).toBe(Code.Busy) -- 진영이 달라도 같은 플레이어
				expect(select(2, call(server, player, "AddChannel", Civilian, "채널"))).toBe(Code.Busy)
				server.world.advance(20)
				expect(first.done).toBe(true)
				expect(first.results[2]).toBe(Code.Ok)
				server.backend:setLatency(0)
				expect(select(2, call(server, player, "Leave", Military))).toBe(Code.NotInClan)

				-- 다른 플레이어의 작업은 막지 않는다
				local other = join(server, "Q", Civilian)
				server.backend:setLatency(1)
				local slow = server.world.clanCallAsync(player, "Leave", Civilian)
				expect(slow.done).toBe(false)
				server.backend:setLatency(0)
				expect(select(2, call(server, other, "Leave", Civilian))).toBe(Code.NotInClan)
				server.world.advance(10)
				expect(slow.done).toBe(true)
			end
		)

		t.test(
			"만들기 쿨다운: 같은 플레이어는 CreateCooldown 안에 다시 못 만든다(실패한 시도도 센다)",
			function()
				local server = newServer()
				local player = join(server, "P", Civilian)
				-- 이름이 틀려서 실패한 시도도 쿨다운을 시작한다
				expect(select(2, call(server, player, "Create", Civilian, "a"))).toBe(Code.NameTooShort)
				expect(select(2, call(server, player, "Create", Civilian, "알파팀"))).toBe(Code.Cooldown)
				server.world.advance(ClanConfig.CreateCooldown - 1)
				expect(select(2, call(server, player, "Create", Civilian, "알파팀"))).toBe(Code.Cooldown)
				server.world.advance(2)
				local clanId = createClan(server, player, Civilian, "알파팀")
				expect(clanId).never.toBeNil()
				-- 쿨다운은 만들기에만: 같은 순간의 다른 작업은 영향이 없다
				expect(select(2, call(server, player, "Leave", Civilian))).toBe(Code.Ok)
				expect(select(2, call(server, player, "Create", Civilian, "베타팀"))).toBe(Code.Cooldown)
				-- 다른 플레이어는 자기 쿨다운
				local other = join(server, "Q", Civilian)
				expect(select(2, call(server, other, "Create", Civilian, "감마팀"))).toBe(Code.Ok)
				-- 인자 검증·로드 실패는 쿨다운을 시작하지 않는다
				local third = join(server, "R", Civilian)
				expect(select(2, call(server, third, "Create", "Foo", "델타팀"))).toBe(Code.Invalid)
				expect(select(2, call(server, third, "Create", Civilian, "델타팀"))).toBe(Code.Ok)
			end
		)
	end)

	----------------------------------------------------------------------
	t.describe("진영 슬롯 · 활성 클랜(D-045)", function()
		t.test(
			"슬롯은 현재 진영과 무관하게 관리하고, 활성 클랜은 현재 진영의 슬롯이다",
			function()
				local server = newServer()
				local player = join(server, "P", Military)
				local active = recordSignal(server.clan.ActiveClanChanged)

				local clanId = createClan(server, player, Civilian, "알파팀") -- 현재 진영이 아닌 슬롯
				expect(pointerOf(server, player, Civilian)).toBe(clanId)
				expect(server.clan.getClanId(player, Civilian)).toBe(clanId)
				expect(server.clan.getActiveClanId(player)).toBeNil() -- 현재 진영은 군대
				expect(player:GetAttribute(Names.Attr.ClanId)).toBeNil()
				expect(#active).toBe(0)

				expect((server.world.select(player, Civilian))).toBe(true) -- 진영 전환: 활성 클랜 교체
				expect(server.clan.getActiveClanId(player)).toBe(clanId)
				expect(player:GetAttribute(Names.Attr.ClanId)).toBe(clanId)
				expect(player:GetAttribute(Names.Attr.ClanName)).toBe("알파팀")
				expect(#active).toBe(1)
				expect(active[1][1]).toBe(player)
				expect(active[1][2]).toBe(clanId)
				expect(active[1][3]).toBeNil()

				local militaryId = createClan(server, player, Military, "군대팀") -- 다른 진영 슬롯은 따로
				expect(militaryId).never.toBe(clanId)
				expect(server.clan.getActiveClanId(player)).toBe(clanId) -- 활성은 그대로(현재 진영 민간인)
				expect((server.world.select(player, Military))).toBe(true)
				expect(server.clan.getActiveClanId(player)).toBe(militaryId)
				expect(player:GetAttribute(Names.Attr.ClanName)).toBe("군대팀")
				expect(active[#active][2]).toBe(militaryId)
				expect(active[#active][3]).toBe(clanId)

				expect((server.world.select(player, Monster))).toBe(true) -- 클랜 없는 진영: 활성 없음 + Attribute 삭제
				expect(server.clan.getActiveClanId(player)).toBeNil()
				expect(player:GetAttribute(Names.Attr.ClanId)).toBeNil()
				expect(player:GetAttribute(Names.Attr.ClanName)).toBeNil()
				expect(active[#active][2]).toBeNil()
				expect(active[#active][3]).toBe(militaryId)
				-- 괴수 클랜도 슬롯 하나(무전 채널만 없다)
				local monsterId = createClan(server, player, Monster, "괴수무리")
				expect(server.clan.getActiveClanId(player)).toBe(monsterId)
				expect(server.world.taskErrors).toEqual({})
			end
		)

		t.test(
			"진영마다 클랜 1개: 슬롯이 차 있으면 만들기·가입은 AlreadyInClan, 다른 진영 클랜 ID 는 WrongFaction",
			function()
				local server = newServer()
				local owner = join(server, "주인", Civilian)
				local civilianClan = createClan(server, owner, Civilian, "알파팀")
				local militaryClan = createClan(server, owner, Military, "군대팀")

				expect(select(2, call(server, owner, "Join", Civilian, civilianClan))).toBe(Code.AlreadyInClan)
				server.world.advance(ClanConfig.CreateCooldown + 1)
				expect(select(2, call(server, owner, "Create", Civilian, "다른팀"))).toBe(Code.AlreadyInClan)

				local guest = join(server, "손님", Civilian)
				expect(select(2, call(server, guest, "Join", Civilian, militaryClan))).toBe(Code.WrongFaction)
				expect(select(2, call(server, guest, "Join", Military, civilianClan))).toBe(Code.WrongFaction)
				expect(pointerOf(server, guest, Civilian)).toBeNil() -- 거절되면 포인터를 되돌린다
				expect(pointerOf(server, guest, Military)).toBeNil()
				expect(select(2, call(server, guest, "JoinByName", Civilian, "군대팀"))).toBe(Code.NotFound) -- 진영별 이름 공간
				expect(select(2, call(server, guest, "JoinByName", Civilian, "알파-팀"))).toBe(Code.Ok) -- 정규화 키로 찾는다
				expect(server.clan.getClanId(guest, Civilian)).toBe(civilianClan)
				expect(select(2, call(server, guest, "Join", Civilian, bogusClanId("z")))).toBe(Code.AlreadyInClan)
				expect(server.clan.getClanInfo(civilianClan).MemberCount).toBe(2)
			end
		)

		t.test(
			"진영 선택과 프로필 불러오기의 순서와 무관하게 같은 활성 클랜이 된다 · 미검증 슬롯은 활성이 아니다",
			function()
				local first = newServer()
				local clanId
				for _, factionFirst in { true, false } do
					-- 같은 저장소·같은 시계를 쓰는 새 서버(서버 재시작)
					local server = newServer({
						backend = first.backend,
						clock = first.clock,
						name = if factionFirst then "A" else "B",
					})
					if clanId == nil then
						local owner = join(server, "주인", Civilian, 5001)
						clanId = createClan(server, owner, Civilian, "알파팀")
						server.data.saveNow(owner)
						leaveServer(server, owner)
					end

					-- 클랜 저장소가 느려서 접속 직후 슬롯은 미검증이다. 프로필 저장소도 느리게 해서 진영 선택이 프로필보다 먼저 오게 할 수 있다.
					slowStores(server, if factionFirst then 2 else 0, 2)
					local player = server.world.addPlayer("주인", 5001)
					if factionFirst then
						expect(server.data.isLoaded(player)).toBe(false)
						expect((server.world.select(player, Civilian))).toBe(true) -- 진영이 프로필보다 먼저
					end
					for _ = 1, 100 do
						if server.data.isLoaded(player) then
							break
						end
						server.world.advance(STEP)
					end
					expect(server.data.isLoaded(player)).toBe(true)
					if not factionFirst then
						expect((server.world.select(player, Civilian))).toBe(true) -- 진영이 프로필보다 나중에
					end
					-- 막 불러온 슬롯은 미검증: 활성이 아니고 Attribute 도 없다(보호도 없다). 포인터는 그대로.
					expect(server.clan.getActiveClanId(player)).toBeNil()
					expect(server.clan.getClanId(player, Civilian)).toBeNil()
					expect(player:GetAttribute(Names.Attr.ClanId)).toBeNil()
					expect(pointerOf(server, player, Civilian)).toBe(clanId)
					server.world.advance(1)
					expect(server.clan.getActiveClanId(player)).toBeNil() -- 아직 읽는 중
					server.world.advance(2 + VERIFY_WAIT)
					expect(server.clan.getActiveClanId(player)).toBe(clanId)
					expect(server.clan.getClanId(player, Civilian)).toBe(clanId)
					expect(player:GetAttribute(Names.Attr.ClanId)).toBe(clanId)
					expect(player:GetAttribute(Names.Attr.ClanName)).toBe("알파팀")
					server.backend:setLatency(0)
					server.data.saveNow(player)
					leaveServer(server, player)
				end
			end
		)

		t.test("읽기 실패면 지우지 않고 미검증을 유지한다(다음 재조회에서 검증)", function()
			local server = newServer()
			local owner = join(server, "주인", Civilian, 5001)
			local clanId = createClan(server, owner, Civilian, "알파팀")
			server.data.saveNow(owner)
			leaveServer(server, owner)

			server.backend:failWhen(function(info)
				if info.store == STORE and info.op == "GetAsync" then
					return "503: 클랜 저장소 일시 장애"
				end
				return nil
			end)
			local player = join(server, "주인", Civilian, 5001)
			server.world.advance(ClanConfig.MessageRetryDelay * 2 + VERIFY_WAIT)
			expect(pointerOf(server, player, Civilian)).toBe(clanId) -- 지우지 않았다
			expect(server.clan.getClanId(player, Civilian)).toBeNil() -- 미검증
			expect(server.clan.getActiveClanId(player)).toBeNil()
			expect(server.world.taskErrors).toEqual({})

			server.backend:failWhen(nil)
			server.world.advance(ClanConfig.MessageRetryDelay + VERIFY_WAIT)
			expect(server.clan.getClanId(player, Civilian)).toBe(clanId)
			expect(server.clan.getActiveClanId(player)).toBe(clanId)
		end)

		t.test(
			"없는 클랜·삭제된 클랜·멤버 목록에 내가 없는 클랜의 포인터는 검증에서 지워진다",
			function()
				local server = newServer()
				local owner = join(server, "주인", Civilian)
				local aliveId = createClan(server, owner, Civilian, "알파팀")
				local other = join(server, "다른이", Civilian)
				local deletedId = createClan(server, other, Civilian, "삭제될팀")
				expect(select(2, call(server, other, "Delete", Civilian))).toBe(Code.Ok)

				-- 같은 서버에서 프로필 포인터만 심는다(다른 서버에서 일어난 일을 흉내): 없는 클랜 / 삭제된 클랜 / 멤버가 아닌 클랜
				local stranger = join(server, "낯선이", Civilian)
				plantPointer(server, stranger, Monster, bogusClanId("q")) -- 레코드 없음(Missing)
				plantPointer(server, stranger, Military, deletedId) -- 삭제된 클랜(진영도 다르다)
				plantPointer(server, stranger, Civilian, aliveId) -- 살아 있지만 멤버 목록에 내가 없다

				-- 슬롯을 다시 읽게 하려고 재접속한다
				local userId = stranger.UserId
				server.data.saveNow(stranger)
				leaveServer(server, stranger)
				slowStores(server, 0, 2) -- 클랜 저장소가 느려서 막 불러왔을 때는 아직 대조 전이다
				local again = join(server, "낯선이", Civilian, userId)
				expect(pointerOf(server, again, Monster)).toBe(bogusClanId("q")) -- 막 불러왔을 때는 그대로
				server.backend:setLatency(0)
				server.world.advance(2 + VERIFY_WAIT)
				expect(pointerOf(server, again, Monster)).toBeNil()
				expect(pointerOf(server, again, Military)).toBeNil()
				expect(pointerOf(server, again, Civilian)).toBeNil()
				expect(server.clan.getActiveClanId(again)).toBeNil()
				expect(again:GetAttribute(Names.Attr.ClanId)).toBeNil()
				expect(again:GetAttribute(Names.Attr.ClanName)).toBeNil()
				-- 진짜 멤버의 포인터는 그대로
				expect(pointerOf(server, owner, Civilian)).toBe(aliveId)
				expect(server.clan.getActiveClanId(owner)).toBe(aliveId)
				expect(server.world.taskErrors).toEqual({})
			end
		)
	end)
	----------------------------------------------------------------------
	t.describe("탈퇴 · 삭제 · 같은 클랜 판정(D-049)", function()
		-- 군대 클랜 둘(알파 2명 · 베타 1명)과 소속 없는 군대 플레이어, 그리고 민간인 한 명
		local function clanWorld()
			local server = newServer()
			local a1 = join(server, "알파1", Military)
			local alphaId = createClan(server, a1, Military, "알파팀")
			local a2 = join(server, "알파2", Military)
			joinClan(server, a2, Military, alphaId)
			local b1 = join(server, "베타1", Military)
			local betaId = createClan(server, b1, Military, "베타팀")
			local loner = join(server, "무소속", Military)
			local civilian = join(server, "민간인", Civilian)
			return server, { a1 = a1, a2 = a2, b1 = b1, loner = loner, civilian = civilian }, alphaId, betaId
		end

		t.test(
			"areSameClan: 활성 클랜 ID 가 같고 nil 아님 · RelationService.canDamage 가 같은 클랜 인간끼리 false",
			function()
				local server, p, alphaId = clanWorld()
				local same = server.clan.areSameClan
				expect(same(p.a1, p.a2)).toBe(true)
				expect(same(p.a2, p.a1)).toBe(true)
				expect(same(p.a1, p.b1)).toBe(false) -- 다른 클랜
				expect(same(p.a1, p.loner)).toBe(false)
				expect(same(p.loner, p.civilian)).toBe(false) -- 둘 다 클랜이 없으면(nil == nil) 같은 클랜이 아니다
				-- 사양: 같은 클랜끼리는 데미지가 없다(RelationService 에 주입된 판정). 클랜이 없는 인간끼리는 데미지가 들어간다
				local relation = server.relation
				expect(relation.areSameClan(p.a1, p.a2)).toBe(true)
				expect(relation.canDamage(p.a1, p.a2)).toBe(false)
				expect(relation.canDamage(p.a1, p.b1)).toBe(true)
				expect(relation.canDamage(p.a1, p.loner)).toBe(true)
				expect(relation.canDamage(p.civilian, p.a1)).toBe(true)
				-- 활성 클랜은 현재 진영의 슬롯: 진영을 바꾸면 같은 클랜이 아니다
				expect((server.world.select(p.a2, Civilian))).toBe(true)
				expect(same(p.a1, p.a2)).toBe(false)
				expect(relation.canDamage(p.a1, p.a2)).toBe(true)
				expect((server.world.select(p.a2, Military))).toBe(true)
				expect(same(p.a1, p.a2)).toBe(true)
				expect(server.clan.getActiveClanId(p.a1)).toBe(alphaId)
			end
		)

		t.test(
			"괴수↔인간은 클랜과 무관하게 데미지가 들어간다(1단계 표 그대로) · 괴수끼리는 같은 클랜이어도 없다",
			function()
				local server, p = clanWorld()
				local monster = join(server, "괴수", Monster)
				local monster2 = join(server, "괴수2", Monster)
				local monsterId = createClan(server, monster, Monster, "괴수무리")
				joinClan(server, monster2, Monster, monsterId)
				expect(server.clan.areSameClan(monster, monster2)).toBe(true)
				expect(server.relation.canDamage(monster, monster2)).toBe(false) -- 사양: 괴수↔괴수는 항상 없음
				expect(server.relation.canDamage(monster, p.a1)).toBe(true)
				expect(server.relation.canDamage(p.a1, monster)).toBe(true)
				expect(server.clan.areSameClan(monster, p.a1)).toBe(false)
			end
		)

		t.test("resolver 오류는 같은 클랜 아님(데미지 보호가 없는 쪽, D-017)", function()
			local server, p = clanWorld()
			server.relation.setClanResolver(function()
				error("판정 실패")
			end)
			expect(server.relation.areSameClan(p.a1, p.a2)).toBe(false)
			expect(server.relation.canDamage(p.a1, p.a2)).toBe(true)
			server.relation.setClanResolver(server.clan.areSameClan)
			expect(server.relation.canDamage(p.a1, p.a2)).toBe(false)
		end)

		t.test(
			"탈퇴 직후 로컬 areSameClan 은 false · 활성 클랜·Attribute 삭제 · 포인터 지움 · 시그널",
			function()
				local server, p, alphaId = clanWorld()
				local active = recordSignal(server.clan.ActiveClanChanged)
				local changed = recordSignal(server.clan.ClanChanged)
				expect(select(2, call(server, p.a2, "Leave", Military))).toBe(Code.Ok)
				expect(server.clan.areSameClan(p.a1, p.a2)).toBe(false)
				expect(server.relation.canDamage(p.a1, p.a2)).toBe(true)
				expect(server.clan.getActiveClanId(p.a2)).toBeNil()
				expect(p.a2:GetAttribute(Names.Attr.ClanId)).toBeNil()
				expect(pointerOf(server, p.a2, Military)).toBeNil()
				expect(server.clan.getClanInfo(alphaId).MemberCount).toBe(1)
				expect(#active).toBe(1)
				expect(active[1][1]).toBe(p.a2)
				expect(active[1][2]).toBeNil()
				expect(active[1][3]).toBe(alphaId)
				expect(changed[#changed][1]).toBe(alphaId)
				expect(select(2, call(server, p.a2, "Leave", Military))).toBe(Code.NotInClan)
				-- 다시 가입할 수 있다(가입·탈퇴는 자유, 승인 없음)
				joinClan(server, p.a2, Military, alphaId)
				expect(server.clan.areSameClan(p.a1, p.a2)).toBe(true)
			end
		)

		t.test(
			"삭제는 클랜장만(서버가 레코드의 OwnerUserId 와 대조) · 삭제 직후 같은 서버의 모든 멤버가 즉시 풀린다",
			function()
				local server, p, alphaId = clanWorld()
				expect(select(2, call(server, p.a2, "Delete", Military))).toBe(Code.NotOwner)
				expect(server.clan.getClanId(p.a2, Military)).toBe(alphaId)
				expect(select(2, call(server, p.loner, "Delete", Military))).toBe(Code.NotInClan)
				expect(rawRecord(server, alphaId).Clan.Deleted).toBeNil()

				local active = recordSignal(server.clan.ActiveClanChanged)
				expect(select(2, call(server, p.a1, "Delete", Military))).toBe(Code.Ok)
				expect(server.clan.areSameClan(p.a1, p.a2)).toBe(false)
				for _, member in { p.a1, p.a2 } do
					expect(server.clan.getActiveClanId(member)).toBeNil()
					expect(member:GetAttribute(Names.Attr.ClanId)).toBeNil()
					expect(pointerOf(server, member, Military)).toBeNil() -- 같은 서버의 멤버 포인터도 검증에서 즉시 지워진다
				end
				expect(#active).toBe(2)
				expect(server.clan.getClanInfo(alphaId)).toBeNil()
				expect(rawRecord(server, alphaId).Clan.Deleted).toBe(true) -- 삭제 표시 레코드가 남는다(되살아나지 않는다)
				expect(select(2, call(server, p.a2, "Join", Military, alphaId))).toBe(Code.NotFound)
				-- 삭제된 이름은 다시 쓸 수 있다(선점 반납)
				server.world.advance(ClanConfig.CreateCooldown + 1)
				expect(select(2, call(server, p.a2, "Create", Military, "알파팀"))).toBe(Code.Ok)
			end
		)

		t.test(
			"클랜장이 탈퇴하면 가장 먼저 가입한 멤버에게 이양, 마지막 멤버가 탈퇴하면 삭제",
			function()
				local server, p, alphaId = clanWorld()
				local third = join(server, "알파3", Military)
				server.world.advance(5)
				joinClan(server, third, Military, alphaId) -- a2 가 먼저 가입했다
				expect(server.clan.getClanInfo(alphaId).OwnerUserId).toBe(p.a1.UserId)
				expect(select(2, call(server, p.a1, "Leave", Military))).toBe(Code.Ok)
				expect(server.clan.getClanInfo(alphaId).OwnerUserId).toBe(p.a2.UserId)
				expect(select(2, call(server, third, "Delete", Military))).toBe(Code.NotOwner)
				expect(select(2, call(server, p.a2, "Leave", Military))).toBe(Code.Ok)
				expect(select(2, call(server, third, "Leave", Military))).toBe(Code.Ok) -- 마지막 멤버
				expect(server.clan.getClanInfo(alphaId)).toBeNil()
				expect(rawRecord(server, alphaId).Clan.Deleted).toBe(true)
			end
		)

		t.test(
			"저장소 오류로 탈퇴가 실패하면 StoreError 이고 슬롯·포인터는 그대로(다시 시도하면 된다)",
			function()
				local server, p, alphaId = clanWorld()
				server.backend:failWhen(function(info)
					if info.store == STORE and info.op == "UpdateAsync" then
						return "502: 저장소 장애"
					end
					return nil
				end)
				expect(select(2, call(server, p.a2, "Leave", Military))).toBe(Code.StoreError)
				expect(pointerOf(server, p.a2, Military)).toBe(alphaId)
				expect(server.clan.getActiveClanId(p.a2)).toBe(alphaId)
				expect(server.clan.areSameClan(p.a1, p.a2)).toBe(true)
				server.backend:failWhen(nil)
				server.world.advance(2)
				expect(select(2, call(server, p.a2, "Leave", Military))).toBe(Code.Ok)
				expect(server.world.taskErrors).toEqual({})
			end
		)
	end)

	----------------------------------------------------------------------
	t.describe("무전 하위 채널 데이터(D-051)", function()
		t.test(
			"민간인·군대 클랜만, 클랜장만 추가·삭제, 상한·중복 이름 거부, 채널 ID 는 재사용 안 함, 생성 순 조회",
			function()
				local server = newServer()
				local owner = join(server, "주인", Civilian)
				local member = join(server, "멤버", Civilian)
				local clanId = createClan(server, owner, Civilian, "알파팀")
				joinClan(server, member, Civilian, clanId)
				local channelsChanged = recordSignal(server.clan.ClanChannelsChanged)

				expect(select(2, call(server, member, "AddChannel", Civilian, "무전1"))).toBe(Code.NotOwner)
				expect(select(2, pacedCall(server, owner, "AddChannel", Civilian, "무전1"))).toBe(Code.Ok)
				-- 정규화 이름이 같은 같은 작성자의 재요청은 멱등(새 채널 없음). 다른 작성자의 중복은 ChannelNameTaken(clanrules 스펙)
				expect(select(2, pacedCall(server, owner, "AddChannel", Civilian, "무전-1"))).toBe(Code.Ok)
				expect(select(2, pacedCall(server, owner, "AddChannel", Civilian, "무전2"))).toBe(Code.Ok)
				expect(select(2, pacedCall(server, owner, "AddChannel", Civilian, "!!"))).toBe(Code.NameBadChar)
				local list = server.clan.getChannels(clanId)
				expect(#list).toBe(2)
				expect(list[1].Id).toBe("Ch1")
				expect(list[1].Name).toBe("무전1")
				expect(list[1].CreatedBy).toBe(owner.UserId)
				expect(list[2].Id).toBe("Ch2")
				expect(#channelsChanged).toBe(2)
				expect(channelsChanged[1][1]).toBe(clanId)
				-- 멤버의 본인 전용 상태에도 반영된다
				server.world.advance(1)
				local slot = server.world.clanState(member).Slots[Civilian]
				expect(slot.CanManageChannels).toBe(false)
				expect(slot.ChannelsSupported).toBe(true)
				expect(#slot.Channels).toBe(2)
				expect(server.world.clanState(owner).Slots[Civilian].CanManageChannels).toBe(true)

				-- 삭제 후에도 번호를 다시 쓰지 않는다
				expect(select(2, pacedCall(server, member, "RemoveChannel", Civilian, "Ch2"))).toBe(Code.NotOwner)
				expect(select(2, pacedCall(server, owner, "RemoveChannel", Civilian, "Ch2"))).toBe(Code.Ok)
				expect(select(2, pacedCall(server, owner, "AddChannel", Civilian, "무전3"))).toBe(Code.Ok)
				local ids = {}
				for _, channel in server.clan.getChannels(clanId) do
					table.insert(ids, channel.Id)
				end
				expect(ids).toEqual({ "Ch1", "Ch3" })
				-- 상한
				for index = 1, ClanConfig.MaxChannels - 2 do
					expect(select(2, pacedCall(server, owner, "AddChannel", Civilian, "추가" .. index))).toBe(Code.Ok)
				end
				expect(select(2, pacedCall(server, owner, "AddChannel", Civilian, "넘침"))).toBe(Code.ChannelsFull)
				expect(#server.clan.getChannels(clanId)).toBe(ClanConfig.MaxChannels)
				expect(select(2, pacedCall(server, owner, "RemoveChannel", Civilian, "Ch99"))).toBe(Code.Ok) -- 이미 없다: 멱등
			end
		)

		t.test("괴수 클랜은 Unsupported · 클랜이 없으면 NotInClan · 군대 클랜은 가능", function()
			local server = newServer()
			local monster = join(server, "괴수", Monster)
			createClan(server, monster, Monster, "괴수무리")
			expect(select(2, call(server, monster, "AddChannel", Monster, "무전"))).toBe(Code.Unsupported)
			expect(select(2, pacedCall(server, monster, "AddChannel", Civilian, "무전"))).toBe(Code.NotInClan)
			local soldier = join(server, "군인", Military)
			local clanId = createClan(server, soldier, Military, "군대팀")
			expect(select(2, call(server, soldier, "AddChannel", Military, "작전"))).toBe(Code.Ok)
			expect(server.clan.getChannels(clanId)[1].Name).toBe("작전")
			expect(server.clan.getChannels(bogusClanId("n"))).toEqual({})
			expect(server.clan.getChannels(clanId)).never.toBe(server.clan.getChannels(clanId)) -- 호출마다 복사본
		end)

		t.test(
			"채널 이름도 필터를 통과해야 한다(바뀌면 NameFiltered) · 필터는 작업당 한 번",
			function()
				local server = newServer()
				server.world.text:setBannedWords({ "bad" })
				local owner = join(server, "주인", Civilian)
				expect(select(2, call(server, owner, "Create", Civilian, "badclan"))).toBe(Code.NameFiltered)
				expect(#server.world.text.calls).toBe(1)
				local clanId = createClan(server, owner, Civilian, "알파팀")
				expect(#server.world.text.calls).toBe(2)
				expect(select(2, pacedCall(server, owner, "AddChannel", Civilian, "bad1"))).toBe(Code.NameFiltered)
				expect(#server.world.text.calls).toBe(3)
				expect(#server.clan.getChannels(clanId)).toBe(0)
				expect(select(2, pacedCall(server, owner, "AddChannel", Civilian, "good"))).toBe(Code.Ok)
				expect(#server.world.text.calls).toBe(4)
				local context = server.world.Enum.TextFilterContext.PublicChat
				expect(server.world.text.calls[4].context).toBe(context)
				expect(server.world.text.calls[4].userId).toBe(owner.UserId)
			end
		)

		t.test(
			"필터 오류·nil·결과 메서드 오류·시간 초과는 거절(fail closed), 재시도 없음 · 늦은 결과는 버린다",
			function()
				local server = newServer()
				local text = server.world.text
				local owner = join(server, "주인", Civilian)
				local injections = {
					function()
						text:failNext(1, "필터 서비스 오류")
					end,
					function()
						text:nilNext(1)
					end,
					function()
						text:failResultNext(1, "결과 오류")
					end,
					function()
						text:setLatency(ClanConfig.FilterTimeout + 5)
					end,
				}
				for _, inject in injections do
					server.world.advance(ClanConfig.CreateCooldown + 1)
					text:clearInjections()
					inject()
					local before = #text.calls
					expect(select(2, call(server, owner, "Create", Civilian, "알파팀"))).toBe(Code.NameFiltered)
					expect(#text.calls).toBe(before + 1) -- 재시도 없음
					expect(pointerOf(server, owner, Civilian)).toBeNil()
				end
				server.world.advance(10) -- 늦게 끝난 결과가 뒤늦게 뭔가를 만들지 않는다
				expect(server.backend:keys(STORE)).toEqual({})
				expect(server.world.taskErrors).toEqual({})
				text:clearInjections()
				server.world.advance(ClanConfig.CreateCooldown + 1)
				expect(select(2, call(server, owner, "Create", Civilian, "알파팀"))).toBe(Code.Ok)
			end
		)

		t.test(
			"작성자가 서버에 없으면 거절 · 작업 중에 이탈해도 오류 없이 끝난다",
			function()
				local server = newServer()
				local owner = join(server, "주인", Civilian)
				server.world.text:setLatency(2)
				local running = server.world.clanCallAsync(owner, "Create", Civilian, "알파팀")
				expect(running.done).toBe(false)
				server.world.removePlayer(owner) -- 필터가 끝나기 전에 나간다: 진짜 TextService 는 작성자가 없으면 호출이 실패한다
				server.world.advance(10)
				expect(running.done).toBe(true)
				expect(running.results[1]).toBe(false)
				expect(running.results[2]).toBe(Code.NameFiltered)
				expect(server.backend:keys(STORE)).toEqual({})
				expect(server.world.taskErrors).toEqual({})
				-- 이미 서버에 없는 작성자(조회 실패)는 필터를 부르지 않고 거절한다
				server.world.text:setLatency(nil)
				local other = join(server, "다른이", Civilian)
				local calls = #server.world.text.calls
				local getPlayers = server.world.Players.GetPlayers
				server.world.Players.GetPlayers = function()
					return {}
				end
				local filteredCode = select(2, call(server, other, "Create", Civilian, "베타팀"))
				server.world.Players.GetPlayers = getPlayers
				expect(filteredCode).toBe(Code.NameFiltered)
				expect(#server.world.text.calls).toBe(calls)
			end
		)
	end)
end
