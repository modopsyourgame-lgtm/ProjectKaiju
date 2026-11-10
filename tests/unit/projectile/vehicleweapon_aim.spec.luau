--!nonstrict
-- 6b단계 projectile-logic: Logic/VehicleWeapon 각도 규약·포탑 가동 범위 자르기(clampAim)·포구 위치·각도 접근(approachAngle)·angleChanged.
-- 사양 연결: "서버 권한" — 서버가 포탑 가동 범위(차체 대비 방위·고각 한계)로 조준 방향을 자른 뒤 투사체를 만든다. 한계는 Config.VehicleWeapons[ID].Mount 에서 읽는다. 계약: docs/stages/stage-6b.md §3.2·§9.2.
return function(t)
	local expect = t.expect
	local VehicleWeapon = t.load("shared/Logic/VehicleWeapon")
	local VehicleWeapons = t.load("shared/Config/VehicleWeapons")

	local TANK = VehicleWeapons.VWpn_TankCannon_T1.Mount -- 방위 전방위(폭 360), 고각 제한
	local MISSILE = VehicleWeapons.VWpn_Missile_T1.Mount -- 방위·고각 모두 제한

	local function near(a, b, epsilon)
		return math.abs(a - b) <= (epsilon or 1e-9)
	end

	local function unit(v)
		return near(math.sqrt(v.x ^ 2 + v.y ^ 2 + v.z ^ 2), 1, 1e-9)
	end

	local function mountWith(overrides)
		local mount =
			{ PivotOffset = { 0, 2, -1 }, MuzzleLength = 6, YawMin = -60, YawMax = 60, PitchMin = -5, PitchMax = 40 }
		for key, value in overrides or {} do
			mount[key] = value
		end
		return mount
	end

	-- 차체 로컬 방향(방위 yaw, 고각 pitch)
	local function dirAt(yaw, pitch)
		return VehicleWeapon.dirOf(yaw, pitch)
	end

	t.describe("각도 규약: yaw 0 = 앞(-Z)·양수 = 오른쪽(+X), pitch 양수 = 위", function()
		t.test("앞·오른쪽·뒤·왼쪽·위·아래 방향의 각도", function()
			local cases = {
				{ { x = 0, y = 0, z = -1 }, 0, 0 },
				{ { x = 1, y = 0, z = 0 }, 90, 0 },
				{ { x = 0, y = 0, z = 1 }, 180, 0 },
				{ { x = -1, y = 0, z = 0 }, -90, 0 },
				{ { x = 0, y = 1, z = 0 }, 0, 90 },
				{ { x = 0, y = -1, z = 0 }, 0, -90 },
			}
			for _, case in cases do
				local yaw, pitch = VehicleWeapon.anglesOf(case[1])
				expect(near(yaw, case[2], 1e-9)).toBe(true)
				expect(near(pitch, case[3], 1e-9)).toBe(true)
			end
		end)

		t.test(
			"뒤쪽은 -180 이 아니라 180 이다(범위는 -180 초과 180 이하) — 음의 0 성분도 같다",
			function()
				local yaw = VehicleWeapon.anglesOf({ x = -0, y = 0, z = 1 })
				expect(yaw).toBe(180)
				local yawPositiveZero = VehicleWeapon.anglesOf({ x = 0, y = 0, z = 1 })
				expect(yawPositiveZero).toBe(180)
			end
		)

		t.test("anglesOf 와 dirOf 는 서로 역이다(수직 ±90 에서는 yaw = 0)", function()
			for yaw = -170, 180, 25 do
				for pitch = -80, 80, 20 do
					local dir = dirAt(yaw, pitch)
					expect(unit(dir)).toBe(true)
					local backYaw, backPitch = VehicleWeapon.anglesOf(dir)
					expect(near(backYaw, yaw, 1e-7)).toBe(true)
					expect(near(backPitch, pitch, 1e-7)).toBe(true)
				end
			end
			local verticalYaw, verticalPitch = VehicleWeapon.anglesOf(dirAt(123, 90))
			expect(verticalYaw).toBe(0)
			expect(near(verticalPitch, 90, 1e-6)).toBe(true)
		end)

		t.test("normalizeYaw 는 (-180, 180] 로 정규화한다(경계 포함)", function()
			for _, case in
				{
					{ 0, 0 },
					{ 180, 180 },
					{ -180, 180 },
					{ 181, -179 },
					{ -181, 179 },
					{ 360, 0 },
					{ 540, 180 },
					{ -540, 180 },
					{ 725, 5 },
					{ -10, -10 },
				}
			do
				expect(near(VehicleWeapon.normalizeYaw(case[1]), case[2], 1e-9)).toBe(true)
			end
			expect(VehicleWeapon.normalizeYaw(0 / 0)).toBe(0)
			expect(VehicleWeapon.normalizeYaw(math.huge)).toBe(0)
		end)
	end)

	t.describe("clampAim: 포탑 가동 범위 안으로 자르기", function()
		t.test(
			"범위 안의 방향은 자르지 않는다(Clamped = false, Dir 은 정규화한 입력 그대로)",
			function()
				local mount = mountWith()
				local aim = VehicleWeapon.clampAim(mount, { x = 0.3, y = 0.1, z = -0.9 })
				expect(aim.Clamped).toBe(false)
				local length = math.sqrt(0.09 + 0.01 + 0.81)
				expect(
					near(aim.Dir.x, 0.3 / length) and near(aim.Dir.y, 0.1 / length) and near(aim.Dir.z, -0.9 / length)
				).toBe(true)
				local yaw, pitch = VehicleWeapon.anglesOf(aim.Dir)
				expect(near(aim.Yaw, yaw) and near(aim.Pitch, pitch)).toBe(true)
			end
		)

		t.test("길이가 달라도 방향이 같으면 같은 결과이고 Dir 은 항상 단위 벡터다", function()
			local mount = mountWith()
			local small = VehicleWeapon.clampAim(mount, { x = 0.001, y = 0, z = -0.002 })
			local large = VehicleWeapon.clampAim(mount, { x = 500, y = 0, z = -1000 })
			expect(unit(small.Dir) and unit(large.Dir)).toBe(true)
			expect(near(small.Yaw, large.Yaw, 1e-9)).toBe(true)
		end)

		t.test(
			"방위가 오른쪽 한계를 넘으면 YawMax 로, 왼쪽 한계를 넘으면 YawMin 으로 자른다",
			function()
				local mount = mountWith()
				local right = VehicleWeapon.clampAim(mount, dirAt(100, 0))
				expect(right.Clamped).toBe(true)
				expect(near(right.Yaw, 60, 1e-9)).toBe(true)
				local yaw = VehicleWeapon.anglesOf(right.Dir)
				expect(near(yaw, 60, 1e-9)).toBe(true)
				local left = VehicleWeapon.clampAim(mount, dirAt(-100, 0))
				expect(left.Clamped).toBe(true)
				expect(near(left.Yaw, -60, 1e-9)).toBe(true)
			end
		)

		t.test(
			"범위 밖이면 가까운 쪽 끝으로: 뒤쪽 가까운 쪽(170° → 오른쪽 끝, -170° → 왼쪽 끝)·정반대(180°)는 YawMax",
			function()
				local mount = mountWith()
				expect(near(VehicleWeapon.clampAim(mount, dirAt(170, 0)).Yaw, 60, 1e-9)).toBe(true)
				expect(near(VehicleWeapon.clampAim(mount, dirAt(-170, 0)).Yaw, -60, 1e-9)).toBe(true)
				expect(near(VehicleWeapon.clampAim(mount, dirAt(180, 0)).Yaw, 60, 1e-9)).toBe(true)
				-- 한계가 비대칭이면 정반대가 아니라 실제로 더 가까운 끝으로 간다
				local asymmetric = mountWith({ YawMin = -30, YawMax = 90 })
				expect(near(VehicleWeapon.clampAim(asymmetric, dirAt(-140, 0)).Yaw, -30, 1e-9)).toBe(true)
				expect(near(VehicleWeapon.clampAim(asymmetric, dirAt(150, 0)).Yaw, 90, 1e-9)).toBe(true)
			end
		)

		t.test("고각을 PitchMin·PitchMax 로 자른다(방위는 그대로 유지)", function()
			local mount = mountWith()
			local high = VehicleWeapon.clampAim(mount, dirAt(30, 70))
			expect(high.Clamped).toBe(true)
			expect(near(high.Pitch, 40, 1e-9)).toBe(true)
			expect(near(high.Yaw, 30, 1e-7)).toBe(true)
			local low = VehicleWeapon.clampAim(mount, dirAt(-20, -45))
			expect(low.Clamped).toBe(true)
			expect(near(low.Pitch, -5, 1e-9)).toBe(true)
			expect(near(low.Yaw, -20, 1e-7)).toBe(true)
		end)

		t.test("방위와 고각이 함께 넘으면 둘 다 자른다", function()
			local aim = VehicleWeapon.clampAim(mountWith(), dirAt(120, 60))
			expect(aim.Clamped).toBe(true)
			expect(near(aim.Yaw, 60, 1e-9) and near(aim.Pitch, 40, 1e-9)).toBe(true)
			expect(unit(aim.Dir)).toBe(true)
		end)

		t.test(
			"YawMax - YawMin 이 360 이상이면 방위 제한이 없다(전방위 — 어느 방위도 Clamped 가 아니다)",
			function()
				for yaw = -180, 180, 15 do
					local aim = VehicleWeapon.clampAim(TANK, dirAt(yaw, 10))
					expect(aim.Clamped).toBe(false)
				end
				-- 폭이 360 미만이면 제한이 생긴다(경계)
				local almost = mountWith({ YawMin = -179, YawMax = 179, PitchMin = -90, PitchMax = 90 })
				local cut = VehicleWeapon.clampAim(almost, dirAt(180, 0))
				expect(cut.Clamped).toBe(true) -- 뒤쪽 1° 틈은 막힌다
				expect(near(cut.Yaw, 179, 1e-9)).toBe(true)
				expect(VehicleWeapon.clampAim(almost, dirAt(178, 0)).Clamped).toBe(false)
			end
		)

		t.test(
			"한계 위의 방향은 자르지 않는다 — 부동소수 오차로 Clamped 거짓 양성이 나오지 않는다",
			function()
				local mount = mountWith()
				for _, pair in { { 60, 40 }, { -60, -5 }, { 60, -5 }, { -60, 40 }, { 0, 0 } } do
					local aim = VehicleWeapon.clampAim(mount, dirAt(pair[1], pair[2]))
					expect(aim.Clamped).toBe(false)
				end
				-- 실제 설정 한계 위에서도
				for _, mountCfg in { TANK, MISSILE } do
					for _, yaw in { mountCfg.YawMin, mountCfg.YawMax } do
						for _, pitch in { mountCfg.PitchMin, mountCfg.PitchMax } do
							expect(VehicleWeapon.clampAim(mountCfg, dirAt(yaw, pitch)).Clamped).toBe(false)
						end
					end
				end
			end
		)

		t.test("한계를 아주 조금(1e-6 도) 넘으면 Clamped = true", function()
			local aim = VehicleWeapon.clampAim(mountWith(), dirAt(60 + 1e-6, 0))
			expect(aim.Clamped).toBe(true)
			local pitchAim = VehicleWeapon.clampAim(mountWith(), dirAt(0, 40 + 1e-6))
			expect(pitchAim.Clamped).toBe(true)
		end)

		t.test(
			"아무 방향을 넣어도 결과는 한계 안의 단위 벡터다(실제 두 무기 설정, 구면 훑기)",
			function()
				for _, mount in { TANK, MISSILE } do
					for yaw = -180, 180, 20 do
						for pitch = -90, 90, 15 do
							local aim = VehicleWeapon.clampAim(mount, dirAt(yaw, pitch))
							expect(unit(aim.Dir)).toBe(true)
							local outYaw, outPitch = VehicleWeapon.anglesOf(aim.Dir)
							expect(outPitch >= mount.PitchMin - 1e-7 and outPitch <= mount.PitchMax + 1e-7).toBe(true)
							if mount.YawMax - mount.YawMin < 360 and math.abs(outPitch) < 89 then
								expect(outYaw >= mount.YawMin - 1e-7 and outYaw <= mount.YawMax + 1e-7).toBe(true)
							end
						end
					end
				end
			end
		)

		t.test(
			"미사일 발사대의 앞쪽 부채꼴 밖(뒤쪽)을 겨누면 잘려 Clamped 이고, 전차 포는 뒤쪽도 그대로다",
			function()
				local back = { x = 0, y = 0.2, z = 1 }
				expect(VehicleWeapon.clampAim(MISSILE, back).Clamped).toBe(true)
				expect(VehicleWeapon.clampAim(TANK, back).Clamped).toBe(false)
			end
		)

		t.test("0 벡터·NaN·무한대·표가 아닌 값은 nil", function()
			local mount = mountWith()
			expect(VehicleWeapon.clampAim(mount, { x = 0, y = 0, z = 0 })).toBeNil()
			expect(VehicleWeapon.clampAim(mount, { x = 0 / 0, y = 0, z = -1 })).toBeNil()
			expect(VehicleWeapon.clampAim(mount, { x = math.huge, y = 0, z = -1 })).toBeNil()
			expect(VehicleWeapon.clampAim(mount, nil)).toBeNil()
			expect(VehicleWeapon.clampAim(mount, { x = 1, y = 0 })).toBeNil()
		end)

		t.test("설정 오류(YawMin > YawMax·PitchMin > PitchMax·비유한)는 error", function()
			local dir = { x = 0, y = 0, z = -1 }
			for _, bad in
				{
					mountWith({ YawMin = 10, YawMax = -10 }),
					mountWith({ PitchMin = 10, PitchMax = -10 }),
					mountWith({ YawMin = 0 / 0 }),
					mountWith({ PitchMax = math.huge }),
				}
			do
				expect(function()
					VehicleWeapon.clampAim(bad, dir)
				end).toThrow()
			end
		end)

		t.test("입력 방향 표를 바꾸지 않는다", function()
			local dir = { x = 5, y = 0, z = 5 }
			VehicleWeapon.clampAim(mountWith(), dir)
			expect(dir).toEqual({ x = 5, y = 0, z = 5 })
		end)
	end)

	t.describe("muzzleLocal: 포구 = 회전축 + 방향 × 포구 길이", function()
		t.test("방향이 앞이면 회전축 앞쪽, 위로 들면 위쪽으로 포구 길이만큼 간다", function()
			local mount = mountWith()
			local forward = VehicleWeapon.muzzleLocal(mount, { x = 0, y = 0, z = -1 })
			expect(forward).toEqual({ x = 0, y = 2, z = -7 })
			local up = VehicleWeapon.muzzleLocal(mount, { x = 0, y = 1, z = 0 })
			expect(up).toEqual({ x = 0, y = 8, z = -1 })
			local right = VehicleWeapon.muzzleLocal(mount, { x = 1, y = 0, z = 0 })
			expect(right).toEqual({ x = 6, y = 2, z = -1 })
		end)

		t.test("실제 전차 포 설정: 포구는 회전축에서 MuzzleLength 만큼 떨어져 있다", function()
			local dir = VehicleWeapon.clampAim(TANK, dirAt(40, 10)).Dir
			local muzzle = VehicleWeapon.muzzleLocal(TANK, dir)
			local pivot = TANK.PivotOffset
			local distance =
				math.sqrt((muzzle.x - pivot[1]) ^ 2 + (muzzle.y - pivot[2]) ^ 2 + (muzzle.z - pivot[3]) ^ 2)
			expect(near(distance, TANK.MuzzleLength, 1e-9)).toBe(true)
		end)
	end)

	t.describe("approachAngle: 방위 각도를 가장 짧은 호로 maxStep 씩 따라간다", function()
		t.test("목표가 가까우면(남은 호 <= maxStep) 목표로 정확히 간다(경계 포함)", function()
			expect(VehicleWeapon.approachAngle(10, 14, 5)).toBe(14)
			expect(VehicleWeapon.approachAngle(10, 15, 5)).toBe(15)
			expect(VehicleWeapon.approachAngle(10, 5, 5)).toBe(5)
		end)

		t.test("멀면 maxStep 만큼만 다가간다(양·음 방향)", function()
			expect(near(VehicleWeapon.approachAngle(0, 90, 10), 10)).toBe(true)
			expect(near(VehicleWeapon.approachAngle(0, -90, 10), -10)).toBe(true)
		end)

		t.test(
			"180° 경계를 가로지르는 최단 호로 간다(170 → -170 은 +방향, -170 → 170 은 -방향)",
			function()
				expect(near(VehicleWeapon.approachAngle(170, -170, 5), 175)).toBe(true)
				expect(near(VehicleWeapon.approachAngle(175, -170, 5), 180)).toBe(true)
				expect(near(VehicleWeapon.approachAngle(180, -170, 5), -175)).toBe(true) -- 경계를 넘으면 정규화
				expect(near(VehicleWeapon.approachAngle(-170, 170, 5), -175)).toBe(true)
				expect(near(VehicleWeapon.approachAngle(179, -179, 5), -179)).toBe(true) -- 남은 호 2 <= 5
			end
		)

		t.test("maxStep 이 0 이하이면 current 그대로, 목표 각도는 정규화해서 돌려준다", function()
			expect(VehicleWeapon.approachAngle(33, 90, 0)).toBe(33)
			expect(VehicleWeapon.approachAngle(33, 90, -3)).toBe(33)
			expect(near(VehicleWeapon.approachAngle(0, 370, 20), 10)).toBe(true)
		end)

		t.test(
			"같은 곳에서는 움직이지 않고, 충분히 반복하면 목표에 도달해 멈춘다",
			function()
				expect(VehicleWeapon.approachAngle(40, 40, 3)).toBe(40)
				local angle = -170
				for _ = 1, 100 do
					angle = VehicleWeapon.approachAngle(angle, 165, 7)
				end
				expect(angle).toBe(165)
			end
		)

		t.test("비정상 입력(NaN)은 오류 없이 current(비정상이면 0)를 돌려준다", function()
			expect(VehicleWeapon.approachAngle(20, 0 / 0, 5)).toBe(20)
			expect(VehicleWeapon.approachAngle(0 / 0, 20, 5)).toBe(0)
		end)
	end)

	t.describe("angleChanged: 방위 호 거리 > epsilon 이면 true(Attribute 재쓰기 억제)", function()
		t.test("경계: 차이가 epsilon 과 같으면 false, 넘으면 true", function()
			expect(VehicleWeapon.angleChanged(10, 10.5, 0.5)).toBe(false)
			expect(VehicleWeapon.angleChanged(10, 10.51, 0.5)).toBe(true)
			expect(VehicleWeapon.angleChanged(10.51, 10, 0.5)).toBe(true)
		end)

		t.test("180° 경계를 가로지르는 짧은 호로 잰다(179 와 -179 는 2° 차이)", function()
			expect(VehicleWeapon.angleChanged(179, -179, 0.5)).toBe(true)
			expect(VehicleWeapon.angleChanged(179, -179, 2.5)).toBe(false)
			expect(VehicleWeapon.angleChanged(180, -180, 0.001)).toBe(false)
		end)

		t.test("비정상 값은 바뀌었다고 보지 않는다(복제하지 않는다)", function()
			expect(VehicleWeapon.angleChanged(0 / 0, 10, 0.5)).toBe(false)
			expect(VehicleWeapon.angleChanged(10, math.huge, 0.5)).toBe(false)
		end)
	end)
end
