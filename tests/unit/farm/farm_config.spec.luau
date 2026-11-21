--!nonstrict
-- 10a단계 스캐폴딩 정합 시험(설계자 작성, 통과 중·읽기 전용): 파밍 Config·Names·Strings·Ui·Net·순수 모듈 시그니처가 서로 맞는지 본다.
-- 구현자는 이 스펙을 깨지 않는다(값은 자기 구역만 조정, 키 추가·삭제는 요청). 계약: docs/stages/stage-10a.md §3·§4·§5·§6.
return function(t)
	local Names = t.load("shared/Names")
	local Farm = t.load("shared/Config/Farm")
	local Vehicle = t.load("shared/Config/Vehicle")
	local Net = t.load("shared/Config/Net")
	local Strings = t.load("shared/Config/Strings")
	local Ui = t.load("shared/Config/Ui")
	local Debug = t.load("shared/Config/Debug")
	local Carrier = t.load("shared/Config/Carrier")
	local Vehicles = t.load("shared/Data/Vehicles")
	local Weapons = t.load("shared/Data/Weapons")
	local Civilian = t.load("shared/Data/Unlocks/Civilian")
	local AssetsVehicles = t.load("shared/Assets/Vehicles")
	local VehicleRules = t.load("shared/Logic/VehicleRules")
	local FarmSite = t.load("shared/Logic/FarmSite")
	local FarmLoot = t.load("shared/Logic/FarmLoot")
	local FarmLedger = t.load("shared/Logic/FarmLedger")
	local FarmSummon = t.load("shared/Logic/FarmSummon")
	local FarmUiState = t.load("shared/Logic/FarmUiState")

	local function isPositive(value)
		return type(value) == "number" and value == value and value > 0 and value < math.huge
	end

	local function isPositiveInteger(value)
		return isPositive(value) and value == math.floor(value)
	end

	local function hasFunctions(module, names)
		for _, name in names do
			if type(module[name]) ~= "function" then
				error("함수가 없다: " .. name, 0)
			end
		end
	end

	t.describe("10a 이름(Names)", function()
		t.test("Attr·Tag·Remote 가 있다", function()
			t.expect(Names.Attr.VehicleFarmed).toBe("VehicleFarmed")
			t.expect(Names.Tag.FarmSite).toBe("FarmSite")
			t.expect(Names.Remote.FarmGetState).toBe("Farm.GetState")
			t.expect(Names.Remote.FarmState).toBe("Farm.State")
			t.expect(Names.Remote.FarmResult).toBe("Farm.Result")
		end)

		t.test("Names.FarmResult 값은 FarmUiState.ResultKinds 와 같다", function()
			local values = {}
			for _, value in Names.FarmResult do
				table.insert(values, value)
			end
			table.sort(values)
			local kinds = table.clone(FarmUiState.ResultKinds)
			table.sort(kinds)
			t.expect(values).toEqual(kinds)
		end)

		t.test("순수 모듈이 쓰는 문자열이 Names 와 같다", function()
			t.expect(FarmSite.FACTION).toBe(Names.Faction.Civilian)
			t.expect(FarmLedger.Kind.Vehicle).toBe("Vehicle")
			t.expect(FarmLedger.Kind.Mod).toBe("Mod")
			t.expect(FarmLoot.Kinds).toEqual({ "Weapon", "Vehicle", "Mod" })
			t.expect(FarmSummon.SourceKind.Unlocked).toBe(Names.WeaponSource.Unlocked)
			t.expect(FarmSummon.SourceKind.Farmed).toBe(Names.WeaponSource.Farmed)
		end)
	end)

	t.describe("Config.Farm", function()
		t.test(
			"획득 표는 무기 4종·민간 차량 2종·개조 부품 5종 전부이고 가중치는 양의 정수다",
			function()
				local kinds = {}
				for id, weight in Farm.Loot.Weights do
					t.expect(isPositiveInteger(weight)).toBe(true)
					local product = Civilian[id]
					t.expect(product ~= nil).toBe(true) -- Data/Unlocks/Civilian 상품이다
					kinds[product.Kind] = (kinds[product.Kind] or 0) + 1
				end
				t.expect(kinds.Weapon).toBe(4)
				t.expect(kinds.Vehicle).toBe(2)
				t.expect(kinds.Mod).toBe(5)
				for _, weaponId in Weapons.List do
					if Weapons.Info[weaponId].Faction == "Civilian" then -- 파밍은 민간 무기만(D-399 로켓 발사기는 군 상점 전용)
						t.expect(Farm.Loot.Weights[weaponId] ~= nil).toBe(true)
					else
						t.expect(Farm.Loot.Weights[weaponId]).toBeNil()
					end
				end
				t.expect(isPositiveInteger(Farm.Loot.MaxPerItem)).toBe(true)
			end
		)

		t.test(
			"지점·재충전·플레이어 수치는 양수이고 프롬프트 거리는 서버 거리 상한 이하다",
			function()
				t.expect(Farm.Site.Kind).toBe("House")
				t.expect(isPositiveInteger(Farm.Site.MaxSites)).toBe(true)
				t.expect(isPositive(Farm.Site.PromptActivationDistance)).toBe(true)
				t.expect(Farm.Site.PromptActivationDistance <= Farm.Site.MaxDistance).toBe(true)
				t.expect(isPositive(Farm.Site.MaxHeightGap)).toBe(true)
				t.expect(Farm.Site.PromptHoldSeconds >= 0).toBe(true)
				t.expect(isPositive(Farm.Refill.Seconds)).toBe(true)
				t.expect(isPositive(Farm.Refill.CheckInterval)).toBe(true)
				t.expect(Farm.Refill.CheckInterval < Farm.Refill.Seconds).toBe(true)
				t.expect(isPositive(Farm.Player.Cooldown)).toBe(true)
				t.expect(isPositive(Farm.Player.NoticeInterval)).toBe(true)
			end
		)

		t.test("소환 배치 후보는 하나 이상이고 모두 유한하며 수치는 상식 범위다", function()
			local summon = Farm.Summon
			t.expect(#summon.Candidates >= 1).toBe(true)
			for _, candidate in summon.Candidates do
				t.expect(type(candidate.Forward)).toBe("number")
				t.expect(type(candidate.Right)).toBe("number")
				t.expect(candidate.Forward == candidate.Forward and math.abs(candidate.Forward) < math.huge).toBe(true)
			end
			t.expect(summon.MinNormalY > 0 and summon.MinNormalY <= 1).toBe(true)
			for _, key in
				{
					"RayStartHeight",
					"RayLength",
					"RootToFoot",
					"MaxStepUp",
					"MaxStepDown",
					"BoxClearance",
					"BoxLift",
					"BoxExtraHeight",
				}
			do
				t.expect(isPositive(summon[key])).toBe(true)
			end
			t.expect(summon.RayLength > summon.RayStartHeight).toBe(true)
		end)

		t.test(
			"첫 후보 앞 거리는 가장 큰 민간 차량 몸체 길이의 절반 이상이다(자기 앞에 놓으면 플레이어와 안 겹친다)",
			function()
				local first = Farm.Summon.Candidates[1]
				for _, id in Vehicles.List do
					if Vehicles.Info[id].Faction == "Civilian" then
						local size = AssetsVehicles[id].Size
						t.expect(first.Forward >= math.max(size[1], size[3]) / 2).toBe(true)
					end
				end
			end
		)

		t.test("클라이언트 수치가 맞고 열기 키는 다른 키와 겹치지 않는다", function()
			local client = Farm.Client
			t.expect(client.OpenKey).toBe("G")
			t.expect(
				client.OpenKey ~= "V" and client.OpenKey ~= "B" and client.OpenKey ~= "R" and client.OpenKey ~= "E"
			)
				.toBe(true)
			t.expect(client.OpenKey ~= Carrier.Client.OpenKey).toBe(true)
			t.expect(client.SnapshotPollSeconds >= 1).toBe(true) -- 서버 호출 제한 1/초보다 길게
			t.expect(isPositiveInteger(client.MaxVisible)).toBe(true)
			t.expect(isPositive(client.ToastSeconds)).toBe(true)
			t.expect(isPositiveInteger(client.MaxIdLength)).toBe(true)
		end)

		t.test("민간 소환을 켰고 소환 쿨다운이 호출 제한 안에 든다", function()
			t.expect(Vehicle.Summon.SummonFactions.Civilian).toBe(true)
			t.expect(Vehicle.Summon.EnabledClasses.Ground).toBe(true)
			local limit = Net.RateLimitOverrides["Vehicle.Summon"]
			t.expect(limit.PerSecond >= 1 / Vehicle.Summon.Cooldown).toBe(true)
		end)

		t.test("Net 호출 제한이 Farm.GetState 에 있다", function()
			local limit = Net.RateLimitOverrides[Names.Remote.FarmGetState]
			t.expect(limit ~= nil).toBe(true)
			t.expect(isPositive(limit.PerSecond) and isPositive(limit.Burst)).toBe(true)
			t.expect(limit.PerSecond * Farm.Client.SnapshotPollSeconds >= 1).toBe(true)
		end)

		t.test("Debug.Farm 스위치는 라이브 기본값이다", function()
			t.expect(Debug.Farm.VerboseLog).toBe(false)
			t.expect(Debug.Farm.ForceItemId).toBe("")
			t.expect(Debug.Farm.RefillTimeScale).toBe(1)
		end)
	end)

	t.describe("Strings.Farm", function()
		t.test("획득 표의 모든 상품 이름이 Strings.Items 에 있다", function()
			for id in Farm.Loot.Weights do
				t.expect(type(Strings.Items[id].Name)).toBe("string")
			end
		end)

		t.test("거절 문구는 FarmSite.Code(Ok 제외) 전부 + Unknown 을 덮는다", function()
			for code in FarmSite.Code do
				if code ~= "Ok" then
					t.expect(type(Strings.Farm.Toast.Rejected[code])).toBe("string")
				end
			end
			t.expect(type(Strings.Farm.Toast.Rejected.Unknown)).toBe("string")
		end)

		t.test(
			"소환 결과 문구는 FarmSummon.Code(Ok 제외) 전부 + Error 를 덮고 VehicleRules.Code 와 같은 이름을 쓴다",
			function()
				for code in FarmSummon.Code do
					if code ~= "Ok" then
						t.expect(type(Strings.Farm.Garage.Results[code])).toBe("string")
					end
				end
				t.expect(type(Strings.Farm.Garage.Results.Error)).toBe("string")
				for name, value in FarmSummon.Code do
					if name ~= "NoSpace" then
						t.expect(VehicleRules.Code[name]).toBe(value) -- 같은 이름은 같은 문자열(NoSpace 만 새 코드)
					end
				end
				t.expect(FarmSummon.Code.NoSpace).toBe("NoSpace")
			end
		)

		t.test("토스트·차고 문구가 문자열이고 형식 자리표시자가 맞는다", function()
			t.expect(string.find(Strings.Farm.Toast.Weapon, "%%s") ~= nil).toBe(true)
			t.expect(string.find(Strings.Farm.Toast.Vehicle, "%%s") ~= nil).toBe(true)
			t.expect(string.find(Strings.Farm.Toast.Mod, "%%s") ~= nil).toBe(true)
			t.expect(string.find(Strings.Farm.Garage.StatusCooldown, "%%d") ~= nil).toBe(true)
			t.expect(string.find(Strings.Farm.Garage.ModCount, "%%s.*%%d") ~= nil).toBe(true)
			t.expect(string.find(Strings.Farm.Garage.SourceFarmed, "%%d") ~= nil).toBe(true)
			t.expect(string.find(Strings.Farm.Garage.Current, "%%s") ~= nil).toBe(true)
			for _, key in { "Action", "Object" } do
				t.expect(type(Strings.Farm.Prompt[key])).toBe("string")
			end
		end)
	end)

	t.describe("Ui.FarmGarage·FarmToast", function()
		t.test("토스트 설정은 BaseUiState.toastRects 가 읽는 키를 BaseToast 와 같이 갖는다", function()
			for _, key in { "Size", "AnchorGap", "Gap", "ScreenMargin", "MinWidth", "FadeSeconds", "TextSize" } do
				t.expect(Ui.FarmToast[key] ~= nil).toBe(true)
				t.expect(Ui.BaseToast[key] ~= nil).toBe(true)
			end
			t.expect(Ui.FarmToast.Size).toEqual(Ui.BaseToast.Size)
		end)

		t.test(
			"차고 창 터치 버튼은 높이 44 이상이고 창 표시 순서는 진영 선택 아래다",
			function()
				local garage = Ui.FarmGarage
				t.expect(garage.SummonButtonSize[2] >= 44).toBe(true)
				t.expect(garage.CloseButtonSize[2] >= 44).toBe(true)
				t.expect(garage.DisplayOrder < Ui.FactionSelect.DisplayOrder).toBe(true)
				t.expect(garage.DisplayOrder > Ui.Shop.DisplayOrder).toBe(true)
				t.expect(garage.OpenButtonDisplayOrder).toBe(Ui.VehicleSummon.OpenButtonDisplayOrder)
				t.expect(Ui.FarmToast.DisplayOrder).toBe(Ui.BaseToast.DisplayOrder)
				t.expect(Ui.VehicleSummon.OpenButtonSize[2] >= 44).toBe(true) -- 차고 열기 버튼이 같은 크기를 쓴다
			end
		)

		t.test("차고 창 ui 에 panelRect 가 읽는 키가 모두 있다", function()
			for _, key in
				{
					"PanelWidth",
					"PanelMaxHeightScale",
					"Padding",
					"TitleHeight",
					"MessageHeight",
					"HeaderHeight",
					"RowHeight",
					"ModRowHeight",
					"RowGap",
				}
			do
				t.expect(isPositive(Ui.FarmGarage[key])).toBe(true)
			end
		end)
	end)

	t.describe("순수 모듈 시그니처", function()
		t.test("계약의 공개 함수가 모두 있다", function()
			hasFunctions(
				FarmSite,
				{ "sitesFromPlan", "newState", "take", "refill", "dueIds", "check", "cooldownLeft", "shouldNotify" }
			)
			hasFunctions(FarmLoot, { "entries", "excludedIds", "roll", "force" })
			hasFunctions(
				FarmLedger,
				{ "newLedger", "add", "count", "hasVehicle", "consume", "clear", "snapshot", "counts" }
			)
			hasFunctions(FarmSummon, { "check", "yawDegrees", "candidates", "probeBox", "evaluate" })
			hasFunctions(FarmUiState, {
				"parseSnapshot",
				"acceptSnapshot",
				"parseResult",
				"itemName",
				"toastMessage",
				"toastCompute",
				"resultMessage",
				"garageCompute",
				"panelRect",
			})
		end)
	end)
end
