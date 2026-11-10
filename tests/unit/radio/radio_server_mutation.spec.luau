--!nonstrict
-- 11단계 무전 서버 연결부 변이 시험(계약 §9): 핵심 줄을 일부러 망가뜨린 RadioService·TextChannels·AudioRouter 사본이 "잡히는지" 확인한다.
-- 서버 소스는 Roblox 연결부라서 변이한 소스를 ServiceWorld 의 가짜 세계에서 world.runSource 로 실행한다(서비스는 overrides 로 갈아 끼우고, 서비스 폴더 밖 도우미 모듈은 patches 로 함수만 얹는다).
-- 시나리오를 원본과 변이체에 돌려서 원본은 기대값과 같고 변이체는 달라야 한다(변이체가 오류로 죽는 것도 잡힌 것). 순수 규칙(RadioLedger·RadioRules·RadioVoice)의 변이는 radio_logic_mutation.
-- 변이 목록: 조정 누락(텍스트 멤버 추가·제거·낡은 사건 재조정) · 장부 불일치(사망·인원 상한) · Destroy 누락(송신 끝 객체) · 객체 누수(이탈 출력·캐시) · 사망 시 송신 유지 · 시간 초과 · 마이크 상실 · 청취자 계산·출력 연결.
return function(t)
	local ServiceWorld = require("../../support/ServiceWorld")
	local Mutate = require("../../support/Mutate")
	local expect = t.expect

	local RADIO = t.load("shared/Config/Radio")
	local FREQ_MILITARY = RADIO.Frequency.Military
	local SERVICES = { "FactionService", "RelationService", "RadioService" }

	local TARGETS = {
		RadioService = { path = "src/server/Services/RadioService.luau", kind = "service" },
		TextChannels = {
			path = "src/server/Radio/TextChannels.luau",
			kind = "module",
			patch = "Server/Radio/TextChannels",
		},
		AudioRouter = {
			path = "src/server/Radio/AudioRouter.luau",
			kind = "module",
			patch = "Server/Radio/AudioRouter",
		},
	}

	-- mutation = { Target, Edits = { { 찾을 문자열, 바꿀 문자열 }... } } (없으면 원본) / scenario = { Config? }
	local function newWorld(mutation, scenario)
		local target = mutation ~= nil and TARGETS[mutation.Target] or nil
		local pending = {}
		local patches = {}
		if target ~= nil and target.kind == "module" then
			patches[target.patch] = function(module)
				for key, value in pending do
					module[key] = value
				end
			end
		end
		local world = ServiceWorld.new({
			services = SERVICES,
			combat = { fakes = { "SpawnService" } },
			radio = true,
			patches = patches,
			config = scenario.Config,
			overrides = function(w)
				if target == nil then
					return {}
				end
				local source = t.readFile(target.path)
				for _, edit in mutation.Edits do
					source = Mutate.source(source, edit[1], edit[2])
				end
				if target.kind == "service" then
					return { [mutation.Target] = w.runSource(source, w.servicesFolder) }
				end
				for key, value in w.runSource(source, w.serverRadioFolder) do
					pending[key] = value
				end
				return {}
			end,
		})
		expect(world.init()).toBeNil()
		expect(world.start()).toBeNil()
		return world
	end

	----------------------------------------------------------------------
	-- 시나리오 도우미
	----------------------------------------------------------------------
	local function person(world, name, faction, frequency)
		local player = world.addPlayer(name)
		expect((world.select(player, faction))).toBe(true)
		world.Services.SpawnService.setPhase(player, "Alive")
		world.voice.addMic(player)
		if frequency ~= nil then
			world.Services.RadioService.tune(player, frequency)
		end
		return player
	end

	local function nameOf(frequency)
		return RADIO.Text.FrequencyNamePrefix .. frequency
	end

	local function radio(world)
		return world.Services.RadioService
	end

	local function wireCount(world)
		return #world.audio.wires() + #world.audio.equalizers()
	end

	-- 시나리오: world 를 받아 관찰한 사실(문자열·숫자·불리언만 든 표)을 돌려준다. 원본의 기대값은 expected 와 같아야 한다.
	local SCENARIOS = {
		-- 번호를 바꾸면 이전 채널에서 빠지고 새 채널에 들어간다. 채널은 AddPlayersOnJoin = false 로 만들어진다
		Reconcile = {
			Run = function(world)
				local a = person(world, "A", "Civilian", 300)
				local before = #world.text.membersOf(nameOf(300))
				radio(world).tune(a, 301)
				return {
					Before = before,
					Old = #world.text.membersOf(nameOf(300)),
					New = #world.text.membersOf(nameOf(301)),
					AddPlayersOnJoin = world.text.log()[1].AddPlayersOnJoin,
				}
			end,
			Expected = { Before = 1, Old = 0, New = 1, AddPlayersOnJoin = false },
		},
		-- AddUserAsync 가 도는 중에 번호를 바꿔도 마지막 번호에만 남는다
		Inflight = {
			Run = function(world)
				local a = person(world, "A", "Civilian")
				world.text.setAddDelay(2)
				radio(world).tune(a, 300)
				world.advance(1)
				radio(world).tune(a, 301)
				world.advance(10)
				return { Old = #world.text.membersOf(nameOf(300)), New = #world.text.membersOf(nameOf(301)) }
			end,
			Expected = { Old = 0, New = 1 },
		},
		-- 멤버가 0 이 된 채널은 DestroyEmptyDelay 뒤에 사라진다
		EmptyChannel = {
			Run = function(world)
				local a = person(world, "A", "Civilian", 300)
				radio(world).tune(a, nil)
				world.advance(RADIO.Text.DestroyEmptyDelay + 1)
				return { Channels = #world.text.channels() }
			end,
			Expected = { Channels = 0 },
		},
		-- 송신 중 사망: 송신만 끊기고(객체 정리) 군 주파수 멤버는 유지된다
		Death = {
			Run = function(world)
				local soldier, mate = person(world, "S", "Military"), person(world, "M", "Military")
				world.stepRadio(3)
				radio(world).setTransmit(soldier, true)
				world.Services.SpawnService.died(soldier, nil, "Military")
				return {
					Transmitting = radio(world).isTransmitting(soldier),
					Objects = wireCount(world),
					Heard = #world.audio.audibleTo(mate.UserId),
					Members = #world.text.membersOf(nameOf(FREQ_MILITARY)),
				}
			end,
			Expected = { Transmitting = false, Objects = 0, Heard = 0, Members = 2 },
		},
		-- 송신 중인 사람이 나가면 이퀄라이저·Wire·출력이 사라진다
		Leave = {
			Run = function(world)
				local talker, listener = person(world, "T", "Civilian", 300), person(world, "L", "Civilian", 300)
				world.stepRadio(3)
				radio(world).setTransmit(talker, true)
				world.removePlayer(talker)
				return {
					Objects = wireCount(world),
					Outputs = #world.audio.outputs(),
					Heard = #world.audio.audibleTo(listener.UserId),
				}
			end,
			Expected = { Objects = 0, Outputs = 1, Heard = 0 },
		},
		-- 이탈하면 음성 자격 캐시를 잊는다(같은 UserId 가 돌아오면 다시 조회)
		Rejoin = {
			Run = function(world)
				local player = world.addPlayer("A", 700)
				world.select(player, "Civilian")
				world.stepRadio(3)
				world.removePlayer(player)
				world.stepRadio(1)
				local again = world.addPlayer("A", 700)
				world.select(again, "Civilian")
				world.stepRadio(3)
				return { Lookups = #world.voice.calls(700) }
			end,
			Expected = { Lookups = 2 },
		},
		-- 동시 송신 상한
		Congested = {
			Config = {
				Radio = function(section)
					section.Voice.MaxConcurrentTransmitters = 1
				end,
			},
			Run = function(world)
				local first, second = person(world, "A", "Civilian", 300), person(world, "B", "Civilian", 300)
				world.stepRadio(3)
				local one = select(2, radio(world).setTransmit(first, true))
				local two = select(2, radio(world).setTransmit(second, true))
				return { First = one, Second = two, Equalizers = #world.audio.equalizers() }
			end,
			Expected = { First = "Ok", Second = "Congested", Equalizers = 1 },
		},
		-- 최대 송신 시간
		MaxSeconds = {
			Config = {
				Radio = function(section)
					section.Voice.MaxTransmitSeconds = 4
				end,
			},
			Run = function(world)
				local talker = person(world, "T", "Civilian", 300)
				person(world, "L", "Civilian", 300)
				world.stepRadio(3)
				radio(world).setTransmit(talker, true)
				world.advance(7)
				return { Transmitting = radio(world).isTransmitting(talker), Objects = wireCount(world) }
			end,
			Expected = { Transmitting = false, Objects = 0 },
		},
		-- 송신 중 마이크가 사라지면 끊긴다
		MicLost = {
			Run = function(world)
				local talker = person(world, "T", "Civilian", 300)
				person(world, "L", "Civilian", 300)
				world.stepRadio(3)
				radio(world).setTransmit(talker, true)
				world.voice.removeMic(talker)
				world.stepRadio(2)
				return { Transmitting = radio(world).isTransmitting(talker), Objects = wireCount(world) }
			end,
			Expected = { Transmitting = false, Objects = 0 },
		},
		-- 자격 조회는 틱당 상한
		LookupCap = {
			Run = function(world)
				for index = 1, 5 do
					person(world, "P" .. index, "Civilian")
				end
				world.stepRadio(RADIO.Service.TickInterval)
				return { Calls = #world.voice.calls() }
			end,
			Expected = { Calls = RADIO.Voice.MaxEligibilityChecksPerTick },
		},
		-- 같은 채널의 자격 있는 사람에게만, 이퀄라이저를 거쳐 들린다
		Hearing = {
			Run = function(world)
				local talker = person(world, "T", "Civilian", 300)
				local listener = person(world, "L", "Civilian", 300)
				local other = person(world, "X", "Civilian", 301)
				world.stepRadio(3)
				radio(world).setTransmit(talker, true)
				local eq = world.audio.equalizers()[1]
				return {
					Listener = #world.audio.audibleTo(listener.UserId),
					Other = #world.audio.audibleTo(other.UserId),
					Self = #world.audio.audibleTo(talker.UserId),
					LowGain = if eq ~= nil then eq.LowGain else -1,
				}
			end,
			Expected = { Listener = 1, Other = 0, Self = 0, LowGain = RADIO.Voice.Equalizer.LowGain },
		},
		-- 알림은 한 번 보낸 뒤 지워진다
		Notice = {
			Run = function(world)
				local a = person(world, "A", "Civilian", 300)
				radio(world).setTransmit(a, true) -- 자격 조회 전: NoVoice
				world.stepRadio(1)
				world.stepRadio(1)
				radio(world).tune(a, 301)
				world.stepRadio(1)
				local states = world.radioStates(a)
				local last = states[#states]
				return { Pushed = #states >= 2, Cleared = last.Notice == nil }
			end,
			Expected = { Pushed = true, Cleared = true },
		},
	}

	local function same(a, b)
		if type(a) ~= type(b) then
			return false
		end
		if type(a) ~= "table" then
			return a == b
		end
		for key, value in a do
			if not same(value, b[key]) then
				return false
			end
		end
		for key in b do
			if a[key] == nil then
				return false
			end
		end
		return true
	end

	local function observe(mutation, scenarioName)
		local scenario = SCENARIOS[scenarioName]
		local ok, result = pcall(function()
			return scenario.Run(newWorld(mutation, scenario))
		end)
		return ok, result
	end

	-- 변이: { Name, Target, Edits, Scenario }
	local MUTATIONS = {
		{
			Name = "조정 누락: 번호를 바꿔도 이전 채널의 TextSource 를 지우지 않는다",
			Target = "RadioService",
			Edits = {
				{ "channels.remove(key, userId)\n\t\trecord.TextMember[key] = nil", "record.TextMember[key] = nil" },
			},
			Scenario = "Reconcile",
		},
		{
			Name = "조정 누락: 멤버십이 바뀌어도 텍스트 조정을 예약하지 않는다",
			Target = "RadioService",
			Edits = { { "table.insert(toReconcile, record)", "local _ = record" } },
			Scenario = "Reconcile",
		},
		{
			Name = "TextChannels: AddPlayersOnJoin 을 true 로 만든다(접속자가 자동으로 들어온다)",
			Target = "TextChannels",
			Edits = { { "channel.AddPlayersOnJoin = false", "channel.AddPlayersOnJoin = true" } },
			Scenario = "Reconcile",
		},
		{
			Name = "TextChannels: remove 가 TextSource 를 Destroy 하지 않는다",
			Target = "TextChannels",
			Edits = { { "source:Destroy()", "local _ = source" } },
			Scenario = "Reconcile",
		},
		{
			Name = "낡은 사건: 조정 중에 원하는 것이 바뀌어도 다시 돌릴 표시를 하지 않는다",
			Target = "RadioService",
			Edits = { { "record.ReconcileDirty = true", "record.ReconcileDirty = false" } },
			Scenario = "Inflight",
		},
		{
			Name = "빈 채널을 지우지 않는다",
			Target = "RadioService",
			Edits = { { "channels.destroy(key)\n", "local _ = key\n" } },
			Scenario = "EmptyChannel",
		},
		{
			Name = "사망해도 송신이 끊기지 않는다(CharacterDied 를 장부에 잇지 않는다)",
			Target = "RadioService",
			Edits = {
				{
					"janitor:Add(spawnService.CharacterDied:Connect(onCharacterDied))",
					"janitor:Add(spawnService.CharacterDied:Connect(function() end))",
				},
			},
			Scenario = "Death",
		},
		{
			Name = "송신이 끊겨도 오디오 객체를 정리하지 않는다(Destroy 누락)",
			Target = "RadioService",
			Edits = { { "router().stop(change.UserId)", "local _ = change" } },
			Scenario = "Death",
		},
		{
			Name = "AudioRouter: stop 이 이퀄라이저를 Destroy 하지 않는다",
			Target = "AudioRouter",
			Edits = { { "session.Equalizer:Destroy()", "local _ = session" } },
			Scenario = "Leave",
		},
		{
			Name = "AudioRouter: stop 이 입력 Wire 를 Destroy 하지 않는다",
			Target = "AudioRouter",
			Edits = { { "session.Input:Destroy()", "local _ = session" } },
			Scenario = "Death",
		},
		{
			Name = "객체 누수: 이탈해도 청취자 출력을 지우지 않는다",
			Target = "RadioService",
			Edits = { { "router().removeOutput(userId)\n\tRadioVoice.forget", "RadioVoice.forget" } },
			Scenario = "Leave",
		},
		{
			Name = "캐시 누수: 이탈해도 음성 자격 캐시를 잊지 않는다",
			Target = "RadioService",
			Edits = { { "RadioVoice.forget(voiceCache, userId)", "local _ = voiceCache" } },
			Scenario = "Rejoin",
		},
		{
			Name = "동시 송신 수를 세지 않는다(Congested 가 안 나온다)",
			Target = "RadioService",
			Edits = { { "ActiveTransmitters = #RadioLedger.transmitters(ledger)", "ActiveTransmitters = 0" } },
			Scenario = "Congested",
		},
		{
			Name = "최대 송신 시간이 지나도 끊지 않는다",
			Target = "RadioService",
			Edits = { { "if RadioVoice.isExpired(entry.Since, now, voiceConfig) then", "if false then" } },
			Scenario = "MaxSeconds",
		},
		{
			Name = "마이크가 사라져도 송신을 끊지 않는다",
			Target = "RadioService",
			Edits = { { "return router().findMic(player) == nil", "return false" } },
			Scenario = "MicLost",
		},
		{
			Name = "자격 조회를 틱당 상한 없이 한꺼번에 시작한다",
			Target = "RadioService",
			Edits = { { "and started < voiceConfig.MaxEligibilityChecksPerTick", "and true" } },
			Scenario = "LookupCap",
		},
		{
			Name = "청취자를 고를 때 채널 멤버를 비운다(아무에게도 안 들린다)",
			Target = "RadioService",
			Edits = { { "MemberIds = memberIds,", "MemberIds = {}," } },
			Scenario = "Hearing",
		},
		{
			Name = "AudioRouter: 청취자 출력의 Player 를 지정하지 않는다",
			Target = "AudioRouter",
			Edits = { { "output.Player = player", "local _ = player" } },
			Scenario = "Hearing",
		},
		{
			Name = "AudioRouter: 마이크와 이퀄라이저 Wire 방향이 거꾸로다",
			Target = "AudioRouter",
			Edits = {
				{
					"newWire(RadioVoice.inputWireName(talkerId), mic, equalizer)",
					"newWire(RadioVoice.inputWireName(talkerId), equalizer, mic)",
				},
			},
			Scenario = "Hearing",
		},
		{
			Name = "AudioRouter: 이퀄라이저 값을 Config 대신 0 으로 둔다(무전 느낌 없음)",
			Target = "AudioRouter",
			Edits = { { "equalizer.LowGain = values.LowGain", "equalizer.LowGain = 0" } },
			Scenario = "Hearing",
		},
		{
			Name = "알림을 한 번 보낸 뒤에도 지우지 않는다",
			Target = "RadioService",
			Edits = { { "record.Notice = nil -- 한 번 보낸 뒤 지운다", "local _ = record" } },
			Scenario = "Notice",
		},
	}

	t.describe("원본은 기대값과 같다(시나리오가 실제로 규칙을 보고 있다)", function()
		local names = {}
		for name in SCENARIOS do
			table.insert(names, name)
		end
		table.sort(names)
		for _, name in names do
			t.test(name, function()
				local ok, result = observe(nil, name)
				if not ok then
					error(result)
				end
				expect(result).toEqual(SCENARIOS[name].Expected)
			end)
		end
	end)

	t.describe("망가뜨린 사본은 잡힌다(결과가 달라지거나 오류로 죽는다)", function()
		for _, mutation in MUTATIONS do
			t.test(mutation.Name, function()
				local ok, result = observe(mutation, mutation.Scenario)
				local caught = not ok or not same(result, SCENARIOS[mutation.Scenario].Expected)
				expect(caught).toBe(true)
			end)
		end
	end)
end
