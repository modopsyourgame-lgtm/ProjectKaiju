--!nonstrict
-- 6b 서버 연결부 변이 시험(계약 §9.2): 핵심 줄을 일부러 망가뜨린 ProjectileService·VehicleWeaponService·CombatService.canDamage 사본이 "잡히는지" 확인한다.
-- 서비스는 Roblox 연결부라서 변이한 소스를 ServiceWorld 의 가짜 세계에서 world.runSource 로 실행한다(나머지 서비스·순수 모듈은 원본, vehicle_server_mutation 과 같은 방식).
-- 각 변이체마다 같은 시나리오를 원본과 변이체에 돌려서 원본은 기대값과 같고 변이체는 달라야 한다.
--    1 폭발 거리 감쇠 무시                          → 중간 거리 대상도 전량 피해
--    2 대상 중복 제거 삭제                          → 큰 괴수가 파트 수만큼 여러 번 맞는다
--    3 동시 상한 검사 삭제                          → 발사자 상한을 넘어 계속 쏜다
--    4 발사자 퇴장 정리 삭제                        → 나간 사람의 투사체가 남는다
--    5 좌석 탑승자 제외 삭제(Explosion.ExcludeSeated) → 앉은 운전자가 직접 맞는다
--    6 발사자 차량 폭발 제외 삭제(IgnoreSet)        → 자기 차량이 폭발에 맞는다
--    7 데미지 불가 대상 통과 규칙 삭제              → 같은 진영 대상에서 멈춰 폭발한다
--    8 피아 판정 삭제(canDamage 항상 true)          → 같은 클랜 플레이어도 데미지 가능으로 본다
--    9 차량 피아 판정 삭제(canDamage 차량 분기)     → 같은 클랜 운전자 차량도 데미지 가능
--   10 발사 간격 검사 삭제                          → 한 순간에 두 발
--   11 서버가 클라이언트(캐릭터) 위치를 원점으로 사용   → 원점이 차체가 아니라 사람 위치
--   12 승객 사격 허용                               → 승객도 쏜다
--   13 포탑 가동 범위 자르기 삭제                   → 한계 밖 방향 그대로 발사
--   14 발사 번호 단조 검사 삭제                     → 같은 번호로 연속 발사
--   15 spawn 실패 시 탄약 되돌림 삭제               → 실패해도 탄창이 준다
--   16 차량 생존 검사 삭제                          → 파괴된 차량(으로 보이는)도 쏜다
return function(t)
	local ServiceWorld = require("../../support/ServiceWorld")
	local Mutate = require("../../support/Mutate")
	local MapWorld = require("../../support/MapWorld")
	local Vector3 = MapWorld.Vector3
	local expect = t.expect

	local SOURCE = {
		ProjectileService = "src/server/Services/ProjectileService.luau",
		VehicleWeaponService = "src/server/Services/VehicleWeaponService.luau",
		CombatService = "src/server/Services/CombatService.luau",
	}
	local SERVICES = {
		"FactionService",
		"RelationService",
		"WeaponService",
		"CombatService",
		"VehicleService",
		"ProjectileService",
		"VehicleWeaponService",
	}
	local CENTER = Vector3.new(0, 5, 0)
	local TANK_AT = Vector3.new(0, 22, 0)
	local FORWARD = Vector3.new(0, 0, -1)
	local BLAST = { Radius = 16, FullRadius = 5, EdgeRatio = 0.25, Damage = 1000 }

	-- mutations = { { Service = 이름, Edits = { { 찾을 문자열, 바꿀 문자열 }, ... } }, ... } 를 소스에 적용한다(없으면 원본). config = { 섹션 = 함수 }
	local function newWorld(mutations, config)
		local sections = {
			VehicleWeapons = function(section)
				for _, cfg in section do
					cfg.Spread, cfg.MovingSpreadAdd, cfg.SpreadPerShot, cfg.MaxSpread = 0, 0, 0, 0
				end
			end,
		}
		for name, fn in config or {} do
			sections[name] = fn
		end
		local world = ServiceWorld.new({
			services = SERVICES,
			projectile = true,
			overrides = function(w)
				local overrides = {}
				for _, mutation in mutations or {} do
					local source = t.readFile(SOURCE[mutation.Service])
					for _, edit in mutation.Edits do
						source = Mutate.source(source, edit[1], edit[2])
					end
					overrides[mutation.Service] = w.runSource(source, w.servicesFolder)
				end
				return overrides
			end,
			config = sections,
		})
		expect(world.init()).toBeNil()
		world.start()
		world.Projectile = world.Services.ProjectileService
		world.Weapon = world.Services.VehicleWeaponService
		world.Vehicles = world.Services.VehicleService
		world.Combat = world.Services.CombatService
		world.spy = { calls = {}, force = nil }
		local original = world.Projectile.spawn
		world.Projectile.spawn = function(req)
			table.insert(world.spy.calls, req)
			if world.spy.force ~= nil then
				return nil, world.spy.force
			end
			return original(req)
		end
		world.exploded, world.damaged = {}, {}
		world.Projectile.Exploded:Connect(function(_, position, _, _, _, hit)
			table.insert(world.exploded, { position = position, hit = hit })
		end)
		world.Combat.Damaged:Connect(function(...)
			table.insert(world.damaged, { ... })
		end)
		return world
	end

	local function addPerson(world, name, faction, position)
		local player = world.addPlayer(name)
		local model, humanoid = world.addHuman(player, { faction = faction, position = position })
		return player, model, humanoid
	end

	local function request(overrides)
		local req = {
			AttackerFaction = "Military",
			WeaponId = "VWpn_TankCannon_T1",
			Kind = "Heavy",
			Origin = CENTER,
			Velocity = Vector3.new(0, 0, -1),
			Gravity = 0,
			Lifetime = 0.02,
			MaxRange = 900,
			Explosion = table.clone(BLAST),
		}
		for key, value in overrides or {} do
			req[key] = value
		end
		return req
	end

	-- position 에서 곧바로 터지는 투사체
	local function blast(world, position, overrides)
		local req = request(overrides)
		req.Origin = position + Vector3.new(0, 0, 0.02)
		world.Projectile.spawn(req)
		world.stepFrames(1, 0.05)
	end

	local function drivenScene(world, vehicleId)
		local driven = world.addDrivenVehicle({ VehicleId = vehicleId, Position = TANK_AT })
		world.advance(1)
		return driven
	end

	-- 시나리오들: 월드를 받아 관찰값 하나를 돌려준다. 원본의 관찰값 = expected, 변이체는 달라야 한다.
	local scenarios = {
		falloff = function(world)
			local dummy = world.addTarget({ Kind = "Dummy", Position = Vector3.new(13, 5, 0), Health = 10000 })
			blast(world, CENTER)
			return math.floor(dummy.lost()) -- 거리 12: 1000 × (1 - 0.75 × 7 / 11) = 522.7
		end,
		dedupe = function(world)
			world.addTarget({
				Kind = "Monster",
				Position = Vector3.new(4, 5, 0),
				Health = 100000,
				BodySize = { 4, 4, 4 },
				Parts = {
					{ Size = Vector3.new(4, 4, 4), Offset = Vector3.new(0, 0, 6) },
					{ Size = Vector3.new(4, 4, 4), Offset = Vector3.new(0, 6, 0) },
				},
			})
			blast(world, CENTER)
			return #world.damaged
		end,
		ownerCap = function(world)
			for _ = 1, 3 do
				world.Projectile.spawn(request())
			end
			return world.Projectile.getLiveCount("Military")
		end,
		quit = function(world)
			local shooter = addPerson(world, "Shooter", "Military", Vector3.new(500, 5, 500))
			world.Projectile.spawn(request({ Attacker = shooter }))
			world.removePlayer(shooter)
			return world.Projectile.getLiveCount()
		end,
		seatedDirect = function(world)
			local driven = world.addDrivenVehicle({ Position = TANK_AT })
			blast(world, Vector3.new(0, 22, -12), { AttackerFaction = "Monster" })
			return driven.Humanoid.Health == driven.Humanoid.MaxHealth
		end,
		ownVehicle = function(world)
			local tank = world.addTarget({ Kind = "Vehicle", Position = TANK_AT })
			blast(world, Vector3.new(0, 22, -12), { AttackerFaction = "Monster", IgnoreInstances = { tank.Model } })
			return tank.lost()
		end,
		passThrough = function(world)
			world.addTarget({ Kind = "Monster", Position = Vector3.new(0, 5, -20), BodySize = { 4, 4, 4 } })
			addPerson(world, "Enemy", "Military", Vector3.new(0, 5, -50))
			world.Projectile.spawn(request({
				AttackerFaction = "Monster",
				Velocity = Vector3.new(0, 0, -120),
				Lifetime = 6,
				Explosion = { Radius = 2, FullRadius = 1, EdgeRatio = 0.5, Damage = 50 },
			}))
			world.stepFrames(60, 1 / 60)
			return world.exploded[1].position.Z < -40 -- 앞의 괴수(같은 진영)를 지나 뒤의 사람에서 터진다
		end,
		canDamageClan = function(world)
			world.Services.RelationService.setClanResolver(function()
				return true
			end)
			local attacker = addPerson(world, "A", "Military", Vector3.new(500, 5, 500))
			local victim = addPerson(world, "V", "Civilian", CENTER)
			return world.Combat.canDamage({ Attacker = attacker, Victim = victim, Kind = "Heavy" })
		end,
		canDamageVehicle = function(world)
			world.Services.RelationService.setClanResolver(function()
				return true
			end)
			local attacker = addPerson(world, "A", "Civilian", Vector3.new(500, 5, 500))
			local driven = world.addDrivenVehicle({ Position = TANK_AT })
			return world.Combat.canDamage({ Attacker = attacker, Victim = driven.Vehicle, Kind = "Heavy" })
		end,
		interval = function(world)
			local driven = drivenScene(world)
			world.fireVehicle(driven.Player, 1, FORWARD)
			world.fireVehicle(driven.Player, 1, FORWARD)
			return #world.spy.calls
		end,
		origin = function(world)
			local driven = drivenScene(world)
			world.moveCharacter(driven.Model, Vector3.new(0, 22, 500))
			world.fireVehicle(driven.Player, 1, FORWARD)
			return world.spy.calls[1].Origin.Z < 100 -- 차체 앞(약 -8.5)에서 나간다
		end,
		passenger = function(world)
			local driven = drivenScene(world)
			local rider = world.addTarget({ Kind = "Seated", Vehicle = driven, Seat = "SeatP1", Faction = "Military" })
			world.fireVehicle(rider.Player, 1, FORWARD)
			return #world.spy.calls
		end,
		clamp = function(world)
			local driven = drivenScene(world, "Mil_MissileLauncher_T1")
			world.fireVehicle(driven.Player, 1, Vector3.new(1, 0, 0)) -- 오른쪽 90° → 한계 60°
			return math.floor(world.spy.calls[1].Velocity.Unit.X * 100)
		end,
		seq = function(world)
			local driven = drivenScene(world, "Mil_MissileLauncher_T1")
			world.fireVehicle(driven.Player, 1, FORWARD, { seq = 1 })
			world.advance(1)
			world.fireVehicle(driven.Player, 1, FORWARD, { seq = 1 })
			return #world.spy.calls
		end,
		restore = function(world)
			local driven = drivenScene(world)
			world.spy.force = "TotalCap"
			world.fireVehicle(driven.Player, 1, FORWARD)
			return world.Weapon.getWeaponState(driven.Vehicle)[1].Mag
		end,
		alive = function(world)
			local driven = drivenScene(world)
			local realInfo = world.Vehicles.getVehicleInfo
			world.Vehicles.getVehicleInfo = function(vehicle)
				local info = realInfo(vehicle)
				info.Alive = false
				return info
			end
			world.fireVehicle(driven.Player, 1, FORWARD)
			return #world.spy.calls
		end,
	}

	-- { 이름, 시나리오, 원본 기대값, 변이 목록, 설정 섹션 }
	local mutants = {
		{
			"폭발 거리 감쇠 무시",
			"falloff",
			522,
			{
				{
					Service = "ProjectileService",
					Edits = {
						{
							"local amount = Projectile.explosionDamage(ecfg, ecfg.Damage, target.Distance)",
							"local amount = ecfg.Damage",
						},
					},
				},
			},
		},
		{
			"대상 중복 제거 삭제",
			"dedupe",
			1,
			{
				{
					Service = "ProjectileService",
					Edits = {
						{
							"for _, target in Projectile.pickTargets(candidates, ecfg.Radius, cfg.MaxTargets) do",
							"for _, target in candidates do",
						},
					},
				},
			},
		},
		{
			"동시 상한 검사 삭제",
			"ownerCap",
			2,
			{
				{
					Service = "ProjectileService",
					Edits = {
						{
							"local capCode = Projectile.checkCaps(Config.Projectile.Limits, liveTotal, ownerCounts[ownerKey] or 0)",
							"local capCode = CODE_OK",
						},
					},
				},
			},
			{
				Projectile = function(section)
					section.Limits.MaxPerOwner = 2
				end,
			},
		},
		{
			"발사자 퇴장 정리 삭제",
			"quit",
			0,
			{
				{
					Service = "ProjectileService",
					Edits = {
						{
							"janitor:Add(Players.PlayerRemoving:Connect(onPlayerRemoving))",
							"janitor:Add(function() end)",
						},
					},
				},
			},
		},
		{
			"좌석 탑승자 제외 삭제",
			"seatedDirect",
			true,
			{
				{
					Service = "ProjectileService",
					Edits = {
						{
							"if Config.Projectile.Explosion.ExcludeSeated and humanoid.SeatPart ~= nil then",
							"if false then",
						},
					},
				},
			},
		},
		{
			"발사자 차량 폭발 제외 삭제",
			"ownVehicle",
			0,
			{
				{
					Service = "ProjectileService",
					Edits = {
						{
							"if vehicle ~= nil and not record.IgnoreSet[vehicle] then",
							"if vehicle ~= nil then",
						},
					},
				},
			},
		},
		{
			"데미지 불가 대상 통과 규칙 삭제",
			"passThrough",
			true,
			{
				{
					Service = "ProjectileService",
					Edits = { { "return victim, damageable", "return victim, true" } },
				},
			},
		},
		{
			"canDamage 피아 판정 삭제",
			"canDamageClan",
			false,
			{
				{
					Service = "CombatService",
					Edits = { { "\treturn allowed\nend\n", "\treturn true\nend\n" } },
				},
			},
		},
		{
			"canDamage 차량 피아 판정 삭제",
			"canDamageVehicle",
			false,
			{
				{
					Service = "CombatService",
					Edits = {
						{
							"return decision.Allowed\n\tend",
							"return true\n\tend",
						},
					},
				},
			},
		},
		{
			"발사 간격 검사 삭제",
			"interval",
			1,
			{
				{
					Service = "VehicleWeaponService",
					Edits = {
						{
							"if code ~= WeaponRules.Code.Ok then",
							"if code ~= WeaponRules.Code.Ok and code ~= WeaponRules.Code.TooSoon then",
						},
					},
				},
			},
		},
		{
			"서버가 캐릭터 위치를 원점으로 사용",
			"origin",
			true,
			{
				{
					Service = "VehicleWeaponService",
					Edits = {
						{
							"local origin = bodyFrame:PointToWorldSpace(fromVec(VehicleWeapon.muzzleLocal(wcfg.Mount, aim.Dir)))",
							"local origin = operator.Character.PrimaryPart.Position",
						},
					},
				},
			},
		},
		{
			"승객 사격 허용",
			"passenger",
			0,
			{
				{
					Service = "VehicleWeaponService",
					Edits = { { "DriverOnly = Config.Projectile.Vehicle.DriverOnly,", "DriverOnly = false," } },
				},
			},
		},
		{
			"포탑 가동 범위 자르기 삭제",
			"clamp",
			86,
			{
				{
					Service = "VehicleWeaponService",
					Edits = {
						{
							"local aim = VehicleWeapon.clampAim(wcfg.Mount, toVec(bodyFrame:VectorToObjectSpace(fromVec(unit))))",
							"local aim = VehicleWeapon.clampAim({ PivotOffset = wcfg.Mount.PivotOffset, MuzzleLength = wcfg.Mount.MuzzleLength, YawMin = -180, YawMax = 180, PitchMin = -90, PitchMax = 90 }, toVec(bodyFrame:VectorToObjectSpace(fromVec(unit))))",
						},
					},
				},
			},
		},
		{
			"발사 번호 단조 검사 삭제",
			"seq",
			1,
			{
				{
					Service = "VehicleWeaponService",
					Edits = {
						{
							"if not VehicleWeapon.acceptSeq(playerRec.LastFireSeq, seq, Config.Projectile.Vehicle.MaxFireSeqGap) then",
							"if false then",
						},
					},
				},
			},
		},
		{
			"spawn 실패 시 탄약 되돌림 삭제",
			"restore",
			6,
			{
				{
					Service = "VehicleWeaponService",
					Edits = {
						{
							"vehicleRecord.Slots[slot] = settledBefore\n\t\tvehicleRecord.Dirty = true\n\t\treject(player, spawnCode, now)",
							"vehicleRecord.Slots[slot] = after\n\t\tvehicleRecord.Dirty = true\n\t\treject(player, spawnCode, now)",
						},
					},
				},
			},
		},
		{
			"차량 생존 검사 삭제",
			"alive",
			0,
			{
				{
					Service = "VehicleWeaponService",
					Edits = { { "VehicleAlive = operator.Alive,", "VehicleAlive = true," } },
				},
			},
		},
	}

	t.describe("원본은 기대값을 만든다(변이 시험의 기준선)", function()
		for _, mutant in mutants do
			local name, scenario, expected, _, config = table.unpack(mutant, 1, 5)
			t.test(name .. ": " .. scenario, function()
				local world = newWorld(nil, config)
				expect(scenarios[scenario](world)).toBe(expected)
			end)
		end
	end)

	t.describe("핵심 줄을 망가뜨린 변이체는 다른 결과를 낸다(스펙이 잡는다)", function()
		for _, mutant in mutants do
			local name, scenario, expected, mutations, config = table.unpack(mutant, 1, 5)
			t.test(name, function()
				local world = newWorld(mutations, config)
				expect(scenarios[scenario](world)).never.toBe(expected)
			end)
		end
	end)
end
