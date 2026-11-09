--!nonstrict
-- ClanService 서버 여러 대 시나리오 스펙(가짜 서버 A · B). 계약: docs/stages/stage-2b.md §3.7, §9.2 "서버 간 동기화 · 복제 · 정리" (D-042, D-047, D-049, D-050).
-- 서버 A · B 는 같은 저장소(FakeDataStore) · 같은 시계 · 같은 메시징 허브(FakeMessagingService)를 공유하고 ServiceWorld.stepAll 이 함께 흘린다.
-- 정확성은 TTL(Config.Clan.RefreshInterval)이 보장하고 메시지는 가속이라는 원칙을 시험한다: 메시지가 유실·중복·순서 뒤바뀜이어도 TTL 안에 수렴하고,
-- 구독·발행이 실패해도 게임은 멈추지 않는다. 기대 시간은 Config 섹션 파일에서 계산한다. 한 서버 안의 규칙은 clanservice_sim.spec 이 시험한다.
local ServiceWorld = require("../../support/ServiceWorld")
local FakeDataStore = require("../../support/FakeDataStore")
local FakeMessagingService = require("../../support/FakeMessagingService")

return function(t)
	local expect = t.expect
	local ClanConfig = t.load("shared/Config/Clan")
	local Names = t.load("shared/Names")
	local ClanRules = t.load("shared/Logic/ClanRules")
	local ClanSync = t.load("shared/Logic/ClanSync")

	local START_EPOCH = 1700000000 -- 가짜 시작 시각(epoch 초)
	local STEP = 0.25 -- ServiceWorld 의 시간 걸음
	local SERVICES = { "DataService", "FactionService", "RelationService", "ClanService" }
	local Code = ClanRules.Code
	local Civilian, Military = Names.Faction.Civilian, Names.Faction.Military
	local STORE = ClanConfig.StoreName
	local VERIFY_WAIT = ClanConfig.TickInterval + 2 * STEP
	-- 메시지가 오면 이 안에 반영된다(합치기 지연 + GetAsync 4초 캐시 재시도 + 점검 간격). TTL 보다 훨씬 짧다.
	local MESSAGE_WAIT = ClanConfig.MessageRefreshDelay
		+ ClanConfig.MessageRetryDelay
		+ 2 * ClanConfig.TickInterval
		+ 2 * STEP
	-- 메시지가 없어도 이 안에 반영된다(최악 TTL + 점검 간격, 계약 §8)
	local TTL_WAIT = ClanConfig.RefreshInterval + ClanConfig.TickInterval + 2 * STEP

	-- 서버 A · B(같은 저장소 · 시계 · 허브). opts: selfDelivery, config, manual(Init · Start 를 시험이 직접), hub
	local function newCluster(opts)
		opts = opts or {}
		local clock = ServiceWorld.newClock({ epoch = START_EPOCH })
		local backend = FakeDataStore.newBackend({ now = clock.now, sleep = clock.wait })
		local hub = opts.hub
			or FakeMessagingService.newHub({
				schedule = ServiceWorld.clockScheduler(clock),
				selfDelivery = opts.selfDelivery == true,
				now = clock.now,
			})
		local cluster = { clock = clock, backend = backend, hub = hub, worlds = {} }
		for _, name in { "A", "B" } do
			local world = ServiceWorld.new({
				services = SERVICES,
				serverName = name,
				scheduler = true,
				sharedClock = clock,
				dataBackend = backend,
				messagingHub = hub,
				config = opts.config,
			})
			table.insert(cluster.worlds, world)
			cluster[name] = {
				world = world,
				data = world.Services.DataService,
				faction = world.Services.FactionService,
				relation = world.Services.RelationService,
				clan = world.Services.ClanService,
			}
		end
		for _, world in cluster.worlds do
			world.driveWorlds = cluster.worlds
		end
		function cluster.advance(seconds)
			ServiceWorld.stepAll(cluster.worlds, seconds, STEP)
		end
		function cluster.start()
			for _, world in cluster.worlds do
				expect(world.init()).toBeNil()
				expect(world.start()).toBeNil()
			end
			cluster.advance(1)
		end
		if not opts.manual then
			cluster.start()
		end
		return cluster
	end

	local function join(cluster, server, name, faction, userId)
		local player = server.world.addPlayer(name, userId)
		for _ = 1, 400 do
			if server.data.isLoaded(player) then
				break
			end
			cluster.advance(STEP)
		end
		expect(server.data.isLoaded(player)).toBe(true)
		if faction ~= nil then
			expect((server.world.select(player, faction))).toBe(true)
		end
		return player
	end

	local function call(server, player, remote, ...)
		return server.world.clanCall(player, remote, ...)
	end

	local function createClan(cluster, server, player, faction, name)
		cluster.advance(ClanConfig.CreateCooldown + 1)
		local ok, code = call(server, player, "Create", faction, name)
		expect(code).toBe(Code.Ok)
		expect(ok).toBe(true)
		return server.clan.getClanId(player, faction)
	end

	local function joinClan(server, player, faction, clanId)
		local ok, code = call(server, player, "Join", faction, clanId)
		expect(code).toBe(Code.Ok)
		expect(ok).toBe(true)
	end

	local function pointerOf(server, player, faction)
		local profile = server.data.getProfileCopy(player)
		return profile and profile.ClanIds[faction] or nil
	end

	local function recordSignal(signal)
		local fired = {}
		signal:Connect(function(...)
			table.insert(fired, table.pack(...))
		end)
		return fired
	end

	-- 서버를 나간다(프로필을 저장하고 해제까지 기다린다)
	local function leaveServer(cluster, server, player)
		server.data.saveNow(player)
		server.world.removePlayer(player)
		cluster.advance(3)
	end

	-- 서버 A 에서 클랜을 만들고 가입한 뒤 서버 B 로 옮겨 접속한다: 클랜장은 A 에 남고 멤버들(userId 목록)이 B 에 접속한다.
	-- 돌려주는 값: 클랜장(A), B 의 멤버들(userId 순서대로), 클랜 ID
	local function clanSpanningServers(cluster, memberIds)
		local owner = join(cluster, cluster.A, "주인", Civilian, 1001)
		local clanId = createClan(cluster, cluster.A, owner, Civilian, "알파팀")
		local members = {}
		for index, userId in memberIds do
			local onA = join(cluster, cluster.A, "멤버" .. index, Civilian, userId)
			joinClan(cluster.A, onA, Civilian, clanId)
			leaveServer(cluster, cluster.A, onA)
			members[index] = join(cluster, cluster.B, "멤버" .. index, Civilian, userId)
		end
		cluster.advance(VERIFY_WAIT)
		return owner, members, clanId
	end

	local function infoOn(server, clanId)
		return server.clan.getClanInfo(clanId)
	end

	local function noErrors(cluster)
		for _, world in cluster.worlds do
			expect(world.taskErrors).toEqual({})
		end
		expect(cluster.clock.errors).toEqual({})
		expect(cluster.hub.errors).toEqual({})
	end

	----------------------------------------------------------------------
	t.describe("클랜 소속은 서버를 나가도 유지되고 서버 간 공유된다", function()
		t.test(
			"서버 A 에서 가입 → 나감 → 서버 B 에서 접속하면 같은 클랜(미검증 → 검증 뒤 활성)",
			function()
				local cluster = newCluster()
				local owner = join(cluster, cluster.A, "주인", Civilian, 1001)
				local clanId = createClan(cluster, cluster.A, owner, Civilian, "알파팀")
				local onA = join(cluster, cluster.A, "멤버", Civilian, 2002)
				joinClan(cluster.A, onA, Civilian, clanId)
				expect(cluster.A.clan.areSameClan(owner, onA)).toBe(true)
				leaveServer(cluster, cluster.A, onA)
				expect(cluster.A.clan.areSameClan(owner, onA)).toBe(false) -- 나간 플레이어

				-- 서버 B: 같은 UserId 로 접속하면 프로필의 포인터로 같은 클랜을 되찾는다
				local onB = join(cluster, cluster.B, "멤버", Civilian, 2002)
				expect(pointerOf(cluster.B, onB, Civilian)).toBe(clanId)
				cluster.advance(VERIFY_WAIT)
				expect(cluster.B.clan.getActiveClanId(onB)).toBe(clanId)
				expect(onB:GetAttribute(Names.Attr.ClanId)).toBe(clanId)
				expect(onB:GetAttribute(Names.Attr.ClanName)).toBe("알파팀")
				expect(infoOn(cluster.B, clanId).MemberCount).toBe(2)
				-- 같은 서버의 다른 멤버가 합류하면 서로 같은 클랜(보호)이다
				local third = join(cluster, cluster.B, "신입", Civilian, 3003)
				joinClan(cluster.B, third, Civilian, clanId)
				expect(cluster.B.clan.areSameClan(onB, third)).toBe(true)
				expect(cluster.B.relation.canDamage(onB, third)).toBe(false)
				noErrors(cluster)
			end
		)

		t.test(
			"A 의 가입이 B 의 다른 멤버 캐시에 메시지로 즉시 반영된다(자기 수신 여부와 무관)",
			function()
				for _, selfDelivery in { false, true } do
					local cluster = newCluster({ selfDelivery = selfDelivery })
					local _, _, clanId = clanSpanningServers(cluster, { 2002 })
					expect(infoOn(cluster.B, clanId).MemberCount).toBe(2)
					local changed = recordSignal(cluster.B.clan.ClanChanged)
					local fresh = join(cluster, cluster.A, "신입", Civilian, 4004)
					joinClan(cluster.A, fresh, Civilian, clanId)
					expect(MESSAGE_WAIT < ClanConfig.RefreshInterval).toBe(true) -- 메시지가 TTL 보다 빠르다는 전제
					cluster.advance(MESSAGE_WAIT)
					expect(infoOn(cluster.B, clanId).MemberCount).toBe(3)
					expect(#changed >= 1).toBe(true)
					expect(changed[#changed][1]).toBe(clanId)
					noErrors(cluster)
				end
			end
		)

		t.test("메시지가 유실되면 TTL(RefreshInterval + TickInterval) 안에 반영된다", function()
			local cluster = newCluster()
			local _, _, clanId = clanSpanningServers(cluster, { 2002 })
			cluster.hub:dropWhen(function()
				return true
			end)
			local fresh = join(cluster, cluster.A, "신입", Civilian, 4004)
			joinClan(cluster.A, fresh, Civilian, clanId)
			cluster.advance(MESSAGE_WAIT)
			expect(infoOn(cluster.B, clanId).MemberCount).toBe(2) -- 메시지 없이는 아직 모른다(TTL 전)
			cluster.advance(TTL_WAIT)
			expect(infoOn(cluster.B, clanId).MemberCount).toBe(3)
			expect(cluster.hub:droppedCount() >= 1).toBe(true)
			noErrors(cluster)
		end)

		t.test(
			"메시지 유실·중복·순서 뒤바뀜이 섞여도 B 의 캐시가 A 의 최종 레코드로 수렴한다",
			function()
				local cluster = newCluster()
				local owner, _, clanId = clanSpanningServers(cluster, { 2002 })
				cluster.hub:duplicateNext(2)
				cluster.hub:reorderNext(2)
				local fresh = join(cluster, cluster.A, "신입", Civilian, 4004)
				joinClan(cluster.A, fresh, Civilian, clanId) -- 메시지 1
				cluster.A.clan.addChannel(owner, Civilian, "무전1") -- 메시지 2(합쳐지거나 뒤바뀐다)
				cluster.advance(ClanConfig.PublishMinInterval + 2 * ClanConfig.TickInterval)
				cluster.hub:clearInjections()
				cluster.hub:dropNext(1) -- 마지막 알림은 유실
				cluster.A.clan.addChannel(owner, Civilian, "무전2")
				cluster.advance(TTL_WAIT + MESSAGE_WAIT)
				local raw = cluster.backend:raw(STORE, clanId)
				local info = infoOn(cluster.B, clanId)
				expect(info.Rev).toBe(raw.Rev)
				expect(info.MemberCount).toBe(3)
				expect(#info.Channels).toBe(2)
				expect(info.Channels[2].Name).toBe("무전2")
				noErrors(cluster)
			end
		)
	end)

	----------------------------------------------------------------------
	-- 회귀: B 의 캐시가 낡은 상태(다른 클랜원 때문에 이미 있음)에서 다른 서버 가입 직후 접속해도 포인터를 지우지 않는다(신선한 읽기로 확인).
	t.describe("접속 직후 포인터 검증은 낡은 캐시로 소속을 지우지 않는다(D-042)", function()
		-- 서버 B 에 클랜원 2002 가 캐시를 가진 채, 4004 가 A 에서 가입하고 나가 B 에 접속한다. delivery: 메시지 전달 여부
		local function joinOnAThenLoadOnB(cluster, clanId, userId)
			local onA = join(cluster, cluster.A, "신입", Civilian, userId)
			joinClan(cluster.A, onA, Civilian, clanId)
			leaveServer(cluster, cluster.A, onA)
			-- 알림 합치기 지연(MessageRefreshDelay)보다 일찍: B 캐시는 아직 낡았다
			return join(cluster, cluster.B, "신입", Civilian, userId)
		end

		for _, delivery in { "메시지 전달", "메시지 유실" } do
			t.test(
				"서버 A 가입 직후 B 접속(" .. delivery .. "): 소속과 레코드의 멤버가 유지된다",
				function()
					local cluster = newCluster()
					local _, _, clanId = clanSpanningServers(cluster, { 2002 })
					if delivery == "메시지 유실" then
						cluster.hub:dropWhen(function()
							return true
						end)
					end
					expect(infoOn(cluster.B, clanId).MemberCount).toBe(2) -- B 의 캐시: 4004 가 없다
					local onB = joinOnAThenLoadOnB(cluster, clanId, 4004)
					expect(pointerOf(cluster.B, onB, Civilian)).toBe(clanId)
					cluster.advance(VERIFY_WAIT)
					expect(pointerOf(cluster.B, onB, Civilian)).toBe(clanId)
					expect(cluster.B.clan.getActiveClanId(onB)).toBe(clanId)
					expect(onB:GetAttribute(Names.Attr.ClanId)).toBe(clanId)
					-- 레코드에도 멤버로 남아 있고(유령이 아니다) B 의 캐시도 따라온다
					expect(cluster.backend:raw(STORE, clanId).Clan.Members[tostring(4004)] ~= nil).toBe(true)
					cluster.advance(TTL_WAIT)
					expect(cluster.B.clan.getActiveClanId(onB)).toBe(clanId)
					expect(infoOn(cluster.B, clanId).MemberCount).toBe(3)
					noErrors(cluster)
				end
			)
		end

		t.test(
			"신선한 읽기에서도 멤버가 아니면(다른 서버에서 탈퇴) 포인터가 지워진다",
			function()
				local cluster = newCluster()
				local _, members, clanId = clanSpanningServers(cluster, { 2002, 3003 })
				cluster.hub:dropWhen(function()
					return true
				end)
				-- 3003 이 B 에서 탈퇴한 뒤 프로필의 낡은 포인터가 남은 채 다른 서버로 가는 경우를 흉내 낸다: 레코드에서만 빠진다
				expect(select(2, call(cluster.B, members[2], "Leave", Civilian))).toBe(Code.Ok)
				local backendRecord = cluster.backend:raw(STORE, clanId)
				expect(backendRecord.Clan.Members[tostring(3003)]).toBeNil()
				-- A 에서 3003 을 다시 접속시키고(포인터는 지워져 있다) 포인터를 되살려 낡은 포인터 상황을 만든다
				leaveServer(cluster, cluster.B, members[2])
				local onA = join(cluster, cluster.A, "복귀", Civilian, 3003)
				expect(pointerOf(cluster.A, onA, Civilian)).toBeNil()
				cluster.advance(VERIFY_WAIT)
				expect(cluster.A.clan.getActiveClanId(onA)).toBeNil()
				noErrors(cluster)
			end
		)
	end)

	----------------------------------------------------------------------
	t.describe("다른 서버의 삭제·탈퇴는 최악 TTL 이내에 반영된다(D-049)", function()
		local function twoOnB(cluster)
			local owner, members, clanId = clanSpanningServers(cluster, { 2002, 3003 })
			expect(cluster.B.clan.areSameClan(members[1], members[2])).toBe(true)
			return owner, members, clanId
		end

		t.test(
			"클랜장이 A 에서 삭제하면 B 의 멤버들은 메시지가 유실돼도 TTL 안에 풀리고 포인터가 지워진다",
			function()
				local cluster = newCluster()
				local owner, members, clanId = twoOnB(cluster)
				local active = recordSignal(cluster.B.clan.ActiveClanChanged)
				cluster.hub:dropWhen(function()
					return true
				end)
				expect(select(2, call(cluster.A, owner, "Delete", Civilian))).toBe(Code.Ok)
				expect(cluster.A.clan.getActiveClanId(owner)).toBeNil() -- 로컬은 즉시
				cluster.advance(2)
				-- B 는 아직 낡은 값을 안다(보호가 길어지는 쪽 — 위험하지 않다, 계약 §10)
				expect(cluster.B.clan.areSameClan(members[1], members[2])).toBe(true)
				cluster.advance(TTL_WAIT)
				expect(cluster.B.clan.areSameClan(members[1], members[2])).toBe(false)
				for _, member in members do
					expect(cluster.B.clan.getActiveClanId(member)).toBeNil()
					expect(member:GetAttribute(Names.Attr.ClanId)).toBeNil()
					expect(pointerOf(cluster.B, member, Civilian)).toBeNil()
				end
				expect(#active).toBe(2)
				expect(infoOn(cluster.B, clanId)).toBeNil()
				noErrors(cluster)
			end
		)

		t.test("메시지가 전달되면 삭제는 TTL 보다 빨리 반영된다", function()
			local cluster = newCluster()
			local owner, members = twoOnB(cluster)
			expect(select(2, call(cluster.A, owner, "Delete", Civilian))).toBe(Code.Ok)
			cluster.advance(MESSAGE_WAIT)
			expect(cluster.B.clan.areSameClan(members[1], members[2])).toBe(false)
			expect(pointerOf(cluster.B, members[1], Civilian)).toBeNil()
			noErrors(cluster)
		end)

		t.test(
			"클랜장이 A 에서 탈퇴하면 B 의 멤버가 새 클랜장이 된 것을 TTL 안에 알게 된다",
			function()
				local cluster = newCluster()
				local owner, members, clanId = twoOnB(cluster)
				cluster.hub:dropWhen(function()
					return true
				end)
				local changed = recordSignal(cluster.B.clan.ClanChanged)
				expect(select(2, call(cluster.A, owner, "Leave", Civilian))).toBe(Code.Ok)
				expect(infoOn(cluster.B, clanId).OwnerUserId).toBe(owner.UserId) -- 아직 낡은 값
				cluster.advance(TTL_WAIT)
				local info = infoOn(cluster.B, clanId)
				expect(info.OwnerUserId).toBe(members[1].UserId) -- 가장 먼저 가입한 멤버
				expect(info.MemberCount).toBe(2)
				expect(#changed >= 1).toBe(true)
				expect(cluster.B.world.clanState(members[1]).Slots[Civilian].IsOwner).toBe(true)
				expect(cluster.B.world.clanState(members[2]).Slots[Civilian].IsOwner).toBe(false)
				expect(cluster.B.clan.areSameClan(members[1], members[2])).toBe(true) -- 클랜은 그대로 산다
				noErrors(cluster)
			end
		)

		t.test(
			"작업 중(Busy)인 플레이어는 포인터 검증을 미루고 작업이 끝난 뒤에 한다",
			function()
				local cluster = newCluster()
				local owner, members, clanId = clanSpanningServers(cluster, { 2002 })
				local member = members[1]
				local soldier = join(cluster, cluster.A, "군인", Military, 5005)
				local militaryId = createClan(cluster, cluster.A, soldier, Military, "군대팀")
				cluster.hub:dropWhen(function()
					return true
				end)
				expect(select(2, call(cluster.A, owner, "Delete", Civilian))).toBe(Code.Ok)
				-- B 의 멤버는 군대 클랜 가입을 시작한다: 저장소가 느려서 한동안 Busy 다
				local slowSeconds = TTL_WAIT + 10
				cluster.backend:setLatency(function(info)
					if info.store == STORE and info.op == "UpdateAsync" then
						return slowSeconds
					end
					return 0
				end)
				local running = cluster.B.world.clanCallAsync(member, "Join", Military, militaryId)
				expect(running.done).toBe(false)
				cluster.advance(TTL_WAIT) -- B 가 삭제를 읽었지만 Busy 라 포인터 검증을 미룬다
				expect(running.done).toBe(false)
				expect(infoOn(cluster.B, clanId)).toBeNil() -- 캐시는 삭제를 알고 있다
				expect(pointerOf(cluster.B, member, Civilian)).toBe(clanId) -- 포인터는 아직 지우지 않았다
				cluster.advance(slowSeconds)
				expect(running.done).toBe(true)
				expect(running.results[2]).toBe(Code.Ok)
				expect(pointerOf(cluster.B, member, Civilian)).toBeNil() -- 작업이 끝난 뒤 검증이 지웠다
				expect(pointerOf(cluster.B, member, Military)).toBe(militaryId)
				noErrors(cluster)
			end
		)

		t.test(
			"소속 접속자가 없으면 캐시를 버리고 그 클랜의 메시지에는 저장소를 읽지 않는다",
			function()
				local cluster = newCluster()
				local owner, members, clanId = clanSpanningServers(cluster, { 2002 })
				leaveServer(cluster, cluster.B, members[1])
				expect(infoOn(cluster.B, clanId)).toBeNil()
				expect(cluster.B.clan.getOnlineMembers(clanId)).toEqual({})
				local before = cluster.backend:countCalls("GetAsync", "B")
				local fresh = join(cluster, cluster.A, "신입", Civilian, 4004)
				joinClan(cluster.A, fresh, Civilian, clanId)
				cluster.A.clan.addChannel(owner, Civilian, "무전1")
				cluster.advance(MESSAGE_WAIT + TTL_WAIT)
				expect(cluster.hub:deliveredCount("B") >= 1).toBe(true) -- 메시지는 도착했다
				expect(cluster.backend:countCalls("GetAsync", "B")).toBe(before) -- 그러나 읽지 않는다
				expect(infoOn(cluster.B, clanId)).toBeNil()
				noErrors(cluster)
			end
		)
	end)

	----------------------------------------------------------------------
	t.describe("메시징은 가속일 뿐: 구독·발행 실패는 게임을 막지 않는다", function()
		t.test("구독 실패는 로그만 남기고 Start 가 끝난다 · TTL 로 계속 동작한다", function()
			local cluster = newCluster({ manual = true })
			cluster.hub:failNext("SubscribeAsync", 1, "구독 불가")
			cluster.start()
			expect(cluster.A.world.warned("구독 실패")).toBe(true)
			expect(cluster.hub:subscriptionCount("A", ClanConfig.MessagingTopic)).toBe(0)
			expect(cluster.hub:subscriptionCount("B", ClanConfig.MessagingTopic)).toBe(1)
			expect(cluster.A.world.startFailures).toEqual({})
			local owner = join(cluster, cluster.A, "주인", Civilian, 1001)
			local clanId = createClan(cluster, cluster.A, owner, Civilian, "알파팀")
			expect(clanId).never.toBeNil()
			noErrors(cluster)
		end)

		t.test(
			"발행 실패는 로그만, 변경은 TTL 로 전달된다 · 성공한 발행은 클랜 ID·Rev 만 싣는다",
			function()
				local cluster = newCluster()
				local owner, _, clanId = clanSpanningServers(cluster, { 2002 })
				cluster.hub:failNext("PublishAsync", 1, "발행 실패")
				local fresh = join(cluster, cluster.A, "신입", Civilian, 4004)
				joinClan(cluster.A, fresh, Civilian, clanId)
				cluster.advance(MESSAGE_WAIT)
				expect(cluster.A.world.warned("발행 실패")).toBe(true)
				expect(infoOn(cluster.B, clanId).MemberCount).toBe(2) -- 알림이 없어서 아직 모른다
				cluster.advance(TTL_WAIT)
				expect(infoOn(cluster.B, clanId).MemberCount).toBe(3)
				cluster.A.clan.addChannel(owner, Civilian, "무전1")
				cluster.advance(ClanConfig.PublishMinInterval + 2 * ClanConfig.TickInterval)
				local last = cluster.hub.published[#cluster.hub.published]
				expect(last.topic).toBe(ClanConfig.MessagingTopic)
				expect(last.Data).toEqual({
					K = ClanSync.Kind.Updated,
					C = clanId,
					R = cluster.backend:raw(STORE, clanId).Rev,
				})
				noErrors(cluster)
			end
		)

		t.test("같은 클랜의 연속 변경은 한 메시지로 합쳐진다(최신 Rev)", function()
			local cluster = newCluster()
			local owner = join(cluster, cluster.A, "주인", Civilian, 1001)
			local clanId = createClan(cluster, cluster.A, owner, Civilian, "알파팀")
			cluster.advance(5)
			local before = #cluster.hub.published
			for index = 1, 3 do
				expect(select(2, cluster.A.clan.addChannel(owner, Civilian, "무전" .. index))).toBe(Code.Ok)
			end
			cluster.advance(5)
			expect(#cluster.hub.published).toBe(before + 1)
			expect(cluster.hub.published[#cluster.hub.published].Data.R).toBe(4) -- 만들기 1 + 채널 3
			expect(cluster.hub.published[#cluster.hub.published].Data.C).toBe(clanId)
		end)

		t.test(
			"발행은 분당 PublishMaxPerMinute 를 넘지 않고 남은 것은 다음 분에 나간다",
			function()
				local cluster = newCluster({
					config = {
						Clan = function(section)
							section.PublishMaxPerMinute = 2 -- 임시 시험값(한도를 쉽게 넘기려고)
						end,
					},
				})
				local owners = {}
				for index = 1, 3 do
					owners[index] = join(cluster, cluster.A, "주인" .. index, Civilian, 1000 + index)
					expect(select(2, call(cluster.A, owners[index], "Create", Civilian, "클랜" .. index))).toBe(
						Code.Ok
					)
				end
				cluster.advance(10)
				expect(#cluster.hub.published).toBe(2)
				cluster.advance(60)
				expect(#cluster.hub.published).toBe(3)
			end
		)

		t.test("Debug.ClanDisableMessaging 이면 구독도 발행도 하지 않는다(TTL 재조회만)", function()
			local cluster = newCluster({
				config = {
					Debug = function(section)
						section.ClanDisableMessaging = true
					end,
				},
			})
			expect(cluster.hub:subscriptionCount("A", ClanConfig.MessagingTopic)).toBe(0)
			local owner, _, clanId = clanSpanningServers(cluster, { 2002 })
			cluster.A.clan.addChannel(owner, Civilian, "무전1")
			cluster.advance(TTL_WAIT)
			expect(#cluster.hub.published).toBe(0)
			expect(#infoOn(cluster.B, clanId).Channels).toBe(1) -- TTL 로 전달된다
			noErrors(cluster)
		end)
	end)

	----------------------------------------------------------------------
	t.describe("복제 · 정리(D-050)", function()
		-- 민간인 클랜 "알파팀"의 클랜장(주인)과 같은 서버의 무소속 구경꾼
		local function oneClan()
			local cluster = newCluster()
			local owner = join(cluster, cluster.A, "주인", Civilian, 1001)
			local clanId = createClan(cluster, cluster.A, owner, Civilian, "알파팀")
			local watcher = join(cluster, cluster.A, "구경꾼", Civilian, 2002)
			cluster.advance(2)
			return cluster, owner, watcher, clanId
		end

		local function lastState(server, player)
			local states = server.world.clanStates(player)
			return states[#states]
		end

		local function containsNumber(value, number)
			if type(value) == "number" then
				return value == number
			elseif type(value) == "table" then
				for _, inner in value do
					if containsNumber(inner, number) then
						return true
					end
				end
			end
			return false
		end

		t.test(
			"Attribute 는 활성 클랜(ClanId · ClanName)만, 슬롯·목록은 본인 전용 이벤트로만 간다",
			function()
				local cluster, owner, watcher, clanId = oneClan()
				local server = cluster.A
				-- 활성이 아닌 슬롯(군대)도 하나 만든다: Attribute 로는 나가지 않는다
				createClan(cluster, server, owner, Military, "군대팀")
				cluster.advance(2)
				for _, entry in server.world.attrLog(owner) do
					expect(entry[1] == "Faction" or entry[1] == Names.Attr.ClanId or entry[1] == Names.Attr.ClanName).toBe(
						true
					)
				end
				expect(owner:GetAttribute(Names.Attr.ClanId)).toBe(clanId)
				expect(watcher:GetAttribute(Names.Attr.ClanId)).toBeNil()

				local mine = lastState(server, owner)
				expect(mine.Slots[Civilian].ClanId).toBe(clanId)
				expect(mine.Slots[Civilian].Verified).toBe(true)
				expect(mine.Slots[Civilian].Name).toBe("알파팀")
				expect(mine.Slots[Civilian].MemberCount).toBe(1)
				expect(mine.Slots[Civilian].IsOwner).toBe(true)
				expect(mine.Slots[Military].Name).toBe("군대팀")
				expect(mine.Lists[Civilian]).toEqual({}) -- 내 슬롯 클랜은 목록에서 제외
				-- 구경꾼의 상태: 슬롯은 비어 있고 이 서버의 민간인 클랜 목록에 알파팀이 보인다(가입 요청용 공개 값만)
				local theirs = lastState(server, watcher)
				expect(theirs.Slots).toEqual({})
				expect(#theirs.Lists[Civilian]).toBe(1)
				local entry = theirs.Lists[Civilian][1]
				expect(entry).toEqual({
					ClanId = clanId,
					Name = "알파팀",
					MemberCount = 1,
					OnlineCount = 1,
					Full = false,
				})
				expect(containsNumber(theirs, owner.UserId)).toBe(false) -- 다른 사람의 UserId 는 없다
				for _, record in server.world.firedTo(watcher, "Clan.StateChanged") do
					expect(containsNumber(record.args[1], owner.UserId)).toBe(false)
				end
				-- 구경꾼이 가입하면 목록 대신 슬롯, 접속 인원은 둘
				joinClan(server, watcher, Civilian, clanId)
				cluster.advance(2)
				expect(lastState(server, watcher).Slots[Civilian].MemberCount).toBe(2)
				expect(lastState(server, watcher).Lists[Civilian]).toEqual({})
				expect(#server.clan.getOnlineMembers(clanId)).toBe(2)
				local other = join(cluster, server, "제삼자", Civilian, 3003)
				cluster.advance(2)
				expect(lastState(server, other).Lists[Civilian][1].OnlineCount).toBe(2)
				noErrors(cluster)
			end
		)

		t.test(
			"Seq 는 본인에게 보낼 때마다 늘고(GetState 응답 포함), 변경은 ClientSyncInterval 로 합쳐진다",
			function()
				local cluster, owner, _, clanId = oneClan()
				local server = cluster.A
				cluster.advance(3)
				local seqs = {}
				for _, state in server.world.clanStates(owner) do
					table.insert(seqs, state.Seq)
				end
				expect(#seqs >= 1).toBe(true)
				for index = 2, #seqs do
					expect(seqs[index] > seqs[index - 1]).toBe(true)
				end
				local polled = server.world.clanState(owner)
				expect(polled.Seq > seqs[#seqs]).toBe(true)
				expect(ClanSync.mergeClientState(lastState(server, owner), polled)).toEqual(polled) -- 더 큰 Seq 만 채택

				-- 한 순간의 여러 변경(채널 3개)은 한 번의 전송으로 합쳐진다. 그 뒤 ClientSyncInterval 안에는 더 보내지 않는다.
				local before = #server.world.clanStates(owner)
				for index = 1, 3 do
					expect(select(2, server.clan.addChannel(owner, Civilian, "무전" .. index))).toBe(Code.Ok)
				end
				cluster.advance(STEP)
				cluster.advance(ClanConfig.ClientSyncInterval)
				expect(#server.world.clanStates(owner)).toBe(before + 1)
				local last = lastState(server, owner)
				expect(#last.Slots[Civilian].Channels).toBe(3)
				expect(clanId).never.toBeNil()
			end
		)

		t.test(
			"나가면 활성 클랜 해제(ActiveClanChanged 새 값 nil) · 온라인 목록·캐시에서 빠진다",
			function()
				local cluster, owner, watcher, clanId = oneClan()
				local server = cluster.A
				joinClan(server, watcher, Civilian, clanId)
				local active = recordSignal(server.clan.ActiveClanChanged)
				expect(server.clan.getOnlineMembers(clanId, true)).toEqual({ owner, watcher })
				expect((server.world.select(watcher, Military))).toBe(true) -- 현재 진영이 다르면 activeOnly 에서 빠진다
				expect(server.clan.getOnlineMembers(clanId, true)).toEqual({ owner })
				expect(server.clan.getOnlineMembers(clanId)).toEqual({ owner, watcher })
				expect((server.world.select(watcher, Civilian))).toBe(true)

				server.world.removePlayer(watcher)
				expect(server.clan.getActiveClanId(watcher)).toBeNil()
				expect(server.clan.areSameClan(owner, watcher)).toBe(false)
				expect(active[#active][1]).toBe(watcher)
				expect(active[#active][2]).toBeNil()
				expect(active[#active][3]).toBe(clanId)
				expect(server.clan.getOnlineMembers(clanId)).toEqual({ owner })
				server.world.removePlayer(owner)
				expect(server.clan.getClanInfo(clanId)).toBeNil() -- 접속자가 없으면 캐시를 버린다
				expect(server.clan.getOnlineMembers(clanId)).toEqual({})
				cluster.advance(5)
				noErrors(cluster)
			end
		)
	end)
end
