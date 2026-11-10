--!nonstrict
-- RadioService 리모트·상태 푸시 시뮬레이션 스펙(실제 RadioService·Net·Validate 소스, 리모트는 전부 world.invoke/radioFire 를 거친다: 서버 콜백이 yield 하면 시험 오류 = 동기 구간 위반). 계약: docs/stages/stage-11.md §6, 결정 D-299.
-- 사양 문장: "서버 권한" — 클라이언트가 보내는 것은 번호·채널 ID·대상 종류·키 눌림뿐이고, 멤버십·대상·청취자·음성 자격·채널 이름은 서버가 정한다. 다른 사람의 UserId·이름은 응답에 없다.
-- Init 에 대기가 없는지는 정적 스펙(tests/unit/data/profile_write_window)이 잡고, 여기서는 world.init() 이 오류 없이(yield 없이) 끝나는 것으로 확인한다.
return function(t)
	local ServiceWorld = require("../../support/ServiceWorld")
	local expect = t.expect

	local RADIO = t.load("shared/Config/Radio")
	local Names = t.load("shared/Names")
	local RadioUiState = t.load("shared/Logic/RadioUiState")
	local RadioAccess = t.load("shared/Data/RadioAccess")
	local NetConfig = t.load("shared/Config/Net")
	local CODE = t.load("shared/Logic/RadioRules").Code
	local SERVICES = { "FactionService", "RelationService", "RadioService" }
	local R = Names.Remote

	local function newWorld()
		local world = ServiceWorld.new({
			services = SERVICES,
			combat = { fakes = { "SpawnService" } },
			radio = true,
		})
		expect(world.init()).toBeNil()
		expect(world.yieldAttempts).toBe(0) -- Init 에서 대기하지 않았다
		expect(world.start()).toBeNil()
		return world
	end

	local function person(world, name, faction, frequency)
		local player = world.addPlayer(name)
		if faction ~= nil then
			expect((world.select(player, faction))).toBe(true)
			world.Services.SpawnService.setPhase(player, "Alive")
			world.voice.addMic(player)
		end
		if frequency ~= nil then
			expect(select(2, world.radioCall(player, "Tune", frequency))).toBe(CODE.Ok)
		end
		return player
	end

	local function radio(world)
		return world.Services.RadioService
	end

	local function tick(world)
		world.stepRadio(RADIO.Service.TickInterval * 2)
	end

	t.describe("리모트 준비", function()
		t.test(
			"Init 이 상태 이벤트와 요청 핸들러 4개·송신 이벤트를 준비한다(이름은 Names.Remote)",
			function()
				local world = newWorld()
				expect(world.remote(R.RadioState)).never.toBeNil()
				for _, name in { R.RadioGetState, R.RadioTune, R.RadioJoinClan, R.RadioSetTarget } do
					expect(world.remote(name)).never.toBeNil()
					expect(world.remote(name).OnServerInvoke).toBeType("function")
				end
				expect(world.remote(R.RadioTransmit)).never.toBeNil()
				expect(world.remote(R.RadioTransmit).OnServerEvent).never.toBeNil()
			end
		)
	end)

	t.describe("Radio.GetState: 본인 상태만, 모양은 계약의 Snapshot", function()
		t.test("괴수·진영 미선택·접속 아님이면 nil", function()
			local world = newWorld()
			local monster, nobody = person(world, "M", "Monster"), person(world, "N")
			expect(world.radioState(monster)).toBeNil()
			expect(world.radioState(nobody)).toBeNil()
			local left = person(world, "L", "Civilian")
			world.removePlayer(left)
			expect(radio(world).getSnapshot(left)).toBeNil()
		end)

		t.test(
			"스냅샷은 RadioUiState.parseSnapshot 을 통과하고 Seq 는 응답마다 늘어난다. 인자는 무시한다",
			function()
				local world = newWorld()
				local a, b = person(world, "A", "Civilian", 300), person(world, "B", "Military")
				local first = world.radioState(a)
				expect(RadioUiState.parseSnapshot(RADIO, RadioAccess, first)).never.toBeNil()
				expect(first.Mode).toBe("Tunable")
				expect(first.Frequency).toBe(300)
				expect(first.FrequencyCount).toBe(1)
				expect(first.Target).toBe("Frequency")
				expect(first.TargetChannelName).toBe(RADIO.Text.FrequencyNamePrefix .. 300)
				local second = world.radioCall(a, "GetState", b.UserId, "다른 사람")
				expect(second.Seq).toBeGreaterThan(first.Seq)
				expect(second.Faction).toBe("Civilian") -- 인자로 남의 상태를 달라고 해도 본인 것
				local soldier = world.radioState(b)
				expect(RadioUiState.parseSnapshot(RADIO, RadioAccess, soldier)).never.toBeNil()
				expect(soldier.Mode).toBe("Fixed")
				expect(soldier.Frequency).toBe(RADIO.Frequency.Military)
			end
		)

		t.test("다른 사람의 UserId·이름은 스냅샷에도 푸시에도 없다", function()
			local world = newWorld()
			local a = person(world, "비밀친구A", "Civilian", 300)
			local b = person(world, "비밀친구B", "Civilian", 300)
			local c = person(world, "비밀친구C", "Civilian", 300)
			world.stepRadio(3)
			local payloads = { world.radioState(a) }
			for _, pushed in world.radioStates(a) do
				table.insert(payloads, pushed)
			end
			expect(#payloads).toBeGreaterThan(1)
			local function scan(value)
				if type(value) == "table" then
					for key, inner in value do
						scan(key)
						scan(inner)
					end
				elseif type(value) == "number" then
					expect(value).never.toBe(b.UserId)
					expect(value).never.toBe(c.UserId)
				elseif type(value) == "string" then
					expect(string.find(value, "비밀친구", 1, true)).toBeNil()
					expect(string.find(value, tostring(b.UserId), 1, true)).toBeNil()
				end
			end
			for _, payload in payloads do
				scan(payload)
			end
			expect(payloads[1].FrequencyCount).toBe(3) -- 인원 수만 안다
		end)
	end)

	t.describe(
		"Radio.Tune · JoinClanChannel · SetTarget: 모양 → 규칙 → 적용, 결과는 (ok, code)",
		function()
			t.test(
				"Tune: 숫자·nil 만. 문자열·표·불리언은 Invalid, 추가 인자는 무시한다",
				function()
					local world = newWorld()
					local a = person(world, "A", "Civilian")
					for _, bad in { "300", true, { 300 }, 0 / 0, math.huge, 300.5 } do
						expect({ world.radioCall(a, "Tune", bad) }).toEqual({ false, CODE.Invalid })
						world.advance(1)
					end
					expect(radio(world).getFrequency(a)).toBeNil()
					expect({ world.radioCall(a, "Tune", 300, "F150", 999) }).toEqual({ true, CODE.Ok })
					expect(radio(world).getFrequency(a)).toBe(300)
				end
			)

			t.test(
				"Tune 호출 제한(Net.RateLimitOverrides): 버스트를 넘으면 nil, 시간이 지나면 다시 받는다",
				function()
					local world = newWorld()
					local a = person(world, "A", "Civilian")
					local limit = NetConfig.RateLimitOverrides["Radio.Tune"]
					for _ = 1, limit.Burst do
						expect({ world.radioCall(a, "Tune", 300) }).toEqual({ true, CODE.Ok })
					end
					expect((world.radioCall(a, "Tune", 300))).toBeNil() -- 제한: 핸들러가 불리지 않고 nil
					world.advance(2)
					expect({ world.radioCall(a, "Tune", 301) }).toEqual({ true, CODE.Ok })
				end
			)

			t.test(
				"JoinClanChannel: 모양이 틀리면 Invalid, 클랜이 없으면 NoClan, 나가기(nil)는 누구나 Ok, 괴수는 WrongFaction",
				function()
					local world = newWorld()
					local a, monster = person(world, "A", "Civilian"), person(world, "M", "Monster")
					expect({ world.radioCall(a, "JoinClanChannel", "Ch1") }).toEqual({ false, CODE.NoClan })
					world.advance(1)
					expect({ world.radioCall(a, "JoinClanChannel", 7) }).toEqual({ false, CODE.Invalid })
					world.advance(1)
					expect({ world.radioCall(a, "JoinClanChannel", string.rep("x", 100)) }).toEqual({
						false,
						CODE.Invalid,
					})
					world.advance(1)
					expect({ world.radioCall(a, "JoinClanChannel") }).toEqual({ true, CODE.Ok })
					world.advance(1)
					expect({ world.radioCall(monster, "JoinClanChannel", "Ch1") }).toEqual({ false, CODE.WrongFaction })
					expect(radio(world).getClanChannel(a)).toBeNil()
				end
			)

			t.test(
				"SetTarget: 종류만(Invalid), 없는 멤버십은 NoTarget, 괴수는 WrongFaction, 있으면 Ok",
				function()
					local world = newWorld()
					local a, monster = person(world, "A", "Civilian"), person(world, "M", "Monster")
					expect({ world.radioCall(a, "SetTarget", "Bogus") }).toEqual({ false, CODE.Invalid })
					world.advance(1)
					expect({ world.radioCall(a, "SetTarget", 5) }).toEqual({ false, CODE.Invalid })
					world.advance(1)
					expect({ world.radioCall(a, "SetTarget") }).toEqual({ false, CODE.Invalid })
					world.advance(1)
					expect({ world.radioCall(a, "SetTarget", "Frequency") }).toEqual({ false, CODE.NoTarget })
					world.advance(1)
					expect({ world.radioCall(a, "SetTarget", "Clan") }).toEqual({ false, CODE.NoTarget })
					world.advance(1)
					expect({ world.radioCall(monster, "SetTarget", "Frequency") }).toEqual({ false, CODE.WrongFaction })
					world.advance(1)
					world.radioCall(a, "Tune", 300)
					expect({ world.radioCall(a, "SetTarget", "Frequency") }).toEqual({ true, CODE.Ok })
				end
			)

			t.test("괴수는 모든 무전 요청이 WrongFaction(상태 조회는 nil)", function()
				local world = newWorld()
				local monster = person(world, "M", "Monster")
				expect({ world.radioCall(monster, "Tune", 300) }).toEqual({ false, CODE.WrongFaction })
				expect({ world.radioCall(monster, "JoinClanChannel", "Ch1") }).toEqual({ false, CODE.WrongFaction })
				expect({ world.radioCall(monster, "SetTarget", "Frequency") }).toEqual({ false, CODE.WrongFaction })
				world.radioFire(monster, "Transmit", true)
				expect(radio(world).getCounters().TransmitRejected.WrongFaction).toBe(1)
				expect(world.radioState(monster)).toBeNil()
				expect(#world.text.channels()).toBe(0)
			end)
		end
	)

	t.describe("Radio.Transmit(이벤트): boolean 만, 대상·청취자는 서버가 정한다", function()
		t.test("boolean 이 아니면 버린다(거절 카운터·알림도 없다)", function()
			local world = newWorld()
			local a = person(world, "A", "Civilian", 300)
			for _, bad in { "true", 1, { true }, 0 / 0 } do
				world.radioFire(a, "Transmit", bad)
			end
			world.radioFire(a, "Transmit")
			expect(radio(world).getCounters().TransmitRejected).toEqual({})
			expect(radio(world).isTransmitting(a)).toBe(false)
			tick(world)
			local states = world.radioStates(a)
			expect(states[#states].Notice).toBeNil()
		end)

		t.test(
			"눌림이 거절되면 코드가 Notice 로 본인에게만 푸시되고 한 번 보낸 뒤 지워진다",
			function()
				local world = newWorld()
				local a = person(world, "A", "Civilian", 300) -- 음성 자격 조회가 아직 끝나지 않았다(확인 중)
				world.radioFire(a, "Transmit", true)
				expect(radio(world).getCounters().TransmitRejected.NoVoice).toBe(1)
				tick(world)
				local states = world.radioStates(a)
				expect(states[#states].Notice.Code).toBe(CODE.NoVoice)
				local noticeId = states[#states].Notice.Id
				world.radioCall(a, "Tune", 301)
				tick(world)
				states = world.radioStates(a)
				expect(states[#states].Notice).toBeNil()
				world.voice.removeMic(a) -- 음성 자격 조회가 끝났으니 이번에는 마이크 없음으로 거절된다
				world.radioFire(a, "Transmit", true)
				tick(world)
				states = world.radioStates(a)
				expect(states[#states].Notice.Code).toBe(CODE.NoMic)
				expect(states[#states].Notice.Id).toBeGreaterThan(noticeId)
			end
		)

		t.test("호출 제한(6/초, 버스트 10)을 넘는 눌림은 버려진다", function()
			local world = newWorld()
			local a = person(world, "A", "Civilian", 300)
			local limit = NetConfig.RateLimitOverrides["Radio.Transmit"]
			for _ = 1, limit.Burst + 5 do
				world.radioFire(a, "Transmit", true)
			end
			expect(radio(world).getCounters().TransmitRejected.NoVoice).toBe(limit.Burst)
		end)

		t.test(
			"눌림 연타로 호출 제한 버킷이 바닥나도 뗌(false)은 처리돼 송신이 끝난다",
			function()
				local world = newWorld()
				local talker = person(world, "T", "Civilian", 300)
				person(world, "M", "Civilian", 300)
				world.stepRadio(3)
				local limit = NetConfig.RateLimitOverrides["Radio.Transmit"]
				world.radioFire(talker, "Transmit", true)
				expect(radio(world).isTransmitting(talker)).toBe(true)
				for _ = 1, limit.Burst + 5 do -- 눌림 연타: 버킷을 비운다(뒤의 눌림은 제한에 걸려 버려진다)
					world.radioFire(talker, "Transmit", true)
				end
				world.radioFire(talker, "Transmit", false) -- 같은 시각의 마지막 뗌
				expect(radio(world).isTransmitting(talker)).toBe(false)
				expect(#world.audio.wires()).toBe(0)
			end
		)

		t.test(
			"추가 인자(대상 키 등)를 보내도 무시한다: 송신 대상은 서버 장부의 대상뿐",
			function()
				local world = newWorld()
				local talker = person(world, "T", "Civilian", 300)
				local mate = person(world, "M", "Civilian", 300)
				local soldier = person(world, "S", "Military")
				world.stepRadio(3)
				world.radioFire(talker, "Transmit", true, "F" .. RADIO.Frequency.Military, soldier.UserId)
				expect(radio(world).isTransmitting(talker)).toBe(true)
				expect(radio(world).getTarget(talker)).toBe("F300")
				expect(world.audio.audibleTo(mate.UserId)).toEqual({ talker.UserId })
				expect(world.audio.audibleTo(soldier.UserId)).toEqual({})
				world.radioFire(talker, "Transmit", false)
				expect(radio(world).isTransmitting(talker)).toBe(false)
				expect(#world.audio.wires()).toBe(0)
			end
		)
	end)

	t.describe("상태 푸시(Radio.State): 변경이 있을 때만, 간격으로 합친다", function()
		t.test(
			"변경이 없으면 더 보내지 않고, 한 간격 안의 여러 변경은 하나로 합쳐진다. Seq 는 단조 증가",
			function()
				local world = newWorld()
				local a = person(world, "A", "Civilian")
				tick(world)
				local count = #world.radioStates(a)
				expect(count).toBeGreaterThan(0)
				world.stepRadio(3)
				expect(#world.radioStates(a)).toBe(count) -- 변화 없음: 더 오지 않는다
				for _, frequency in { 300, 301, 302 } do
					world.radioCall(a, "Tune", frequency)
				end
				world.stepRadio(RADIO.Service.TickInterval)
				local states = world.radioStates(a)
				expect(#states).toBe(count + 1)
				expect(states[#states].Frequency).toBe(302)
				local last = 0
				for _, state in states do
					expect(state.Seq).toBeGreaterThan(last)
					last = state.Seq
				end
			end
		)

		t.test(
			"진영을 고르면 상태가 푸시되고(군인은 군 주파수), 괴수는 아무것도 받지 않는다",
			function()
				local world = newWorld()
				local soldier = person(world, "S", "Military")
				local monster = person(world, "M", "Monster")
				tick(world)
				local states = world.radioStates(soldier)
				expect(states[#states].Mode).toBe("Fixed")
				expect(states[#states].Frequency).toBe(RADIO.Frequency.Military)
				expect(#world.radioStates(monster)).toBe(0)
			end
		)

		t.test(
			"같은 채널의 다른 사람이 들고 나면 남은 사람에게 인원 수가 푸시된다",
			function()
				local world = newWorld()
				local a = person(world, "A", "Civilian", 300)
				tick(world)
				local before = #world.radioStates(a)
				local b = person(world, "B", "Civilian", 300)
				tick(world)
				local states = world.radioStates(a)
				expect(#states).toBeGreaterThan(before)
				expect(states[#states].FrequencyCount).toBe(2)
				expect(b).never.toBeNil()
			end
		)
	end)
end
