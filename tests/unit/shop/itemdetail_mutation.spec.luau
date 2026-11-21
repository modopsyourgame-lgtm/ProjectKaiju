--!nonstrict
-- 상세 정보(Logic/ItemDetail, D-396) 변이 시험: 핵심 줄을 일부러 망가뜨린 사본을 만들어, 아래 '점검 묶음'이 그것을 잡는지 확인한다.
-- 점검 묶음 = 환산·같은 출처·숨김 규칙·기능 술어·괴수 서식별 속도의 대표 사례 확인. 원본은 모두 통과해야 하고, 변이본은 하나 이상 실패해야 한다.
-- 사용자 요청: 변이 시험(환산 계수 바꾸기, 숨김 규칙 삭제, 출처 필드 교체 …)이 잡히는지 확인한다.
local ItemDetailData = require("../../support/ItemDetailData")
local Mutate = require("../../support/Mutate")

return function(t)
	local expect = t.expect
	local PATH = "src/shared/Logic/ItemDetail.luau"

	-- 점검 묶음: 실패한 점검 이름 목록을 돌려준다(빈 목록 = 통과)
	local function battery(module)
		local failures = {}
		local function check(name, condition)
			if not condition then
				table.insert(failures, name)
			end
		end
		local function guarded(name, fn)
			local ok, err = pcall(fn)
			if not ok then
				table.insert(failures, name .. " (오류: " .. string.sub(tostring(err), 1, 80) .. ")")
			end
		end
		local function line(detail, key, weaponId)
			if detail == nil then
				return nil
			end
			for _, candidate in detail.Lines do
				if candidate.Key == key and (weaponId == nil or candidate.WeaponId == weaponId) then
					return candidate
				end
			end
			return nil
		end

		guarded("환경 만들기", function()
			local data = ItemDetailData.new(t, { ItemDetail = module })
			local rules, config = data.Rules, data.Config
			local scale = config.Game.MetersPerStud

			-- 전차: 체력·속도·무장
			local tank = data.Detail("Vehicle", "Mil_Tank_T1")
			local health = line(tank, "Health")
			check(
				"전차 체력 = VehicleRules.maxHealth",
				health ~= nil and health.Raw == rules.VehicleRules.maxHealth(config.Vehicle, "Mil_Tank_T1")
			)
			check(
				"전차 체력 출처 필드가 실제로 그 값이다",
				health ~= nil
					and config.Vehicle.Stats.Mil_Tank_T1.MaxHealth == health.Raw
					and health.Source == "Config.Vehicle.Stats.Mil_Tank_T1.MaxHealth"
			)
			local speed = line(tank, "MaxSpeed")
			local top = rules.VehicleDrive.topSpeed(rules.VehicleRules.driveStats(config.Vehicle, "Mil_Tank_T1"), nil)
			check("전차 속도 = topSpeed", speed ~= nil and speed.Raw == top)
			-- D-383: 속도 줄은 종류(궤도 차량) 비율로 되돌린 환산 km/h 이고, 실제 속도 칸이 비어 있으면 라벨이 "(환산)" 이다
			check(
				"전차 속도 km/h 환산(÷ 궤도 비율)",
				speed ~= nil
					and speed.Number ~= nil
					and math.abs(speed.Number - top / config.Speed.Classes.Tracked.Ratio) < 1e-9
			)
			check(
				"전차 속도 라벨은 환산 표시",
				speed ~= nil and speed.Label == config.Strings.ItemDetail.Labels.MaxSpeedEst
			)
			-- 옛 환산(studs → m → km/h)은 종류를 모를 때의 길이 환산으로 남아 있다
			check(
				"studs → km/h 길이 환산(× 0.28 × 3.6)",
				math.abs(module.kmh(data.Env, 100) - 100 * scale * 3.6) < 1e-9
			)
			local range = line(tank, "Weapon.Range", "VWpn_TankCannon_T1")
			check(
				"전차 포 사거리 m 환산",
				range ~= nil
					and range.Number ~= nil
					and math.abs(
							range.Number - config.VehicleWeapons.VWpn_TankCannon_T1.Projectile.MaxRange * scale
						)
						< 1e-9
			)
			check(
				"전차 포 사거리 출처",
				range ~= nil and range.Raw == config.VehicleWeapons.VWpn_TankCannon_T1.Projectile.MaxRange
			)
			check(
				"전차 포 1발 피해",
				line(tank, "Weapon.Damage", "VWpn_TankCannon_T1") ~= nil
					and line(tank, "Weapon.Damage", "VWpn_TankCannon_T1").Raw
						== config.VehicleWeapons.VWpn_TankCannon_T1.Projectile.ExplosionDamage
			)
			local cfg = config.VehicleWeapons.VWpn_TankCannon_T1
			check(
				"전차 포 탑재량 = 탄창 + 예비",
				line(tank, "Weapon.Ammo", "VWpn_TankCannon_T1") ~= nil
					and line(tank, "Weapon.Ammo", "VWpn_TankCannon_T1").Raw == cfg.MagazineSize + cfg.ReserveAmmo
			)
			check("전차 포 좌석", line(tank, "Weapon.Seat", "VWpn_TankCannon_T1") ~= nil)
			check("전차 승객석 기능", line(tank, "Feature.Passengers") ~= nil)

			-- 전투기·헬기: 최소 비행 속도·플레어·좌표 사격
			local fighter = data.Detail("Vehicle", "Mil_Fighter_T1")
			check(
				"전투기 최소 비행 속도",
				line(fighter, "MinFlightSpeed") ~= nil
					and line(fighter, "MinFlightSpeed").Raw == config.Aircraft.Stats.Mil_Fighter_T1.MinFlightSpeed
			)
			check(
				"전투기 최대 속도 = maxSpeed3D",
				line(fighter, "MaxSpeed") ~= nil
					and line(fighter, "MaxSpeed").Raw
						== rules.AircraftDrive.maxSpeed3D("FixedWing", config.Aircraft.Stats.Mil_Fighter_T1, nil)
			)
			check("전투기 플레어(기본 ID)", line(fighter, "Feature.Flare") ~= nil)
			check(
				"장비 전투기 플레어(EquipmentBase 로 찾는다)",
				line(data.Detail("Vehicle", "Eq_Fighter_09"), "Feature.Flare") ~= nil
			)
			check("전투기 좌표 사격", line(fighter, "Feature.CoordinateFire") ~= nil)
			local heli = data.Detail("Vehicle", "Mil_Heli_T1")
			check("헬기에는 최소 비행 속도가 없다", line(heli, "MinFlightSpeed") == nil)
			check(
				"헬기 최대 속도",
				line(heli, "MaxSpeed") ~= nil
					and line(heli, "MaxSpeed").Raw == config.Aircraft.Stats.Mil_Heli_T1.MaxSpeed
			)
			check("전차에는 최소 비행 속도가 없다", line(tank, "MinFlightSpeed") == nil)

			-- 함선·항모
			local destroyer = data.Detail("Vehicle", "Mil_Destroyer_T1")
			check(
				"구축함 속도 = ShipDrive.maxSpeed",
				line(destroyer, "MaxSpeed") ~= nil
					and line(destroyer, "MaxSpeed").Raw
						== rules.ShipDrive.maxSpeed(config.Ship.Stats.Mil_Destroyer_T1, nil)
			)
			local carrier = data.Detail("Vehicle", "Mil_Carrier_T1")
			check(
				"항모 갑판 소환 기능",
				line(carrier, "Feature.DeckSummon") ~= nil and line(destroyer, "Feature.DeckSummon") == nil
			)
			check("항모에는 무장 줄이 없다", line(carrier, "Weapon.Range") == nil)

			-- 숨김 규칙
			local car = data.Detail("Vehicle", "Civ_Vehicle_1")
			check(
				"민간 차량에는 무장 줄이 없다",
				line(car, "Weapon.Range") == nil and line(car, "Weapon.Damage") == nil
			)
			check(
				"자주포에는 승객석 줄이 없다",
				line(data.Detail("Vehicle", "Mil_Artillery_T1"), "Feature.Passengers") == nil
			)

			-- 괴수: 서식별 속도
			local land = data.Detail("Monster", "Bio_Land_T1")
			check("육지 괴수에는 공중 속도가 없다", line(land, "Speed.Air") == nil)
			check("육지 괴수는 물(걷기) 속도가 있다", line(land, "Speed.Water") ~= nil)
			local flyer = data.Detail("Monster", "Bio_Air_T1")
			check("항공 괴수는 공중 속도가 있다", line(flyer, "Speed.Air") ~= nil)
			check("항공 괴수에는 물 속도가 없다", line(flyer, "Speed.Water") == nil)
			local sea = data.Detail("Monster", "Bio_Sea_T1")
			check(
				"바다 괴수는 물·육지 체력과 물 속도",
				line(sea, "HealthWater") ~= nil and line(sea, "HealthLand") ~= nil and line(sea, "Speed.Water") ~= nil
			)
			check(
				"괴수 근접 공격에는 탑재량·좌석이 없다",
				line(land, "Weapon.Ammo") == nil
					and line(land, "Weapon.Seat") == nil
					and line(land, "Weapon.Range") ~= nil
			)

			-- 휴대 무기·개조
			local rifle = data.Detail("Weapon", "Wpn_Rifle_T1")
			check(
				"휴대 무기 사거리 = effectiveRange",
				line(rifle, "Weapon.Range") ~= nil
					and line(rifle, "Weapon.Range").Raw
						== rules.Ballistics.effectiveRange(config.Weapons.Wpn_Rifle_T1, config.Combat)
			)
			local mod = data.Detail("Mod", "Mod_Health")
			check(
				"체력 개조: +50%",
				line(mod, "Effect.Health") ~= nil and line(mod, "Effect.Health").Value == "+50%"
			)

			-- 줄 순서(구역 순서)
			local order = {}
			for index, name in config.ItemDetail.SectionOrder do
				order[name] = index
			end
			local last = 0
			for _, each in data.Detail("Vehicle", "Mil_Fighter_T1").Lines do
				if order[each.Section] < last then
					check("구역 순서", false)
				end
				last = order[each.Section]
			end
		end)

		-- 값이 0 이면 줄이 숨는다(Config 를 바꾼 새 환경)
		guarded("숨김 규칙(0 이하 값)", function()
			local data = ItemDetailData.new(t, { ItemDetail = module })
			data.Config.Vehicle.Stats.Mil_Tank_T1.MaxHealth = 0
			data.Config.Aircraft.Stats.Mil_Fighter_T1.MinFlightSpeed = 0
			data.Config.Weapons.Wpn_Pistol_T1.Damage = 0
			data.Config.Aircraft.Stats.Mil_Heli_T1.MinFlightSpeed = 33 -- 회전익은 이 값을 쓰지 않는다(공중 최저 속도는 고정익 규칙)
			check(
				"헬기는 MinFlightSpeed 가 적혀 있어도 최소 비행 속도 줄이 없다",
				line(data.Detail("Vehicle", "Mil_Heli_T1"), "MinFlightSpeed") == nil
			)
			check("체력 0 이면 체력 줄이 없다", line(data.Detail("Vehicle", "Mil_Tank_T1"), "Health") == nil)
			check(
				"최소 비행 속도 0 이면 줄이 없다",
				line(data.Detail("Vehicle", "Mil_Fighter_T1"), "MinFlightSpeed") == nil
			)
			check(
				"무기 피해 0 이면 줄이 없다",
				line(data.Detail("Weapon", "Wpn_Pistol_T1"), "Weapon.Damage") == nil
			)
		end)

		-- 같은 출처: 값을 바꾸면 화면이 따라간다
		guarded("같은 출처(Config 변경이 화면에 반영)", function()
			local data = ItemDetailData.new(t, { ItemDetail = module })
			data.Config.Combat.MaxRange = 100
			data.Config.Game.MetersPerStud = 0.5
			data.Config.Monster.Wading.RiverSpeed = 0.5
			data.Config.Flare.Counts.Mil_Fighter_T1 = 4
			local rifle = line(data.Detail("Weapon", "Wpn_Rifle_T1"), "Weapon.Range")
			check(
				"휴대 무기 사거리가 Combat.MaxRange 로 잘린다",
				rifle ~= nil and rifle.Raw == 100 and math.abs(rifle.Number - 50) < 1e-9
			)
			local land = data.Detail("Monster", "Bio_Land_T1")
			local ground, water = line(land, "Speed.Ground"), line(land, "Speed.Water")
			check(
				"물 속도 = 지상 속도 × Wading.RiverSpeed",
				ground ~= nil and water ~= nil and math.abs(water.Raw - ground.Raw * 0.5) < 1e-9
			)
			local flare = line(data.Detail("Vehicle", "Mil_Fighter_T1"), "Feature.Flare")
			check("플레어 개수가 Config 를 따른다", flare ~= nil and flare.Raw == 4)
		end)

		-- 전수: 모든 항목이 오류 없이 만들어진다
		guarded("전수 생성", function()
			local data = ItemDetailData.new(t, { ItemDetail = module })
			for _, entry in data.Ids() do
				local detail = data.Detail(entry.Kind, entry.Id)
				check("항목 " .. entry.Id, detail ~= nil and #detail.Lines > 0)
			end
		end)
		return failures
	end

	local MUTANTS = {
		{
			"환산 계수 바꾸기: km/h 환산에서 ÷1000 을 뺀다",
			"units.SecondsPerHour / units.MetersPerKilometer",
			"units.SecondsPerHour",
		},
		{
			"환산 계수 바꾸기: 1 stud 를 Config 대신 다른 값으로",
			"studs * env.Config.Game.MetersPerStud",
			"studs * env.Config.Game.MetersPerStud * 2",
		},
		{
			"숨김 규칙 삭제: 0 이하 속도 줄도 만든다",
			"if not isPositive(studsPerSecond) then",
			"if studsPerSecond == nil then",
		},
		{
			"숨김 규칙 삭제: 헬기에도 최소 비행 속도를 만든다",
			"-- 최소 비행 속도: 고정익만(공중에서 이 아래로 내려가지 않는다). 헬기는 해당 없음\n\t\t\tif info.FlightModel == MODEL_FIXED_WING then",
			"-- 변이\n\t\t\tif true then",
		},
		{
			"출처 필드 교체: 함선 속도를 판정 함수 대신 필드의 두 배로",
			"try(rules.ShipDrive.maxSpeed, stats, nil)",
			"stats.MaxSpeed * 2",
		},
		{
			"출처 필드 교체: 무장 사거리를 MaxRange 대신 Lifetime 으로",
			"Range = spec.MaxRange,",
			"Range = spec.Lifetime,",
		},
		{
			"출처 필드 교체: 휴대 무기 사거리를 effectiveRange 대신 Range 로",
			"try(env.Rules.Ballistics.effectiveRange, cfg, env.Config.Combat)",
			"cfg.Range",
		},
		{
			"출처 필드 교체: 체력 출처 이름을 틀린 필드로",
			'"Config.Vehicle.Stats." .. id .. ".MaxHealth"',
			'"Config.Vehicle.Stats." .. id .. ".Health"',
		},
		{
			"숨김 규칙 삭제: 좌석 줄을 숨긴다(무장 좌석 줄 삭제)",
			"if #facts.Seats > 0 then",
			"if false then",
		},
		{ "숨김 규칙 삭제: 승객석 0 도 줄을 만든다", "if count <= 0 then", "if false then" },
		{
			"숨김 규칙 삭제: 육지 괴수에게도 공중 속도를",
			"if canFly and flight.Enabled == true then",
			"if flight.Enabled == true then",
		},
		{
			"숨김 규칙 삭제: 모든 괴수에게 물 속도를",
			"elseif rules.Wading.appliesTo(monster.Wading, item.Habitat) then",
			"elseif true then",
		},
		{
			"기능 술어 교체: 장비의 EquipmentBase 를 무시한다(플레어)",
			"Flare.countFor(ctx.Env.Config.Flare, ctx.Id, ctx.Base)",
			"Flare.countFor(ctx.Env.Config.Flare, ctx.Id, nil)",
		},
		{ "개조 효과 퍼센트 계산 오류", "local change = scale - 1", "local change = scale" },
		{
			"숫자 값과 km/h 불일치: Number 에 환산 전 값을 넣는다",
			"Number = kmh,",
			"Number = studsPerSecond,",
		},
	}

	t.describe("원본은 점검 묶음을 모두 통과한다", function()
		t.test("점검 묶음에 실패가 없다", function()
			local failures = battery(t.load("shared/Logic/ItemDetail"))
			if #failures > 0 then
				error("원본이 점검에 실패했다: " .. table.concat(failures, " / "), 0)
			end
		end)
	end)

	t.describe("변이본은 점검 묶음이 잡는다", function()
		for _, mutant in MUTANTS do
			t.test(mutant[1], function()
				local module = Mutate.load(PATH, mutant[2], mutant[3])
				local failures = battery(module)
				if #failures == 0 then
					error("변이가 잡히지 않았다: " .. mutant[1], 0)
				end
				expect(#failures > 0).toBe(true)
			end)
		end

		t.test("변이는 " .. #MUTANTS .. "가지다(시험이 줄어들지 않는다)", function()
			expect(#MUTANTS >= 15).toBe(true)
		end)
	end)
end
