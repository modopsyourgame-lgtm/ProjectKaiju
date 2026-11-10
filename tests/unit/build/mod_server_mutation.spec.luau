--!nonstrict
-- 10b 개조 서버 연결부 변이 시험(계약 §9): 핵심 줄을 일부러 망가뜨린 ModService·VehicleWeaponService 사본이 "잡히는지" 확인한다.
-- 서버 소스는 Roblox 연결부라서 변이한 소스를 ServiceWorld 의 가짜 세계에서 world.runSource 로 실행한다(서비스는 overrides 로 갈아 끼운다).
-- 각 변이체마다 같은 시나리오를 원본과 변이체에 돌려서 원본은 기대값과 같고 변이체는 달라야 한다(시나리오는 비교하기 쉬운 값 하나를 돌려준다. 변이체가 시나리오 중 오류를 던지면 "ERROR").
-- 순수 규칙(ModRules·ModLedger·CamoSample·VehicleWeapon)의 변이는 build_logic_mutation.
--  ModService  1 탑승 중 판정 삭제  2 차량 탑승자 판정 삭제  3 거리 측정 삭제  4 진영 판정 삭제  5 생존 판정 삭제  6 준비 판정 삭제  7 파괴된 차량 판정 삭제  8 소환 소유 판정 삭제
--              9 해금 판정 삭제  10 파밍 부품 판정 삭제  11 이미 설치 판정 삭제  12 쿨다운 입력 삭제  13 쿨다운 기록 삭제  14 부품 소모 삭제  15 소모 분기 삭제  16 소지 무기 판정 삭제
--              17 Installed 신호 삭제  18 FreeInstall 고정  19 인자 모양 판정 삭제  20 소모 실패 되돌림 삭제  21 체력 배율 변경  22 속도 배율 변경  23 반사판 배율 변경
--              24 Despawned 정리 삭제  25 Destroyed 정리 삭제  26 거치대 제거 삭제  27 위장막 항목 삭제 삭제  28 거치대 용접 대상  29 거치대 충돌 허용  30 거치대 질량 허용
--              31 위장막 재질 쓰기 삭제  32 위장막 다시 쓰기 억제 삭제  33 위장막 이동 위치 기록 삭제  34 틱당 상한 삭제  35 물 위 무시 삭제
--              36 조회 진영 판정 삭제  37 조회 생존 판정 삭제  38 조회 대상 자격 삭제  39 조회 번호 증가 삭제
--  VehicleWeaponService  40 차량 기록의 거치 무기 인식 삭제  41 운전자 검사의 거치 무기 인식 삭제
return function(t)
	local ServiceWorld = require("../../support/ServiceWorld")
	local MapWorld = require("../../support/MapWorld")
	local Mutate = require("../../support/Mutate")
	local Vector3, Color3 = MapWorld.Vector3, MapWorld.Color3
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
	local COOLDOWN = ModCfg.Install.Cooldown
	local PATHS = {
		ModService = "src/server/Services/ModService.luau",
		VehicleWeaponService = "src/server/Services/VehicleWeaponService.luau",
	}

	-- mutation = { Target = 서비스 이름, Edits = { { 찾을 문자열, 바꿀 문자열 }... } } (없으면 원본). config = ServiceWorld config
	local function newWorld(mutation, config)
		local world = ServiceWorld.new({
			services = SERVICES,
			mod = true,
			config = config,
			overrides = function(w)
				if mutation == nil then
					return {}
				end
				local source = t.readFile(PATHS[mutation.Target])
				for _, edit in mutation.Edits do
					source = Mutate.source(source, edit[1], edit[2])
				end
				return { [mutation.Target] = w.runSource(source, w.servicesFolder) }
			end,
		})
		expect(world.init()).toBeNil()
		world.start()
		world.Mod = world.Services.ModService
		world.Vehicle = world.Services.VehicleService
		world.Weapon = world.Services.VehicleWeaponService
		return world
	end

	----------------------------------------------------------------------
	-- 시나리오 도우미
	----------------------------------------------------------------------
	local function setup(world, extra)
		local player = world.addModder("A")
		local car = world.addModVehicle(nil, { owner = player, near = player })
		for _, modId in extra or {} do
			world.unlockMod(player, modId)
		end
		return player, car
	end

	local function install(world, player, car, modId, option)
		return select(2, world.Mod.install(player, car, modId, option))
	end

	local function record(signal)
		local list = {}
		signal:Connect(function(...)
			table.insert(list, { ... })
		end)
		return list
	end

	----------------------------------------------------------------------
	-- 변이 표: { 이름, Target, Edits, 시나리오(world) → 값, 원본 기대값, 세계 설정(config)? }
	----------------------------------------------------------------------
	local MUTANTS = {
		{
			"탑승 중 판정 삭제 → 차 안에서 다른 차량을 개조한다",
			"ModService",
			{ { "Seated = humanoid ~= nil and humanoid.SeatPart ~= nil,", "Seated = false," } },
			function(world)
				local player, car = setup(world, { "Mod_Speed" })
				local own = world.addModVehicle("Civ_Vehicle_2", { owner = player, near = player, offset = { -8, 0 } })
				world.boardDriver(player, own)
				return install(world, player, car, "Mod_Speed")
			end,
			"Seated",
		},
		{
			"차량 탑승자 판정 삭제 → 남이 운전 중인 차량을 개조한다",
			"ModService",
			{ { "Occupied = #vehicleService.getOccupants(vehicle) > 0,", "Occupied = false," } },
			function(world)
				local player, car = setup(world, { "Mod_Speed" })
				local other = world.addModder("B", 3, 3)
				world.boardDriver(other, car)
				return install(world, player, car, "Mod_Speed")
			end,
			"Seated",
		},
		{
			"거리 측정 삭제 → 멀리 있는 차량을 개조한다",
			"ModService",
			{ { "return horizontalDistance(root.Position, primary.Position)", "return 0" } },
			function(world)
				local player, car = setup(world, { "Mod_Speed" })
				world.moveVehicleTo(car, Vector3.new(900, 5, 900))
				return install(world, player, car, "Mod_Speed")
			end,
			"TooFar",
		},
		{
			"진영 판정 삭제 → 군인이 개조한다",
			"ModService",
			{
				{
					"Faction = if factionService ~= nil then factionService.getFaction(player) else nil,",
					'Faction = "Civilian",',
				},
			},
			function(world)
				local soldier = world.addModSoldier("S")
				local car = world.addDefaultVehicle(nil, { near = soldier })
				world.unlockMod(soldier, "Mod_Speed")
				return install(world, soldier, car, "Mod_Speed")
			end,
			"WrongFaction",
		},
		{
			"생존 판정 삭제 → 죽은(스폰 단계 아님) 사람이 개조한다",
			"ModService",
			{ { "Alive = isAlive(player, humanoid),", "Alive = true," } },
			function(world)
				local player, car = setup(world, { "Mod_Speed" })
				world.Services.SpawnService.setPhase(player, "Dead")
				return install(world, player, car, "Mod_Speed")
			end,
			"NotAlive",
		},
		{
			"준비 판정 삭제 → 스폰이 묶인 동안에도 개조한다",
			"ModService",
			{
				{
					"Ready = plan ~= nil and not (spawnService ~= nil and spawnService.isSpawnHeld() == true),",
					"Ready = true,",
				},
			},
			function(world)
				local player, car = setup(world, { "Mod_Speed" })
				world.Services.SpawnService.holdSpawns("test")
				return install(world, player, car, "Mod_Speed")
			end,
			"NotReady",
		},
		{
			"파괴된 차량 판정 삭제 → 파괴된 차량을 개조한다",
			"ModService",
			{ { "Alive = info.Alive == true,", "Alive = true," } },
			function(world)
				local player, car = setup(world, { "Mod_Speed" })
				world.wreckVehicle(car)
				return install(world, player, car, "Mod_Speed")
			end,
			"NoTarget",
		},
		{
			"소환 소유 판정 삭제 → 남의 소환 차량을 개조한다",
			"ModService",
			{ { "IsDefault = info.Default == true,", "IsDefault = true," } },
			function(world)
				local owner = world.addModder("Owner")
				local thief = world.addModder("Thief", 3, 3)
				local car = world.addModVehicle(nil, { owner = owner, near = thief })
				world.unlockMod(thief, "Mod_Speed")
				return install(world, thief, car, "Mod_Speed")
			end,
			"NotYours",
		},
		{
			"해금 판정 삭제 → 해금 없이 설치한다",
			"ModService",
			{ { "Unlocked = unlockedBy(player, modId),", "Unlocked = true," } },
			function(world)
				local player, car = setup(world)
				return install(world, player, car, "Mod_Speed")
			end,
			"NoPart",
		},
		{
			"파밍 부품 판정 삭제 → 부품 없이 설치한다",
			"ModService",
			{ { "FarmCount = farmCountOf(player, modId),", "FarmCount = 1," } },
			function(world)
				local player, car = setup(world)
				return install(world, player, car, "Mod_Speed")
			end,
			"NoPart",
		},
		{
			"이미 설치 판정 삭제 → 같은 개조를 또 설치한다",
			"ModService",
			{ { "Installed = key ~= nil and ModLedger.has(ledger, key, modId),", "Installed = false," } },
			function(world)
				local player, car = setup(world, { "Mod_Speed" })
				install(world, player, car, "Mod_Speed")
				world.step(COOLDOWN)
				return install(world, player, car, "Mod_Speed")
			end,
			"Already",
		},
		{
			"쿨다운 입력 삭제 → 연달아 설치한다",
			"ModService",
			{ { "LastInstallAt = record.LastInstallAt,", "LastInstallAt = nil," } },
			function(world)
				local player, car = setup(world, { "Mod_Speed", "Mod_Health" })
				install(world, player, car, "Mod_Speed")
				return install(world, player, car, "Mod_Health")
			end,
			"Cooldown",
		},
		{
			"쿨다운 기록 삭제 → 설치해도 쿨다운이 시작하지 않는다",
			"ModService",
			{ { "record.LastInstallAt = now", "" } },
			function(world)
				local player, car = setup(world, { "Mod_Speed", "Mod_Health" })
				install(world, player, car, "Mod_Speed")
				return install(world, player, car, "Mod_Health")
			end,
			"Cooldown",
		},
		{
			"부품 소모 삭제 → 파밍 부품이 줄지 않는다",
			"ModService",
			{ { "if farmService == nil or farmService.consumeMod(player, id) ~= true then", "if false then" } },
			function(world)
				local player, car = setup(world)
				world.grantMod(player, "Mod_Speed")
				install(world, player, car, "Mod_Speed")
				return world.modParts(player, "Mod_Speed")
			end,
			0,
		},
		{
			"소모 분기 삭제 → 파밍으로도 소모하지 않는다(출처 판정 무시)",
			"ModService",
			{ { "if source == SOURCE.Farmed then", "if false then" } },
			function(world)
				local player, car = setup(world)
				world.grantMod(player, "Mod_Speed")
				install(world, player, car, "Mod_Speed")
				return world.modParts(player, "Mod_Speed")
			end,
			0,
		},
		{
			"소지 무기 판정 삭제 → 안 가진 무기를 거치한다",
			"ModService",
			{ { "Owned = ownedWeapons(player)", "Owned = { Wpn_Rifle_T1 = true }" } },
			function(world)
				local player, car = setup(world, { "Mod_WeaponMount" })
				return install(world, player, car, "Mod_WeaponMount", "Wpn_Rifle_T1")
			end,
			"BadOption",
		},
		{
			"Installed 신호 삭제 → 설치 알림이 없다",
			"ModService",
			{ { "ModService.Installed:Fire(player, car, id, source)", "" } },
			function(world)
				local player, car = setup(world, { "Mod_Speed" })
				local installed = record(world.Mod.Installed)
				install(world, player, car, "Mod_Speed")
				return #installed
			end,
			1,
		},
		{
			"FreeInstall 고정 → 부품 없이 설치된다",
			"ModService",
			{ { "local freeInstall = Config.Debug.Mod.FreeInstall == true", "local freeInstall = true" } },
			function(world)
				local player, car = setup(world)
				return install(world, player, car, "Mod_Speed")
			end,
			"NoPart",
		},
		{
			"인자 모양 판정 삭제 → 차량 자리에 문자열이 와도 오류가 난다",
			"ModService",
			{ { "or not Validate.instanceOf(vehicle, VEHICLE_CLASS)", "" } },
			function(world)
				local player = world.addModder("A")
				world.unlockMod(player, "Mod_Speed")
				return install(world, player, "차량", "Mod_Speed")
			end,
			"Invalid",
		},
		{
			"소모 실패 되돌림 삭제 → 부품 소모가 실패해도 속도 효과가 남는다",
			"ModService",
			{
				{
					"if farmService == nil or farmService.consumeMod(player, id) ~= true then\n\t\t\trevertEffect(car, id)",
					"if farmService == nil or farmService.consumeMod(player, id) ~= true then",
				},
			},
			function(world)
				local player, car = setup(world)
				world.grantMod(player, "Mod_Speed")
				world.Services.FarmService.consumeMod = function()
					return false
				end
				local code = install(world, player, car, "Mod_Speed")
				return code .. "," .. tostring(car:GetAttribute(Names.Attr.VehicleSpeedScale))
			end,
			"Failed,1",
		},
		{
			"체력 배율 변경 → 최대 체력이 늘지 않는다",
			"ModService",
			{
				{
					"vehicleService.setHealthScale(vehicle, effects.HealthScale) == true",
					"vehicleService.setHealthScale(vehicle, 1) == true",
				},
			},
			function(world)
				local player, car = setup(world, { "Mod_Health" })
				local base = car:GetAttribute(Names.Attr.VehicleMaxHealth)
				install(world, player, car, "Mod_Health")
				return math.floor(car:GetAttribute(Names.Attr.VehicleMaxHealth) / base * 100 + 0.5)
			end,
			math.floor(ModCfg.Effects.HealthScale * 100 + 0.5),
		},
		{
			"속도 배율 변경 → 속도가 늘지 않는다",
			"ModService",
			{
				{
					"vehicleService.setSpeedScale(vehicle, effects.SpeedScale) == true",
					"vehicleService.setSpeedScale(vehicle, 1) == true",
				},
			},
			function(world)
				local player, car = setup(world, { "Mod_Speed" })
				install(world, player, car, "Mod_Speed")
				return car:GetAttribute(Names.Attr.VehicleSpeedScale)
			end,
			ModCfg.Effects.SpeedScale,
		},
		{
			"반사판 배율 변경 → 감지 배율이 1 이다",
			"ModService",
			{
				{
					"vehicle:SetAttribute(Names.Attr.DetectionScale, effects.DetectionScale)",
					"vehicle:SetAttribute(Names.Attr.DetectionScale, 1)",
				},
			},
			function(world)
				local player, car = setup(world, { "Mod_Reflector" })
				install(world, player, car, "Mod_Reflector")
				return car:GetAttribute(Names.Attr.DetectionScale)
			end,
			ModCfg.Effects.DetectionScale,
		},
		{
			"Despawned 정리 삭제 → 차량이 사라져도 개조가 남는다",
			"ModService",
			{ { "janitor:Add(vehicleService.Despawned:Connect(onDespawned))", "" } },
			function(world)
				local player, car = setup(world, { "Mod_Reflector" })
				install(world, player, car, "Mod_Reflector")
				world.despawnModVehicle(car)
				return #world.Mod.getMods(car) .. tostring(car:GetAttribute(Names.Attr.DetectionScale))
			end,
			"0nil",
		},
		{
			"Destroyed 정리 삭제 → 차량이 파괴돼도 개조가 남는다",
			"ModService",
			{ { "janitor:Add(vehicleService.Destroyed:Connect(onDestroyed))", "" } },
			function(world)
				local player, car = setup(world, { "Mod_Reflector" })
				install(world, player, car, "Mod_Reflector")
				world.wreckVehicle(car)
				return #world.Mod.getMods(car) .. tostring(car:GetAttribute(Names.Attr.DetectionScale))
			end,
			"0nil",
		},
		{
			"거치대 제거 삭제 → 차량이 파괴돼도 거치대가 남는다",
			"ModService",
			{
				{
					"unregisterCamo(vehicle)\n\tremoveMount(vehicle)\n\tvehicle:SetAttribute(Names.Attr.VehicleMods, nil)",
					"unregisterCamo(vehicle)\n\tvehicle:SetAttribute(Names.Attr.VehicleMods, nil)",
				},
			},
			function(world)
				local player, car = setup(world, { "Mod_WeaponMount", "Wpn_Pistol_T1" })
				install(world, player, car, "Mod_WeaponMount", "Wpn_Pistol_T1")
				local mount = world.mountVisuals(car)[1]
				world.wreckVehicle(car) -- 잔해 Model 은 남으므로 거치대를 지웠는지 보인다
				return mount.Parent == nil
			end,
			true,
		},
		{
			"위장막 항목 삭제 삭제 → 파괴된 차량을 계속 샘플링한다",
			"ModService",
			{
				{
					"unregisterCamo(vehicle)\n\tremoveMount(vehicle)\n\tvehicle:SetAttribute(Names.Attr.VehicleMods, nil)",
					"removeMount(vehicle)\n\tvehicle:SetAttribute(Names.Attr.VehicleMods, nil)",
				},
			},
			function(world)
				local player, car = setup(world, { "Mod_Camo" })
				install(world, player, car, "Mod_Camo")
				world.wreckVehicle(car) -- 잔해 Model 은 남으므로 항목을 안 지우면 계속 샘플링한다
				world.stepModTime(Camo.ForceInterval * 3)
				return world.modCounters().CamoSamples .. "," .. world.modCounters().CamoVehicles
			end,
			"1,0",
		},
		{
			"거치대 용접 대상 변경 → 거치대가 차체에 붙지 않는다",
			"ModService",
			{ { "weld.Part0 = primary", "weld.Part0 = body" } },
			function(world)
				local player, car = setup(world, { "Mod_WeaponMount" })
				world.unlockWeapon(player, "Wpn_Pistol_T1")
				install(world, player, car, "Mod_WeaponMount", "Wpn_Pistol_T1")
				for _, descendant in world.mountVisuals(car)[1]:GetDescendants() do
					if descendant.ClassName == "WeldConstraint" then
						return descendant.Part0 == car.PrimaryPart
					end
				end
				return "no weld"
			end,
			true,
		},
		{
			"거치대 충돌 허용 → 거치대가 충돌한다",
			"ModService",
			{ { "part.CanCollide = false", "part.CanCollide = true" } },
			function(world)
				local player, car = setup(world, { "Mod_WeaponMount" })
				world.unlockWeapon(player, "Wpn_Pistol_T1")
				install(world, player, car, "Mod_WeaponMount", "Wpn_Pistol_T1")
				local collides = false
				for _, descendant in world.mountVisuals(car)[1]:GetDescendants() do
					if descendant:IsA("BasePart") and descendant.CanCollide then
						collides = true
					end
				end
				return collides
			end,
			false,
		},
		{
			"거치대 질량 허용 → 거치대가 차량 질량을 더한다",
			"ModService",
			{ { "part.Massless = true", "part.Massless = false" } },
			function(world)
				local player, car = setup(world, { "Mod_WeaponMount" })
				world.unlockWeapon(player, "Wpn_Pistol_T1")
				install(world, player, car, "Mod_WeaponMount", "Wpn_Pistol_T1")
				local heavy = false
				for _, descendant in world.mountVisuals(car)[1]:GetDescendants() do
					if descendant:IsA("BasePart") and not descendant.Massless then
						heavy = true
					end
				end
				return heavy
			end,
			false,
		},
		{
			"위장막 재질 쓰기 삭제 → 재질이 안 나간다",
			"ModService",
			{ { "vehicle:SetAttribute(Names.Attr.CamoMaterial, nextSample.Material)", "" } },
			function(world)
				world.setCamoSurface({ Material = "Sand" })
				local player, car = setup(world, { "Mod_Camo" })
				install(world, player, car, "Mod_Camo")
				local _, material = world.camoOf(car)
				return material
			end,
			"Sand",
		},
		{
			"위장막 다시 쓰기 억제 삭제 → 같은 색을 계속 다시 쓴다",
			"ModService",
			{ { "if not write then\n\t\treturn\n\tend", "" } },
			function(world)
				world.setCamoSurface({ Material = "Sand", Color = Color3.fromRGB(190, 170, 120) })
				local player, car = setup(world, { "Mod_Camo" })
				install(world, player, car, "Mod_Camo")
				world.stepModTime(Camo.ForceInterval * 3)
				return world.modCounters().CamoWrites
			end,
			1,
		},
		{
			"위장막 이동 위치 기록 삭제 → 정지한 차량도 간격마다 샘플링한다",
			"ModService",
			{ { "entry.LastPos = { x = position.X, y = position.Y, z = position.Z }", "" } },
			function(world)
				world.setCamoSurface({ Material = "Sand" })
				local player, car = setup(world, { "Mod_Camo" })
				install(world, player, car, "Mod_Camo")
				world.stepModTime(Camo.ForceInterval - 1)
				return world.modCounters().CamoSamples
			end,
			1,
		},
		{
			"틱당 상한 삭제 → 한 틱에 모든 차량을 샘플링한다",
			"ModService",
			{
				{
					"local picked = CamoSample.pickDue(Config.Mod.Camo, dueEntries, now)",
					"local picked = {}\n\tfor _, due in dueEntries do\n\t\ttable.insert(picked, due.Key)\n\tend",
				},
			},
			function(world)
				world.setCamoSurface({ Material = "Sand" })
				local player = world.addModder("A")
				world.unlockMod(player, "Mod_Camo")
				local cars = {}
				for _ = 1, 4 do
					local car = world.addModVehicle(nil, { owner = player, near = player })
					install(world, player, car, "Mod_Camo")
					table.insert(cars, car)
					world.step(COOLDOWN)
				end
				world.stepModTime(Camo.ForceInterval * 3)
				for _, car in cars do
					world.moveVehicleTo(car, car.PrimaryPart.Position + Vector3.new(0, 0, 1000))
				end
				local before = world.modCounters().CamoSamples
				world.step(Camo.SampleInterval * 2, Camo.SampleInterval * 2)
				return world.modCounters().CamoSamples - before
			end,
			2,
			function(config)
				config.Mod = function(section)
					section.Camo.MaxPerTick = 2
				end
			end,
		},
		{
			"물 위 무시 삭제 → 물 위에서도 재질을 쓴다",
			"ModService",
			{ { "if result == nil or result.Material == Enum.Material.Water then", "if result == nil then" } },
			function(world)
				world.setCamoSurface({ Material = "Water" })
				local player, car = setup(world, { "Mod_Camo" })
				install(world, player, car, "Mod_Camo")
				return world.modCounters().CamoWrites
			end,
			0,
		},
		{
			"조회 진영 판정 삭제 → 군인에게도 스냅샷을 준다",
			"ModService",
			{
				{
					"if factionService == nil or factionService.getFaction(player) ~= FACTION_CIVILIAN then",
					"if false then",
				},
			},
			function(world)
				local soldier = world.addModSoldier("S")
				return world.modGetState(soldier) == nil
			end,
			true,
		},
		{
			"조회 생존 판정 삭제 → 죽은 사람에게도 스냅샷을 준다",
			"ModService",
			{ { "if not isAlive(player, humanoidOf(player.Character)) then", "if false then" } },
			function(world)
				local player = world.addModder("A")
				world.Services.SpawnService.setPhase(player, "Dead")
				return world.modGetState(player) == nil
			end,
			true,
		},
		{
			"조회 대상 자격 삭제 → 군 차량이 대상으로 뽑힌다",
			"ModService",
			{
				{
					"Eligible = ModRules.vehicleCheck(Config.Mod, target, player.UserId) == CODE.Ok,",
					"Eligible = true,",
				},
			},
			function(world)
				local player = world.addModder("A")
				world.addModVehicle("Mil_Tank_T1", { default = true, near = player, offset = { 2, 0 } })
				world.addModVehicle(nil, { owner = player, near = player, offset = { 8, 0 } })
				return world.modGetState(player).TargetVehicleId
			end,
			"Civ_Vehicle_1",
		},
		{
			"조회 번호 증가 삭제 → 스냅샷 번호가 늘지 않는다",
			"ModService",
			{ { "snapshotSeq += 1", "" } },
			function(world)
				local player = world.addModder("A")
				local first = world.modGetState(player).Seq
				world.step(1)
				return world.modGetState(player).Seq > first
			end,
			true,
		},
		{
			"차량 기록의 거치 무기 인식 삭제 → 거치 차량에 무기 상태가 없다",
			"VehicleWeaponService",
			{ { "(vehicle :: Model):GetAttribute(Names.Attr.MountedWeapon))", "nil)" } },
			function(world)
				local player, car = setup(world, { "Mod_WeaponMount", "Wpn_Pistol_T1" })
				install(world, player, car, "Mod_WeaponMount", "Wpn_Pistol_T1")
				world.boardDriver(player, car)
				world.step(1)
				local state = world.Weapon.getWeaponState(car)
				return if state == nil then "nil" else state[1].WeaponId
			end,
			"VWpn_MountPistol_T1",
		},
		{
			"운전자 검사의 거치 무기 인식 삭제 → 거치 무기를 쏠 수 없다",
			"VehicleWeaponService",
			{
				{
					"\t\t\t\tvehicle:GetAttribute(Names.Attr.MountedWeapon),\n\t\t\t\tslot",
					"\t\t\t\tnil,\n\t\t\t\tslot",
				},
			},
			function(world)
				local player, car = setup(world, { "Mod_WeaponMount", "Wpn_Pistol_T1" })
				install(world, player, car, "Mod_WeaponMount", "Wpn_Pistol_T1")
				world.boardDriver(player, car)
				world.step(1)
				world.fireMounted(player)
				return #world.mountedShots()
			end,
			1,
		},
	}

	-- 한 세계에서 시나리오를 돌려 값 하나를 얻는다(오류는 "ERROR")
	local function runScenario(mutation, scenario, configure)
		local config = {}
		if configure ~= nil then
			configure(config)
		end
		local world = newWorld(mutation, config)
		local ok, value = pcall(scenario, world)
		if not ok then
			return "ERROR"
		end
		return value
	end

	for index, mutant in MUTANTS do
		local name, target, edits, scenario, expected, configure = table.unpack(mutant)
		t.test(string.format("변이 %d: %s", index, name), function()
			expect(runScenario(nil, scenario, configure)).toBe(expected) -- 원본은 기대값
			local mutated = runScenario({ Target = target, Edits = edits }, scenario, configure)
			expect(mutated).never.toBe(expected) -- 변이체는 잡힌다
		end)
	end
end
