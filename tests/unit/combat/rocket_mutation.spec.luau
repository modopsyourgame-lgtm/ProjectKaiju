--!nonstrict
-- D-399 로켓 발사기 변이 시험: 핵심 줄을 일부러 망가뜨린 서버 서비스(CombatService·WeaponService)·클라이언트 컨트롤러(CombatController) 사본이 "잡히는지" 확인한다
-- (projectile_server_mutation 과 같은 방식: 변이한 소스를 가짜 세계에서 실행). 각 변이체마다 같은 시나리오를 원본과 변이체에 돌려 원본은 기대값과 같고 변이체는 달라야 한다.
--   1 투사체 분기 삭제(즉시 명중으로 처리)       → 로켓이 투사체를 만들지 않는다
--   2 직선 규칙 삭제(설정 중력을 그대로)          → 설정에 중력이 남으면 낙하
--   3 고각 무시(방향의 수직 성분을 버림)           → 위쪽을 겨눠도 수평으로 나간다
--   4 군인 추가 슬롯 지급 삭제(스폰)              → 해금해도 로켓 발사기가 소지품에 없다
--   5 구매 즉시 지급 삭제(소총 선택으로만 처리)    → 산 직후 받지 못한다
--   6 추가 슬롯 조건에서 소총 제외 삭제            → 해금한 군 소총이 추가 슬롯으로 중복 지급된다
--   7 클라이언트 로컬 투사체 삭제                 → 로켓을 쏴도 화면에 로켓이 없다
--   8 클라이언트 직선 규칙 삭제                   → 설정 중력이 로컬 투사체에 남는다
local ServiceWorld = require("../../support/ServiceWorld")
local ClientWorld = require("../../support/ClientWorld")
local Mutate = require("../../support/Mutate")
local MapWorld = require("../../support/MapWorld")

