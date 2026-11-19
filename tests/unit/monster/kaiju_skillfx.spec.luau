--!nonstrict
-- 괴수 스킬 이펙트 계획(D-385): 모든 스킬이 이펙트를 가지고, 크기·시간이 서버 스킬 설정(Config.KaijuAbilities)을 따르며, 색이 괴수 외형 색조를 따르는지 본다.
-- 게임 효과·수치는 바뀌지 않는다(표시 전용). 확인하지 못하는 것: 실제 입자 모양·색감(Studio 에서 사람이 본다).
return function(t)
	local SkillFx = t.load("shared/Logic/KaijuSkillFx")
	local fx = t.load("shared/Config/KaijuSkillFx")
	local abilities = t.load("shared/Config/KaijuAbilities")
	local Design = t.load("shared/Data/KaijuDesign")
	local expect = t.expect

	local TINT = { 120, 90, 60 }

	local function planOf(skill, reach)
		return SkillFx.plan(fx, skill, abilities[skill] or {}, reach or 1, TINT)
	end

	local function ofKind(plan, kind)
		local list = {}
		for _, effect in plan.Effects do
			if effect.Kind == kind then
				table.insert(list, effect)
			end
		end
		return list
	end

	t.describe("모든 스킬에 이펙트가 있다", function()
		t.test("괴수 스킬 8종과 잠수·부상 전환이 모두 이펙트 계획을 가진다", function()
			local seen = {}
			for _, row in Design do
				seen[row.Ability] = true
			end
			local count = 0
			for skill in seen do
				local plan = planOf(skill)
				expect(plan).never.toBeNil()
				expect(#plan.Effects >= 2).toBe(true)
				expect(plan.TotalSeconds > 0).toBe(true)
				count += 1
			end
			expect(count).toBe(8)
			expect(#planOf("Submerge").Effects >= 2).toBe(true)
			expect(planOf("Nope")).toBeNil()
		end)

		t.test("각 이펙트는 올바른 종류·위치·입자 종류를 가리킨다", function()
			local kinds = { Ring = true, Pulse = true, Burst = true, Stream = true, Shards = true }
			local places = { Ground = true, Body = true, Head = true }
			for skill, definition in fx.Skills do
				local plan = planOf(skill)
				expect(plan).never.toBeNil()
				for _, effect in plan.Effects do
					expect(kinds[effect.Kind]).toBe(true)
					expect(places[effect.At]).toBe(true)
					expect(effect.Seconds > 0).toBe(true)
					expect(effect.Start >= 0).toBe(true)
					expect(#effect.Color).toBe(3)
					if effect.Kind == "Burst" or effect.Kind == "Stream" then
						expect(fx.Presets[effect.Preset]).never.toBeNil()
					end
					if effect.Kind == "Ring" or effect.Kind == "Pulse" then
						expect(effect.EndRadius > 0).toBe(true)
					end
					if effect.Kind == "Burst" then
						expect(effect.Count > 0).toBe(true)
					end
					if effect.Kind == "Stream" then
						expect(effect.Rate > 0).toBe(true)
					end
				end
				expect(definition.Effects).never.toBeNil()
			end
		end)

		t.test("효과는 시작 시각 순으로 정렬된다", function()
			for skill in fx.Skills do
				local last = -1
				for _, effect in planOf(skill).Effects do
					expect(effect.Start >= last).toBe(true)
					last = effect.Start
				end
			end
		end)
	end)

	t.describe("서버 스킬 설정을 따른다(수치는 바꾸지 않는다)", function()
		t.test("돌진: 끝 충격 고리 = 반경, 시작 = 지속시간 뒤, 먼지는 지속시간만큼", function()
			local plan = planOf("Charge")
			local ring = ofKind(plan, "Ring")[1]
			expect(ring.EndRadius).toBe(abilities.Charge.Radius)
			expect(ring.Start).toBe(abilities.Charge.Duration)
			local stream = ofKind(plan, "Stream")[1]
			expect(stream.Seconds).toBe(abilities.Charge.Duration)
			expect(stream.Start).toBe(0)
		end)

		t.test(
			"지면 강타: 고리 반경 = 반경, 불씨는 지속시간, 맥박 고리는 Interval 마다",
			function()
				local plan = planOf("Slam")
				local rings = ofKind(plan, "Ring")
				local big = 0
				local small = {}
				for _, ring in rings do
					if ring.EndRadius == abilities.Slam.Radius then
						big += 1
					else
						expect(ring.EndRadius).toBeNear(abilities.Slam.Radius * 0.4, 1e-9)
						table.insert(small, ring)
					end
				end
				expect(big).toBe(1)
				expect(#small >= 2).toBe(true)
				expect(small[1].Start).toBe(0)
				expect(small[2].Start).toBe(abilities.Slam.Interval)
				expect(ofKind(plan, "Stream")[1].Seconds).toBe(abilities.Slam.Duration)
			end
		)

		t.test("가시 사격: 가시 수 = Shots, 원뿔 = ConeDegrees, 거리 = Range", function()
			local shards = ofKind(planOf("Spikes"), "Shards")[1]
			expect(shards.Count).toBe(abilities.Spikes.Shots)
			expect(shards.Cone).toBe(abilities.Spikes.ConeDegrees)
			expect(shards.Range).toBe(abilities.Spikes.Range)
		end)

		t.test("전자기 펄스: 구 껍질이 Duration 동안 1.5초마다 퍼지고 끝 반경 = 반경", function()
			local pulses = ofKind(planOf("Emp"), "Pulse")
			expect(#pulses).toBe(math.ceil(abilities.Emp.Duration / 1.5))
			for _, pulse in pulses do
				expect(pulse.EndRadius).toBe(abilities.Emp.Radius)
			end
		end)

		t.test(
			"촉수 감기: 물결 고리가 Interval 마다 Duration 동안, 변신: 반짝임이 변신 시간만큼",
			function()
				local rings = ofKind(planOf("Wrap"), "Ring")
				expect(#rings).toBe(math.ceil(abilities.Wrap.Duration / abilities.Wrap.Interval))
				expect(rings[1].EndRadius).toBeNear(abilities.Wrap.Range * 0.5, 1e-9)
				expect(ofKind(planOf("Mimic"), "Stream")[1].Seconds).toBe(abilities.Mimic.Transition)
			end
		)

		t.test(
			"급강하: 바람 줄무늬는 지속시간만큼, 착지 효과는 그 뒤에 시작하고 고리 반경 = 반경",
			function()
				local plan = planOf("Dive")
				expect(ofKind(plan, "Stream")[1].Seconds).toBe(abilities.Dive.Duration)
				expect(ofKind(plan, "Ring")[1].Start).toBe(abilities.Dive.Duration)
				expect(ofKind(plan, "Ring")[1].EndRadius).toBe(abilities.Dive.Radius)
				expect(ofKind(plan, "Burst")[1].Start).toBe(abilities.Dive.Duration)
			end
		)

		t.test("티어 2 변이체: 반경·지속은 Tier2Reach 배, 간격·가시 수는 그대로", function()
			local base = planOf("Slam", 1)
			local tier2 = planOf("Slam", abilities.Tier2Reach)
			local function bigRing(plan)
				for _, ring in ofKind(plan, "Ring") do
					if ring.EndRadius >= abilities.Slam.Radius then
						return ring
					end
				end
			end
			expect(bigRing(tier2).EndRadius).toBeNear(bigRing(base).EndRadius * abilities.Tier2Reach, 1e-9)
			expect(ofKind(tier2, "Stream")[1].Seconds).toBeNear(abilities.Slam.Duration * abilities.Tier2Reach, 1e-9)
			local spikes = planOf("Spikes", abilities.Tier2Reach)
			expect(ofKind(spikes, "Shards")[1].Count).toBe(abilities.Spikes.Shots)
			expect(ofKind(spikes, "Shards")[1].Range).toBeNear(abilities.Spikes.Range * abilities.Tier2Reach, 1e-9)
		end)

		t.test("반복 횟수는 MaxRepeats 로 잘린다", function()
			local small = table.clone(fx)
			small.MaxRepeats = 2
			local plan = SkillFx.plan(small, "Wrap", abilities.Wrap, 1, TINT)
			expect(#ofKind(plan, "Ring") <= 2).toBe(true)
		end)
	end)

	t.describe("색: 괴수 외형 색조를 따른다", function()
		t.test("tint: 가중 평균을 내고 채도·밝기를 최소값 이상으로 올린다", function()
			local dark = SkillFx.tint({ { 30, 30, 40 } }, fx)
			local maxValue = math.max(dark[1], dark[2], dark[3]) / 255
			local minValue = math.min(dark[1], dark[2], dark[3]) / math.max(dark[1], dark[2], dark[3])
			expect(maxValue >= fx.Tint.MinValue - 0.01).toBe(true)
			expect(1 - minValue >= fx.Tint.MinSaturation - 0.01).toBe(true)
			-- 파란 기운은 유지된다
			expect(dark[3] >= dark[1]).toBe(true)
			local mixed = SkillFx.tint({ { 255, 0, 0, 3 }, { 0, 0, 255, 1 } }, fx)
			expect(mixed[1] > mixed[3]).toBe(true) -- 가중치가 큰 빨강 쪽
			expect(SkillFx.tint({}, fx)[1]).toBe(fx.Tint.Fallback[1])
		end)

		t.test("Tint 방식은 색조 그대로, 나머지는 고정 색에 색조를 섞는다", function()
			expect(SkillFx.colorFor("Tint", TINT, fx)[1]).toBe(TINT[1])
			local ember = SkillFx.colorFor("Ember", TINT, fx)
			local spec = fx.Colors.Ember
			expect(ember[1]).toBe(math.floor(spec.Color[1] + (TINT[1] - spec.Color[1]) * spec.Mix + 0.5))
			expect(SkillFx.colorFor("Nope", TINT, fx)[2]).toBe(TINT[2])
		end)

		t.test("같은 스킬도 괴수 색조가 다르면 이펙트 색이 다르다(Tint 방식)", function()
			local a = SkillFx.plan(fx, "Charge", abilities.Charge, 1, { 200, 60, 40 })
			local b = SkillFx.plan(fx, "Charge", abilities.Charge, 1, { 40, 90, 200 })
			expect(ofKind(a, "Ring")[1].Color[1] ~= ofKind(b, "Ring")[1].Color[1]).toBe(true)
		end)

		t.test("모든 괴수 외형에 색조 Tint(0~255 세 값)가 있다", function()
			for _, row in Design do
				expect(#row.Tint).toBe(3)
				for _, value in row.Tint do
					expect(value >= 0 and value <= 255).toBe(true)
				end
			end
		end)
	end)

	t.describe("상한", function()
		t.test("canSpawn: 동시 묶음이 상한 미만이고 거리가 가까울 때만", function()
			expect(SkillFx.canSpawn(0, 8, 100, 900)).toBe(true)
			expect(SkillFx.canSpawn(8, 8, 100, 900)).toBe(false)
			expect(SkillFx.canSpawn(0, 8, 901, 900)).toBe(false)
			expect(SkillFx.canSpawn(0, 0, 10, 900)).toBe(true) -- 상한은 최소 1
			expect(SkillFx.canSpawn(1, 0, 10, 900)).toBe(false)
		end)

		t.test("설정 상한이 합리적이다(묶음·파트·반복)", function()
			expect(fx.MaxActive >= 1 and fx.MaxParts >= fx.MaxActive).toBe(true)
			expect(fx.FxDistance > 0 and fx.MaxRepeats >= 1).toBe(true)
			expect(fx.ParticleLowFraction > 0 and fx.ParticleLowFraction < 1).toBe(true)
		end)
	end)
end
