--!nonstrict
-- 시험 지원 ServiceWorld 의 11단계 확장 스펙: opts.radio 가 기존 부품(전투·진영·클랜·가짜 TextService)과 함께 켜져도 기본 동작이 그대로인지,
-- 옵션 표·Config 덮어쓰기·src/server/Radio 마운트가 약속대로인지 본다(가짜 엔진 객체 자체는 radioworld.spec). 계약: docs/stages/stage-11.md §9.1.
-- 이 스펙은 RadioService 구현에 기대지 않는다.
return function(t)
	local ServiceWorld = require("../../support/ServiceWorld")
	local expect = t.expect

	local FakeTextService = require("../../support/FakeTextService")

	t.describe("opts.radio 옵션", function()
		t.test("true 면 빈 옵션 표, 표를 주면 그대로 world.radioOpts 가 된다", function()
			local plain = ServiceWorld.new({ radio = true })
			expect(plain.radioOpts).toEqual({})
			local given = { voiceDefault = false, addDelay = 1 }
			local custom = ServiceWorld.new({ radio = given })
			expect(custom.radioOpts).toBe(given)
			expect(ServiceWorld.new({ radio = false }).radioOpts).toBeNil()
		end)

		t.test("opts.scheduler = true 를 직접 줘도 되고 opts 표는 바뀌지 않는다", function()
			local opts = { radio = true }
			local world = ServiceWorld.new(opts)
			expect(world.scheduler).toBe(true)
			expect(opts.scheduler).toBeNil()
			expect(ServiceWorld.new({ radio = true, scheduler = true }).scheduler).toBe(true)
		end)

		t.test("opts.config 로 Config.Radio 를 덮어쓸 수 있다", function()
			local world = ServiceWorld.new({
				radio = true,
				config = {
					Radio = function(section)
						section.Voice.MaxListeners = 3
					end,
				},
			})
			expect(world.Config.Radio.Voice.MaxListeners).toBe(3)
		end)
	end)

	t.describe("기존 부품과 함께", function()
		t.test(
			"기존 가짜 TextService(world.text)는 그대로 필터를 돌려주고 무전 도우미만 더해진다",
			function()
				local world = ServiceWorld.new({ radio = true })
				expect(world.text.calls).toEqual({})
				local player = world.addPlayer("A")
				local result =
					world.text:FilterStringAsync("hello", player.UserId, FakeTextService.TextFilterContext.PublicChat)
				expect(result:GetNonChatStringForBroadcastAsync()).toBe("hello")
				expect(#world.text.calls).toBe(1)
				expect(world.text.channels).toBeType("function")
				expect(world.text.membersOf).toBeType("function")
			end
		)

		t.test("전투 부품(가짜 SpawnService)·진영 서비스와 함께 켜진다", function()
			local world = ServiceWorld.new({
				services = { "FactionService", "RelationService" },
				combat = { fakes = { "SpawnService" } },
				radio = true,
			})
			expect(world.init()).toBeNil()
			world.start()
			expect(world.Services.SpawnService).never.toBeNil()
			local player = world.addPlayer("A")
			expect(world.select(player, "Military")).toBe(true)
			expect(world.Services.FactionService.getFaction(player)).toBe("Military")
			expect(world.voice.hasMic(player)).toBe(false)
			expect(world.audio.audibleTo(player.UserId)).toEqual({})
		end)

		t.test(
			"5a 괴수 부품(parentHook 를 쓴다)과 함께여도 채널 '만들어짐' 기록과 기존 훅이 모두 돈다",
			function()
				local world = ServiceWorld.new({
					services = { "FactionService", "RelationService" },
					monster = { fakes = "all" },
					radio = true,
				})
				expect(world.init()).toBeNil()
				local channel = world.InstanceLib.new("TextChannel")
				channel.Name = "X"
				channel.Parent = world.TextChatService
				expect(world.text.log()[1].Kind).toBe("Created")
				expect(world.text.channel("X")).toBe(channel)
			end
		)

		t.test("플레이어 접속·이탈과 Heartbeat 가 무전 부품 때문에 달라지지 않는다", function()
			local world = ServiceWorld.new({ radio = true })
			local added, beats = 0, 0
			world.Players.PlayerAdded:Connect(function()
				added += 1
			end)
			world.RunService.Heartbeat:Connect(function()
				beats += 1
			end)
			local player = world.addPlayer("A")
			world.removePlayer(player)
			world.advance(1)
			expect(added).toBe(1)
			expect(beats).toBeGreaterThan(0)
			expect(#world.Players:GetPlayers()).toBe(0)
		end)
	end)
end
