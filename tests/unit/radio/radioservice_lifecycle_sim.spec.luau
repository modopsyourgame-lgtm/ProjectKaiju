--!nonstrict
-- RadioService 사망·진영 전환·이탈 시뮬레이션 스펙(실제 RadioService·FactionService 소스 + 가짜 SpawnService, D-020). 계약: docs/stages/stage-11.md §3.6·§9.2, 결정 D-296.
-- 사양에 없어 정한 것(D-296): 사망하면 송신만 끊긴다(주파수·클랜 채널은 유지, Config.Radio.Death) / 진영 전환이면 모든 멤버십·송신이 정리된다 / 서버를 나가면 장부·객체·캐시가 모두 정리된다.
-- 주의: toEqual 은 가짜 Instance(빈 표)끼리 항상 같다고 보므로 인스턴스 비교는 toBe 로 한다.
return function(t)
	local ServiceWorld = require("../../support/ServiceWorld")
	local expect = t.expect

	local RADIO = t.load("shared/Config/Radio")
	local FREQ = RADIO.Frequency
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

	local function person(world, name, faction, frequency, userId)
		local player = world.addPlayer(name, userId)
		expect((world.select(player, faction))).toBe(true)
		world.Services.SpawnService.setPhase(player, "Alive")
		world.voice.addMic(player)
		if frequency ~= nil then
			expect(select(2, world.Services.RadioService.tune(player, frequency))).toBe(CODE.Ok)
		end
		return player
	end

	local function radio(world)
		return world.Services.RadioService
	end

	local function nameOf(frequency)
		return RADIO.Text.FrequencyNamePrefix .. frequency
	end

	local function record(signal)
		local list = {}
		signal:Connect(function(...)
			table.insert(list, { ... })
		end)
		return list
	end

	local function settle(world)
		world.stepRadio(3)
	end

	local function lastState(world, player)
		local states = world.radioStates(player)
		return states[#states]
	end

	t.describe("사망: 송신만 끊기고 채널은 유지된다", function()
		t.test(
			"군인이 송신 중 죽으면 송신이 끊기고(알림 Death, 객체 정리) 군 주파수 멤버는 유지, 재스폰 뒤 다시 송신 가능",
			function()
				local world = newWorld()
				local soldier, mate = person(world, "S", "Military"), person(world, "M", "Military")
				settle(world)
				radio(world).setTransmit(soldier, true)
				expect(world.audio.audibleTo(mate.UserId)).toEqual({ soldier.UserId })
				local events = record(radio(world).TransmitChanged)
				world.Services.SpawnService.died(soldier, nil, "Military")
				expect(radio(world).isTransmitting(soldier)).toBe(false)
				expect(world.audio.audibleTo(mate.UserId)).toEqual({})
				expect(#world.audio.wires()).toBe(0)
				expect(#world.audio.equalizers()).toBe(0)
				expect(events[1][2]).toBe(false)
				expect(events[1][4]).toBe("Death")
				world.stepRadio(RADIO.Service.TickInterval * 2)
				expect(lastState(world, soldier).Notice.Code).toBe("Death")
				expect(lastState(world, soldier).Transmitting).toBe(false)
				-- 주파수 멤버는 유지
				local name = nameOf(FREQ.Military)
				expect(world.text.membersOf(name)).toEqual({ soldier.UserId, mate.UserId })
				expect(radio(world).getFrequency(soldier)).toBe(FREQ.Military)
				-- 죽어 있는 동안은 송신할 수 없고, 재스폰하면 다시 된다
				expect({ radio(world).setTransmit(soldier, true) }).toEqual({ false, CODE.NotAlive })
				world.Services.SpawnService.setPhase(soldier, "Alive")
				expect({ radio(world).setTransmit(soldier, true) }).toEqual({ true, CODE.Ok })
				expect(world.audio.audibleTo(mate.UserId)).toEqual({ soldier.UserId })
			end
		)

		t.test("민간인은 죽어도 맞춰 둔 주파수가 유지된다(Death.KeepFrequency = true)", function()
			local world = newWorld()
			local civilian = person(world, "C", "Civilian", 300)
			world.Services.SpawnService.died(civilian, nil, "Civilian")
			expect(radio(world).getFrequency(civilian)).toBe(300)
			expect(world.text.membersOf(nameOf(300))).toEqual({ civilian.UserId })
			expect(radio(world).getTarget(civilian)).toBe("F300")
		end)

		t.test(
			"Death.KeepFrequency = false 면 민간인은 죽을 때 빠지고 군인은 군 공용 주파수를 유지한다",
			function()
				local world = newWorld({
					Radio = function(section)
						section.Death.KeepFrequency = false
					end,
				})
				local civilian, soldier = person(world, "C", "Civilian", 300), person(world, "S", "Military")
				world.Services.SpawnService.died(civilian, nil, "Civilian")
				world.Services.SpawnService.died(soldier, nil, "Military")
				expect(radio(world).getFrequency(civilian)).toBeNil()
				expect(world.text.membersOf(nameOf(300))).toEqual({})
				expect(radio(world).getFrequency(soldier)).toBe(FREQ.Military)
				expect(world.text.membersOf(nameOf(FREQ.Military))).toEqual({ soldier.UserId })
			end
		)

		t.test("송신 중이 아닌 사람이 죽어도 알림·신호가 없다", function()
			local world = newWorld()
			local soldier = person(world, "S", "Military")
			local events = record(radio(world).TransmitChanged)
			world.Services.SpawnService.died(soldier, nil, "Military")
			world.stepRadio(RADIO.Service.TickInterval * 2)
			expect(#events).toBe(0)
			local state = lastState(world, soldier)
			expect(state == nil or state.Notice == nil).toBe(true)
		end)
	end)

	t.describe("진영 전환: 모든 멤버십과 송신이 정리된다", function()
		t.test(
			"송신 중인 민간인이 군대로 전환하면 송신이 끊기고(알림 Faction) 주파수에서 빠져 군 공용 주파수로 들어간다",
			function()
				local world = newWorld()
				local player = person(world, "P", "Civilian", 300)
				local listener = person(world, "L", "Civilian", 300)
				settle(world)
				radio(world).setTransmit(player, true)
				local events = record(radio(world).TransmitChanged)
				world.advance(2)
				expect((world.select(player, "Military"))).toBe(true)
				expect(radio(world).isTransmitting(player)).toBe(false)
				expect(events[1][4]).toBe("Faction")
				expect(world.audio.audibleTo(listener.UserId)).toEqual({})
				expect(#world.audio.wires()).toBe(0)
				expect(world.text.membersOf(nameOf(300))).toEqual({ listener.UserId })
				expect(world.text.membersOf(nameOf(FREQ.Military))).toEqual({ player.UserId })
				expect(radio(world).getFrequency(player)).toBe(FREQ.Military)
				world.stepRadio(RADIO.Service.TickInterval * 2)
				expect(lastState(world, player).Notice.Code).toBe("Faction")
				expect(lastState(world, player).Mode).toBe("Fixed")
			end
		)

		t.test("괴수로 전환하면 아무 채널에도 남지 않고 상태 조회는 nil", function()
			local world = newWorld()
			local player = person(world, "P", "Civilian", 300)
			world.advance(2)
			expect((world.select(player, "Monster"))).toBe(true)
			expect(world.text.membersOf(nameOf(300))).toEqual({})
			expect(radio(world).getFrequency(player)).toBeNil()
			expect(radio(world).getTarget(player)).toBeNil()
			expect(radio(world).getSnapshot(player)).toBeNil()
			expect(radio(world).getCounters().Memberships).toBe(0)
			expect({ radio(world).tune(player, 300) }).toEqual({ false, CODE.WrongFaction })
		end)
	end)

	t.describe("이탈: 장부·객체·캐시가 모두 정리된다", function()
		t.test(
			"송신 중인 사람이 나가면 이퀄라이저·Wire·출력·TextSource·멤버십이 사라진다",
			function()
				local world = newWorld()
				local talker = person(world, "T", "Civilian", 300)
				local listener = person(world, "L", "Civilian", 300)
				settle(world)
				radio(world).setTransmit(talker, true)
				local eq = world.audio.equalizers()[1]
				local membership = record(radio(world).MembershipChanged)
				local transmit = record(radio(world).TransmitChanged)
				world.removePlayer(talker)
				expect(world.isDestroyed(eq)).toBe(true)
				expect(#world.audio.equalizers()).toBe(0)
				expect(#world.audio.wires()).toBe(0)
				expect(#world.audio.outputs()).toBe(1) -- 남은 사람의 출력만
				expect(world.audio.audibleTo(listener.UserId)).toEqual({})
				expect(world.text.membersOf(nameOf(300))).toEqual({ listener.UserId })
				expect(radio(world).getMembers("F300")).toEqual({ listener })
				expect(radio(world).getSnapshot(listener).FrequencyCount).toBe(1) -- 인원 수 표시가 갱신 대상이 된다
				expect(transmit[1][2]).toBe(false)
				expect(transmit[1][4]).toBe("Left")
				expect(membership[1][1]).toBe(talker)
				expect(membership[1][3]).toBe(false)
				local counters = radio(world).getCounters()
				expect(counters.Users).toBe(1)
				expect(counters.Memberships).toBe(1)
				expect(counters.Equalizers).toBe(0)
				expect(counters.Wires).toBe(0)
				expect(counters.Outputs).toBe(1)
			end
		)

		t.test("남은 사람에게 인원 수 변화가 상태 푸시로 간다", function()
			local world = newWorld()
			local a, b = person(world, "A", "Civilian", 300), person(world, "B", "Civilian", 300)
			settle(world)
			local before = #world.radioStates(a)
			world.removePlayer(b)
			world.stepRadio(RADIO.Service.TickInterval * 2)
			local states = world.radioStates(a)
			expect(#states).toBeGreaterThan(before)
			expect(states[#states].FrequencyCount).toBe(1)
		end)

		t.test(
			"같은 UserId 가 다시 들어오면 음성 자격을 처음부터 다시 조회한다(캐시를 잊었다)",
			function()
				local world = newWorld()
				local first = person(world, "A", "Civilian", 300, 777)
				settle(world)
				expect(#world.voice.calls(777)).toBe(1)
				world.removePlayer(first)
				world.stepRadio(2)
				local second = person(world, "A", "Civilian", 300, 777)
				settle(world)
				expect(#world.voice.calls(777)).toBe(2)
				expect(radio(world).getSnapshot(second).Voice).toBe("Yes")
				expect(radio(world).getMembers("F300")).toEqual({ second })
			end
		)

		t.test("자격 조회 중에 나가도 오류 없이 끝나고 캐시가 되살아나지 않는다", function()
			local world = newWorld()
			world.voice.setDelay(3)
			local player = person(world, "A", "Civilian", 300, 888)
			world.stepRadio(RADIO.Service.TickInterval) -- 조회 시작
			world.removePlayer(player)
			world.stepRadio(5)
			expect(#world.taskErrors).toBe(0)
			expect(radio(world).getCounters().Users).toBe(0)
			expect(radio(world).getCounters().Outputs).toBe(0)
		end)
	end)

	t.describe("Init 을 다시 불러도 연결이 겹치지 않는다", function()
		t.test(
			"Init 재호출 뒤에도 신호 연결 수가 그대로고 이전 장부·채널·객체는 치워진다",
			function()
				local world = newWorld()
				local soldier = person(world, "S", "Military")
				settle(world)
				local heartbeats = world.RunService.Heartbeat:Count()
				local removing = world.Players.PlayerRemoving:Count()
				local added = world.Players.PlayerAdded:Count()
				local function connectedCount()
					local connected = 0
					for _, entry in world.Services.FactionService.FactionChanged._entries do
						if entry.connected then
							connected += 1
						end
					end
					return connected
				end
				local factionChanged = connectedCount()
				expect(world.init()).toBeNil()
				expect(world.start()).toBeNil()
				expect(world.RunService.Heartbeat:Count()).toBe(heartbeats)
				expect(world.Players.PlayerRemoving:Count()).toBe(removing)
				expect(world.Players.PlayerAdded:Count()).toBe(added)
				expect(connectedCount()).toBe(factionChanged)
				-- 이전 세션의 채널·장부는 치워지고 Start 가 접속자를 한 번만 다시 채운다(채널·멤버십이 겹치지 않는다)
				expect(#world.text.channels()).toBe(1)
				expect(world.text.membersOf(nameOf(FREQ.Military))).toEqual({ soldier.UserId })
				expect(radio(world).getCounters().Memberships).toBe(1)
				expect(radio(world).getCounters().TextChannelsCreated).toBe(2)
				expect(radio(world).getFrequency(soldier)).toBe(FREQ.Military)
			end
		)
	end)
end
