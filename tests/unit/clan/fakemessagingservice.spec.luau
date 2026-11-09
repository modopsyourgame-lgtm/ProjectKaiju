--!nonstrict
-- 가짜 MessagingService(tests/support/FakeMessagingService)의 시험. 계약: docs/stages/stage-2b.md §9.1.
-- 클랜 동기화(D-047) 스펙들이 이 가짜를 "진짜 MessagingService 의 최악 동작(유실·지연·중복·순서 뒤바뀜·오류)"이라고 믿고 쓰므로,
-- 가짜의 의미가 틀리면 여기서 먼저 잡혀야 한다.
local FakeMessagingService = require("../../support/FakeMessagingService")

return function(t)
	local expect = t.expect

	-- 수동 스케줄러: env.advance(초) 로 시간을 흘리면 도래한 지연 전달이 실행된다.
	local function newEnv(hubOpts)
		local env = { now = 1000, queue = {} }
		hubOpts = hubOpts or {}
		hubOpts.schedule = function(seconds, fn)
			table.insert(env.queue, { due = env.now + seconds, fn = fn })
		end
		hubOpts.now = function()
			return env.now
		end
		env.hub = FakeMessagingService.newHub(hubOpts)
		env.A = env.hub:connect("A")
		env.B = env.hub:connect("B")
		env.got = { A = {}, B = {} }
		function env.listen(server, topic)
			local service = env.hub:connect(server)
			return service:SubscribeAsync(topic or "T", function(message)
				table.insert(env.got[server], message)
			end)
		end
		function env.advance(seconds)
			env.now += seconds
			local due, rest = {}, {}
			for _, entry in env.queue do
				table.insert(entry.due <= env.now and due or rest, entry)
			end
			env.queue = rest
			table.sort(due, function(a, b)
				return a.due < b.due
			end)
			for _, entry in due do
				entry.fn()
			end
		end
		function env.datas(server)
			local list = {}
			for _, message in env.got[server] do
				table.insert(list, message.Data)
			end
			return list
		end
		return env
	end

	----------------------------------------------------------------------
	t.describe("한도", function()
		t.test("토픽 이름은 1~80자만(발행·구독 모두), 문자열이 아니어도 오류", function()
			local env = newEnv()
			local cases = {
				{ "", false },
				{ "x", true },
				{ string.rep("x", 80), true },
				{ string.rep("x", 81), false },
				{ 5, false },
			}
			for _, case in cases do
				local publishOk = pcall(function()
					env.A:PublishAsync(case[1], "m")
				end)
				local subscribeOk = pcall(function()
					env.A:SubscribeAsync(case[1], function() end)
				end)
				expect(publishOk).toBe(case[2])
				expect(subscribeOk).toBe(case[2])
			end
		end)

		t.test(
			"메시지는 직렬화 1kB 초과면 발행 오류(1024 는 통과, 1025 는 거절), 거절된 발행은 기록·전달이 없다",
			function()
				local env = newEnv()
				env.listen("B")
				expect(pcall(function()
					env.A:PublishAsync("T", string.rep("x", 1024))
				end)).toBe(true)
				expect(function()
					env.A:PublishAsync("T", string.rep("x", 1025))
				end).toThrow("너무 크다")
				expect(#env.hub.published).toBe(1)
				expect(#env.got.B).toBe(1)
			end
		)

		t.test(
			"표 메시지는 JSON 길이로 센다 / 직렬화할 수 없는 값은 오류 / 한도는 설정 가능",
			function()
				local env = newEnv({ maxMessageBytes = 20 })
				expect(pcall(function()
					env.A:PublishAsync("T", { K = "a" })
				end)).toBe(true)
				expect(function()
					env.A:PublishAsync("T", { K = string.rep("a", 30) })
				end).toThrow("너무 크다")
				expect(function()
					env.A:PublishAsync("T", { F = function() end })
				end).toThrow("직렬화")
			end
		)
	end)

	----------------------------------------------------------------------
	t.describe("구독과 전달", function()
		t.test("콜백은 { Data, Sent } 메시지를 받는다(Sent 는 발행 시각)", function()
			local env = newEnv()
			env.listen("B")
			env.now = 1234
			env.A:PublishAsync("T", { K = "c1", R = 3 })
			expect(#env.got.B).toBe(1)
			expect(env.got.B[1].Data).toEqual({ K = "c1", R = 3 })
			expect(env.got.B[1].Sent).toBe(1234)
		end)

		t.test("같은 토픽의 구독자만 받는다(서버 여러 대, 다른 토픽 제외)", function()
			local env = newEnv()
			env.listen("A", "T")
			env.listen("B", "T")
			env.listen("B", "Other")
			env.A:PublishAsync("T", "x")
			expect(#env.got.A).toBe(1)
			expect(#env.got.B).toBe(1)
			env.B:PublishAsync("Other", "y")
			expect(#env.got.A).toBe(1)
			expect(#env.got.B).toBe(2)
			expect(env.hub:deliveredCount("B")).toBe(2)
			expect(env.hub:deliveredCount("B", "Other")).toBe(1)
		end)

		t.test(
			"selfDelivery 설정에 따라 발행한 서버 자신이 받거나 받지 않는다(기본은 받음, 도중에 바꿀 수 있다)",
			function()
				local env = newEnv()
				expect(env.hub.selfDelivery).toBe(true)
				env.listen("A")
				env.listen("B")
				env.A:PublishAsync("T", 1)
				expect(#env.got.A).toBe(1)
				env.hub.selfDelivery = false
				env.A:PublishAsync("T", 2)
				expect(#env.got.A).toBe(1)
				expect(#env.got.B).toBe(2)
				local off = newEnv({ selfDelivery = false })
				off.listen("A")
				off.A:PublishAsync("T", 1)
				expect(#off.got.A).toBe(0)
			end
		)

		t.test("Disconnect 하면 더는 받지 않고, 지연 중이던 전달도 버려진다", function()
			local env = newEnv()
			local conn = env.listen("B")
			expect(conn.Connected).toBe(true)
			expect(env.hub:subscriptionCount("B", "T")).toBe(1)
			env.A:PublishAsync("T", 1)
			env.hub:setDelay(5)
			env.A:PublishAsync("T", 2)
			conn:Disconnect()
			expect(conn.Connected).toBe(false)
			expect(env.hub:subscriptionCount("B", "T")).toBe(0)
			env.advance(10)
			env.A:PublishAsync("T", 3)
			expect(env.datas("B")).toEqual({ 1 })
		end)

		t.test(
			"구독하기 전에 발행된 메시지는 받지 않는다(발행 시점의 구독자에게만 전달)",
			function()
				local env = newEnv()
				env.hub:setDelay(5)
				env.A:PublishAsync("T", "early")
				env.listen("B")
				env.advance(10)
				expect(#env.got.B).toBe(0)
			end
		)

		t.test(
			"데이터는 복사본이다: 수신자가 고치거나 발행 뒤 원본을 고쳐도 다른 쪽에 영향이 없다",
			function()
				local env = newEnv()
				local seen = {}
				env.A:SubscribeAsync("T", function(message)
					message.Data.N = 99
				end)
				env.B:SubscribeAsync("T", function(message)
					table.insert(seen, message.Data.N)
				end)
				local original = { N = 1 }
				env.A:PublishAsync("T", original)
				original.N = 5
				expect(seen).toEqual({ 1 })
				expect(env.hub.published[1].Data.N).toBe(1)
			end
		)

		t.test(
			"콜백 오류는 hub.errors 에 모이고 다른 구독자 전달을 막지 않는다 / 콜백은 별도 스레드라 멈춰도 발행이 돌아온다",
			function()
				local env = newEnv()
				env.A:SubscribeAsync("T", function()
					error("boom")
				end)
				env.A:SubscribeAsync("T", function()
					coroutine.yield() -- 영원히 멈춰도 발행한 쪽은 계속 간다
				end)
				env.listen("B")
				env.A:PublishAsync("T", 1)
				expect(#env.got.B).toBe(1)
				expect(#env.hub.errors).toBe(1)
				expect(env.hub.errors[1]).toContain("boom")
			end
		)

		t.test("같은 이름의 connect 는 같은 객체, 이름이 다르면 다른 객체", function()
			local env = newEnv()
			expect(env.hub:connect("A")).toBe(env.A)
			expect(env.hub:connect("B")).never.toBe(env.A)
		end)

		t.test("hub.published 는 서버·토픽·Data·시각을 기록한다", function()
			local env = newEnv()
			env.now = 77
			env.A:PublishAsync("T", { K = 1 })
			expect(env.hub.published).toEqual({ { server = "A", topic = "T", Data = { K = 1 }, time = 77 } })
		end)
	end)

	----------------------------------------------------------------------
	t.describe("주입", function()
		t.test(
			"dropNext(count) 는 다음 count 개의 발행을 모두에게서 유실시킨다(토픽을 주면 그 토픽만 센다)",
			function()
				local env = newEnv()
				env.listen("A")
				env.listen("B")
				env.listen("B", "Other")
				env.hub:dropNext(1, "T")
				env.A:PublishAsync("Other", "o") -- 다른 토픽은 세지 않는다
				env.A:PublishAsync("T", 1) -- 유실
				env.A:PublishAsync("T", 2)
				expect(env.datas("A")).toEqual({ 2 })
				expect(env.datas("B")).toEqual({ "o", 2 })
				expect(env.hub:droppedCount()).toBe(1)
				expect(#env.hub.published).toBe(3) -- 유실돼도 발행은 성공한 것으로 기록된다
			end
		)

		t.test("dropWhen 은 전달(수신자)별로 판단한다", function()
			local env = newEnv()
			env.listen("A")
			env.listen("B")
			env.hub:dropWhen(function(info)
				return info.to == "B" and info.Data == "x" and info.from == "A" and info.topic == "T"
			end)
			env.A:PublishAsync("T", "x")
			env.A:PublishAsync("T", "y")
			expect(env.datas("A")).toEqual({ "x", "y" })
			expect(env.datas("B")).toEqual({ "y" })
		end)

		t.test(
			"setDelay 는 숫자 또는 함수(수신자별), 시간이 흘러야 전달된다 / schedule 이 없으면 오류",
			function()
				local env = newEnv()
				env.listen("A")
				env.listen("B")
				env.hub:setDelay(function(info)
					return info.to == "B" and 5 or 0
				end)
				env.A:PublishAsync("T", "m")
				expect(#env.got.A).toBe(1)
				expect(#env.got.B).toBe(0)
				env.advance(4)
				expect(#env.got.B).toBe(0)
				env.advance(1)
				expect(#env.got.B).toBe(1)
				env.hub:setDelay(nil)
				env.A:PublishAsync("T", "n")
				expect(#env.got.B).toBe(2)

				local noSchedule = FakeMessagingService.newHub()
				expect(function()
					noSchedule:setDelay(1)
				end).toThrow("schedule")
			end
		)

		t.test("duplicateNext(count) 는 다음 count 개의 발행을 수신자마다 두 번 전달한다", function()
			local env = newEnv()
			env.listen("B")
			env.hub:duplicateNext(1)
			env.A:PublishAsync("T", 1)
			env.A:PublishAsync("T", 2)
			expect(env.datas("B")).toEqual({ 1, 1, 2 })
		end)

		t.test(
			"reorderNext(count) 는 count 개가 모이면 역순으로 전달하고, flush 는 모인 것을 지금 역순으로 내보낸다",
			function()
				local env = newEnv()
				env.listen("B")
				env.hub:reorderNext(3)
				env.A:PublishAsync("T", 1)
				env.A:PublishAsync("T", 2)
				expect(#env.got.B).toBe(0) -- 아직 모으는 중
				env.A:PublishAsync("T", 3)
				expect(env.datas("B")).toEqual({ 3, 2, 1 })
				env.A:PublishAsync("T", 4) -- 주입이 끝나면 정상 순서
				expect(env.datas("B")).toEqual({ 3, 2, 1, 4 })

				env.hub:reorderNext(5)
				env.A:PublishAsync("T", 5)
				env.A:PublishAsync("T", 6)
				env.hub:flush()
				expect(env.datas("B")).toEqual({ 3, 2, 1, 4, 6, 5 })
			end
		)

		t.test(
			"failNext: 발행·구독 오류(효과 없음), op 생략=아무 연산, server 지정, 개수만큼만",
			function()
				local env = newEnv()
				env.listen("B")
				env.hub:failNext("PublishAsync", 1, "발행 실패")
				expect(function()
					env.A:PublishAsync("T", 1)
				end).toThrow("발행 실패")
				expect(#env.hub.published).toBe(0)
				expect(#env.got.B).toBe(0)
				env.A:PublishAsync("T", 2) -- 개수가 끝났다
				expect(#env.got.B).toBe(1)

				env.hub:failNext("SubscribeAsync", 1, "구독 실패")
				expect(function()
					env.A:SubscribeAsync("T", function() end)
				end).toThrow("구독 실패")
				expect(env.hub:subscriptionCount("A")).toBe(0)

				env.hub:failNext("PublishAsync", 1, "B 만", "B") -- 서버 지정: A 는 영향 없음
				expect(pcall(function()
					env.A:PublishAsync("T", 3)
				end)).toBe(true)
				expect(function()
					env.B:PublishAsync("T", 4)
				end).toThrow("B 만")

				env.hub:failNext(nil, 2, "아무거나") -- op 생략
				expect(pcall(function()
					env.A:PublishAsync("T", 5)
				end)).toBe(false)
				expect(pcall(function()
					env.A:SubscribeAsync("T", function() end)
				end)).toBe(false)
				expect(pcall(function()
					env.A:PublishAsync("T", 6)
				end)).toBe(true)
			end
		)

		t.test(
			"clearInjections 는 모든 주입을 해제하고 모아 둔 reorder 메시지를 내보낸다",
			function()
				local env = newEnv()
				env.listen("B")
				env.hub:dropNext(5)
				env.hub:dropWhen(function()
					return true
				end)
				env.hub:setDelay(9)
				env.hub:duplicateNext(5)
				env.hub:failNext("PublishAsync", 5, "x")
				env.hub:clearInjections()
				env.A:PublishAsync("T", 1)
				expect(env.datas("B")).toEqual({ 1 })

				env.hub:reorderNext(3)
				env.A:PublishAsync("T", 2)
				env.A:PublishAsync("T", 3)
				env.hub:clearInjections()
				expect(env.datas("B")).toEqual({ 1, 3, 2 })
			end
		)
	end)
end
