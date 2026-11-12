--!nonstrict
-- Logic/ClanRules 의 스펙(2/2): 무전 하위 채널. 계약: docs/stages/stage-2b.md §3.2, §9.2, D-044.
-- 같은 도우미(apply: 입력 불변 · 같은 입력 → 같은 결과 · (newValue, decision) 일관성 검사)를 쓴다. 클랜 레코드 규칙은 clanrules.spec.

return function(t)
	local expect = t.expect
	local ClanRules = t.load("shared/Logic/ClanRules")
	local ClanName = t.load("shared/Logic/ClanName")
	local TableUtil = t.load("shared/Util/TableUtil")
	local clanCfg = t.load("shared/Config/Clan")

	local cfg = clanCfg
	local Code, Outcome = ClanRules.Code, ClanRules.Outcome
	local T0 = 1700000000
	local CLAN_ID = "Clan_test-0001"
	local OWNER = 100

	local function deepCopy(value)
		return TableUtil.deepCopy(value)
	end

	-- 변환 함수를 부르고 공통 규약(D-039)을 검사한다. 반환: (newValue, decision)
	local function apply(fn, current, args, overrideCfg)
		local useCfg = overrideCfg or cfg
		local before = deepCopy(current)
		local newValue, decision = fn(useCfg, current, args)
		expect(current).toEqual(before) -- 입력 불변
		local again, decisionAgain = fn(useCfg, current, args)
		expect(again).toEqual(newValue) -- 부작용 없음: 같은 입력 → 같은 결과
		expect(decisionAgain).toEqual(decision)
		expect(decision.Ok).toBeType("boolean")
		expect(decision.Code).toBeType("string")
		expect(decision.Ok).toBe(decision.Code == Code.Ok)
		if newValue ~= nil then
			expect(decision.Ok).toBe(true)
			expect(decision.Changed).toBe(true)
			expect(newValue).never.toBe(current)
			expect(newValue.Rev).toBe(
				(type(current) == "table" and type(current.Rev) == "number") and current.Rev + 1 or 1
			)
		else
			expect(decision.Changed).toBe(false)
		end
		return newValue, decision
	end

	-- 같은 설정을 조금 바꾼 사본
	local function withCfg(overrides)
		local copy = table.clone(cfg)
		for k, v in overrides do
			copy[k] = v
		end
		return copy
	end

	-- 클랜 레코드 만들기: members = { { userId, joinedAt }, ... } (클랜장은 따로 OWNER 로 가장 먼저 가입)
	local function makeClan(opts)
		opts = opts or {}
		local owner = opts.Owner or OWNER
		local record = apply(ClanRules.create, nil, {
			ClanId = opts.ClanId or CLAN_ID,
			Faction = opts.Faction or "Civilian",
			Name = opts.Name or "Red Fox",
			NameKey = opts.NameKey or "redfox",
			OwnerUserId = owner,
			Now = opts.Now or T0,
		})
		for _, member in opts.Members or {} do
			record =
				apply(ClanRules.join, record, { UserId = member[1], Faction = record.Clan.Faction, Now = member[2] })
		end
		return record
	end

	local function codeOf(fn, current, args, overrideCfg)
		local _, decision = apply(fn, current, args, overrideCfg)
		return decision.Code
	end

	----------------------------------------------------------------------
	t.describe("채널 — 민간인·군대 클랜만, 여러 개, 클랜에 포함", function()
		local function addChannel(record, userId, name, now, overrideCfg)
			return apply(ClanRules.addChannel, record, {
				UserId = userId,
				Name = name,
				NameKey = ClanName.key(name),
				Now = now or T0,
			}, overrideCfg)
		end

		t.test("클랜장이 추가한다: ID 는 Ch<카운터>, 카운터 + 1, 생성 정보 저장", function()
			local record = makeClan()
			local one, decision = addChannel(record, OWNER, "Alpha", T0 + 3)
			expect(decision).toEqual({ Ok = true, Code = "Ok", Changed = true, ChannelId = cfg.ChannelIdPrefix .. "1" })
			expect(one.Clan.NextChannelSeq).toBe(2)
			expect(one.Clan.Channels[decision.ChannelId]).toEqual({
				Name = "Alpha",
				NameKey = "alpha",
				CreatedBy = OWNER,
				CreatedAt = T0 + 3,
			})
			local _, second = addChannel(one, OWNER, "Bravo")
			expect(second.ChannelId).toBe(cfg.ChannelIdPrefix .. "2")
		end)

		t.test("괴수 클랜(RadioFactions 에 없는 진영)은 Unsupported", function()
			for _, faction in { "Monster", "Unknown" } do
				local record = makeClan({ Faction = faction })
				expect({
					faction,
					codeOf(ClanRules.addChannel, record, {
						UserId = OWNER,
						Name = "A",
						NameKey = "a",
						Now = T0,
					}),
				}).toEqual({ faction, Code.Unsupported })
				expect({
					faction,
					codeOf(ClanRules.removeChannel, record, {
						UserId = OWNER,
						ChannelId = "Ch1",
					}),
				}).toEqual({ faction, Code.Unsupported })
			end
			-- 군대 클랜도 가능
			expect(codeOf(ClanRules.addChannel, makeClan({ Faction = "Military" }), {
				UserId = OWNER,
				Name = "A",
				NameKey = "a",
				Now = T0,
			})).toBe(Code.Ok)
		end)

		t.test("기본은 클랜장만 추가·삭제(NotOwner), 멤버가 아니면 NotMember", function()
			local record = makeClan({ Members = { { 7, T0 + 1 } } })
			expect(codeOf(ClanRules.addChannel, record, { UserId = 7, Name = "A", NameKey = "a", Now = T0 })).toBe(
				Code.NotOwner
			)
			expect(codeOf(ClanRules.addChannel, record, { UserId = 999, Name = "A", NameKey = "a", Now = T0 })).toBe(
				Code.NotMember
			)
			local withChannel = addChannel(record, OWNER, "Alpha")
			expect(codeOf(ClanRules.removeChannel, withChannel, { UserId = 7, ChannelId = "Ch1" })).toBe(Code.NotOwner)
			expect(codeOf(ClanRules.removeChannel, withChannel, { UserId = 999, ChannelId = "Ch1" })).toBe(
				Code.NotMember
			)
		end)

		t.test(
			"ChannelManageOwnerOnly = false 면 멤버 누구나 추가·삭제(멤버가 아니면 여전히 거부)",
			function()
				local open = withCfg({ ChannelManageOwnerOnly = false })
				local record = makeClan({ Members = { { 7, T0 + 1 } } })
				local added, decision = addChannel(record, 7, "Alpha", T0, open)
				expect(decision.Ok).toBe(true)
				expect(codeOf(ClanRules.removeChannel, added, { UserId = 7, ChannelId = decision.ChannelId }, open)).toBe(
					Code.Ok
				)
				expect(
					codeOf(ClanRules.addChannel, record, { UserId = 999, Name = "A", NameKey = "a", Now = T0 }, open)
				).toBe(Code.NotMember)
			end
		)

		t.test(
			"같은 정규화 이름은 거부(ChannelNameTaken), 같은 작성자의 재시도는 멱등(Already + 기존 ID)",
			function()
				local open = withCfg({ ChannelManageOwnerOnly = false })
				local record = makeClan({ Members = { { 7, T0 + 1 } } })
				local first, firstDecision = addChannel(record, OWNER, "Red Fox", T0, open)
				-- 같은 정규화 키(대소문자·공백·- 무시), 다른 사람 → 거부
				local _, taken = addChannel(first, 7, "red-fox", T0, open)
				expect(taken.Code).toBe(Code.ChannelNameTaken)
				expect(taken.Ok).toBe(false)
				-- 같은 사람의 재시도 → 쓰지 않고 성공
				local again, retry = addChannel(first, OWNER, "RED FOX", T0 + 4, open)
				expect(again).toBeNil()
				expect(retry).toEqual({
					Ok = true,
					Code = "Ok",
					Changed = false,
					Outcome = Outcome.Already,
					ChannelId = firstDecision.ChannelId,
				})
			end
		)

		t.test("채널 상한: MaxChannels - 1 개면 추가, MaxChannels 개면 ChannelsFull(경계)", function()
			local record = makeClan()
			for i = 1, cfg.MaxChannels - 1 do
				record = addChannel(record, OWNER, "ch" .. i)
			end
			expect(#ClanRules.listChannels(cfg, record.Clan)).toBe(cfg.MaxChannels - 1)
			local full = addChannel(record, OWNER, "last")
			expect(#ClanRules.listChannels(cfg, full.Clan)).toBe(cfg.MaxChannels)
			expect(codeOf(ClanRules.addChannel, full, { UserId = OWNER, Name = "x", NameKey = "x", Now = T0 })).toBe(
				Code.ChannelsFull
			)
			-- 가득 찼어도 같은 이름의 재시도는 Already
			local _, retry = addChannel(full, OWNER, "last")
			expect(retry.Outcome).toBe(Outcome.Already)
		end)

		t.test("채널 ID 카운터는 삭제 뒤에도 줄지 않아 재사용되지 않는다", function()
			local record = makeClan()
			record = addChannel(record, OWNER, "A1")
			record = addChannel(record, OWNER, "B2")
			local removed, decision = apply(ClanRules.removeChannel, record, { UserId = OWNER, ChannelId = "Ch1" })
			expect(decision.Ok).toBe(true)
			expect(removed.Clan.NextChannelSeq).toBe(3)
			expect(removed.Clan.Channels.Ch1).toBeNil()
			local _, third = addChannel(removed, OWNER, "C3")
			expect(third.ChannelId).toBe("Ch3")
			-- 전부 지워도 카운터는 그대로
			local empty = apply(ClanRules.removeChannel, removed, { UserId = OWNER, ChannelId = "Ch2" })
			expect(empty.Clan.NextChannelSeq).toBe(3)
			local _, fourth = addChannel(empty, OWNER, "D4")
			expect(fourth.ChannelId).toBe("Ch3")
		end)

		t.test("채널을 여러 개 지운 뒤 추가해도 지워진 번호를 다시 쓰지 않는다", function()
			local record = makeClan()
			for i = 1, 3 do
				record = addChannel(record, OWNER, "ch" .. i)
			end
			record = apply(ClanRules.removeChannel, record, { UserId = OWNER, ChannelId = "Ch2" })
			record = apply(ClanRules.removeChannel, record, { UserId = OWNER, ChannelId = "Ch3" })
			local ids = {}
			for i = 4, 6 do
				local added, decision = addChannel(record, OWNER, "new" .. i)
				record = added
				table.insert(ids, decision.ChannelId)
			end
			expect(ids).toEqual({ "Ch4", "Ch5", "Ch6" })
			expect(record.Clan.NextChannelSeq).toBe(7)
		end)

		t.test("손상으로 카운터가 뒤처져도 기존 채널을 덮어쓰지 않는다", function()
			local record = deepCopy(addChannel(makeClan(), OWNER, "A1"))
			record.Clan.NextChannelSeq = 1
			local added, decision = addChannel(record, OWNER, "B2")
			expect(decision.ChannelId).toBe("Ch2")
			expect(added.Clan.Channels.Ch1.Name).toBe("A1")
			expect(added.Clan.NextChannelSeq).toBe(3)
		end)

		t.test("없는 채널의 삭제는 멱등 성공(쓰지 않음)", function()
			local record = makeClan()
			local newValue, decision = apply(ClanRules.removeChannel, record, { UserId = OWNER, ChannelId = "Ch9" })
			expect(newValue).toBeNil()
			expect(decision.Ok).toBe(true)
			expect(decision.Outcome).toBe(Outcome.Already)
		end)

		t.test("레코드가 없으면 NotFound(진영 검사보다 먼저), 새 Format 은 Unsupported", function()
			expect(codeOf(ClanRules.addChannel, nil, { UserId = OWNER, Name = "A", NameKey = "a", Now = T0 })).toBe(
				Code.NotFound
			)
			expect(codeOf(ClanRules.removeChannel, nil, { UserId = OWNER, ChannelId = "Ch1" })).toBe(Code.NotFound)
			local future = deepCopy(makeClan())
			future.Format = ClanRules.CURRENT_FORMAT + 1
			expect(codeOf(ClanRules.addChannel, future, { UserId = OWNER, Name = "A", NameKey = "a", Now = T0 })).toBe(
				Code.Unsupported
			)
		end)

		t.test(
			"listChannels · summarize: 생성 순(번호 순: Ch2 < Ch10), 멤버 수·Rev 요약, 입력 불변",
			function()
				local record = deepCopy(makeClan({ Members = { { 7, T0 + 1 } } }))
				record.Clan.Channels = {
					Ch10 = { Name = "J", NameKey = "j", CreatedBy = OWNER, CreatedAt = T0 },
					Ch2 = { Name = "B", NameKey = "b", CreatedBy = OWNER, CreatedAt = T0 },
					Ch1 = { Name = "A", NameKey = "a", CreatedBy = 7, CreatedAt = T0 },
				}
				local before = deepCopy(record)
				local list = ClanRules.listChannels(cfg, record.Clan)
				local ids = {}
				for _, channel in list do
					table.insert(ids, channel.Id)
				end
				expect(ids).toEqual({ "Ch1", "Ch2", "Ch10" })
				expect(list[1]).toEqual({ Id = "Ch1", Name = "A", CreatedBy = 7 })
				local summary = ClanRules.summarize(cfg, record)
				expect(summary.Id).toBe(CLAN_ID)
				expect(summary.Faction).toBe("Civilian")
				expect(summary.Name).toBe("Red Fox")
				expect(summary.OwnerUserId).toBe(OWNER)
				expect(summary.MemberCount).toBe(2)
				expect(summary.Members).toEqual({ [tostring(OWNER)] = true, ["7"] = true })
				expect(summary.Rev).toBe(record.Rev)
				expect(summary.Channels).toEqual(list)
				expect(record).toEqual(before)
			end
		)
	end)

	----------------------------------------------------------------------
end
