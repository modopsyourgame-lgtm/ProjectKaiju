--!nonstrict
-- 10b단계 VehicleWeapon 거치 무기 확장(weaponsOfMounted·weaponAtMounted) 스펙. 계약: docs/stages/stage-10b.md §3.5, 결정 D-274.
-- 사양: "차량 위 무기 거치(민간인이 얻을 수 있는 무기만)" — 6b 차량 무기 체계 재사용: 정적 무기가 있는 차량은 그것이 우선이고, 거치는 무기 없는 차량에만 붙는다.
return function(t)
	local expect = t.expect
	local VehicleWeapon = t.load("shared/Logic/VehicleWeapon")
	local Vehicles = t.load("shared/Data/Vehicles")
	local ModConfig = t.load("shared/Config/Mod")

	local MOUNT = "VWpn_MountSmg_T1"
	local REGISTRY = {
		Info = {
			Static = { Weapons = { { Slot = 1, WeaponId = "VWpn_A" }, { Slot = 2, WeaponId = "VWpn_B" } } },
			Plain = {},
			EmptyList = { Weapons = {} },
		},
	}

	t.describe("weaponsOfMounted", function()
		t.test(
			"정적 무기가 있으면 그것이 우선이고, 거치 무기 ID 는 무시한다(같은 목록의 복사본)",
			function()
				local list = VehicleWeapon.weaponsOfMounted(REGISTRY, "Static", MOUNT)
				expect(list).toEqual({ { Slot = 1, WeaponId = "VWpn_A" }, { Slot = 2, WeaponId = "VWpn_B" } })
				expect(list).toEqual(VehicleWeapon.weaponsOf(REGISTRY, "Static"))
				list[1].WeaponId = "x"
				expect(REGISTRY.Info.Static.Weapons[1].WeaponId).toBe("VWpn_A") -- 복사본
			end
		)

		t.test("무기 없는 차량에 거치 무기 ID 가 있으면 슬롯 1 하나", function()
			expect(VehicleWeapon.weaponsOfMounted(REGISTRY, "Plain", MOUNT)).toEqual({ { Slot = 1, WeaponId = MOUNT } })
			expect(VehicleWeapon.weaponsOfMounted(REGISTRY, "EmptyList", MOUNT)).toEqual({
				{ Slot = 1, WeaponId = MOUNT },
			})
			expect(VehicleWeapon.weaponsOfMounted(REGISTRY, "Unknown", MOUNT)).toEqual({
				{ Slot = 1, WeaponId = MOUNT },
			})
		end)

		t.test(
			"거치 무기 ID 가 없거나 문자열이 아니면 빈 목록(거치 전의 민간 차량)",
			function()
				expect(VehicleWeapon.weaponsOfMounted(REGISTRY, "Plain", nil)).toEqual({})
				expect(VehicleWeapon.weaponsOfMounted(REGISTRY, "Plain", 5)).toEqual({})
				expect(VehicleWeapon.weaponsOfMounted(REGISTRY, nil, nil)).toEqual({})
			end
		)

		t.test("weaponsOf·weaponAt(6b)는 그대로다: 거치를 모른다", function()
			expect(VehicleWeapon.weaponsOf(REGISTRY, "Plain")).toEqual({})
			expect(VehicleWeapon.weaponAt(REGISTRY, "Plain", 1)).toBeNil()
		end)
	end)

	t.describe("weaponAtMounted", function()
		t.test("슬롯 번호로 정적 무기 또는 거치 무기를 찾는다", function()
			expect(VehicleWeapon.weaponAtMounted(REGISTRY, "Static", MOUNT, 2)).toBe("VWpn_B")
			expect(VehicleWeapon.weaponAtMounted(REGISTRY, "Static", nil, 1)).toBe("VWpn_A")
			expect(VehicleWeapon.weaponAtMounted(REGISTRY, "Plain", MOUNT, 1)).toBe(MOUNT)
		end)

		t.test("슬롯이 정수가 아니거나 없는 슬롯이면 nil", function()
			expect(VehicleWeapon.weaponAtMounted(REGISTRY, "Plain", MOUNT, 2)).toBeNil()
			expect(VehicleWeapon.weaponAtMounted(REGISTRY, "Plain", MOUNT, 0)).toBeNil()
			expect(VehicleWeapon.weaponAtMounted(REGISTRY, "Plain", MOUNT, 1.5)).toBeNil()
			expect(VehicleWeapon.weaponAtMounted(REGISTRY, "Plain", MOUNT, "1")).toBeNil()
			expect(VehicleWeapon.weaponAtMounted(REGISTRY, "Plain", MOUNT, 0 / 0)).toBeNil()
			expect(VehicleWeapon.weaponAtMounted(REGISTRY, "Plain", nil, 1)).toBeNil()
			expect(VehicleWeapon.weaponAtMounted(REGISTRY, "Static", MOUNT, 3)).toBeNil() -- 정적 무기 차량에는 거치 슬롯이 생기지 않는다
		end)
	end)

	t.describe("실제 Data·Config 연결", function()
		t.test(
			"두 민간 차량은 정적 무기가 없어 거치 무기를 받고, 군 차량은 거치 ID 가 있어도 자기 무기만 쓴다",
			function()
				for _, id in { "Civ_Vehicle_1", "Civ_Vehicle_2" } do
					expect(VehicleWeapon.weaponsOfMounted(Vehicles, id, nil)).toEqual({})
					for _, mounted in ModConfig.WeaponMount.Allowed do
						expect(VehicleWeapon.weaponAtMounted(Vehicles, id, mounted, 1)).toBe(mounted)
					end
				end
				expect(VehicleWeapon.weaponAtMounted(Vehicles, "Mil_Tank_T1", MOUNT, 1)).toBe("VWpn_TankCannon_T1")
				expect(#VehicleWeapon.weaponsOfMounted(Vehicles, "Mil_Fighter_T1", MOUNT)).toBe(2)
			end
		)
	end)
end
