--!nonstrict
-- WeaponService 시뮬레이션 스펙(실제 소스를 가짜 세계에서 실행). 계약: docs/stages/stage-4.md §3.6, §6, §9.2.
-- 사양 문장: "군대 기본 지급: 소총" / "민간인: 포인트로 해금한 것은 언제든 다시 꺼내 쓴다, 파밍한 것은 잃으면(사망, 진영 전환) 사라진다" /
--   서버 권한: "클라이언트 요청은 전부 서버에서 검증한다"(장착·재장전 리모트).
-- 가짜 SpawnService·ShopService·DataService 를 쓰고 FactionService·RelationService·WeaponService 는 진짜 파일이다.
return function(t)
	local ServiceWorld = require("../../support/ServiceWorld")
	local MapWorld = require("../../support/MapWorld")
	local Vector3 = MapWorld.Vector3
	local expect = t.expect

	local WEAPON_IDS = { "Wpn_Pistol_T1", "Wpn_Smg_T1", "Wpn_Shotgun_T1", "Wpn_Rifle_T1" }

	local function newWorld(config)
		local world = ServiceWorld.new({
			services = { "FactionService", "RelationService", "WeaponService" },
			combat = { fakes = { "SpawnService", "ShopService", "DataService" } },
			config = config,
		})
		expect(world.init()).toBeNil()
		world.Weapon = world.Services.WeaponService
		world.Names = world.load("Shared/Names")
		return world
	end

	-- 시간을 흘리고 Heartbeat 한 번(WeaponTickInterval)
	local function tick(world, seconds)
		world.advance(seconds or 0.2)
		world.heartbeat(world.Config.Combat.WeaponTickInterval)
	end

	local function spawn(world, name, faction, opts)
		local player = world.addPlayer(name)
		local model, humanoid = world.spawnCharacter(player, faction, opts or {})
		return player, model, humanoid
	end

	local function unlock(world, player, ids)
		for _, id in ids do
			world.fakes.ShopService.setUnlocked(player, id, true)
		end
	end

	local function held(model)
		return model:FindFirstChild("HeldWeapon")
	end

	local function ids(view)
		local list = {}
		for _, slot in view.Slots do
			table.insert(list, slot.WeaponId)
		end
		return list
	end

	local function recordReasons(world)
		local reasons = {}
		world.Weapon.LoadoutChanged:Connect(function(_player, reason)
			table.insert(reasons, reason)
		end)
		return reasons
	end

	t.describe("스폰 때 로드아웃 재구성", function()
		t.test(
			"군대 기본 지급은 소총이고 첫 슬롯을 장착한다(출처 Default, 가득 찬 탄창)",
			function()
				local world = newWorld()
				local reasons = recordReasons(world)
				local player, model = spawn(world, "A", "Military")
				local view = world.Weapon.getLoadout(player)
				expect(view.Equipped).toBe(1)
				expect(ids(view)).toEqual({ "Wpn_Rifle_T1" })
				expect(view.Slots[1].Source).toBe("Default")
				expect(view.Slots[1].Mag).toBe(world.Config.Weapons.Wpn_Rifle_T1.MagazineSize)
				expect(view.Slots[1].Reserve).toBe(world.Config.Weapons.Wpn_Rifle_T1.ReserveAmmo)
				expect(world.Weapon.getEquippedWeaponId(player)).toBe("Wpn_Rifle_T1")
				expect(model:GetAttribute("EquippedWeapon")).toBe("Wpn_Rifle_T1")
				expect(reasons).toEqual({ "Spawn" })
			end
		)

		t.test(
			"민간인은 해금한 무기만 받고 슬롯은 Sort 순서이며 출처는 Unlocked, 새 민간인은 무기가 없다",
			function()
				local world = newWorld()
				local fresh = spawn(world, "Fresh", "Civilian")
				expect(world.Weapon.getLoadout(fresh).Slots).toEqual({})
				expect(world.Weapon.getEquippedWeaponId(fresh)).toBeNil()
				local rich = world.addPlayer("Rich")
				unlock(world, rich, { "Wpn_Shotgun_T1", "Wpn_Pistol_T1" })
				world.spawnCharacter(rich, "Civilian")
				local view = world.Weapon.getLoadout(rich)
				expect(ids(view)).toEqual({ "Wpn_Pistol_T1", "Wpn_Shotgun_T1" })
				expect(view.Slots[2].Source).toBe("Unlocked")
				expect(view.Equipped).toBe(1)
			end
		)

		t.test("괴수는 빈 로드아웃이고 무기를 들지 않는다", function()
			local world = newWorld()
			local player, model = spawn(world, "M", "Monster")
			expect(world.Weapon.getLoadout(player).Slots).toEqual({})
			expect(held(model)).toBeNil()
			expect(model:GetAttribute("EquippedWeapon")).toBeNil()
		end)

		t.test(
			"살아 있지 않은 플레이어는 getLoadout·getSnapshot 이 nil, 스폰마다 새로 만든다(탄약 초기화)",
			function()
				local world = newWorld()
				local player = world.addPlayer("A")
				expect(world.Weapon.getLoadout(player)).toBeNil()
				expect(world.Weapon.getSnapshot(player)).toBeNil()
				world.spawnCharacter(player, "Military")
				world.advance(1)
				world.Weapon.tryConsumeShot(player, 1, world.serverTime)
				expect(world.Weapon.getLoadout(player).Slots[1].Mag).toBe(29)
				world.spawnCharacter(player, "Military")
				expect(world.Weapon.getLoadout(player).Slots[1].Mag).toBe(30)
			end
		)

		t.test("낡은 스폰 호출(플레이어의 현재 캐릭터가 아닌 모델)은 무시한다", function()
			local world = newWorld()
			local player = world.addPlayer("A")
			world.select(player, "Military")
			local stale = world.newInstance("Model", "Stale")
			world.fakes.SpawnService.spawned(player, stale, "Military")
			expect(world.Weapon.getLoadout(player)).toBeNil()
		end)
	end)

	t.describe("무기 외형(양손 파지 기준)", function()
		t.test(
			"R15: UpperTorso 에 안정적으로 고정되고 모든 파트가 CanQuery=false 이며 Parent 는 캐릭터",
			function()
				local world = newWorld()
				local _, model = spawn(world, "A", "Military", { rig = "R15", position = Vector3.new(0, 5, 0) })
				local weapon = held(model)
				expect(weapon.Parent == model).toBe(true)
				expect(weapon:GetAttribute("AssetId")).toBe("Wpn_Rifle_T1")
				local hand = model:FindFirstChild("UpperTorso")
				local weld = weapon.PrimaryPart:FindFirstChildOfClass("WeldConstraint")
				expect(weld.Part0 == hand).toBe(true)
				expect(weld.Part1 == weapon.PrimaryPart).toBe(true)
				local offset = world.Config.WeaponPose.ByClass.Rifle.Grip
				local expected = hand.CFrame.Position + Vector3.new(offset[1], offset[2], offset[3])
				expect(weapon:GetPivot().Position == expected).toBe(true)
				local count = 0
				for _, descendant in weapon:GetDescendants() do
					if descendant:IsA("BasePart") then
						count += 1
						expect(descendant.CanQuery).toBe(false)
						expect(descendant.CanCollide).toBe(false)
						expect(descendant.CanTouch).toBe(false)
						expect(descendant.Massless).toBe(true)
						expect(descendant.Anchored).toBe(false)
					end
				end
				expect(count).toBeGreaterThan(0)
			end
		)

		t.test("R6 는 Torso, 몸통과 손이 없으면 HumanoidRootPart 로 안전하게 대체한다", function()
			local world = newWorld()
			local _, r6 = spawn(world, "Six", "Military", { rig = "R6" })
			local arm = r6:FindFirstChild("Torso")
			expect(held(r6).PrimaryPart:FindFirstChildOfClass("WeldConstraint").Part0 == arm).toBe(true)
			local r6Offset = world.Config.WeaponPose.ByClass.Rifle.Grip
			expect(
				held(r6):GetPivot().Position == arm.CFrame.Position + Vector3.new(r6Offset[1], r6Offset[2], r6Offset[3])
			).toBe(true)

			local bare = world.addPlayer("Bare")
			world.select(bare, "Military")
			local model = world.addCharacter(bare, { rig = "R15" })
			model:FindFirstChild("RightHand"):Destroy()
			model:FindFirstChild("UpperTorso"):Destroy()
			world.fakes.SpawnService.spawned(bare, model, "Military")
			local root = model:FindFirstChild("HumanoidRootPart")
			expect(held(model).PrimaryPart:FindFirstChildOfClass("WeldConstraint").Part0 == root).toBe(true)
			local offset = world.Config.Combat.HeldOffset.Root
			expect(
				held(model):GetPivot().Position == root.CFrame.Position + Vector3.new(offset[1], offset[2], offset[3])
			).toBe(true)
		end)

		t.test("Humanoid 가 없는 캐릭터에는 붙이지 않고 경고한다", function()
			local world = newWorld()
			local player = world.addPlayer("A")
			world.select(player, "Military")
			local model, humanoid = world.addCharacter(player, {})
			humanoid:Destroy()
			world.fakes.SpawnService.spawned(player, model, "Military")
			expect(held(model)).toBeNil()
			expect(world.warned("Humanoid")).toBe(true)
		end)

		t.test(
			"장착 무기가 바뀔 때마다 이전 모델을 Destroy 하고 새 모델과 Attribute 로 교체한다",
			function()
				local world = newWorld()
				local player = world.addPlayer("A")
				unlock(world, player, { "Wpn_Pistol_T1", "Wpn_Smg_T1" })
				local model = world.spawnCharacter(player, "Civilian")
				local first = held(model)
				expect(first:GetAttribute("AssetId")).toBe("Wpn_Pistol_T1")
				world.fireEvent(player, "Combat.Equip", 2)
				local second = held(model)
				expect(second ~= first).toBe(true)
				expect(world.isDestroyed(first)).toBe(true)
				expect(second:GetAttribute("AssetId")).toBe("Wpn_Smg_T1")
				expect(model:GetAttribute("EquippedWeapon")).toBe("Wpn_Smg_T1")
				local count = 0
				for _, child in model:GetChildren() do
					if child.Name == "HeldWeapon" then
						count += 1
					end
				end
				expect(count).toBe(1)
			end
		)
	end)

	t.describe("구매 즉시 지급과 프로필 늦은 로드", function()
		t.test(
			"살아 있는 민간인이 무기를 사면 즉시 Unlocked 로 지급되고 첫 무기는 바로 든다",
			function()
				local world = newWorld()
				local reasons = recordReasons(world)
				local player, model = spawn(world, "A", "Civilian")
				expect(held(model)).toBeNil()
				world.fakes.ShopService.unlock(player, "Wpn_Pistol_T1")
				world.flush()
				local view = world.Weapon.getLoadout(player)
				expect(ids(view)).toEqual({ "Wpn_Pistol_T1" })
				expect(view.Slots[1].Source).toBe("Unlocked")
				expect(view.Equipped).toBe(1)
				expect(held(model):GetAttribute("AssetId")).toBe("Wpn_Pistol_T1")
				expect(reasons).toEqual({ "Spawn", "Give" })
				world.fakes.ShopService.unlock(player, "Wpn_Smg_T1")
				expect(ids(world.Weapon.getLoadout(player))).toEqual({ "Wpn_Pistol_T1", "Wpn_Smg_T1" })
				expect(world.Weapon.getEquippedWeaponId(player)).toBe("Wpn_Pistol_T1") -- 이미 들고 있으면 바꾸지 않는다
			end
		)

		t.test(
			"지급하지 않는 경우: 죽었음, 다른 진영 상품, 무기가 아닌 상품, GiveOnUnlock=false",
			function()
				local world = newWorld()
				local dead = spawn(world, "Dead", "Civilian")
				world.setHealth(dead.Character, 0)
				world.fakes.ShopService.unlock(dead, "Wpn_Pistol_T1")
				expect(world.Weapon.getLoadout(dead)).toBeNil()

				local soldier = spawn(world, "Soldier", "Military")
				world.fakes.ShopService.unlock(soldier, "Wpn_Pistol_T1") -- 상품 진영 Civilian ≠ 현재 진영 Military
				expect(ids(world.Weapon.getLoadout(soldier))).toEqual({ "Wpn_Rifle_T1" })

				local civilian = spawn(world, "Civ", "Civilian")
				world.fakes.ShopService.unlock(civilian, "Civ_Vehicle_1")
				expect(world.Weapon.getLoadout(civilian).Slots).toEqual({})

				local off = newWorld({
					Combat = function(section)
						section.Loadout.GiveOnUnlock = false
					end,
				})
				local player = spawn(off, "Off", "Civilian")
				off.fakes.ShopService.unlock(player, "Wpn_Pistol_T1")
				expect(off.Weapon.getLoadout(player).Slots).toEqual({})
			end
		)

		t.test(
			"프로필이 스폰 뒤에 로드되면 해금 무기를 보충한다(이미 가진 무기는 건너뛴다)",
			function()
				local world = newWorld()
				local player = spawn(world, "A", "Civilian")
				world.fakes.ShopService.setUnlocked(player, "Wpn_Pistol_T1", true)
				world.fakes.ShopService.setUnlocked(player, "Wpn_Rifle_T1", true)
				world.fakes.DataService.loadProfile(player)
				world.flush()
				expect(ids(world.Weapon.getLoadout(player))).toEqual({ "Wpn_Pistol_T1", "Wpn_Rifle_T1" })
				local reasons = recordReasons(world)
				world.fakes.DataService.loadProfile(player) -- 다시 와도 중복 지급·신호 없음
				world.flush()
				expect(#world.Weapon.getLoadout(player).Slots).toBe(2)
				expect(reasons).toEqual({})
			end
		)
	end)

	t.describe("giveWeapon · clearFarmed", function()
		t.test("giveWeapon 코드: Invalid·NotAlive·Unknown·BadSource·Duplicate·Full·Ok", function()
			local world = newWorld({
				Combat = function(section)
					section.MaxSlots = 2
				end,
			})
			local player = world.addPlayer("A")
			expect(select(2, world.Weapon.giveWeapon(player, "Wpn_Pistol_T1", "Farmed"))).toBe("NotAlive")
			world.spawnCharacter(player, "Civilian")
			local function give(id, source)
				local ok, code = world.Weapon.giveWeapon(player, id, source)
				return ok, code
			end
			local ok, code = give(5, "Farmed")
			expect(ok).toBe(false)
			expect(code).toBe("Invalid")
			expect(select(2, give("Wpn_Pistol_T1", 7))).toBe("Invalid")
			expect(select(2, world.Weapon.giveWeapon("not a player", "Wpn_Pistol_T1", "Farmed"))).toBe("Invalid")
			expect(select(2, give("Wpn_Nope", "Farmed"))).toBe("Unknown")
			expect(select(2, give("Wpn_Pistol_T1", "Stolen"))).toBe("BadSource")
			expect(give("Wpn_Pistol_T1", "Farmed")).toBe(true)
			expect(select(2, give("Wpn_Pistol_T1", "Farmed"))).toBe("Duplicate")
			expect(give("Wpn_Smg_T1", "Farmed")).toBe(true)
			expect(select(2, give("Wpn_Shotgun_T1", "Farmed"))).toBe("Full")
			expect(ids(world.Weapon.getLoadout(player))).toEqual({ "Wpn_Pistol_T1", "Wpn_Smg_T1" })
		end)

		t.test(
			"clearFarmed 는 Farmed 만 지우고 지운 수를 돌려준다. 장착 무기가 지워지면 외형·Attribute 도 갱신",
			function()
				local world = newWorld()
				local player = world.addPlayer("A")
				unlock(world, player, { "Wpn_Smg_T1" })
				local model = world.spawnCharacter(player, "Civilian")
				world.Weapon.giveWeapon(player, "Wpn_Pistol_T1", "Farmed") -- Sort 로 맨 앞에 들어가고 장착 인덱스는 같은 무기를 가리킨다
				expect(ids(world.Weapon.getLoadout(player))).toEqual({ "Wpn_Pistol_T1", "Wpn_Smg_T1" })
				expect(world.Weapon.getEquippedWeaponId(player)).toBe("Wpn_Smg_T1")
				world.fireEvent(player, "Combat.Equip", 1)
				expect(held(model):GetAttribute("AssetId")).toBe("Wpn_Pistol_T1")
				local reasons = recordReasons(world)
				expect(world.Weapon.clearFarmed(player)).toBe(1)
				expect(ids(world.Weapon.getLoadout(player))).toEqual({ "Wpn_Smg_T1" })
				expect(world.Weapon.getEquippedWeaponId(player)).toBe("Wpn_Smg_T1")
				expect(held(model):GetAttribute("AssetId")).toBe("Wpn_Smg_T1")
				expect(model:GetAttribute("EquippedWeapon")).toBe("Wpn_Smg_T1")
				expect(reasons).toEqual({ "Remove" })
				expect(world.Weapon.clearFarmed(player)).toBe(0) -- 더 지울 것이 없으면 신호도 없다
				expect(reasons).toEqual({ "Remove" })
			end
		)

		t.test(
			"Farmed 로 들고 있던 무기를 상점에서 해금하면 출처가 올라가 clearFarmed 가 지우지 않는다",
			function()
				local world = newWorld()
				local player = world.addPlayer("A")
				world.spawnCharacter(player, "Civilian")
				expect(world.Weapon.giveWeapon(player, "Wpn_Pistol_T1", "Farmed")).toBe(true)
				local reasons = recordReasons(world)
				world.fakes.ShopService.unlock(player, "Wpn_Pistol_T1")
				world.flush()
				expect(ids(world.Weapon.getLoadout(player))).toEqual({ "Wpn_Pistol_T1" })
				expect(reasons).toEqual({ "Give" })
				expect(world.Weapon.clearFarmed(player)).toBe(0)
				expect(ids(world.Weapon.getLoadout(player))).toEqual({ "Wpn_Pistol_T1" })
			end
		)

		t.test(
			"사망하면 Farmed 를 포함한 모든 소지품과 모델이 사라지고, 다음 스폰에 해금 무기만 돌아온다",
			function()
				local world = newWorld()
				local reasons = recordReasons(world)
				local player = world.addPlayer("A")
				unlock(world, player, { "Wpn_Pistol_T1" })
				local model, humanoid = world.spawnCharacter(player, "Civilian")
				world.Weapon.giveWeapon(player, "Wpn_Shotgun_T1", "Farmed")
				local weapon = held(model)
				humanoid.Health = 0
				world.flush()
				expect(world.Weapon.getLoadout(player)).toBeNil()
				expect(world.isDestroyed(weapon)).toBe(true)
				expect(model:GetAttribute("EquippedWeapon")).toBeNil()
				expect(reasons[#reasons]).toBe("Cleared")
				local again = world.spawnCharacter(player, "Civilian")
				expect(ids(world.Weapon.getLoadout(player))).toEqual({ "Wpn_Pistol_T1" })
				expect(held(again):GetAttribute("AssetId")).toBe("Wpn_Pistol_T1")
			end
		)

		t.test(
			"진영 전환(Switch)·이탈(Left)에서도 소지품을 모두 지운다. 최초 선택(Initial)은 건드리지 않는다",
			function()
				local world = newWorld()
				local player, model = spawn(world, "A", "Military")
				local weapon = held(model)
				world.select(player, "Civilian")
				world.flush()
				expect(world.Weapon.getLoadout(player)).toBeNil()
				expect(world.isDestroyed(weapon)).toBe(true)

				local leaver = spawn(world, "B", "Military")
				world.removePlayer(leaver)
				expect(world.Weapon.getLoadout(leaver)).toBeNil()
			end
		)

		t.test("캐릭터가 사망·전환 없이 파괴되어도(Destroying) 소지품을 정리한다", function()
			local world = newWorld()
			local reasons = recordReasons(world)
			local player, model = spawn(world, "A", "Military")
			model:Destroy()
			expect(world.Weapon.getLoadout(player)).toBeNil()
			expect(reasons).toEqual({ "Spawn", "Cleared" })
		end)
	end)

	t.describe("장착·재장전 리모트 검증", function()
		local function civilianWithTwo(config)
			local world = newWorld(config)
			local player = world.addPlayer("A")
			unlock(world, player, { "Wpn_Pistol_T1", "Wpn_Smg_T1" })
			local model = world.spawnCharacter(player, "Civilian")
			return world, player, model
		end

		t.test(
			"Combat.Equip: 존재하는 슬롯이면 장착하고 신호·외형이 바뀐다. 이미 장착 중이면 무시",
			function()
				local world, player = civilianWithTwo()
				local reasons = recordReasons(world)
				world.fireEvent(player, "Combat.Equip", 2)
				expect(world.Weapon.getLoadout(player).Equipped).toBe(2)
				expect(reasons).toEqual({ "Equip" })
				world.fireEvent(player, "Combat.Equip", 2)
				expect(reasons).toEqual({ "Equip" })
			end
		)

		t.test(
			"잘못된 슬롯(범위 밖·정수 아님·문자열·NaN)과 죽은 뒤의 요청은 무시한다",
			function()
				local world, player, model = civilianWithTwo()
				for _, bad in { 3, 99, 1.5, "2", -1, 0 / 0 } do
					world.fireEvent(player, "Combat.Equip", bad)
					expect(world.Weapon.getLoadout(player).Equipped).toBe(1)
				end
				world.setHealth(model, 0)
				world.fireEvent(player, "Combat.Equip", 2)
				expect(world.Weapon.getLoadout(player)).toBeNil()
			end
		)

		t.test("맨손 요청은 무기 외형과 발사 권한을 해제하고 슬롯은 보존한다", function()
			local world, player, model = civilianWithTwo()
			world.fireEvent(player, "Combat.Equip", 0)
			local view = world.Weapon.getLoadout(player)
			expect(view.Equipped).toBeNil()
			expect(#view.Slots).toBe(2)
			expect(model:GetAttribute("EquippedWeapon")).toBeNil()
			world.fireEvent(player, "Combat.Equip", 1)
			expect(world.Weapon.getLoadout(player).Equipped).toBe(1)
		end)

		t.test(
			"무기를 바꾸면 이전 슬롯의 재장전이 취소되고 새 슬롯은 장착 대기(EquipTime)에 들어간다",
			function()
				local world, player = civilianWithTwo()
				world.advance(1)
				world.Weapon.tryConsumeShot(player, 1, world.serverTime) -- 권총 탄창 11/12
				world.fireEvent(player, "Combat.Reload", 1)
				expect(world.Weapon.getLoadout(player).Slots[1].ReloadEndsAt).toBeType("number")
				world.fireEvent(player, "Combat.Equip", 2)
				local view = world.Weapon.getLoadout(player)
				expect(view.Slots[1].ReloadEndsAt).toBeNil()
				expect(view.Slots[1].Mag).toBe(11) -- 전량 재장전: 취소하면 아무것도 옮기지 않는다
				local code = world.Weapon.tryConsumeShot(player, 2, world.serverTime)
				expect(code).toBe("NotReady")
				world.advance(world.Config.Weapons.Wpn_Smg_T1.EquipTime + 0.01)
				expect((world.Weapon.tryConsumeShot(player, 2, world.serverTime))).toBe("Ok")
			end
		)

		t.test(
			"Combat.Reload: 장착 중인 슬롯만, 시작하면 ReloadEndsAt, 시간이 지나면 탄창이 찬다. Full·NoReserve 는 무시",
			function()
				local world, player = civilianWithTwo()
				world.fireEvent(player, "Combat.Reload", 1) -- 가득 참(Full)
				expect(world.Weapon.getLoadout(player).Slots[1].ReloadEndsAt).toBeNil()
				world.advance(1)
				world.Weapon.tryConsumeShot(player, 1, world.serverTime)
				world.fireEvent(player, "Combat.Reload", 2) -- 장착 중이 아닌 슬롯
				expect(world.Weapon.getLoadout(player).Slots[2].ReloadEndsAt).toBeNil()
				local startedAt = world.serverTime
				world.fireEvent(player, "Combat.Reload", 1)
				local cfg = world.Config.Weapons.Wpn_Pistol_T1
				local slot = world.Weapon.getLoadout(player).Slots[1]
				expect(slot.ReloadEndsAt).toBeNear(startedAt + cfg.ReloadTime, 1e-6)
				expect(slot.Mag).toBe(cfg.MagazineSize - 1)
				world.advance(cfg.ReloadTime + 0.01)
				world.heartbeat(world.Config.Combat.WeaponTickInterval)
				slot = world.Weapon.getLoadout(player).Slots[1]
				expect(slot.ReloadEndsAt).toBeNil()
				expect(slot.Mag).toBe(cfg.MagazineSize)
				expect(slot.Reserve).toBe(cfg.ReserveAmmo - 1)
			end
		)

		t.test(
			"재장전 요청 시작에서도 완료를 먼저 반영한다(다음 Heartbeat 를 기다리지 않는다)",
			function()
				local world, player = civilianWithTwo()
				local cfg = world.Config.Weapons.Wpn_Pistol_T1
				world.advance(1)
				world.Weapon.tryConsumeShot(player, 1, world.serverTime)
				world.fireEvent(player, "Combat.Reload", 1)
				world.advance(cfg.ReloadTime + 0.5)
				world.fireEvent(player, "Combat.Reload", 1) -- 앞 재장전은 이미 끝났다 → 가득 차서 Full 로 무시되지만 탄창은 채워져 있다
				expect(world.Weapon.getLoadout(player).Slots[1].Mag).toBe(cfg.MagazineSize)
			end
		)
	end)

	t.describe("스냅샷·전송", function()
		t.test(
			"Heartbeat 가 변경을 모아 본인에게만 보내고 Seq 는 단조 증가, 간격 안에서는 다시 보내지 않는다",
			function()
				local world = newWorld()
				local player = spawn(world, "A", "Military")
				local other = spawn(world, "B", "Military")
				world.heartbeat(world.Config.Combat.WeaponTickInterval)
				local sent = world.firedTo(player, "Combat.State")
				expect(#sent).toBe(1)
				local first = sent[1].args[1]
				expect(first.Seq).toBe(1)
				expect(first.Equipped).toBe(1)
				expect(first.Slots[1].WeaponId).toBe("Wpn_Rifle_T1")
				expect(first.LastFireSeq).toBe(0)
				expect(first.ServerTime).toBe(world.serverTime)
				expect(#world.firedTo(other, "Combat.State")).toBe(1) -- 각자 자기 것만
				world.heartbeat(world.Config.Combat.WeaponTickInterval) -- 변경 없음
				expect(#world.firedTo(player, "Combat.State")).toBe(1)
				world.Weapon.noteFireSeq(player, 3)
				world.heartbeat(world.Config.Combat.WeaponTickInterval) -- 변경은 있지만 StateSendInterval 이 지나지 않았다
				expect(#world.firedTo(player, "Combat.State")).toBe(1)
				tick(world, world.Config.Combat.StateSendInterval + 0.01)
				local all = world.firedTo(player, "Combat.State")
				expect(#all).toBe(2)
				expect(all[2].args[1].Seq).toBeGreaterThan(all[1].args[1].Seq)
				expect(all[2].args[1].LastFireSeq).toBe(3)
			end
		)

		t.test(
			"재장전 중이면 스냅샷 슬롯에 ReloadEndsAt 가 있고, 완료되면 Heartbeat 가 반영해 다시 보낸다",
			function()
				local world = newWorld()
				local player = spawn(world, "A", "Military")
				tick(world)
				world.advance(1)
				world.Weapon.tryConsumeShot(player, 1, world.serverTime)
				world.fireEvent(player, "Combat.Reload", 1)
				tick(world)
				local sent = world.firedTo(player, "Combat.State")
				expect(sent[#sent].args[1].Slots[1].ReloadEndsAt).toBeType("number")
				tick(world, world.Config.Weapons.Wpn_Rifle_T1.ReloadTime)
				sent = world.firedTo(player, "Combat.State")
				expect(sent[#sent].args[1].Slots[1].ReloadEndsAt).toBeNil()
				expect(sent[#sent].args[1].Slots[1].Mag).toBe(world.Config.Weapons.Wpn_Rifle_T1.MagazineSize)
			end
		)

		t.test(
			"살아 있지 않게 되면 빈 Slots 를 한 번만 보낸다. 퇴장한 플레이어에게는 보내지 않는다",
			function()
				local world = newWorld()
				local player, model = spawn(world, "A", "Military")
				tick(world)
				world.setHealth(model, 0)
				tick(world)
				local sent = world.firedTo(player, "Combat.State")
				expect(#sent).toBe(2)
				expect(sent[2].args[1].Slots).toEqual({})
				expect(sent[2].args[1].Equipped).toBeNil()
				tick(world)
				expect(#world.firedTo(player, "Combat.State")).toBe(2)

				local leaver = spawn(world, "B", "Military")
				world.removePlayer(leaver)
				tick(world)
				expect(#world.firedTo(leaver, "Combat.State")).toBe(0)
			end
		)

		t.test("Combat.GetState: 살아 있으면 스냅샷(이후 이벤트보다 새 Seq), 아니면 nil", function()
			local world = newWorld()
			local player = world.addPlayer("A")
			expect(world.invoke(player, "Combat.GetState")).toBeNil()
			world.spawnCharacter(player, "Military")
			local snapshot = world.invoke(player, "Combat.GetState")
			expect(snapshot.Equipped).toBe(1)
			expect(snapshot.Slots[1].Mag).toBe(world.Config.Weapons.Wpn_Rifle_T1.MagazineSize)
			world.heartbeat(world.Config.Combat.WeaponTickInterval) -- 방금 받아 갔으니 같은 내용을 또 보내지 않는다
			expect(#world.firedTo(player, "Combat.State")).toBe(0)
			world.Weapon.noteFireSeq(player, 1)
			tick(world)
			expect(world.firedTo(player, "Combat.State")[1].args[1].Seq).toBeGreaterThan(snapshot.Seq)
		end)

		t.test(
			"getSnapshot 은 리모트로 보내는 것과 같은 모양이다(Seq·LastFireSeq·Equipped·Slots·ServerTime)",
			function()
				local world = newWorld()
				local player = spawn(world, "A", "Military")
				local snapshot = world.Weapon.getSnapshot(player)
				for _, key in { "Seq", "LastFireSeq", "Equipped", "Slots", "ServerTime" } do
					expect(snapshot[key] ~= nil).toBe(true)
				end
				expect(snapshot.Slots[1].Source).toBe("Default")
			end
		)
	end)

	t.describe("CombatService 용 확정 API", function()
		t.test(
			"noteFireSeq: 직전보다 큰 번호만, 차이가 MaxFireSeqGap 이하일 때만. 리스폰 뒤에도 단조",
			function()
				local world = newWorld()
				local gap = world.Config.Combat.MaxFireSeqGap
				local player = spawn(world, "A", "Military")
				expect(world.Weapon.noteFireSeq(player, 1)).toBe(true)
				expect(world.Weapon.noteFireSeq(player, 1)).toBe(false)
				expect(world.Weapon.noteFireSeq(player, 0)).toBe(false)
				expect(world.Weapon.noteFireSeq(player, 5)).toBe(true)
				expect(world.Weapon.noteFireSeq(player, 5 + gap + 1)).toBe(false)
				expect(world.Weapon.noteFireSeq(player, 5 + gap)).toBe(true)
				expect(world.Weapon.noteFireSeq(player, 0 / 0)).toBe(false)
				world.spawnCharacter(player, "Military")
				expect(world.Weapon.noteFireSeq(player, 6)).toBe(false) -- LastFireSeq 는 사망·재스폰에서 유지된다
				expect(world.Weapon.getSnapshot(player).LastFireSeq).toBe(5 + gap)
				expect(world.Weapon.noteFireSeq(world.addPlayer("Unknown"), 1)).toBe(true) -- record 는 접속할 때 만들어진다
				expect(world.Weapon.noteFireSeq({}, 1)).toBe(false)
			end
		)

		t.test(
			"tryConsumeShot 코드: NotAlive·Invalid·NotOwned·NotEquipped·NotReady·Ok·TooSoon·NoAmmo·Reloading",
			function()
				local world = newWorld()
				local player = world.addPlayer("A")
				expect((world.Weapon.tryConsumeShot(player, 1, world.serverTime))).toBe("NotAlive")
				unlock(world, player, { "Wpn_Pistol_T1", "Wpn_Smg_T1" })
				world.spawnCharacter(player, "Civilian")
				expect((world.Weapon.tryConsumeShot(player, 1.5, world.serverTime))).toBe("Invalid")
				expect((world.Weapon.tryConsumeShot(player, 3, world.serverTime))).toBe("NotOwned")
				expect((world.Weapon.tryConsumeShot(player, 2, world.serverTime))).toBe("NotEquipped")
				expect((world.Weapon.tryConsumeShot(player, 1, world.serverTime))).toBe("NotReady")
				world.advance(1)
				local code, info = world.Weapon.tryConsumeShot(player, 1, world.serverTime)
				expect(code).toBe("Ok")
				expect(info.WeaponId).toBe("Wpn_Pistol_T1")
				expect(info.Cfg == world.Config.Weapons.Wpn_Pistol_T1).toBe(true)
				expect(info.Bloom).toBe(0) -- 이 발사 직전의 연사 퍼짐
				expect((world.Weapon.tryConsumeShot(player, 1, world.serverTime))).toBe("TooSoon")
				world.advance(0.14) -- 간격 × (1 - 허용 오차) 이상

				local _, second = world.Weapon.tryConsumeShot(player, 1, world.serverTime)
				expect(second.Bloom).toBeGreaterThan(0) -- 첫 발이 쌓은 퍼짐이 남아 있다
				world.fireEvent(player, "Combat.Reload", 1)
				world.advance(0.5)
				expect((world.Weapon.tryConsumeShot(player, 1, world.serverTime))).toBe("Reloading")
			end
		)

		t.test(
			"탄이 0 이 되는 발사 직후 AutoReloadWhenEmpty 면 곧바로 재장전을 시작하고 NoAmmo 는 예비 탄이 없을 때",
			function()
				local world = newWorld({
					Weapons = function(section)
						section.Wpn_Rifle_T1.MagazineSize = 2
						section.Wpn_Rifle_T1.ReserveAmmo = 2
					end,
				})
				local player = spawn(world, "A", "Military")
				local cfg = world.Config.Weapons.Wpn_Rifle_T1
				local interval = 60 / cfg.RoundsPerMinute
				world.advance(1)
				expect((world.Weapon.tryConsumeShot(player, 1, world.serverTime))).toBe("Ok")
				world.advance(interval)
				expect((world.Weapon.tryConsumeShot(player, 1, world.serverTime))).toBe("Ok")
				local slot = world.Weapon.getLoadout(player).Slots[1]
				expect(slot.Mag).toBe(0)
				expect(slot.ReloadEndsAt).toBeNear(world.serverTime + cfg.ReloadTime, 1e-6)
				world.advance(cfg.ReloadTime + 0.1)
				slot = world.Weapon.getLoadout(player).Slots[1]
				expect(slot.Mag).toBe(2)
				expect(slot.Reserve).toBe(0)
				world.advance(interval)
				expect((world.Weapon.tryConsumeShot(player, 1, world.serverTime))).toBe("Ok")
				world.advance(interval)
				expect((world.Weapon.tryConsumeShot(player, 1, world.serverTime))).toBe("Ok")
				world.advance(interval)
				expect((world.Weapon.tryConsumeShot(player, 1, world.serverTime))).toBe("NoAmmo") -- 예비 탄이 없으면 자동 재장전도 없다
				expect(world.Weapon.getLoadout(player).Slots[1].ReloadEndsAt).toBeNil()
			end
		)
	end)

	t.describe("정리(누수 없음)", function()
		t.test(
			"플레이어가 나가면 모델·소지품이 사라지고, 접속·이탈을 반복해도 Heartbeat 연결은 늘지 않는다",
			function()
				local world = newWorld()
				local baseline = world.RunService.Heartbeat:Count()
				local weapons = {}
				for index = 1, 4 do
					local player, model = spawn(world, "P" .. index, "Military")
					table.insert(weapons, { player = player, model = held(model) })
				end
				for _, entry in weapons do
					world.removePlayer(entry.player)
					expect(world.isDestroyed(entry.model)).toBe(true)
					expect(world.Weapon.getLoadout(entry.player)).toBeNil()
				end
				tick(world)
				expect(world.RunService.Heartbeat:Count()).toBe(baseline)
				expect(#world.warnings).toBe(0)
				expect(#world.taskErrors).toBe(0)
			end
		)

		t.test(
			"무기 ID 목록은 Data/Weapons 와 같고 스폰한 모든 무기는 모델을 만든다(4종 각각)",
			function()
				for _, id in WEAPON_IDS do
					local world = newWorld({
						Combat = function(section)
							section.Loadout.Defaults.Military = { id }
						end,
					})
					local _, model = spawn(world, "A", "Military")
					expect(held(model):GetAttribute("AssetId")).toBe(id)
				end
			end
		)
	end)
end
