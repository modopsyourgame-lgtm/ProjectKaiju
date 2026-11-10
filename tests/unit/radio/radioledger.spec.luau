--!nonstrict
-- 11단계 RadioLedger 스펙: 사람당 주파수 ≤ 1 + 클랜 채널 ≤ 1, Change 목록(순서 Left → Joined → TransmitStopped → Target), 대상 자동 규칙,
-- 송신 대상 키의 멤버십이 사라지거나 대상이 바뀌면 송신이 자동으로 끊김, 사망·진영 전환·이탈 정책, 조회 함수, 무작위 연산열 불변식.
-- 사양: "군대는 공용 군 주파수에 자동 참가한다" / "송신 키를 누르는 동안만 …" / 사망·전환·이탈(D-296). 계약: docs/stages/stage-11.md §3.3.
return function(t)
	local expect = t.expect
	local RadioLedger = t.load("shared/Logic/RadioLedger")
	local Radio = t.load("shared/Config/Radio")
	local Access = t.load("shared/Data/RadioAccess")
	local MIL = Radio.Frequency.Military
	local F_MIL = "F" .. MIL

	local function fresh()
		return RadioLedger.new()
	end

	-- 사용자 하나를 만들고 진영을 정한다
	local function user(ledger, userId, faction)
		RadioLedger.setFaction(ledger, Radio, Access, userId, faction)
		return userId
	end

	local function civ(ledger, userId)
		return user(ledger, userId, "Civilian")
	end

	-- Change 목록을 "종류:키:사유" 문자열 목록으로(순서 확인용)
	local function brief(changes)
		local out = {}
		for _, change in changes do
			table.insert(out, string.format("%s:%s:%s", change.Kind, tostring(change.Key), tostring(change.Reason)))
		end
		return out
	end

	local CLAN_KEY = "C:ClanA/Ch1"

	-- 민간인이 주파수 300 + 클랜 채널(ClanA/Ch1) 에 있고 대상은 Frequency
	local function withBoth(ledger, userId)
		civ(ledger, userId)
		RadioLedger.tune(ledger, userId, 300)
		RadioLedger.joinClan(ledger, userId, "ClanA", "Ch1")
		return userId
	end

	t.describe("키", function()
		t.test("frequencyKey·clanKey 와 parseKey 가 서로 되돌린다", function()
			expect(RadioLedger.frequencyKey(300)).toBe("F300")
			expect(RadioLedger.clanKey("ClanA", "Ch1")).toBe("C:ClanA/Ch1")
			expect(RadioLedger.parseKey("F300")).toEqual({ Kind = "Frequency", Frequency = 300 })
			expect(RadioLedger.parseKey("C:ClanA/Ch1")).toEqual({ Kind = "Clan", ClanId = "ClanA", ChannelId = "Ch1" })
		end)

		t.test("parseKey: 모르는 모양은 nil(오류 없이)", function()
			for _, key in { "", "F", "F-1", "Fabc", "F3.5", "C:ClanA", "C:/Ch1", "C:ClanA/", "X300", "C:A/B/C" } do
				expect(RadioLedger.parseKey(key)).toBeNil()
			end
			for _, key in { 300, true, {} } do
				expect(RadioLedger.parseKey(key)).toBeNil()
			end
			expect(RadioLedger.parseKey(nil)).toBeNil()
		end)
	end)

	t.describe("setFaction", function()
		t.test(
			"군대를 고르면 군 공용 주파수에 자동 참가하고(Fixed) 대상이 Frequency 가 된다",
			function()
				local ledger = fresh()
				local changes = RadioLedger.setFaction(ledger, Radio, Access, 1, "Military")
				expect(changes).toEqual({
					{ Kind = "Joined", UserId = 1, Key = F_MIL },
					{ Kind = "Target", UserId = 1, Key = F_MIL },
				})
				local state = RadioLedger.get(ledger, 1)
				expect(state.Faction).toBe("Military")
				expect(state.Frequency).toBe(MIL)
				expect(state.FrequencyFixed).toBe(true)
				expect(state.Target).toBe("Frequency")
				expect(RadioLedger.membersOf(ledger, F_MIL)).toEqual({ 1 })
			end
		)

		t.test("민간인·괴수는 처음에 아무 채널도 없다(Change 없음)", function()
			local ledger = fresh()
			expect(RadioLedger.setFaction(ledger, Radio, Access, 1, "Civilian")).toEqual({})
			expect(RadioLedger.setFaction(ledger, Radio, Access, 2, "Monster")).toEqual({})
			expect(RadioLedger.keysOf(ledger, 1)).toEqual({})
			expect(RadioLedger.keysOf(ledger, 2)).toEqual({})
			expect(RadioLedger.counts(ledger)).toEqual({ Users = 2, Channels = 0, Memberships = 0, Transmitting = 0 })
		end)

		t.test("같은 진영이면 {} (멱등)", function()
			local ledger = fresh()
			RadioLedger.setFaction(ledger, Radio, Access, 1, "Military")
			expect(RadioLedger.setFaction(ledger, Radio, Access, 1, "Military")).toEqual({})
			expect(RadioLedger.memberCount(ledger, F_MIL)).toBe(1)
		end)

		t.test(
			"전환: 기존 멤버십을 전부 Left(Faction), 송신은 TransmitStopped(Faction), 새 진영 규칙 적용",
			function()
				local ledger = fresh()
				withBoth(ledger, 1)
				RadioLedger.setTarget(ledger, 1, "Clan")
				RadioLedger.beginTransmit(ledger, 1, 10)
				local changes = RadioLedger.setFaction(ledger, Radio, Access, 1, "Military")
				expect(brief(changes)).toEqual({
					"Left:F300:Faction",
					"Left:" .. CLAN_KEY .. ":Faction",
					"Joined:" .. F_MIL .. ":nil",
					"TransmitStopped:" .. CLAN_KEY .. ":Faction",
					"Target:" .. F_MIL .. ":nil",
				})
				expect(RadioLedger.keysOf(ledger, 1)).toEqual({ F_MIL })
				expect(RadioLedger.isTransmitting(ledger, 1)).toBe(false)
				expect(RadioLedger.memberCount(ledger, "F300")).toBe(0)
				expect(RadioLedger.memberCount(ledger, CLAN_KEY)).toBe(0)
			end
		)

		t.test(
			"군인 → 민간인: 군 주파수에서 나가고 FrequencyFixed 가 풀리며 대상이 nil",
			function()
				local ledger = fresh()
				RadioLedger.setFaction(ledger, Radio, Access, 1, "Military")
				local changes = RadioLedger.setFaction(ledger, Radio, Access, 1, "Civilian")
				expect(brief(changes)).toEqual({ "Left:" .. F_MIL .. ":Faction", "Target:nil:nil" })
				local state = RadioLedger.get(ledger, 1)
				expect(state.Frequency).toBeNil()
				expect(state.FrequencyFixed).toBe(false)
				expect(state.Target).toBeNil()
			end
		)

		t.test("faction 이 nil 이면 상태만 비운다(사용자는 남는다)", function()
			local ledger = fresh()
			RadioLedger.setFaction(ledger, Radio, Access, 1, "Military")
			local changes = RadioLedger.setFaction(ledger, Radio, Access, 1, nil)
			expect(brief(changes)).toEqual({ "Left:" .. F_MIL .. ":Faction", "Target:nil:nil" })
			expect(RadioLedger.get(ledger, 1)).never.toBeNil()
			expect(RadioLedger.get(ledger, 1).Faction).toBeNil()
			expect(RadioLedger.counts(ledger).Users).toBe(1)
		end)
	end)

	t.describe("tune", function()
		t.test(
			"처음 맞추면 Joined 와 Target(Frequency), 다른 번호로 바꾸면 Left(Tune) → Joined",
			function()
				local ledger = fresh()
				civ(ledger, 1)
				expect(brief(RadioLedger.tune(ledger, 1, 300))).toEqual({ "Joined:F300:nil", "Target:F300:nil" })
				expect(brief(RadioLedger.tune(ledger, 1, 400))).toEqual({ "Left:F300:Tune", "Joined:F400:nil" })
				expect(RadioLedger.keysOf(ledger, 1)).toEqual({ "F400" })
				expect(RadioLedger.membersOf(ledger, "F300")).toEqual({})
				expect(RadioLedger.membersOf(ledger, "F400")).toEqual({ 1 })
			end
		)

		t.test("같은 번호면 {} · nil 이면 끊기(Left) · 이미 없으면 {}", function()
			local ledger = fresh()
			civ(ledger, 1)
			RadioLedger.tune(ledger, 1, 300)
			expect(RadioLedger.tune(ledger, 1, 300)).toEqual({})
			expect(brief(RadioLedger.tune(ledger, 1, nil))).toEqual({ "Left:F300:Tune", "Target:nil:nil" })
			expect(RadioLedger.tune(ledger, 1, nil)).toEqual({})
		end)

		t.test("같은 번호의 사람끼리만 같은 채널 멤버(UserId 오름차순)", function()
			local ledger = fresh()
			for _, id in { 30, 10, 20 } do
				civ(ledger, id)
			end
			RadioLedger.tune(ledger, 30, 300)
			RadioLedger.tune(ledger, 10, 300)
			RadioLedger.tune(ledger, 20, 301)
			expect(RadioLedger.membersOf(ledger, "F300")).toEqual({ 10, 30 })
			expect(RadioLedger.memberCount(ledger, "F300")).toBe(2)
			expect(RadioLedger.membersOf(ledger, "F301")).toEqual({ 20 })
		end)

		t.test("군인(FrequencyFixed)·없는 사용자는 {} 이고 상태가 바뀌지 않는다", function()
			local ledger = fresh()
			user(ledger, 1, "Military")
			expect(RadioLedger.tune(ledger, 1, 300)).toEqual({})
			expect(RadioLedger.tune(ledger, 1, nil)).toEqual({})
			expect(RadioLedger.get(ledger, 1).Frequency).toBe(MIL)
			expect(RadioLedger.tune(ledger, 99, 300)).toEqual({})
			expect(RadioLedger.get(ledger, 99)).toBeNil()
		end)

		t.test(
			"주파수를 떠나면 대상이 클랜 채널로 넘어가고, 대상이 Frequency 인 송신은 끊긴다(Tune)",
			function()
				local ledger = fresh()
				withBoth(ledger, 1)
				RadioLedger.beginTransmit(ledger, 1, 5)
				local changes = RadioLedger.tune(ledger, 1, nil)
				expect(brief(changes)).toEqual({
					"Left:F300:Tune",
					"TransmitStopped:F300:Tune",
					"Target:" .. CLAN_KEY .. ":nil",
				})
				expect(RadioLedger.targetKeyOf(ledger, 1)).toBe(CLAN_KEY)
			end
		)

		t.test(
			"송신 중에 번호를 바꾸면 송신이 끊긴다(키가 달라졌다) — 대상 종류가 그대로여도",
			function()
				local ledger = fresh()
				civ(ledger, 1)
				RadioLedger.tune(ledger, 1, 300)
				RadioLedger.beginTransmit(ledger, 1, 5)
				local changes = RadioLedger.tune(ledger, 1, 400)
				expect(brief(changes)).toEqual({ "Left:F300:Tune", "Joined:F400:nil", "TransmitStopped:F300:Tune" })
				expect(RadioLedger.isTransmitting(ledger, 1)).toBe(false)
			end
		)

		t.test("잘못된 userId(비유한)는 내부 불변식 위반이라 오류", function()
			local ledger = fresh()
			for _, id in { 0 / 0, math.huge, "1" } do
				expect(function()
					RadioLedger.tune(ledger, id, 300)
				end).toThrow("userId")
			end
		end)
	end)

	t.describe("joinClan·syncClan", function()
		t.test(
			"참가: Joined 와 (대상이 없었으면) Target(Clan) · 다른 채널로 옮기면 Left(Clan) → Joined",
			function()
				local ledger = fresh()
				civ(ledger, 1)
				expect(brief(RadioLedger.joinClan(ledger, 1, "ClanA", "Ch1"))).toEqual({
					"Joined:" .. CLAN_KEY .. ":nil",
					"Target:" .. CLAN_KEY .. ":nil",
				})
				expect(brief(RadioLedger.joinClan(ledger, 1, "ClanA", "Ch2"))).toEqual({
					"Left:" .. CLAN_KEY .. ":Clan",
					"Joined:C:ClanA/Ch2:nil",
				})
				expect(RadioLedger.joinClan(ledger, 1, "ClanA", "Ch2")).toEqual({}) -- 같은 채널
			end
		)

		t.test("나가기(둘 다 nil): Left(Clan) · 이미 없으면 {} · 없는 사용자 {}", function()
			local ledger = fresh()
			civ(ledger, 1)
			RadioLedger.joinClan(ledger, 1, "ClanA", "Ch1")
			expect(brief(RadioLedger.joinClan(ledger, 1, nil, nil))).toEqual({
				"Left:" .. CLAN_KEY .. ":Clan",
				"Target:nil:nil",
			})
			expect(RadioLedger.joinClan(ledger, 1, nil, nil)).toEqual({})
			expect(RadioLedger.joinClan(ledger, 99, "ClanA", "Ch1")).toEqual({})
		end)

		t.test(
			"주파수와 클랜 채널을 동시에 가질 수 있고 대상은 처음 생긴 쪽(주파수)을 유지한다",
			function()
				local ledger = fresh()
				withBoth(ledger, 1)
				expect(RadioLedger.keysOf(ledger, 1)).toEqual({ "F300", CLAN_KEY })
				expect(RadioLedger.targetKeyOf(ledger, 1)).toBe("F300")
			end
		)

		t.test(
			"syncClan: 다른 클랜이 활성이면 Left(Clan), 채널이 사라졌으면 Left(ChannelGone), 문제 없으면 {}",
			function()
				local ledger = fresh()
				withBoth(ledger, 1)
				expect(RadioLedger.syncClan(ledger, 1, "ClanA", { "Ch1", "Ch2" })).toEqual({})
				expect(brief(RadioLedger.syncClan(ledger, 1, "ClanA", { "Ch2" }))).toEqual({
					"Left:" .. CLAN_KEY .. ":ChannelGone",
				})
				expect(RadioLedger.syncClan(ledger, 1, "ClanA", {})).toEqual({}) -- 이미 나갔다
				RadioLedger.joinClan(ledger, 1, "ClanA", "Ch1")
				expect(brief(RadioLedger.syncClan(ledger, 1, "ClanB", { "Ch1" }))).toEqual({
					"Left:" .. CLAN_KEY .. ":Clan",
				})
				RadioLedger.joinClan(ledger, 1, "ClanA", "Ch1")
				expect(brief(RadioLedger.syncClan(ledger, 1, nil, {}))).toEqual({ "Left:" .. CLAN_KEY .. ":Clan" }) -- 클랜 탈퇴
				expect(RadioLedger.syncClan(ledger, 99, nil, {})).toEqual({})
			end
		)

		t.test(
			"채널이 사라지면 그 채널이 대상이던 송신이 끊기고(ChannelGone) 대상은 주파수로 돌아온다",
			function()
				local ledger = fresh()
				withBoth(ledger, 1)
				RadioLedger.setTarget(ledger, 1, "Clan")
				RadioLedger.beginTransmit(ledger, 1, 5)
				local changes = RadioLedger.syncClan(ledger, 1, "ClanA", {})
				expect(brief(changes)).toEqual({
					"Left:" .. CLAN_KEY .. ":ChannelGone",
					"TransmitStopped:" .. CLAN_KEY .. ":ChannelGone",
					"Target:F300:nil",
				})
			end
		)

		t.test("대상이 주파수인 송신은 클랜 채널이 사라져도 계속된다", function()
			local ledger = fresh()
			withBoth(ledger, 1)
			RadioLedger.beginTransmit(ledger, 1, 5)
			local changes = RadioLedger.syncClan(ledger, 1, "ClanB", { "Ch1" })
			expect(brief(changes)).toEqual({ "Left:" .. CLAN_KEY .. ":Clan" })
			expect(RadioLedger.isTransmitting(ledger, 1)).toBe(true)
		end)
	end)

	t.describe("setTarget", function()
		t.test("멤버십이 없는 종류는 (false, {}) · 같은 대상은 (true, {})", function()
			local ledger = fresh()
			civ(ledger, 1)
			RadioLedger.tune(ledger, 1, 300)
			local ok, changes = RadioLedger.setTarget(ledger, 1, "Clan")
			expect(ok).toBe(false)
			expect(changes).toEqual({})
			ok, changes = RadioLedger.setTarget(ledger, 1, "Frequency")
			expect(ok).toBe(true)
			expect(changes).toEqual({})
			expect(RadioLedger.setTarget(ledger, 99, "Frequency")).toBe(false)
			expect(RadioLedger.setTarget(ledger, 1, "Nope")).toBe(false)
		end)

		t.test(
			"바꾸면 Target Change(새 대상 키), 송신 중이었다면 먼저 TransmitStopped(Retarget)",
			function()
				local ledger = fresh()
				withBoth(ledger, 1)
				local ok, changes = RadioLedger.setTarget(ledger, 1, "Clan")
				expect(ok).toBe(true)
				expect(brief(changes)).toEqual({ "Target:" .. CLAN_KEY .. ":nil" })
				RadioLedger.setTarget(ledger, 1, "Frequency")
				RadioLedger.beginTransmit(ledger, 1, 5)
				_, changes = RadioLedger.setTarget(ledger, 1, "Clan")
				expect(brief(changes)).toEqual({ "TransmitStopped:F300:Retarget", "Target:" .. CLAN_KEY .. ":nil" })
				expect(RadioLedger.isTransmitting(ledger, 1)).toBe(false)
				expect(RadioLedger.targetKeyOf(ledger, 1)).toBe(CLAN_KEY)
			end
		)
	end)

	t.describe("onDeath (D-296)", function()
		t.test(
			"송신만 풀린다(TransmitStopped Death) — 주파수·클랜 채널은 기본 설정대로 유지",
			function()
				local ledger = fresh()
				withBoth(ledger, 1)
				RadioLedger.beginTransmit(ledger, 1, 5)
				local changes = RadioLedger.onDeath(ledger, Radio, 1)
				expect(brief(changes)).toEqual({ "TransmitStopped:F300:Death" })
				expect(RadioLedger.keysOf(ledger, 1)).toEqual({ "F300", CLAN_KEY })
				expect(RadioLedger.targetKeyOf(ledger, 1)).toBe("F300")
			end
		)

		t.test("송신 중이 아니면 {} · 없는 사용자 {}", function()
			local ledger = fresh()
			withBoth(ledger, 1)
			expect(RadioLedger.onDeath(ledger, Radio, 1)).toEqual({})
			expect(RadioLedger.onDeath(ledger, Radio, 99)).toEqual({})
		end)

		t.test("군 공용 주파수는 KeepFrequency = false 여도 항상 유지", function()
			local ledger = fresh()
			user(ledger, 1, "Military")
			RadioLedger.beginTransmit(ledger, 1, 5)
			local cfg = { Death = { KeepFrequency = false, KeepClanChannel = false } }
			expect(brief(RadioLedger.onDeath(ledger, cfg, 1))).toEqual({ "TransmitStopped:" .. F_MIL .. ":Death" })
			expect(RadioLedger.keysOf(ledger, 1)).toEqual({ F_MIL })
		end)

		t.test(
			"KeepFrequency = false 면 맞춘 주파수에서 나가고(Left Death) 대상이 클랜 채널로 넘어간다",
			function()
				local ledger = fresh()
				withBoth(ledger, 1)
				RadioLedger.beginTransmit(ledger, 1, 5)
				local cfg = { Death = { KeepFrequency = false, KeepClanChannel = true } }
				expect(brief(RadioLedger.onDeath(ledger, cfg, 1))).toEqual({
					"Left:F300:Death",
					"TransmitStopped:F300:Death",
					"Target:" .. CLAN_KEY .. ":nil",
				})
			end
		)

		t.test(
			"KeepClanChannel = false 면 클랜 채널에서 나가고, 클랜 채널로 송신 중이면 Death 로 끊긴다",
			function()
				local ledger = fresh()
				withBoth(ledger, 1)
				RadioLedger.setTarget(ledger, 1, "Clan")
				RadioLedger.beginTransmit(ledger, 1, 5)
				local cfg = { Death = { KeepFrequency = true, KeepClanChannel = false } }
				expect(brief(RadioLedger.onDeath(ledger, cfg, 1))).toEqual({
					"Left:" .. CLAN_KEY .. ":Death",
					"TransmitStopped:" .. CLAN_KEY .. ":Death",
					"Target:F300:nil",
				})
			end
		)
	end)

	t.describe("beginTransmit·endTransmit", function()
		t.test(
			"대상이 없으면 (false, nil) · 있으면 (true, 키)이고 시작 시각을 기록한다",
			function()
				local ledger = fresh()
				civ(ledger, 1)
				local ok, key = RadioLedger.beginTransmit(ledger, 1, 10)
				expect(ok).toBe(false)
				expect(key).toBeNil()
				expect(RadioLedger.beginTransmit(ledger, 99, 10)).toBe(false)
				RadioLedger.tune(ledger, 1, 300)
				ok, key = RadioLedger.beginTransmit(ledger, 1, 10)
				expect(ok).toBe(true)
				expect(key).toBe("F300")
				expect(RadioLedger.isTransmitting(ledger, 1)).toBe(true)
				expect(RadioLedger.get(ledger, 1).TransmitSince).toBe(10)
			end
		)

		t.test("이미 송신 중이면 (true, 키) 이고 시작 시각은 그대로(멱등)", function()
			local ledger = fresh()
			civ(ledger, 1)
			RadioLedger.tune(ledger, 1, 300)
			RadioLedger.beginTransmit(ledger, 1, 10)
			local ok, key = RadioLedger.beginTransmit(ledger, 1, 99)
			expect(ok).toBe(true)
			expect(key).toBe("F300")
			expect(RadioLedger.get(ledger, 1).TransmitSince).toBe(10)
			expect(function()
				RadioLedger.beginTransmit(ledger, 1, 0 / 0)
			end).toThrow("now")
		end)

		t.test(
			"endTransmit: 송신 중이 아니면 nil, 아니면 TransmitStopped(사유 그대로)와 상태 정리",
			function()
				local ledger = fresh()
				civ(ledger, 1)
				RadioLedger.tune(ledger, 1, 300)
				expect(RadioLedger.endTransmit(ledger, 1, "Released")).toBeNil()
				expect(RadioLedger.endTransmit(ledger, 99, "Released")).toBeNil()
				RadioLedger.beginTransmit(ledger, 1, 10)
				expect(RadioLedger.endTransmit(ledger, 1, "Released")).toEqual({
					Kind = "TransmitStopped",
					UserId = 1,
					Key = "F300",
					Reason = "Released",
				})
				expect(RadioLedger.isTransmitting(ledger, 1)).toBe(false)
				expect(RadioLedger.get(ledger, 1).TransmitSince).toBeNil()
				expect(RadioLedger.endTransmit(ledger, 1, "Released")).toBeNil()
			end
		)
	end)

	t.describe("remove (서버 이탈)", function()
		t.test("모든 멤버십 Left(Left) → 송신 TransmitStopped(Left) → 사용자 삭제", function()
			local ledger = fresh()
			withBoth(ledger, 1)
			RadioLedger.beginTransmit(ledger, 1, 5)
			local changes = RadioLedger.remove(ledger, 1)
			expect(brief(changes)).toEqual({
				"Left:F300:Left",
				"Left:" .. CLAN_KEY .. ":Left",
				"TransmitStopped:F300:Left",
			})
			expect(RadioLedger.get(ledger, 1)).toBeNil()
			expect(RadioLedger.channelKeys(ledger)).toEqual({})
			expect(RadioLedger.counts(ledger)).toEqual({ Users = 0, Channels = 0, Memberships = 0, Transmitting = 0 })
			expect(RadioLedger.remove(ledger, 1)).toEqual({})
		end)

		t.test("다른 사람의 멤버십은 그대로", function()
			local ledger = fresh()
			civ(ledger, 1)
			civ(ledger, 2)
			RadioLedger.tune(ledger, 1, 300)
			RadioLedger.tune(ledger, 2, 300)
			RadioLedger.remove(ledger, 1)
			expect(RadioLedger.membersOf(ledger, "F300")).toEqual({ 2 })
		end)
	end)

	t.describe("조회", function()
		t.test(
			"transmitters·transmittersOn 은 UserId 오름차순, channelKeys 는 멤버 있는 키만 사전순",
			function()
				local ledger = fresh()
				for _, id in { 30, 10, 20 } do
					civ(ledger, id)
				end
				RadioLedger.tune(ledger, 30, 300)
				RadioLedger.tune(ledger, 10, 300)
				RadioLedger.tune(ledger, 20, 200)
				RadioLedger.beginTransmit(ledger, 30, 3)
				RadioLedger.beginTransmit(ledger, 10, 1)
				RadioLedger.beginTransmit(ledger, 20, 2)
				expect(RadioLedger.transmitters(ledger)).toEqual({
					{ UserId = 10, Key = "F300", Since = 1 },
					{ UserId = 20, Key = "F200", Since = 2 },
					{ UserId = 30, Key = "F300", Since = 3 },
				})
				expect(RadioLedger.transmittersOn(ledger, "F300")).toEqual({ 10, 30 })
				expect(RadioLedger.transmittersOn(ledger, "F999")).toEqual({})
				expect(RadioLedger.channelKeys(ledger)).toEqual({ "F200", "F300" })
				RadioLedger.tune(ledger, 20, nil)
				expect(RadioLedger.channelKeys(ledger)).toEqual({ "F300" })
				expect(RadioLedger.counts(ledger)).toEqual({
					Users = 3,
					Channels = 1,
					Memberships = 2,
					Transmitting = 2,
				})
			end
		)

		t.test(
			"get 은 복사본이라 고쳐도 장부가 바뀌지 않고, 없는 사용자는 조회가 비어 있다",
			function()
				local ledger = fresh()
				civ(ledger, 1)
				RadioLedger.tune(ledger, 1, 300)
				local copy = RadioLedger.get(ledger, 1)
				copy.Frequency = 999
				expect(RadioLedger.get(ledger, 1).Frequency).toBe(300)
				expect(RadioLedger.keysOf(ledger, 99)).toEqual({})
				expect(RadioLedger.targetKeyOf(ledger, 99)).toBeNil()
				expect(RadioLedger.isTransmitting(ledger, 99)).toBe(false)
				expect(RadioLedger.membersOf(ledger, "F1")).toEqual({})
				expect(RadioLedger.memberCount(ledger, "F1")).toBe(0)
			end
		)
	end)

	t.describe("불변식(무작위 연산열, 고정 시드)", function()
		-- 장부의 색인(Members)이 사용자 상태와 일치하는지, 송신은 항상 대상 키와 같은지, 사람당 주파수 ≤ 1·클랜 채널 ≤ 1 인지 확인한다
		local function verify(ledger)
			local expectedMembers = {}
			for userId, state in ledger.Users do
				local keys = RadioLedger.keysOf(ledger, userId)
				expect(#keys <= 2).toBe(true)
				for _, key in keys do
					expectedMembers[key] = expectedMembers[key] or {}
					expectedMembers[key][userId] = true
				end
				if state.TransmitKey ~= nil then
					expect(state.TransmitKey).toBe(RadioLedger.targetKeyOf(ledger, userId))
					expect(state.TransmitSince).never.toBeNil()
				end
				if state.Target ~= nil then
					expect(RadioLedger.targetKeyOf(ledger, userId)).never.toBeNil()
				else
					expect(#keys).toBe(0)
				end
				expect(state.FrequencyFixed == (state.Faction == "Military" and state.Frequency ~= nil)).toBe(true)
			end
			for key, members in ledger.Members do
				for userId in members do
					expect(expectedMembers[key] ~= nil and expectedMembers[key][userId] == true).toBe(true)
				end
			end
			for key, members in expectedMembers do
				for userId in members do
					expect(ledger.Members[key] ~= nil and ledger.Members[key][userId] == true).toBe(true)
				end
			end
		end

		t.test(
			"4 명이 진영·주파수·클랜·대상·송신·사망·이탈을 무작위로 섞어도 색인이 어긋나지 않는다",
			function()
				local ledger = fresh()
				local seed = 12345
				local function rand(n)
					seed = (seed * 1103515245 + 12345) % 2147483648
					return seed % n + 1
				end
				local factions = { "Military", "Civilian", "Monster", false }
				local clans = { { "ClanA", { "Ch1", "Ch2" } }, { "ClanB", { "Ch1" } } }
				for _ = 1, 600 do
					local userId = rand(4)
					local op = rand(10)
					if op == 1 then
						local faction = factions[rand(#factions)]
						RadioLedger.setFaction(ledger, Radio, Access, userId, faction or nil)
					elseif op == 2 or op == 3 then
						RadioLedger.tune(ledger, userId, ({ 300, 301, 302, false })[rand(4)] or nil)
					elseif op == 4 then
						local clan = clans[rand(#clans)]
						RadioLedger.joinClan(ledger, userId, clan[1], clan[2][rand(#clan[2])])
					elseif op == 5 then
						local clan = clans[rand(#clans)]
						RadioLedger.syncClan(
							ledger,
							userId,
							({ "ClanA", "ClanB", false })[rand(3)] or nil,
							rand(2) == 1 and clan[2] or {}
						)
					elseif op == 6 then
						RadioLedger.setTarget(ledger, userId, ({ "Frequency", "Clan" })[rand(2)])
					elseif op == 7 then
						RadioLedger.beginTransmit(ledger, userId, rand(1000))
					elseif op == 8 then
						RadioLedger.endTransmit(ledger, userId, "Released")
					elseif op == 9 then
						RadioLedger.onDeath(
							ledger,
							rand(2) == 1 and Radio or { Death = { KeepFrequency = false, KeepClanChannel = false } },
							userId
						)
					else
						RadioLedger.remove(ledger, userId)
					end
					verify(ledger)
				end
			end
		)
	end)
end
