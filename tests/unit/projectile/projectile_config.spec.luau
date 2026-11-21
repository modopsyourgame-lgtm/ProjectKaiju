--!nonstrict
-- 6b단계 스캐폴딩 정합 시험(설계자 작성, 통과 중·읽기 전용): 투사체·차량 무기의 Config·Data·Assets·Names·Net·Strings·Ui·순수 모듈 시그니처가 서로 맞는지 본다.
-- 구현자는 이 스펙을 깨지 않는다(값은 자기 구역만 조정, 키 추가·삭제는 요청). 계약: docs/stages/stage-6b.md §3·§4·§5·§6.
return function(t)
	local Names = t.load("shared/Names")
	local Projectile = t.load("shared/Config/Projectile")
	local VehicleWeapons = t.load("shared/Config/VehicleWeapons")
	local Vehicle = t.load("shared/Config/Vehicle")
	local Combat = t.load("shared/Config/Combat")
	local Net = t.load("shared/Config/Net")
	local Strings = t.load("shared/Config/Strings")
	local Ui = t.load("shared/Config/Ui")
	local Hud = t.load("shared/Config/Hud")
	local Debug = t.load("shared/Config/Debug")
	local VehicleData = t.load("shared/Data/Vehicles")
	local WeaponData = t.load("shared/Data/VehicleWeapons")
	local AssetsVehicles = table.clone(t.load("shared/Assets/Vehicles"))
	for id, spec in t.load("shared/Config/MilitaryVehiclePlaceholders") do
		AssetsVehicles[id] = spec
	end
	local ProjectileLogic = t.load("shared/Logic/Projectile")
	local VehicleWeapon = t.load("shared/Logic/VehicleWeapon")
	local HudState = t.load("shared/Logic/VehicleWeaponHudState")

	local function isPositive(value)
		return type(value) == "number" and value == value and value > 0 and value < math.huge
	end

	local function isNonNegative(value)
		return type(value) == "number" and value == value and value >= 0 and value < math.huge
	end

	local function hasFunctions(module, names)
		for _, name in names do
			if type(module[name]) ~= "function" then
				error("함수가 없다: " .. name, 0)
			end
		end
	end

	local function keysOf(map)
		local list = {}
		for key in map do
			table.insert(list, key)
		end
		table.sort(list)
		return list
	end

	t.describe("6b 이름(Names)", function()
		t.test(
			"Attr·Folder·Remote·VehicleWeapon 이 추가되어 있고 리모트는 '영역.동작' 형식이다",
			function()
				t.expect(Names.Attr.TurretYaw).toBe("TurretYaw")
				t.expect(Names.Attr.TurretPitch).toBe("TurretPitch")
				t.expect(Names.Folder.ProjectileFx).toBe("ProjectileFx")
				local remotes = {
					VehicleFire = "Vehicle.Fire",
					VehicleReload = "Vehicle.Reload",
					VehicleAim = "Vehicle.Aim",
					VehicleWeaponGetState = "Vehicle.WeaponGetState",
					VehicleWeaponState = "Vehicle.WeaponState",
					ProjectileSpawned = "Projectile.Spawned",
					ProjectileEnded = "Projectile.Ended",
				}
				for key, value in remotes do
					t.expect(Names.Remote[key]).toBe(value)
					t.expect(string.match(value, "^%a+%.%a+$") ~= nil).toBe(true)
				end
			end
		)

		t.test("차량 무기 ID 는 Names.Item(상점 상품)에 없고 서로 다르다", function()
			local seen = {}
			for key, id in Names.VehicleWeapon do
				t.expect(Names.VehicleWeapon[key]).toBe(id)
				t.expect(Names.Item[id]).toBeNil()
				t.expect(seen[id]).toBeNil()
				seen[id] = true
			end
		end)
	end)

	t.describe("Data/VehicleWeapons · Config.VehicleWeapons · Strings", function()
		t.test("List·Info·Config·Names·Strings 의 무기 ID 집합이 같다", function()
			local fromNames = {}
			for _, id in Names.VehicleWeapon do
				table.insert(fromNames, id)
			end
			table.sort(fromNames)
			-- 10b: 민간 거치 무기(MountList)는 List 와 따로 있지만 Info·Config·Names·Strings 에는 함께 있다
			t.expect(#WeaponData.List + #WeaponData.MountList).toBe(#keysOf(WeaponData.Info))
			t.expect(keysOf(WeaponData.Info)).toEqual(fromNames)
			t.expect(keysOf(VehicleWeapons)).toEqual(fromNames)
			t.expect(keysOf(Strings.VehicleWeapon.Names)).toEqual(fromNames)
			for _, id in WeaponData.List do
				t.expect(WeaponData.Info[id] ~= nil).toBe(true)
				t.expect(table.find(WeaponData.Classes, WeaponData.Info[id].Class) ~= nil).toBe(true)
				t.expect(type(Strings.VehicleWeapon.Names[id])).toBe("string")
			end
		end)

		t.test("Kind 는 Names.DamageKind 이고 Data 와 Config 가 같다(6b 의 두 무기는 Heavy)", function()
			for _, id in WeaponData.List do
				local kind = WeaponData.Info[id].Kind
				t.expect(Names.DamageKind[kind]).toBe(kind)
				t.expect(VehicleWeapons[id].Kind).toBe(kind)
				t.expect(kind).toBe(if id == Names.VehicleWeapon.MachineGun then "Explosion" else "Heavy")
			end
		end)

		t.test(
			"WeaponRules 가 읽는 키가 모두 있고 값이 올바르다(발사 상태 기계를 그대로 쓴다)",
			function()
				for _, id in WeaponData.List do
					local cfg = VehicleWeapons[id]
					t.expect(cfg.FireMode == "Auto" or cfg.FireMode == "Semi").toBe(true)
					t.expect(isPositive(cfg.RoundsPerMinute)).toBe(true)
					t.expect(isPositive(cfg.MagazineSize) and cfg.MagazineSize == math.floor(cfg.MagazineSize))
						.toBe(true)
					t.expect(isNonNegative(cfg.ReserveAmmo) and cfg.ReserveAmmo == math.floor(cfg.ReserveAmmo))
						.toBe(true)
					for _, key in
						{
							"ReloadTime",
							"EquipTime",
							"Spread",
							"MovingSpreadAdd",
							"SpreadPerShot",
							"SpreadRecoverPerSecond",
							"MaxSpread",
						}
					do
						t.expect(isNonNegative(cfg[key])).toBe(true)
					end
					t.expect(cfg.MaxSpread >= cfg.Spread).toBe(true)
				end
			end
		)

		t.test(
			"Projectile 값이 Config.Projectile.Limits 안이고 폭발 반경·감쇠 비율이 올바르다",
			function()
				local limits = Projectile.Limits
				for _, id in WeaponData.List do
					local p = VehicleWeapons[id].Projectile
					t.expect(isPositive(p.Speed) and p.Speed <= limits.MaxSpeed).toBe(true)
					t.expect(isNonNegative(p.Gravity) and p.Gravity <= limits.MaxGravity).toBe(true)
					t.expect(isPositive(p.Lifetime) and p.Lifetime <= limits.MaxLifetime).toBe(true)
					t.expect(isPositive(p.MaxRange) and p.MaxRange <= limits.MaxRange).toBe(true)
					t.expect(isPositive(p.ExplosionRadius) and p.ExplosionRadius <= limits.MaxExplosionRadius)
						.toBe(true)
					t.expect(isNonNegative(p.ExplosionFullRadius) and p.ExplosionFullRadius <= p.ExplosionRadius)
						.toBe(true)
					t.expect(p.ExplosionEdgeRatio >= 0 and p.ExplosionEdgeRatio <= 1).toBe(true)
					t.expect(isPositive(p.ExplosionDamage) and p.ExplosionDamage <= limits.MaxExplosionDamage)
						.toBe(true)
				end
				t.expect(limits.MaxExplosionDamage <= Combat.MaxDamagePerRequest).toBe(true)
			end
		)

		t.test("Mount 한계가 올바르다(Yaw/Pitch 최소 <= 최대, 고각은 -90~90, 오프셋 3개)", function()
			for _, id in WeaponData.List do
				local m = VehicleWeapons[id].Mount
				t.expect(#m.PivotOffset).toBe(3)
				t.expect(isPositive(m.MuzzleLength)).toBe(true)
				if WeaponData.Info[id].Release == "Drop" then
					t.expect(m.ConeAxisPitch).toBe(-90)
					t.expect(VehicleWeapons[id].Projectile.Gravity).toBeGreaterThan(0)
					continue
				end
				t.expect(m.YawMin <= m.YawMax).toBe(true)
				t.expect(m.PitchMin <= m.PitchMax).toBe(true)
				t.expect(m.PitchMin >= -90 and m.PitchMax <= 90).toBe(true)
				t.expect(m.YawMin >= -180 and m.YawMax <= 180).toBe(true)
			end
		end)

		t.test(
			"전차 포는 단발·느림·큰 폭발·직선(중력 0, D-397), 미사일은 연발·포물선(중력 있음)·중간 폭발이다(결정 3)",
			function()
				local tank = VehicleWeapons[Names.VehicleWeapon.TankCannon]
				local missile = VehicleWeapons[Names.VehicleWeapon.MissileLauncher]
				t.expect(tank.FireMode).toBe("Semi")
				t.expect(missile.FireMode).toBe("Auto")
				t.expect(tank.RoundsPerMinute < missile.RoundsPerMinute).toBe(true)
				t.expect(tank.Projectile.Speed > 0 and tank.Projectile.Gravity == 0 and missile.Projectile.Gravity > 0)
					.toBe(true)
				t.expect(tank.Projectile.ExplosionRadius > missile.Projectile.ExplosionRadius).toBe(true)
				t.expect(tank.Projectile.ExplosionDamage > missile.Projectile.ExplosionDamage).toBe(true)
			end
		)
	end)

	t.describe("Data/Vehicles 의 무기 슬롯과 포탑 에셋", function()
		t.test("Weapons 슬롯은 1 부터 연속이고 무기 ID 가 Data/VehicleWeapons 에 있다", function()
			local withWeapons = 0
			for _, vehicleId in VehicleData.List do
				local info = VehicleData.Info[vehicleId]
				if info.Weapons ~= nil then
					withWeapons += 1
					for index, entry in info.Weapons do
						t.expect(entry.Slot).toBe(index)
						t.expect(WeaponData.Info[entry.WeaponId] ~= nil).toBe(true)
					end
				end
			end
			t.expect(withWeapons).toBe(9)
			t.expect(VehicleData.Info[Names.Item.Mil_Tank_T1].Weapons[1].WeaponId).toBe(Names.VehicleWeapon.TankCannon)
			t.expect(VehicleData.Info[Names.Item.Mil_MissileLauncher_T1].Weapons[1].WeaponId)
				.toBe(Names.VehicleWeapon.MissileLauncher)
		end)

		t.test(
			"포탑 무기가 있는 차량의 TurretPart 는 에셋의 Part 이고 중심이 Mount.PivotOffset 과 같다",
			function()
				for _, vehicleId in VehicleData.List do
					local info = VehicleData.Info[vehicleId]
					for _, entry in info.Weapons or {} do
						if WeaponData.Info[entry.WeaponId].Turret then
							t.expect(type(info.TurretPart)).toBe("string")
							local part
							for _, candidate in AssetsVehicles[vehicleId].Parts do
								if candidate.Name == info.TurretPart then
									part = candidate
								end
							end
							t.expect(part ~= nil).toBe(true)
							t.expect(part.Kind).toBe("Part")
							local pivot = VehicleWeapons[entry.WeaponId].Mount.PivotOffset
							for axis = 1, 3 do
								t.expect(part.Offset[axis]).toBe(pivot[axis])
							end
						end
					end
				end
			end
		)

		t.test(
			"차량 무기 피해는 Config.Vehicle.DamageMultiplier.Heavy 를 그대로 쓴다(별도 배율 없음, 결정 6)",
			function()
				t.expect(Vehicle.DamageMultiplier.Heavy).toBe(1.0)
			end
		)
	end)

	t.describe("Config.Projectile", function()
		t.test("상한·단계·질의 값이 양수이고 서로 앞뒤가 맞다", function()
			for _, key in
				{
					"MaxTotal",
					"MaxPerOwner",
					"MaxSpeed",
					"MaxGravity",
					"MaxLifetime",
					"MaxRange",
					"MaxExplosionRadius",
					"MaxExplosionDamage",
					"MaxCoordinate",
				}
			do
				t.expect(isPositive(Projectile.Limits[key])).toBe(true)
			end
			t.expect(Projectile.Limits.MaxPerOwner <= Projectile.Limits.MaxTotal).toBe(true)
			t.expect(Projectile.Step.MaxProjectilesPerStep <= Projectile.Limits.MaxTotal).toBe(true)
			t.expect(isPositive(Projectile.Step.MaxStepSeconds)).toBe(true)
			t.expect(isPositive(Projectile.Step.MaxExplosionsPerStep)).toBe(true)
			t.expect(Projectile.Collision.MaxPassThrough >= 0).toBe(true)
			t.expect(isPositive(Projectile.Explosion.MaxParts) and isPositive(Projectile.Explosion.MaxTargets))
				.toBe(true)
			t.expect(Projectile.Fx.PathSamples >= 2).toBe(true)
			t.expect(Projectile.Fx.Radius <= 1024).toBe(true) -- StreamingTargetRadius 근처 이내(대역폭·스트리밍)
		end)

		t.test(
			"Config.Projectile.Client.AimSendInterval 은 서버 수신 최소 간격 이상이고 호출 제한 안에 든다",
			function()
				t.expect(Projectile.Client.AimSendInterval >= Projectile.Vehicle.AimSendIntervalMin).toBe(true)
				local limit = Net.RateLimitOverrides["Vehicle.Aim"]
				t.expect(limit.PerSecond >= 1 / Projectile.Client.AimSendInterval).toBe(true)
			end
		)

		t.test(
			"Vehicle.Fire 호출 제한이 가장 빠른 차량 무기 분당 발사수 / 60 보다 크다",
			function()
				local fastest = 0
				for _, id in WeaponData.List do
					fastest = math.max(fastest, VehicleWeapons[id].RoundsPerMinute / 60)
				end
				for _, id in WeaponData.MountList do -- 10b 민간 거치 무기도 같은 호출 제한을 쓴다
					fastest = math.max(fastest, VehicleWeapons[id].RoundsPerMinute / 60)
				end
				local limit = Net.RateLimitOverrides["Vehicle.Fire"]
				t.expect(limit.PerSecond > fastest * (1 + Combat.FireIntervalTolerance)).toBe(true)
				t.expect(limit.Burst >= limit.PerSecond).toBe(true)
				for _, remote in { "Vehicle.Fire", "Vehicle.Reload", "Vehicle.Aim", "Vehicle.WeaponGetState" } do
					t.expect(Net.RateLimitOverrides[remote] ~= nil).toBe(true)
				end
			end
		)

		t.test("밸런스 목표 값이 올바르다(Units > FewUnits, 모든 무기에 HitRatio)", function()
			local target = Projectile.BalanceTarget
			t.expect(target.Units > target.FewUnits and target.FewUnits >= 1).toBe(true)
			t.expect(Names.Faction[target.Faction]).toBe(target.Faction)
			for _, id in WeaponData.List do
				local ratio = target.HitRatio[id]
				t.expect(ratio ~= nil and ratio > 0 and ratio <= 1).toBe(true)
			end
		end)

		t.test("Debug.Projectile 스위치가 있다", function()
			t.expect(type(Debug.Projectile.VerboseLog)).toBe("boolean")
			t.expect(Debug.Projectile.ForceUnlimitedAmmo).toBe(false) -- 라이브 기본값
		end)
	end)

	t.describe("Config.Ui.VehicleWeaponHud · Strings.VehicleWeapon", function()
		t.test("표시 순서: 6a 운전 HUD 41 <= 무기 HUD <= 전투 HUD 42 < 열기 버튼 43", function()
			local order = Ui.VehicleWeaponHud.DisplayOrder
			t.expect(Ui.VehicleHud.DisplayOrder <= order).toBe(true)
			t.expect(order <= Ui.Combat.DisplayOrder).toBe(true)
			t.expect(order < Ui.VehicleSummon.OpenButtonDisplayOrder).toBe(true)
		end)

		t.test(
			"터치 버튼은 높이·너비 Hud.MinButtonPx 이상(터치 친화)이고 점프 영역(Combat.JumpReserve)을 읽을 수 있다",
			function()
				local ui = Ui.VehicleWeaponHud
				for _, key in { "TouchFireSize", "TouchReloadSize" } do
					t.expect(ui[key][1] >= Hud.MinButtonPx and ui[key][2] >= Hud.MinButtonPx).toBe(true)
				end
				t.expect(#Ui.Combat.JumpReserve).toBe(2)
				t.expect(#Ui.Combat.ThumbstickReserve).toBe(2)
			end
		)

		t.test("HUD 문자열 키가 모두 있다", function()
			local strings = Strings.VehicleWeapon
			for _, key in
				{
					"Ammo",
					"Reloading",
					"Empty",
					"AimLimit",
					"FireButton",
					"ReloadButton",
					"HintPc",
					"FireKey",
					"ReloadKey",
				}
			do
				t.expect(type(strings[key])).toBe("string")
			end
			t.expect(type(strings.KeyNames)).toBe("table")
		end)
	end)

	t.describe("순수 모듈 시그니처(구현 전 스텁)", function()
		t.test("Logic/Projectile 공개 함수가 있다", function()
			hasFunctions(ProjectileLogic, {
				"validate",
				"checkCaps",
				"newState",
				"positionAt",
				"velocityAt",
				"advance",
				"explosionFactor",
				"explosionDamage",
				"boxDistance",
				"pickTargets",
				"flightTime",
				"fxRecipients",
				"nearPoint",
				"launchDirection",
				"explosionVisual",
			})
		end)

		t.test("Logic/VehicleWeapon 공개 함수가 있다", function()
			hasFunctions(VehicleWeapon, {
				"weaponsOf",
				"weaponAt",
				"checkOperator",
				"acceptSeq",
				"anglesOf",
				"dirOf",
				"normalizeYaw",
				"clampAim",
				"muzzleLocal",
				"projectileSpec",
				"approachAngle",
				"angleChanged",
				"cycleDps",
				"slotView",
			})
		end)

		t.test("Logic/VehicleWeaponHudState 공개 함수가 있다", function()
			hasFunctions(HudState, { "compute", "layout", "overlaps" })
		end)

		t.test("결과 코드 표가 있다", function()
			t.expect(ProjectileLogic.Code.Ok).toBe("Ok")
			t.expect(ProjectileLogic.Code.TotalCap).toBe("TotalCap")
			t.expect(ProjectileLogic.Code.OwnerCap).toBe("OwnerCap")
			t.expect(ProjectileLogic.Code.Invalid).toBe("Invalid")
			t.expect(ProjectileLogic.Ended.Lifetime).toBe("Lifetime")
			t.expect(ProjectileLogic.Ended.Range).toBe("Range")
			for _, code in { "Ok", "NotInVehicle", "NotDriver", "VehicleDestroyed", "NoWeapon" } do
				t.expect(VehicleWeapon.Code[code]).toBe(code)
			end
		end)
	end)
end
