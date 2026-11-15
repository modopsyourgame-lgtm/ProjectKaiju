--!nonstrict
-- 클랜 클라이언트(Controllers/ClanController + Ui/ClanView) 시뮬레이션 스펙.
-- Roblox GUI 연결부라서 tests/support/ClientWorld 의 가짜 Roblox 세계(Instance·GUI·Enum·task·Net·가짜 시계)에서 진짜 소스를 실행한다.
-- 확인: 상태 수신(Seq 병합·재시도·구독 먼저), 화면 구성·안전 영역·상점 버튼 아래 쌓기, 요청·응답 메시지, 이름은 버튼에서만 전송,
--       삭제 확인 단계, 중복 클릭 잠금, nil 응답 = Throttled, 서버 값이 와야 화면 변경, PC·모바일 배율, teardown.
-- 못 하는 것: 실제 렌더링·터치·복제 타이밍 → PROGRESS.md 의 "사용자 직접 확인 목록". 계약: docs/stages/stage-2b.md §3.8, §5, §6.
local ClientWorld = require("../../support/ClientWorld")

return function(t)
	local expect = t.expect
	local Names = t.load("shared/Names")
	local Strings = t.load("shared/Config/Strings")
	local ClanRules = t.load("shared/Logic/ClanRules")
	local TableUtil = t.load("shared/Util/TableUtil")

	local R = Names.Remote
	local GET_STATE, STATE_CHANGED = R.ClanGetState, R.ClanStateChanged
	local CREATE, JOIN, JOIN_BY_NAME, LEAVE, DELETE =
		R.ClanCreate, R.ClanJoin, R.ClanJoinByName, R.ClanLeave, R.ClanDelete
	local ADD_CHANNEL, REMOVE_CHANNEL = R.ClanAddChannel, R.ClanRemoveChannel
	local PENDING = ClientWorld.PENDING
	local GUI = "Clan"
	local S = Strings.Clan
	local CIVILIAN, MILITARY, MONSTER = Names.Faction.Civilian, Names.Faction.Military, Names.Faction.Monster

	local SCREENS = {
		{ name = "휴대폰 세로 360x640", touch = true, size = { 360, 640 } },
		{ name = "휴대폰 가로 667x375", touch = true, size = { 667, 375 } },
		{ name = "PC 1280x720", touch = false, size = { 1280, 720 } },
		{ name = "PC 1920x1080", touch = false, size = { 1920, 1080 } },
	}

	-- 서버가 보내는 상태(ClientState). slots: 진영 → SlotInfo, lists: 진영 → ListEntry[]
	local function stateOf(seq, slots, lists)
		local state = { Seq = seq, Slots = slots or {}, Lists = { Civilian = {}, Military = {}, Monster = {} } }
		for faction, list in lists or {} do
			state.Lists[faction] = list
		end
		return state
	end

	local function slotOf(extra)
		local slot = {
			ClanId = "Clan_x",
			Verified = true,
			Name = "붉은달",
			MemberCount = 4,
			IsOwner = false,
			ChannelsSupported = true,
			CanManageChannels = false,
			Channels = {},
		}
		for key, value in extra or {} do
			slot[key] = value
		end
		return slot
	end

	local function entry(clanId, name, members, online, full)
		return { ClanId = clanId, Name = name, MemberCount = members, OnlineCount = online, Full = full == true }
	end

	local function channelsOf(count)
		local out = {}
		for index = 1, count do
			table.insert(out, { Id = "Ch" .. index, Name = "채널" .. index })
		end
		return out
	end

	local function buildWorld(opts)
		opts = opts or {}
		local world = ClientWorld.new({
			controllers = { "ClanController" },
			screen = opts.screen,
			touchOnly = opts.touchOnly,
			noPlayerGui = opts.noPlayerGui,
			config = function(config)
				if opts.config then
					opts.config(config)
				end
				config.Clan.SubchannelsEnabled = true
			end, -- 구 하위 채널 UI 호환 검사
		})
		world.clanState = opts.state or stateOf(1)
		world.server[GET_STATE] = function()
			return TableUtil.deepCopy(world.clanState)
		end
		for _, remote in { CREATE, JOIN, JOIN_BY_NAME, LEAVE, DELETE, ADD_CHANNEL, REMOVE_CHANNEL } do
			world.server[remote] = function()
				return true, "Ok"
			end
		end
		return world
	end

	-- 가짜 스레드에서 처리되지 않은 오류나 전역 warn, 오류 로그가 없어야 한다.
	local function noProblems(world)
		expect(world.errors[1]).toBeNil()
		expect(world.warns[1]).toBeNil()
		expect(world.logCount("Error", "")).toBe(0)
	end

	-- 열기 버튼(과 그 틀 Hud)은 상점 모달 뒤로 가도록 별도 ScreenGui("ClanOpen")에 있다
	local HUD_GUI = "ClanOpen"
	local function get(world, path)
		if path == "OpenButton" or path == "Hud" then
			return world.get(HUD_GUI, path)
		end
		return world.get(GUI, path)
	end

	local function visible(world, path)
		return get(world, path).Visible == true
	end

	local function open(world)
		world.click(get(world, "OpenButton"))
	end

	local function click(world, path)
		world.click(get(world, path))
	end

	-- 시작해서 진영을 정하고 패널을 연 세계
	local function ready(opts, faction)
		local world = buildWorld(opts)
		world.boot()
		world.setAttr(Names.Attr.Faction, faction or CIVILIAN)
		open(world)
		return world
	end

	-- 서버가 상태를 보낸다(이벤트). 같은 프레임의 갱신까지 처리한다.
	local function push(world, state)
		world.fire(STATE_CHANGED, state)
	end

	-- 열린 화면에서 패널 안의 구역이 보이는가
	local function sections(world)
		local out = {}
		for _, name in { "Member", "Join", "Create", "List", "Channels" } do
			out[name] = visible(world, name)
		end
		return out
	end

	-- 보이는 구역이 정확히 names 뿐인가
	local function expectSections(world, names)
		local shown = sections(world)
		for _, name in { "Member", "Join", "Create", "List", "Channels" } do
			expect(shown[name]).toBe(table.find(names, name) ~= nil)
		end
	end

	-- 사용자가 입력 칸에 글자를 친다(글자가 바뀔 때마다 변경 신호가 나간다)
	local function typeInto(world, path, text)
		get(world, path).Text = text
		world.flush()
	end

	-- 행 안(후손)의 요소
	local function inner(world, rowName, name)
		for _, descendant in get(world, rowName):GetDescendants() do
			if descendant.Name == name then
				return descendant
			end
		end
		error("행에 없는 요소: " .. rowName .. "." .. name, 2)
	end

	local function message(world)
		return get(world, "Message").Text
	end

	local function uiScaleOf(world)
		return world.gui(GUI):FindFirstChild("UIScale").Scale
	end

	local function listButton(world, clanId)
		return inner(world, "Row_" .. clanId, "Button")
	end

	local function channelButton(world, channelId)
		return inner(world, "Channel_" .. channelId, "Button")
	end

	local function sent(world, remote)
		return world.requestsTo(remote)[1] and world.requestsTo(remote)[1].args
	end

	-- 상태 수신
	t.describe("ClanController: 상태 수신", function()
		t.test("이벤트를 먼저 구독하고 GetState 로 한 번 조회해 보관한다", function()
			local world = buildWorld({ state = stateOf(3, { [CIVILIAN] = slotOf() }) })
			world.init()
			expect(world.controllers.ClanController.Priority).toBe(62)
			expect(#world.requestsTo(GET_STATE)).toBe(0) -- Init 은 서버를 부르지 않는다(대기 금지)
			world.start()
			expect(#world.requestsTo(GET_STATE)).toBe(1)
			expect(world.clientEvents[STATE_CHANGED]:Count()).toBe(1)
			world.setAttr(Names.Attr.Faction, CIVILIAN)
			open(world)
			expect(get(world, "ClanName").Text).toBe("붉은달") -- 조회 응답이 화면에 반영됐다
			noProblems(world)
		end)

		t.test("더 큰 Seq 만 채택하고 같거나 낡은 Seq·형식 불량은 무시", function()
			local world = ready()
			expect(get(world, "Status").Text).toBe(S.NoClan)
			push(world, stateOf(5, { [CIVILIAN] = slotOf({ Name = "다섯" }) }))
			expect(get(world, "ClanName").Text).toBe("다섯")
			local ignored = {
				stateOf(4, { [CIVILIAN] = slotOf({ Name = "넷" }) }),
				stateOf(5, { [CIVILIAN] = slotOf({ Name = "같은번호" }) }),
				{ Seq = 9, Slots = "엉터리", Lists = {} },
				{ Seq = "9", Slots = {}, Lists = {} },
				"엉터리",
			}
			for _, bad in ignored do
				push(world, bad)
			end
			expect(get(world, "ClanName").Text).toBe("다섯")
			push(world, stateOf(6, { [CIVILIAN] = slotOf({ Name = "여섯" }) }))
			expect(get(world, "ClanName").Text).toBe("여섯")
			noProblems(world)
		end)

		t.test("먼저 온 이벤트를 늦게 온 낡은 조회 응답이 덮지 못한다", function()
			local world = buildWorld()
			world.server[GET_STATE] = function()
				return coroutine.yield(PENDING) -- 응답이 느리다
			end
			world.boot()
			world.setAttr(Names.Attr.Faction, CIVILIAN)
			push(world, stateOf(7, { [CIVILIAN] = slotOf({ Name = "새것" }) }))
			world.respond(stateOf(2, { [CIVILIAN] = slotOf({ Name = "낡은것" }) }))
			open(world)
			expect(get(world, "ClanName").Text).toBe("새것")
			noProblems(world)
		end)

		-- 서버가 아직 프로필을 불러오지 못했으면 nil(호출 제한도 응답 없음). 통신 오류·엉터리 응답도 죽지 않고 재시도한다.
		local failures = {
			["nil(로드 전·호출 제한)"] = function()
				return nil
			end,
			["통신 오류"] = function()
				error("통신 오류")
			end,
			["형식이 틀린 응답"] = function()
				return "엉터리"
			end,
		}
		for label, bad in failures do
			t.test("조회 실패(" .. label .. ") 재시도", function()
				local world = buildWorld()
				local calls = 0
				world.server[GET_STATE] = function()
					calls += 1
					return if calls < 3 then bad() else stateOf(1, { [CIVILIAN] = slotOf() })
				end
				world.boot()
				world.setAttr(Names.Attr.Faction, CIVILIAN)
				open(world)
				expect(calls).toBe(1)
				expect(get(world, "Status").Text).toBe(S.Loading) -- 아직 못 받았다
				expect(world.logCount("Warn", "클랜 상태를 받지 못했다")).toBe(1)
				local retry = world.config.Ui.Clan.StateRetrySeconds
				expect(retry).toBeGreaterThan(1) -- 서버 호출 제한(초당 1회)보다 길다
				world.step(retry - 0.5)
				expect(calls).toBe(1)
				world.step(0.6)
				expect(calls).toBe(2)
				world.step(retry + 0.1)
				expect(calls).toBe(3)
				expect(get(world, "ClanName").Text).toBe("붉은달")
				world.step(retry * 3)
				expect(calls).toBe(3) -- 성공하면 더는 조회하지 않는다
				expect(world.logCount("Warn", "클랜 상태를 받지 못했다")).toBe(1) -- 반복 경고 없음
				expect(world.errors[1]).toBeNil()
			end)
		end

		t.test("같은 프레임에 온 여러 변경은 한 번의 갱신으로 합쳐진다", function()
			local world = ready()
			world.flush()
			local before = world.deferCalls
			local signal = world.clientEvents[STATE_CHANGED]
			for seq, name in { [10] = "가", [11] = "나", [12] = "다" } do
				signal:Fire(stateOf(seq, { [CIVILIAN] = slotOf({ Name = name }) }))
			end
			expect(world.deferCalls - before).toBe(1)
			world.flush()
			expect(get(world, "ClanName").Text).toBe("다")
		end)
	end)

	-- 화면 구성·배치
	t.describe("클랜 화면: 구성과 배치", function()
		t.test("PlayerGui 아래 Clan 화면(ResetOnSpawn=false·DisplayOrder·안전 영역)", function()
			local world = buildWorld()
			world.init()
			local gui = world.gui(GUI)
			expect(gui.ClassName).toBe("ScreenGui")
			expect(gui.ResetOnSpawn).toBe(false) -- 캐릭터가 다시 태어나도 남아 있어야 한다
			expect(gui.DisplayOrder).toBe(world.config.Ui.Clan.DisplayOrder)
			expect(gui.ScreenInsets).toBe("ScreenInsets.CoreUISafeInsets")
			-- 상점(45)보다 위, 진영 선택(50)보다 아래
			expect(gui.DisplayOrder).toBeGreaterThan(world.config.Ui.Shop.DisplayOrder)
			expect(gui.DisplayOrder).toBeLessThan(world.config.Ui.FactionSelect.DisplayOrder)
			-- 열기 버튼 전용 화면: 상점 모달(45)보다 아래라서 상점이 열리면 막 뒤로 가려진다(뚫고 나오지 않는다)
			local hudGui = world.gui(HUD_GUI)
			expect(hudGui.ClassName).toBe("ScreenGui")
			expect(hudGui.ResetOnSpawn).toBe(false)
			expect(hudGui.ScreenInsets).toBe("ScreenInsets.CoreUISafeInsets")
			expect(hudGui.DisplayOrder).toBe(world.config.Ui.Clan.OpenButtonDisplayOrder)
			expect(hudGui.DisplayOrder).toBeLessThan(world.config.Ui.Shop.DisplayOrder)
			expect(hudGui.DisplayOrder).toBeGreaterThan(world.config.Ui.PointsHud.DisplayOrder)
			expect(get(world, "OpenButton").Parent).toBe(get(world, "Hud")) -- 버튼 → Hud 틀 → 열기 버튼 전용 화면
			expect(get(world, "Hud").Parent).toBe(hudGui)
			noProblems(world)
		end)

		t.test("진영을 고르기 전에는 열기 버튼·패널이 숨겨져 있다", function()
			local world = buildWorld()
			world.boot()
			expect(visible(world, "OpenButton")).toBe(false)
			expect(visible(world, "Backdrop")).toBe(false)
			world.setAttr(Names.Attr.Faction, MILITARY)
			expect(visible(world, "OpenButton")).toBe(true)
			expect(get(world, "OpenButton").Text).toBe(S.OpenButton)
			expect(visible(world, "Backdrop")).toBe(false) -- 열기를 눌러야 열린다
		end)

		t.test("PlayerGui 가 늦으면 Init 은 기다리지 않고 Start 가 기다린다", function()
			local world = buildWorld({ noPlayerGui = true })
			world.init() -- 대기 금지: 화면이 아직 없어도 오류 없이 끝난다
			world.start()
			world.step(1)
			expect(world.gui(GUI)).toBeNil()
			world.playerGui.Parent = world.player
			world.step(0.5)
			expect(world.gui(GUI)).never.toBeNil()
			expect(#world.requestsTo(GET_STATE)).toBe(1) -- 화면이 생긴 뒤에 조회한다
			noProblems(world)
		end)

		-- 겹침 방지: 클랜 열기 버튼은 같은 Hud 틀 안에서 포인트 알약 → 상점 버튼 → 클랜 버튼 순으로 왼쪽 가운데에 쌓는다.
		-- 가짜 환경은 렌더링을 못 하므로 "겹칠 수 없는 구조인가"(위치 관계)를 진짜 PointsHudView·ShopView 와 함께 본다.
		t.test("열기 버튼은 상점 버튼과 겹치지 않는다", function()
			for _, screen in SCREENS do
				local world = buildWorld({ touchOnly = screen.touch, screen = screen.size })
				world.boot()
				world.setAttr(Names.Attr.Faction, MILITARY)
				local PointsHudView, ShopView = world.loadClient("Ui/PointsHudView"), world.loadClient("Ui/ShopView")
				PointsHudView.new({ Parent = world.playerGui, Config = world.config })
				ShopView.new({ Parent = world.playerGui, Config = world.config }):SetOpenButtonVisible(true)
				local hudUi, clanUi, factionUi =
					world.config.Ui.PointsHud, world.config.Ui.Clan, world.config.Ui.FactionSelect
				local pill, shop, clan =
					world.get("PointsHud", "Pill"), world.get("Shop", "OpenButton"), get(world, "OpenButton")
				local scale = uiScaleOf(world)
				-- 셋 다 같은 세로 기준(화면 높이 비율)이고, 알약·상점 버튼은 왼쪽 여백에서 시작한다
				for _, button in { pill, shop, clan } do
					expect(button.Position.YScale).toBe(hudUi.AnchorY)
				end
				expect(pill.Position.XOffset).toBe(hudUi.Margin)
				expect(shop.Position.XOffset).toBe(hudUi.Margin)
				expect(shop.Position.YOffset).toBeGreaterThanOrEqual(pill.Position.YOffset + pill.Size.YOffset)
				-- 상점 버튼과 클랜 버튼은 겹치지 않는다
				local shopBottom = shop.Position.YOffset + shop.Size.YOffset
				local below = clan.Position.YOffset >= shopBottom
				local beside = clan.Position.XOffset >= shop.Position.XOffset + shop.Size.XOffset
				expect(below or beside).toBe(true) -- 아래에 쌓거나, 자리가 없으면 오른쪽 같은 줄
				if below then -- 쌓았다면 간격만큼 바로 아래, 왼쪽 여백도 같다
					expect(clan.Position.XOffset).toBe(hudUi.Margin)
					expect(clan.Position.YOffset - shopBottom).toBe(clanUi.OpenButtonGap)
				end
				-- 화면 안: 배율 적용 뒤에도 오른쪽·아래로 넘치지 않고, 위쪽 가운데 '진영 변경' 버튼 줄보다 아래
				local top = hudUi.AnchorY * screen.size[2]
				local bottom = top + (clan.Position.YOffset + clan.Size.YOffset) * scale
				local right = (clan.Position.XOffset + clan.Size.XOffset) * scale
				local topLimit = (factionUi.ChangeButtonMargin + factionUi.ChangeButtonSize[2]) * scale
				expect(bottom).toBeLessThanOrEqual(screen.size[2])
				expect(right).toBeLessThanOrEqual(screen.size[1])
				expect(top).toBeGreaterThanOrEqual(topLimit)
				-- 틀은 입력을 막지 않고 화면 크기에 맞춘다(1/배율)
				expect(get(world, "Hud").Active).toBe(false)
				expect(get(world, "Hud").Size.XScale * scale).toBeNear(1, 1e-9)
				noProblems(world)
			end
		end)

		t.test("터치 친화 크기: 열기 버튼·탭·버튼·입력 칸·행 높이", function()
			local state = stateOf(1, {}, { Civilian = { entry("Clan_a", "가나다", 3, 1) } })
			local world = ready({ state = state })
			local ui = world.config.Ui.Clan
			for _, minimum in { ui.ButtonSize[2], ui.TabHeight, ui.InputHeight } do
				expect(minimum).toBeGreaterThanOrEqual(64)
			end
			expect(ui.RowHeight).toBeGreaterThanOrEqual(84)
			expect(get(world, "OpenButton").Size.YOffset).toBeGreaterThanOrEqual(ui.OpenButtonSize[2])
			for _, faction in { CIVILIAN, MILITARY, MONSTER } do
				expect(get(world, "Tab_" .. faction).Size.YOffset).toBeGreaterThanOrEqual(ui.TabHeight)
			end
			for _, path in { "CreateButton", "JoinButton", "CloseButton" } do
				expect(get(world, path).Size.YOffset).toBeGreaterThanOrEqual(ui.ButtonSize[2])
			end
			expect(get(world, "CreateInput").Size.YOffset).toBeGreaterThanOrEqual(ui.InputHeight)
			expect(get(world, "Row_Clan_a").Size.YOffset).toBeGreaterThanOrEqual(ui.RowHeight)
			expect(listButton(world, "Clan_a").Size.YOffset).toBeGreaterThanOrEqual(ui.ButtonSize[2])
		end)

		t.test("PC·모바일 배율과 좁은 화면 세로 배치", function()
			for _, screen in SCREENS do
				local world = ready({ touchOnly = screen.touch, screen = screen.size })
				local platform = world.config.Platform
				local expected = if screen.touch then platform.Mobile.UiScale else platform.Pc.UiScale
				expect(uiScaleOf(world)).toBe(expected)
				expect(get(world, "Backdrop").Size.XScale * expected).toBeNear(1, 1e-9)
				local panel = get(world, "Panel").Size -- 패널은 화면 안(배율 적용 뒤)에 들어간다
				expect(panel.XOffset * expected).toBeLessThanOrEqual(screen.size[1])
				expect(panel.YOffset * expected).toBeLessThanOrEqual(screen.size[2])
				-- 좁은 화면(휴대폰 세로)은 입력 칸·버튼을 세로로 쌓아 전체 너비를 쓰고, 넓은 화면은 가로 배치
				local layout = get(world, "CreateRow"):FindFirstChildOfClass("UIListLayout")
				if screen.size[1] == 360 then
					expect(get(world, "CreateButton").Size.XScale).toBe(1)
					expect(layout.FillDirection).toBe("FillDirection.Vertical")
				else
					expect(get(world, "CreateButton").Size.XOffset).toBe(world.config.Ui.Clan.ButtonSize[1])
					expect(layout.FillDirection).toBe("FillDirection.Horizontal")
				end
				noProblems(world)
			end
		end)
	end)

	-- 열기·닫기·탭
	t.describe("클랜 화면: 열기·닫기·탭", function()
		t.test("열기 → 막·패널, 닫기 버튼·막을 누르면 닫힌다", function()
			local world = ready(nil, MILITARY)
			expect(visible(world, "Backdrop")).toBe(true)
			expect(visible(world, "OpenButton")).toBe(false)
			expect(get(world, "Title").Text).toBe(S.Title)
			expect(get(world, "CloseButton").Text).toBe(S.Close)
			click(world, "CloseButton")
			expect(visible(world, "Backdrop")).toBe(false)
			expect(visible(world, "OpenButton")).toBe(true)
			open(world)
			click(world, "Backdrop") -- 패널 바깥(막)
			expect(visible(world, "Backdrop")).toBe(false)
		end)

		t.test("진영 탭 3개: 순서·이름·현재 진영 강조·선택 색", function()
			local world = ready(nil, MILITARY)
			for index, faction in { CIVILIAN, MILITARY, MONSTER } do
				expect(get(world, "Tab_" .. faction).LayoutOrder).toBe(index) -- 사양 순서
			end
			for _, faction in { CIVILIAN, MILITARY, MONSTER } do
				local tab = get(world, "Tab_" .. faction)
				local isCurrent = faction == MILITARY
				expect(tab.Text).toBe(Strings.Faction[faction])
				expect(tab:FindFirstChild("Outline").Enabled).toBe(isCurrent)
				expect(tab:FindFirstChild("Marker").Visible).toBe(isCurrent)
				expect(tab:FindFirstChild("Marker").Text).toBe(if isCurrent then S.CurrentMarker else "")
			end
			local ui = world.config.Ui.Clan -- 선택 탭(처음에는 현재 진영)은 선택 색
			expect(get(world, "Tab_" .. MILITARY).BackgroundColor3.R).toBe(ui.TabSelectedColor[1])
			expect(get(world, "Tab_" .. CIVILIAN).BackgroundColor3.R).toBe(ui.TabColor[1])
			click(world, "Tab_" .. MONSTER)
			expect(get(world, "Tab_" .. MONSTER).BackgroundColor3.R).toBe(ui.TabSelectedColor[1])
			expect(get(world, "Tab_" .. MILITARY).BackgroundColor3.R).toBe(ui.TabColor[1])
			expect(get(world, "Tab_" .. MILITARY):FindFirstChild("Outline").Enabled).toBe(true) -- 현재 진영 강조는 그대로
		end)

		t.test("탭은 그 진영의 슬롯을 보여 주고 다시 열면 현재 진영 탭이다", function()
			local world = ready({ state = stateOf(1, { [CIVILIAN] = slotOf({ Name = "민간클랜" }) }) }, MILITARY)
			expect(sections(world).Join).toBe(true) -- 군대 탭: 클랜 없음
			click(world, "Tab_" .. CIVILIAN)
			expect(sections(world).Member).toBe(true)
			expect(sections(world).Join).toBe(false)
			expect(get(world, "ClanName").Text).toBe("민간클랜")
			click(world, "CloseButton")
			open(world)
			expect(sections(world).Join).toBe(true) -- 다시 현재 진영(군대) 탭
		end)

		t.test("진영이 바뀌면 강조가 옮겨 가고, 없어지면 열린 패널도 닫힌다", function()
			local world = ready(nil, MILITARY)
			world.setAttr(Names.Attr.Faction, MONSTER)
			expect(get(world, "Tab_" .. MONSTER):FindFirstChild("Outline").Enabled).toBe(true)
			expect(get(world, "Tab_" .. MILITARY):FindFirstChild("Outline").Enabled).toBe(false)
			world.setAttr(Names.Attr.Faction, nil)
			expect(visible(world, "Backdrop") or visible(world, "OpenButton")).toBe(false)
		end)
	end)

	-- 슬롯 모드별 화면
	t.describe("클랜 화면: 슬롯 모드", function()
		t.test("불러오는 중 → 확인 중 → 멤버 구역", function()
			local world = buildWorld()
			world.server[GET_STATE] = function()
				return nil
			end
			world.boot()
			world.setAttr(Names.Attr.Faction, CIVILIAN)
			open(world)
			expect(get(world, "Status").Text).toBe(S.Loading)
			push(world, stateOf(1, { [CIVILIAN] = { ClanId = "Clan_x", Verified = false } }))
			expect(get(world, "Status").Text).toBe(S.Verifying)
			for _, shown in sections(world) do
				expect(shown).toBe(false)
			end
			push(world, stateOf(2, { [CIVILIAN] = slotOf() }))
			expect(visible(world, "Status")).toBe(false)
			expect(sections(world).Member).toBe(true)
			expect(get(world, "RoleText").Text).toBe(S.MemberBadge)
		end)

		t.test("클랜이 없으면 가입·만들기·목록과 안내", function()
			local state = stateOf(
				1,
				{},
				{ Civilian = { entry("Clan_a", "가나다", 3, 1), entry("Clan_b", "라마바", 9, 0) } }
			)
			local world = ready({ state = state })
			expectSections(world, { "Join", "Create", "List" })
			expect(get(world, "Status").Text).toBe(S.NoClan)
			local nameCfg = world.config.Clan.Name
			expect(get(world, "CreateHint").Text).toBe(string.format(S.NameHint, nameCfg.MinLength, nameCfg.MaxLength))
			expect(inner(world, "Row_Clan_a", "NameText").Text).toBe("가나다")
			local detail = string.format(S.ListMembers, 3, world.config.Clan.MaxMembers, 1)
			expect(inner(world, "Row_Clan_a", "DetailText").Text).toBe(detail)
			expect(listButton(world, "Clan_a").Text).toBe(S.JoinButton)
			expect(get(world, "ListEmpty").Visible).toBe(false)
			push(world, stateOf(2, {}, { Civilian = {} }))
			expect(get(world, "ListEmpty").Text).toBe(S.ListEmpty)
			expect(pcall(get, world, "Row_Clan_a")).toBe(false) -- 사라진 클랜의 행은 지워진다
		end)

		t.test("클랜장 화면과 괴수 클랜의 채널 안내", function()
			local owner =
				slotOf({ IsOwner = true, CanManageChannels = true, Channels = { { Id = "Ch1", Name = "작전" } } })
			local world = ready({
				state = stateOf(1, { [CIVILIAN] = owner, [MONSTER] = slotOf({ ChannelsSupported = false }) }),
			})
			expectSections(world, { "Member", "Channels" })
			expect(get(world, "ClanName").Text).toBe("붉은달")
			expect(get(world, "RoleText").Text).toBe(S.OwnerBadge)
			expect(get(world, "MemberText").Text).toBe(string.format(S.MemberCount, 4, world.config.Clan.MaxMembers))
			expect(get(world, "LeaveButton").Text).toBe(S.Leave)
			expect(visible(world, "DeleteButton")).toBe(true)
			expect(get(world, "DeleteButton").Text).toBe(S.Delete)
			expect(inner(world, "Channel_Ch1", "NameText").Text).toBe("작전")
			local limit = world.config.Clan.MaxChannels
			expect(get(world, "ChannelsCount").Text).toBe(string.format(S.ChannelsCount, 1, limit))
			expect(get(world, "ChannelAddRow").Visible).toBe(true)
			click(world, "Tab_" .. MONSTER)
			expect(sections(world).Channels).toBe(true)
			expect(get(world, "ChannelsNotSupported").Text).toBe(S.ChannelNotSupported)
			expect(get(world, "ChannelAddRow").Visible).toBe(false)
		end)

		t.test("멤버에게는 삭제·채널 추가·채널 삭제 버튼이 보이지 않는다", function()
			local world = ready({ state = stateOf(1, { [CIVILIAN] = slotOf({ Channels = channelsOf(1) }) }) })
			expect(visible(world, "DeleteButton")).toBe(false)
			expect(get(world, "ChannelAddRow").Visible).toBe(false)
			expect(channelButton(world, "Ch1").Visible).toBe(false)
		end)
	end)

	-- 요청
	t.describe("클랜 요청: 이름 입력은 버튼에서만 전송", function()
		t.test("타자마다는 보내지 않고 버튼을 눌러야 한 번 보낸다(진영·이름만)", function()
			local world = ready(nil, MILITARY)
			for _, text in { "ㅂ", "붉", "붉은", "붉은달" } do
				typeInto(world, "CreateInput", text)
			end
			typeInto(world, "JoinInput", "붉은달")
			expect(#world.requests).toBe(1) -- 접속 직후의 GetState 한 번뿐
			click(world, "CreateButton")
			expect(#world.requestsTo(CREATE)).toBe(1)
			local args = sent(world, CREATE) -- 서버로 가는 값은 진영 문자열과 입력한 이름뿐(UserId 없음)
			expect(args.n).toBe(2)
			expect(args[1]).toBe(MILITARY)
			expect(args[2]).toBe("붉은달")
			noProblems(world)
		end)

		t.test("입력이 비었거나 공백뿐이면 버튼이 꺼져 있어 보내지 않는다", function()
			local world = ready()
			local ui = world.config.Ui.Clan
			click(world, "CreateButton")
			click(world, "JoinButton")
			typeInto(world, "CreateInput", "   ")
			click(world, "CreateButton")
			expect(#world.requestsTo(CREATE) + #world.requestsTo(JOIN_BY_NAME)).toBe(0)
			expect(get(world, "CreateButton").BackgroundColor3.R).toBe(ui.ButtonDisabledColor[1])
			typeInto(world, "CreateInput", "붉은달")
			expect(get(world, "CreateButton").BackgroundColor3.R).toBe(ui.ButtonColor[1])
			expect(get(world, "JoinButton").BackgroundColor3.R).toBe(ui.ButtonDisabledColor[1]) -- 가입 입력은 따로
			click(world, "CreateButton")
			expect(#world.requestsTo(CREATE)).toBe(1)
		end)

		t.test("요청은 선택한 탭의 진영으로 간다(가입·목록 가입·탈퇴)", function()
			local state = stateOf(1, { [CIVILIAN] = slotOf() }, { Military = { entry("Clan_m", "군대팀", 2, 1) } })
			local world = ready({ state = state })
			click(world, "Tab_" .. MILITARY)
			typeInto(world, "JoinInput", "군대팀")
			click(world, "JoinButton")
			expect(sent(world, JOIN_BY_NAME)[1]).toBe(MILITARY)
			expect(sent(world, JOIN_BY_NAME)[2]).toBe("군대팀")
			world.click(listButton(world, "Clan_m"))
			expect(sent(world, JOIN)[1]).toBe(MILITARY)
			expect(sent(world, JOIN)[2]).toBe("Clan_m")
			expect(sent(world, JOIN).n).toBe(2)
			click(world, "Tab_" .. CIVILIAN)
			click(world, "LeaveButton")
			expect(sent(world, LEAVE)[1]).toBe(CIVILIAN)
			expect(sent(world, LEAVE).n).toBe(1)
		end)

		t.test("채널 추가는 버튼에서만, 삭제는 채널 ID 로, 상한이면 추가 불가", function()
			local owner = slotOf({ IsOwner = true, CanManageChannels = true, Channels = channelsOf(1) })
			local world = ready({ state = stateOf(1, { [CIVILIAN] = owner }) })
			typeInto(world, "ChannelInput", "새채널")
			expect(#world.requestsTo(ADD_CHANNEL)).toBe(0)
			click(world, "ChannelAddButton")
			expect(sent(world, ADD_CHANNEL)[1]).toBe(CIVILIAN)
			expect(sent(world, ADD_CHANNEL)[2]).toBe("새채널")
			world.click(channelButton(world, "Ch1"))
			expect(sent(world, REMOVE_CHANNEL)[1]).toBe(CIVILIAN)
			expect(sent(world, REMOVE_CHANNEL)[2]).toBe("Ch1")
			-- 경계: 상한 - 1 개까지는 추가할 수 있고 상한이면 꺼진다
			local limit = world.config.Clan.MaxChannels
			for _, case in { { count = limit - 1, calls = 1 }, { count = limit, calls = 0 } } do
				local full = slotOf({ IsOwner = true, CanManageChannels = true, Channels = channelsOf(case.count) })
				local capped = ready({ state = stateOf(1, { [CIVILIAN] = full }) })
				typeInto(capped, "ChannelInput", "새채널")
				click(capped, "ChannelAddButton")
				expect(#capped.requestsTo(ADD_CHANNEL)).toBe(case.calls)
			end
		end)
	end)

	t.describe("클랜 요청: 삭제 확인 단계", function()
		local function ownerWorld()
			return ready({ state = stateOf(1, { [CIVILIAN] = slotOf({ IsOwner = true }) }) })
		end

		t.test("첫 누름은 확인 단계, 두 번째 누름이 삭제를 보낸다", function()
			local world = ownerWorld()
			click(world, "DeleteButton")
			expect(get(world, "DeleteButton").Text).toBe(S.DeleteConfirm)
			expect(#world.requestsTo(DELETE)).toBe(0)
			click(world, "DeleteButton")
			expect(#world.requestsTo(DELETE)).toBe(1)
			expect(sent(world, DELETE)[1]).toBe(CIVILIAN)
			expect(sent(world, DELETE).n).toBe(1)
			expect(get(world, "DeleteButton").Text).toBe(S.Delete) -- 확정하면 확인 단계가 끝난다
			noProblems(world)
		end)

		t.test("ConfirmSeconds 뒤에 풀리고, 낡은 예약이 새 확인 단계를 끝내지 않는다", function()
			local world = ownerWorld()
			local seconds = world.config.Ui.Clan.ConfirmSeconds
			click(world, "DeleteButton")
			world.step(seconds - 0.5)
			expect(get(world, "DeleteButton").Text).toBe(S.DeleteConfirm)
			world.step(0.6)
			expect(get(world, "DeleteButton").Text).toBe(S.Delete)
			click(world, "DeleteButton") -- 풀린 뒤 첫 누름은 다시 확인 단계(요청 없음)
			expect(get(world, "DeleteButton").Text).toBe(S.DeleteConfirm)
			world.step(seconds - 1)
			click(world, "Tab_" .. MILITARY) -- 탭 전환으로 해제
			click(world, "Tab_" .. CIVILIAN)
			click(world, "DeleteButton") -- 새 확인 단계
			world.step(1.5) -- 앞 예약이 끝나는 시각을 지났지만 새 단계는 계속
			expect(get(world, "DeleteButton").Text).toBe(S.DeleteConfirm)
			expect(#world.requestsTo(DELETE)).toBe(0)
		end)

		t.test("패널을 닫거나 탈퇴하면 확인 단계가 풀린다(요청 없음)", function()
			local world = ownerWorld()
			click(world, "DeleteButton")
			click(world, "CloseButton")
			open(world)
			expect(get(world, "DeleteButton").Text).toBe(S.Delete)
			click(world, "DeleteButton")
			click(world, "LeaveButton")
			expect(get(world, "DeleteButton").Text).toBe(S.Delete)
			expect(#world.requestsTo(DELETE)).toBe(0)
		end)

		t.test(
			"확인 중에 진영이 바뀌면(탭을 고르지 않은 경우) 확인이 풀려 다른 진영의 삭제가 한 번에 나가지 않는다",
			function()
				local world = ready({
					state = stateOf(1, {
						[CIVILIAN] = slotOf({ ClanId = "Clan_c", IsOwner = true }),
						[MILITARY] = slotOf({ ClanId = "Clan_m", IsOwner = true }),
					}),
				}, CIVILIAN)
				click(world, "DeleteButton") -- 민간인 클랜 삭제 확인 단계
				expect(get(world, "DeleteButton").Text).toBe(S.DeleteConfirm)
				world.setAttr(Names.Attr.Faction, MILITARY) -- 보는 탭이 진영을 따라 군대로 넘어간다
				expect(get(world, "DeleteButton").Text).toBe(S.Delete) -- 확인 상태가 따라오지 않는다
				click(world, "DeleteButton") -- 군대 클랜은 확인한 적이 없으므로 첫 누름은 확인 단계일 뿐
				expect(#world.requestsTo(DELETE)).toBe(0)
				expect(get(world, "DeleteButton").Text).toBe(S.DeleteConfirm)
				click(world, "DeleteButton")
				expect(#world.requestsTo(DELETE)).toBe(1)
				expect(sent(world, DELETE)[1]).toBe(MILITARY)
				noProblems(world)
			end
		)
	end)

	t.describe("클랜 요청: 응답·잠금·서버 값", function()
		t.test("응답 코드마다 한국어 메시지(Result 전부), MessageClearSeconds 뒤 지움", function()
			local world = ready()
			typeInto(world, "CreateInput", "붉은달")
			local code = "NameTaken"
			world.server[CREATE] = function()
				return false, code
			end
			for codeName in ClanRules.Code do
				code = codeName
				click(world, "CreateButton")
				expect(message(world)).toBe(S.Result[codeName])
				expect(#message(world)).toBeGreaterThan(0)
			end
			local seconds = world.config.Ui.Clan.MessageClearSeconds
			world.step(seconds - 0.5)
			expect(#message(world)).toBeGreaterThan(0)
			world.step(0.6)
			expect(message(world)).toBe("")
			-- 낡은 지우기 예약이 새 메시지를 일찍 지우지 않는다
			code = "NameTaken"
			click(world, "CreateButton")
			world.step(seconds - 1)
			code = "Full"
			click(world, "CreateButton")
			world.step(1.5)
			expect(message(world)).toBe(S.Result.Full)
			noProblems(world)
		end)

		t.test("응답 없음(nil)·통신 오류·형식 불량은 Throttled 메시지", function()
			local world = ready()
			typeInto(world, "CreateInput", "붉은달")
			local bads = {
				function()
					return nil
				end,
				function()
					error("통신 오류")
				end,
				function()
					return "엉터리"
				end,
			}
			for _, bad in bads do
				world.server[CREATE] = bad
				click(world, "CreateButton")
				expect(message(world)).toBe(S.Result.Throttled)
				expect(world.errors[1]).toBeNil() -- 오류가 새어 나가지 않는다
			end
			expect(get(world, "CreateInput").Text).toBe("붉은달") -- 실패하면 입력은 그대로
		end)

		t.test("성공하면 쓴 입력만 비우고, 슬롯은 서버 상태가 와야 바뀐다", function()
			local world = ready()
			typeInto(world, "CreateInput", "붉은달")
			typeInto(world, "JoinInput", "다른")
			click(world, "CreateButton")
			expect(message(world)).toBe(S.Result.Ok)
			expect(get(world, "CreateInput").Text).toBe("")
			expect(get(world, "JoinInput").Text).toBe("다른") -- 다른 입력 칸은 그대로
			expect(sections(world).Create).toBe(true) -- 아직 서버 값이 오지 않았다
			expect(sections(world).Member).toBe(false)
			push(world, stateOf(2, { [CIVILIAN] = slotOf({ IsOwner = true }) }))
			expect(sections(world).Member).toBe(true)
			expect(sections(world).Create).toBe(false)
		end)

		t.test("응답을 기다리는 동안 모든 버튼이 잠겨 중복 클릭은 한 번만 보낸다", function()
			local world = ready({ state = stateOf(1, {}, { Civilian = { entry("Clan_a", "가나다", 3, 1) } }) })
			typeInto(world, "CreateInput", "붉은달")
			typeInto(world, "JoinInput", "가나다")
			world.server[CREATE] = function()
				return coroutine.yield(PENDING)
			end
			click(world, "CreateButton")
			click(world, "CreateButton") -- 중복 클릭
			click(world, "JoinButton") -- 다른 버튼도 잠겨 있다
			world.click(listButton(world, "Clan_a"))
			expect(#world.requestsTo(CREATE)).toBe(1)
			expect(#world.requestsTo(JOIN_BY_NAME) + #world.requestsTo(JOIN)).toBe(0)
			expect(get(world, "CreateButton").BackgroundColor3.R).toBe(world.config.Ui.Clan.ButtonDisabledColor[1])
			world.respond(true, "Ok")
			expect(message(world)).toBe(S.Result.Ok)
			typeInto(world, "CreateInput", "다시")
			click(world, "CreateButton")
			expect(#world.requestsTo(CREATE)).toBe(2) -- 풀렸다
			noProblems(world)
		end)
	end)

	-- 정리
	t.describe("클랜 클라이언트: 정리(teardown)", function()
		t.test("플레이어가 사라지면 화면·구독이 정리되고 이후 아무 일도 없다", function()
			local world = ready()
			local gui = world.gui(GUI)
			expect(world.clientEvents[STATE_CHANGED]:Count()).toBe(1)
			world.player.Destroying:Fire()
			world.flush()
			expect(world.isDestroyed(gui)).toBe(true)
			expect(world.gui(GUI)).toBeNil()
			expect(world.clientEvents[STATE_CHANGED]:Count()).toBe(0)
			world.fire(STATE_CHANGED, stateOf(50, { [CIVILIAN] = slotOf() }))
			world.setAttr(Names.Attr.Faction, MONSTER)
			world.step(30)
			noProblems(world)
		end)

		t.test("응답 대기 중에 정리돼도 오류 없이 멈춘다", function()
			local world = ready()
			typeInto(world, "CreateInput", "붉은달")
			world.server[CREATE] = function()
				return coroutine.yield(PENDING)
			end
			click(world, "CreateButton")
			world.player.Destroying:Fire()
			world.respond(true, "Ok")
			world.step(10)
			noProblems(world)
		end)
	end)
end
