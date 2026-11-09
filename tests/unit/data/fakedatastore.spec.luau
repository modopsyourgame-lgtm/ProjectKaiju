--!nonstrict
-- 가짜 DataStore(tests/support/FakeDataStore)와 ServiceWorld 2a단계 확장의 시험. 계약: docs/stages/stage-2a.md §9.1.
-- 다른 스펙(datasession_scenarios, dataservice_sim …)이 이 가짜를 "진짜 DataStore 와 같은 의미"라고 믿고 쓰므로,
-- 가짜의 의미(캐시·UpdateAsync 규칙·검증·주입·기록)가 틀리면 여기서 먼저 잡혀야 한다.
local FakeDataStore = require("../../support/FakeDataStore")
local ServiceWorld = require("../../support/ServiceWorld")

return function(t)
	local expect = t.expect

	local START = 1000000 -- 가짜 epoch 초(임의)

	-- 가짜 시계와 백엔드. clock.t 를 직접 고쳐서 시간을 흘린다.
	local function newEnv(backendOpts)
		local env = { clock = { t = START } }
		local options = backendOpts or {}
		options.now = function()
			return env.clock.t
		end
		env.backend = FakeDataStore.newBackend(options)
		env.A = env.backend:connect("A", "PlayerData")
		env.B = env.backend:connect("B", "PlayerData")
		return env
	end

	local function try(fn, ...)
		return pcall(fn, ...)
	end

	local function lastCall(env)
		return env.backend.calls[#env.backend.calls]
	end

	----------------------------------------------------------------------
	t.describe("읽기·쓰기·복사", function()
		t.test("A 가 쓴 값은 B 가 그대로 읽는다(서버끼리 같은 저장소를 공유)", function()
			local env = newEnv()
			env.A:SetAsync("k", { Points = 5, List = { 1, 2 } })
			local value, info = env.B:GetAsync("k")
			expect(value).toEqual({ Points = 5, List = { 1, 2 } })
			expect(info:GetUserIds()).toEqual({})
		end)

		t.test("저장소 이름이 다르면 서로 보이지 않는다", function()
			local env = newEnv()
			local other = env.backend:connect("A", "Other")
			env.A:SetAsync("k", 1)
			expect(other:GetAsync("k")).toBeNil()
			expect(env.backend:keys("PlayerData")).toEqual({ "k" })
			expect(env.backend:keys("Other")).toEqual({})
		end)

		t.test("같은 (서버, 이름)의 connect 는 같은 연결을 돌려준다", function()
			local env = newEnv()
			expect(env.backend:connect("A", "PlayerData")).toBe(env.A)
			expect(env.backend:connect("B", "PlayerData")).never.toBe(env.A)
		end)

		t.test("없는 키는 (nil, nil)", function()
			local env = newEnv()
			local value, info = env.A:GetAsync("nothing")
			expect(value).toBeNil()
			expect(info).toBeNil()
		end)

		t.test("값은 깊은 복사: 넣은 뒤·읽은 뒤 고쳐도 저장소는 그대로", function()
			local env = newEnv()
			local original = { Inner = { N = 1 } }
			env.A:SetAsync("k", original)
			original.Inner.N = 99
			expect(env.backend:raw("PlayerData", "k")).toEqual({ Inner = { N = 1 } })
			local read = env.B:GetAsync("k", { UseCache = false })
			read.Inner.N = 50
			expect(env.backend:raw("PlayerData", "k")).toEqual({ Inner = { N = 1 } })
			local again = env.B:GetAsync("k")
			expect(again.Inner.N).toBe(1)
			again.Inner.N = 77 -- 캐시에서 읽은 값을 고쳐도 다음 읽기에는 영향이 없다
			expect(env.B:GetAsync("k").Inner.N).toBe(1)
		end)

		t.test("keyInfo: Version 은 쓸 때마다 바뀌고 CreatedTime 은 유지, UserIds 는 복사본", function()
			local env = newEnv()
			env.A:SetAsync("k", 1, { 7 }, { Metadata = { Tag = "x" } })
			local _, first = env.A:GetAsync("k", { UseCache = false })
			env.clock.t += 10
			env.A:SetAsync("k", 2, { 7 })
			local _, second = env.A:GetAsync("k", { UseCache = false })
			expect(second.Version).never.toBe(first.Version)
			expect(second.CreatedTime).toBe(first.CreatedTime)
			expect(second.UpdatedTime).toBeGreaterThan(first.UpdatedTime)
			expect(first:GetMetadata()).toEqual({ Tag = "x" })
			local ids = first:GetUserIds()
			ids[1] = 999
			expect(first:GetUserIds()).toEqual({ 7 })
		end)

		t.test("SetAsync 에 userIds 를 안 주면 기존 UserIds 와 메타데이터가 지워진다", function()
			local env = newEnv()
			env.A:SetAsync("k", 1, { 7, 8 }, { Metadata = { Tag = "x" } })
			expect(env.backend:keyInfo("PlayerData", "k"):GetUserIds()).toEqual({ 7, 8 })
			env.A:SetAsync("k", 2)
			expect(env.backend:keyInfo("PlayerData", "k"):GetUserIds()).toEqual({})
			expect(env.backend:keyInfo("PlayerData", "k"):GetMetadata()).toEqual({})
		end)
	end)

	----------------------------------------------------------------------
	t.describe("GetAsync 로컬 4초 캐시", function()
		t.test("다른 서버가 바꿔도 4초 안엔 옛 값, 4초 뒤 새 값(UseCache false 는 우회)", function()
			local env = newEnv()
			env.A:SetAsync("k", "v1")
			expect(env.B:GetAsync("k")).toBe("v1") -- B 의 캐시가 채워진다
			env.A:SetAsync("k", "v2")
			env.clock.t += 3.9
			expect(env.B:GetAsync("k")).toBe("v1")
			expect(env.B:GetAsync("k", { UseCache = false })).toBe("v2")
			env.clock.t += 0.1 -- UseCache == false 읽기가 캐시를 다시 채웠으므로 그 시각부터 4초
			expect(env.B:GetAsync("k")).toBe("v2")
		end)

		t.test("정확히 4초가 되면 만료된다", function()
			local env = newEnv()
			env.A:SetAsync("k", "v1")
			env.B:GetAsync("k")
			env.A:SetAsync("k", "v2")
			env.clock.t += 4
			expect(env.B:GetAsync("k")).toBe("v2")
		end)

		t.test("같은 연결의 쓰기는 캐시를 즉시 갱신하고 타이머를 다시 시작한다", function()
			local env = newEnv()
			env.A:SetAsync("k", "v1")
			env.A:GetAsync("k")
			env.clock.t += 3
			env.A:SetAsync("k", "mine") -- 캐시 즉시 갱신, 타이머 재시작(이 시각부터 4초)
			expect(env.A:GetAsync("k")).toBe("mine")
			env.clock.t += 1
			env.B:SetAsync("k", "theirs")
			env.clock.t += 2.9 -- 내 쓰기로부터 3.9초
			expect(env.A:GetAsync("k")).toBe("mine")
			env.clock.t += 0.1
			expect(env.A:GetAsync("k")).toBe("theirs")
		end)

		t.test("UpdateAsync 는 캐시를 쓰지 않고 항상 최신을 읽는다(GetAsync 가 낡아도)", function()
			local env = newEnv()
			env.A:SetAsync("k", "v1")
			env.B:GetAsync("k")
			env.A:SetAsync("k", "v2")
			local seen
			env.B:UpdateAsync("k", function(current)
				seen = current
				return nil
			end)
			expect(seen).toBe("v2")
			expect(env.B:GetAsync("k")).toBe("v1") -- 취소된 UpdateAsync 는 캐시를 건드리지 않는다
		end)
	end)

	----------------------------------------------------------------------
	t.describe("UpdateAsync", function()
		t.test("새 키의 transform 은 (nil, nil)을 받고 새 값과 keyInfo 를 돌려준다", function()
			local env = newEnv()
			local gotCurrent, gotInfo = "unset", "unset"
			local value, info = env.A:UpdateAsync("k", function(current, keyInfo)
				gotCurrent, gotInfo = current, keyInfo
				return { N = 1 }, { 5 }, { M = true }
			end)
			expect(gotCurrent).toBeNil()
			expect(gotInfo).toBeNil()
			expect(value).toEqual({ N = 1 })
			expect(info:GetUserIds()).toEqual({ 5 })
			expect(info:GetMetadata()).toEqual({ M = true })
			expect(env.backend:raw("PlayerData", "k")).toEqual({ N = 1 })
		end)

		t.test("transform 이 userIds·metadata 를 안 돌려주면 기존 것이 지워진다", function()
			local env = newEnv()
			env.A:SetAsync("k", 1, { 7 }, { Metadata = { Tag = "x" } })
			env.A:UpdateAsync("k", function(current)
				return current + 1
			end)
			expect(env.backend:keyInfo("PlayerData", "k"):GetUserIds()).toEqual({})
			expect(env.backend:keyInfo("PlayerData", "k"):GetMetadata()).toEqual({})
			env.A:SetAsync("k", 1, { 7 }, { Metadata = { Tag = "x" } })
			env.A:UpdateAsync("k", function(current, keyInfo)
				return current + 1, keyInfo:GetUserIds(), keyInfo:GetMetadata()
			end)
			expect(env.backend:keyInfo("PlayerData", "k"):GetUserIds()).toEqual({ 7 })
			expect(env.backend:keyInfo("PlayerData", "k"):GetMetadata()).toEqual({ Tag = "x" })
		end)

		for _, mode in { "nil", "current" } do
			t.test("nil 반환 = 쓰기 취소, 기록 없음 (cancelReturns = " .. mode .. ")", function()
				local env = newEnv({ cancelReturns = mode })
				env.A:SetAsync("k", { N = 1 }, { 7 })
				local before = #env.backend:writes("PlayerData", "k")
				local value, info = env.A:UpdateAsync("k", function(current)
					current.N = 999 -- 받은 값을 고쳐도 저장소에는 영향이 없다
					return nil
				end)
				expect(env.backend:raw("PlayerData", "k")).toEqual({ N = 1 })
				expect(#env.backend:writes("PlayerData", "k")).toBe(before)
				if mode == "nil" then
					expect(value).toBeNil()
					expect(info).toBeNil()
				else
					expect(value).toEqual({ N = 1 })
					expect(info:GetUserIds()).toEqual({ 7 })
				end
				expect(lastCall(env).ok).toBe(true)
			end)
		end

		t.test("transform 안에서 yield 하면 오류이고 아무것도 쓰이지 않는다", function()
			local env = newEnv()
			env.A:SetAsync("k", 1)
			local ok, err = try(env.A.UpdateAsync, env.A, "k", function()
				coroutine.yield()
				return 2
			end)
			expect(ok).toBe(false)
			expect(tostring(err)).toContain("yield")
			expect(env.backend:raw("PlayerData", "k")).toBe(1)
			expect(lastCall(env).ok).toBe(false)
		end)

		t.test("transform 이 오류를 던지면 그대로 올라오고 아무것도 쓰이지 않는다", function()
			local env = newEnv()
			env.A:SetAsync("k", 1)
			local ok, err = try(env.A.UpdateAsync, env.A, "k", function()
				error("규칙 위반", 0)
			end)
			expect(ok).toBe(false)
			expect(tostring(err)).toContain("규칙 위반")
			expect(env.backend:raw("PlayerData", "k")).toBe(1)
		end)

		t.test("읽은 뒤 쓰기 전에 다른 서버가 바꾸면 transform 을 다시 부른다(경쟁)", function()
			local env = newEnv()
			env.A:SetAsync("k", 10)
			local injected = false
			env.backend:onRead(function(call)
				if not injected then
					injected = true
					env.B:SetAsync("k", 100) -- A 가 읽은 직후·쓰기 직전에 B 가 끼어든다
				end
				expect(call.op).toBe("UpdateAsync")
			end)
			local seen = {}
			local value = env.A:UpdateAsync("k", function(current)
				table.insert(seen, current)
				return current + 1
			end)
			expect(seen).toEqual({ 10, 100 })
			expect(value).toBe(101)
			expect(env.backend:raw("PlayerData", "k")).toBe(101)
			expect(env.backend.calls[2].transformCalls).toBe(2)
			expect(#env.backend:writes("PlayerData", "k")).toBe(3) -- A 초기 + B 끼어들기 + A 최종
		end)

		t.test("끝없이 경쟁이 이어지면 오류로 끝난다(시험 실수 방지)", function()
			local env = newEnv()
			env.backend:onRead(function()
				env.B:SetAsync("k", math.random())
			end)
			local ok, err = try(env.A.UpdateAsync, env.A, "k", function()
				return 1
			end)
			expect(ok).toBe(false)
			expect(tostring(err)).toContain("503")
		end)
	end)

	----------------------------------------------------------------------
	t.describe("RemoveAsync", function()
		t.test("지운 값과 keyInfo 를 돌려주고, 이후 읽으면 nil, 쓰기 기록에 남는다", function()
			local env = newEnv()
			env.A:SetAsync("k", { N = 1 }, { 7 })
			local value, info = env.A:RemoveAsync("k")
			expect(value).toEqual({ N = 1 })
			expect(info:GetUserIds()).toEqual({ 7 })
			expect(env.A:GetAsync("k")).toBeNil() -- 같은 연결의 캐시도 비워진다
			expect(env.backend:raw("PlayerData", "k")).toBeNil()
			local writes = env.backend:writes("PlayerData", "k")
			expect(writes[#writes].op).toBe("RemoveAsync")
		end)

		t.test("없는 키를 지우면 (nil, nil)이고 쓰기로 세지 않는다", function()
			local env = newEnv()
			local value, info = env.A:RemoveAsync("k")
			expect(value).toBeNil()
			expect(info).toBeNil()
			expect(#env.backend:writes("PlayerData", "k")).toBe(0)
		end)
	end)

	----------------------------------------------------------------------
	t.describe("입력 검증(실제 Roblox 의 거부 규칙)", function()
		local cyclic = {}
		cyclic.Self = cyclic
		local longKey = string.rep("k", 51)
		local MIXED = {}
		MIXED[1] = "a"
		MIXED.B = 1
		local cases = {
			{ "빈 키", "", 1, "101" },
			{ "51자 키", longKey, 1, "102" },
			{ "문자열 아닌 키", 5, 1, "101" },
			{ "함수", "k", { F = function() end }, "104" },
			{ "NaN", "k", { N = 0 / 0 }, "104" },
			{ "무한대", "k", { N = math.huge }, "104" },
			{ "음의 무한대", "k", { N = -math.huge }, "104" },
			{ "배열 구멍", "k", { [1] = "a", [3] = "c" }, "104" },
			{ "정수 키 맵", "k", { [5] = "x" }, "104" },
			{ "0 키", "k", { [0] = "x" }, "104" },
			{ "배열과 문자열 키 혼합", "k", MIXED, "104" },
			{ "불리언 키", "k", { [true] = 1 }, "104" },
			{ "순환", "k", cyclic, "104" },
			{ "잘못된 UTF-8", "k", { S = "\xff\xfe" }, "104" },
			{ "표가 아닌 userIds", "k", 1, "106" },
		}
		for _, case in cases do
			t.test("SetAsync 거부: " .. case[1], function()
				local env = newEnv()
				local userIds = nil
				if case[1] == "표가 아닌 userIds" then
					userIds = "nope"
				end
				local ok, err = try(env.A.SetAsync, env.A, case[2], case[3], userIds)
				expect(ok).toBe(false)
				expect(tostring(err)).toContain(case[4] .. ":")
				expect(#env.backend.calls).toBe(1)
				expect(lastCall(env).ok).toBe(false)
				expect(env.backend:keys("PlayerData")).toEqual({})
			end)
		end

		t.test("UpdateAsync 도 같은 검증을 한다(나쁜 값을 돌려주면 쓰이지 않는다)", function()
			local env = newEnv()
			env.A:SetAsync("k", 1)
			local ok, err = try(env.A.UpdateAsync, env.A, "k", function()
				return { N = 0 / 0 }
			end)
			expect(ok).toBe(false)
			expect(tostring(err)).toContain("104:")
			expect(env.backend:raw("PlayerData", "k")).toBe(1)
		end)

		t.test("정상 값: 빈 표·중첩·배열·문자열 키 맵·불리언·한글", function()
			local env = newEnv()
			local value = { E = {}, A = { 1, 2, { X = true } }, S = "한글", F = 1.5 }
			env.A:SetAsync("k", value, { 1 })
			expect(env.B:GetAsync("k")).toEqual(value)
			env.A:SetAsync(string.rep("k", 50), 1) -- 50자는 허용
		end)

		t.test("직렬화 크기 4MB: 한도와 같으면 허용, 1바이트라도 넘으면 105", function()
			local env = newEnv()
			env.A:SetAsync("fits", string.rep("a", 4194302)) -- 따옴표 2개 포함 정확히 4194304
			local ok, err = try(env.A.SetAsync, env.A, "big", string.rep("a", 4194303))
			expect(ok).toBe(false)
			expect(tostring(err)).toContain("105:")
			expect(env.backend:raw("PlayerData", "big")).toBeNil()
		end)
	end)

	----------------------------------------------------------------------
	t.describe("주입: 오류·스로틀·응답 유실·API 차단", function()
		t.test("failNext: 지정한 횟수만, 지정한 연산·서버에만, 효과 없이 실패한다", function()
			local env = newEnv()
			env.backend:failNext("SetAsync", 2, "502: 가짜 장애", "A")
			local ok1, err1 = try(env.A.SetAsync, env.A, "k", 1)
			expect(ok1).toBe(false)
			expect(err1).toBe("502: 가짜 장애")
			expect(try(env.A.GetAsync, env.A, "k")).toBe(true) -- 다른 연산은 영향 없음
			expect(try(env.B.SetAsync, env.B, "k", 2)).toBe(true) -- 다른 서버는 영향 없음
			expect(try(env.A.SetAsync, env.A, "k", 3)).toBe(false) -- 두 번째
			expect(try(env.A.SetAsync, env.A, "k", 4)).toBe(true) -- 세 번째부터 정상
			expect(env.backend:raw("PlayerData", "k")).toBe(4)
			expect(#env.backend:writes("PlayerData", "k")).toBe(2) -- 실패한 두 번은 쓰이지 않았다
		end)

		t.test("failNext 는 연산을 생략하면(count 가 첫 인자) 아무 연산이나 실패", function()
			local env = newEnv()
			env.backend:failNext(1, "501: x")
			expect(try(env.A.GetAsync, env.A, "k")).toBe(false)
			expect(try(env.A.GetAsync, env.A, "k")).toBe(true)
		end)

		t.test("throttleNext: 304 와 Throttled·queue 문구", function()
			local env = newEnv()
			env.backend:throttleNext("UpdateAsync", 1)
			local ok, err = try(env.A.UpdateAsync, env.A, "k", function()
				return 1
			end)
			expect(ok).toBe(false)
			expect(tostring(err)).toContain("304")
			expect(tostring(err)).toContain("Throttled")
			expect(tostring(err)).toContain("queue")
			expect(env.backend:raw("PlayerData", "k")).toBeNil()
			expect(try(env.A.UpdateAsync, env.A, "k", function()
				return 1
			end)).toBe(true)
		end)

		t.test("failAfterWriteNext: 쓰기는 됐는데 호출자는 오류(응답 유실)", function()
			local env = newEnv()
			env.backend:failAfterWriteNext("UpdateAsync", 1, "503: 응답 유실")
			local ok, err = try(env.A.UpdateAsync, env.A, "k", function()
				return "saved"
			end)
			expect(ok).toBe(false)
			expect(err).toBe("503: 응답 유실")
			expect(env.backend:raw("PlayerData", "k")).toBe("saved")
			expect(#env.backend:writes("PlayerData", "k")).toBe(1)
			expect(lastCall(env).ok).toBe(false)
		end)

		t.test("failWhen: 조건에 맞는 호출만 실패, nil 을 넘기면 모두 해제", function()
			local env = newEnv()
			env.backend:failWhen(function(call)
				if call.key == "bad" then
					return "502: 이 키만 장애"
				end
				return nil
			end)
			expect(try(env.A.SetAsync, env.A, "bad", 1)).toBe(false)
			expect(try(env.A.SetAsync, env.A, "good", 1)).toBe(true)
			env.backend:failWhen(nil)
			expect(try(env.A.SetAsync, env.A, "bad", 1)).toBe(true)
		end)

		t.test("blockApi: Studio API 차단(403)은 서버를 지정할 수 있고 해제된다", function()
			local env = newEnv()
			env.backend:blockApi("A")
			local ok, err = try(env.A.GetAsync, env.A, "k")
			expect(ok).toBe(false)
			expect(tostring(err)).toContain("403")
			expect(tostring(err)).toContain("StudioAccessToApisNotAllowed")
			expect(try(env.B.GetAsync, env.B, "k")).toBe(true)
			env.backend:blockApi("A", false)
			expect(try(env.A.GetAsync, env.A, "k")).toBe(true)
			env.backend:blockApi()
			expect(try(env.B.GetAsync, env.B, "k")).toBe(false)
			env.backend:clearInjections()
			expect(try(env.B.GetAsync, env.B, "k")).toBe(true)
		end)

		t.test("같은 키 쓰기 간격(keyThrottleSeconds): 빠르면 306, 읽기·취소는 무관", function()
			local env = newEnv({ keyThrottleSeconds = 6 })
			env.A:SetAsync("k", 1)
			env.clock.t += 5.9
			local ok, err = try(env.B.SetAsync, env.B, "k", 2)
			expect(ok).toBe(false)
			expect(tostring(err)).toContain("306")
			expect(tostring(err)).toContain("Throttled")
			expect(try(env.B.GetAsync, env.B, "k", { UseCache = false })).toBe(true)
			expect(try(env.B.UpdateAsync, env.B, "k", function()
				return nil
			end)).toBe(true) -- 취소(쓰지 않음)는 쓰기가 아니다
			expect(try(env.A.SetAsync, env.A, "other", 1)).toBe(true) -- 다른 키는 별개
			expect(env.backend:raw("PlayerData", "k")).toBe(1)
			env.clock.t += 0.1
			expect(try(env.B.SetAsync, env.B, "k", 2)).toBe(true)
			expect(#env.backend:writes("PlayerData", "k")).toBe(2) -- 막힌 쓰기는 기록되지 않는다
		end)
	end)

	----------------------------------------------------------------------
	t.describe("지연(setLatency)", function()
		t.test("sleep 없이 setLatency 를 부르면 시험 실수이므로 오류", function()
			local env = newEnv()
			expect(function()
				env.backend:setLatency(1)
			end).toThrow("opts.sleep")
		end)

		t.test("지연은 효과 전에 한 번 적용되고 기록에 시작·끝 시각이 남는다", function()
			local env
			env = newEnv({
				sleep = function(seconds)
					env.clock.t += seconds
				end,
			})
			env.backend:setLatency(2)
			env.A:SetAsync("k", 1)
			local call = lastCall(env)
			expect(call.finishedAt - call.time).toBe(2)
			expect(env.backend:writes("PlayerData", "k")[1].time).toBe(START + 2)
			env.backend:setLatency(function(info)
				return info.op == "GetAsync" and 5 or 0
			end)
			env.A:SetAsync("k", 2)
			expect(lastCall(env).finishedAt - lastCall(env).time).toBe(0)
			env.A:GetAsync("k", { UseCache = false })
			expect(lastCall(env).finishedAt - lastCall(env).time).toBe(5)
		end)

		t.test("지연 중 다른 서버가 쓰면 늦게 도착한 UpdateAsync 는 그 값을 본다", function()
			local clock = ServiceWorld.newClock({ epoch = START })
			local backend = FakeDataStore.newBackend({ now = clock.now, sleep = clock.wait })
			local A, B = backend:connect("A", "S"), backend:connect("B", "S")
			A:SetAsync("k", 1)
			backend:setLatency(function(call)
				return call.server == "A" and 3 or 0
			end)
			local seen, result = nil, nil
			local thread = clock.spawn(function()
				result = A:UpdateAsync("k", function(current)
					seen = current
					return current + 1
				end)
			end)
			expect(coroutine.status(thread)).toBe("suspended") -- A 는 지연 중
			expect(seen).toBeNil()
			B:SetAsync("k", 50)
			clock.shift(3)
			clock.wake()
			expect(coroutine.status(thread)).toBe("dead")
			expect(seen).toBe(50)
			expect(result).toBe(51)
			local call = backend.calls[#backend.calls]
			expect(call.ok).toBe(true)
		end)
	end)

	----------------------------------------------------------------------
	t.describe("poke · 기록 · 검사", function()
		t.test("poke: 검증 없이 손상 값 주입, 기록 없음, 다른 서버 캐시 그대로", function()
			local env = newEnv()
			env.A:SetAsync("k", "ok")
			env.B:GetAsync("k")
			local callsBefore = #env.backend.calls
			env.backend:poke("PlayerData", "k", { N = 0 / 0, F = print, Hole = { [1] = 1, [3] = 3 } }, { 9 })
			expect(#env.backend.calls).toBe(callsBefore)
			expect(#env.backend:writes("PlayerData", "k")).toBe(1)
			expect(env.B:GetAsync("k")).toBe("ok") -- 캐시
			local value, info = env.B:GetAsync("k", { UseCache = false })
			expect(value.N ~= value.N).toBe(true)
			expect(value.F).toBe(print)
			expect(info:GetUserIds()).toEqual({ 9 })
		end)

		t.test("calls: 서버·저장소·연산·키·성공·오류·시각 기록, countCalls", function()
			local env = newEnv()
			env.A:SetAsync("k", 1)
			env.backend:failNext("GetAsync", 1, "501: x")
			try(env.B.GetAsync, env.B, "k")
			env.clock.t += 7
			env.B:GetAsync("k")
			local first, second, third = env.backend.calls[1], env.backend.calls[2], env.backend.calls[3]
			expect(first.server).toBe("A")
			expect(first.store).toBe("PlayerData")
			expect(first.op).toBe("SetAsync")
			expect(first.key).toBe("k")
			expect(first.ok).toBe(true)
			expect(first.time).toBe(START)
			expect(second.ok).toBe(false)
			expect(second.error).toBe("501: x")
			expect(third.time).toBe(START + 7)
			expect(env.backend:countCalls("GetAsync")).toBe(2)
			expect(env.backend:countCalls("GetAsync", "A")).toBe(0)
			expect(env.backend:countCalls()).toBe(3)
			env.backend:clearHistory()
			expect(env.backend:countCalls()).toBe(0)
			expect(env.backend:writes("PlayerData", "k")).toEqual({})
			expect(env.backend:raw("PlayerData", "k")).toBe(1) -- 값은 그대로
		end)

		t.test("writes: 서버·연산·시각·값 복사본·UserIds 를 남긴다", function()
			local env = newEnv()
			env.A:SetAsync("k", { N = 1 }, { 7 })
			env.clock.t += 1
			env.B:UpdateAsync("k", function(current)
				current.N = 2
				return current, { 8 }
			end)
			local writes = env.backend:writes("PlayerData", "k")
			expect(#writes).toBe(2)
			expect(writes[1].server).toBe("A")
			expect(writes[1].op).toBe("SetAsync")
			expect(writes[1].value).toEqual({ N = 1 })
			expect(writes[1].userIds).toEqual({ 7 })
			expect(writes[2].server).toBe("B")
			expect(writes[2].op).toBe("UpdateAsync")
			expect(writes[2].time).toBe(START + 1)
			expect(writes[2].value).toEqual({ N = 2 })
			expect(writes[2].userIds).toEqual({ 8 })
		end)
	end)

	----------------------------------------------------------------------
	-- ServiceWorld 2a단계 확장
	----------------------------------------------------------------------
	t.describe("ServiceWorld 확장", function()
		t.test("기본 세계는 1단계 동작 그대로(wait 는 멈춤, advance 는 시간만)", function()
			local world = ServiceWorld.new()
			local resumed = false
			local thread = world.task.spawn(function()
				world.task.wait(1)
				resumed = true
			end)
			world.advance(100)
			expect(coroutine.status(thread)).toBe("suspended")
			expect(resumed).toBe(false)
			expect(world.yieldAttempts).toBe(1)
			expect(world.clock).toBe(1100)
			expect(world.serverTime).toBe(5100)
			expect(world.Faction).toBeType("table")
			expect(world.Services.RelationService).toBe(world.Relation)
			expect(world.ctx.Services.FactionService).toBe(world.Faction)
			expect(world.init()).toBeNil()
		end)

		t.test("opts.services: 목록에 없는 서비스 파일은 즉시 오류", function()
			expect(function()
				ServiceWorld.new({ services = { "NoSuchService" } })
			end).toThrow("NoSuchService")
		end)

		t.test("scheduler: advance 가 걸음 단위로 wait/delay 를 깨우고 Heartbeat 를 발화", function()
			local world = ServiceWorld.new({ scheduler = true })
			local log = {}
			world.task.spawn(function()
				local waited = world.task.wait(1)
				table.insert(log, { "wait", world.epoch, waited })
			end)
			world.task.delay(0.5, function(label)
				table.insert(log, { label, world.epoch })
			end, "delay")
			local beats = 0
			world.RunService.Heartbeat:Connect(function()
				beats += 1
			end)
			local start = world.epoch
			world.advance(0.25)
			expect(#log).toBe(0)
			world.advance(0.25) -- 0.5 초: delay 도래
			expect(log[1]).toEqual({ "delay", start + 0.5 })
			expect(world.waiting()).toBe(1)
			world.advance(0.5)
			expect(log[2]).toEqual({ "wait", start + 1, 1 })
			expect(world.waiting()).toBe(0)
			expect(beats).toBe(4) -- 0.25 초 걸음 × 4
			expect(world.clock).toBe(1001)
			expect(world.serverTime).toBe(5001)
			expect(world.epoch).toBe(start + 1)
		end)

		t.test("scheduler: 같은 시각 대기는 등록 순서대로, 새 대기는 다음 걸음에", function()
			local world = ServiceWorld.new({ scheduler = true })
			local order = {}
			for index = 1, 3 do
				world.task.spawn(function()
					world.task.wait(0.25)
					table.insert(order, index)
					world.task.wait(0) -- 같은 걸음에서 다시 깨우지 않는다
					table.insert(order, index * 10)
				end)
			end
			world.advance(0.25)
			expect(order).toEqual({ 1, 2, 3 })
			world.advance(0.25)
			expect(order).toEqual({ 1, 2, 3, 10, 20, 30 })
		end)

		t.test("scheduler: 대기 스레드 오류는 taskErrors 로, task.cancel 은 대기 삭제", function()
			local world = ServiceWorld.new({ scheduler = true })
			world.task.spawn(function()
				world.task.wait(1)
				error("나중에 터진다")
			end)
			local cancelled = world.task.spawn(function()
				world.task.wait(1)
				error("취소돼서 실행되면 안 된다")
			end)
			world.task.cancel(cancelled)
			expect(world.waiting()).toBe(1)
			world.advance(1)
			expect(#world.taskErrors).toBe(1)
			expect(world.taskErrors[1]).toContain("나중에 터진다")
		end)

		t.test("scheduler: 스레드 밖(메인)에서 task.wait 를 부르면 오류", function()
			local world = ServiceWorld.new({ scheduler = true })
			expect(function()
				world.task.wait(1)
			end).toThrow("기다릴 수 없는")
		end)

		t.test("DataStoreService·HttpService·JobId·IsStudio·Kick·GetPlayerByUserId", function()
			local backend = FakeDataStore.newBackend({
				now = function()
					return 0
				end,
			})
			local world = ServiceWorld.new({ dataBackend = backend, serverName = "S1", isStudio = true })
			local store = world.game:GetService("DataStoreService"):GetDataStore("PlayerData")
			store:SetAsync("k", 1)
			expect(backend.calls[1].server).toBe("S1")
			expect(backend.calls[1].store).toBe("PlayerData")
			expect(world.game.JobId).toBe("JOB-S1")
			expect(world.RunService:IsStudio()).toBe(true)
			expect(ServiceWorld.new({ jobId = "" }).game.JobId).toBe("")
			local http = world.game:GetService("HttpService")
			expect(http:GenerateGUID(false)).toBe("GUID-S1-1")
			expect(http:GenerateGUID(false)).toBe("GUID-S1-2")
			expect(http:GenerateGUID()).toBe("{GUID-S1-3}")
			local player = world.addPlayer("민수", 4242)
			expect(world.Players:GetPlayerByUserId(4242)).toBe(player)
			expect(world.Players:GetPlayerByUserId(1)).toBeNil()
			player:Kick("안내")
			expect(world.kicks).toEqual({ { player = player, message = "안내" } })
			expect(ServiceWorld.new().RunService:IsStudio()).toBe(false)
			expect(function()
				world.game:GetService("DataStoreService"):GetDataStore("")
			end).toThrow("이름")
		end)

		t.test("서버 두 대가 저장소·시간을 공유하고 stepAll 로 같은 걸음씩 흐른다", function()
			local clock = ServiceWorld.newClock({ epoch = START })
			local backend = FakeDataStore.newBackend({ now = clock.now, sleep = clock.wait })
			local a =
				ServiceWorld.new({ dataBackend = backend, serverName = "A", scheduler = true, sharedClock = clock })
			local b =
				ServiceWorld.new({ dataBackend = backend, serverName = "B", scheduler = true, sharedClock = clock })
			expect(a.epoch).toBe(START)
			local beatsA, beatsB = 0, 0
			a.RunService.Heartbeat:Connect(function()
				beatsA += 1
			end)
			b.RunService.Heartbeat:Connect(function()
				beatsB += 1
			end)
			backend:setLatency(1)
			local storeA = a.game:GetService("DataStoreService"):GetDataStore("S")
			local storeB = b.game:GetService("DataStoreService"):GetDataStore("S")
			local done = {}
			a.task.spawn(function()
				storeA:SetAsync("k", "from A")
				table.insert(done, "A")
			end)
			b.task.spawn(function()
				done.B = storeB:GetAsync("k", { UseCache = false }) -- 1 초 뒤에 A 의 쓰기를 본다(둘 다 지연 1초, 등록 순서대로 처리)
			end)
			ServiceWorld.stepAll({ a, b }, 2, 0.5)
			expect(a.epoch).toBe(START + 2) -- 공유 시간선은 한 번만 흐른다
			expect(b.epoch).toBe(START + 2)
			expect(beatsA).toBe(4)
			expect(beatsB).toBe(4)
			expect(done[1]).toBe("A")
			expect(done.B).toBe("from A")
			expect(backend:writes("S", "k")[1].time).toBe(START + 1)
			expect(#a.taskErrors + #b.taskErrors).toBe(0)
		end)

		t.test("shutdown: BindToClose 를 동시에 돌리고 예산 안에 끝났는지 알려 준다", function()
			local world = ServiceWorld.new({ scheduler = true })
			local finished = {}
			world.game:BindToClose(function()
				world.task.wait(3)
				table.insert(finished, "fast")
			end)
			world.game:BindToClose(function()
				world.task.wait(40)
				table.insert(finished, "slow")
			end)
			local result = world.shutdown(10)
			expect(finished).toEqual({ "fast" }) -- 두 함수가 동시에 시작돼서 3초에 빠른 쪽이 끝났다
			expect(result.finished).toBe(false)
			expect(result.pending).toBe(1)
			expect(result.elapsed).toBe(10)

			local quick = ServiceWorld.new({ scheduler = true })
			quick.game:BindToClose(function()
				quick.task.wait(2)
			end)
			local done = quick.shutdown()
			expect(done.finished).toBe(true)
			expect(done.elapsed).toBe(2)
		end)

		t.test("firedTo: 그 플레이어 본인에게 간 이벤트만", function()
			local world = ServiceWorld.new()
			world.init()
			local p1, p2 = world.addPlayer("하나"), world.addPlayer("둘")
			world.fired = {
				{ remote = "Data.ProfileChanged", player = p1, args = table.pack({ Seq = 1 }) },
				{ remote = "Data.ProfileChanged", player = p2, args = table.pack({ Seq = 2 }) },
				{ remote = "Other", player = p1, args = { n = 0 } },
				{ remote = "Data.ProfileChanged", all = true, args = { n = 0 } },
			}
			expect(#world.firedTo(p1, "Data.ProfileChanged")).toBe(1)
			expect(world.firedTo(p1, "Data.ProfileChanged")[1].args[1]).toEqual({ Seq = 1 })
			expect(#world.firedTo(p1)).toBe(2)
		end)
	end)
end
