--!nonstrict
-- 상세 정보의 실제 연결(src/shared/ItemDetailSource.luau)과 시험용 환경(tests/support/ItemDetailData.luau)이 같은 조각을 같은 이름으로 채우는지 검사한다(D-396).
-- 시험이 진짜 게임과 다른 데이터·함수를 쓰고 있으면 "같은 출처" 시험이 의미가 없어지므로, 어긋나면 여기서 실패한다.
local ItemDetailData = require("../../support/ItemDetailData")

return function(t)
	local expect = t.expect
	local data = ItemDetailData.new(t)
	local source = t.readFile("src/shared/ItemDetailSource.luau")
	local support = t.readFile("tests/support/ItemDetailData.luau")

	-- 소스에서 "이름 = require(...)" 형태로 채운 이름들을 모은다(블록 안: Data = { … } / Rules = { … })
	local function namesIn(text, blockName)
		-- 블록이 어디서 닫히는지는 들여쓰기로 알 수 있으므로, 여러 닫는 모양 중 가장 짧게 닫히는 것을 본문으로 본다
		local body = nil
		for _, closing in { "\n\t\t},", "\n\t},", "\n\t}\n", "\n}\n" } do
			local candidate = string.match(text, "\n\t*" .. blockName .. " = {(.-)" .. closing)
			if candidate ~= nil and (body == nil or #candidate < #body) then
				body = candidate
			end
		end
		body = body or ""
		local names = {}
		for name in string.gmatch("\n" .. body, "\n\t+([%w_]+) = ") do -- 줄 맨 앞의 이름만(안쪽 표의 이름은 제외)
			names[name] = true
		end
		return names
	end

	t.describe("연결과 시험 환경의 조각 이름이 같다", function()
		for _, block in { "Data", "Rules" } do
			t.test(
				block
					.. ": ItemDetailSource 가 채우는 이름 = 시험 환경이 채우는 이름 = Logic/ItemDetail.Required",
				function()
					local fromSource = namesIn(source, if block == "Rules" then "local Rules" else block)
					local fromSupport = namesIn(support, if block == "Rules" then "local rules" else block)
					for _, name in data.Logic.Required[block] do
						if not fromSource[name] then
							error("ItemDetailSource 가 " .. block .. "." .. name .. " 를 채우지 않는다", 0)
						end
						if not fromSupport[name] then
							error(
								"시험 환경(ItemDetailData)이 "
									.. block
									.. "."
									.. name
									.. " 를 채우지 않는다",
								0
							)
						end
					end
					for name in fromSource do
						expect(table.find(data.Logic.Required[block], name) ~= nil).toBe(true)
					end
				end
			)
		end

		t.test("Config 조각: 필요한 섹션이 모두 실제 Config 섹션 파일로 존재한다", function()
			for _, name in data.Logic.Required.Config do
				expect(data.Config[name] ~= nil).toBe(true)
			end
		end)

		t.test(
			"실제 연결은 게임이 쓰는 같은 집계를 읽는다: EquipmentData(차량·휴대 무기 레지스트리)·UnlockCatalog(카탈로그)·집계 Config",
			function()
				for _, word in
					{
						'require(Shared:WaitForChild("EquipmentData"))',
						"Vehicles = equipment.Vehicles",
						"Weapons = equipment.Rifles",
						"Catalog = { Items = mergedItems() }",
						"for _, section in { Monsters, Military, Civilian, equipment.Items } do",
						"Config = config",
					}
				do
					if string.find(source, word, 1, true) == nil then
						error("ItemDetailSource 에 '" .. word .. "' 가 없다", 0)
					end
				end
				-- 시험 환경도 같은 입력으로 만든다(Config 확장·동역학·장비 레지스트리·카탈로그)
				for _, word in
					{
						"Equipment.extendConfig(config, roster, vehiclesData)",
						".apply(config, roster)",
						"Weapons = registry.Rifles",
						"Vehicles = registry.Vehicles",
					}
				do
					if string.find(support, word, 1, true) == nil then
						error("ItemDetailData 에 '" .. word .. "' 가 없다", 0)
					end
				end
			end
		)

		t.test(
			"상품 목록(카탈로그): 실제 연결이 합치는 섹션 데이터와 진짜 UnlockCatalog 가 같은 항목·종류·괴수 사실을 가진다",
			function()
				-- ItemDetailSource.mergedItems 와 같은 합치기(군·민간·괴수 섹션 + 장비 항목)
				local items = {}
				for _, section in
					{
						t.load("shared/Data/Unlocks/Monsters"),
						t.load("shared/Data/Unlocks/Military"),
						t.load("shared/Data/Unlocks/Civilian"),
						data.Registry.Items,
					}
				do
					for id, item in section do
						items[id] = item
					end
				end
				local count = 0
				for id, item in data.Catalog.Items do
					count += 1
					local merged = items[id]
					expect(merged ~= nil).toBe(true)
					for _, field in { "Kind", "Family", "Habitat", "Tier", "Faction" } do
						expect(merged[field]).toBe(item[field])
					end
				end
				local mergedCount = 0
				for _ in items do
					mergedCount += 1
				end
				expect(mergedCount).toBe(count)
			end
		)

		t.test(
			"판정 쪽 연결이 그대로다: 서버가 읽는 규칙 함수들이 상세 정보가 읽는 함수와 같은 모듈에 있다",
			function()
				local rules = data.Rules
				for _, pair in
					{
						{ "VehicleRules", "maxHealth" },
						{ "VehicleRules", "driveStats" },
						{ "VehicleDrive", "topSpeed" },
						{ "ShipDrive", "maxSpeed" },
						{ "AircraftDrive", "maxSpeed3D" },
						{ "VehicleWeapon", "projectileSpec" },
						{ "VehicleWeapon", "weaponsOfMounted" },
						{ "VehicleWeapon", "checkOperator" },
						{ "WeaponRules", "newSlot" },
						{ "Ballistics", "effectiveRange" },
						{ "MonsterStats", "compute" },
						{ "Habitat", "environment" },
						{ "Habitat", "environmentMultiplier" },
						{ "Flight", "limits" },
						{ "Flight", "groundWalkSpeed" },
						{ "Wading", "speedFactor" },
						{ "Flare", "countFor" },
						{ "ModRules", "effects" },
						{ "GunReticle", "supports" },
					}
				do
					expect(type(rules[pair[1]][pair[2]])).toBe("function")
				end
				-- 서버 코드가 실제로 그 함수들을 부른다(상세 정보가 읽는 함수를 서버가 안 쓰면 '같은 출처'가 깨진다)
				local checks = {
					{
						"src/server/Services/VehicleWeaponService.luau",
						{
							"VehicleWeapon.projectileSpec",
							"WeaponRules.newSlot",
							"VehicleWeapon.checkOperator",
							"VehicleWeapon.weaponsOfMounted",
						},
					},
					{
						"src/server/Services/MonsterService.luau",
						{
							"MonsterStats.compute",
							"HabitatRules.environmentMultiplier",
							"FlightRules.groundWalkSpeed",
							"Wading.speedFactor",
						},
					},
					{ "src/server/Services/FlightService.luau", { "Flight.limits" } },
					{ "src/server/Services/FlareService.luau", { "Flare.newState", "Flare.supports" } },
					{ "src/server/Services/CombatService.luau", { "Ballistics.effectiveRange" } },
				}
				for _, check in checks do
					local text = t.readFile(check[1])
					for _, word in check[2] do
						if string.find(text, word, 1, true) == nil then
							error(
								check[1]
									.. " 가 "
									.. word
									.. " 를 부르지 않는다 — 상세 정보의 같은 출처 연결을 다시 확인하라",
								0
							)
						end
					end
				end
				-- 레이더 반경은 함수가 아니라 서버 식을 그대로 쓴다: 그 식이 바뀌면 상세 정보도 바꿔야 한다
				local radar = t.readFile("src/server/Services/RadarService.luau")
				expect(string.find(radar, "(cfg.Radius :: any)[kind]", 1, true) ~= nil).toBe(true)
				expect(string.find(radar, "Config.Equipment.RadarRange[info.EquipmentTier]", 1, true) ~= nil).toBe(true)
			end
		)
	end)

	t.describe("모든 화면이 같은 상세 패널을 쓴다(정적)", function()
		local views = {
			{ "Shop", "src/client/Ui/ShopView.luau" },
			{ "VehicleSummon", "src/client/Ui/VehicleSummonView.luau" },
			{ "FarmGarage", "src/client/Ui/FarmGarageView.luau" },
			{ "MonsterSelect", "src/client/Ui/MonsterSelectView.luau" },
		}
		for _, view in views do
			t.test(view[1] .. " 화면은 공용 ItemDetailView 를 만들어 쓴다", function()
				local text = t.readFile(view[2])
				expect(string.find(text, 'require(script.Parent:WaitForChild("ItemDetailView"))', 1, true) ~= nil).toBe(
					true
				)
				expect(string.find(text, "ItemDetailView.new(", 1, true) ~= nil).toBe(true)
				expect(
					string.find(text, "_detail:Show(", 1, true) ~= nil
						or string.find(text, "_modsDetail:Show(", 1, true) ~= nil
				).toBe(true)
				expect(string.find(text, "_detail:Hide()", 1, true) ~= nil).toBe(true)
			end)
		end

		t.test(
			"상세 정보를 만드는 곳은 ItemDetailSource 한 곳뿐이다(화면이 규칙 모듈을 따로 부르지 않는다)",
			function()
				for _, view in views do
					expect(string.find(t.readFile(view[2]), "Logic/ItemDetail", 1, true)).toBeNil()
					expect(string.find(t.readFile(view[2]), 'WaitForChild("ItemDetail")', 1, true)).toBeNil()
				end
				local panel = t.readFile("src/client/Ui/ItemDetailView.luau")
				expect(string.find(panel, "ItemDetailSource.build", 1, true) ~= nil).toBe(true)
			end
		)

		t.test(
			"상세 패널이 없는 화면: 스폰 위치 선택·건설 메뉴(항목이 소환·해금·구매 상품이 아니다)",
			function()
				for _, path in { "src/client/Ui/SpawnChoiceView.luau", "src/client/Ui/BuildMenuView.luau" } do
					expect(string.find(t.readFile(path), "ItemDetailView", 1, true)).toBeNil()
				end
			end
		)
	end)
end
