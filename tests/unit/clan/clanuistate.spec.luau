--!nonstrict
-- Logic/ClanUiState 의 스펙: 진영 탭·현재 진영 강조, 슬롯 모드(Loading/Verifying/Member/NoClan), 버튼 활성화, 삭제 확인 단계, 무전 채널 구역, 결과 코드 → 한국어.
-- 계약: docs/stages/stage-2b.md §3.8, §9.2 (클랜 화면). 문구·한도는 실제 Config(Strings.Clan, Clan)에서 읽는다.
return function(t)
	local expect = t.expect
	local ClanUiState = t.load("shared/Logic/ClanUiState")
	local ClanRules = t.load("shared/Logic/ClanRules")
	local Names = t.load("shared/Names")
	local Strings = t.load("shared/Config/Strings")
	local Cfg = t.load("shared/Config/Clan")
	Cfg.SubchannelsEnabled = true -- 구 하위 채널 UI 순수 규칙 호환. 실제 설정은 clan_coordination에서 별도 검사.

	local CIVILIAN, MILITARY, MONSTER = Names.Faction.Civilian, Names.Faction.Military, Names.Faction.Monster
	local FACTIONS = { CIVILIAN, MILITARY, MONSTER }
	local S = Strings.Clan

	-- 오버라이드에서 "값 없음(nil)" 을 나타내는 표식(표 순회는 nil 값을 건너뛰므로)
	local NIL = {}

	local function entry(clanId, name, members, online, full)
		return { ClanId = clanId, Name = name, MemberCount = members, OnlineCount = online, Full = full == true }
	end

	local function channels(count)
		local out = {}
		for index = 1, count do
			table.insert(out, { Id = "Ch" .. index, Name = "채널" .. index })
		end
		return out
	end

	-- 서버가 보내는 상태(ClientState). 슬롯은 시험이 faction 별로 채운다.
	local function stateOf(slots, lists)
		return { Seq = 1, Slots = slots or {}, Lists = lists or { Civilian = {}, Military = {}, Monster = {} } }
	end

	local function memberSlot(extra)
		local slot = {
			ClanId = "Clan_x",
			Verified = true,
			Name = "붉은달",
			MemberCount = 7,
			IsOwner = false,
			ChannelsSupported = true,
			CanManageChannels = false,
			Channels = {},
		}
		for key, value in extra or {} do
			slot[key] = if value == NIL then nil else value
		end
		return slot
	end

	local function args(overrides)
		local a = {
			Strings = Strings,
			Cfg = Cfg,
			State = stateOf(),
			Factions = FACTIONS,
			CurrentFaction = CIVILIAN,
			SelectedFaction = nil,
			ConfirmingDelete = false,
			Busy = false,
			CreateInput = "",
			JoinInput = "",
			ChannelInput = "",
		}
		for key, value in overrides or {} do
			a[key] = if value == NIL then nil else value
		end
		return a
	end

	local function panelOf(overrides)
		return ClanUiState.compute(args(overrides)).Panel
	end

	local function member(extra, overrides)
		local o = overrides or {}
		o.State = stateOf({ [CIVILIAN] = memberSlot(extra) })
		return panelOf(o)
	end

	t.describe("순수성", function()
		t.test(
			"require·Roblox 전역을 쓰지 않는다(Lune 에서 그대로 시험 가능한 순수 모듈)",
			function()
				local source = t.readFile("src/shared/Logic/ClanUiState.luau")
				expect(string.find(source, "require%(") == nil).toBe(true)
				for _, banned in { "game:", "Instance%.new", "Enum%.", "task%." } do
					expect(string.find(source, banned) == nil).toBe(true)
				end
			end
		)

		t.test("입력(Args·State)을 바꾸지 않는다", function()
			local a = args({ State = stateOf({ [CIVILIAN] = memberSlot({ IsOwner = true, Channels = channels(2) }) }) })
			local before = #a.State.Slots[CIVILIAN].Channels
			ClanUiState.compute(a)
			expect(#a.State.Slots[CIVILIAN].Channels).toBe(before)
			expect(#a.Factions).toBe(3)
		end)
	end)

	t.describe("isBlank / resolveSelected", function()
		t.test(
			"입력이 비었거나 공백뿐이거나 문자열이 아니면 비어 있다(사전 검사는 이것뿐)",
			function()
				for _, blank in { "", " ", "   \t\n ", false, 5, {} } do
					expect(ClanUiState.isBlank(blank)).toBe(true)
				end
				expect(ClanUiState.isBlank(nil)).toBe(true)
				for _, filled in { "a", " a ", "한", "-", "12" } do
					expect(ClanUiState.isBlank(filled)).toBe(false)
				end
			end
		)

		t.test(
			"선택 탭: 목록에 있는 선택 > 현재 진영 > 첫 번째(목록에 없는 값은 건너뜀)",
			function()
				expect(ClanUiState.resolveSelected(FACTIONS, MILITARY, CIVILIAN)).toBe(CIVILIAN)
				expect(ClanUiState.resolveSelected(FACTIONS, MILITARY, nil)).toBe(MILITARY)
				expect(ClanUiState.resolveSelected(FACTIONS, nil, nil)).toBe(CIVILIAN)
				expect(ClanUiState.resolveSelected(FACTIONS, MILITARY, "Elf")).toBe(MILITARY)
				expect(ClanUiState.resolveSelected(FACTIONS, "Elf", "Dwarf")).toBe(CIVILIAN)
				expect(ClanUiState.resolveSelected({}, nil, nil)).toBe("")
			end
		)
	end)

	t.describe("결과 코드 → 한국어", function()
		t.test(
			"ClanRules.Code 의 모든 코드와 Throttled 는 Strings.Clan.Result 의 문구를 돌려준다",
			function()
				local seen = 0
				for code in ClanRules.Code do
					local text = ClanUiState.messageFor(Strings, code)
					expect(text).toBe(S.Result[code])
					expect(#text).toBeGreaterThan(0)
					seen += 1
				end
				expect(seen).toBeGreaterThan(20)
				expect(ClanUiState.messageFor(Strings, ClanUiState.THROTTLED)).toBe(S.Result.Throttled)
			end
		)

		t.test("모르는 코드·문자열이 아닌 값은 Invalid 문구(오류를 내지 않는다)", function()
			for _, unknown in { "엉터리", "", 5, {} } do
				expect(ClanUiState.messageFor(Strings, unknown)).toBe(S.Result.Invalid)
			end
			expect(ClanUiState.messageFor(Strings, nil)).toBe(S.Result.Invalid)
			expect(ClanUiState.messageFor({}, "Ok")).toBe("") -- 문구 표가 비어도 멈추지 않는다
		end)
	end)

	t.describe("진영 탭·현재 진영 강조", function()
		t.test("탭은 넘긴 순서대로 3개이고 이름은 Strings.Faction 이다", function()
			local tabs = ClanUiState.compute(args()).Tabs
			expect(#tabs).toBe(3)
			for index, faction in FACTIONS do
				expect(tabs[index].Faction).toBe(faction)
				expect(tabs[index].Label).toBe(Strings.Faction[faction])
			end
		end)

		t.test(
			"현재 진영 탭만 IsCurrent + 표시 문구(CurrentMarker), 선택 탭은 따로 표시된다",
			function()
				local tabs = ClanUiState.compute(args({ CurrentFaction = MILITARY, SelectedFaction = MONSTER })).Tabs
				for _, tab in tabs do
					expect(tab.IsCurrent).toBe(tab.Faction == MILITARY)
					expect(tab.IsSelected).toBe(tab.Faction == MONSTER)
					expect(tab.MarkerText).toBe(if tab.IsCurrent then S.CurrentMarker else "")
				end
			end
		)

		t.test(
			"선택하지 않으면 현재 진영 탭이 선택되고, 진영이 없으면(nil) 강조 없이 첫 탭이 선택된다",
			function()
				local following = ClanUiState.compute(args({ CurrentFaction = MILITARY })).Tabs
				expect(following[2].IsSelected).toBe(true)
				expect(following[1].IsSelected).toBe(false)
				local none = ClanUiState.compute(args({ CurrentFaction = NIL })).Tabs
				expect(none[1].IsSelected).toBe(true)
				for _, tab in none do
					expect(tab.IsCurrent).toBe(false)
					expect(tab.MarkerText).toBe("")
				end
			end
		)

		t.test("제목·닫기·열기 문구는 Strings.Clan 이다", function()
			local model = ClanUiState.compute(args())
			expect(model.Title).toBe(S.Title)
			expect(model.CloseText).toBe(S.Close)
			expect(model.OpenText).toBe(S.OpenButton)
		end)
	end)

	t.describe("패널 모드", function()
		t.test(
			"상태를 아직 못 받았으면 Loading: 안내만 보이고 어떤 구역·버튼도 없다",
			function()
				local panel = panelOf({ State = NIL, CreateInput = "클랜", JoinInput = "클랜" })
				expect(panel.Mode).toBe("Loading")
				expect(panel.StatusText).toBe(S.Loading)
				for _, key in
					{
						"LeaveVisible",
						"DeleteVisible",
						"CreateVisible",
						"JoinVisible",
						"ListVisible",
						"ChannelsVisible",
						"ChannelAddVisible",
						"CreateEnabled",
						"JoinEnabled",
						"LeaveEnabled",
					}
				do
					expect(panel[key]).toBe(false)
				end
				-- 탭은 상태 없이도 보인다
				expect(#ClanUiState.compute(args({ State = NIL })).Tabs).toBe(3)
			end
		)

		t.test(
			"슬롯이 있는데 Verified 가 false 면 Verifying: 안내만, 모든 버튼 숨김·비활성(포인터 대조 중)",
			function()
				local panel = panelOf({
					State = stateOf({ [CIVILIAN] = { ClanId = "Clan_x", Verified = false } }),
					CreateInput = "클랜",
				})
				expect(panel.Mode).toBe("Verifying")
				expect(panel.StatusText).toBe(S.Verifying)
				for _, key in
					{
						"LeaveVisible",
						"LeaveEnabled",
						"DeleteVisible",
						"DeleteEnabled",
						"CreateVisible",
						"CreateEnabled",
						"JoinVisible",
						"JoinEnabled",
						"ListVisible",
						"ChannelsVisible",
						"ChannelAddVisible",
					}
				do
					expect(panel[key]).toBe(false)
				end
				expect(#panel.ListRows).toBe(0)
				expect(panel.ClanName).toBe("") -- 검증 전에는 이름을 모른다
			end
		)

		t.test(
			"슬롯이 없으면 NoClan: 가입·만들기·목록과 안내 문구, 멤버 구역은 없다",
			function()
				local panel = panelOf()
				expect(panel.Mode).toBe("NoClan")
				expect(panel.StatusText).toBe(S.NoClan)
				expect(panel.CreateVisible).toBe(true)
				expect(panel.JoinVisible).toBe(true)
				expect(panel.ListVisible).toBe(true)
				expect(panel.LeaveVisible).toBe(false)
				expect(panel.DeleteVisible).toBe(false)
				expect(panel.ChannelsVisible).toBe(false)
				expect(panel.NameHintText).toBe(string.format(S.NameHint, Cfg.Name.MinLength, Cfg.Name.MaxLength))
			end
		)

		t.test(
			"슬롯이 있고 검증됐으면 Member: 클랜 이름·멤버 수(Config 최대)·역할·탈퇴",
			function()
				local panel = member()
				expect(panel.Mode).toBe("Member")
				expect(panel.StatusText).toBe("")
				expect(panel.ClanName).toBe("붉은달")
				expect(panel.MemberText).toBe(string.format(S.MemberCount, 7, Cfg.MaxMembers))
				expect(panel.RoleText).toBe(S.MemberBadge)
				expect(panel.IsOwner).toBe(false)
				expect(panel.LeaveVisible).toBe(true)
				expect(panel.LeaveEnabled).toBe(true)
				expect(panel.CreateVisible).toBe(false)
				expect(panel.JoinVisible).toBe(false)
				expect(panel.ListVisible).toBe(false)
			end
		)

		t.test(
			"슬롯은 진영마다 따로다: 현재 진영과 무관하게 선택한 탭의 슬롯을 본다",
			function()
				local state = stateOf({ [CIVILIAN] = memberSlot() })
				-- 현재 진영이 괴수여도 민간인 탭을 고르면 그 클랜이 보이고, 군대 탭은 클랜이 없다
				expect(panelOf({ State = state, CurrentFaction = MONSTER, SelectedFaction = CIVILIAN }).Mode).toBe(
					"Member"
				)
				expect(panelOf({ State = state, CurrentFaction = MONSTER, SelectedFaction = MILITARY }).Mode).toBe(
					"NoClan"
				)
				-- 선택이 없으면 현재 진영의 슬롯
				expect(panelOf({ State = state, CurrentFaction = CIVILIAN }).Mode).toBe("Member")
				expect(panelOf({ State = state, CurrentFaction = MONSTER }).Mode).toBe("NoClan")
				expect(panelOf({ State = state, CurrentFaction = MONSTER }).Faction).toBe(MONSTER)
			end
		)
	end)

	t.describe("클랜 만들기·이름으로 가입 버튼", function()
		t.test(
			"입력이 비어 있거나 공백뿐이면 비활성, 글자가 있으면 활성(길이·문자 규칙은 서버가 판정)",
			function()
				for _, blank in { "", "   " } do
					local panel = panelOf({ CreateInput = blank, JoinInput = blank })
					expect(panel.CreateEnabled).toBe(false)
					expect(panel.JoinEnabled).toBe(false)
				end
				local panel = panelOf({ CreateInput = "가", JoinInput = "x" }) -- 최소 길이 미만이어도 서버가 판정한다
				expect(panel.CreateEnabled).toBe(true)
				expect(panel.JoinEnabled).toBe(true)
			end
		)

		t.test("만들기 입력과 가입 입력은 서로 영향을 주지 않는다", function()
			local onlyCreate = panelOf({ CreateInput = "붉은달", JoinInput = "" })
			expect(onlyCreate.CreateEnabled).toBe(true)
			expect(onlyCreate.JoinEnabled).toBe(false)
			local onlyJoin = panelOf({ CreateInput = "", JoinInput = "붉은달" })
			expect(onlyJoin.CreateEnabled).toBe(false)
			expect(onlyJoin.JoinEnabled).toBe(true)
		end)

		t.test(
			"요청 중(Busy)이면 입력이 있어도 만들기·가입·목록 가입 버튼이 모두 잠긴다",
			function()
				local state = stateOf(
					{},
					{ Civilian = { entry("Clan_a", "가나다", 3, 1) }, Military = {}, Monster = {} }
				)
				local panel =
					panelOf({ State = state, CreateInput = "붉은달", JoinInput = "붉은달", Busy = true })
				expect(panel.CreateEnabled).toBe(false)
				expect(panel.JoinEnabled).toBe(false)
				expect(panel.ListRows[1].ButtonEnabled).toBe(false)
			end
		)
	end)

	t.describe("이 서버의 클랜 목록", function()
		t.test(
			"행은 서버가 준 순서대로, 이름·인원 문구(멤버/최대/접속)·가입 버튼",
			function()
				local state = stateOf({}, {
					Civilian = { entry("Clan_a", "가나다", 3, 2), entry("Clan_b", "라마바", 10, 0) },
					Military = {},
					Monster = {},
				})
				local rows = panelOf({ State = state }).ListRows
				expect(#rows).toBe(2)
				expect(rows[1].ClanId).toBe("Clan_a")
				expect(rows[1].Name).toBe("가나다")
				expect(rows[1].DetailText).toBe(string.format(S.ListMembers, 3, Cfg.MaxMembers, 2))
				expect(rows[1].ButtonText).toBe(S.JoinButton)
				expect(rows[1].ButtonEnabled).toBe(true)
				expect(rows[2].ClanId).toBe("Clan_b")
				expect(panelOf({ State = state }).ListEmptyText).toBe("")
			end
		)

		t.test("가득 찬 클랜(Full)은 가입 버튼이 비활성이고 문구가 '가득 참' 이다", function()
			local state = stateOf({}, {
				Civilian = {
					entry("Clan_a", "가나다", Cfg.MaxMembers, 1, true),
					entry("Clan_b", "라마바", Cfg.MaxMembers - 1, 1),
				},
				Military = {},
				Monster = {},
			})
			local rows = panelOf({ State = state }).ListRows
			expect(rows[1].ButtonText).toBe(S.ListFull)
			expect(rows[1].ButtonEnabled).toBe(false)
			expect(rows[2].ButtonText).toBe(S.JoinButton)
			expect(rows[2].ButtonEnabled).toBe(true)
		end)

		t.test("목록이 비면 안내 문구, 목록은 선택한 진영의 것만 보인다", function()
			expect(panelOf().ListEmptyText).toBe(S.ListEmpty)
			local state = stateOf({}, {
				Civilian = { entry("Clan_a", "가나다", 3, 1) },
				Military = { entry("Clan_m", "군대팀", 2, 1) },
				Monster = {},
			})
			expect(panelOf({ State = state, SelectedFaction = MILITARY }).ListRows[1].ClanId).toBe("Clan_m")
			expect(#panelOf({ State = state, SelectedFaction = MONSTER }).ListRows).toBe(0)
		end)
	end)

	t.describe("탈퇴·삭제(확인 단계)", function()
		t.test("클랜장만 삭제 버튼이 보인다(멤버에게는 숨김·비활성)", function()
			local owner = member({ IsOwner = true })
			expect(owner.DeleteVisible).toBe(true)
			expect(owner.DeleteEnabled).toBe(true)
			expect(owner.RoleText).toBe(S.OwnerBadge)
			expect(owner.IsOwner).toBe(true)
			local plain = member({ IsOwner = false })
			expect(plain.DeleteVisible).toBe(false)
			expect(plain.DeleteEnabled).toBe(false)
			expect(plain.LeaveVisible).toBe(true) -- 클랜장이 아니어도 탈퇴는 자유
		end)

		t.test(
			"삭제 버튼 문구: 평소 Delete, 확인 단계면 DeleteConfirm(두 번째 누름이 확정)",
			function()
				expect(member({ IsOwner = true }, { ConfirmingDelete = false }).DeleteText).toBe(S.Delete)
				expect(member({ IsOwner = true }, { ConfirmingDelete = true }).DeleteText).toBe(S.DeleteConfirm)
				expect(S.DeleteConfirm).never.toBe(S.Delete)
			end
		)

		t.test("클랜장이 아니면 확인 단계 값이 와도 삭제 문구는 바뀌지 않는다", function()
			expect(member({ IsOwner = false }, { ConfirmingDelete = true }).DeleteText).toBe(S.Delete)
		end)

		t.test("요청 중(Busy)이면 탈퇴·삭제가 잠긴다", function()
			local panel = member({ IsOwner = true }, { Busy = true })
			expect(panel.LeaveEnabled).toBe(false)
			expect(panel.DeleteEnabled).toBe(false)
			expect(panel.LeaveVisible).toBe(true) -- 숨기지는 않는다(깜박임 방지)
			expect(panel.DeleteVisible).toBe(true)
		end)
	end)

	t.describe("무전 하위 채널 구역", function()
		t.test(
			"민간인·군대 클랜(ChannelsSupported)만 채널 구역이 보이고 괴수 클랜은 지원 안 함 안내",
			function()
				local supported = member({ ChannelsSupported = true })
				expect(supported.ChannelsVisible).toBe(true)
				expect(supported.ChannelsNotSupportedText).toBe("")
				local unsupported = member({ ChannelsSupported = false, Channels = {} })
				expect(unsupported.ChannelsVisible).toBe(false)
				expect(unsupported.ChannelsNotSupportedText).toBe(S.ChannelNotSupported)
				expect(unsupported.ChannelAddVisible).toBe(false)
				expect(#unsupported.ChannelRows).toBe(0)
				-- 값이 없으면(구 서버) 지원하지 않는 것으로 본다
				expect(member({ ChannelsSupported = NIL }).ChannelsVisible).toBe(false)
			end
		)

		t.test("채널 행은 생성 순서대로, 개수 문구는 현재/최대(Config.MaxChannels)", function()
			local panel = member({ CanManageChannels = true, Channels = channels(3) })
			expect(#panel.ChannelRows).toBe(3)
			expect(panel.ChannelRows[1].ChannelId).toBe("Ch1")
			expect(panel.ChannelRows[3].Name).toBe("채널3")
			expect(panel.ChannelsCountText).toBe(string.format(S.ChannelsCount, 3, Cfg.MaxChannels))
			expect(panel.ChannelsEmptyText).toBe("")
			local empty = member({ CanManageChannels = true, Channels = {} })
			expect(empty.ChannelsEmptyText).toBe(S.ChannelsEmpty)
			expect(empty.ChannelsCountText).toBe(string.format(S.ChannelsCount, 0, Cfg.MaxChannels))
		end)

		t.test("채널 추가·삭제는 CanManageChannels 일 때만(멤버는 목록만 본다)", function()
			local manager = member({ CanManageChannels = true, Channels = channels(1) })
			expect(manager.ChannelAddVisible).toBe(true)
			expect(manager.ChannelRows[1].CanDelete).toBe(true)
			expect(manager.ChannelRows[1].DeleteEnabled).toBe(true)
			local viewer = member({ CanManageChannels = false, Channels = channels(1) }, { ChannelInput = "새채널" })
			expect(viewer.ChannelAddVisible).toBe(false)
			expect(viewer.ChannelAddEnabled).toBe(false)
			expect(viewer.ChannelRows[1].CanDelete).toBe(false)
			expect(viewer.ChannelRows[1].DeleteEnabled).toBe(false)
		end)

		t.test(
			"채널 추가 버튼: 입력이 비면 비활성, 요청 중이면 비활성, 채널 수가 상한에 닿으면 비활성",
			function()
				local function add(count, input, busy)
					return member(
						{ CanManageChannels = true, Channels = channels(count) },
						{ ChannelInput = input, Busy = busy }
					).ChannelAddEnabled
				end
				expect(add(1, "새채널", false)).toBe(true)
				expect(add(1, "", false)).toBe(false)
				expect(add(1, "   ", false)).toBe(false)
				expect(add(1, "새채널", true)).toBe(false)
				-- 경계: 상한 - 1 개까지는 추가 가능, 상한이면 불가
				expect(add(Cfg.MaxChannels - 1, "새채널", false)).toBe(true)
				expect(add(Cfg.MaxChannels, "새채널", false)).toBe(false)
			end
		)

		t.test("요청 중이면 채널 삭제 버튼도 잠긴다", function()
			local panel = member({ CanManageChannels = true, Channels = channels(2) }, { Busy = true })
			for _, row in panel.ChannelRows do
				expect(row.CanDelete).toBe(true)
				expect(row.DeleteEnabled).toBe(false)
			end
		end)
	end)

	t.describe("서버 값이 깨져도(표시 전용) 화면 계산은 멈추지 않는다", function()
		t.test(
			"Slots/Lists/Channels 의 형식이 틀리거나 필드가 빠져도 오류 없이 계산한다",
			function()
				local garbage = {
					{},
					{ Slots = "엉터리", Lists = 5 },
					{ Slots = { [CIVILIAN] = "엉터리" }, Lists = { [CIVILIAN] = "엉터리" } },
					{ Slots = { [CIVILIAN] = { Verified = true } }, Lists = {} },
					{
						Slots = {
							[CIVILIAN] = memberSlot({
								Name = 5,
								MemberCount = "x",
								Channels = { 1, { Id = 5 }, { Id = "Ch1" } },
							}),
						},
					},
					{
						Slots = {},
						Lists = { [CIVILIAN] = { 5, {}, { ClanId = "Clan_a", Name = false, MemberCount = 0 / 0 } } },
					},
				}
				for _, state in garbage do
					local model = ClanUiState.compute(args({ State = state }))
					expect(#model.Tabs).toBe(3)
					expect(model.Panel.Mode).toBeType("string")
				end
				-- 이름이 문자열이 아니면 빈 이름, 채널 ID 가 문자열이 아닌 행은 버린다
				local panel = ClanUiState.compute(args({
					State = {
						Slots = {
							[CIVILIAN] = memberSlot({
								Name = 5,
								Channels = { 1, { Id = 5 }, { Id = "Ch1", Name = "가" } },
							}),
						},
						Lists = {},
					},
				})).Panel
				expect(panel.ClanName).toBe("")
				expect(#panel.ChannelRows).toBe(1)
			end
		)

		t.test(
			"문구 표가 불완전해도(문자열 누락·잘못된 형식) 오류 없이 빈 문구가 된다",
			function()
				local model = ClanUiState.compute(args({
					Strings = { Clan = { MemberCount = "%d/%d/%d" } },
					State = stateOf({ [CIVILIAN] = memberSlot() }),
				}))
				expect(model.Panel.MemberText).toBe("") -- 형식 오류는 빈 문자열
				expect(model.Title).toBe("")
				expect(model.Tabs[1].Label).toBe(CIVILIAN) -- 이름 문구가 없으면 진영 식별자
			end
		)
	end)
end
