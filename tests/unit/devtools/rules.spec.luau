--!nonstrict
return function(t)
	local rules = t.load("shared/DevTools/Rules")
	local cfg = table.clone(t.load("shared/Config/Debug").DevTools)
	cfg.Enabled = true

	t.test("Studio와 지정 UserId만 허용하고 마스터가 꺼지면 모두 차단한다", function()
		t.expect(rules.allowed(cfg, false, 11966953940)).toBe(true)
		t.expect(rules.allowed(cfg, false, 2392673440)).toBe(true)
		t.expect(rules.allowed(cfg, false, 123)).toBe(false)
		t.expect(rules.allowed(cfg, true, -1)).toBe(true)
		local off = table.clone(cfg)
		off.Enabled = false
		t.expect(rules.allowed(off, true, -1)).toBe(false)
		t.expect(rules.allowed(off, false, 11966953940)).toBe(false)
	end)

	t.test("좌표와 수치 입력은 제한된 정수만 허용한다", function()
		t.expect(rules.integer("000", 0, 999)).toBe(0)
		t.expect(rules.integer("999", 0, 999)).toBe(999)
		for _, invalid in { "1000", "1e2", "-1", "0.5", {}, 0 / 0, math.huge, 1.5 } do
			t.expect(rules.integer(invalid, 0, 999)).toBe(nil)
		end
	end)

	t.test("스폰 슬롯은 부활에 재사용하고 퇴장하면 첫 빈 자리를 사용한다", function()
		local slots = {}
		t.expect(rules.spawnSlot(slots, "one")).toBe(1)
		t.expect(rules.spawnSlot(slots, "two")).toBe(2)
		t.expect(rules.spawnSlot(slots, "one")).toBe(1)
		slots.one = nil
		t.expect(rules.spawnSlot(slots, "three")).toBe(1)
	end)
end
