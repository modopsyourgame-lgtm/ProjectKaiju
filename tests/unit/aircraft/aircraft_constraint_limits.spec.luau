--!nonstrict
-- D-371 질량·관성 비례 제약 한도(Logic/AircraftDrive.massProperties · constraintLimits, 설정 Config.Aircraft.Client).
-- Studio 측정: AlignOrientation.MaxTorque 고정 1e8 로는 B-2 급 기체(롤 관성 약 2.2e8)가 초당 26도² 밖에 못 돌아 목표 자세 오차가 평균 87도였다.
-- 사양 문장 → 시험: 상자 근사 관성(평행축·회전·주축) · 한도는 질량·관성에 비례하고 하한을 지킨다 · B-2 급 관성에서 폭격기 명령 롤 각가속도를 여유 있게 낸다 ·
--   폭격기 반응 속도로 본 자세 지연 예산(Studio 실측 비례식, 5도 이하) · 가벼운 회색 기본 전투기는 예전 고정값(하한) 그대로이고 무거운 장비 전투기도 전투기 롤에 충분하다.
return function(t)
	local expect = t.expect
	local AircraftDrive = t.load("shared/Logic/AircraftDrive")
	local Aircraft = t.load("shared/Config/Aircraft")

	local CLIENT = Aircraft.Client
	local BOMBER = Aircraft.Bomber
	local GRAVITY = 196.2 -- workspace.Gravity 기본값(studs/초²)
	local B2_ROLL_INERTIA = 2.2e8 -- Studio 측정값(Eq_Bomber_15 롤 축)
	local OLD_FIXED = 1e8 -- 예전 고정 MaxForce·MaxTorque

	local function vec(x, y, z)
		return { x = x, y = y, z = z }
	end

	local function box(mass, sx, sy, sz, ox, oy, oz, axes)
		local part = { Mass = mass, Size = vec(sx, sy, sz), Offset = vec(ox or 0, oy or 0, oz or 0) }
		if axes then
			part.X, part.Y, part.Z = axes[1], axes[2], axes[3]
		end
		return part
	end

	-- 명령 롤 각가속도(라디안/초²): 목표 롤 각속도를 AlignOrientation 이 1/Responsiveness 초 안에 따라가려면 필요한 값.
	-- responsiveness 를 주지 않으면 전투기·헬기 값(Client.AlignResponsiveness), 폭격기는 Bomber.AlignResponsiveness 를 넘긴다.
	local function rollDemand(rateDegrees, responsiveness: number?)
		return math.rad(rateDegrees) * (responsiveness or CLIENT.AlignResponsiveness)
	end

	t.describe("massProperties(상자 근사 관성)", function()
		t.test("원점의 상자 하나: 질량·중심·축 관성 m(b²+c²)/12, 주축은 큰 것부터", function()
			local props = AircraftDrive.massProperties({ box(1200, 6, 2, 10) })
			expect(props.Mass).toBe(1200)
			expect(props.Center).toEqual(vec(0, 0, 0))
			expect(props.Moments.x).toBeNear(1200 * (2 ^ 2 + 10 ^ 2) / 12, 1e-6)
			expect(props.Moments.y).toBeNear(1200 * (6 ^ 2 + 10 ^ 2) / 12, 1e-6)
			expect(props.Moments.z).toBeNear(1200 * (6 ^ 2 + 2 ^ 2) / 12, 1e-6)
			expect(props.Principal[1]).toBeNear(props.Moments.y, 1e-6)
			expect(props.Principal[2]).toBeNear(props.Moments.x, 1e-6)
			expect(props.Principal[3]).toBeNear(props.Moments.z, 1e-6)
			expect(props.Max).toBe(props.Principal[1])
		end)

		t.test("떨어진 파트: 질량 중심 둘레로 평행축(m·d²)을 더한다", function()
			-- 같은 질량 두 점(크기 0)이 x = ±10 에: 중심 0, y·z 축 관성 = 2·m·10², x 축 0
			local props = AircraftDrive.massProperties({ box(50, 0, 0, 0, 10, 0, 0), box(50, 0, 0, 0, -10, 0, 0) })
			expect(props.Center).toEqual(vec(0, 0, 0))
			expect(props.Moments.x).toBeNear(0, 1e-9)
			expect(props.Moments.y).toBeNear(2 * 50 * 100, 1e-9)
			expect(props.Moments.z).toBeNear(2 * 50 * 100, 1e-9)
			-- 질량이 다르면 중심이 무거운 쪽으로 간다(루트 축 기준)
			local uneven = AircraftDrive.massProperties({ box(300, 0, 0, 0, 0, 0, 0), box(100, 0, 0, 0, 0, 4, -8) })
			expect(uneven.Center.y).toBeNear(1, 1e-12)
			expect(uneven.Center.z).toBeNear(-2, 1e-12)
			expect(uneven.Moments.x).toBeNear(300 * (1 + 4) + 100 * (9 + 36), 1e-9)
		end)

		t.test(
			"돌아간 파트: 파트 축을 루트 축으로 돌린다(요 90도면 x·z 관성이 바뀐다, 축 부호는 무관)",
			function()
				local straight = AircraftDrive.massProperties({ box(10, 2, 1, 8) })
				local turned = AircraftDrive.massProperties({
					box(10, 2, 1, 8, 0, 0, 0, { vec(0, 0, -1), vec(0, 1, 0), vec(1, 0, 0) }),
				})
				expect(turned.Moments.x).toBeNear(straight.Moments.z, 1e-9)
				expect(turned.Moments.z).toBeNear(straight.Moments.x, 1e-9)
				expect(turned.Moments.y).toBeNear(straight.Moments.y, 1e-9)
				local flipped = AircraftDrive.massProperties({
					box(10, 2, 1, 8, 0, 0, 0, { vec(0, 0, 1), vec(0, -1, 0), vec(-1, 0, 0) }),
				})
				expect(flipped.Moments).toEqual(turned.Moments)
			end
		)

		t.test(
			"곱관성이 있으면 주축 관성은 텐서 고유값이고, 전체를 돌려도 주축 관성은 같다",
			function()
				-- 두 점 (d, d, 0)·(-d, -d, 0): xy 블록 [[2, -2], [-2, 2]]·m·d² → 고유값 4·m·d², 0. z 축 4·m·d²
				local m, d = 25, 3
				local diagonal = AircraftDrive.massProperties({ box(m, 0, 0, 0, d, d, 0), box(m, 0, 0, 0, -d, -d, 0) })
				expect(diagonal.Moments.x).toBeNear(2 * m * d * d, 1e-9)
				expect(diagonal.Principal[1]).toBeNear(4 * m * d * d, 1e-9)
				expect(diagonal.Principal[2]).toBeNear(4 * m * d * d, 1e-9)
				expect(diagonal.Principal[3]).toBeNear(0, 1e-9)
				-- 날개·동체·꼬리 세 상자를 임의 축으로 돌려도 주축 관성은 같다(트레이스·고유값 불변)
				local parts = { box(4000, 40, 1, 8), box(2500, 4, 3, 30, 0, 0.5, 2), box(300, 1, 6, 4, 0, 4, 14) }
				local base = AircraftDrive.massProperties(parts)
				local c, s = math.cos(0.7), math.sin(0.7)
				local function rotate(p) -- x 축 둘레 0.7 라디안
					return vec(p.x, c * p.y - s * p.z, s * p.y + c * p.z)
				end
				local rotated = {}
				for _, part in parts do
					table.insert(rotated, {
						Mass = part.Mass,
						Size = part.Size,
						Offset = rotate(part.Offset),
						X = rotate(vec(1, 0, 0)),
						Y = rotate(vec(0, 1, 0)),
						Z = rotate(vec(0, 0, 1)),
					})
				end
				local turned = AircraftDrive.massProperties(rotated)
				for index = 1, 3 do
					expect(turned.Principal[index]).toBeNear(base.Principal[index], base.Max * 1e-9)
				end
				expect(turned.Principal[1] >= turned.Principal[2] and turned.Principal[2] >= turned.Principal[3]).toBe(
					true
				)
			end
		)

		t.test(
			"질량이 유한한 양수가 아니거나 크기·위치가 없는 항목은 빼고, 남는 것이 없으면 전부 0",
			function()
				local props = AircraftDrive.massProperties({
					box(100, 2, 2, 2),
					box(0 / 0, 2, 2, 2),
					box(-5, 2, 2, 2),
					box(math.huge, 2, 2, 2),
					{ Mass = 10, Offset = vec(0, 0, 0) },
					{ Mass = 10, Size = vec(1, 1, 1) },
				})
				expect(props.Mass).toBe(100)
				expect(props.Max).toBeNear(100 * 8 / 12, 1e-9)
				local empty = AircraftDrive.massProperties({})
				expect(empty.Mass).toBe(0)
				expect(empty.Max).toBe(0)
				expect(empty.Principal).toEqual({ 0, 0, 0 })
				expect(AircraftDrive.massProperties(nil).Max).toBe(0)
			end
		)
	end)

	t.describe("constraintLimits(질량·관성 비례 + 하한)", function()
		t.test(
			"한도는 질량·관성에 비례하고 하한(VelocityMaxForce·AlignMaxTorque) 아래로 내려가지 않는다",
			function()
				local force, torque = AircraftDrive.constraintLimits(CLIENT, 3e5, 4e8)
				expect(force).toBe(3e5 * CLIENT.ForcePerMass)
				expect(torque).toBe(4e8 * CLIENT.TorquePerInertia)
				local twiceForce, twiceTorque = AircraftDrive.constraintLimits(CLIENT, 6e5, 8e8)
				expect(twiceForce).toBe(2 * force)
				expect(twiceTorque).toBe(2 * torque)
				for _, bad in { 0, -5, 0 / 0, math.huge, "<nil>" } do
					local value = if bad == "<nil>" then nil else bad
					local floorForce, floorTorque = AircraftDrive.constraintLimits(CLIENT, value, value)
					expect(floorForce).toBe(CLIENT.VelocityMaxForce)
					expect(floorTorque).toBe(CLIENT.AlignMaxTorque)
				end
				local small, smallTorque = AircraftDrive.constraintLimits(CLIENT, 10, 10)
				expect(small).toBe(CLIENT.VelocityMaxForce)
				expect(smallTorque).toBe(CLIENT.AlignMaxTorque)
			end
		)

		t.test("설정 키가 없으면 오류", function()
			local broken = table.clone(CLIENT)
			broken.TorquePerInertia = nil
			expect(function()
				AircraftDrive.constraintLimits(broken, 1, 1)
			end).toThrow("TorquePerInertia")
		end)

		t.test(
			"B-2 급 관성(롤 2.2e8)에서 낼 수 있는 롤 각가속도가 폭격기 명령 롤 각가속도의 2배 이상(예전 1e8 고정으로는 모자랐다)",
			function()
				-- 날개폭 149 × 높이 13.6 × 길이 61 상자, 질량 1.1e5: 롤(z) 관성 약 2.1e8
				local wing = AircraftDrive.massProperties({ box(1.1e5, 149, 13.6, 61) })
				expect(wing.Moments.z).toBeNear(B2_ROLL_INERTIA, 0.1 * B2_ROLL_INERTIA)
				local _, torque = AircraftDrive.constraintLimits(CLIENT, wing.Mass, wing.Max)
				local _, measuredTorque = AircraftDrive.constraintLimits(CLIENT, 1.07e5, B2_ROLL_INERTIA)
				local demand = math.max(
					rollDemand(BOMBER.RollRate, BOMBER.AlignResponsiveness),
					rollDemand(BOMBER.LevelRate, BOMBER.AlignResponsiveness)
				)
				expect(torque / wing.Moments.z).toBeGreaterThanOrEqual(2 * demand)
				expect(measuredTorque / B2_ROLL_INERTIA).toBeGreaterThanOrEqual(2 * demand)
				expect(OLD_FIXED / B2_ROLL_INERTIA).toBeLessThan(demand) -- 측정된 문제: 26도/초² < 명령
				-- 45도 기울임을 RollRate 로 가는 동안 필요한 시간보다 가속 시간이 훨씬 짧다(목표를 따라간다)
				local accelerationTime = math.rad(BOMBER.RollRate) / (measuredTorque / B2_ROLL_INERTIA)
				expect(accelerationTime).toBeLessThan(0.25 * BOMBER.MaxBank / BOMBER.RollRate)
			end
		)

		t.test(
			"폭격기 자세 지연 예산(Studio 실측 비례식): 롤·방위·기수 키를 한꺼번에 눌러도 목표/실제 자세 차이 5도 이하",
			function()
				-- 2026-11-17 Studio 측정(docs/BOMBER_FLIGHT.md §6): 롤 30도/초 + 기울임 선회 25도/초(합성 39.05도/초) 장면의 최대 자세 차이가
				-- Responsiveness 18 → 7.94도, 45 → 3.03~3.22도(폭격기 4종)였다. 차이 × Responsiveness ÷ 합성 각속도 = 3.66~3.71 로 일정하므로
				-- 차이 ≈ K × 목표 각속도 ÷ Responsiveness 로 보고, 두 측정을 모두 덮는 K 로 최악의 키 조합을 잰다(엔진을 흉내 내지 않는 설정 예산 시험).
				local K = 3.75
				local MEASURED_RATE = math.sqrt(30 ^ 2 + 25 ^ 2) -- 측정 장면의 명령 각속도(도/초): 그때의 RollRate·BankTurnRate
				for _, sample in { { 18, 7.94 }, { 45, 3.22 } } do
					expect(K * MEASURED_RATE / sample[1]).toBeGreaterThanOrEqual(sample[2]) -- K 는 측정값을 덮는다(보수적)
				end
				local Vehicles = t.load("shared/Data/Vehicles")
				local qeTurn = 0 -- 폭격기와 그 장비 중 가장 빠른 Q/E 수평 회전(도/초)
				for id, stats in Aircraft.Stats do
					local info = Vehicles.Info[id]
					if info and BOMBER.Bases[info.EquipmentBase or id] then
						qeTurn = math.max(qeTurn, stats.TurnRate * Aircraft.Fighter.YawRateMultiplier)
					end
				end
				expect(qeTurn > 0).toBe(true)
				local roll = math.max(BOMBER.RollRate, BOMBER.LevelRate)
				local heading = BOMBER.BankTurnRate + qeTurn
				local pitch = math.max(BOMBER.PitchRate, BOMBER.PitchLevelRate)
				local omega = math.sqrt(roll ^ 2 + heading ^ 2 + pitch ^ 2)
				expect(K * omega / BOMBER.AlignResponsiveness).toBeLessThanOrEqual(5)
				-- 터치 폭격기(D-372)는 Q/E 수평 회전이 없어(aircraftdrive_bomber 의 '스틱 좌우 = A/D' 시험) 이 최악 조합 안에 들고,
				-- 같은 반응 속도를 쓰는지는 client_aircraft_bomber_sim 의 터치 반응 속도 시험이 고정한다.
			end
		)

		t.test("힘 한도: 무거운 폭격기도 중력 + 급기동을 2배 넘게 낸다", function()
			local force = AircraftDrive.constraintLimits(CLIENT, 1.07e5, 0)
			local need = 0
			for id, stats in Aircraft.Stats do
				local turn = AircraftDrive.dynamics(t.load("shared/Data/Vehicles").Info[id].FlightModel, stats).TurnRate
				need = math.max(need, GRAVITY + stats.MaxSpeed * turn)
			end
			expect(force / 1.07e5).toBeGreaterThanOrEqual(2 * need)
			expect(CLIENT.ForcePerMass).toBeGreaterThanOrEqual(2 * need)
		end)

		t.test(
			"가벼운 회색 기본 전투기는 예전 고정값(하한) 그대로이고, 하한을 넘는 무거운 장비 전투기도 전투기 롤을 따라간다",
			function()
				local fighter =
					AircraftDrive.massProperties({ box(4000, 16.5, 3, 23.5), box(600, 16, 0.5, 5, 0, 0, 2) })
				local force, torque = AircraftDrive.constraintLimits(CLIENT, fighter.Mass, fighter.Max)
				expect(force).toBe(OLD_FIXED)
				expect(torque).toBe(OLD_FIXED)
				expect(CLIENT.VelocityMaxForce).toBe(OLD_FIXED)
				expect(CLIENT.AlignMaxTorque).toBe(OLD_FIXED)
				local fighterRoll = Aircraft.Stats.Mil_Fighter_T1.RollRate
				expect(torque / fighter.Max).toBeGreaterThanOrEqual(2 * rollDemand(fighterRoll))
				-- 하한을 넘는 무거운 전투기도 계수만으로 전투기 롤을 따라간다
				expect(CLIENT.TorquePerInertia).toBeGreaterThanOrEqual(2 * rollDemand(fighterRoll))
			end
		)
	end)
end
