--!nonstrict
-- ModService 수명주기 시뮬레이션 스펙(실제 ModService·VehicleService 소스를 ServiceWorld 의 가짜 세계에서 실행). 계약: docs/stages/stage-10b.md §3.8·§9, 결정 D-273.
-- 사양 문장: "개조는 그 차량 인스턴스에 붙고, 차량이 사라지면 함께 사라진다."
--   VehicleService.Despawned·Destroyed 에서 ModLedger 기록·Attribute·거치대·위장막 항목을 지운다(두 번 와도 안전). 맵 기본 차량의 방치 복귀(같은 인스턴스)는 개조를 유지한다.
return function(t)
	local ServiceWorld = require("../../support/ServiceWorld")
	local MapWorld = require("../../support/MapWorld")
	local Vector3 = MapWorld.Vector3
	local expect = t.expect

	local Names = t.load("shared/Names")
	local ModCfg = t.load("shared/Config/Mod")
	local Camo = ModCfg.Camo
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
	local ALL = { "Mod_Health", "Mod_Speed", "Mod_WeaponMount", "Mod_Reflector", "Mod_Camo" }

	local function newWorld()
		local world = ServiceWorld.new({ services = SERVICES, mod = true })
		expect(world.init()).toBeNil()
		world.start()
		world.Mod = world.Services.ModService
		world.Vehicle = world.Services.VehicleService
		return world
	end

	local function record(signal)
		local list = {}
		signal:Connect(function(...)
			table.insert(list, { ... })
		end)
		return list
	end

	-- 다섯 개조를 모두 붙인 차량
	local function fullyModded(world, player, opts)
		local car = world.addModVehicle(nil, opts or { owner = player, near = player })
		world.unlockWeapon(player, "Wpn_Pistol_T1")
		for _, modId in ALL do
			world.unlockMod(player, modId)
			local option = if modId == "Mod_WeaponMount" then "Wpn_Pistol_T1" else nil
			expect({ world.Mod.install(player, car, modId, option) }).toEqual({ true, "Ok" })
			world.step(ModCfg.Install.Cooldown)
		end
		return car
	end

	local MOD_ATTRS = { "VehicleMods", "MountedWeapon", "CamoColor", "CamoMaterial", "DetectionScale" }

	local function expectCleared(world, car)
		for _, name in MOD_ATTRS do
			expect(car:GetAttribute(Names.Attr[name])).toBeNil()
		end
		expect(world.Mod.getMods(car)).toEqual({})
		expect(world.modsOf(car)).toEqual({})
		expect(world.mountVisuals(car)).toEqual({})
		expect(world.modCounters().CamoVehicles).toBe(0)
		expect(world.modCounters().Mounted).toBe(0)
	end

	t.describe("차량이 사라지면(Despawned) 개조도 함께 사라진다", function()
		t.test(
			"기록·Attribute 5종·거치대·위장막 항목이 지워지고 Cleared(차량, 개조 ID 사전순, 사유)가 한 번 난다",
			function()
				local world = newWorld()
				world.setCamoSurface({ Material = "Grass" })
				local player = world.addModder("A")
				local car = fullyModded(world, player)
				expect(car:GetAttribute(Names.Attr.MountedWeapon)).never.toBeNil()
				expect(#world.mountVisuals(car)).toBe(1)
				local mount = world.mountVisuals(car)[1]
				local cleared = record(world.Mod.Cleared)
				world.despawnModVehicle(car, "Server")
				expect(#cleared).toBe(1)
				expect(cleared[1][1]).toBe(car)
				local sorted = table.clone(ALL)
				table.sort(sorted)
				expect(cleared[1][2]).toEqual(sorted)
				expect(cleared[1][3]).toBe("Despawned")
				expectCleared(world, car)
				expect(mount.Parent).toBeNil() -- 거치대도 사라졌다
				expect(world.modCounters().Cleared).toBe(1)
			end
		)

		t.test("사라진 차량은 더 샘플링하지 않는다", function()
			local world = newWorld()
			world.setCamoSurface({ Material = "Grass" })
			local player = world.addModder("A")
			local car = world.addModVehicle(nil, { owner = player, near = player })
			world.unlockMod(player, "Mod_Camo")
			world.Mod.install(player, car, "Mod_Camo")
			world.despawnModVehicle(car)
			local before = world.modCounters().CamoSamples
			world.stepModTime(Camo.ForceInterval * 3)
			expect(world.modCounters().CamoSamples).toBe(before)
		end)

		t.test("소유자가 나가면(OwnerLeft) 그 소환 차량의 개조도 정리된다", function()
			local world = newWorld()
			local owner = world.addModder("Owner")
			local car = fullyModded(world, owner)
			local cleared = record(world.Mod.Cleared)
			world.removePlayer(owner)
			expect(#cleared).toBe(1)
			expect(cleared[1][3]).toBe("Despawned")
			expectCleared(world, car)
		end)

		t.test("다른 차량의 개조는 그대로다(개조는 그 인스턴스에만)", function()
			local world = newWorld()
			local player = world.addModder("A")
			local first = fullyModded(world, player)
			local second = world.addModVehicle("Civ_Vehicle_2", { owner = player, near = player, offset = { -8, 0 } })
			world.unlockMod(player, "Mod_Speed")
			expect({ world.Mod.install(player, second, "Mod_Speed") }).toEqual({ true, "Ok" })
			world.despawnModVehicle(first)
			expect(world.modsOf(second)).toEqual({ "Mod_Speed" })
			expect(world.Mod.getMods(second)).toEqual({ "Mod_Speed" })
		end)

		t.test("새 차량은 깨끗하게 시작한다(이전 차량의 기록을 물려받지 않는다)", function()
			local world = newWorld()
			local player = world.addModder("A")
			world.unlockMod(player, "Mod_Speed")
			local first = world.addModVehicle(nil, { owner = player, near = player })
			expect({ world.Mod.install(player, first, "Mod_Speed") }).toEqual({ true, "Ok" })
			world.despawnModVehicle(first)
			world.step(ModCfg.Install.Cooldown)
			local second = world.addModVehicle(nil, { owner = player, near = player })
			expect(world.Mod.getMods(second)).toEqual({})
			expect({ world.Mod.install(player, second, "Mod_Speed") }).toEqual({ true, "Ok" }) -- Already 가 아니다
		end)
	end)

	t.describe("차량이 파괴되면(Destroyed) 개조도 사라진다", function()
		t.test(
			"Destroyed 에서 정리하고 사유는 Destroyed, 뒤따르는 Despawned 는 아무 일도 하지 않는다",
			function()
				local world = newWorld()
				world.setCamoSurface({ Material = "Grass" })
				local player = world.addModder("A")
				local car = fullyModded(world, player)
				local cleared = record(world.Mod.Cleared)
				expect(world.wreckVehicle(car).Destroyed).toBe(true)
				expect(#cleared).toBe(1)
				expect(cleared[1][3]).toBe("Destroyed")
				expectCleared(world, car)
				world.despawnModVehicle(car, "Wreck")
				expect(#cleared).toBe(1) -- 두 번 와도 한 번만
				expect(world.modCounters().Cleared).toBe(1)
			end
		)

		t.test(
			"신호가 두 번 와도 안전하다(같은 차량에 Despawned·Destroyed 를 직접 반복)",
			function()
				local world = newWorld()
				local player = world.addModder("A")
				world.unlockMod(player, "Mod_Reflector")
				local car = world.addModVehicle(nil, { owner = player, near = player })
				world.Mod.install(player, car, "Mod_Reflector")
				local cleared = record(world.Mod.Cleared)
				for _ = 1, 2 do
					world.Vehicle.Despawned:Fire(car, player.UserId, "Server")
					world.Vehicle.Destroyed:Fire(car, nil, player.UserId)
				end
				expect(#cleared).toBe(1)
				expectCleared(world, car)
			end
		)

		t.test("개조가 없던 차량의 정리는 아무 신호도 내지 않는다", function()
			local world = newWorld()
			local player = world.addModder("A")
			local car = world.addModVehicle(nil, { owner = player, near = player })
			local cleared = record(world.Mod.Cleared)
			world.despawnModVehicle(car)
			expect(#cleared).toBe(0)
			expect(world.modCounters().Cleared).toBe(0)
		end)

		t.test("파괴된 차량은 더 개조할 수 없다(NoTarget)", function()
			local world = newWorld()
			local player = world.addModder("A")
			local car = world.addModVehicle(nil, { owner = player, near = player })
			world.unlockMod(player, "Mod_Speed")
			world.wreckVehicle(car)
			expect({ world.Mod.install(player, car, "Mod_Speed") }).toEqual({ false, "NoTarget" })
		end)
	end)

	t.describe("맵 기본 차량의 방치 복귀(같은 인스턴스)는 개조를 유지한다(D-273)", function()
		t.test("제자리로 옮기고 수리해도 신호가 없으므로 개조·Attribute 가 남는다", function()
			local world = newWorld()
			local player = world.addModder("A")
			local car = world.addDefaultVehicle(nil, { near = player })
			world.unlockMod(player, "Mod_Speed")
			world.unlockMod(player, "Mod_Reflector")
			expect({ world.Mod.install(player, car, "Mod_Speed") }).toEqual({ true, "Ok" })
			world.step(ModCfg.Install.Cooldown)
			expect({ world.Mod.install(player, car, "Mod_Reflector") }).toEqual({ true, "Ok" })
			local cleared = record(world.Mod.Cleared)
			world.moveVehicleTo(car, Vector3.new(500, car.PrimaryPart.Position.Y, 500)) -- 복귀(PivotTo)
			world.Vehicle.repair(car, 1e9)
			world.step(60)
			expect(#cleared).toBe(0)
			expect(world.Mod.getMods(car)).toEqual({ "Mod_Speed", "Mod_Reflector" })
			expect(car:GetAttribute(Names.Attr.DetectionScale)).toBe(ModCfg.Effects.DetectionScale)
		end)
	end)
end
