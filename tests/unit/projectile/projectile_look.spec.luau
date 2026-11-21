--!nonstrict
-- 탄 종류별 모양(D-382): 순수 계획(Logic/ProjectileLook)과 Config.Projectile.Look · Data/VehicleWeapons.Info[무기].Ammo 연결.
-- 확인하는 것: 모든 차량 무기(중화기·민간 거치 포함)가 탄 종류 하나에 연결되어 있다 · 종류별 파트 구성(예광 줄/포탄/유도 미사일/로켓/폭탄) · 색 계열 ·
--   크기가 구경에 비례하되 화면에서 보이는 최소 크기를 지킨다 · 쐐기 코는 4장 · 모든 파트가 탄 앞(-Z)~뒤 범위 안에 있다.
-- 서버의 명중·피해 판정과는 무관한 표시 규칙이다. 실제 렌더링(색감·쐐기 방향)은 Studio 에서 사람이 본다(PROGRESS.md 체크리스트).
return function(t)
	local ProjectileLook = t.load("shared/Logic/ProjectileLook")
	local ProjectileConfig = t.load("shared/Config/Projectile")
	local VehicleWeapons = t.load("shared/Config/VehicleWeapons")
	local VehicleWeaponData = t.load("shared/Data/VehicleWeapons")
	local Vehicles = t.load("shared/Data/Vehicles")
	local expect = t.expect
	local look = ProjectileConfig.Look

	local function planOf(weaponId)
		return ProjectileLook.forWeapon(look, VehicleWeaponData.Info[weaponId], VehicleWeapons[weaponId])
	end

	local function allWeaponIds()
		local list = {}
		for _, id in VehicleWeaponData.List do
			table.insert(list, id)
		end
		for _, id in VehicleWeaponData.MountList do
			table.insert(list, id)
		end
		return list
	end

	local function names(plan)
		local list = {}
		for _, part in plan.Parts do
			table.insert(list, part.Name)
		end
		return list
	end

	local function count(plan, prefix)
		local n = 0
		for _, part in plan.Parts do
			if string.sub(part.Name, 1, #prefix) == prefix then
				n += 1
			end
		end
		return n
	end

	local function bodyOf(plan)
		for _, part in plan.Parts do
			if part.Name == "Body" or part.Name == "Tracer" then
				return part
			end
		end
		return nil
	end

	t.describe("무기 → 탄 종류 연결", function()
		t.test(
			"모든 차량 무기(중화기·거치 무기)가 Look 에 정의된 탄 종류와 구경을 가진다",
			function()
				local ids = allWeaponIds()
				expect(#ids).toBe(18) -- 중화기 14(D-400 공중 표적 유도탄·D-401 지대공 유도탄 포함) + 거치 무기 4
				for _, id in ids do
					local info = VehicleWeaponData.Info[id]
					local ammo = ProjectileLook.ammoOf(info)
					expect(ammo).never.toBeNil()
					expect(look.Ammo[ammo]).never.toBeNil()
					expect(type(VehicleWeapons[id].Caliber)).toBe("number")
					expect(VehicleWeapons[id].Caliber > 0).toBe(true)
					local plan = planOf(id)
					expect(plan).never.toBeNil()
					expect(plan.Ammo).toBe(ammo)
					expect(#plan.Parts >= 1).toBe(true)
				end
			end
		)

		t.test(
			"차량 데이터의 모든 무기 슬롯이 탄 모양에 연결된다(장비 → 무기 → 탄)",
			function()
				local linked = 0
				for _, vehicle in Vehicles.Info do
					for _, slot in vehicle.Weapons or {} do
						expect(planOf(slot.WeaponId)).never.toBeNil()
						linked += 1
					end
				end
				expect(linked >= 10).toBe(true)
			end
		)

		t.test(
			"Look 에 정의된 탄 종류는 모두 어떤 무기가 쓰거나 알려진 종류다(쓰이지 않는 정의 없음)",
			function()
				local used = {}
				for _, id in allWeaponIds() do
					used[ProjectileLook.ammoOf(VehicleWeaponData.Info[id])] = true
				end
				for ammo in look.Ammo do
					expect(used[ammo]).toBe(true)
				end
			end
		)

		t.test("모르는 탄 종류·Ammo 없는 정보는 계획이 없다", function()
			expect(ProjectileLook.plan(look, "Torpedo", 500)).toBeNil()
			expect(ProjectileLook.forWeapon(look, { Class = "Cannon" }, {})).toBeNil()
			expect(ProjectileLook.forWeapon(look, nil, nil)).toBeNil()
			expect(ProjectileLook.ammoOf(nil)).toBeNil()
		end)
	end)

	t.describe(
		"실제 게임의 확장 무기 ID(D-387): 장비별로 늘어난 ID 도 전부 탄 모양에 연결된다",
		function()
			-- 게임에서는 무기 ID 가 장비마다 확장된다(예: VWpn_TankCannon_T1_Tank_1). 기본 ID 만 검사하면 놓친다 — Studio 에서 모든 탄이 회색 상자로 나온 원인이었다.
			local rules = t.load("shared/Logic/Equipment")
			local roster = t.load("shared/Data/EquipmentRoster")
			local vehicles = t.load("shared/Data/Vehicles")
			local rifles = t.load("shared/Data/Weapons")
			local util = t.load("shared/Util/TableUtil")
			local registry = rules.registries(roster, vehicles, rifles, VehicleWeaponData)
			local config = {}
			for _, name in
				{ "Equipment", "Shop", "Strings", "Weapons", "Vehicle", "Aircraft", "Ship", "VehicleWeapons" }
			do
				config[name] = util.deepCopy(t.load("shared/Config/" .. name))
			end
			rules.extendConfig(config, roster, vehicles)

			t.test(
				"확장 표의 모든 무기 ID 가 탄 모양 계획을 가진다(회색 상자로 되돌아가는 무기 없음)",
				function()
					local total, extended = 0, 0
					for _, weaponId in registry.Weapons.List do
						local plan = ProjectileLook.forId(look, weaponId, registry.Weapons.Info, config.VehicleWeapons)
						expect(plan).never.toBeNil()
						total += 1
						if VehicleWeaponData.Info[weaponId] == nil then
							extended += 1
						end
					end
					expect(extended > 20).toBe(true) -- 확장 ID 가 실제로 많이 있다
					expect(total >= #VehicleWeaponData.List + extended).toBe(true)
				end
			)

			t.test("모든 차량의 모든 무기 슬롯 ID(확장 포함)가 탄 모양을 가진다", function()
				local slots = 0
				for vehicleId, info in registry.Vehicles.Info do
					for _, slot in info.Weapons or {} do
						local plan =
							ProjectileLook.forId(look, slot.WeaponId, registry.Weapons.Info, config.VehicleWeapons)
						if plan == nil then
							error(
								vehicleId
									.. " 의 무기 "
									.. slot.WeaponId
									.. " 가 탄 모양에 연결되지 않았다"
							)
						end
						slots += 1
					end
				end
				expect(slots > 30).toBe(true)
			end)

			t.test(
				"확장 ID 의 구경·종류는 기본 무기와 같다(전차 포탄은 포탄, 미사일은 미사일)",
				function()
					local tank = ProjectileLook.forId(
						look,
						"VWpn_TankCannon_T1_Tank_1",
						registry.Weapons.Info,
						config.VehicleWeapons
					)
					expect(tank.Ammo).toBe("Shell")
					expect(tank.Diameter).toBeNear(planOf("VWpn_TankCannon_T1").Diameter, 1e-9)
					local missile = ProjectileLook.forId(
						look,
						"VWpn_Missile_T1_Launcher_1",
						registry.Weapons.Info,
						config.VehicleWeapons
					)
					expect(missile.Ammo).toBe("GuidedMissile")
					expect(missile.Smoke).never.toBeNil()
				end
			)

			t.test(
				"확장 표가 없어도 확장 ID 에서 기본 ID 를 되돌려 같은 모양을 준다(안전망)",
				function()
					expect(ProjectileLook.baseWeaponId("VWpn_TankCannon_T1_Tank_1")).toBe("VWpn_TankCannon_T1")
					expect(ProjectileLook.baseWeaponId("VWpn_RocketPod_T1_Helicopter_3")).toBe("VWpn_RocketPod_T1")
					expect(ProjectileLook.baseWeaponId("VWpn_TankCannon_T1")).toBe("VWpn_TankCannon_T1")
					expect(ProjectileLook.baseWeaponId("AntiAir_Shell_T1")).toBe("AntiAir_Shell_T1")
					local plan =
						ProjectileLook.forId(look, "VWpn_TankCannon_T1_Tank_9", VehicleWeaponData.Info, VehicleWeapons)
					expect(plan).never.toBeNil()
					expect(plan.Ammo).toBe("Shell")
					expect(ProjectileLook.forId(look, "VWpn_Nope_T1_Tank_1", VehicleWeaponData.Info, VehicleWeapons)).toBeNil()
				end
			)
		end
	)

	t.describe("차량 무기가 아닌 투사체(방공포탄)", function()
		t.test(
			"Config.AntiAir 의 방공포탄 ID 도 탄 모양을 가진다(노란 네모로 나오지 않는다)",
			function()
				local AntiAir = t.load("shared/Config/AntiAir")
				local id = AntiAir.Weapon.Id
				expect(VehicleWeaponData.Info[id]).toBeNil() -- 차량 무기가 아니다
				local plan = ProjectileLook.forId(look, id, VehicleWeaponData.Info, VehicleWeapons)
				expect(plan).never.toBeNil()
				expect(plan.Ammo).toBe("Tracer_Cannon")
				expect(ProjectileLook.forId(look, "Nope_T1", VehicleWeaponData.Info, VehicleWeapons)).toBeNil()
				-- 차량 무기는 forWeapon 과 같은 결과
				local viaId = ProjectileLook.forId(look, "VWpn_TankCannon_T1", VehicleWeaponData.Info, VehicleWeapons)
				expect(viaId.Ammo).toBe("Shell")
			end
		)
	end)

	t.describe("탄 종류별 파트 구성", function()
		t.test(
			"소총·기관총 예광: 가는 주황빛 노랑 줄 하나, 기관포 예광은 더 굵고 길다",
			function()
				local rifle = planOf("VWpn_MachineGun_T1")
				local cannon = planOf("VWpn_AutoCannon_T1")
				expect(#rifle.Parts).toBe(1)
				expect(#cannon.Parts).toBe(1)
				local r, c = rifle.Parts[1], cannon.Parts[1]
				expect(r.Shape).toBe("Cylinder")
				expect(r.Material).toBe("Neon")
				expect(r.Color[1] > r.Color[2] and r.Color[2] > r.Color[3]).toBe(true) -- 주황빛 노랑
				expect(c.Color[1] > c.Color[2] and c.Color[2] > c.Color[3]).toBe(true) -- 주황
				expect(c.Color[2] < r.Color[2]).toBe(true) -- 기관포가 더 붉다
				expect(c.Size[2] > r.Size[2]).toBe(true) -- 더 굵다
				expect(c.Size[1] > r.Size[1]).toBe(true) -- 더 길다
				-- 거치 소총·권총·기관단총도 소총 예광
				for _, id in { "VWpn_MountPistol_T1", "VWpn_MountSmg_T1", "VWpn_MountShotgun_T1", "VWpn_MountRifle_T1" } do
					expect(planOf(id).Ammo).toBe("Tracer_Rifle")
				end
			end
		)

		t.test("포탄: 짙은 회색 원통 + 쐐기 코 4장 + 꼬리 주황 빛", function()
			for _, id in { "VWpn_TankCannon_T1", "VWpn_Artillery_T1", "VWpn_NavalGun_T1", "VWpn_HeavyNavalGun_T1" } do
				local plan = planOf(id)
				expect(plan.Kind).toBe("Shell")
				expect(count(plan, "Nose")).toBe(4)
				expect(count(plan, "Fin")).toBe(0)
				local body = bodyOf(plan)
				expect(body.Shape).toBe("Cylinder")
				expect(body.Color[1] < 100 and body.Color[2] < 100 and body.Color[3] < 100).toBe(true) -- 짙은 회색
				local glow
				for _, part in plan.Parts do
					if part.Name == "Glow" then
						glow = part
					end
				end
				expect(glow).never.toBeNil()
				expect(glow.Color[1] > glow.Color[3]).toBe(true) -- 주황
				expect(glow.Transparency > 0).toBe(true) -- 약한 빛
				expect(glow.Offset[3] > body.Offset[3]).toBe(true) -- 꼬리(+Z)
			end
		end)

		t.test("유도 미사일: 흰 원통 + 쐐기 코 4장 + 십자 날개 + 꼬리 주황 불꽃", function()
			for _, id in { "VWpn_Missile_T1", "VWpn_AirMissile_T1", "VWpn_ShipMissile_T1" } do
				local plan = planOf(id)
				expect(plan.Ammo).toBe("GuidedMissile")
				expect(count(plan, "Nose")).toBe(4)
				expect(count(plan, "Fin")).toBe(2) -- 판 두 장이 십자 = 날개 4장
				expect(count(plan, "Flame")).toBe(1)
				local body = bodyOf(plan)
				expect(body.Color[1] > 200 and body.Color[2] > 200 and body.Color[3] > 200).toBe(true) -- 흰색
				local flame
				for _, part in plan.Parts do
					if part.Name == "Flame" then
						flame = part
					end
				end
				expect(flame.Material).toBe("Neon")
				expect(flame.Color[1] > flame.Color[3]).toBe(true)
				expect(flame.Offset[3] > body.Offset[3]).toBe(true)
			end
		end)

		t.test(
			"무유도 로켓: 올리브색 원통 + 쐐기 코 + 작은 날개 + 꼬리 불꽃(미사일보다 날개가 작다)",
			function()
				local rocket = planOf("VWpn_RocketPod_T1")
				local missile = planOf("VWpn_AirMissile_T1")
				expect(rocket.Ammo).toBe("Rocket")
				expect(count(rocket, "Nose")).toBe(4)
				expect(count(rocket, "Fin")).toBe(2)
				expect(count(rocket, "Flame")).toBe(1)
				local body = bodyOf(rocket)
				expect(body.Color[2] > body.Color[3] and body.Color[1] > body.Color[3]).toBe(true) -- 올리브(노랑 기운의 녹색)
				-- 지름 대비 날개 폭이 미사일보다 작다
				local function finRatio(plan)
					for _, part in plan.Parts do
						if part.Name == "Fin1" then
							return part.Size[1] / plan.Diameter
						end
					end
				end
				expect(finRatio(rocket) < finRatio(missile)).toBe(true)
			end
		)

		t.test("폭탄: 올리브/짙은 녹색 통 + 쐐기 코 + 꼬리통 + 십자 꼬리 날개", function()
			local plan = planOf("VWpn_Bomb_T1")
			expect(plan.Kind).toBe("Bomb")
			expect(count(plan, "Nose")).toBe(4)
			expect(count(plan, "Fin")).toBe(2)
			local body = bodyOf(plan)
			expect(body.Color[2] > body.Color[1] and body.Color[2] > body.Color[3]).toBe(true) -- 녹색 우세
			local hasTail = false
			for _, name in names(plan) do
				if name == "Tail" then
					hasTail = true
				end
			end
			expect(hasTail).toBe(true)
		end)
	end)

	t.describe("연기 계획(D-383)", function()
		t.test("연기는 미사일·로켓에만 있고 총탄·포탄·폭탄에는 없다", function()
			for _, id in allWeaponIds() do
				local plan = planOf(id)
				if plan.Ammo == "GuidedMissile" or plan.Ammo == "Rocket" then
					expect(plan.Smoke).never.toBeNil()
					expect(plan.Smoke.Seconds > 0).toBe(true)
					expect(plan.Smoke.AnchorZ > plan.Length / 2).toBe(true) -- 꼬리(불꽃 안쪽)
					expect(plan.Smoke.Width > 0 and plan.Smoke.EndWidthScale > 1).toBe(true) -- 퍼지며 사라진다
				else
					expect(plan.Smoke).toBeNil()
				end
			end
		end)

		t.test("미사일 연기는 2~3초, 로켓 연기는 더 짧다(Config)", function()
			local missile = planOf("VWpn_AirMissile_T1").Smoke
			local rocket = planOf("VWpn_RocketPod_T1").Smoke
			expect(missile.Seconds >= 2 and missile.Seconds <= 3).toBe(true)
			expect(rocket.Seconds < missile.Seconds).toBe(true)
			-- 흰회색
			expect(missile.Color[1] > 190 and missile.Color[2] > 190 and missile.Color[3] > 190).toBe(true)
		end)
	end)

	t.describe("크기", function()
		t.test(
			"지름은 구경에 비례하고(최소 지름 이상), 같은 종류에서 구경이 클수록 크다",
			function()
				local small = ProjectileLook.plan(look, "Shell", 60)
				local mid = ProjectileLook.plan(look, "Shell", 155)
				local big = ProjectileLook.plan(look, "Shell", 406)
				expect(small.Diameter <= mid.Diameter).toBe(true)
				expect(mid.Diameter < big.Diameter).toBe(true)
				expect(big.Diameter).toBeNear(406 * look.StudsPerMm, 1e-9)
				expect(mid.Length < big.Length).toBe(true)
			end
		)

		t.test("아주 작은 구경도 최소 지름·최소 길이(Config)를 지킨다", function()
			for _, ammo in { "Shell", "GuidedMissile", "Rocket", "Bomb" } do
				local plan = ProjectileLook.plan(look, ammo, 1)
				expect(plan.Diameter >= look.MinDiameter - 1e-9).toBe(true)
				expect(plan.Length >= look.MinLength - 1e-9).toBe(true)
			end
		end)

		t.test(
			"실제 무기 16종 모두 화면에서 보이는 크기다(지름 >= 최소, 예광은 정의 크기)",
			function()
				for _, id in allWeaponIds() do
					local plan = planOf(id)
					if plan.Kind == "Tracer" then
						expect(plan.Length >= 2).toBe(true)
					else
						expect(plan.Diameter >= look.MinDiameter - 1e-9).toBe(true)
						expect(plan.Length >= look.MinLength - 1e-9).toBe(true)
					end
				end
			end
		)

		t.test(
			"모든 파트가 탄 길이 범위 안에 있고 크기가 양수다(불꽃·빛은 뒤로 나온다)",
			function()
				for _, id in allWeaponIds() do
					local plan = planOf(id)
					local front, back = -plan.Length / 2, plan.Length / 2
					for _, part in plan.Parts do
						for axis = 1, 3 do
							expect(part.Size[axis] > 0).toBe(true)
						end
						expect(#part.Color).toBe(3)
						expect(part.Transparency >= 0 and part.Transparency <= 1).toBe(true)
						if part.Name ~= "Flame" and part.Name ~= "Glow" then
							-- 원통은 Yaw 90 이라 길이(Size[1])가 Z 방향이다
							local zExtent = if part.Shape == "Cylinder" then part.Size[1] else part.Size[3]
							expect(part.Offset[3] - zExtent / 2 >= front - 1e-6).toBe(true)
							expect(part.Offset[3] + zExtent / 2 <= back + 1e-6).toBe(true)
						end
					end
				end
			end
		)

		t.test("쐐기 코 네 장은 몸통 앞(-Z)에 있고 위·아래·좌·우를 덮는다", function()
			local plan = planOf("VWpn_TankCannon_T1")
			local body = bodyOf(plan)
			local sides = {}
			for _, part in plan.Parts do
				if string.sub(part.Name, 1, 4) == "Nose" then
					expect(part.Shape).toBe("Wedge")
					expect(part.Offset[3] < body.Offset[3] - body.Size[1] / 2).toBe(true) -- 몸통 앞끝보다 더 앞
					local key = (part.Offset[1] > 0 and "R" or part.Offset[1] < 0 and "L" or "")
						.. (part.Offset[2] > 0 and "U" or part.Offset[2] < 0 and "D" or "")
					sides[key] = true
				end
			end
			expect(sides.U).toBe(true)
			expect(sides.D).toBe(true)
			expect(sides.L).toBe(true)
			expect(sides.R).toBe(true)
		end)
	end)
end
