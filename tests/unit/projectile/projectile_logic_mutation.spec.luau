--!nonstrict
-- 6b단계 projectile-logic 변이 시험(계약 §9.2): 핵심 줄을 일부러 망가뜨린 사본(tests/support/Mutate)이 "잡히는지" 확인한다.
--   Projectile          : 폭발 감쇠 무시 / 반경 밖 0 삭제 / 대상 중복 제거 삭제 / 반경 밖 포함 / 거리순 정렬 반전 / 대상 상한 삭제 / 사거리 종료 삭제 / 수명 종료 삭제 / 동시 상한 검사 삭제(전체·발사자)
--                         / 고각 보정 삭제(직진으로) / boxDistance → 중심 거리(축마다) / 검증(속도 한도·좌표 한도·EdgeRatio 상한) 삭제
--   VehicleWeapon       : 조준 자르기 삭제(방위·고각) / 승객 사격 허용 / seq 단조 삭제 / Clamped 허용 오차 삭제 / 각도 접근 최단 호 삭제
--   VehicleWeaponHudState: 승객 보임 / 재장전 가능 조건(예비 탄) 삭제 / 발사 가능 조건(재장전 중) 삭제 / 조준선 벌어짐 상한 삭제 / 터치 버튼이 점프·이동 스틱 피하기 삭제
-- 각 검사(check)는 모듈 묶음을 받아 사양 규칙 하나를 확인한다. 원본은 모든 검사를 통과하고, 변이체는 지정한 검사에서 실패해야 한다(오류로 죽는 것도 실패로 센다).
local Mutate = require("../../support/Mutate")

