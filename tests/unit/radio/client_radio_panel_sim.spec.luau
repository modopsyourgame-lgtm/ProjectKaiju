--!nonstrict
-- 11단계 무전 패널(Controllers/RadioController + Ui/RadioPanelView) 시뮬레이션 스펙. 계약: docs/stages/stage-11.md §3.8·§6·§9.2, 결정 D-299·D-300.
-- 사양: "민간인은 주파수 번호를 맞춰야 대화할 수 있다", "클랜 하위 채널은 클랜 섹션 규칙을 따른다", "서버 권한".
-- 확인하는 것: 튜닝(+/- = RadioFrequency.step 결과 번호, 맞추기 = 입력 칸 번호, 끊기 = 인자 없음) 요청 · 클랜 채널 참가/나가기 · 송신 대상 선택(비활성 줄은 요청 없음) ·
--   입력 글자는 버튼을 눌렀을 때만 서버로(숫자만) · 결과 코드 → 문구(Throttled·통신 오류 포함)와 ResultClearSeconds 뒤 지움 · 응답 대기 중 중복 요청 없음 · 낡은 Seq·형식 불량 스냅샷 무시 ·
--   군인(Fixed)은 튜닝 칸 없음 · 서버 안내는 패널이 열려 있으면 메시지 줄.
-- 확인하지 못하는 것: 실제 렌더링·터치 → PROGRESS.md 의 사용자 직접 확인 목록.
local ClientWorld = require("../../support/ClientWorld")

