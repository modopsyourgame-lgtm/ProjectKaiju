--!nonstrict
-- 10a 서버 통합 흐름·서버 권한 시뮬레이션 스펙(실제 FarmService·VehicleService·WeaponService·FactionService 소스를 ServiceWorld 의 가짜 세계에서 실행, D-020). 계약: docs/stages/stage-10a.md §3.6·§6·§9, 결정 D-253·D-254.
-- 사양 문장: "서버 권한: 소환은 서버에서만 확정한다." / "무기, 민간 차량(임시 2종), 개조 부품은 두 가지 방법으로 얻는다. 맵의 집에서 파밍한 것은 잃으면(사망, 진영 전환, 차량 파괴) 사라진다."
--   한 사람의 삶 하나: 집을 뒤진다(ProximityPrompt 서버 이벤트) → 차량 권리를 얻는다 → Farm.GetState 로 차고 정보를 본다 → Vehicle.Summon(itemId)으로 꺼낸다 → 차량이 파괴되면 권리가 사라진다 → 사망하면 장부가 비워진다.
--   클라이언트가 보내는 것은 Farm.GetState(조회, 인자 무시)와 Vehicle.Summon(itemId)뿐이다. 획득 표·쿨다운·거리·진영·장부·배치·세대는 전부 서버가 정한다. 새 리모트에 서버 수신 핸들러가 없다.
return function(t)
	local ServiceWorld = require("../../support/ServiceWorld")
	local FarmWorld = require("../../support/FarmWorld")
	local MapWorld = require("../../support/MapWorld")
	local Vector3 = MapWorld.Vector3
	local expect = t.expect

	local Names = t.load("shared/Names")
	local FarmCfg = t.load("shared/Config/Farm")
	local SERVICES =
		{ "FactionService", "RelationService", "CombatService", "WeaponService", "VehicleService", "FarmService" }
	local HOUSE_A, HOUSE_B = FarmWorld.IDS.A, FarmWorld.IDS.B
	local CAR1 = "Civ_Vehicle_1"
	local HEALTH = "Mod_Health"

	local function newWorld()
		local world = ServiceWorld.new({
			services = SERVICES,
			farm = true,
			config = {
				Vehicle = function(section)
					section.Summon.Cooldown = 0
				end,
			},
		})
		expect(world.init()).toBeNil()
		world.start()
		world.Vehicle = world.Services.VehicleService
		return world
	end

	local function readSource(path)
		local lines = {}
		for line in string.gmatch(t.readFile(path) .. "\n", "([^\n]*)\n") do
			local code = string.gsub(line, "%-%-.*$", "") -- 줄 주석 제거(문자열 속 "--" 는 이 파일들에 없다)
			table.insert(lines, code)
		end
		return table.concat(lines, "\n")
	end

	t.describe("한 사람의 삶: 파밍 → 차고 → 소환 → 파괴 → 사망", function()
		t.test(
			"집을 뒤져 얻은 차량 권리로 차량을 꺼내고, 파괴되면 권리가 사라지고, 사망하면 장부가 비워진다",
			function()
				local world = newWorld()
				local player, model = world.addCivilianAt("A", HOUSE_A)
				-- 1) 파밍: 서버 이벤트(ProximityPrompt). 결과는 서버가 굴린다
				world.setFarmRandom({ world.farmRandomFor(CAR1) })
				world.triggerFarm(player, HOUSE_A)
				expect(world.farmResultsTo(player)).toEqual({ { Kind = "Vehicle", ItemId = CAR1, Code = "Ok" } })
				-- 2) 차고 창: Farm.GetState
				local snapshot = world.farmGetState(player)
				expect(snapshot.Vehicles).toEqual({ [CAR1] = 1 })
				expect(snapshot.Mods).toEqual({})
				expect(snapshot.CooldownEndsAt).toBe(0)
				expect(snapshot.CurrentVehicleId).toBeNil()
				-- 3) 소환: 집 곁이 아니라 빈 곳에서(배치가 집에 걸리지 않게)
				world.moveCharacter(model, Vector3.new(0, world.farmGroundY() + FarmCfg.Summon.RootToFoot, 0))
				expect({ world.summonVehicle(player, CAR1) }).toEqual({ true, "Ok" })
				local vehicle = world.Vehicle.getOwnedVehicles(player)[1]
				expect(vehicle:GetAttribute(Names.Attr.VehicleFarmed)).toBe(1)
				expect(world.farmGetState(player).CurrentVehicleId).toBe(CAR1)
				expect(world.farmService().hasVehicleRight(player, CAR1)).toBe(true)
				-- 4) 파괴: 권리 소멸
				world.Vehicle.damage(vehicle, 1e9, { Kind = "Environment" })
				expect(world.farmInventory(player)).toEqual({ Vehicles = {}, Mods = {} })
				expect({ world.summonVehicle(player, CAR1) }).toEqual({ false, "NotUnlocked" })
				-- 5) 새로 얻고 사망: 장부 정리
				world.advance(FarmCfg.Player.Cooldown)
				world.moveCharacter(model, world.nearHouse(HOUSE_B))
				world.setFarmRandom({ world.farmRandomFor(HEALTH) })
				world.triggerFarm(player, HOUSE_B)
				expect(world.farmService().getModCount(player, HEALTH)).toBe(1)
				model:FindFirstChildOfClass("Humanoid").Health = 0
				expect(world.farmInventory(player)).toEqual({ Vehicles = {}, Mods = {} })
				expect(world.farmGetState(player)).toBeNil() -- 죽은 사람에게는 응답하지 않는다
			end
		)
	end)

	t.describe("Farm.GetState: 접속 중인 살아 있는 민간인만·인자는 무시한다", function()
		t.test("민간인이 아니거나 살아 있지 않거나 접속이 아니면 nil", function()
			local world = newWorld()
			local soldier = world.addPlayer("S")
			world.addHuman(soldier, { faction = "Military", position = world.nearHouse(HOUSE_A) })
			expect(world.farmGetState(soldier)).toBeNil()
			local nobody = world.addPlayer("N")
			world.addCharacter(nobody, { position = world.nearHouse(HOUSE_A) })
			expect(world.farmGetState(nobody)).toBeNil()
			local monster = world.addPlayer("M")
			world.spawnMonster(monster, { monsterId = "Bio_Land_T1", position = world.nearHouse(HOUSE_A) })
			expect(world.farmGetState(monster)).toBeNil()
			local civilian = world.addCivilianAt("C", HOUSE_A)
			expect(world.farmGetState(civilian)).never.toBeNil()
			world.setPhase(civilian, "Dead")
			expect(world.farmGetState(civilian)).toBeNil()
			world.setPhase(civilian, "Alive")
			world.removePlayer(civilian)
			expect(world.farmGetState(civilian)).toBeNil()
		end)

		t.test(
			"응답은 { Seq, Vehicles, Mods, CooldownEndsAt, CurrentVehicleId } 모양이고 인자를 줘도 같다",
			function()
				local world = newWorld()
				local player = world.addCivilianAt("A", HOUSE_A)
				world.grantFarm(player, "Vehicle", CAR1)
				world.grantFarm(player, "Mod", HEALTH)
				local plain = world.farmGetState(player)
				local forged = world.farmGetState(player, { Vehicles = { Civ_Vehicle_2 = 9 } }, "Civ_Vehicle_2", 12345)
				expect(plain.Vehicles).toEqual({ [CAR1] = 1 })
				expect(plain.Mods).toEqual({ [HEALTH] = 1 })
				expect(forged.Vehicles).toEqual(plain.Vehicles)
				expect(forged.Mods).toEqual(plain.Mods)
				expect(forged.CooldownEndsAt).toBe(plain.CooldownEndsAt)
				expect(type(plain.Seq)).toBe("number")
				local keys = 0
				for _ in plain do
					keys += 1
				end
				expect(keys).toBe(4) -- CurrentVehicleId 는 차량이 없으면 nil 이라 키가 없다
				expect(world.farmInventory(player).Vehicles).toEqual({ [CAR1] = 1 }) -- 조회는 장부를 바꾸지 않는다
			end
		)

		t.test("Seq 는 서버 전역 단조 증가다(Farm.State 푸시와 같은 카운터)", function()
			local world = newWorld()
			local a = world.addCivilianAt("A", HOUSE_A)
			local b = world.addCivilianAt("B", HOUSE_B)
			world.grantFarm(a, "Mod", HEALTH) -- 푸시 1
			local first = world.farmGetState(a).Seq
			world.grantFarm(b, "Mod", HEALTH) -- 다른 사람의 푸시도 같은 카운터
			local second = world.farmGetState(a).Seq
			expect(second).toBeGreaterThan(first)
			expect(world.farmStatesTo(a)[1].Seq).toBeLessThan(first)
			expect(world.farmStatesTo(b)[1].Seq).toBeGreaterThan(first)
			expect(world.farmStatesTo(b)[1].Seq).toBeLessThan(second)
		end)

		t.test(
			"호출 제한(Config.Net 1/초·연타 3): 한 번에 너무 많이 부르면 응답이 없다",
			function()
				local world = newWorld()
				local player = world.addCivilianAt("A", HOUSE_A)
				local limit = world.Config.Net.RateLimitOverrides["Farm.GetState"]
				for _ = 1, limit.Burst do
					expect(world.farmGetState(player)).never.toBeNil()
				end
				expect(world.farmGetState(player)).toBeNil()
				world.advance(1 / limit.PerSecond)
				expect(world.farmGetState(player)).never.toBeNil()
			end
		)
	end)

	t.describe("서버 권한: 클라이언트가 보내는 값은 어떤 결과도 정하지 못한다", function()
		t.test(
			"Farm.State·Farm.Result 는 서버→클라이언트 전용이다(클라이언트가 쏴도 서버는 듣지 않는다)",
			function()
				local world = newWorld()
				local player = world.addCivilianAt("A", HOUSE_A)
				for _, remote in { Names.Remote.FarmState, Names.Remote.FarmResult } do
					expect(world.remote(remote)).never.toBeNil()
					world.fireEvent(
						player,
						remote,
						{ Seq = 99, Vehicles = { [CAR1] = 3 }, Mods = {}, CooldownEndsAt = 0 }
					)
				end
				expect(world.farmInventory(player)).toEqual({ Vehicles = {}, Mods = {} })
				expect(world.farmCounters().Interactions).toBe(0)
			end
		)

		t.test(
			"파밍 지점 상호작용은 리모트가 아니다(Triggered 서버 이벤트뿐 — 새 리모트는 Farm.GetState 하나)",
			function()
				local world = newWorld()
				local remotes = {}
				for _, name in { "Farm.GetState", "Farm.State", "Farm.Result" } do
					if world.remote(name) ~= nil then
						table.insert(remotes, name)
					end
				end
				expect(#remotes).toBe(3)
				expect(world.remote("Farm.Trigger")).toBeNil()
				expect(world.remote("Farm.Interact")).toBeNil()
			end
		)

		t.test(
			"소환은 itemId 만 받는다: 해금·권리·위치는 서버가 정하고 남는 인자는 무시된다",
			function()
				local world = newWorld()
				local player = world.addCivilianAt("A", HOUSE_A)
				world.moveCharacter(
					player.Character,
					Vector3.new(0, world.farmGroundY() + FarmCfg.Summon.RootToFoot, 0)
				)
				expect({ world.summonVehicle(player, CAR1, true, Vector3.new(500, 0, 500)) }).toEqual({
					false,
					"NotUnlocked",
				})
				world.grantFarm(player, "Vehicle", CAR1)
				expect({ world.summonVehicle(player, CAR1, "Unlocked", 9) }).toEqual({ true, "Ok" })
				local vehicle = world.Vehicle.getOwnedVehicles(player)[1]
				expect(vehicle:GetAttribute(Names.Attr.VehicleFarmed)).toBe(1) -- 클라이언트의 "Unlocked" 주장은 소용없다: 서버가 장부로 정했다
				expect((vehicle:GetPivot().Position - Vector3.new(0, world.farmGroundY(), 0)).Magnitude).toBeLessThan(
					40
				)
			end
		)
	end)

	t.describe(
		"정적 규칙(소스 텍스트): FarmService 는 영속 저장·이중 정리·대기를 하지 않는다",
		function()
			local FARM = "src/server/Services/FarmService.luau"
			local SITES = "src/server/Farm/FarmSites.luau"
			local PLACEMENT = "src/server/Farm/FarmPlacement.luau"

			t.test(
				"DataService·DataStore 를 쓰지 않는다(파밍품 영속 저장 안 함, 프로필 스키마 불변)",
				function()
					local source = readSource(FARM)
					for _, token in { "DataService", "DataStore", "UpdateAsync", "mutate", "Profile" } do
						expect(string.find(source, token, 1, true)).toBeNil()
					end
				end
			)

			t.test(
				"무기 정리는 4단계 WeaponService 가 한다: clearFarmed 를 부르지 않는다(이중 정리 금지)",
				function()
					expect(string.find(readSource(FARM), "clearFarmed", 1, true)).toBeNil()
					expect(string.find(readSource("src/server/Services/VehicleService.luau"), "clearFarmed", 1, true)).toBeNil()
				end
			)

			t.test(
				"서버 소스에 대기 호출이 없다(Init 이 멈추지 않는다: wait·WaitForChild 는 모듈 로드 줄뿐)",
				function()
					for _, path in { FARM, SITES, PLACEMENT } do
						local source = readSource(path)
						expect(string.find(source, "task.wait", 1, true)).toBeNil()
						expect(string.find(source, ":Wait()", 1, true)).toBeNil()
						expect(string.find(source, "%f[%w_]wait%(")).toBeNil()
						expect(string.find(source, "task.delay", 1, true)).toBeNil() -- Heartbeat 누적기 하나만 쓴다
					end
					local init = string.match(readSource(FARM), "function FarmService%.Init.-\nend\n")
					expect(init).never.toBeNil()
					expect(string.find(init, "WaitForChild", 1, true)).toBeNil()
				end
			)

			t.test("Heartbeat 연결은 FarmService 하나뿐이다(재충전 누적기)", function()
				local source = readSource(FARM)
				local count = 0
				for _ in string.gmatch(source, "Heartbeat:Connect") do
					count += 1
				end
				expect(count).toBe(1)
			end)

			t.test(
				"민간 소환 배치 도우미는 VehicleService 만 읽는다(서비스끼리 require 금지: FarmService 는 읽지 않는다)",
				function()
					expect(string.find(readSource(FARM), "FarmPlacement", 1, true)).toBeNil()
					expect(string.find(readSource("src/server/Services/VehicleService.luau"), "FarmPlacement", 1, true)).never.toBeNil()
					expect(string.find(readSource("src/server/Services/VehicleService.luau"), "FarmService", 1, true)).never.toBeNil() -- ctx.Services 로 꺼낸다
					expect(
						string.find(readSource("src/server/Services/VehicleService.luau"), 'require%(.-"FarmService"')
					).toBeNil()
				end
			)
		end
	)
end
