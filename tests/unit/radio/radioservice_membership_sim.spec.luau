--!nonstrict
-- RadioService 멤버십 시뮬레이션 스펙(실제 RadioService·FactionService·RelationService 소스를 ServiceWorld 의 가짜 세계에서 실행, D-020). 계약: docs/stages/stage-11.md §3.6·§6·§9.2, 결정 D-293·D-294.
-- 사양 문장: "군대는 공용 군 주파수에 자동 참가한다. 민간인은 무전기를 얻어도 채널이 없고, 주파수 번호를 맞춰야 대화할 수 있다."
-- 규칙(검사 순서·장부)은 radiorules/radioledger 스펙이 시험하고 여기서는 진영 이벤트·리모트와의 연결과 텍스트 채널 멤버가 장부와 같아지는지를 본다.
-- 주의: toEqual 은 가짜 Instance(빈 표)끼리 항상 같다고 보므로 인스턴스 비교는 toBe 로 한다.
return function(t)
	local ServiceWorld = require("../../support/ServiceWorld")
	local expect = t.expect

	local RADIO = t.load("shared/Config/Radio")
	local FREQ = RADIO.Frequency
	local TEXT = RADIO.Text
	local CODE = t.load("shared/Logic/RadioRules").Code
	local SERVICES = { "FactionService", "RelationService", "RadioService" }

	local function newWorld()
		local world = ServiceWorld.new({
			services = SERVICES,
			combat = { fakes = { "SpawnService" } },
			radio = true,
		})
		expect(world.init()).toBeNil()
		expect(world.start()).toBeNil()
		return world
	end

	local function join(world, name, faction)
		local player = world.addPlayer(name)
		if faction ~= nil then
			expect((world.select(player, faction))).toBe(true)
			world.Services.SpawnService.setPhase(player, "Alive")
		end
		return player
	end

	local function radio(world)
		return world.Services.RadioService
	end

	local function channelNameOf(frequency)
		return TEXT.FrequencyNamePrefix .. frequency
	end

	local function record(signal)
		local list = {}
		signal:Connect(function(...)
			table.insert(list, { ... })
		end)
		return list
	end

	t.describe("군대는 공용 군 주파수에 자동 참가한다", function()
		t.test(
			"군대를 고르면 군 주파수 TextChannel 이 생기고 TextSource 가 만들어진다(AddPlayersOnJoin 은 false)",
			function()
				local world = newWorld()
				local joined = record(radio(world).MembershipChanged)
				local soldier = join(world, "S", "Military")
				local name = channelNameOf(FREQ.Military)
				expect(#world.text.channels()).toBe(1)
				expect(world.text.channels()[1].Name).toBe(name)
				expect(world.text.channels()[1].Parent).toBe(world.TextChatService)
				expect(world.text.log()[1]).toEqual({ Kind = "Created", Name = name, AddPlayersOnJoin = false })
				expect(world.text.membersOf(name)).toEqual({ soldier.UserId })
				expect(radio(world).getFrequency(soldier)).toBe(FREQ.Military)
				expect(radio(world).getTarget(soldier)).toBe("F" .. FREQ.Military)
				expect(#joined).toBe(1)
				expect(joined[1][1]).toBe(soldier)
				expect(joined[1][2]).toBe("F" .. FREQ.Military)
				expect(joined[1][3]).toBe(true)
			end
		)

		t.test(
			"군인은 모두 같은 채널(멤버 수 = 군인 수), 맞추기·끊기는 Fixed 로 거절된다",
			function()
				local world = newWorld()
				local one, two = join(world, "S1", "Military"), join(world, "S2", "Military")
				local name = channelNameOf(FREQ.Military)
				expect(#world.text.channels()).toBe(1)
				expect(world.text.membersOf(name)).toEqual({ one.UserId, two.UserId })
				expect({ radio(world).tune(one, 300) }).toEqual({ false, CODE.Fixed })
				expect({ radio(world).tune(one, nil) }).toEqual({ false, CODE.Fixed })
				expect({ radio(world).tune(one, FREQ.Military) }).toEqual({ false, CODE.Fixed })
				expect(world.text.membersOf(name)).toEqual({ one.UserId, two.UserId })
				expect(radio(world).getFrequency(one)).toBe(FREQ.Military)
				expect(radio(world).getSnapshot(one).FrequencyCount).toBe(2)
			end
		)
	end)

	t.describe("민간인은 주파수 번호를 맞춰야 대화할 수 있다", function()
		t.test("처음에는 채널이 없다(TextChannel 도 만들어지지 않는다)", function()
			local world = newWorld()
			local civilian = join(world, "C", "Civilian")
			expect(#world.text.channels()).toBe(0)
			expect(radio(world).getFrequency(civilian)).toBeNil()
			expect(radio(world).getTarget(civilian)).toBeNil()
			local snapshot = radio(world).getSnapshot(civilian)
			expect(snapshot.Mode).toBe("Tunable")
			expect(snapshot.Frequency).toBeNil()
			expect(snapshot.Target).toBeNil()
		end)

		t.test("번호를 맞추면 채널이 생기고 같은 번호끼리만 멤버가 된다", function()
			local world = newWorld()
			local a, b, c = join(world, "A", "Civilian"), join(world, "B", "Civilian"), join(world, "C", "Civilian")
			local events = record(radio(world).MembershipChanged)
			expect({ radio(world).tune(a, 300) }).toEqual({ true, CODE.Ok })
			expect(#world.text.channels()).toBe(1)
			expect(world.text.membersOf(channelNameOf(300))).toEqual({ a.UserId })
			expect({ radio(world).tune(b, 300) }).toEqual({ true, CODE.Ok })
			expect({ radio(world).tune(c, 301) }).toEqual({ true, CODE.Ok })
			expect(#world.text.channels()).toBe(2)
			expect(world.text.membersOf(channelNameOf(300))).toEqual({ a.UserId, b.UserId })
			expect(world.text.membersOf(channelNameOf(301))).toEqual({ c.UserId })
			expect(radio(world).getFrequency(a)).toBe(300)
			expect(radio(world).getTarget(a)).toBe("F300")
			expect(radio(world).getMembers("F300")).toEqual({ a, b })
			expect(radio(world).getMembers("F301")).toEqual({ c })
			expect(radio(world).getSnapshot(a).FrequencyCount).toBe(2)
			expect(radio(world).getSnapshot(c).FrequencyCount).toBe(1)
			expect(#events).toBe(3)
			expect(events[1][2]).toBe("F300")
			expect(events[1][3]).toBe(true)
		end)

		t.test("같은 번호를 다시 맞춰도 아무 일도 없다(멱등)", function()
			local world = newWorld()
			local a = join(world, "A", "Civilian")
			radio(world).tune(a, 300)
			local events = record(radio(world).MembershipChanged)
			expect({ radio(world).tune(a, 300) }).toEqual({ true, CODE.Ok })
			expect(#events).toBe(0)
			expect(#world.text.addCalls(a.UserId)).toBe(1)
		end)

		t.test("번호를 바꾸면 이전 채널에서 빠지고 새 채널로 들어간다", function()
			local world = newWorld()
			local a, b = join(world, "A", "Civilian"), join(world, "B", "Civilian")
			radio(world).tune(a, 300)
			radio(world).tune(b, 300)
			local events = record(radio(world).MembershipChanged)
			radio(world).tune(a, 305)
			expect(world.text.membersOf(channelNameOf(300))).toEqual({ b.UserId })
			expect(world.text.membersOf(channelNameOf(305))).toEqual({ a.UserId })
			expect(radio(world).getTarget(a)).toBe("F305")
			expect(events[1][2]).toBe("F300") -- Left 가 먼저
			expect(events[1][3]).toBe(false)
			expect(events[2][2]).toBe("F305")
			expect(events[2][3]).toBe(true)
		end)

		t.test("끊기(nil)는 멤버에서 빠진다. 이미 끊었어도 오류가 아니다", function()
			local world = newWorld()
			local a = join(world, "A", "Civilian")
			radio(world).tune(a, 300)
			expect({ radio(world).tune(a, nil) }).toEqual({ true, CODE.Ok })
			expect(world.text.membersOf(channelNameOf(300))).toEqual({})
			expect(radio(world).getFrequency(a)).toBeNil()
			expect(radio(world).getTarget(a)).toBeNil()
			expect({ radio(world).tune(a, nil) }).toEqual({ true, CODE.Ok })
		end)

		t.test(
			"군 번호는 Reserved, 번호 모양·범위·격자가 틀리면 Invalid(멤버십은 그대로)",
			function()
				local world = newWorld()
				local a = join(world, "A", "Civilian")
				radio(world).tune(a, 300)
				expect({ radio(world).tune(a, FREQ.Military) }).toEqual({ false, CODE.Reserved })
				local nan = 0 / 0
				for _, bad in { FREQ.Min - 1, FREQ.Max + 1, 300.5, -300, nan, math.huge, "300", true, { 300 } } do
					expect({ radio(world).tune(a, bad) }).toEqual({ false, CODE.Invalid })
				end
				expect(radio(world).getFrequency(a)).toBe(300)
				expect(world.text.membersOf(channelNameOf(300))).toEqual({ a.UserId })
				expect({ radio(world).tune(a, FREQ.Min) }).toEqual({ true, CODE.Ok }) -- 경계값은 유효
				expect({ radio(world).tune(a, FREQ.Max) }).toEqual({ true, CODE.Ok })
			end
		)

		t.test("진영이 없거나 괴수면 WrongFaction(번호 모양이 틀리면 Invalid 가 먼저)", function()
			local world = newWorld()
			local monster, nobody = join(world, "M", "Monster"), join(world, "N", nil)
			expect({ radio(world).tune(monster, 300) }).toEqual({ false, CODE.WrongFaction })
			expect({ radio(world).tune(nobody, 300) }).toEqual({ false, CODE.WrongFaction })
			expect({ radio(world).tune(monster, FREQ.Military) }).toEqual({ false, CODE.WrongFaction })
			expect({ radio(world).tune(monster, FREQ.Min - 1) }).toEqual({ false, CODE.Invalid })
			expect({ radio(world).tune(monster, nil) }).toEqual({ false, CODE.WrongFaction })
			expect(#world.text.channels()).toBe(0)
			expect(radio(world).getFrequency(monster)).toBeNil()
			expect(radio(world).getSnapshot(monster)).toBeNil()
			expect(radio(world).getSnapshot(nobody)).toBeNil()
		end)

		t.test("군인과 민간인은 어떤 번호로도 같은 채널에 섞이지 않는다", function()
			local world = newWorld()
			local soldier, civilian = join(world, "S", "Military"), join(world, "C", "Civilian")
			for frequency = FREQ.Military - 1, FREQ.Military + 1 do
				radio(world).tune(civilian, frequency)
				local members = world.text.membersOf(channelNameOf(FREQ.Military))
				expect(members).toEqual({ soldier.UserId })
			end
		end)
	end)

	t.describe("리모트 Radio.Tune 은 서버 함수와 같은 경로", function()
		t.test("(ok, code) 가 같고 장부·텍스트 채널이 같이 바뀐다", function()
			local world = newWorld()
			local a = join(world, "A", "Civilian")
			expect({ world.radioCall(a, "Tune", 310) }).toEqual({ true, CODE.Ok })
			expect(radio(world).getFrequency(a)).toBe(310)
			expect(world.text.membersOf(channelNameOf(310))).toEqual({ a.UserId })
			expect({ world.radioCall(a, "Tune", FREQ.Military) }).toEqual({ false, CODE.Reserved })
			expect({ world.radioCall(a, "Tune") }).toEqual({ true, CODE.Ok }) -- 인자 없음 = 끊기
			expect(radio(world).getFrequency(a)).toBeNil()
		end)
	end)

	t.describe("접속·시작 순서", function()
		t.test(
			"Init 과 Start 사이에 진영을 고른 사람도 Start 뒤에 장부·채널·카운터가 일치한다(Start 는 멱등)",
			function()
				local world = ServiceWorld.new({
					services = SERVICES,
					combat = { fakes = { "SpawnService" } },
					radio = true,
				})
				expect(world.init()).toBeNil()
				-- Init 이 끝난 뒤 Start 전에 진영을 고른 사람은 FactionChanged 로 이미 장부에 있고, Start 가 다시 채워도 겹치지 않는다
				local soldier = world.addPlayer("S")
				expect((world.select(soldier, "Military"))).toBe(true)
				expect(world.start()).toBeNil()
				expect(world.Services.RadioService.getFrequency(soldier)).toBe(FREQ.Military)
				expect(world.text.membersOf(channelNameOf(FREQ.Military))).toEqual({ soldier.UserId })
				local counters = world.Services.RadioService.getCounters()
				expect(counters.Users).toBe(1)
				expect(counters.Memberships).toBe(1)
				expect(counters.TextChannels).toBe(1)
				expect(counters.TextChannelsCreated).toBe(1)
			end
		)
	end)
end
