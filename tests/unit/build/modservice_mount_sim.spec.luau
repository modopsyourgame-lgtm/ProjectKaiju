--!nonstrict
-- ModService 무기 거치 시뮬레이션 스펙(실제 ModService·VehicleService·VehicleWeaponService·ProjectileService 소스를 ServiceWorld 의 가짜 세계에서 실행). 계약: docs/stages/stage-10b.md §3.8·§9, 결정 D-274.
-- 사양 문장: "차량 위 무기 거치(민간인이 얻을 수 있는 무기만)". 새 발사 경로·새 리모트 없음 — 6b 차량 무기 체계(Vehicle.Fire·ProjectileService.spawn·WeaponRules)를 그대로 쓴다.
return function(t)
	local ServiceWorld = require("../../support/ServiceWorld")
	local MapWorld = require("../../support/MapWorld")
	local expect = t.expect

	local Names = t.load("shared/Names")
	local ModCfg = t.load("shared/Config/Mod")
	local BuildCfg = t.load("shared/Config/Build")
	local DestructionCfg = t.load("shared/Config/Destruction")
	local VehicleWeaponsCfg = t.load("shared/Config/VehicleWeapons")
	local MOUNT = "Mod_WeaponMount"
	local PISTOL, SMG, SHOTGUN, RIFLE = "Wpn_Pistol_T1", "Wpn_Smg_T1", "Wpn_Shotgun_T1", "Wpn_Rifle_T1"
	local SERVICES = {
		"FactionService",
		"RelationService",
		"CombatService",
		"WeaponService",
		"VehicleService",
		"VehicleWeaponService",
		"ProjectileService",
		"FarmService",
		"ModService",
	}

	local function newWorld()
		local world = ServiceWorld.new({ services = SERVICES, mod = true })
		expect(world.init()).toBeNil()
		world.start()
		world.Mod = world.Services.ModService
		world.Weapon = world.Services.VehicleWeaponService
		return world
	end

	local function setup(world)
		local player = world.addModder("A")
		local car = world.addModVehicle(nil, { owner = player, near = player })
		return player, car
	end

	t.describe("거치 무기 선택(허용 4종 중 내가 해금했거나 소지품에 가진 것만)", function()
		t.test("허용 4종은 각각 대응하는 차량 무기로 거치된다(Attr.MountedWeapon)", function()
			local world = newWorld()
			local player = world.addModder("A")
			world.unlockMod(player, MOUNT)
			for index, itemId in { PISTOL, SMG, SHOTGUN, RIFLE } do
				world.unlockWeapon(player, itemId)
				local car =
					world.addModVehicle(nil, { owner = player, near = player, offset = { 8 + index * 0.01, 0 } })
				expect({ world.Mod.install(player, car, MOUNT, itemId) }).toEqual({ true, "Ok" })
				expect(world.mountedWeapon(car)).toBe(ModCfg.WeaponMount.Allowed[itemId])
				expect(world.modsOf(car)).toEqual({ MOUNT })
				world.step(ModCfg.Install.Cooldown)
			end
			expect(world.modCounters().Mounted).toBe(4)
		end)

		t.test("소지품(로드아웃)에 가진 무기도 된다(해금 없이)", function()
			local world = newWorld()
			local player, car = setup(world)
			world.unlockMod(player, MOUNT)
			world.giveLoadoutWeapon(player, SMG)
			expect({ world.Mod.install(player, car, MOUNT, SMG) }).toEqual({ true, "Ok" })
			expect(world.mountedWeapon(car)).toBe("VWpn_MountSmg_T1")
		end)

		t.test(
			"안 가진 무기·허용 목록 밖 ID·option 없음은 BadOption — 거치대·Attribute·파밍 부품 소모가 없다",
			function()
				local world = newWorld()
				local player, car = setup(world)
				world.grantMod(player, MOUNT)
				world.unlockWeapon(player, PISTOL)
				for _, option in { RIFLE, "Wpn_Nope", "VWpn_MountPistol_T1" } do
					expect({ world.Mod.install(player, car, MOUNT, option) }).toEqual({ false, "BadOption" })
				end
				expect({ world.Mod.install(player, car, MOUNT) }).toEqual({ false, "BadOption" })
				expect(world.mountedWeapon(car)).toBeNil()
				expect(world.mountVisuals(car)).toEqual({})
				expect(world.modsOf(car)).toEqual({})
				expect(world.modParts(player, MOUNT)).toBe(1)
				expect(world.modCounters().Mounted).toBe(0)
			end
		)

		t.test(
			"파밍한 거치 부품은 1개 소모하고, 한 차량에 거치는 한 번뿐이다(Already)",
			function()
				local world = newWorld()
				local player, car = setup(world)
				world.grantMod(player, MOUNT, 2)
				world.unlockWeapon(player, PISTOL)
				expect({ world.Mod.install(player, car, MOUNT, PISTOL) }).toEqual({ true, "Ok" })
				expect(world.modParts(player, MOUNT)).toBe(1)
				world.step(ModCfg.Install.Cooldown)
				expect({ world.Mod.install(player, car, MOUNT, PISTOL) }).toEqual({ false, "Already" })
				expect(world.modParts(player, MOUNT)).toBe(1)
				expect(#world.mountVisuals(car)).toBe(1)
			end
		)
	end)

	t.describe("거치대(회색 박스, 차량 PrimaryPart 에 용접)", function()
		t.test(
			"차량 Model 안에 생기고 차체 기준 VisualOffset 위치·충돌/질량 없음·용접",
			function()
				local world = newWorld()
				local player, car = setup(world)
				world.unlockMod(player, MOUNT)
				world.unlockWeapon(player, PISTOL)
				expect(#world.mountVisuals(car)).toBe(0)
				expect({ world.Mod.install(player, car, MOUNT, PISTOL) }).toEqual({ true, "Ok" })
				local visuals = world.mountVisuals(car)
				expect(#visuals).toBe(1)
				local mount = visuals[1]
				expect(mount.Parent).toBe(car)
				local offset = ModCfg.WeaponMount.VisualOffset
				local expected = car.PrimaryPart.CFrame * MapWorld.CFrame.new(offset[1], offset[2], offset[3])
				local at = mount.PrimaryPart.Position
				expect(at.X).toBeNear(expected.Position.X, 1e-6)
				expect(at.Y).toBeNear(expected.Position.Y, 1e-6)
				expect(at.Z).toBeNear(expected.Position.Z, 1e-6)
				local welded = false
				for _, descendant in mount:GetDescendants() do
					if descendant:IsA("BasePart") then
						expect(descendant.CanCollide).toBe(false)
						expect(descendant.Massless).toBe(true)
						expect(descendant.Anchored).toBe(false)
					elseif descendant.ClassName == "WeldConstraint" then
						expect(descendant.Part0).toBe(car.PrimaryPart)
						expect(descendant.Part1).toBe(mount.PrimaryPart)
						welded = true
					end
				end
				expect(welded).toBe(true)
			end
		)
	end)

	t.describe("거치 뒤 운전자는 6b 차량 무기 체계로 쏜다(새 리모트 없음)", function()
		local function mounted(world, itemId)
			local player, car = setup(world)
			world.unlockMod(player, MOUNT)
			world.unlockWeapon(player, itemId or PISTOL)
			expect({ world.Mod.install(player, car, MOUNT, itemId or PISTOL) }).toEqual({ true, "Ok" })
			expect(world.boardDriver(player, car)).toBe(true)
			world.step(1) -- 장착 대기(EquipTime) 지남
			return player, car
		end

		t.test(
			"VehicleWeaponService 가 거치 무기를 슬롯 1 로 인식한다(탄창·예비 탄은 차량 무기 설정)",
			function()
				local world = newWorld()
				local player, car = mounted(world, RIFLE)
				local state = world.Weapon.getWeaponState(car)
				expect(#state).toBe(1)
				expect(state[1].WeaponId).toBe("VWpn_MountRifle_T1")
				expect(state[1].Mag).toBe(VehicleWeaponsCfg.VWpn_MountRifle_T1.MagazineSize)
				expect(world.Weapon.getSnapshot(player).VehicleId).toBe("Civ_Vehicle_1")
			end
		)

		t.test(
			"운전자가 Vehicle.Fire 로 쏘면 ProjectileService.spawn 이 거치 무기·Kind Explosion 으로 불린다",
			function()
				local world = newWorld()
				local player, car = mounted(world, SMG)
				world.fireMounted(player)
				local shots = world.mountedShots()
				expect(#shots).toBe(1)
				expect(shots[1].WeaponId).toBe("VWpn_MountSmg_T1")
				expect(shots[1].Kind).toBe("Explosion")
				expect(shots[1].Attacker).toBe(player)
				local cfg = VehicleWeaponsCfg.VWpn_MountSmg_T1.Projectile
				expect(shots[1].Velocity.Magnitude).toBeNear(cfg.Speed, 1e-6)
				expect(world.Weapon.getCounters().Shots).toBe(1)
				expect(world.Weapon.getWeaponState(car)[1].Mag).toBe(
					VehicleWeaponsCfg.VWpn_MountSmg_T1.MagazineSize - 1
				)
			end
		)

		t.test("거치하지 않은 같은 차량은 쏠 수 없다(무기 없는 차량)", function()
			local world = newWorld()
			local player, car = setup(world)
			expect(world.boardDriver(player, car)).toBe(true)
			world.step(1)
			expect(world.Weapon.getWeaponState(car)).toBeNil()
			world.fireMounted(player)
			expect(#world.mountedShots()).toBe(0)
			expect(world.Weapon.getCounters().Shots).toBe(0)
		end)

		t.test("승객은 쏠 수 없다(운전자만)", function()
			local world = newWorld()
			local player, car = mounted(world, PISTOL)
			local rider = world.addModder("B", 2, 2)
			expect(world.boardPassenger(rider, car, 1)).toBe(true)
			world.fireMounted(rider)
			expect(#world.mountedShots()).toBe(0)
			world.fireMounted(player)
			expect(#world.mountedShots()).toBe(1)
		end)

		t.test("거치 무기 종류(Explosion)는 건물·건설물을 부수는 종류가 아니다", function()
			for _, weaponId in ModCfg.WeaponMount.Allowed do
				local kind = VehicleWeaponsCfg[weaponId].Kind
				expect(kind).toBe("Explosion")
				expect(DestructionCfg.Blast.Kinds[kind]).toBe(false)
				expect(BuildCfg.DamageKinds[kind]).toBe(false)
			end
		end)

		t.test("거치 전용 리모트는 없다(발사·상태 리모트는 6b 것 그대로)", function()
			for name, remote in Names.Remote do
				expect(string.find(string.lower(name), "mount", 1, true)).toBeNil()
				expect(string.find(string.lower(remote), "mount", 1, true)).toBeNil()
			end
		end)
	end)

	t.describe("거치 무기가 없는 군 차량은 6b 정적 무기가 그대로 우선이다", function()
		t.test("Attr.MountedWeapon 이 있어도 정적 무기를 쓴다(VehicleWeapon.weaponsOfMounted)", function()
			local world = newWorld()
			local tank = world.addModVehicle("Mil_Tank_T1", { default = true })
			tank:SetAttribute(Names.Attr.MountedWeapon, "VWpn_MountPistol_T1")
			local driver = world.addModSoldier("S", 6, 0)
			expect(world.boardDriver(driver, tank)).toBe(true)
			world.step(1)
			local state = world.Weapon.getWeaponState(tank)
			expect(#state).toBe(1)
			expect(state[1].WeaponId).never.toBe("VWpn_MountPistol_T1")
		end)
	end)
end
