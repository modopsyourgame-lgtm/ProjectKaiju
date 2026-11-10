--!nonstrict
-- 11단계 RadioUiState 스펙: 스냅샷 파싱 방어·Seq 채택·버튼 상태(Talking → NoChannel → TextOnly → Idle)·compute(버튼 글자·패널 모델·결과 메시지 창)·문구 도우미·
-- 버튼 자리 격자 탐색(겹침 0 우선·선호점·동률 순서)·패널 크기·누르기 제스처(짧게 = 패널, 길게 = 송신). 사양: "PC 와 모바일 모두 지원(무전 송신 버튼 포함)" / "음성 자격이 없는 유저는 텍스트 무전만".
-- 계약: docs/stages/stage-11.md §3.5·§6, 결정 D-299·D-300.
return function(t)
	local expect = t.expect
	local RadioUiState = t.load("shared/Logic/RadioUiState")
	local Radio = t.load("shared/Config/Radio")
	local Ui = t.load("shared/Config/Ui")
	local Strings = t.load("shared/Config/Strings")
	local Access = t.load("shared/Data/RadioAccess")
	local R = Strings.Radio
	local UI = Ui.Radio

	local function snapshot(extra)
		local s = {
			Seq = 1,
			Faction = "Civilian",
			Mode = "Tunable",
			Frequency = nil,
			FrequencyCount = 0,
			ClanSupported = true,
			HasClan = false,
			ClanChannels = {},
			ClanChannelId = nil,
			ClanCount = 0,
			Target = nil,
			TargetChannelName = nil,
			Voice = "Yes",
			Transmitting = false,
			Notice = nil,
		}
		for key, value in extra or {} do
			s[key] = if value == "<nil>" then nil else value -- "<nil>" = 그 필드를 지운다
		end
		return s
	end

	local function input(extra)
		local i = {
			Faction = "Civilian",
			Phase = "Alive",
			AlivePhase = "Alive",
			Snapshot = snapshot({
				Frequency = 300,
				FrequencyCount = 4,
				Target = "Frequency",
				TargetChannelName = "RadioFreq_300",
			}),
			ParsedInput = nil,
			ChatMode = "General",
			Strings = Strings,
			Cfg = Radio,
			Ui = UI,
			IsTouch = false,
			Now = 100,
			Result = nil,
			Keys = { Panel = "H", Talk = "Z" },
		}
		for key, value in extra or {} do
			i[key] = if value == "<nil>" then nil else value
		end
		return i
	end

	t.describe("parseSnapshot / acceptSnapshot", function()
		local function parse(payload)
			return RadioUiState.parseSnapshot(Radio, Access, payload)
		end

		t.test("유효한 스냅샷은 새 표로 돌려준다(원본과 다른 표, 내용은 같다)", function()
			local payload = snapshot({
				Seq = 7,
				Frequency = 300,
				FrequencyCount = 3,
				HasClan = true,
				ClanChannels = { { Id = "Ch1", Name = "본대" } },
				ClanChannelId = "Ch1",
				ClanCount = 2,
				Target = "Clan",
				TargetChannelName = "RadioClan_X",
				Notice = { Code = "Death", Id = 4 },
			})
			local parsed = parse(payload)
			expect(parsed).toEqual(payload)
			expect(parsed).never.toBe(payload)
			expect(parsed.ClanChannels).never.toBe(payload.ClanChannels)
			expect(parse(snapshot({ Faction = "Military", Mode = "Fixed", Frequency = Radio.Frequency.Military }))).never.toBeNil()
		end)

		t.test("표가 아니거나 Seq 가 유한한 숫자가 아니면 nil", function()
			for _, payload in { 5, "x", true } do
				expect(parse(payload)).toBeNil()
			end
			expect(parse(nil)).toBeNil()
			for _, seq in { "1", 0 / 0, math.huge } do
				expect(parse(snapshot({ Seq = seq }))).toBeNil()
			end
		end)

		t.test("진영·Mode 가 access 와 어긋나면 nil(괴수 Mode None 포함)", function()
			expect(parse(snapshot({ Faction = "Alien" }))).toBeNil()
			expect(parse(snapshot({ Faction = 5 }))).toBeNil()
			expect(parse(snapshot({ Mode = "Fixed" }))).toBeNil() -- 민간인은 Tunable
			expect(parse(snapshot({ Faction = "Military", Mode = "Tunable" }))).toBeNil()
			expect(parse(snapshot({ Faction = "Monster", Mode = "None" }))).toBeNil()
			expect(parse(snapshot({ Faction = "Monster", Mode = "Tunable" }))).toBeNil()
			expect(parse(snapshot({ Mode = "Weird" }))).toBeNil()
		end)

		t.test("주파수: 범위 안 정수만(끝 값 통과)", function()
			expect(parse(snapshot({ Frequency = Radio.Frequency.Min }))).never.toBeNil()
			expect(parse(snapshot({ Frequency = Radio.Frequency.Max }))).never.toBeNil()
			for _, value in { Radio.Frequency.Min - 1, Radio.Frequency.Max + 1, 300.5, "300", 0 / 0 } do
				expect(parse(snapshot({ Frequency = value }))).toBeNil()
			end
		end)

		t.test("개수는 0 이상 정수, 불리언·열거 필드는 정확한 값만", function()
			for _, field in { "FrequencyCount", "ClanCount" } do
				for _, value in { -1, 1.5, "1", 0 / 0 } do
					expect(parse(snapshot({ [field] = value }))).toBeNil()
				end
				expect(parse(snapshot({ [field] = 0 }))).never.toBeNil()
			end
			for _, field in { "ClanSupported", "HasClan", "Transmitting" } do
				expect(parse(snapshot({ [field] = "true" }))).toBeNil()
				expect(parse(snapshot({ [field] = 1 }))).toBeNil()
			end
			expect(parse(snapshot({ Target = "Both" }))).toBeNil()
			expect(parse(snapshot({ Target = 5 }))).toBeNil()
			expect(parse(snapshot({ Voice = "Maybe" }))).toBeNil()
			expect(parse(snapshot({ Voice = "<nil>" }))).toBeNil()
			for _, voice in { "Yes", "No", "Unknown" } do
				expect(parse(snapshot({ Voice = voice }))).never.toBeNil()
			end
		end)

		t.test("클랜 채널 목록: 각 Id(1~MaxIdLength)·Name(1~64) 문자열", function()
			local long = string.rep("a", Radio.Service.MaxIdLength)
			expect(parse(snapshot({ ClanChannels = { { Id = long, Name = string.rep("n", 64) } } }))).never.toBeNil()
			for _, entry in
				{
					{ Id = "", Name = "n" },
					{ Id = long .. "a", Name = "n" },
					{ Id = "c", Name = "" },
					{ Id = "c", Name = string.rep("n", 65) },
					{ Id = 5, Name = "n" },
					{ Id = "c" },
					{ Name = "n" },
					"문자열",
				}
			do
				expect(parse(snapshot({ ClanChannels = { entry } }))).toBeNil()
			end
			expect(parse(snapshot({ ClanChannels = "x" }))).toBeNil()
			expect(parse(snapshot({ ClanChannels = "<nil>" }))).toBeNil()
			expect(parse(snapshot({ ClanChannelId = "" }))).toBeNil()
			expect(parse(snapshot({ ClanChannelId = 5 }))).toBeNil()
			expect(parse(snapshot({ TargetChannelName = 5 }))).toBeNil()
		end)

		t.test("Notice 는 nil 이거나 { Code 문자열, Id 유한한 숫자 }", function()
			expect(parse(snapshot({ Notice = { Code = "Death", Id = 1 } }))).never.toBeNil()
			for _, notice in
				{ { Code = 5, Id = 1 }, { Code = "x", Id = "1" }, { Code = "x", Id = 0 / 0 }, { Code = "x" }, "x" }
			do
				expect(parse(snapshot({ Notice = notice }))).toBeNil()
			end
		end)

		t.test(
			"acceptSnapshot: 처음이거나 더 큰 Seq 만 채택(같거나 낮으면 거절, 숫자가 아니면 거절)",
			function()
				expect(RadioUiState.acceptSnapshot(nil, 1)).toBe(true)
				expect(RadioUiState.acceptSnapshot(5, 6)).toBe(true)
				expect(RadioUiState.acceptSnapshot(5, 5)).toBe(false)
				expect(RadioUiState.acceptSnapshot(5, 4)).toBe(false)
				for _, seq in { "6", 0 / 0, math.huge, true } do
					expect(RadioUiState.acceptSnapshot(5, seq)).toBe(false)
					expect(RadioUiState.acceptSnapshot(nil, seq)).toBe(false)
				end
				expect(RadioUiState.acceptSnapshot(nil, nil)).toBe(false)
			end
		)
	end)

	t.describe("buttonState", function()
		local function state(extra, phase)
			return RadioUiState.buttonState(snapshot(extra), phase or "Alive", "Alive")
		end

		t.test("보이지 않음: 스냅샷 없음 · Mode 없음 · 살아 있는 단계가 아님", function()
			expect(RadioUiState.buttonState(nil, "Alive", "Alive")).toBeNil()
			expect(state({ Mode = "<nil>" })).toBeNil()
			expect(state({}, "Dead")).toBeNil()
			expect(state({}, "Spawning")).toBeNil()
			expect(RadioUiState.buttonState(snapshot(), nil, "Alive")).toBeNil()
		end)

		t.test("순서: Talking → NoChannel → TextOnly → Idle", function()
			expect(state({ Transmitting = true, Target = nil, Voice = "No" })).toBe("Talking")
			expect(state({ Target = nil, Voice = "No" })).toBe("NoChannel")
			expect(state({ Target = "Frequency", Voice = "No" })).toBe("TextOnly")
			expect(state({ Target = "Frequency", Voice = "Unknown" })).toBe("TextOnly")
			expect(state({ Target = "Frequency", Voice = "Yes" })).toBe("Idle")
		end)
	end)

	t.describe("compute — 버튼", function()
		t.test("보이지 않으면 ButtonVisible = false, 빈 패널(목록이 모두 비어 있다)", function()
			for _, extra in { { Snapshot = "<nil>" }, { Phase = "Dead" } } do
				local vm = RadioUiState.compute(input(extra))
				expect(vm.ButtonVisible).toBe(false)
				expect(vm.ButtonState).toBeNil()
				expect(vm.ButtonText).toBe(R.ButtonText)
				expect(vm.Panel.Clan.Rows).toEqual({})
				expect(vm.Panel.Targets).toEqual({})
				expect(vm.Panel.Chat).toEqual({})
				expect(vm.Panel.MessageText).toBeNil()
			end
		end)

		t.test(
			"글자: Talking = 송신 중 · TextOnly = PC 는 텍스트 무전 표시, 터치는 기본 글자 · PC 에서 주파수가 있으면 번호가 붙는다",
			function()
				local talking =
					input({ Snapshot = snapshot({ Frequency = 300, Target = "Frequency", Transmitting = true }) })
				expect(RadioUiState.compute(talking).ButtonText).toBe(R.ButtonTalking)
				talking.IsTouch = true
				expect(RadioUiState.compute(talking).ButtonText).toBe(R.ButtonTalking)

				local textOnly = input({ Snapshot = snapshot({ Frequency = 300, Target = "Frequency", Voice = "No" }) })
				expect(RadioUiState.compute(textOnly).ButtonState).toBe("TextOnly")
				expect(RadioUiState.compute(textOnly).ButtonText).toBe(R.ButtonNoVoice)
				textOnly.IsTouch = true
				expect(RadioUiState.compute(textOnly).ButtonText).toBe(R.ButtonText)

				local idle = input({ Snapshot = snapshot({ Frequency = 300, Target = "Frequency" }) })
				expect(RadioUiState.compute(idle).ButtonState).toBe("Idle")
				expect(RadioUiState.compute(idle).ButtonText).toBe(string.format(R.ButtonTextPc, 300))
				idle.IsTouch = true
				expect(RadioUiState.compute(idle).ButtonText).toBe(R.ButtonText)

				local noFrequency = input({ Snapshot = snapshot({}) })
				expect(RadioUiState.compute(noFrequency).ButtonState).toBe("NoChannel")
				expect(RadioUiState.compute(noFrequency).ButtonText).toBe(R.ButtonText)
			end
		)

		t.test("클랜 채널만 있고 주파수가 없는 PC 버튼은 기본 글자", function()
			local vm = RadioUiState.compute(input({ Snapshot = snapshot({ Target = "Clan", ClanChannelId = "Ch1" }) }))
			expect(vm.ButtonText).toBe(R.ButtonText)
		end)
	end)

	t.describe("compute — 패널", function()
		local function panel(extra)
			return RadioUiState.compute(input(extra)).Panel
		end

		t.test(
			"민간인 주파수 줄: 번호·접속자 수·버튼 활성 조건(맞추기는 새 번호일 때만)",
			function()
				local p = panel({ ParsedInput = 301 })
				expect(p.Title).toBe(R.PanelTitle)
				expect(p.Frequency.Text).toBe(string.format(R.FrequencyTuned, 300))
				expect(p.Frequency.Mode).toBe("Tunable")
				expect(p.Frequency.CanTune).toBe(true)
				expect(p.Frequency.DownEnabled).toBe(true)
				expect(p.Frequency.UpEnabled).toBe(true)
				expect(p.Frequency.InputEnabled).toBe(true)
				expect(p.Frequency.SetEnabled).toBe(true)
				expect(p.Frequency.LeaveEnabled).toBe(true)
				expect(p.Frequency.CountText).toBe(string.format(R.MemberCount, 4))
				expect(panel({ ParsedInput = 300 }).Frequency.SetEnabled).toBe(false) -- 이미 그 번호
				expect(panel({ ParsedInput = nil }).Frequency.SetEnabled).toBe(false)
			end
		)

		t.test(
			"민간인이 아직 채널이 없으면 '없음' 글자·끊기 비활성·접속자 수 없음",
			function()
				local p = panel({ Snapshot = snapshot({}), ParsedInput = 301 })
				expect(p.Frequency.Text).toBe(R.FrequencyNone)
				expect(p.Frequency.LeaveEnabled).toBe(false)
				expect(p.Frequency.CountText).toBeNil()
				expect(p.Frequency.SetEnabled).toBe(true)
			end
		)

		t.test("군인(Fixed): 고정 글자·튜닝 전부 비활성·접속자 수는 있다", function()
			local p = panel({
				Snapshot = snapshot({
					Faction = "Military",
					Mode = "Fixed",
					Frequency = Radio.Frequency.Military,
					FrequencyCount = 12,
					Target = "Frequency",
				}),
				ParsedInput = 301,
			})
			expect(p.Frequency.Text).toBe(string.format(R.FrequencyFixed, Radio.Frequency.Military))
			expect(p.Frequency.CanTune).toBe(false)
			expect(p.Frequency.DownEnabled).toBe(false)
			expect(p.Frequency.UpEnabled).toBe(false)
			expect(p.Frequency.InputEnabled).toBe(false)
			expect(p.Frequency.SetEnabled).toBe(false)
			expect(p.Frequency.LeaveEnabled).toBe(false)
			expect(p.Frequency.CountText).toBe(string.format(R.MemberCount, 12))
		end)

		t.test("클랜 구역 모드: 지원 안 함 → 클랜 없음 → 채널 없음 → 목록", function()
			local p = panel({
				Snapshot = snapshot({
					ClanSupported = false,
					HasClan = true,
					ClanChannels = { { Id = "a", Name = "A" } },
				}),
			})
			expect(p.Clan.Mode).toBe("Unsupported")
			expect(p.Clan.NoteText).toBe(R.ClanUnsupported)
			expect(p.Clan.Rows).toEqual({})
			p = panel({ Snapshot = snapshot({ HasClan = false }) })
			expect(p.Clan.Mode).toBe("NoClan")
			expect(p.Clan.NoteText).toBe(R.ClanNoClan)
			p = panel({ Snapshot = snapshot({ HasClan = true }) })
			expect(p.Clan.Mode).toBe("NoChannels")
			expect(p.Clan.NoteText).toBe(R.ClanNoChannels)
			expect(p.Clan.Header).toBe(R.ClanHeader)
			p = panel({ Snapshot = snapshot({ HasClan = true, ClanChannels = { { Id = "a", Name = "A" } } }) })
			expect(p.Clan.Mode).toBe("List")
			expect(p.Clan.NoteText).toBeNil()
		end)

		t.test(
			"클랜 채널 줄: 참가 중인 줄은 Joined·나가기만, 나머지는 참가만(이름에 인원 글자를 붙이지 않는다)",
			function()
				local p = panel({
					Snapshot = snapshot({
						HasClan = true,
						ClanChannels = { { Id = "a", Name = "본대" }, { Id = "b", Name = "정찰" } },
						ClanChannelId = "b",
						ClanCount = 5,
						Target = "Clan",
					}),
				})
				expect(p.Clan.Rows).toEqual({
					{ Id = "a", Name = "본대", Joined = false, JoinEnabled = true, LeaveEnabled = false },
					{ Id = "b", Name = "정찰", Joined = true, JoinEnabled = false, LeaveEnabled = true },
				})
			end
		)

		t.test(
			"송신 대상 줄은 Data/RadioAccess.Targets 순서, 그 종류의 멤버십이 있을 때만 활성",
			function()
				local p = panel({
					Snapshot = snapshot({ Frequency = 300, HasClan = true, ClanChannelId = nil, Target = "Frequency" }),
				})
				expect(p.Targets).toEqual({
					{ Target = "Frequency", Text = R.Targets.Frequency, Selected = true, Enabled = true },
					{ Target = "Clan", Text = R.Targets.Clan, Selected = false, Enabled = false },
				})
				p = panel({
					Snapshot = snapshot({
						ClanChannelId = "x",
						HasClan = true,
						ClanChannels = { { Id = "x", Name = "X" } },
						Target = "Clan",
					}),
				})
				expect(p.Targets[1].Enabled).toBe(false)
				expect(p.Targets[2].Enabled).toBe(true)
				expect(p.Targets[2].Selected).toBe(true)
				expect(panel({ Access = { Targets = { "Clan", "Frequency" } } }).Targets[1].Target).toBe("Clan")
			end
		)

		t.test(
			"채팅 대상 줄: 일반은 항상 활성, 무전은 대상 채널 이름이 있을 때만, 선택은 ChatMode",
			function()
				local p = panel({ ChatMode = "Radio" })
				expect(p.Chat).toEqual({
					{ Mode = "General", Text = R.ChatGeneral, Selected = false, Enabled = true },
					{ Mode = "Radio", Text = R.ChatRadio, Selected = true, Enabled = true },
				})
				p = panel({ Snapshot = snapshot({}), ChatMode = "General" })
				expect(p.Chat[1].Selected).toBe(true)
				expect(p.Chat[2].Enabled).toBe(false)
			end
		)

		t.test(
			"음성 줄은 Voice 값대로, 힌트는 PC 키 이름(없으면 키 그대로)·터치 안내",
			function()
				for _, voice in { "Yes", "No", "Unknown" } do
					expect(panel({ Snapshot = snapshot({ Voice = voice }) }).VoiceText).toBe(R.Voice[voice])
				end
				expect(panel({}).HintText).toBe(string.format(R.HintPc, "H", "Z"))
				expect(panel({ Keys = { Panel = "Q9", Talk = "Z" } }).HintText).toBe(string.format(R.HintPc, "Q9", "Z"))
				expect(panel({ IsTouch = true }).HintText).toBe(R.HintTouch)
			end
		)

		t.test(
			"결과 메시지: 창 안(0 <= 경과 < ResultClearSeconds)일 때만 — Ok 는 OkKey 문구, 실패는 코드 문구(오류 표시)",
			function()
				local clear = Radio.Client.ResultClearSeconds
				local function message(result, now)
					local p = panel({ Result = result, Now = now })
					return p.MessageText, p.MessageIsError
				end
				local ok = { Code = "Ok", Ok = true, At = 100, OkKey = "OkTuned" }
				local text, isError = message(ok, 100)
				expect(text).toBe(R.OkTuned)
				expect(isError).toBe(false)
				expect(message(ok, 100 + clear - 0.001)).toBe(R.OkTuned)
				expect(message(ok, 100 + clear)).toBeNil()
				expect(message(ok, 99.999)).toBeNil() -- 미래 시각
				text, isError = message({ Code = "Reserved", Ok = false, At = 100 }, 101)
				expect(text).toBe(R.Results.Reserved)
				expect(isError).toBe(true)
				text, isError = message({ Code = "모르는코드", Ok = false, At = 100 }, 101)
				expect(text).toBe(R.Results.Error)
				expect(isError).toBe(true)
				text, isError = message({ Code = "Ok", Ok = true, At = 100 }, 101) -- OkKey 없음
				expect(text).toBeNil()
				expect(isError).toBe(false)
				expect(message({ Code = "Ok", Ok = true, At = 100, OkKey = "NoSuchKey" }, 101)).toBeNil()
				expect(message(nil, 100)).toBeNil()
				for _, key in { "OkTuned", "OkLeft", "OkClanJoined", "OkClanLeft", "OkTarget" } do
					expect(message({ Code = "Ok", Ok = true, At = 100, OkKey = key }, 100)).toBe(R[key])
				end
			end
		)

		t.test("설정에 Strings 키가 빠지면 오류(조용히 빈 글자를 내지 않는다)", function()
			local broken = table.clone(Strings)
			broken.Radio = table.clone(R)
			broken.Radio.PanelTitle = nil
			expect(function()
				RadioUiState.compute(input({ Strings = broken }))
			end).toThrow("PanelTitle")
		end)

		t.test("입력(스냅샷)을 바꾸지 않는다", function()
			local given = input({ ParsedInput = 301 })
			local before = snapshot({
				Frequency = 300,
				FrequencyCount = 4,
				Target = "Frequency",
				TargetChannelName = "RadioFreq_300",
			})
			RadioUiState.compute(given)
			expect(given.Snapshot).toEqual(before)
		end)
	end)

	t.describe("messageFor·noticeText·chatChannelName", function()
		t.test("messageFor: 코드 문구, 없으면 Error 문구", function()
			expect(RadioUiState.messageFor(Strings, "NoVoice")).toBe(R.Results.NoVoice)
			expect(RadioUiState.messageFor(Strings, "Throttled")).toBe(R.Results.Throttled)
			expect(RadioUiState.messageFor(Strings, "Nope")).toBe(R.Results.Error)
			expect(RadioUiState.messageFor(Strings, nil)).toBe(R.Results.Error)
			expect(RadioUiState.messageFor(Strings, 5)).toBe(R.Results.Error)
		end)

		t.test("noticeText: Notices 우선, 없으면 Results(송신 거절 코드), 둘 다 없으면 nil", function()
			expect(RadioUiState.noticeText(Strings, { Code = "Death", Id = 1 })).toBe(R.Notices.Death)
			expect(RadioUiState.noticeText(Strings, { Code = "MaxSeconds", Id = 1 })).toBe(R.Notices.MaxSeconds)
			expect(RadioUiState.noticeText(Strings, { Code = "NoVoice", Id = 2 })).toBe(R.Results.NoVoice)
			expect(RadioUiState.noticeText(Strings, { Code = "NotAlive", Id = 3 })).toBe(R.Results.NotAlive)
			expect(RadioUiState.noticeText(Strings, { Code = "알수없음", Id = 4 })).toBeNil()
		end)

		t.test(
			"chatChannelName: Radio 모드이고 대상 채널 이름이 있을 때만 그 이름, 아니면 nil(일반 채팅)",
			function()
				local s = snapshot({ TargetChannelName = "RadioFreq_300" })
				expect(RadioUiState.chatChannelName(s, "Radio")).toBe("RadioFreq_300")
				expect(RadioUiState.chatChannelName(s, "General")).toBeNil()
				expect(RadioUiState.chatChannelName(snapshot({}), "Radio")).toBeNil()
				expect(RadioUiState.chatChannelName(nil, "Radio")).toBeNil()
			end
		)
	end)

	t.describe("buttonRect (격자 탐색)", function()
		local SCREEN = { w = 360, h = 640 }
		local NONE = { x = -1000, y = -1000, w = 1, h = 1 } -- 화면 밖(아무것도 막지 않는다)
		local RESERVES = { Jump = NONE, Thumbstick = NONE }

		local function ui(extra)
			local u = table.clone(UI)
			u.TouchButtonSize = { 56, 56 }
			u.PcButtonSize = { 100, 40 }
			u.ButtonMargin = 8
			u.ScanStep = 8
			u.PreferredAnchorTouch = { 1, 0 }
			u.PreferredAnchorPc = { 1, 0.5 }
			for key, value in extra or {} do
				u[key] = value
			end
			return u
		end

		local function overlaps(a, b)
			return a.x < b.x + b.w and b.x < a.x + a.w and a.y < b.y + b.h and b.y < a.y + a.h
		end

		t.test(
			"막는 영역이 없으면 선호점에 가장 가까운 격자 위치(터치: 오른쪽 위)",
			function()
				local rect, free = RadioUiState.buttonRect(ui(), SCREEN, true, {}, RESERVES)
				expect(free).toBe(true)
				expect(rect.w).toBe(56)
				expect(rect.h).toBe(56)
				expect(rect.y).toBe(0)
				expect(rect.x % 8).toBe(0)
				expect(rect.x + 56 <= 360).toBe(true)
				expect(rect.x + 56 > 360 - 8).toBe(true) -- 오른쪽 끝에 가장 가까운 격자 칸
			end
		)

		t.test("PC 는 PcButtonSize 와 PreferredAnchorPc(오른쪽 가운데)를 쓴다", function()
			local rect, free = RadioUiState.buttonRect(ui(), { w = 1280, h = 720 }, false, {}, RESERVES)
			expect(free).toBe(true)
			expect(rect.w).toBe(100)
			expect(rect.h).toBe(40)
			expect(math.abs(rect.y + 20 - 360) <= 4).toBe(true)
			expect(1280 - (rect.x + 100) < 8).toBe(true)
		end)

		t.test("결과는 화면 안의 격자(ScanStep 배수) 위치", function()
			for _, size in { { 360, 640 }, { 667, 375 }, { 844, 390 }, { 1280, 720 } } do
				local rect = RadioUiState.buttonRect(ui(), { w = size[1], h = size[2] }, true, {}, RESERVES)
				expect(rect.x >= 0 and rect.y >= 0).toBe(true)
				expect(rect.x + rect.w <= size[1] and rect.y + rect.h <= size[2]).toBe(true)
				expect(rect.x % 8 == 0 and rect.y % 8 == 0).toBe(true)
			end
		end)

		t.test(
			"avoid·reserves 는 ButtonMargin 만큼 부풀려 피한다(맞닿음은 허용, 한 칸 안쪽은 불허)",
			function()
				local blocker = { x = 200, y = 0, w = 160, h = 100 } -- 오른쪽 위 구석을 덮는다
				local rect, free = RadioUiState.buttonRect(ui(), SCREEN, true, { blocker }, RESERVES)
				expect(free).toBe(true)
				local inflated = { x = 192, y = -8, w = 176, h = 116 }
				expect(overlaps(rect, inflated)).toBe(false)
				local viaReserve = RadioUiState.buttonRect(
					ui(),
					SCREEN,
					true,
					{},
					{ Jump = blocker, Thumbstick = NONE }
				)
				expect(viaReserve).toEqual(rect)
				local viaThumb = RadioUiState.buttonRect(ui(), SCREEN, true, {}, { Jump = NONE, Thumbstick = blocker })
				expect(viaThumb).toEqual(rect)
				-- 부풀림이 0 이면 더 가까이 붙을 수 있다
				local tight = RadioUiState.buttonRect(ui({ ButtonMargin = 0 }), SCREEN, true, { blocker }, RESERVES)
				expect(overlaps(tight, blocker)).toBe(false)
				expect(tight.y == rect.y and tight.x == rect.x).toBe(false)
			end
		)

		t.test("여러 영역을 모두 피하고, 같은 입력이면 같은 결과(결정적)", function()
			local avoid = {
				{ x = 250, y = 0, w = 110, h = 80 },
				{ x = 0, y = 0, w = 120, h = 60 },
				{ x = 100, y = 300, w = 80, h = 80 },
			}
			local first, free = RadioUiState.buttonRect(ui(), SCREEN, true, avoid, RESERVES)
			expect(free).toBe(true)
			for _, rect in avoid do
				expect(overlaps(first, { x = rect.x - 8, y = rect.y - 8, w = rect.w + 16, h = rect.h + 16 })).toBe(
					false
				)
			end
			expect(RadioUiState.buttonRect(ui(), SCREEN, true, avoid, RESERVES)).toEqual(first)
		end)

		t.test("겹침 0 후보가 없으면 겹침 면적이 가장 작은 후보와 false", function()
			local wall = { x = -100, y = -100, w = 600, h = 900 } -- 화면 전체
			local rect, free = RadioUiState.buttonRect(ui(), SCREEN, true, { wall }, RESERVES)
			expect(free).toBe(false)
			expect(rect.w).toBe(56)
			-- 한쪽 구석만 조금 덜 막힌 경우: 그 구석을 고른다
			local almost = { x = 0, y = 0, w = 360, h = 640 }
			local sparse = { x = 0, y = 0, w = 360, h = 640 }
			local _, noRoom = RadioUiState.buttonRect(ui(), SCREEN, true, { almost, sparse }, RESERVES)
			expect(noRoom).toBe(false)
		end)

		t.test("선호점과 거리가 같은 후보는 y 가 작은 것, 그다음 x 가 큰 것", function()
			-- 세로 가운데 선호(0.5)인 가로 대칭 상황: 화면 높이의 정확한 가운데 격자 두 칸 후보가 거리 같을 때 위쪽이 이긴다
			local u = ui({ PreferredAnchorTouch = { 0.5, 0.5 }, TouchButtonSize = { 56, 56 }, ScanStep = 8 })
			local rect = RadioUiState.buttonRect(u, { w = 64, h = 72 }, true, {}, RESERVES)
			-- 후보 y = 0, 8, 16 (x = 0, 8). 선호점 (32, 36): y 중심 28·36·44 → 36 이 가장 가깝다(y = 8). x 중심 28·36 → 같은 거리: x 큰 쪽(8)
			expect(rect).toEqual({ x = 8, y = 8, w = 56, h = 56 })
			local tie = RadioUiState.buttonRect(u, { w = 64, h = 64 }, true, {}, RESERVES)
			-- 후보 y = 0, 8 (중심 28, 36), 선호점 y = 32 → 거리 같음: y 작은 쪽(0) · x = 0, 8 → x 큰 쪽(8)
			expect(tie).toEqual({ x = 8, y = 0, w = 56, h = 56 })
		end)

		t.test("버튼이 화면보다 크면 (0, 0) 과 false", function()
			local rect, free = RadioUiState.buttonRect(ui(), { w = 40, h = 40 }, true, {}, RESERVES)
			expect(free).toBe(false)
			expect(rect).toEqual({ x = 0, y = 0, w = 56, h = 56 })
		end)

		t.test("입력 표를 바꾸지 않는다", function()
			local avoid = { { x = 10, y = 10, w = 50, h = 50 } }
			local reserves = { Jump = { x = 1, y = 2, w = 3, h = 4 }, Thumbstick = { x = 5, y = 6, w = 7, h = 8 } }
			RadioUiState.buttonRect(ui(), SCREEN, true, avoid, reserves)
			expect(avoid).toEqual({ { x = 10, y = 10, w = 50, h = 50 } })
			expect(reserves.Jump).toEqual({ x = 1, y = 2, w = 3, h = 4 })
		end)
	end)

	t.describe("panelRect", function()
		local u = { PanelWidth = 520, PanelMaxHeightScale = 0.88, Padding = 14 }

		t.test(
			"화면 가운데, 폭 = min(PanelWidth, 화면 폭 - 2 × Padding), 높이 = min(내용 + 2 × Padding, 화면 높이 × 비율)",
			function()
				local rect = RadioUiState.panelRect(u, { w = 1280, h = 720 }, 300)
				expect(rect).toEqual({ x = 380, y = (720 - 328) / 2, w = 520, h = 328 })
				rect = RadioUiState.panelRect(u, { w = 360, h = 640 }, 2000)
				expect(rect.w).toBe(360 - 28)
				expect(rect.h).toBeNear(640 * 0.88, 1e-9)
				expect(rect.x).toBe(14)
				expect(rect.y).toBeNear((640 - 640 * 0.88) / 2, 1e-9)
			end
		)

		t.test("화면이 너무 작으면 0, 내용 높이가 음수·비유한이면 0 으로 본다", function()
			local tiny = RadioUiState.panelRect(u, { w = 20, h = 10 }, 100)
			expect(tiny.w).toBe(0)
			for _, content in { -5, 0 / 0, math.huge } do
				expect(RadioUiState.panelRect(u, { w = 1280, h = 720 }, content).h).toBe(28)
			end
		end)
	end)

	t.describe("누르기 제스처 (짧게 = 패널, 길게 = 송신)", function()
		local HOLD = Radio.Client.TouchHoldSeconds

		t.test(
			"새 제스처는 눌리지 않은 상태, press 는 새 표를 돌려주고 이미 눌려 있으면 그대로",
			function()
				local g = RadioUiState.gestureNew()
				expect(g).toEqual({ Down = false, DownAt = 0, Talking = false })
				local pressed = RadioUiState.gesturePress(g, 5)
				expect(pressed).toEqual({ Down = true, DownAt = 5, Talking = false })
				expect(g.Down).toBe(false) -- 입력 불변
				expect(RadioUiState.gesturePress(pressed, 9)).toEqual({ Down = true, DownAt = 5, Talking = false })
			end
		)

		t.test(
			"tick: 홀드 시간이 정확히 지나면 TalkStart(한 번만), 그 전에는 아무 일도 없다",
			function()
				local g = RadioUiState.gesturePress(RadioUiState.gestureNew(), 10)
				local early, action = RadioUiState.gestureTick(g, 10 + HOLD - 0.001, HOLD)
				expect(action).toBeNil()
				expect(early.Talking).toBe(false)
				local started
				started, action = RadioUiState.gestureTick(g, 10 + HOLD, HOLD)
				expect(action).toBe("TalkStart")
				expect(started).toEqual({ Down = true, DownAt = 10, Talking = true })
				local again
				again, action = RadioUiState.gestureTick(started, 10 + HOLD + 5, HOLD)
				expect(action).toBeNil()
				expect(again.Talking).toBe(true)
				expect(g.Talking).toBe(false) -- 입력 불변
				local idle
				idle, action = RadioUiState.gestureTick(RadioUiState.gestureNew(), 999, HOLD)
				expect(action).toBeNil()
				expect(idle.Down).toBe(false)
			end
		)

		t.test("release: 짧게 누르고 떼면 TogglePanel, 송신 중이었으면 TalkStop", function()
			local g = RadioUiState.gesturePress(RadioUiState.gestureNew(), 10)
			local after, action = RadioUiState.gestureRelease(g, 10 + HOLD - 0.001, HOLD)
			expect(action).toBe("TogglePanel")
			expect(after).toEqual(RadioUiState.gestureNew())
			local talking = RadioUiState.gestureTick(g, 10 + HOLD, HOLD)
			after, action = RadioUiState.gestureRelease(talking, 10 + HOLD + 3, HOLD)
			expect(action).toBe("TalkStop")
			expect(after).toEqual(RadioUiState.gestureNew())
		end)

		t.test(
			"홀드 시간을 넘겼는데 tick 이 TalkStart 를 내기 전에 뗀 입력은 패널 토글로 오인하지 않는다(nil)",
			function()
				local g = RadioUiState.gesturePress(RadioUiState.gestureNew(), 10)
				local after, action = RadioUiState.gestureRelease(g, 10 + HOLD, HOLD)
				expect(action).toBeNil()
				expect(after).toEqual(RadioUiState.gestureNew())
				_, action = RadioUiState.gestureRelease(g, 10 + HOLD + 4, HOLD)
				expect(action).toBeNil()
			end
		)

		t.test("눌리지 않은 상태에서 release 는 아무 일도 없다", function()
			local after, action = RadioUiState.gestureRelease(RadioUiState.gestureNew(), 5, HOLD)
			expect(action).toBeNil()
			expect(after).toEqual(RadioUiState.gestureNew())
		end)

		t.test("cancel: 송신 중이었으면 TalkStop, 아니면 nil, 결과는 항상 새 제스처", function()
			local pressed = RadioUiState.gesturePress(RadioUiState.gestureNew(), 10)
			local after, action = RadioUiState.gestureCancel(pressed)
			expect(action).toBeNil()
			expect(after).toEqual(RadioUiState.gestureNew())
			local talking = RadioUiState.gestureTick(pressed, 10 + HOLD, HOLD)
			after, action = RadioUiState.gestureCancel(talking)
			expect(action).toBe("TalkStop")
			expect(after).toEqual(RadioUiState.gestureNew())
			_, action = RadioUiState.gestureCancel(RadioUiState.gestureNew())
			expect(action).toBeNil()
		end)

		t.test(
			"취소한 뒤 뗌은 아무 일도 없다(패널이 열리면서 눌림이 취소된 경우)",
			function()
				local pressed = RadioUiState.gesturePress(RadioUiState.gestureNew(), 10)
				local cancelled = RadioUiState.gestureCancel(pressed)
				local _, action = RadioUiState.gestureRelease(cancelled, 10.1, HOLD)
				expect(action).toBeNil()
			end
		)
	end)
end
