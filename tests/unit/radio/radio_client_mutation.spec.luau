--!nonstrict
-- 11단계 radio-client 변이 시험(계약 §9): RadioController 의 핵심 줄을 일부러 망가뜨린 사본이 "잡히는지" 확인한다.
--   누르기 제스처(길게 누름 경계·TalkStop·Heartbeat 정리) · PC 키(입력 거름·뗌) · 사망/단계 변경 시 송신 취소 · 낡은 진영 스냅샷 숨김 · 스냅샷 Seq·형식 검증 · 응답 대기 중 중복 요청 방지 ·
--   Throttled 매핑 · +/- 방향 · 성공했을 때만 입력 칸 비움 · 인자 모양(채널 ID·대상·나가기 = 인자 없음) · 서버 안내 중복 방지·재시도 상한·패널 열림 시 메시지 줄 · 채팅 대상(무전 채널 없음·사라짐·기본값) ·
--   조회 재시도 조건 · 정리 시 송신 끝내기 · 버튼 자리의 HUD 회피(알려진 장애물 하나씩 빼 본다).
-- 방식: 컨트롤러 소스를 문자열로 읽어 한 줄을 바꾸고(tests/support/Mutate.source) ClientWorld.runSource 로 같은 가짜 세계에서 실행한다(bm_client_mutation.spec 과 같은 도우미).
--   (runSource 의 script 는 형제 모듈을 찾지 못하므로 View require 줄만 모듈 경로 표로 바꿔 끼운다. 변이와 무관한 시험 장치.)
-- 검사(check)는 변이한 컨트롤러가 든 세계를 만드는 함수를 받아 사양 규칙 하나를 확인한다. 원본은 모든 검사를 통과하고, 변이체는 자기 검사에서 실패해야 한다(검사가 오류를 던져도 실패로 센다).
-- 순수 규칙(RadioUiState 등)의 변이는 radio_logic_mutation.spec 이 맡는다.
local fs = require("@lune/fs")
local ClientWorld = require("../../support/ClientWorld")
local Mutate = require("../../support/Mutate")

