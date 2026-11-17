--!nonstrict
-- 6a단계 스캐폴딩 정합 시험(설계자 작성, 통과 중·읽기 전용): 차량 Config·Data·Assets·Names·Net·Strings·Ui·순수 모듈 시그니처가 서로 맞는지 본다.
-- 구현자는 이 스펙을 깨지 않는다(값은 자기 구역만 조정, 키 추가·삭제는 요청). 계약: docs/stages/stage-6a.md §3.1·§4·§5·§6.
return function(t)
	local Names = t.load("shared/Names")
	local Vehicle = t.load("shared/Config/Vehicle")
	local Combat = t.load("shared/Config/Combat")
	local Net = t.load("shared/Config/Net")
	local Strings = t.load("shared/Config/Strings")
	local Ui = t.load("shared/Config/Ui")
	local Hud = t.load("shared/Config/Hud")
	local Debug = t.load("shared/Config/Debug")
	local Vehicles = t.load("shared/Data/Vehicles")
	local AssetsVehicles = table.clone(t.load("shared/Assets/Vehicles"))
	for id, spec in t.load("shared/Config/MilitaryVehiclePlaceholders") do
		AssetsVehicles[id] = spec
	end
	local AssetsMap = t.load("shared/Assets/Map")
	local Military = t.load("shared/Data/Unlocks/Military")
	local Civilian = t.load("shared/Data/Unlocks/Civilian")
	local MapCfg = t.load("shared/Config/Map")
	local VehicleRules = t.load("shared/Logic/VehicleRules")
	local VehicleDrive = t.load("shared/Logic/VehicleDrive")
	local VehicleCheck = t.load("shared/Logic/VehicleCheck")
	local VehicleDamage = t.load("shared/Logic/VehicleDamage")
	local VehicleUiState = t.load("shared/Logic/VehicleUiState")

	local function isPositive(value)
		return type(value) == "number" and value == value and value > 0 and value < math.huge
	end

	local function hasFunctions(module, names)
		for _, name in names do
			if type(module[name]) ~= "function" then
				error("함수가 없다: " .. name, 0)
			end
		end
	end

	local function keysOf(map)
		local list = {}
		for key in map do
			table.insert(list, key)
		end
		table.sort(list)
		return list
	end

	local KIND_OF_CLASS = { Ground = "Vehicle", Air = "Aircraft", Ship = "Ship" } -- Data/Unlocks 의 Kind 와 차량 Class 대응

	t.describe("6a 이름(Names)", function()
		t.test("Attr·Folder·Remote 가 추가되어 있고 리모트는 '영역.동작' 형식이다", function()
			for _, key in
				{
					"VehicleId",
					"VehicleHealth",
					"VehicleMaxHealth",
					"VehicleDefault",
					"VehicleDriver",
					"VehicleSpeedScale",
					"VehicleSeatRole",
				}
			do
				t.expect(Names.Attr[key]).toBe(key)
			end
			t.expect(Names.Attr.OwnerUserId).toBe("OwnerUserId")
			t.expect(Names.Tag.Vehicle).toBe("Vehicle")
			t.expect(Names.Folder.Vehicles).toBe("Vehicles")
			t.expect(Names.Remote.VehicleSummon).toBe("Vehicle.Summon")
			t.expect(Names.Remote.VehicleExit).toBe("Vehicle.Exit")
			t.expect(Names.Remote.VehicleGetState).toBe("Vehicle.GetState")
			for _, name in { Names.Remote.VehicleSummon, Names.Remote.VehicleExit, Names.Remote.VehicleGetState } do
				t.expect(string.match(name, "^%a+%.%a+$") ~= nil).toBe(true)
			end
		end)
	end)

	t.describe("Data/Vehicles", function()
		t.test("List 의 모든 차량 ID 는 Names.Item 이고 Info 에 있으며 Sort 오름차순이다", function()
			local lastSort = -1
			t.expect(#Vehicles.List).toBe(#keysOf(Vehicles.Info))
			for _, id in Vehicles.List do
				t.expect(Names.Item[id]).toBe(id)
				local info = Vehicles.Info[id]
				t.expect(info ~= nil).toBe(true)
				t.expect(info.Sort > lastSort).toBe(true)
				lastSort = info.Sort
			end
		end)

		t.test(
			"Data/Unlocks(Military·Civilian)의 차량 상품과 진영·종류가 일치한다(상점 해금과 같은 ID)",
			function()
				local products = table.clone(Military)
				for id, def in Civilian do
					products[id] = def
				end
				for _, id in Vehicles.List do
					local info = Vehicles.Info[id]
					local product = products[id]
					t.expect(product ~= nil).toBe(true)
					t.expect(product.Faction).toBe(info.Faction)
					t.expect(product.Kind).toBe(KIND_OF_CLASS[info.Class])
					t.expect(product.Sort).toBe(info.Sort)
				end
			end
		)

		t.test("진영·종류·패드 종류는 정해진 값이고 Class 와 SummonPadKind 가 맞는다", function()
			for _, id in Vehicles.List do
				local info = Vehicles.Info[id]
				t.expect(Names.Faction[info.Faction] ~= nil and info.Faction ~= "Monster").toBe(true)
				t.expect(table.find(Vehicles.Classes, info.Class) ~= nil).toBe(true)
				t.expect(info.SummonPadKind).toBe(info.Class) -- 지상 → 지상 패드, 항공 → 항공 패드, 함선 → 함선 소환 지점
				t.expect(type(info.KeepOnResummon)).toBe("boolean")
			end
		end)

		t.test("항공모함만 소환 규칙 예외(KeepOnResummon)이다 — 사양", function()
			for _, id in Vehicles.List do
				t.expect(Vehicles.Info[id].KeepOnResummon).toBe(id == Names.Item.Mil_Carrier_T1)
			end
		end)

		t.test("항공기에만 Size 가 있고 Normal/Oversized 중 하나다", function()
			for _, id in Vehicles.List do
				local info = Vehicles.Info[id]
				if info.Class == "Air" then
					t.expect(info.Size == "Normal" or info.Size == "Oversized").toBe(true)
				else
					t.expect(info.Size).toBeNil()
				end
			end
		end)

		t.test("차량 이름·설명이 Strings.Items 에 있다", function()
			for _, id in Vehicles.List do
				t.expect(type(Strings.Items[id].Name)).toBe("string")
			end
		end)
	end)

	t.describe("Assets/Vehicles", function()
		t.test(
			"모든 차량에 에셋이 있고 좌석 이름·종류가 Data/Vehicles.Seats 와 같다(운전석 = VehicleSeat, 승객석 = Seat)",
			function()
				local AssetSpec = t.load("shared/Logic/AssetSpec")
				t.expect(#keysOf(AssetsVehicles)).toBe(#Vehicles.List)
				for _, id in Vehicles.List do
					local spec = AssetsVehicles[id]
					t.expect(spec ~= nil).toBe(true)
					local ok, reason = AssetSpec.validate(id, spec)
					if not ok then
						error(tostring(reason), 0)
					end
					local kindOf = {}
					for _, part in spec.Parts do
						kindOf[part.Name] = part.Kind
					end
					local seats = Vehicles.Info[id].Seats
					t.expect(kindOf[seats.Driver]).toBe("VehicleSeat")
					for _, name in seats.Passengers do
						t.expect(kindOf[name]).toBe("Seat")
					end
					local seatParts = 0
					for _, kind in kindOf do
						if kind == "Seat" or kind == "VehicleSeat" then
							seatParts += 1
						end
					end
					t.expect(seatParts).toBe(1 + #seats.Passengers)
				end
			end
		)

		t.test(
			"지상 차량은 지상 소환 패드 안에 들어가고, 항공기는 항공 패드 안에 들어간다",
			function()
				local groundPad = AssetsMap.MapPad_Ground.Size
				local airPad = AssetsMap.MapPad_Air.Size
				for _, id in Vehicles.List do
					local info = Vehicles.Info[id]
					local size = AssetsVehicles[id].Size
					if info.Class == "Ground" then
						t.expect(size[1] <= groundPad[1] and size[3] <= groundPad[3]).toBe(true)
					elseif info.Class == "Air" then
						t.expect(size[1] <= airPad[1] and size[3] <= airPad[3]).toBe(true)
					end
				end
			end
		)

		t.test(
			"Summon.PadTopThickness 는 소환 패드 에셋의 높이와 같다(차량이 패드 윗면 위에 놓이게)",
			function()
				t.expect(Vehicle.Summon.PadTopThickness).toBe(AssetsMap.MapPad_Ground.Size[2])
				t.expect(Vehicle.Summon.PadTopThickness).toBe(AssetsMap.MapPad_Air.Size[2])
			end
		)

		t.test("기지 템플릿의 소환 패드 종류는 차량의 SummonPadKind 에 있다(Ground·Air)", function()
			for _, kind in MapCfg.BaseKinds do
				for _, pad in kind.SummonPads do
					t.expect(table.find(Vehicles.PadKinds, pad.Kind) ~= nil).toBe(true)
				end
			end
		end)
	end)

	t.describe("Config.Vehicle", function()
		t.test(
			"Stats 는 모든 차량에 MaxHealth 가 있고, 지상 차량에는 Drive 표가 완전하다",
			function()
				for _, id in Vehicles.List do
					local stats = Vehicle.Stats[id]
					t.expect(stats ~= nil).toBe(true)
					t.expect(isPositive(stats.MaxHealth)).toBe(true)
					if Vehicles.Info[id].Class == "Ground" then
						local drive = stats.Drive
						t.expect(drive ~= nil).toBe(true)
						for _, key in
							{
								"MaxSpeed",
								"ReverseRatio",
								"Acceleration",
								"Deceleration",
								"Brake",
								"TurnRate",
								"MinTurnSpeed",
							}
						do
							t.expect(isPositive(drive[key])).toBe(true)
						end
						t.expect(drive.ReverseRatio <= 1).toBe(true)
						t.expect(drive.TurnSpeedFalloff >= 0 and drive.TurnSpeedFalloff < 1).toBe(true)
						t.expect(type(drive.PivotTurn)).toBe("boolean")
						t.expect(drive.Brake >= drive.Deceleration).toBe(true)
					end
				end
				t.expect(#keysOf(Vehicle.Stats)).toBe(#Vehicles.List)
			end
		)

		t.test(
			"소환: 쿨다운·범위·점유 반경·상한은 양수이고 EnabledClasses/SummonFactions 키가 정해진 값이다",
			function()
				local summon = Vehicle.Summon
				for _, key in { "Cooldown", "Range", "PadOccupyRadius", "PadTopThickness", "MaxTotalVehicles" } do
					t.expect(isPositive(summon[key])).toBe(true)
				end
				t.expect(keysOf(summon.EnabledClasses)).toEqual((function()
					local c = table.clone(Vehicles.Classes)
					table.sort(c)
					return c
				end)())
				t.expect(keysOf(summon.SummonFactions)).toEqual(keysOf(Names.Faction))
				t.expect(summon.EnabledClasses.Ground).toBe(true)
				t.expect(summon.EnabledClasses.Air).toBe(true) -- 6c 가 켰다
				t.expect(summon.EnabledClasses.Ship).toBe(true) -- 7a 가 켰다
				t.expect(summon.SummonFactions.Military).toBe(true)
				t.expect(summon.SummonFactions.Civilian).toBe(true) -- 10a 가 켰다(6a 는 false). 민간 소환은 기지 패드가 아니라 FarmSummon 경로
				t.expect(summon.SummonFactions.Monster).toBe(false)
				t.expect(summon.PadOccupyRadius <= summon.Range).toBe(true)
			end
		)

		t.test("탑승: 괴수 불가, 군·민간 교차 탑승, E/F와 표면 거리 판정", function()
			t.expect(keysOf(Vehicle.Board.AllowedFactions)).toEqual(keysOf(Names.Faction))
			t.expect(Vehicle.Board.AllowedFactions.Monster).toBe(false)
			t.expect(Vehicle.Board.AllowedFactions.Military).toBe(true)
			t.expect(Vehicle.Board.AllowedFactions.Civilian).toBe(true)
			t.expect(isPositive(Vehicle.Board.MaxDistance)).toBe(true)
			t.expect(type(Vehicle.Board.DriverOwnerOnly)).toBe("boolean")
			t.expect(Vehicle.Board.DriverKey).toBe("E")
			t.expect(Vehicle.Board.PassengerKey).toBe("F")
		end)

		t.test("하차 후보 이름은 정해진 다섯 가지 안에 있다", function()
			for _, name in Vehicle.Exit.Candidates do
				t.expect(table.find({ "Right", "Left", "Back", "Front", "Top" }, name) ~= nil).toBe(true)
			end
			t.expect(#Vehicle.Exit.Candidates > 0).toBe(true)
		end)

		t.test("피해 배율 표의 키는 Names.DamageKind 전부이고, 중화기·폭발은 1.0이다", function()
			t.expect(keysOf(Vehicle.DamageMultiplier)).toEqual(keysOf(Names.DamageKind))
			local m = Vehicle.DamageMultiplier
			t.expect(m.Heavy).toBe(1.0)
			t.expect(m.Explosion).toBe(1.0)
			t.expect(m.Bullet > 0).toBe(true)
			t.expect(m.Melee > m.Bullet and m.Melee < m.Heavy).toBe(true)
		end)

		t.test("등록된 모든 차량의 장갑 등급에 유효한 총기 피해 배율이 있다", function()
			for _, id in Vehicles.List do
				t.expect(isPositive(Vehicle.BulletArmorMultiplier[Vehicle.Stats[id].ArmorClass])).toBe(true)
			end
		end)

		t.test(
			"파괴: 탑승자 처리는 Kill/Eject, Kill 피해는 인간 최대 체력 이상, 잔해 지연은 양수",
			function()
				t.expect(Vehicle.Destroy.OccupantFate == "Kill" or Vehicle.Destroy.OccupantFate == "Eject").toBe(true)
				t.expect(Vehicle.Destroy.OccupantDamage >= Combat.HumanMaxHealth).toBe(true)
				t.expect(isPositive(Vehicle.Destroy.WreckSeconds)).toBe(true)
			end
		)

		t.test(
			"기본 차량: 모델은 민간 지상 차량이고 타이머는 양수, 파트 예산 안에 들어간다",
			function()
				local default = Vehicle.Default
				t.expect(#default.Models >= 1).toBe(true)
				local maxParts = 0
				for _, id in default.Models do
					local info = Vehicles.Info[id]
					t.expect(info.Faction).toBe("Civilian")
					t.expect(info.Class).toBe("Ground")
					local parts = 1
					for _, part in AssetsVehicles[id].Parts do
						if part.Kind ~= "Attachment" then
							parts += 1
						end
					end
					maxParts = math.max(maxParts, parts)
				end
				for _, key in
					{
						"MaxVehicles",
						"AbandonSeconds",
						"ReturnMinDistance",
						"RespawnSeconds",
						"CheckInterval",
						"SpawnBatch",
					}
				do
					t.expect(isPositive(default[key])).toBe(true)
				end
				t.expect(default.MaxVehicles * maxParts <= Vehicle.Budget.MaxDefaultVehicleParts).toBe(true)
				t.expect(default.MaxVehicles <= MapCfg.Spawn.MaxVehicleSpawns).toBe(true)
			end
		)

		t.test(
			"속도 점검: 허용 배율 > 1, 연속 위반 시간 ≥ 1초, 예산 상한·점검 주기는 양수",
			function()
				local check = Vehicle.Check
				t.expect(check.SpeedTolerance > 1).toBe(true)
				t.expect(check.CheckInterval * check.ViolationTicks >= 1).toBe(true)
				for _, key in { "CheckInterval", "StallAllowanceSeconds", "MaxHeightAboveGround", "ForcedLockSeconds" } do
					t.expect(isPositive(check[key])).toBe(true)
				end
				-- D-377 2단계 높이 지형: 다리 상판으로 보는 여유(DeckMargin = 차폭의 절반 + 여유)는 0 이상의 유한한 수다
				t.expect(type(check.DeckMargin) == "number" and check.DeckMargin >= 0 and check.DeckMargin < math.huge)
					.toBe(true)
			end
		)

		t.test("클라이언트 입력 출처·제약 모드는 알려진 값이다", function()
			t.expect(Vehicle.Client.InputSource == "VehicleSeat" or Vehicle.Client.InputSource == "MoveDirection")
				.toBe(true)
			t.expect(Vehicle.Client.ConstraintMode == "Plane" or Vehicle.Client.ConstraintMode == "Vector").toBe(true)
			t.expect(Vehicle.Client.InputDeadzone >= 0 and Vehicle.Client.InputDeadzone < 1).toBe(true)
			t.expect(Vehicle.Client.SnapshotPollSeconds >= 1).toBe(true) -- Vehicle.GetState 호출 제한(1/초)보다 길게
		end)
	end)

	t.describe("Net·Debug·Strings·Ui", function()
		t.test(
			"차량 리모트 호출 제한이 있고, 소환 제한 ≥ 1/쿨다운, 조회 제한 ≥ 폴링 빈도",
			function()
				local overrides = Net.RateLimitOverrides
				for _, name in { Names.Remote.VehicleSummon, Names.Remote.VehicleExit, Names.Remote.VehicleGetState } do
					t.expect(overrides[name] ~= nil).toBe(true)
				end
				t.expect(overrides[Names.Remote.VehicleSummon].PerSecond >= 1 / Vehicle.Summon.Cooldown).toBe(true)
				t.expect(overrides[Names.Remote.VehicleGetState].PerSecond >= 1 / Vehicle.Client.SnapshotPollSeconds)
					.toBe(true)
			end
		)

		t.test("Debug.Vehicle 스위치는 불리언이다", function()
			t.expect(type(Debug.Vehicle.VerboseLog)).toBe("boolean")
			t.expect(type(Debug.Vehicle.SkipDefaultVehicles)).toBe("boolean")
		end)

		t.test(
			"Strings.Vehicle: 소환 결과 문구는 Logic/VehicleRules.Code 의 모든 코드를 덮는다(Failed 포함, Error 는 클라이언트 전용)",
			function()
				for code in VehicleRules.Code do
					t.expect(type(Strings.Vehicle.Results[code])).toBe("string")
				end
				t.expect(type(Strings.Vehicle.Results.Error)).toBe("string")
				for _, key in
					{
						"OpenButton",
						"WindowTitle",
						"CloseButton",
						"SummonButton",
						"Current",
						"Hint",
						"StatusReady",
						"StatusLocked",
						"StatusDisabled",
						"StatusNoPad",
						"StatusBusy",
						"StatusCooldown",
						"StatusUnknown",
						"RoleDriver",
						"RolePassenger",
						"Speed",
						"Health",
						"ExitButton",
						"HintPc",
						"ExitKey",
					}
				do
					t.expect(type(Strings.Vehicle[key])).toBe("string")
				end
				for _, kind in Vehicles.PadKinds do
					t.expect(type(Strings.Vehicle.PadKinds[kind])).toBe("string")
				end
				for _, key in { "Action", "Driver", "Passenger" } do
					t.expect(type(Strings.Vehicle.Prompt[key])).toBe("string")
				end
			end
		)

		t.test(
			"Ui: 하차 버튼 ≥ Hud.MinButtonPx, 표시 순서(PointsHud 40 < VehicleHud 41 ≤ Combat 42 < OpenButton 43 < Shop 45 < VehicleSummon 47 < FactionSelect 50)",
			function()
				t.expect(
					Ui.VehicleHud.ExitButtonSize[2] >= Hud.MinButtonPx
						and Ui.VehicleHud.ExitButtonSize[1] >= Hud.MinButtonPx
				).toBe(true)
				t.expect(Ui.VehicleSummon.SummonButtonSize[2] >= 60).toBe(true)
				t.expect(Ui.PointsHud.DisplayOrder < Ui.VehicleHud.DisplayOrder).toBe(true)
				t.expect(Ui.VehicleHud.DisplayOrder <= Ui.Combat.DisplayOrder).toBe(true)
				t.expect(Ui.Combat.DisplayOrder < Ui.VehicleSummon.OpenButtonDisplayOrder).toBe(true)
				t.expect(Ui.VehicleSummon.OpenButtonDisplayOrder < Ui.Shop.DisplayOrder).toBe(true)
				t.expect(Ui.Shop.DisplayOrder < Ui.VehicleSummon.DisplayOrder).toBe(true)
				t.expect(Ui.VehicleSummon.DisplayOrder < Ui.FactionSelect.DisplayOrder).toBe(true)
			end
		)
	end)

	t.describe("순수 모듈 시그니처(스텁은 호출하면 error — 구현자가 채운다)", function()
		t.test("Logic 모듈들이 계약의 함수를 export 한다", function()
			hasFunctions(VehicleRules, {
				"checkSummon",
				"pickPad",
				"cooldownLeft",
				"planResummon",
				"canBoard",
				"exitCandidates",
				"pickDefaultPoints",
				"defaultModelFor",
				"newDefaultState",
				"defaultStep",
				"seatRole",
				"seatNames",
				"maxHealth",
				"driveStats",
				"summonList",
				"partCount",
			})
			hasFunctions(VehicleDrive, {
				"newState",
				"sanitizeInput",
				"step",
				"forwardSpeed",
				"velocity",
				"inputFromMove",
				"topSpeed",
			})
			hasFunctions(VehicleCheck, { "newCheck", "checkStep" })
			hasFunctions(
				VehicleDamage,
				{ "relationTarget", "multiplier", "finalAmount", "apply", "rescaleHealth", "destroyPlan" }
			)
			hasFunctions(VehicleUiState, {
				"summonCompute",
				"acceptSnapshot",
				"hudCompute",
				"shouldHideCombatHud",
				"openButtonRect",
				"panelRect",
				"hudLayout",
			})
		end)

		t.test(
			"코드 표에는 소환 15개(종류별 상한 포함), 탑승 11개, 패드 상태 3개, 기본 차량 동작 3개가 있다",
			function()
				t.expect(#keysOf(VehicleRules.Code)).toBe(15)
				t.expect(VehicleRules.Code.CategoryLimit).toBe("CategoryLimit")
				t.expect(#keysOf(VehicleRules.BoardCode)).toBe(11)
				t.expect(#keysOf(VehicleRules.PadStatus)).toBe(3)
				t.expect(#keysOf(VehicleRules.DefaultAction)).toBe(3)
				t.expect(#keysOf(VehicleCheck.Reason)).toBe(3)
			end
		)
	end)
end
