--!nonstrict
-- 10b 개조 흐름 시뮬레이션 스펙(실제 ModService·VehicleService·VehicleWeaponService·ProjectileService·FarmService 소스를 ServiceWorld 의 가짜 세계에서 실행). 계약: docs/stages/stage-10b.md §6·§9.
-- 한 사람의 한 판: 파밍 부품 + 해금 → Mod.GetState 로 대상 확인 → Mod.Install(리모트 경로) → 부품 소모·Farm.State 갱신 → 탑승해 거치 무기 발사 → 차량 파괴로 개조 소멸.
-- 클라이언트가 보내는 것은 (차량 참조, 개조 ID, 무기 선택)뿐이고 서버가 전부 다시 검증한다(거짓 인자는 거절).
return function(t)
	local ServiceWorld = require("../../support/ServiceWorld")
	local expect = t.expect

	local Names = t.load("shared/Names")
	local ModCfg = t.load("shared/Config/Mod")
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
		return world
	end

	t.test("한 판 흐름: GetState → Install(파밍·해금) → 탑승·발사 → 파괴로 소멸", function()
		local world = newWorld()
		world.setCamoSurface({ Material = "Sand" })
		local player = world.addModder("A")
		local car = world.addModVehicle(nil, { owner = player, near = player })
		world.grantMod(player, "Mod_Health")
		world.unlockMod(player, "Mod_Camo")
		world.unlockMod(player, "Mod_WeaponMount")
		world.giveLoadoutWeapon(player, "Wpn_Pistol_T1")

		-- 조회: 가까운 내 차량이 대상, 설치된 것 없음, 소지품 권총이 거치 가능
		local state = world.modGetState(player)
		expect(state.Target).toBe(car)
		expect(state.TargetVehicleId).toBe("Civ_Vehicle_1")
		expect(state.Installed).toEqual({})
		expect(state.OwnedWeapons).toEqual({ Wpn_Pistol_T1 = true })

		-- 파밍 부품 설치: 소모 + 파밍 장부 알림
		world.clearFarmSends()
		expect({ world.modInstall(player, car, "Mod_Health") }).toEqual({ true, "Ok" })
		expect(world.modParts(player, "Mod_Health")).toBe(0)
		local farmStates = world.farmStatesTo(player)
		expect(#farmStates).toBeGreaterThan(0)
		expect(farmStates[#farmStates].Mods.Mod_Health).toBeNil()
		world.step(ModCfg.Install.Cooldown)

		-- 해금 부품 설치(위장막 + 거치)
		expect({ world.modInstall(player, car, "Mod_Camo") }).toEqual({ true, "Ok" })
		world.step(ModCfg.Install.Cooldown)
		expect({ world.modInstall(player, car, "Mod_WeaponMount", "Wpn_Pistol_T1") }).toEqual({ true, "Ok" })
		local _, material = world.camoOf(car)
		expect(material).toBe("Sand")
		state = world.modGetState(player)
		expect(state.Installed).toEqual({ Mod_Health = true, Mod_WeaponMount = true, Mod_Camo = true })
		expect(car:GetAttribute(Names.Attr.VehicleMods)).toBe("Mod_Health,Mod_WeaponMount,Mod_Camo")

		-- 탑승해 거치 무기로 쏜다
		expect(world.boardDriver(player, car)).toBe(true)
		world.step(1)
		world.fireMounted(player)
		local shots = world.mountedShots()
		expect(#shots).toBe(1)
		expect(shots[1].WeaponId).toBe("VWpn_MountPistol_T1")
		expect(shots[1].Kind).toBe("Explosion")

		-- 탑승 중에는 더 개조할 수 없다
		world.unlockMod(player, "Mod_Speed")
		world.step(ModCfg.Install.Cooldown)
		expect({ world.modInstall(player, car, "Mod_Speed") }).toEqual({ false, "Seated" })

		-- 파괴되면 개조가 사라지고 조회에서 대상도 사라진다
		world.wreckVehicle(car)
		expect(world.modsOf(car)).toEqual({})
		local after = world.modGetState(player) -- 탑승자가 죽었으면 조회 자체가 nil 이다
		expect(after == nil or after.Target == nil).toBe(true)
		expect(world.modCounters().Cleared).toBe(1)
	end)

	t.test(
		"거짓 인자: 서버는 클라이언트의 차량 참조·개조 ID·무기 선택을 믿지 않는다",
		function()
			local world = newWorld()
			local player = world.addModder("A")
			local car = world.addModVehicle(nil, { owner = player, near = player })
			local stranger = world.addModder("B", 2, 2)
			local theirs = world.addModVehicle(nil, { owner = stranger, near = stranger, offset = { 4, 4 } })
			local tank = world.addModVehicle("Mil_Tank_T1", { default = true, near = player, offset = { -6, 0 } })
			local fake = world.newInstance("Model", "Fake")
			fake.Parent = world.workspace
			for _, modId in { "Mod_Health", "Mod_Speed", "Mod_WeaponMount" } do
				world.unlockMod(player, modId)
			end
			local lies = {
				{ { theirs, "Mod_Health" }, "NotYours" },
				{ { tank, "Mod_Health" }, "WrongVehicle" },
				{ { fake, "Mod_Health" }, "NoTarget" },
				{ { "차량", "Mod_Health" }, "Invalid" },
				{ { car, "Mod_Nope" }, "Invalid" },
				{ { car, "Mod_WeaponMount", "Wpn_Rifle_T1" }, "BadOption" }, -- 안 가진 무기
				{ { car, "Mod_WeaponMount", "Wpn_Pistol_T1" }, "BadOption" }, -- 안 가진 무기
				{ { car, "Mod_Speed", "Wpn_Pistol_T1" }, "BadOption" }, -- 옵션이 필요 없는 개조
			}
			for index, lie in lies do
				local ok, code = world.modInstall(player, table.unpack(lie[1]))
				expect(index .. ": " .. tostring(ok) .. "," .. tostring(code)).toBe(index .. ": false," .. lie[2])
				world.step(1)
			end
			expect(world.modsOf(car)).toEqual({})
			expect(world.modsOf(theirs)).toEqual({})
			expect(world.modsOf(tank)).toEqual({})
			expect(world.mountVisuals(car)).toEqual({})
			expect(world.modCounters().Installs).toBe(0)
		end
	)

	t.test("군인은 조회도 설치도 안 된다(군대는 개조할 수 없다)", function()
		local world = newWorld()
		local soldier = world.addModSoldier("S")
		local car = world.addDefaultVehicle(nil, { near = soldier })
		world.unlockMod(soldier, "Mod_Health")
		expect(world.modGetState(soldier)).toBeNil()
		expect({ world.modInstall(soldier, car, "Mod_Health") }).toEqual({ false, "WrongFaction" })
		expect(world.modsOf(car)).toEqual({})
	end)

	t.test(
		"Mod.Install 호출 제한(진짜 Net): 연타하면 응답이 nil 이고 서버 상태는 안 바뀐다",
		function()
			local world = newWorld()
			local player = world.addModder("A")
			local car = world.addModVehicle(nil, { owner = player, near = player })
			world.unlockMod(player, "Mod_Health")
			expect(world.modInstall(player, car, "Mod_Health")).toBe(true)
			expect(world.modInstall(player, car, "Mod_Health")).toBe(false) -- Cooldown
			expect(world.modInstall(player, car, "Mod_Health")).toBe(false)
			expect(world.modInstall(player, car, "Mod_Health")).toBeNil() -- 호출 제한(Burst 3)
			expect(world.modCounters().Installs).toBe(1)
			expect(world.modsOf(car)).toEqual({ "Mod_Health" })
		end
	)
end
