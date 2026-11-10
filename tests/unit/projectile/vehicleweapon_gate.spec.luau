--!nonstrict
-- 6b단계 projectile-logic: Logic/VehicleWeapon 슬롯 조회·운전자 게이팅(checkOperator 순서)·발사 번호(acceptSeq)·projectileSpec·cycleDps·slotView·WeaponRules 재사용.
-- 사양: "승객은 사격하지 않는다"(DriverOnly, 사용자가 바꿀 수 있음)·"서버 권한: 데미지는 서버에서만 확정". 계약: docs/stages/stage-6b.md §3.2·§9.2.
return function(t)
	local expect = t.expect
	local VehicleWeapon = t.load("shared/Logic/VehicleWeapon")
	local Projectile = t.load("shared/Logic/Projectile")
	local WeaponRules = t.load("shared/Logic/WeaponRules")
	local Vehicles = t.load("shared/Data/Vehicles")
	local VehicleWeapons = t.load("shared/Config/VehicleWeapons")
	local ProjectileConfig = t.load("shared/Config/Projectile")
	local Combat = t.load("shared/Config/Combat")
	local Names = t.load("shared/Names")
	local TableUtil = t.load("shared/Util/TableUtil")

	local Code = VehicleWeapon.Code
	local TANK_ID, MISSILE_ID = Names.VehicleWeapon.TankCannon, Names.VehicleWeapon.MissileLauncher
	local TANK, MISSILE = VehicleWeapons[TANK_ID], VehicleWeapons[MISSILE_ID]

	local function near(a, b, epsilon)
		return math.abs(a - b) <= (epsilon or 1e-9)
	end

	t.describe("슬롯 조회: Data/Vehicles.Info[차량 ID].Weapons", function()
		t.test(
			"전차는 슬롯 1 에 전차 포, 미사일 발사기는 슬롯 1 에 미사일을 가진다(순서 그대로)",
			function()
				expect(VehicleWeapon.weaponsOf(Vehicles, Names.Item.Mil_Tank_T1)).toEqual({
					{ Slot = 1, WeaponId = TANK_ID },
				})
				expect(VehicleWeapon.weaponsOf(Vehicles, Names.Item.Mil_MissileLauncher_T1)).toEqual({
					{ Slot = 1, WeaponId = MISSILE_ID },
				})
			end
		)

		t.test("무기 없는 차량·모르는 차량·비정상 ID 는 빈 목록이다(오류 없음)", function()
			expect(VehicleWeapon.weaponsOf(Vehicles, Names.Item.Mil_Carrier_T1)).toEqual({}) -- 7a: 구축함·전함도 무기가 생겼다(항모는 갑판 기능만 — 무기 없음)
			expect(VehicleWeapon.weaponsOf(Vehicles, "Nope_T9")).toEqual({})
			expect(VehicleWeapon.weaponsOf(Vehicles, nil)).toEqual({})
			expect(VehicleWeapon.weaponsOf(Vehicles, 5)).toEqual({})
			expect(VehicleWeapon.weaponsOf(nil, "Mil_Tank_T1")).toEqual({})
			expect(VehicleWeapon.weaponsOf({}, "Mil_Tank_T1")).toEqual({})
		end)

		t.test("여러 슬롯도 정의된 순서 그대로 새 표로 돌려준다(원본 변경 없음)", function()
			local registry = {
				Info = {
					Ship = {
						Weapons = {
							{ Slot = 1, WeaponId = "A" },
							{ Slot = 2, WeaponId = "B" },
							{ Slot = 3, WeaponId = "C" },
						},
					},
				},
			}
			local before = TableUtil.deepCopy(registry)
			local list = VehicleWeapon.weaponsOf(registry, "Ship")
			expect(#list).toBe(3)
			expect(list[2]).toEqual({ Slot = 2, WeaponId = "B" })
			list[1].WeaponId = "changed"
			expect(registry).toEqual(before)
		end)

		t.test("weaponAt: 그 슬롯(정수)의 무기 ID, 없는 슬롯·비정수·문자열은 nil", function()
			expect(VehicleWeapon.weaponAt(Vehicles, Names.Item.Mil_Tank_T1, 1)).toBe(TANK_ID)
			expect(VehicleWeapon.weaponAt(Vehicles, Names.Item.Mil_Tank_T1, 2)).toBeNil()
			expect(VehicleWeapon.weaponAt(Vehicles, Names.Item.Mil_Tank_T1, 0)).toBeNil()
			expect(VehicleWeapon.weaponAt(Vehicles, Names.Item.Mil_Tank_T1, 1.5)).toBeNil()
			expect(VehicleWeapon.weaponAt(Vehicles, Names.Item.Mil_Tank_T1, "1")).toBeNil()
			expect(VehicleWeapon.weaponAt(Vehicles, Names.Item.Mil_Tank_T1, 0 / 0)).toBeNil()
			expect(VehicleWeapon.weaponAt(Vehicles, Names.Item.Mil_Carrier_T1, 1)).toBeNil()
		end)

		t.test("슬롯이 있는 모든 차량 무기는 Config.VehicleWeapons 에 설정이 있다", function()
			for _, vehicleId in Vehicles.List do
				for _, entry in VehicleWeapon.weaponsOf(Vehicles, vehicleId) do
					expect(VehicleWeapons[entry.WeaponId] ~= nil).toBe(true)
				end
			end
		end)
	end)

	t.describe(
		"checkOperator: 운전자만 쏜다 — 검사 순서 NotInVehicle → NotDriver → VehicleDestroyed → NoWeapon → Ok",
		function()
			local function check(overrides)
				local input = { SeatRole = "Driver", VehicleAlive = true, WeaponId = TANK_ID, DriverOnly = true }
				for key, value in overrides do
					input[key] = if value == "<nil>" then nil else value
				end
				return VehicleWeapon.checkOperator(input)
			end

			t.test("운전자 ∧ 차량 생존 ∧ 무기 있음이면 Ok", function()
				expect(check({})).toBe(Code.Ok)
			end)

			t.test("차량 좌석이 아니면(SeatRole 없음) NotInVehicle", function()
				expect(check({ SeatRole = "<nil>" })).toBe(Code.NotInVehicle)
			end)

			t.test(
				'"승객은 사격하지 않는다": DriverOnly 이면 승객은 NotDriver, 아니면 승객도 Ok',
				function()
					expect(check({ SeatRole = "Passenger" })).toBe(Code.NotDriver)
					expect(check({ SeatRole = "Passenger", DriverOnly = false })).toBe(Code.Ok)
					expect(check({ SeatRole = "Driver", DriverOnly = false })).toBe(Code.Ok)
				end
			)

			t.test("차량이 파괴되었으면 VehicleDestroyed, 슬롯에 무기가 없으면 NoWeapon", function()
				expect(check({ VehicleAlive = false })).toBe(Code.VehicleDestroyed)
				expect(check({ WeaponId = "<nil>" })).toBe(Code.NoWeapon)
			end)

			t.test("여러 조건이 동시에 틀리면 순서대로 첫 실패 코드만 돌려준다", function()
				expect(check({ SeatRole = "<nil>", VehicleAlive = false, WeaponId = "<nil>" })).toBe(Code.NotInVehicle)
				expect(check({ SeatRole = "Passenger", VehicleAlive = false, WeaponId = "<nil>" })).toBe(Code.NotDriver)
				expect(check({ VehicleAlive = false, WeaponId = "<nil>" })).toBe(Code.VehicleDestroyed)
				-- 승객 허용 설정에서는 NotDriver 단계가 사라져 다음 검사로 넘어간다
				expect(check({ SeatRole = "Passenger", DriverOnly = false, VehicleAlive = false })).toBe(
					Code.VehicleDestroyed
				)
			end)
		end
	)

	t.describe("acceptSeq: 발사 번호는 단조 증가하고 한 번에 maxGap 이하로만 뛴다", function()
		local GAP = ProjectileConfig.Vehicle.MaxFireSeqGap

		t.test("처음(last 가 nil)에는 1 이상의 정수면 받는다(0·음수·소수는 거절)", function()
			expect(VehicleWeapon.acceptSeq(nil, 1, GAP)).toBe(true)
			expect(VehicleWeapon.acceptSeq(nil, 500, GAP)).toBe(true)
			expect(VehicleWeapon.acceptSeq(nil, 0, GAP)).toBe(false)
			expect(VehicleWeapon.acceptSeq(nil, -3, GAP)).toBe(false)
			expect(VehicleWeapon.acceptSeq(nil, 1.5, GAP)).toBe(false)
		end)

		t.test("직전보다 커야 한다: 같은 번호(재전송)·작은 번호(되감기)는 거절", function()
			expect(VehicleWeapon.acceptSeq(10, 11, GAP)).toBe(true)
			expect(VehicleWeapon.acceptSeq(10, 10, GAP)).toBe(false)
			expect(VehicleWeapon.acceptSeq(10, 9, GAP)).toBe(false)
			expect(VehicleWeapon.acceptSeq(10, 1, GAP)).toBe(false)
		end)

		t.test("maxGap 경계: last + maxGap 은 받고 그보다 크면 거절한다", function()
			expect(VehicleWeapon.acceptSeq(10, 10 + GAP, GAP)).toBe(true)
			expect(VehicleWeapon.acceptSeq(10, 10 + GAP + 1, GAP)).toBe(false)
		end)

		t.test(
			"정수가 아니거나 비정상인 번호는 거절한다(NaN·무한대·문자열·nil·소수)",
			function()
				for _, bad in { 0 / 0, math.huge, -math.huge, "12", 10.5 } do
					expect(VehicleWeapon.acceptSeq(10, bad, GAP)).toBe(false)
				end
				expect(VehicleWeapon.acceptSeq(10, nil, GAP)).toBe(false)
				expect(VehicleWeapon.acceptSeq(10, 11, 0 / 0)).toBe(false)
			end
		)
	end)

	t.describe("projectileSpec: 무기 설정 → 투사체 정의(Logic/Projectile.Spec 모양)", function()
		local ORIGIN = { x = 10, y = 20, z = 30 }

		t.test(
			"방향 단위벡터 × Speed 가 처음 속도이고 중력·수명·사거리·폭발이 설정 그대로다",
			function()
				local spec = VehicleWeapon.projectileSpec(TANK, ORIGIN, { x = 0, y = 0, z = -1 })
				local p = TANK.Projectile
				expect(spec.Origin).toEqual(ORIGIN)
				expect(spec.Velocity).toEqual({ x = 0, y = 0, z = -p.Speed })
				expect(spec.Gravity).toBe(p.Gravity)
				expect(spec.Lifetime).toBe(p.Lifetime)
				expect(spec.MaxRange).toBe(p.MaxRange)
				expect(spec.Explosion).toEqual({
					Radius = p.ExplosionRadius,
					FullRadius = p.ExplosionFullRadius,
					EdgeRatio = p.ExplosionEdgeRatio,
					Damage = p.ExplosionDamage,
				})
			end
		)

		t.test("단위가 아닌 방향은 정규화하고 속력은 항상 Speed 이다", function()
			for _, dir in { { x = 3, y = 4, z = 0 }, { x = 0.001, y = 0.002, z = -0.002 }, { x = -70, y = 10, z = 40 } } do
				local spec = VehicleWeapon.projectileSpec(MISSILE, ORIGIN, dir)
				local v = spec.Velocity
				expect(near(math.sqrt(v.x ^ 2 + v.y ^ 2 + v.z ^ 2), MISSILE.Projectile.Speed, 1e-9)).toBe(true)
			end
			local spec = VehicleWeapon.projectileSpec(MISSILE, ORIGIN, { x = 3, y = 4, z = 0 })
			expect(near(spec.Velocity.x / spec.Velocity.y, 0.75, 1e-12)).toBe(true)
		end)

		t.test("길이 0·비유한 방향은 nil, 설정에 Projectile 이 없으면 error", function()
			expect(VehicleWeapon.projectileSpec(TANK, ORIGIN, { x = 0, y = 0, z = 0 })).toBeNil()
			expect(VehicleWeapon.projectileSpec(TANK, ORIGIN, { x = 0 / 0, y = 0, z = 1 })).toBeNil()
			expect(VehicleWeapon.projectileSpec(TANK, ORIGIN, nil)).toBeNil()
			expect(function()
				VehicleWeapon.projectileSpec({}, ORIGIN, { x = 0, y = 0, z = 1 })
			end).toThrow()
			expect(function()
				VehicleWeapon.projectileSpec(nil, ORIGIN, { x = 0, y = 0, z = 1 })
			end).toThrow()
		end)

		t.test(
			"결과는 서버 검증(Projectile.validate)을 통과하고 원점을 복사한다(별칭 아님)",
			function()
				for _, cfg in VehicleWeapons do
					local spec = VehicleWeapon.projectileSpec(cfg, ORIGIN, { x = 0.2, y = 0.3, z = -0.9 })
					expect(Projectile.validate(ProjectileConfig.Limits, spec)).toBe("Ok")
					spec.Origin.x = 999
					expect(ORIGIN.x).toBe(10)
				end
			end
		)
	end)

	t.describe("cycleDps: 탄창 한 바퀴 지속 DPS", function()
		-- 시험용 무기: 분당 60 발(간격 1 초), 탄창 5, 재장전 5 초 → 한 바퀴 (5 - 1) × 1 + 5 = 9 초에 5 발
		local CFG = { RoundsPerMinute = 60, MagazineSize = 5, ReloadTime = 5 }

		t.test("damagePerHit × hitRatio × 탄창 / ((탄창 - 1) × 간격 + 재장전)", function()
			expect(near(VehicleWeapon.cycleDps(CFG, 90, 1), 90 * 5 / 9)).toBe(true)
			expect(near(VehicleWeapon.cycleDps(CFG, 90, 0.5), 90 * 0.5 * 5 / 9)).toBe(true)
			expect(VehicleWeapon.cycleDps(CFG, 90, 0)).toBe(0)
		end)

		t.test("hitRatio 는 0~1 로 자른다", function()
			expect(near(VehicleWeapon.cycleDps(CFG, 90, 5), VehicleWeapon.cycleDps(CFG, 90, 1))).toBe(true)
			expect(VehicleWeapon.cycleDps(CFG, 90, -2)).toBe(0)
		end)

		t.test(
			"실제 두 무기의 공식 값과 같다(전차 포 6발/(5×4+4)초, 미사일 12발/(11×60/72+5)초)",
			function()
				expect(
					near(
						VehicleWeapon.cycleDps(TANK, 100, 1),
						100
							* TANK.MagazineSize
							/ ((TANK.MagazineSize - 1) * 60 / TANK.RoundsPerMinute + TANK.ReloadTime)
					)
				).toBe(true)
				expect(near(VehicleWeapon.cycleDps(MISSILE, 100, 1), 100 * 12 / (11 * 60 / 72 + 5))).toBe(true)
			end
		)

		t.test("비정상 입력·분모 <= 0 이면 0(오류 없음)", function()
			expect(VehicleWeapon.cycleDps(nil, 90, 1)).toBe(0)
			expect(VehicleWeapon.cycleDps({}, 90, 1)).toBe(0)
			expect(VehicleWeapon.cycleDps({ RoundsPerMinute = 0, MagazineSize = 5, ReloadTime = 5 }, 90, 1)).toBe(0)
			expect(VehicleWeapon.cycleDps({ RoundsPerMinute = 60, MagazineSize = 0, ReloadTime = 5 }, 90, 1)).toBe(0)
			expect(VehicleWeapon.cycleDps({ RoundsPerMinute = 60, MagazineSize = 1, ReloadTime = 0 }, 90, 1)).toBe(0)
			expect(VehicleWeapon.cycleDps(CFG, 0 / 0, 1)).toBe(0)
			expect(VehicleWeapon.cycleDps(CFG, 90, 0 / 0)).toBe(0)
		end)

		t.test("한 발짜리 탄창은 재장전만 기다린다(분모 = ReloadTime)", function()
			expect(near(VehicleWeapon.cycleDps({ RoundsPerMinute = 600, MagazineSize = 1, ReloadTime = 2 }, 50, 1), 25)).toBe(
				true
			)
		end)
	end)

	t.describe("slotView: 표시·전송용 복사", function()
		t.test("WeaponId·Mag·Reserve·ReloadEndsAt 만 새 표로 복사한다", function()
			local slot = WeaponRules.newSlot(TANK, TANK_ID, 0)
			local view = VehicleWeapon.slotView(slot)
			expect(view).toEqual({ WeaponId = TANK_ID, Mag = TANK.MagazineSize, Reserve = TANK.ReserveAmmo })
			expect(view ~= slot).toBe(true)
			slot.ReloadEndsAt = 7
			expect(VehicleWeapon.slotView(slot).ReloadEndsAt).toBe(7)
			expect(view.ReloadEndsAt).toBeNil()
		end)
	end)

	t.describe(
		"WeaponRules 재사용: 차량 무기 설정이 4단계 상태 기계로 그대로 돈다(탄창·간격·재장전)",
		function()
			local TOLERANCE = Combat.FireIntervalTolerance

			t.test(
				"전차 포: 탄창 6·예비 36, 느린 단발(간격 = 60 / RoundsPerMinute) — 간격 안은 TooSoon, 간격이 지나면 Ok",
				function()
					local slot = WeaponRules.newSlot(TANK, TANK_ID, 0)
					expect(slot.Mag).toBe(TANK.MagazineSize)
					expect(slot.Reserve).toBe(TANK.ReserveAmmo)
					local interval = WeaponRules.interval(TANK)
					expect(near(interval, 60 / TANK.RoundsPerMinute)).toBe(true)
					local code, fired = WeaponRules.tryFire(TANK, slot, 10, 0)
					expect(code).toBe("Ok")
					expect(fired.Mag).toBe(TANK.MagazineSize - 1)
					local tooSoon = WeaponRules.tryFire(TANK, fired, 10 + interval * (1 - TOLERANCE) - 0.01, TOLERANCE)
					expect(tooSoon).toBe("TooSoon")
					local ok = WeaponRules.tryFire(TANK, fired, 10 + interval, 0)
					expect(ok).toBe("Ok")
				end
			)

			t.test(
				"미사일: 연발(약 0.83 초 간격)로 탄창 12 발을 비우면 NoAmmo, 재장전하면 예비 탄에서 채운다",
				function()
					local slot = WeaponRules.newSlot(MISSILE, MISSILE_ID, 0)
					local interval = WeaponRules.interval(MISSILE)
					local now = 5
					for _ = 1, MISSILE.MagazineSize do
						local code, fired = WeaponRules.tryFire(MISSILE, slot, now, 0.01) -- 부동소수 누적 오차 허용
						expect(code).toBe("Ok")
						slot = fired
						now += interval
					end
					expect(slot.Mag).toBe(0)
					expect(WeaponRules.tryFire(MISSILE, slot, now, 0)).toBe("NoAmmo")
					local reloadCode, reloading = WeaponRules.startReload(MISSILE, slot, now)
					expect(reloadCode).toBe("Ok")
					expect(near(reloading.ReloadEndsAt, now + MISSILE.ReloadTime)).toBe(true)
					local done = WeaponRules.update(MISSILE, reloading, now + MISSILE.ReloadTime)
					expect(done.Mag).toBe(MISSILE.MagazineSize)
					expect(done.Reserve).toBe(MISSILE.ReserveAmmo - MISSILE.MagazineSize)
				end
			)

			t.test(
				"가득 찬 탄창의 재장전은 Full, 예비 탄이 없으면 NoReserve, 재장전 중 발사는 Reloading",
				function()
					local slot = WeaponRules.newSlot(TANK, TANK_ID, 0)
					expect(WeaponRules.startReload(TANK, slot, 1)).toBe("Full")
					local _, fired = WeaponRules.tryFire(TANK, slot, 5, 0)
					local noReserve = table.clone(fired)
					noReserve.Reserve = 0
					expect(WeaponRules.startReload(TANK, noReserve, 6)).toBe("NoReserve")
					local _, reloading = WeaponRules.startReload(TANK, fired, 6)
					expect(WeaponRules.tryFire(TANK, reloading, 7, 0)).toBe("Reloading")
				end
			)

			t.test("탑승 직후 EquipTime 동안은 NotReady(onEquip)", function()
				local slot = WeaponRules.onEquip(TANK, WeaponRules.newSlot(TANK, TANK_ID, 0), 100)
				expect(WeaponRules.tryFire(TANK, slot, 100 + TANK.EquipTime - 0.01, 0)).toBe("NotReady")
				expect(WeaponRules.tryFire(TANK, slot, 100 + TANK.EquipTime, 0)).toBe("Ok")
			end)
		end
	)
end
