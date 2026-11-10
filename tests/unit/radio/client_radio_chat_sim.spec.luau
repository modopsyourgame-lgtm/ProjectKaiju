--!nonstrict
-- 11단계 채팅 입력창 대상 전환·서버 안내 알림(Controllers/RadioController) 시뮬레이션 스펙. 계약: docs/stages/stage-11.md §3.8, 결정 D-299.
-- 사양: "텍스트: TextChatService 로 주파수마다 TextChannel 을 만든다(필터링·자동 번역은 Roblox 기본 그대로, 자체 번역 구현 금지)".
-- 확인하는 것: ChatInputBarConfiguration.TargetTextChannel 이 처음에는 일반 채팅(RBXGeneral) · 채팅 대상 '무전' = 서버가 만든 채널 이름의 채널(없으면 나타날 때까지 일반 채팅) ·
--   무전 채널이 사라지면 일반으로 · 진영이 바뀌면(낡은 스냅샷) 일반으로 · 같은 값은 다시 대입하지 않음 · 비활성 줄은 무시 · ChatTargetDefault 설정 ·
--   서버 안내(Notice)는 패널이 닫혀 있을 때 SetCore 알림(같은 Id 는 한 번, 실패하면 재시도하고 포기) · 자체 SendAsync 없음.
-- 확인하지 못하는 것: 엔진의 채팅 UI·필터·번역 → 게시 후 계정 2개 확인(PROGRESS.md 의 사용자 직접 확인 목록).
local ClientWorld = require("../../support/ClientWorld")

