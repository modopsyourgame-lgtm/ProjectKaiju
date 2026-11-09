--!nonstrict
-- CombatService 발사 검증 시뮬레이션 스펙(실제 소스를 가짜 세계에서 실행). 계약: docs/stages/stage-4.md §3.7(onFire 1~9), §6, §9.2.
-- 사양 문장: "서버 권한: 데미지는 서버에서만 확정한다. 클라이언트 요청은 전부 서버에서 검증한다." /
--   서버 검증 = "접속 중·생존·진영·스폰 게이트·seq 단조·시각 편차·방향·무기 보유·장착·탄창·재장전·간격" 위반은 조용히 무시하고 카운터만 센다 /
--   "서버가 총구 위치에서 방향에 서버 난수 산탄을 더해 쏜다"(클라이언트 원점은 받지도 쓰지도 않는다).
-- 가짜 SpawnService·ShopService·PointsService 를 쓰고 FactionService·RelationService·WeaponService·CombatService 는 진짜 파일이다.
return function(t)
	local ServiceWorld = require("../../support/ServiceWorld")
	local MapWorld = require("../../support/MapWorld")
	local Vector3 = MapWorld.Vector3
	local expect = t.expect

	local FORWARD = Vector3.new(0, 0, -1)

	-- 퍼짐 없는 무기 설정(광선 방향을 정확히 시험하려고 전부 0 으로 둔다). spreadOn = true 면 원래 값
	local function newWorld(spreadOn, extraConfig)
		local config = {
			Weapons = function(section)
				if spreadOn then
					return
				end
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
		return world
	end

	-- 군대 사격자 한 명(원점 (0,5,0), 장착 대기가 끝난 뒤)
	local function newScene(spreadOn, extraConfig)
		local world = newWorld(spreadOn, extraConfig)
		local shooter = world.addPlayer("Shooter")
		local model, humanoid = world.spawnCharacter(shooter, "Military", { position = Vector3.new(0, 5, 0) })
		world.advance(1)
		return world, shooter, model, humanoid
	end

	-- Combat.Fire 를 쏜다(시각 기본 = 서버 시각)
	local function fire(world, player, slot, direction, seq, clientTime, ...)
		world.fireEvent(player, "Combat.Fire", slot, direction or FORWARD, clientTime or world.serverTime, seq, ...)
	end

	-- 발사마다 첫 Raycast 는 눈→총구 선분 검사(펠릿이 아님)이므로 펠릿 호출만 본다.
	local function pelletCalls(world)
		return table.move(world.raycastCalls, 2, #world.raycastCalls, 1, {})
	end

	local function rejected(world)
		return world.Combat.getStats().Rejected
	end

	local function mag(world, player, slot)
		return world.Weapon.getLoadout(player).Slots[slot or 1].Mag
	end

	t.describe("서버가 원점을 정한다(클라이언트 원점은 받지도 쓰지도 않는다)", function()
		t.test(
			"원점 = 서버가 아는 눈(Head) 위치 + MuzzleOffset(조준 방향 기준). 5번째 인자(클라이언트 원점)는 무시한다",
			function()
				local world, shooter = newScene()
				fire(world, shooter, 1, FORWARD, 1, nil, Vector3.new(500, 500, 500))
				expect(#pelletCalls(world)).toBe(1)
				local cfg = world.Config.Weapons.Wpn_Rifle_T1
				local head = shooter.Character:FindFirstChild("Head").Position
				local offset = cfg.MuzzleOffset
				-- 북쪽(0,0,-1)을 보면 오른쪽 = +X, 위 = +Y
				local expected = head + Vector3.new(offset[1], offset[2], -offset[3])
				expect(pelletCalls(world)[1].Origin == expected).toBe(true)
				expect(pelletCalls(world)[1].Direction.Magnitude).toBeNear(cfg.Range, 1e-6)
			end
		)

		t.test("Head 가 없으면 루트 + EyeHeightFallback 을 눈 위치로 쓴다", function()
			local world, shooter, model = newScene()
			model:FindFirstChild("Head"):Destroy()
			fire(world, shooter, 1, FORWARD, 1)
			local root = model:FindFirstChild("HumanoidRootPart").Position
			local offset = world.Config.Weapons.Wpn_Rifle_T1.MuzzleOffset
			local eye = root + Vector3.new(0, world.Config.Combat.EyeHeightFallback, 0)
			expect(pelletCalls(world)[1].Origin == eye + Vector3.new(offset[1], offset[2], -offset[3])).toBe(true)
		end)

		t.test("발사마다 먼저 눈 → 총구 선분을 한 번 쏜다(사격자 캐릭터 제외)", function()
			local world, shooter, model = newScene()
			fire(world, shooter, 1, FORWARD, 1)
			local offset = world.Config.Weapons.Wpn_Rifle_T1.MuzzleOffset
			local head = shooter.Character:FindFirstChild("Head").Position
			local check = world.raycastCalls[1]
			expect(check.Origin == head).toBe(true)
			expect(check.Direction.X).toBeNear(offset[1], 1e-9)
			expect(check.Direction.Y).toBeNear(offset[2], 1e-9)
			expect(check.Direction.Z).toBeNear(-offset[3], 1e-9)
			expect(check.FilterType == world.Enum.RaycastFilterType.Exclude).toBe(true)
			expect(check.Filter[1] == model).toBe(true)
			expect(#world.raycastCalls).toBe(2) -- 검사 1 + 펠릿 1
		end)

		t.test(
			"눈과 총구 사이(또는 총구를 감싼)의 얇은 벽: 원점을 눈으로 물려 탄이 그 벽에서 막히고 벽 너머 적은 안전하다",
			function()
				local world, shooter = newScene()
				local blocked = {}
				world.Combat.BulletBlocked:Connect(function(_, hit, position)
					table.insert(blocked, { hit, position })
				end)
				local head = shooter.Character:FindFirstChild("Head").Position
				-- 눈(z=0)에서 0.3 앞부터 0.4 두께: 총구(앞 0.6)가 벽 안에 놓인다. 벽에 바짝 붙어 쏘는 경우
				local wall = world.addPart(Vector3.new(0, head.Y, -0.5), Vector3.new(10, 10, 0.4), "ThinWall")
				local dummy, humanoid = world.addDummy(Vector3.new(0, 5, -20))
				fire(world, shooter, 1, FORWARD, 1)
				expect(humanoid.Health).toBe(500)
				expect(#blocked).toBe(1)
				expect(blocked[1][1] == wall).toBe(true)
				expect(pelletCalls(world)[1].Origin == head).toBe(true) -- 총구가 아니라 눈에서 쐈다
				expect(dummy ~= nil).toBe(true)
			end
		)

		t.test("눈 → 총구가 트여 있으면 원점은 그대로 총구 점이다", function()
			local world, shooter = newScene()
			local head = shooter.Character:FindFirstChild("Head").Position
			world.addPart(Vector3.new(0, head.Y, -3), Vector3.new(10, 10, 0.4), "FarWall") -- 총구 앞쪽 멀리의 벽은 영향 없음
			fire(world, shooter, 1, FORWARD, 1)
			local offset = world.Config.Weapons.Wpn_Rifle_T1.MuzzleOffset
			expect(pelletCalls(world)[1].Origin == head + Vector3.new(offset[1], offset[2], -offset[3])).toBe(true)
		end)

		t.test(
			"방향은 서버가 정규화한다: 길이 1 ± DirectionLengthTolerance 안이면 받는다",
			function()
				local world, shooter = newScene()
				fire(world, shooter, 1, Vector3.new(0, 0, -1.04), 1)
				expect(#pelletCalls(world)).toBe(1)
				expect(pelletCalls(world)[1].Direction.Unit.Z).toBeNear(-1, 1e-9)
			end
		)

		t.test(
			"레이캐스트 매개변수: 사격자 캐릭터 제외(Exclude)·IgnoreWater 는 Config, 사거리 = min(Range, MaxRange)",
			function()
				local world, shooter, model = newScene(false, {
					Combat = function(section)
						section.MaxRange = 100
					end,
				})
				fire(world, shooter, 1, FORWARD, 1)
				local call = pelletCalls(world)[1]
				expect(call.FilterType == world.Enum.RaycastFilterType.Exclude).toBe(true)
				expect(call.Filter[1] == model).toBe(true)
				expect(call.IgnoreWater).toBe(world.Config.Combat.IgnoreWater)
				expect(call.Direction.Magnitude).toBeNear(100, 1e-6)
			end
		)

		t.test(
			"발사당 Raycast 는 펠릿 수만큼(소총 1, 산탄총 8)이고 막힘·통과가 없으면 더 쏘지 않는다",
			function()
				local world, shooter = newScene()
				world.fakes.ShopService.setUnlocked(shooter, "Wpn_Shotgun_T1", true)
				world.spawnCharacter(shooter, "Civilian")
				world.advance(1)
				world.Weapon.giveWeapon(shooter, "Wpn_Rifle_T1", "Farmed")
				fire(world, shooter, 1, FORWARD, 1) -- 슬롯 1 = 해금한 산탄총(Sort 30), 슬롯 2 = 파밍한 소총(Sort 40)
				expect(#pelletCalls(world)).toBe(world.Config.Weapons.Wpn_Shotgun_T1.Pellets)
				world.clearRaycastCalls()
				world.fireEvent(shooter, "Combat.Equip", 2)
				world.advance(1)
				fire(world, shooter, 2, FORWARD, 2)
				expect(#pelletCalls(world)).toBe(1)
			end
		)

		t.test(
			"퍼짐은 서버 난수: 정지 중 산탄 펠릿은 Spread 안, 이동 중이면 MovingSpreadAdd 만큼 더 넓은 상한 안",
			function()
				local function maxAngle(world, aim)
					local angle = 0
					for _, c in pelletCalls(world) do
						local cosine = c.Direction.Unit:Dot(aim)
						angle = math.max(angle, math.deg(math.acos(math.clamp(cosine, -1, 1))))
					end
					return angle
				end
				local world, shooter = newScene(true)
				world.fakes.ShopService.setUnlocked(shooter, "Wpn_Shotgun_T1", true)
				world.spawnCharacter(shooter, "Civilian", { position = Vector3.new(0, 5, 0) })
				world.advance(1)
				local cfg = world.Config.Weapons.Wpn_Shotgun_T1
				fire(world, shooter, 1, FORWARD, 1)
				local still = maxAngle(world, FORWARD)
				expect(still).toBeLessThanOrEqual(cfg.Spread + 1e-6)
				expect(still).toBeGreaterThan(0.01) -- 펠릿마다 방향이 다르다(서버 난수)
				world.clearRaycastCalls()
				world.advance(2)
				world.setVelocity(shooter.Character, Vector3.new(10, 0, 0))
				fire(world, shooter, 1, FORWARD, 2)
				local moving = maxAngle(world, FORWARD)
				expect(moving).toBeLessThanOrEqual(math.min(cfg.MaxSpread, cfg.Spread + cfg.MovingSpreadAdd) + 1e-6)
			end
		)
	end)

	t.describe("검증 순서와 거절(조용히 무시 + 카운터)", function()
		-- 각 사례: 무엇이 어긋나는지 만드는 함수(발사까지 포함)와 기대 사유. 어느 경우도 탄은 소모되지 않는다.
		local cases = {
			{
				"seq 가 직전과 같으면 BadSeq",
				"BadSeq",
				function(world, shooter)
					fire(world, shooter, 1, FORWARD, 5)
					world.advance(1)
					fire(world, shooter, 1, FORWARD, 5)
				end,
				1,
			},
			{
				"seq 가 직전보다 작으면 BadSeq",
				"BadSeq",
				function(world, shooter)
					fire(world, shooter, 1, FORWARD, 5)
					world.advance(1)
					fire(world, shooter, 1, FORWARD, 4)
				end,
				1,
			},
			{
				"seq 가 MaxFireSeqGap 이상 뛰면 BadSeq",
				"BadSeq",
				function(world, shooter)
					fire(world, shooter, 1, FORWARD, world.Config.Combat.MaxFireSeqGap + 1)
				end,
				0,
			},
			{
				"SpawnService 단계가 Alive 가 아니면 NotAlive",
				"NotAlive",
				function(world, shooter)
					world.fakes.SpawnService.setPhase(shooter, "Dead")
					fire(world, shooter, 1, FORWARD, 1)
				end,
				0,
			},
			{
				"스폰 게이트가 닫혀 있으면 NotAlive",
				"NotAlive",
				function(world, shooter)
					world.fakes.SpawnService.holdSpawns("map")
					fire(world, shooter, 1, FORWARD, 1)
				end,
				0,
			},
			{
				"Humanoid 체력이 0 이면(아직 Died 전) NotAlive",
				"NotAlive",
				function(world, shooter, model)
					world.humanoidOf(model).state.diedMode = "manual"
					world.setHealth(model, 0)
					fire(world, shooter, 1, FORWARD, 1)
				end,
				0,
			},
			{
				"진영이 없으면 NotAlive",
				"NotAlive",
				function(world)
					local stranger = world.addPlayer("Stranger")
					world.addCharacter(stranger, {})
					world.fakes.SpawnService.setPhase(stranger, "Alive")
					fire(world, stranger, 1, FORWARD, 1)
				end,
				0,
			},
			{
				"클라이언트 시각이 서버 시각과 MaxClientTimeSkew 넘게 다르면 BadTime",
				"BadTime",
				function(world, shooter)
					fire(world, shooter, 1, FORWARD, 1, world.serverTime + world.Config.Combat.MaxClientTimeSkew + 1)
				end,
				0,
			},
			{
				"방향 길이가 허용 오차를 벗어나면 BadDirection",
				"BadDirection",
				function(world, shooter)
					fire(world, shooter, 1, Vector3.new(0, 0, -2), 1)
				end,
				0,
			},
			{
				"방향이 영벡터이면 BadDirection",
				"BadDirection",
				function(world, shooter)
					fire(world, shooter, 1, Vector3.new(0, 0, 0), 1)
				end,
				0,
			},
			{
				"보유하지 않은 슬롯이면 NotOwned",
				"NotOwned",
				function(world, shooter)
					fire(world, shooter, 3, FORWARD, 1)
				end,
				0,
			},
			{
				"장착 대기(EquipTime)가 끝나기 전이면 NotReady",
				"NotReady",
				function(world, shooter)
					world.spawnCharacter(shooter, "Military", { skipSelect = true })
					fire(world, shooter, 1, FORWARD, 1)
				end,
				0,
			},
			{
				"재장전 중이면 Reloading",
				"Reloading",
				function(world, shooter)
					fire(world, shooter, 1, FORWARD, 1)
					world.advance(1)
					world.fireEvent(shooter, "Combat.Reload", 1)
					world.advance(0.5)
					fire(world, shooter, 1, FORWARD, 2)
				end,
				1,
			},
			{
				"마지막 발사로부터 간격 × (1 − 허용 오차)가 지나기 전이면 TooSoon",
				"TooSoon",
				function(world, shooter)
					fire(world, shooter, 1, FORWARD, 1)
					fire(world, shooter, 1, FORWARD, 2)
				end,
				1,
			},
		}
		for _, case in cases do
			t.test(case[1], function()
				local world, shooter, model = newScene()
				local before = mag(world, shooter)
				case[3](world, shooter, model)
				local stats = world.Combat.getStats()
				expect(stats.Rejected[case[2]]).toBe(1)
				expect(stats.Shots).toBe(case[4])
				if world.Weapon.getLoadout(shooter) ~= nil then
					expect(mag(world, shooter)).toBe(before - case[4]) -- 거절된 발사는 탄을 쓰지 않는다
				end
				local total = 0
				for _, count in stats.Rejected do
					total += count
				end
				expect(total).toBe(1) -- 이 사유 하나뿐
			end)
		end

		t.test("탄창이 비었고 예비 탄도 없으면 NoAmmo", function()
			local world, shooter = newScene(false, {
				Weapons = function(section)
					section.Wpn_Rifle_T1.MagazineSize = 1
					section.Wpn_Rifle_T1.ReserveAmmo = 0
				end,
			})
			fire(world, shooter, 1, FORWARD, 1)
			world.advance(1)
			fire(world, shooter, 1, FORWARD, 2)
			expect(rejected(world).NoAmmo).toBe(1)
			expect(world.Combat.getStats().Shots).toBe(1)
		end)

		t.test("장착 중이 아닌 슬롯이면 NotEquipped", function()
			local world, shooter = newScene()
			world.fakes.ShopService.setUnlocked(shooter, "Wpn_Pistol_T1", true)
			world.fakes.ShopService.setUnlocked(shooter, "Wpn_Smg_T1", true)
			world.spawnCharacter(shooter, "Civilian")
			world.advance(1)
			fire(world, shooter, 2, FORWARD, 1)
			expect(rejected(world).NotEquipped).toBe(1)
			expect(world.Combat.getStats().Shots).toBe(0)
		end)

		t.test(
			"형식이 틀린 인자(슬롯 범위·NaN 시각·비 Vector3 방향·seq 0)는 Net 검증에서 버려진다(핸들러에 닿지 않아 seq 도 안 쓴다)",
			function()
				local world, shooter = newScene()
				local good = world.serverTime
				world.fireEvent(shooter, "Combat.Fire", 0, FORWARD, good, 1)
				world.fireEvent(shooter, "Combat.Fire", 5, FORWARD, good, 1)
				world.fireEvent(shooter, "Combat.Fire", 1.5, FORWARD, good, 1)
				world.fireEvent(shooter, "Combat.Fire", 1, "앞", good, 1)
				world.fireEvent(shooter, "Combat.Fire", 1, FORWARD, 0 / 0, 1)
				world.fireEvent(shooter, "Combat.Fire", 1, Vector3.new(0 / 0, 0, -1), good, 1)
				world.fireEvent(shooter, "Combat.Fire", 1, FORWARD, good, 0)
				expect(world.Combat.getStats().Shots).toBe(0)
				expect(next(rejected(world))).toBeNil()
				fire(world, shooter, 1, FORWARD, 1) -- seq 1 은 아직 유효하다
				expect(world.Combat.getStats().Shots).toBe(1)
			end
		)

		t.test(
			"거절돼도 형식이 올바른 seq 는 소비되어 같은 번호를 다시 못 쓴다(클라이언트 예측 정정용 LastFireSeq)",
			function()
				local world, shooter = newScene()
				fire(world, shooter, 1, FORWARD, 1)
				fire(world, shooter, 1, FORWARD, 2) -- TooSoon
				expect(world.Weapon.getSnapshot(shooter).LastFireSeq).toBe(2)
				world.advance(1)
				fire(world, shooter, 1, FORWARD, 2) -- 이미 쓴 번호
				expect(rejected(world).BadSeq).toBe(1)
				fire(world, shooter, 1, FORWARD, 3)
				expect(world.Combat.getStats().Shots).toBe(2)
			end
		)

		t.test("퇴장한 플레이어의 발사는 아무것도 하지 않는다(카운터도 안 센다)", function()
			local world, shooter = newScene()
			world.removePlayer(shooter)
			fire(world, shooter, 1, FORWARD, 1)
			expect(#world.raycastCalls).toBe(0)
			expect(next(rejected(world))).toBeNil()
		end)
	end)

	t.describe("거절 카운터와 경고 로그", function()
		t.test(
			"거절은 매번 세고 같은 (플레이어, 사유) 경고는 SuspicionLogInterval 마다 한 줄이다",
			function()
				local world, shooter = newScene()
				local interval = world.Config.Combat.SuspicionLogInterval
				local function warnings()
					local count = 0
					for _, text in world.warnings do
						if string.find(text, "발사 거절", 1, true) ~= nil then
							count += 1
						end
					end
					return count
				end
				fire(world, shooter, 1, Vector3.new(0, 0, -2), 1)
				fire(world, shooter, 1, Vector3.new(0, 0, -2), 2)
				fire(world, shooter, 1, Vector3.new(0, 0, -2), 3)
				expect(rejected(world).BadDirection).toBe(3)
				expect(warnings()).toBe(1)
				fire(world, shooter, 1, FORWARD, 3) -- 다른 사유(BadSeq)는 따로 경고
				expect(warnings()).toBe(2)
				world.advance(interval + 1)
				fire(world, shooter, 1, Vector3.new(0, 0, -2), 4)
				expect(warnings()).toBe(3)
				expect(rejected(world).BadDirection).toBe(4)
			end
		)

		t.test("getStats 는 복사본이다(바깥에서 고쳐도 서비스 카운터는 그대로)", function()
			local world, shooter = newScene()
			fire(world, shooter, 1, FORWARD, 1)
			local stats = world.Combat.getStats()
			stats.Shots = 999
			stats.Rejected.Fake = 5
			expect(world.Combat.getStats().Shots).toBe(1)
			expect(world.Combat.getStats().Rejected.Fake).toBeNil()
		end)
	end)

	t.describe("리모트 제한(Net 토큰 버킷)", function()
		t.test(
			"Combat.Fire 는 버스트를 넘긴 호출을 핸들러 전에 버리고, 시간이 흐르면 다시 받는다",
			function()
				local world, shooter = newScene()
				local burst = world.Config.Net.RateLimitOverrides["Combat.Fire"].Burst
				for seq = 1, burst + 10 do
					fire(world, shooter, 1, FORWARD, seq)
				end
				local stats = world.Combat.getStats()
				local handled = stats.Shots
				for _, count in stats.Rejected do
					handled += count
				end
				expect(handled).toBe(burst) -- 나머지 10 번은 Net 이 버렸다
				world.advance(1)
				fire(world, shooter, 1, FORWARD, burst + 11)
				local after = world.Combat.getStats()
				local total = after.Shots
				for _, count in after.Rejected do
					total += count
				end
				expect(total).toBe(burst + 1)
			end
		)

		t.test(
			"Init 은 Fx·Hit·State 이벤트를 미리 만든다(클라이언트가 WaitForChild 하므로 첫 사용 전에도 있어야 한다)",
			function()
				local world = newWorld()
				for _, name in
					{
						"Combat.Fx",
						"Combat.Hit",
						"Combat.State",
						"Combat.Fire",
						"Combat.Equip",
						"Combat.Reload",
						"Combat.GetState",
					}
				do
					expect(world.remote(name) ~= nil).toBe(true)
				end
			end
		)
	end)
end
