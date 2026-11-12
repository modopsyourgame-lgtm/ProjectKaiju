--!nonstrict
return function(t)
	local Janitor = t.load("shared/Util/Janitor")

	t.describe("Janitor", function()
		t.test("등록한 역순으로 정리한다", function()
			local janitor = Janitor.new()
			local order = {}
			janitor:Add(function()
				table.insert(order, 1)
			end)
			janitor:Add(function()
				table.insert(order, 2)
			end)
			janitor:Add(function()
				table.insert(order, 3)
			end)
			janitor:Cleanup()
			t.expect(order).toEqual({ 3, 2, 1 })
		end)

		t.test("Disconnect / Destroy / Cleanup 메서드를 가진 테이블을 정리한다", function()
			local janitor = Janitor.new()
			local called = {}
			janitor:Add({
				Disconnect = function()
					table.insert(called, "disconnect")
				end,
			})
			janitor:Add({
				Destroy = function()
					table.insert(called, "destroy")
				end,
			})
			janitor:Add({
				Cleanup = function()
					table.insert(called, "cleanup")
				end,
			})
			janitor:Cleanup()
			t.expect(called).toEqual({ "cleanup", "destroy", "disconnect" })
		end)

		t.test("하나가 실패해도 나머지는 계속 정리하고, 다시 정리해도 비어 있다", function()
			local janitor = Janitor.new()
			local count = 0
			janitor:Add(function()
				count += 1
			end)
			janitor:Add(function()
				error("의도된 오류")
			end)
			janitor:Add(function()
				count += 1
			end)
			local reportedErrors = 0
			local originalOnError = Janitor.onError
			Janitor.onError = function()
				reportedErrors += 1
			end
			janitor:Cleanup()
			janitor:Cleanup()
			Janitor.onError = originalOnError
			t.expect(count).toBe(2)
			t.expect(reportedErrors).toBe(1)
		end)

		t.test("Add 는 넣은 값을 그대로 돌려준다", function()
			local janitor = Janitor.new()
			local item = {}
			t.expect(janitor:Add(item)).toBe(item)
		end)

		t.test("활성 연결 계측은 수동 해제와 일괄 정리를 반영한다", function()
			local Signal = t.load("shared/Util/Signal")
			local signal = Signal.new()
			local janitor = Janitor.new()
			t.expect(Janitor.getTrackedConnectionCount()).toBeNil()
			Janitor.trackConnections()
			local function handler() end
			local first = janitor:Add(signal:Connect(handler))
			janitor:Add(signal:Connect(handler))
			janitor:Add(function() end)
			t.expect(Janitor.getTrackedConnectionCount()).toBe(2)
			first:Disconnect()
			t.expect(Janitor.getTrackedConnectionCount()).toBe(1)
			janitor:Cleanup()
			t.expect(Janitor.getTrackedConnectionCount()).toBe(0)
		end)
	end)
end
