--!nonstrict
return function(t)
	local motion = t.load("shared/Logic/KaijuMotion")
	local cfg = t.load("shared/Config/KaijuAbilities").Animation
	local function pose()
		return { Phase = 0.8, Speed = 1, Flight = 0, Swimming = 0, Turn = 0.5, Climb = 0.6, Time = 0.25 }
	end

	t.test("출발·정지 모션 강도는 프레임 길이와 관계없이 부드럽게 수렴한다", function()
		local strength = motion.intensity(0, 30, 30, 0.02, cfg)
		t.expect(strength > 0 and strength < 1).toBe(true)
		for _ = 1, 25 do
			strength = motion.intensity(strength, 0, 30, 0.02, cfg)
		end
		local same = motion.intensity(motion.intensity(0, 30, 30, 0.02, cfg), 0, 30, 0.5, cfg)
		t.expect(strength).toBeNear(same)
		t.expect(strength < 0.01).toBe(true)
	end)

	t.test("준비·타격·회복 경계가 이어지고 특수 공격마다 몸 반응이 다르다", function()
		for _, profile in cfg.Profiles do
			local a = profile.Action
			t.expect(motion.action(cfg, a, 0)).toBeNear(0)
			t.expect(motion.action(cfg, a, a.Windup)).toBeNear(-cfg.Recoil)
			t.expect(motion.action(cfg, a, a.Windup + a.Strike)).toBeNear(1)
			t.expect(motion.action(cfg, a, a.Windup + a.Strike + a.Recover)).toBeNear(0)
		end
		local dive, slam = cfg.Profiles.Dive, cfg.Profiles.Slam
		local d = motion.body(cfg, dive, pose(), dive.Action, 1)
		local s = motion.body(cfg, slam, pose(), slam.Action, 1)
		t.expect(d[4] < s[4] and d[3] < 0).toBe(true)
	end)

	t.test("대각 걸음·연쇄 관절과 비행·유영 층을 분리한다", function()
		local p = pose()
		local function segment(kind, side, depth)
			return motion.segment(cfg, p, kind, 1, side, depth, 0)
		end
		t.expect(segment("Leg", 1, 1)[1] > 0 and segment("Leg", -1, 1)[1] < 0).toBe(true)
		t.expect(segment("Leg", 1, 2)[1] ~= segment("Leg", 1, 1)[1]).toBe(true)
		p.Flight = 1
		t.expect(segment("Leg", 1, 1)[1]).toBeNear(0)
		t.expect(segment("Wing", 1, 1)[3]).toBeNear(-segment("Wing", -1, 1)[3])
		local dive = cfg.Profiles.Dive
		t.expect(motion.body(cfg, dive, p, dive.Action, 0)[6] > 0).toBe(true)
		p.Flight, p.Swimming = 0, 1
		t.expect(segment("Leg", 1, 1)[1]).toBeNear(0)
		local wrap = cfg.Profiles.Wrap
		t.expect(motion.body(cfg, wrap, p, wrap.Action, 0)[5] > 0).toBe(true)
	end)
end
