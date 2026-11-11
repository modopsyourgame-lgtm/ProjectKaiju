--!nonstrict
-- 6a단계 vehicle-logic: Logic/VehicleDamage 피해자 선정(운전자 우선)·종류 배율·내구도 적용·체력 비율 보존·파괴 시 탑승자 계획. 계약: docs/stages/stage-6a.md §3.4·§9.2.
return function(t)
	local expect = t.expect
	local Damage = t.load("shared/Logic/VehicleDamage")
	local Config = t.load("shared/Config/Vehicle")
	local Names = t.load("shared/Names")
	local TableUtil = t.load("shared/Util/TableUtil")

	t.describe("피아 판정에 쓸 피해자 선정 relationTarget(D-134: 운전자 우선)", function()
		t.test("운전자가 있으면 운전자, 없으면 소유자, 둘 다 없으면 None", function()
			expect({ Damage.relationTarget(11, 22) }).toEqual({ "Driver", 11 })
			expect({ Damage.relationTarget(11, nil) }).toEqual({ "Driver", 11 })
			expect({ Damage.relationTarget(nil, 22) }).toEqual({ "Owner", 22 })
			expect({ Damage.relationTarget(nil, nil) }).toEqual({ "None" })
		end)
		t.test("UserId 0 도 있는 값이다(nil 만 없음으로 본다)", function()
			expect({ Damage.relationTarget(0, 5) }).toEqual({ "Driver", 0 })
			expect({ Damage.relationTarget(nil, 0) }).toEqual({ "Owner", 0 })
		end)
	end)

	t.describe("종류별 배율 multiplier", function()
		t.test("Config 값 그대로: Heavy·Explosion 1.0, Bullet·Melee 는 별도 기본 배율", function()
			local m = Config.DamageMultiplier
			for kind, value in m do
				expect(Damage.multiplier(Config, kind)).toBe(value)
			end
			expect(Damage.multiplier(Config, "Heavy")).toBe(1)
			expect(Damage.multiplier(Config, "Explosion")).toBe(1)
			expect(Damage.multiplier(Config, "Melee")).toBeGreaterThan(Damage.multiplier(Config, "Bullet"))
			expect(Damage.multiplier(Config, "Melee")).toBeLessThan(Damage.multiplier(Config, "Heavy"))
		end)
		t.test("모든 Names.DamageKind 에 배율이 있다", function()
			for _, kind in Names.DamageKind do
				expect(Damage.multiplier(Config, kind)).toBeGreaterThan(0)
			end
		end)
		t.test("문자열이 아니거나 표에 없거나 값이 음수·유한하지 않으면 0", function()
			for _, bad in { "Laser", "", 5, true, {} } do
				expect(Damage.multiplier(Config, bad)).toBe(0)
			end
			expect(Damage.multiplier(Config, nil)).toBe(0)
			local custom = { DamageMultiplier = { A = -1, B = 0 / 0, C = math.huge, D = "x", E = 0, F = 2.5 } }
			for _, kind in { "A", "B", "C", "D", "E" } do
				expect(Damage.multiplier(custom, kind)).toBe(0)
			end
			expect(Damage.multiplier(custom, "F")).toBe(2.5)
		end)
		t.test("DamageMultiplier 표가 없으면 설정 오류", function()
			expect(function()
				Damage.multiplier({}, "Bullet")
			end).toThrow("DamageMultiplier")
		end)
	end)

	t.describe("최종 피해량 finalAmount = 정리된 피해 × 종류 배율 × 진영 상성", function()
		t.test("세 값의 곱", function()
			local bullet = Config.DamageMultiplier.Bullet
			expect(Damage.finalAmount(Config, 100, "Bullet", 1)).toBeNear(100 * bullet, 1e-9)
			expect(Damage.finalAmount(Config, 100, "Heavy", 1)).toBeNear(100, 1e-9)
			expect(Damage.finalAmount(Config, 100, "Explosion", 1.5)).toBeNear(150, 1e-9)
			expect(Damage.finalAmount(Config, 40, "Melee", 0.5)).toBeNear(
				40 * Config.DamageMultiplier.Melee * 0.5,
				1e-9
			)
		end)
		t.test("등록된 차량의 장갑 등급은 총기에만 적용된다", function()
			local cases = {
				Civ_Vehicle_1 = 10,
				Civ_Vehicle_2 = 10,
				Mil_Fighter_T1 = 5,
				Mil_Heli_T1 = 5,
				Mil_MissileLauncher_T1 = 5,
				Mil_Tank_T1 = 2,
				Mil_Destroyer_T1 = 0.1,
				Mil_Battleship_T1 = 0.1,
				Mil_Carrier_T1 = 0.1,
			}
			local weapons = t.load("shared/Config/Weapons")
			for id, rifleDamage in cases do
				for _, weapon in weapons do
					local raw = weapon.Damage * weapon.Pellets
					expect(Damage.finalAmount(Config, raw, "Bullet", 1, id)).toBeNear(
						rifleDamage * raw / weapons.Wpn_Rifle_T1.Damage,
						1e-9
					)
				end
				expect(Damage.finalAmount(Config, 600, "Heavy", 1, id)).toBe(600)
				expect(Damage.finalAmount(Config, 600, "Explosion", 1, id)).toBe(600)
				expect(Damage.finalAmount(Config, 600, "Melee", 1, id)).toBe(300)
			end
			expect(Damage.finalAmount(Config, 26, "Bullet", 1, "Unknown")).toBe(0)
		end)
		t.test(
			"소총 60발로 민간 차량 1 파괴, 초기 탄약 전부로 전차 체력 10% 이하 피해",
			function()
				local rifle = t.load("shared/Config/Weapons").Wpn_Rifle_T1
				local carId, tankId = "Civ_Vehicle_1", "Mil_Tank_T1"
				local carHp, tankHp = Config.Stats[carId].MaxHealth, Config.Stats[tankId].MaxHealth
				local carDamage = Damage.finalAmount(Config, rifle.Damage, "Bullet", 1, carId)
				local tankDamage = Damage.finalAmount(Config, rifle.Damage, "Bullet", 1, tankId)
				local remaining = carHp
				for _ = 1, 59 do
					local hit = Damage.apply(carHp, remaining, carDamage)
					expect(hit.Destroyed).toBe(false)
					remaining = hit.Health
				end
				expect(Damage.apply(carHp, remaining, carDamage).Destroyed).toBe(true)
				expect(tankDamage * (rifle.MagazineSize + rifle.ReserveAmmo)).toBeLessThanOrEqual(tankHp * 0.1)
			end
		)
		t.test("알 수 없는 종류·0 배율은 0, 항상 0 이상 유한", function()
			expect(Damage.finalAmount(Config, 100, "Laser", 1)).toBe(0)
			expect(Damage.finalAmount(Config, 100, nil, 1)).toBe(0)
			expect(Damage.finalAmount(Config, 100, "Heavy", 0)).toBe(0)
			for _, bad in { 0 / 0, math.huge, -math.huge, -5 } do
				expect(Damage.finalAmount(Config, bad, "Heavy", 1)).toBe(0)
				expect(Damage.finalAmount(Config, 100, "Heavy", bad)).toBe(0)
			end
			expect(Damage.finalAmount(Config, 1e308, "Heavy", 1e308)).toBe(0) -- 곱이 무한대가 되면 0
		end)
	end)

	t.describe("내구도 적용 apply", function()
		t.test("일반 피해: 그만큼 깎이고 파괴되지 않는다", function()
			expect(Damage.apply(100, 100, 30)).toEqual({ Health = 70, Effective = 30, Destroyed = false })
			expect(Damage.apply(100, 40, 39.5)).toEqual({ Health = 0.5, Effective = 39.5, Destroyed = false })
		end)
		t.test(
			"경계: 남은 내구도와 같은 피해는 파괴(Health 0), 넘는 피해는 실제로 깎인 양만 Effective",
			function()
				expect(Damage.apply(100, 40, 40)).toEqual({ Health = 0, Effective = 40, Destroyed = true })
				expect(Damage.apply(100, 40, 999)).toEqual({ Health = 0, Effective = 40, Destroyed = true })
				expect(Damage.apply(100, 40, 39.999).Destroyed).toBe(false)
			end
		)
		t.test("이미 0 이하면 아무 일도 없다(다시 파괴되지 않는다)", function()
			expect(Damage.apply(100, 0, 50)).toEqual({ Health = 0, Effective = 0, Destroyed = false })
			expect(Damage.apply(100, -20, 50)).toEqual({ Health = 0, Effective = 0, Destroyed = false })
			local first = Damage.apply(100, 10, 10)
			local second = Damage.apply(100, first.Health, 10)
			expect(first.Destroyed).toBe(true)
			expect(second.Destroyed).toBe(false)
		end)
		t.test("내구도가 최대보다 크면 최대로 자른 뒤 뺀다", function()
			expect(Damage.apply(100, 150, 10)).toEqual({ Health = 90, Effective = 10, Destroyed = false })
		end)
		t.test("피해량이 0·음수·유한하지 않으면 0 으로 본다(내구도 그대로)", function()
			for _, bad in { 0, -10, 0 / 0, math.huge, -math.huge } do
				expect(Damage.apply(100, 60, bad)).toEqual({ Health = 60, Effective = 0, Destroyed = false })
			end
		end)
		t.test("내구도·최대가 비정상이면 0 으로 안전하게", function()
			expect(Damage.apply(100, 0 / 0, 10)).toEqual({ Health = 0, Effective = 0, Destroyed = false })
			expect(Damage.apply(100, math.huge, 10)).toEqual({ Health = 0, Effective = 0, Destroyed = false })
			expect(Damage.apply(0, 50, 10)).toEqual({ Health = 0, Effective = 0, Destroyed = false })
			expect(Damage.apply(0 / 0, 50, 10)).toEqual({ Health = 0, Effective = 0, Destroyed = false })
		end)
		t.test("작은 피해가 쌓여 정확히 한 번 파괴된다", function()
			local health, destroyedCount = 100, 0
			for _ = 1, 30 do
				local result = Damage.apply(100, health, 7)
				health = result.Health
				if result.Destroyed then
					destroyedCount += 1
				end
			end
			expect(health).toBe(0)
			expect(destroyedCount).toBe(1)
		end)
	end)

	t.describe("최대 내구도 변경 시 비율 유지 rescaleHealth(10단계 체력 개조)", function()
		t.test("현재/최대 비율을 새 최대에 곱한다", function()
			expect(Damage.rescaleHealth(100, 50, 200)).toBe(100)
			expect(Damage.rescaleHealth(100, 100, 150)).toBe(150)
			expect(Damage.rescaleHealth(200, 50, 100)).toBe(25)
		end)
		t.test("0 이하면 0(되살리지 않는다), 살아 있으면 최소 1", function()
			expect(Damage.rescaleHealth(100, 0, 500)).toBe(0)
			expect(Damage.rescaleHealth(100, -5, 500)).toBe(0)
			expect(Damage.rescaleHealth(100, 0.001, 100)).toBe(1)
		end)
		t.test(
			"현재가 최대보다 크면 비율 1 로 자르고, 결과는 새 최대를 넘지 않는다",
			function()
				expect(Damage.rescaleHealth(100, 500, 80)).toBe(80)
				expect(Damage.rescaleHealth(100, 50, 0.5)).toBe(0.5)
			end
		)
		t.test("비정상 값은 0", function()
			expect(Damage.rescaleHealth(0, 10, 100)).toBe(0)
			expect(Damage.rescaleHealth(100, 10, 0)).toBe(0)
			expect(Damage.rescaleHealth(0 / 0, 10, 100)).toBe(0)
			expect(Damage.rescaleHealth(100, math.huge, 100)).toBe(0)
			expect(Damage.rescaleHealth(100, 10, -1)).toBe(0)
		end)
	end)

	t.describe("파괴 시 탑승자 계획 destroyPlan", function()
		local occupants =
			{ { UserId = 3, Role = "Driver" }, { UserId = 9, Role = "Passenger" }, { UserId = 4, Role = "Passenger" } }

		t.test("Kill: 입력과 같은 순서·같은 길이, 모두 Kill", function()
			local custom = TableUtil.deepCopy(Config)
			custom.Destroy.OccupantFate = "Kill"
			expect(Damage.destroyPlan(custom, occupants)).toEqual({
				{ UserId = 3, Action = "Kill" },
				{ UserId = 9, Action = "Kill" },
				{ UserId = 4, Action = "Kill" },
			})
		end)
		t.test("Eject: 모두 Eject", function()
			local custom = TableUtil.deepCopy(Config)
			custom.Destroy.OccupantFate = "Eject"
			expect(Damage.destroyPlan(custom, occupants)).toEqual({
				{ UserId = 3, Action = "Eject" },
				{ UserId = 9, Action = "Eject" },
				{ UserId = 4, Action = "Eject" },
			})
		end)
		t.test("실제 Config 의 값을 따른다 · 탑승자가 없으면 빈 계획", function()
			local plan = Damage.destroyPlan(Config, occupants)
			expect(#plan).toBe(3)
			expect(plan[1].Action).toBe(Config.Destroy.OccupantFate)
			expect(Damage.destroyPlan(Config, {})).toEqual({})
		end)
		t.test("Kill·Eject 이외의 값이거나 Destroy 표가 없으면 설정 오류", function()
			local custom = TableUtil.deepCopy(Config)
			custom.Destroy.OccupantFate = "Banish"
			expect(function()
				Damage.destroyPlan(custom, occupants)
			end).toThrow("OccupantFate")
			expect(function()
				Damage.destroyPlan({}, occupants)
			end).toThrow("OccupantFate")
		end)
		t.test("입력을 바꾸지 않는다", function()
			local snapshot = TableUtil.deepCopy(occupants)
			Damage.destroyPlan(Config, occupants)
			expect(occupants).toEqual(snapshot)
		end)
	end)
end
