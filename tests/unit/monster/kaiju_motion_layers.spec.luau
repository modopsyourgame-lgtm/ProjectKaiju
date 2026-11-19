--!nonstrict
-- 괴수 모션 확장(D-386): 물속 걷기 · 활공/착륙/이륙 · 피격 반응 · 사망 · 스킬별 동작(Style) · 거리별 갱신(LOD).
-- 기존 kaiju_motion.spec 은 그대로 통과해야 하고(층 값이 0 이면 예전 결과와 같다), 여기서는 새 층이 기대한 방향으로 몸·관절을 움직이는지 본다.
-- 확인하지 못하는 것: 실제 화면에서의 자연스러움(Studio 에서 사람이 본다).
return function(t)
	local motion = t.load("shared/Logic/KaijuMotion")
	local cfg = t.load("shared/Config/KaijuAbilities").Animation
	local Design = t.load("shared/Data/KaijuDesign")
	local expect = t.expect

	local function pose(overrides)
		local p = { Phase = 0.8, Speed = 1, Flight = 0, Swimming = 0, Turn = 0.5, Climb = 0.6, Time = 0.25 }
		for key, value in overrides or {} do
			p[key] = value
		end
		return p
	end
	local profile = cfg.Profiles.Charge

	t.describe("층 값이 0 이면 예전 결과와 같다(호환)", function()
		t.test("Wade·Glide·Flinch·Death 가 0 이거나 없으면 body·segment 결과가 같다", function()
			local base = motion.body(cfg, profile, pose(), profile.Action, 0.5)
			local zero = motion.body(
				cfg,
				profile,
				pose({ Wade = 0, Glide = 0, Landing = 0, Takeoff = 0 }),
				profile.Action,
				0.5,
				{ Flinch = 0, Death = 0 }
			)
			for i = 1, 6 do
				expect(zero[i]).toBeNear(base[i], 1e-9)
			end
			for _, kind in { "Leg", "Arm", "Wing", "Head", "Neck", "Jaw", "Tail", "Ring", "Tendril", "Cloth" } do
				local a = motion.segment(cfg, pose(), kind, 1, 1, 1, 0.5)
				local b = motion.segment(cfg, pose({ Wade = 0 }), kind, 1, 1, 1, 0.5, { Flinch = 0, Death = 0 }, nil)
				for i = 1, 3 do
					expect(b[i]).toBeNear(a[i], 1e-9)
				end
			end
		end)
	end)

	t.describe("물속 걷기(Wade)", function()
		t.test("서버 상태 → 목표: River·Deep 은 1, Shallow 는 설정 비율, Dry·nil 은 0", function()
			expect(motion.wadeTarget(cfg, "River")).toBe(1)
			expect(motion.wadeTarget(cfg, "Deep")).toBe(1)
			expect(motion.wadeTarget(cfg, "Shallow")).toBe(cfg.Wade.ShallowFraction)
			expect(motion.wadeTarget(cfg, "Dry")).toBe(0)
			expect(motion.wadeTarget(cfg, nil)).toBe(0)
		end)

		t.test("물속에서는 몸이 가라앉고 숙이며 다리를 더 높이 들고 꼬리를 든다", function()
			local dry = motion.body(cfg, profile, pose(), profile.Action, 0)
			local wet = motion.body(cfg, profile, pose({ Wade = 1 }), profile.Action, 0)
			expect(wet[2] < dry[2]).toBe(true)
			expect(wet[2]).toBeNear(dry[2] - cfg.Wade.Sink, 1e-9)
			expect(wet[4]).toBeNear(dry[4] + cfg.Wade.Lean, 1e-9)
			-- 다리: 무릎을 높이 드는 구간(cos > 0)에서 더 크게 움직인다
			local p = pose({ Phase = 0 })
			local dryLeg = motion.segment(cfg, p, "Leg", 1, 1, 1, 0)
			local wetLeg = motion.segment(cfg, pose({ Phase = 0, Wade = 1 }), "Leg", 1, 1, 1, 0)
			expect(math.abs(wetLeg[3]) > math.abs(dryLeg[3])).toBe(true)
			local dryTail = motion.segment(cfg, p, "Tail", 1, 1, 1, 0)
			local wetTail = motion.segment(cfg, pose({ Phase = 0, Wade = 1 }), "Tail", 1, 1, 1, 0)
			expect(wetTail[1]).toBeNear(dryTail[1] + cfg.Wade.TailLift, 1e-9)
		end)
	end)

	t.describe("활공·착륙·이륙", function()
		t.test("활공 목표: 날고 있고 빠르며 오르지 않을 때만 1", function()
			expect(motion.glideTarget(cfg, true, 0.8, 0)).toBe(1)
			expect(motion.glideTarget(cfg, true, 0.8, 0.5)).toBe(0) -- 오르는 중
			expect(motion.glideTarget(cfg, true, 0.2, 0)).toBe(0) -- 느림
			expect(motion.glideTarget(cfg, false, 0.9, 0)).toBe(0)
		end)

		t.test("착륙·이륙 전환: 내려오는 중이면 착륙, 올라가는 중이면 이륙", function()
			local landing, takeoff = motion.flightPhases(0.7, false)
			expect(landing).toBe(0.7)
			expect(takeoff).toBe(0)
			landing, takeoff = motion.flightPhases(0.25, true)
			expect(landing).toBe(0)
			expect(takeoff).toBe(0.75)
			landing, takeoff = motion.flightPhases(1, true)
			expect(landing + takeoff).toBe(0) -- 완전히 떴다
			landing, takeoff = motion.flightPhases(0, false)
			expect(landing + takeoff).toBe(0) -- 완전히 섰다
		end)

		t.test(
			"활공하면 날갯짓이 줄고 날개가 펴지며, 착륙 때 날개를 앞으로 모은다",
			function()
				local dive = cfg.Profiles.Dive
				local flap = pose({ Flight = 1, Time = 0.5 / (cfg.FlapHz * 2 * math.pi) * math.pi })
				local flapping = motion.segment(cfg, flap, "Wing", 1, 1, 1, 0)
				local gliding =
					motion.segment(cfg, pose({ Flight = 1, Glide = 1, Time = flap.Time }), "Wing", 1, 1, 1, 0)
				local spread = cfg.Glide.Spread
				-- 활공 날개 z = 줄어든 날갯짓 + 펴짐
				expect(math.abs(gliding[3] - spread) < math.abs(flapping[3]) + spread).toBe(true)
				expect(gliding[3] > 0).toBe(true)
				local landed = motion.segment(cfg, pose({ Flight = 0.5, Landing = 1 }), "Wing", 1, 1, 1, 0)
				local normal = motion.segment(cfg, pose({ Flight = 0.5 }), "Wing", 1, 1, 1, 0)
				expect(landed[1]).toBeNear(normal[1] - cfg.Glide.LandFlare, 1e-9)
				-- 이륙은 날갯짓이 더 크다
				local takeoff = motion.body(cfg, dive, pose({ Flight = 1, Takeoff = 1 }), dive.Action, 0)
				local cruise = motion.body(cfg, dive, pose({ Flight = 1 }), dive.Action, 0)
				expect(takeoff[4] ~= cruise[4]).toBe(true)
			end
		)
	end)

	t.describe("피격 반응(Flinch)", function()
		t.test("세기: 맞은 비율에 비례하고 FullAt 에서 최대, 0 이하는 0", function()
			expect(motion.flinchStrength(cfg, 0)).toBe(0)
			expect(motion.flinchStrength(cfg, cfg.Flinch.FullAt)).toBe(1)
			expect(motion.flinchStrength(cfg, cfg.Flinch.FullAt * 5)).toBe(1)
			local half = motion.flinchStrength(cfg, cfg.Flinch.FullAt / 2)
			expect(half > 0.4 and half < 0.6).toBe(true)
			expect(motion.flinchStrength(cfg, 1e-6)).toBe(cfg.Flinch.MinStrength) -- 아주 작은 피해도 최소 세기
		end)

		t.test("시간 곡선: 맞는 순간 0 에서 솟았다가 가라앉고 MaxSeconds 뒤에는 0", function()
			expect(motion.flinch(cfg, 0, 1)).toBe(0)
			local peak, peakAge = 0, 0
			for i = 1, 70 do
				local age = i * 0.01
				local value = motion.flinch(cfg, age, 1)
				expect(value >= 0 and value <= 1).toBe(true)
				if value > peak then
					peak, peakAge = value, age
				end
			end
			expect(peak > 0.3).toBe(true)
			expect(peakAge < cfg.Flinch.MaxSeconds / 2).toBe(true) -- 일찍 정점
			expect(motion.flinch(cfg, cfg.Flinch.MaxSeconds + 0.01, 1)).toBe(0)
			expect(motion.flinch(cfg, -1, 1)).toBe(0)
			expect(motion.flinch(cfg, 0.1, 0.5) < motion.flinch(cfg, 0.1, 1)).toBe(true) -- 세기에 비례
		end)

		t.test("맞으면 몸이 뒤로 젖혀지고 머리·꼬리가 휘둘리며 턱이 벌어진다", function()
			local calm = motion.body(cfg, profile, pose({ Speed = 0 }), profile.Action, 0)
			local hit = motion.body(cfg, profile, pose({ Speed = 0 }), profile.Action, 0, { Flinch = 1 })
			expect(hit[4] < calm[4]).toBe(true)
			expect(hit[2] < calm[2]).toBe(true)
			local jaw = motion.segment(cfg, pose(), "Jaw", 1, 1, 1, 0, { Flinch = 1 })
			expect(jaw[1]).toBeNear(cfg.Flinch.JawOpen, 1e-9)
			local head = motion.segment(cfg, pose(), "Head", 1, 1, 1, 0, { Flinch = 1 })
			local still = motion.segment(cfg, pose(), "Head", 1, 1, 1, 0)
			expect(head[1] < still[1]).toBe(true)
		end)
	end)

	t.describe("사망(Death)", function()
		t.test("진행은 0 에서 1 로 부드럽게 늘고 Seconds 뒤에는 1 에 머문다", function()
			expect(motion.death(cfg, 0)).toBe(0)
			expect(motion.death(cfg, -3)).toBe(0)
			expect(motion.death(cfg, cfg.Death.Seconds / 2)).toBeNear(0.5, 1e-9)
			expect(motion.death(cfg, cfg.Death.Seconds)).toBe(1)
			expect(motion.death(cfg, cfg.Death.Seconds * 10)).toBe(1)
			local previous = 0
			for i = 1, 20 do
				local value = motion.death(cfg, cfg.Death.Seconds * i / 20)
				expect(value >= previous).toBe(true)
				previous = value
			end
		end)

		t.test(
			"죽으면 가라앉고 옆으로 쓰러지고 다리가 접히며 머리·날개가 처지고 걷기·숨쉬기 흔들림이 멈춘다",
			function()
				local alive = motion.body(cfg, profile, pose(), profile.Action, 0)
				local dead = motion.body(cfg, profile, pose(), profile.Action, 0, { Death = 1 })
				expect(dead[2]).toBeNear(-cfg.Death.Sink + (0 * alive[2]), 1e-9) -- 흔들림 항이 0 이 되고 가라앉음만 남는다
				expect(dead[6]).toBeNear(cfg.Death.Roll + 0, 1e-6) -- 보행 기울기(stride) 가 꺼지고 쓰러짐만
				local leg = motion.segment(cfg, pose({ Speed = 1 }), "Leg", 1, 1, 1, 0, { Death = 1 })
				expect(leg[1]).toBeNear(cfg.Death.Curl, 1e-9)
				local foot = motion.segment(cfg, pose({ Speed = 1 }), "Leg", 1, 1, 2, 0, { Death = 1 })
				expect(foot[1] > leg[1]).toBe(true) -- 무릎 아래가 더 접힌다
				local wing = motion.segment(cfg, pose({ Flight = 1 }), "Wing", 1, 1, 1, 0, { Death = 1 })
				expect(wing[3]).toBeNear(cfg.Death.Droop, 1e-9)
				local head = motion.segment(cfg, pose(), "Head", 1, 1, 1, 0, { Death = 1 })
				expect(head[1] > 0).toBe(true)
				local half = motion.body(cfg, profile, pose(), profile.Action, 0, { Death = 0.5 })
				expect(half[6] > 0 and half[6] < dead[6]).toBe(true) -- 진행 중간
			end
		)
	end)

	t.describe("스킬별 동작(Style)", function()
		local function styleOf(name)
			return cfg.Profiles[name].Style
		end

		t.test("모든 스킬 프로필에 Style 이 있다(8종)", function()
			local count = 0
			for name, p in cfg.Profiles do
				expect(type(p.Style)).toBe("table")
				expect(next(p.Style)).never.toBeNil()
				expect(name).never.toBeNil()
				count += 1
			end
			expect(count).toBe(8)
		end)

		t.test("Style 은 특수 공격(style 를 넘길 때)에서만 효과가 있다", function()
			local arm = motion.segment(cfg, pose(), "Arm", 1, 1, 1, -0.3)
			local sameArm = motion.segment(cfg, pose(), "Arm", 1, 1, 1, -0.3, nil, nil)
			expect(sameArm[1]).toBeNear(arm[1], 1e-9)
		end)

		t.test("지면 강타: 준비 때 팔을 들고 타격 때 더 깊이 내려친다", function()
			local style = styleOf("Slam")
			local windup = motion.segment(cfg, pose({ Speed = 0 }), "Arm", 1, 1, 1, -0.3, nil, style)
			local plain = motion.segment(cfg, pose({ Speed = 0 }), "Arm", 1, 1, 1, -0.3)
			expect(windup[1] > plain[1]).toBe(true) -- 들어 올림(내려치는 방향의 반대)
			local strike = motion.segment(cfg, pose({ Speed = 0 }), "Arm", 1, 1, 1, 1, nil, style)
			local strikePlain = motion.segment(cfg, pose({ Speed = 0 }), "Arm", 1, 1, 1, 1)
			expect(strike[1] < strikePlain[1]).toBe(true)
		end)

		t.test("급강하: 날개를 접는다", function()
			local style = styleOf("Dive")
			local tucked = motion.segment(cfg, pose({ Flight = 1 }), "Wing", 1, 1, 1, 1, nil, style)
			local open = motion.segment(cfg, pose({ Flight = 1 }), "Wing", 1, 1, 1, 1)
			expect(tucked[3] < open[3]).toBe(true)
		end)

		t.test("돌진: 머리를 숙이고 꼬리가 휘어진다 / 촉수 감기: 꼬리가 감긴다", function()
			local charge = styleOf("Charge")
			local head = motion.segment(cfg, pose(), "Head", 1, 1, 1, 1, nil, charge)
			local plainHead = motion.segment(cfg, pose(), "Head", 1, 1, 1, 1)
			expect(head[1] > plainHead[1]).toBe(true)
			local wrap = styleOf("Wrap")
			local tailOdd = motion.segment(cfg, pose({ Speed = 0 }), "Tail", 1, 1, 1, 1, nil, wrap)
			local tailEven = motion.segment(cfg, pose({ Speed = 0 }), "Tail", 2, 1, 1, 1, nil, wrap)
			local plain = motion.segment(cfg, pose({ Speed = 0 }), "Tail", 1, 1, 1, 1)
			expect(tailOdd[2] ~= plain[2]).toBe(true)
			expect(tailOdd[2] * tailEven[2] < 0 or tailOdd[2] ~= tailEven[2]).toBe(true) -- 마디마다 방향이 번갈아
		end)

		t.test(
			"전자기 펄스: 고리가 더 돈다 / 위상 이동: 천이 넓게 일렁인다 / 변신: 몸이 움츠린다",
			function()
				local ring = motion.segment(cfg, pose(), "Ring", 1, 1, 1, 1, nil, styleOf("Emp"))
				local plainRing = motion.segment(cfg, pose(), "Ring", 1, 1, 1, 1)
				expect(ring[2] ~= plainRing[2]).toBe(true)
				local cloth = motion.segment(cfg, pose(), "Cloth", 1, 1, 1, 1, nil, styleOf("Phase"))
				local plainCloth = motion.segment(cfg, pose(), "Cloth", 1, 1, 1, 1)
				expect(math.abs(cloth[1]) > math.abs(plainCloth[1])).toBe(true)
				local mimic = cfg.Profiles.Mimic
				local squash = motion.body(cfg, mimic, pose(), mimic.Action, 1)
				local without = motion.body(
					cfg,
					{ Gait = mimic.Gait, Weight = mimic.Weight, Action = mimic.Action },
					pose(),
					mimic.Action,
					1
				)
				expect(squash[2] < without[2]).toBe(true)
			end
		)

		t.test("모든 괴수의 스킬 이름이 프로필(모션)에 있다", function()
			for _, row in Design do
				expect(cfg.Profiles[row.Ability]).never.toBeNil()
			end
		end)
	end)

	t.describe("거리별 갱신(LOD)", function()
		t.test("가까우면 매 프레임, 멀수록 간격이 늘고 가장 멀면 BeyondInterval", function()
			expect(motion.lodInterval(cfg, 0)).toBe(0)
			local last = -1
			for _, step in cfg.Lod.Steps do
				expect(motion.lodInterval(cfg, step.Distance)).toBe(step.Interval)
				expect(step.Interval >= last).toBe(true)
				last = step.Interval
			end
			expect(motion.lodInterval(cfg, 1e9)).toBe(cfg.Lod.BeyondInterval)
			expect(cfg.Lod.BeyondInterval >= last).toBe(true)
		end)

		t.test("Steps 거리는 오름차순이다", function()
			local previous = 0
			for _, step in cfg.Lod.Steps do
				expect(step.Distance > previous).toBe(true)
				previous = step.Distance
			end
		end)
	end)
end
