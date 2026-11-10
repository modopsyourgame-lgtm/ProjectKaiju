--!nonstrict
-- ModService 설치 시뮬레이션 스펙(실제 ModService·VehicleService·FarmService 소스를 ServiceWorld 의 가짜 세계에서 실행). 계약: docs/stages/stage-10b.md §3.8·§6·§9.
-- 사양 문장: "차량 개조(민간인만, 대상은 맵 기본 스폰 차량과 민간인이 소환한 차량)" / "군대는 건설과 개조를 할 수 없다." / "서버 권한: 개조는 서버에서만 확정한다." /
--   해금한 부품은 소모 없음(영구)·파밍 부품은 1개 소모(해금이 있으면 해금 우선)·소모한 부품은 차량이 사라져도 돌려주지 않는다.
-- 거절 사유는 전부 장부·부품·차량 상태가 그대로인 채로 코드만 돌려준다.
return function(t)
	local ServiceWorld = require("../../support/ServiceWorld")
	local MapWorld = require("../../support/MapWorld")
	local Vector3 = MapWorld.Vector3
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
	local HEALTH, SPEED, MOUNT, REFLECTOR, CAMO =
		"Mod_Health", "Mod_Speed", "Mod_WeaponMount", "Mod_Reflector", "Mod_Camo"

	local function newWorld(config)
		local world = ServiceWorld.new({ services = SERVICES, mod = true, config = config })
		expect(world.init()).toBeNil()
		world.start()
		world.Mod = world.Services.ModService
		return world
	end

	local function record(signal)
		local list = {}
		signal:Connect(function(...)
			table.insert(list, { ... })
		end)
		return list
	end

	-- 민간인 + 내가 소환한 차량(플레이어 곁)
	local function setup(world, name)
		local player = world.addModder(name or "A")
		local car = world.addModVehicle(nil, { owner = player, near = player })
		return player, car
	end

	t.describe("설치 성공", function()
		t.test(
			"해금한 부품: 설치되고 Attr.VehicleMods·getMods·Installed 신호·카운터가 맞고 파밍 부품은 소모되지 않는다",
			function()
				local world = newWorld()
				local player, car = setup(world)
				world.unlockMod(player, HEALTH)
				world.grantMod(player, HEALTH)
				local installed = record(world.Mod.Installed)
				expect({ world.Mod.install(player, car, HEALTH) }).toEqual({ true, "Ok" })
				expect(world.modsOf(car)).toEqual({ HEALTH })
				expect(world.Mod.getMods(car)).toEqual({ HEALTH })
				expect(world.modParts(player, HEALTH)).toBe(1) -- 해금 우선: 파밍 부품을 아낀다
				expect(#installed).toBe(1)
				expect(installed[1][1]).toBe(player)
				expect(installed[1][2]).toBe(car)
				expect(installed[1][3]).toBe(HEALTH)
				expect(installed[1][4]).toBe("Unlocked")
				local counters = world.modCounters()
				expect(counters.Installs).toBe(1)
				expect(counters.Consumed).toBe(0)
			end
		)

		t.test(
			"파밍 부품만 있으면 1개 소모하고, 소모한 부품은 차량이 사라져도 돌려주지 않는다",
			function()
				local world = newWorld()
				local player, car = setup(world)
				world.grantMod(player, SPEED, 2)
				local installed = record(world.Mod.Installed)
				expect({ world.Mod.install(player, car, SPEED) }).toEqual({ true, "Ok" })
				expect(world.modParts(player, SPEED)).toBe(1)
				expect(installed[1][4]).toBe("Farmed")
				expect(world.modCounters().Consumed).toBe(1)
				world.despawnModVehicle(car)
				expect(world.modParts(player, SPEED)).toBe(1)
			end
		)

		t.test("맵 기본 차량도 대상이다(소유자 없음)", function()
			local world = newWorld()
			local player = world.addModder("A")
			local car = world.addDefaultVehicle("Civ_Vehicle_2", { near = player })
			world.unlockMod(player, REFLECTOR)
			expect({ world.Mod.install(player, car, REFLECTOR) }).toEqual({ true, "Ok" })
			expect(world.modsOf(car)).toEqual({ REFLECTOR })
		end)

		t.test(
			"한 차량에 종류가 다른 개조는 여러 개 붙고 Attr 은 Data/Mods.List 순서로 직렬화된다",
			function()
				local world = newWorld()
				local player, car = setup(world)
				for _, id in { CAMO, HEALTH, REFLECTOR } do
					world.unlockMod(player, id)
				end
				for _, id in { CAMO, HEALTH, REFLECTOR } do
					expect({ world.Mod.install(player, car, id) }).toEqual({ true, "Ok" })
					world.step(ModCfg.Install.Cooldown) -- 쿨다운
				end
				expect(car:GetAttribute(Names.Attr.VehicleMods)).toBe(HEALTH .. "," .. REFLECTOR .. "," .. CAMO)
			end
		)
	end)

	t.describe(
		"거절(군인·괴수·진영 없음·죽음·남의 차량·탑승·거리·중복·부품 없음·쿨다운) — 상태는 그대로",
		function()
			-- 거절 뒤에도 차량 Attribute·부품·장부가 그대로인지 한 번에 본다
			local function expectUntouched(world, player, car, parts)
				expect(world.modsOf(car)).toEqual({})
				expect(car:GetAttribute(Names.Attr.VehicleSpeedScale)).toBeNil()
				expect(car:GetAttribute(Names.Attr.DetectionScale)).toBeNil()
				expect(world.modParts(player, SPEED)).toBe(parts)
			end

			t.test("군인은 개조할 수 없다(WrongFaction)", function()
				local world = newWorld()
				local soldier = world.addModSoldier("S")
				local car = world.addDefaultVehicle(nil, { near = soldier })
				world.unlockMod(soldier, SPEED)
				expect({ world.Mod.install(soldier, car, SPEED) }).toEqual({ false, "WrongFaction" })
				expect(world.modsOf(car)).toEqual({})
			end)

			t.test("진영이 없는 사람도 개조할 수 없다(WrongFaction)", function()
				local world = newWorld()
				local nobody = world.addPlayer("N")
				local car = world.addDefaultVehicle()
				expect({ world.Mod.install(nobody, car, SPEED) }).toEqual({ false, "WrongFaction" })
			end)

			t.test("죽은 민간인은 개조할 수 없다(NotAlive)", function()
				local world = newWorld()
				local player, car = setup(world)
				world.unlockMod(player, SPEED)
				local _, model = world.addModder("Ghost", 30, 30)
				model:FindFirstChildOfClass("Humanoid").Health = 0
				expect({ world.Mod.install(player, car, SPEED) }).toEqual({ true, "Ok" }) -- 산 사람은 된다
				local dead = world.Players:GetPlayers()[2]
				world.unlockMod(dead, SPEED)
				expect({ world.Mod.install(dead, car, SPEED) }).toEqual({ false, "NotAlive" })
			end)

			t.test("군 차량은 대상이 아니다(WrongVehicle)", function()
				local world = newWorld()
				local player = world.addModder("A")
				world.unlockMod(player, SPEED)
				local tank = world.addModVehicle("Mil_Tank_T1", { default = true, near = player })
				expect({ world.Mod.install(player, tank, SPEED) }).toEqual({ false, "WrongVehicle" })
				expect(world.modsOf(tank)).toEqual({})
			end)

			t.test("남의 소환 차량은 개조할 수 없다(NotYours)", function()
				local world = newWorld()
				local owner = world.addModder("Owner", 0, 0)
				local thief = world.addModder("Thief", 2, 2)
				local car = world.addModVehicle(nil, { owner = owner, near = thief })
				world.unlockMod(thief, SPEED)
				expect({ world.Mod.install(thief, car, SPEED) }).toEqual({ false, "NotYours" })
				expect(world.modsOf(car)).toEqual({})
			end)

			t.test("등록된 차량이 아닌 Model·차량이 파괴된 뒤는 NoTarget", function()
				local world = newWorld()
				local player, car = setup(world)
				world.unlockMod(player, SPEED)
				local fake = world.newInstance("Model", "Fake")
				fake.Parent = world.workspace
				expect({ world.Mod.install(player, fake, SPEED) }).toEqual({ false, "NoTarget" })
				world.wreckVehicle(car)
				expect({ world.Mod.install(player, car, SPEED) }).toEqual({ false, "NoTarget" })
			end)

			t.test(
				"탑승자가 있으면 거절한다(Seated): 본인이 앉아 있을 때도, 다른 사람이 운전 중일 때도",
				function()
					local world = newWorld()
					local player, car = setup(world)
					local other = world.addModder("B", 3, 3)
					world.unlockMod(player, SPEED)
					expect(world.boardDriver(other, car)).toBe(true)
					expect({ world.Mod.install(player, car, SPEED) }).toEqual({ false, "Seated" })
					local own =
						world.addModVehicle("Civ_Vehicle_2", { owner = player, near = player, offset = { -8, 0 } })
					expect(world.boardDriver(player, own)).toBe(true)
					expect({ world.Mod.install(player, own, SPEED) }).toEqual({ false, "Seated" })
					expect(world.modsOf(car)).toEqual({})
				end
			)

			t.test("거리는 수평 Install.Range 까지(경계 포함)·그 밖이면 TooFar", function()
				local world = newWorld()
				local player, car = setup(world)
				world.unlockMod(player, SPEED)
				local root = player.Character.PrimaryPart.Position
				world.moveVehicleTo(car, Vector3.new(root.X + ModCfg.Install.Range + 0.5, root.Y + 5, root.Z))
				expect({ world.Mod.install(player, car, SPEED) }).toEqual({ false, "TooFar" })
				world.moveVehicleTo(car, Vector3.new(root.X + ModCfg.Install.Range, root.Y + 500, root.Z)) -- 높이는 거리에 안 든다
				expect({ world.Mod.install(player, car, SPEED) }).toEqual({ true, "Ok" })
			end)

			t.test("이미 설치한 개조는 Already — 부품을 다시 소모하지 않는다", function()
				local world = newWorld()
				local player, car = setup(world)
				world.grantMod(player, SPEED, 2)
				expect({ world.Mod.install(player, car, SPEED) }).toEqual({ true, "Ok" })
				world.step(ModCfg.Install.Cooldown)
				expect({ world.Mod.install(player, car, SPEED) }).toEqual({ false, "Already" })
				expect(world.modParts(player, SPEED)).toBe(1)
			end)

			t.test("해금도 파밍 부품도 없으면 NoPart(효과 없음)", function()
				local world = newWorld()
				local player, car = setup(world)
				expect({ world.Mod.install(player, car, SPEED) }).toEqual({ false, "NoPart" })
				expectUntouched(world, player, car, 0)
			end)

			t.test(
				"성공한 설치 뒤 Install.Cooldown 동안은 Cooldown, 지나면 된다. 거절은 쿨다운을 쓰지 않는다",
				function()
					local world = newWorld()
					local player, car = setup(world)
					world.unlockMod(player, SPEED)
					world.unlockMod(player, HEALTH)
					expect({ world.Mod.install(player, car, REFLECTOR) }).toEqual({ false, "NoPart" })
					expect({ world.Mod.install(player, car, SPEED) }).toEqual({ true, "Ok" })
					expect({ world.Mod.install(player, car, HEALTH) }).toEqual({ false, "Cooldown" })
					world.step(ModCfg.Install.Cooldown)
					expect({ world.Mod.install(player, car, HEALTH) }).toEqual({ true, "Ok" })
				end
			)

			t.test(
				"인자 모양이 틀리면 Invalid: 차량이 Model 이 아님·개조 ID 가 문자열이 아님·option 이 문자열이 아님",
				function()
					local world = newWorld()
					local player, car = setup(world)
					world.unlockMod(player, SPEED)
					expect({ world.Mod.install(player, nil, SPEED) }).toEqual({ false, "Invalid" })
					expect({ world.Mod.install(player, 5, SPEED) }).toEqual({ false, "Invalid" })
					expect({ world.Mod.install(player, player.Character.PrimaryPart, SPEED) }).toEqual({
						false,
						"Invalid",
					})
					expect({ world.Mod.install(player, car, nil) }).toEqual({ false, "Invalid" })
					expect({ world.Mod.install(player, car, { SPEED }) }).toEqual({ false, "Invalid" })
					expect({ world.Mod.install(player, car, SPEED, { 1 }) }).toEqual({ false, "Invalid" })
					expect({ world.Mod.install(player, car, string.rep("x", ModCfg.Client.MaxIdLength + 1)) }).toEqual({
						false,
						"Invalid",
					})
					expect({ world.Mod.install(player, car, "Mod_Nope") }).toEqual({ false, "Invalid" })
					expect(world.modCounters().Rejected.Invalid).toBe(8)
					expect(world.modsOf(car)).toEqual({})
				end
			)

			t.test("옵션 규칙: 무기 거치 외 개조에 option 은 BadOption", function()
				local world = newWorld()
				local player, car = setup(world)
				world.unlockMod(player, SPEED)
				expect({ world.Mod.install(player, car, SPEED, "Wpn_Pistol_T1") }).toEqual({ false, "BadOption" })
				expect(world.modsOf(car)).toEqual({})
			end)

			t.test("무기 거치는 option(무기 상품 ID)이 없으면 BadOption", function()
				local world = newWorld()
				local player, car = setup(world)
				world.unlockMod(player, MOUNT)
				expect({ world.Mod.install(player, car, MOUNT) }).toEqual({ false, "BadOption" })
				expect(world.modsOf(car)).toEqual({})
			end)

			t.test("거절 카운터가 코드별로 쌓이고 설치 수는 그대로다", function()
				local world = newWorld()
				local player, car = setup(world)
				world.Mod.install(player, car, SPEED)
				world.Mod.install(player, car, SPEED)
				local counters = world.modCounters()
				expect(counters.Rejected.NoPart).toBe(2)
				expect(counters.Installs).toBe(0)
			end)
		end
	)

	t.describe("부품 소모 실패·진단 설정", function()
		t.test(
			"파밍 부품 소모가 실패하면 효과를 되돌리고 Failed(장부·Attribute 없음)",
			function()
				local world = newWorld()
				local player, car = setup(world)
				world.grantMod(player, SPEED)
				world.Services.FarmService.consumeMod = function()
					return false
				end
				expect({ world.Mod.install(player, car, SPEED) }).toEqual({ false, "Failed" })
				expect(world.modsOf(car)).toEqual({})
				expect(car:GetAttribute(Names.Attr.VehicleSpeedScale)).toBe(1) -- 되돌렸다(기본 배율)
				expect(world.Mod.getMods(car)).toEqual({})
				expect(world.modCounters().Consumed).toBe(0)
				expect(world.modCounters().Rejected.Failed).toBe(1)
			end
		)

		t.test(
			"Debug.Mod.FreeInstall 이면 NoPart 만 건너뛰고(소모 없음) 다른 검사는 그대로다",
			function()
				local world = newWorld({
					Debug = function(section)
						section.Mod.FreeInstall = true
					end,
				})
				local player, car = setup(world)
				expect({ world.Mod.install(player, car, SPEED) }).toEqual({ true, "Ok" })
				expect(world.modCounters().Consumed).toBe(0)
				local soldier = world.addModSoldier("S", 40, 40)
				expect({ world.Mod.install(soldier, car, REFLECTOR) }).toEqual({ false, "WrongFaction" })
			end
		)
	end)

	t.describe("Mod.Install·Mod.GetState 리모트(진짜 Net 경로)", function()
		t.test(
			"Mod.Install: 서버가 install 과 같은 규칙으로 처리하고 (ok, code) 를 돌려준다",
			function()
				local world = newWorld()
				local player, car = setup(world)
				world.unlockMod(player, HEALTH)
				expect({ world.modInstall(player, car, HEALTH) }).toEqual({ true, "Ok" })
				expect(world.modsOf(car)).toEqual({ HEALTH })
				world.step(ModCfg.Install.Cooldown)
				expect({ world.modInstall(player, car, HEALTH) }).toEqual({ false, "Already" })
				expect({ world.modInstall(player, "차량", HEALTH) }).toEqual({ false, "Invalid" })
			end
		)

		t.test("Mod.GetState: 민간인·살아 있음이 아니면 nil(군인·진영 없음·죽음)", function()
			local world = newWorld()
			local soldier = world.addModSoldier("S")
			expect(world.modGetState(soldier)).toBeNil()
			expect(world.modGetState(world.addPlayer("N"))).toBeNil()
			local player, _ = world.addModder("A")
			expect(world.modGetState(player)).never.toBeNil()
			player.Character:FindFirstChildOfClass("Humanoid").Health = 0
			world.step(1)
			expect(world.modGetState(player)).toBeNil()
		end)

		t.test(
			"스냅샷: 가장 가까운 개조 가능 차량·설치된 개조·쿨다운 끝 시각·거치 가능 무기 / Seq 는 단조 증가",
			function()
				local world = newWorld()
				local player = world.addModder("A")
				local near = world.addModVehicle(nil, { owner = player, offset = { 4, 0 } })
				local far = world.addDefaultVehicle("Civ_Vehicle_2", { near = player, offset = { 12, 0 } })
				world.unlockMod(player, HEALTH)
				world.unlockWeapon(player, "Wpn_Rifle_T1")
				world.giveLoadoutWeapon(player, "Wpn_Pistol_T1")
				local first = world.modGetState(player)
				expect(first.Target).toBe(near)
				expect(first.TargetVehicleId).toBe("Civ_Vehicle_1")
				expect(first.Installed).toEqual({})
				expect(first.CooldownEndsAt).toBe(0)
				expect(first.OwnedWeapons).toEqual({ Wpn_Rifle_T1 = true, Wpn_Pistol_T1 = true })
				local installedAt = world.serverTime
				expect({ world.modInstall(player, near, HEALTH) }).toEqual({ true, "Ok" })
				local second = world.modGetState(player)
				expect(second.Seq).toBeGreaterThan(first.Seq)
				expect(second.Installed).toEqual({ [HEALTH] = true })
				expect(second.CooldownEndsAt).toBeNear(installedAt + ModCfg.Install.Cooldown, 1e-6)
				expect(world.Mod.findTarget(player)).toBe(near)
				world.moveVehicleTo(near, Vector3.new(5000, 5, 5000)) -- 멀어지면 먼 쪽이 아니라 사정거리 안에서만 고른다
				expect(world.Mod.findTarget(player)).toBe(far)
			end
		)

		t.test(
			"스냅샷 대상 후보: 군 차량·남의 소환 차량·사정거리 밖 차량은 고르지 않는다",
			function()
				local world = newWorld()
				local player = world.addModder("A")
				local other = world.addModder("B", 10, 10)
				world.addModVehicle("Mil_Tank_T1", { default = true, near = player, offset = { 2, 0 } })
				world.addModVehicle(nil, { owner = other, near = player, offset = { 3, 0 } })
				world.addDefaultVehicle(nil, { near = player, offset = { ModCfg.Install.Range + 3, 0 } })
				expect(world.modGetState(player).Target).toBeNil()
				expect(world.modGetState(player).TargetVehicleId).toBeNil()
			end
		)
	end)
end
