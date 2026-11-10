--!nonstrict
-- RadioService 텍스트 채널 시뮬레이션 스펙(실제 RadioService·TextChannels 소스를 ServiceWorld 의 가짜 TextChatService 위에서 실행, D-020). 계약: docs/stages/stage-11.md §3.6·§3.7·§9.2, 결정 D-295.
-- 사양 문장: "텍스트: TextChatService로 주파수마다 TextChannel을 만든다(Roblox 기본 필터링과 자동 번역이 그대로 적용되게 할 것. 자체 번역 구현 금지)."
-- 이름 규칙·AddPlayersOnJoin = false·SendAsync/필터 호출 없음·빈 채널 정리·채팅이 꺼진 사용자·예외 재시도·낡은 사건에도 장부와 일치(조정)를 본다.
-- 주의: toEqual 은 가짜 Instance(빈 표)끼리 항상 같다고 보므로 인스턴스 비교는 toBe 로 한다.
return function(t)
	local ServiceWorld = require("../../support/ServiceWorld")
	local expect = t.expect

	local RADIO = t.load("shared/Config/Radio")
	local TEXT = RADIO.Text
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

	local function civilian(world, name)
		local player = world.addPlayer(name)
		expect((world.select(player, "Civilian"))).toBe(true)
		world.Services.SpawnService.setPhase(player, "Alive")
		return player
	end

	local function radio(world)
		return world.Services.RadioService
	end

	local function nameOf(frequency)
		return TEXT.FrequencyNamePrefix .. frequency
	end

	local function destroyedCount(world, name)
		local count = 0
		for _, entry in world.text.log() do
			if entry.Kind == "Destroyed" and entry.Name == name then
				count += 1
			end
		end
		return count
	end

	t.describe("TextChannel 이름·생성", function()
		t.test(
			"이름 = 접두어 + 번호('RBX' 로 시작하지 않는다), TextChatService 아래, AddPlayersOnJoin = false 로 Parent 를 받는다, Snapshot.TargetChannelName 과 같다",
			function()
				local world = newWorld()
				local a = civilian(world, "A")
				radio(world).tune(a, 321)
				local channel = world.text.channels()[1]
				expect(channel.Name).toBe(TEXT.FrequencyNamePrefix .. "321")
				expect(string.sub(channel.Name, 1, 3)).never.toBe("RBX")
				expect(channel.Parent).toBe(world.TextChatService)
				expect(channel.AddPlayersOnJoin).toBe(false)
				expect(world.text.log()[1].AddPlayersOnJoin).toBe(false) -- Parent 를 받는 순간에 이미 false
				expect(radio(world).getSnapshot(a).TargetChannelName).toBe(channel.Name)
			end
		)

		t.test("접속만 해서는 아무 채널도 자동으로 들어가지 않는다(자동 참가 끔)", function()
			local world = newWorld()
			radio(world).tune(civilian(world, "A"), 300)
			local late = world.addPlayer("늦은 사람")
			expect(world.text.membersOf(nameOf(300))).never.toContain(late.UserId)
			expect(#world.text.membersOf(nameOf(300))).toBe(1)
		end)

		t.test(
			"자체 필터·번역·SendAsync 를 쓰지 않는다(엔진 기본 필터링·자동 번역이 그대로 적용)",
			function()
				local world = newWorld()
				local a, b = civilian(world, "A"), civilian(world, "B")
				radio(world).tune(a, 300)
				radio(world).tune(b, 300)
				radio(world).tune(a, 301)
				radio(world).tune(a, nil)
				world.advance(TEXT.DestroyEmptyDelay + 1)
				expect(#world.text.sendCalls()).toBe(0)
				expect(#world.text.calls).toBe(0) -- TextService:FilterStringAsync 호출 없음
			end
		)
	end)

	t.describe("빈 채널 정리(멤버 0 → DestroyEmptyDelay 뒤 삭제)", function()
		t.test("멤버가 0 이 되어도 지연 전에는 남고, 지연 뒤에는 삭제된다", function()
			local world = newWorld()
			local a = civilian(world, "A")
			radio(world).tune(a, 300)
			radio(world).tune(a, nil)
			expect(#world.text.channels()).toBe(1)
			world.advance(TEXT.DestroyEmptyDelay - 2)
			expect(#world.text.channels()).toBe(1)
			expect(destroyedCount(world, nameOf(300))).toBe(0)
			world.advance(3)
			expect(#world.text.channels()).toBe(0)
			expect(destroyedCount(world, nameOf(300))).toBe(1)
			local counters = radio(world).getCounters()
			expect(counters.TextChannels).toBe(0)
			expect(counters.TextChannelsCreated).toBe(1)
			expect(counters.TextChannelsDestroyed).toBe(1)
		end)

		t.test("그사이 다시 참가하면 같은 채널이 유지된다(취소)", function()
			local world = newWorld()
			local a, b = civilian(world, "A"), civilian(world, "B")
			radio(world).tune(a, 300)
			local channel = world.text.channels()[1]
			radio(world).tune(a, nil)
			world.advance(TEXT.DestroyEmptyDelay - 2)
			radio(world).tune(b, 300)
			world.advance(TEXT.DestroyEmptyDelay * 2)
			expect(world.text.channels()[1]).toBe(channel)
			expect(world.text.membersOf(nameOf(300))).toEqual({ b.UserId })
			expect(destroyedCount(world, nameOf(300))).toBe(0)
			-- 다시 비면 그때부터 다시 센다
			radio(world).tune(b, nil)
			world.advance(TEXT.DestroyEmptyDelay + 1)
			expect(#world.text.channels()).toBe(0)
		end)

		t.test("삭제된 번호로 다시 맞추면 새 채널이 만들어진다", function()
			local world = newWorld()
			local a = civilian(world, "A")
			radio(world).tune(a, 300)
			radio(world).tune(a, nil)
			world.advance(TEXT.DestroyEmptyDelay + 1)
			radio(world).tune(a, 300)
			expect(#world.text.channels()).toBe(1)
			expect(world.text.membersOf(nameOf(300))).toEqual({ a.UserId })
			expect(radio(world).getCounters().TextChannelsCreated).toBe(2)
		end)

		t.test("플레이어가 나가서 비어도 정리된다", function()
			local world = newWorld()
			local a = civilian(world, "A")
			radio(world).tune(a, 300)
			world.removePlayer(a)
			world.advance(TEXT.DestroyEmptyDelay + 1)
			expect(#world.text.channels()).toBe(0)
		end)
	end)

	t.describe("AddUserAsync 실패는 장부와 어긋나지 않게 처리한다", function()
		t.test(
			"채팅이 꺼진 사용자 (nil, false) 는 오류가 아니고 재시도하지 않는다(장부 멤버십은 정상)",
			function()
				local world = newWorld()
				local a = civilian(world, "A")
				world.text.failAddFor(a.UserId, "nochat", 5)
				expect({ radio(world).tune(a, 300) }).toEqual({ true, "Ok" })
				world.advance(TEXT.AddUserRetryDelay * TEXT.AddUserMaxAttempts + 1)
				expect(#world.text.addCalls(a.UserId)).toBe(1)
				expect(world.text.membersOf(nameOf(300))).toEqual({})
				expect(radio(world).getFrequency(a)).toBe(300)
				expect(radio(world).getMembers("F300")).toEqual({ a })
				local counters = radio(world).getCounters()
				expect(counters.TextNoChat).toBe(1)
				expect(counters.TextAddFailed).toBe(0)
				expect(#world.taskErrors).toBe(0)
				expect(#world.warnings).toBe(0)
			end
		)

		t.test(
			"포기한 뒤 아무것도 바꾸지 않아도 GiveUpRetrySeconds 뒤 틱이 다시 시도해 장부와 맞춘다(일시 장애 복구)",
			function()
				local world = newWorld()
				local a = civilian(world, "A")
				world.text.failAddFor(a.UserId, "error", TEXT.AddUserMaxAttempts) -- 첫 조정이 모두 실패 → 포기
				radio(world).tune(a, 300)
				world.advance(TEXT.AddUserRetryDelay * TEXT.AddUserMaxAttempts + 1)
				expect(#world.text.addCalls(a.UserId)).toBe(TEXT.AddUserMaxAttempts)
				expect(world.text.membersOf(nameOf(300))).toEqual({})
				world.advance(TEXT.GiveUpRetrySeconds + 1) -- 장애가 끝난 뒤
				expect(world.text.membersOf(nameOf(300))).toEqual({ a.UserId })
				expect(#world.text.addCalls(a.UserId)).toBe(TEXT.AddUserMaxAttempts + 1)
				expect(radio(world).getFrequency(a)).toBe(300)
				world.advance(TEXT.GiveUpRetrySeconds * 3) -- 맞춘 뒤에는 더 시도하지 않는다
				expect(#world.text.addCalls(a.UserId)).toBe(TEXT.AddUserMaxAttempts + 1)
				expect(#world.taskErrors).toBe(0)
			end
		)

		t.test(
			"포기 뒤에도 계속 실패하면 GiveUpRetrySeconds 간격으로만 다시 시도한다(틱마다 부르지 않는다)",
			function()
				local world = newWorld()
				local a = civilian(world, "A")
				world.text.failAddFor(a.UserId, "error", 1000)
				radio(world).tune(a, 300)
				world.advance(TEXT.GiveUpRetrySeconds * 3)
				-- 시도 묶음(AddUserMaxAttempts 번)이 포기 간격마다 한 번씩만: 30초×3 동안 많아야 5묶음
				expect(#world.text.addCalls(a.UserId) <= TEXT.AddUserMaxAttempts * 5).toBe(true)
				expect(#world.text.addCalls(a.UserId) >= TEXT.AddUserMaxAttempts * 2).toBe(true)
				expect(world.text.membersOf(nameOf(300))).toEqual({})
				expect(#world.taskErrors).toBe(0)
			end
		)

		t.test("포기한 플레이어가 나가면 틱이 다시 시도하지 않는다", function()
			local world = newWorld()
			local a = civilian(world, "A")
			world.text.failAddFor(a.UserId, "error", 1000)
			radio(world).tune(a, 300)
			world.advance(TEXT.AddUserRetryDelay * TEXT.AddUserMaxAttempts + 1)
			local before = #world.text.addCalls(a.UserId)
			world.removePlayer(a)
			world.advance(TEXT.GiveUpRetrySeconds * 2)
			expect(#world.text.addCalls(a.UserId)).toBe(before)
			expect(#world.taskErrors).toBe(0)
		end)

		t.test("예외는 AddUserMaxAttempts 번까지 AddUserRetryDelay 간격으로 재시도한다", function()
			local world = newWorld()
			local a = civilian(world, "A")
			world.text.failAddFor(a.UserId, "error", TEXT.AddUserMaxAttempts - 1)
			radio(world).tune(a, 300)
			expect(world.text.membersOf(nameOf(300))).toEqual({}) -- 첫 시도는 실패했다
			world.advance(TEXT.AddUserRetryDelay * (TEXT.AddUserMaxAttempts - 1) + 0.5)
			expect(world.text.membersOf(nameOf(300))).toEqual({ a.UserId })
			expect(#world.text.addCalls(a.UserId)).toBe(TEXT.AddUserMaxAttempts)
			expect(radio(world).getCounters().TextAddFailed).toBe(TEXT.AddUserMaxAttempts - 1)
		end)

		t.test(
			"끝내 실패하면 포기하고, 다음 조정(번호를 바꿈)에서 다시 시도해 장부와 맞춘다",
			function()
				local world = newWorld()
				local a = civilian(world, "A")
				world.text.failAddFor(a.UserId, "error", TEXT.AddUserMaxAttempts + 1)
				radio(world).tune(a, 300)
				world.advance(TEXT.AddUserRetryDelay * TEXT.AddUserMaxAttempts + 1)
				expect(#world.text.addCalls(a.UserId)).toBe(TEXT.AddUserMaxAttempts) -- 더 시도하지 않는다
				expect(world.text.membersOf(nameOf(300))).toEqual({})
				expect(radio(world).getFrequency(a)).toBe(300) -- 장부는 그대로
				radio(world).tune(a, 301)
				world.advance(TEXT.AddUserRetryDelay * 2 + 1)
				expect(world.text.membersOf(nameOf(301))).toEqual({ a.UserId })
				expect(#world.taskErrors).toBe(0)
			end
		)
	end)

	t.describe("낡은 사건에도 TextChannel 멤버는 장부와 일치한다(조정)", function()
		t.test(
			"AddUserAsync 가 끝나기 전에 번호를 바꿔도 마지막 번호의 채널에만 남는다",
			function()
				local world = newWorld()
				local a = civilian(world, "A")
				world.text.setAddDelay(2)
				radio(world).tune(a, 300)
				world.advance(1)
				radio(world).tune(a, 301) -- 300 에 넣는 중에 바꿈
				world.advance(10)
				expect(world.text.membersOf(nameOf(300))).toEqual({})
				expect(world.text.membersOf(nameOf(301))).toEqual({ a.UserId })
				expect(#world.taskErrors).toBe(0)
			end
		)

		t.test("넣는 중에 끊어도(nil) 아무 채널에도 남지 않는다", function()
			local world = newWorld()
			local a = civilian(world, "A")
			world.text.setAddDelay(2)
			radio(world).tune(a, 300)
			world.advance(1)
			radio(world).tune(a, nil)
			world.advance(10)
			expect(world.text.membersOf(nameOf(300))).toEqual({})
			expect(radio(world).getFrequency(a)).toBeNil()
		end)

		t.test("넣는 중에 나가도 오류 없이 정리된다", function()
			local world = newWorld()
			local a = civilian(world, "A")
			world.text.setAddDelay(2)
			radio(world).tune(a, 300)
			world.removePlayer(a)
			world.advance(10)
			expect(#world.taskErrors).toBe(0)
			expect(world.text.membersOf(nameOf(300))).toEqual({})
			expect(radio(world).getMembers("F300")).toEqual({})
		end)

		t.test(
			"조정은 플레이어마다 한 번에 하나만 돈다(빠른 연타에도 AddUserAsync 가 겹치지 않는다)",
			function()
				local world = newWorld()
				local a = civilian(world, "A")
				world.text.setAddDelay(1)
				for frequency = 300, 303 do
					radio(world).tune(a, frequency)
				end
				world.advance(20)
				expect(world.text.membersOf(nameOf(303))).toEqual({ a.UserId })
				for frequency = 300, 302 do
					expect(world.text.membersOf(nameOf(frequency))).toEqual({})
				end
				expect(#world.text.addCalls(a.UserId)).toBeLessThan(4) -- 중간 번호를 건너뛴 만큼 호출이 줄어든다
			end
		)
	end)
end
