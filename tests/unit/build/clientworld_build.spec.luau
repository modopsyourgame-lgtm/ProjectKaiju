--!nonstrict
-- 시험 지원 ClientWorld 의 10b단계 확장 스펙: opts.build·opts.mod(10a 파밍 부품 자동 켜기·기본 동작 불변)·내 UserId 기본값 ·
-- Build.GetState/Place/Remove·Mod.GetState/Install 가짜 응답(Net.invokeServer)·Build.Alarm 수신 흉내(fireBuildAlarm)·가짜 건설물 Model·가짜 차량 Attribute(개조·거치·위장막).
-- 건설·개조 클라이언트 시뮬레이션 스펙(client_build_*·client_mod_tab_sim·client_camo_sim·client_vehicleweapon_mounted_sim)이 이 훅을 믿고 쓰므로 훅이 약속대로 도는지 확인한다.
-- (계약: docs/stages/stage-10b.md §3.9·§6·§9. 세계와 무관한 부분은 buildworld.spec·modworld.spec, 서버는 serviceworld_build.spec.)
-- 이 스펙은 BuildController·CamoController·FarmGarageView 구현에 기대지 않는다: 컨트롤러는 손으로 만든 구독자로 대신한다.
return function(t)
	local ClientWorld = require("../../support/ClientWorld")
	local BuildWorld = require("../../support/BuildWorld")
	local MapWorld = require("../../support/MapWorld")
	local Vector3, Color3 = MapWorld.Vector3, MapWorld.Color3
	local expect = t.expect

	local Names = t.load("shared/Names")
	local BuildCfg = t.load("shared/Config/Build")
	local ModsData = t.load("shared/Data/Mods")

	local R_BUILD_STATE, R_PLACE, R_REMOVE, R_ALARM = "Build.GetState", "Build.Place", "Build.Remove", "Build.Alarm"
	local R_MOD_STATE, R_INSTALL = "Mod.GetState", "Mod.Install"
	local BUILD_HELPERS = string.split(
		"buildOpts buildSnapshot setBuildSnapshot setBuildPlaceResult setBuildRemoveResult buildAlarmPayload fireBuildAlarm addBuildModel removeBuildModel",
		" "
	)
	local MOD_HELPERS = string.split(
		"modOpts modSnapshot setModSnapshot setModInstallResult addModVehicleModel setVehicleMods setMountedWeapon setCamo",
		" "
	)

	local function newWorld(extra)
		local opts = { build = true }
		for key, value in extra or {} do
			opts[key] = value
		end
		return ClientWorld.new(opts)
	end

	local function newModWorld(extra)
		local opts = { mod = true }
		for key, value in extra or {} do
			opts[key] = value
		end
		return ClientWorld.new(opts)
	end

	-- 컨트롤러 대신 이벤트를 받는 구독자(world.fire 는 구독이 있어야 한다)
	local function subscribe(world, remote)
		local received = {}
		world.net.onClientEvent(remote, function(payload)
			table.insert(received, payload)
		end)
		return received
	end

	local function near(vector, x, y, z)
		expect(vector.X).toBeNear(x, 1e-6)
		expect(vector.Y).toBeNear(y, 1e-6)
		expect(vector.Z).toBeNear(z, 1e-6)
	end

	t.describe("opts.build·opts.mod 를 켜지 않으면 아무것도 바뀌지 않는다", function()
		t.test("10b 도우미가 없고 10a·6a 부품도 강제로 켜지지 않는다", function()
			for _, opts in { {}, { build = false }, { mod = false }, { destruction = true } } do
				local world = ClientWorld.new(opts)
				for _, name in BUILD_HELPERS do
					expect(world[name]).toBeNil()
				end
				for _, name in MOD_HELPERS do
					expect(world[name]).toBeNil()
				end
				expect(world.farmSnapshot).toBeNil()
				expect(world.vehicleSnapshot).toBeNil()
			end
		end)

		t.test("10a 만 켠 세계에는 Build.*·Mod.* 기본 응답이 없다", function()
			local world = ClientWorld.new({ farm = true })
			for _, name in { R_BUILD_STATE, R_PLACE, R_REMOVE, R_MOD_STATE, R_INSTALL } do
				expect(world.server[name]).toBeNil()
			end
			expect(world.server["Farm.GetState"]).never.toBeNil() -- 10a 기본 응답은 그대로
		end)

		t.test("build 만 켜면 mod 도우미가, mod 만 켜면 build 도우미가 없다", function()
			local buildOnly, modOnly = newWorld(), newModWorld()
			for _, name in MOD_HELPERS do
				expect(buildOnly[name]).toBeNil()
			end
			for _, name in BUILD_HELPERS do
				expect(modOnly[name]).toBeNil()
			end
			expect(modOnly.server[R_PLACE]).toBeNil()
			expect(buildOnly.server[R_INSTALL]).toBeNil()
		end)
	end)

	t.describe("10a 파밍 부품(→ 6a 차량 부품)을 같이 켠다", function()
		t.test(
			"farm·vehicle 옵션이 자동으로 켜지고 옵션 표는 그대로 world.buildOpts·modOpts 로 남는다",
			function()
				local build, mod = { a = 1 }, { b = 2 }
				local world = ClientWorld.new({ build = build, mod = mod })
				expect(world.farmOpts).toBeType("table")
				expect(world.farmSnapshot).toBeType("function")
				expect(world.vehicleSnapshot).toBeType("function")
				expect(world.addLocalHuman).toBeType("function")
				expect(world.buildOpts).toBe(build)
				expect(world.modOpts).toBe(mod)
				for _, name in BUILD_HELPERS do
					expect(world[name]).never.toBeNil()
				end
				for _, name in MOD_HELPERS do
					expect(world[name]).never.toBeNil()
				end
			end
		)

		t.test(
			"opts.farm 을 직접 준 표는 그대로 쓰고, opts.farm = false·opts.vehicle = false 와는 함께 쓸 수 없다",
			function()
				local farm = { dataController = false }
				expect(newWorld({ farm = farm }).farmOpts).toBe(farm)
				expect(function()
					newWorld({ farm = false })
				end).toThrow("opts.farm")
				expect(function()
					newModWorld({ farm = false })
				end).toThrow("opts.farm")
				expect(function()
					newWorld({ vehicle = false })
				end).toThrow("opts.vehicle")
			end
		)

		t.test(
			"10a 의 Farm.GetState·Vehicle.Summon 기본 응답은 그대로 살아 있다(체인이 끊기지 않는다)",
			function()
				local world = newWorld({ mod = true })
				expect(world.server["Farm.GetState"]()).never.toBeNil()
				expect({ world.server["Vehicle.Summon"]() }).toEqual({ true, "Ok" })
				expect(world.server["Unknown.Remote"]).toBeNil()
			end
		)
	end)

	t.describe("내 Player.UserId", function()
		t.test("가짜 Player 에 없으면 BuildWorld.LOCAL_USER_ID 로 채운다(build·mod 둘 다)", function()
			expect(newWorld().player.UserId).toBe(BuildWorld.LOCAL_USER_ID)
			expect(newModWorld().player.UserId).toBe(BuildWorld.LOCAL_USER_ID)
		end)

		t.test("켜지 않은 세계는 건드리지 않는다", function()
			expect(ClientWorld.new({ farm = true }).player.UserId).toBeNil()
		end)
	end)

	t.describe("Build.GetState 스냅샷", function()
		t.test(
			"buildSnapshot: Seq 를 생략하면 지금까지 번호 + 1, 번호는 줄어들지 않는다",
			function()
				local world = newWorld()
				expect(world.buildSnapshot().Seq).toBe(1)
				expect(world.buildSnapshot().Seq).toBe(2)
				local snapshot = world.buildSnapshot({ Seq = 10, Counts = { Wall = 2 }, CooldownEndsAt = 5050 })
				expect(snapshot).toEqual({ Seq = 10, Counts = { Wall = 2 }, CooldownEndsAt = 5050 })
				expect(world.buildSnapshot().Seq).toBe(11)
				expect(world.buildSnapshot({ Seq = 3 }).Seq).toBe(3) -- 낡은 번호도 만들 수 있다
				expect(world.buildSnapshot().Seq).toBe(12)
			end
		)

		t.test("비정상 번호(NaN)는 그대로 만들되 번호 기록을 오염시키지 않는다", function()
			local world = newWorld()
			local nan = world.buildSnapshot({ Seq = 0 / 0 }).Seq
			expect(nan ~= nan).toBe(true)
			expect(world.buildSnapshot().Seq).toBe(1)
		end)

		t.test(
			"기본 응답은 호출마다 새 번호의 스냅샷이다(호출은 world.requestsTo 에 남는다)",
			function()
				local world = newWorld()
				expect(world.net.invokeServer(R_BUILD_STATE).Seq).toBe(1)
				expect(world.net.invokeServer(R_BUILD_STATE, "무시될 인자").Seq).toBe(2)
				expect(#world.requestsTo(R_BUILD_STATE)).toBe(2)
			end
		)

		t.test(
			"setBuildSnapshot: 표(그대로)·함수(부를 때마다)·false(= nil 응답)·nil(= 자동으로 되돌림)",
			function()
				local world = newWorld()
				local fixed = world.buildSnapshot({ Seq = 7 })
				world.setBuildSnapshot(fixed)
				expect(world.net.invokeServer(R_BUILD_STATE)).toBe(fixed)
				local calls = 0
				world.setBuildSnapshot(function()
					calls += 1
					return { Seq = 100 + calls }
				end)
				expect(world.net.invokeServer(R_BUILD_STATE).Seq).toBe(101)
				expect(world.net.invokeServer(R_BUILD_STATE).Seq).toBe(102)
				world.setBuildSnapshot(false)
				expect(world.net.invokeServer(R_BUILD_STATE)).toBeNil()
				world.setBuildSnapshot(nil)
				expect(world.net.invokeServer(R_BUILD_STATE)).never.toBeNil()
			end
		)
	end)

	t.describe("Build.Place·Build.Remove 가짜 응답", function()
		t.test(
			"기본: Place = (true, Ok, B1), Remove = (true, Ok), 보낸 인자는 requestsTo 에 남는다",
			function()
				local world = newWorld()
				expect({ world.net.invokeServer(R_PLACE, "Wall", 1, 2, 3) }).toEqual({ true, "Ok", "B1" })
				expect({ world.net.invokeServer(R_REMOVE, "B1") }).toEqual({ true, "Ok" })
				local placed = world.requestsTo(R_PLACE)[1]
				expect(placed.args.n).toBe(4)
				expect(placed.args[1]).toBe("Wall")
				expect(world.requestsTo(R_REMOVE)[1].args[1]).toBe("B1")
			end
		)

		t.test("setBuildPlaceResult·setBuildRemoveResult 가 다음 응답을 바꾼다", function()
			local world = newWorld()
			world.setBuildPlaceResult(false, "Blocked")
			world.setBuildRemoveResult(false, "NotOwner")
			expect({ world.net.invokeServer(R_PLACE, "Wall", 0, 0, 0) }).toEqual({ false, "Blocked" })
			expect({ world.net.invokeServer(R_REMOVE, "B1") }).toEqual({ false, "NotOwner" })
			world.setBuildPlaceResult(true, "Ok", "B9")
			expect(select(3, world.net.invokeServer(R_PLACE, "Wall", 0, 0, 0))).toBe("B9")
		end)

		t.test("world.server 에 직접 넣은 함수가 기본 응답보다 먼저다(기존 규약)", function()
			local world = newWorld()
			world.server[R_PLACE] = function()
				return false, "Cooldown"
			end
			expect({ world.net.invokeServer(R_PLACE, "Wall", 0, 0, 0) }).toEqual({ false, "Cooldown" })
			expect({ world.net.invokeServer(R_REMOVE, "B1") }).toEqual({ true, "Ok" })
		end)
	end)

	t.describe("Build.Alarm 수신 흉내", function()
		t.test(
			"buildAlarmPayload: 기본 = 감압판 B1·(0, 0)·지금 서버 시각, 주어진 필드가 덮는다",
			function()
				local world = newWorld()
				world.step(2)
				expect(world.buildAlarmPayload()).toEqual({
					DeviceId = "B1",
					Kind = Names.BuildKind.PressurePlate,
					X = 0,
					Z = 0,
					ServerTime = world.serverTime(),
				})
				local custom =
					world.buildAlarmPayload({ DeviceId = "B4", Kind = "Tripwire", X = 3, Z = -4, ServerTime = 9 })
				expect(custom).toEqual({ DeviceId = "B4", Kind = "Tripwire", X = 3, Z = -4, ServerTime = 9 })
			end
		)

		t.test(
			"fireBuildAlarm: 구독자에게 페이로드를 전한다 / 구독이 없으면 시험 오류",
			function()
				local world = newWorld()
				expect(function()
					world.fireBuildAlarm(world.buildAlarmPayload())
				end).toThrow("구독하지 않은")
				local received = subscribe(world, R_ALARM)
				local payload = world.buildAlarmPayload({ DeviceId = "B2" })
				world.fireBuildAlarm(payload)
				expect(#received).toBe(1)
				expect(received[1]).toBe(payload)
			end
		)
	end)

	t.describe("가짜 건설물 Model(addBuildModel)", function()
		t.test(
			"기본: Wall B1·내 UserId·HP 비율 1, Attribute·태그·PlayerBuilds 폴더, Body 크기 = Footprint",
			function()
				local world = newWorld()
				local model = world.addBuildModel()
				local attr = Names.Attr
				expect(model:GetAttribute(attr.BuildId)).toBe("B1")
				expect(model:GetAttribute(attr.BuildKind)).toBe("Wall")
				expect(model:GetAttribute(attr.OwnerUserId)).toBe(world.player.UserId)
				expect(model:GetAttribute(attr.BuildHpRatio)).toBe(1)
				expect(world.CollectionService:HasTag(model, Names.Tag.PlayerBuild)).toBe(true)
				expect(model.Parent.Name).toBe(Names.Folder.PlayerBuilds)
				expect(model.Parent.Parent).toBe(world.workspace)
				local footprint = BuildCfg.Structures.Wall.Footprint
				near(model.PrimaryPart.Size, footprint.w, footprint.h, footprint.d)
			end
		)

		t.test(
			"옵션: 종류·Id·소유자·위치·방향·HP 비율, 두 번째 건설물은 같은 폴더에 들어간다",
			function()
				local world = newWorld()
				local first = world.addBuildModel()
				local second = world.addBuildModel({
					id = "B7",
					kind = "Tripwire",
					owner = 555,
					position = Vector3.new(10, 20, 30),
					yaw = 90,
					hpRatio = 0.4,
				})
				expect(second.Parent).toBe(first.Parent)
				expect(second:GetAttribute(Names.Attr.BuildId)).toBe("B7")
				expect(second:GetAttribute(Names.Attr.BuildKind)).toBe("Tripwire")
				expect(second:GetAttribute(Names.Attr.OwnerUserId)).toBe(555)
				expect(second:GetAttribute(Names.Attr.BuildHpRatio)).toBe(0.4)
				near(second.PrimaryPart.Position, 10, 20, 30)
				near(second.PrimaryPart.CFrame.LookVector, -1, 0, 0) -- Yaw 90: 앞(-Z)이 -X 로 돈다
			end
		)

		t.test(
			"Body 는 Raycast 표적이다(철거 조준 시험용). removeBuildModel 은 Model 을 없앤다",
			function()
				local world = newWorld()
				local model = world.addBuildModel({ position = Vector3.new(0, 3, 0) })
				local hit = world.raycast(Vector3.new(0, 30, 0), Vector3.new(0, -60, 0), world.RaycastParams.new())
				expect(hit.Instance).toBe(model.PrimaryPart)
				world.removeBuildModel(model)
				expect(world.isDestroyed(model)).toBe(true)
			end
		)

		t.test("Config.Build.Structures 에 없는 종류는 오류", function()
			local world = newWorld()
			expect(function()
				world.addBuildModel({ kind = "Moat" })
			end).toThrow("Moat")
		end)
	end)

	t.describe("Mod.GetState 스냅샷·Mod.Install 가짜 응답", function()
		t.test("modSnapshot: Seq 를 생략하면 지금까지 번호 + 1 / 담는 필드·복사 규칙", function()
			local world = newModWorld()
			expect(world.modSnapshot().Seq).toBe(1)
			local target = world.addModVehicleModel()
			local installed = { Mod_Health = true }
			local snapshot = world.modSnapshot({
				Seq = 6,
				Target = target,
				TargetVehicleId = "Civ_Vehicle_1",
				Installed = installed,
				CooldownEndsAt = 12,
				OwnedWeapons = { Wpn_Pistol_T1 = true },
			})
			installed.Mod_Speed = true
			expect(snapshot.Seq).toBe(6)
			expect(snapshot.Target).toBe(target)
			expect(snapshot.Installed).toEqual({ Mod_Health = true })
			expect(snapshot.CooldownEndsAt).toBe(12)
			expect(snapshot.OwnedWeapons).toEqual({ Wpn_Pistol_T1 = true })
			expect(world.modSnapshot().Seq).toBe(7)
		end)

		t.test("setModSnapshot: 표·함수·false(= nil 응답)·nil(= 자동으로 되돌림)", function()
			local world = newModWorld()
			expect(world.net.invokeServer(R_MOD_STATE).Seq).toBe(1)
			local fixed = world.modSnapshot({ Seq = 20 })
			world.setModSnapshot(fixed)
			expect(world.net.invokeServer(R_MOD_STATE)).toBe(fixed)
			world.setModSnapshot(function()
				return { Seq = 30 }
			end)
			expect(world.net.invokeServer(R_MOD_STATE).Seq).toBe(30)
			world.setModSnapshot(false)
			expect(world.net.invokeServer(R_MOD_STATE)).toBeNil()
			world.setModSnapshot(nil)
			expect(world.net.invokeServer(R_MOD_STATE)).never.toBeNil()
			expect(#world.requestsTo(R_MOD_STATE)).toBe(5)
		end)

		t.test(
			"Mod.Install 기본 = (true, Ok), setModInstallResult 로 바꾸고 world.server 직접 지정이 먼저다",
			function()
				local world = newModWorld()
				local vehicle = world.addModVehicleModel()
				expect({ world.net.invokeServer(R_INSTALL, vehicle, "Mod_Health") }).toEqual({ true, "Ok" })
				expect(world.requestsTo(R_INSTALL)[1].args[1]).toBe(vehicle)
				expect(world.requestsTo(R_INSTALL)[1].args[2]).toBe("Mod_Health")
				world.setModInstallResult(false, "NoPart")
				expect({ world.net.invokeServer(R_INSTALL, vehicle, "Mod_Health") }).toEqual({ false, "NoPart" })
				world.server[R_INSTALL] = function()
					return false, "Seated"
				end
				expect({ world.net.invokeServer(R_INSTALL, vehicle, "Mod_Health") }).toEqual({ false, "Seated" })
			end
		)
	end)

	t.describe("가짜 차량 Attribute", function()
		t.test(
			"addModVehicleModel: 기본 Civ_Vehicle_1 차량(태그·VehicleId)에 개조 Attribute 는 없다",
			function()
				local world = newModWorld()
				local model, seats = world.addModVehicleModel()
				expect(model:GetAttribute(Names.Attr.VehicleId)).toBe("Civ_Vehicle_1")
				expect(world.CollectionService:HasTag(model, Names.Tag.Vehicle)).toBe(true)
				expect(seats.SeatDriver).never.toBeNil()
				for _, name in { "VehicleMods", "MountedWeapon", "CamoColor", "CamoMaterial", "OwnerUserId" } do
					expect(model:GetAttribute(Names.Attr[name])).toBeNil()
				end
			end
		)

		t.test(
			"옵션: 소유자·개조(Data/Mods.List 순서의 쉼표 문자열)·거치 무기·위장막·위치·맵 기본 차량 표시",
			function()
				local world = newModWorld()
				local color = Color3.fromRGB(10, 120, 10)
				local model = world.addModVehicleModel("Civ_Vehicle_2", {
					owner = world.player.UserId,
					mods = { "Mod_Camo", "Mod_Health" },
					mounted = "VWpn_MountRifle_T1",
					camoColor = color,
					camoMaterial = "Grass",
					position = Vector3.new(5, 25, 6),
					default = true,
				})
				expect(model:GetAttribute(Names.Attr.VehicleId)).toBe("Civ_Vehicle_2")
				expect(model:GetAttribute(Names.Attr.OwnerUserId)).toBe(world.player.UserId)
				expect(model:GetAttribute(Names.Attr.VehicleMods)).toBe("Mod_Health,Mod_Camo")
				expect(model:GetAttribute(Names.Attr.MountedWeapon)).toBe("VWpn_MountRifle_T1")
				expect(model:GetAttribute(Names.Attr.CamoColor)).toBe(color)
				expect(model:GetAttribute(Names.Attr.CamoMaterial)).toBe("Grass")
				expect(model:GetAttribute(Names.Attr.VehicleDefault)).toBe(true)
				near(model:GetPivot().Position, 5, 25, 6)
			end
		)

		t.test(
			"setVehicleMods: Data/Mods.List 순서로 쓰고(모르는 ID 는 버림) 비면 Attribute 를 지운다",
			function()
				local world = newModWorld()
				local model = world.addModVehicleModel()
				world.setVehicleMods(model, { "Mod_Reflector", "Mod_Speed", "Mod_Nope" })
				expect(model:GetAttribute(Names.Attr.VehicleMods)).toBe("Mod_Speed,Mod_Reflector")
				expect(ModsData.List).toContain("Mod_Speed")
				world.setVehicleMods(model, nil)
				expect(model:GetAttribute(Names.Attr.VehicleMods)).toBeNil()
			end
		)

		t.test("setMountedWeapon·setCamo: 서버가 바꾼 것처럼 쓰고 지울 수 있다", function()
			local world = newModWorld()
			local model = world.addModVehicleModel()
			world.setMountedWeapon(model, "VWpn_MountSmg_T1")
			expect(model:GetAttribute(Names.Attr.MountedWeapon)).toBe("VWpn_MountSmg_T1")
			local color = Color3.fromRGB(1, 2, 3)
			world.setCamo(model, color, "Sand")
			expect(model:GetAttribute(Names.Attr.CamoColor)).toBe(color)
			expect(model:GetAttribute(Names.Attr.CamoMaterial)).toBe("Sand")
			world.setMountedWeapon(model, nil)
			world.setCamo(model, nil, nil)
			expect(model:GetAttribute(Names.Attr.MountedWeapon)).toBeNil()
			expect(model:GetAttribute(Names.Attr.CamoColor)).toBeNil()
			expect(model:GetAttribute(Names.Attr.CamoMaterial)).toBeNil()
		end)

		t.test(
			"Attribute 변경 신호가 같은 프레임 갱신까지 처리되어 구독자에게 닿는다",
			function()
				local world = newModWorld()
				local model = world.addModVehicleModel()
				local seen = {}
				model:GetAttributeChangedSignal(Names.Attr.VehicleMods):Connect(function()
					table.insert(seen, model:GetAttribute(Names.Attr.VehicleMods))
				end)
				world.setVehicleMods(model, { "Mod_Health" })
				world.setVehicleMods(model, { "Mod_Health", "Mod_Camo" })
				expect(seen).toEqual({ "Mod_Health", "Mod_Health,Mod_Camo" })
			end
		)
	end)
end
