--!nonstrict
return function(t)
	local marker = t.load("shared/Logic/CoordinateMarker")
	t.test("가까운 월드 표시는 시야를 가리지 않고 멀어지면 다시 보인다", function()
		t.expect(marker.fade(0, 12, 24)).toBe(1)
		t.expect(marker.fade(12, 12, 24)).toBe(1)
		t.expect(marker.fade(18, 12, 24)).toBe(0.5)
		t.expect(marker.fade(24, 12, 24)).toBe(0)
		t.expect(marker.fade(100, 12, 24)).toBe(0)
	end)
	t.test("화면 밖 좌표 표시는 클랜 버튼을 가리지 않고 가장자리 안에 남는다", function()
		local button = { x = 880, y = 200, w = 94, h = 44 }
		local r = marker.place(900, 220, 200, 48, { X = 980, Y = 700 }, { button }, 6)
		t.expect(r.x >= 0 and r.x + r.w <= 980 and r.y >= 0 and r.y + r.h <= 700).toBe(true)
		t.expect(r.y + r.h <= button.y or r.y >= button.y + button.h).toBe(true)
	end)
end
