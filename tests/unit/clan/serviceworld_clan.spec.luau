--!nonstrict
-- ServiceWorld 2b단계 확장(MessagingService · TextService · Enum.TextFilterContext · clan 리모트 도우미)의 시험.
-- 계약: docs/stages/stage-2b.md §9.1. 추가만 한다는 약속(1단계·2a 시험 불변)은 기존 스펙 전체가 통과하는 것으로 확인한다.
local fs = require("@lune/fs")
local FakeMessagingService = require("../../support/FakeMessagingService")
local FakeTextService = require("../../support/FakeTextService")
local ServiceWorld = require("../../support/ServiceWorld")

return function(t)
	local expect = t.expect

	-- 서비스 없이 세계만 만들고, 리모트 폴더에 가짜 리모트를 직접 단다(ClanService 가 없어도 도우미를 시험하려고).
	local function newWorld(opts)
		opts = opts or {}
		opts.services = opts.services or {}
		local world = ServiceWorld.new(opts)
		local folder = world.newInstance("Folder", "Remotes")
		folder.Parent = world.ReplicatedStorage
		function world.addFunction(name, callback)
			local remote = world.newInstance("RemoteFunction", name)
			remote.OnServerInvoke = callback
			remote.Parent = folder
		end
		function world.addEvent(name)
			local remote = world.InstanceLib.new("RemoteEvent")
			remote.Name = name
			remote.Parent = folder
			return remote
		end
		return world
	end

	t.describe("MessagingService", function()
		t.test(
			"game:GetService(MessagingService) = world.messaging, 서버 이름으로 허브에 연결된다",
			function()
				local world = newWorld({ serverName = "S1" })
				expect(world.game:GetService("MessagingService")).toBe(world.messaging)
				expect(world.messagingHub:connect("S1")).toBe(world.messaging)
			end
		)

		t.test("세계마다 전용 허브가 기본이라 서로 보이지 않는다", function()
			local a = newWorld({ serverName = "A" })
			local b = newWorld({ serverName = "B" })
			local got = {}
			b.messaging:SubscribeAsync("T", function(message)
				table.insert(got, message.Data)
			end)
			a.messaging:PublishAsync("T", 1)
			expect(#got).toBe(0)
		end)

		t.test(
			"허브를 공유한 두 세계: 한쪽의 발행을 다른 쪽이 받고, 지연은 공유 시간선으로 흐른다",
			function()
				local clock = ServiceWorld.newClock()
				local hub = FakeMessagingService.newHub({
					schedule = ServiceWorld.clockScheduler(clock),
					selfDelivery = false,
					now = clock.now,
				})
				local a = newWorld({ serverName = "A", sharedClock = clock, messagingHub = hub })
				local b = newWorld({ serverName = "B", sharedClock = clock, messagingHub = hub })
				expect(a.messagingHub).toBe(b.messagingHub)
				local gotB = {}
				b.game:GetService("MessagingService"):SubscribeAsync("T", function(message)
					table.insert(gotB, message.Data)
				end)
				hub:setDelay(2)
				a.game:GetService("MessagingService"):PublishAsync("T", "hello")
				ServiceWorld.stepAll({ a, b }, 1, 0.25)
				expect(#gotB).toBe(0)
				ServiceWorld.stepAll({ a, b }, 1.5, 0.25)
				expect(gotB).toEqual({ "hello" })
				expect(#clock.errors).toBe(0)
			end
		)

		t.test("기본 허브의 콜백 오류는 세계의 taskErrors 에 모인다", function()
			local world = newWorld({})
			world.messaging:SubscribeAsync("T", function()
				error("콜백 실패")
			end)
			world.messaging:PublishAsync("T", 1)
			expect(#world.taskErrors).toBe(1)
		end)
	end)

	t.describe("TextService · Enum.TextFilterContext", function()
		t.test(
			"Enum.TextFilterContext 는 세계의 소스 환경에 주입되고 가짜 TextService 가 그 값을 받아들인다",
			function()
				local world = newWorld({})
				expect(world.game:GetService("TextService")).toBe(world.text)
				local context = world.Enum.TextFilterContext.PublicChat
				expect(context.Name).toBe("PublicChat")
				expect(world.Enum.TextFilterContext.PrivateChat.Name).toBe("PrivateChat")
				local player = world.addPlayer("작성자")
				local result = world.text:FilterStringAsync("안녕", player.UserId, context)
				expect(result:GetNonChatStringForBroadcastAsync()).toBe("안녕")
			end
		)

		t.test("기본 presence 는 그 세계의 Players: 접속 중이면 통과, 나가면 오류", function()
			local world = newWorld({})
			local player = world.addPlayer("작성자")
			local context = world.Enum.TextFilterContext.PublicChat
			expect(world.text:FilterStringAsync("x", player.UserId, context)).never.toBeNil()
			world.removePlayer(player)
			expect(function()
				world.text:FilterStringAsync("x", player.UserId, context)
			end).toThrow("서버에 없다")
			expect(function()
				world.text:FilterStringAsync("x", 999999, context)
			end).toThrow("서버에 없다")
		end)

		t.test("opts.textService 는 그대로 쓴다(금지어 설정 포함)", function()
			local text = FakeTextService.new({ bannedWords = { "bad" } })
			local world = newWorld({ textService = text })
			expect(world.text).toBe(text)
			expect(world.game:GetService("TextService")).toBe(text)
		end)

		t.test(
			"서비스 소스와 같은 가짜 환경에서 Enum.TextFilterContext·MessagingService·TextService 가 보인다(world.runSource)",
			function()
				local world = newWorld({})
				local env = world.runSource(
					'return { context = Enum.TextFilterContext.PublicChat, text = game:GetService("TextService"), messaging = game:GetService("MessagingService") }'
				)
				expect(env.context).toBe(world.Enum.TextFilterContext.PublicChat)
				expect(env.text).toBe(world.text)
				expect(env.messaging).toBe(world.messaging)
			end
		)
	end)

	t.describe("clan 리모트 도우미", function()
		t.test(
			"clanCall 은 이름 3가지(Clan.Create · ClanCreate · Create)로 호출하고 반환값을 그대로 돌려준다",
			function()
				local world = newWorld({})
				local player = world.addPlayer("P")
				local seen = {}
				world.addFunction("Clan.Create", function(who, faction, name)
					table.insert(seen, { who, faction, name })
					return true, "Ok"
				end)
				for _, name in { "Clan.Create", "ClanCreate", "Create" } do
					local ok, code = world.clanCall(player, name, "Civilian", "이름")
					expect(ok).toBe(true)
					expect(code).toBe("Ok")
				end
				expect(#seen).toBe(3)
				expect(seen[1][1]).toBe(player)
				expect(seen[1][2]).toBe("Civilian")
				expect(function()
					world.clanCall(player, "NoSuch")
				end).toThrow("원격 호출 대상 없음")
			end
		)

		t.test(
			"scheduler 모드: 저장소·필터를 기다리는 호출은 시간을 흘려 끝낸다 / 응답 nil 도 그대로",
			function()
				local world = newWorld({ scheduler = true })
				local player = world.addPlayer("P")
				world.addFunction("Clan.Join", function()
					world.task.wait(3)
					return nil
				end)
				local before = world.clock
				local first, second = world.clanCall(player, "Join", "Civilian", "id")
				expect(first).toBeNil()
				expect(second).toBeNil()
				expect(world.clock - before).toBeGreaterThanOrEqual(3)
			end
		)

		t.test(
			"clanCallAsync 는 시작만 하고(done=false) 시험이 시간을 흘리면 끝난다(경쟁 시험용)",
			function()
				local world = newWorld({ scheduler = true })
				local player = world.addPlayer("P")
				world.addFunction("Clan.Leave", function()
					world.task.wait(2)
					return true, "Ok"
				end)
				local call = world.clanCallAsync(player, "Leave", "Civilian")
				expect(call.done).toBe(false)
				world.advance(1)
				expect(call.done).toBe(false)
				world.advance(1.5)
				expect(call.done).toBe(true)
				expect(call.results[1]).toBe(true)
				expect(call.results[2]).toBe("Ok")
			end
		)

		t.test(
			"멈춘 호출: scheduler 가 없으면 오류, 예산(callBudget)을 넘기면 오류, GetState 는 멈추면 동기 구간 위반",
			function()
				local sync = newWorld({})
				local player = sync.addPlayer("P")
				sync.addFunction("Clan.Delete", function()
					sync.task.wait(1)
				end)
				expect(function()
					sync.clanCall(player, "Delete", "Civilian")
				end).toThrow("scheduler")

				local timed = newWorld({ scheduler = true })
				local p2 = timed.addPlayer("P")
				timed.callBudget = 5
				timed.addFunction("Clan.Delete", function()
					timed.task.wait(100)
				end)
				expect(function()
					timed.clanCall(p2, "Delete", "Civilian")
				end).toThrow("안에 끝나지 않았다")

				local state = newWorld({ scheduler = true })
				local p3 = state.addPlayer("P")
				state.addFunction("Clan.GetState", function()
					state.task.wait(1)
				end)
				expect(function()
					state.clanState(p3)
				end).toThrow("동기 구간 위반")
			end
		)

		t.test("서버 콜백이 오류를 던지면 clanCall 도 오류로 드러낸다", function()
			local world = newWorld({})
			local player = world.addPlayer("P")
			world.addFunction("Clan.AddChannel", function()
				error("서버 버그")
			end)
			expect(function()
				world.clanCall(player, "AddChannel", "Civilian", "x")
			end).toThrow("서버 버그")
		end)

		t.test(
			"clanState = Clan.GetState 호출, clanStates = Clan.StateChanged 로 본인에게 간 상태들(순서대로, 남의 것 제외)",
			function()
				local world = newWorld({})
				local p1 = world.addPlayer("P1")
				local p2 = world.addPlayer("P2")
				world.addFunction("Clan.GetState", function(who)
					return { Seq = 7, Owner = who.Name }
				end)
				expect(world.clanState(p1)).toEqual({ Seq = 7, Owner = "P1" })
				local event = world.addEvent("Clan.StateChanged")
				event:FireClient(p1, { Seq = 1 })
				event:FireClient(p2, { Seq = 9 })
				event:FireClient(p1, { Seq = 2 })
				expect(world.clanStates(p1)).toEqual({ { Seq = 1 }, { Seq = 2 } })
				expect(world.firedTo(p2, "Clan.StateChanged")[1].args[1]).toEqual({ Seq = 9 })
			end
		)

		t.test(
			"서버 여러 대를 함께 기다린다: driveWorlds 에 넣은 세계의 Heartbeat 도 흐른다",
			function()
				local clock = ServiceWorld.newClock()
				local a = newWorld({ serverName = "A", sharedClock = clock, scheduler = true })
				local b = newWorld({ serverName = "B", sharedClock = clock, scheduler = true })
				local beats = 0
				b.RunService.Heartbeat:Connect(function()
					beats += 1
				end)
				a.driveWorlds = { a, b }
				local player = a.addPlayer("P")
				a.addFunction("Clan.Join", function()
					a.task.wait(1)
					return true
				end)
				a.clanCall(player, "Join", "Civilian", "id")
				expect(beats).toBeGreaterThan(0)
			end
		)
	end)

	t.describe("서비스 목록 { DataService, FactionService, RelationService, ClanService }", function()
		local present = fs.isFile("src/server/Services/ClanService.luau")

		t.test(
			"(ClanService 가 있으면) Priority 순서로 Init·Start 가 오류 없이 돌고 Heartbeat 를 흘려도 오류가 없다",
			function()
				if not present then
					return
				end
				local world = ServiceWorld.new({
					scheduler = true,
					services = { "DataService", "FactionService", "RelationService", "ClanService" },
				})
				expect(world.init()).toBeNil()
				expect(world.start()).toBeNil()
				world.advance(5)
				expect(world.taskErrors).toEqual({})
				expect(world.Services.ClanService).never.toBeNil()
			end
		)
	end)
end
