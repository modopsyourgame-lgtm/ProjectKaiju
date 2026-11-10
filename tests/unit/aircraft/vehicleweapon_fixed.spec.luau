--!nonstrict
-- 6c단계 air-logic: Logic/VehicleWeapon 의 고정 무기 조준 원뿔(clampFixed)·clamp 분기·무기 슬롯 순환(cycleSlot). 계약: docs/stages/stage-6c.md §3.5·§9.2, 결정 D-165.
-- 사양 연결: "서버 권한" — 항공 무장은 기체에 고정돼 있어 조준 방향을 원뿔(축 ± ConeHalfAngle) 안으로 서버가 자른 뒤 투사체를 만든다(조종으로 겨눈다). 6b 포탑 규칙(clampAim)은 그대로다.
return function(t)
	local expect = t.expect
	local VehicleWeapon = t.load("shared/Logic/VehicleWeapon")
	local VehicleWeapons = t.load("shared/Config/VehicleWeapons")
	local Names = t.load("shared/Names")

	local function near(a, b, epsilon)
		return math.abs(a - b) <= (epsilon or 1e-9)
	end

	-- 두 단위 벡터 사이 각도(도)
	local function angleBetween(a, b)
		local dot = math.clamp(a.x * b.x + a.y * b.y + a.z * b.z, -1, 1)
		return math.deg(math.acos(dot))
	end

	local function unit(v)
		return near(math.sqrt(v.x ^ 2 + v.y ^ 2 + v.z ^ 2), 1, 1e-9)
	end

	local function mountWith(overrides)
		local mount = {
			PivotOffset = { 0, 0, -3 },
			MuzzleLength = 5,
			YawMin = -30,
			YawMax = 30,
			PitchMin = -30,
			PitchMax = 30,
			ConeHalfAngle = 10,
			ConeAxisPitch = 0,
		}
		for key, value in overrides or {} do
			mount[key] = if value == "<nil>" then nil else value
		end
		return mount
	end

	local function axisOf(mount)
		return VehicleWeapon.dirOf(0, mount.ConeAxisPitch)
	end

	t.describe("clampFixed: 원뿔 안은 그대로, 밖은 원뿔 가장자리로", function()
		t.test(
			"축 방향·원뿔 안 방향은 잘리지 않고 Dir 은 정규화한 입력 그대로(삼각함수 왕복 오차 없음)",
			function()
				local mount = mountWith()
				local straight = VehicleWeapon.clampFixed(mount, { x = 0, y = 0, z = -4 }) -- 길이 4: 정규화
				expect(straight.Clamped).toBe(false)
				expect(straight.Dir).toEqual({ x = 0, y = 0, z = -1 })
				expect(near(straight.Yaw, 0) and near(straight.Pitch, 0)).toBe(true)
				local inside = VehicleWeapon.dirOf(7, 5) -- 축에서 약 8.6도
				local aim = VehicleWeapon.clampFixed(mount, inside)
				expect(aim.Clamped).toBe(false)
				expect(angleBetween(aim.Dir, inside)).toBeNear(0, 1e-6) -- 정규화 한 번(길이 1 에 가까운 입력은 사실상 그대로)
				expect(near(aim.Yaw, 7, 1e-9) and near(aim.Pitch, 5, 1e-9)).toBe(true)
			end
		)

		t.test(
			"경계: 축에서 정확히 ConeHalfAngle 인 방향은 안(거짓 양성 없음), 0.001도만 넘어도 잘림",
			function()
				for _, axisPitch in { 0, -12, 30, -90, 90 } do
					for _, half in { 6, 20, 90 } do
						local mount = mountWith({ ConeHalfAngle = half, ConeAxisPitch = axisPitch })
						-- 축에서 위쪽(고각 증가)으로 half 만큼 벌어진 방향(축이 수직이면 yaw 0 쪽으로)
						local edge =
							VehicleWeapon.dirOf(0, axisPitch + (if axisPitch + half <= 90 then half else -half))
						local aim = VehicleWeapon.clampFixed(mount, edge)
						expect(aim.Clamped).toBe(false)
						expect(angleBetween(aim.Dir, axisOf(mount))).toBeNear(half, 1e-6)
					end
				end
				local mount = mountWith({ ConeHalfAngle = 10 })
				local over = VehicleWeapon.clampFixed(mount, VehicleWeapon.dirOf(0, 10.001))
				expect(over.Clamped).toBe(true)
			end
		)

		t.test(
			"원뿔 밖은 축과 입력의 평면 안에서 축에서 정확히 ConeHalfAngle 만큼 벌어진 단위 방향으로 자른다",
			function()
				local mount = mountWith({ ConeHalfAngle = 10 })
				local right = VehicleWeapon.clampFixed(mount, { x = 1, y = 0, z = 0 }) -- 정면에서 90도 오른쪽
				expect(right.Clamped).toBe(true)
				expect(unit(right.Dir)).toBe(true)
				expect(near(right.Yaw, 10, 1e-9) and near(right.Pitch, 0, 1e-9)).toBe(true)
				local up = VehicleWeapon.clampFixed(mount, { x = 0, y = 1, z = 0 })
				expect(near(up.Pitch, 10, 1e-9) and near(up.Yaw, 0, 1e-9)).toBe(true)
				local behind = VehicleWeapon.clampFixed(mount, { x = 0, y = 0.3, z = 1 }) -- 뒤쪽 위
				expect(behind.Clamped).toBe(true)
				expect(angleBetween(behind.Dir, axisOf(mount))).toBeNear(10, 1e-9)
				expect(behind.Dir.y).toBeGreaterThan(0) -- 입력이 위쪽이므로 잘린 방향도 위쪽(평면 보존)
				expect(near(behind.Dir.x, 0, 1e-12)).toBe(true) -- 입력 x = 0 이라 평면 밖으로 새지 않는다
				-- 반환 Yaw·Pitch 는 Dir 의 anglesOf
				local yaw, pitch = VehicleWeapon.anglesOf(behind.Dir)
				expect(near(behind.Yaw, yaw) and near(behind.Pitch, pitch)).toBe(true)
			end
		)

		t.test(
			"방위·고각을 따로 자르지 않고 원뿔 하나로 자른다(대각선은 상자 안이어도 원뿔 밖이면 잘림)",
			function()
				local mount =
					mountWith({ ConeHalfAngle = 12, YawMin = -12, YawMax = 12, PitchMin = -12, PitchMax = 12 })
				local diagonal = VehicleWeapon.dirOf(10, 10) -- 상자(±12)에는 들어가지만 축에서 약 14도
				expect(VehicleWeapon.clampAim(mount, diagonal).Clamped).toBe(false) -- 포탑식 상자 자르기였다면 안
				local aim = VehicleWeapon.clampFixed(mount, diagonal)
				expect(aim.Clamped).toBe(true)
				expect(angleBetween(aim.Dir, axisOf(mount))).toBeNear(12, 1e-9)
				-- 자른 방향은 방위·고각이 같은 비율로 줄어든다(같은 쪽 대각선)
				expect(aim.Yaw).toBeGreaterThan(0)
				expect(aim.Pitch).toBeGreaterThan(0)
			end
		)

		t.test(
			"원뿔 축 기울임(ConeAxisPitch): 축 방향은 안, 정면은 기울임만큼 벗어난 각도로 판정",
			function()
				local mount = mountWith({ ConeHalfAngle = 20, ConeAxisPitch = -12 }) -- 아래로 기운 축
				expect(VehicleWeapon.clampFixed(mount, VehicleWeapon.dirOf(0, -12)).Clamped).toBe(false)
				expect(VehicleWeapon.clampFixed(mount, VehicleWeapon.dirOf(0, 0)).Clamped).toBe(false) -- 축에서 12도
				expect(VehicleWeapon.clampFixed(mount, VehicleWeapon.dirOf(0, 7)).Clamped).toBe(false) -- 19도
				local high = VehicleWeapon.clampFixed(mount, VehicleWeapon.dirOf(0, 20)) -- 32도 → 고각 8도(= -12 + 20)로
				expect(high.Clamped).toBe(true)
				expect(near(high.Pitch, 8, 1e-9)).toBe(true)
				local low = VehicleWeapon.clampFixed(mount, VehicleWeapon.dirOf(0, -60))
				expect(near(low.Pitch, -32, 1e-9)).toBe(true) -- -12 - 20
			end
		)

		t.test(
			"입력이 축의 정반대면 평면이 정해지지 않아 오른쪽(+X) 방향으로 옮긴다",
			function()
				for _, axisPitch in { 0, -12, 45 } do
					local mount = mountWith({ ConeHalfAngle = 10, ConeAxisPitch = axisPitch })
					local axis = axisOf(mount)
					local aim = VehicleWeapon.clampFixed(mount, { x = -axis.x, y = -axis.y, z = -axis.z })
					expect(aim.Clamped).toBe(true)
					expect(angleBetween(aim.Dir, axis)).toBeNear(10, 1e-9)
					expect(aim.Dir.x).toBeGreaterThan(0)
					expect(unit(aim.Dir)).toBe(true)
				end
			end
		)

		t.test(
			"입력이 비정상이면 nil(길이 0·NaN·무한·표 아님), 입력 표는 바뀌지 않는다",
			function()
				local mount = mountWith()
				for _, bad in
					{ { x = 0, y = 0, z = 0 }, { x = 0 / 0, y = 0, z = -1 }, { x = 0, y = math.huge, z = 0 }, 5, "x" }
				do
					expect(VehicleWeapon.clampFixed(mount, bad)).toBeNil()
				end
				expect(VehicleWeapon.clampFixed(mount, nil)).toBeNil()
				local input = { x = 1, y = 0, z = 0 }
				VehicleWeapon.clampFixed(mount, input)
				expect(input).toEqual({ x = 1, y = 0, z = 0 })
			end
		)

		t.test(
			"원뿔 설정이 없거나 범위 밖이면 설정 오류(포탑 무기 Mount 에는 쓸 수 없다)",
			function()
				local forward = { x = 0, y = 0, z = -1 }
				for _, overrides in
					{
						{ ConeHalfAngle = "<nil>" },
						{ ConeAxisPitch = "<nil>" },
						{ ConeHalfAngle = 0 },
						{ ConeHalfAngle = -5 },
						{ ConeHalfAngle = 90.5 },
						{ ConeAxisPitch = 91 },
						{ ConeAxisPitch = -91 },
						{ ConeHalfAngle = 0 / 0 },
						{ ConeAxisPitch = math.huge },
					}
				do
					expect(function()
						VehicleWeapon.clampFixed(mountWith(overrides), forward)
					end).toThrow("Cone")
				end
				expect(function()
					VehicleWeapon.clampFixed(VehicleWeapons.VWpn_TankCannon_T1.Mount, forward)
				end).toThrow("ConeHalfAngle")
			end
		)

		t.test(
			"실제 항공 무기 4종: 정면 발사는 항상 원뿔 안·정반대는 잘림·잘린 방향은 가장자리",
			function()
				for _, id in
					{
						Names.VehicleWeapon.AutoCannon,
						Names.VehicleWeapon.AirMissile,
						Names.VehicleWeapon.RocketPod,
						Names.VehicleWeapon.ChainGun,
					}
				do
					local mount = VehicleWeapons[id].Mount
					local axis = axisOf(mount)
					local aimAtAxis = VehicleWeapon.clampFixed(mount, axis)
					expect(aimAtAxis.Clamped).toBe(false)
					local reverse = VehicleWeapon.clampFixed(mount, { x = -axis.x, y = -axis.y, z = -axis.z })
					expect(reverse.Clamped).toBe(true)
					expect(angleBetween(reverse.Dir, axis)).toBeNear(mount.ConeHalfAngle, 1e-9)
					local sideways = VehicleWeapon.clampFixed(mount, { x = 1, y = 0, z = 0 })
					expect(angleBetween(sideways.Dir, axis)).toBeNear(mount.ConeHalfAngle, 1e-9)
				end
			end
		)
	end)

	t.describe("clamp: 포탑 무기는 clampAim, 고정 무기는 clampFixed", function()
		t.test("turret 값으로 분기한다(같은 Mount·같은 방향에서 결과가 다르다)", function()
			-- 상자(방위 ±30·고각 ±30)는 넓고 원뿔(10도)은 좁다
			local mount = mountWith()
			local dir = VehicleWeapon.dirOf(20, 0)
			local turret = VehicleWeapon.clamp(true, mount, dir)
			local fixed = VehicleWeapon.clamp(false, mount, dir)
			expect(turret.Clamped).toBe(false)
			expect(fixed.Clamped).toBe(true)
			expect(turret).toEqual(VehicleWeapon.clampAim(mount, dir))
			expect(fixed).toEqual(VehicleWeapon.clampFixed(mount, dir))
		end)

		t.test(
			"포탑 무기(전차 포)의 clamp 는 6b clampAim 과 같고 원뿔 키가 없어도 오류가 아니다",
			function()
				local mount = VehicleWeapons.VWpn_TankCannon_T1.Mount
				local dir = VehicleWeapon.dirOf(170, 80)
				expect(VehicleWeapon.clamp(true, mount, dir)).toEqual(VehicleWeapon.clampAim(mount, dir))
				expect(VehicleWeapon.clamp(true, mount, { x = 0, y = 0, z = 0 })).toBeNil()
			end
		)

		t.test("turret 가 true 가 아니면(false·nil) 고정 무기로 본다", function()
			local mount = mountWith()
			local dir = VehicleWeapon.dirOf(25, 0)
			expect(VehicleWeapon.clamp(false, mount, dir).Clamped).toBe(true)
			expect(VehicleWeapon.clamp(nil, mount, dir).Clamped).toBe(true)
		end)
	end)

	t.describe("cycleSlot: 슬롯을 한 바퀴 돌린다", function()
		t.test("count 2: 1 → 2 → 1(다음), 1 → 2(이전)", function()
			expect(VehicleWeapon.cycleSlot(2, 1, 1)).toBe(2)
			expect(VehicleWeapon.cycleSlot(2, 2, 1)).toBe(1)
			expect(VehicleWeapon.cycleSlot(2, 1, -1)).toBe(2)
			expect(VehicleWeapon.cycleSlot(2, 2, -1)).toBe(1)
		end)

		t.test("count 3: 다음·이전이 1~count 를 한 바퀴 돈다", function()
			expect(VehicleWeapon.cycleSlot(3, 1, 1)).toBe(2)
			expect(VehicleWeapon.cycleSlot(3, 2, 1)).toBe(3)
			expect(VehicleWeapon.cycleSlot(3, 3, 1)).toBe(1)
			expect(VehicleWeapon.cycleSlot(3, 1, -1)).toBe(3)
			expect(VehicleWeapon.cycleSlot(3, 3, -1)).toBe(2)
			expect(VehicleWeapon.cycleSlot(3, 2, 2)).toBe(1)
			expect(VehicleWeapon.cycleSlot(3, 2, 0)).toBe(2)
		end)

		t.test("count 가 1 이하(0·음수·1)·비유한이면 항상 1", function()
			for _, count in { 1, 0, -2, 0 / 0, math.huge } do
				for _, step in { 1, -1 } do
					expect(VehicleWeapon.cycleSlot(count, 1, step)).toBe(1)
				end
			end
			expect(VehicleWeapon.cycleSlot(1, 5, 1)).toBe(1)
		end)

		t.test(
			"current 가 범위 밖·정수 아님·비유한이면 1 로 보고, step 이 정수가 아니면 +1",
			function()
				expect(VehicleWeapon.cycleSlot(2, 0, 1)).toBe(2) -- 1 로 보고 한 칸
				expect(VehicleWeapon.cycleSlot(2, 7, 1)).toBe(2)
				expect(VehicleWeapon.cycleSlot(3, 1.5, 1)).toBe(2)
				expect(VehicleWeapon.cycleSlot(3, 0 / 0, 1)).toBe(2)
				expect(VehicleWeapon.cycleSlot(3, 2, 0.5)).toBe(3)
				expect(VehicleWeapon.cycleSlot(3, 2, 0 / 0)).toBe(3)
				expect(VehicleWeapon.cycleSlot(3, 2, math.huge)).toBe(3)
				expect(VehicleWeapon.cycleSlot(2.9, 1, 1)).toBe(2) -- count 는 내림
			end
		)
	end)
end
