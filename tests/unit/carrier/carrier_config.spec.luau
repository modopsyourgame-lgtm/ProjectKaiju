--!nonstrict
-- 7b단계 스캐폴딩 정합 시험(설계자 작성, 통과 중·읽기 전용): 항모 갑판의 Config·Data·Assets·Names·Net·Strings·Ui·순수 모듈 시그니처가 서로 맞는지 본다.
-- 구현자는 이 스펙을 깨지 않는다(값은 자기 구역만 조정, 키 추가·삭제는 요청). 계약: docs/stages/stage-7b.md §3·§4·§5·§9, 결정 D-188~D-200.
-- 사양 문장: "모든 군인이 항모 갑판을 스폰 지점으로 골라 항공 유닛(전투기, 헬기)을 소환할 수 있다" · "Oversized는 갑판 소환을 거부한다" · "항모는 반경 안의 아군 함선 체력을 주기적으로 수리·회복한다(반경과 회복량은 Config)".
return function(t)
	local Names = t.load("shared/Names")
	local Carrier = t.load("shared/Config/Carrier")
	local Aircraft = t.load("shared/Config/Aircraft")
	local Vehicle = t.load("shared/Config/Vehicle")
	local Ship = t.load("shared/Config/Ship")
	local Net = t.load("shared/Config/Net")
	local Strings = t.load("shared/Config/Strings")
	local Ui = t.load("shared/Config/Ui")
	local Debug = t.load("shared/Config/Debug")
	local Game = t.load("shared/Config/Game")
	local FactionCfg = t.load("shared/Config/Faction")
	local MapCfg = t.load("shared/Config/Map")
	local VehicleData = t.load("shared/Data/Vehicles")
	local AssetsVehicles = table.clone(t.load("shared/Assets/Vehicles"))
	for id, spec in t.load("shared/Config/MilitaryVehiclePlaceholders") do
		AssetsVehicles[id] = spec
	end
	local AssetSpec = t.load("shared/Logic/AssetSpec")
	local CarrierDeck = t.load("shared/Logic/CarrierDeck")
	local CarrierRepair = t.load("shared/Logic/CarrierRepair")
	local SpawnChoice = t.load("shared/Logic/SpawnChoice")
	local SpawnChoiceUiState = t.load("shared/Logic/SpawnChoiceUiState")
	local VehicleRules = t.load("shared/Logic/VehicleRules")
	local VehicleDamage = t.load("shared/Logic/VehicleDamage")

	local CARRIER = "Mil_Carrier_T1"
	local TOUCH_MIN = 44 -- 터치 버튼 최소 높이(px, 지침: ≥ 44)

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

	local function partNamed(assetId, name)
		for _, part in AssetsVehicles[assetId].Parts do
			if part.Name == name then
				return part
			end
		end
		return nil
	end

	local function hullSize()
		local size = AssetsVehicles[CARRIER].Size
		return size[1], size[2], size[3]
	end

	local function militaryCap()
		return math.floor((Game.MaxPlayers - FactionCfg.MonsterCap) / 2)
	end

	local function countFormat(text)
		local _, count = string.gsub(text, "%%[sd]", "")
		return count
	end

	t.describe("7b 스캐폴딩 정합: Config.Carrier", function()
		t.test("Config.Carrier 의 모든 수치는 유한한 양수고 불리언·이름 키가 있다", function()
			for _, key in { "MaxSummonSpeed", "SummonRange", "MaxVerticalGap", "PadThickness", "TakeoffMarginRatio" } do
				t.expect(isPositive(Carrier.Deck[key])).toBe(true)
			end
			for _, key in { "HeightOffset", "OccupyRadius", "OccupyVerticalGap" } do
				t.expect(isPositive(Carrier.Spawn[key])).toBe(true)
			end
			for _, key in { "MaxIdLength", "MaxListed" } do
				t.expect(isPositive(Carrier.SpawnChoice[key])).toBe(true)
			end
			for _, key in
				{
					"Interval",
					"Radius",
					"AmountRatio",
					"MaxCarriersPerTick",
					"MaxShipsConsidered",
					"MaxRepairsPerTick",
				}
			do
				t.expect(isPositive(Carrier.Repair[key])).toBe(true)
			end
			for _, key in { "PollSeconds", "ResultClearSeconds", "NoticeSeconds", "WaitForChildTimeout" } do
				t.expect(isPositive(Carrier.Client[key])).toBe(true)
			end
			t.expect(type(Carrier.Repair.IncludeSelf)).toBe("boolean")
			t.expect(type(Carrier.Repair.AllowStacking)).toBe("boolean")
			t.expect(Carrier.Repair.AllyMode == "Faction" or Carrier.Repair.AllyMode == "Owner").toBe(true)
			t.expect(type(Carrier.Client.OpenKey)).toBe("string")
			t.expect(Carrier.Client.OpenKey ~= "").toBe(true)
			t.expect(Debug.Carrier.VerboseLog).toBe(false)
		end)

		t.test(
			"갑판 소환 정지 한도는 빈 항모(Anchored 0)를 허용하고 항모 최고 속도보다 훨씬 낮다",
			function()
				t.expect(Carrier.Deck.MaxSummonSpeed < Ship.Stats[CARRIER].MaxSpeed).toBe(true)
				t.expect(Carrier.Deck.MaxSummonSpeed >= 0).toBe(true)
			end
		)

		t.test(
			"항모 수리: 반경은 항모 반길이보다 크고 회복 비율은 1 미만이며 한 틱 상한이 군대 상한 이상이다",
			function()
				local _, _, length = hullSize()
				t.expect(Carrier.Repair.Radius > length / 2).toBe(true)
				t.expect(Carrier.Repair.AmountRatio < 1).toBe(true)
				t.expect(Carrier.Repair.MaxCarriersPerTick >= militaryCap()).toBe(true) -- 항모는 플레이어당 1척
				t.expect(Carrier.Repair.MaxShipsConsidered >= 2 * militaryCap()).toBe(true) -- 함선은 플레이어당 최대 2척(항모 + 1척)
				t.expect(Carrier.Repair.MaxRepairsPerTick >= Carrier.Repair.MaxShipsConsidered).toBe(true)
				t.expect(Carrier.Repair.MaxShipsConsidered <= Vehicle.Summon.MaxTotalVehicles).toBe(true)
			end
		)

		t.test("항모 수리는 완전 회복에 현실적인 시간(수십 초~수백 초)이 걸린다", function()
			local seconds = Carrier.Repair.Interval / Carrier.Repair.AmountRatio
			t.expect(seconds >= 30).toBe(true)
			t.expect(seconds <= 600).toBe(true)
		end)

		t.test(
			"스폰 선택 목록 상한은 군대 상한 이상, 식별자 길이 상한은 'C' + 정수 6자리를 담는다",
			function()
				t.expect(Carrier.SpawnChoice.MaxListed >= militaryCap()).toBe(true)
				t.expect(Carrier.SpawnChoice.MaxIdLength >= 7).toBe(true)
			end
		)

		t.test(
			"갑판 소환 범위는 기본 소환 범위와 독립 키지만 갑판 길이 안을 덮는다",
			function()
				local _, _, length = hullSize()
				t.expect(Carrier.Deck.SummonRange >= length / 2 - 20).toBe(true)
			end
		)
	end)

	t.describe("7b 스캐폴딩 정합: Data/Vehicles 갑판 구조와 Assets 갑판 패드", function()
		local deck = VehicleData.Info[CARRIER].Deck

		t.test("Deck 은 항공모함에만 있고 TopY 는 몸체 높이의 절반이다", function()
			for _, id in VehicleData.List do
				if id ~= CARRIER then
					t.expect(VehicleData.Info[id].Deck).toBeNil()
				end
			end
			local _, height = hullSize()
			t.expect(deck.TopY).toBe(height / 2)
		end)

		t.test(
			"갑판 패드 2~3곳·부활 지점 4~8곳, Id 는 유일하고 오프셋은 선체 안·높이는 갑판 윗면",
			function()
				local w, _, l = hullSize()
				t.expect(#deck.Pads >= 2 and #deck.Pads <= 3).toBe(true)
				t.expect(#deck.Spawns >= 4 and #deck.Spawns <= 8).toBe(true)
				local seen = {}
				for _, list in { deck.Pads, deck.Spawns } do
					for _, entry in list do
						t.expect(seen[entry.Id]).toBeNil()
						seen[entry.Id] = true
						t.expect(math.abs(entry.Offset[1]) <= w / 2).toBe(true)
						t.expect(math.abs(entry.Offset[3]) <= l / 2).toBe(true)
						t.expect(entry.Offset[2]).toBe(deck.TopY)
						t.expect(type(entry.Yaw)).toBe("number")
					end
				end
			end
		)

		t.test(
			"Assets 에 갑판 패드·부활 지점 표식이 Data 와 같은 Id·위치로 있고 충돌이 없다(패드는 이름표 '항공 패드')",
			function()
				t.expect(AssetSpec.validate(CARRIER, AssetsVehicles[CARRIER])).toBe(true)
				for _, pad in deck.Pads do
					local part = partNamed(CARRIER, pad.Id)
					t.expect(part ~= nil).toBe(true)
					t.expect(part.Kind).toBe("Part")
					t.expect(part.CanCollide).toBe(false)
					t.expect(part.Label).toBe("항공 패드")
					t.expect(part.Offset[1]).toBe(pad.Offset[1])
					t.expect(part.Offset[3]).toBe(pad.Offset[3])
					t.expect(part.Size[2]).toBe(Carrier.Deck.PadThickness)
					t.expect(math.abs(part.Offset[2] - (deck.TopY + Carrier.Deck.PadThickness / 2)) < 1e-9).toBe(true)
				end
				for _, spawn in deck.Spawns do
					local part = partNamed(CARRIER, spawn.Id)
					t.expect(part ~= nil).toBe(true)
					t.expect(part.Kind).toBe("Part")
					t.expect(part.CanCollide).toBe(false)
					t.expect(part.Label).toBeNil()
					t.expect(part.Offset[1]).toBe(spawn.Offset[1])
					t.expect(part.Offset[3]).toBe(spawn.Offset[3])
				end
			end
		)

		t.test(
			"갑판 패드 박스는 항공기(전투기·헬기)의 몸·날개·회전 날개 박스가 들어갈 만큼 크다",
			function()
				for _, pad in deck.Pads do
					local part = partNamed(CARRIER, pad.Id)
					local fighter = AssetsVehicles.Mil_Fighter_T1
					local heli = AssetsVehicles.Mil_Heli_T1
					t.expect(part.Size[1] >= partNamed("Mil_Fighter_T1", "Wing").Size[1]).toBe(true)
					t.expect(part.Size[3] >= fighter.Size[3]).toBe(true)
					t.expect(part.Size[1] >= partNamed("Mil_Heli_T1", "Rotor").Size[1]).toBe(true)
					t.expect(part.Size[1] >= heli.Size[1] and part.Size[3] >= heli.Size[3]).toBe(true)
				end
			end
		)

		t.test(
			"갑판 패드끼리 소환 점유 원(PadOccupyRadius)이 겹치지 않고 서로의 이륙 차선을 막지 않는다",
			function()
				local radius = Vehicle.Summon.PadOccupyRadius
				local wing = partNamed("Mil_Fighter_T1", "Wing").Size[1]
				for i = 1, #deck.Pads do
					for j = i + 1, #deck.Pads do
						local a, b = deck.Pads[i].Offset, deck.Pads[j].Offset
						local dx, dz = a[1] - b[1], a[3] - b[3]
						t.expect(math.sqrt(dx * dx + dz * dz) > 2 * radius).toBe(true)
						t.expect(math.abs(dx) >= wing).toBe(true) -- 차선이 엇갈려 앞 패드의 주기 기체가 뒤 패드 이륙을 막지 않는다
					end
				end
			end
		)

		t.test("좌석은 항공기 이륙 활주 경로(패드에서 선수 쪽)에 있지 않다", function()
			for _, pad in deck.Pads do
				local padPart = partNamed(CARRIER, pad.Id)
				for _, part in AssetsVehicles[CARRIER].Parts do
					if part.Kind == "Seat" or part.Kind == "VehicleSeat" then
						local aheadOfPad = part.Offset[3] < pad.Offset[3] + padPart.Size[3] / 2 -- 패드 뒤끝보다 선수 쪽
						local sameLane = math.abs(part.Offset[1] - pad.Offset[1])
							< padPart.Size[1] / 2 + part.Size[1] / 2
						t.expect(aheadOfPad and sameLane).toBe(false)
					end
				end
			end
		end)

		t.test(
			"좌석·부활 지점은 항공 패드 박스와 겹치지 않는다(갑판 위 서로 다른 구역)",
			function()
				local function rectOverlap(a, b)
					return math.abs(a.Offset[1] - b.Offset[1]) < (a.Size[1] + b.Size[1]) / 2
						and math.abs(a.Offset[3] - b.Offset[3]) < (a.Size[3] + b.Size[3]) / 2
				end
				for _, pad in deck.Pads do
					local padPart = partNamed(CARRIER, pad.Id)
					for _, part in AssetsVehicles[CARRIER].Parts do
						if
							part.Kind == "Seat"
							or part.Kind == "VehicleSeat"
							or string.sub(part.Name, 1, 9) == "DeckSpawn"
						then
							t.expect(rectOverlap(padPart, part)).toBe(false)
						end
					end
				end
			end
		)

		t.test(
			"갑판에 선 모든 부활 지점은 최소 한 갑판 패드의 소환 범위(수평) 안이다",
			function()
				for _, spawn in deck.Spawns do
					local best = math.huge
					for _, pad in deck.Pads do
						local dx, dz = spawn.Offset[1] - pad.Offset[1], spawn.Offset[3] - pad.Offset[3]
						best = math.min(best, math.sqrt(dx * dx + dz * dz))
					end
					t.expect(best <= Carrier.Deck.SummonRange).toBe(true)
				end
			end
		)

		t.test("부활 지점끼리 사용 중 반경(OccupyRadius)보다 떨어져 있다", function()
			for i = 1, #deck.Spawns do
				for j = i + 1, #deck.Spawns do
					local a, b = deck.Spawns[i].Offset, deck.Spawns[j].Offset
					local dx, dz = a[1] - b[1], a[3] - b[3]
					t.expect(math.sqrt(dx * dx + dz * dz) > Carrier.Spawn.OccupyRadius).toBe(true)
				end
			end
		end)

		t.test(
			"전투기 이륙 활주 필요 거리 x 여유 <= 모든 갑판 패드에서 선수 끝까지 거리(TakeoffSpeed·Acceleration)",
			function()
				local _, _, length = hullSize()
				for _, id in VehicleData.List do
					local info = VehicleData.Info[id]
					if info.Class == "Air" and info.FlightModel == "FixedWing" and info.Size ~= "Oversized" then
						local stats = Aircraft.Stats[id]
						local need = stats.TakeoffSpeed * stats.TakeoffSpeed / (2 * stats.Acceleration)
						for _, pad in deck.Pads do
							local run = pad.Offset[3] + length / 2
							t.expect(need * Carrier.Deck.TakeoffMarginRatio <= run).toBe(true)
						end
					end
				end
			end
		)

		t.test(
			"갑판 윗면 고도(수면 + 흘수 차)는 항공 점검의 최저·최고 고도 사이다(MinHeight 는 지면 기준)",
			function()
				local waterY = MapCfg.GroundY - MapCfg.WaterDrop
				local halfHeight = AssetsVehicles[CARRIER].Size[2] / 2
				local hullCenter = waterY - Ship.Stats[CARRIER].Draft + halfHeight
				local deckTop = hullCenter + deck.TopY
				local altitude = deckTop + Carrier.Deck.PadThickness - MapCfg.GroundY
				t.expect(altitude > Aircraft.Altitude.MinHeight).toBe(true)
				t.expect(altitude < Aircraft.Altitude.MaxHeight).toBe(true)
				-- 서 있는 군인 루트(갑판 윗면 + 대략 3)와 패드 높이 차가 높이 허용 안, 수면의 군인(루트 ≈ 수면)은 허용 밖이어야 한다
				local standingGap = 3
				local swimmerGap = deckTop + Carrier.Deck.PadThickness - waterY
				t.expect(standingGap <= Carrier.Deck.MaxVerticalGap).toBe(true)
				t.expect(swimmerGap > Carrier.Deck.MaxVerticalGap).toBe(true)
			end
		)

		t.test(
			"모든 항공기 Size 는 Normal 이다(Oversized 는 시험이 데이터를 주입해 확인) — 값은 Normal | Oversized 뿐",
			function()
				for _, id in VehicleData.List do
					local info = VehicleData.Info[id]
					if info.Class == "Air" then
						t.expect(info.Size == "Normal" or info.Size == "Oversized").toBe(true)
					else
						t.expect(info.Size).toBeNil()
					end
				end
			end
		)
	end)

	t.describe("7b 스캐폴딩 정합: Names·Net·Strings·Ui", function()
		t.test("Names.Remote 에 스폰 선택 리모트 3개가 있고 Net 호출 제한이 양수다", function()
			t.expect(Names.Remote.SpawnGetChoices).toBe("Spawn.GetChoices")
			t.expect(Names.Remote.SpawnSetChoice).toBe("Spawn.SetChoice")
			t.expect(Names.Remote.SpawnChoiceChanged).toBe("Spawn.ChoiceChanged")
			for _, name in { Names.Remote.SpawnGetChoices, Names.Remote.SpawnSetChoice } do
				local override = Net.RateLimitOverrides[name]
				t.expect(override ~= nil).toBe(true)
				t.expect(isPositive(override.PerSecond) and isPositive(override.Burst)).toBe(true)
			end
		end)

		t.test(
			"스폰 선택 창 조회 주기는 서버 호출 제한(GetChoices 초당 1회)보다 길다",
			function()
				local override = Net.RateLimitOverrides[Names.Remote.SpawnGetChoices]
				t.expect(Carrier.Client.PollSeconds >= 1 / override.PerSecond).toBe(true)
			end
		)

		t.test(
			"Strings.Vehicle 에 Oversized 결과·상태 문구가 있고 Code.Oversized 와 이름이 같다",
			function()
				t.expect(VehicleRules.Code.Oversized).toBe("Oversized")
				t.expect(type(Strings.Vehicle.Results.Oversized)).toBe("string")
				t.expect(type(Strings.Vehicle.StatusOversized)).toBe("string")
				t.expect(type(Strings.Vehicle.StatusDeckMoving)).toBe("string")
				for code in VehicleRules.Code do
					if code ~= "Ok" then
						t.expect(type(Strings.Vehicle.Results[code])).toBe("string")
					end
				end
			end
		)

		t.test(
			"Strings.SpawnChoice 의 문구 키·서식(%s)이 맞고 Results·Notices 가 코드·사유를 모두 덮는다",
			function()
				local s = Strings.SpawnChoice
				for _, key in
					{
						"OpenButton",
						"ButtonBase",
						"ButtonCarrier",
						"WindowTitle",
						"CloseButton",
						"SelectButton",
						"SelectedLabel",
						"BaseRowName",
						"BaseRowDesc",
						"CarrierRowName",
						"CarrierRowNameNoOwner",
						"CarrierRowMine",
						"DeckReady",
						"DeckMoving",
						"NoCarriers",
						"Hint",
					}
				do
					t.expect(type(s[key])).toBe("string")
				end
				t.expect(countFormat(s.OpenButton)).toBe(1)
				t.expect(countFormat(s.CarrierRowName)).toBe(1)
				t.expect(countFormat(s.CarrierRowNameNoOwner)).toBe(0)
				for code in SpawnChoice.Code do
					t.expect(type(s.Results[code])).toBe("string")
				end
				t.expect(type(s.Results.Error)).toBe("string")
				for reason, notify in Carrier.SpawnChoice.NoticeReasons do
					t.expect(SpawnChoice.Reason[reason] ~= nil).toBe(true)
					if notify then
						t.expect(type(s.Notices[reason])).toBe("string")
					end
				end
			end
		)

		t.test(
			"Ui.SpawnChoice: 터치 버튼·줄 높이 44px 이상, 표시 순서는 차량 소환 창 위·진영 선택 아래",
			function()
				local ui = Ui.SpawnChoice
				t.expect(ui.OpenButtonSize[2] >= TOUCH_MIN).toBe(true)
				t.expect(ui.SelectButtonSize[2] >= TOUCH_MIN).toBe(true)
				t.expect(ui.CloseButtonSize[2] >= TOUCH_MIN).toBe(true)
				t.expect(ui.RowHeight >= TOUCH_MIN).toBe(true)
				t.expect(ui.DisplayOrder > Ui.VehicleSummon.DisplayOrder).toBe(true)
				t.expect(ui.DisplayOrder < Ui.FactionSelect.DisplayOrder).toBe(true)
				t.expect(ui.RowHeight >= ui.SelectButtonSize[2]).toBe(true)
				t.expect(ui.PanelWidth >= ui.SelectButtonSize[1] + 2 * ui.Padding).toBe(true)
			end
		)
	end)

	t.describe("7b 스캐폴딩 정합: 순수 모듈 시그니처(스텁 포함)", function()
		t.test("CarrierDeck·CarrierRepair·SpawnChoice·SpawnChoiceUiState 에 계약의 함수가 있다", function()
			hasFunctions(CarrierDeck, {
				"carrierId",
				"yawOf",
				"isStill",
				"worldPads",
				"worldSpawns",
				"occupiedSpawns",
				"pickSpawnIndex",
				"takeoffRun",
				"runToBow",
			})
			hasFunctions(CarrierRepair, { "isAlly", "amountFor", "plan" })
			hasFunctions(SpawnChoice, { "validate", "listChoices", "resolve", "shouldNotify" })
			hasFunctions(SpawnChoiceUiState, { "compute", "acceptSnapshot", "buttonRect", "panelRect" })
		end)

		t.test("VehicleRules.deckStatus·DeckStatus·VehicleDamage.heal 이 있다", function()
			hasFunctions(VehicleRules, { "deckStatus", "pickPad", "checkSummon", "occupiesPad" })
			hasFunctions(VehicleDamage, { "heal", "apply" })
			t.expect(VehicleRules.DeckStatus).toEqual({ None = "None", Moving = "Moving", Ready = "Ready" })
			t.expect(CarrierRepair.AllyMode).toEqual({ Faction = "Faction", Owner = "Owner" })
			t.expect(SpawnChoice.Code.Ok).toBe("Ok")
		end)

		t.test(
			"항모 소환 규칙 예외(KeepOnResummon)는 7a 그대로다 — 갑판 기능이 이를 바꾸지 않는다",
			function()
				t.expect(VehicleData.Info[CARRIER].KeepOnResummon).toBe(true)
				t.expect(Vehicle.Summon.EnabledClasses.Ship).toBe(true)
				t.expect(Vehicle.Summon.EnabledClasses.Air).toBe(true)
			end
		)
	end)
end