return function(t)
	local expect = t.expect
	local Radio = t.load("shared/Config/Radio")
	local Strings = t.load("shared/Config/Strings")
	local Names = t.load("shared/Names")
	local RadioFrequency = t.load("shared/Logic/RadioFrequency")

	local PANEL_GUI = "RadioPanel"
	local TUNE, JOIN, TARGET = Names.Remote.RadioTune, Names.Remote.RadioJoinClan, Names.Remote.RadioSetTarget
	local TEXT = Strings.Radio
	local FREQ = Radio.Frequency
	local CLEAR = Radio.Client.ResultClearSeconds

	local CLAN_CHANNELS = { { Id = "Ch1", Name = "본부" }, { Id = "Ch2", Name = "정찰" } }

	-- o = { faction, snapshot(덮어쓸 필드) } — 서 있고 패널을 연 상태로 돌려준다
	local function newWorld(o)
		o = o or {}
		local world = ClientWorld.new({
			controllers = { "RadioController" },
			radio = true,
			projectile = true,
			screen = { 1280, 720 },
		})
		world.player.UserId = 7
		local faction = o.faction or "Civilian"
		world.setRadioFaction(faction)
		world.setRadioPhase("Alive")
		local fields = { Faction = faction, Frequency = 300, FrequencyCount = 3, Target = "Frequency" }
		for key, value in o.snapshot or {} do
			fields[key] = value
		end
		world.setRadioSnapshot(world.radioSnapshot(fields))
		world.boot()
		world.input.tap(Radio.Client.PanelKey)
		return world
	end

	local function clanSnapshot(world, extra)
		local fields = {
			Frequency = 300,
			Target = "Frequency",
			HasClan = true,
			ClanChannels = CLAN_CHANNELS,
			ClanCount = 2,
		}
		for key, value in extra or {} do
			fields[key] = value
		end
		return world.radioSnapshot(fields)
	end

	local function get(world, path)
		return world.get(PANEL_GUI, path)
	end

	local function click(world, path)
		world.click(get(world, path))
	end

	local function type_(world, text)
		get(world, "TuneInput").Text = text
		world.flush()
	end

	local function message(world)
		local label = get(world, "Message")
		return label.Visible and label.Text or nil
	end

	local function tuneCalls(world)
		return world.requestsTo(TUNE)
	end

	t.describe("패널 열기·닫기", function()
		t.test("닫기 버튼과 막(바깥) 모두 패널을 닫는다", function()
			local world = newWorld()
			expect(get(world, "Backdrop").Visible).toBe(true)
			get(world, "Scroll").CanvasPosition = world.Vector2.new(0, 100)
			click(world, "Close")
			expect(get(world, "Backdrop").Visible).toBe(false)
			world.input.tap(Radio.Client.PanelKey)
			expect(get(world, "Backdrop").Visible).toBe(true)
			expect(get(world, "Scroll").CanvasPosition.Y).toBe(0)
			world.click(get(world, "Backdrop"))
			expect(get(world, "Backdrop").Visible).toBe(false)
			expect(world.controllers.RadioController.getState().Open).toBe(false)
		end)

		t.test(
			"패널 글자: 제목·주파수·접속자 수·음성 상태·안내가 문구 표대로 나온다",
			function()
				local world = newWorld()
				expect(get(world, "Title").Text).toBe(TEXT.PanelTitle)
				expect(get(world, "FreqText").Text).toBe(string.format(TEXT.FrequencyTuned, 300))
				expect(get(world, "CountText").Text).toBe(string.format(TEXT.MemberCount, 3))
				expect(get(world, "VoiceText").Text).toBe(TEXT.Voice.Yes)
				expect(get(world, "HintText").Text).toBe(string.format(TEXT.HintPc, "H", "Z"))
				expect(get(world, "TuneSet").Text).toBe(TEXT.TuneSet)
				expect(get(world, "TuneLeave").Text).toBe(TEXT.TuneLeave)
			end
		)

		t.test("터치 화면의 안내 문구는 길게 누르기 안내", function()
			local world = ClientWorld.new({
				controllers = { "RadioController" },
				radio = true,
				projectile = true,
				touchOnly = true,
				screen = { 360, 640 },
			})
			world.setRadioFaction("Civilian")
			world.setRadioPhase("Alive")
			world.setRadioSnapshot(world.radioSnapshot({ Frequency = 300, Target = "Frequency" }))
			world.boot()
			local radioButton = world.get("RadioButton", "Button")
			world.releaseButton(radioButton, world.pressButton(radioButton))
			expect(get(world, "HintText").Text).toBe(TEXT.HintTouch)
		end)
	end)

	t.describe("주파수 튜닝(민간인)", function()
		t.test("처음 +/- 는 시작 번호(CivilianStart)를 요청한다(맞춘 번호가 없을 때)", function()
			local world = newWorld()
			world.fireRadioState(world.radioSnapshot({}))
			click(world, "TuneUp")
			click(world, "TuneDown")
			local calls = tuneCalls(world)
			expect(#calls).toBe(2)
			expect(calls[1].args[1]).toBe(FREQ.CivilianStart)
			expect(calls[2].args[1]).toBe(FREQ.CivilianStart)
		end)

		t.test(
			"+ 는 한 칸 위, - 는 한 칸 아래 번호를 요청한다(RadioFrequency.step 과 같다)",
			function()
				local world = newWorld()
				click(world, "TuneUp")
				click(world, "TuneDown")
				local calls = tuneCalls(world)
				expect(calls[1].args[1]).toBe(RadioFrequency.step(FREQ, 300, 1))
				expect(calls[2].args[1]).toBe(RadioFrequency.step(FREQ, 300, -1))
				expect(calls[1].args[1]).toBe(300 + FREQ.Step)
			end
		)

		t.test("군 공용 번호는 건너뛴다: 149 에서 + 는 151", function()
			local world = newWorld({ snapshot = { Frequency = FREQ.Military - FREQ.Step } })
			click(world, "TuneUp")
			expect(tuneCalls(world)[1].args[1]).toBe(FREQ.Military + FREQ.Step)
		end)

		t.test("끝에서 이어 붙는다(Wrap): Max 에서 + 는 Min", function()
			local world = newWorld({ snapshot = { Frequency = FREQ.Max } })
			click(world, "TuneUp")
			expect(tuneCalls(world)[1].args[1]).toBe(FREQ.Min)
		end)

		t.test("맞추기: 입력 칸 번호를 요청하고 성공하면 칸을 비운다", function()
			local world = newWorld()
			type_(world, "305")
			expect(#tuneCalls(world)).toBe(0) -- 타자만으로는 서버로 보내지 않는다
			click(world, "TuneSet")
			local calls = tuneCalls(world)
			expect(#calls).toBe(1)
			expect(calls[1].args[1]).toBe(305)
			expect(get(world, "TuneInput").Text).toBe("")
			expect(message(world)).toBe(TEXT.OkTuned)
		end)

		t.test("실패(Reserved)하면 입력 칸을 남기고 오류 문구를 보인다", function()
			local world = newWorld()
			world.setRadioResult("Tune", false, "Reserved")
			type_(world, tostring(FREQ.Military))
			click(world, "TuneSet")
			expect(get(world, "TuneInput").Text).toBe(tostring(FREQ.Military))
			expect(message(world)).toBe(TEXT.Results.Reserved)
			expect(get(world, "Message").TextColor3).never.toBe(get(world, "Title").TextColor3)
		end)

		t.test(
			"맞추기 버튼은 입력이 번호일 때만, 지금 번호와 다를 때만 켜진다(꺼진 버튼은 요청하지 않는다)",
			function()
				local world = newWorld()
				click(world, "TuneSet") -- 빈 칸
				type_(world, "abc")
				click(world, "TuneSet")
				type_(world, "300") -- 지금 번호와 같다
				click(world, "TuneSet")
				type_(world, "12")
				click(world, "TuneSet") -- 범위 밖
				type_(world, "-305")
				click(world, "TuneSet")
				expect(#tuneCalls(world)).toBe(0)
				type_(world, "301")
				click(world, "TuneSet")
				expect(#tuneCalls(world)).toBe(1)
			end
		)

		t.test(
			"끊기: 인자 없이 요청하고 성공 문구는 OkLeft, 맞춘 번호가 없으면 꺼진다",
			function()
				local world = newWorld()
				click(world, "TuneLeave")
				local calls = tuneCalls(world)
				expect(#calls).toBe(1)
				expect(calls[1].args.n).toBe(0)
				expect(message(world)).toBe(TEXT.OkLeft)
				world.fireRadioState(world.radioSnapshot({}))
				click(world, "TuneLeave")
				expect(#tuneCalls(world)).toBe(1)
			end
		)

		t.test("서버로 가는 값은 번호(숫자)뿐이다", function()
			local world = newWorld()
			type_(world, "305")
			click(world, "TuneSet")
			click(world, "TuneUp")
			click(world, "TuneLeave")
			for _, call in tuneCalls(world) do
				expect(call.args.n <= 1).toBe(true)
				if call.args.n == 1 then
					expect(type(call.args[1])).toBe("number")
				end
			end
		end)

		t.test("군인(Fixed)은 튜닝 칸이 없고 고정 주파수 글자만 보인다", function()
			local world = newWorld({
				faction = "Military",
				snapshot = { Frequency = FREQ.Military, Target = "Frequency" },
			})
			expect(get(world, "TuneRow").Visible).toBe(false)
			expect(get(world, "ActionRow").Visible).toBe(false)
			expect(get(world, "FreqText").Text).toBe(string.format(TEXT.FrequencyFixed, FREQ.Military))
			click(world, "TuneUp")
			click(world, "TuneLeave")
			expect(#tuneCalls(world)).toBe(0)
		end)
	end)

	t.describe("클랜 채널", function()
		t.test("클랜이 없으면 안내 문구만, 채널 줄이 없다", function()
			local world = newWorld()
			expect(get(world, "ClanNote").Text).toBe(TEXT.ClanNoClan)
			expect(get(world, "ClanRows").Visible).toBe(false)
		end)

		t.test(
			"채널 줄: 이름·참가 버튼, 참가 중인 줄은 나가기 버튼과 '참가 중' 표시",
			function()
				local world = newWorld()
				world.fireRadioState(clanSnapshot(world, { ClanChannelId = "Ch2" }))
				expect(get(world, "Clan_Ch1.Name").Text).toBe("본부")
				expect(get(world, "Clan_Ch1.Action").Text).toBe(TEXT.ClanJoin)
				expect(get(world, "Clan_Ch2.Action").Text).toBe(TEXT.ClanLeave)
				expect(get(world, "Clan_Ch2.Detail").Text).toBe(TEXT.ClanJoined)
				expect(get(world, "Clan_Ch1.Detail").Text).toBe("")
			end
		)

		t.test("참가 = 채널 ID 만 보내고, 나가기 = 인자 없음", function()
			local world = newWorld()
			world.fireRadioState(clanSnapshot(world))
			click(world, "Clan_Ch1.Action")
			local calls = world.requestsTo(JOIN)
			expect(#calls).toBe(1)
			expect(calls[1].args[1]).toBe("Ch1")
			expect(calls[1].args.n).toBe(1)
			expect(message(world)).toBe(TEXT.OkClanJoined)
			world.fireRadioState(clanSnapshot(world, { ClanChannelId = "Ch1" }))
			click(world, "Clan_Ch1.Action")
			calls = world.requestsTo(JOIN)
			expect(#calls).toBe(2)
			expect(calls[2].args.n).toBe(0)
			expect(message(world)).toBe(TEXT.OkClanLeft)
		end)

		t.test("채널 목록이 바뀌면 사라진 줄은 지워지고 새 줄이 생긴다", function()
			local world = newWorld()
			world.fireRadioState(clanSnapshot(world))
			world.fireRadioState(clanSnapshot(world, { ClanChannels = { { Id = "Ch3", Name = "신규" } } }))
			expect(get(world, "ClanRows"):FindFirstChild("Clan_Ch1")).toBeNil()
			expect(get(world, "ClanRows"):FindFirstChild("Clan_Ch2")).toBeNil()
			expect(get(world, "Clan_Ch3.Name").Text).toBe("신규")
		end)

		t.test(
			"클랜은 있는데 채널이 없으면 안내 문구, 지원하지 않는 진영도 안내 문구",
			function()
				local world = newWorld()
				world.fireRadioState(clanSnapshot(world, { ClanChannels = {}, ClanCount = 0 }))
				expect(get(world, "ClanNote").Text).toBe(TEXT.ClanNoChannels)
				world.fireRadioState(clanSnapshot(world, { ClanSupported = false }))
				expect(get(world, "ClanNote").Text).toBe(TEXT.ClanUnsupported)
			end
		)
	end)

	t.describe("송신 대상", function()
		t.test(
			"멤버십이 있는 종류만 선택된다: 클랜 채널이 없으면 '클랜 채널' 줄은 요청하지 않는다",
			function()
				local world = newWorld()
				click(world, "Target_Clan")
				expect(#world.requestsTo(TARGET)).toBe(0)
				world.fireRadioState(clanSnapshot(world, { ClanChannelId = "Ch1" }))
				click(world, "Target_Clan")
				local calls = world.requestsTo(TARGET)
				expect(#calls).toBe(1)
				expect(calls[1].args[1]).toBe(Names.RadioTarget.Clan)
				expect(message(world)).toBe(TEXT.OkTarget)
			end
		)

		t.test("선택된 줄은 색이 다르다", function()
			local world = newWorld()
			world.fireRadioState(clanSnapshot(world, { ClanChannelId = "Ch1" }))
			local selected = get(world, "Target_Frequency").BackgroundColor3
			expect(get(world, "Target_Clan").BackgroundColor3).never.toBe(selected)
			world.fireRadioState(clanSnapshot(world, { ClanChannelId = "Ch1", Target = "Clan" }))
			expect(get(world, "Target_Clan").BackgroundColor3).toBe(selected)
		end)
	end)

	t.describe("결과·메시지", function()
		t.test(
			"서버 결과 코드가 문구 표의 문구로 나오고 ResultClearSeconds 뒤에 사라진다",
			function()
				local world = newWorld()
				world.setRadioResult("Tune", false, "WrongFaction")
				click(world, "TuneUp")
				expect(message(world)).toBe(TEXT.Results.WrongFaction)
				world.step(CLEAR - 0.5)
				expect(message(world)).toBe(TEXT.Results.WrongFaction)
				world.step(1)
				expect(message(world)).toBeNil()
			end
		)

		t.test("서버가 응답하지 않거나(nil) 통신 오류면 Throttled 문구", function()
			local world = newWorld()
			world.server[TUNE] = function()
				return nil
			end
			click(world, "TuneUp")
			expect(message(world)).toBe(TEXT.Results.Throttled)
			world.step(CLEAR + 1)
			world.server[TUNE] = function()
				error("통신 오류")
			end
			click(world, "TuneUp")
			expect(message(world)).toBe(TEXT.Results.Throttled)
			world.server[TUNE] = function()
				return "이상한 값", 1
			end
			click(world, "TuneUp")
			expect(message(world)).toBe(TEXT.Results.Throttled)
		end)

		t.test("모르는 코드는 Error 문구", function()
			local world = newWorld()
			world.setRadioResult("Tune", false, "없는코드")
			click(world, "TuneUp")
			expect(message(world)).toBe(TEXT.Results.Error)
		end)

		t.test(
			"응답을 기다리는 동안 다른 요청은 보내지 않는다(응답 뒤에는 다시 보낸다)",
			function()
				local world = newWorld()
				world.server[TUNE] = function()
					return coroutine.yield(ClientWorld.PENDING)
				end
				click(world, "TuneUp")
				click(world, "TuneUp")
				click(world, "TuneDown")
				expect(#tuneCalls(world)).toBe(1)
				expect(world.controllers.RadioController.getState().Busy).toBe(true)
				world.respond(true, "Ok")
				expect(world.controllers.RadioController.getState().Busy).toBe(false)
				expect(message(world)).toBe(TEXT.OkTuned)
				world.server[TUNE] = nil
				click(world, "TuneUp")
				expect(#tuneCalls(world)).toBe(2)
			end
		)

		t.test(
			"서버 안내(송신 끊김)는 패널이 열려 있으면 메시지 줄에 나오고 SetCore 알림은 없다",
			function()
				local world = newWorld()
				world.fireRadioState(
					world.radioSnapshot({ Frequency = 300, Target = "Frequency", Notice = { Code = "Death", Id = 1 } })
				)
				expect(message(world)).toBe(TEXT.Notices.Death)
				expect(#world.chat.notifications()).toBe(0)
				world.step(CLEAR + 1)
				expect(message(world)).toBeNil()
			end
		)
	end)

	t.describe("서버 상태 채택", function()
		t.test("낡은 Seq(같거나 작음)와 형식이 틀린 스냅샷은 무시된다", function()
			local world = newWorld()
			world.fireRadioState(world.radioSnapshot({ Seq = 50, Frequency = 400, Target = "Frequency" }))
			expect(get(world, "FreqText").Text).toBe(string.format(TEXT.FrequencyTuned, 400))
			world.fireRadioState(world.radioSnapshot({ Seq = 50, Frequency = 500, Target = "Frequency" }))
			world.fireRadioState(world.radioSnapshot({ Seq = 49, Frequency = 600, Target = "Frequency" }))
			world.fireRadioState(world.radioSnapshot({ Seq = 51, Voice = "Maybe" }))
			world.fireRadioState(world.radioSnapshot({ Seq = 52, Frequency = 12345 }))
			world.fireRadioState("문자열")
			world.fireRadioState(nil)
			expect(get(world, "FreqText").Text).toBe(string.format(TEXT.FrequencyTuned, 400))
			expect(world.controllers.RadioController.getState().LastSeq).toBe(50)
			world.fireRadioState(world.radioSnapshot({ Seq = 51, Frequency = 410, Target = "Frequency" }))
			expect(get(world, "FreqText").Text).toBe(string.format(TEXT.FrequencyTuned, 410))
		end)

		t.test(
			"Radio.State 가 오기 전 Radio.GetState 응답으로 시작하고, 구독은 이벤트를 받는다",
			function()
				local world = newWorld()
				expect(#world.requestsTo("Radio.GetState")).toBe(1)
				expect(world.controllers.RadioController.getState().LastSeq).toBeGreaterThan(0)
			end
		)

		t.test(
			"Radio.GetState 가 nil(서버 미준비)이면 SnapshotRetrySeconds 뒤에 다시 조회하고, 받으면 멈춘다",
			function()
				local world = ClientWorld.new({ controllers = { "RadioController" }, radio = true, projectile = true })
				world.player.UserId = 7
				world.setRadioFaction("Civilian")
				world.setRadioPhase("Alive")
				world.setRadioSnapshot(false)
				world.boot()
				expect(#world.requestsTo("Radio.GetState")).toBe(1)
				expect(world.logCount("Warn", "무전 상태를 받지 못했다")).toBe(1)
				world.step(Radio.Client.SnapshotRetrySeconds + 0.2)
				expect(#world.requestsTo("Radio.GetState")).toBe(2)
				world.setRadioSnapshot(world.radioSnapshot({ Frequency = 300, Target = "Frequency" }))
				world.step(Radio.Client.SnapshotRetrySeconds + 0.2)
				expect(#world.requestsTo("Radio.GetState")).toBe(3)
				world.step(Radio.Client.SnapshotRetrySeconds * 3)
				expect(#world.requestsTo("Radio.GetState")).toBe(3)
				expect(world.pendingTimers()).toBe(0)
			end
		)

		t.test(
			"진영을 고르기 전에는 재시도하지 않고, 진영이 정해지면 다시 조회한다",
			function()
				local world = ClientWorld.new({ controllers = { "RadioController" }, radio = true, projectile = true })
				world.setRadioSnapshot(false)
				world.boot()
				world.step(Radio.Client.SnapshotRetrySeconds * 3)
				expect(#world.requestsTo("Radio.GetState")).toBe(1)
				expect(world.logCount("Warn", "무전 상태를 받지 못했다")).toBe(0)
				world.setRadioSnapshot(nil)
				world.setRadioFaction("Civilian")
				world.step(0.2)
				expect(#world.requestsTo("Radio.GetState")).toBe(2)
			end
		)
	end)
end
