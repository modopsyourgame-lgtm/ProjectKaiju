--!nonstrict
-- 시험 지원 ModWorld 스펙(10b단계). 순수 도우미: 리모트 이름 일치·개조 시험 자리·기본 차량/오프셋이 서버 규칙 안인지·스냅샷·개조 목록 문자열 직렬화·가짜 Terrain 색 기본값.
-- 서버 세계에 설치되는 부분(opts.mod): 개조 자리·소환/기본 차량·탑승·파괴·부품/해금/소지품·리모트 도우미(호출 기록·호출 제한)·개조 읽기·거치 무기 발사·위장막 지면 주입·샘플링 시계.
-- 개조 서버 시뮬레이션 스펙(modservice_*·mod_flow_sim)과 클라이언트 스펙(client_mod_tab_sim·client_camo_sim)이 이 도우미를 믿고 쓰므로 도우미가 약속대로 도는지 확인한다.
-- (계약: docs/stages/stage-10b.md §3.8·§6·§9. opts 처리·10a 파밍 부품 자동 켜기는 serviceworld_build.spec, 클라이언트는 clientworld_build.spec.)
-- 이 스펙은 ModService 같은 구현에 기대지 않는다.
return function(t)
	local ServiceWorld = require("../../support/ServiceWorld")
	local ModWorld = require("../../support/ModWorld")
	local MapWorld = require("../../support/MapWorld")
	local Vector3, Color3 = MapWorld.Vector3, MapWorld.Color3
	local BuildWorld = require("../../support/BuildWorld")
	local BaseWorld = require("../../support/BaseWorld")
	local CombatWorld = require("../../support/CombatWorld")
	local MonsterWorld = require("../../support/MonsterWorld")
	local VehicleWorld = require("../../support/VehicleWorld")
	local FarmWorld = require("../../support/FarmWorld")
	local expect = t.expect

	local Names = t.load("shared/Names")
	local ModCfg = t.load("shared/Config/Mod")
	local MapCfg = t.load("shared/Config/Map")
	local ModsData = t.load("shared/Data/Mods")
	local VehiclesData = t.load("shared/Data/Vehicles")

	local SITE_X, SITE_Z = ModWorld.SITE[1], ModWorld.SITE[2]

	local function distance(x, z)
		return math.sqrt((x - SITE_X) ^ 2 + (z - SITE_Z) ^ 2)
	end

	t.describe("리모트 이름", function()
		t.test("도우미가 쓰는 이름이 Names.Remote 와 같다", function()
			expect(ModWorld.REMOTE_GET_STATE).toBe(Names.Remote.ModGetState)
			expect(ModWorld.REMOTE_INSTALL).toBe(Names.Remote.ModInstall)
		end)
	end)

	t.describe("개조 시험 자리(ModWorld.SITE)", function()
		t.test(
			"스폰 점·기본 기지·기본 건물·건설 시험 자리에서 모두 멀다(100 studs 이상)",
			function()
				local points = {}
				for _, faction in CombatWorld.defaultMapPlan().Spawn do
					for _, point in faction do
						table.insert(points, { point.x, point.z })
					end
				end
				for _, point in MonsterWorld.defaultSpawnPoints() do
					table.insert(points, { point.x, point.z })
				end
				for _, point in VehicleWorld.defaultVehiclePoints() do
					table.insert(points, { point.x, point.z })
				end
				for _, base in BaseWorld.defaultBases() do
					table.insert(points, { base.Center.x, base.Center.z })
				end
				for _, building in FarmWorld.defaultBuildings({ Map = MapCfg }) do
					table.insert(points, { building.Center.x, building.Center.z })
				end
				table.insert(points, { BuildWorld.SITE[1], BuildWorld.SITE[2] })
				for _, point in points do
					expect(distance(point[1], point[2])).toBeGreaterThan(100)
				end
			end
		)
	end)

	t.describe("기본값이 서버 규칙 안이다", function()
		t.test(
			"NEAR_OFFSET 은 Install.Range 안이고(차량이 사정거리 밖이면 모든 시험이 TooFar 가 된다) 0 이 아니다(캐릭터와 겹치지 않는다)",
			function()
				local offset = ModWorld.NEAR_OFFSET
				local horizontal = math.sqrt(offset[1] ^ 2 + offset[2] ^ 2)
				expect(horizontal).toBeGreaterThan(0)
				expect(horizontal).toBeLessThan(ModCfg.Install.Range)
			end
		)

		t.test("DEFAULT_VEHICLE 은 Data/Vehicles 에 있는 TargetFaction(민간) 차량이다", function()
			local info = VehiclesData.Info[ModWorld.DEFAULT_VEHICLE]
			expect(info).never.toBeNil()
			expect(info.Faction).toBe(ModCfg.Install.TargetFaction)
		end)

		t.test(
			"가짜 Terrain 기본 색은 위장막 허용 재질 표의 키만 쓴다(없는 재질은 회색 대체색)",
			function()
				for name, rgb in ModWorld.TERRAIN_COLORS do
					expect(ModCfg.Camo.Materials[name]).never.toBeNil()
					expect(#rgb).toBe(3)
				end
				expect(#ModWorld.FALLBACK_TERRAIN_COLOR).toBe(3)
			end
		)
	end)

	t.describe("Mod.GetState 스냅샷 표", function()
		t.test("기본값: Seq 1·대상 없음·빈 Installed·CooldownEndsAt 0·빈 OwnedWeapons", function()
			expect(ModWorld.snapshot()).toEqual({
				Seq = 1,
				Installed = {},
				CooldownEndsAt = 0,
				OwnedWeapons = {},
			})
		end)

		t.test(
			"주어진 값을 담고 Installed·OwnedWeapons 는 복사한다(Target 은 같은 인스턴스)",
			function()
				local target = { Name = "차량 Model 자리" }
				local installed = { Mod_Health = true }
				local owned = { Wpn_Pistol_T1 = true }
				local snapshot = ModWorld.snapshot({
					Seq = 4,
					Target = target,
					TargetVehicleId = "Civ_Vehicle_1",
					Installed = installed,
					CooldownEndsAt = 9,
					OwnedWeapons = owned,
				})
				installed.Mod_Speed = true
				owned.Wpn_Rifle_T1 = true
				expect(snapshot.Seq).toBe(4)
				expect(snapshot.Target).toBe(target)
				expect(snapshot.TargetVehicleId).toBe("Civ_Vehicle_1")
				expect(snapshot.Installed).toEqual({ Mod_Health = true })
				expect(snapshot.CooldownEndsAt).toBe(9)
				expect(snapshot.OwnedWeapons).toEqual({ Wpn_Pistol_T1 = true })
			end
		)
	end)

	t.describe("modsString: 개조 목록 → Attr.VehicleMods 쉼표 문자열", function()
		local order = ModsData.List

		t.test("Data/Mods.List 순서로 잇는다(입력 순서와 무관)", function()
			expect(ModWorld.modsString(order, { "Mod_Camo", "Mod_Health" })).toBe("Mod_Health,Mod_Camo")
			expect(ModWorld.modsString(order, order)).toBe(table.concat(order, ","))
		end)

		t.test("모르는 ID 는 버리고 중복은 한 번만", function()
			expect(ModWorld.modsString(order, { "Mod_Speed", "Mod_Nope", "Mod_Speed" })).toBe("Mod_Speed")
		end)

		t.test("하나도 없으면 nil(Attribute 를 지운다)", function()
			expect(ModWorld.modsString(order, {})).toBeNil()
			expect(ModWorld.modsString(order, nil)).toBeNil()
			expect(ModWorld.modsString(order, { "Mod_Nope" })).toBeNil()
		end)
	end)

	t.describe("splitMods: Attr.VehicleMods → 목록", function()
		t.test("쉼표로 나눈다", function()
			expect(ModWorld.splitMods("Mod_Health,Mod_Camo")).toEqual({ "Mod_Health", "Mod_Camo" })
			expect(ModWorld.splitMods("Mod_Speed")).toEqual({ "Mod_Speed" })
		end)

		t.test("없음·빈 문자열·문자열이 아닌 값은 빈 목록, 빈 칸은 버린다", function()
			expect(ModWorld.splitMods(nil)).toEqual({})
			expect(ModWorld.splitMods("")).toEqual({})
			expect(ModWorld.splitMods(5)).toEqual({})
			expect(ModWorld.splitMods("Mod_Health,,Mod_Camo,")).toEqual({ "Mod_Health", "Mod_Camo" })
		end)

		t.test("modsString 의 결과를 되돌린다(왕복)", function()
			local text = ModWorld.modsString(ModsData.List, { "Mod_Reflector", "Mod_WeaponMount" })
			expect(ModWorld.splitMods(text)).toEqual({ "Mod_WeaponMount", "Mod_Reflector" })
		end)
	end)

	----------------------------------------------------------------------
	-- ModWorld 가 서버 세계(ServiceWorld opts.mod)에 설치하는 도우미
	----------------------------------------------------------------------
	local MOD_SERVICES =
		{ "FactionService", "RelationService", "CombatService", "WeaponService", "VehicleService", "FarmService" }
	local TICK = ModCfg.Camo.TickInterval

	local function newModWorld(extra)
		local opts = { services = MOD_SERVICES, mod = true }
		for key, value in extra or {} do
			opts[key] = value
		end
		local world = ServiceWorld.new(opts)
		expect(world.init()).toBeNil()
		world.start()
		return world
	end

	local function near(vector, x, y, z)
		expect(vector.X).toBeNear(x, 1e-6)
		expect(vector.Y).toBeNear(y, 1e-6)
		expect(vector.Z).toBeNear(z, 1e-6)
	end

	local function ray(world, origin, direction)
		return world.workspace:Raycast(origin, direction, world.newRaycastParams())
	end

	local function countHeartbeats(world)
		local counter = { count = 0, total = 0 }
		world.RunService.Heartbeat:Connect(function(dt)
			counter.count += 1
			counter.total += dt
		end)
		return counter
	end

	-- 리모트 핸들러를 Net 으로 손으로 단다(서비스 Init 이 하는 일). 받은 호출을 모아 돌려준다.
	local function handle(world, remote, ...)
		local Net = world.load("Shared/Net")
		local results = table.pack(...)
		local received = {}
		Net.onServerInvoke(remote, function(player, ...)
			table.insert(received, table.pack(player, ...))
			return table.unpack(results, 1, results.n)
		end)
		return received
	end

	t.describe("개조 자리·캐릭터", function()
		t.test(
			"addModder: 민간인이 개조 시험 자리(ModWorld.SITE) 지면 위에 선다 / addModSoldier 는 Military",
			function()
				local world = newModWorld()
				local player, model = world.addModder("A", 4, 5)
				expect(world.Faction.getFaction(player)).toBe(Names.Faction.Civilian)
				near(
					model.PrimaryPart.Position,
					ModWorld.SITE[1] + 4,
					world.farmGroundY() + world.Config.Farm.Summon.RootToFoot,
					ModWorld.SITE[2] + 5
				)
				local soldier = world.addModSoldier("S")
				expect(world.Faction.getFaction(soldier)).toBe(Names.Faction.Military)
				near(world.modSite(1, 2), ModWorld.SITE[1] + 1, world.farmGroundY(), ModWorld.SITE[2] + 2)
			end
		)
	end)

	t.describe("차량 도우미(addModVehicle·addDefaultVehicle·moveVehicleTo·탑승·파괴)", function()
		t.test(
			"addModVehicle: 기본 Civ_Vehicle_1, owner 를 주면 그 플레이어가 소환한 차량(소유자 UserId)",
			function()
				local world = newModWorld()
				local player = world.addModder("A")
				local car = world.addModVehicle(nil, { owner = player })
				local info = world.Services.VehicleService.getVehicleInfo(car)
				expect(info.Id).toBe(ModWorld.DEFAULT_VEHICLE)
				expect(info.OwnerUserId).toBe(player.UserId)
				expect(info.Default).toBe(false)
				expect(car:GetAttribute(Names.Attr.OwnerUserId)).toBe(player.UserId)
			end
		)

		t.test("addDefaultVehicle: 맵 기본 차량(Default = true, 소유자 없음)", function()
			local world = newModWorld()
			local car = world.addDefaultVehicle("Civ_Vehicle_2")
			local info = world.Services.VehicleService.getVehicleInfo(car)
			expect(info.Id).toBe("Civ_Vehicle_2")
			expect(info.Default).toBe(true)
			expect(info.OwnerUserId).toBeNil()
		end)

		t.test(
			"near: 그 플레이어 루트 곁 NEAR_OFFSET(또는 offset)·지면 위 VEHICLE_RISE 에 선다",
			function()
				local world = newModWorld()
				local player, model = world.addModder("A")
				local root = model.PrimaryPart.Position
				local car = world.addModVehicle(nil, { near = player })
				near(
					car:GetPivot().Position,
					root.X + ModWorld.NEAR_OFFSET[1],
					world.farmGroundY() + ModWorld.VEHICLE_RISE,
					root.Z + ModWorld.NEAR_OFFSET[2]
				)
				local other = world.addModVehicle(nil, { near = player, offset = { -3, 4 } })
				near(other:GetPivot().Position, root.X - 3, world.farmGroundY() + ModWorld.VEHICLE_RISE, root.Z + 4)
			end
		)

		t.test(
			"near 를 안 주면 개조 시험 자리, position 을 주면 그 위치, yaw 는 차체 방향",
			function()
				local world = newModWorld()
				local car = world.addModVehicle()
				near(
					car:GetPivot().Position,
					ModWorld.SITE[1] + ModWorld.NEAR_OFFSET[1],
					world.farmGroundY() + ModWorld.VEHICLE_RISE,
					ModWorld.SITE[2] + ModWorld.NEAR_OFFSET[2]
				)
				local placed = world.addModVehicle(nil, { position = Vector3.new(1, 50, 2), yaw = 90 })
				near(placed:GetPivot().Position, 1, 50, 2)
				near(placed.PrimaryPart.CFrame.LookVector, -1, 0, 0) -- Yaw 90: 앞(-Z)이 -X 로 돈다
			end
		)

		t.test(
			"오류: 진짜 VehicleService 가 없음·모르는 차량 ID·near 플레이어에게 캐릭터가 없음",
			function()
				local bare = ServiceWorld.new({ services = { "FactionService", "RelationService" }, mod = true })
				expect(function()
					bare.addModVehicle()
				end).toThrow("VehicleService")
				local world = newModWorld()
				expect(function()
					world.addModVehicle("No_Such_Vehicle")
				end).toThrow("차량을 만들지 못했다")
				local nobody = world.addPlayer("NoBody")
				expect(function()
					world.addModVehicle(nil, { near = nobody })
				end).toThrow("캐릭터가 없다")
			end
		)

		t.test("moveVehicleTo: 위치만 옮기고 방향은 그대로(파트 전체가 함께)", function()
			local world = newModWorld()
			local car = world.addModVehicle(nil, { yaw = 90 })
			local look = car.PrimaryPart.CFrame.LookVector
			world.moveVehicleTo(car, Vector3.new(500, 60, -500))
			near(car.PrimaryPart.Position, 500, 60, -500)
			near(car.PrimaryPart.CFrame.LookVector, look.X, look.Y, look.Z)
			local seat = car:FindFirstChild("SeatDriver")
			expect((seat.Position - car.PrimaryPart.Position).Magnitude).toBeLessThan(20) -- 좌석이 같이 따라왔다
		end)

		t.test(
			"boardDriver·boardPassenger: 진짜 VehicleService 탑승 경로로 앉는다(승객석 번호가 없으면 오류)",
			function()
				local world = newModWorld()
				local driver = world.addModder("D")
				local rider = world.addModder("R", 2, 2)
				local car = world.addModVehicle(nil, { owner = driver, near = driver })
				expect(world.boardDriver(driver, car)).toBe(true)
				expect(world.boardPassenger(rider, car, 1)).toBe(true)
				local roles = {}
				for _, occupant in world.Services.VehicleService.getOccupants(car) do
					roles[occupant.Player] = occupant.Role
				end
				expect(roles[driver]).toBe("Driver")
				expect(roles[rider]).toBe("Passenger")
				expect(function()
					world.boardPassenger(rider, car, 99)
				end).toThrow("승객석")
			end
		)

		t.test("despawnModVehicle 은 Despawned(사유 Server), wreckVehicle 은 Destroyed 신호를 낸다", function()
			local world = newModWorld()
			local vehicleService = world.Services.VehicleService
			local despawned, destroyed = {}, {}
			vehicleService.Despawned:Connect(function(vehicle, _owner, reason)
				table.insert(despawned, { vehicle, reason })
			end)
			vehicleService.Destroyed:Connect(function(vehicle)
				table.insert(destroyed, vehicle)
			end)
			local first = world.addModVehicle()
			expect(world.despawnModVehicle(first)).toBe(true)
			expect(#despawned).toBe(1)
			expect(despawned[1][1]).toBe(first)
			expect(despawned[1][2]).toBe("Server")
			local second = world.addModVehicle(nil, { position = Vector3.new(0, 30, 0) })
			expect(world.wreckVehicle(second).Destroyed).toBe(true)
			expect(destroyed[1]).toBe(second)
		end)
	end)

	t.describe("부품·해금·소지품 도우미", function()
		t.test(
			"grantMod·modParts: 파밍 부품을 개수만큼 주고(기본 1) 개수를 읽는다(modId 를 빼면 표)",
			function()
				local world = newModWorld()
				local player = world.addModder("A")
				expect(world.modParts(player, "Mod_Health")).toBe(0)
				expect(world.grantMod(player, "Mod_Health")).toBe(1)
				expect(world.grantMod(player, "Mod_Health", 2)).toBe(2)
				expect(world.grantMod(player, "Mod_Camo")).toBe(1)
				expect(world.modParts(player, "Mod_Health")).toBe(3)
				expect(world.modParts(player)).toEqual({ Mod_Health = 3, Mod_Camo = 1 })
			end
		)

		t.test(
			"grantMod: 장부가 가득 차면(같은 부품 MaxPerItem 개) 거기서 멈추고 준 개수만 돌려준다(오류가 아니다)",
			function()
				local world = newModWorld()
				local player = world.addModder("A")
				local cap = world.Config.Farm.Loot.MaxPerItem
				expect(world.grantMod(player, "Mod_Health", cap + 2)).toBe(cap)
				expect(world.grantMod(player, "Mod_Health")).toBe(0)
			end
		)

		t.test("unlockMod·unlockWeapon: 가짜 ShopService 해금(ShopService.isUnlocked)", function()
			local world = newModWorld()
			local player = world.addModder("A")
			local shop = world.Services.ShopService
			expect(shop.isUnlocked(player, "Mod_Speed")).toBe(false)
			world.unlockMod(player, "Mod_Speed")
			world.unlockWeapon(player, "Wpn_Rifle_T1")
			expect(shop.isUnlocked(player, "Mod_Speed")).toBe(true)
			expect(shop.isUnlocked(player, "Wpn_Rifle_T1")).toBe(true)
		end)

		t.test(
			"giveLoadoutWeapon: 소지품(로드아웃)에 무기가 생기고, 못 주면 이유를 말하며 오류",
			function()
				local world = newModWorld()
				local player = world.addModder("A")
				world.giveLoadoutWeapon(player, "Wpn_Pistol_T1")
				local owned = {}
				for _, slot in world.Services.WeaponService.getLoadout(player).Slots do
					owned[slot.WeaponId] = true
				end
				expect(owned.Wpn_Pistol_T1).toBe(true)
				expect(function()
					world.giveLoadoutWeapon(player, "Wpn_Nope")
				end).toThrow("무기를 못 줬다")
			end
		)
	end)

	t.describe("개조 리모트 도우미(modInstall·modGetState)", function()
		t.test(
			"modInstall: Mod.Install 서버 콜백을 부르고 인자(차량 Model·개조 ID·무기)·반환값을 그대로 전한다",
			function()
				local world = newModWorld()
				local received = handle(world, Names.Remote.ModInstall, true, "Ok")
				local player = world.addModder("A")
				local car = world.addModVehicle(nil, { near = player })
				expect({ world.modInstall(player, car, "Mod_WeaponMount", "Wpn_Pistol_T1") }).toEqual({ true, "Ok" })
				expect(received[1][1]).toBe(player)
				expect(received[1][2]).toBe(car)
				expect(received[1][3]).toBe("Mod_WeaponMount")
				expect(received[1][4]).toBe("Wpn_Pistol_T1")
			end
		)

		t.test(
			"modGetState·호출 기록(Index·Remote·Args·Results·Time)·remote 로 거르기·clearModCalls",
			function()
				local world = newModWorld()
				handle(world, Names.Remote.ModInstall, false, "Seated")
				handle(world, Names.Remote.ModGetState, { Seq = 4 })
				local player = world.addModder("A")
				local car = world.addModVehicle(nil, { near = player })
				world.modInstall(player, car, "Mod_Health")
				expect(world.modGetState(player).Seq).toBe(4)
				local calls = world.modCalls()
				expect(#calls).toBe(2)
				expect(calls[1].Remote).toBe("Mod.Install")
				expect(calls[1].Args[2]).toBe("Mod_Health")
				expect(calls[1].Results[2]).toBe("Seated")
				expect(calls[1].Time).toBe(world.serverTime)
				expect(calls[2].Remote).toBe("Mod.GetState")
				expect(#world.modCalls("ModInstall")).toBe(1)
				world.clearModCalls()
				expect(#world.modCalls()).toBe(0)
			end
		)

		t.test(
			"진짜 Net 의 호출 제한이 적용된다: 같은 시각 Mod.Install 4번째는 nil, 시간이 흐르면 다시 된다",
			function()
				local world = newModWorld()
				handle(world, Names.Remote.ModInstall, true, "Ok")
				local player = world.addModder("A")
				local car = world.addModVehicle(nil, { near = player })
				for _ = 1, 3 do
					expect(world.modInstall(player, car, "Mod_Health")).toBe(true)
				end
				expect(world.modInstall(player, car, "Mod_Health")).toBeNil()
				world.step(1)
				expect(world.modInstall(player, car, "Mod_Health")).toBe(true)
			end
		)

		t.test(
			"서비스가 없으면 modService·modCounters 는 ModService 가 없다고 말하며 오류",
			function()
				local world = newModWorld()
				expect(function()
					world.modService()
				end).toThrow("ModService")
				expect(function()
					world.modCounters()
				end).toThrow("ModService")
			end
		)
	end)

	t.describe("개조 읽기(modsOf·mountedWeapon·camoOf·mountVisuals)", function()
		t.test("modsOf: Attr VehicleMods 쉼표 문자열을 목록으로(없으면 빈 목록)", function()
			local world = newModWorld()
			local car = world.addModVehicle()
			expect(world.modsOf(car)).toEqual({})
			car:SetAttribute(Names.Attr.VehicleMods, "Mod_Health,Mod_Camo")
			expect(world.modsOf(car)).toEqual({ "Mod_Health", "Mod_Camo" })
			expect(world.modList).toEqual({ "Mod_Health", "Mod_Speed", "Mod_WeaponMount", "Mod_Reflector", "Mod_Camo" })
		end)

		t.test("mountedWeapon·camoOf 는 Attribute 를 그대로 읽는다", function()
			local world = newModWorld()
			local car = world.addModVehicle()
			expect(world.mountedWeapon(car)).toBeNil()
			local color, material = world.camoOf(car)
			expect(color).toBeNil()
			expect(material).toBeNil()
			car:SetAttribute(Names.Attr.MountedWeapon, "VWpn_MountSmg_T1")
			car:SetAttribute(Names.Attr.CamoColor, Color3.fromRGB(1, 2, 3))
			car:SetAttribute(Names.Attr.CamoMaterial, "Grass")
			expect(world.mountedWeapon(car)).toBe("VWpn_MountSmg_T1")
			color, material = world.camoOf(car)
			expect(color.R).toBeNear(1 / 255, 1e-9)
			expect(material).toBe("Grass")
		end)

		t.test(
			"mountVisuals: 차량 안의 거치대 Model(Attr AssetId = Mod.WeaponMount.VisualAsset)만 찾는다",
			function()
				local world = newModWorld()
				local car = world.addModVehicle()
				expect(world.mountVisuals(car)).toEqual({})
				local mount = world.newInstance("Model", "Mount")
				mount:SetAttribute("AssetId", ModCfg.WeaponMount.VisualAsset)
				mount.Parent = car
				local other = world.newInstance("Model", "Other")
				other:SetAttribute("AssetId", "Something_Else")
				other.Parent = car
				local found = world.mountVisuals(car)
				expect(#found).toBe(1)
				expect(found[1]).toBe(mount)
			end
		)
	end)

	t.describe("거치 무기 발사 도우미(fireMounted·mountedShots)", function()
		t.test(
			"fireMounted: Vehicle.Fire 를 슬롯 1·앞(-Z) 방향이 기본값으로 보낸다(seq 는 자동 증가)",
			function()
				local world = newModWorld()
				local Net = world.load("Shared/Net")
				local received = {}
				Net.onServerEvent(Names.Remote.VehicleFire, function(player, slot, direction, time, seq)
					table.insert(received, { player, slot, direction, time, seq })
				end)
				local player = world.addModder("A")
				expect(world.fireMounted(player)).toBe(1)
				expect(world.fireMounted(player, Vector3.new(1, 0, 0), 2)).toBe(2)
				expect(#received).toBe(2)
				expect(received[1][1]).toBe(player)
				expect(received[1][2]).toBe(1)
				near(received[1][3], 0, 0, -1)
				expect(received[2][2]).toBe(2)
				near(received[2][3], 1, 0, 0)
				expect(received[2][5]).toBe(2)
			end
		)

		t.test("mountedShots 는 world.shots()(ProjectileService.spawn 호출 기록)와 같다", function()
			local world = newModWorld()
			expect(world.mountedShots()).toEqual(world.shots())
		end)
	end)

	t.describe("위장막 지면 주입(setCamoSurface·setTerrainColor)", function()
		local function camoRay(world, x, z)
			local ground = world.farmGroundY()
			return ray(world, Vector3.new(x or 0, ground + 2, z or 0), Vector3.new(0, -ModCfg.Camo.RayLength, 0))
		end

		t.test("기본(주입 없음): 10a 기본 평면(Plastic)에 맞는다", function()
			local world = newModWorld()
			local hit = camoRay(world)
			expect(hit.Material).toBe(world.Enum.Material.Plastic)
			near(hit.Position, 0, world.farmGroundY(), 0)
		end)

		t.test(
			"Part 면: Instance 는 Part CamoGround, Color·Material 이 주어진 값이고 질의에 안 잡힌다",
			function()
				local world = newModWorld()
				local color = Color3.fromRGB(12, 34, 56)
				world.setCamoSurface({ Color = color, Material = "Slate" })
				local hit = camoRay(world)
				expect(hit.Instance.Name).toBe("CamoGround")
				expect(hit.Instance.Color).toBe(color)
				expect(hit.Material).toBe(world.Enum.Material.Slate)
				expect(hit.Instance.CanQuery).toBe(false)
				near(hit.Position, 0, world.farmGroundY(), 0)
				expect(hit.Normal.Y).toBeNear(1, 1e-9)
			end
		)

		t.test(
			"Terrain = true 면 Instance 가 workspace.Terrain 이고 Terrain:GetMaterialColor 가 재질별 기본 색을 준다",
			function()
				local world = newModWorld()
				world.setCamoSurface({ Terrain = true, Material = "Grass" })
				local hit = camoRay(world)
				local terrain = world.workspace:FindFirstChild("Terrain")
				expect(hit.Instance).toBe(terrain)
				expect(hit.Material).toBe(world.Enum.Material.Grass)
				local grass = terrain:GetMaterialColor(world.Enum.Material.Grass)
				expect(grass.G).toBeNear(ModWorld.TERRAIN_COLORS.Grass[2] / 255, 1e-9)
				local unknown = terrain:GetMaterialColor(world.Enum.Material.Metal)
				expect(unknown.R).toBeNear(ModWorld.FALLBACK_TERRAIN_COLOR[1] / 255, 1e-9)
			end
		)

		t.test("setTerrainColor 가 Terrain:GetMaterialColor 를 바꾼다(재질 이름은 문자열)", function()
			local world = newModWorld()
			local terrain = world.workspace:FindFirstChild("Terrain")
			local red = Color3.fromRGB(255, 0, 0)
			world.setTerrainColor("Sand", red)
			expect(terrain:GetMaterialColor(world.Enum.Material.Sand)).toBe(red)
			expect(function()
				world.setTerrainColor(5, red)
			end).toThrow("재질 이름")
		end)

		t.test(
			"함수(x, z): 위치마다 표·nil(기본 평면으로 계속)·false(맞는 것 없음)를 고른다",
			function()
				local world = newModWorld()
				world.setCamoSurface(function(x, _z)
					if x < 0 then
						return false
					elseif x < 100 then
						return { Material = "Sand" }
					end
					return nil
				end)
				expect(camoRay(world, -5)).toBeNil()
				expect(camoRay(world, 50).Material).toBe(world.Enum.Material.Sand)
				expect(camoRay(world, 150).Material).toBe(world.Enum.Material.Plastic)
			end
		)

		t.test(
			"Y 를 주면 그 높이, 선분이 닿지 않으면 주입은 nil 로 넘겨 기본 평면이 맞고 위로 향한 선은 무시한다",
			function()
				local world = newModWorld()
				local ground = world.farmGroundY()
				world.setCamoSurface({ Y = ground + 1, Material = "Rock" })
				near(camoRay(world).Position, 0, ground + 1, 0)
				world.setCamoSurface({ Y = ground - 100 })
				local fallback = camoRay(world) -- RayLength 안에 면이 없다 → 기본 평면(Plastic)이 맞는다
				expect(fallback.Material).toBe(world.Enum.Material.Plastic)
				near(fallback.Position, 0, ground, 0)
				world.setCamoSurface({ Material = "Rock" })
				expect(ray(world, Vector3.new(0, ground - 5, 0), Vector3.new(0, 50, 0))).toBeNil()
			end
		)

		t.test(
			"false 는 모든 아래 방향 선이 맞지 않게 하고 nil 은 주입을 끈다, 잘못된 값은 오류",
			function()
				local world = newModWorld()
				world.setCamoSurface(false)
				expect(camoRay(world)).toBeNil()
				world.setCamoSurface(nil)
				expect(camoRay(world)).never.toBeNil()
				expect(function()
					world.setCamoSurface("Grass")
				end).toThrow("world.setCamoSurface")
			end
		)

		t.test("mod.camoGround 옵션이 처음 지면을 정한다", function()
			local world = newModWorld({ mod = { camoGround = { Material = "Mud" } } })
			expect(camoRay(world).Material).toBe(world.Enum.Material.Mud)
		end)

		t.test(
			"world.setRaycastHandler 로 정한 핸들러가 위장막 지면보다 먼저다(nil 이면 위장막 지면으로 계속)",
			function()
				local world = newModWorld()
				world.setCamoSurface({ Material = "Sand" })
				world.setRaycastHandler(function(origin)
					if origin.X > 500 then
						return false
					end
					return nil
				end)
				expect(camoRay(world, 600)).toBeNil()
				expect(camoRay(world, 0).Material).toBe(world.Enum.Material.Sand)
			end
		)
	end)

	t.describe("위장막 샘플링 시계(stepCamo·stepModTime)", function()
		t.test(
			"stepCamo: Heartbeat 를 횟수(기본 1)만큼, 걸음마다 Camo.TickInterval 초 흘린다",
			function()
				local world = newModWorld()
				local counter = countHeartbeats(world)
				world.stepCamo()
				world.stepCamo(2)
				expect(counter.count).toBe(3)
				expect(counter.total).toBeNear(TICK * 3, 1e-9)
			end
		)

		t.test(
			"stepModTime: 걸음 기본값은 TickInterval, 걸음을 줄 수 있고 음수·NaN 시간은 오류",
			function()
				local world = newModWorld()
				local counter = countHeartbeats(world)
				world.stepModTime(TICK * 4)
				expect(counter.count).toBe(4)
				world.stepModTime(6, 2)
				expect(counter.count).toBe(7)
				expect(function()
					world.stepModTime(-1)
				end).toThrow("world.stepModTime")
				expect(function()
					world.stepModTime(0 / 0)
				end).toThrow("world.stepModTime")
			end
		)
	end)
end
