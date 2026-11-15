--!nonstrict
return function(t)
	local m = t.load("shared/Logic/KaijuMotion")
	local cfg = t.load("shared/Config/KaijuAbilities").Animation
	t.test("출발·정지 모션 강도가 갑자기 바뀌지 않고 멈추면 수렴한다", function()
		local a = m.intensity(0, 30, 30, 0.02, cfg)
		t.expect(a > 0 and a < 1).toBe(true)
		for _ = 1, 100 do
			a = m.intensity(a, 0, 30, 0.02, cfg)
		end
		t.expect(a < 0.001).toBe(true)
	end)
	t.test("통합 몸통도 공격 때 앞으로 움직이고 끝나면 원위치로 돌아온다", function()
		local attack = m.body(cfg, "Bio_Land_T1", 0, 0, false, 0, cfg.ActionDuration / 2)
		t.expect(attack[3] < 0 and attack[4] < 0).toBe(true)
		t.expect(m.body(cfg, "Bio_Land_T1", 0, 0, false, 0, cfg.ActionDuration)).toEqual({ 0, 0, 0, 0, 0, 0 })
		t.expect(m.segment(cfg, "Leg", 1, 1, 0, 1, false, 0, 10)[1])
			.toBe(-m.segment(cfg, "Leg", 1, -1, 0, 1, false, 0, 10)[1])
	end)
end
