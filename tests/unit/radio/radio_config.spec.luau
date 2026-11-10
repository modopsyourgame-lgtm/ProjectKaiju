--!nonstrict
-- 11단계 스캐폴딩 정합 시험(설계자 작성, 통과 중·읽기 전용): 무전 Config·Names·Data·Strings·Ui·Net·Debug·순수 모듈 시그니처가 서로 맞는지 본다.
-- 구현자는 이 스펙을 깨지 않는다(값은 자기 구역만 조정, 키 추가·삭제는 요청). 계약: docs/stages/stage-11.md §3·§4·§5·§6.
return function(t)
	local Names = t.load("shared/Names")
	local Radio = t.load("shared/Config/Radio")
	local Net = t.load("shared/Config/Net")
	local Strings = t.load("shared/Config/Strings")
	local Ui = t.load("shared/Config/Ui")
	local Debug = t.load("shared/Config/Debug")
	local Game = t.load("shared/Config/Game")
	local Faction = t.load("shared/Config/Faction")
	local Clan = t.load("shared/Config/Clan")
	local Access = t.load("shared/Data/RadioAccess")
	local RadioFrequency = t.load("shared/Logic/RadioFrequency")
	local RadioRules = t.load("shared/Logic/RadioRules")
	local RadioLedger = t.load("shared/Logic/RadioLedger")
	local RadioVoice = t.load("shared/Logic/RadioVoice")
	local RadioUiState = t.load("shared/Logic/RadioUiState")

	local function sortedKeys(tbl)
		local keys = {}
		for key in tbl do
			table.insert(keys, key)
		end
		table.sort(keys)
		return keys
	end

	local function sortedValues(tbl)
		local values = {}
		for _, value in tbl do
			table.insert(values, value)
		end
		table.sort(values)
		return values
	end

	local function hasFunctions(module, names)
		for _, name in names do
			if type(module[name]) ~= "function" then
				error("함수가 없다: " .. name, 0)
			end
		end
	end

	t.describe("11단계 이름(Names)·Data", function()
		t.test("Remote·Folder·대상·음성 상태 이름이 있다", function()
			t.expect(Names.Remote.RadioGetState).toBe("Radio.GetState")
			t.expect(Names.Remote.RadioState).toBe("Radio.State")
			t.expect(Names.Remote.RadioTune).toBe("Radio.Tune")
			t.expect(Names.Remote.RadioJoinClan).toBe("Radio.JoinClanChannel")
			t.expect(Names.Remote.RadioSetTarget).toBe("Radio.SetTarget")
			t.expect(Names.Remote.RadioTransmit).toBe("Radio.Transmit")
			t.expect(Names.Folder.RadioAudio).toBe("RadioAudio")
			t.expect(Names.RadioTarget.Frequency).toBe("Frequency")
			t.expect(Names.RadioTarget.Clan).toBe("Clan")
		end)

		t.test(
			"Data/RadioAccess: 진영 키 = Names.Faction, Targets = Names.RadioTarget, Mode 는 알려진 값",
			function()
				t.expect(sortedKeys(Access.Info)).toEqual(sortedValues(Names.Faction))
				t.expect(sortedValues(Access.Targets)).toEqual(sortedValues(Names.RadioTarget))
				for faction, info in Access.Info do
					t.expect(table.find(Access.Modes, info.Mode) ~= nil).toBe(true)
					t.expect(Names.Faction[faction]).toBe(faction)
				end
				t.expect(Access.Info.Monster.Mode).toBe("None")
				t.expect(Access.Info.Military.Mode).toBe("Fixed")
				t.expect(Access.Info.Civilian.Mode).toBe("Tunable")
			end
		)

		t.test(
			"사양: 클랜 하위 채널은 민간인·군대만 — Config.Clan.RadioFactions 와 무전 가능 진영이 맞는다",
			function()
				t.expect(Clan.RadioFactions.Civilian).toBe(true)
				t.expect(Clan.RadioFactions.Military).toBe(true)
				t.expect(Clan.RadioFactions.Monster).toBe(nil)
				t.expect(Access.Info.Monster.Mode).toBe("None")
			end
		)
	end)

	t.describe("Config.Radio", function()
		t.test("주파수: 범위·격자·군 공용·민간 시작 번호", function()
			local f = Radio.Frequency
			t.expect(f.Min < f.Max).toBe(true)
			t.expect(f.Step >= 1 and f.Step == math.floor(f.Step)).toBe(true)
			for _, value in { f.Military, f.CivilianStart } do
				t.expect(value >= f.Min and value <= f.Max).toBe(true)
				t.expect((value - f.Min) % f.Step).toBe(0)
			end
			t.expect(f.Military ~= f.CivilianStart).toBe(true)
			t.expect(f.MaxDigits).toBe(#tostring(f.Max))
			t.expect(type(f.Wrap)).toBe("boolean")
		end)

		t.test(
			"텍스트 채널 이름 접두어는 서로 다르고 RBX 로 시작하지 않는다(Roblox 예약)",
			function()
				local text = Radio.Text
				t.expect(text.FrequencyNamePrefix ~= text.ClanNamePrefix).toBe(true)
				for _, prefix in { text.FrequencyNamePrefix, text.ClanNamePrefix } do
					t.expect(#prefix >= 1).toBe(true)
					t.expect(string.sub(prefix, 1, 3) ~= "RBX").toBe(true)
				end
				t.expect(text.AddUserMaxAttempts >= 1).toBe(true)
				t.expect(text.GiveUpRetrySeconds > text.AddUserRetryDelay * text.AddUserMaxAttempts).toBe(true) -- 포기 직후 곧바로 다시 몰아치지 않는다
				t.expect(text.DestroyEmptyDelay >= 0).toBe(true)
			end
		)

		t.test("음성: 이퀄라이저 범위·청취자 상한이 한 진영 전원을 덮는다", function()
			local v = Radio.Voice
			for _, gain in { v.Equalizer.LowGain, v.Equalizer.MidGain, v.Equalizer.HighGain } do
				t.expect(gain >= -80 and gain <= 10).toBe(true)
			end
			t.expect(v.Equalizer.MidRangeMin >= 200 and v.Equalizer.MidRangeMax <= 20000).toBe(true)
			t.expect(v.Equalizer.MidRangeMin < v.Equalizer.MidRangeMax).toBe(true)
			local humanCap = math.floor((Game.MaxPlayers - Faction.MonsterCap) / 2)
			t.expect(v.MaxListeners >= humanCap).toBe(true)
			t.expect(v.MaxConcurrentTransmitters >= 1).toBe(true)
			t.expect(v.MaxTransmitSeconds > 0).toBe(true)
			t.expect(v.EligibilityRetrySeconds > 0 and v.EligibilityCacheSeconds > v.EligibilityRetrySeconds).toBe(true)
			t.expect(v.EligibilityStaleSeconds >= 0).toBe(true)
			t.expect(v.MaxEligibilityChecksPerTick >= 1).toBe(true)
		end)

		t.test(
			"서비스·클라이언트: 틱 간격 양수, 키는 서로 다르고 기존 키와 겹치지 않는다",
			function()
				t.expect(Radio.Service.TickInterval > 0 and Radio.Service.StateSyncInterval > 0).toBe(true)
				t.expect(Radio.Service.MaxIdLength >= 3).toBe(true)
				local c = Radio.Client
				t.expect(c.PanelKey ~= c.TalkKey).toBe(true)
				local used = {
					"V",
					"B",
					"R",
					"E",
					"G",
					"F",
					"C",
					"T",
					"Y",
					"Q",
					"X",
					"One",
					"Two",
					"Three",
					"Four",
					"Five",
					"Six",
					"Seven",
					"Eight",
					"Nine",
					"Space",
					"LeftControl",
					"LeftShift",
					"W",
					"A",
					"S",
					"D",
				}
				for _, key in { c.PanelKey, c.TalkKey } do
					t.expect(table.find(used, key) == nil).toBe(true)
				end
				t.expect(c.TouchHoldSeconds > 0).toBe(true)
				t.expect(c.ChatTargetDefault == "General" or c.ChatTargetDefault == "Radio").toBe(true)
			end
		)

		t.test("Debug.Radio 의 라이브 기본값은 전부 꺼짐", function()
			t.expect(Debug.Radio.VerboseLog).toBe(false)
			t.expect(Debug.Radio.DisableVoice).toBe(false)
			t.expect(Debug.Radio.ForceVoiceEnabled).toBe(false)
		end)
	end)

	t.describe("Net·Strings·Ui", function()
		t.test(
			"Net.RateLimitOverrides 가 무전 리모트 5개를 덮고(서버→클라이언트 Radio.State 는 제한 없음) Names.Remote 에 있다",
			function()
				local remotes = {
					Names.Remote.RadioGetState,
					Names.Remote.RadioTune,
					Names.Remote.RadioJoinClan,
					Names.Remote.RadioSetTarget,
					Names.Remote.RadioTransmit,
				}
				for _, name in remotes do
					local override = Net.RateLimitOverrides[name]
					t.expect(override ~= nil).toBe(true)
					t.expect(override.PerSecond > 0 and override.Burst >= override.PerSecond).toBe(true)
				end
				t.expect(Net.RateLimitOverrides[Names.Remote.RadioState]).toBe(nil)
			end
		)

		t.test("Strings.Radio.Results 는 RadioRules.Code(Ok 제외) + Throttled·Error 를 덮는다", function()
			local expected = {}
			for key in RadioRules.Code do
				if key ~= "Ok" then
					table.insert(expected, key)
				end
			end
			table.insert(expected, "Throttled")
			table.insert(expected, "Error")
			table.sort(expected)
			t.expect(sortedKeys(Strings.Radio.Results)).toEqual(expected)
			for key, value in RadioRules.Code do
				t.expect(value).toBe(key)
			end
		end)

		t.test("Strings.Radio: 음성 상태·대상 이름·송신 끊김 안내가 모두 있다", function()
			t.expect(sortedKeys(Strings.Radio.Voice)).toEqual(sortedValues(Names.RadioVoice))
			t.expect(sortedKeys(Strings.Radio.Targets)).toEqual(sortedValues(Names.RadioTarget))
			for _, code in { "MaxSeconds", "Death", "Faction", "ChannelGone", "Voice" } do
				t.expect(type(Strings.Radio.Notices[code])).toBe("string")
			end
			for _, key in { "OkTuned", "OkLeft", "OkClanJoined", "OkClanLeft", "OkTarget" } do
				t.expect(type(Strings.Radio[key])).toBe("string")
			end
			t.expect(type(Strings.Radio.KeyNames[Radio.Client.PanelKey])).toBe("string")
			t.expect(type(Strings.Radio.KeyNames[Radio.Client.TalkKey])).toBe("string")
		end)

		t.test("Ui.Radio: 터치 최소 크기·선호점 범위·격자", function()
			local ui = Ui.Radio
			t.expect(ui.TouchButtonSize[1] >= 44 and ui.TouchButtonSize[2] >= 44).toBe(true)
			t.expect(ui.PcButtonSize[1] >= 44 and ui.PcButtonSize[2] >= 44).toBe(true)
			for _, anchor in { ui.PreferredAnchorTouch, ui.PreferredAnchorPc } do
				t.expect(anchor[1] >= 0 and anchor[1] <= 1 and anchor[2] >= 0 and anchor[2] <= 1).toBe(true)
			end
			t.expect(ui.ScanStep > 0 and ui.ButtonMargin >= 0).toBe(true)
			t.expect(ui.ActionButtonSize[2] >= 44 and ui.TuneButtonSize[2] >= 44).toBe(true)
			t.expect(ui.DisplayOrder > Ui.FactionSelect.DisplayOrder).toBe(true)
		end)
	end)

	t.describe("순수 모듈 시그니처(스텁)", function()
		t.test(
			"RadioFrequency·RadioRules·RadioLedger·RadioVoice·RadioUiState 의 계약 함수가 있다",
			function()
				hasFunctions(RadioFrequency, { "isValid", "isReserved", "step", "parse" })
				hasFunctions(RadioRules, { "checkTune", "checkJoinClan", "checkTarget", "checkTransmit" })
				hasFunctions(RadioLedger, {
					"new",
					"frequencyKey",
					"clanKey",
					"parseKey",
					"setFaction",
					"tune",
					"joinClan",
					"syncClan",
					"setTarget",
					"onDeath",
					"beginTransmit",
					"endTransmit",
					"remove",
					"get",
					"membersOf",
					"memberCount",
					"keysOf",
					"targetKeyOf",
					"isTransmitting",
					"transmitters",
					"transmittersOn",
					"channelKeys",
					"counts",
				})
				hasFunctions(RadioVoice, {
					"newCache",
					"status",
					"needsCheck",
					"markPending",
					"record",
					"forget",
					"pendingCount",
					"plan",
					"diff",
					"equalizer",
					"isExpired",
					"outputName",
					"equalizerName",
					"inputWireName",
					"legWireName",
				})
				hasFunctions(RadioUiState, {
					"parseSnapshot",
					"acceptSnapshot",
					"buttonState",
					"compute",
					"messageFor",
					"noticeText",
					"chatChannelName",
					"buttonRect",
					"panelRect",
					"gestureNew",
					"gesturePress",
					"gestureTick",
					"gestureRelease",
					"gestureCancel",
				})
			end
		)
	end)
end
