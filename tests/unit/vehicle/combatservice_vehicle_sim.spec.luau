--!nonstrict
-- CombatService 차량 확장 시뮬레이션 스펙(실제 CombatService·VehicleService·WeaponService 소스를 가짜 세계에서 실행, D-020). 계약: docs/stages/stage-6a.md §3.7, D-134·D-135·D-137.
-- 사양 문장: "서버 권한: 데미지는 서버에서만 확정한다." / 차량 피해자 = 운전자 우선, 없으면 소유자, 없으면 진영만으로 4단계 피아 규칙(DamageRules.decide)을 탄다.
--   소총 Bullet 은 차량에 매우 낮고, Heavy·Explosion 은 1.0, 괴수 Melee 는 중간. 차량 피해에는 포인트·킬 크레딧이 없다. 사격 레이가 차량 파트에 맞으면 차량 Model 이 피해자이고,
--   데미지 불가 차량(본인 소유·같은 클랜 운전자·잔해)은 탄이 통과한다. 탑승 중에는 소지품 무기 사격이 거절된다(Seated).
return function(t)
	local ServiceWorld = require("../../support/ServiceWorld")
	local MapWorld = require("../../support/MapWorld")
	local Vector3, CFrame = MapWorld.Vector3, MapWorld.CFrame
	local expect = t.expect

	local FORWARD = Vector3.new(0, 0, -1)
	local SHOOTER_AT = Vector3.new(0, 5, 0)

	local function newWorld(services, militaryWindows)
		local world = ServiceWorld.new({
			services = services or {
				"FactionService",
				"RelationService",
				"WeaponService",
				"CombatService",
				"VehicleService",
			},
			vehicle = true,
			config = {
				Vehicle = function(section)
					if militaryWindows then
						section.Windows.Military = true
					end
				end,
				Weapons = function(section)
					for _, cfg in section do
						cfg.Spread, cfg.MovingSpreadAdd, cfg.SpreadPerShot, cfg.MaxSpread = 0, 0, 0, 0
					end
				end,
				Debug = function(section)
					section.Vehicle.SkipDefaultVehicles = true
				end,
			},
		})
		expect(world.init()).toBeNil()
		world.Combat = world.Services.CombatService
		world.Vehicle = world.Services.VehicleService
		world.cfg = world.Config.Vehicle
		world.seq = 0
		world.damaged, world.killed = {}, {}
		if world.Combat ~= nil then
			world.Combat.Damaged:Connect(function(attacker, victim, amount, effective, kind, info)
				table.insert(world.damaged, { attacker, victim, amount, effective, kind, info })
			end)
			world.Combat.Killed:Connect(function(killer, victim, kind)
				table.insert(world.killed, { killer, victim, kind })
			end)
		end
		return world
	end

	local function addPerson(world, name, faction, position)
		local player = world.addPlayer(name)
		local model, humanoid =
			world.addHuman(player, { faction = faction or "Military", position = position or SHOOTER_AT })
		return player, model, humanoid
	end

	-- 군대 사격자(원점 (0,5,0)). 장착 대기는 끝난 상태
	local function newScene(services, militaryWindows)
		local world = newWorld(services, militaryWindows)
		local shooter, model = addPerson(world, "Shooter")
		world.advance(1)
		return world, shooter, model
	end

	local function shoot(world, shooter)
		world.seq += 1
		world.advance(2)
		world.fireEvent(shooter, "Combat.Fire", 1, FORWARD, world.serverTime, world.seq)
	end

	local function health(vehicle)
		return vehicle:GetAttribute("VehicleHealth")
	end

	local function seatOf(vehicle, name)
		return vehicle:FindFirstChild(name)
	end

	-- 사격자 정면 15 studs 앞에 민간 차량(몸통 높이가 눈높이를 덮는다)
	local function civCarAhead(world, z, opts)
		return world.Vehicle.summonForTest("Civ_Vehicle_1", CFrame.new(Vector3.new(0, 6, z or -15)), opts)
	end

	t.describe("applyDamage 차량 분기: 종류별 배율", function()
		t.test("비장갑 차량은 총기 기본 배율을 적용하고 Heavy·Explosion 은 1.0이다", function()
			local world, shooter = newScene()
			local expectedMultiplier = {
				Bullet = world.cfg.DamageMultiplier.Bullet,
				Heavy = 1,
				Explosion = 1,
				Melee = world.cfg.DamageMultiplier.Melee,
			}
			for kind, multiplier in expectedMultiplier do
				local vehicle = civCarAhead(world)
				local before = health(vehicle)
				local result =
					world.Combat.applyDamage({ Attacker = shooter, Victim = vehicle, Amount = 100, Kind = kind })
				expect(result.Applied).toBe(true)
				expect(result.Code).toBe("Ok")
				expect(result.Effective).toBeNear(100 * multiplier, 1e-6)
				expect(result.Killed).toBe(false)
				expect(before - health(vehicle)).toBeNear(100 * multiplier, 1e-6)
				world.Vehicle.despawn(vehicle)
			end
		end)

		t.test(
			"Damaged 시그널의 victim 은 차량 Model, Killed 는 파괴 때 한 번(killer = 공격자)",
			function()
				local world, shooter = newScene()
				local vehicle = civCarAhead(world)
				local max = health(vehicle)
				world.Combat.applyDamage({
					Attacker = shooter,
					Victim = vehicle,
					Amount = 50,
					Kind = "Heavy",
					Source = "Test",
					HitPos = Vector3.new(1, 2, 3),
				})
				expect(#world.damaged).toBe(1)
				local event = world.damaged[1]
				expect(event[1]).toBe(shooter)
				expect(event[2]).toBe(vehicle)
				expect(event[3]).toBe(50)
				expect(event[4]).toBe(50)
				expect(event[5]).toBe("Heavy")
				expect(event[6].Source).toBe("Test")
				expect(event[6].Headshot).toBe(false)
				expect(#world.killed).toBe(0)
				local result =
					world.Combat.applyDamage({ Attacker = shooter, Victim = vehicle, Amount = max, Kind = "Heavy" })
				expect(result.Killed).toBe(true)
				expect(result.Effective).toBe(max - 50)
				expect(#world.killed).toBe(1)
				expect(world.killed[1][1]).toBe(shooter)
				expect(world.killed[1][2]).toBe(vehicle)
				expect(world.killed[1][3]).toBe("Heavy")
				expect(world.Combat.getStats().Kills).toBe(0) -- 킬 크레딧·Humanoid 사망 집계는 차량에 없다
				-- 이미 파괴된 차량은 VictimDead
				local again =
					world.Combat.applyDamage({ Attacker = shooter, Victim = vehicle, Amount = 10, Kind = "Heavy" })
				expect(again.Applied).toBe(false)
				expect(again.Code).toBe("VictimDead")
			end
		)

		t.test("포인트·킬 크레딧을 기록하지 않는다(PointsService 호출 없음)", function()
			local world, shooter = newScene()
			local vehicle = civCarAhead(world)
			world.Combat.applyDamage({ Attacker = shooter, Victim = vehicle, Amount = 1e9, Kind = "Heavy" })
			expect(#world.fakes.PointsService.calls).toBe(0)
			expect(#world.killed).toBe(1)
		end)

		t.test(
			"Amount 정리: 음수·0·NaN 은 NoEffect, 너무 큰 값은 MaxDamagePerRequest 로 자른다",
			function()
				local world, shooter = newScene()
				local vehicle = civCarAhead(world)
				for _, bad in { -5, 0, 0 / 0 } do
					local result =
						world.Combat.applyDamage({ Attacker = shooter, Victim = vehicle, Amount = bad, Kind = "Heavy" })
					expect(result.Applied).toBe(false)
					expect(result.Code).toBe("NoEffect")
				end
				local capped =
					world.Combat.applyDamage({ Attacker = shooter, Victim = vehicle, Amount = 1e9, Kind = "Heavy" })
				expect(capped.Effective).toBe(
					math.min(world.Config.Combat.MaxDamagePerRequest, health(vehicle) + capped.Effective)
				)
			end
		)
	end)

	t.describe("applyDamage 차량 분기: 피아(운전자 우선 → 소유자 → 진영)", function()
		local function sameClan(world, value)
			world.Services.RelationService.setClanResolver(function()
				return value
			end)
		end

		t.test(
			"운전자가 있으면 운전자와의 관계로 판정한다: 같은 클랜 운전자 차량은 데미지 없음, 적 진영이면 들어간다",
			function()
				local world, shooter = newScene()
				local driver = addPerson(world, "Driver", "Military", Vector3.new(50, 24.5, 50))
				local vehicle = world.Vehicle.summonForTest("Mil_Tank_T1", CFrame.new(Vector3.new(50, 22, 50)))
				world.triggerSeat(driver, seatOf(vehicle, "SeatDriver"))
				sameClan(world, true)
				local blocked =
					world.Combat.applyDamage({ Attacker = shooter, Victim = vehicle, Amount = 100, Kind = "Heavy" })
				expect(blocked.Applied).toBe(false)
				expect(blocked.Code).toBe("NotAllowed")
				local max = world.cfg.Stats.Mil_Tank_T1.MaxHealth
				expect(health(vehicle)).toBe(max)
				sameClan(world, false)
				local hit =
					world.Combat.applyDamage({ Attacker = shooter, Victim = vehicle, Amount = 100, Kind = "Heavy" })
				expect(hit.Applied).toBe(true)
				expect(health(vehicle)).toBe(max - 100)
				-- 괴수는 클랜과 무관하게 인간 운전자 차량을 때릴 수 있다
				sameClan(world, true)
				local monster = world.addPlayer("Monster")
				world.spawnMonster(monster, { monsterId = "Bio_Land_T1", position = Vector3.new(0, 20, 0) })
				local bite =
					world.Combat.applyDamage({ Attacker = monster, Victim = vehicle, Amount = 100, Kind = "Melee" })
				expect(bite.Applied).toBe(true)
			end
		)

		t.test(
			"운전자가 없으면 소유자와의 관계, 둘 다 없으면 공격자 진영만으로 판정한다",
			function()
				local world, shooter = newScene()
				local owner = addPerson(world, "Owner", "Military", Vector3.new(80, 5, 0))
				local owned =
					world.Vehicle.summonForTest("Mil_Tank_T1", CFrame.new(Vector3.new(50, 22, 50)), { Owner = owner })
				sameClan(world, true)
				expect(
					world.Combat.applyDamage({ Attacker = shooter, Victim = owned, Amount = 100, Kind = "Heavy" }).Code
				).toBe("NotAllowed")
				sameClan(world, false)
				expect(
					world.Combat.applyDamage({ Attacker = shooter, Victim = owned, Amount = 100, Kind = "Heavy" }).Applied
				).toBe(true)
				-- 소유자도 운전자도 없는 차량(맵 기본): 진영 표만(군대 → 민간 가능, 같은 클랜 개념 없음)
				sameClan(world, true)
				local plain = civCarAhead(world)
				expect(
					world.Combat.applyDamage({ Attacker = shooter, Victim = plain, Amount = 100, Kind = "Heavy" }).Applied
				).toBe(true)
			end
		)

		t.test(
			"공격자가 플레이어가 아니어도 AttackerFaction 으로 판정한다(6b 포탑·8단계 방공 훅)",
			function()
				local world = newScene()
				local vehicle = civCarAhead(world)
				local result = world.Combat.applyDamage({
					AttackerFaction = "Monster",
					Victim = vehicle,
					Amount = 100,
					Kind = "Heavy",
				})
				expect(result.Applied).toBe(true)
				-- 공격자도 진영도 없는 Bullet 은 NoAttacker, Environment 는 허용
				expect(world.Combat.applyDamage({ Victim = vehicle, Amount = 100, Kind = "Bullet" }).Code).toBe(
					"NoAttacker"
				)
				expect(world.Combat.applyDamage({ Victim = vehicle, Amount = 100, Kind = "Environment" }).Applied).toBe(
					true
				)
			end
		)

		t.test("자해: 본인이 운전하는 차량에 Bullet 은 SelfBlocked, Explosion 은 들어간다", function()
			local world, shooter = newScene()
			local vehicle = world.Vehicle.summonForTest("Civ_Vehicle_1", CFrame.new(Vector3.new(0, 6, 0)))
			world.moveCharacter(shooter.Character, seatOf(vehicle, "SeatDriver").Position)
			world.triggerSeat(shooter, seatOf(vehicle, "SeatDriver"))
			local bullet =
				world.Combat.applyDamage({ Attacker = shooter, Victim = vehicle, Amount = 100, Kind = "Bullet" })
			expect(bullet.Applied).toBe(false)
			expect(bullet.Code).toBe("SelfBlocked")
			expect(
				world.Combat.applyDamage({ Attacker = shooter, Victim = vehicle, Amount = 100, Kind = "Explosion" }).Applied
			).toBe(true)
		end)

		t.test(
			"차량 분기는 VehicleService 가 있을 때만: 없으면 Humanoid 없는 Model 은 기존대로 Invalid",
			function()
				local world = newScene({ "FactionService", "RelationService", "WeaponService", "CombatService" })
				local shooter = world.addPlayer("S")
				world.addHuman(shooter, { faction = "Military", position = SHOOTER_AT })
				local plain = world.newInstance("Model", "Plain")
				local part = world.newInstance("Part", "Body")
				part.Parent = plain
				plain.Parent = world.workspace
				local result =
					world.Combat.applyDamage({ Attacker = shooter, Victim = plain, Amount = 100, Kind = "Heavy" })
				expect(result.Applied).toBe(false)
				expect(result.Code).toBe("Invalid")
			end
		)

		t.test(
			"차량이 아닌 Humanoid 없는 Model 은 VehicleService 가 있어도 Invalid(차량 분기로 가지 않는다)",
			function()
				local world, shooter = newScene()
				local plain = world.newInstance("Model", "Plain")
				plain.Parent = world.workspace
				expect(
					world.Combat.applyDamage({ Attacker = shooter, Victim = plain, Amount = 100, Kind = "Heavy" }).Code
				).toBe("Invalid")
			end
		)

		t.test(
			"기존 캐릭터 피해는 그대로다(인간 피해자에게 Heavy 가 들어가고 시그널 victim 은 Player)",
			function()
				local world, shooter = newScene()
				local victim, _, humanoid = addPerson(world, "Victim", "Civilian", Vector3.new(0, 5, -40))
				local result =
					world.Combat.applyDamage({ Attacker = shooter, Victim = victim, Amount = 10, Kind = "Heavy" })
				expect(result.Applied).toBe(true)
				expect(humanoid.Health).toBe(world.Config.Combat.HumanMaxHealth - 10)
				expect(world.damaged[#world.damaged][2]).toBe(victim)
			end
		)
	end)

	t.describe("사격 레이 → 차량 피해자", function()
		t.test(
			"소총 한 발이 차량 파트에 맞으면 차량 Model 이 피해자이고 Bullet 배율이 적용된다(포인트 없음)",
			function()
				local world, shooter = newScene()
				local vehicle = civCarAhead(world)
				local before = health(vehicle)
				shoot(world, shooter)
				local rifle = world.Config.Weapons.Wpn_Rifle_T1
				local expected = rifle.Damage * world.cfg.DamageMultiplier.Bullet -- 가까워서 거리 감쇠 없음
				expect(#world.damaged).toBe(1)
				expect(world.damaged[1][2]).toBe(vehicle)
				expect(world.damaged[1][5]).toBe("Bullet")
				expect(world.damaged[1][6].Source).toBe("Wpn_Rifle_T1")
				expect(before - health(vehicle)).toBeNear(expected, 1e-6)
				expect(#world.fakes.PointsService.calls).toBe(0)
				expect(#world.firedTo(shooter, "Combat.Hit")).toBe(1) -- 사격자에게 히트 마커
			end
		)

		t.test("본인 소유 차량·잔해는 탄이 통과하고 뒤의 차량이 맞는다", function()
			local world, shooter = newScene()
			local own = civCarAhead(world, -15, { Owner = shooter })
			local behind = world.Vehicle.summonForTest("Civ_Vehicle_2", CFrame.new(Vector3.new(0, 6, -60)))
			shoot(world, shooter)
			expect(health(own)).toBe(world.cfg.Stats.Civ_Vehicle_1.MaxHealth)
			expect(health(behind)).toBeLessThan(world.cfg.Stats.Civ_Vehicle_2.MaxHealth)
			expect(world.damaged[#world.damaged][2]).toBe(behind)
			-- 잔해
			world.Vehicle.damage(behind, 1e9, { Kind = "Environment" })
			local behindHealthAfterWreck = health(behind)
			world.Vehicle.despawn(own)
			local wreckFront = civCarAhead(world, -15)
			world.Vehicle.damage(wreckFront, 1e9, { Kind = "Environment" })
			local target = world.Vehicle.summonForTest("Civ_Vehicle_1", CFrame.new(Vector3.new(0, 6, -90)))
			shoot(world, shooter)
			expect(health(target)).toBeLessThan(world.cfg.Stats.Civ_Vehicle_1.MaxHealth)
			expect(health(behind)).toBe(behindHealthAfterWreck)
			expect(health(wreckFront)).toBe(0)
		end)

		t.test("세계 파트(건물)에 먼저 맞으면 차량은 맞지 않는다", function()
			local world, shooter = newScene()
			local vehicle = world.Vehicle.summonForTest("Civ_Vehicle_1", CFrame.new(Vector3.new(0, 6, -60)))
			local wall = world.addPart(Vector3.new(0, 6, -20), Vector3.new(20, 20, 2), "Wall")
			expect(wall).never.toBeNil()
			shoot(world, shooter)
			expect(health(vehicle)).toBe(world.cfg.Stats.Civ_Vehicle_1.MaxHealth)
		end)
	end)

	t.describe("탑승 중 소지품 무기 사격 거절(Seated)", function()
		t.test(
			"차량 좌석에 앉은 채 쏘면 Seated 로 거절되고 탄이 소모되지 않으며 내리면 다시 쏜다",
			function()
				local world, shooter = newScene()
				local target = civCarAhead(world, -60)
				local ride = world.Vehicle.summonForTest("Mil_Tank_T1", CFrame.new(Vector3.new(0, 6, 40)))
				world.moveCharacter(shooter.Character, seatOf(ride, "SeatP1").Position)
				world.triggerSeat(shooter, seatOf(ride, "SeatP1"))
				expect(world.seatOf(shooter)).never.toBeNil()
				local mag = world.Services.WeaponService.getLoadout(shooter).Slots[1].Mag
				local callsBefore = #world.raycastCalls
				shoot(world, shooter)
				expect(world.Combat.getStats().Rejected.Seated).toBe(1)
				expect(world.Services.WeaponService.getLoadout(shooter).Slots[1].Mag).toBe(mag)
				expect(#world.raycastCalls).toBe(callsBefore)
				expect(health(target)).toBe(world.cfg.Stats.Civ_Vehicle_1.MaxHealth)
				world.leaveSeat(shooter)
				world.moveCharacter(shooter.Character, SHOOTER_AT)
				shoot(world, shooter)
				expect(world.Combat.getStats().Rejected.Seated).toBe(1)
				expect(world.Combat.getStats().Shots).toBe(1)
			end
		)
	end)

	t.describe("탑승자 총기 피격", function()
		local function driverIn(world, vehicle, faction)
			local seat = seatOf(vehicle, "SeatDriver")
			local driver, character, humanoid = addPerson(world, "Driver", faction, seat.Position)
			world.triggerSeat(driver, seat)
			expect(world.seatOf(driver)).toBe(seat)
			return driver, character:FindFirstChild("HumanoidRootPart"), humanoid
		end

		local function aimAt(world, vehicle, surface, occupantPart)
			world.setRaycastHandler(function(origin, direction, params)
				if params.CollisionGroup == "VehicleBullet" then
					return { Instance = surface, Position = origin + direction.Unit * 10 }
				end
				if table.find(params.FilterDescendantsInstances, vehicle) and occupantPart ~= nil then
					return { Instance = occupantPart, Position = origin + direction.Unit * 3 }
				end
				return false
			end)
		end

		t.test(
			"민간 차량 앞·뒤·양옆의 창문은 총기용이며 창문 뒤 탑승자에게만 피해를 준다",
			function()
				local world, shooter = newScene()
				local vehicle = civCarAhead(world)
				local driver, torso, humanoid = driverIn(world, vehicle, "Civilian")
				local windows = {}
				for _, part in vehicle:GetChildren() do
					if world.CollectionService:HasTag(part, "Window") then
						table.insert(windows, part)
						expect(part.Transparency).toBe(1)
						expect(part.CanCollide).toBe(false)
						expect(part.CollisionGroup).toBe("VehicleWindow")
					end
				end
				expect(#windows).toBe(4)
				aimAt(world, vehicle, windows[1], torso)
				local hp, before = health(vehicle), humanoid.Health
				shoot(world, shooter)
				expect(health(vehicle)).toBe(hp)
				expect(humanoid.Health).toBe(before - world.Config.Weapons.Wpn_Rifle_T1.Damage)
				expect(world.damaged[1][2]).toBe(driver)
			end
		)

		t.test("프레임은 차량만 맞고 빈 창문은 차량에도 피해를 주지 않는다", function()
			local world, shooter = newScene()
			local vehicle = civCarAhead(world)
			local _, torso, humanoid = driverIn(world, vehicle, "Civilian")
			local hp, before = health(vehicle), humanoid.Health
			aimAt(world, vehicle, vehicle.PrimaryPart, torso)
			shoot(world, shooter)
			expect(health(vehicle)).toBeLessThan(hp)
			expect(humanoid.Health).toBe(before)
			world.leaveSeat(world.Vehicle.getOccupants(vehicle)[1].Player)
			hp = health(vehicle)
			aimAt(world, vehicle, vehicle:FindFirstChild("Window"), nil)
			shoot(world, shooter)
			expect(health(vehicle)).toBe(hp)
		end)

		t.test(
			"군 차량 창문은 기본 차단하고 토글로 이름·태그를 허용하며 같은 클랜은 무효다",
			function()
				local function setup(enabled)
					local world, shooter = newScene(nil, enabled)
					local vehicle = world.Vehicle.summonForTest("Mil_Tank_T1", CFrame.new(0, 6, -30))
					local _, torso, humanoid = driverIn(world, vehicle, "Military")
					local glass = world.newInstance("Part", "Window")
					glass.Parent = vehicle
					aimAt(world, vehicle, glass, torso)
					return world, shooter, vehicle, glass, humanoid
				end
				local disabled, attacker, tank, _, driver = setup(false)
				local start = driver.Health
				shoot(disabled, attacker)
				expect(driver.Health).toBe(start)
				expect(health(tank)).toBeLessThan(disabled.cfg.Stats.Mil_Tank_T1.MaxHealth)
				local world, shooter, vehicle, glass, humanoid = setup(true)
				local before = humanoid.Health
				local hp = health(vehicle)
				shoot(world, shooter)
				expect(humanoid.Health).toBeLessThan(before)
				expect(health(vehicle)).toBe(hp)
				glass.Name = "Glass"
				world.CollectionService:AddTag(glass, "Window")
				world.Services.RelationService.setClanResolver(function()
					return true
				end)
				expect(world.Vehicle.windowVehicleOf(glass)).toBe(vehicle)
				before = humanoid.Health
				shoot(world, shooter)
				expect(humanoid.Health).toBe(before)
				expect(health(vehicle)).toBe(hp)
			end
		)
	end)
end
