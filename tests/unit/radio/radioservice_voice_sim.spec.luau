--!nonstrict
-- RadioService 음성 무전 시뮬레이션 스펙(실제 RadioService·AudioRouter 소스를 ServiceWorld 의 가짜 VoiceChatService·오디오 객체 위에서 실행, D-020). 계약: docs/stages/stage-11.md §3.6·§3.7·§9.2, 결정 D-298·D-299.
-- 사양 문장: "음성: VoiceChatService UseAudioApi를 사용한다. 근거리 음성은 유지하고, 무전 송신 키를 누르는 동안만 같은 주파수 전원에게 거리 무관하게 전달한다(무전 느낌의 이퀄라이저 적용). 음성 자격이 없는 유저는 텍스트 무전만 쓴다."
-- 들리는지는 world.audio.audibleTo(청취자) = 마이크 → 이퀄라이저 → 출력 Wire 그래프를 따라 닿는 송신자 UserId 로 본다. 실제 음성 전달은 Studio 에서 확인할 수 없다(계약 위험 ①).
-- 주의: toEqual 은 가짜 Instance(빈 표)끼리 항상 같다고 보므로 인스턴스 비교는 toBe 로 한다.
return function(t)
	local ServiceWorld = require("../../support/ServiceWorld")
	local expect = t.expect

	local RADIO = t.load("shared/Config/Radio")
	local VOICE = RADIO.Voice
	local Names = t.load("shared/Names")
	local CODE = t.load("shared/Logic/RadioRules").Code
	local SERVICES = { "FactionService", "RelationService", "RadioService" }

	local function newWorld(config)
		local world = ServiceWorld.new({
			services = SERVICES,
			combat = { fakes = { "SpawnService" } },
			radio = true,
			config = config,
		})
		expect(world.init()).toBeNil()
		expect(world.start()).toBeNil()
		return world
	end

	-- 접속 → 진영 → 살아 있음 → 마이크. frequency 가 있으면 민간인이 그 번호를 맞춘다
	local function person(world, name, faction, frequency, noMic)
		local player = world.addPlayer(name)
		expect((world.select(player, faction))).toBe(true)
		world.Services.SpawnService.setPhase(player, "Alive")
		if not noMic then
			world.voice.addMic(player)
		end
		if frequency ~= nil then
			expect(select(2, world.Services.RadioService.tune(player, frequency))).toBe(CODE.Ok)
		end
		return player
	end

	-- 음성 자격 조회가 모두 끝나고 청취자 출력이 만들어지도록 시간을 흘린다
	local function settle(world)
		world.stepRadio(3)
	end

	local function radio(world)
		return world.Services.RadioService
	end

	local function record(signal)
		local list = {}
		signal:Connect(function(...)
			table.insert(list, { ... })
		end)
		return list
	end

	local function names(list)
		local out = {}
		for _, instance in list do
			table.insert(out, instance.Name)
		end
		table.sort(out)
		return out
	end

	local function audioFolder(world)
		return world.workspace:FindFirstChild(Names.Folder.RadioAudio)
	end

	local function press(world, player)
		return radio(world).setTransmit(player, true)
	end

	t.describe("눌러 있는 동안만 같은 주파수 전원에게(이퀄라이저 적용) 전달한다", function()
		t.test(
			"눌림 → 이퀄라이저 1개 + 입력 Wire 1개 + 청취자별 Wire. 같은 채널의 자격 있는 사람에게만 들리고 본인·다른 주파수는 안 들린다",
			function()
				local world = newWorld()
				local talker = person(world, "T", "Civilian", 300)
				local one, two = person(world, "L1", "Civilian", 300), person(world, "L2", "Civilian", 300)
				local other = person(world, "X", "Civilian", 301)
				settle(world)
				local events = record(radio(world).TransmitChanged)
				expect({ press(world, talker) }).toEqual({ true, CODE.Ok })
				expect(world.audio.audibleTo(one.UserId)).toEqual({ talker.UserId })
				expect(world.audio.audibleTo(two.UserId)).toEqual({ talker.UserId })
				expect(world.audio.audibleTo(talker.UserId)).toEqual({})
				expect(world.audio.audibleTo(other.UserId)).toEqual({})
				expect(#world.audio.equalizers()).toBe(1)
				expect(#world.audio.wires()).toBe(3)
				expect(names(world.audio.wires())).toEqual({
					"RadioIn_" .. talker.UserId,
					"RadioLeg_" .. talker.UserId .. "_" .. one.UserId,
					"RadioLeg_" .. talker.UserId .. "_" .. two.UserId,
				})
				expect(#world.audio.outputs()).toBe(4) -- 자격 있는 사람마다 하나
				expect(radio(world).isTransmitting(talker)).toBe(true)
				expect(radio(world).getSnapshot(talker).Transmitting).toBe(true)
				expect(radio(world).getSnapshot(one).Transmitting).toBe(false)
				expect(#events).toBe(1)
				expect(events[1][1]).toBe(talker)
				expect(events[1][2]).toBe(true)
				expect(events[1][3]).toBe("F300")
				expect(events[1][4]).toBe("Pressed")
				local counters = radio(world).getCounters()
				expect(counters.TransmitStarts).toBe(1)
				expect(counters.Equalizers).toBe(1)
				expect(counters.Wires).toBe(3)
				expect(counters.Outputs).toBe(4)
			end
		)

		t.test(
			"이퀄라이저 값은 Config.Radio.Voice.Equalizer, 모든 객체는 Workspace.RadioAudio 아래, Parent 는 속성 뒤",
			function()
				local world = newWorld()
				local talker = person(world, "T", "Civilian", 300)
				person(world, "L", "Civilian", 300)
				settle(world)
				press(world, talker)
				local eq = world.audio.equalizers()[1]
				local values = VOICE.Equalizer
				expect(eq.Name).toBe("RadioEq_" .. talker.UserId)
				expect(eq.LowGain).toBe(values.LowGain)
				expect(eq.MidGain).toBe(values.MidGain)
				expect(eq.HighGain).toBe(values.HighGain)
				expect(eq.MidRange.Min).toBe(values.MidRangeMin)
				expect(eq.MidRange.Max).toBe(values.MidRangeMax)
				local folder = audioFolder(world)
				expect(folder).never.toBeNil()
				expect(folder.Parent).toBe(world.workspace)
				for _, instance in world.audio.objects() do
					expect(instance.Parent).toBe(folder)
				end
				-- 마이크는 건드리지 않는다(근거리 음성 유지): 마이크에서 이퀄라이저로 가는 Wire 만 더해진다
				expect(world.voice.mic(talker).Parent).toBe(talker)
			end
		)

		t.test(
			"뗌 → 이퀄라이저·Wire 전부 Destroy, 출력은 남는다. 두 번 떼도 안전(멱등)",
			function()
				local world = newWorld()
				local talker = person(world, "T", "Civilian", 300)
				local listener = person(world, "L", "Civilian", 300)
				settle(world)
				press(world, talker)
				local eq, wire = world.audio.equalizers()[1], world.audio.wires()[1]
				local events = record(radio(world).TransmitChanged)
				expect({ radio(world).setTransmit(talker, false) }).toEqual({ true, CODE.Ok })
				expect(world.isDestroyed(eq)).toBe(true)
				expect(world.isDestroyed(wire)).toBe(true)
				expect(#world.audio.equalizers()).toBe(0)
				expect(#world.audio.wires()).toBe(0)
				expect(#world.audio.outputs()).toBe(2)
				expect(world.audio.audibleTo(listener.UserId)).toEqual({})
				expect(radio(world).isTransmitting(talker)).toBe(false)
				expect(#events).toBe(1)
				expect(events[1][2]).toBe(false)
				expect(events[1][3]).toBe("F300")
				expect(events[1][4]).toBe("Released")
				expect({ radio(world).setTransmit(talker, false) }).toEqual({ true, CODE.Ok })
				expect(#events).toBe(1)
				expect(radio(world).getCounters().TransmitEnds.Released).toBe(1)
			end
		)

		t.test(
			"이미 송신 중에 다시 눌러도(멱등) 객체가 늘어나지 않고 신호도 한 번뿐이다",
			function()
				local world = newWorld()
				local talker = person(world, "T", "Civilian", 300)
				person(world, "L", "Civilian", 300)
				settle(world)
				local events = record(radio(world).TransmitChanged)
				press(world, talker)
				expect({ press(world, talker) }).toEqual({ true, CODE.Ok })
				expect(#world.audio.equalizers()).toBe(1)
				expect(#world.audio.wires()).toBe(2)
				expect(#events).toBe(1)
				expect(radio(world).getCounters().TransmitStarts).toBe(1)
			end
		)

		t.test("군인은 군 공용 주파수 전원에게, 민간인 주파수에는 들리지 않는다", function()
			local world = newWorld()
			local soldier = person(world, "S", "Military")
			local mate = person(world, "S2", "Military")
			local civilian = person(world, "C", "Civilian", 300)
			settle(world)
			press(world, soldier)
			expect(world.audio.audibleTo(mate.UserId)).toEqual({ soldier.UserId })
			expect(world.audio.audibleTo(civilian.UserId)).toEqual({})
			expect(radio(world).getTarget(soldier)).toBe("F" .. RADIO.Frequency.Military)
		end)

		t.test("송신 중에 청취자가 합류·이탈·번호 변경하면 Wire 가 바로 맞춰진다", function()
			local world = newWorld()
			local talker = person(world, "T", "Civilian", 300)
			local one, two = person(world, "L1", "Civilian", 300), person(world, "L2", "Civilian", 300)
			local joiner = person(world, "J", "Civilian")
			settle(world)
			press(world, talker)
			expect(world.audio.audibleTo(joiner.UserId)).toEqual({})
			radio(world).tune(joiner, 300) -- 합류
			expect(world.audio.audibleTo(joiner.UserId)).toEqual({ talker.UserId })
			radio(world).tune(one, 301) -- 번호 변경 = 이탈
			expect(world.audio.audibleTo(one.UserId)).toEqual({})
			expect(world.audio.audibleTo(two.UserId)).toEqual({ talker.UserId })
			world.removePlayer(two) -- 서버 이탈: 출력과 그 사람에게 가던 Wire 도 사라진다
			expect(#world.audio.outputs()).toBe(3)
			for _, wire in world.audio.wires() do
				expect(wire.TargetInstance).never.toBeNil()
			end
			expect(#world.audio.wires()).toBe(2) -- 입력 1 + 청취자 1(J)
		end)

		t.test(
			"음성 자격이 없는 청취자·마이크가 없는 청취자 중 자격 있는 사람만 들린다(텍스트 멤버십은 그대로)",
			function()
				local world = newWorld()
				local talker = person(world, "T", "Civilian", 300)
				local deaf = person(world, "D", "Civilian", 300)
				local noMic = person(world, "N", "Civilian", 300, true)
				world.voice.setEnabled(deaf.UserId, false)
				settle(world)
				press(world, talker)
				expect(world.audio.audibleTo(deaf.UserId)).toEqual({})
				expect(world.audio.audibleTo(noMic.UserId)).toEqual({ talker.UserId }) -- 듣는 데 마이크는 필요 없다
				expect(radio(world).getFrequency(deaf)).toBe(300)
				expect(#world.audio.outputs()).toBe(2) -- 자격 없는 사람은 출력이 없다
			end
		)

		t.test(
			"청취자는 MaxListeners 명까지(UserId 작은 쪽부터), 나머지는 ListenersDropped 로 센다",
			function()
				local world = newWorld({
					Radio = function(section)
						section.Voice.MaxListeners = 2
					end,
				})
				local talker = person(world, "T", "Civilian", 300)
				local listeners = {}
				for index = 1, 4 do
					table.insert(listeners, person(world, "L" .. index, "Civilian", 300))
				end
				settle(world)
				press(world, talker)
				expect(world.audio.audibleTo(listeners[1].UserId)).toEqual({ talker.UserId })
				expect(world.audio.audibleTo(listeners[2].UserId)).toEqual({ talker.UserId })
				expect(world.audio.audibleTo(listeners[3].UserId)).toEqual({})
				expect(world.audio.audibleTo(listeners[4].UserId)).toEqual({})
				expect(#world.audio.wires()).toBe(3)
				expect(radio(world).getCounters().ListenersDropped).toBe(2)
			end
		)
	end)

	t.describe("동시 송신 상한(Congested)과 최대 송신 시간", function()
		t.test(
			"MaxConcurrentTransmitters 를 넘으면 Congested. 송신 중인 사람의 재누름은 통과, 누군가 떼면 다시 가능",
			function()
				local world = newWorld({
					Radio = function(section)
						section.Voice.MaxConcurrentTransmitters = 1
					end,
				})
				local first, second = person(world, "A", "Civilian", 300), person(world, "B", "Civilian", 300)
				settle(world)
				expect({ press(world, first) }).toEqual({ true, CODE.Ok })
				expect({ press(world, second) }).toEqual({ false, CODE.Congested })
				expect({ press(world, first) }).toEqual({ true, CODE.Ok })
				expect(#world.audio.equalizers()).toBe(1)
				expect(radio(world).isTransmitting(second)).toBe(false)
				expect(radio(world).getCounters().TransmitRejected.Congested).toBe(1)
				radio(world).setTransmit(first, false)
				expect({ press(world, second) }).toEqual({ true, CODE.Ok })
				expect(world.audio.audibleTo(first.UserId)).toEqual({ second.UserId })
			end
		)

		t.test(
			"MaxTransmitSeconds 가 지나면 서버가 끊는다(MaxSeconds 알림, 객체 정리). 그 전에는 유지",
			function()
				local world = newWorld({
					Radio = function(section)
						section.Voice.MaxTransmitSeconds = 4
					end,
				})
				local talker = person(world, "T", "Civilian", 300)
				local listener = person(world, "L", "Civilian", 300)
				settle(world)
				local events = record(radio(world).TransmitChanged)
				press(world, talker)
				world.advance(3)
				expect(radio(world).isTransmitting(talker)).toBe(true)
				expect(world.audio.audibleTo(listener.UserId)).toEqual({ talker.UserId })
				world.advance(2)
				expect(radio(world).isTransmitting(talker)).toBe(false)
				expect(world.audio.audibleTo(listener.UserId)).toEqual({})
				expect(#world.audio.wires()).toBe(0)
				expect(#world.audio.equalizers()).toBe(0)
				expect(events[#events][2]).toBe(false)
				expect(events[#events][4]).toBe("MaxSeconds")
				expect(radio(world).getCounters().TransmitEnds.MaxSeconds).toBe(1)
				local states = world.radioStates(talker)
				expect(states[#states].Transmitting).toBe(false)
				expect(states[#states].Notice.Code).toBe("MaxSeconds")
			end
		)
	end)

	t.describe("음성 자격이 없는 유저는 텍스트 무전만 쓴다", function()
		t.test(
			"자격 없음(false) → NoVoice. 텍스트 멤버십·대상은 정상이고 객체는 만들어지지 않는다",
			function()
				local world = newWorld()
				local player = person(world, "P", "Civilian", 300)
				world.voice.setEnabled(player.UserId, false)
				settle(world)
				expect({ press(world, player) }).toEqual({ false, CODE.NoVoice })
				expect(radio(world).getFrequency(player)).toBe(300)
				expect(world.text.membersOf(RADIO.Text.FrequencyNamePrefix .. 300)).toEqual({ player.UserId })
				expect(#world.audio.objects()).toBe(0)
				local snapshot = radio(world).getSnapshot(player)
				expect(snapshot.Voice).toBe("No")
				expect(snapshot.Notice.Code).toBe("NoVoice")
				expect(radio(world).getCounters().TransmitRejected.NoVoice).toBe(1)
			end
		)

		t.test("확인 중(조회가 끝나기 전)도 거절한다. 조회가 끝나면 통과", function()
			local world = newWorld()
			world.voice.setDelay(5)
			local player = person(world, "P", "Civilian", 300)
			world.stepRadio(1)
			expect(radio(world).getSnapshot(player).Voice).toBe("Unknown")
			expect({ press(world, player) }).toEqual({ false, CODE.NoVoice })
			world.stepRadio(6)
			expect(radio(world).getSnapshot(player).Voice).toBe("Yes")
			expect({ press(world, player) }).toEqual({ true, CODE.Ok })
		end)

		t.test(
			"조회 예외는 확인 중으로 본다(NoVoice). EligibilityRetrySeconds 뒤에 다시 물어 성공하면 통과",
			function()
				local world = newWorld()
				local player = person(world, "P", "Civilian", 300)
				world.voice.setEnabled(player.UserId, "error")
				settle(world)
				expect({ press(world, player) }).toEqual({ false, CODE.NoVoice })
				local counters = radio(world).getCounters()
				expect(counters.VoiceChecks).toBe(1)
				expect(counters.VoiceCheckFailures).toBe(1)
				expect(#world.taskErrors).toBe(0)
				world.voice.setEnabled(player.UserId, true)
				world.stepRadio(VOICE.EligibilityRetrySeconds - 3) -- 재시도 간격 전에는 다시 묻지 않는다
				expect(#world.voice.calls(player.UserId)).toBe(1)
				world.stepRadio(5)
				expect(#world.voice.calls(player.UserId)).toBe(2)
				expect({ press(world, player) }).toEqual({ true, CODE.Ok })
			end
		)

		t.test(
			"조회는 틱당 MaxEligibilityChecksPerTick 건까지, 결과는 캐시(TTL 안에서는 다시 묻지 않는다)",
			function()
				local world = newWorld()
				for index = 1, 5 do
					person(world, "P" .. index, "Civilian")
				end
				world.stepRadio(RADIO.Service.TickInterval)
				expect(#world.voice.calls()).toBe(VOICE.MaxEligibilityChecksPerTick)
				settle(world)
				expect(#world.voice.calls()).toBe(5)
				world.stepRadio(VOICE.EligibilityCacheSeconds - 10)
				expect(#world.voice.calls()).toBe(5)
			end
		)

		t.test(
			"자격 캐시가 만료돼 재조회가 오래 걸려도(여럿이 몰리거나 지연) 마지막 값을 써서 청취 Wire 가 끊기지 않고 새 송신도 거절되지 않는다",
			function()
				local world = newWorld({
					Radio = function(section)
						section.Voice.EligibilityCacheSeconds = 5
						section.Voice.EligibilityStaleSeconds = 100
					end,
				})
				local talker = person(world, "T", "Civilian", 300)
				local listener = person(world, "L", "Civilian", 300)
				settle(world)
				press(world, talker)
				expect(world.audio.audibleTo(listener.UserId)).toEqual({ talker.UserId })
				world.voice.setDelay(30) -- 재조회가 오래 걸린다
				world.stepRadio(10) -- TTL(5초)이 지나 재조회가 시작됐지만 아직 끝나지 않았다
				expect(radio(world).getSnapshot(listener).Voice).toBe("Yes")
				expect(world.audio.audibleTo(listener.UserId)).toEqual({ talker.UserId }) -- 끊기지 않는다
				expect(radio(world).isTransmitting(talker)).toBe(true)
				radio(world).setTransmit(talker, false)
				expect({ press(world, talker) }).toEqual({ true, CODE.Ok }) -- 새 송신도 거절되지 않는다
				world.stepRadio(40) -- 재조회가 끝나 새 값으로 교체되고, 그 뒤에도 유지
				expect(radio(world).getSnapshot(listener).Voice).toBe("Yes")
				expect(world.audio.audibleTo(listener.UserId)).toEqual({ talker.UserId })
			end
		)

		t.test("마이크(AudioDeviceInput)가 없으면 NoMic. 마이크가 생기면 통과", function()
			local world = newWorld()
			local player = person(world, "P", "Civilian", 300, true)
			settle(world)
			expect({ press(world, player) }).toEqual({ false, CODE.NoMic })
			world.voice.addMic(player)
			expect({ press(world, player) }).toEqual({ true, CODE.Ok })
		end)

		t.test("Debug.Radio.ForceVoiceEnabled 면 조회 없이 자격 있음(Yes)으로 본다", function()
			local world = newWorld({
				Debug = function(section)
					section.Radio.ForceVoiceEnabled = true
				end,
			})
			local talker = person(world, "T", "Civilian", 300)
			local listener = person(world, "L", "Civilian", 300)
			world.voice.setDefault(false) -- 조회했다면 No 가 나올 환경
			world.stepRadio(RADIO.Service.TickInterval * 2)
			expect(#world.voice.calls()).toBe(0)
			expect(radio(world).getSnapshot(talker).Voice).toBe("Yes")
			expect({ press(world, talker) }).toEqual({ true, CODE.Ok })
			expect(world.audio.audibleTo(listener.UserId)).toEqual({ talker.UserId })
		end)

		t.test(
			"Debug.Radio.DisableVoice·Voice.Enabled = false 면 음성 객체를 만들지 않고 NoVoice(Voice 표시는 No)",
			function()
				local debugOff = newWorld({
					Debug = function(section)
						section.Radio.DisableVoice = true
					end,
				})
				local disabled = newWorld({
					Radio = function(section)
						section.Voice.Enabled = false
					end,
				})
				for _, world in { debugOff, disabled } do
					local talker = person(world, "T", "Civilian", 300)
					person(world, "L", "Civilian", 300)
					settle(world)
					expect({ press(world, talker) }).toEqual({ false, CODE.NoVoice })
					expect(#world.audio.objects()).toBe(0)
					expect(radio(world).getSnapshot(talker).Voice).toBe("No")
				end
			end
		)

		t.test("검사 순서: WrongFaction → NotAlive → NoTarget → NoVoice → NoMic", function()
			local world = newWorld()
			local monster = person(world, "M", "Monster")
			local player = person(world, "P", "Civilian", nil, true)
			world.voice.setEnabled(player.UserId, false)
			settle(world)
			expect({ press(world, monster) }).toEqual({ false, CODE.WrongFaction })
			world.Services.SpawnService.setPhase(player, "Dead")
			expect({ press(world, player) }).toEqual({ false, CODE.NotAlive })
			world.Services.SpawnService.setPhase(player, "Alive")
			expect({ press(world, player) }).toEqual({ false, CODE.NoTarget }) -- 주파수가 없다
			radio(world).tune(player, 300)
			expect({ press(world, player) }).toEqual({ false, CODE.NoVoice }) -- 자격 없음이 마이크 없음보다 먼저
			world.voice.setEnabled(player.UserId, true)
			world.stepRadio(VOICE.EligibilityCacheSeconds + 1) -- 캐시가 만료돼 다시 조회
			expect({ press(world, player) }).toEqual({ false, CODE.NoMic })
			expect(#world.audio.equalizers()).toBe(0)
			expect(#world.audio.wires()).toBe(0)
		end)

		t.test("송신 중 마이크가 사라지면 Voice 로 끊긴다(알림 Voice, 객체 정리)", function()
			local world = newWorld()
			local talker = person(world, "T", "Civilian", 300)
			local listener = person(world, "L", "Civilian", 300)
			settle(world)
			local events = record(radio(world).TransmitChanged)
			press(world, talker)
			world.voice.removeMic(talker)
			world.stepRadio(RADIO.Service.TickInterval * 2)
			expect(radio(world).isTransmitting(talker)).toBe(false)
			expect(world.audio.audibleTo(listener.UserId)).toEqual({})
			expect(#world.audio.wires()).toBe(0)
			expect(events[#events][4]).toBe("Voice")
			local states = world.radioStates(talker)
			expect(states[#states].Notice.Code).toBe("Voice")
		end)

		t.test(
			"송신 중 자격이 사라지면(만료 뒤 재조회가 false) Voice 로 끊기고, 자격이 유지되면 만료 재조회 중에도 끊기지 않는다",
			function()
				local config = {
					Radio = function(section)
						section.Voice.EligibilityCacheSeconds = 5
					end,
				}
				local keep = newWorld(config)
				local keepTalker = person(keep, "T", "Civilian", 300)
				person(keep, "L", "Civilian", 300)
				settle(keep)
				press(keep, keepTalker)
				keep.stepRadio(14) -- 캐시가 두 번 넘게 만료되지만 자격은 그대로
				expect(radio(keep).isTransmitting(keepTalker)).toBe(true)

				local lose = newWorld(config)
				local talker = person(lose, "T", "Civilian", 300)
				person(lose, "L", "Civilian", 300)
				settle(lose)
				press(lose, talker)
				lose.voice.setEnabled(talker.UserId, false)
				lose.stepRadio(10)
				expect(radio(lose).isTransmitting(talker)).toBe(false)
				expect(radio(lose).getCounters().TransmitEnds.Voice).toBe(1)
				expect(radio(lose).getSnapshot(talker).Voice).toBe("No")
			end
		)
	end)
end
