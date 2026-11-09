--!nonstrict
-- Logic/ClanOps 시나리오 스펙: 가짜 DataStore 하나를 서버 A·B 가 공유한다(가짜 시계·호출 지연으로 경쟁을 만든다).
-- 동시 가입 상한 · 같은 이름 동시 생성 · 낡은 선점 · 가입 대 삭제 · 클랜장 탈퇴 대 가입 · 생성 도중 서버 종료 치유 · 응답 유실 · 해시 충돌 · 재시도/OpDeadline.
-- 계약: docs/stages/stage-2b.md §3.3, §9.2(경쟁·치유), D-046·D-047. 단일 서버 규칙은 clanops.spec.
local FakeDataStore = require("../../support/FakeDataStore")
local ServiceWorld = require("../../support/ServiceWorld")

return function(t)
	local expect = t.expect
	local ClanOps = t.load("shared/Logic/ClanOps")
	local Rules = t.load("shared/Logic/ClanRules")
	local Name = t.load("shared/Logic/ClanName")
	local Sync = t.load("shared/Logic/ClanSync")
	local Adapter = t.load("shared/Logic/DataStoreAdapter")
	local DataSession = t.load("shared/Logic/DataSession")
	local cfg = t.load("shared/Config/Clan")
	local dataCfg = t.load("shared/Config/Data")

	local START = 1700000000
	local STORE = cfg.StoreName
	local Code = Rules.Code
	local CIVILIAN = "Civilian"
	local OWNER, MEMBER = 11, 12

	local function isClaimKey(key)
		return string.sub(key, 1, #cfg.NameKeyPrefix) == cfg.NameKeyPrefix
	end

	local function newEnv()
		local clock = ServiceWorld.newClock({ epoch = START })
		local backend = FakeDataStore.newBackend({ now = clock.now, sleep = clock.wait })
		local env = { clock = clock, backend = backend, sleeps = {}, pointers = {}, steps = 0, guid = 0, latency = {} }
		env.filter = function(text)
			return true, text
		end

		function env.advance(seconds)
			for _ = 1, math.floor(seconds / 0.25 + 0.5) do
				clock.shift(0.25)
				clock.wake()
			end
		end

		function env.go(fn)
			local job = { done = false }
			clock.spawn(function()
				job.result = table.pack(fn())
				job.done = true
			end)
			return job
		end

		function env.finish(jobs)
			local waited = 0
			local function allDone()
				for _, job in jobs do
					if not job.done then
						return false
					end
				end
				return true
			end
			while not allDone() and waited < 600 and #clock.errors == 0 do
				env.advance(0.25)
				waited += 0.25
			end
			if #clock.errors > 0 then
				error(clock.errors[1], 0)
			end
			if not allDone() then
				error("작업이 끝나지 않았다", 0)
			end
			local results = {}
			for index, job in jobs do
				results[index] = job.result[1]
			end
			return results
		end

		-- 서버가 이 지점에서 죽는다(스레드가 영원히 멈춘다): 저장소·포인터 변경 단계(선점 1, 레코드 2, 선점 확인 3, 포인터 4)를 센다
		local function step()
			env.steps += 1
			if env.crashAt == env.steps then
				coroutine.yield()
			end
		end

		function env.server(serverName)
			local inner = Adapter.wrap(backend:connect(serverName, STORE))
			local deps = {
				Config = cfg,
				Adapter = {
					get = inner.get,
					update = function(key, transform, userIds)
						step()
						return inner.update(key, transform, userIds)
					end,
				},
				Rules = Rules,
				Name = Name,
				Now = clock.now,
				Clock = function()
					return clock.osClock
				end,
				Sleep = function(seconds)
					table.insert(env.sleeps, seconds)
					clock.wait(seconds)
				end,
				Random = function()
					return 0.5
				end,
				NewGuid = function()
					env.guid += 1
					return string.format("%08d-0000-0000-0000-%012d", string.byte(serverName), env.guid)
				end,
				Filter = function(text, userId)
					return env.filter(text, userId)
				end,
				ClassifyError = DataSession.classifyError,
				RetryDelay = function(kind, attempt, random)
					return DataSession.retryDelay(dataCfg, kind, attempt, random)
				end,
				Log = function() end,
			}
			local server = { ops = ClanOps.new(deps) }
			-- 새 스레드에서 시작만 한다
			function server.start(method, ...)
				local args = table.pack(...)
				return env.go(function()
					return server.ops[method](table.unpack(args, 1, args.n))
				end)
			end
			function server.call(method, ...)
				local job = server.start(method, ...)
				env.finish({ job })
				return table.unpack(job.result, 1, job.result.n)
			end
			return server
		end

		function env.ctx(userId, faction)
			local slot = userId .. ":" .. faction
			return {
				UserId = userId,
				Faction = faction,
				GetPointer = function()
					return env.pointers[slot]
				end,
				SetPointer = function(expected, new)
					step()
					if env.pointers[slot] ~= expected then
						return false
					end
					env.pointers[slot] = new
					return true
				end,
			}
		end

		function env.pointer(userId, faction)
			return env.pointers[userId .. ":" .. faction]
		end

		function env.record(clanId)
			return backend:raw(STORE, clanId)
		end

		function env.claimKeyOf(faction, name)
			return Name.claimKey(cfg, faction, Name.key(name))
		end

		function env.claim(faction, name)
			return backend:raw(STORE, env.claimKeyOf(faction, name))
		end

		function env.setLatency(perServer)
			env.latency = perServer
			backend:setLatency(function(call)
				return env.latency[call.server]
			end)
		end

		function env.memberCount(clanId)
			local count = 0
			for _ in env.record(clanId).Clan.Members do
				count += 1
			end
			return count
		end

		function env.seedClan(n, faction, name, owner, members)
			local clanId = Name.newClanId(cfg, string.format("seed0000-0000-0000-0000-%012d", n))
			local record = Rules.create(cfg, nil, {
				ClanId = clanId,
				Faction = faction,
				Name = name,
				NameKey = Name.key(name),
				OwnerUserId = owner,
				Now = START - 1000,
			})
			for index, userId in members or {} do
				record = Rules.join(cfg, record, { UserId = userId, Faction = faction, Now = START - 1000 + index })
			end
			backend:poke(STORE, clanId, record, { owner })
			env.seedClaim(faction, name, clanId, START - 1000)
			return clanId
		end

		function env.seedClaim(faction, name, clanId, claimedAt)
			local claim = Rules.claimName(cfg, nil, {
				ClanId = clanId,
				Faction = faction,
				NameKey = Name.key(name),
				ClaimedBy = OWNER,
				Now = claimedAt,
			})
			backend:poke(STORE, env.claimKeyOf(faction, name), claim, { OWNER })
		end

		return env
	end

	local function newWorld()
		local env = newEnv()
		return env, env.server("A"), env.server("B")
	end

	----------------------------------------------------------------------
	t.describe("동시 가입: 인원 상한은 절대 넘지 않는다", function()
		t.test(
			"남은 자리가 2 인데 5 명이 두 서버에서 동시에 가입하면 정확히 2 명만 성공하고 나머지는 Full",
			function()
				local env, a, b = newWorld()
				local members = {}
				for index = 1, cfg.MaxMembers - 3 do
					members[index] = 1000 + index
				end
				local clanId = env.seedClan(1, CIVILIAN, "Red Fox", OWNER, members) -- 클랜장 포함 MaxMembers - 2 명
				env.setLatency({ A = 0.1, B = 0.1 })
				local jobs, users = {}, { 21, 22, 23, 24, 25 }
				for index, userId in users do
					local server = if index % 2 == 1 then a else b
					jobs[index] = server.start("join", env.ctx(userId, CIVILIAN), clanId)
				end
				local results = env.finish(jobs)
				local succeeded, full = 0, 0
				for index, result in results do
					local userId = users[index]
					if result.Ok then
						succeeded += 1
						expect(env.pointer(userId, CIVILIAN)).toBe(clanId)
					else
						full += 1
						expect(result.Code).toBe(Code.Full)
						expect(env.pointer(userId, CIVILIAN)).toBeNil()
					end
				end
				expect({ succeeded, full }).toEqual({ 2, 3 })
				expect(env.memberCount(clanId)).toBe(cfg.MaxMembers)
			end
		)
	end)

	----------------------------------------------------------------------
	t.describe("같은 이름 동시 생성은 한 명만 성공한다", function()
		t.test(
			"두 서버에서 같은(정규화 이름이 같은) 이름을 동시에 만들면 한 명만 Ok, 진 쪽은 NameTaken 이고 아무 것도 남기지 않는다",
			function()
				local env, a, b = newWorld()
				env.setLatency({ A = 0.1, B = 0.1 })
				local results = env.finish({
					a.start("create", env.ctx(OWNER, CIVILIAN), "Red Fox"),
					b.start("create", env.ctx(MEMBER, CIVILIAN), "red-fox"),
				})
				local winners, losers = {}, {}
				for index, result in results do
					table.insert(if result.Ok then winners else losers, { index = index, result = result })
				end
				expect({ #winners, #losers }).toEqual({ 1, 1 })
				expect(losers[1].result.Code).toBe(Code.NameTaken)
				local winner = winners[1].result
				expect(env.claim(CIVILIAN, "Red Fox").Claim.ClanId).toBe(winner.ClanId)
				expect(env.record(winner.ClanId).Clan.Deleted).toBeNil()
				local users = { OWNER, MEMBER }
				expect(env.pointer(users[winners[1].index], CIVILIAN)).toBe(winner.ClanId)
				expect(env.pointer(users[losers[1].index], CIVILIAN)).toBeNil()
				expect(#env.backend:keys(STORE)).toBe(2)
			end
		)
	end)

	----------------------------------------------------------------------
	t.describe("낡은 선점 인계: 삭제된 클랜 · 레코드 없음 + ClaimGrace 경과만", function()
		local function claimAge(env, ageSeconds, holderId)
			env.seedClaim(CIVILIAN, "Red Fox", holderId, START - ageSeconds)
		end
		local GHOST = Name.newClanId(cfg, "ghost000-0000-0000-0000-000000000000")

		t.test(
			"선점한 클랜 레코드가 삭제 표시면 반납되지 않았어도 즉시 인계한다",
			function()
				local env, a = newWorld()
				local holder = env.seedClan(1, CIVILIAN, "Red Fox", OWNER, {})
				env.backend:poke(
					STORE,
					holder,
					Rules.delete(cfg, env.record(holder), { UserId = OWNER, Now = START }),
					{ OWNER }
				)
				local result = a.call("create", env.ctx(MEMBER, CIVILIAN), "Red Fox")
				expect(result.Ok).toBe(true)
				expect(env.claim(CIVILIAN, "Red Fox").Claim.ClanId).toBe(result.ClanId)
			end
		)

		t.test(
			"레코드가 없고 ClaimGrace 이내면 진행 중인 생성이므로 가로채지 않는다(경계: 정확히 ClaimGrace 도 NameTaken)",
			function()
				local env, a = newWorld()
				for _, age in { 1, cfg.ClaimGrace } do
					claimAge(env, age, GHOST)
					local result = a.call("create", env.ctx(MEMBER, CIVILIAN), "Red Fox")
					expect({ age, result.Code }).toEqual({ age, Code.NameTaken })
					expect(env.claim(CIVILIAN, "Red Fox").Claim.ClanId).toBe(GHOST)
				end
			end
		)

		t.test(
			"레코드가 없고 ClaimGrace 를 넘기면 인계한다(서버가 선점 직후 죽은 경우의 치유)",
			function()
				local env, a = newWorld()
				claimAge(env, cfg.ClaimGrace + 1, GHOST)
				local result = a.call("create", env.ctx(MEMBER, CIVILIAN), "Red Fox")
				expect(result.Ok).toBe(true)
				expect(env.claim(CIVILIAN, "Red Fox").Claim.ClanId).toBe(result.ClanId)
			end
		)

		t.test(
			"살아 있는 클랜의 선점은 아무리 오래돼도 인계하지 않고, 읽기 실패(Unknown)도 인계하지 않는다",
			function()
				local env, a = newWorld()
				local live = env.seedClan(1, CIVILIAN, "Red Fox", OWNER, {})
				env.seedClaim(CIVILIAN, "Red Fox", live, START - cfg.ClaimGrace * 100)
				expect(a.call("create", env.ctx(MEMBER, CIVILIAN), "Red Fox").Code).toBe(Code.NameTaken)
				claimAge(env, cfg.ClaimGrace * 100, GHOST)
				local calls = 0
				env.backend:failWhen(function()
					calls += 1
					if calls >= 2 then -- 1 = 선점 시도, 2~ = 선점한 클랜 읽기(모두 실패)
						return "503: holder read failed"
					end
				end)
				expect(a.call("create", env.ctx(MEMBER, CIVILIAN), "Red Fox").Code).toBe(Code.NameTaken)
				expect(env.claim(CIVILIAN, "Red Fox").Claim.ClanId).toBe(GHOST)
			end
		)

		t.test("인계하려는 사이 다른 클랜이 선점하면 가로채지 않는다(TakeoverFrom)", function()
			local env, a = newWorld()
			claimAge(env, cfg.ClaimGrace + 1, GHOST)
			local calls = 0
			local usurper = Name.newClanId(cfg, "usurper0-0000-0000-0000-000000000000")
			env.backend:failWhen(function()
				calls += 1
				if calls == 3 then -- 1 = 선점(NameTaken), 2 = 선점한 클랜 읽기, 3 = 인계 시도 직전
					env.seedClaim(CIVILIAN, "Red Fox", usurper, START)
				end
			end)
			local result = a.call("create", env.ctx(MEMBER, CIVILIAN), "Red Fox")
			expect({ result.Ok, result.Code }).toEqual({ false, Code.NameTaken })
			expect(env.claim(CIVILIAN, "Red Fox").Claim.ClanId).toBe(usurper)
		end)

		t.test(
			"ClaimGrace 보다 오래 걸린 느린 생성은 다른 서버에 인계당하고, 선점 확인이 자신의 레코드를 되돌린다",
			function()
				local env, a, b = newWorld()
				-- A 의 레코드 쓰기가 ClaimGrace 보다 오래 걸린다(선점은 빠르게 끝난다)
				env.backend:setLatency(function(call)
					if call.server == "A" and not isClaimKey(call.key) then
						return cfg.ClaimGrace + 20
					end
					return nil
				end)
				local slow = a.start("create", env.ctx(OWNER, CIVILIAN), "Red Fox")
				env.advance(cfg.ClaimGrace + 1)
				expect(slow.done).toBe(false)
				local fast = b.call("create", env.ctx(MEMBER, CIVILIAN), "Red Fox") -- 레코드가 없고 유예가 지났으니 인계
				expect(fast.Ok).toBe(true)
				local result = env.finish({ slow })[1]
				expect({ result.Ok, result.Code }).toEqual({ false, Code.NameTaken })
				expect(env.claim(CIVILIAN, "Red Fox").Claim.ClanId).toBe(fast.ClanId)
				expect(env.pointer(OWNER, CIVILIAN)).toBeNil()
				expect(env.pointer(MEMBER, CIVILIAN)).toBe(fast.ClanId)
				expect(env.record(fast.ClanId).Clan.Deleted).toBeNil()
				for _, key in env.backend:keys(STORE) do -- 느린 쪽이 만든 레코드는 삭제 표시로 남는다
					if not isClaimKey(key) and key ~= fast.ClanId then
						expect(env.record(key).Clan.Deleted).toBe(true)
					end
				end
			end
		)
	end)

	----------------------------------------------------------------------
	t.describe("해시 충돌: 같은 키의 다른 이름은 NameUnavailable", function()
		t.test(
			"선점 레코드의 NameKey 가 다르면 만들기는 NameUnavailable, 이름으로 가입은 NotFound",
			function()
				local env, a = newWorld()
				local claimKey = env.claimKeyOf(CIVILIAN, "Red Fox")
				local other = env.seedClan(7, CIVILIAN, "Other Name", OWNER, {}) -- 살아 있는 다른 클랜이 같은 키를 선점했다
				local collided = Rules.claimName(cfg, nil, {
					ClanId = other,
					Faction = CIVILIAN,
					NameKey = "completelydifferentname",
					ClaimedBy = OWNER,
					Now = START,
				})
				env.backend:poke(STORE, claimKey, collided, { OWNER })
				local result = a.call("create", env.ctx(MEMBER, CIVILIAN), "Red Fox")
				expect({ result.Ok, result.Code }).toEqual({ false, Code.NameUnavailable })
				expect(env.pointer(MEMBER, CIVILIAN)).toBeNil()
				expect(env.backend:raw(STORE, claimKey)).toEqual(collided)
				expect(a.call("joinByName", env.ctx(MEMBER, CIVILIAN), "Red Fox").Code).toBe(Code.NotFound)
			end
		)
	end)

	----------------------------------------------------------------------
	t.describe("가입 대 삭제 · 클랜장 탈퇴 대 가입 경쟁", function()
		-- A 서버의 클랜장이 삭제, B 서버의 멤버가 가입. 지연으로 어느 쪽이 먼저 닿을지 정한다.
		local function joinVersusDelete(deleteFirst)
			local env, a, b = newWorld()
			local clanId = env.seedClan(1, CIVILIAN, "Red Fox", OWNER, {})
			env.pointers[OWNER .. ":" .. CIVILIAN] = clanId
			env.setLatency({ A = if deleteFirst then 0.1 else 0.5, B = if deleteFirst then 0.5 else 0.1 })
			local results = env.finish({
				a.start("delete", env.ctx(OWNER, CIVILIAN)),
				b.start("join", env.ctx(MEMBER, CIVILIAN), clanId),
			})
			return env, clanId, results[1], results[2]
		end

		t.test("삭제가 먼저: 가입은 NotFound 이고 포인터가 되돌려진다", function()
			local env, clanId, deleted, joined = joinVersusDelete(true)
			expect(deleted.Ok).toBe(true)
			expect({ joined.Ok, joined.Code }).toEqual({ false, Code.NotFound })
			expect(env.pointer(MEMBER, CIVILIAN)).toBeNil()
			expect(env.record(clanId).Clan.Deleted).toBe(true)
		end)

		t.test(
			"가입이 먼저: 삭제가 멤버를 비우고, 남은 포인터는 포인터 검증(Deleted → Clear)이 치유한다",
			function()
				local env, clanId, deleted, joined = joinVersusDelete(false)
				expect({ deleted.Ok, joined.Ok }).toEqual({ true, true })
				local record = env.record(clanId)
				expect(record.Clan.Deleted).toBe(true)
				expect(next(record.Clan.Members)).toBeNil()
				expect(env.pointer(MEMBER, CIVILIAN)).toBe(clanId) -- 아직 낡은 포인터
				local status = env.record(clanId).Clan.Deleted and "Deleted" or "Live"
				expect(Sync.reconcilePointer(MEMBER, CIVILIAN, status, nil)).toBe("Clear")
				expect(env.claim(CIVILIAN, "Red Fox").Released).toBe(true)
			end
		)

		-- 클랜장 혼자인 클랜에서 클랜장이 탈퇴(A)하고 다른 사람이 가입(B)
		local function leaveVersusJoin(leaveFirst)
			local env, a, b = newWorld()
			local clanId = env.seedClan(1, CIVILIAN, "Red Fox", OWNER, {})
			env.pointers[OWNER .. ":" .. CIVILIAN] = clanId
			env.setLatency({ A = if leaveFirst then 0.1 else 0.5, B = if leaveFirst then 0.5 else 0.1 })
			local results = env.finish({
				a.start("leave", env.ctx(OWNER, CIVILIAN)),
				b.start("join", env.ctx(MEMBER, CIVILIAN), clanId),
			})
			return env, clanId, results[1], results[2]
		end

		t.test("탈퇴가 먼저(마지막 멤버): 클랜이 삭제되고 가입은 NotFound", function()
			local env, clanId, left, joined = leaveVersusJoin(true)
			expect({ left.Ok, left.Outcome }).toEqual({ true, Rules.Outcome.Deleted })
			expect({ joined.Ok, joined.Code }).toEqual({ false, Code.NotFound })
			expect(env.record(clanId).Clan.Deleted).toBe(true)
			expect(env.pointer(MEMBER, CIVILIAN)).toBeNil()
		end)

		t.test("가입이 먼저: 클랜장 탈퇴가 새 멤버에게 이양하고 클랜은 살아 있다", function()
			local env, clanId, left, joined = leaveVersusJoin(false)
			expect({ left.Ok, left.Outcome }).toEqual({ true, Rules.Outcome.Transferred })
			expect(joined.Ok).toBe(true)
			local clan = env.record(clanId).Clan
			expect(clan.Deleted).toBeNil()
			expect(clan.OwnerUserId).toBe(MEMBER)
			expect(clan.Members[tostring(OWNER)]).toBeNil()
			expect(env.claim(CIVILIAN, "Red Fox").Released).toBeNil()
		end)
	end)

	----------------------------------------------------------------------
	t.describe("생성·가입 도중 서버 종료 후 치유(D-046)", function()
		-- 단계: 만들기 = 선점 1, 레코드 2, 선점 확인 3, 포인터 4 / 가입 = 포인터 1, 레코드 2
		local function crash(env, server, step, method, ...)
			env.steps = 0
			env.crashAt = step
			local job = server.start(method, ...)
			env.crashAt = nil
			expect(job.done).toBe(false) -- 멈췄다(서버가 죽었다)
		end

		t.test(
			"선점만 남은 채 종료: ClaimGrace 동안은 막히지만 지나면 새 서버가 인계해 만들 수 있다",
			function()
				local env, a, b = newWorld()
				crash(env, a, 2, "create", env.ctx(OWNER, CIVILIAN), "Red Fox")
				local deadClaim = env.claim(CIVILIAN, "Red Fox").Claim.ClanId
				expect(#env.backend:keys(STORE)).toBe(1) -- 선점 하나뿐
				expect(b.call("create", env.ctx(MEMBER, CIVILIAN), "Red Fox").Code).toBe(Code.NameTaken)
				env.advance(cfg.ClaimGrace + 1)
				local result = b.call("create", env.ctx(MEMBER, CIVILIAN), "Red Fox")
				expect(result.Ok).toBe(true)
				expect(env.claim(CIVILIAN, "Red Fox").Claim.ClanId).toBe(result.ClanId)
				expect(result.ClanId ~= deadClaim).toBe(true)
			end
		)

		t.test(
			"선점·레코드만 남은 채 종료(포인터 없음): 이름으로 가입하면 멱등으로 복구되고 포인터가 채워진다",
			function()
				local env, a, b = newWorld()
				crash(env, a, 4, "create", env.ctx(OWNER, CIVILIAN), "Red Fox")
				local clanId = env.claim(CIVILIAN, "Red Fox").Claim.ClanId
				expect(env.pointer(OWNER, CIVILIAN)).toBeNil()
				expect(env.record(clanId).Clan.Members[tostring(OWNER)] ~= nil).toBe(true) -- 포인터 없는 멤버
				local retry = b.call("create", env.ctx(OWNER, CIVILIAN), "Red Fox")
				expect(retry.Code).toBe(Code.NameTaken) -- 살아 있는 클랜의 이름은 가로챌 수 없다
				local healed = b.call("joinByName", env.ctx(OWNER, CIVILIAN), "Red Fox")
				expect({ healed.Ok, healed.Outcome }).toEqual({ true, Rules.Outcome.Already })
				expect(env.pointer(OWNER, CIVILIAN)).toBe(clanId)
				expect(env.memberCount(clanId)).toBe(1)
			end
		)

		t.test(
			"가입 도중 종료(포인터만 남음): 포인터 검증이 Clear 하고, 탈퇴로도 정리된다",
			function()
				local env, a, b = newWorld()
				local clanId = env.seedClan(1, CIVILIAN, "Red Fox", OWNER, {})
				crash(env, a, 2, "join", env.ctx(MEMBER, CIVILIAN), clanId) -- 포인터는 이미 박았다
				env.pointers[MEMBER .. ":" .. CIVILIAN] = clanId
				local status, record = b.call("fetch", clanId, false)
				expect(status).toBe("Live")
				expect(Sync.reconcilePointer(MEMBER, CIVILIAN, status, Rules.summarize(cfg, record))).toBe("Clear")
				local result = b.call("leave", env.ctx(MEMBER, CIVILIAN)) -- 사용자가 탈퇴해도 같은 결과
				expect({ result.Ok, result.Outcome }).toEqual({ true, Rules.Outcome.NotMember })
				expect(env.pointer(MEMBER, CIVILIAN)).toBeNil()
			end
		)
	end)

	----------------------------------------------------------------------
	t.describe("응답 유실(써졌는데 오류)", function()
		t.test(
			"생성: 선점·레코드 쓰기의 응답이 유실돼도 재시도가 멱등이라 클랜 하나만 만들어진다",
			function()
				local env, a = newWorld()
				env.backend:failAfterWriteNext("UpdateAsync", 2, "503: response lost") -- 선점, 레코드
				local result = a.call("create", env.ctx(OWNER, CIVILIAN), "Red Fox")
				expect(result.Ok).toBe(true)
				expect(#env.backend:keys(STORE)).toBe(2)
				expect(#env.backend:writes(STORE, result.ClanId)).toBe(1)
				expect(env.record(result.ClanId).Rev).toBe(1)
				expect(#env.backend:writes(STORE, env.claimKeyOf(CIVILIAN, "Red Fox"))).toBe(1)
				expect(result.Changes[1].Kind).toBe("Created")
				expect(env.pointer(OWNER, CIVILIAN)).toBe(result.ClanId)
			end
		)

		t.test(
			"탈퇴: 응답 유실 뒤 재시도(멤버 아님 = 목표 달성)도 성공이고 변경을 알린다",
			function()
				local env, a = newWorld()
				local clanId = env.seedClan(1, CIVILIAN, "Red Fox", OWNER, { MEMBER })
				env.pointers[MEMBER .. ":" .. CIVILIAN] = clanId
				env.backend:failAfterWriteNext("UpdateAsync", 1, "503: response lost")
				local result = a.call("leave", env.ctx(MEMBER, CIVILIAN))
				expect(result.Ok).toBe(true)
				expect(env.memberCount(clanId)).toBe(1)
				expect(#result.Changes).toBe(1)
				expect(env.pointer(MEMBER, CIVILIAN)).toBeNil()
			end
		)
	end)

	----------------------------------------------------------------------
	t.describe("재시도와 OpDeadline", function()
		local function memberWorld()
			local env, a = newWorld()
			local clanId = env.seedClan(1, CIVILIAN, "Red Fox", OWNER, { MEMBER })
			env.pointers[MEMBER .. ":" .. CIVILIAN] = clanId
			return env, a, clanId
		end

		t.test("일시 오류는 백오프(1초, 2초)로 다시 시도해 성공한다", function()
			local env, a, clanId = memberWorld()
			env.backend:failNext("UpdateAsync", 2, "503: transient")
			expect(a.call("leave", env.ctx(MEMBER, CIVILIAN)).Ok).toBe(true)
			expect(env.sleeps).toEqual({ dataCfg.RetryBaseDelay, dataCfg.RetryBaseDelay * 2 })
			expect(env.record(clanId).Clan.Members[tostring(MEMBER)]).toBeNil()
		end)

		t.test(
			"재시도가 OpMaxRetries 회로 소진되면 StoreError(성공으로 치지 않고 포인터 유지)",
			function()
				local env, a, clanId = memberWorld()
				env.backend:failNext("UpdateAsync", 1 + cfg.OpMaxRetries + 5, "503: transient")
				local result = a.call("leave", env.ctx(MEMBER, CIVILIAN))
				expect({ result.Ok, result.Code }).toEqual({ false, Code.StoreError })
				expect(#env.sleeps).toBe(cfg.OpMaxRetries)
				expect(env.backend:countCalls("UpdateAsync")).toBe(1 + cfg.OpMaxRetries)
				expect(env.pointer(MEMBER, CIVILIAN)).toBe(clanId)
				expect(env.memberCount(clanId)).toBe(2)
			end
		)

		t.test("ApiDisabled·Fatal 은 재시도하지 않고 바로 StoreError", function()
			for _, message in
				{ "403: StudioAccessToApisNotAllowed. Studio access to APIs is not allowed.", "105: too large" }
			do
				local env, a = memberWorld()
				env.backend:failNext("UpdateAsync", 10, message)
				expect(a.call("leave", env.ctx(MEMBER, CIVILIAN)).Code).toBe(Code.StoreError)
				expect({ #env.sleeps, env.backend:countCalls("UpdateAsync") }).toEqual({ 0, 1 })
			end
		end)

		t.test(
			"스로틀 재시도는 OpDeadline 안에서만: 7초·14초 대기 뒤 다음 28초는 넘으므로 포기",
			function()
				local env, a = memberWorld()
				env.backend:throttleNext("UpdateAsync", 10)
				local startedAt = env.clock.osClock
				local result = a.call("leave", env.ctx(MEMBER, CIVILIAN))
				expect({ result.Ok, result.Code }).toEqual({ false, Code.StoreError })
				expect(env.sleeps).toEqual({ dataCfg.ThrottleBaseDelay, dataCfg.ThrottleBaseDelay * 2 })
				expect(env.clock.osClock - startedAt).toBeLessThanOrEqual(cfg.OpDeadline)
			end
		)

		t.test("제한 시간이 지난 뒤의 오류는 기다리지 않고 StoreError", function()
			local env, a = memberWorld()
			env.backend:failWhen(function()
				env.clock.shift(cfg.OpDeadline + 1)
				return "503: slow failure"
			end)
			expect(a.call("leave", env.ctx(MEMBER, CIVILIAN)).Code).toBe(Code.StoreError)
			expect({ #env.sleeps, env.backend:countCalls("UpdateAsync") }).toEqual({ 0, 1 })
		end)

		t.test(
			"생성 도중 시간이 초과되면 이어서 쓰지 않고(레코드 단계 전 검사) StoreError",
			function()
				local env, a = newWorld()
				env.backend:setLatency(cfg.OpDeadline) -- 호출 하나가 제한 시간만큼 걸린다(첫 시도는 허용)
				local result = a.call("create", env.ctx(OWNER, CIVILIAN), "Red Fox")
				expect({ result.Ok, result.Code }).toEqual({ false, Code.StoreError })
				expect(env.pointer(OWNER, CIVILIAN)).toBeNil()
				for _, key in env.backend:keys(STORE) do
					expect(isClaimKey(key)).toBe(true) -- 선점(반납됨)만 있고 레코드는 없다
				end
			end
		)
	end)
end
