--!nonstrict
-- Logic/ClanRules 의 스펙: 클랜 레코드·이름 선점 레코드의 변경 규칙(UpdateAsync 변환 함수 본체). 계약: docs/stages/stage-2b.md §3.2, §9.2, D-044.
-- (1/2: 클랜 레코드 규칙. 채널·선점·크기는 clanrules_channel_claim.spec)
-- 모든 호출은 apply 도우미를 거친다: 입력(current) 불변 · 같은 입력 → 같은 결과(여러 번 불려도 안전) · (newValue, decision) 일관성을 매번 검사한다.
return function(t)
	local expect = t.expect
	local ClanRules = t.load("shared/Logic/ClanRules")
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

	local function memberIds(record)
		local ids = {}
		for key in record.Clan.Members do
			table.insert(ids, tonumber(key))
		end
		table.sort(ids)
		return ids
	end

	local function codeOf(fn, current, args, overrideCfg)
		local _, decision = apply(fn, current, args, overrideCfg)
		return decision.Code
	end

	local function join(record, userId, now)
		return apply(ClanRules.join, record, { UserId = userId, Faction = record.Clan.Faction, Now = now or T0 })
	end

	-- 클랜 레코드를 망가뜨리는 방법들(각각 하나의 필드만 틀림)
	local corruptions = {
		["Clan 없음"] = function(r)
			r.Clan = nil
		end,
		["Clan 이 문자열"] = function(r)
			r.Clan = "x"
		end,
		["Rev 가 문자열"] = function(r)
			r.Rev = "1"
		end,
		["Rev 가 음수"] = function(r)
			r.Rev = -1
		end,
		["Rev 가 무한대"] = function(r)
			r.Rev = math.huge
		end,
		["Format 이 0"] = function(r)
			r.Format = 0
		end,
		["Format 없음"] = function(r)
			r.Format = nil
		end,
		["Id 가 숫자"] = function(r)
			r.Clan.Id = 5
		end,
		["Faction 없음"] = function(r)
			r.Clan.Faction = nil
		end,
		["OwnerUserId 가 문자열"] = function(r)
			r.Clan.OwnerUserId = "1"
		end,
		["OwnerUserId 가 소수"] = function(r)
			r.Clan.OwnerUserId = 1.5
		end,
		["Members 없음"] = function(r)
			r.Clan.Members = nil
		end,
		["Members 의 값이 숫자"] = function(r)
			r.Clan.Members["5"] = 7
		end,
		["Members 키가 UserId 가 아님"] = function(r)
			r.Clan.Members["abc"] = { JoinedAt = 1 }
		end,
		["Members 키가 정규 형식이 아님"] = function(r)
			r.Clan.Members["0x10"] = { JoinedAt = 1 }
		end,
		["JoinedAt 이 문자열"] = function(r)
			r.Clan.Members[tostring(OWNER)].JoinedAt = "now"
		end,
		["Channels 없음"] = function(r)
			r.Clan.Channels = nil
		end,
		["채널 Name 없음"] = function(r)
			r.Clan.Channels.Ch1 = { NameKey = "a", CreatedBy = 1, CreatedAt = 1 }
		end,
		["NextChannelSeq 가 0"] = function(r)
			r.Clan.NextChannelSeq = 0
		end,
		["NextChannelSeq 가 문자열"] = function(r)
			r.Clan.NextChannelSeq = "1"
		end,
		["Deleted 가 문자열"] = function(r)
			r.Clan.Deleted = "yes"
		end,
	}

	----------------------------------------------------------------------
	t.describe("isLive · 읽기 도우미", function()
		t.test("정상 레코드는 live, nil 은 Missing, 삭제는 Deleted, 새 Format 은 Future", function()
			local record = makeClan()
			expect({ ClanRules.isLive(record) }).toEqual({ true, nil })
			expect({ ClanRules.isLive(nil) }).toEqual({ false, "Missing" })
			local future = deepCopy(record)
			future.Format = ClanRules.CURRENT_FORMAT + 1
			expect({ ClanRules.isLive(future) }).toEqual({ false, "Future" })
			local deleted = apply(ClanRules.delete, record, { UserId = OWNER, Now = T0 + 1 })
			expect({ ClanRules.isLive(deleted) }).toEqual({ false, "Deleted" })
		end)

		t.test("모양이 틀린 레코드는 어떤 필드가 틀려도 오류 없이 Malformed", function()
			for label, corrupt in corruptions do
				local record = deepCopy(makeClan())
				corrupt(record)
				expect({ label, ClanRules.isLive(record) }).toEqual({ label, false, "Malformed" })
			end
			for _, junk in { "text", 5, true, {}, { Format = 1 } } do
				expect({ ClanRules.isLive(junk) }).toEqual({ false, "Malformed" })
			end
		end)

		t.test("memberCount · isMember · pickSuccessor 제외·후보 없음", function()
			local record = makeClan({ Members = { { 7, T0 + 1 }, { 8, T0 + 2 } } })
			expect(ClanRules.memberCount(record.Clan)).toBe(3)
			expect(ClanRules.isMember(record.Clan, 7)).toBe(true)
			expect(ClanRules.isMember(record.Clan, 9)).toBe(false)
			expect(ClanRules.pickSuccessor(record.Clan, OWNER)).toBe(7)
			expect(ClanRules.pickSuccessor(makeClan().Clan, OWNER)).toBeNil() -- 혼자 남음
		end)
	end)

	----------------------------------------------------------------------
	t.describe("create", function()
		t.test(
			"current 가 nil 이면 만든다: Rev 1 · 멤버는 만든 사람 하나 · 채널 없음 · NextChannelSeq 1",
			function()
				local record, decision = apply(ClanRules.create, nil, {
					ClanId = CLAN_ID,
					Faction = "Military",
					Name = "Iron Wolves",
					NameKey = "ironwolves",
					OwnerUserId = OWNER,
					Now = T0,
				})
				expect(decision).toEqual({ Ok = true, Code = "Ok", Changed = true })
				expect(record).toEqual({
					Format = ClanRules.CURRENT_FORMAT,
					Rev = 1,
					Clan = {
						Id = CLAN_ID,
						Faction = "Military",
						Name = "Iron Wolves",
						NameKey = "ironwolves",
						OwnerUserId = OWNER,
						CreatedAt = T0,
						Members = { [tostring(OWNER)] = { JoinedAt = T0 } },
						Channels = {},
						NextChannelSeq = 1,
					},
				})
			end
		)

		t.test(
			"응답 유실 뒤 재시도: 같은 ClanId·같은 클랜장의 살아 있는 레코드면 멱등 성공(쓰지 않음)",
			function()
				local record = makeClan()
				local again, decision = apply(ClanRules.create, record, {
					ClanId = CLAN_ID,
					Faction = "Civilian",
					Name = "Red Fox",
					NameKey = "redfox",
					OwnerUserId = OWNER,
					Now = T0 + 5,
				})
				expect(again).toBeNil()
				expect(decision).toEqual({ Ok = true, Code = "Ok", Changed = false, Outcome = Outcome.Already })
			end
		)

		t.test("그 밖에 이미 값이 있으면 Invalid(다른 ID·다른 사람·삭제됨·손상)", function()
			local record = makeClan()
			local args = {
				ClanId = CLAN_ID,
				Faction = "Civilian",
				Name = "Red Fox",
				NameKey = "redfox",
				OwnerUserId = OWNER,
				Now = T0,
			}
			local function with(change)
				local copy = table.clone(args)
				for k, v in change do
					copy[k] = v
				end
				return copy
			end
			expect(codeOf(ClanRules.create, record, with({ ClanId = "Clan_other" }))).toBe(Code.Invalid)
			expect(codeOf(ClanRules.create, record, with({ OwnerUserId = OWNER + 1 }))).toBe(Code.Invalid)
			local deleted = apply(ClanRules.delete, record, { UserId = OWNER, Now = T0 })
			expect(codeOf(ClanRules.create, deleted, args)).toBe(Code.Invalid)
			expect(codeOf(ClanRules.create, "junk", args)).toBe(Code.Invalid)
		end)

		t.test("인자가 이상하면 Invalid(오류를 던지지 않는다)", function()
			local good =
				{ ClanId = CLAN_ID, Faction = "Civilian", Name = "ab", NameKey = "ab", OwnerUserId = 1, Now = T0 }
			for _, change in
				{
					{ ClanId = "" },
					{ Faction = 5 },
					{ Name = false },
					{ OwnerUserId = 1.5 },
					{ OwnerUserId = 0 / 0 },
					{ OwnerUserId = "1" },
					{ Now = math.huge },
				}
			do
				local args = table.clone(good)
				for k, v in change do
					args[k] = v
				end
				expect(codeOf(ClanRules.create, nil, args)).toBe(Code.Invalid)
			end
		end)
	end)

	----------------------------------------------------------------------
	t.describe("join — 가입은 자유(승인 없음)", function()
		t.test("가입은 즉시: 멤버 추가(JoinedAt = Now), Rev + 1", function()
			local record = makeClan()
			local joined, decision = join(record, 7, T0 + 10)
			expect(decision).toEqual({ Ok = true, Code = "Ok", Changed = true })
			expect(joined.Rev).toBe(record.Rev + 1)
			expect(joined.Clan.Members["7"]).toEqual({ JoinedAt = T0 + 10 })
			expect(memberIds(joined)).toEqual({ 7, OWNER })
		end)

		t.test("이미 멤버면 멱등 성공: 쓰지 않고 JoinedAt 도 그대로", function()
			local record = makeClan({ Members = { { 7, T0 + 1 } } })
			local joined, decision = join(record, 7, T0 + 99)
			expect(joined).toBeNil()
			expect(decision).toEqual({ Ok = true, Code = "Ok", Changed = false, Outcome = Outcome.Already })
		end)

		t.test("인원 상한: MaxMembers - 1 명이면 가입, MaxMembers 명이면 Full(경계)", function()
			local record = makeClan()
			for i = 1, cfg.MaxMembers - 2 do
				record = join(record, 1000 + i)
			end
			expect(ClanRules.memberCount(record.Clan)).toBe(cfg.MaxMembers - 1)
			local full = join(record, 5000)
			expect(ClanRules.memberCount(full.Clan)).toBe(cfg.MaxMembers)
			local refused, decision = join(full, 5001)
			expect(refused).toBeNil()
			expect(decision.Code).toBe(Code.Full)
			expect(decision.Ok).toBe(false)
		end)

		t.test("인원이 가득 차도 이미 멤버인 사람은 Already(Full 보다 먼저)", function()
			local record = makeClan()
			for i = 1, cfg.MaxMembers - 1 do
				record = join(record, 1000 + i)
			end
			expect(ClanRules.memberCount(record.Clan)).toBe(cfg.MaxMembers)
			local _, decision = join(record, 1001)
			expect(decision.Outcome).toBe(Outcome.Already)
			expect(decision.Ok).toBe(true)
		end)

		t.test("진영 불일치는 WrongFaction(가입 중이던 사람이어도 진영이 먼저)", function()
			local record = makeClan({ Faction = "Military" })
			expect(codeOf(ClanRules.join, record, { UserId = 7, Faction = "Civilian", Now = T0 })).toBe(
				Code.WrongFaction
			)
			expect(codeOf(ClanRules.join, record, { UserId = OWNER, Faction = "Civilian", Now = T0 })).toBe(
				Code.WrongFaction
			)
		end)

		t.test(
			"레코드가 없거나 삭제됐거나 손상됐으면 NotFound, 새 Format 은 Unsupported(덮어쓰지 않음)",
			function()
				local args = { UserId = 7, Faction = "Civilian", Now = T0 }
				expect(codeOf(ClanRules.join, nil, args)).toBe(Code.NotFound)
				expect(codeOf(ClanRules.join, "junk", args)).toBe(Code.NotFound)
				local deleted = apply(ClanRules.delete, makeClan(), { UserId = OWNER, Now = T0 })
				expect(codeOf(ClanRules.join, deleted, args)).toBe(Code.NotFound)
				for label, corrupt in corruptions do
					local record = deepCopy(makeClan())
					corrupt(record)
					expect({ label, codeOf(ClanRules.join, record, args) }).toEqual({ label, Code.NotFound })
				end
				local future = deepCopy(makeClan())
				future.Format = ClanRules.CURRENT_FORMAT + 1
				expect(codeOf(ClanRules.join, future, args)).toBe(Code.Unsupported)
			end
		)

		t.test(
			"동시 가입 경쟁: 한 자리 남았을 때 두 명이 시도하면 한 명만 성공(UpdateAsync 직렬화)",
			function()
				local stored = makeClan()
				for i = 1, cfg.MaxMembers - 2 do
					stored = join(stored, 1000 + i)
				end
				local results = {}
				for _, userId in { 7, 8 } do
					local newValue, decision =
						ClanRules.join(cfg, stored, { UserId = userId, Faction = "Civilian", Now = T0 })
					if newValue ~= nil then
						stored = newValue
					end
					table.insert(results, decision.Code)
				end
				expect(results).toEqual({ "Ok", "Full" })
				expect(ClanRules.memberCount(stored.Clan)).toBe(cfg.MaxMembers)
			end
		)

		t.test("인자가 이상하면 Invalid", function()
			local record = makeClan()
			for _, args in
				{
					{ UserId = "7", Faction = "Civilian", Now = T0 },
					{ UserId = 7.5, Faction = "Civilian", Now = T0 },
					{ UserId = 7, Faction = "", Now = T0 },
					{ UserId = 7, Faction = "Civilian", Now = "x" },
				}
			do
				expect(codeOf(ClanRules.join, record, args)).toBe(Code.Invalid)
			end
		end)
	end)

	----------------------------------------------------------------------
	t.describe("leave — 탈퇴는 자유, 클랜장이 떠나면 이양", function()
		t.test("클랜장이 아닌 멤버의 탈퇴: Left, 멤버 제거, 클랜장·채널은 그대로", function()
			local record = makeClan({ Members = { { 7, T0 + 1 } } })
			local withChannel =
				apply(ClanRules.addChannel, record, { UserId = OWNER, Name = "Alpha", NameKey = "alpha", Now = T0 })
			local left, decision = apply(ClanRules.leave, withChannel, { UserId = 7, Now = T0 + 50 })
			expect(decision).toEqual({ Ok = true, Code = "Ok", Changed = true, Outcome = Outcome.Left })
			expect(memberIds(left)).toEqual({ OWNER })
			expect(left.Clan.OwnerUserId).toBe(OWNER)
			expect(left.Clan.Channels).toEqual(withChannel.Clan.Channels)
			expect(left.Clan.Deleted).toBeNil()
		end)

		t.test(
			"클랜장 탈퇴: 가장 먼저 가입한 남은 멤버에게 이양(Transferred, NewOwnerUserId)",
			function()
				local record = makeClan({ Members = { { 5, T0 + 30 }, { 9, T0 + 10 }, { 3, T0 + 20 } } })
				local left, decision = apply(ClanRules.leave, record, { UserId = OWNER, Now = T0 + 99 })
				expect(decision.Outcome).toBe(Outcome.Transferred)
				expect(decision.NewOwnerUserId).toBe(9)
				expect(left.Clan.OwnerUserId).toBe(9)
				expect(memberIds(left)).toEqual({ 3, 5, 9 })
			end
		)

		t.test("이양 후보가 가입 시각이 같으면 UserId 가 작은 쪽(숫자 비교: 9 < 10)", function()
			local record = makeClan({ Members = { { 10, T0 + 10 }, { 9, T0 + 10 }, { 12, T0 + 10 } } })
			local _, decision = apply(ClanRules.leave, record, { UserId = OWNER, Now = T0 + 99 })
			expect(decision.NewOwnerUserId).toBe(9)
		end)

		t.test("가입 시각이 더 이른 쪽이 UserId 가 커도 우선", function()
			local record = makeClan({ Members = { { 2, T0 + 20 }, { 900, T0 + 10 } } })
			local _, decision = apply(ClanRules.leave, record, { UserId = OWNER, Now = T0 + 99 })
			expect(decision.NewOwnerUserId).toBe(900)
		end)

		t.test(
			"마지막 멤버의 탈퇴: 삭제 표시 레코드(이름·진영·NameKey·클랜장 보존, 멤버·채널 비움)",
			function()
				local record = makeClan()
				local withChannel =
					apply(ClanRules.addChannel, record, { UserId = OWNER, Name = "Alpha", NameKey = "alpha", Now = T0 })
				local deleted, decision = apply(ClanRules.leave, withChannel, { UserId = OWNER, Now = T0 + 77 })
				expect(decision).toEqual({ Ok = true, Code = "Ok", Changed = true, Outcome = Outcome.Deleted })
				expect(deleted.Clan.Deleted).toBe(true)
				expect(deleted.Clan.DeletedAt).toBe(T0 + 77)
				expect(deleted.Clan.DeletedBy).toBe(OWNER)
				expect(deleted.Clan.Members).toEqual({})
				expect(deleted.Clan.Channels).toEqual({})
				expect(deleted.Clan.Id).toBe(CLAN_ID)
				expect(deleted.Clan.Faction).toBe("Civilian")
				expect(deleted.Clan.Name).toBe("Red Fox")
				expect(deleted.Clan.NameKey).toBe("redfox")
				expect(deleted.Clan.OwnerUserId).toBe(OWNER)
				expect(deleted.Rev).toBe(withChannel.Rev + 1)
			end
		)

		t.test("멤버가 아니거나 레코드가 없으면 멱등 성공(NotMember, 쓰지 않음)", function()
			local record = makeClan()
			local deleted = apply(ClanRules.delete, record, { UserId = OWNER, Now = T0 })
			for _, current in { record, deleted, "junk", false } do
				local newValue, decision = apply(ClanRules.leave, current, { UserId = 555, Now = T0 })
				expect(newValue).toBeNil()
				expect(decision).toEqual({ Ok = true, Code = "Ok", Changed = false, Outcome = Outcome.NotMember })
			end
			local newValue, decision = apply(ClanRules.leave, nil, { UserId = OWNER, Now = T0 })
			expect({ newValue, decision.Outcome }).toEqual({ nil, Outcome.NotMember })
		end)

		t.test("새 Format 레코드는 덮어쓰지 않는다(Unsupported)", function()
			local future = deepCopy(makeClan())
			future.Format = ClanRules.CURRENT_FORMAT + 1
			expect(codeOf(ClanRules.leave, future, { UserId = OWNER, Now = T0 })).toBe(Code.Unsupported)
		end)

		t.test(
			"클랜장 탈퇴와 가입 경쟁: 순서에 따라 이양 후보에 들어가거나 가입이 거부된다",
			function()
				local stored = makeClan({ Members = { { 5, T0 + 5 } } })
				-- 가입(7)이 먼저 → 클랜장 탈퇴 → 후계는 가장 먼저 가입한 5
				local afterJoin = join(stored, 7, T0 + 6)
				local _, decision = apply(ClanRules.leave, afterJoin, { UserId = OWNER, Now = T0 + 7 })
				expect(decision.NewOwnerUserId).toBe(5)
				-- 클랜장이 먼저 떠나고(5 가 클랜장) 가입이 이어져도 성공
				local afterLeave = apply(ClanRules.leave, stored, { UserId = OWNER, Now = T0 + 7 })
				local joined = join(afterLeave, 7, T0 + 8)
				expect(joined.Clan.OwnerUserId).toBe(5)
				expect(memberIds(joined)).toEqual({ 5, 7 })
			end
		)
	end)

	----------------------------------------------------------------------
	t.describe("delete — 클랜장은 클랜을 삭제할 수 있다", function()
		t.test("클랜장은 삭제한다(Deleted, 멤버·채널 비움, DeletedBy)", function()
			local record = makeClan({ Members = { { 7, T0 + 1 } } })
			local deleted, decision = apply(ClanRules.delete, record, { UserId = OWNER, Now = T0 + 9 })
			expect(decision.Outcome).toBe(Outcome.Deleted)
			expect(deleted.Clan.Deleted).toBe(true)
			expect(deleted.Clan.DeletedBy).toBe(OWNER)
			expect(deleted.Clan.DeletedAt).toBe(T0 + 9)
			expect(deleted.Clan.Members).toEqual({})
			expect(deleted.Rev).toBe(record.Rev + 1)
		end)

		t.test(
			"클랜장이 아니면 NotOwner(멤버든 외부인이든) — 레코드의 OwnerUserId 와 대조한다",
			function()
				local record = makeClan({ Members = { { 7, T0 + 1 } } })
				expect(codeOf(ClanRules.delete, record, { UserId = 7, Now = T0 })).toBe(Code.NotOwner)
				expect(codeOf(ClanRules.delete, record, { UserId = 999, Now = T0 })).toBe(Code.NotOwner)
			end
		)

		t.test("이양 뒤에는 새 클랜장만 삭제할 수 있다", function()
			local record = makeClan({ Members = { { 7, T0 + 1 } } })
			local transferred = apply(ClanRules.leave, record, { UserId = OWNER, Now = T0 + 2 })
			expect(codeOf(ClanRules.delete, transferred, { UserId = OWNER, Now = T0 })).toBe(Code.NotOwner)
			expect(codeOf(ClanRules.delete, transferred, { UserId = 7, Now = T0 })).toBe(Code.Ok)
		end)

		t.test(
			"이미 삭제됨: 삭제한 사람의 재시도는 Already(쓰지 않음), 다른 사람은 NotFound",
			function()
				local deleted = apply(ClanRules.delete, makeClan(), { UserId = OWNER, Now = T0 })
				local newValue, decision = apply(ClanRules.delete, deleted, { UserId = OWNER, Now = T0 + 5 })
				expect(newValue).toBeNil()
				expect(decision).toEqual({ Ok = true, Code = "Ok", Changed = false, Outcome = Outcome.Already })
				expect(codeOf(ClanRules.delete, deleted, { UserId = 7, Now = T0 + 5 })).toBe(Code.NotFound)
			end
		)

		t.test("레코드가 없거나 손상이면 NotFound, 새 Format 은 Unsupported", function()
			expect(codeOf(ClanRules.delete, nil, { UserId = OWNER, Now = T0 })).toBe(Code.NotFound)
			local broken = deepCopy(makeClan())
			broken.Clan.Members = nil
			expect(codeOf(ClanRules.delete, broken, { UserId = OWNER, Now = T0 })).toBe(Code.NotFound)
			local future = deepCopy(makeClan())
			future.Format = ClanRules.CURRENT_FORMAT + 1
			expect(codeOf(ClanRules.delete, future, { UserId = OWNER, Now = T0 })).toBe(Code.Unsupported)
		end)

		t.test(
			"삭제 표시 레코드는 되살아나지 않는다: 어떤 변경도 거부되거나 쓰지 않는다",
			function()
				local deleted =
					apply(ClanRules.delete, makeClan({ Members = { { 7, T0 } } }), { UserId = OWNER, Now = T0 })
				local attempts = {
					{ "가입", ClanRules.join, { UserId = 7, Faction = "Civilian", Now = T0 + 1 } },
					{
						"채널 추가",
						ClanRules.addChannel,
						{ UserId = OWNER, Name = "A", NameKey = "a", Now = T0 + 1 },
					},
					{ "채널 삭제", ClanRules.removeChannel, { UserId = OWNER, ChannelId = "Ch1" } },
					{ "이양", ClanRules.transferOwner, { UserId = OWNER, NewOwnerUserId = 7 } },
					{
						"만들기",
						ClanRules.create,
						{
							ClanId = CLAN_ID,
							Faction = "Civilian",
							Name = "Red Fox",
							NameKey = "redfox",
							OwnerUserId = 7,
							Now = T0 + 1,
						},
					},
				}
				for _, attempt in attempts do
					local newValue, decision = apply(attempt[2], deleted, attempt[3])
					expect({ attempt[1], newValue }).toEqual({ attempt[1], nil })
					expect({ attempt[1], decision.Ok }).toEqual({ attempt[1], false })
				end
				local newValue = apply(ClanRules.leave, deleted, { UserId = 7, Now = T0 + 1 })
				expect(newValue).toBeNil()
				expect(codeOf(ClanRules.delete, deleted, { UserId = 7, Now = T0 })).toBe(Code.NotFound)
			end
		)
	end)

	----------------------------------------------------------------------
	t.describe("transferOwner", function()
		t.test("클랜장이 멤버에게 이양한다", function()
			local record = makeClan({ Members = { { 7, T0 + 1 } } })
			local moved, decision = apply(ClanRules.transferOwner, record, { UserId = OWNER, NewOwnerUserId = 7 })
			expect(decision.Ok).toBe(true)
			expect(moved.Clan.OwnerUserId).toBe(7)
			expect(memberIds(moved)).toEqual({ 7, OWNER })
		end)

		t.test(
			"NotOwner · 멤버가 아닌 사람에게는 NotMember · 이미 그 사람이면 Already · 없으면 NotFound",
			function()
				local record = makeClan({ Members = { { 7, T0 + 1 }, { 8, T0 + 2 } } })
				expect(codeOf(ClanRules.transferOwner, record, { UserId = 7, NewOwnerUserId = 8 })).toBe(Code.NotOwner)
				expect(codeOf(ClanRules.transferOwner, record, { UserId = OWNER, NewOwnerUserId = 999 })).toBe(
					Code.NotMember
				)
				local newValue, decision =
					apply(ClanRules.transferOwner, record, { UserId = OWNER, NewOwnerUserId = OWNER })
				expect({ newValue, decision.Outcome }).toEqual({ nil, Outcome.Already })
				expect(codeOf(ClanRules.transferOwner, nil, { UserId = OWNER, NewOwnerUserId = 7 })).toBe(Code.NotFound)
			end
		)
	end)
end
