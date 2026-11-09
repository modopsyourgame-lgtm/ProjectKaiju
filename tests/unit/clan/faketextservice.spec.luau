--!nonstrict
-- 가짜 TextService(tests/support/FakeTextService)의 시험. 계약: docs/stages/stage-2b.md §9.1.
-- 클랜 이름·채널 이름 필터(fail closed) 스펙들이 이 가짜를 믿고 쓰므로, 모양·치환·오류 경로가 틀리면 여기서 먼저 잡혀야 한다.
local FakeTextService = require("../../support/FakeTextService")

return function(t)
	local expect = t.expect
	local PUBLIC = FakeTextService.TextFilterContext.PublicChat

	local function newText(extra)
		local opts = { bannedWords = { "bad" } }
		for key, value in extra or {} do
			opts[key] = value
		end
		return FakeTextService.new(opts)
	end

	local function filter(text, input, userId)
		return text:FilterStringAsync(input, userId or 1, PUBLIC):GetNonChatStringForBroadcastAsync()
	end

	t.describe("필터 결과", function()
		t.test(
			"금지어의 글자를 # 로 바꾼다(대소문자 무시, 여러 번, 글자 수 유지), 그 밖은 그대로",
			function()
				local text = newText({ bannedWords = { "bad", "ugly" } })
				expect(filter(text, "good")).toBe("good")
				expect(filter(text, "a BaD name")).toBe("a ### name")
				expect(filter(text, "bad ugly bad")).toBe("### #### ###")
				expect(filter(text, "")).toBe("")
			end
		)

		t.test("한글은 글자(UTF-8) 단위로 치환한다", function()
			local text = newText({ bannedWords = { "나쁜" } })
			expect(filter(text, "나쁜클랜")).toBe("##클랜")
		end)

		t.test(
			"결과 객체는 세 메서드가 같은 문자열을 준다(받는 사람은 숫자여야 한다)",
			function()
				local text = newText()
				local result = text:FilterStringAsync("bad x", 1, PUBLIC)
				expect(result:GetNonChatStringForBroadcastAsync()).toBe("### x")
				expect(result:GetNonChatStringForUserAsync(2)).toBe("### x")
				expect(result:GetChatForUserAsync(2)).toBe("### x")
				expect(function()
					result:GetNonChatStringForUserAsync("2")
				end).toThrow("숫자")
			end
		)

		t.test("호출 기록: text·userId·context 를 순서대로 남긴다(PrivateChat 도 허용)", function()
			local text = newText()
			text:FilterStringAsync("a", 1, PUBLIC)
			text:FilterStringAsync("b", 2, FakeTextService.TextFilterContext.PrivateChat)
			expect(#text.calls).toBe(2)
			expect(text.calls[1]).toEqual({ text = "a", userId = 1, context = PUBLIC })
			expect(text.calls[2].userId).toBe(2)
		end)
	end)

	t.describe("인자·작성자 검사", function()
		t.test(
			"컨텍스트가 Enum.TextFilterContext 값이 아니면 오류, 인자 오류는 호출 기록에 남지 않는다",
			function()
				local text = newText()
				expect(function()
					text:FilterStringAsync("a", 1, "PublicChat")
				end).toThrow("context")
				expect(function()
					text:FilterStringAsync("a", 1, { Name = "PublicChat", Value = 1 })
				end).toThrow("context")
				expect(function()
					text:FilterStringAsync(5, 1, PUBLIC)
				end).toThrow("text")
				expect(function()
					text:FilterStringAsync("a", "1", PUBLIC)
				end).toThrow("userId")
				expect(#text.calls).toBe(0)
			end
		)

		t.test(
			"작성자가 서버에 없으면 오류(presence), 도중에 나가면 그 뒤 호출은 오류",
			function()
				local present = { [7] = true }
				local text = newText({
					presence = function(userId)
						return present[userId] == true
					end,
				})
				expect(filter(text, "x", 7)).toBe("x")
				expect(function()
					filter(text, "x", 8)
				end).toThrow("서버에 없다")
				present[7] = nil
				expect(function()
					filter(text, "x", 7)
				end).toThrow("서버에 없다")
				expect(#text.calls).toBe(3) -- 오류도 호출은 호출이다
			end
		)
	end)

	t.describe("주입", function()
		t.test("failNext(count, message): 그 횟수만큼 오류, 이후 정상", function()
			local text = newText()
			text:failNext(2, "필터 장애")
			for _ = 1, 2 do
				expect(function()
					filter(text, "x")
				end).toThrow("필터 장애")
			end
			expect(filter(text, "x")).toBe("x")
		end)

		t.test("nilNext(count): 오류 없이 nil 결과", function()
			local text = newText()
			text:nilNext(1)
			expect(text:FilterStringAsync("x", 1, PUBLIC)).toBeNil()
			expect(text:FilterStringAsync("x", 1, PUBLIC)).never.toBeNil()
		end)

		t.test("failResultNext(count, message): 결과는 오는데 결과 메서드가 오류", function()
			local text = newText()
			text:failResultNext(1, "결과 장애")
			local result = text:FilterStringAsync("x", 1, PUBLIC)
			expect(function()
				result:GetNonChatStringForBroadcastAsync()
			end).toThrow("결과 장애")
			expect(function()
				result:GetNonChatStringForUserAsync(1)
			end).toThrow("결과 장애")
			expect(filter(text, "x")).toBe("x")
		end)

		t.test(
			"setLatency: 결과를 주기 전에 sleep 한다, sleep 이 없으면 오류, nil 로 해제",
			function()
				local slept = {}
				local text = newText({
					sleep = function(seconds)
						table.insert(slept, seconds)
					end,
				})
				text:setLatency(3)
				filter(text, "x")
				expect(slept).toEqual({ 3 })
				text:setLatency(nil)
				filter(text, "x")
				expect(#slept).toBe(1)
				expect(function()
					newText():setLatency(1)
				end).toThrow("sleep")
			end
		)

		t.test("지연 중에 작성자가 나가면 오류(지연 뒤 presence 를 본다)", function()
			local present = true
			local text = newText({
				presence = function()
					return present
				end,
				sleep = function()
					present = false -- 기다리는 동안 이탈
				end,
			})
			text:setLatency(1)
			expect(function()
				filter(text, "x")
			end).toThrow("서버에 없다")
		end)

		t.test("clearInjections 는 오류·nil·결과 오류·지연을 모두 해제한다", function()
			local text = newText({ sleep = function() end })
			text:failNext(3)
			text:nilNext(3)
			text:failResultNext(3)
			text:setLatency(1)
			text:clearInjections()
			expect(filter(text, "bad")).toBe("###")
		end)
	end)
end
