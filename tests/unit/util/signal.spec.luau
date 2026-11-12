--!nonstrict
return function(t)
	local Signal = t.load("shared/Util/Signal")

	t.describe("Signal", function()
		t.test("연결한 핸들러가 인자와 함께 호출된다", function()
			local signal = Signal.new()
			local received = {}
			signal:Connect(function(a, b)
				table.insert(received, a + b)
			end)
			signal:Fire(1, 2)
			signal:Fire(10, 20)
			t.expect(received).toEqual({ 3, 30 })
		end)

		t.test("Disconnect 하면 더 이상 호출되지 않는다", function()
			local signal = Signal.new()
			local count = 0
			local connection = signal:Connect(function()
				count += 1
			end)
			signal:Fire()
			connection:Disconnect()
			signal:Fire()
			t.expect(count).toBe(1)
			t.expect(connection.Connected).toBe(false)
		end)

		t.test("Once 는 한 번만 호출된다", function()
			local signal = Signal.new()
			local count = 0
			signal:Once(function()
				count += 1
			end)
			signal:Fire()
			signal:Fire()
			t.expect(count).toBe(1)
		end)

		t.test("핸들러 안에서 Disconnect/Connect 해도 안전하다", function()
			local signal = Signal.new()
			local log = {}
			local first
			first = signal:Connect(function()
				table.insert(log, "first")
				first:Disconnect()
				signal:Connect(function()
					table.insert(log, "late")
				end)
			end)
			signal:Fire()
			signal:Fire()
			t.expect(log).toEqual({ "first", "late" })
		end)

		t.test("한 핸들러의 오류가 다른 핸들러를 막지 않는다", function()
			local signal = Signal.new()
			local reached = false
			signal:Connect(function()
				error("의도된 오류")
			end)
			signal:Connect(function()
				reached = true
			end)
			local reportedErrors = 0
			local originalOnError = Signal.onError
			Signal.onError = function()
				reportedErrors += 1
			end
			signal:Fire()
			Signal.onError = originalOnError
			t.expect(reached).toBe(true)
			t.expect(reportedErrors).toBe(1)
		end)

		t.test("DisconnectAll", function()
			local signal = Signal.new()
			local count = 0
			local first = signal:Connect(function()
				count += 1
			end)
			signal:Connect(function()
				count += 1
			end)
			signal:DisconnectAll()
			t.expect(first.Connected).toBe(false)
			signal:Fire()
			t.expect(count).toBe(0)
		end)

		t.test("조용한 이벤트에서 연결을 끊으면 즉시 핸들러를 버린다", function()
			local signal = Signal.new()
			for _ = 1, 500 do
				local connection = signal:Connect(function() end)
				connection:Disconnect()
			end
			t.expect(#signal._entries).toBe(0)
		end)
	end)
end
