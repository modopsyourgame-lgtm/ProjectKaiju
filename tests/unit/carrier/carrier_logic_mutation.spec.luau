--!nonstrict
-- 7b단계 deck-logic 변이 시험(계약 §9.2): 핵심 줄을 일부러 망가뜨린 사본(tests/support/Mutate)이 "잡히는지" 확인한다.
--   CarrierDeck       : 속도 한도 삭제·좌표 회전 부호 반전(패드·부활 지점)·패드 방위 합산 삭제·점유 반경/높이 검사 삭제·사용 중 지점 건너뛰기 삭제
--   CarrierRepair     : 반경 검사 삭제·아군 판정 삭제·최대 체력 클램프 삭제·파괴 함선 회복 허용(Alive/Health)·자기 제외 삭제·겹침 방지 삭제·틱당 상한 삭제
--   VehicleDamage     : heal 의 최대 체력 클램프 삭제·파괴 되살림 허용
--   VehicleRules      : 갑판 Size 제외(ExcludeDeck) 삭제·Oversized 코드 삭제·높이 검사 삭제·Moving 검사 삭제·자기 선체 점유 제외 삭제·deckStatus Moving 구분 삭제
--   VehicleUiState    : Oversized 줄 상태 삭제·DeckMoving 줄 상태(조건) 삭제·BasePads 판정 삭제
--   SpawnChoice       : 선택 검증(죽은 항모·타 진영 항모·타 진영 요청자) 삭제·폴백 삭제·내 항모 먼저 삭제
--   SpawnChoiceUiState: 앉으면 버튼 숨김 삭제·결과 메시지 만료 삭제
-- 각 검사(check)는 모듈을 받아 사양 규칙 하나를 확인한다. 원본은 모든 검사를 통과하고, 변이체는 지정한 검사에서 실패해야 한다(오류로 죽는 것도 실패로 센다).
-- 시험이 쓰는 설정 표는 이 파일 안의 고정값이다(Config 를 조정해도 변이 시험이 깨지지 않게).
local Mutate = require("../../support/Mutate")