return function(t)
	local Vector3 = MapWorld.Vector3
	local expect = t.expect
	local Names = t.load("shared/Names")
	local ROCKET, RIFLE = "Wpn_Rocket_T1", "Wpn_Rifle_T1"
	local FORWARD = Vector3.new(0, 0, -1)

	local SOURCE = {
		CombatService = "src/server/Services/CombatService.luau",
		WeaponService = "src/server/Services/WeaponService.luau",
	}

	local function pitchOf(vector)
		return math.deg(math.asin(vector.Y / vector.Magnitude))
	end

	-- mutations = { { Service = 이름, Edits = { { 찾을 문자열, 바꿀 문자열 }, ... } }, ... }. config = { 섹션 = 함수 }
	local function newWorld(mutations, config)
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
		world.requests = {}
		local original = world.Services.ProjectileService.spawn
		world.Services.ProjectileService.spawn = function(req)
			table.insert(world.requests, req)
			return original(req)
		end
		return world
	end

	local function soldier(world, unlocked)
		local player = world.addPlayer("Soldier")
		for _, id in unlocked or {} do
			world.fakes.ShopService.setUnlocked(player, id, true)
		end
		world.spawnCharacter(player, "Military", { position = Vector3.new(0, 5, 0) })
		world.advance(1)
		return player
	end

	local function slotCount(world, player)
		return #world.Services.WeaponService.getLoadout(player).Slots
	end

	local function fireRocket(world, player, vector)
		world.fireEvent(player, "Combat.Equip", 2)
		world.advance(1)
		world.fireEvent(player, "Combat.Fire", 2, vector or FORWARD, world.serverTime, 1)
	end

	-- 시나리오: 월드를 받아 관찰값 하나를 돌려준다
	local scenarios = {
		-- 로켓을 쏘면 만들어진 투사체 수
		spawnCount = function(world)
			fireRocket(world, soldier(world, { ROCKET }))
			return #world.requests
		end,
		-- 설정에 중력 30 이 남아 있어도 발사 중력(직선 군이라 0)
		gravity = function(world)
			fireRocket(world, soldier(world, { ROCKET }))
			return world.requests[1] ~= nil and world.requests[1].Gravity or "발사 없음"
		end,
		-- 25° 위를 겨눈 발사의 실제 고각(정수)
		pitch = function(world)
			local pitch = math.rad(25)
			fireRocket(world, soldier(world, { ROCKET }), Vector3.new(0, math.sin(pitch), -math.cos(pitch)))
			return if world.requests[1] ~= nil
				then math.floor(pitchOf(world.requests[1].Velocity) + 0.5)
				else "발사 없음"
		end,
		-- 해금하고 스폰했을 때 슬롯 수(소총 + 로켓 = 2)
		spawnSlots = function(world)
			return slotCount(world, soldier(world, { ROCKET }))
		end,
		-- 산 직후 슬롯 수(소총 + 로켓 = 2)
		boughtSlots = function(world)
			local player = soldier(world, {})
			world.fakes.ShopService.unlock(player, ROCKET)
			return slotCount(world, player)
		end,
		-- 군 소총 하나와 로켓을 함께 해금했을 때 슬롯 수(소총 선택은 기본 슬롯 하나를 바꾸고 로켓만 추가 = 2)
		extraSlots = function(world)
			return slotCount(world, soldier(world, { "Eq_Rifle_02", ROCKET }))
		end,
	}

	local CASES = {
		{
			Name = "투사체 분기 삭제 — 로켓이 투사체 없이 즉시 명중으로 처리된다",
			Scenario = "spawnCount",
			Expected = 1,
			Mutations = {
				{
					Service = "CombatService",
					Edits = { { 'if type(cfg.Projectile) == "table" then', "if false then" } },
				},
			},
		},
		{
			Name = "직선 규칙 삭제 — 설정 중력이 그대로 발사 중력이 된다",
			Scenario = "gravity",
			Expected = 0,
			Config = {
				Weapons = function(section)
					section[ROCKET].Projectile.Gravity = 30
				end,
			},
			Mutations = {
				{
					Service = "CombatService",
					Edits = {
						{
							"local gravity = BallisticRules.gravityFor(Config.Ballistics, (WeaponData.Info :: any)[weaponId], p.Gravity)",
							"local gravity = p.Gravity",
						},
					},
				},
			},
		},
		{
			Name = "고각 무시 — 방향의 수직 성분을 버린다",
			Scenario = "pitch",
			Expected = 25,
			Mutations = {
				{
					Service = "CombatService",
					Edits = {
						{
							"Velocity = direction * p.Speed,",
							"Velocity = Vector3.new(direction.X, 0, direction.Z).Unit * p.Speed,",
						},
					},
				},
			},
		},
		{
			Name = "군인 추가 슬롯 지급 삭제(스폰) — 해금해도 소지품에 없다",
			Scenario = "spawnSlots",
			Expected = 2,
			Mutations = {
				{
					Service = "WeaponService",
					Edits = { { "		giveMilitaryExtras(player, record, now)\n", "" } },
				},
			},
		},
		{
			Name = "구매 즉시 지급 삭제 — 산 직후 받지 못한다",
			Scenario = "boughtSlots",
			Expected = 2,
			Mutations = {
				{
					Service = "WeaponService",
					Edits = {
						{
							'if WeaponData.Info[weaponId].Class == "Rifle" then',
							"if true then",
						},
					},
				},
			},
		},
		{
			Name = "추가 슬롯 조건에서 소총 제외 삭제 — 해금한 군 소총이 추가 슬롯으로 중복 지급된다",
			Scenario = "extraSlots",
			Expected = 2,
			Mutations = {
				{
					Service = "WeaponService",
					Edits = {
						{
							'if info.Faction == Names.Faction.Military and info.Class ~= "Rifle" and info.ItemId ~= nil then\n\t\t\tlocal ok, unlocked = pcall(shopService.isUnlocked, player, info.ItemId)\n\t\t\tif ok and unlocked == true then\n\t\t\t\tLoadout.give(',
							"if info.Faction == Names.Faction.Military and info.ItemId ~= nil then\n\t\t\tlocal ok, unlocked = pcall(shopService.isUnlocked, player, info.ItemId)\n\t\t\tif ok and unlocked == true then\n\t\t\t\tLoadout.give(",
						},
					},
				},
			},
		},
	}

	t.describe("서버 변이 시험(CombatService·WeaponService)", function()
		for _, case in CASES do
			t.test("원본: " .. case.Name, function()
				local world = newWorld(nil, case.Config)
				expect(scenarios[case.Scenario](world)).toBe(case.Expected)
			end)
			t.test("변이를 잡는다: " .. case.Name, function()
				local world = newWorld(case.Mutations, case.Config)
				local ok, value = pcall(scenarios[case.Scenario], world)
				expect(ok and value == case.Expected).toBe(false)
			end)
		end
	end)

	----------------------------------------------------------------------
	-- 클라이언트(CombatController): 변이한 소스를 가짜 세계에서 실행한다
	----------------------------------------------------------------------
	local CLIENT_FILE = "src/client/Controllers/CombatController.luau"
	local STATE = Names.Remote.CombatState

	-- finds = { { 찾을 문자열, 바꿀 문자열 }, ... } 를 CombatController 소스에 적용해 로켓을 한 발 쏜 뒤 로컬 투사체 목록을 돌려준다
	local function clientShot(finds, config)
		local world = ClientWorld.new({ controllers = {}, projectile = true, config = config })
		world.player.UserId = 1
		world.addLocalCharacter({ position = Vector3.new(0, 5, 0) })
		world.lookCamera(Vector3.new(0, 10, 0), Vector3.new(0, 40, -300))
		world.server[Names.Remote.CombatGetState] = function()
			return nil
		end
		world.init()
		local source = t.readFile(CLIENT_FILE)
		for _, pair in finds or {} do
			source = Mutate.source(source, pair[1], pair[2])
		end
		for _, name in { "CombatHudView", "CombatFx" } do
			source = Mutate.source(
				source,
				string.format('script.Parent.Parent:WaitForChild("Ui"):WaitForChild("%s")', name),
				string.format('{ __path = "Client/Ui/%s" }', name)
			)
		end
		local projectileSource = Mutate.source(
			t.readFile("src/client/Controllers/ProjectileController.luau"),
			'script.Parent.Parent:WaitForChild("Ui"):WaitForChild("ProjectileFx")',
			'{ __path = "Client/Ui/ProjectileFx" }'
		)
		local projectile = world.runSource(projectileSource)
		world.controllers.ProjectileController = projectile
		projectile.Init(world.ctx)
		local controller = world.runSource(source)
		world.controllers.CombatController = controller
		controller.Init(world.ctx)
		world.runSource("return task").spawn(controller.Start, world.ctx)
		world.setAlive(true)
		local locals = {}
		local original = projectile.spawnLocal
		projectile.spawnLocal = function(info)
			table.insert(locals, info)
			return original(info)
		end
		world.fire(STATE, {
			Seq = 1,
			LastFireSeq = 0,
			Equipped = 2,
			Slots = {
				{ WeaponId = RIFLE, Source = "Default", Mag = 30, Reserve = 120 },
				{ WeaponId = ROCKET, Source = "Unlocked", Mag = 1, Reserve = 4 },
			},
			ServerTime = world.serverTime(),
		})
		world.step(1)
		world.input.press("MouseButton1")
		return locals
	end

	t.describe("클라이언트 변이 시험(CombatController)", function()
		t.test("원본: 로켓을 쏘면 로컬 투사체 1개(중력 0)", function()
			local locals = clientShot(nil, function(config)
				config.Weapons[ROCKET].Projectile.Gravity = 30
			end)
			expect(#locals).toBe(1)
			expect(locals[1].Gravity).toBe(0)
		end)

		t.test(
			"변이를 잡는다: 클라이언트 로컬 투사체 삭제 — 로켓을 쏴도 화면에 로켓이 없다",
			function()
				local locals = clientShot({
					{
						'\t\ttype(projectile) == "table"\n\t\tand projectileController ~= nil',
						"\t\tfalse\n\t\tand projectileController ~= nil",
					},
				})
				expect(#locals).toBe(0) -- 변이가 적용돼 로컬 투사체가 사라졌다(원본은 위 시험에서 1개)
			end
		)

		t.test(
			"변이를 잡는다: 클라이언트 직선 규칙 삭제 — 설정 중력이 로컬 투사체에 남는다",
			function()
				local locals = clientShot({
					{
						"Gravity = BallisticRules.gravityFor(s.config.Ballistics, slotInfo, projectile.Gravity),",
						"Gravity = projectile.Gravity,",
					},
				}, function(config)
					config.Weapons[ROCKET].Projectile.Gravity = 30
				end)
				expect(#locals).toBe(1)
				expect(locals[1].Gravity).toBe(30) -- 변이: 직선 규칙이 없으면 낙하(원본은 0)
			end
		)
	end)
end
