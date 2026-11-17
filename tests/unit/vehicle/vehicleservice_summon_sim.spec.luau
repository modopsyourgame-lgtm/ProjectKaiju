--!nonstrict
-- VehicleService 소환 시뮬레이션 스펙(실제 VehicleService·VehicleBody·FactionService 소스를 ServiceWorld 의 가짜 세계에서 실행, D-020). 계약: docs/stages/stage-6a.md §3.6 summon·§6·§9.2.
-- 사양 문장: "소환 규칙: 플레이어마다 가장 최근에 소환한 차량 1대만 남고 이전 소환 차량은 디스폰된다. 예외로 항공모함은 이 규칙으로 사라지지 않는다(플레이어당 항모 1척, 새 항모를 소환하면 이전 항모만 교체)."
--   "맵에 기본 스폰된 차량은 소환 규칙과 무관하다." / "지상 차량과 항공기는 기지에서, 함선은 해군기지 앞바다에서 소환한다." / "서버 권한: 소환은 서버에서만 확정한다."
-- 순수 검증 순서·경계는 vehiclerules_summon.spec. 여기서는 "연결부가 규칙을 어떤 서버 사실로 부르고 결과를 어떻게 적용하는가"를 본다.
return function(t)
	local ServiceWorld = require("../../support/ServiceWorld")
	local VehicleWorld = require("../../support/VehicleWorld")
	local MapWorld = require("../../support/MapWorld")
	local Vector3, CFrame = MapWorld.Vector3, MapWorld.CFrame
	local expect = t.expect

	local NEAR_SM01 = Vector3.new(100, 21, 120) -- BaseA/SM01 (100,130) 지상 패드까지 10, SM02 (130,130, Yaw 90)까지 약 31.6
	local SM01_XZ = { 100, 130 }
	local SM02_XZ = { 130, 130 }
	local BASE_B = Vector3.new(-100, 21, -120) -- BaseB 는 지상 패드가 하나(-100,-130, Yaw 180)

	-- vehicleMutate(section) 로 Config.Vehicle 을 바꾼다. 기본 차량 스폰은 끈다(defaults = true 면 켠다).
	local function newWorld(vehicleMutate, defaults)
		local world = ServiceWorld.new({
			services = { "FactionService", "RelationService", "VehicleService" },
			vehicle = true,
			config = {
				Debug = function(section)
					section.Vehicle.SkipDefaultVehicles = not defaults
				end,
				Vehicle = function(section)
					if vehicleMutate ~= nil then
						vehicleMutate(section)
					end
				end,
			},
		})
		expect(world.init()).toBeNil()
		world.start()
		world.Vehicle = world.Services.VehicleService
		world.cfg = world.Config.Vehicle
		return world
	end

	local function addSoldier(world, name, position, faction)
		local player = world.addPlayer(name)
		local model = world.addHuman(player, { faction = faction or "Military", position = position or NEAR_SM01 })
		return player, model
	end

	local function noCooldown(section)
		section.Summon.Cooldown = 0
	end

	-- 리모트(Vehicle.Summon)와 같은 서비스 함수. 리모트는 호출 제한(1/초, 연타 3)이 있어 같은 시각에 여러 번 부르는 시험은 직접 부른다.
	local function summon(world, player, itemId)
		return world.Vehicle.summon(player, itemId)
	end

	local function pivotOf(vehicle)
		return vehicle:GetPivot().Position
	end

	t.test(
		"소환 성공에만 비용을 차감하고 부족한 잔액으로는 모델을 만들지 않는다",
		function()
			local world = newWorld(noCooldown)
			local player = addSoldier(world, "A")
			local id = "Mil_Tank_T1"
			local fee = world.Config.Shop.Prices[id] * world.cfg.Summon.CostFraction
			world.unlock(player, id)
			world.setSummonPoints(player, fee - 1)
			expect({ summon(world, player, id) }).toEqual({ false, "NotEnoughPoints" })
			expect(#world.vehicleCreateCalls).toBe(0)
			world.setSummonPoints(player, fee)
			world.failVehicleCreate(true)
			expect({ summon(world, player, id) }).toEqual({ false, "Failed" })
			expect(world.getSummonPoints(player)).toBe(fee)
			world.failVehicleCreate(false)
			expect({ summon(world, player, id) }).toEqual({ true, "Ok" })
			expect(world.getSummonPoints(player)).toBe(0)
			expect({ summon(world, player, id) }).toEqual({ false, "NotEnoughPoints" })
			expect(#world.Vehicle.getOwnedVehicles(player)).toBe(1)
		end
	)

	t.describe("소환 거절(서버가 서버 사실로 정한다)", function()
		t.test(
			"Disabled: 종류 스위치(EnabledClasses)를 끈 차량은 해금해도 거절된다(7a 부터 함선도 켜져 있어 설정을 끄고 확인)",
			function()
				local world = newWorld(function(section)
					section.Summon.EnabledClasses.Ship = false
				end)
				local player = addSoldier(world, "A")
				world.unlock(player, "Mil_Destroyer_T1")
				expect({ summon(world, player, "Mil_Destroyer_T1") }).toEqual({ false, "Disabled" })
				expect(#world.vehicles()).toBe(0)
			end
		)

		t.test(
			"규칙 코드마다 (false, 코드)이고 차량이 생기지 않으며 거절 카운터가 센다",
			function()
				local world = newWorld()
				local player = addSoldier(world, "A")
				world.unlock(player, "Mil_Tank_T1")
				world.unlock(player, "Mil_Fighter_T1")
				-- 순서: Invalid → Disabled → WrongFaction → … (각 코드를 하나씩 만드는 입력)
				for _, bad in { 123, "Nope", {}, true } do
					expect({ summon(world, player, bad) }).toEqual({ false, "Invalid" })
				end
				expect({ summon(world, player, nil) }).toEqual({ false, "Invalid" })
				expect({ summon(world, player, "Mil_Destroyer_T1") }).toEqual({ false, "NotUnlocked" }) -- 7a: 함선도 켜졌다(해금 전). 'Disabled' 는 종류 스위치를 끈 아래 시험이 본다
				expect({ summon(world, player, "Civ_Vehicle_1") }).toEqual({ false, "WrongFaction" }) -- 민간 차량은 6a 에서 소환 불가
				world.setPhase(player, "Dead")
				expect({ summon(world, player, "Mil_Tank_T1") }).toEqual({ false, "NotAlive" })
				world.setPhase(player, "Alive")
				world.setSpawnHeld(true)
				expect({ summon(world, player, "Mil_Tank_T1") }).toEqual({ false, "NotReady" })
				world.setSpawnHeld(false)
				world.lock(player, "Mil_Tank_T1")
				expect({ summon(world, player, "Mil_Tank_T1") }).toEqual({ false, "NotUnlocked" })
				expect(#world.vehicles()).toBe(0)
				local rejected = world.Vehicle.getCounters().SummonRejected
				expect(rejected.Invalid).toBe(5)
				for _, code in { "WrongFaction", "NotAlive", "NotReady" } do
					expect(rejected[code]).toBe(1)
				end
				expect(rejected.NotUnlocked).toBe(2) -- 7a: 해금 전 구축함 + 해금을 잠근 전차(Disabled 는 별도 시험)
				expect(world.Vehicle.getCounters().Summons).toBe(0)
			end
		)

		t.test("민간인·괴수 진영은 소환할 수 없다(WrongFaction)", function()
			local world = newWorld()
			local civilian = addSoldier(world, "C", nil, "Civilian")
			world.unlock(civilian, "Mil_Tank_T1")
			expect({ summon(world, civilian, "Mil_Tank_T1") }).toEqual({ false, "WrongFaction" })
			local monster = world.addPlayer("M")
			world.spawnMonster(monster, { monsterId = "Bio_Land_T1", position = NEAR_SM01 })
			world.unlock(monster, "Mil_Tank_T1")
			expect({ summon(world, monster, "Mil_Tank_T1") }).toEqual({ false, "WrongFaction" })
		end)

		t.test(
			"해금 확인은 서버(ShopService.isUnlocked)가 한다: 클라이언트가 보낸 추가 인자는 소용없다",
			function()
				local world = newWorld()
				local player = addSoldier(world, "A")
				local asked = {}
				local shop = world.fakes.ShopService
				local baseIsUnlocked = shop.isUnlocked
				shop.isUnlocked = function(who, itemId)
					table.insert(asked, { who, itemId })
					return baseIsUnlocked(who, itemId)
				end
				expect({ world.summonVehicle(player, "Mil_Tank_T1", true, "Ok") }).toEqual({ false, "NotUnlocked" })
				expect(#asked).toBe(1)
				expect(asked[1][1]).toBe(player)
				expect(asked[1][2]).toBe("Mil_Tank_T1")
				world.unlock(player, "Mil_Tank_T1")
				expect({ world.summonVehicle(player, "Mil_Tank_T1") }).toEqual({ true, "Ok" }) -- 리모트 경로(호출 제한 안)
				expect(world.summonVehicle(player, "Mil_Tank_T1")).never.toBeNil()
				expect(world.summonVehicle(player, "Mil_Tank_T1")).toBeNil() -- 연타 한도(위 3번째 호출까지)(Net.RateLimitOverrides Vehicle.Summon)를 넘으면 응답 없음
			end
		)

		t.test("기지 패드가 범위 밖이면 NoPad, 패드가 모두 점유됐으면 PadBusy", function()
			local world = newWorld(noCooldown)
			local player = addSoldier(world, "A", Vector3.new(1000, 21, 1000))
			world.unlock(player, "Mil_Tank_T1")
			world.unlock(player, "Mil_MissileLauncher_T1")
			expect({ summon(world, player, "Mil_Tank_T1") }).toEqual({ false, "NoPad" })
			-- BaseB 는 지상 패드가 하나뿐: 첫 소환이 패드를 점유한다
			world.moveCharacter(player.Character, BASE_B)
			expect({ summon(world, player, "Mil_Tank_T1") }).toEqual({ true, "Ok" })
			expect({ summon(world, player, "Mil_MissileLauncher_T1") }).toEqual({ false, "PadBusy" })
			local other = addSoldier(world, "B", BASE_B)
			world.unlock(other, "Mil_Tank_T1")
			expect({ summon(world, other, "Mil_Tank_T1") }).toEqual({ false, "PadBusy" })
			expect(world.Vehicle.getCounters().SummonRejected.NoPad).toBe(1)
			expect(world.Vehicle.getCounters().SummonRejected.PadBusy).toBe(2)
		end)

		t.test(
			"서버 전체 차량 상한: 이전 차량을 대체하는 몫을 뺀 뒤 비교한다(LimitReached)",
			function()
				local world = newWorld(function(section)
					section.Summon.Cooldown = 0
					section.Summon.MaxTotalVehicles = 1
				end)
				local a = addSoldier(world, "A")
				local b = addSoldier(world, "B")
				world.unlock(a, "Mil_Tank_T1")
				world.unlock(b, "Mil_Tank_T1")
				expect({ summon(world, a, "Mil_Tank_T1") }).toEqual({ true, "Ok" })
				expect({ summon(world, b, "Mil_Tank_T1") }).toEqual({ false, "LimitReached" })
				-- 자기 이전 차량을 대체하는 소환은 상한에 걸리지 않는다
				expect({ summon(world, a, "Mil_Tank_T1") }).toEqual({ true, "Ok" })
				expect(#world.vehicles()).toBe(1)
			end
		)

		t.test("종류 상한은 서버에서 거부하며 같은 종류를 교체할 수 있다", function()
			local world = newWorld(function(section)
				section.Summon.Cooldown = 0
				section.Summon.MaxByCategory.Ground = 1
			end)
			local a, b = addSoldier(world, "A"), addSoldier(world, "B")
			world.unlock(a, "Mil_Tank_T1")
			world.unlock(b, "Mil_Tank_T1")
			expect({ summon(world, a, "Mil_Tank_T1") }).toEqual({ true, "Ok" })
			expect({ summon(world, b, "Mil_Tank_T1") }).toEqual({ false, "CategoryLimit" })
			expect({ summon(world, a, "Mil_Tank_T1") }).toEqual({ true, "Ok" })
			expect(#world.vehicles()).toBe(1)
		end)

		t.test(
			"쿨다운: 성공한 소환 뒤에만 시작하고 실패한 요청은 쿨다운을 쓰지 않는다",
			function()
				local world = newWorld()
				local player = addSoldier(world, "A")
				world.unlock(player, "Mil_Tank_T1")
				expect({ summon(world, player, "Nope") }).toEqual({ false, "Invalid" })
				expect({ summon(world, player, "Mil_Tank_T1") }).toEqual({ true, "Ok" })
				expect({ summon(world, player, "Mil_Tank_T1") }).toEqual({ false, "Cooldown" })
				world.step(world.cfg.Summon.Cooldown - 1)
				expect({ summon(world, player, "Mil_Tank_T1") }).toEqual({ false, "Cooldown" })
				world.step(1)
				expect({ summon(world, player, "Mil_Tank_T1") }).toEqual({ true, "Ok" })
			end
		)

		t.test(
			"모델 생성이 실패하면 (false, Failed)이고 쿨다운·차량·이전 차량에 영향이 없다",
			function()
				local world = newWorld(noCooldown)
				local player = addSoldier(world, "A")
				world.unlock(player, "Mil_Tank_T1")
				expect({ summon(world, player, "Mil_Tank_T1") }).toEqual({ true, "Ok" })
				local first = world.Vehicle.getOwnedVehicles(player)[1]
				world.failVehicleCreate(true)
				expect({ summon(world, player, "Mil_Tank_T1") }).toEqual({ false, "Failed" })
				expect(world.Vehicle.getOwnedVehicles(player)[1]).toBe(first)
				expect(world.isDestroyed(first)).toBe(false)
				world.failVehicleCreate(nil)
				expect({ summon(world, player, "Mil_Tank_T1") }).toEqual({ true, "Ok" }) -- 실패는 쿨다운을 쓰지 않았다
			end
		)

		t.test("맵 계획이 없으면 NotReady, 가짜 서비스가 없어도 오류 없이 거절한다", function()
			local world = newWorld()
			local player = addSoldier(world, "A")
			world.unlock(player, "Mil_Tank_T1")
			world.fakes.MapService.plan = nil
			expect({ summon(world, player, "Mil_Tank_T1") }).toEqual({ false, "NotReady" })
		end)
	end)

	t.describe("소환 성공: 패드 위에 차량이 생기고 소유가 등록된다", function()
		-- D-377 2단계 높이 지형: 기지는 높이가 다른 평탄지다(북부 구릉 64·서북 산지 176·나머지 8). 패드 윗면 = 패드 자리의 지면 높이 + 패드 두께라 소환 높이도 패드 자리의 지면을 따라야 한다.
		-- 평지 GroundY 로 놓으면 고지 기지에서는 차량이 땅속에 묻힌다.
		t.test(
			"높이 지형: 패드가 있는 평탄지의 높이만큼 차량이 높게 생긴다(묻히지도 뜨지도 않는다)",
			function()
				local function summonedY(heightAtPad)
					local world = newWorld()
					if heightAtPad ~= nil then
						world.fakes.MapService.setHeightField(function(x)
							return if x > 0 then heightAtPad else 8 -- BaseA(x > 0) 는 이 높이, BaseB(x < 0) 는 8
						end)
					end
					local player = addSoldier(world, "A")
					world.unlock(player, "Mil_Tank_T1")
					expect({ summon(world, player, "Mil_Tank_T1") }).toEqual({ true, "Ok" })
					return pivotOf(world.Vehicle.getOwnedVehicles(player)[1]).Y, world
				end
				local flatY, flatWorld = summonedY(nil)
				local plateauY = summonedY(176)
				expect(plateauY - flatY).toBeNear(176, 1e-6) -- 서북 기지 평탄지 높이만큼 위
				-- 바닥 접점 = 패드 윗면 + 여유(= 위의 평지 식과 같은 식에 지면 높이만 달라진다)
				local spec = flatWorld.load("Shared/Assets/Vehicles").Mil_Tank_T1
				local cfg = flatWorld.cfg
				local groundY = flatWorld.Config.Map.GroundY
				expect(plateauY).toBeNear(
					groundY + 176 + cfg.Summon.PadTopThickness + cfg.Summon.SpawnClearance + spec.Size[2] / 2,
					1e-6
				)
				-- 같은 세계에서도 패드마다 다르다: BaseB(x < 0) 패드는 8
				local world = newWorld()
				world.fakes.MapService.setHeightField(function(x)
					return if x > 0 then 176 else 8
				end)
				local player = addSoldier(world, "B", BASE_B)
				world.unlock(player, "Mil_Tank_T1")
				expect({ summon(world, player, "Mil_Tank_T1") }).toEqual({ true, "Ok" })
				expect(pivotOf(world.Vehicle.getOwnedVehicles(player)[1]).Y - flatY).toBeNear(8, 1e-6)
			end
		)

		t.test(
			"패드 중심·방향·높이(윗면 + 여유 + 바닥 오프셋), 태그·Attribute·프롬프트·좌석 잠금",
			function()
				local world = newWorld()
				local player = addSoldier(world, "A")
				world.unlock(player, "Mil_Tank_T1")
				expect({ summon(world, player, "Mil_Tank_T1") }).toEqual({ true, "Ok" })
				local vehicle = world.Vehicle.getOwnedVehicles(player)[1]
				local cfg = world.cfg
				local spec = world.load("Shared/Assets/Vehicles").Mil_Tank_T1
				local groundY = world.Config.Map.GroundY
				local bottomOffset = spec.Size[2] / 2 -- 몸체 중심 = 피벗, 좌석은 몸체 위로 나오지만 경계 상자 아랫면은 몸체 바닥
				local expectedY = groundY + cfg.Summon.PadTopThickness + cfg.Summon.SpawnClearance + bottomOffset
				local position = pivotOf(vehicle)
				expect(position.X).toBeNear(SM01_XZ[1], 1e-6)
				expect(position.Z).toBeNear(SM01_XZ[2], 1e-6)
				expect(position.Y).toBeNear(expectedY, 1e-6)
				expect(world.CollectionService:HasTag(vehicle, "Vehicle")).toBe(true)
				expect(vehicle.Parent.Name).toBe("Vehicles")
				expect(vehicle.Parent.Parent).toBe(world.workspace)
				expect(vehicle:GetAttribute("VehicleId")).toBe("Mil_Tank_T1")
				expect(vehicle:GetAttribute("VehicleMaxHealth")).toBe(cfg.Stats.Mil_Tank_T1.MaxHealth)
				expect(vehicle:GetAttribute("VehicleHealth")).toBe(cfg.Stats.Mil_Tank_T1.MaxHealth)
				expect(vehicle:GetAttribute("OwnerUserId")).toBe(player.UserId)
				expect(vehicle:GetAttribute("VehicleDefault")).toBeNil()
				expect(vehicle:GetAttribute("VehicleDriver")).toBeNil()
				expect(world.Vehicle.getOwner(vehicle)).toBe(player.UserId)
				-- Parent 는 마지막: 부모에 붙는 순간 이미 태그·Attribute·프롬프트가 다 있다
				local added = world.vehicleAdds[1]
				expect(added.Tagged).toBe(true)
				expect(added.Attrs.VehicleId).toBe("Mil_Tank_T1")
				expect(added.SeatCount).toBe(2)
				expect(added.PromptCount).toBe(0)
				for _, name in { "SeatDriver", "SeatP1" } do
					local seat = vehicle:FindFirstChild(name)
					expect(seat.Disabled).toBe(true) -- 접촉 앉기 차단
					expect(world.seatPrompt(seat)).toBeNil()
				end
				expect(vehicle:FindFirstChild("SeatDriver"):GetAttribute("VehicleSeatRole")).toBe("Driver")
				expect(vehicle:FindFirstChild("SeatP1"):GetAttribute("VehicleSeatRole")).toBe("Passenger")
				expect(world.networkOwnerOf(vehicle.PrimaryPart)).toBeNil() -- 서버 소유
			end
		)

		t.test(
			"방향 = 패드 Yaw(다른 패드가 더 가까우면 그 패드), 가장 가까운 자유 패드를 고른다",
			function()
				local world = newWorld(noCooldown)
				local player = addSoldier(world, "A", Vector3.new(125, 21, 125))
				world.unlock(player, "Mil_Tank_T1")
				world.unlock(player, "Mil_MissileLauncher_T1")
				expect({ summon(world, player, "Mil_Tank_T1") }).toEqual({ true, "Ok" })
				local first = world.Vehicle.getOwnedVehicles(player)[1]
				expect(pivotOf(first).X).toBeNear(SM02_XZ[1], 1e-6) -- 플레이어에 더 가까운 SM02
				local expectedLook = CFrame.Angles(0, math.rad(90), 0).LookVector
				local look = first:GetPivot().LookVector
				expect(look.X).toBeNear(expectedLook.X, 1e-6)
				expect(look.Z).toBeNear(expectedLook.Z, 1e-6)
				-- 두 번째 소환은 점유된 SM02 를 피해 SM01 로 간다(이전 차량은 소환 뒤에 디스폰)
				expect({ summon(world, player, "Mil_MissileLauncher_T1") }).toEqual({ true, "Ok" })
				local second = world.Vehicle.getOwnedVehicles(player)[1]
				expect(pivotOf(second).X).toBeNear(SM01_XZ[1], 1e-6)
			end
		)

		t.test("Summoned 시그널: (플레이어, 차량 Model, 차량 ID), 쿨다운·카운터 갱신", function()
			local world = newWorld()
			local player = addSoldier(world, "A")
			world.unlock(player, "Mil_Tank_T1")
			local fired = {}
			world.Vehicle.Summoned:Connect(function(...)
				table.insert(fired, { ... })
			end)
			summon(world, player, "Mil_Tank_T1")
			expect(#fired).toBe(1)
			expect(fired[1][1]).toBe(player)
			expect(fired[1][2]).toBe(world.Vehicle.getOwnedVehicles(player)[1])
			expect(fired[1][3]).toBe("Mil_Tank_T1")
			expect(world.Vehicle.getCounters().Summons).toBe(1)
			expect(world.Vehicle.getCounters().Live).toBe(1)
		end)

		t.test(
			"summonForTest 는 검증·패드·쿨다운 없이 만들고 이전 차량 디스폰·Summoned 가 없다",
			function()
				local world = newWorld()
				local player = addSoldier(world, "A")
				world.unlock(player, "Mil_Tank_T1")
				summon(world, player, "Mil_Tank_T1")
				local first = world.Vehicle.getOwnedVehicles(player)[1]
				local fired = 0
				world.Vehicle.Summoned:Connect(function()
					fired += 1
				end)
				local made = world.Vehicle.summonForTest("Mil_Tank_T1", CFrame.new(0, 30, 0), { Owner = player })
				expect(made:GetAttribute("OwnerUserId")).toBe(player.UserId)
				expect(pivotOf(made).Y).toBeNear(30, 1e-6)
				expect(world.isDestroyed(first)).toBe(false)
				expect(fired).toBe(0)
				local plain = world.Vehicle.summonForTest("Civ_Vehicle_1", CFrame.new(0, 30, 50))
				expect(world.Vehicle.getOwner(plain)).toBeNil()
				expect(plain:GetAttribute("VehicleDefault")).toBeNil()
				expect(
					world.Vehicle
						.summonForTest("Civ_Vehicle_2", CFrame.new(0, 30, 80), { Default = true })
						:GetAttribute("VehicleDefault")
				).toBe(true)
			end
		)
	end)

	t.describe("소환 규칙: 가장 최근 1대만 남는다(항공모함은 예외)", function()
		t.test(
			"두 번째 소환이 첫 차량을 디스폰한다(Despawned Resummon, 탑승자는 내려놓는다)",
			function()
				local world = newWorld(noCooldown)
				local player = addSoldier(world, "A")
				world.unlock(player, "Mil_Tank_T1")
				world.unlock(player, "Mil_MissileLauncher_T1")
				summon(world, player, "Mil_Tank_T1")
				local first = world.Vehicle.getOwnedVehicles(player)[1]
				world.triggerSeat(player, first:FindFirstChild("SeatDriver"))
				expect(world.seatOf(player)).never.toBeNil()
				local despawned, exited = {}, {}
				world.Vehicle.Despawned:Connect(function(...)
					table.insert(despawned, { ... })
				end)
				world.Vehicle.Exited:Connect(function(...)
					table.insert(exited, { ... })
				end)
				expect({ summon(world, player, "Mil_MissileLauncher_T1") }).toEqual({ true, "Ok" })
				local owned = world.Vehicle.getOwnedVehicles(player)
				expect(#owned).toBe(1)
				expect(owned[1]:GetAttribute("VehicleId")).toBe("Mil_MissileLauncher_T1")
				expect(world.isDestroyed(first)).toBe(true)
				expect(world.Vehicle.isVehicle(first)).toBe(false)
				expect(#despawned).toBe(1)
				expect(despawned[1][1]).toBe(first)
				expect(despawned[1][2]).toBe(player.UserId)
				expect(despawned[1][3]).toBe("Resummon")
				expect(world.seatOf(player)).toBeNil()
				expect(exited[1][4]).toBe("Despawn")
				expect(world.Vehicle.getCounters().Despawns.Resummon).toBe(1)
				expect(#world.vehicles()).toBe(1)
			end
		)

		t.test("다른 플레이어의 차량은 건드리지 않는다", function()
			local world = newWorld(noCooldown)
			world.fakes.MapService.setSummonPads("BaseA", {
				VehicleWorld.pad("BaseA/SM01", "Ground", 100, 130, 0),
				VehicleWorld.pad("BaseA/SM02", "Ground", 130, 130, 90),
				VehicleWorld.pad("BaseA/SM04", "Ground", 70, 130, 0),
			})
			local a = addSoldier(world, "A")
			local b = addSoldier(world, "B", Vector3.new(130, 21, 120))
			world.unlock(a, "Mil_Tank_T1")
			world.unlock(b, "Mil_Tank_T1")
			summon(world, a, "Mil_Tank_T1")
			summon(world, b, "Mil_Tank_T1")
			local aCar, bCar = world.Vehicle.getOwnedVehicles(a)[1], world.Vehicle.getOwnedVehicles(b)[1]
			expect(aCar).never.toBe(bCar)
			summon(world, a, "Mil_Tank_T1")
			expect(world.isDestroyed(aCar)).toBe(true)
			expect(world.isDestroyed(bCar)).toBe(false)
			expect(#world.vehicles()).toBe(2)
		end)

		t.test(
			"항공모함은 이 규칙으로 사라지지 않고, 새 항모를 소환하면 이전 항모만 교체된다",
			function()
				local world = newWorld(function(section)
					section.Summon.Cooldown = 0
					section.Summon.EnabledClasses.Ship = true
				end)
				local base = world.fakes.MapService
				base.setSummonPads("BaseA", {
					VehicleWorld.pad("BaseA/SM01", "Ground", 100, 130, 0),
					VehicleWorld.pad("BaseA/SM02", "Ground", 130, 130, 0),
					VehicleWorld.pad("BaseA/SH01", "Ship", 100, 90, 270),
					VehicleWorld.pad("BaseA/SH02", "Ship", 100, 50, 270),
				})
				local player = addSoldier(world, "A")
				for _, id in { "Mil_Carrier_T1", "Mil_Tank_T1", "Mil_MissileLauncher_T1" } do
					world.unlock(player, id)
				end
				expect({ summon(world, player, "Mil_Carrier_T1") }).toEqual({ true, "Ok" })
				local carrier = world.Vehicle.getOwnedVehicles(player)[1]
				expect({ summon(world, player, "Mil_Tank_T1") }).toEqual({ true, "Ok" })
				expect(world.isDestroyed(carrier)).toBe(false) -- 일반 차량 소환이 항모를 지우지 않는다
				local tank = world.Vehicle.getOwnedVehicles(player)[2]
				expect({ summon(world, player, "Mil_MissileLauncher_T1") }).toEqual({ true, "Ok" })
				expect(world.isDestroyed(tank)).toBe(true) -- 일반 차량끼리는 교체
				expect(world.isDestroyed(carrier)).toBe(false)
				-- 새 항모: 이전 항모만 교체(점유된 SH01 대신 SH02 에 생긴다)
				expect({ summon(world, player, "Mil_Carrier_T1") }).toEqual({ true, "Ok" })
				expect(world.isDestroyed(carrier)).toBe(true)
				local owned = world.Vehicle.getOwnedVehicles(player)
				expect(#owned).toBe(2) -- 새 항모 + 발사기
				local ids = { owned[1]:GetAttribute("VehicleId"), owned[2]:GetAttribute("VehicleId") }
				table.sort(ids)
				expect(ids).toEqual({ "Mil_Carrier_T1", "Mil_MissileLauncher_T1" })
			end
		)

		t.test(
			"맵 기본 차량은 소환 규칙과 무관하다(소환이 지우지 않고 소유자도 없다)",
			function()
				local world = newWorld(noCooldown, true)
				local player = addSoldier(world, "A")
				world.unlock(player, "Mil_Tank_T1")
				world.step(0)
				local defaultsBefore = world.Vehicle.getCounters().Defaults
				expect(defaultsBefore).toBeGreaterThan(0)
				local defaultCars = {}
				for _, vehicle in world.vehicles() do
					expect(vehicle:GetAttribute("VehicleDefault")).toBe(true)
					expect(world.Vehicle.getOwner(vehicle)).toBeNil()
					table.insert(defaultCars, vehicle)
				end
				summon(world, player, "Mil_Tank_T1")
				summon(world, player, "Mil_Tank_T1")
				for _, vehicle in defaultCars do
					expect(world.isDestroyed(vehicle)).toBe(false)
				end
				expect(#world.vehicles()).toBe(defaultsBefore + 1)
				expect(#world.Vehicle.getOwnedVehicles(player)).toBe(1)
			end
		)
	end)

	t.describe("Vehicle.GetState 스냅샷(소환 창용)", function()
		t.test("접속·군대·살아 있음이 아니면 nil", function()
			local world = newWorld()
			local soldier = addSoldier(world, "A")
			local civilian = addSoldier(world, "C", nil, "Civilian")
			expect(world.vehicleState(soldier)).never.toBeNil()
			expect(world.vehicleState(civilian)).toBeNil()
			world.setPhase(soldier, "Dead")
			expect(world.vehicleState(soldier)).toBeNil()
			expect(world.vehicleState(world.addPlayer("Nobody"))).toBeNil()
		end)

		t.test("패드 종류별 상태·쿨다운 종료 시각·현재 차량·단조 증가하는 Seq", function()
			local world = newWorld()
			local player = addSoldier(world, "A", BASE_B)
			world.unlock(player, "Mil_Tank_T1")
			local first = world.vehicleState(player)
			expect(first.Pads).toEqual({ Ground = "Ready", Air = "NoPad", Ship = "NoPad" })
			expect(first.CooldownEndsAt).toBe(0)
			expect(first.CurrentVehicleId).toBeNil()
			local now = world.serverTime
			summon(world, player, "Mil_Tank_T1")
			local second = world.vehicleState(player)
			expect(second.Pads.Ground).toBe("Busy") -- BaseB 의 유일한 지상 패드를 내 차량이 점유
			expect(second.CooldownEndsAt).toBeNear(now + world.cfg.Summon.Cooldown, 1e-6)
			expect(second.CurrentVehicleId).toBe("Mil_Tank_T1")
			expect(second.Seq).toBeGreaterThan(first.Seq)
			world.step(world.cfg.Summon.Cooldown)
			expect(world.vehicleState(player).CooldownEndsAt).toBe(0)
		end)
	end)
end
