--!nonstrict
-- 10b 건설 서버 연결부 변이 시험(계약 §9): 핵심 줄을 일부러 망가뜨린 BuildService·PlacementProbe·AlarmScan 사본이 "잡히는지" 확인한다.
-- 서버 소스는 Roblox 연결부라서 변이한 소스를 ServiceWorld 의 가짜 세계에서 world.runSource 로 실행한다(서비스는 overrides 로 갈아 끼우고, 서비스 폴더 밖 도우미 모듈은 patches 로 함수만 얹는다).
-- 시나리오를 원본과 변이체에 돌려서 원본은 기대값과 같고 변이체는 달라야 한다(변이체가 오류로 죽는 것도 잡힌 것). 순수 규칙(BuildLedger·BuildPlacement·AlarmTrigger)의 변이는 build_logic_mutation.
-- 33·49(설치자 직접 비교)는 RelationService 가 같은 사람을 같은 클랜으로 답해 겹치므로, RelationService 가 없는 세계에서 시험한다.
return function(t)
	local ServiceWorld = require("../../support/ServiceWorld")
	local BuildWorld = require("../../support/BuildWorld")
	local Mutate = require("../../support/Mutate")
	local Vector3 = require("../../support/MapWorld").Vector3
	local expect = t.expect

	local Names = t.load("shared/Names")
	local BuildCfg = t.load("shared/Config/Build")
	local PLACE, ALARM, WALL = BuildCfg.Place, BuildCfg.Alarm, BuildCfg.Structures.Wall
	local PLATE = BuildCfg.Structures.PressurePlate
	local SERVICES =
		{ "FactionService", "RelationService", "CombatService", "VehicleService", "ProjectileService", "BuildService" }
	local MINIMAL = { "FactionService", "BuildService" } -- RelationService 없음
	local SX, SZ = BuildWorld.SITE[1], BuildWorld.SITE[2]
	local PX, PZ = SX + 6, SZ
	local BIG = 100000

	local TARGETS = {
		BuildService = { path = "src/server/Services/BuildService.luau", kind = "service" },
		PlacementProbe = {
			path = "src/server/Build/PlacementProbe.luau",
			kind = "module",
			patch = "Server/Build/PlacementProbe",
		},
		AlarmScan = { path = "src/server/Build/AlarmScan.luau", kind = "module", patch = "Server/Build/AlarmScan" },
	}

	-- mutation = { Target, Edits = { { 찾을 문자열, 바꿀 문자열 }... } } (없으면 원본) / scenario = { Services?, Big?, Debug?, Build?, Patches? }
	local function newWorld(mutation, scenario)
		local target = mutation ~= nil and TARGETS[mutation.Target] or nil
		local pending = {}
		local patches = table.clone(scenario.Patches or {})
		if target ~= nil and target.kind == "module" then
			patches[target.patch] = function(module)
				for key, value in pending do
					module[key] = value
				end
			end
		end
		local world = ServiceWorld.new({
			services = scenario.Services or SERVICES,
			build = true,
			patches = patches,
			config = {
				Build = function(section)
					local kinds = if scenario.Big then { "Wall", "PressurePlate", "Tripwire" } else {}
					for _, kind in kinds do
						section.Structures[kind].Hp = BIG
						section.Limits.PerPlayerKind[kind] = 10
					end
					if scenario.Build ~= nil then
						scenario.Build(section)
					end
				end,
				Debug = scenario.Debug or function() end,
			},
			overrides = function(w)
				if target == nil then
					return {}
				end
				local source = t.readFile(target.path)
				for _, edit in mutation.Edits do
					source = Mutate.source(source, edit[1], edit[2])
				end
				if target.kind == "service" then
					return { [mutation.Target] = w.runSource(source, w.servicesFolder) }
				end
				for key, value in w.runSource(source, w.serverBuildFolder) do
					pending[key] = value
				end
				return {}
			end,
		})
		expect(world.init()).toBeNil()
		world.start()
		return world
	end

	----------------------------------------------------------------------
	-- 시나리오 도우미
	----------------------------------------------------------------------
	local function wait(world)
		world.stepBuildTime(PLACE.Cooldown + 0.5)
	end

	local function put(world, player, kind, dx, dz, yaw)
		local _, result, id = world.buildPlace(player, kind, SX + dx, SZ + dz, yaw or 0)
		return result, id
	end

	-- 설치자가 (x, z + 8) 에 서서 (x, z) 에 짓는다
	local function putAt(world, player, kind, x, z)
		world.standAt(player, x, z + 8)
		local _, result, id = world.buildPlace(player, kind, x, z, 0)
		return result, id
	end

	local function lastRay(world)
		return world.raycastCalls[#world.raycastCalls]
	end

	local function record(signal)
		local list = {}
		signal:Connect(function(...)
			table.insert(list, { ... })
		end)
		return list
	end

	local function hpLoss(world, id)
		return BIG - world.buildService().getStructure(id).Hp
	end

	local function ignoreKeepOut(section)
		section.Build.IgnoreKeepOut = true
	end

	-- 벽 하나(PX, PZ)를 세우고 (x, y, z) 근처 폭발. attacker 는 호출자가 정한다. 돌려주는 값: 벽이 잃은 HP
	local function blast(world, owner, attacker, o)
		o = o or {}
		local _, id = put(world, owner, "Wall", 6, 0)
		local z = SZ + WALL.Footprint.d / 2 + 3
		world.explode({
			Position = Vector3.new(PX, world.buildGroundY() + 1 + (o.up or 0), z),
			Attacker = attacker,
			Kind = o.Kind,
			Radius = 16,
		})
		return hpLoss(world, id)
	end

	-- 감압판 하나(PX, PZ)가 있는 세계: 설치자, Alarmed 기록
	local function plateWorld(world)
		local owner = world.addBuilder("O")
		wait(world)
		putAt(world, owner, "PressurePlate", PX, PZ)
		return owner, record(world.buildService().Alarmed)
	end

	-- 설치자 O + 같은 클랜 F + 다른 클랜 R, 감압판 둘, 낯선 사람 S·S2(알림 시험용)
	local function clanWorld(world)
		local who = {
			Owner = world.addBuilder("O"),
			Friend = world.addBuilder("F", 0, 60),
			Rival = world.addBuilder("R", 0, 120),
		}
		world.setClan(who.Owner, "A")
		world.setClan(who.Friend, "A")
		world.setClan(who.Rival, "B")
		wait(world)
		putAt(world, who.Owner, "PressurePlate", PX, PZ)
		wait(world)
		putAt(world, who.Owner, "PressurePlate", PX + 12, PZ)
		who.Stranger, who.Other = world.addSoldier("S", 6, 200), world.addSoldier("S2", 6, 260)
		world.clearBuildSends()
		return who
	end

	-- 경보 시나리오: 감압판 세계에서 act 를 한 뒤 Alarmed 횟수
	local function alarm(act, expected, o)
		o = o or {}
		return {
			Expected = expected,
			Services = o.Services,
			Run = function(world)
				local owner, alarmed = plateWorld(world)
				act(world, owner)
				return #alarmed
			end,
		}
	end

	-- 설치한 뒤 철거하고 read 를 읽는 시나리오
	local function removal(read, expected)
		return {
			Expected = expected,
			Run = function(world)
				local owner = world.addBuilder("A")
				local _, wall = put(world, owner, "Wall", 6, 0)
				local model = world.buildModel(wall)
				wait(world)
				local _, plate = put(world, owner, "PressurePlate", 6, 12)
				wait(world)
				world.buildRemove(owner, wall)
				world.buildRemove(owner, plate)
				return read(world, owner, model)
			end,
		}
	end

	-- 폭발 시나리오: 벽을 하나 세우고 setup 이 돌려준 공격자의 폭발
	local function blasting(setup, expected, o)
		o = o or {}
		return {
			Expected = expected,
			Big = true,
			Build = o.Build,
			Run = function(world)
				local owner = world.addBuilder("A")
				return blast(world, owner, setup(world, owner), o)
			end,
		}
	end

	-- 설치한 뒤 act 를 하고 남은 건설물 수
	local function lifecycle(act)
		return {
			Expected = 0,
			Run = function(world)
				local owner = world.addBuilder("A")
				put(world, owner, "Wall", 6, 0)
				act(world, owner)
				return #world.structures()
			end,
		}
	end

	----------------------------------------------------------------------
	-- 시나리오 표: Run(world) → 값, Expected = 원본이 돌려줘야 하는 값
	----------------------------------------------------------------------
	local S = {}
	S.dead = {
		Expected = "NotAlive",
		Run = function(world)
			local player, model = world.addBuilder("A")
			model:FindFirstChildOfClass("Humanoid").Health = 0
			return (put(world, player, "Wall", 6, 0))
		end,
	}
	S.held = {
		Expected = "NotReady",
		Run = function(world)
			local player = world.addBuilder("A")
			world.setSpawnHeld(true)
			return (put(world, player, "Wall", 6, 0))
		end,
	}
	S.cooldown = {
		Expected = "Cooldown",
		Run = function(world)
			local player = world.addBuilder("A")
			put(world, player, "Wall", 6, 0)
			return (put(world, player, "Wall", 6, 14))
		end,
	}
	S.ids = {
		Expected = "Ok",
		Run = function(world)
			local player = world.addBuilder("A")
			put(world, player, "Wall", 6, 0)
			wait(world)
			return (put(world, player, "Wall", 6, 14))
		end,
	}
	S.kindLimit = {
		Expected = "KindLimit",
		Run = function(world)
			local player = world.addBuilder("A")
			for index = 1, 3 do
				wait(world)
				put(world, player, "PressurePlate", index * 5, 8)
			end
			wait(world)
			return (put(world, player, "PressurePlate", 20, 8))
		end,
	}
	S.tooFar = {
		Expected = "TooFar",
		Run = function(world)
			return (put(world, world.addBuilder("A"), "Wall", PLACE.MaxDistance + 6, 0))
		end,
	}
	S.water = {
		Expected = "Water",
		Run = function(world)
			local player = world.addBuilder("A")
			world.setBuildGround({ Y = world.buildGroundY(), Material = "Water" })
			return (put(world, player, "Wall", 6, 0))
		end,
	}
	S.rayChars = {
		Expected = true,
		Run = function(world)
			local player, model = world.addBuilder("A")
			put(world, player, "Wall", 6, 0)
			return table.find(lastRay(world).Filter, model) ~= nil
		end,
	}
	S.rayFolder = {
		Expected = true,
		Run = function(world)
			local player = world.addBuilder("A")
			put(world, player, "Wall", 6, 0)
			wait(world)
			put(world, player, "PressurePlate", 6, 12)
			return table.find(lastRay(world).Filter, world.buildFolder()) ~= nil
		end,
	}
	S.rayWater = {
		Expected = false,
		Run = function(world)
			put(world, world.addBuilder("A"), "Wall", 6, 0)
			return lastRay(world).IgnoreWater
		end,
	}
	S.rayOrigin = {
		Expected = PLACE.RayStartHeight,
		Run = function(world)
			local player, model = world.addBuilder("A")
			put(world, player, "Wall", 6, 0)
			return lastRay(world).Origin.Y - model.PrimaryPart.Position.Y
		end,
	}
	S.keepBase = {
		Expected = "KeepOut",
		Run = function(world)
			local x, z = world.baseEdge("BaseA", 10)
			return (putAt(world, world.addBuilder("A"), "PressurePlate", x, z))
		end,
	}
	S.keepSpawn = {
		Expected = "KeepOut",
		Run = function(world)
			local x, z = world.spawnXZ("Civilian")
			return (putAt(world, world.addBuilder("A"), "PressurePlate", x + 5, z))
		end,
	}
	S.lazyStatic = {
		Expected = "KeepOut",
		Run = function(world)
			local player = world.addBuilder("A")
			world.installBases({ BuildWorld.simpleBase("Far", SX + 500, SZ + 500, { w = 20, d = 20 }) }) -- Ready 없이 계획만 바뀐다
			local x, z = world.baseEdge("Far", 10)
			return (putAt(world, player, "PressurePlate", x, z))
		end,
	}
	S.gap = {
		Expected = "Blocked",
		Run = function(world)
			local player = world.addBuilder("A")
			put(world, player, "Wall", 6, 0)
			wait(world)
			return (put(world, player, "Wall", 6 + WALL.Footprint.w + PLACE.OverlapMargin * 2 - 0.1, 0))
		end,
	}
	S.sameSpot = {
		Expected = "Blocked",
		Run = function(world)
			local player = world.addBuilder("A")
			put(world, player, "Wall", 6, 0)
			wait(world)
			return (put(world, player, "Wall", 6, 0))
		end,
	}
	S.charWall = {
		Expected = "Blocked",
		Run = function(world)
			local player, bystander = world.addBuilder("A"), world.addBuilder("B", 20, 0)
			world.standAt(bystander, PX, SZ + WALL.Footprint.d / 2 + PLACE.CharacterClearance - 0.1)
			return (put(world, player, "Wall", 6, 0))
		end,
	}
	S.charPlate = {
		Expected = "Ok",
		Run = function(world)
			local player = world.addBuilder("A")
			world.addBuilder("B", 6, 0)
			return (put(world, player, "PressurePlate", 6, 0))
		end,
	}
	S.building = {
		Expected = "Blocked",
		Debug = ignoreKeepOut,
		Run = function(world)
			local center = world.buildingCenter("FarmHouseA")
			return (putAt(world, world.addBuilder("A"), "Wall", center.X, center.Z))
		end,
	}
	S.structure = {
		Expected = "Blocked",
		Debug = ignoreKeepOut,
		Run = function(world)
			local hq, player = world.structureCenter("BaseA/Hq"), world.addBuilder("A")
			world.standAt(player, hq.X + 20, hq.Z)
			return (select(2, world.buildPlace(player, "PressurePlate", hq.X, hq.Z, 0)))
		end,
	}
	S.yaw = {
		Expected = 15,
		Run = function(world)
			local _, id = put(world, world.addBuilder("A"), "Wall", 6, 0, 22)
			return world.buildService().getStructure(id).Box.Yaw
		end,
	}
	S.anchored = {
		Expected = true,
		Run = function(world)
			local _, id = put(world, world.addBuilder("A"), "Wall", 6, 0)
			for _, part in world.buildModel(id):GetDescendants() do
				if part:IsA("BasePart") and not part.Anchored then
					return false
				end
			end
			return true
		end,
	}
	S.plateCollide = {
		Expected = true,
		Run = function(world)
			local _, id = put(world, world.addBuilder("A"), "PressurePlate", 6, 0)
			for _, part in world.buildModel(id):GetDescendants() do
				if part:IsA("BasePart") and part.CanCollide ~= false then
					return false
				end
			end
			return true
		end,
	}
	S.attrs = {
		Expected = "truetruetruetrue",
		Run = function(world)
			local player = world.addBuilder("A")
			local model = world.buildModel(select(2, put(world, player, "Wall", 6, 0)))
			return tostring(model:GetAttribute(Names.Attr.OwnerUserId) == player.UserId)
				.. tostring(model:GetAttribute(Names.Attr.BuildHpRatio) == 1)
				.. tostring(world.CollectionService:HasTag(model, Names.Tag.PlayerBuild))
				.. tostring(model.Parent == world.buildFolder())
		end,
	}
	S.pivot = {
		Expected = WALL.PivotHeight,
		Run = function(world)
			local _, id = put(world, world.addBuilder("A"), "Wall", 6, 0)
			return world.buildModel(id):GetPivot().Position.Y - world.buildGroundY()
		end,
	}
	S.modelFail = {
		Expected = "Failed:0",
		Patches = {
			["Shared/ModelFactory"] = function(module)
				module.create = function()
					error("모델 생성 실패(시험)")
				end
			end,
		},
		Run = function(world)
			local player = world.addBuilder("A")
			return (put(world, player, "Wall", 6, 0)) .. ":" .. world.buildGetState(player).Counts.Wall
		end,
	}
	S.removeOwner = {
		Expected = "NotOwner",
		Run = function(world)
			local owner, other = world.addBuilder("A"), world.addBuilder("B", 0, 5)
			local _, id = put(world, owner, "Wall", 6, 0)
			return (select(2, world.buildRemove(other, id)))
		end,
	}
	S.removeFar = {
		Expected = "TooFar",
		Run = function(world)
			local owner = world.addBuilder("A")
			local _, id = put(world, owner, "Wall", 6, 0)
			world.standAt(owner, PX + BuildCfg.Remove.MaxDistance + 1, SZ)
			return (select(2, world.buildRemove(owner, id)))
		end,
	}
	S.removeGrid = removal(function(world)
		return world.buildCounters().Structures
	end, 0)
	S.removeDevices = removal(function(world)
		return world.buildCounters().Devices
	end, 0)
	S.removeModel = removal(function(world, _, model)
		return world.isDestroyed(model)
	end, true)
	S.removeLedger = removal(function(world, owner)
		return world.buildGetState(owner).Counts.Wall
	end, 0)
	S.bullet = {
		Expected = 0,
		Run = function(world)
			local _, id = put(world, world.addBuilder("A"), "Wall", 6, 0)
			return world.buildService().damageStructure(id, 10, { Kind = "Bullet" })
		end,
	}
	S.allyDirect = { -- RelationService 가 없는 세계: 설치자 본인은 아군(직접 비교)
		Expected = 0,
		Services = MINIMAL,
		Run = function(world)
			local owner = world.addBuilder("A")
			local _, id = put(world, owner, "Wall", 6, 0)
			return world.buildService().damageStructure(id, 10, { Kind = "Heavy", Attacker = owner })
		end,
	}
	S.allyClan = blasting(function(world, owner)
		local friend = world.addBuilder("F", 0, 300)
		world.setClan(owner, "A")
		world.setClan(friend, "A")
		return friend
	end, 0)
	S.blastMelee = blasting(function() end, 0, { Kind = "Melee" })
	S.blastVertical = blasting(function() end, 0, { up = 6 + 17 })
	S.blastWeapon = blasting(function() end, 2400)
	S.blastMult = blasting(function() end, 1200, {
		Build = function(section)
			section.Blast.HeavyDamageMultiplier = 0.5
		end,
	})
	S.blastCap = {
		Expected = BuildCfg.Blast.MaxStructuresPerBlast,
		Big = true,
		Run = function(world)
			local owner, ids = world.addBuilder("A"), {}
			for index = 1, BuildCfg.Blast.MaxStructuresPerBlast + 2 do
				wait(world)
				ids[index] = select(2, putAt(world, owner, "PressurePlate", SX + index * 6, SZ + 8))
			end
			world.explode({ Position = Vector3.new(PX, world.buildGroundY() + 1, SZ + 8), Radius = 60 })
			local hit = 0
			for _, id in ids do
				hit += if hpLoss(world, id) > 0 then 1 else 0
			end
			return hit
		end,
	}
	S.meleeDamage = {
		Expected = 100 * BuildCfg.Melee.DamageMultiplier,
		Big = true,
		Run = function(world)
			local owner = world.addBuilder("A")
			local _, id = put(world, owner, "Wall", 6, 0)
			local monster = world.addBuildMonster(PX, SZ + 30)
			local origin = Vector3.new(PX, world.buildGroundY() + 15, SZ + 10)
			world.monsterAttack(monster, { Origin = origin, Range = 30, AttackDamage = 100 })
			return hpLoss(world, id)
		end,
	}
	S.hpWrites = {
		Expected = 1,
		Build = function(section)
			section.Structures.Wall.Hp = 1000
		end,
		Run = function(world)
			local _, id = put(world, world.addBuilder("A"), "Wall", 6, 0)
			world.buildService().damageStructure(id, 10, { Kind = "Melee" })
			world.buildService().damageStructure(id, 10, { Kind = "Melee" })
			return world.buildCounters().AttrWrites
		end,
	}
	S.destroyed = {
		Expected = true,
		Build = function(section)
			section.Structures.Wall.Hp = 40
		end,
		Run = function(world)
			local _, id = put(world, world.addBuilder("A"), "Wall", 6, 0)
			world.buildService().damageStructure(id, 100, { Kind = "Melee" })
			return world.buildService().getStructure(id) == nil
		end,
	}
	S.signals = {
		Expected = "1,1,1",
		Big = true,
		Run = function(world)
			local owner, service = world.addBuilder("A"), world.buildService()
			local placed, damaged, removed = record(service.Placed), record(service.Damaged), record(service.Removed)
			local _, id = put(world, owner, "Wall", 6, 0)
			service.damageStructure(id, 5, { Kind = "Melee" })
			world.buildRemove(owner, id)
			return #placed .. "," .. #damaged .. "," .. #removed
		end,
	}
	S.factionSwitch = lifecycle(function(world, owner)
		world.select(owner, "Military")
	end)
	S.leave = lifecycle(function(world, owner)
		world.removePlayer(owner)
	end)
	S.mapRegen = lifecycle(function(world)
		world.regenerateMap()
	end)
	S.snapshot = {
		Expected = "nil1",
		Run = function(world)
			local owner, soldier = world.addBuilder("A"), world.addSoldier("S", 0, 50)
			put(world, owner, "Wall", 6, 0)
			world.stepBuildTime(1)
			return tostring(world.buildGetState(soldier)) .. world.buildGetState(owner).Counts.Wall
		end,
	}
	S.noScan = {
		Expected = 0,
		Run = function(world)
			world.addBuilder("A")
			world.stepBuild(5)
			return world.buildCounters().AlarmScans
		end,
	}
	S.alarmCooldown = alarm(function(world)
		world.standAt(world.addSoldier("S", 6, 0), PX, PZ)
		world.stepBuildTime(2)
	end, 1)
	local function ownerStands(world, owner)
		world.standAt(owner, PX, PZ)
		world.stepBuild(3)
	end
	S.alarmOwnerDirect = alarm(ownerStands, 0, { Services = MINIMAL }) -- RelationService 가 없는 세계
	S.alarmClan = alarm(function(world, owner)
		local friend = world.addBuilder("F", 6, 40)
		world.setClan(owner, "A")
		world.setClan(friend, "A")
		world.standAt(friend, PX, PZ)
		world.stepBuild(3)
	end, 0)
	S.alarmJump = alarm(function(world)
		local far = ALARM.TeleportDistance / 2 + 1
		world.crossPath(world.addSoldier("J", 6 - far, 0), PX - far, PZ, PX + far, PZ)
	end, 0)
	S.alarmRespawn = alarm(function(world)
		local runner, model = world.addBuilder("R", -14, 0)
		world.standAt(runner, PX - 20, PZ)
		world.stepBuild()
		model:FindFirstChildOfClass("Humanoid").Health = 0
		world.stepBuild()
		world.addHuman(runner, { faction = "Civilian", position = world.buildRoot(PX + 20, PZ) })
		world.stepBuild()
	end, 0)
	S.alarmFlying = alarm(function(world)
		world.addBuildMonster(PX, PZ, { flying = true })
		world.stepBuild(2)
	end, 0)
	S.alarmRadius = alarm(function(world)
		world.standAt(
			world.addSoldier("N", 6, 40),
			PX + PLATE.Footprint.w / 2 + ALARM.Candidates.Human.Radius - 0.2,
			PZ
		)
		world.stepBuild()
	end, 1)
	S.alarmReach = alarm(function(world)
		local top = world.buildGroundY() + PLATE.Footprint.h
		world.standAt(world.addSoldier("H", 6, 0), PX, PZ, top + ALARM.Candidates.Human.ReachAbove + 2)
		world.stepBuild(2)
	end, 0)
	S.alarmDeadStand = alarm(function(world)
		local dead, model = world.addSoldier("D", 6, 0)
		model:FindFirstChildOfClass("Humanoid").Health = 0
		world.standAt(dead, PX, PZ)
		world.stepBuild(2)
	end, 0)
	S.throttle = {
		Expected = 2, -- 첫 경보가 설치자 + 같은 클랜 F 에게 2 건, 간격 안의 둘째 경보는 아무에게도 안 간다
		Run = function(world)
			local who = clanWorld(world)
			world.standAt(who.Stranger, PX, PZ)
			world.stepBuild()
			world.standAt(who.Stranger, PX + 60, PZ + 60)
			world.stepBuildTime(ALARM.NotifyMinInterval - 1)
			world.standAt(who.Other, PX + 12, PZ)
			world.stepBuild()
			return #world.buildSends()
		end,
	}
	S.notifyClan = {
		Expected = "o1f1r0",
		Run = function(world)
			local who = clanWorld(world)
			world.standAt(who.Stranger, PX, PZ)
			world.stepBuild()
			local to = world.buildAlarmsTo
			return "o" .. #to(who.Owner) .. "f" .. #to(who.Friend) .. "r" .. #to(who.Rival)
		end,
	}

	----------------------------------------------------------------------
	-- 변이 표: { 이름, Target, { { 찾을 문자열, 바꿀 문자열 }... }, 시나리오 이름 }
	----------------------------------------------------------------------
	-- 변이 표: "이름@@대상@@시나리오@@찾을 문자열@@바꿀 문자열[@@찾을 문자열@@바꿀 문자열 ...]" (대상 B = BuildService · P = PlacementProbe · A = AlarmScan, 찾을 문자열은 소스에 정확히 한 번 있어야 한다)
	local TARGET_OF = { B = "BuildService", P = "PlacementProbe", A = "AlarmScan" }
	local MUTANTS = {
		"1 생존 판정 삭제@@B@@dead@@Alive = isAlive(player, humanoid),@@Alive = true,",
		"2 준비 판정 삭제@@B@@held@@Ready = plan ~= nil and not (@@Ready = true or (",
		"3 쿨다운 기록 삭제@@B@@cooldown@@record.LastPlaceAt = now@@record.LastPlaceAt = nil",
		'4 개수 상한 입력 삭제@@B@@kindLimit@@LimitCode = BuildLedger.canAdd(@@LimitCode = "Ok" or BuildLedger.canAdd(',
		"5 사거리 입력 삭제@@B@@tooFar@@then horizontalDistance(rootPosition, x, z)@@then 0",
		"6 Raycast 캐릭터 제외 삭제@@P@@rayChars@@table.insert(exclude, character)@@local _ = character",
		"7 물 무시로 바꾸기@@P@@rayWater@@params.IgnoreWater = false@@params.IgnoreWater = true",
		"8 물 판정 삭제@@P@@water@@IsWater = hit.Material == WATER_MATERIAL,@@IsWater = false,",
		"9 Raycast 건설물 폴더 제외 삭제@@P@@rayFolder@@table.insert(exclude, builds)@@local _ = builds",
		"10 Raycast 시작 높이 삭제@@P@@rayOrigin@@rootY + place.RayStartHeight@@rootY",
		"11 금지 반경 끄기 반전@@B@@keepBase@@IgnoreKeepOut ~= true@@IgnoreKeepOut == true",
		"12 겹침 질의 여유 삭제@@B@@gap@@local reach = margin * 2@@local reach = 0",
		"13 벽 끼임 점검 삭제@@B@@charWall@@overlaps += PlacementProbe@@overlaps += 0 * PlacementProbe",
		"14 경보 장치도 끼임으로 센다@@B@@charPlate@@if class ~= CLASS_ALARM then@@if true then",
		"15 정적 장애물 무시@@B@@building@@local other = staticBoxes[key]@@local other = nil",
		"16 건설물 격자 등록 삭제@@B@@sameSpot@@SpatialGrid.insert(buildGrid, id,@@SpatialGrid.insert(SpatialGrid.new(1), id,",
		"17 방향 맞춤 삭제@@B@@yaw@@BuildPlacement.snapYaw(Config.Build, yaw) :: number@@yaw",
		"18 앵커 삭제@@B@@anchored@@descendant.Anchored = true@@descendant.Anchored = false",
		"19 경보 장치 충돌 끄기 삭제@@B@@plateCollide@@descendant.CanCollide = false@@descendant.CanCollide = true",
		"20 소유자 Attribute 삭제@@B@@attrs@@Names.Attr.OwnerUserId, ownerUserId)@@Names.Attr.OwnerUserId, 0)",
		'21 태그 삭제@@B@@attrs@@AddTag(model, Names.Tag.PlayerBuild)@@AddTag(model, "X")',
		"22 부모 폴더 바꾸기@@B@@attrs@@model.Parent = buildsFolder()@@model.Parent = workspace",
		"23 지면 위 피벗 높이 삭제@@B@@pivot@@groundY + Config.Build.Structures[kind].PivotHeight@@groundY",
		"24 Id 번호 증가 삭제@@B@@ids@@idCounter += 1@@idCounter += 0",
		"25 모델 실패 때 장부 되돌림 삭제@@B@@modelFail@@if model == nil then\n\t\tBuildLedger.remove(ledger, id)@@if model == nil then\n\t\tlocal _ = id",
		"26 철거 소유자 판정 삭제@@B@@removeOwner@@then tostring(structure.OwnerUserId) else nil@@then tostring(player.UserId) else nil",
		"27 철거 거리 입력 삭제@@B@@removeFar@@then horizontalDistance(root.Position,@@then 0 * horizontalDistance(root.Position,",
		"28 제거 때 건설물 격자 지우기 삭제@@B@@removeGrid@@SpatialGrid.remove(buildGrid, id)@@local _ = id",
		"29 제거 때 장치 수 줄이기 삭제@@B@@removeDevices@@deviceCount -= 1@@deviceCount -= 0",
		"30 제거 때 모델 파괴 삭제@@B@@removeModel@@record.Model:Destroy()@@local _ = record",
		"31 제거 때 장부 지우기 삭제@@B@@removeLedger@@structures[id] = nil\n\tBuildLedger.remove(ledger, id)@@structures[id] = nil",
		"32 피해 종류 규칙 삭제@@B@@bullet@@if not BuildLedger.damageAllowed(@@if false and BuildLedger.damageAllowed(",
		"33 설치자 직접 아군 판정 삭제@@B@@allyDirect@@if attacker.UserId == record.OwnerUserId then@@if false then",
		"34 클랜원 아군 판정 삭제@@B@@allyClan@@relationService.areSameClan(owner, attacker) == true@@false",
		"35 폭발은 Heavy 만 규칙 삭제@@B@@blastMelee@@kind ~= KIND_HEAVY or @@",
		"36 폭발 건설물 수 상한 삭제@@B@@blastCap@@index > blast.MaxStructuresPerBlast@@false",
		"37 폭발 수직 거리 삭제@@B@@blastVertical@@local vertical = math.max(@@local vertical = 0 * math.max(",
		"38 폭발 피해 배율 삭제@@B@@blastMult@@) * blast.HeavyDamageMultiplier@@) * 1",
		"39 폭발 무기 설정 삭제@@B@@blastWeapon@@weaponDamage = projectile.ExplosionDamage@@weaponDamage = weaponDamage",
		"40 근접 공격력 배율 삭제@@B@@meleeDamage@@StructureMelee.damageFor(melee, stats.AttackDamage)@@stats.AttackDamage",
		"41 Attribute 쓰기 스로틀 삭제@@B@@hpWrites@@publishedRatio[record.Id] == value@@false",
		"42 HP 0 제거 삭제@@B@@destroyed@@if result.Destroyed then@@if false then",
		"43 진영 전환 정리 삭제@@B@@factionSwitch@@reason == FACTION_SWITCH_REASON or newFaction ~= FACTION_CIVILIAN@@false",
		"44 이탈 정리 삭제(Left·비민간·PlayerRemoving 셋 다)@@B@@leave@@reason == FACTION_LEFT_REASON then@@false then"
			.. "@@ or newFaction ~= FACTION_CIVILIAN@@"
			.. "@@onPlayerRemoving(player: Player)\n\tBuildService.clearOwner(player.UserId, REMOVE_OWNER_LEFT)@@onPlayerRemoving(player: Player)\n\tlocal _ = 0",
		"45 맵 재생성 정리 삭제@@B@@mapRegen@@clearAll(REMOVE_MAP)@@local _ = 0",
		"46 계획 변경 재구성 삭제@@B@@lazyStatic@@buildStatic(false) -- 계획이 바뀌었으면@@local _ = 0 --",
		"47 장치 쿨다운 삭제@@B@@alarmCooldown@@Config.Build.Alarm.DeviceCooldown * cooldownScale()@@0",
		"48 장치 발동 시각 기록 삭제@@B@@alarmCooldown@@lastTriggerAt[record.Id] = now@@local _ = now",
		"49 설치자 직접 제외 삭제@@B@@alarmOwnerDirect@@if tostring(record.OwnerUserId) == candidateKey then@@if false then",
		"50 같은 클랜 제외 삭제@@B@@alarmClan@@relationService.areSameClan(owner, candidate) == true@@false",
		"51 장치 없을 때 점검 생략 삭제@@B@@noScan@@local wantCandidates = deviceCount > 0@@local wantCandidates = true",
		"52 수신자별 간격 삭제@@B@@throttle@@playerRecord.LastNoticeAt = now@@local _ = now",
		"53 클랜 수신자 삭제@@B@@notifyClan@@recipients(ownerKey, memberKeys)@@recipients(ownerKey, nil)",
		"54 온라인 클랜 멤버 대신 모든 접속자@@B@@notifyClan@@clanService.getOnlineMembers(clanId, true)@@Players:GetPlayers()",
		"55 스냅샷 진영 판정 삭제@@B@@snapshot@@Players or factionService.getFaction(player) ~= FACTION_CIVILIAN@@Players",
		'56 스냅샷 개수 소유자 바꾸기@@B@@snapshot@@ledger, tostring(player.UserId)),@@ledger, "0"),',
		"57 Placed 신호 삭제@@B@@signals@@BuildService.Placed:Fire(@@local _ = table.pack(",
		"58 Removed 신호 삭제@@B@@signals@@BuildService.Removed:Fire(@@local _ = table.pack(",
		"59 Damaged 신호 삭제@@B@@signals@@BuildService.Damaged:Fire(@@local _ = table.pack(",
		"60 건물 높이 삭제@@P@@building@@MaxY = groundY + height,@@MaxY = groundY,",
		'61 스폰 점 삭제@@P@@keepSpawn@@type(plan.Spawn) == "table"@@false',
		"62 기지 영역 삭제@@P@@keepBase@@table.insert(data.Bases, {@@table.insert({}, {",
		"63 기지 구조물 삭제@@P@@structure@@base.Structures or {}@@{}",
		"64 순간이동 보정 삭제@@A@@alarmJump@@not AlarmTrigger.teleported(candidateFrom, to, alarm.TeleportDistance)@@true",
		"65 죽은 사람 직전 위치 삭제 삭제@@A@@alarmRespawn@@last[player] = nil@@local _ = 0",
		"66 비행 괴수 구분 삭제@@A@@alarmFlying@@character:GetAttribute(Names.Attr.MonsterFlying) == true@@false",
		"67 후보 반경 삭제@@A@@alarmRadius@@Radius = body.Radius,@@Radius = 0,",
		"68 후보 높이 삭제@@A@@alarmReach@@ReachAbove = body.ReachAbove,@@ReachAbove = 1000,",
		"69 생존 판정 삭제(AlarmScan)@@A@@alarmDeadStand@@or humanoid.Health <= 0@@or false",
	}

	local function parse(line)
		local fields = string.split(line, "@@")
		local edits = {}
		for index = 4, #fields, 2 do
			table.insert(edits, { fields[index], fields[index + 1] })
		end
		return { Name = fields[1], Target = TARGET_OF[fields[2]], Scenario = fields[3], Edits = edits }
	end

	t.describe("원본은 시나리오 기대값과 같다", function()
		local names = {}
		for name in S do
			table.insert(names, name)
		end
		table.sort(names)
		for _, name in names do
			t.test(name, function()
				local scenario = S[name]
				expect(scenario.Run(newWorld(nil, scenario))).toEqual(scenario.Expected)
			end)
		end
	end)

	t.describe("변이체는 시나리오 결과가 달라진다(변이를 잡는다)", function()
		for _, line in MUTANTS do
			local mutant = parse(line)
			t.test("변이 " .. mutant.Name, function()
				local scenario = S[mutant.Scenario]
				expect(scenario).never.toBeNil()
				local ok, result = pcall(function()
					return scenario.Run(newWorld(mutant, scenario))
				end)
				if ok then
					expect(result).never.toEqual(scenario.Expected) -- 같으면 이 변이를 시험이 놓친 것이다
				end -- 변이체가 오류로 죽는 것도 "잡힌" 것이다
			end)
		end
	end)
end
