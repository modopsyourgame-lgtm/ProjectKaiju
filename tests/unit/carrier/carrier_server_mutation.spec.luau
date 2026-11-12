--!nonstrict
-- 7b 서버 연결부 변이 시험(계약 §9.2): 핵심 줄을 일부러 망가뜨린 VehicleService·SpawnChoiceService·SpawnService 사본이 "잡히는지" 확인한다.
-- 서비스는 Roblox 연결부라서 변이한 소스를 ServiceWorld 의 가짜 세계에서 world.runSource 로 실행한다(나머지 서비스·순수 모듈은 원본, ship_server_mutation 과 같은 방식).
-- 각 변이체마다 같은 시나리오를 원본과 변이체에 돌려서 원본은 기대값과 같고 변이체는 달라야 한다. 순수 Logic 모듈(CarrierDeck·CarrierRepair·SpawnChoice·VehicleRules·VehicleDamage)의
-- 변이는 carrier_logic_mutation.spec 이 본다 — 여기서는 연결부가 그 규칙에 서버 사실을 "넘기는 줄"을 본다.
--    1 갑판 패드 추가 삭제                      → 갑판 소환이 NoPad
--    2 항모 선체 점의 식별자 삭제               → 자기 선체가 자기 패드를 막아 PadBusy
--    3 정지 검사 삭제(항모 속력을 늘 0 으로)    → 움직이는 갑판에서도 소환
--    4 높이 검사 삭제(플레이어 y 삭제)          → 바다 위에서도 소환
--    5 군 항모 조건 삭제                        → 민간 진영 항모 갑판에서도 소환
--    6 소환 높이를 지면 식으로                  → 항공기가 갑판 아래에 놓임
--    7 스냅샷 BasePads 의 갑판 제외 삭제        → BasePads 에 갑판이 섞임
--    8 Size 입력 삭제(레지스트리에서 Size 제거) → Oversized 가 갑판에서 소환됨
--    9 수리 최대 체력 클램프 삭제               → 최대 체력 초과
--   10 파괴 회복 허용                           → 파괴된 함선이 되살아남
--   11 수리 반경 검사 삭제                      → 반경 밖 함선도 회복
--   12 수리 아군 판정 삭제(함선 진영 무시)      → 다른 진영 함선도 회복
--   13 수리 누적기 간격 삭제                    → Heartbeat 마다 수리 틱
--   14 일련번호 순서를 거꾸로                   → 상한이 뒤쪽 함선부터 적용·항모 목록 순서가 뒤집힘
--   15 선택 검증 삭제                           → 없는 항모도 고를 수 있음
--   16 폴백 삭제(부활 때 항모 소멸 확인)        → 선택이 남음
--   17 진영 전환 정리 삭제                      → 전환 뒤에도 선택이 남음
--   18 항모 디스폰 정리 삭제                    → 항모가 사라져도 선택이 남음
--   19 항모 파괴 정리 삭제                      → 항모가 파괴돼도 선택이 남음
--   20 사용 중 지점 피하기 삭제                 → 사람이 선 지점에 부활
--   21 순환 커서 갱신 삭제                      → 늘 같은 지점
--   22 SpawnService 오버라이드 호출 삭제        → 오버라이드의 위치를 쓰지 않음
return function(t)
	local ServiceWorld = require("../../support/ServiceWorld")
	local Mutate = require("../../support/Mutate")
	local MapWorld = require("../../support/MapWorld")
	local Vector3 = MapWorld.Vector3
	local expect = t.expect

	local SOURCE = {
		VehicleService = "src/server/Services/VehicleService.luau",
		SpawnChoiceService = "src/server/Services/SpawnChoiceService.luau",
		SpawnService = "src/server/Services/SpawnService.luau",
	}
	local SERVICES = { "FactionService", "RelationService", "CombatService", "VehicleService", "SpawnChoiceService" }
	local SPAWN_SERVICES = { "FactionService", "SpawnService", "SpawnChoiceService" }
	local FIGHTER, DESTROYER, CARRIER = "Mil_Fighter_T1", "Mil_Destroyer_T1", "Mil_Carrier_T1"

	-- mutations = { { Service = 이름, Edits = { { 찾을 문자열, 바꿀 문자열 }, ... } }, ... }(없으면 원본), options = 시나리오가 요구하는 세계 옵션
	local function newWorld(mutations, options)
		options = options or {}
		local opts = {
			services = if options.spawn then SPAWN_SERVICES else SERVICES,
			carrier = if options.spawn then { fakes = { "ShopService", "PointsService", "MapService" } } else true,
			patches = options.patches,
			config = {
				Debug = function(cfg)
					cfg.TestSpawn.Enabled = false
				end,
				Vehicle = function(section)
					section.Summon.Cooldown = 0
				end,
				Carrier = options.carrierConfig,
			},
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
		}
		local world = ServiceWorld.new(opts)
		expect(world.init()).toBeNil()
		world.start()
		world.Vehicle = world.Services.VehicleService
		world.Choice = world.Services.SpawnChoiceService
		return world
	end

	local function onDeck(world, padIndex)
		local carrier = world.addCarrier()
		local player = world.addAirPilot("S")
		world.standOnDeck(player, carrier, padIndex or 1)
		return player, carrier
	end

	local function chooser(world)
		local carrier = world.addCarrier()
		local player = world.addAirPilot("S")
		expect(select(1, world.Choice.setChoice(player, carrier.CarrierId))).toBe(true)
		return player, carrier
	end

	local function codeOf(...)
		return select(2, ...)
	end

	local function boolOf(vector, expected)
		return math.abs(vector.X - expected.X) < 1e-6
			and math.abs(vector.Y - expected.Y) < 1e-6
			and math.abs(vector.Z - expected.Z) < 1e-6
	end

	-- 시나리오 = { Run = function(world) → 값, Options = 세계 옵션 }
	local scenarios = {
		deckSummon = {
			Run = function(world)
				local player = onDeck(world)
				return codeOf(world.Vehicle.summon(player, FIGHTER))
			end,
		},
		movingDeck = {
			Run = function(world)
				local player, carrier = onDeck(world)
				world.setCarrierSpeed(carrier, world.Config.Carrier.Deck.MaxSummonSpeed + 1)
				return codeOf(world.Vehicle.summon(player, FIGHTER))
			end,
		},
		seaLevel = {
			Run = function(world)
				local player, carrier = onDeck(world)
				local pad = world.deckPadWorld(carrier, 1)
				world.moveVehicle(
					player.Character,
					Vector3.new(pad.x, pad.Y - world.Config.Carrier.Deck.MaxVerticalGap - 1, pad.z)
				)
				return codeOf(world.Vehicle.summon(player, FIGHTER))
			end,
		},
		civilianCarrier = {
			Run = function(world)
				local player = onDeck(world)
				world.load("Shared/Data/Vehicles").Info[CARRIER].Faction = "Civilian"
				return codeOf(world.Vehicle.summon(player, FIGHTER))
			end,
		},
		deckHeight = {
			Run = function(world)
				local player, carrier = onDeck(world)
				local ok = world.Vehicle.summon(player, FIGHTER)
				if not ok then
					return "failed"
				end
				local vehicle = world.Vehicle.getOwnedVehicles(player)[1]
				local box, size = vehicle:GetBoundingBox()
				local pad = world.deckPadWorld(carrier, 1)
				local bottom = box.Position.Y - size.Y / 2
				return math.abs(bottom - (pad.Y + world.Config.Vehicle.Summon.SpawnClearance)) < 1e-6
					or math.abs(
							bottom - (world.deckPadWorld(carrier, 2).Y + world.Config.Vehicle.Summon.SpawnClearance)
						)
						< 1e-6
			end,
		},
		baseExclude = {
			Run = function(world)
				local player = onDeck(world)
				return world.vehicleState(player).BasePads.Air
			end,
		},
		oversized = {
			Options = { patches = ServiceWorld.oversizedAircraft(FIGHTER) },
			Run = function(world)
				local player = onDeck(world)
				return codeOf(world.Vehicle.summon(player, FIGHTER))
			end,
		},
		repairClamp = {
			Run = function(world)
				local max = world.Config.Vehicle.Stats[DESTROYER].MaxHealth
				local ship = world.addShip({ Driver = false, Health = max - 30 })
				return world.Vehicle.repair(ship.Vehicle, 100)
			end,
		},
		repairDestroyed = {
			Run = function(world)
				local ship = world.addShip({ Driver = false, Health = 1000 })
				world.Vehicle.damage(ship.Vehicle, 1e9, { Kind = "Heavy" })
				world.Vehicle.repair(ship.Vehicle, 500)
				return ship.vehicleHealth()
			end,
		},
		repairRadius = {
			Run = function(world)
				local carrier = world.addCarrier()
				local radius = world.Config.Carrier.Repair.Radius
				local ship = world.addShip({
					Driver = false,
					Position = carrier.Vehicle:GetPivot().Position + Vector3.new(0, 0, radius + 100),
					Health = 1000,
				})
				world.stepRepair()
				return ship.vehicleHealth()
			end,
		},
		repairAlly = {
			Run = function(world)
				local carrier = world.addCarrier()
				local ship = world.addShip({
					Driver = false,
					Position = carrier.Vehicle:GetPivot().Position + Vector3.new(0, 0, 100),
					Health = 1000,
				})
				world.load("Shared/Data/Vehicles").Info[DESTROYER].Faction = "Civilian"
				world.stepRepair()
				return ship.vehicleHealth()
			end,
		},
		repairTick = {
			Run = function(world)
				world.addCarrier()
				for _ = 1, 16 do
					world.heartbeat(world.Config.Carrier.Repair.Interval / 8)
				end
				return world.Vehicle.getCounters().RepairTicks
			end,
		},
		repairOrder = {
			Options = {
				carrierConfig = function(section)
					section.Repair.MaxRepairsPerTick = 2
				end,
			},
			Run = function(world)
				local carrier = world.addCarrier()
				local base = carrier.Vehicle:GetPivot().Position
				local ships = {}
				for index = 1, 3 do
					ships[index] = world.addShip({
						Driver = false,
						Position = base + Vector3.new(40 * index, 0, 0),
						Health = 1000,
					})
				end
				world.stepRepair()
				local out = {}
				for index, ship in ships do
					out[index] = if ship.vehicleHealth() > 1000 then "Y" else "N"
				end
				return table.concat(out)
			end,
		},
		carrierOrder = {
			Run = function(world)
				local first = world.addCarrier()
				world.addCarrier({ Position = Vector3.new(900, 20, -600) })
				return world.Vehicle.getCarriers()[1].Id == first.CarrierId
			end,
		},
		choiceInvalid = {
			Run = function(world)
				world.addCarrier()
				local player = world.addAirPilot("S")
				local ok, code = world.Choice.setChoice(player, "C999")
				return tostring(ok) .. code
			end,
		},
		choiceFallback = {
			Run = function(world)
				local player = chooser(world)
				world.load("Shared/Data/Vehicles").Info[CARRIER].Faction = "Civilian" -- 이벤트 없이 항모가 쓸 수 없게 됨
				world.spawnOverride(player)
				return tostring(world.Choice.getChoice(player))
			end,
		},
		choiceFaction = {
			Run = function(world)
				local player = chooser(world)
				world.select(player, "Civilian")
				return tostring(world.Choice.getChoice(player))
			end,
		},
		choiceGone = {
			Run = function(world)
				local player, carrier = chooser(world)
				world.Vehicle.despawn(carrier.Vehicle, "Server")
				return tostring(world.Choice.getChoice(player))
			end,
		},
		choiceDestroyed = {
			Run = function(world)
				local player, carrier = chooser(world)
				world.Vehicle.damage(carrier.Vehicle, 1e9, { Kind = "Heavy" })
				return tostring(world.Choice.getChoice(player))
			end,
		},
		spawnAvoid = {
			Run = function(world)
				local player, carrier = chooser(world)
				local blocker = world.addAirPilot("Blocker")
				world.moveVehicle(blocker.Character, world.deckSpawnWorld(carrier, 1).Position)
				return boolOf(world.spawnOverride(player).Position, world.deckSpawnWorld(carrier, 2).Position)
			end,
		},
		spawnCursor = {
			Run = function(world)
				local player, carrier = chooser(world)
				world.spawnOverride(player)
				return boolOf(world.spawnOverride(player).Position, world.deckSpawnWorld(carrier, 2).Position)
			end,
		},
		overrideHook = {
			Options = { spawn = true },
			Run = function(world)
				world.Services.SpawnService.registerSpawnOverride("Military", function()
					return MapWorld.CFrame.new(300, 40, -80)
				end)
				local player = world.addPlayer("A")
				local cframe = world.spawnPlayer(player, "Military")
				return math.floor(cframe.Position.X + 0.5)
			end,
		},
	}

	-- { 이름, 시나리오, 원본 기대값, 변이 목록 }
	local mutants = {
		{
			"갑판 패드 추가 삭제",
			"deckSummon",
			"Ok",
			{
				{
					Service = "VehicleService",
					Edits = { { "table.insert(pads, deckPad :: any)", "local _ = deckPad" } },
				},
			},
		},
		{
			"항모 선체 점의 식별자 삭제",
			"deckSummon",
			"Ok",
			{
				{
					Service = "VehicleService",
					Edits = { { "Hull = hull, Id = record.CarrierId })", "Hull = hull })" } },
				},
			},
		},
		{
			"정지 검사 삭제",
			"movingDeck",
			"NoPad",
			{
				{
					Service = "VehicleService",
					Edits = {
						{ "Speed = math.sqrt(velocity.X * velocity.X + velocity.Z * velocity.Z),", "Speed = 0," },
					},
				},
			},
		},
		{
			"높이 검사 삭제",
			"seaLevel",
			"NoPad",
			{
				{
					Service = "VehicleService",
					Edits = {
						{
							"return { x = root.Position.X, z = root.Position.Z, y = root.Position.Y }",
							"return { x = root.Position.X, z = root.Position.Z }",
						},
					},
				},
			},
		},
		{
			"군 항모 조건 삭제",
			"civilianCarrier",
			"NoPad",
			{
				{
					Service = "VehicleService",
					Edits = {
						{
							"if record.Info.Faction == FACTION_MILITARY and record.Info.Deck ~= nil then",
							"if record.Info.Deck ~= nil then",
						},
					},
				},
			},
		},
		{
			"소환 높이를 지면 식으로",
			"deckHeight",
			true,
			{
				{
					Service = "VehicleService",
					Edits = {
						{
							"bottom = CFrame.new(pad.x, pad.Y :: number, pad.z)",
							"bottom = CFrame.new(pad.x, mapService.getGroundY() + summon.PadTopThickness, pad.z)",
						},
					},
				},
			},
		},
		{
			"스냅샷 BasePads 의 갑판 제외 삭제",
			"baseExclude",
			"NoPad",
			{
				{
					Service = "VehicleService",
					Edits = {
						{
							"VehicleRules.pickPad(Config.Vehicle, kind, pads, position, points, { ExcludeDeck = true })",
							"VehicleRules.pickPad(Config.Vehicle, kind, pads, position, points)",
						},
					},
				},
			},
		},
		{
			"Size 입력 삭제",
			"oversized",
			"Oversized",
			{
				{
					Service = "VehicleService",
					Edits = {
						{
							"VehicleRules.checkSummon(Config.Vehicle, VehiclesData, {",
							"VehicleRules.checkSummon(Config.Vehicle, setmetatable({ Info = (function() local copy = {}; for id, info in VehiclesData.Info do local clone = table.clone(info); clone.Size = nil; copy[id] = clone end return copy end)() }, { __index = VehiclesData }), {",
						},
					},
				},
			},
		},
		{
			"수리 최대 체력 클램프 삭제",
			"repairClamp",
			30,
			{
				{
					Service = "VehicleService",
					Edits = {
						{
							'local healed = VehicleDamage.heal(if type(maxHealth) == "number" then maxHealth else 0, health, amount)',
							"local healed = { Health = health + amount, Healed = amount }",
						},
					},
				},
			},
		},
		{
			"파괴 회복 허용",
			"repairDestroyed",
			0,
			{
				{
					Service = "VehicleService",
					Edits = {
						{
							"if record == nil or record.Destroyed or not isPositiveFinite(amount) then",
							"if record == nil or not isPositiveFinite(amount) then",
						},
						{ 'if type(health) ~= "number" or health <= 0 then', 'if type(health) ~= "number" then' },
						{
							'local healed = VehicleDamage.heal(if type(maxHealth) == "number" then maxHealth else 0, health, amount)',
							"local healed = { Health = math.min(maxHealth, health + amount), Healed = amount }",
						},
					},
				},
			},
		},
		{
			"수리 반경 검사 삭제",
			"repairRadius",
			1000,
			{
				{
					Service = "VehicleService",
					Edits = {
						{
							"CarrierRepair.plan(Config.Carrier.Repair, carrierInputs, shipInputs)",
							"CarrierRepair.plan(setmetatable({ Radius = 1e12 }, { __index = Config.Carrier.Repair }), carrierInputs, shipInputs)",
						},
					},
				},
			},
		},
		{
			"수리 아군 판정 삭제",
			"repairAlly",
			1000,
			{
				{
					Service = "VehicleService",
					Edits = {
						{
							"Faction = record.Info.Faction,\n\t\t\tOwnerUserId = record.Owner,\n\t\t\tX = position.X,\n\t\t\tZ = position.Z,\n\t\t\tHealth = healthOf(record.Model),",
							"Faction = FACTION_MILITARY,\n\t\t\tOwnerUserId = record.Owner,\n\t\t\tX = position.X,\n\t\t\tZ = position.Z,\n\t\t\tHealth = healthOf(record.Model),",
						},
					},
				},
			},
		},
		{
			"수리 누적기 간격 삭제",
			"repairTick",
			2,
			{
				{
					Service = "VehicleService",
					Edits = { { "if repairElapsed >= Config.Carrier.Repair.Interval then", "if true then" } },
				},
			},
		},
		{
			"일련번호 순서를 거꾸로(수리 상한)",
			"repairOrder",
			"YYN",
			{
				{
					Service = "VehicleService",
					Edits = { { "return a.Serial < b.Serial", "return a.Serial > b.Serial" } },
				},
			},
		},
		{
			"일련번호 순서를 거꾸로(항모 목록)",
			"carrierOrder",
			true,
			{
				{
					Service = "VehicleService",
					Edits = { { "return a.Serial < b.Serial", "return a.Serial > b.Serial" } },
				},
			},
		},
		{
			"선택 검증 삭제",
			"choiceInvalid",
			"falseNotFound",
			{
				{
					Service = "SpawnChoiceService",
					Edits = { { "if code ~= CODE.Ok then", "if false then" } },
				},
			},
		},
		{
			"폴백 삭제",
			"choiceFallback",
			"nil",
			{
				{
					Service = "SpawnChoiceService",
					Edits = { { "if effective == nil or info == nil then", "if false then" } },
				},
			},
		},
		{
			"진영 전환 정리 삭제",
			"choiceFaction",
			"nil",
			{
				{
					Service = "SpawnChoiceService",
					Edits = {
						{
							"janitor:Add(factionService.FactionChanged:Connect(onFactionChanged))",
							"local _ = onFactionChanged",
						},
					},
				},
			},
		},
		{
			"항모 디스폰 정리 삭제",
			"choiceGone",
			"nil",
			{
				{
					Service = "SpawnChoiceService",
					Edits = {
						{
							"janitor:Add(vehicleService.Despawned:Connect(onCarrierGone))",
							"local _ = onCarrierGone",
						},
					},
				},
			},
		},
		{
			"항모 파괴 정리 삭제",
			"choiceDestroyed",
			"nil",
			{
				{
					Service = "SpawnChoiceService",
					Edits = {
						{
							"janitor:Add(vehicleService.Destroyed:Connect(onCarrierGone))",
							"local _ = onCarrierGone",
						},
					},
				},
			},
		},
		{
			"사용 중 지점 피하기 삭제",
			"spawnAvoid",
			true,
			{
				{
					Service = "SpawnChoiceService",
					Edits = { { "spawns, otherCharacterPositions(player))", "spawns, {})" } },
				},
			},
		},
		{
			"순환 커서 갱신 삭제",
			"spawnCursor",
			true,
			{
				{
					Service = "SpawnChoiceService",
					Edits = { { "cursors[effective] = nextCursor", "local _ = nextCursor" } },
				},
			},
		},
		{
			"SpawnService 오버라이드 호출 삭제",
			"overrideHook",
			300,
			{
				{
					Service = "SpawnService",
					Edits = {
						{ "local overridden = resolveOverrideCFrame(ticket)", "local overridden = nil" },
					},
				},
			},
		},
	}

	local function worldFor(scenarioName, mutations)
		return newWorld(mutations, scenarios[scenarioName].Options)
	end

	t.describe("원본은 기대값을 만든다(변이 시험의 기준선)", function()
		for _, mutant in mutants do
			local name, scenario, expected = table.unpack(mutant, 1, 3)
			t.test(name .. ": " .. scenario, function()
				expect(scenarios[scenario].Run(worldFor(scenario))).toBe(expected)
			end)
		end
	end)

	t.describe("핵심 줄을 망가뜨린 변이체는 다른 결과를 낸다(스펙이 잡는다)", function()
		for _, mutant in mutants do
			local name, scenario, expected, mutations = table.unpack(mutant, 1, 4)
			t.test(name, function()
				expect(scenarios[scenario].Run(worldFor(scenario, mutations))).never.toBe(expected)
			end)
		end
	end)
end
