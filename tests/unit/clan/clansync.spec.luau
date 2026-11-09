--!nonstrict
-- Logic/ClanSync 스펙: 메시지 인코딩·검증·크기, 캐시(track/untrack/applyRecord/onMessage/due, Rev 비교, Deleted 비복귀), 발행 합치기·분당 제한,
-- 포인터 검증(reconcilePointer), 활성 클랜, 클라이언트 상태 만들기·병합. 사양: "클랜 소속은 서버를 나가도 유지·서버 간 공유"(정확성은 TTL, 메시지는 가속).
-- 계약: docs/stages/stage-2b.md §3.4, §9.2(동기화·포인터 검증), D-042·D-047. 시각은 전부 인자(단조 시계 하나).
return function(t)
	local expect = t.expect
	local Sync = t.load("shared/Logic/ClanSync")
	local Names = t.load("shared/Names")
	local cfg = t.load("shared/Config/Clan")

	local CIVILIAN, MILITARY, MONSTER = Names.Faction.Civilian, Names.Faction.Military, Names.Faction.Monster
	local FACTIONS = { CIVILIAN, MILITARY, MONSTER }
	local U, D = Sync.Kind.Updated, Sync.Kind.Deleted
	local NOW = 1000

	local function clanId(n)
		return cfg.RecordKeyPrefix .. string.format("%036d", n)
	end

	-- ClanRules.Summary 모양을 직접 만든다
	local function summary(id, rev, opts)
		opts = opts or {}
		local members = opts.members or { 1 }
		local set = {}
		for _, userId in members do
			set[tostring(userId)] = true
		end
		return {
			Id = id,
			Faction = opts.faction or CIVILIAN,
			Name = opts.name or "Red Fox",
			OwnerUserId = opts.owner or members[1],
			MemberCount = #members,
			Members = set,
			Channels = opts.channels or {},
			Rev = rev,
		}
	end

	local function tracked(id, now)
		local state = Sync.newState()
		Sync.track(state, id or clanId(1), 1, now or NOW)
		return state, id or clanId(1)
	end

	----------------------------------------------------------------------
	t.describe("메시지: encode / decode / estimateSize", function()
		t.test(
			"encode 한 페이로드는 decode 로 그대로 돌아온다(추가 필드는 버린 복사본)",
			function()
				local payload = Sync.encode(D, clanId(1), 7)
				expect(payload).toEqual({ K = D, C = clanId(1), R = 7 })
				local raw = { K = U, C = clanId(2), R = 0, Extra = "ignored" }
				local decoded = Sync.decode(cfg, raw)
				expect(decoded).toEqual({ K = U, C = clanId(2), R = 0 })
				expect(decoded ~= raw).toBe(true)
				expect(function()
					Sync.encode("X", clanId(1), 1)
				end).toThrow()
			end
		)

		t.test("외부 입력 검증: 형식이 틀린 메시지는 nil(오류를 던지지 않는다)", function()
			local good = clanId(1)
			local cases = {
				{ "테이블 아님", "text" },
				{ "nil", nil },
				{ "K 모름", { K = "X", C = good, R = 1 } },
				{ "K 없음", { C = good, R = 1 } },
				{ "C 숫자", { K = U, C = 5, R = 1 } },
				{ "C 접두어 다름", { K = U, C = "Other_" .. string.rep("a", 10), R = 1 } },
				{ "C 너무 김", { K = U, C = cfg.RecordKeyPrefix .. string.rep("a", cfg.MaxKeyLength), R = 1 } },
				{ "R 음수", { K = U, C = good, R = -1 } },
				{ "R 소수", { K = U, C = good, R = 1.5 } },
				{ "R NaN", { K = U, C = good, R = 0 / 0 } },
				{ "R 무한", { K = U, C = good, R = math.huge } },
				{ "R 문자열", { K = U, C = good, R = "1" } },
				{ "R 없음", { K = U, C = good } },
			}
			for _, case in cases do
				expect({ case[1], Sync.decode(cfg, case[2]) }).toEqual({ case[1], nil })
			end
			-- 경계: 길이 == MaxKeyLength, R == 0 은 통과
			local longest = cfg.RecordKeyPrefix .. string.rep("a", cfg.MaxKeyLength - #cfg.RecordKeyPrefix)
			expect(Sync.decode(cfg, { K = U, C = longest, R = 0 }) ~= nil).toBe(true)
		end)

		t.test(
			"estimateSize: 최악(최대 길이 ID·거대한 Rev)이 1kB 이내이고 실제 JSON 길이보다 작지 않다",
			function()
				local longest = cfg.RecordKeyPrefix .. string.rep("a", cfg.MaxKeyLength - #cfg.RecordKeyPrefix)
				local worst = Sync.encode(D, longest, 2 ^ 53)
				expect(Sync.estimateSize(worst)).toBeLessThanOrEqual(cfg.MaxMessageBytes)
				for _, payload in { Sync.encode(U, clanId(1), 0), Sync.encode(D, longest, 123456789), worst } do
					local json = string.format('{"K":"%s","C":"%s","R":%d}', payload.K, payload.C, payload.R)
					expect(Sync.estimateSize(payload)).toBeGreaterThanOrEqual(#json)
				end
				-- 이스케이프가 필요한 글자는 더 크게 센다
				local plain = Sync.estimateSize({ K = U, C = "aaaa", R = 1 })
				expect(Sync.estimateSize({ K = U, C = 'a"\\a', R = 1 })).toBeGreaterThan(plain) -- 같은 4바이트라도 따옴표·역슬래시는 2배
				expect(Sync.estimateSize({ K = U, C = "a\nbc", R = 1 })).toBeGreaterThan(plain) -- 제어 문자는 \u00XX
			end
		)
	end)

	----------------------------------------------------------------------
	t.describe("캐시 관심(track / untrack / untrackUser)", function()
		t.test(
			"처음 track 하면 Unknown 항목이 만들어지고 바로 읽을 수 있다(RefreshDue = now)",
			function()
				local state = Sync.newState()
				expect(Sync.track(state, clanId(1), 1, NOW)).toBe(true)
				local entry = Sync.get(state, clanId(1))
				expect({ entry.Status, entry.Rev, entry.RefreshDue, entry.InFlight }).toEqual({
					"Unknown",
					-1,
					NOW,
					false,
				})
				expect(Sync.track(state, clanId(1), 2, NOW + 5)).toBe(false) -- 관심만 추가
				expect(entry.Interest).toEqual({ [1] = true, [2] = true })
				expect(entry.RefreshDue).toBe(NOW)
				expect(Sync.get(state, clanId(9))).toBeNil()
			end
		)

		t.test(
			"소속 접속자가 0 이 되면 캐시를 버린다(untrack·untrackUser), 예약된 발행은 남긴다",
			function()
				local state = Sync.newState()
				Sync.track(state, clanId(1), 1, NOW)
				Sync.track(state, clanId(1), 2, NOW)
				Sync.track(state, clanId(2), 1, NOW)
				Sync.queuePublish(cfg, state, clanId(2), U, 3, NOW)
				expect(Sync.untrack(state, clanId(1), 1)).toBe(false) -- 아직 2 번이 있다
				expect(Sync.get(state, clanId(1))).never.toBeNil()
				expect(Sync.untrack(state, clanId(1), 2)).toBe(true)
				expect(Sync.get(state, clanId(1))).toBeNil()
				expect(Sync.untrack(state, clanId(1), 2)).toBe(false) -- 없는 항목
				expect(Sync.untrackUser(state, 1)).toEqual({ clanId(2) })
				expect(Sync.get(state, clanId(2))).toBeNil()
				expect(state.PendingPublish[clanId(2)]).never.toBeNil() -- 방금 한 변경의 알림은 나가야 한다
			end
		)

		t.test(
			"untrackUser 는 다른 사람이 관심 있는 클랜은 남기고 버린 ID 를 정렬해서 돌려준다",
			function()
				local state = Sync.newState()
				for _, n in { 3, 1, 2 } do
					Sync.track(state, clanId(n), 1, NOW)
				end
				Sync.track(state, clanId(2), 9, NOW)
				expect(Sync.untrackUser(state, 1)).toEqual({ clanId(1), clanId(3) })
				expect(Sync.get(state, clanId(2))).never.toBeNil()
				expect(Sync.untrackUser(state, 1)).toEqual({})
			end
		)

		t.test(
			"관심이 없어진 클랜에 늦게 온 읽기 결과는 무시한다(항목을 되살리지 않는다)",
			function()
				local state, id = tracked()
				Sync.untrack(state, id, 1)
				local change = Sync.applyRecord(cfg, state, id, "Live", summary(id, 1), NOW)
				expect({ change.Applied, change.InfoChanged }).toEqual({ false, false })
				expect(Sync.get(state, id)).toBeNil()
			end
		)
	end)

	----------------------------------------------------------------------
	t.describe("due: TTL 재조회", function()
		t.test(
			"TTL 재조회: RefreshInterval 이 지나야 다시 읽고, 읽는 동안(InFlight)에는 다시 뽑지 않는다",
			function()
				local state, id = tracked()
				expect(Sync.due(cfg, state, NOW)).toEqual({ id })
				expect(Sync.due(cfg, state, NOW)).toEqual({}) -- 읽는 중
				Sync.applyRecord(cfg, state, id, "Live", summary(id, 1), NOW)
				expect(Sync.get(state, id).RefreshDue).toBe(NOW + cfg.RefreshInterval)
				expect(Sync.due(cfg, state, NOW + cfg.RefreshInterval - 0.01)).toEqual({})
				expect(Sync.due(cfg, state, NOW + cfg.RefreshInterval)).toEqual({ id })
			end
		)

		t.test("한 번에 MaxRefreshPerTick 개까지, RefreshDue 가 이른 순(같으면 ClanId 순)", function()
			local state = Sync.newState()
			local total = cfg.MaxRefreshPerTick + 3
			for n = total, 1, -1 do
				Sync.track(state, clanId(n), 1, NOW)
			end
			Sync.get(state, clanId(total)).RefreshDue = NOW - 10 -- 가장 오래 기다린 항목이 먼저
			local first = Sync.due(cfg, state, NOW)
			expect(#first).toBe(cfg.MaxRefreshPerTick)
			expect(first[1]).toBe(clanId(total))
			for index = 2, #first do
				expect(first[index]).toBe(clanId(index - 1))
			end
			expect(#Sync.due(cfg, state, NOW)).toBe(3) -- 나머지
			expect(#Sync.due(cfg, state, NOW)).toBe(0)
		end)

		t.test(
			"읽기 스레드가 사라진 항목은 InFlight 가 RefreshInterval 보다 오래되면(경계 초과) 다시 대상이 된다",
			function()
				local state, id = tracked()
				expect(#Sync.due(cfg, state, NOW)).toBe(1)
				expect(#Sync.due(cfg, state, NOW + cfg.RefreshInterval)).toBe(0) -- 정확히 RefreshInterval 은 아직
				expect(Sync.due(cfg, state, NOW + cfg.RefreshInterval + 0.01)).toEqual({ id })
			end
		)
	end)

	----------------------------------------------------------------------
	t.describe("applyRecord: Rev 비교·삭제 비복귀·변경 감지", function()
		t.test(
			"첫 채택은 InfoChanged·StatusChanged, 같은 값을 다시 읽으면 바뀐 것이 없다",
			function()
				local state, id = tracked()
				Sync.due(cfg, state, NOW)
				local first = Sync.applyRecord(cfg, state, id, "Live", summary(id, 3), NOW + 1)
				expect(first).toEqual({
					Applied = true,
					Stale = false,
					InfoChanged = true,
					ChannelsChanged = false,
					StatusChanged = true,
					Status = "Live",
				})
				local entry = Sync.get(state, id)
				expect({ entry.Rev, entry.Status, entry.FetchedAt, entry.InFlight }).toEqual({
					3,
					"Live",
					NOW + 1,
					false,
				})
				local again = Sync.applyRecord(cfg, state, id, "Live", summary(id, 3), NOW + 2)
				expect({ again.Applied, again.InfoChanged, again.ChannelsChanged, again.StatusChanged }).toEqual({
					true,
					false,
					false,
					false,
				})
			end
		)

		t.test("이름·클랜장·멤버가 바뀌면 InfoChanged, 채널만 바뀌면 ChannelsChanged 만", function()
			local state, id = tracked()
			Sync.applyRecord(cfg, state, id, "Live", summary(id, 1), NOW)
			local cases = {
				{ "이름", summary(id, 2, { name = "Blue Wolf" }), true, false },
				{ "멤버", summary(id, 3, { name = "Blue Wolf", members = { 1, 2 } }), true, false },
				{ "클랜장", summary(id, 4, { name = "Blue Wolf", members = { 1, 2 }, owner = 2 }), true, false },
				{
					"채널",
					summary(id, 5, {
						name = "Blue Wolf",
						members = { 1, 2 },
						owner = 2,
						channels = { { Id = "Ch1", Name = "Alpha", CreatedBy = 2 } },
					}),
					false,
					true,
				},
			}
			for _, case in cases do
				local change = Sync.applyRecord(cfg, state, id, "Live", case[2], NOW)
				expect({ case[1], change.InfoChanged, change.ChannelsChanged }).toEqual({ case[1], case[3], case[4] })
			end
		end)

		t.test("낡은 Rev(GetAsync 캐시)는 채택하지 않고 MessageRetryDelay 뒤 다시 읽는다", function()
			local state, id = tracked()
			Sync.applyRecord(cfg, state, id, "Live", summary(id, 5, { name = "New Name" }), NOW)
			local change = Sync.applyRecord(cfg, state, id, "Live", summary(id, 4, { name = "Old Name" }), NOW + 10)
			expect({ change.Applied, change.Stale, change.InfoChanged, change.Status }).toEqual({
				false,
				true,
				false,
				"Live",
			})
			local entry = Sync.get(state, id)
			expect({ entry.Rev, entry.Summary.Name }).toEqual({ 5, "New Name" })
			expect(entry.RefreshDue).toBe(NOW + 10 + cfg.MessageRetryDelay)
			expect(entry.InFlight).toBe(false)
		end)

		t.test(
			"같은 Rev 는 채택한다(경계), 메시지가 알린 Rev(Want)보다 낮게 읽으면 MessageRetryDelay 뒤 재시도",
			function()
				local state, id = tracked()
				Sync.applyRecord(cfg, state, id, "Live", summary(id, 5), NOW)
				expect(Sync.applyRecord(cfg, state, id, "Live", summary(id, 5), NOW).Applied).toBe(true)
				Sync.onMessage(cfg, state, Sync.encode(U, id, 7), NOW)
				Sync.applyRecord(cfg, state, id, "Live", summary(id, 6), NOW + 2)
				expect(Sync.get(state, id).RefreshDue).toBe(NOW + 2 + cfg.MessageRetryDelay) -- 7 을 기대했는데 6
				Sync.applyRecord(cfg, state, id, "Live", summary(id, 7), NOW + 8)
				expect(Sync.get(state, id).RefreshDue).toBe(NOW + 8 + cfg.RefreshInterval)
			end
		)

		t.test(
			"Deleted 는 되돌아가지 않는다: 이후 Live·Missing 응답은 버리고 메시지도 무시",
			function()
				local state, id = tracked()
				Sync.applyRecord(cfg, state, id, "Live", summary(id, 5), NOW)
				local deleted = Sync.applyRecord(cfg, state, id, "Deleted", nil, NOW + 1)
				expect({ deleted.Applied, deleted.InfoChanged, deleted.StatusChanged, deleted.Status }).toEqual({
					true,
					true,
					true,
					"Deleted",
				})
				local entry = Sync.get(state, id)
				expect({ entry.Status, entry.Summary, entry.Rev }).toEqual({ "Deleted", nil, 5 })
				for _, stale in { { "Live", summary(id, 99) }, { "Missing", nil } } do
					local change = Sync.applyRecord(cfg, state, id, stale[1], stale[2], NOW + 2)
					expect({ stale[1], change.Applied, change.Stale, change.Status }).toEqual({
						stale[1],
						false,
						true,
						"Deleted",
					})
				end
				expect(entry.Status).toBe("Deleted")
				expect(Sync.onMessage(cfg, state, Sync.encode(U, id, 100), NOW + 3)).toBe(false)
				local again = Sync.applyRecord(cfg, state, id, "Deleted", nil, NOW + 4)
				expect({ again.Applied, again.StatusChanged }).toEqual({ true, false })
			end
		)

		t.test("Deleted 로 바뀌면 채널이 사라진 것도 알린다", function()
			local state, id = tracked()
			local channels = { { Id = "Ch1", Name = "Alpha", CreatedBy = 1 } }
			Sync.applyRecord(cfg, state, id, "Live", summary(id, 5, { channels = channels }), NOW)
			expect(Sync.applyRecord(cfg, state, id, "Deleted", nil, NOW + 1).ChannelsChanged).toBe(true)
		end)

		t.test(
			"Missing 은 Live 로 바뀔 수 있다(생성 중인 클랜): 낮은 Rev 라도 채택, Want > Rev 면 한 번만 더 읽는다",
			function()
				local state, id = tracked()
				Sync.onMessage(cfg, state, Sync.encode(U, id, 1), NOW)
				local missing = Sync.applyRecord(cfg, state, id, "Missing", nil, NOW)
				expect({ missing.Applied, missing.Status }).toEqual({ true, "Missing" })
				expect(Sync.get(state, id).RefreshDue).toBe(NOW + cfg.MessageRetryDelay)
				Sync.applyRecord(cfg, state, id, "Missing", nil, NOW + 6)
				expect(Sync.get(state, id).RefreshDue).toBe(NOW + 6 + cfg.RefreshInterval) -- 무한 재시도 없음
				local live = Sync.applyRecord(cfg, state, id, "Live", summary(id, 1), NOW + 12)
				expect({ live.Applied, live.Status, live.StatusChanged }).toEqual({ true, "Live", true })
			end
		)

		t.test("읽기 실패(Error)는 캐시를 그대로 두고 MessageRetryDelay 뒤 다시 읽는다", function()
			local state, id = tracked()
			Sync.applyRecord(cfg, state, id, "Live", summary(id, 5), NOW)
			Sync.due(cfg, state, NOW + cfg.RefreshInterval)
			local change = Sync.applyRecord(cfg, state, id, "Error", nil, NOW + 40)
			expect({ change.Applied, change.Stale, change.InfoChanged, change.Status }).toEqual({
				false,
				false,
				false,
				"Error",
			})
			local entry = Sync.get(state, id)
			expect({ entry.Status, entry.Rev, entry.InFlight }).toEqual({ "Live", 5, false })
			expect(entry.RefreshDue).toBe(NOW + 40 + cfg.MessageRetryDelay)
		end)
	end)

	----------------------------------------------------------------------
	t.describe("onMessage: 가속은 합쳐서, 정확성은 TTL 이", function()
		t.test(
			"항목이 없거나(소속 접속자 없음) 이미 아는 Rev 이하의 메시지는 무시한다",
			function()
				local state, id = tracked()
				expect(Sync.onMessage(cfg, state, Sync.encode(U, clanId(9), 1), NOW)).toBe(false)
				Sync.applyRecord(cfg, state, id, "Live", summary(id, 5), NOW)
				expect(Sync.onMessage(cfg, state, Sync.encode(U, id, 5), NOW)).toBe(false) -- 경계: 같은 Rev
				expect(Sync.onMessage(cfg, state, Sync.encode(U, id, 4), NOW)).toBe(false)
				expect(Sync.onMessage(cfg, state, Sync.encode(U, id, 6), NOW)).toBe(true)
				expect(Sync.get(state, id).Want).toBe(6)
			end
		)

		t.test(
			"메시지는 합쳐서 한 번만 재조회한다: 첫 메시지 + MessageRefreshDelay 에 한 번, 연속 메시지가 점검을 미루지 않는다",
			function()
				local state, id = tracked()
				Sync.applyRecord(cfg, state, id, "Live", summary(id, 1), NOW)
				Sync.onMessage(cfg, state, Sync.encode(U, id, 2), NOW + 5)
				Sync.onMessage(cfg, state, Sync.encode(U, id, 4), NOW + 5.5)
				Sync.onMessage(cfg, state, Sync.encode(U, id, 3), NOW + 6) -- 순서가 뒤바뀐 메시지
				local entry = Sync.get(state, id)
				expect(entry.Want).toBe(4)
				expect(entry.RefreshDue).toBe(NOW + 5 + cfg.MessageRefreshDelay) -- 더 이른 점검이 그대로
				expect(Sync.due(cfg, state, NOW + 5 + cfg.MessageRefreshDelay - 0.01)).toEqual({})
				expect(Sync.due(cfg, state, NOW + 5 + cfg.MessageRefreshDelay)).toEqual({ id })
				Sync.applyRecord(cfg, state, id, "Live", summary(id, 4), NOW + 7)
				expect(Sync.due(cfg, state, NOW + 8)).toEqual({}) -- 한 번의 읽기로 끝
			end
		)

		t.test("TTL 이 더 이르면 메시지가 늦추지 않는다(RefreshDue = min)", function()
			local state, id = tracked()
			Sync.applyRecord(cfg, state, id, "Live", summary(id, 1), NOW)
			Sync.get(state, id).RefreshDue = NOW + 0.5
			Sync.onMessage(cfg, state, Sync.encode(U, id, 2), NOW)
			expect(Sync.get(state, id).RefreshDue).toBe(NOW + 0.5)
		end)

		t.test(
			"메시지 유실·중복·순서 뒤바뀜이 있어도 TTL 안에 최신 Rev 로 수렴한다",
			function()
				local state, id = tracked()
				local serverRev, now = 1, NOW
				local function read()
					local started = Sync.due(cfg, state, now)
					if #started > 0 then
						Sync.applyRecord(cfg, state, id, "Live", summary(id, serverRev), now)
					end
				end
				read()
				serverRev = 4 -- 메시지는 모두 유실
				local changedAt = now
				while
					Sync.get(state, id).Rev < serverRev
					and now - changedAt <= cfg.RefreshInterval + cfg.TickInterval
				do
					now += cfg.TickInterval
					read()
				end
				expect(Sync.get(state, id).Rev).toBe(4)
				-- 중복·역순 메시지: 가속되지만 같은 결과
				serverRev = 6
				for _, rev in { 6, 5, 6, 5 } do
					Sync.onMessage(cfg, state, Sync.encode(U, id, rev), now)
				end
				for _ = 1, 3 do
					now += cfg.TickInterval
					read()
				end
				expect(Sync.get(state, id).Rev).toBe(6)
			end
		)
	end)

	----------------------------------------------------------------------
	t.describe("발행: 같은 클랜 합치기 · 분당 제한", function()
		t.test(
			"같은 클랜의 예약은 하나로 합쳐진다(Rev 최대, 한 번이라도 Deleted 면 Deleted)",
			function()
				local state = Sync.newState()
				Sync.queuePublish(cfg, state, clanId(1), U, 3, NOW)
				Sync.queuePublish(cfg, state, clanId(1), D, 2, NOW + 0.1)
				Sync.queuePublish(cfg, state, clanId(1), U, 5, NOW + 0.2)
				expect(Sync.takePublishes(cfg, state, NOW + 0.2)).toEqual({ { K = D, C = clanId(1), R = 5 } })
				expect(Sync.takePublishes(cfg, state, NOW + 0.3)).toEqual({}) -- 꺼낸 예약은 사라진다
				expect(function()
					Sync.queuePublish(cfg, state, clanId(1), "X", 1, NOW)
				end).toThrow()
			end
		)

		t.test(
			"같은 클랜은 PublishMinInterval 이내에 다시 보내지 않는다(그동안의 변경은 하나로)",
			function()
				local state = Sync.newState()
				Sync.queuePublish(cfg, state, clanId(1), U, 1, NOW)
				expect(#Sync.takePublishes(cfg, state, NOW)).toBe(1)
				Sync.queuePublish(cfg, state, clanId(1), U, 2, NOW + 0.1)
				Sync.queuePublish(cfg, state, clanId(1), U, 3, NOW + 0.2)
				expect(Sync.takePublishes(cfg, state, NOW + cfg.PublishMinInterval - 0.01)).toEqual({})
				expect(Sync.takePublishes(cfg, state, NOW + cfg.PublishMinInterval)).toEqual({
					{ K = U, C = clanId(1), R = 3 },
				})
			end
		)

		t.test("Due 순(같으면 ClanId 순)으로 꺼내고 아직 Due 가 아닌 예약은 남긴다", function()
			local state = Sync.newState()
			Sync.queuePublish(cfg, state, clanId(2), U, 1, NOW)
			Sync.queuePublish(cfg, state, clanId(1), U, 1, NOW)
			state.LastPublishAt[clanId(3)] = NOW
			Sync.queuePublish(cfg, state, clanId(3), U, 1, NOW)
			local sent = Sync.takePublishes(cfg, state, NOW)
			expect({ #sent, sent[1].C, sent[2].C }).toEqual({ 2, clanId(1), clanId(2) })
			expect(state.PendingPublish[clanId(3)]).never.toBeNil()
		end)

		t.test(
			"분당 PublishMaxPerMinute 개까지만 보내고 나머지는 예약에 남아 60초 뒤 나간다(경계 59.99 / 60)",
			function()
				local state = Sync.newState()
				local extra = 5
				for n = 1, cfg.PublishMaxPerMinute + extra do
					Sync.queuePublish(cfg, state, clanId(n), U, 1, NOW)
				end
				expect(#Sync.takePublishes(cfg, state, NOW)).toBe(cfg.PublishMaxPerMinute)
				Sync.queuePublish(cfg, state, clanId(cfg.PublishMaxPerMinute + 1), U, 2, NOW + 1) -- 남은 예약과 합쳐진다
				expect(#Sync.takePublishes(cfg, state, NOW + 59.99)).toBe(0)
				local rest = Sync.takePublishes(cfg, state, NOW + 60)
				expect(#rest).toBe(extra)
				expect(rest[1].R).toBe(2)
				expect(#state.SentTimes).toBe(extra)
			end
		)

		t.test("오래된 기록은 정리된다(LastPublishAt·SentTimes 가 계속 자라지 않는다)", function()
			local state = Sync.newState()
			for n = 1, 10 do
				Sync.queuePublish(cfg, state, clanId(n), U, 1, NOW)
			end
			Sync.takePublishes(cfg, state, NOW)
			Sync.takePublishes(cfg, state, NOW + 100)
			expect(next(state.LastPublishAt)).toBeNil()
			expect(#state.SentTimes).toBe(0)
		end)
	end)

	----------------------------------------------------------------------
	t.describe("포인터 검증 reconcilePointer / 활성 클랜 activeClanId (D-042)", function()
		t.test("Live: 같은 진영이고 멤버 목록에 있어야 Keep, 아니면 Clear", function()
			local id = clanId(1)
			local live = summary(id, 1, { members = { 1, 7 } })
			expect(Sync.reconcilePointer(7, CIVILIAN, "Live", live)).toBe("Keep")
			expect(Sync.reconcilePointer(8, CIVILIAN, "Live", live)).toBe("Clear") -- 내가 멤버 목록에 없다
			expect(Sync.reconcilePointer(7, MILITARY, "Live", live)).toBe("Clear") -- 진영 불일치
		end)

		t.test(
			"삭제됨·없음은 Clear, 읽기 실패·모름은 Unknown(지우지도 확정하지도 않는다)",
			function()
				local live = summary(clanId(1), 1, { members = { 7 } })
				local cases = {
					{ "Deleted", nil, "Clear" },
					{ "Missing", nil, "Clear" },
					{ "Error", nil, "Unknown" },
					{ "Unknown", nil, "Unknown" },
					{ "Error", live, "Unknown" }, -- 오류면 요약이 있어도 확정하지 않는다
					{ "Live", nil, "Unknown" },
					{ "Weird", live, "Unknown" },
				}
				for _, case in cases do
					expect({ case[1], Sync.reconcilePointer(7, CIVILIAN, case[1], case[2]) }).toEqual({
						case[1],
						case[3],
					})
				end
			end
		)

		t.test(
			"활성 클랜 = 현재 진영 슬롯의 검증된 클랜(미검증·진영 없음·슬롯 없음은 nil)",
			function()
				local slots = {
					[CIVILIAN] = { ClanId = clanId(1), Verified = true },
					[MILITARY] = { ClanId = clanId(2), Verified = false },
				}
				expect(Sync.activeClanId(slots, CIVILIAN)).toBe(clanId(1))
				expect(Sync.activeClanId(slots, MILITARY)).toBeNil() -- 미검증은 활성이 아니다
				expect(Sync.activeClanId(slots, MONSTER)).toBeNil()
				expect(Sync.activeClanId(slots, nil)).toBeNil()
				expect(Sync.activeClanId({}, CIVILIAN)).toBeNil()
			end
		)
	end)

	----------------------------------------------------------------------
	t.describe("buildClientState / mergeClientState", function()
		local ME = 7

		-- 캐시에 클랜을 채운다
		local function fill(state, id, sum)
			Sync.track(state, id, 99, NOW)
			Sync.applyRecord(cfg, state, id, "Live", sum, NOW)
		end

		local function build(state, slots, online, seq)
			return Sync.buildClientState(cfg, {
				Seq = seq or 1,
				UserId = ME,
				Factions = FACTIONS,
				Slots = slots,
				State = state,
				OnlineCounts = online or {},
			})
		end

		t.test(
			"검증된 슬롯은 이름·인원·클랜장 여부·채널 지원·관리 권한·채널 목록(생성 순)을 담는다",
			function()
				local state = Sync.newState()
				local channels =
					{ { Id = "Ch1", Name = "Alpha", CreatedBy = ME }, { Id = "Ch2", Name = "Bravo", CreatedBy = ME } }
				fill(state, clanId(1), summary(clanId(1), 4, { members = { ME, 8 }, owner = ME, channels = channels }))
				fill(
					state,
					clanId(2),
					summary(clanId(2), 1, { faction = MILITARY, members = { 8, ME }, owner = 8, name = "Iron Guard" })
				)
				fill(
					state,
					clanId(3),
					summary(clanId(3), 1, { faction = MONSTER, members = { ME }, owner = ME, name = "Big Claw" })
				)
				local slots = {
					[CIVILIAN] = { ClanId = clanId(1), Verified = true },
					[MILITARY] = { ClanId = clanId(2), Verified = true },
					[MONSTER] = { ClanId = clanId(3), Verified = true },
				}
				local view = build(state, slots, {}, 5)
				expect(view.Seq).toBe(5)
				expect(view.Slots[CIVILIAN]).toEqual({
					ClanId = clanId(1),
					Verified = true,
					Name = "Red Fox",
					MemberCount = 2,
					IsOwner = true,
					ChannelsSupported = true,
					CanManageChannels = true,
					Channels = { { Id = "Ch1", Name = "Alpha" }, { Id = "Ch2", Name = "Bravo" } },
				})
				local military = view.Slots[MILITARY]
				expect({ military.IsOwner, military.ChannelsSupported, military.CanManageChannels }).toEqual({
					false,
					true,
					false,
				})
				local monster = view.Slots[MONSTER]
				expect({ monster.IsOwner, monster.ChannelsSupported, monster.CanManageChannels }).toEqual({
					true,
					false,
					false,
				})
			end
		)

		t.test(
			"미검증 슬롯·캐시에 Live 요약이 없는 슬롯은 Verified = false 로만 내보낸다(다른 필드 없음)",
			function()
				local state = Sync.newState()
				fill(state, clanId(1), summary(clanId(1), 1, { members = { ME } }))
				Sync.track(state, clanId(2), 99, NOW) -- 아직 읽지 못함(Unknown)
				Sync.track(state, clanId(3), 99, NOW)
				Sync.applyRecord(cfg, state, clanId(3), "Deleted", nil, NOW)
				local slots = {
					[CIVILIAN] = { ClanId = clanId(1), Verified = false },
					[MILITARY] = { ClanId = clanId(2), Verified = true },
					[MONSTER] = { ClanId = clanId(3), Verified = true },
				}
				local view = build(state, slots)
				for _, faction in FACTIONS do
					expect({ faction, view.Slots[faction].Verified, view.Slots[faction].Name }).toEqual({
						faction,
						false,
						nil,
					})
				end
				expect(view.Slots[CIVILIAN]).toEqual({ ClanId = clanId(1), Verified = false })
			end
		)

		t.test(
			"목록: 이 서버 캐시의 Live·같은 진영 클랜만(내 슬롯 클랜 제외), 접속 → 멤버 → 이름 순, 최대 MaxListedClans",
			function()
				local state = Sync.newState()
				fill(state, clanId(1), summary(clanId(1), 1, { members = { ME } })) -- 내 슬롯
				fill(state, clanId(2), summary(clanId(2), 1, { members = { 1, 2 }, name = "Zeta" }))
				fill(state, clanId(3), summary(clanId(3), 1, { members = { 1, 2 }, name = "Alpha" }))
				fill(state, clanId(4), summary(clanId(4), 1, { members = { 1, 2, 3 }, name = "Mid" }))
				fill(state, clanId(5), summary(clanId(5), 1, { members = { 1 }, name = "Busy" }))
				fill(state, clanId(6), summary(clanId(6), 1, { faction = MILITARY, members = { 1 }, name = "Army" }))
				Sync.track(state, clanId(7), 99, NOW)
				Sync.applyRecord(cfg, state, clanId(7), "Deleted", nil, NOW)
				local view = build(
					state,
					{ [CIVILIAN] = { ClanId = clanId(1), Verified = true } },
					{ [clanId(5)] = 3, [clanId(2)] = 1 }
				)
				local names = {}
				for _, entry in view.Lists[CIVILIAN] do
					table.insert(names, entry.Name)
				end
				expect(names).toEqual({ "Busy", "Zeta", "Mid", "Alpha" }) -- 접속 3 > 접속 1 > (멤버 3) > (멤버 2, 이름순)
				expect(view.Lists[CIVILIAN][1]).toEqual({
					ClanId = clanId(5),
					Name = "Busy",
					MemberCount = 1,
					OnlineCount = 3,
					Full = false,
				})
				expect(#view.Lists[MILITARY]).toBe(1)
				expect(view.Lists[MONSTER]).toEqual({}) -- 모든 진영이 빈 배열이라도 있다
			end
		)

		t.test("목록은 MaxListedClans 로 자르고 인원이 MaxMembers 면 Full", function()
			local state = Sync.newState()
			for n = 1, cfg.MaxListedClans + 4 do
				fill(state, clanId(n), summary(clanId(n), 1, { members = { n }, name = string.format("Clan %03d", n) }))
			end
			local members = {}
			for index = 1, cfg.MaxMembers do
				members[index] = 500 + index
			end
			fill(state, clanId(900), summary(clanId(900), 1, { members = members, name = "Packed" }))
			local view = build(state, {}, { [clanId(900)] = 1 })
			expect(#view.Lists[CIVILIAN]).toBe(cfg.MaxListedClans)
			expect(view.Lists[CIVILIAN][1].ClanId).toBe(clanId(900)) -- 접속 인원이 있는 것이 먼저
			expect(view.Lists[CIVILIAN][1].Full).toBe(true)
			expect(view.Lists[CIVILIAN][2].Full).toBe(false)
		end)

		t.test("다른 사람의 UserId 는 내보내지 않는다(클랜장·멤버 ID 필드 없음)", function()
			local state = Sync.newState()
			fill(state, clanId(1), summary(clanId(1), 1, { members = { ME, 4242 }, owner = 4242 }))
			fill(state, clanId(2), summary(clanId(2), 1, { members = { 5151 }, owner = 5151 }))
			local view = build(state, { [CIVILIAN] = { ClanId = clanId(1), Verified = true } })
			local function scan(value, path)
				if type(value) == "table" then
					for k, v in value do
						expect({ path, tostring(k) }).never.toEqual({ path, "OwnerUserId" })
						expect({ path, tostring(k) }).never.toEqual({ path, "Members" })
						scan(v, path .. "." .. tostring(k))
					end
				elseif type(value) == "number" then
					expect(value).never.toBe(4242)
					expect(value).never.toBe(5151)
				end
			end
			scan(view, "view")
		end)

		t.test(
			"mergeClientState: 더 큰 Seq 만 채택(복사본), 낡거나 형식이 틀리면 current 를 같은 테이블로",
			function()
				local first = { Seq = 1, Slots = {}, Lists = {} }
				local adopted = Sync.mergeClientState(nil, first)
				expect(adopted).toEqual(first)
				expect(adopted ~= first).toBe(true)
				local newer = { Seq = 2, Slots = { [CIVILIAN] = { ClanId = clanId(1), Verified = false } }, Lists = {} }
				local merged = Sync.mergeClientState(adopted, newer)
				expect(merged.Seq).toBe(2)
				expect(merged.Slots[CIVILIAN] ~= newer.Slots[CIVILIAN]).toBe(true)
				expect(Sync.mergeClientState(merged, { Seq = 2, Slots = {}, Lists = {} })).toBe(merged) -- 같은 Seq 도 낡은 것
				expect(Sync.mergeClientState(merged, { Seq = 1, Slots = {}, Lists = {} })).toBe(merged)
				for _, bad in
					{
						"x",
						5,
						{ Seq = "9", Slots = {}, Lists = {} },
						{ Seq = 0 / 0, Slots = {}, Lists = {} },
						{ Seq = 9 },
						{ Seq = 9, Slots = {} },
					}
				do
					expect(Sync.mergeClientState(merged, bad)).toBe(merged)
				end
				expect(Sync.mergeClientState(nil, { Seq = 3 })).toBeNil()
			end
		)
	end)
end
