--!nonstrict
-- CombatService 서버 히트스캔 시뮬레이션 스펙: 무엇이 맞고 무엇이 막히고 무엇을 통과하는가, 피해 수치, 히트 마커·Fx.
-- 계약: docs/stages/stage-4.md §3.7(onFire 7~9), §6, §9.2 / D-084, D-086.
-- 사양 문장: "데미지 = 기본 피해 × 거리 감쇠 × 부위 배율 × 펠릿" / "건물·지형은 거기서 끝(데미지 없음, BulletBlocked)" /
--   "같은 클랜·괴수↔괴수·죽은 대상은 통과해 뒤의 적이 맞는다(MaxPassThrough)" / "플레이어가 아닌 Humanoid 는 Tag.CombatDummy 더미만 맞는다" /
--   "본인·CanQuery 꺼진 파트는 무시" / "Combat.Hit 은 사격자만, Combat.Fx 는 사격자 외 주변 플레이어만".
return function(t)
	local ServiceWorld = require("../../support/ServiceWorld")
	local MapWorld = require("../../support/MapWorld")
	local Vector3 = MapWorld.Vector3
	local expect = t.expect

	local FORWARD = Vector3.new(0, 0, -1)

	local function newWorld(extraConfig)
		local config = {
			Weapons = function(section)
				for _, cfg in section do
					cfg.Spread, cfg.MovingSpreadAdd, cfg.SpreadPerShot, cfg.MaxSpread = 0, 0, 0, 0
				end
			end,
		}
		for name, fn in extraConfig or {} do
			config[name] = fn
		end
		local world = ServiceWorld.new({
			services = { "FactionService", "RelationService", "WeaponService", "CombatService" },
			combat = { fakes = { "SpawnService", "ShopService", "PointsService" } },
			config = config,
		})
		expect(world.init()).toBeNil()
		world.Combat = world.Services.CombatService
		world.Weapon = world.Services.WeaponService
		world.seq = 0
		world.damaged, world.killed, world.blocked = {}, {}, {}
		world.Combat.Damaged:Connect(function(attacker, victim, amount, effective, kind, info)
			table.insert(world.damaged, { attacker, victim, amount, effective, kind, info })
		end)
		world.Combat.Killed:Connect(function(killer, victim, kind)
			table.insert(world.killed, { killer, victim, kind })
		end)
		world.Combat.BulletBlocked:Connect(function(attacker, hit, position, normal, weaponId)
			table.insert(world.blocked, { attacker, hit, position, normal, weaponId })
		end)
		return world
	end

	-- 군대 사격자(원점 (0,5,0), 북쪽을 본다). 장착 대기는 끝난 상태
	local function newScene(extraConfig)
		local world = newWorld(extraConfig)
		local shooter = world.addPlayer("Shooter")
		world.spawnCharacter(shooter, "Military", { position = Vector3.new(0, 5, 0) })
		world.advance(1)
		return world, shooter
	end

	-- 발사(seq 자동 증가, 이전 발사와 충분히 떨어지게 시간을 흘린다)
	local function shoot(world, shooter, slot, direction)
		world.seq += 1
		world.advance(2)
		world.fireEvent(shooter, "Combat.Fire", slot or 1, direction or FORWARD, world.serverTime, world.seq)
	end

	local function spawnOther(world, name, faction, position, opts)
		local player = world.addPlayer(name)
		opts = opts or {}
		opts.position = position
		local model, humanoid = world.spawnCharacter(player, faction, opts)
		return player, model, humanoid
	end

	-- 발사마다 첫 Raycast 는 눈→총구 선분 검사(펠릿이 아님)이므로 펠릿 호출만 본다.
	local function pelletCalls(world)
		return table.move(world.raycastCalls, 2, #world.raycastCalls, 1, {})
	end

	local function sent(world, player, remote)
		return world.firedTo(player, remote)
	end

	t.describe("피해 수치 = 기본 피해 × 거리 감쇠 × 부위 배율", function()
		t.test(
			"더미 몸통을 맞히면 소총 기본 피해만큼 깎이고 서버 계산 거리는 원점 기준이다",
			function()
				local world, shooter = newScene()
				local dummy, humanoid = world.addDummy(Vector3.new(0, 5, -50))
				shoot(world, shooter)
				expect(humanoid.Health).toBe(500 - world.Config.Weapons.Wpn_Rifle_T1.Damage)
				expect(#world.damaged).toBe(1)
				expect(world.damaged[1][2] == dummy).toBe(true)
				expect(world.damaged[1][5]).toBe("Bullet")
				expect(world.damaged[1][6].Source).toBe("Wpn_Rifle_T1")
				expect(world.damaged[1][6].Headshot).toBe(false)
			end
		)

		t.test("더미 머리를 맞히면 머리 배율, Headshot=true", function()
			local world, shooter = newScene()
			local _, humanoid = world.addDummy(Vector3.new(0, 3.4, -50)) -- 머리 중심 y = 6.3 (총구 높이), 몸통은 아래
			shoot(world, shooter)
			local expected = world.Config.Weapons.Wpn_Rifle_T1.Damage * world.Config.Combat.PartMultiplier.Head
			expect(humanoid.Health).toBe(500 - expected)
			expect(world.damaged[1][6].Headshot).toBe(true)
		end)

		t.test(
			"거리 감쇠: 시작 거리까지는 전량, 끝 거리 이후 MinDamageRatio, 사이는 선형(거리는 서버 원점 기준)",
			function()
				local world, shooter = newScene()
				local dummy, humanoid = world.addDummy(Vector3.new(0, 5, -50))
				local rifle = world.Config.Weapons.Wpn_Rifle_T1
				local mid = (rifle.FalloffStart + rifle.FalloffEnd) / 2
				local cases = {
					{ 0, 1 },
					{ rifle.FalloffStart, 1 },
					{ mid, (1 + rifle.MinDamageRatio) / 2 },
					{ rifle.FalloffEnd, rifle.MinDamageRatio },
					{ rifle.FalloffEnd + 100, rifle.MinDamageRatio },
				}
				local body = dummy:FindFirstChild("Body")
				local distance
				world.setRaycastHandler(function(origin)
					return { Instance = body, Position = origin, Distance = distance }
				end)
				for _, case in cases do
					distance = case[1]
					humanoid.Health = 500
					shoot(world, shooter)
					expect(500 - humanoid.Health).toBeNear(rifle.Damage * case[2], 1e-6)
				end
			end
		)

		t.test(
			"부위 배율: R15·R6 이름 모두 머리 2.0 / 몸통 1.0 / 팔다리 0.75, 모르는 부위(액세서리 Handle)는 몸통",
			function()
				local world, shooter = newScene()
				local combat = world.Config.Combat
				local damage = world.Config.Weapons.Wpn_Rifle_T1.Damage
				local cases = {
					{ "R15", "Head", combat.PartMultiplier.Head },
					{ "R15", "UpperTorso", combat.PartMultiplier.Torso },
					{ "R15", "LowerTorso", combat.PartMultiplier.Torso },
					{ "R15", "RightUpperArm", combat.PartMultiplier.Limb },
					{ "R15", "LeftFoot", combat.PartMultiplier.Limb },
					{ "R6", "Head", combat.PartMultiplier.Head },
					{ "R6", "Torso", combat.PartMultiplier.Torso },
					{ "R6", "Left Arm", combat.PartMultiplier.Limb },
					{ "R6", "Right Leg", combat.PartMultiplier.Limb },
					{ "R15", "Handle", combat.PartMultiplier[combat.DefaultPartGroup] },
				}
				for index, case in cases do
					local victim, model, humanoid =
						spawnOther(world, "V" .. index, "Civilian", Vector3.new(0, 5, -30), { rig = case[1] })
					local part = model:FindFirstChild(case[2])
					if part == nil then
						local accessory = world.newInstance("Accessory", "Acc")
						part = world.newInstance("Part", case[2])
						part.Parent = accessory
						accessory.Parent = model
					end
					world.setRaycastHandler(function()
						return { Instance = part, Position = part.Position, Distance = 10 }
					end)
					shoot(world, shooter)
					expect(100 - humanoid.Health).toBeNear(damage * case[3], 1e-6)
					expect(victim ~= nil).toBe(true)
				end
			end
		)

		t.test(
			"산탄총: 같은 피해자의 펠릿은 합산해 applyDamage(TakeDamage)를 피해자당 한 번만 부른다",
			function()
				local world, shooter = newScene()
				world.fakes.ShopService.setUnlocked(shooter, "Wpn_Shotgun_T1", true)
				world.spawnCharacter(shooter, "Civilian", { position = Vector3.new(0, 5, 0) })
				world.advance(1)
				local _, humanoid = world.addDummy(Vector3.new(0, 5, -10))
				shoot(world, shooter)
				local cfg = world.Config.Weapons.Wpn_Shotgun_T1
				expect(#pelletCalls(world)).toBe(cfg.Pellets)
				expect(#world.humanoidCalls).toBe(1)
				expect(#world.damaged).toBe(1)
				expect(500 - humanoid.Health).toBeNear(cfg.Damage * cfg.Pellets, 1e-6)
				expect(world.damaged[1][3]).toBeNear(cfg.Damage * cfg.Pellets, 1e-6)
			end
		)

		t.test("사거리 밖(min(Range, MaxRange) 너머)의 표적은 맞지 않는다", function()
			local world, shooter = newScene()
			local rifle = world.Config.Weapons.Wpn_Rifle_T1
			local _, humanoid = world.addDummy(Vector3.new(0, 5, -(rifle.Range + 50)))
			shoot(world, shooter)
			expect(humanoid.Health).toBe(500)
			expect(#world.damaged).toBe(0)
			expect(world.Combat.getStats().Shots).toBe(1)
			expect(world.Combat.getStats().Hits).toBe(0)
		end)
	end)

	t.describe("막힘: 세계 파트·건물·지형은 거기서 끝(BulletBlocked)", function()
		t.test(
			"벽이 앞을 막으면 뒤의 적은 안전하고 BulletBlocked 가 (사격자, 맞은 파트, 위치, 법선, 무기 ID)로 한 번 발화한다",
			function()
				local world, shooter = newScene()
				local wall = world.addPart(Vector3.new(0, 5, -20), Vector3.new(10, 10, 1), "Wall", { building = "B1" })
				local _, _, enemy = spawnOther(world, "Enemy", "Civilian", Vector3.new(0, 6, -40))
				shoot(world, shooter)
				expect(enemy.Health).toBe(100)
				expect(#world.damaged).toBe(0)
				expect(#world.blocked).toBe(1)
				local event = world.blocked[1]
				expect(event[1] == shooter).toBe(true)
				expect(event[2] == wall).toBe(true)
				expect(event[3].Z).toBeNear(-19.5, 1e-6)
				expect(event[4].Z).toBe(1) -- 맞은 면의 바깥쪽
				expect(event[5]).toBe("Wpn_Rifle_T1")
				expect(#pelletCalls(world)).toBe(1) -- 막힘은 재사격 없음
			end
		)

		t.test(
			"Humanoid 를 가졌지만 플레이어도 더미도 아닌 Model 은 세계 취급(막힘)이고 태그 있는 더미만 표적이다",
			function()
				local world, shooter = newScene()
				local npc = world.newInstance("Model", "Npc")
				local body = world.newInstance("Part", "Body")
				body.Size, body.CFrame, body.Anchored = Vector3.new(2, 4, 1), MapWorld.CFrame.new(0, 5, -20), true
				body.Parent = npc
				local humanoid = world.newInstance("Humanoid", "Humanoid")
				humanoid.Health = 100
				humanoid.Parent = npc
				npc.Parent = world.workspace
				world.addTarget(body)
				shoot(world, shooter)
				expect(humanoid.Health).toBe(100)
				expect(#world.blocked).toBe(1)
				expect(#world.damaged).toBe(0)
			end
		)

		t.test("아무것도 안 맞으면 BulletBlocked 도 데미지도 없다", function()
			local world, shooter = newScene()
			shoot(world, shooter)
			expect(#world.blocked).toBe(0)
			expect(#world.damaged).toBe(0)
			expect(world.Combat.getStats().Shots).toBe(1)
		end)
	end)

	t.describe("통과 재사격: 데미지 불가·죽은 대상은 필터에 넣고 다시 쏜다", function()
		t.test(
			"같은 클랜 동료가 앞을 가려도 통과해 뒤의 적이 맞고, 두 번째 Raycast 의 필터에 동료가 들어 있다",
			function()
				local world, shooter = newScene()
				local _, mate, mateHumanoid = spawnOther(world, "Mate", "Military", Vector3.new(0, 6, -15))
				local _, _, enemy = spawnOther(world, "Enemy", "Civilian", Vector3.new(0, 6, -40))
				world.Relation.setClanResolver(function(a, b) -- 사격자와 동료만 같은 클랜
					return a.Name == "Shooter" and b.Name == "Mate"
				end)
				shoot(world, shooter)
				expect(mateHumanoid.Health).toBe(100)
				expect(enemy.Health).toBe(100 - world.Config.Weapons.Wpn_Rifle_T1.Damage)
				expect(#pelletCalls(world)).toBe(2)
				local second = pelletCalls(world)[2]
				expect(second.Origin == pelletCalls(world)[1].Origin).toBe(true) -- 거리 감쇠가 원점 기준이 되게 같은 원점에서 다시 쏜다
				expect(table.find(second.Filter, mate)).never.toBeNil()
				expect(#world.blocked).toBe(0)
				expect(world.Combat.getStats().Hits).toBe(1)
			end
		)

		t.test("죽은 대상은 통과한다", function()
			local world, shooter = newScene()
			local _, corpse, corpseHumanoid =
				spawnOther(world, "Corpse", "Civilian", Vector3.new(0, 6, -15), { diedMode = "manual" })
			local _, _, enemy = spawnOther(world, "Enemy", "Civilian", Vector3.new(0, 6, -40))
			corpseHumanoid.Health = 0
			shoot(world, shooter)
			expect(enemy.Health).toBe(100 - world.Config.Weapons.Wpn_Rifle_T1.Damage)
			expect(#pelletCalls(world)).toBe(2)
			expect(table.find(pelletCalls(world)[2].Filter, corpse)).never.toBeNil()
		end)

		t.test(
			"통과는 탄당 MaxPassThrough 회까지이고 넘으면 거기서 끝난다(뒤의 적은 안전)",
			function()
				local world, shooter = newScene({
					Combat = function(section)
						section.MaxPassThrough = 2
					end,
				})
				world.Relation.setClanResolver(function(_, b)
					return string.sub(b.Name, 1, 4) == "Mate"
				end)
				for index = 1, 3 do
					spawnOther(world, "Mate" .. index, "Military", Vector3.new(0, 6, -10 - index * 5))
				end
				local _, _, enemy = spawnOther(world, "Enemy", "Civilian", Vector3.new(0, 6, -60))
				shoot(world, shooter)
				expect(#pelletCalls(world)).toBe(3) -- 처음 + 통과 2 회
				expect(enemy.Health).toBe(100)
				expect(#world.damaged).toBe(0)
				expect(#world.blocked).toBe(0)
			end
		)

		t.test("적(군대↔민간)은 통과 재사격 없이 첫 Raycast 로 맞는다", function()
			local world, shooter = newScene()
			local _, _, enemy = spawnOther(world, "Enemy", "Civilian", Vector3.new(0, 6, -15))
			shoot(world, shooter)
			expect(enemy.Health).toBe(100 - world.Config.Weapons.Wpn_Rifle_T1.Damage)
			expect(#pelletCalls(world)).toBe(1)
		end)

		t.test("CanQuery 가 꺼진 파트(다른 사람의 무기 외형)는 탄을 막지 않는다", function()
			local world, shooter = newScene()
			local _, otherModel, humanoid = spawnOther(world, "Other", "Civilian", Vector3.new(0, 6, -20))
			-- 다른 사람의 무기 외형을 직접 앞에 놓아 본다(CanQuery=false)
			local gun = world.newInstance("Part", "HeldWeapon")
			gun.Size, gun.CFrame, gun.Anchored, gun.CanQuery =
				Vector3.new(1, 1, 3), MapWorld.CFrame.new(0, 5, -10), false, false
			gun.Parent = otherModel
			world.addTarget(gun)
			shoot(world, shooter)
			expect(humanoid.Health).toBe(100 - world.Config.Weapons.Wpn_Rifle_T1.Damage)
			expect(#world.blocked).toBe(0)
		end)
	end)

	t.describe("피아 판정", function()
		t.test("인간↔인간은 군인끼리도 맞는다(같은 클랜만 통과)", function()
			local world, shooter = newScene()
			local _, _, soldier = spawnOther(world, "Soldier", "Military", Vector3.new(0, 6, -20))
			shoot(world, shooter)
			expect(soldier.Health).toBe(100 - world.Config.Weapons.Wpn_Rifle_T1.Damage)
		end)
	end)

	t.describe("히트 마커(Combat.Hit)와 Fx(Combat.Fx)", function()
		t.test(
			"유효 데미지가 있으면 사격자에게만 { Seq, Effective, Killed, Head } 를 보낸다",
			function()
				local world, shooter = newScene()
				local other = spawnOther(world, "Watcher", "Civilian", Vector3.new(20, 5, 0))
				world.addDummy(Vector3.new(0, 3.4, -50)) -- 머리
				shoot(world, shooter)
				local hits = sent(world, shooter, "Combat.Hit")
				expect(#hits).toBe(1)
				local payload = hits[1].args[1]
				expect(payload.Seq).toBe(world.seq)
				expect(payload.Effective).toBe(
					world.Config.Weapons.Wpn_Rifle_T1.Damage * world.Config.Combat.PartMultiplier.Head
				)
				expect(payload.Killed).toBe(false)
				expect(payload.Head).toBe(true)
				expect(#sent(world, other, "Combat.Hit")).toBe(0)
			end
		)

		t.test("처치하면 Killed=true 이고 과잉 데미지는 Effective 에 넣지 않는다", function()
			local world, shooter = newScene()
			local victim, _, humanoid = spawnOther(world, "Victim", "Civilian", Vector3.new(0, 6, -20))
			humanoid.Health = 10
			shoot(world, shooter)
			local payload = sent(world, shooter, "Combat.Hit")[1].args[1]
			expect(payload.Killed).toBe(true)
			expect(payload.Effective).toBe(10)
			expect(world.killed[1][1] == shooter).toBe(true)
			expect(world.killed[1][2] == victim).toBe(true)
		end)

		t.test(
			"ForceField 처럼 실제로 깎이지 않으면(유효 0) 히트 마커도 Damaged 도 없다",
			function()
				local world, shooter = newScene()
				local _, model, humanoid = spawnOther(world, "Shielded", "Civilian", Vector3.new(0, 6, -20))
				world.setForceField(model, true)
				shoot(world, shooter)
				expect(humanoid.Health).toBe(100)
				expect(#sent(world, shooter, "Combat.Hit")).toBe(0)
				expect(#world.damaged).toBe(0)
				expect(world.Combat.getStats().Hits).toBe(0)
			end
		)

		t.test(
			"Fx 는 사격자 외 Fx.Radius 안의 플레이어에게만 가고 Shooter·Weapon·Origin·Ends 를 담는다",
			function()
				local world, shooter = newScene()
				local near = spawnOther(world, "Near", "Civilian", Vector3.new(30, 5, 0))
				local far = spawnOther(world, "Far", "Civilian", Vector3.new(world.Config.Combat.Fx.Radius + 100, 5, 0))
				local nobody = world.addPlayer("NoCharacter")
				world.addDummy(Vector3.new(0, 5, -50))
				shoot(world, shooter)
				local fx = sent(world, near, "Combat.Fx")
				expect(#fx).toBe(1)
				local payload = fx[1].args[1]
				expect(payload.Shooter).toBe(shooter.UserId)
				expect(payload.Weapon).toBe("Wpn_Rifle_T1")
				expect(payload.Origin == pelletCalls(world)[1].Origin).toBe(true)
				expect(#payload.Ends).toBe(1)
				expect(payload.Ends[1].Z).toBeNear(-49.5, 1e-6) -- 맞은 곳
				expect(#sent(world, far, "Combat.Fx")).toBe(0)
				expect(#sent(world, shooter, "Combat.Fx")).toBe(0)
				expect(#sent(world, nobody, "Combat.Fx")).toBe(0)
			end
		)

		t.test(
			"맞지 않으면 Ends 는 사거리 끝점이고 산탄총은 펠릿 수만큼, MaxEnds 로 잘린다",
			function()
				local world, shooter = newScene({
					Combat = function(section)
						section.Fx.MaxEnds = 3
					end,
				})
				local watcher = spawnOther(world, "Watcher", "Civilian", Vector3.new(30, 5, 0))
				world.fakes.ShopService.setUnlocked(shooter, "Wpn_Shotgun_T1", true)
				world.spawnCharacter(shooter, "Civilian", { position = Vector3.new(0, 5, 0) })
				world.advance(1)
				shoot(world, shooter)
				local payload = sent(world, watcher, "Combat.Fx")[1].args[1]
				expect(#payload.Ends).toBe(3)
				local range = world.Config.Weapons.Wpn_Shotgun_T1.Range
				expect((payload.Ends[1] - payload.Origin).Magnitude).toBeNear(range, 1e-6)
			end
		)
	end)
end
