--!nonstrict
-- Logic/ClanOps 스펙(서버 한 대): 만들기·가입·탈퇴·삭제·채널·조회의 순서와 보상, 필터 한 번(fail closed). 재시도·OpDeadline 은 clanops_scenarios.spec.
-- 사양: "클랜은 진영별로 분리", "가입과 탈퇴는 자유(승인 없음)", "클랜장은 클랜을 삭제할 수 있다", "무전 하위 채널을 여러 개". 계약: docs/stages/stage-2b.md §3.3, §9.2, D-046·D-047.
-- 저장소는 가짜 DataStore(FakeDataStore), 시계는 가짜 시간선. 두 서버 경쟁·치유 시나리오는 clanops_scenarios.spec.
local FakeDataStore = require("../../support/FakeDataStore")
local ServiceWorld = require("../../support/ServiceWorld")

return function(t)
	local expect = t.expect
	local ClanOps = t.load("shared/Logic/ClanOps")
	local Rules = t.load("shared/Logic/ClanRules")
	local Name = t.load("shared/Logic/ClanName")
	local Adapter = t.load("shared/Logic/DataStoreAdapter")
	local DataSession = t.load("shared/Logic/DataSession")
	local cfg = t.load("shared/Config/Clan")
	local dataCfg = t.load("shared/Config/Data")

	local START = 1700000000
	local STORE = cfg.StoreName
	local Code = Rules.Code
	local CIVILIAN, MILITARY, MONSTER = "Civilian", "Military", "Monster"
	local OWNER, MEMBER, OTHER = 11, 12, 13

	local function isClaimKey(key)
		return string.sub(key, 1, #cfg.NameKeyPrefix) == cfg.NameKeyPrefix
	end

	local function newEnv()
		local clock = ServiceWorld.newClock({ epoch = START })
		local backend = FakeDataStore.newBackend({ now = clock.now, sleep = clock.wait })
		local env = {
			clock = clock,
			backend = backend,
			sleeps = {},
			logs = {},
			events = {},
			filterCalls = {},
			pointers = {},
			unloaded = {},
			guid = 0,
		}

		-- 필터: 기본은 그대로 통과. 시험이 env.filter 를 바꾼다.
		env.filter = function(text)
			return true, text
		end

		function env.advance(seconds)
			for _ = 1, math.floor(seconds / 0.25 + 0.5) do
				clock.shift(0.25)
				clock.wake()
			end
		end

		-- 함수를 새 스레드에서 돌리고 끝날 때까지 시간을 흘려 결과를 돌려준다(재시도 대기가 있어도 된다)
		function env.run(fn)
			local job = { done = false }
			clock.spawn(function()
				job.result = table.pack(fn())
				job.done = true
			end)
			local waited = 0
			while not job.done and waited < 600 and #clock.errors == 0 do
				env.advance(0.25)
				waited += 0.25
			end
			if #clock.errors > 0 then
				error(clock.errors[1], 0)
			end
			if not job.done then
				error("작업이 끝나지 않았다", 0)
			end
			return table.unpack(job.result, 1, job.result.n)
		end

		function env.server(serverName)
			local inner = Adapter.wrap(backend:connect(serverName, STORE))
			local adapter = {
				get = inner.get,
				update = function(key, transform, userIds)
					table.insert(env.events, if isClaimKey(key) then "claim" else "record")
					return inner.update(key, transform, userIds)
				end,
			}
			local deps = {
				Config = cfg,
				Adapter = adapter,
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
					return 0.5 -- 지터 없음
				end,
				NewGuid = function()
					env.guid += 1
					return string.format("%08d-0000-0000-0000-%012d", #serverName, env.guid)
				end,
				Filter = function(text, userId)
					table.insert(env.filterCalls, { text = text, userId = userId })
					return env.filter(text, userId)
				end,
				ClassifyError = DataSession.classifyError,
				RetryDelay = function(kind, attempt, random)
					return DataSession.retryDelay(dataCfg, kind, attempt, random)
				end,
				Log = function(level, message)
					table.insert(env.logs, level .. ": " .. message)
				end,
			}
			local server = { ops = ClanOps.new(deps) }
			function server.call(method, ...)
				local args = table.pack(...)
				return env.run(function()
					return server.ops[method](table.unpack(args, 1, args.n))
				end)
			end
			return server
		end

		-- 플레이어·진영 하나의 작업 문맥. 포인터는 env.pointers 에 있고 SetPointer 는 비교 후 교체다(unloaded 면 실패).
		function env.ctx(userId, faction)
			local slot = userId .. ":" .. faction
			return {
				UserId = userId,
				Faction = faction,
				GetPointer = function()
					return env.pointers[slot]
				end,
				SetPointer = function(expected, new)
					table.insert(env.events, if new ~= nil then "pointer+" else "pointer-")
					if env.unloaded[userId] or env.pointers[slot] ~= expected then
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

		function env.setPointer(userId, faction, clanId)
			env.pointers[userId .. ":" .. faction] = clanId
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

		-- 저장소에 클랜을 직접 심는다(ops 를 거치지 않는다). 멤버는 { userId, ... } 순서대로 JoinedAt 이 늘어난다.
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
			local claim = Rules.claimName(cfg, nil, {
				ClanId = clanId,
				Faction = faction,
				NameKey = Name.key(name),
				ClaimedBy = owner,
				Now = START - 1000,
			})
			backend:poke(STORE, env.claimKeyOf(faction, name), claim, { owner })
			backend:clearHistory()
			return clanId
		end

		function env.clearTrace()
			table.clear(env.events)
			table.clear(env.sleeps)
			table.clear(env.logs)
			table.clear(env.filterCalls)
			backend:clearHistory()
		end

		return env
	end

	local function newWorld()
		local env = newEnv()
		return env, env.server("A")
	end

	local function create(env, server, userId, faction, name)
		return server.call("create", env.ctx(userId, faction), name)
	end

	----------------------------------------------------------------------
	t.describe("만들기: 필터 1회 → 선점 → 레코드 → 선점 확인 → 포인터 (D-046)", function()
		t.test("성공하면 레코드·선점·포인터가 갖춰지고 Changes 에 Created 가 있다", function()
			local env, a = newWorld()
			local result = create(env, a, OWNER, CIVILIAN, "Red Fox")
			expect(result.Ok).toBe(true)
			expect(result.Code).toBe(Code.Ok)
			expect(Name.isClanId(cfg, result.ClanId)).toBe(true)
			local record = env.record(result.ClanId)
			expect(record.Rev).toBe(1)
			expect(record.Clan.Name).toBe("Red Fox")
			expect(record.Clan.Faction).toBe(CIVILIAN)
			expect(record.Clan.OwnerUserId).toBe(OWNER)
			expect(record.Clan.Members[tostring(OWNER)] ~= nil).toBe(true)
			expect(env.claim(CIVILIAN, "red-fox").Claim.ClanId).toBe(result.ClanId)
			expect(env.pointer(OWNER, CIVILIAN)).toBe(result.ClanId)
			expect(result.Record).toEqual(record)
			expect(result.Changes).toEqual({ { ClanId = result.ClanId, Record = record, Kind = "Created" } })
			-- 클랜장 한 명만 UserIds 에 붙는다
			expect(env.backend:keyInfo(STORE, result.ClanId):GetUserIds()).toEqual({ OWNER })
		end)

		t.test("순서: 선점 → 레코드 → 선점 확인(읽기, 쓰기 아님) → 포인터", function()
			local env, a = newWorld()
			local result = create(env, a, OWNER, CIVILIAN, "Red Fox")
			expect(env.events).toEqual({ "claim", "record", "claim", "pointer+" })
			expect(#env.backend:writes(STORE, env.claimKeyOf(CIVILIAN, "Red Fox"))).toBe(1) -- 확인은 쓰지 않는 읽기
			expect(#env.backend:writes(STORE, result.ClanId)).toBe(1)
			expect(env.backend:countCalls("GetAsync")).toBe(0) -- 신선한 읽기는 GetAsync(4초 캐시)가 아니다
		end)

		t.test("진영 슬롯에 클랜이 있으면 만들기는 AlreadyInClan", function()
			local env, a = newWorld()
			env.setPointer(OWNER, CIVILIAN, "Clan_existing")
			local result = create(env, a, OWNER, CIVILIAN, "Red Fox")
			expect({ result.Ok, result.Code }).toEqual({ false, Code.AlreadyInClan })
			expect(#env.backend.calls).toBe(0)
			expect(#env.filterCalls).toBe(0)
			-- 다른 진영 슬롯은 따로 있다
			local other = create(env, a, OWNER, MILITARY, "Red Fox")
			expect(other.Ok).toBe(true)
			expect(env.pointer(OWNER, CIVILIAN)).toBe("Clan_existing")
			expect(env.pointer(OWNER, MILITARY)).toBe(other.ClanId)
		end)

		t.test("이름 검증 실패는 그 코드로 거절하고 필터·저장소를 부르지 않는다", function()
			local env, a = newWorld()
			local cases = {
				{ "A", Code.NameTooShort },
				{ "가나다라마바사아자차카타파", Code.NameTooLong },
				{ "   ", Code.NameEmpty },
				{ "Red.Fox", Code.NameBadChar },
				{ 123, Code.Invalid },
				{ string.rep("a", cfg.MaxInputBytes + 1), Code.Invalid },
			}
			for _, case in cases do
				local result = create(env, a, OWNER, CIVILIAN, case[1])
				expect({ tostring(case[1]), result.Ok, result.Code }).toEqual({ tostring(case[1]), false, case[2] })
			end
			expect(#env.filterCalls).toBe(0)
			expect(#env.backend.calls).toBe(0)
		end)

		t.test("같은 정규화 이름은 같은 진영에서 NameTaken", function()
			local env, a = newWorld()
			local first = create(env, a, OWNER, CIVILIAN, "Red Fox")
			local dup = create(env, a, MEMBER, CIVILIAN, "red-FOX")
			expect({ dup.Ok, dup.Code }).toEqual({ false, Code.NameTaken })
			expect(env.pointer(MEMBER, CIVILIAN)).toBeNil()
			expect(env.claim(CIVILIAN, "Red Fox").Claim.ClanId).toBe(first.ClanId)
			expect(#env.backend:keys(STORE)).toBe(2) -- 레코드 1 + 선점 1(거절된 시도는 아무 것도 남기지 않는다)
			expect(create(env, a, MEMBER, MILITARY, "Red Fox").Ok).toBe(true)
		end)
	end)

	----------------------------------------------------------------------
	t.describe("필터: 작업당 한 번, 결과가 다르거나 실패하면 NameFiltered (fail closed)", function()
		t.test("같은 이름은 한 작업에서 한 번만 필터", function()
			local env, a = newWorld()
			env.backend:failNext("UpdateAsync", 2, "503: transient")
			local result = create(env, a, OWNER, CIVILIAN, "Red Fox")
			expect(result.Ok).toBe(true)
			expect(env.filterCalls).toEqual({ { text = "Red Fox", userId = OWNER } })
		end)

		t.test("필터 결과가 입력과 다르면 NameFiltered", function()
			local env, a = newWorld()
			env.filter = function(text)
				return true, string.rep("#", #text)
			end
			local result = create(env, a, OWNER, CIVILIAN, "  Red   Fox ")
			expect({ result.Ok, result.Code }).toEqual({ false, Code.NameFiltered })
			expect(env.filterCalls[1].text).toBe("Red Fox")
			expect(#env.backend.calls).toBe(0)
			expect(env.pointer(OWNER, CIVILIAN)).toBeNil()
		end)

		t.test("필터 오류·nil·시간 초과는 거절, 재시도 없음", function()
			local modes = {
				failed = function()
					return false, nil
				end,
				nilResult = function()
					return true, nil
				end,
				thrown = function()
					error("filter exploded")
				end,
			}
			for label, filter in modes do
				local env, a = newWorld()
				env.filter = filter
				local result = create(env, a, OWNER, CIVILIAN, "Red Fox")
				expect({ label, result.Code }).toEqual({ label, Code.NameFiltered })
				expect({ label, #env.filterCalls }).toEqual({ label, 1 })
				expect(#env.backend.calls).toBe(0)
			end
		end)
	end)

	----------------------------------------------------------------------
	t.describe("만들기 실패 시 역순 되돌림(저장소 오류·포인터 실패)", function()
		local function isRecordKey(key)
			return not isClaimKey(key)
		end

		t.test("레코드 쓰기 실패는 선점 반납 + StoreError", function()
			local env, a = newWorld()
			env.backend:failWhen(function(call)
				if call.op == "UpdateAsync" and isRecordKey(call.key) then
					return "503: record store down"
				end
			end)
			local result = create(env, a, OWNER, CIVILIAN, "Red Fox")
			expect({ result.Ok, result.Code }).toEqual({ false, Code.StoreError })
			expect(#result.Changes).toBe(0)
			expect(env.pointer(OWNER, CIVILIAN)).toBeNil()
			expect(env.claim(CIVILIAN, "Red Fox").Released).toBe(true) -- 이름이 다시 비었다
			expect(#env.backend:keys(STORE)).toBe(1)
		end)

		t.test("포인터 실패는 레코드 삭제 표시 + 반납 + NotLoaded", function()
			local env, a = newWorld()
			env.unloaded[OWNER] = true
			local result = create(env, a, OWNER, CIVILIAN, "Red Fox")
			expect({ result.Ok, result.Code }).toEqual({ false, Code.NotLoaded })
			local claim = env.claim(CIVILIAN, "Red Fox")
			expect(claim.Released).toBe(true)
			local clanId = claim.Claim.ClanId
			expect(env.record(clanId).Clan.Deleted).toBe(true)
			expect(next(env.record(clanId).Clan.Members)).toBeNil()
			-- 이름은 다시 쓸 수 있다
			env.unloaded[OWNER] = nil
			expect(create(env, a, OWNER, CIVILIAN, "Red Fox").Ok).toBe(true)
		end)

		t.test("선점 확인을 읽지 못하면 레코드를 되돌리고 반납한다(StoreError)", function()
			local env, a = newWorld()
			local calls = 0
			env.backend:failWhen(function()
				calls += 1
				-- 1 = 선점, 2 = 레코드, 3~6 = 선점 확인(첫 시도 + 재시도 3회)
				if calls >= 3 and calls <= 2 + 1 + cfg.OpMaxRetries then
					return "503: confirm read failed"
				end
			end)
			local result = create(env, a, OWNER, CIVILIAN, "Red Fox")
			expect({ result.Ok, result.Code }).toEqual({ false, Code.StoreError })
			local claim = env.claim(CIVILIAN, "Red Fox")
			expect(claim.Released).toBe(true)
			expect(env.record(claim.Claim.ClanId).Clan.Deleted).toBe(true)
			expect(env.pointer(OWNER, CIVILIAN)).toBeNil()
		end)

		t.test("선점 확인에서 남의 선점이 보이면 되돌리고 NameTaken", function()
			local env, a = newWorld()
			local calls = 0
			local intruder = Rules.claimName(cfg, nil, {
				ClanId = "Clan_intruder",
				Faction = CIVILIAN,
				NameKey = Name.key("Red Fox"),
				ClaimedBy = MEMBER,
				Now = START,
			})
			env.backend:failWhen(function()
				calls += 1
				if calls == 3 then -- 선점 확인 직전에 다른 서버가 선점을 가져갔다
					env.backend:poke(STORE, env.claimKeyOf(CIVILIAN, "Red Fox"), intruder, { MEMBER })
				end
			end)
			local result = create(env, a, OWNER, CIVILIAN, "Red Fox")
			expect({ result.Ok, result.Code }).toEqual({ false, Code.NameTaken })
			expect(env.claim(CIVILIAN, "Red Fox").Claim.ClanId).toBe("Clan_intruder")
			expect(env.claim(CIVILIAN, "Red Fox").Released).toBeNil()
			local keys = env.backend:keys(STORE)
			local orphan
			for _, key in keys do
				if not isClaimKey(key) then
					orphan = env.record(key)
				end
			end
			expect(orphan.Clan.Deleted).toBe(true)
			expect(env.pointer(OWNER, CIVILIAN)).toBeNil()
		end)
	end)

	----------------------------------------------------------------------
	t.describe("가입: 포인터 먼저 → 레코드 (승인 없음)", function()
		t.test("사양: 승인 없이 즉시 가입한다(포인터가 레코드보다 먼저)", function()
			local env, a = newWorld()
			local clanId = env.seedClan(1, CIVILIAN, "Red Fox", OWNER, {})
			env.clearTrace()
			local result = a.call("join", env.ctx(MEMBER, CIVILIAN), clanId)
			expect(result.Ok).toBe(true)
			expect(env.events).toEqual({ "pointer+", "record" })
			expect(env.pointer(MEMBER, CIVILIAN)).toBe(clanId)
			local record = env.record(clanId)
			expect(record.Clan.Members[tostring(MEMBER)] ~= nil).toBe(true)
			expect(record.Rev).toBe(2)
			expect(result.Changes).toEqual({ { ClanId = clanId, Record = record, Kind = "Joined" } })
		end)

		t.test("이미 멤버면 멱등 성공(쓰지 않음, Changes 없음) — 포인터는 채워진다", function()
			local env, a = newWorld()
			local clanId = env.seedClan(1, CIVILIAN, "Red Fox", OWNER, { MEMBER })
			local result = a.call("join", env.ctx(MEMBER, CIVILIAN), clanId)
			expect({ result.Ok, result.Outcome }).toEqual({ true, Rules.Outcome.Already })
			expect(#env.backend:writes(STORE, clanId)).toBe(0)
			expect(#result.Changes).toBe(0)
			expect(env.pointer(MEMBER, CIVILIAN)).toBe(clanId)
		end)

		t.test("거부 코드는 그대로, 포인터는 되돌린다", function()
			local env, a = newWorld()
			local civilian = env.seedClan(1, CIVILIAN, "Red Fox", OWNER, {})
			local members = {}
			for index = 1, cfg.MaxMembers - 1 do
				members[index] = 1000 + index
			end
			local full = env.seedClan(2, MILITARY, "Iron Guard", OWNER, members)
			local missing = Name.newClanId(cfg, "missing0-0000-0000-0000-000000000000")
			local cases = {
				{ "없는 클랜", missing, CIVILIAN, Code.NotFound },
				{ "다른 진영의 클랜 ID", civilian, MILITARY, Code.WrongFaction },
				{ "인원 상한", full, MILITARY, Code.Full },
			}
			for _, case in cases do
				local result = a.call("join", env.ctx(MEMBER, case[3]), case[2])
				expect({ case[1], result.Ok, result.Code }).toEqual({ case[1], false, case[4] })
				expect({ case[1], env.pointer(MEMBER, case[3]) }).toEqual({ case[1], nil })
			end
			expect(env.record(civilian).Rev).toBe(1) -- 가입 거부는 레코드를 바꾸지 않는다
		end)

		t.test("AlreadyInClan · Invalid · NotLoaded 는 레코드를 건드리지 않는다", function()
			local env, a = newWorld()
			local clanId = env.seedClan(1, CIVILIAN, "Red Fox", OWNER, {})
			env.setPointer(MEMBER, CIVILIAN, "Clan_other")
			expect(a.call("join", env.ctx(MEMBER, CIVILIAN), clanId).Code).toBe(Code.AlreadyInClan)
			expect(a.call("join", env.ctx(MEMBER + 1, CIVILIAN), "not-a-clan-id").Code).toBe(Code.Invalid)
			env.unloaded[OTHER] = true
			local result = a.call("join", env.ctx(OTHER, CIVILIAN), clanId)
			expect({ result.Ok, result.Code }).toEqual({ false, Code.NotLoaded })
			expect(env.record(clanId).Rev).toBe(1) -- 포인터를 못 박았으면 레코드는 건드리지 않는다
			expect(#env.backend:writes(STORE, clanId)).toBe(0)
		end)

		t.test("응답 유실 뒤 재시도는 멱등 성공", function()
			local env, a = newWorld()
			local clanId = env.seedClan(1, CIVILIAN, "Red Fox", OWNER, {})
			env.backend:failAfterWriteNext("UpdateAsync", 1, "503: response lost")
			local result = a.call("join", env.ctx(MEMBER, CIVILIAN), clanId)
			expect(result.Ok).toBe(true)
			expect(env.pointer(MEMBER, CIVILIAN)).toBe(clanId)
			expect(#env.backend:writes(STORE, clanId)).toBe(1)
			expect(#result.Changes).toBe(1) -- 앞 시도가 쓴 것이므로 캐시에 알려야 한다
			expect(result.Changes[1].Record).toEqual(env.record(clanId))
		end)

		t.test("끝내 실패하면 보상 탈퇴 + 포인터 되돌림 + StoreError", function()
			local env, a = newWorld()
			local clanId = env.seedClan(1, CIVILIAN, "Red Fox", OWNER, {})
			-- 모든 시도가 "써지지만 오류": 재시도가 모두 응답 유실로 보인다. 마지막 보상 탈퇴만 정상 응답.
			env.backend:failAfterWriteNext("UpdateAsync", 1 + cfg.OpMaxRetries, "503: response lost")
			local result = a.call("join", env.ctx(MEMBER, CIVILIAN), clanId)
			expect({ result.Ok, result.Code }).toEqual({ false, Code.StoreError })
			expect(env.record(clanId).Clan.Members[tostring(MEMBER)]).toBeNil() -- 유령 멤버가 남지 않았다
			expect(env.pointer(MEMBER, CIVILIAN)).toBeNil()
			expect(#result.Changes).toBe(1) -- 보상으로 바뀐 레코드
		end)

		t.test("이름으로 가입은 정규화 키로 찾는다", function()
			local env, a = newWorld()
			local clanId = env.seedClan(1, CIVILIAN, "Red Fox", OWNER, {})
			local result = a.call("joinByName", env.ctx(MEMBER, CIVILIAN), "red_fox")
			expect({ result.Ok, result.ClanId }).toEqual({ true, clanId })
			expect(env.pointer(MEMBER, CIVILIAN)).toBe(clanId)
		end)

		t.test("이름으로 가입 실패는 NotFound 또는 이름 규칙 코드", function()
			local env, a = newWorld()
			local clanId = env.seedClan(1, CIVILIAN, "Red Fox", OWNER, {})
			expect(a.call("joinByName", env.ctx(MEMBER, CIVILIAN), "Blue Wolf").Code).toBe(Code.NotFound)
			expect(a.call("joinByName", env.ctx(MEMBER, MILITARY), "Red Fox").Code).toBe(Code.NotFound)
			expect(a.call("joinByName", env.ctx(MEMBER, CIVILIAN), "x").Code).toBe(Code.NameTooShort)
			local claimKey = env.claimKeyOf(CIVILIAN, "Red Fox")
			local released = env.backend:raw(STORE, claimKey)
			released.Released = true
			env.backend:poke(STORE, claimKey, released)
			expect(a.call("joinByName", env.ctx(MEMBER, CIVILIAN), "Red Fox").Code).toBe(Code.NotFound)
			expect(env.pointer(MEMBER, CIVILIAN)).toBeNil()
			expect(env.record(clanId).Rev).toBe(1)
			env.setPointer(OTHER, CIVILIAN, clanId)
			expect(a.call("joinByName", env.ctx(OTHER, CIVILIAN), "Red Fox").Code).toBe(Code.AlreadyInClan)
		end)
	end)

	----------------------------------------------------------------------
	t.describe("탈퇴·삭제: 레코드(권위) → 포인터", function()
		t.test("멤버 탈퇴: 레코드에서 빠지고 포인터가 지워진다(Outcome Left)", function()
			local env, a = newWorld()
			local clanId = env.seedClan(1, CIVILIAN, "Red Fox", OWNER, { MEMBER })
			env.setPointer(MEMBER, CIVILIAN, clanId)
			env.clearTrace()
			local result = a.call("leave", env.ctx(MEMBER, CIVILIAN))
			expect({ result.Ok, result.Outcome, result.ClanId }).toEqual({ true, Rules.Outcome.Left, clanId })
			expect(env.events).toEqual({ "record", "pointer-" }) -- 레코드가 먼저
			expect(env.pointer(MEMBER, CIVILIAN)).toBeNil()
			expect(env.record(clanId).Clan.Members[tostring(MEMBER)]).toBeNil()
			expect(result.Changes[1].Kind).toBe("Left")
		end)

		t.test("클랜장 탈퇴 → 가장 먼저 가입한 멤버에게 이양", function()
			local env, a = newWorld()
			local clanId = env.seedClan(1, CIVILIAN, "Red Fox", OWNER, { 30, 20, 40 })
			env.setPointer(OWNER, CIVILIAN, clanId)
			local result = a.call("leave", env.ctx(OWNER, CIVILIAN))
			expect(result.Outcome).toBe(Rules.Outcome.Transferred)
			expect(env.record(clanId).Clan.OwnerUserId).toBe(30) -- 가입 순서: 30, 20, 40
			expect(env.pointer(OWNER, CIVILIAN)).toBeNil()
		end)

		t.test(
			"클랜장 이양: 새 클랜장이 UserIds 에 붙고 전 클랜장의 기록도 남는다(D-053)",
			function()
				local env, a = newWorld()
				local clanId = env.seedClan(1, CIVILIAN, "Red Fox", OWNER, { 30, 20 })
				env.setPointer(OWNER, CIVILIAN, clanId)
				local result = a.call("leave", env.ctx(OWNER, CIVILIAN))
				expect(result.Outcome).toBe(Rules.Outcome.Transferred)
				expect(env.backend:keyInfo(STORE, clanId):GetUserIds()).toEqual({ OWNER, 30 })
				-- 이양이 아닌 탈퇴(일반 멤버)는 UserIds 를 늘리지 않는다
				env.setPointer(20, CIVILIAN, clanId)
				local second = a.call("leave", env.ctx(20, CIVILIAN))
				expect(second.Ok).toBe(true)
				expect(env.backend:keyInfo(STORE, clanId):GetUserIds()).toEqual({ OWNER, 30 })
			end
		)

		t.test("마지막 멤버 탈퇴 → 삭제 + 이름 반납", function()
			local env, a = newWorld()
			local clanId = env.seedClan(1, CIVILIAN, "Red Fox", OWNER, {})
			env.setPointer(OWNER, CIVILIAN, clanId)
			local result = a.call("leave", env.ctx(OWNER, CIVILIAN))
			expect({ result.Ok, result.Outcome }).toEqual({ true, Rules.Outcome.Deleted })
			expect(env.record(clanId).Clan.Deleted).toBe(true)
			expect(env.claim(CIVILIAN, "Red Fox").Released).toBe(true)
			expect(result.Changes[1].Kind).toBe("Deleted")
			-- 이름을 다시 쓸 수 있다
			expect(create(env, a, MEMBER, CIVILIAN, "Red Fox").Ok).toBe(true)
		end)

		t.test("탈퇴: 포인터 없음 NotInClan, 레코드 없음은 성공", function()
			local env, a = newWorld()
			expect(a.call("leave", env.ctx(MEMBER, CIVILIAN)).Code).toBe(Code.NotInClan)
			env.setPointer(MEMBER, CIVILIAN, Name.newClanId(cfg, "gone0000-0000-0000-0000-000000000000"))
			local result = a.call("leave", env.ctx(MEMBER, CIVILIAN))
			expect({ result.Ok, result.Outcome }).toEqual({ true, Rules.Outcome.NotMember })
			expect(env.pointer(MEMBER, CIVILIAN)).toBeNil()
		end)

		t.test("저장소 오류면 포인터를 그대로 두고 StoreError(다시 시도하면 된다)", function()
			local env, a = newWorld()
			local clanId = env.seedClan(1, CIVILIAN, "Red Fox", OWNER, { MEMBER })
			env.setPointer(MEMBER, CIVILIAN, clanId)
			env.backend:failNext("UpdateAsync", 1 + cfg.OpMaxRetries, "503: down")
			local result = a.call("leave", env.ctx(MEMBER, CIVILIAN))
			expect({ result.Ok, result.Code }).toEqual({ false, Code.StoreError })
			expect(env.pointer(MEMBER, CIVILIAN)).toBe(clanId)
			expect(env.record(clanId).Clan.Members[tostring(MEMBER)] ~= nil).toBe(true)
		end)

		t.test("클랜장은 클랜을 삭제할 수 있다", function()
			local env, a = newWorld()
			local clanId = env.seedClan(1, CIVILIAN, "Red Fox", OWNER, { MEMBER })
			env.setPointer(OWNER, CIVILIAN, clanId)
			local result = a.call("delete", env.ctx(OWNER, CIVILIAN))
			expect({ result.Ok, result.Outcome }).toEqual({ true, Rules.Outcome.Deleted })
			local record = env.record(clanId)
			expect(record.Clan.Deleted).toBe(true)
			expect(record.Clan.DeletedBy).toBe(OWNER)
			expect(next(record.Clan.Members)).toBeNil()
			expect(env.claim(CIVILIAN, "Red Fox").Released).toBe(true)
			expect(env.pointer(OWNER, CIVILIAN)).toBeNil()
			expect(result.Changes[1].Kind).toBe("Deleted")
		end)

		t.test("삭제는 클랜장만(OwnerUserId 대조)", function()
			local env, a = newWorld()
			local clanId = env.seedClan(1, CIVILIAN, "Red Fox", OWNER, { MEMBER })
			env.setPointer(MEMBER, CIVILIAN, clanId)
			local result = a.call("delete", env.ctx(MEMBER, CIVILIAN))
			expect({ result.Ok, result.Code }).toEqual({ false, Code.NotOwner })
			expect(env.pointer(MEMBER, CIVILIAN)).toBe(clanId)
			expect(env.record(clanId).Clan.Deleted).toBeNil()
			expect(env.claim(CIVILIAN, "Red Fox").Released).toBeNil()
		end)

		t.test("삭제: NotInClan, 레코드 없음은 NotFound + 포인터 지움", function()
			local env, a = newWorld()
			expect(a.call("delete", env.ctx(OWNER, CIVILIAN)).Code).toBe(Code.NotInClan)
			env.setPointer(OWNER, CIVILIAN, Name.newClanId(cfg, "gone0000-0000-0000-0000-000000000000"))
			expect(a.call("delete", env.ctx(OWNER, CIVILIAN)).Code).toBe(Code.NotFound)
			expect(env.pointer(OWNER, CIVILIAN)).toBeNil()
		end)

		t.test("삭제 응답 유실 뒤 재시도는 멱등이고 선점도 반납된다", function()
			local env, a = newWorld()
			local clanId = env.seedClan(1, CIVILIAN, "Red Fox", OWNER, { MEMBER })
			env.setPointer(OWNER, CIVILIAN, clanId)
			env.backend:failAfterWriteNext("UpdateAsync", 1, "503: response lost")
			local result = a.call("delete", env.ctx(OWNER, CIVILIAN))
			expect(result.Ok).toBe(true)
			expect(env.record(clanId).Clan.Deleted).toBe(true)
			expect(env.record(clanId).Rev).toBe(3) -- 가입 1 + 삭제 1(한 번만 써졌다)
			expect(env.claim(CIVILIAN, "Red Fox").Released).toBe(true)
			expect(#result.Changes).toBe(1)
		end)
	end)

	----------------------------------------------------------------------
	t.describe("무전 하위 채널(데이터): 레코드 규칙을 그대로 따른다", function()
		local function clanWithOwner(env, a, faction)
			local result = create(env, a, OWNER, faction or CIVILIAN, "Red Fox")
			env.clearTrace()
			return result.ClanId
		end

		t.test("채널 ID 는 증가 카운터(삭제 후 재사용 안 함)", function()
			local env, a = newWorld()
			local clanId = clanWithOwner(env, a)
			local first = a.call("addChannel", env.ctx(OWNER, CIVILIAN), "Alpha")
			local second = a.call("addChannel", env.ctx(OWNER, CIVILIAN), "Bravo")
			expect({ first.Ok, first.ChannelId, second.ChannelId }).toEqual({ true, "Ch1", "Ch2" })
			expect(first.Changes[1].Kind).toBe("Channels")
			expect(env.record(clanId).Clan.Channels.Ch2.Name).toBe("Bravo")
			expect(#env.filterCalls).toBe(2) -- 호출마다 한 번
			-- 삭제 뒤에도 번호를 재사용하지 않는다
			expect(a.call("removeChannel", env.ctx(OWNER, CIVILIAN), "Ch2").Ok).toBe(true)
			expect(a.call("addChannel", env.ctx(OWNER, CIVILIAN), "Charlie").ChannelId).toBe("Ch3")
		end)

		t.test("채널 거부: Unsupported NotOwner ChannelNameTaken ChannelsFull", function()
			local env, a = newWorld()
			local monsterClan = create(env, a, 21, MONSTER, "Big Claw")
			expect(a.call("addChannel", env.ctx(21, MONSTER), "Alpha").Code).toBe(Code.Unsupported)
			local clanId = env.seedClan(5, MILITARY, "Iron Guard", OWNER, { MEMBER })
			env.setPointer(OWNER, MILITARY, clanId)
			env.setPointer(MEMBER, MILITARY, clanId)
			expect(a.call("addChannel", env.ctx(MEMBER, MILITARY), "Alpha").Code).toBe(Code.NotOwner)
			expect(a.call("addChannel", env.ctx(OWNER, MILITARY), "Alpha").Ok).toBe(true)
			local record = env.record(clanId)
			record.Clan.Channels.Ch1.CreatedBy = MEMBER -- 다른 사람이 만든 같은 이름
			env.backend:poke(STORE, clanId, record, { OWNER })
			expect(a.call("addChannel", env.ctx(OWNER, MILITARY), "ALPHA").Code).toBe(Code.ChannelNameTaken)
			for index = 2, cfg.MaxChannels do
				env.clock.shift(cfg.StoreOpRefill) -- 저장소 작업 토큰 충전
				expect(a.call("addChannel", env.ctx(OWNER, MILITARY), "Ch " .. index).Ok).toBe(true)
			end
			env.clock.shift(cfg.StoreOpRefill)
			expect(a.call("addChannel", env.ctx(OWNER, MILITARY), "One More").Code).toBe(Code.ChannelsFull)
			-- 이름 규칙·필터(한 번)·포인터 순: 저장소를 건드리기 전에 거절한다
			env.clearTrace()
			expect(a.call("addChannel", env.ctx(OWNER, MILITARY), "bad.name").Code).toBe(Code.NameBadChar)
			expect(a.call("addChannel", env.ctx(OTHER, MILITARY), "Alpha").Code).toBe(Code.NotInClan)
			env.filter = function()
				return false, nil
			end
			expect(a.call("addChannel", env.ctx(OWNER, MILITARY), "Delta").Code).toBe(Code.NameFiltered)
			expect(#env.filterCalls).toBe(1)
			expect(#env.backend.calls).toBe(0)
			expect(monsterClan.Ok).toBe(true)
		end)

		t.test("같은 작성자의 재시도(응답 유실)는 멱등: 같은 채널 ID 를 돌려준다", function()
			local env, a = newWorld()
			local clanId = clanWithOwner(env, a)
			env.backend:failAfterWriteNext("UpdateAsync", 1, "503: response lost")
			local result = a.call("addChannel", env.ctx(OWNER, CIVILIAN), "Alpha")
			expect({ result.Ok, result.ChannelId }).toEqual({ true, "Ch1" })
			expect(env.record(clanId).Clan.NextChannelSeq).toBe(2)
			expect(#result.Changes).toBe(1)
		end)

		t.test("채널 삭제: 없는 채널은 멱등, Invalid, NotOwner", function()
			local env, a = newWorld()
			local clanId = env.seedClan(5, CIVILIAN, "Red Fox", OWNER, { MEMBER })
			env.setPointer(OWNER, CIVILIAN, clanId)
			env.setPointer(MEMBER, CIVILIAN, clanId)
			a.call("addChannel", env.ctx(OWNER, CIVILIAN), "Alpha")
			env.clearTrace()
			expect(a.call("removeChannel", env.ctx(MEMBER, CIVILIAN), "Ch1").Code).toBe(Code.NotOwner)
			local gone = a.call("removeChannel", env.ctx(OWNER, CIVILIAN), "Ch9")
			expect({ gone.Ok, #gone.Changes, #env.backend:writes(STORE, clanId) }).toEqual({ true, 0, 0 })
			expect(a.call("removeChannel", env.ctx(OWNER, CIVILIAN), "x1").Code).toBe(Code.Invalid)
			expect(a.call("removeChannel", env.ctx(OWNER, CIVILIAN), "Ch1").Ok).toBe(true)
			expect(next(env.record(clanId).Clan.Channels)).toBeNil()
		end)

		t.test("레코드가 멤버십을 부정하면(NotMember·NotFound) 낡은 포인터를 지운다", function()
			local env, a = newWorld()
			local clanId = env.seedClan(5, CIVILIAN, "Red Fox", OWNER, {})
			env.setPointer(MEMBER, CIVILIAN, clanId)
			expect(a.call("addChannel", env.ctx(MEMBER, CIVILIAN), "Alpha").Code).toBe(Code.NotMember)
			expect(env.pointer(MEMBER, CIVILIAN)).toBeNil()
			env.setPointer(OTHER, CIVILIAN, Name.newClanId(cfg, "gone0000-0000-0000-0000-000000000000"))
			expect(a.call("removeChannel", env.ctx(OTHER, CIVILIAN), "Ch1").Code).toBe(Code.NotFound)
			expect(env.pointer(OTHER, CIVILIAN)).toBeNil()
		end)
	end)

	----------------------------------------------------------------------
	t.describe("fetch: (status, record)", function()
		t.test("fetch 는 Live·Deleted·Missing 을 구분", function()
			local env, a = newWorld()
			local live = env.seedClan(1, CIVILIAN, "Red Fox", OWNER, {})
			local deadId = env.seedClan(2, CIVILIAN, "Blue Wolf", OWNER, {})
			env.backend:poke(
				STORE,
				deadId,
				Rules.delete(cfg, env.record(deadId), { UserId = OWNER, Now = START }),
				{ OWNER }
			)
			local missing = Name.newClanId(cfg, "none0000-0000-0000-0000-000000000000")

			local status, record = a.call("fetch", live, false)
			expect(status).toBe("Live")
			expect(record.Clan.Name).toBe("Red Fox")
			expect(env.backend:countCalls("GetAsync")).toBe(1)
			expect(env.backend:countCalls("UpdateAsync")).toBe(0)
			expect((a.call("fetch", deadId, false))).toBe("Deleted")
			expect((a.call("fetch", missing, false))).toBe("Missing")

			env.clearTrace()
			expect((a.call("fetch", live, true))).toBe("Live")
			expect(env.backend:countCalls("UpdateAsync")).toBe(1)
			expect(env.backend:countCalls("SetAsync")).toBe(0)
			expect(#env.backend:writes(STORE, live)).toBe(0)
		end)

		t.test("손상은 Missing, 더 새 Format 은 Error", function()
			local env, a = newWorld()
			local live = env.seedClan(1, CIVILIAN, "Red Fox", OWNER, {})
			local future = env.record(live)
			future.Format = Rules.CURRENT_FORMAT + 1
			env.backend:poke(STORE, live, future)
			expect((a.call("fetch", live, false))).toBe("Error")
			env.advance(cfg.DataStoreReadCacheSeconds + 1) -- GetAsync 의 4초 캐시가 지나야 새 값을 본다
			env.backend:poke(STORE, live, { Format = 1, Rev = 1, Clan = "garbage" })
			expect((a.call("fetch", live, false))).toBe("Missing")
		end)

		t.test("읽기 실패는 Error, 캐시 읽기는 재시도 없음", function()
			local env, a = newWorld()
			local live = env.seedClan(1, CIVILIAN, "Red Fox", OWNER, {})
			env.backend:failNext("GetAsync", 5, "503: down")
			expect((a.call("fetch", live, false))).toBe("Error")
			expect(env.backend:countCalls("GetAsync")).toBe(1)
			expect(#env.sleeps).toBe(0)
			env.backend:clearInjections()
			env.backend:failNext("UpdateAsync", 1, "503: blip")
			expect((a.call("fetch", live, true))).toBe("Live")
			expect(#env.sleeps).toBe(1)
		end)
	end)

	----------------------------------------------------------------------
	t.describe("남용 방지: 메모리 사전 점검과 플레이어별 토큰 버킷", function()
		-- 서비스 캐시처럼 레코드에서 만든 요약을 Peek 으로 준 문맥
		local function peekCtx(env, userId, faction)
			local ctx = env.ctx(userId, faction)
			ctx.Peek = function(clanId)
				local record = env.record(clanId)
				if record == nil then
					return nil
				end
				return Rules.summarize(cfg, record)
			end
			return ctx
		end

		t.test("delete: 요약상 클랜장이 아니면 저장소를 부르지 않고 NotOwner", function()
			local env, a = newWorld()
			local clanId = env.seedClan(1, CIVILIAN, "Red Fox", OWNER, { MEMBER })
			env.setPointer(MEMBER, CIVILIAN, clanId)
			expect(a.call("delete", peekCtx(env, MEMBER, CIVILIAN)).Code).toBe(Code.NotOwner)
			expect(#env.backend.calls).toBe(0)
			expect(env.pointer(MEMBER, CIVILIAN)).toBe(clanId) -- 포인터는 그대로
			-- 요약이 없으면(점검 생략) 레코드 규칙이 같은 코드를 낸다
			expect(a.call("delete", env.ctx(MEMBER, CIVILIAN)).Code).toBe(Code.NotOwner)
			expect(env.backend:countCalls("UpdateAsync")).toBe(1)
		end)

		t.test(
			"addChannel: 괴수 진영·비클랜장·비멤버는 필터(TextService)도 저장소도 부르지 않는다",
			function()
				local env, a = newWorld()
				-- 괴수 진영: 요약 없이도(진영만으로) Unsupported
				local monsterClan = env.seedClan(1, MONSTER, "Big Claw", OWNER, {})
				env.setPointer(OWNER, MONSTER, monsterClan)
				expect(a.call("addChannel", env.ctx(OWNER, MONSTER), "Alpha").Code).toBe(Code.Unsupported)
				expect(a.call("removeChannel", env.ctx(OWNER, MONSTER), "Ch1").Code).toBe(Code.Unsupported)
				-- 군대: 멤버(클랜장 아님)는 NotOwner, 멤버가 아닌 포인터는 NotMember
				local clanId = env.seedClan(2, MILITARY, "Iron Guard", OWNER, { MEMBER })
				env.setPointer(MEMBER, MILITARY, clanId)
				env.setPointer(OTHER, MILITARY, clanId)
				expect(a.call("addChannel", peekCtx(env, MEMBER, MILITARY), "Alpha").Code).toBe(Code.NotOwner)
				expect(a.call("removeChannel", peekCtx(env, MEMBER, MILITARY), "Ch1").Code).toBe(Code.NotOwner)
				expect(a.call("addChannel", peekCtx(env, OTHER, MILITARY), "Alpha").Code).toBe(Code.NotMember)
				expect(#env.filterCalls).toBe(0)
				expect(#env.backend.calls).toBe(0)
				-- 클랜장은 통과해 필터 한 번 + 저장소
				expect(a.call("addChannel", peekCtx(env, OWNER, MILITARY), "Alpha").Ok).toBe(false) -- 포인터가 없다(NotInClan)
				env.setPointer(OWNER, MILITARY, clanId)
				expect(a.call("addChannel", peekCtx(env, OWNER, MILITARY), "Alpha").Ok).toBe(true)
				expect(#env.filterCalls).toBe(1)
			end
		)

		t.test(
			"join: 요약상 진영이 다르면 포인터·저장소를 건드리지 않고 WrongFaction",
			function()
				local env, a = newWorld()
				local clanId = env.seedClan(1, MILITARY, "Iron Guard", OWNER, {})
				env.clearTrace()
				local result = a.call("join", peekCtx(env, MEMBER, CIVILIAN), clanId)
				expect(result.Code).toBe(Code.WrongFaction)
				expect(#env.backend.calls).toBe(0)
				expect(#env.events).toBe(0) -- 포인터 설정·되돌리기 없음
				expect(env.pointer(MEMBER, CIVILIAN)).toBe(nil)
			end
		)

		t.test(
			"토큰 버킷: 서로 다른 작업을 번갈아 보내도 저장소 작업은 StoreOpBurst 번, 충전되면 다시",
			function()
				local env, a = newWorld()
				local clanId = env.seedClan(1, MILITARY, "Iron Guard", OWNER, { MEMBER })
				env.setPointer(MEMBER, MILITARY, clanId)
				local codes = {}
				for index = 1, cfg.StoreOpBurst + 4 do
					local ctx = env.ctx(MEMBER, MILITARY) -- 요약 없음: 사전 점검 없이 저장소까지 간다
					local result
					if index % 3 == 0 then
						result = a.call("delete", ctx)
					elseif index % 3 == 1 then
						result = a.call("removeChannel", ctx, "Ch1")
					else
						result = a.call("addChannel", ctx, "Alpha " .. index)
					end
					table.insert(codes, result.Code)
				end
				expect(env.backend:countCalls("UpdateAsync")).toBe(cfg.StoreOpBurst)
				local addsInBurst = 0
				for index = 1, cfg.StoreOpBurst do
					if index % 3 == 2 then
						addsInBurst += 1
					end
				end
				expect(#env.filterCalls).toBe(addsInBurst) -- Cooldown 이후엔 필터도 부르지 않는다
				for index = cfg.StoreOpBurst + 1, #codes do
					expect(codes[index]).toBe(Code.Cooldown)
				end
				env.clock.shift(cfg.StoreOpRefill)
				expect(a.call("delete", env.ctx(MEMBER, MILITARY)).Code).toBe(Code.NotOwner) -- 다시 저장소까지 간다
				expect(env.backend:countCalls("UpdateAsync")).toBe(cfg.StoreOpBurst + 1)
				-- 플레이어별: 다른 사람은 영향이 없다
				expect(a.call("delete", env.ctx(OWNER, MILITARY)).Code).toBe(Code.NotInClan)
			end
		)

		t.test(
			"토큰 버킷: 사전 점검에서 거절된 요청은 토큰을 쓰지 않고, 없는 이름 가입은 토큰을 쓴다",
			function()
				local env, a = newWorld()
				local monsterClan = env.seedClan(1, MONSTER, "Big Claw", OWNER, {})
				env.setPointer(OWNER, MONSTER, monsterClan)
				for _ = 1, cfg.StoreOpBurst * 3 do
					expect(a.call("addChannel", env.ctx(OWNER, MONSTER), "Alpha").Code).toBe(Code.Unsupported)
				end
				-- 토큰이 그대로라 다음 저장소 작업은 모두 간다
				for index = 1, cfg.StoreOpBurst do
					expect(a.call("joinByName", env.ctx(OTHER, MILITARY), "Nothing " .. index).Code).toBe(Code.NotFound)
				end
				expect(a.call("joinByName", env.ctx(OTHER, MILITARY), "Nothing X").Code).toBe(Code.Cooldown)
				expect(env.backend:countCalls("UpdateAsync")).toBe(cfg.StoreOpBurst)
			end
		)
	end)
end
