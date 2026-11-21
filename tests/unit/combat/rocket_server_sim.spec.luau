--!nonstrict
-- D-399 군인 로켓 발사기(Wpn_Rocket_T1) 서버 시뮬레이션: 실제 WeaponService·CombatService·ProjectileService 소스를 가짜 세계에서 실행한다.
-- 사양(사용자 요청 2026-11-21 2단계): 군인 진영 보병이 드는 게임 무기 1종. 직선 투사체, 단발 장전, 전차·괴수에게 큰 피해. 판정은 서버가 검증한다.
-- 확인하는 것: 지급(해금 전·후·산 직후·민간 제외)·발사(서버 원점·직선 중력 0·방향 그대로 위아래 포함·속도·폭발 설정·FireSeq)·단발 장전(탄창 1·예비 4·장전 시간)·
--   위조한 방향 거절·소총은 그대로 즉시 명중·폭발 피해(괴수·전차 발수)·소총 선택 저장과 무관.
-- 확인하지 못하는 것: 실제 화면의 로켓 모양·연기·손에 든 모양 → PROGRESS.md 의 사용자 직접 확인 목록.
local ServiceWorld = require("../../support/ServiceWorld")
local MapWorld = require("../../support/MapWorld")

return function(t)
	local Vector3 = MapWorld.Vector3
	local expect = t.expect
	local ROCKET = "Wpn_Rocket_T1"
	local RIFLE = "Wpn_Rifle_T1"
	local FORWARD = Vector3.new(0, 0, -1)
	local DT = 1 / 60

	local function direction(pitchDegrees)
		local pitch = math.rad(pitchDegrees)
		return Vector3.new(0, math.sin(pitch), -math.cos(pitch))
	end

	local function pitchOf(vector)
		return math.deg(math.asin(vector.Y / vector.Magnitude))
	end

	-- config: { 섹션 = 함수 }. 퍼짐은 전부 0(방향을 정확히 시험한다)
	local function newWorld(config)
		local sections = {
			Weapons = function(section)
				for _, cfg in section do
					cfg.Spread, cfg.MovingSpreadAdd, cfg.SpreadPerShot, cfg.MaxSpread = 0, 0, 0, 0
				end
			end,
		}
		for name, fn in config or {} do
			local previous = sections[name]
			sections[name] = if previous ~= nil
				then function(section)
					previous(section)
					fn(section)
				end
				else fn
		end
		local world = ServiceWorld.new({
			services = {
				"FactionService",
				"RelationService",
				"WeaponService",
				"CombatService",
				"VehicleService",
				"ProjectileService",
			},
			projectile = true,
			config = sections,
		})
		expect(world.init()).toBeNil()
		world.start()
		world.Weapon = world.Services.WeaponService
		world.Combat = world.Services.CombatService
		world.Projectile = world.Services.ProjectileService
		world.requests = {}
		local original = world.Projectile.spawn
		world.Projectile.spawn = function(req)
			table.insert(world.requests, req)
			return original(req)
		end
		return world
	end

	-- 군인 사격자(원점 (0,5,0)). unlocked = true 면 스폰 전에 로켓 발사기를 해금한다
	local function soldier(world, unlocked, faction)
		local player = world.addPlayer("Soldier")
		if unlocked then
			world.fakes.ShopService.setUnlocked(player, ROCKET, true)
		end
		local model, humanoid = world.spawnCharacter(player, faction or "Military", { position = Vector3.new(0, 5, 0) })
		world.advance(1)
		return player, model, humanoid
	end

	local function ids(player, world)
		local list = {}
		for _, slot in world.Weapon.getLoadout(player).Slots do
			table.insert(list, slot.WeaponId)
		end
		return list
	end

	local function fire(world, player, slot, vector, seq)
		world.fireEvent(player, "Combat.Fire", slot, vector or FORWARD, world.serverTime, seq or 1)
	end

	local function equip(world, player, slot)
		world.fireEvent(player, "Combat.Equip", slot)
		world.advance(1) -- 장착 대기
	end

	local function rejected(world)
		return world.Combat.getStats().Rejected
	end

	t.describe("지급: 군인이 해금하면 소총과 함께 추가 슬롯으로 받는다", function()
		t.test("해금 전에는 기본 소총 하나뿐이다", function()
			local world = newWorld()
			local player = soldier(world, false)
			expect(ids(player, world)).toEqual({ RIFLE })
		end)

		t.test(
			"해금하고 스폰하면 슬롯 1 = 소총, 슬롯 2 = 로켓 발사기(탄창 1·예비 4, 출처 Unlocked)",
			function()
				local world = newWorld()
				local player = soldier(world, true)
				expect(ids(player, world)).toEqual({ RIFLE, ROCKET })
				local slot = world.Weapon.getLoadout(player).Slots[2]
				local cfg = world.Config.Weapons[ROCKET]
				expect(slot.Mag).toBe(cfg.MagazineSize)
				expect(slot.Mag).toBe(1)
				expect(slot.Reserve).toBe(cfg.ReserveAmmo)
				expect(slot.Source).toBe("Unlocked")
				expect(world.Weapon.getEquippedWeaponId(player)).toBe(RIFLE) -- 스폰하면 소총을 든다
			end
		)

		t.test(
			"살아 있는 동안 상점에서 사면 바로 추가 슬롯으로 들어오고 든 소총은 그대로다",
			function()
				local world = newWorld()
				local player = soldier(world, false)
				world.fakes.ShopService.unlock(player, ROCKET)
				expect(ids(player, world)).toEqual({ RIFLE, ROCKET })
				expect(world.Weapon.getEquippedWeaponId(player)).toBe(RIFLE)
			end
		)

		t.test("민간인은 군 상품이라 해금 기록이 있어도 받지 못한다", function()
			local world = newWorld()
			local player = soldier(world, true, "Civilian")
			for _, id in ids(player, world) do
				expect(id ~= ROCKET).toBe(true)
			end
			world.fakes.ShopService.unlock(player, ROCKET)
			for _, id in ids(player, world) do
				expect(id ~= ROCKET).toBe(true)
			end
		end)

		t.test(
			"로켓 발사기는 소총 선택 슬롯이 아니다: Equipment.SelectRifle 로 고를 수 없다",
			function()
				local world = newWorld()
				local player = soldier(world, true)
				expect(world.invoke(player, "Equipment.SelectRifle", ROCKET)).toBe(false)
				expect(ids(player, world)).toEqual({ RIFLE, ROCKET })
			end
		)

		t.test(
			"슬롯 키로 로켓 발사기를 들고 소총으로 돌아온다(추가 슬롯 장착은 기존 규칙)",
			function()
				local world = newWorld()
				local player = soldier(world, true)
				equip(world, player, 2)
				expect(world.Weapon.getEquippedWeaponId(player)).toBe(ROCKET)
				equip(world, player, 1)
				expect(world.Weapon.getEquippedWeaponId(player)).toBe(RIFLE)
			end
		)
	end)

	t.describe(
		"발사: 서버 원점에서 직선 투사체(중력 0), 방향은 위아래 포함 그대로",
		function()
			t.test(
				"요청 모양: 폭발 종류·속도·수명·사거리·폭발 수치는 설정, FireSeq 는 발사 번호, 사격자 캐릭터는 무시",
				function()
					local world = newWorld()
					local player, model = soldier(world, true)
					equip(world, player, 2)
					fire(world, player, 2, FORWARD, 7)
					local req = world.requests[1]
					expect(req ~= nil).toBe(true)
					local cfg = world.Config.Weapons[ROCKET]
					local p = cfg.Projectile
					expect(req.WeaponId).toBe(ROCKET)
					expect(req.Kind).toBe("Explosion")
					expect(req.Gravity).toBe(0)
					expect(req.Velocity.Magnitude).toBeNear(p.Speed, 1e-6)
					expect(req.Lifetime).toBe(p.Lifetime)
					expect(req.MaxRange).toBe(p.MaxRange)
					expect(req.FireSeq).toBe(7)
					expect(req.Attacker == player).toBe(true)
					expect(req.Explosion.Radius).toBe(p.ExplosionRadius)
					expect(req.Explosion.FullRadius).toBe(p.ExplosionFullRadius)
					expect(req.Explosion.EdgeRatio).toBe(p.ExplosionEdgeRatio)
					expect(req.Explosion.Damage).toBe(p.ExplosionDamage)
					local ignored = false
					for _, instance in req.IgnoreInstances do
						ignored = ignored or instance == model
					end
					expect(ignored).toBe(true)
					-- 방향은 정면(퍼짐 0)
					expect(req.Velocity.X).toBeNear(0, 1e-6)
					expect(req.Velocity.Y).toBeNear(0, 1e-6)
					expect(req.Velocity.Z).toBeLessThan(0)
				end
			)

			t.test(
				"원점은 서버가 정한다: 눈(Head) 위치 + MuzzleOffset(클라이언트 원점은 받지도 쓰지도 않는다)",
				function()
					local world = newWorld()
					local player = soldier(world, true)
					equip(world, player, 2)
					world.fireEvent(player, "Combat.Fire", 2, FORWARD, world.serverTime, 1, Vector3.new(500, 500, 500))
					local req = world.requests[1]
					local offset = world.Config.Weapons[ROCKET].MuzzleOffset
					local head = player.Character:FindFirstChild("Head").Position
					expect(req.Origin == head + Vector3.new(offset[1], offset[2], -offset[3])).toBe(true)
				end
			)

			t.test(
				"직선: 설정 중력이 남아 있어도 발사 중력은 0 이고 위아래 각이 그대로 실린다(수평으로만 나가지 않는다)",
				function()
					local world = newWorld({
						Weapons = function(section)
							section[ROCKET].Projectile.Gravity = 30
						end,
					})
					local player = soldier(world, true)
					equip(world, player, 2)
					fire(world, player, 2, direction(25), 1)
					local req = world.requests[1]
					expect(req.Gravity).toBe(0)
					expect(pitchOf(req.Velocity)).toBeNear(25, 1e-6)
				end
			)

			t.test("아래 방향도 그대로(-30°)", function()
				local world = newWorld()
				local player = soldier(world, true)
				equip(world, player, 2)
				fire(world, player, 2, direction(-30), 1)
				expect(pitchOf(world.requests[1].Velocity)).toBeNear(-30, 1e-6)
			end)

			t.test("소총은 그대로 즉시 명중이다: 투사체를 만들지 않는다", function()
				local world = newWorld()
				local player = soldier(world, true)
				fire(world, player, 1, FORWARD, 1)
				expect(#world.requests).toBe(0)
				expect(world.Combat.getStats().Shots).toBe(1)
			end)

			t.test("위조한 방향(영벡터·NaN·길이 이상)은 거절하고 탄을 쓰지 않는다", function()
				local world = newWorld()
				local player = soldier(world, true)
				equip(world, player, 2)
				fire(world, player, 2, Vector3.new(0, 0, 0), 1)
				fire(world, player, 2, Vector3.new(0 / 0, 0, -1), 2)
				fire(world, player, 2, Vector3.new(0, 0.4, -0.5), 3)
				expect(#world.requests).toBe(0)
				expect(rejected(world).BadDirection).toBe(2) -- 영벡터·길이 0.64. NaN 은 리모트 인자 검사(Net)가 먼저 버린다
				expect(world.Weapon.getLoadout(player).Slots[2].Mag).toBe(1)
			end)

			t.test("차량에 앉아 있으면 쏠 수 없다(소지품 무기는 걷는 중에만)", function()
				local world = newWorld()
				local player, _, humanoid = soldier(world, true)
				equip(world, player, 2)
				humanoid.SeatPart = world.newInstance("Seat", "Seat")
				fire(world, player, 2, FORWARD, 1)
				expect(#world.requests).toBe(0)
			end)
		end
	)

	t.describe("단발 장전: 탄창 1발, 예비 4발, 쏠 때마다 장전", function()
		t.test(
			"한 발 쏘면 탄창이 비고 자동 재장전이 시작되어 장전 시간이 지나야 다시 쏜다",
			function()
				local world = newWorld()
				local player = soldier(world, true)
				equip(world, player, 2)
				local cfg = world.Config.Weapons[ROCKET]
				fire(world, player, 2, FORWARD, 1)
				expect(#world.requests).toBe(1)
				local view = world.Weapon.getLoadout(player).Slots[2]
				expect(view.Mag).toBe(0)
				expect(view.ReloadEndsAt ~= nil).toBe(true)
				-- 장전 중에 또 쏘면 거절(탄이 없다)
				world.advance(cfg.ReloadTime * 0.5)
				fire(world, player, 2, FORWARD, 2)
				expect(#world.requests).toBe(1)
				-- 장전이 끝나면 쏜다
				world.advance(cfg.ReloadTime)
				world.heartbeat(world.Config.Combat.WeaponTickInterval)
				expect(world.Weapon.getLoadout(player).Slots[2].Mag).toBe(1)
				expect(world.Weapon.getLoadout(player).Slots[2].Reserve).toBe(cfg.ReserveAmmo - 1)
				fire(world, player, 2, FORWARD, 3)
				expect(#world.requests).toBe(2)
			end
		)

		t.test("예비 4발을 다 쓰면(탄창 1 + 예비 4 = 총 5발) 더 못 쏜다", function()
			local world = newWorld()
			local player = soldier(world, true)
			equip(world, player, 2)
			local cfg = world.Config.Weapons[ROCKET]
			for shot = 1, cfg.MagazineSize + cfg.ReserveAmmo do
				fire(world, player, 2, FORWARD, shot)
				world.advance(cfg.ReloadTime + 0.5)
				world.heartbeat(world.Config.Combat.WeaponTickInterval)
			end
			expect(#world.requests).toBe(cfg.MagazineSize + cfg.ReserveAmmo)
			fire(world, player, 2, FORWARD, 99)
			expect(#world.requests).toBe(cfg.MagazineSize + cfg.ReserveAmmo)
		end)
	end)

	t.describe("폭발 피해: 괴수·전차에게 큰 피해(서버 ProjectileService 가 확정)", function()
		-- 정면 distance studs 앞에 목표를 두고 로켓을 쏴 터질 때까지 흘린다
		local function shootAt(world, player, distance)
			equip(world, player, 2)
			fire(world, player, 2, FORWARD, 1)
			expect(#world.requests).toBe(1)
			for _ = 1, math.ceil(distance / world.Config.Weapons[ROCKET].Projectile.Speed / DT) + 30 do
				world.stepFrames(1, DT)
			end
		end

		t.test("괴수 정면 100 studs: 폭발 중심에서 한 발 피해(1200)에 가깝게 들어간다", function()
			local world = newWorld()
			local player = soldier(world, true)
			local monster = world.addTarget({
				Kind = "Monster",
				Position = Vector3.new(0, 5, -100),
				Health = 100000,
				BodySize = { 6, 6, 6 },
			})
			shootAt(world, player, 100)
			local damage = world.Config.Weapons[ROCKET].Projectile.ExplosionDamage
			expect(monster.lost()).toBeGreaterThan(damage * 0.8)
			expect(monster.lost()).toBeLessThan(damage + 1)
		end)

		t.test(
			"전차(체력 3000): 두 발로는 살고 세 발에 파괴된다 — 전차·괴수에게 큰 피해",
			function()
				local world = newWorld()
				local player = soldier(world, true)
				local tank = world.addTarget({
					Kind = "Vehicle",
					VehicleId = "Mil_Tank_T1",
					Position = Vector3.new(0, 5, -100),
					Faction = "Monster",
				})
				local cfg = world.Config.Weapons[ROCKET]
				local health = world.Config.Vehicle.Stats.Mil_Tank_T1.MaxHealth
				expect(math.ceil(health / cfg.Projectile.ExplosionDamage)).toBe(3)
				equip(world, player, 2)
				for shot = 1, 3 do
					fire(world, player, 2, FORWARD, shot)
					for _ = 1, 90 do
						world.stepFrames(1, DT)
					end
					world.advance(cfg.ReloadTime + 0.5)
					world.heartbeat(world.Config.Combat.WeaponTickInterval)
					if shot < 3 then
						expect(tank.vehicleHealth()).toBeGreaterThan(0)
					end
				end
				expect(tank.vehicleHealth()).toBeLessThan(1)
			end
		)
	end)
end