return function(t)
	local expect = t.expect
	local Radio = t.load("shared/Config/Radio")
	local Strings = t.load("shared/Config/Strings")
	local Ui = t.load("shared/Config/Ui")
	local Platform = t.load("shared/Config/Platform")
	local Names = t.load("shared/Names")
	local Factions = t.load("shared/Data/Factions")
	local VehicleUiState = t.load("shared/Logic/VehicleUiState")
	local MapLoadingState = t.load("shared/Logic/MapLoadingState")
	local BuildUiState = t.load("shared/Logic/BuildUiState")
	local CombatUiState = t.load("shared/Logic/CombatUiState")

	local FILE = "src/client/Controllers/RadioController.luau"
	local VIEWS = { "RadioButtonView", "RadioPanelView" }
	local HOLD = Radio.Client.TouchHoldSeconds
	local TEXT = Strings.Radio
	local TUNE, JOIN, TARGET = Names.Remote.RadioTune, Names.Remote.RadioJoinClan, Names.Remote.RadioSetTarget
	local FREQ_CHANNEL = Radio.Text.FrequencyNamePrefix .. "300"
	local CLAN_CHANNELS = { { Id = "Ch1", Name = "본부" } }

	-- 컨트롤러 소스(변이 적용). 같은 가짜 세계에서 실행하려고 View require 줄을 모듈 경로 표로 바꾼다.
	local function controllerSource(finds)
		local source = fs.readFile(FILE)
		for _, pair in finds do
			source = Mutate.source(source, pair[1], pair[2])
		end
		for _, view in VIEWS do
			source = Mutate.source(
				source,
				'script.Parent.Parent:WaitForChild("Ui"):WaitForChild("' .. view .. '")',
				'{ __path = "Client/Ui/' .. view .. '" }'
			)
		end
		return source
	end

	-- 변이(mutations = { { 찾을 문자열, 바꿀 문자열 }... })를 넣은 세계. 부팅 순서는 부트스트랩과 같다(Init 그 자리, Start 별도 스레드).
	-- o = { faction, phase, snapshot(덮어쓸 필드), noSnapshot, touch, screen, config, noFaction }
	local function build(mutations, o)
		o = o or {}
		local world = ClientWorld.new({
			controllers = {},
			radio = true,
			projectile = true,
			screen = o.screen or { 1280, 720 },
			touchOnly = o.touch,
			config = o.config,
		})
		world.player.UserId = 7
		local faction = o.faction or "Civilian"
		if not o.noFaction then
			world.setRadioFaction(faction)
		end
		world.setRadioPhase(o.phase or "Alive")
		if o.noSnapshot then
			world.setRadioSnapshot(false)
		else
			local fields = { Faction = faction, Frequency = 300, FrequencyCount = 2, Target = "Frequency" }
			for key, value in o.snapshot or {} do
				fields[key] = value
			end
			world.setRadioSnapshot(world.radioSnapshot(fields))
		end
		local controller = world.runSource(controllerSource(mutations or {}))
		world.controllers.RadioController = controller
		world.init()
		controller.Init(world.ctx)
		world.runSource("return task").spawn(controller.Start, world.ctx)
		world.flush()
		return world
	end

	local function button(world)
		return world.get("RadioButton", "Button")
	end

	local function panelOpen(world)
		return world.get("RadioPanel", "Backdrop").Visible
	end

	local function click(world, path)
		world.click(world.get("RadioPanel", path))
	end

	local function openPanel(world)
		world.input.tap(Radio.Client.PanelKey)
	end

	local function message(world)
		local label = world.get("RadioPanel", "Message")
		return label.Visible and label.Text or nil
	end

	local function areaOf(a, b)
		local width = math.min(a.x + a.w, b.x + b.w) - math.max(a.x, b.x)
		local height = math.min(a.y + a.h, b.y + b.h) - math.max(a.y, b.y)
		if width <= 0 or height <= 0 then
			return 0
		end
		return width * height
	end

	-- 화면 하나에서 무전 버튼이 다른 HUD 전부와 겹치는 면적 합(레이아웃 스펙과 같은 장애물 목록을 순수 모듈로 따로 계산한다)
	local function hudOverlap(mutations, screen, touch)
		local world = build(mutations, { screen = screen, touch = touch })
		local scale = if touch then Platform.Mobile.UiScale else Platform.Pc.UiScale
		local view = { w = screen[1] / scale, h = screen[2] / scale }
		local garage = VehicleUiState.openButtonRect(Ui, view)
		local others = MapLoadingState.otherHudRects(Ui, view, #Factions.List)
		local list = {
			garage,
			BuildUiState.openButtonRect(Ui.BuildMenu, garage),
			others.ChangeButton,
			others.Countdown,
			others.Points,
			others.ShopButton,
			others.ClanButton,
		}
		if touch then
			local buttons = CombatUiState.touchLayout(Ui.Combat, view, table.clone(list))
			table.insert(list, buttons.Fire)
			table.insert(list, buttons.Reload)
			table.insert(list, buttons.Switch)
		end
		local reserved = CombatUiState.reservedRects(Ui.Combat, view)
		table.insert(list, reserved.Jump)
		table.insert(list, reserved.Thumbstick)
		local b = button(world)
		local rect = { x = b.Position.XOffset, y = b.Position.YOffset, w = b.Size.XOffset, h = b.Size.YOffset }
		local total = 0
		for _, other in list do
			total += areaOf(rect, other)
		end
		return total
	end

	local SCREENS = { { { 1280, 720 }, false }, { { 360, 640 }, true }, { { 667, 375 }, true }, { { 844, 390 }, true } }

	-- 검사: 이름 → function(make(mutations?, opts?)) → boolean. 원본 검사는 make 에 빈 표를 쓴다.
	local CHECKS = {
		holdBoundary = function(make)
			local world = make()
			local input = world.pressButton(button(world))
			world.step(HOLD - 0.1)
			world.releaseButton(button(world), input)
			return panelOpen(world) and #world.radioTransmits() == 0
		end,
		talkStop = function(make)
			local world = make()
			local input = world.pressButton(button(world))
			world.step(HOLD + 0.2)
			local started = #world.radioTransmits() == 1 and world.radioTransmits()[1] == true
			world.releaseButton(button(world), input)
			local list = world.radioTransmits()
			return started and #list == 2 and list[2] == false and not panelOpen(world)
		end,
		tickCleanup = function(make)
			local world = make()
			local input = world.pressButton(button(world))
			world.step(HOLD + 0.2)
			local afterStart = world.heartbeatCount()
			world.releaseButton(button(world), input)
			local input2 = world.pressButton(button(world))
			world.releaseButton(button(world), input2) -- 짧게: 패널이 열린다
			return afterStart == 0 and world.heartbeatCount() == 0
		end,
		keyTalk = function(make)
			local world = make()
			world.input.press(Radio.Client.TalkKey)
			world.step(0.2)
			world.input.release(Radio.Client.TalkKey)
			local list = world.radioTransmits()
			return #list == 2 and list[1] == true and list[2] == false
		end,
		keyFilter = function(make)
			local world = make()
			world.input.press(Radio.Client.TalkKey, true)
			world.input.release(Radio.Client.TalkKey)
			world.input.press(Radio.Client.PanelKey, true)
			local processed = #world.radioTransmits() == 0 and not panelOpen(world)
			world.input.focusTextBox(world.newInstance("TextBox"))
			world.input.press(Radio.Client.TalkKey)
			world.input.press(Radio.Client.PanelKey)
			return processed and #world.radioTransmits() == 0 and not panelOpen(world)
		end,
		keyNeedsAlive = function(make)
			local world = make(nil, { phase = "Dead" })
			world.input.press(Radio.Client.TalkKey)
			world.input.tap(Radio.Client.PanelKey)
			return #world.radioTransmits() == 0 and not panelOpen(world)
		end,
		deathCancels = function(make)
			local world = make()
			world.input.press(Radio.Client.TalkKey)
			world.setRadioPhase("Dead")
			local list = world.radioTransmits()
			return #list == 2 and list[2] == false and not button(world).Visible
		end,
		panelOnlyAlive = function(make)
			local world = make()
			openPanel(world)
			world.setRadioPhase("Dead")
			return not panelOpen(world)
		end,
		staleFaction = function(make)
			local world = make()
			world.setRadioFaction("Monster")
			return button(world).Visible == false
		end,
		snapshotSeq = function(make)
			local world = make()
			world.fireRadioState(world.radioSnapshot({ Seq = 50, Frequency = 400, Target = "Frequency" }))
			world.fireRadioState(world.radioSnapshot({ Seq = 50, Frequency = 500, Target = "Frequency" }))
			world.fireRadioState(world.radioSnapshot({ Seq = 40, Frequency = 600, Target = "Frequency" }))
			return button(world).Text == string.format(TEXT.ButtonTextPc, 400)
		end,
		snapshotFormat = function(make)
			local world = make()
			world.fireRadioState(
				world.radioSnapshot({ Seq = 60, Voice = "Maybe", Frequency = 400, Target = "Frequency" })
			)
			world.fireRadioState(world.radioSnapshot({ Seq = 61, Frequency = 12345 }))
			world.fireRadioState("문자열")
			return button(world).Text == string.format(TEXT.ButtonTextPc, 300) and world.errors[1] == nil
		end,
		busyGuard = function(make)
			local world = make()
			openPanel(world)
			world.server[TUNE] = function()
				return coroutine.yield(ClientWorld.PENDING)
			end
			click(world, "TuneUp")
			click(world, "TuneUp")
			return #world.requestsTo(TUNE) == 1
		end,
		throttled = function(make)
			local world = make()
			openPanel(world)
			world.server[TUNE] = function()
				return nil
			end
			click(world, "TuneUp")
			return message(world) == TEXT.Results.Throttled
		end,
		tuneDirection = function(make)
			local world = make()
			openPanel(world)
			click(world, "TuneUp")
			click(world, "TuneDown")
			local calls = world.requestsTo(TUNE)
			return #calls == 2
				and calls[1].args[1] == 300 + Radio.Frequency.Step
				and calls[2].args[1] == 300 - Radio.Frequency.Step
		end,
		clearOnOk = function(make)
			local world = make()
			openPanel(world)
			world.setRadioResult("Tune", false, "Reserved")
			world.get("RadioPanel", "TuneInput").Text = "305"
			world.flush()
			click(world, "TuneSet")
			return world.get("RadioPanel", "TuneInput").Text == "305" and message(world) == TEXT.Results.Reserved
		end,
		joinArgs = function(make)
			local world = make()
			openPanel(world)
			world.fireRadioState(world.radioSnapshot({
				Frequency = 300,
				Target = "Frequency",
				HasClan = true,
				ClanChannels = CLAN_CHANNELS,
				ClanCount = 2,
			}))
			click(world, "Clan_Ch1.Action")
			local calls = world.requestsTo(JOIN)
			return #calls == 1 and calls[1].args.n == 1 and calls[1].args[1] == "Ch1"
		end,
		leaveArgs = function(make)
			local world = make()
			openPanel(world)
			world.fireRadioState(world.radioSnapshot({
				Frequency = 300,
				Target = "Frequency",
				HasClan = true,
				ClanChannels = CLAN_CHANNELS,
				ClanChannelId = "Ch1",
				ClanCount = 2,
			}))
			click(world, "Clan_Ch1.Action")
			local calls = world.requestsTo(JOIN)
			return #calls == 1 and calls[1].args.n == 0
		end,
		targetArgs = function(make)
			local world = make()
			openPanel(world)
			world.fireRadioState(world.radioSnapshot({
				Frequency = 300,
				Target = "Frequency",
				HasClan = true,
				ClanChannels = CLAN_CHANNELS,
				ClanChannelId = "Ch1",
				ClanCount = 2,
			}))
			click(world, "Target_Clan")
			local calls = world.requestsTo(TARGET)
			return #calls == 1 and calls[1].args[1] == Names.RadioTarget.Clan
		end,
		noticeDedupe = function(make)
			local world = make()
			for _ = 1, 3 do
				world.fireRadioState(world.radioSnapshot({
					Frequency = 300,
					Target = "Frequency",
					Notice = { Code = "Death", Id = 1 },
				}))
			end
			return #world.chat.notifications() == 1
		end,
		noticePanelOpen = function(make)
			local world = make()
			openPanel(world)
			world.fireRadioState(world.radioSnapshot({
				Frequency = 300,
				Target = "Frequency",
				Notice = { Code = "Death", Id = 1 },
			}))
			return #world.chat.notifications() == 0 and message(world) == TEXT.Notices.Death
		end,
		noticeRetryCap = function(make)
			local world = make()
			world.chat.failSetCore(100)
			world.fireRadioState(world.radioSnapshot({
				Frequency = 300,
				Target = "Frequency",
				Notice = { Code = "Death", Id = 1 },
			}))
			world.step(Ui.Radio.NoticeRetrySeconds * (Ui.Radio.NoticeRetryAttempts + 3))
			return world.pendingTimers() == 0
		end,
		noticeRetry = function(make)
			local world = make()
			world.chat.failSetCore(1)
			world.fireRadioState(world.radioSnapshot({
				Frequency = 300,
				Target = "Frequency",
				Notice = { Code = "Death", Id = 1 },
			}))
			world.step(Ui.Radio.NoticeRetrySeconds + 0.2)
			return #world.chat.notifications() == 1
		end,
		chatNeedsChannel = function(make)
			local world = make(nil, { snapshot = { Target = "Frequency" } })
			world.chat.addChannel(FREQ_CHANNEL)
			openPanel(world)
			-- 비활성 줄은 View 가 막으므로 컨트롤러의 확인은 View 신호를 직접 내서 본다
			world.controllers.RadioController.getPanelView().ChatModeSelected:Fire("Radio")
			world.flush()
			return world.chat.targetName() == "RBXGeneral"
				and world.controllers.RadioController.getState().ChatMode == "General"
		end,
		chatChannelGone = function(make)
			local world = make(nil, { snapshot = { TargetChannelName = FREQ_CHANNEL } })
			world.chat.addChannel(FREQ_CHANNEL)
			openPanel(world)
			click(world, "Chat_Radio")
			local switched = world.chat.targetName() == FREQ_CHANNEL
			world.chat.removeChannel(FREQ_CHANNEL)
			return switched and world.chat.targetName() == "RBXGeneral"
		end,
		chatFollowsSnapshot = function(make)
			local world = make(nil, { snapshot = { TargetChannelName = FREQ_CHANNEL } })
			world.chat.addChannel(FREQ_CHANNEL)
			openPanel(world)
			click(world, "Chat_Radio")
			world.fireRadioState(world.radioSnapshot({}))
			return world.controllers.RadioController.getState().ChatMode == "General"
				and world.chat.targetName() == "RBXGeneral"
		end,
		chatDefault = function(make)
			local world = make(nil, {
				snapshot = { TargetChannelName = FREQ_CHANNEL },
				config = function(config)
					config.Radio.Client.ChatTargetDefault = "Radio"
				end,
			})
			world.chat.addChannel(FREQ_CHANNEL)
			return world.chat.targetName() == FREQ_CHANNEL
		end,
		retryGate = function(make)
			local world = make(nil, { noSnapshot = true, noFaction = true })
			world.step(Radio.Client.SnapshotRetrySeconds * 3)
			return #world.requestsTo("Radio.GetState") == 1
		end,
		refetchOnFaction = function(make)
			local world = make(nil, { noSnapshot = true, noFaction = true })
			world.setRadioSnapshot(nil)
			world.setRadioFaction("Civilian")
			world.step(0.2)
			return #world.requestsTo("Radio.GetState") == 2
		end,
		teardownEndsTalk = function(make)
			local world = make()
			world.input.press(Radio.Client.TalkKey)
			world.player.Destroying:Fire()
			world.flush()
			local list = world.radioTransmits()
			return #list == 2 and list[2] == false
		end,
		touchSize = function(make)
			local world = make(nil, { touch = true, screen = { 360, 640 } })
			local b = button(world)
			return b.Size.XOffset == Ui.Radio.TouchButtonSize[1] and b.Size.YOffset == Ui.Radio.TouchButtonSize[2]
		end,
		avoidsHud = function(_make)
			for _, case in SCREENS do
				local ok, overlap = pcall(hudOverlap, nil, case[1], case[2])
				if not ok or overlap ~= 0 then
					return false
				end
			end
			return true
		end,
	}

	-- avoidsHud 는 변이를 직접 만들 수 없어서(make 가 아니라 hudOverlap 이 세계를 만든다) 변이마다 따로 검사한다.
	local function hudCheck(mutations)
		for _, case in SCREENS do
			local ok, overlap = pcall(hudOverlap, mutations, case[1], case[2])
			if not ok or overlap ~= 0 then
				return false
			end
		end
		return true
	end

	-- 변이: { 설명, 찾을 문자열, 바꿀 문자열, 잡아야 하는 검사 }
	-- stylua: ignore start
	local MUTANTS = {
		{ "길게 누름 기준 0", "RadioUiState.gestureTick(s.gesture, serverNow(), s.holdSeconds)", "RadioUiState.gestureTick(s.gesture, serverNow(), 0)", "holdBoundary" },
		{ "뗌에 송신 정지 삭제", "if action == \"TalkStop\" then\n\t\tupdateTransmit(s)", "if action == \"Never\" then\n\t\tupdateTransmit(s)", "talkStop" },
		{ "송신 시작 뒤 Heartbeat 끊기 삭제", "\t\t\tstopTick(s)\n\t\t\tupdateTransmit(s)\n\t\telseif", "\t\t\tupdateTransmit(s)\n\t\telseif", "tickCleanup" },
		{ "PC 키 송신 삭제", "local want = s.keyHeld or s.gesture.Talking", "local want = s.gesture.Talking", "keyTalk" },
		{ "PC 키 뗌 삭제", "\tif s.keyHeld then\n\t\ts.keyHeld = false", "\tif false then\n\t\ts.keyHeld = false", "keyTalk" },
		{ "처리된 입력 거름 삭제", "if gameProcessed or UserInputService:GetFocusedTextBox() ~= nil or s.destroyed or not canUse(s) then", "if UserInputService:GetFocusedTextBox() ~= nil or s.destroyed or not canUse(s) then", "keyFilter" },
		{ "글자 입력 중 거름 삭제", "if gameProcessed or UserInputService:GetFocusedTextBox() ~= nil or s.destroyed or not canUse(s) then", "if gameProcessed or s.destroyed or not canUse(s) then", "keyFilter" },
		{ "키 입력의 서 있음 확인 삭제", "or s.destroyed or not canUse(s) then", "or s.destroyed then", "keyNeedsAlive" },
		{ "사망 시 송신 취소 삭제", "if action ~= nil or s.keyHeld then", "if false then", "deathCancels" },
		{ "서 있지 않을 때 패널 닫기 삭제", "\t\tif s.open then\n\t\t\ts.open = false\n\t\t\tpanelView:SetOpen(false)", "\t\tif false then\n\t\t\ts.open = false\n\t\t\tpanelView:SetOpen(false)", "panelOnlyAlive" },
		{ "낡은 진영 스냅샷 숨김 삭제", "if faction ~= nil and faction ~= snapshot.Faction then", "if false then", "staleFaction" },
		{ "스냅샷 Seq 검사 삭제", "or not RadioUiState.acceptSnapshot(s.lastSeq, snapshot.Seq)", "", "snapshotSeq" },
		{ "스냅샷 형식 검증 삭제", "local snapshot = RadioUiState.parseSnapshot(s.cfg, RadioAccess, payload)", "local snapshot = payload", "snapshotFormat" },
		{ "응답 대기 중 중복 방지 삭제", "\ts.busy = true\n\tlocal called", "\ts.busy = false\n\tlocal called", "busyGuard" },
		{ "Throttled 매핑 삭제", "if not called or type(accepted) ~= \"boolean\" then", "if false then", "throttled" },
		{ "+/- 방향 뒤집기", "RadioFrequency.step(s.cfg.Frequency, currentFrequency(s), delta)", "RadioFrequency.step(s.cfg.Frequency, currentFrequency(s), -delta)", "tuneDirection" },
		{ "실패해도 입력 칸 비움", "if ok and clearInput then", "if clearInput then", "clearOnOk" },
		{ "참가 요청에서 채널 ID 삭제", "\"OkClanJoined\", false, channelId)", "\"OkClanJoined\", false)", "joinArgs" },
		{ "나가기 요청에 인자 추가", "sendRequest(s, Names.Remote.RadioJoinClan, \"OkClanLeft\", false)", "sendRequest(s, Names.Remote.RadioJoinClan, \"OkClanLeft\", false, \"Ch1\")", "leaveArgs" },
		{ "대상 요청에서 대상 삭제", "\"OkTarget\", false, target)", "\"OkTarget\", false)", "targetArgs" },
		{ "서버 안내 중복 방지 삭제", "if notice == nil or notice.Id == s.lastNoticeId then", "if notice == nil then", "noticeDedupe" },
		{ "패널 열림 중 알림 분기 삭제", "if s.open then\n\t\tsetNoticeMessage(s, text)", "if false then\n\t\tsetNoticeMessage(s, text)", "noticePanelOpen" },
		{ "알림 재시도 상한 삭제", "if attempt >= s.noticeAttempts then", "if false then", "noticeRetryCap" },
		{ "알림 재시도 삭제", "if attempt >= s.noticeAttempts then", "if true then", "noticeRetry" },
		{ "무전 채널 없을 때 무전 채팅 허용", "if snapshot == nil or snapshot.TargetChannelName == nil then", "if snapshot == nil then", "chatNeedsChannel" },
		{ "사라진 채널에서 일반 채팅으로 복귀 삭제", "channel = findChannel(service, GENERAL_CHANNEL)", "channel = nil", "chatChannelGone" },
		{ "채널 없어져도 무전 채팅 유지", "\t\ts.chatMode = CHAT_GENERAL\n\tend\n\tapplyChatTarget(s)", "\t\ts.chatMode = s.chatMode\n\tend\n\tapplyChatTarget(s)", "chatFollowsSnapshot" },
		{ "채팅 기본값 무시", "chatMode = defaultChat :: string,", "chatMode = CHAT_GENERAL,", "chatDefault" },
		{ "조회 재시도 조건 삭제", "\t\tif not mayHaveRadio(s) then\n\t\t\tbreak", "\t\tif false then\n\t\t\tbreak", "retryGate" },
		{ "진영이 정해지면 다시 조회 삭제", "if attribute == Names.Attr.Faction and s.snapshot == nil and mayHaveRadio(s) then", "if false then", "refetchOnFaction" },
		{ "정리 시 송신 끝내기 삭제", "\tif s.talkSent then\n\t\ts.talkSent = false", "\tif false then\n\t\ts.talkSent = false", "teardownEndsTalk" },
		{ "터치 판정 삭제(PC 크기)", "s.mobile = isMobile()", "s.mobile = false", "touchSize" },
	}
	local HUD_MUTANTS = {
		{ "카운트다운 회피 삭제", "\t\tothers.Countdown,\n", "" },
		{ "진영 변경 버튼 회피 삭제", "\t\tothers.ChangeButton,\n", "" },
		{ "건설 열기 버튼 회피 삭제", "\t\tBuildUiState.openButtonRect(uiAll.BuildMenu, garage),\n", "" },
		{ "전투 발사 버튼 회피 삭제", "\t\ttable.insert(avoid, buttons.Fire)\n", "" },
		{ "점프 예약 영역 삭제", "{ Jump = reserved.Jump, Thumbstick = reserved.Thumbstick }", "{ Jump = { x = 0, y = 0, w = 0, h = 0 }, Thumbstick = reserved.Thumbstick }" },
	}
	-- stylua: ignore end

	local function runCheck(name, mutations)
		local ok, result = pcall(CHECKS[name], function(muts, opts)
			return build(muts or mutations or {}, opts)
		end)
		return ok and result == true
	end

	t.test("원본 컨트롤러는 모든 변이 검사를 통과한다", function()
		local failed = {}
		for name in CHECKS do
			if not runCheck(name, {}) then
				table.insert(failed, name)
			end
		end
		table.sort(failed)
		expect(failed).toEqual({})
	end)

	t.test("검사 이름이 모두 변이에 쓰인다(안 쓰이는 검사 없음)", function()
		local used = { avoidsHud = true } -- 버튼 자리 검사는 HUD_MUTANTS 가 쓴다
		for _, mutant in MUTANTS do
			used[mutant[4]] = true
			expect(CHECKS[mutant[4]]).never.toBeNil()
		end
		local unused = {}
		for name in CHECKS do
			if not used[name] then
				table.insert(unused, name)
			end
		end
		table.sort(unused)
		expect(unused).toEqual({})
	end)

	t.test(
		"모든 변이 문자열이 컨트롤러 소스에 정확히 한 번 있다(소스가 바뀌어도 변이가 조용히 무뎌지지 않는다)",
		function()
			for _, mutant in MUTANTS do
				controllerSource({ { mutant[2], mutant[3] } })
			end
			for _, mutant in HUD_MUTANTS do
				controllerSource({ { mutant[2], mutant[3] } })
			end
			expect(true).toBe(true)
		end
	)

	for _, mutant in MUTANTS do
		t.test("변이: " .. mutant[1] .. " → " .. mutant[4] .. " 검사가 잡는다", function()
			expect(runCheck(mutant[4], { { mutant[2], mutant[3] } })).toBe(false)
		end)
	end

	t.test("원본 버튼 자리는 네 화면 모두 다른 HUD 와 겹침 0", function()
		expect(hudCheck({})).toBe(true)
	end)

	for _, mutant in HUD_MUTANTS do
		t.test("변이: " .. mutant[1] .. " → 겹침이 생긴다", function()
			expect(hudCheck({ { mutant[2], mutant[3] } })).toBe(false)
		end)
	end
end
