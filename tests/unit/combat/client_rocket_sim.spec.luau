--!nonstrict
-- D-399 군인 로켓 발사기 클라이언트 시뮬레이션: 진짜 CombatController·순수 규칙을 ClientWorld 가짜 세계에서 실행한다.
-- 확인하는 것: 로켓 발사기를 들고 쏘면 즉시 명중용 탄도 선 대신 로컬 투사체(로켓 모양 무기 ID·직선 중력 0·화면 조준점 방향 — 위아래 포함)가 나가고
--   서버에는 소총과 같은 4개 인자(슬롯·방향·시각·번호)만 간다. 소총은 그대로 탄도 선이다. 같은 방향이면 클라이언트 로컬 탄의 중력·방향 = 서버 spawn 요청.
--   상점: 보유 중인 로켓 발사기 행에는 '장착' 버튼이 없다(소총만 장착, 로켓은 슬롯 키).
-- 확인하지 못하는 것: 실제 화면의 로켓 모양·연기·손에 든 모양 → PROGRESS.md 의 사용자 직접 확인 목록.
local ClientWorld = require("../../support/ClientWorld")
local ServiceWorld = require("../../support/ServiceWorld")
local MapWorld = require("../../support/MapWorld")

return function(t)
	local Vector3 = MapWorld.Vector3
	local expect = t.expect
	local Names = t.load("shared/Names")
	local FIRE, STATE, GET_STATE = Names.Remote.CombatFire, Names.Remote.CombatState, Names.Remote.CombatGetState
	local RIFLE, ROCKET = "Wpn_Rifle_T1", "Wpn_Rocket_T1"

	local function pitchOf(v)
		return math.deg(math.asin(v.Y / v.Magnitude))
	end

	-- 카메라가 pitchDegrees 만큼 위를 본다(눈 (0,10,0), 지면에 안 닿는 먼 점). config 로 설정 사본을 고칠 수 있다
	local function newWorld(pitchDegrees, config)
		local world = ClientWorld.new({
			controllers = { "ProjectileController", "CombatController" },
			projectile = true,
			screen = { 1280, 720 },
			config = config,
		})
		world.player.UserId = 1
		world.addLocalCharacter({ position = Vector3.new(0, 5, 0) })
		local rad = math.rad(pitchDegrees or 0)
		local eye = Vector3.new(0, 10, 0)
		world.lookCamera(eye, eye + Vector3.new(0, math.sin(rad), -math.cos(rad)) * 300)
		world.server[GET_STATE] = function()
			return nil
		end
		world.boot()
		world.setAlive(true)
		return world
	end

	local function slotInfo(id, mag, reserve)
		return { WeaponId = id, Source = "Unlocked", Mag = mag, Reserve = reserve }
	end

	-- 소총(슬롯 1) + 로켓 발사기(슬롯 2). equipped = 2 면 로켓을 든 상태. 장착 대기가 지나도록 흘린다
	local function ready(world, equipped)
		world.fire(STATE, {
			Seq = 1,
			LastFireSeq = 0,
			Equipped = equipped,
			Slots = { slotInfo(RIFLE, 30, 120), slotInfo(ROCKET, 1, 4) },
			ServerTime = world.serverTime(),
		})
		world.step(1)
	end

	local function record(world)
		local locals = {}
		local controller = world.controllers.ProjectileController
		local original = controller.spawnLocal
		controller.spawnLocal = function(info)
			table.insert(locals, info)
			return original(info)
		end
		return locals
	end

	t.describe("로켓 발사기를 쏘면 로컬 투사체가 나간다", function()
		t.test(
			"서버에는 소총과 같은 4개 인자뿐이고, 로컬 투사체는 로켓 무기 ID·탄속·직선(중력 0)이다",
			function()
				local world = newWorld(0)
				ready(world, 2)
				local locals = record(world)
				world.input.press("MouseButton1")
				local calls = world.firedServer(FIRE)
				expect(#calls).toBe(1)
				expect(calls[1].args.n).toBe(4)
				expect(calls[1].args[1]).toBe(2)
				expect(#locals).toBe(1)
				local cfg = world.config.Weapons[ROCKET].Projectile
				expect(locals[1].WeaponId).toBe(ROCKET)
				expect(locals[1].Velocity.Magnitude).toBeNear(cfg.Speed, 1e-6)
				expect(locals[1].Gravity).toBe(0)
				expect(locals[1].Lifetime).toBe(cfg.Lifetime)
				expect(locals[1].Seq).toBe(1)
				-- 로컬 투사체의 방향 = 서버로 보낸 방향
				local unit, sent = locals[1].Velocity.Unit, calls[1].args[2]
				expect(unit.X).toBeNear(sent.X, 1e-9)
				expect(unit.Y).toBeNear(sent.Y, 1e-9)
				expect(unit.Z).toBeNear(sent.Z, 1e-9)
			end
		)

		t.test(
			"화면 조준점의 위아래 각도가 그대로 실린다(수평으로만 나가지 않는다): +25° 조준 → 약 +25°",
			function()
				local world = newWorld(25)
				ready(world, 2)
				local locals = record(world)
				world.input.press("MouseButton1")
				expect(math.abs(pitchOf(locals[1].Velocity) - 25)).toBeLessThan(0.6)
				local down = newWorld(-4) -- 지면이 없어 먼 점을 겨눈다
				ready(down, 2)
				local downLocals = record(down)
				down.input.press("MouseButton1")
				expect(math.abs(pitchOf(downLocals[1].Velocity) + 4)).toBeLessThan(0.6)
			end
		)

		t.test("설정 중력이 남아 있어도 직선 규칙이 우선한다(로컬 투사체 중력 0)", function()
			local world = newWorld(10, function(config)
				config.Weapons[ROCKET].Projectile.Gravity = 30
			end)
			ready(world, 2)
			local locals = record(world)
			world.input.press("MouseButton1")
			expect(locals[1].Gravity).toBe(0)
		end)

		t.test("소총은 그대로 탄도 선이다: 로컬 투사체가 없다", function()
			local world = newWorld(0)
			ready(world, 1)
			local locals = record(world)
			world.input.press("MouseButton1")
			expect(#world.firedServer(FIRE)).toBe(1)
			expect(#locals).toBe(0)
		end)

		t.test(
			"단발: 쏘면 예측 탄창이 비고 같은 간격 안에 또 쏘지 않는다(서버와 같은 규칙)",
			function()
				local world = newWorld(0)
				ready(world, 2)
				local locals = record(world)
				world.input.press("MouseButton1")
				world.input.release("MouseButton1")
				world.input.press("MouseButton1")
				world.input.release("MouseButton1")
				expect(#world.firedServer(FIRE)).toBe(1)
				expect(#locals).toBe(1)
			end
		)
	end)

	t.describe("같은 방향이면 서버와 같은 탄도(중력·방향)", function()
		t.test(
			"클라이언트 로컬 탄 = 같은 방향을 받은 서버 spawn 요청의 중력·방향·속도",
			function()
				local client = newWorld(15)
				ready(client, 2)
				local locals = record(client)
				client.input.press("MouseButton1")
				local sentDirection = client.firedServer(FIRE)[1].args[2]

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
					config = {
						Weapons = function(section)
							for _, cfg in section do
								cfg.Spread, cfg.MovingSpreadAdd, cfg.SpreadPerShot, cfg.MaxSpread = 0, 0, 0, 0
							end
						end,
					},
				})
				expect(world.init()).toBeNil()
				world.start()
				local requests = {}
				local original = world.Services.ProjectileService.spawn
				world.Services.ProjectileService.spawn = function(req)
					table.insert(requests, req)
					return original(req)
				end
				local player = world.addPlayer("Soldier")
				world.fakes.ShopService.setUnlocked(player, ROCKET, true)
				world.spawnCharacter(player, "Military", { position = Vector3.new(0, 5, 0) })
				world.advance(1)
				world.fireEvent(player, "Combat.Equip", 2)
				world.advance(1)
				world.fireEvent(player, "Combat.Fire", 2, sentDirection, world.serverTime, 1)
				expect(requests[1] ~= nil).toBe(true)
				expect(requests[1].WeaponId).toBe(locals[1].WeaponId)
				expect(requests[1].Gravity).toBe(locals[1].Gravity)
				expect(requests[1].Velocity.Magnitude).toBeNear(locals[1].Velocity.Magnitude, 1e-6)
				local server, mine = requests[1].Velocity.Unit, locals[1].Velocity.Unit
				expect(server.X).toBeNear(mine.X, 1e-6)
				expect(server.Y).toBeNear(mine.Y, 1e-6)
				expect(server.Z).toBeNear(mine.Z, 1e-6)
			end
		)

		t.test(
			"클라이언트도 발사 중력을 서버와 같은 함수(BallisticRules.gravityFor)로 정한다",
			function()
				local source = t.readFile("src/client/Controllers/CombatController.luau")
				expect(
					string.find(
						source,
						"BallisticRules.gravityFor(s.config.Ballistics, slotInfo, projectile.Gravity)",
						1,
						true
					) ~= nil
				).toBe(true)
				local server = t.readFile("src/server/Services/CombatService.luau")
				expect(string.find(server, "BallisticRules.gravityFor(Config.Ballistics", 1, true) ~= nil).toBe(true)
			end
		)
	end)
end