return function(t)
	local expect = t.expect
	local ProjectileConfig = t.load("shared/Config/Projectile")
	local VehicleWeapons = t.load("shared/Config/VehicleWeapons")
	local Strings = t.load("shared/Config/Strings")
	local Ui = t.load("shared/Config/Ui")
	local CombatUiState = t.load("shared/Logic/CombatUiState")

	local LOGIC = "src/shared/Logic/"
	local PROJECTILE, WEAPON, HUD =
		LOGIC .. "Projectile.luau", LOGIC .. "VehicleWeapon.luau", LOGIC .. "VehicleWeaponHudState.luau"
	local Limits = ProjectileConfig.Limits
	local GAP = ProjectileConfig.Vehicle.MaxFireSeqGap
	local TANK_ID = "VWpn_TankCannon_T1"

	local function near(a, b, epsilon)
		return math.abs(a - b) <= (epsilon or 1e-6)
	end

	-- 시험용 폭발: 전량 반경 5, 반경 16, 가장자리 25%
	local E = { Radius = 16, FullRadius = 5, EdgeRatio = 0.25 }
	local MOUNT =
		{ PivotOffset = { 0, 2, -1 }, MuzzleLength = 6, YawMin = -60, YawMax = 60, PitchMin = -5, PitchMax = 40 }

	local function straightSpec(overrides)
		local spec = {
			Origin = { x = 0, y = 10, z = 0 },
			Velocity = { x = 100, y = 0, z = 0 },
			Gravity = 0,
			Lifetime = 100,
			MaxRange = 100000,
			Explosion = { Radius = 10, FullRadius = 2, EdgeRatio = 0.25, Damage = 100 },
		}
		for key, value in overrides or {} do
			spec[key] = value
		end
		return spec
	end

	local function validBase()
		return straightSpec({ Velocity = { x = 100, y = 0, z = 0 }, Gravity = 20, Lifetime = 5, MaxRange = 500 })
	end

	local function hudInput(overrides)
		local input = {
			Role = "Driver",
			WeaponId = TANK_ID,
			Mag = 4,
			Reserve = 30,
			Now = 100,
			Bloom = 0,
			AimLimited = false,
			IsTouch = false,
			DriverOnly = true,
			WeaponCfg = VehicleWeapons[TANK_ID],
			Ui = Ui.VehicleWeaponHud,
			Strings = Strings,
		}
		for key, value in overrides or {} do
			input[key] = value
		end
		return input
	end

	----------------------------------------------------------------------
	-- 검사 모음(이름 → 함수(모듈 묶음 { Projectile, VehicleWeapon, Hud }) → 규칙이 지켜지면 true)
	----------------------------------------------------------------------
	local checks = {}

	function checks.factorDecays(m)
		return near(m.Projectile.explosionFactor(E, 10.5), 0.625) and near(m.Projectile.explosionFactor(E, 16), 0.25)
	end
	function checks.factorOutsideZero(m)
		return m.Projectile.explosionFactor(E, 16.5) == 0 and m.Projectile.explosionFactor(E, 100) == 0
	end
	function checks.dedupe(m)
		local picked = m.Projectile.pickTargets({
			{ Key = "A", Distance = 8 },
			{ Key = "A", Distance = 3 },
			{ Key = "B", Distance = 5 },
		}, 16, 10)
		return #picked == 2 and picked[1].Key == "A" and picked[1].Distance == 3 and picked[2].Key == "B"
	end
	function checks.excludeOutside(m)
		local picked = m.Projectile.pickTargets({ { Key = "A", Distance = 3 }, { Key = "B", Distance = 20 } }, 16, 10)
		return #picked == 1 and picked[1].Key == "A"
	end
	function checks.sortedNear(m)
		local picked =
			m.Projectile.pickTargets({ { Key = "far", Distance = 9 }, { Key = "near", Distance = 1 } }, 16, 10)
		return picked[1].Key == "near" and picked[2].Key == "far"
	end
	function checks.targetCap(m)
		local candidates = {}
		for index = 1, 5 do
			table.insert(candidates, { Key = "K" .. index, Distance = index })
		end
		return #m.Projectile.pickTargets(candidates, 16, 2) == 2
	end
	function checks.rangeEnds(m)
		local spec = straightSpec({ MaxRange = 45 })
		local state, ended, to = m.Projectile.newState(), nil, nil
		for _ = 1, 20 do
			state, _, to, ended = m.Projectile.advance(spec, state, 0.1, 0.1)
			if ended ~= nil then
				break
			end
		end
		return ended == "Range" and state.Travelled == 45 and near(to.x, 45)
	end
	function checks.lifetimeEnds(m)
		local spec = straightSpec({ Lifetime = 1 })
		local state, _, _, ended = m.Projectile.advance(spec, { Age = 0.95, Travelled = 0 }, 0.1, 0.1)
		return ended == "Lifetime" and state.Age == 1
	end
	function checks.totalCap(m)
		return m.Projectile.checkCaps(Limits, Limits.MaxTotal, 0) == "TotalCap"
	end
	function checks.ownerCap(m)
		return m.Projectile.checkCaps(Limits, 1, Limits.MaxPerOwner) == "OwnerCap"
	end
	function checks.lowArc(m)
		local dir, reachable = m.Projectile.launchDirection(
			300,
			50,
			{ x = 0, y = 5, z = 0 },
			{ x = 0, y = 5, z = -500 }
		)
		return reachable == true and dir.y > 0.05 and dir.z < 0
	end
	function checks.boxFaceX(m)
		return near(m.Projectile.boxDistance({ x = 5, y = 0, z = 0 }, { x = 2, y = 1, z = 4 }), 3)
	end
	function checks.boxFaceY(m)
		return near(m.Projectile.boxDistance({ x = 0, y = 4, z = 0 }, { x = 2, y = 1, z = 4 }), 3)
	end
	function checks.boxFaceZ(m)
		return near(m.Projectile.boxDistance({ x = 0, y = 0, z = 9 }, { x = 2, y = 1, z = 4 }), 5)
	end
	function checks.validateSpeed(m)
		local fast = validBase()
		fast.Velocity = { x = Limits.MaxSpeed * 1.5, y = 0, z = 0 }
		return m.Projectile.validate(Limits, fast) == "Invalid" and m.Projectile.validate(Limits, validBase()) == "Ok"
	end
	function checks.validateCoordinate(m)
		local far = validBase()
		far.Origin = { x = Limits.MaxCoordinate * 2, y = 0, z = 0 }
		return m.Projectile.validate(Limits, far) == "Invalid"
	end
	function checks.validateEdgeRatio(m)
		local bad = validBase()
		bad.Explosion.EdgeRatio = 1.5
		return m.Projectile.validate(Limits, bad) == "Invalid"
	end

	function checks.aimYaw(m)
		local aim = m.VehicleWeapon.clampAim(MOUNT, m.VehicleWeapon.dirOf(100, 0))
		return aim.Clamped == true and near(aim.Yaw, 60)
	end
	function checks.aimPitch(m)
		local aim = m.VehicleWeapon.clampAim(MOUNT, m.VehicleWeapon.dirOf(30, 70))
		return aim.Clamped == true and near(aim.Pitch, 40)
	end
	function checks.passengerBlocked(m)
		local code = m.VehicleWeapon.checkOperator({
			SeatRole = "Passenger",
			VehicleAlive = true,
			WeaponId = TANK_ID,
			DriverOnly = true,
		})
		return code == "NotDriver"
	end
	function checks.seqMonotonic(m)
		return m.VehicleWeapon.acceptSeq(10, 11, GAP) == true
			and m.VehicleWeapon.acceptSeq(10, 10, GAP) == false
			and m.VehicleWeapon.acceptSeq(10, 9, GAP) == false
	end
	function checks.noFalsePositive(m)
		-- 한계 위의 방향(삼각함수 왕복으로 한계를 1e-14 도쯤 넘는 경우가 섞여 있다)은 잘린 것이 아니다
		for limit = 1, 89 do
			local mount = {
				PivotOffset = { 0, 0, 0 },
				MuzzleLength = 1,
				YawMin = -limit,
				YawMax = limit + 0.1,
				PitchMin = -limit,
				PitchMax = limit * 0.9,
			}
			for _, pair in { { mount.YawMax, mount.PitchMax }, { mount.YawMin, mount.PitchMin } } do
				if m.VehicleWeapon.clampAim(mount, m.VehicleWeapon.dirOf(pair[1], pair[2])).Clamped then
					return false
				end
			end
		end
		return true
	end
	function checks.approachShortArc(m)
		return near(m.VehicleWeapon.approachAngle(170, -170, 5), 175)
			and near(m.VehicleWeapon.approachAngle(-170, 170, 5), -175)
	end

	function checks.hudPassengerHidden(m)
		return m.Hud.compute(hudInput({ Role = "Passenger" })).Visible == false
			and m.Hud.compute(hudInput({ Role = "Passenger", DriverOnly = false })).Visible == true
	end
	function checks.hudReloadNeedsReserve(m)
		return m.Hud.compute(hudInput({ Mag = 3, Reserve = 0 })).ReloadEnabled == false
			and m.Hud.compute(hudInput({ Mag = 3, Reserve = 5 })).ReloadEnabled == true
	end
	function checks.hudFireNeedsNotReloading(m)
		return m.Hud.compute(hudInput({ Mag = 3, ReloadEndsAt = 103 })).FireEnabled == false
			and m.Hud.compute(hudInput({ Mag = 3 })).FireEnabled == true
	end
	function checks.hudGapCapped(m)
		return m.Hud.compute(hudInput({ Bloom = 1000 })).CrosshairGap == Ui.VehicleWeaponHud.CrosshairMaxGap
	end
	function checks.layoutAvoidsStick(m)
		-- 12단계: 버튼이 작아져(44px) 360x640 에서는 기본 자리가 스틱 영역과 겹치지 않는다. 폭이 좁은 300x300 에서 기본 자리가 스틱 영역과 겹치므로 반드시 비켜야 한다
		for _, screen in { { w = 360, h = 640 }, { w = 300, h = 300 } } do
			local layout = m.Hud.layout(Ui, screen, true, nil)
			local reserved = CombatUiState.reservedRects(Ui.Combat, screen)
			for _, button in { layout.Fire, layout.Reload } do
				if m.Hud.overlaps(button, reserved.Thumbstick) or m.Hud.overlaps(button, reserved.Jump) then
					return false
				end
			end
			if m.Hud.overlaps(layout.Fire, layout.Reload) then
				return false
			end
		end
		return true
	end

	local function originals()
		return {
			Projectile = Mutate.original(PROJECTILE),
			VehicleWeapon = Mutate.original(WEAPON),
			Hud = Mutate.original(HUD),
		}
	end

	-- 변이체: 모듈 이름 키·파일·바꿀 문자열·바꾼 문자열 + 그것을 잡아야 하는 검사 이름
	local mutants = {
		{
			"폭발 감쇠 무시(explosionFactor 가 항상 1)",
			"Projectile",
			PROJECTILE,
			"return 1 + (edge - 1) * (d - full) / (radius - full)",
			"return 1",
			{ "factorDecays" },
		},
		{
			"반경 밖 0 삭제(explosionFactor)",
			"Projectile",
			PROJECTILE,
			"if d > radius then",
			"if false then",
			{ "factorOutsideZero" },
		},
		{
			"대상 중복 제거 삭제(pickTargets)",
			"Projectile",
			PROJECTILE,
			"if entry == nil then",
			"if true then",
			{ "dedupe" },
		},
		{
			"반경 밖 대상 포함(pickTargets)",
			"Projectile",
			PROJECTILE,
			"distance >= 0 and distance <= radius",
			"distance >= 0",
			{ "excludeOutside" },
		},
		{
			"거리순 정렬 반전(pickTargets)",
			"Projectile",
			PROJECTILE,
			"return ea.Distance < eb.Distance",
			"return ea.Distance > eb.Distance",
			{ "sortedNear" },
		},
		{
			"대상 상한 삭제(pickTargets)",
			"Projectile",
			PROJECTILE,
			"for index = 1, math.min(limit, #keys) do",
			"for index = 1, #keys do",
			{ "targetCap" },
		},
		{
			"사거리 종료 삭제(advance)",
			"Projectile",
			PROJECTILE,
			"if length >= remaining then",
			"if false then",
			{ "rangeEnds" },
		},
		{
			"수명 종료 삭제(advance)",
			"Projectile",
			PROJECTILE,
			"if newAge >= spec.Lifetime then",
			"if false then",
			{ "lifetimeEnds" },
		},
		{
			"전체 동시 상한 검사 삭제(checkCaps)",
			"Projectile",
			PROJECTILE,
			"if liveTotal >= limits.MaxTotal then",
			"if false then",
			{ "totalCap" },
		},
		{
			"발사자별 동시 상한 검사 삭제(checkCaps)",
			"Projectile",
			PROJECTILE,
			"if liveOwner >= limits.MaxPerOwner then",
			"if false then",
			{ "ownerCap" },
		},
		{
			"고각 보정 삭제(launchDirection 이 항상 직진)",
			"Projectile",
			PROJECTILE,
			"if gravity <= 0 or horizontal < EPSILON then",
			"if true then",
			{ "lowArc" },
		},
		{
			"boxDistance → 중심 거리(x 축)",
			"Projectile",
			PROJECTILE,
			"local dx = math.max(0, math.abs(localPoint.x) - halfSize.x)",
			"local dx = math.abs(localPoint.x)",
			{ "boxFaceX" },
		},
		{
			"boxDistance → 중심 거리(y 축)",
			"Projectile",
			PROJECTILE,
			"local dy = math.max(0, math.abs(localPoint.y) - halfSize.y)",
			"local dy = math.abs(localPoint.y)",
			{ "boxFaceY" },
		},
		{
			"boxDistance → 중심 거리(z 축)",
			"Projectile",
			PROJECTILE,
			"local dz = math.max(0, math.abs(localPoint.z) - halfSize.z)",
			"local dz = math.abs(localPoint.z)",
			{ "boxFaceZ" },
		},
		{
			"검증: 속도 한도 삭제(validate)",
			"Projectile",
			PROJECTILE,
			"or speed > limits.MaxSpeed then",
			"then",
			{ "validateSpeed" },
		},
		{
			"검증: 좌표 한도 삭제(validate)",
			"Projectile",
			PROJECTILE,
			"math.abs(vec.x) > limits.MaxCoordinate",
			"false",
			{ "validateCoordinate" },
		},
		{
			"검증: EdgeRatio 상한 삭제(validate)",
			"Projectile",
			PROJECTILE,
			"if not isFinite(edge) or edge < 0 or edge > 1 then",
			"if not isFinite(edge) or edge < 0 then",
			{ "validateEdgeRatio" },
		},
		{
			"조준 자르기 삭제: 방위(clampAim)",
			"VehicleWeapon",
			WEAPON,
			"if width < 360 then\n\t\t-- 범위 안인가",
			"if false then\n\t\t-- 범위 안인가",
			{ "aimYaw" },
		},
		{
			"조준 자르기 삭제: 고각(clampAim)",
			"VehicleWeapon",
			WEAPON,
			"local clampedPitch = math.clamp(pitch, mount.PitchMin, mount.PitchMax)",
			"local clampedPitch = pitch",
			{ "aimPitch" },
		},
		{
			"승객 사격 허용(checkOperator)",
			"VehicleWeapon",
			WEAPON,
			'if input.DriverOnly and input.SeatRole ~= "Driver" then',
			"if false then",
			{ "passengerBlocked" },
		},
		{
			"seq 단조 삭제(acceptSeq)",
			"VehicleWeapon",
			WEAPON,
			"return seq > last and seq <= last + maxGap",
			"return seq <= last + maxGap",
			{ "seqMonotonic" },
		},
		{
			"Clamped 허용 오차 삭제(거짓 양성)",
			"VehicleWeapon",
			WEAPON,
			"local CLAMP_EPSILON = 1e-9",
			"local CLAMP_EPSILON = 0",
			{ "noFalsePositive" },
		},
		{
			"각도 접근이 최단 호를 안 따름(approachAngle)",
			"VehicleWeapon",
			WEAPON,
			"local diff = VehicleWeapon.normalizeYaw(target - current)",
			"local diff = target - current",
			{ "approachShortArc" },
		},
		{
			"HUD: 승객도 보임(DriverOnly 무시)",
			"Hud",
			HUD,
			'(role == "Passenger" and input.DriverOnly == false)',
			'role == "Passenger"',
			{ "hudPassengerHidden" },
		},
		{
			"HUD: 재장전 가능 조건에서 예비 탄 검사 삭제",
			"Hud",
			HUD,
			"and mag < magazineSize and reserve > 0",
			"and mag < magazineSize",
			{ "hudReloadNeedsReserve" },
		},
		{
			"HUD: 발사 가능 조건에서 재장전 중 검사 삭제",
			"Hud",
			HUD,
			"FireEnabled = mag > 0 and not reloading,",
			"FireEnabled = mag > 0,",
			{ "hudFireNeedsNotReloading" },
		},
		{
			"HUD: 조준선 벌어짐 상한 삭제",
			"Hud",
			HUD,
			"math.min(crosshairMax, crosshairGap + bloom * pixelsPerDegree)",
			"crosshairGap + bloom * pixelsPerDegree",
			{ "hudGapCapped" },
		},
		{
			"HUD: 터치 버튼이 점프·이동 스틱을 피하지 않음",
			"Hud",
			HUD,
			"local fixed: { Rect } = { jump, stick }",
			"local fixed: { Rect } = {}",
			{ "layoutAvoidsStick" },
		},
	}

	t.describe("원본 모듈은 모든 검사를 통과한다(검사 자체가 올바르다)", function()
		local names = {}
		for name in checks do
			table.insert(names, name)
		end
		table.sort(names)
		for _, name in names do
			t.test(name, function()
				expect(checks[name](originals())).toBe(true)
			end)
		end
	end)

	t.describe("변이체는 지정한 검사에서 실패한다(규칙을 깨면 스펙이 잡는다)", function()
		for _, mutant in mutants do
			t.test(mutant[1], function()
				local mods = originals()
				mods[mutant[2]] = Mutate.load(mutant[3], mutant[4], mutant[5])
				for _, checkName in mutant[6] do
					local ok, result = pcall(checks[checkName], mods)
					expect(ok and result == true).toBe(false)
				end
			end)
		end
	end)
end