return function(t)
	local expect = t.expect
	local Radio = t.load("shared/Config/Radio")
	local Strings = t.load("shared/Config/Strings")
	local Ui = t.load("shared/Config/Ui")

	local PANEL_GUI = "RadioPanel"
	local TEXT = Strings.Radio
	local FREQ_CHANNEL = Radio.Text.FrequencyNamePrefix .. "300"
	local CLAN_CHANNEL = Radio.Text.ClanNamePrefix .. "Clan_A_Ch1"
	local GENERAL = "RBXGeneral"

	local function newWorld(o)
		o = o or {}
		local world = ClientWorld.new({
			controllers = { "RadioController" },
			radio = true,
			projectile = true,
			screen = { 1280, 720 },
			config = o.config,
		})
		world.player.UserId = 7
		world.setRadioFaction("Civilian")
		world.setRadioPhase("Alive")
		world.setRadioSnapshot(
			world.radioSnapshot(
				o.snapshot or { Frequency = 300, Target = "Frequency", TargetChannelName = FREQ_CHANNEL }
			)
		)
		world.boot()
		return world
	end

	local function openPanel(world)
		world.input.tap(Radio.Client.PanelKey)
	end

	local function click(world, path)
		world.click(world.get(PANEL_GUI, path))
	end

	t.describe("채팅 입력창 대상", function()
		t.test(
			"처음 대상은 일반 채팅(RBXGeneral)이고 불필요하게 다시 대입하지 않는다",
			function()
				local world = newWorld()
				world.chat.addChannel(FREQ_CHANNEL)
				expect(world.chat.targetName()).toBe(GENERAL)
				expect(world.chat.targetSets()).toBe(0)
			end
		)

		t.test(
			"'무전 채팅' 을 고르면 서버가 만든 채널로, '일반 채팅' 을 고르면 RBXGeneral 로 바뀐다",
			function()
				local world = newWorld()
				local channel = world.chat.addChannel(FREQ_CHANNEL)
				openPanel(world)
				click(world, "Chat_Radio")
				expect(world.chat.target()).toBe(channel)
				expect(world.chat.targetName()).toBe(FREQ_CHANNEL)
				click(world, "Chat_General")
				expect(world.chat.targetName()).toBe(GENERAL)
				expect(world.chat.targetSets()).toBe(2)
				click(world, "Chat_General")
				expect(world.chat.targetSets()).toBe(2) -- 같은 값은 다시 대입하지 않는다
			end
		)

		t.test("선택된 채팅 대상 줄은 색이 다르다", function()
			local world = newWorld()
			world.chat.addChannel(FREQ_CHANNEL)
			openPanel(world)
			local selected = world.get(PANEL_GUI, "Chat_General").BackgroundColor3
			expect(world.get(PANEL_GUI, "Chat_Radio").BackgroundColor3).never.toBe(selected)
			click(world, "Chat_Radio")
			expect(world.get(PANEL_GUI, "Chat_Radio").BackgroundColor3).toBe(selected)
		end)

		t.test(
			"채널이 아직 복제되지 않았으면 일반 채팅 그대로 두고, 나타나면 바로 바꾼다(ChildAdded)",
			function()
				local world = newWorld()
				openPanel(world)
				click(world, "Chat_Radio")
				expect(world.chat.targetName()).toBe(GENERAL)
				expect(world.logCount("Error", "")).toBe(0)
				world.chat.addChannel(FREQ_CHANNEL)
				expect(world.chat.targetName()).toBe(FREQ_CHANNEL)
			end
		)

		t.test(
			"송신 대상이 바뀌어 채널 이름이 달라지면 '무전 채팅' 대상도 새 채널로 따라간다",
			function()
				local world = newWorld()
				world.chat.addChannel(FREQ_CHANNEL)
				local clan = world.chat.addChannel(CLAN_CHANNEL)
				openPanel(world)
				click(world, "Chat_Radio")
				world.fireRadioState(world.radioSnapshot({
					Frequency = 300,
					Target = "Clan",
					HasClan = true,
					ClanChannelId = "Ch1",
					ClanChannels = { { Id = "Ch1", Name = "본부" } },
					TargetChannelName = CLAN_CHANNEL,
				}))
				expect(world.chat.target()).toBe(clan)
			end
		)

		t.test(
			"무전 채널이 없으면(대상 없음·끊기) '무전 채팅' 줄은 눌러도 아무 일도 없다",
			function()
				local world = newWorld({ snapshot = { Frequency = 300 } })
				world.chat.addChannel(FREQ_CHANNEL)
				openPanel(world)
				click(world, "Chat_Radio")
				expect(world.chat.targetName()).toBe(GENERAL)
				expect(world.controllers.RadioController.getState().ChatMode).toBe("General")
			end
		)

		t.test(
			"무전 채팅 중 채널이 없어지면(끊기) 일반 채팅으로 돌아가고, 채널이 다시 생겨도 저절로 돌아가지 않는다",
			function()
				local world = newWorld()
				world.chat.addChannel(FREQ_CHANNEL)
				openPanel(world)
				click(world, "Chat_Radio")
				expect(world.chat.targetName()).toBe(FREQ_CHANNEL)
				world.fireRadioState(world.radioSnapshot({}))
				expect(world.chat.targetName()).toBe(GENERAL)
				expect(world.controllers.RadioController.getState().ChatMode).toBe("General")
				world.fireRadioState(
					world.radioSnapshot({ Frequency = 300, Target = "Frequency", TargetChannelName = FREQ_CHANNEL })
				)
				expect(world.chat.targetName()).toBe(GENERAL)
			end
		)

		t.test("무전 채널 객체가 사라지면(removeChannel) 일반 채팅으로 돌아간다", function()
			local world = newWorld()
			world.chat.addChannel(FREQ_CHANNEL)
			openPanel(world)
			click(world, "Chat_Radio")
			world.chat.removeChannel(FREQ_CHANNEL)
			expect(world.chat.targetName()).toBe(GENERAL)
		end)

		t.test("진영이 바뀌어 낡은 스냅샷이 되면 일반 채팅으로 돌아간다", function()
			local world = newWorld()
			world.chat.addChannel(FREQ_CHANNEL)
			openPanel(world)
			click(world, "Chat_Radio")
			world.setRadioFaction("Military")
			expect(world.chat.targetName()).toBe(GENERAL)
		end)

		t.test(
			"Config.Radio.Client.ChatTargetDefault = Radio 면 채널이 있을 때 처음부터 무전 채널",
			function()
				local world = newWorld({
					config = function(config)
						config.Radio.Client.ChatTargetDefault = "Radio"
					end,
				})
				world.chat.addChannel(FREQ_CHANNEL)
				expect(world.chat.targetName()).toBe(FREQ_CHANNEL)
			end
		)

		t.test(
			"자체 필터·번역을 하지 않는다: 컨트롤러가 TextChannel 에 보내는 것은 없다(대상 지정뿐)",
			function()
				local world = newWorld()
				local channel = world.chat.addChannel(FREQ_CHANNEL)
				openPanel(world)
				click(world, "Chat_Radio")
				expect(channel.SendAsync).toBeNil()
			end
		)
	end)

	t.describe("서버 안내 알림(패널이 닫혀 있을 때)", function()
		local function notice(world, code, id)
			world.fireRadioState(world.radioSnapshot({
				Frequency = 300,
				Target = "Frequency",
				Notice = { Code = code, Id = id },
			}))
		end

		t.test(
			"새 안내는 SetCore(SendNotification) 로 제목·문구·표시 시간과 함께 한 번 띄운다",
			function()
				local world = newWorld()
				notice(world, "Death", 1)
				local list = world.chat.notifications()
				expect(#list).toBe(1)
				expect(list[1].Name).toBe("SendNotification")
				expect(list[1].Value.Title).toBe(TEXT.NoticeTitle)
				expect(list[1].Value.Text).toBe(TEXT.Notices.Death)
				expect(list[1].Value.Duration).toBe(Radio.Client.NoticeSeconds)
			end
		)

		t.test("같은 Id 는 다시 띄우지 않고 새 Id 는 띄운다", function()
			local world = newWorld()
			notice(world, "MaxSeconds", 1)
			world.fireRadioState(world.radioSnapshot({
				Frequency = 300,
				Target = "Frequency",
				Notice = { Code = "MaxSeconds", Id = 1 },
			}))
			expect(#world.chat.notifications()).toBe(1)
			notice(world, "MaxSeconds", 2)
			expect(#world.chat.notifications()).toBe(2)
		end)

		t.test("송신 거절 코드(NoVoice 등)도 Results 문구로 알린다", function()
			local world = newWorld()
			notice(world, "NoVoice", 1)
			expect(world.chat.notifications()[1].Value.Text).toBe(TEXT.Results.NoVoice)
		end)

		t.test("문구가 없는 안내는 띄우지 않는다", function()
			local world = newWorld()
			notice(world, "없는안내", 1)
			expect(#world.chat.notifications()).toBe(0)
		end)

		t.test(
			"코어 스크립트가 준비되기 전(SetCore 실패)에는 NoticeRetrySeconds 간격으로 다시 시도한다",
			function()
				local world = newWorld()
				world.chat.failSetCore(2)
				notice(world, "Faction", 1)
				expect(#world.chat.notifications()).toBe(0)
				world.step(Ui.Radio.NoticeRetrySeconds * 2 + 0.2)
				local list = world.chat.notifications()
				expect(#list).toBe(1)
				expect(list[1].Value.Text).toBe(TEXT.Notices.Faction)
				expect(world.pendingTimers()).toBe(0)
			end
		)

		t.test(
			"계속 실패하면 NoticeRetryAttempts 번 시도하고 포기한다(경고 로그 한 줄)",
			function()
				local world = newWorld()
				world.chat.failSetCore(100)
				notice(world, "Faction", 1)
				world.step(Ui.Radio.NoticeRetrySeconds * (Ui.Radio.NoticeRetryAttempts + 2))
				expect(#world.chat.notifications()).toBe(0)
				expect(world.pendingTimers()).toBe(0)
				expect(world.logCount("Warn", "무전 알림")).toBe(1)
			end
		)

		t.test("패널이 열려 있으면 SetCore 알림 대신 패널 메시지 줄에 보인다", function()
			local world = newWorld()
			openPanel(world)
			notice(world, "ChannelGone", 1)
			expect(#world.chat.notifications()).toBe(0)
			expect(world.get(PANEL_GUI, "Message").Text).toBe(TEXT.Notices.ChannelGone)
		end)
	end)
end
