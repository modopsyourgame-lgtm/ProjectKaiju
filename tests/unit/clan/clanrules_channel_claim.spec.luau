--!nonstrict
-- Logic/ClanRules 의 스펙(2/2): 무전 하위 채널 · 이름 선점 레코드 · 낡은 선점 판정 · 최악 크기 추정. 계약: docs/stages/stage-2b.md §3.2, §9.2, D-044.
-- 같은 도우미(apply: 입력 불변 · 같은 입력 → 같은 결과 · (newValue, decision) 일관성 검사)를 쓴다. 클랜 레코드 규칙은 clanrules.spec.
local serde = require("@lune/serde")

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

	local function join(record, userId, now)
		return apply(ClanRules.join, record, { UserId = userId, Faction = record.Clan.Faction, Now = now or T0 })
	end

	----------------------------------------------------------------------
	t.describe("채널 — 민간인·군대 클랜만, 여러 개, 클랜과 함께 저장", function()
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
	t.describe("이름 선점 레코드", function()
		local function claim(current, overrides)
			local args = {
				ClanId = "Clan_A",
				Faction = "Civilian",
				NameKey = "redfox",
				ClaimedBy = 1,
				Now = T0,
			}
			for k, v in overrides or {} do
				args[k] = v
			end
			return apply(ClanRules.claimName, current, args)
		end

		local function release(current, clanId)
			return apply(ClanRules.releaseName, current, { ClanId = clanId })
		end

		t.test("없으면 선점한다(Rev 1, Claim 에 클랜·진영·NameKey·시각·선점자)", function()
			local record, decision = claim(nil)
			expect(decision).toEqual({ Ok = true, Code = "Ok", Changed = true })
			expect(record).toEqual({
				Format = ClanRules.CURRENT_FORMAT,
				Rev = 1,
				Claim = { ClanId = "Clan_A", Faction = "Civilian", NameKey = "redfox", ClaimedAt = T0, ClaimedBy = 1 },
			})
		end)

		t.test("같은 클랜이 이미 선점이면 Already(쓰지 않음)", function()
			local held = claim(nil)
			local newValue, decision = claim(held, { Now = T0 + 9 })
			expect(newValue).toBeNil()
			expect(decision).toEqual({ Ok = true, Code = "Ok", Changed = false, Outcome = Outcome.Already })
		end)

		t.test(
			"다른 클랜이 선점 중이면 NameTaken + 선점자·선점 시각(낡은 선점 판단용)",
			function()
				local held = claim(nil, { ClaimedBy = 1 })
				local newValue, decision = claim(held, { ClanId = "Clan_B", ClaimedBy = 2, Now = T0 + 5 })
				expect(newValue).toBeNil()
				expect(decision.Code).toBe(Code.NameTaken)
				expect(decision.Ok).toBe(false)
				expect(decision.HolderClanId).toBe("Clan_A")
				expect(decision.HolderClaimedAt).toBe(T0)
			end
		)

		t.test("같은 이름 동시 생성은 한 명만 성공(UpdateAsync 직렬화)", function()
			local stored = nil
			local codes = {}
			for _, clanId in { "Clan_A", "Clan_B", "Clan_C" } do
				local newValue, decision = ClanRules.claimName(
					cfg,
					stored,
					{ ClanId = clanId, Faction = "Civilian", NameKey = "redfox", ClaimedBy = 1, Now = T0 }
				)
				if newValue ~= nil then
					stored = newValue
				end
				table.insert(codes, decision.Code)
			end
			expect(codes).toEqual({ "Ok", "NameTaken", "NameTaken" })
			expect(stored.Claim.ClanId).toBe("Clan_A")
		end)

		t.test(
			"낡은 선점 인계: TakeoverFrom 이 현재 선점자와 정확히 같을 때만(Rev + 1, 새 선점자로 덮어씀)",
			function()
				local held = claim(nil)
				local taken, decision =
					claim(held, { ClanId = "Clan_B", ClaimedBy = 2, Now = T0 + 100, TakeoverFrom = "Clan_A" })
				expect(decision.Ok).toBe(true)
				expect(taken.Rev).toBe(held.Rev + 1)
				expect(taken.Claim).toEqual({
					ClanId = "Clan_B",
					Faction = "Civilian",
					NameKey = "redfox",
					ClaimedAt = T0 + 100,
					ClaimedBy = 2,
				})
				-- 그사이 다른 클랜이 선점했다면(TakeoverFrom 불일치) 가로채지 않는다
				local newValue, refused =
					claim(taken, { ClanId = "Clan_C", ClaimedBy = 3, Now = T0 + 101, TakeoverFrom = "Clan_A" })
				expect(newValue).toBeNil()
				expect(refused.Code).toBe(Code.NameTaken)
				expect(refused.HolderClanId).toBe("Clan_B")
			end
		)

		t.test("해시 충돌: 같은 키·다른 NameKey 는 NameUnavailable(인계도 안 된다)", function()
			local held = claim(nil, { NameKey = "redfox" })
			local newValue, decision = claim(held, { ClanId = "Clan_B", NameKey = "bluefox", TakeoverFrom = "Clan_A" })
			expect(newValue).toBeNil()
			expect(decision.Code).toBe(Code.NameUnavailable)
			expect(decision.Ok).toBe(false)
		end)

		t.test(
			"손상된 선점 레코드는 덮어쓰지 않고 NameUnavailable, 새 Format 은 Unsupported",
			function()
				local good = claim(nil)
				local broken = {
					"junk",
					{},
					{ Format = 1, Rev = 1 },
					{ Format = 1, Rev = 1, Claim = "x" },
					{ Format = 0, Rev = 1, Claim = good.Claim },
					{ Format = 1, Rev = "1", Claim = good.Claim },
					{ Format = 1, Rev = 1, Claim = { ClanId = "Clan_A" } },
					{ Format = 1, Rev = 1, Claim = good.Claim, Released = "yes" },
				}
				for index, current in broken do
					local newValue, decision = claim(current, { ClanId = "Clan_B", TakeoverFrom = "Clan_A" })
					expect({ index, newValue, decision.Code }).toEqual({ index, nil, Code.NameUnavailable })
				end
				local future = deepCopy(good)
				future.Format = ClanRules.CURRENT_FORMAT + 1
				expect(select(2, claim(future, { ClanId = "Clan_B" })).Code).toBe(Code.Unsupported)
			end
		)

		t.test(
			"조건부 반납: 선점 값의 ClanId 가 내 클랜일 때만 Released = true(Rev + 1, 기록은 남음)",
			function()
				local held = claim(nil)
				local released, decision = release(held, "Clan_A")
				expect(decision).toEqual({ Ok = true, Code = "Ok", Changed = true })
				expect(released.Released).toBe(true)
				expect(released.Rev).toBe(held.Rev + 1)
				expect(released.Claim).toEqual(held.Claim)
			end
		)

		t.test("남의 선점·없음·이미 반납·손상은 반납해도 쓰지 않는다(Ok)", function()
			local held = claim(nil)
			local released = release(held, "Clan_A")
			local cases =
				{ { held, "Clan_OTHER" }, { released, "Clan_A" }, { "junk", "Clan_A" }, { { Format = 1 }, "Clan_A" } }
			for _, case in cases do
				local newValue, decision = release(case[1], case[2])
				expect(newValue).toBeNil()
				expect(decision).toEqual({ Ok = true, Code = "Ok", Changed = false })
			end
			local newValue, decision = release(nil, "Clan_A")
			expect(newValue).toBeNil()
			expect(decision).toEqual({ Ok = true, Code = "Ok", Changed = false })
		end)

		t.test(
			"반납된 이름은 다른 클랜이 다시 선점할 수 있다(NameKey 가 달라도: 보유자 없음)",
			function()
				local released = release(claim(nil), "Clan_A")
				local record, decision =
					claim(released, { ClanId = "Clan_B", ClaimedBy = 2, NameKey = "other", Now = T0 + 50 })
				expect(decision.Ok).toBe(true)
				expect(record.Rev).toBe(released.Rev + 1)
				expect(record.Released).toBeNil()
				expect(record.Claim.ClanId).toBe("Clan_B")
				-- 새 선점자가 같은 ClanId 면 다시 Already
				local _, again = claim(record, { ClanId = "Clan_B", NameKey = "other" })
				expect(again.Outcome).toBe(Outcome.Already)
			end
		)

		t.test(
			"삭제된 클랜이 반납하면 이름이 풀리고, 그 뒤 반납은 새 선점자에게 영향 없음",
			function()
				local held = claim(nil)
				local released = release(held, "Clan_A")
				local taken = claim(released, { ClanId = "Clan_B", ClaimedBy = 2 })
				local newValue = release(taken, "Clan_A") -- 늦게 도착한 옛 반납
				expect(newValue).toBeNil()
			end
		)

		t.test("인자가 이상하면 Invalid", function()
			for _, change in
				{
					{ ClanId = "" },
					{ Faction = false },
					{ NameKey = "" },
					{ ClaimedBy = "1" },
					{ Now = 0 / 0 },
					{ TakeoverFrom = 5 },
				}
			do
				local args = { ClanId = "Clan_A", Faction = "Civilian", NameKey = "redfox", ClaimedBy = 1, Now = T0 }
				for k, v in change do
					args[k] = v
				end
				expect(codeOf(ClanRules.claimName, nil, args)).toBe(Code.Invalid)
			end
			expect(codeOf(ClanRules.releaseName, nil, { ClanId = "" })).toBe(Code.Invalid)
		end)
	end)

	t.describe("isStaleClaim — 낡은 선점 판정", function()
		t.test(
			"Deleted 는 항상 낡음, Missing 은 유예(ClaimGrace)를 넘겼을 때만(경계는 낡지 않음)",
			function()
				local grace = cfg.ClaimGrace
				expect(ClanRules.isStaleClaim("Deleted", T0, T0, grace)).toBe(true)
				expect(ClanRules.isStaleClaim("Missing", T0, T0 + grace, grace)).toBe(false) -- 정확히 유예 시간
				expect(ClanRules.isStaleClaim("Missing", T0, T0 + grace + 0.001, grace)).toBe(true)
				expect(ClanRules.isStaleClaim("Missing", T0, T0, grace)).toBe(false)
			end
		)

		t.test(
			"Live 와 Unknown(읽기 실패)은 아무리 오래돼도 낡지 않음 — 진행 중인 생성을 가로채지 않는다",
			function()
				for _, state in { "Live", "Unknown", "Other" } do
					expect({ state, ClanRules.isStaleClaim(state, T0, T0 + 1e9, cfg.ClaimGrace) }).toEqual({
						state,
						false,
					})
				end
			end
		)
	end)

	----------------------------------------------------------------------
	t.describe("worstCaseSize — 최악 레코드 크기 추정", function()
		-- 한도까지 꽉 채운 실제 레코드(가장 긴 한글 이름, 큰 UserId)를 JSON 으로 직렬화한 크기보다 작지 않아야 한다
		t.test("한도까지 채운 실제 레코드의 JSON 크기보다 작지 않다", function()
			local nameBytes = cfg.Name.MaxLength * 3
			local longName = string.rep("힣", cfg.Name.MaxLength)
			local record = makeClan({ Owner = 4000000000, Name = longName, NameKey = longName, Faction = "Civilian" })
			for i = 1, cfg.MaxMembers - 1 do
				record = join(record, 3999999000 + i, T0 + i)
			end
			for i = 1, cfg.MaxChannels do
				record = apply(ClanRules.addChannel, record, {
					UserId = 4000000000,
					Name = string.rep("힣", cfg.ChannelName.MaxLength),
					NameKey = string.rep("힣", cfg.ChannelName.MaxLength) .. i,
					Now = T0 + i,
				})
			end
			local actual = #serde.encode("json", record)
			local worst = ClanRules.worstCaseSize(cfg, nameBytes)
			expect(worst).toBeGreaterThanOrEqual(actual)
			expect(worst).toBeLessThan(actual * 20) -- 터무니없이 크게 잡지도 않는다
		end)

		t.test("인원·채널 상한과 이름 길이가 늘면 추정도 는다", function()
			local base = ClanRules.worstCaseSize(cfg, 36)
			expect(ClanRules.worstCaseSize(cfg, 72)).toBeGreaterThan(base)
			expect(ClanRules.worstCaseSize(withCfg({ MaxMembers = cfg.MaxMembers + 10 }), 36)).toBeGreaterThan(base)
			expect(ClanRules.worstCaseSize(withCfg({ MaxChannels = cfg.MaxChannels + 1 }), 36)).toBeGreaterThan(base)
		end)
	end)
end
