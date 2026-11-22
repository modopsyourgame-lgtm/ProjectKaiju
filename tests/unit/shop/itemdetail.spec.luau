--!nonstrict
-- 상점·소환·해금·괴수 선택 화면의 상세 정보(Logic/ItemDetail, D-396) 스펙. 계약: docs/SHOP_DETAILS.md.
-- 사용자 요청 시험: (1) 게임 판정에 쓰는 값과 화면 값이 같은 출처인가(변이 방식: 데이터 한 값을 바꾸면 화면과 판정이 같이 바뀐다 + 소스에 손으로 적은 숫자 없음),
--                  (2) 모든 구매·해금·소환 항목의 상세 생성이 오류 없이 되고 구조 규칙을 지키는가(실제 목록을 코드에서 열거), 단위 환산 0.28·km/h, 숨김 규칙, 기능 술어, 설정 구조.
local ItemDetailData = require("../../support/ItemDetailData")

return function(t)
	local expect = t.expect
	local base = ItemDetailData.new(t) -- 읽기 전용 시험이 같이 쓴다(Config 는 이 환경 전용 복사본)

	-- 변이 시험용 새 환경(Config 복사본이 따로라서 바꿔도 다른 시험에 영향이 없다)
	local function fresh(options)
		return ItemDetailData.new(t, options)
	end

	local function line(detail, key, weaponId)
		for _, candidate in detail.Lines do
			if candidate.Key == key and (weaponId == nil or candidate.WeaponId == weaponId) then
				return candidate
			end
		end
		return nil
	end

	local function linesOf(detail, section)
		local out = {}
		for _, candidate in detail.Lines do
			if candidate.Section == section then
				table.insert(out, candidate)
			end
		end
		return out
	end

	-- "Config.A.B.C" / "Data.A.B" 같은 출처 경로를 env 에서 찾는다(없으면 nil)
	local function resolve(env, path)
		local node = nil
		local first, rest = string.match(path, "^(%a+)%.(.+)$")
		if first == "Config" then
			node = env.Config
		elseif first == "Data" then
			node = env.Data
		else
			return nil
		end
		for part in string.gmatch(rest, "[^%.]+") do
			if type(node) ~= "table" then
				return nil
			end
			node = node[part]
		end
		return node
	end

	----------------------------------------------------------------------
	t.describe("단위 환산: 1 stud = 0.28 m, 속도는 km/h", function()
		t.test(
			"환산 계수 0.28 은 Config.Game 한 곳에만 있고 상세 모듈은 그것을 읽는다",
			function()
				expect(base.Config.Game.MetersPerStud).toBe(0.28)
				expect(base.Config.ItemDetail.Units.MetersPerStud).toBeNil() -- 중복된 길이 환산 계수가 없다
				expect(base.Logic.meters(base.Env, 100)).toBeNear(28)
				expect(base.Logic.meters(base.Env, 1)).toBeNear(0.28)
			end
		)

		t.test("studs/초 → km/h = × 0.28 × 3600 ÷ 1000(= 1.008)", function()
			expect(base.Logic.kmh(base.Env, 1)).toBeNear(1.008)
			expect(base.Logic.kmh(base.Env, 100)).toBeNear(100.8)
			-- 환산 계수를 바꾸면 따라 바뀐다
			local data = fresh()
			data.Config.Game.MetersPerStud = 0.5
			expect(data.Logic.kmh(data.Env, 10)).toBeNear(18)
			expect(data.Logic.meters(data.Env, 10)).toBeNear(5)
		end)

		t.test(
			"전차(최고 45 studs/초)의 화면 속도는 궤도 비율로 되돌린 환산 56.2 km/h(라벨 '(환산)'), 사거리 900 studs 는 252 m",
			function()
				local detail = base.Detail("Vehicle", "Mil_Tank_T1")
				local speed = line(detail, "MaxSpeed")
				expect(speed.Raw).toBe(45)
				expect(speed.Number).toBeNear(45 / base.Config.Speed.Classes.Tracked.Ratio) -- 실제 최고 속도 칸이 비어 있어 환산 값
				expect(speed.Label).toBe(base.Config.Strings.ItemDetail.Labels.MaxSpeedEst)
				expect(speed.Unit).toBe("km/h")
				expect(speed.Value).toBe("56.2 km/h")
				local range = line(detail, "Weapon.Range")
				expect(range.Raw).toBe(900)
				expect(range.Number).toBeNear(252)
				expect(range.Value).toBe("252 m")
			end
		)

		t.test(
			"길이 환산 계수를 바꾸면 사거리(m)만 같은 비율로 바뀌고, 속도(km/h)는 종류 비율(Config.Speed)을 따른다(모든 항목)",
			function()
				local data = fresh()
				local before = {}
				for _, entry in data.Ids() do
					local detail = data.Detail(entry.Kind, entry.Id)
					for _, each in detail.Lines do
						if each.Unit == "km/h" or each.Unit == "m" then
							before[entry.Id .. "|" .. each.Key .. "|" .. tostring(each.WeaponId)] = each.Number
						end
					end
				end
				data.Config.Game.MetersPerStud = data.Config.Game.MetersPerStud * 2
				local checked, speeds = 0, 0
				for _, entry in data.Ids() do
					local detail = data.Detail(entry.Kind, entry.Id)
					for _, each in detail.Lines do
						local was = before[entry.Id .. "|" .. each.Key .. "|" .. tostring(each.WeaponId)]
						if each.Unit == "m" then
							expect(each.Number).toBeNear(was * 2, 1e-6)
							checked += 1
						elseif each.Unit == "km/h" then
							expect(each.Number).toBeNear(was, 1e-9) -- D-383: 속도는 길이 환산 계수와 무관(종류 비율)
							speeds += 1
						end
					end
				end
				expect(checked).toBeGreaterThan(100)
				expect(speeds).toBeGreaterThan(100)
			end
		)

		t.test(
			"종류 비율을 바꾸면 그 종류의 속도 줄만 반비례로 바뀐다(궤도 비율 ×2 → 전차·자주포 환산 속도 ÷2, 제트기는 그대로)",
			function()
				local data = fresh()
				local tank = line(data.Detail("Vehicle", "Eq_Tank_05"), "MaxSpeed").Number
				local jet = line(data.Detail("Vehicle", "Eq_Fighter_17"), "MaxSpeed").Number
				data.Config.Speed.Classes.Tracked.Ratio = data.Config.Speed.Classes.Tracked.Ratio * 2
				expect(line(data.Detail("Vehicle", "Eq_Tank_05"), "MaxSpeed").Number).toBeNear(tank / 2, 1e-9)
				expect(line(data.Detail("Vehicle", "Eq_Fighter_17"), "MaxSpeed").Number).toBeNear(jet, 1e-9)
			end
		)

		t.test(
			"실제 최고 속도(SpeedKmh)가 있는 기종은 실제 값 그대로, 라벨은 '(환산)' 이 아니다",
			function()
				local data = fresh()
				local info = data.Registry.Vehicles.Info.Eq_Tank_05
				expect(info.SpeedKmh).toBe(45.4) -- D-384: Tiger I 실제 최고 속도(도로)가 채워져 있다
				local real = line(data.Detail("Vehicle", "Eq_Tank_05"), "MaxSpeed")
				expect(real.Number).toBeNear(45.4, 1e-9)
				expect(real.Label).toBe(data.Config.Strings.ItemDetail.Labels.MaxSpeed)
				-- 칸이 비어 있는 기종(SCR-270 레이더차)은 환산 라벨
				expect(data.Registry.Vehicles.Info.Eq_Radar_06.SpeedKmh).toBeNil()
				expect(line(data.Detail("Vehicle", "Eq_Radar_06"), "MaxSpeed").Label).toBe(
					data.Config.Strings.ItemDetail.Labels.MaxSpeedEst
				)
				-- 칸을 채우고 같은 규칙으로 게임 속도를 다시 정하면(장비 확장) 상세는 그 실제 값을 보인다
				local roster = table.clone(data.Roster)
				for index, entry in roster do
					if entry.Id == "Eq_Tank_05" then
						local copy = table.clone(entry)
						copy.SpeedKmh = 40
						roster[index] = copy
					end
				end
				local rebuilt = fresh({ Roster = roster })
				local speed = line(rebuilt.Detail("Vehicle", "Eq_Tank_05"), "MaxSpeed")
				expect(speed.Number).toBeNear(40, 1e-9)
				expect(speed.Label).toBe(rebuilt.Config.Strings.ItemDetail.Labels.MaxSpeed)
				expect(speed.Value).toBe("40 km/h")
			end
		)

		t.test(
			"속도 하한(D-404)에 걸린 기종도 상점 상세는 실제 속도 칸 값을 그대로 보인다(게임 속도 Raw 만 하한 값)",
			function()
				local data = fresh()
				-- Renault FT: 실제 7 km/h → 게임 속도는 궤도 하한 20.8 studs/초, 화면은 7 km/h
				local tank = line(data.Detail("Vehicle", "Eq_Tank_01"), "MaxSpeed")
				expect(tank.Raw).toBeNear(20.8, 1e-9)
				expect(tank.Number).toBeNear(7, 1e-9)
				expect(tank.Value).toBe("7 km/h")
				expect(tank.Label).toBe(data.Config.Strings.ItemDetail.Labels.MaxSpeed)
				-- 하한에 걸린 프로펠러기: 최고 속도는 실제 값, 최소 비행 속도는 같은 배율로 되돌린 값(최저 < 최고)
				local original = data.Config.Aircraft.Stats.Mil_Bomber_T1
				for id, kmh in { Eq_Bomber_01 = 157, Eq_Bomber_02 = 135 } do
					local detail = data.Detail("Vehicle", id)
					local top = line(detail, "MaxSpeed")
					local minimum = line(detail, "MinFlightSpeed")
					expect({ id, top.Number }).toEqual({ id, kmh })
					expect(top.Label).toBe(data.Config.Strings.ItemDetail.Labels.MaxSpeed)
					expect(minimum.Number).toBeNear(original.MinFlightSpeed / original.MaxSpeed * kmh, 1e-6)
					expect(minimum.Number < top.Number).toBe(true)
					expect(minimum.Label).toBe(data.Config.Strings.ItemDetail.Labels.MinFlightSpeed)
					-- 게임에서 실제로 쓰는 속도(Raw)는 프로펠러 하한 70 studs/초
					expect(top.Raw).toBeNear(70, 1e-9)
				end
				expect(line(data.Detail("Vehicle", "Eq_Fighter_01"), "MaxSpeed").Number).toBeNear(182, 1e-9)
				-- 하한에 걸리지 않은 기종은 그대로(Tiger I 45.4)
				expect(line(data.Detail("Vehicle", "Eq_Tank_05"), "MaxSpeed").Number).toBeNear(45.4, 1e-9)
			end
		)

		t.test("숫자 표기: 천 단위 쉼표, 소수 끝의 0 은 뗀다", function()
			local detail = base.Detail("Vehicle", "Mil_Tank_T1")
			expect(line(detail, "Health").Value).toBe("3,000")
			local mod = base.Detail("Mod", "Mod_Health")
			expect(line(mod, "Effect.Health").Value).toBe("+50%") -- 1.5 배 → +50.0 → +50
			local fighter = base.Detail("Vehicle", "Mil_Fighter_T1")
			expect(line(fighter, "MinFlightSpeed").Value).toBe("700 km/h") -- 70 studs ÷ 제트기 비율 0.1(환산)
		end)
	end)

	----------------------------------------------------------------------
	t.describe(
		"같은 출처: 판정이 읽는 값 = 화면 값(데이터를 바꾸면 둘이 같이 바뀐다)",
		function()
			-- 변이 한 건: 데이터 값을 바꾸고, 화면 줄의 원본 값(Raw)이 판정 함수가 읽는 값과 같고 바꾼 값을 따라가는지 본다.
			local function mutationCase(name, kind, id, key, weaponId, mutate, judged, expected)
				t.test(name, function()
					local data = fresh()
					local before = line(data.Detail(kind, id), key, weaponId)
					expect(before ~= nil).toBe(true)
					mutate(data.Config, data)
					local after = line(data.Detail(kind, id), key, weaponId)
					expect(after ~= nil).toBe(true)
					expect(judged(data)).toBe(expected) -- 판정 함수가 바뀐 값을 읽는다
					expect(after.Raw).toBe(expected) -- 화면의 원본 값도 같다
					expect(after.Raw ~= before.Raw).toBe(true) -- 바뀌었다
				end)
			end

			local function drive(data, id)
				return data.Rules.VehicleRules.driveStats(data.Config.Vehicle, id)
			end

			mutationCase(
				"체력(전차): VehicleRules.maxHealth",
				"Vehicle",
				"Mil_Tank_T1",
				"Health",
				nil,
				function(config)
					config.Vehicle.Stats.Mil_Tank_T1.MaxHealth = 4242
				end,
				function(data)
					return data.Rules.VehicleRules.maxHealth(data.Config.Vehicle, "Mil_Tank_T1")
				end,
				4242
			)

			mutationCase(
				"체력(장비 Tiger I): 장비 확장 표 Config.Vehicle.Stats.Eq_Tank_05",
				"Vehicle",
				"Eq_Tank_05",
				"Health",
				nil,
				function(config)
					config.Vehicle.Stats.Eq_Tank_05.MaxHealth = 777
				end,
				function(data)
					return data.Rules.VehicleRules.maxHealth(data.Config.Vehicle, "Eq_Tank_05")
				end,
				777
			)

			mutationCase(
				"지상 속도(전차): VehicleDrive.topSpeed",
				"Vehicle",
				"Mil_Tank_T1",
				"MaxSpeed",
				nil,
				function(config)
					config.Vehicle.Stats.Mil_Tank_T1.Drive.MaxSpeed = 99
				end,
				function(data)
					return data.Rules.VehicleDrive.topSpeed(drive(data, "Mil_Tank_T1"), nil)
				end,
				99
			)

			mutationCase(
				"지상 속도(민간 차량 1): VehicleDrive.topSpeed",
				"Vehicle",
				"Civ_Vehicle_1",
				"MaxSpeed",
				nil,
				function(config)
					config.Vehicle.Stats.Civ_Vehicle_1.Drive.MaxSpeed = 123
				end,
				function(data)
					return data.Rules.VehicleDrive.topSpeed(drive(data, "Civ_Vehicle_1"), nil)
				end,
				123
			)

			mutationCase(
				"항공 최대 속도(전투기): AircraftDrive.maxSpeed3D",
				"Vehicle",
				"Mil_Fighter_T1",
				"MaxSpeed",
				nil,
				function(config)
					config.Aircraft.Stats.Mil_Fighter_T1.MaxSpeed = 321
				end,
				function(data)
					return data.Rules.AircraftDrive.maxSpeed3D(
						"FixedWing",
						data.Config.Aircraft.Stats.Mil_Fighter_T1,
						nil
					)
				end,
				321
			)

			mutationCase(
				"최소 비행 속도(전투기): 비행 규칙이 읽는 Config.Aircraft.Stats.MinFlightSpeed",
				"Vehicle",
				"Mil_Fighter_T1",
				"MinFlightSpeed",
				nil,
				function(config)
					config.Aircraft.Stats.Mil_Fighter_T1.MinFlightSpeed = 77
				end,
				function(data)
					return data.Config.Aircraft.Stats.Mil_Fighter_T1.MinFlightSpeed
				end,
				77
			)

			mutationCase(
				"헬기 최대 속도: 수평 최고 속도 Config.Aircraft.Stats.MaxSpeed",
				"Vehicle",
				"Mil_Heli_T1",
				"MaxSpeed",
				nil,
				function(config)
					config.Aircraft.Stats.Mil_Heli_T1.MaxSpeed = 55
				end,
				function(data)
					return data.Config.Aircraft.Stats.Mil_Heli_T1.MaxSpeed
				end,
				55
			)

			mutationCase(
				"함선 최대 속도(구축함): ShipDrive.maxSpeed",
				"Vehicle",
				"Mil_Destroyer_T1",
				"MaxSpeed",
				nil,
				function(config)
					config.Ship.Stats.Mil_Destroyer_T1.MaxSpeed = 77
				end,
				function(data)
					return data.Rules.ShipDrive.maxSpeed(data.Config.Ship.Stats.Mil_Destroyer_T1, nil)
				end,
				77
			)

			mutationCase(
				"무장 최대 사거리(전차 포): 서버가 투사체를 만드는 VehicleWeapon.projectileSpec 의 MaxRange",
				"Vehicle",
				"Mil_Tank_T1",
				"Weapon.Range",
				"VWpn_TankCannon_T1",
				function(config)
					config.VehicleWeapons.VWpn_TankCannon_T1.Projectile.MaxRange = 777
				end,
				function(data)
					local spec = data.Rules.VehicleWeapon.projectileSpec(
						data.Config.VehicleWeapons.VWpn_TankCannon_T1,
						{ x = 0, y = 0, z = 0 },
						{ x = 0, y = 0, z = 1 }
					)
					return spec.MaxRange
				end,
				777
			)

			mutationCase(
				"무장 1발 피해(전차 포): 투사체 폭발 피해",
				"Vehicle",
				"Mil_Tank_T1",
				"Weapon.Damage",
				"VWpn_TankCannon_T1",
				function(config)
					config.VehicleWeapons.VWpn_TankCannon_T1.Projectile.ExplosionDamage = 1234
				end,
				function(data)
					local spec = data.Rules.VehicleWeapon.projectileSpec(
						data.Config.VehicleWeapons.VWpn_TankCannon_T1,
						{ x = 0, y = 0, z = 0 },
						{ x = 0, y = 0, z = 1 }
					)
					return spec.Explosion.Damage
				end,
				1234
			)

			mutationCase(
				"장비 무장(Tiger I 의 전차 포 사본): Info.Weapons 의 확장 무기 키를 따라간다",
				"Vehicle",
				"Eq_Tank_05",
				"Weapon.Damage",
				nil,
				function(config, data)
					local key = data.Registry.Vehicles.Info.Eq_Tank_05.Weapons[1].WeaponId
					config.VehicleWeapons[key].Projectile.ExplosionDamage = 4321
				end,
				function(data)
					local key = data.Registry.Vehicles.Info.Eq_Tank_05.Weapons[1].WeaponId
					return data.Rules.VehicleWeapon.projectileSpec(
						data.Config.VehicleWeapons[key],
						{ x = 0, y = 0, z = 0 },
						{ x = 0, y = 0, z = 1 }
					).Explosion.Damage
				end,
				4321
			)

			t.test("탑재량: 서버가 슬롯을 채우는 WeaponRules.newSlot 의 탄창 + 예비 탄", function()
				local data = fresh()
				local weapon = data.Config.VehicleWeapons.VWpn_TankCannon_T1
				weapon.MagazineSize = 7
				weapon.ReserveAmmo = 11
				local slot = data.Rules.WeaponRules.newSlot(weapon, "VWpn_TankCannon_T1", 0)
				expect(slot.Mag).toBe(7)
				expect(slot.Reserve).toBe(11)
				local ammo = line(data.Detail("Vehicle", "Mil_Tank_T1"), "Weapon.Ammo", "VWpn_TankCannon_T1")
				expect(ammo.Raw).toBe(slot.Mag + slot.Reserve)
				expect(ammo.Value).toBe("18발 (탄창 7 + 예비 11)")
			end)

			t.test(
				"좌석: 무장을 쏠 수 있는 좌석 = VehicleWeapon.checkOperator(서버 판정)가 정한다",
				function()
					local data = fresh()
					local seat = line(data.Detail("Vehicle", "Mil_Tank_T1"), "Weapon.Seat")
					expect(seat.Value).toBe(data.Config.Strings.Vehicle.RoleDriver)
					expect(data.Config.Projectile.Vehicle.DriverOnly).toBe(true)
					-- 승객도 쏘도록 바꾸면 서버 판정도 화면도 같이 바뀐다
					data.Config.Projectile.Vehicle.DriverOnly = false
					local ok = data.Rules.VehicleWeapon.checkOperator({
						SeatRole = "Passenger",
						VehicleAlive = true,
						WeaponId = "VWpn_TankCannon_T1",
						DriverOnly = data.Config.Projectile.Vehicle.DriverOnly,
					})
					expect(ok).toBe(data.Rules.VehicleWeapon.Code.Ok)
					local after = line(data.Detail("Vehicle", "Mil_Tank_T1"), "Weapon.Seat")
					expect(after.Value).toBe(
						data.Config.Strings.Vehicle.RoleDriver .. ", " .. data.Config.Strings.Vehicle.RolePassenger
					)
				end
			)

			mutationCase(
				"휴대 무기 1발 피해(권총)",
				"Weapon",
				"Wpn_Pistol_T1",
				"Weapon.Damage",
				nil,
				function(config)
					config.Weapons.Wpn_Pistol_T1.Damage = 31
				end,
				function(data)
					return data.Config.Weapons.Wpn_Pistol_T1.Damage
				end,
				31
			)

			t.test(
				"휴대 무기 사거리: 판정이 쓰는 Ballistics.effectiveRange(무기 Range 와 Config.Combat.MaxRange 중 작은 쪽)",
				function()
					local data = fresh()
					data.Config.Weapons.Wpn_Rifle_T1.Range = 5000
					data.Config.Combat.MaxRange = 1000
					local judged =
						data.Rules.Ballistics.effectiveRange(data.Config.Weapons.Wpn_Rifle_T1, data.Config.Combat)
					expect(judged).toBe(1000)
					local range = line(data.Detail("Weapon", "Wpn_Rifle_T1"), "Weapon.Range")
					expect(range.Raw).toBe(1000)
					expect(range.Derived).toBe(true) -- 필드(5000)가 아니라 판정 함수가 준 값
					data.Config.Combat.MaxRange = 9000
					expect(line(data.Detail("Weapon", "Wpn_Rifle_T1"), "Weapon.Range").Raw).toBe(5000)
				end
			)

			t.test("산탄총: 한 발 총 피해 = 펠릿 피해 × 펠릿 수", function()
				local detail = base.Detail("Weapon", "Wpn_Shotgun_T1")
				local cfg = base.Config.Weapons.Wpn_Shotgun_T1
				local damage = line(detail, "Weapon.Damage")
				expect(damage.Value).toBe(
					string.format("%d (%d발 × %d)", cfg.Damage * cfg.Pellets, cfg.Pellets, cfg.Damage)
				)
			end)

			t.test(
				"괴수 체력·속도: MonsterStats.compute / Flight.limits / Wading.speedFactor 가 읽는 같은 값",
				function()
					local data = fresh()
					local monster = data.Config.Monster
					monster.Family.Bio.MaxHealth = 70000
					monster.Family.Bio.WalkSpeed = 40
					monster.Flight.MaxSpeed = 100
					local id = "Bio_Air_T1"
					local item = data.Catalog.Items[id]
					local env = data.Rules.Habitat.environmentMultiplier(monster, item.Habitat, "Neutral")
					local stats = data.Rules.MonsterStats.compute(
						{ Config = monster, Upgrades = data.Config.Shop.Upgrades },
						{ Family = item.Family, Habitat = item.Habitat, Tier = item.Tier, EnvMultiplier = env }
					)
					local detail = data.Detail("Monster", id)
					expect(line(detail, "Health").Raw).toBe(stats.MaxHealth)
					expect(line(detail, "Speed.Ground").Raw).toBe(
						data.Rules.Flight.groundWalkSpeed(monster.Flight, true, stats.WalkSpeed)
					)
					expect(line(detail, "Speed.Air").Raw).toBe(
						data.Rules.Flight.limits(monster.Flight, stats.WalkSpeed).Horizontal
					)
					expect(line(detail, "Speed.Air").Raw).toBe(100) -- 수평 상한 MaxSpeed 로 잘린다
					local land = data.Detail("Monster", "Bio_Land_T1")
					local ground = line(land, "Speed.Ground").Raw
					expect(line(land, "Speed.Water").Raw).toBeNear(ground * monster.Wading.RiverSpeed)
					monster.Wading.RiverSpeed = 0.25
					expect(line(data.Detail("Monster", "Bio_Land_T1"), "Speed.Water").Raw).toBeNear(ground * 0.25)
				end
			)

			t.test(
				"바다형 괴수: 물·육지 환경 배율(Habitat.environmentMultiplier)이 체력·속도에 같이 반영된다",
				function()
					local data = fresh()
					local detail = data.Detail("Monster", "Bio_Sea_T1")
					local monster = data.Config.Monster
					local water = line(detail, "HealthWater").Raw
					local land = line(detail, "HealthLand").Raw
					expect(water).toBeNear(land * monster.Environment.Sea.Water.MaxHealth)
					expect(line(detail, "Speed.Water").Raw).toBeNear(
						line(detail, "Speed.Ground").Raw * monster.Environment.Sea.Water.WalkSpeed
					)
					monster.Environment.Sea.Water.MaxHealth = 2
					expect(line(data.Detail("Monster", "Bio_Sea_T1"), "HealthWater").Raw).toBeNear(land * 2)
				end
			)

			t.test(
				"괴수 근접 공격: 사거리 = Melee.Range × 서식지 배율, 피해 = 계열 AttackDamage × 배율",
				function()
					local data = fresh()
					local detail = data.Detail("Monster", "Bio_Land_T1")
					expect(line(detail, "Weapon.Range").Raw).toBeNear(data.Config.Monster.Melee.Range)
					expect(line(detail, "Weapon.Damage").Raw).toBeNear(data.Config.Monster.Family.Bio.AttackDamage)
					data.Config.Monster.Melee.Range = 50
					data.Config.Monster.Family.Bio.AttackDamage = 120
					local after = data.Detail("Monster", "Bio_Land_T1")
					expect(line(after, "Weapon.Range").Raw).toBeNear(50)
					expect(line(after, "Weapon.Damage").Raw).toBeNear(120)
				end
			)

			t.test("플레어 개수: Flare.countFor(서버 FlareService 와 같은 함수)", function()
				local data = fresh()
				data.Config.Flare.Counts.Mil_Fighter_T1 = 3
				local judged = data.Rules.Flare.countFor(data.Config.Flare, "Eq_Fighter_09", "Mil_Fighter_T1")
				expect(judged).toBe(3)
				expect(line(data.Detail("Vehicle", "Eq_Fighter_09"), "Feature.Flare").Value).toBe("3발")
				data.Config.Flare.CountOverrides.Eq_Fighter_09 = 6
				expect(line(data.Detail("Vehicle", "Eq_Fighter_09"), "Feature.Flare").Value).toBe("6발")
			end)

			t.test(
				"레이더 탐지 반경: Config.Radar.Radius × 장비 단계 배율(서버 RadarService 와 같은 식)",
				function()
					local data = fresh()
					local info = data.Registry.Vehicles.Info.Eq_Radar_06
					local radius = data.Config.Radar.Radius[info.Radar]
						* data.Config.Equipment.RadarRange[info.EquipmentTier]
					expect(line(data.Detail("Vehicle", "Eq_Radar_06"), "Feature.Radar").Raw).toBeNear(radius)
					data.Config.Radar.Radius[info.Radar] = 2000
					expect(line(data.Detail("Vehicle", "Eq_Radar_06"), "Feature.Radar").Raw).toBeNear(
						2000 * data.Config.Equipment.RadarRange[info.EquipmentTier]
					)
				end
			)

			t.test("항모 수리: Config.Carrier.Repair 의 반경·주기·비율", function()
				local data = fresh()
				data.Config.Carrier.Repair.Radius = 500
				local feature = line(data.Detail("Vehicle", "Mil_Carrier_T1"), "Feature.CarrierRepair")
				expect(feature.Raw).toBe(500)
				expect(string.find(feature.Value, "140 m", 1, true) ~= nil).toBe(true) -- 500 studs × 0.28
			end)

			t.test("개조 효과: ModRules.effects 가 읽는 Config.Mod.Effects", function()
				local data = fresh()
				data.Config.Mod.Effects.HealthScale = 2
				expect(
					data.Rules.ModRules.effects(data.Config.Mod, data.Env.Data.Mods, { "Mod_Health" }, nil).HealthScale
				).toBe(2)
				expect(line(data.Detail("Mod", "Mod_Health"), "Effect.Health").Value).toBe("+100%")
				data.Config.Mod.Effects.DetectionScale = 0.5
				expect(line(data.Detail("Mod", "Mod_Reflector"), "Effect.Detection").Value).toBe("-50%")
			end)

			t.test(
				"무기 거치: 거치 무기별 사거리·피해·탑재량·좌석이 차량 무기 표에서 온다",
				function()
					local data = fresh()
					data.Config.VehicleWeapons.VWpn_MountRifle_T1.Projectile.MaxRange = 500
					local detail = data.Detail("Mod", "Mod_WeaponMount")
					expect(line(detail, "Weapon.Range", "VWpn_MountRifle_T1").Raw).toBe(500)
					expect(#linesOf(detail, "Weapons")).toBe(16) -- 거치 무기 4종 × (사거리·피해·탑재량·좌석)
				end
			)

			t.test("망원경: 최대 확대 = Config.Radar.Binoculars.MaxZoom", function()
				local data = fresh()
				data.Config.Radar.Binoculars.MaxZoom = 7
				expect(line(data.Detail("Tool", "Mil_Binoculars_T1"), "Feature.Zoom").Value).toBe("최대 7배")
			end)
		end
	)

	----------------------------------------------------------------------
	t.describe("소스에 손으로 적은 게임 수치가 없다", function()
		-- 주석·글자 상수를 빼고 남은 코드에서 숫자 리터럴을 찾는다. 허용: 0 과 1 같은 구조 값(없음·있음·세기)뿐.
		local function numberLiterals(path)
			local source = t.readFile(path)
			source = string.gsub(source, "%-%-[^\n]*", "") -- 한 줄 주석
			source = string.gsub(source, '"[^"\n]*"', '""') -- 글자 상수
			local found = {}
			for token in string.gmatch(source, "[%w_%.]+") do
				if string.match(token, "^%d") ~= nil then
					found[token] = (found[token] or 0) + 1
				end
			end
			return found
		end

		t.test("Logic/ItemDetail 의 숫자 리터럴은 0·1 뿐이다", function()
			for token in numberLiterals("src/shared/Logic/ItemDetail.luau") do
				if token ~= "0" and token ~= "1" then
					error("손으로 적은 숫자 상수: " .. token, 0)
				end
			end
		end)

		t.test("src/shared/ItemDetailSource 에도 숫자 상수가 없다", function()
			expect(next(numberLiterals("src/shared/ItemDetailSource.luau"))).toBeNil()
		end)

		t.test("Logic/ItemDetail 은 순수하다(require·Roblox 전역 없음)", function()
			local source = t.readFile("src/shared/Logic/ItemDetail.luau")
			expect(string.find(source, "require(", 1, true)).toBeNil()
			for _, word in { "game:", "workspace", "Instance.new", "Vector3.new", "task%.", "Enum%." } do
				expect(string.find(source, word)).toBeNil()
			end
		end)
	end)

	----------------------------------------------------------------------
	t.describe("모든 구매·해금·소환 항목의 상세 생성(실제 목록 전수)", function()
		local entries = base.Ids()
		local seenSection = {}
		for index, name in base.Config.ItemDetail.SectionOrder do
			seenSection[name] = index
		end

		t.test(
			"대상 항목이 충분하다: 카탈로그 상품 전부 + 차량 레지스트리 전부 + 개조 5종",
			function()
				local count = 0
				for _ in base.Catalog.Items do
					count += 1
				end
				expect(#entries >= count).toBe(true)
				for _, id in base.Catalog.Order do
					local found = false
					for _, entry in entries do
						if entry.Id == id then
							found = true
						end
					end
					expect(found).toBe(true)
				end
				for _, id in base.Registry.Vehicles.List do
					expect(base.Detail(nil, id) ~= nil).toBe(true)
				end
				expect(#entries).toBeGreaterThan(130)
			end
		)

		t.test("모든 항목: 오류 없이 만들어지고 이름·ID 가 있다", function()
			for _, entry in entries do
				local ok, detail = pcall(base.Detail, entry.Kind, entry.Id)
				if not ok then
					error(entry.Id .. ": 상세 생성 오류 — " .. tostring(detail), 0)
				end
				if detail == nil then
					error(entry.Id .. ": 상세가 nil", 0)
				end
				expect(detail.Id).toBe(entry.Id)
				expect(#detail.Name > 0).toBe(true)
				expect(#detail.Lines > 0).toBe(true)
			end
		end)

		t.test(
			"kind 를 주지 않아도 데이터로 같은 상세가 나온다(상점·소환·차고·괴수 선택 화면이 같은 입력을 쓴다)",
			function()
				for _, entry in entries do
					local withKind = base.Detail(entry.Kind, entry.Id)
					local without = base.Detail(nil, entry.Id)
					expect(without ~= nil).toBe(true)
					expect(base.Logic.toText(base.Env, withKind)).toBe(base.Logic.toText(base.Env, without))
				end
			end
		)

		t.test(
			"모든 줄의 구조: 빈 라벨·빈 값·빈 출처 없음, 구역 이름·순서 규칙, 틀 문자(%s) 남지 않음, 단위 환산 일치",
			function()
				local env = base.Env
				local gameScale = env.Config.Game.MetersPerStud
				for _, entry in entries do
					local detail = base.Detail(entry.Kind, entry.Id)
					local lastSection = 0
					local keys = {}
					for _, each in detail.Lines do
						local where = entry.Id .. " " .. each.Key
						expect(#each.Label > 0).toBe(true)
						if #each.Value == 0 then
							error(where .. ": 값이 비어 있다", 0)
						end
						expect(#each.Source > 0).toBe(true)
						expect(string.find(each.Value, "%s", 1, true)).toBeNil()
						expect(string.find(each.Value, "%d", 1, true)).toBeNil()
						local order = seenSection[each.Section]
						if order == nil then
							error(where .. ": 알 수 없는 구역 " .. tostring(each.Section), 0)
						end
						if order < lastSection then
							error(where .. ": 구역 순서가 거꾸로다", 0)
						end
						lastSection = order
						local unique = each.Key .. "|" .. tostring(each.WeaponId)
						if keys[unique] then
							error(where .. ": 같은 키가 두 번 나온다", 0)
						end
						keys[unique] = true
						if each.Number ~= nil then
							expect(each.Number == each.Number).toBe(true) -- NaN 아님
							expect(math.abs(each.Number) < math.huge).toBe(true)
						end
						if each.Unit == "km/h" then
							expect(each.Number).toBeGreaterThan(0)
							-- D-383: 속도 줄 = 게임 속도(Raw) ÷ 종류 비율. 어느 종류든 하나의 비율과 맞아야 한다
							local matched = false
							for _, class in env.Config.Speed.Order do
								local ratio = env.Config.Speed.Classes[class].Ratio
								if math.abs(each.Number - each.Raw / ratio) < 1e-6 then
									matched = true
								end
							end
							-- D-404: 속도 하한에 걸린 기종은 실제 속도 칸 기준(Raw × 실제 km/h ÷ 하한 적용 게임 속도)
							local info = base.Registry.Vehicles.Info[entry.Id]
							if not matched and info ~= nil and info.SpeedKmh ~= nil then
								local class = env.Rules.Speed.classOf(env.Config.Speed, entry.Id, info.Group)
								local game = env.Rules.Speed.gameSpeed(env.Config.Speed, class, info.SpeedKmh)
								if game ~= nil and math.abs(each.Number - each.Raw * info.SpeedKmh / game) < 1e-6 then
									matched = true
								end
							end
							expect({ where, matched }).toEqual({ where, true })
							expect(string.find(each.Value, "km/h", 1, true) ~= nil).toBe(true)
						elseif each.Unit == "m" then
							expect(each.Number).toBeGreaterThan(0)
							expect(each.Number).toBeNear(each.Raw * gameScale, 1e-9)
						end
					end
				end
			end
		)

		t.test(
			"출처 필드: 필드를 그대로 읽은 줄(Derived 아님)은 Source 경로의 값이 Raw 와 같다",
			function()
				local direct = 0
				for _, entry in entries do
					local detail = base.Detail(entry.Kind, entry.Id)
					for _, each in detail.Lines do
						if each.Derived ~= true and each.Raw ~= nil then
							local value = resolve(base.Env, each.Source)
							if value ~= each.Raw then
								error(
									entry.Id
										.. " "
										.. each.Key
										.. ": 출처 "
										.. each.Source
										.. " = "
										.. tostring(value)
										.. ", 화면 원본 "
										.. tostring(each.Raw),
									0
								)
							end
							direct += 1
						end
					end
				end
				expect(direct).toBeGreaterThan(300)
			end
		)

		t.test("차량: 체력·최대 속도가 있고 양수이며 판정 함수 값과 같다", function()
			for _, id in base.Registry.Vehicles.List do
				local info = base.Registry.Vehicles.Info[id]
				local detail = base.Detail(nil, id)
				expect(detail.Kind).toBe("Vehicle")
				local health = line(detail, "Health")
				if health == nil then
					error(id .. ": 체력 줄이 없다(Config.Vehicle.Stats 누락?)", 0)
				end
				expect(health.Raw).toBe(base.Rules.VehicleRules.maxHealth(base.Config.Vehicle, id))
				local speed = line(detail, "MaxSpeed")
				if speed == nil then
					error(id .. ": 최대 속도 줄이 없다", 0)
				end
				expect(speed.Raw).toBeGreaterThan(0)
				if info.Class == "Ground" then
					expect(speed.Raw).toBe(
						base.Rules.VehicleDrive.topSpeed(
							base.Rules.VehicleRules.driveStats(base.Config.Vehicle, id),
							nil
						)
					)
				elseif info.Class == "Ship" then
					expect(speed.Raw).toBe(base.Rules.ShipDrive.maxSpeed(base.Config.Ship.Stats[id], nil))
				else
					expect(speed.Raw).toBe(base.Config.Aircraft.Stats[id].MaxSpeed)
				end
			end
		end)

		t.test(
			"최소 비행 속도 줄은 고정익 항공기에만 있다(헬기·지상·함선은 숨긴다)",
			function()
				for _, id in base.Registry.Vehicles.List do
					local info = base.Registry.Vehicles.Info[id]
					local detail = base.Detail(nil, id)
					local expected = info.Class == "Air" and info.FlightModel == "FixedWing"
					expect(line(detail, "MinFlightSpeed") ~= nil).toBe(expected)
					if expected then
						expect(line(detail, "MinFlightSpeed").Raw).toBe(base.Config.Aircraft.Stats[id].MinFlightSpeed)
						expect(line(detail, "MinFlightSpeed").Raw < line(detail, "MaxSpeed").Raw).toBe(true)
					end
				end
			end
		)

		t.test(
			"차량 무장: 무장이 있으면 이름·사거리·피해·탑재량·좌석이 전부 있고, 없는 차량에는 무장 구역이 없다",
			function()
				local armed, unarmed = 0, 0
				for _, id in base.Registry.Vehicles.List do
					local detail = base.Detail(nil, id)
					local slots = base.Rules.VehicleWeapon.weaponsOfMounted(base.Registry.Vehicles, id, nil)
					local weaponLines = linesOf(detail, "Weapons")
					if #slots == 0 then
						unarmed += 1
						expect(#weaponLines).toBe(0)
					else
						armed += 1
						expect(#weaponLines).toBe(#slots * 4)
						for _, slot in slots do
							local range = line(detail, "Weapon.Range", slot.WeaponId)
							local damage = line(detail, "Weapon.Damage", slot.WeaponId)
							local ammo = line(detail, "Weapon.Ammo", slot.WeaponId)
							local seat = line(detail, "Weapon.Seat", slot.WeaponId)
							if range == nil or damage == nil or ammo == nil or seat == nil then
								error(id .. " " .. slot.WeaponId .. ": 무장 줄이 빠졌다", 0)
							end
							expect(range.Group).toBe(base.Config.Strings.VehicleWeapon.Names[slot.WeaponId])
							expect(range.Raw).toBeGreaterThan(0)
							expect(damage.Raw).toBeGreaterThan(0)
							expect(ammo.Raw).toBeGreaterThan(0)
							expect(#seat.Value > 0).toBe(true)
						end
					end
				end
				expect(armed).toBeGreaterThan(50)
				expect(unarmed).toBeGreaterThan(5)
			end
		)

		t.test("휴대 무기: 사거리·피해·탑재량이 있고 체력·속도·좌석은 없다", function()
			local count = 0
			for _, entry in entries do
				if entry.Kind == "Weapon" then
					count += 1
					local detail = base.Detail(entry.Kind, entry.Id)
					expect(detail.Kind).toBe("Weapon")
					expect(line(detail, "Weapon.Range") ~= nil).toBe(true)
					expect(line(detail, "Weapon.Damage") ~= nil).toBe(true)
					expect(line(detail, "Weapon.Ammo") ~= nil).toBe(true)
					expect(line(detail, "Weapon.Seat")).toBeNil()
					expect(line(detail, "Health")).toBeNil()
					expect(#linesOf(detail, "Speed")).toBe(0)
					expect(line(detail, "Weapon.Range").Raw).toBe(
						base.Rules.Ballistics.effectiveRange(base.Config.Weapons[entry.Id], base.Config.Combat)
					)
				end
			end
			expect(count).toBe(20) -- 군 소총 15 + 군 로켓 발사기 1(D-399) + 민간 무기 4
		end)

		t.test(
			"괴수 14종: 체력·지상 속도·근접 공격이 있고, 공중 속도는 비행 서식(항공형)에만 있다",
			function()
				local count = 0
				for _, entry in entries do
					if entry.Kind == "Monster" then
						count += 1
						local detail = base.Detail(entry.Kind, entry.Id)
						local item = base.Catalog.Items[entry.Id]
						local habitat = base.Env.Data.Habitats.Info[item.Habitat]
						expect(line(detail, "Health") ~= nil or line(detail, "HealthWater") ~= nil).toBe(true)
						expect(line(detail, "Speed.Ground") ~= nil).toBe(true)
						expect(line(detail, "Speed.Air") ~= nil).toBe(habitat.CanFly == true)
						expect(line(detail, "Weapon.Range") ~= nil).toBe(true)
						expect(line(detail, "Weapon.Damage") ~= nil).toBe(true)
						expect(line(detail, "Weapon.Ammo")).toBeNil() -- 탑재량 해당 없음
						expect(line(detail, "Weapon.Seat")).toBeNil() -- 좌석 해당 없음
						-- 물 속도: 바다형(물에 의존) 또는 걸어서 건너는 육지형만
						local wades = base.Rules.Wading.appliesTo(base.Config.Monster.Wading, item.Habitat)
						expect(line(detail, "Speed.Water") ~= nil).toBe(habitat.WaterDependent == true or wades)
					end
				end
				expect(count).toBe(14)
			end
		)

		t.test("개조 5종과 망원경: 효과·기능·무장 줄이 있다", function()
			for _, id in base.Env.Data.Mods.List do
				local detail = base.Detail("Mod", id)
				expect(#detail.Lines > 0).toBe(true)
			end
			local tool = base.Detail("Tool", "Mil_Binoculars_T1")
			expect(#linesOf(tool, "Features")).toBe(2)
			expect(#linesOf(tool, "Weapons")).toBe(0)
		end)

		t.test("알 수 없는 항목은 nil 이다(오류가 아니다)", function()
			expect(base.Detail(nil, "No_Such_Item")).toBeNil()
			expect(base.Detail("Vehicle", "No_Such_Item")).toBeNil()
			expect(base.Detail("Monster", "No_Such_Item")).toBeNil()
			expect(base.Logic.build(base.Env, nil, 123)).toBeNil()
		end)
	end)

	----------------------------------------------------------------------
	t.describe("해당 없는 줄은 숨긴다", function()
		t.test(
			"지상 차량·함선·헬기에는 최소 비행 속도 줄이 없고 전투기에는 있다",
			function()
				expect(line(base.Detail("Vehicle", "Mil_Tank_T1"), "MinFlightSpeed")).toBeNil()
				expect(line(base.Detail("Vehicle", "Mil_Destroyer_T1"), "MinFlightSpeed")).toBeNil()
				expect(line(base.Detail("Vehicle", "Mil_Heli_T1"), "MinFlightSpeed")).toBeNil()
				expect(line(base.Detail("Vehicle", "Mil_Fighter_T1"), "MinFlightSpeed") ~= nil).toBe(true)
			end
		)

		t.test("비무장 차량(민간 차량·레이더 차량·항모)에는 무장 구역이 없다", function()
			for _, id in { "Civ_Vehicle_1", "Mil_RadarTruck_T1", "Mil_Carrier_T1", "Mil_PatrolPlane_T1" } do
				expect(#linesOf(base.Detail("Vehicle", id), "Weapons")).toBe(0)
			end
		end)

		t.test(
			"육지 괴수에는 공중 속도 줄이 없고 비행 서식 괴수에는 있다; 비행을 끄면 숨는다",
			function()
				expect(line(base.Detail("Monster", "Bio_Land_T1"), "Speed.Air")).toBeNil()
				expect(line(base.Detail("Monster", "Bio_Sea_T1"), "Speed.Air")).toBeNil()
				expect(line(base.Detail("Monster", "Bio_Air_T1"), "Speed.Air") ~= nil).toBe(true)
				local data = fresh()
				data.Config.Monster.Flight.Enabled = false
				expect(line(data.Detail("Monster", "Bio_Air_T1"), "Speed.Air")).toBeNil()
				expect(line(data.Detail("Monster", "Bio_Air_T1"), "Feature.Flight")).toBeNil()
			end
		)

		t.test(
			"값이 0·없음이면 줄을 만들지 않는다(체력 0, 속도 0, 무기 피해 0, 예비 탄 없는 탑재량은 탄창만)",
			function()
				local data = fresh()
				data.Config.Vehicle.Stats.Mil_Tank_T1.MaxHealth = 0
				expect(line(data.Detail("Vehicle", "Mil_Tank_T1"), "Health")).toBeNil()
				data.Config.Vehicle.Stats.Mil_Tank_T1.Drive.MaxSpeed = 0
				expect(line(data.Detail("Vehicle", "Mil_Tank_T1"), "MaxSpeed")).toBeNil()
				data.Config.Weapons.Wpn_Pistol_T1.Damage = 0
				expect(line(data.Detail("Weapon", "Wpn_Pistol_T1"), "Weapon.Damage")).toBeNil()
				expect(line(data.Detail("Weapon", "Wpn_Pistol_T1"), "Weapon.Range") ~= nil).toBe(true)
				data.Config.Weapons.Wpn_Pistol_T1.ReserveAmmo = 0
				expect(line(data.Detail("Weapon", "Wpn_Pistol_T1"), "Weapon.Ammo").Value).toBe(
					"12발 (탄창 12 + 예비 0)"
				)
			end
		)

		t.test("Config 의 항목이 통째로 빠져도 오류 없이 그 줄만 숨는다", function()
			local data = fresh()
			data.Config.Aircraft.Stats.Mil_Fighter_T1 = nil
			local detail = data.Detail("Vehicle", "Mil_Fighter_T1")
			expect(detail ~= nil).toBe(true)
			expect(line(detail, "MaxSpeed")).toBeNil()
			expect(line(detail, "Health") ~= nil).toBe(true)
			data.Config.VehicleWeapons.VWpn_AutoCannon_T1 = nil
			expect(line(data.Detail("Vehicle", "Mil_Fighter_T1"), "Weapon.Range", "VWpn_AutoCannon_T1")).toBeNil()
		end)

		t.test("승객석이 없는 차량(자주포·레이더 차량)에는 승객석 줄이 없다", function()
			expect(line(base.Detail("Vehicle", "Mil_Artillery_T1"), "Feature.Passengers")).toBeNil()
			expect(line(base.Detail("Vehicle", "Mil_Tank_T1"), "Feature.Passengers") ~= nil).toBe(true)
		end)
	end)

	----------------------------------------------------------------------
	t.describe("기능 목록: 데이터 술어로 정한다(있는 항목과 없는 항목)", function()
		local function has(id, feature, kind)
			return line(base.Detail(kind or nil, id), "Feature." .. feature) ~= nil
		end

		local cases = {
			{ "Passengers", "Mil_Tank_T1", "Mil_Artillery_T1" },
			{ "Flare", "Mil_Fighter_T1", "Mil_Heli_T1" },
			{ "Flare", "Mil_Bomber_T1", "Mil_Tank_T1" },
			{ "Radar", "Mil_RadarTruck_T1", "Mil_Tank_T1" },
			{ "Radar", "Mil_PatrolPlane_T1", "Mil_Fighter_T1" },
			{ "DeckSummon", "Mil_Carrier_T1", "Mil_Destroyer_T1" },
			{ "DeckSpawn", "Mil_Carrier_T1", "Mil_Battleship_T1" },
			{ "CarrierRepair", "Mil_Carrier_T1", "Mil_Destroyer_T1" },
			{ "GunReticle", "Mil_Tank_T1", "Mil_Fighter_T1" },
			{ "GunReticle", "Mil_Artillery_T1", "Mil_Apc_T1" },
			{ "CoordinateFire", "Mil_Artillery_T1", "Mil_Tank_T1" },
			{ "CoordinateFire", "Mil_Heli_T1", "Mil_Battleship_T1" },
			{ "GuidedLock", "Mil_MissileLauncher_T1", "Mil_Heli_T1" },
			{ "GuidedLock", "Mil_Fighter_T1", "Mil_Artillery_T1" },
			{ "Flight", "Bio_Air_T1", "Bio_Land_T1" },
			{ "WaterBound", "Bio_Sea_T1", "Bio_Land_T1" },
			{ "Ability", "Bio_Land_T1", "Mil_Tank_T1" },
			{ "FireMode", "Wpn_Rifle_T1", "Mil_Tank_T1" },
			{ "Zoom", "Mil_Binoculars_T1", "Wpn_Rifle_T1" },
			{ "CoordinateShare", "Mil_Binoculars_T1", "Wpn_Pistol_T1" },
			{ "Camo", "Mod_Camo", "Mod_Health" },
			{ "WeaponMount", "Mod_WeaponMount", "Mod_Camo" },
		}
		for _, case in cases do
			t.test(case[1] .. ": " .. case[2] .. " 에는 있고 " .. case[3] .. " 에는 없다", function()
				expect(has(case[2], case[1])).toBe(true)
				expect(has(case[3], case[1])).toBe(false)
			end)
		end

		t.test(
			"기능 표의 모든 기능이 위 시험에서 한 번 이상 있는 항목으로 확인된다(빠진 기능 없음)",
			function()
				local covered = {}
				for _, case in cases do
					covered[case[1]] = true
				end
				for _, feature in base.Logic.Features do
					if not covered[feature.Id] then
						error("기능 " .. feature.Id .. " 의 있음/없음 시험이 없다", 0)
					end
				end
			end
		)

		t.test(
			"장비(Eq_) 항목도 기본 ID(EquipmentBase)로 같은 기능을 얻는다: 장비 전투기에 플레어, 장비 전차에 포신 표시",
			function()
				expect(has("Eq_Fighter_09", "Flare")).toBe(true)
				expect(has("Eq_Bomber_10", "Flare")).toBe(true)
				expect(has("Eq_Tank_05", "GunReticle")).toBe(true)
				expect(has("Eq_Helicopter_05", "Flare")).toBe(false)
				expect(has("Eq_Ship_11", "DeckSummon")).toBe(true)
				expect(has("Eq_Ship_05", "DeckSummon")).toBe(false)
			end
		)

		t.test("기능 끄기: Config 의 켜짐·대상 표를 바꾸면 그 기능 줄이 사라진다", function()
			local data = fresh()
			local function featureOf(id, name)
				return line(data.Detail(nil, id), "Feature." .. name) ~= nil
			end
			data.Config.Flare.Enabled = false
			expect(featureOf("Mil_Fighter_T1", "Flare")).toBe(false)
			data.Config.GunReticle.Bases = {}
			expect(featureOf("Mil_Tank_T1", "GunReticle")).toBe(false)
			data.Config.VehicleWeapons.VWpn_Artillery_T1.Targeting = nil
			expect(featureOf("Mil_Artillery_T1", "CoordinateFire")).toBe(false)
			data.Config.VehicleWeapons.VWpn_Missile_T1.Targeting.TurnRate = nil
			expect(featureOf("Mil_MissileLauncher_T1", "GuidedLock")).toBe(false)
			expect(featureOf("Mil_MissileLauncher_T1", "CoordinateFire")).toBe(true)
			data.Config.Radar.Radius.Ground = nil
			expect(featureOf("Mil_RadarTruck_T1", "Radar")).toBe(false)
			data.Env.Data.Vehicles.Info.Mil_Carrier_T1.Deck = nil
			expect(featureOf("Mil_Carrier_T1", "DeckSummon")).toBe(false)
			expect(featureOf("Mil_Carrier_T1", "CarrierRepair")).toBe(false)
		end)

		t.test(
			"직사/곡사 전환·핵: 데이터에 없는 기능은 어떤 항목에도 나오지 않는다",
			function()
				for _, entry in base.Ids() do
					for _, each in base.Detail(entry.Kind, entry.Id).Lines do
						expect(string.find(each.Label, "전환", 1, true) == nil or each.Key == "Feature.Flight").toBe(
							true
						)
						expect(string.find(each.Label, "핵", 1, true)).toBeNil()
						expect(string.find(each.Label, "직사", 1, true)).toBeNil()
						expect(string.find(each.Label, "곡사", 1, true)).toBeNil()
					end
				end
			end
		)
	end)

	----------------------------------------------------------------------
	t.describe("설정·문구 구조", function()
		t.test("env 에 필요한 조각이 빠지면 newEnv 가 알려 준다", function()
			local broken = { Config = {}, Data = {}, Rules = {} }
			expect(function()
				base.Logic.newEnv(broken)
			end).toThrow()
			expect(function()
				base.Logic.newEnv(nil)
			end).toThrow()
		end)

		t.test("모든 기능에 문구(라벨·값 틀)가 있다", function()
			local strings = base.Config.Strings.ItemDetail
			for _, feature in base.Logic.Features do
				local text = strings.Features[feature.Id]
				expect(type(text)).toBe("table")
				expect(#text.Label > 0).toBe(true)
				expect(type(text.Value)).toBe("string")
			end
		end)

		t.test("라벨·구역·단위·값 틀이 전부 있다", function()
			local strings = base.Config.Strings.ItemDetail
			for _, name in base.Config.ItemDetail.SectionOrder do
				expect(type(strings.Sections[name])).toBe("string")
			end
			for _, key in { "Kmh", "Meter" } do
				expect(type(strings.Units[key])).toBe("string")
			end
			for _, key in { "WithUnit", "Ammo", "Pellets", "PercentUp", "PercentDown", "ListSeparator" } do
				expect(type(strings.Values[key])).toBe("string")
			end
			for _, key in { "Back", "RowHint", "Unavailable" } do
				expect(type(strings[key])).toBe("string")
			end
			-- 줄에 쓰인 모든 라벨이 문구 표에 있다(빈 라벨이 나오지 않는다는 전수 시험의 근거)
			for _, label in
				{
					"Health",
					"HealthWater",
					"HealthLand",
					"MaxSpeed",
					"MinFlightSpeed",
					"SpeedGround",
					"SpeedWater",
					"SpeedAir",
					"WeaponRange",
					"WeaponDamage",
					"WeaponAmmo",
					"WeaponSeat",
					"MeleeName",
					"MeleeDamage",
					"EffectHealth",
					"EffectSpeed",
					"EffectDetection",
				}
			do
				expect(type(strings.Labels[label])).toBe("string")
			end
		end)

		t.test(
			"화면 설정: 터치 대상(제목 줄·뒤로·행동 버튼)은 44px 이상이고 색은 {r,g,b}",
			function()
				local ui = base.Config.ItemDetail.Ui
				local minButton = t.load("shared/Config/Hud").MinButtonPx
				expect(ui.HeaderHeight >= minButton).toBe(true)
				expect(ui.BackWidth >= minButton).toBe(true)
				expect(ui.ActionWidth >= minButton).toBe(true)
				for key, value in ui do
					if string.match(key, "Color$") ~= nil then
						expect(#value).toBe(3)
						for _, channel in value do
							expect(channel >= 0 and channel <= 255).toBe(true)
						end
					end
				end
				expect(ui.LabelWidthRatio > 0 and ui.LabelWidthRatio < 1).toBe(true)
			end
		)

		t.test("구역 순서 표는 중복이 없고 줄이 쓰는 구역 5개를 모두 덮는다", function()
			local order = base.Config.ItemDetail.SectionOrder
			local seen = {}
			for _, name in order do
				expect(seen[name]).toBeNil()
				seen[name] = true
			end
			for _, name in { "Basic", "Speed", "Weapons", "Effects", "Features" } do
				expect(seen[name]).toBe(true)
			end
		end)

		t.test("toText: 구역 제목·무장 묶음·줄이 사람이 읽는 글자로 나온다", function()
			local text = base.Logic.toText(base.Env, base.Detail("Vehicle", "Mil_Tank_T1"))
			for _, word in
				{
					"(Mil_Tank_T1)",
					"[기본]",
					"[이동 속도]",
					"[무장]",
					"[기능]",
					"체력: 3,000",
					"최대 이동 속도(환산): 56.2 km/h",
					"최대 사거리: 252 m",
					"좌석: 운전석",
				}
			do
				if string.find(text, word, 1, true) == nil then
					error("상세 글자에 '" .. word .. "' 가 없다:\n" .. text, 0)
				end
			end
		end)
	end)
end