return function(t)
	local expect = t.expect
	local LOGIC = "src/shared/Logic/"

	-- 검사를 돌려 true 를 돌려주면 통과. 오류로 죽으면 실패
	local function passes(check, module)
		local ok, result = pcall(check, module)
		return ok and result == true
	end

	-- 원본은 통과하고 변이체는 실패해야 한다
	local function expectKilled(file, find, replace, check)
		expect(passes(check, Mutate.original(LOGIC .. file))).toBe(true)
		expect(passes(check, Mutate.load(LOGIC .. file, find, replace))).toBe(false)
	end

	local function near(a, b)
		return math.abs(a - b) < 1e-6
	end

	----------------------------------------------------------------------
	-- CarrierDeck
	----------------------------------------------------------------------
	local DECK_CFG = {
		Deck = { MaxSummonSpeed = 5, SummonRange = 90, MaxVerticalGap = 7, PadThickness = 0.4 },
		Spawn = { HeightOffset = 5, OccupyRadius = 6, OccupyVerticalGap = 8 },
	}
	local DECK = {
		TopY = 7,
		Pads = { { Id = "DeckPad1", Offset = { -10.5, 7, 5 }, Yaw = 30 } },
		Spawns = { { Id = "DeckSpawn1", Offset = { -14, 7, 66 }, Yaw = 0 } },
	}
	local function carrierAt(yaw, speed)
		return { Id = "C3", Position = { x = 100, y = 3, z = 200 }, Yaw = yaw, Speed = speed or 0 }
	end

	t.describe("CarrierDeck 변이", function()
		t.test("속도 한도 삭제: 빠른 항모는 정지가 아니고 갑판 패드가 Moving 이다", function()
			expectKilled(
				"CarrierDeck.luau",
				"return isFinite(speed) and speed <= limit",
				"return isFinite(speed)",
				function(Deck)
					return Deck.isStill(DECK_CFG, 5) == true
						and Deck.isStill(DECK_CFG, 5.5) == false
						and Deck.worldPads(DECK_CFG, DECK, carrierAt(0, 40))[1].Moving == true
						and Deck.worldPads(DECK_CFG, DECK, carrierAt(0, 0))[1].Moving == false
				end
			)
		end)

		t.test("좌표 회전 부호 반전(패드): yaw 90도에서 로컬 (x, z) → 월드 (+z, -x)", function()
			expectKilled(
				"CarrierDeck.luau",
				"z = carrier.Position.z - ox * sinYaw + oz * cosYaw,\n\t\t\tYaw = math.deg(",
				"z = carrier.Position.z + ox * sinYaw + oz * cosYaw,\n\t\t\tYaw = math.deg(",
				function(Deck)
					local pad = Deck.worldPads(DECK_CFG, DECK, carrierAt(math.pi / 2))[1]
					return near(pad.x, 105) and near(pad.z, 210.5)
				end
			)
		end)

		t.test("좌표 회전 부호 반전(부활 지점)", function()
			expectKilled(
				"CarrierDeck.luau",
				"- ox * sinYaw + oz * cosYaw,\n\t\t\t},\n\t\t\tYaw = carrier.Yaw",
				"+ ox * sinYaw + oz * cosYaw,\n\t\t\t},\n\t\t\tYaw = carrier.Yaw",
				function(Deck)
					local spawn = Deck.worldSpawns(DECK_CFG, DECK, carrierAt(math.pi / 2))[1]
					return near(spawn.Position.x, 166) and near(spawn.Position.z, 214)
				end
			)
		end)

		t.test("패드 방위에 항모 방위를 더하지 않으면 잡힌다(도 단위 합산)", function()
			expectKilled("CarrierDeck.luau", "Yaw = math.deg(carrier.Yaw) + pad.Yaw,", "Yaw = pad.Yaw,", function(Deck)
				return near(Deck.worldPads(DECK_CFG, DECK, carrierAt(math.pi / 2))[1].Yaw, 120)
			end)
		end)

		t.test("점유 반경 검사 삭제: 멀리 선 사람이 지점을 막지 않는다", function()
			expectKilled("CarrierDeck.luau", "math.sqrt(dx * dx + dz * dz) <= radius", "true", function(Deck)
				local spawns = Deck.worldSpawns(DECK_CFG, DECK, carrierAt(0))
				local at = spawns[1].Position
				local far = { x = at.x + 30, y = at.y, z = at.z }
				local near_ = { x = at.x + 6, y = at.y, z = at.z }
				return Deck.occupiedSpawns(DECK_CFG, spawns, { far })[1] == false
					and Deck.occupiedSpawns(DECK_CFG, spawns, { near_ })[1] == true
			end)
		end)

		t.test("점유 높이 검사 삭제: 갑판 아래 바다의 사람은 세지 않는다", function()
			expectKilled(
				"CarrierDeck.luau",
				"and math.abs(position.y - spawn.Position.y) <= verticalGap",
				"",
				function(Deck)
					local spawns = Deck.worldSpawns(DECK_CFG, DECK, carrierAt(0))
					local at = spawns[1].Position
					return Deck.occupiedSpawns(DECK_CFG, spawns, { { x = at.x, y = at.y - 30, z = at.z } })[1] == false
						and Deck.occupiedSpawns(DECK_CFG, spawns, { { x = at.x, y = at.y + 8, z = at.z } })[1]
							== true
				end
			)
		end)

		t.test(
			"사용 중 지점 건너뛰기 삭제: 비어 있는 지점이 있으면 그곳을 고른다",
			function()
				expectKilled("CarrierDeck.luau", "if occupied[index] ~= true then", "if true then", function(Deck)
					local index, nextCursor = Deck.pickSpawnIndex(3, 0, { true, false, false })
					return index == 2 and nextCursor == 2
				end)
			end
		)
	end)

	----------------------------------------------------------------------
	-- CarrierRepair
	----------------------------------------------------------------------
	local REPAIR_CFG = {
		Radius = 250,
		AmountRatio = 0.01,
		IncludeSelf = false,
		AllyMode = "Faction",
		AllowStacking = false,
		MaxCarriersPerTick = 50,
		MaxShipsConsidered = 100,
		MaxRepairsPerTick = 100,
	}
	local function carrier(key, x, z)
		return { Key = key, Faction = "Military", OwnerUserId = 1, X = x, Z = z }
	end
	local function ship(key, x, z, health, extra)
		local value = {
			Key = key,
			Faction = "Military",
			OwnerUserId = 2,
			X = x,
			Z = z,
			Health = health,
			MaxHealth = 8000,
			Alive = true,
		}
		for k, v in extra or {} do
			value[k] = v
		end
		return value
	end
	local function cfgWith(extra)
		local cfg = table.clone(REPAIR_CFG)
		for k, v in extra or {} do
			cfg[k] = v
		end
		return cfg
	end

	t.describe("CarrierRepair 변이", function()
		local FILE = "CarrierRepair.luau"

		t.test("반경 검사 삭제: 반경 밖의 아군 함선은 고치지 않는다(경계 포함)", function()
			expectKilled(FILE, "if math.sqrt(dx * dx + dz * dz) <= radius then", "if true then", function(Repair)
				return #Repair.plan(REPAIR_CFG, { carrier("A", 0, 0) }, { ship("out", 250.001, 0, 100) }) == 0
					and #Repair.plan(REPAIR_CFG, { carrier("A", 0, 0) }, { ship("edge", 250, 0, 100) }) == 1
			end)
		end)

		t.test("아군 판정 삭제: 다른 진영 함선은 고치지 않는다", function()
			expectKilled(FILE, "and CarrierRepair.isAlly(mode, carrier, ship)", "", function(Repair)
				return #Repair.plan(
					REPAIR_CFG,
					{ carrier("A", 0, 0) },
					{ ship("civ", 10, 0, 100, { Faction = "Civilian" }) }
				) == 0
			end)
		end)

		t.test("최대 체력 클램프 삭제: 회복량이 부족분을 넘지 않는다", function()
			expectKilled(
				FILE,
				"local amount = math.min(CarrierRepair.amountFor(cfg, ship.MaxHealth), missing)",
				"local amount = CarrierRepair.amountFor(cfg, ship.MaxHealth)",
				function(Repair)
					local orders = Repair.plan(REPAIR_CFG, { carrier("A", 0, 0) }, { ship("almost", 10, 0, 7990) })
					return #orders == 1 and near(orders[1].Amount, 10)
				end
			)
		end)

		t.test("파괴 함선 회복 허용(Alive 검사 삭제): 파괴된 함선은 고치지 않는다", function()
			expectKilled(FILE, "ship.Alive == true", "true", function(Repair)
				return #Repair.plan(
						REPAIR_CFG,
						{ carrier("A", 0, 0) },
						{ ship("dead", 10, 0, 100, { Alive = false }) }
					) == 0
			end)
		end)

		t.test("파괴 함선 회복 허용(Health > 0 삭제): 체력 0 함선은 고치지 않는다", function()
			expectKilled(FILE, "and ship.Health > 0", "", function(Repair)
				return #Repair.plan(
					REPAIR_CFG,
					{ carrier("A", 0, 0) },
					{ ship("zero", 10, 0, 0), ship("neg", 10, 0, -5) }
				) == 0
			end)
		end)

		t.test(
			"자기 제외 삭제: 항모는 자기 자신을 고치지 않는다(다른 항모는 고친다)",
			function()
				expectKilled(FILE, "and (includeSelf or ship.Key ~= carrier.Key)", "", function(Repair)
					local orders = Repair.plan(
						REPAIR_CFG,
						{ carrier("A", 0, 0), carrier("B", 50, 0) },
						{ ship("A", 0, 0, 100), ship("B", 50, 0, 100) }
					)
					return #orders == 2 and orders[1].Key == "B" and orders[2].Key == "A"
				end)
			end
		)

		t.test("겹침 방지 삭제: AllowStacking = false 면 함선은 한 틱에 한 번", function()
			expectKilled(FILE, "and (stacking or used[ship.Key] == nil)", "", function(Repair)
				return #Repair.plan(
							REPAIR_CFG,
							{ carrier("A", 0, 0), carrier("B", 50, 0) },
							{ ship("S", 20, 0, 100) }
						)
						== 1
					and #Repair.plan(
							cfgWith({ AllowStacking = true }),
							{ carrier("A", 0, 0), carrier("B", 50, 0) },
							{ ship("S", 20, 0, 100) }
						)
						== 2
			end)
		end)

		t.test("틱당 회복 상한 삭제: MaxRepairsPerTick 에서 멈춘다", function()
			expectKilled(FILE, "if #orders >= maxRepairs then", "if false then", function(Repair)
				local orders = Repair.plan(
					cfgWith({ MaxRepairsPerTick = 1 }),
					{ carrier("A", 0, 0) },
					{ ship("s1", 10, 0, 1), ship("s2", 20, 0, 1) }
				)
				return #orders == 1 and orders[1].Key == "s1"
			end)
		end)
	end)

	----------------------------------------------------------------------
	-- VehicleDamage.heal
	----------------------------------------------------------------------
	t.describe("VehicleDamage.heal 변이", function()
		local FILE = "VehicleDamage.luau"

		t.test("최대 체력 클램프 삭제: 회복해도 최대를 넘지 않는다", function()
			expectKilled(
				FILE,
				"local healed = math.min(gain, maxHealth - current)",
				"local healed = gain",
				function(Damage)
					local result = Damage.heal(100, 90, 50)
					return result.Health == 100 and result.Healed == 10
				end
			)
		end)

		t.test("파괴 되살림 허용: 체력 0 은 회복하지 않는다", function()
			expectKilled(
				FILE,
				"if not isFinite(health) or health <= 0 then",
				"if not isFinite(health) then",
				function(Damage)
					local dead = Damage.heal(100, 0, 50)
					local negative = Damage.heal(100, -5, 50)
					return dead.Health == 0 and dead.Healed == 0 and negative.Health == 0 and negative.Healed == 0
				end
			)
		end)
	end)

	----------------------------------------------------------------------
	-- VehicleRules (갑판·Size)
	----------------------------------------------------------------------
	local VEHICLE_CFG = {
		Summon = {
			Range = 90,
			RangeByKind = { Ship = 220 },
			PadOccupyRadius = 14,
			Cooldown = 10,
			MaxTotalVehicles = 160,
			EnabledClasses = { Air = true },
			SummonFactions = { Military = true },
		},
	}
	local REGISTRY = {
		List = { "Fighter" },
		Info = {
			Fighter = {
				Class = "Air",
				Faction = "Military",
				SummonPadKind = "Air",
				KeepOnResummon = false,
				Size = "Oversized",
			},
			Heli = {
				Class = "Air",
				Faction = "Military",
				SummonPadKind = "Air",
				KeepOnResummon = false,
				Size = "Normal",
			},
		},
	}
	local function deckPad(extra)
		local pad = {
			Id = "C1/DeckPad1",
			Kind = "Air",
			x = 0,
			z = 0,
			Yaw = 0,
			Y = 7.4,
			Deck = true,
			Carrier = "C1",
			Moving = false,
			Range = 90,
			MaxVerticalGap = 7,
		}
		for k, v in extra or {} do
			pad[k] = v
		end
		return pad
	end
	local function summon(Rules, vehicleId, pads, playerPos, vehicles)
		return Rules.checkSummon(VEHICLE_CFG, REGISTRY, {
			VehicleId = vehicleId,
			Faction = "Military",
			Alive = true,
			Ready = true,
			Unlocked = true,
			Now = 100,
			PlayerPos = playerPos,
			Pads = pads,
			Vehicles = vehicles or {},
			LiveCount = 0,
			ReplacedCount = 0,
		})
	end

	t.describe("VehicleRules 갑판·Size 변이", function()
		local FILE = "VehicleRules.luau"
		local onDeck = { x = 5, z = 0, y = 7.4 }

		t.test(
			"갑판 Size 제외 삭제: Oversized 는 갑판 패드로 소환할 수 없다(Normal 은 소환)",
			function()
				expectKilled(FILE, "if oversized then { ExcludeDeck = true } else nil", "nil", function(Rules)
					local code = summon(Rules, "Fighter", { deckPad() }, onDeck)
					local normal = summon(Rules, "Heli", { deckPad() }, onDeck)
					return code == "Oversized" and normal == "Ok"
				end)
			end
		)

		t.test("ExcludeDeck 옵션 무시: pickPad 가 갑판 패드를 후보에서 뺀다", function()
			expectKilled(
				FILE,
				"if excludeDeck then\n\t\treturn false",
				"if false then\n\t\treturn false",
				function(Rules)
					local status = Rules.pickPad(VEHICLE_CFG, "Air", { deckPad() }, onDeck, {}, { ExcludeDeck = true })
					return status == "NoPad"
				end
			)
		end)

		t.test(
			"Oversized 코드 삭제: 갑판만 범위 안이면 Oversized, 아무 패드도 없으면 NoPad",
			function()
				expectKilled(FILE, "return code.Oversized, nil", "return code.NoPad, nil", function(Rules)
					return summon(Rules, "Fighter", { deckPad() }, onDeck) == "Oversized"
						and summon(Rules, "Fighter", {}, onDeck) == "NoPad"
				end)
			end
		)

		t.test("높이 검사 삭제: 바다에서 헤엄치는 플레이어는 갑판 패드를 못 쓴다", function()
			expectKilled(
				FILE,
				"return math.abs((padY :: number) - (playerY :: number)) <= (gap :: number)",
				"return true",
				function(Rules)
					local sea = { x = 5, z = 0, y = -30 }
					return Rules.pickPad(VEHICLE_CFG, "Air", { deckPad() }, sea, {}) == "NoPad"
						and Rules.deckStatus(VEHICLE_CFG, { deckPad() }, sea) == "None"
						and Rules.pickPad(VEHICLE_CFG, "Air", { deckPad() }, onDeck, {}) == "Ready"
				end
			)
		end)

		t.test("Moving 검사 삭제: 움직이는 항모의 갑판 패드는 후보가 아니다", function()
			expectKilled(
				FILE,
				"return pad.Moving ~= true and distance <= deckRangeOf",
				"return distance <= deckRangeOf",
				function(Rules)
					return Rules.pickPad(VEHICLE_CFG, "Air", { deckPad({ Moving = true }) }, onDeck, {}) == "NoPad"
						and Rules.pickPad(VEHICLE_CFG, "Air", { deckPad() }, onDeck, {}) == "Ready"
				end
			)
		end)

		t.test(
			"자기 선체 점유 제외 삭제: 항모 자신이 자기 갑판 패드를 막지 않는다",
			function()
				expectKilled(
					FILE,
					"local ownHull = pad.Carrier ~= nil and vehicle.Id == pad.Carrier",
					"local ownHull = false",
					function(Rules)
						local own = Rules.pickPad(
							VEHICLE_CFG,
							"Air",
							{ deckPad() },
							onDeck,
							{ { x = 0, z = 0, Id = "C1" } }
						)
						local other = Rules.pickPad(
							VEHICLE_CFG,
							"Air",
							{ deckPad() },
							onDeck,
							{ { x = 0, z = 0, Id = "C2" } }
						)
						return own == "Ready" and other == "Busy"
					end
				)
			end
		)

		t.test("deckStatus 의 Moving 구분 삭제: 정지한 패드가 있어야 Ready", function()
			expectKilled(FILE, "if pad.Moving ~= true then", "if true then", function(Rules)
				return Rules.deckStatus(VEHICLE_CFG, { deckPad({ Moving = true }) }, onDeck) == "Moving"
					and Rules.deckStatus(VEHICLE_CFG, { deckPad() }, onDeck) == "Ready"
			end)
		end)
	end)

	----------------------------------------------------------------------
	-- VehicleUiState (소환 창 새 줄 상태)
	----------------------------------------------------------------------
	local UI_REGISTRY = {
		List = { "Fighter", "Tank" },
		Info = {
			Fighter = { Class = "Air", Faction = "Military", SummonPadKind = "Air", Size = "Oversized" },
			Tank = { Class = "Ground", Faction = "Military", SummonPadKind = "Ground" },
		},
	}
	local UI_STRINGS = {
		Vehicle = {
			OpenButton = "o",
			Current = "c %s",
			Hint = "h",
			StatusReady = "ready",
			StatusLocked = "locked",
			StatusDisabled = "disabled",
			StatusNoPad = "nopad %s",
			StatusBusy = "busy %s",
			StatusCooldown = "cd %d",
			StatusUnknown = "unknown",
			StatusOversized = "oversized",
			StatusDeckMoving = "deckmoving",
			PadKinds = { Air = "air", Ground = "ground" },
			Results = { Error = "err" },
		},
	}
	local function rows(State, pads, extra)
		local snapshot = { Seq = 1, Pads = pads, CooldownEndsAt = 0 }
		for k, v in extra or {} do
			snapshot[k] = v
		end
		local vm = State.summonCompute({
			Faction = "Military",
			MilitaryFaction = "Military",
			Phase = "Alive",
			AlivePhase = "Alive",
			Registry = UI_REGISTRY,
			Cfg = { Summon = { EnabledClasses = { Air = true, Ground = true } }, Client = { ResultClearSeconds = 3 } },
			Strings = UI_STRINGS,
			Unlocked = { Fighter = true, Tank = true },
			Snapshot = snapshot,
			Now = 10,
		})
		return { Fighter = vm.Rows[1], Tank = vm.Rows[2] }
	end

	t.describe("VehicleUiState 변이", function()
		local FILE = "VehicleUiState.luau"

		t.test("Oversized 줄 상태 삭제: 갑판 패드만 가까운 대형 기체 줄", function()
			expectKilled(
				FILE,
				'oversized = baseStatus == "NoPad" and padStatus ~= "NoPad"',
				"oversized = false",
				function(State)
					local result = rows(
						State,
						{ Air = "Ready", Ground = "Ready" },
						{ BasePads = { Air = "NoPad" }, Deck = "Ready" }
					)
					return result.Fighter.Status == "Oversized"
						and result.Fighter.CanSummon == false
						and result.Tank.Status == "Ready"
				end
			)
		end)

		t.test("BasePads 판정 삭제: 대형 기체 줄은 기지 패드 상태(Busy)를 따른다", function()
			expectKilled(FILE, "effectivePad = baseStatus", "effectivePad = padStatus", function(State)
				local result = rows(State, { Air = "Ready" }, { BasePads = { Air = "Busy" } })
				return result.Fighter.Status == "Busy"
			end)
		end)

		t.test("DeckMoving 줄 상태 삭제: 갑판이 움직이면 항공 줄이 DeckMoving", function()
			expectKilled(
				FILE,
				"and deckMoving and info.SummonPadKind",
				"and false and info.SummonPadKind",
				function(State)
					local result = rows(
						State,
						{ Air = "NoPad", Ground = "Ready" },
						{ BasePads = { Air = "NoPad" }, Deck = "Moving" }
					)
					return result.Fighter.Status == "DeckMoving" and result.Fighter.StatusText == "deckmoving"
				end
			)
		end)

		t.test("DeckMoving 의 항공 종류 조건 삭제: 지상 줄은 DeckMoving 이 되지 않는다", function()
			expectKilled(
				FILE,
				'and deckMoving and info.SummonPadKind == "Air" then',
				"and deckMoving then",
				function(State)
					local result = rows(State, { Air = "NoPad", Ground = "NoPad" }, { Deck = "Moving" })
					return result.Fighter.Status == "DeckMoving" and result.Tank.Status == "NoPad"
				end
			)
		end)
	end)

	----------------------------------------------------------------------
	-- SpawnChoice
	----------------------------------------------------------------------
	local CHOICE_CFG = {
		Deck = { MaxSummonSpeed = 5 },
		SpawnChoice = { MaxIdLength = 8, MaxListed = 5, NoticeReasons = { CarrierGone = true } },
	}
	local function entry(id, extra)
		local value = { Id = id, Faction = "Military", Alive = true, OwnerUserId = 7, Speed = 0 }
		for k, v in extra or {} do
			value[k] = v
		end
		return value
	end
	local function validate(Choice, choice, carriers, faction)
		return (
			Choice.validate(
				CHOICE_CFG,
				{ Choice = choice, Faction = faction or "Military", MilitaryFaction = "Military", Carriers = carriers }
			)
		)
	end

	t.describe("SpawnChoice 변이", function()
		local FILE = "SpawnChoice.luau"

		t.test("선택 검증(죽은 항모) 삭제: 죽은 항모는 고를 수 없다", function()
			expectKilled(
				FILE,
				"entry.Alive == true and entry.Faction == militaryFaction",
				"entry.Faction == militaryFaction",
				function(Choice)
					return validate(Choice, "C1", { entry("C1", { Alive = false }) }) == "NotFound"
						and validate(Choice, "C1", { entry("C1") }) == "Ok"
				end
			)
		end)

		t.test("선택 검증(타 진영 차량) 삭제: 군대 항모가 아니면 고를 수 없다", function()
			expectKilled(
				FILE,
				"entry.Alive == true and entry.Faction == militaryFaction",
				"entry.Alive == true",
				function(Choice)
					return validate(Choice, "C1", { entry("C1", { Faction = "Civilian" }) }) == "NotFound"
						and validate(Choice, "C1", { entry("C1") }) == "Ok"
				end
			)
		end)

		t.test("선택 검증(요청자 진영) 삭제: 군대가 아니면 WrongFaction", function()
			expectKilled(
				FILE,
				"input.Faction == nil or input.Faction ~= input.MilitaryFaction",
				"false",
				function(Choice)
					return validate(Choice, "C1", { entry("C1") }, "Monster") == "WrongFaction"
						and validate(Choice, nil, { entry("C1") }, "Civilian") == "WrongFaction"
				end
			)
		end)

		t.test("폴백 삭제: 사라진 항모를 고른 상태는 기지(nil)로 되돌아간다", function()
			expectKilled(FILE, "return nil, SpawnChoice.Reason.CarrierGone", "return current, nil", function(Choice)
				local effective, reason = Choice.resolve("C9", { entry("C1") }, "Military")
				local kept = Choice.resolve("C1", { entry("C1") }, "Military")
				return effective == nil and reason == "CarrierGone" and kept == "C1"
			end)
		end)

		t.test("내 항모 먼저 삭제: 목록 맨 앞은 내 항모", function()
			expectKilled(
				FILE,
				"table.insert(if isMine then mine else others, item)",
				"table.insert(others, item)",
				function(Choice)
					local list = Choice.listChoices(
						CHOICE_CFG,
						{ entry("C1", { OwnerUserId = 1 }), entry("C2", { OwnerUserId = 7 }) },
						7,
						"Military"
					)
					return list[1].Id == "C2" and list[1].IsMine == true and list[2].Id == "C1"
				end
			)
		end)
	end)

	----------------------------------------------------------------------
	-- SpawnChoiceUiState
	----------------------------------------------------------------------
	local SPAWN_UI_STRINGS = {
		SpawnChoice = {
			OpenButton = "open %s",
			ButtonBase = "base",
			ButtonCarrier = "carrier",
			BaseRowName = "baseRow",
			BaseRowDesc = "baseDesc",
			CarrierRowName = "carrier %s",
			CarrierRowNameNoOwner = "carrier",
			CarrierRowMine = "mine",
			DeckReady = "ready",
			DeckMoving = "moving",
			NoCarriers = "none",
			Hint = "hint",
			Results = { Ok = "ok", Error = "error" },
			Notices = { CarrierGone = "gone" },
		},
	}
	local function spawnUi(State, extra)
		local input = {
			Faction = "Military",
			MilitaryFaction = "Military",
			Phase = "Alive",
			AlivePhase = "Alive",
			DeadPhase = "Dead",
			Seated = false,
			Pending = false,
			Now = 100,
			Cfg = { Client = { ResultClearSeconds = 3, NoticeSeconds = 6 } },
			Strings = SPAWN_UI_STRINGS,
		}
		for k, v in extra or {} do
			input[k] = v
		end
		return State.compute(input)
	end

	t.describe("SpawnChoiceUiState 변이", function()
		local FILE = "SpawnChoiceUiState.luau"

		t.test("앉으면 버튼 숨김 삭제: 좌석에 앉은 군인에게는 버튼이 없다", function()
			expectKilled(FILE, "and input.Seated ~= true", "", function(State)
				return spawnUi(State, { Seated = true }).ButtonVisible == false and spawnUi(State).ButtonVisible == true
			end)
		end)

		t.test("결과 메시지 만료 삭제: ResultClearSeconds 가 지나면 메시지가 사라진다", function()
			expectKilled(FILE, "and now - result.At < resultClear", "", function(State)
				return spawnUi(State, { Result = { Code = "Ok", At = 99 } }).MessageText == "ok"
					and spawnUi(State, { Result = { Code = "Ok", At = 90 } }).MessageText == nil
			end)
		end)
	end)
end
