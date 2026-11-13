--!nonstrict
return function(t)
	local upright = t.load("shared/Logic/EquipmentUpright")
	local cfg = t.load("shared/Config/EquipmentImport")
	t.test("불균일 배율/충돌 단서를 거절하고 일치하는 원본 위쪽 축만 복원한다", function()
		t.expect(upright.sameScale({ 2, 4, 6 }, { 1, 2, 3 }, cfg)).toBe(true)
		t.expect(upright.sameScale({ 2, 4, 8 }, { 1, 2, 3 }, cfg)).toBe(false)
		t.expect(upright.consensus({ { 1, 0, 0 }, { 1, 0, 0 }, { 1, 0, 0 } }, 4, cfg)).toEqual({ 1, 0, 0 })
		t.expect(upright.consensus({ { 1, 0, 0 }, { 0, 1, 0 } }, 4, cfg)).toBeNil()
		t.expect(upright.consensus({ { 1, 0, 0 } }, 4, cfg)).toBeNil()
		t.expect(upright.consensus({ { 0, 1, 0 } }, 1, cfg)).toEqual({ 0, 1, 0 })
	end)
end
