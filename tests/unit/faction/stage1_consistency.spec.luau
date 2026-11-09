--!nonstrict
-- 1단계 정합 스펙: 설계자가 둔 Config / Data / Names / Strings / Assets / Net 스캐폴딩이 서로, 그리고 순수 로직
-- (FactionRules, Relation)과 맞물리는지 검사한다(docs/stages/stage-1.md §3~§6, §9).
-- 진영을 하나 추가·삭제할 때 빠뜨린 곳(Names, Data, 피아 표, 문자열, 스폰 패드 …)을 여기서 잡는다.
-- Config 는 집계본(Roblox 전용)이 아니라 섹션 파일을 직접 불러서 검사한다(docs/ARCHITECTURE.md §2).
return function(t)
	local Names = t.load("shared/Names")
	local Factions = t.load("shared/Data/Factions")
	local FactionConfig = t.load("shared/Config/Faction")
	local GameConfig = t.load("shared/Config/Game")
	local RelationConfig = t.load("shared/Config/Relation")
	local SpawnConfig = t.load("shared/Config/Spawn")
	local Strings = t.load("shared/Config/Strings")
	local NetConfig = t.load("shared/Config/Net")
	local UiConfig = t.load("shared/Config/Ui")
	local PlatformConfig = t.load("shared/Config/Platform")
	local SpawnAssets = t.load("shared/Assets/Spawn")
	local FactionRules = t.load("shared/Logic/FactionRules")
	local Relation = t.load("shared/Logic/Relation")

	----------------------------------------------------------------------
	-- 도우미(실패하면 어느 항목이 문제인지 이름이 보이도록 error 로 메시지를 만든다)
	----------------------------------------------------------------------

	local function sortedCopy(list)
		local copy = table.clone(list)
		table.sort(copy)
		return copy
	end

	local function sortedKeys(tbl)
		local keys = {}
		for key in tbl do
			table.insert(keys, key)
		end
		table.sort(keys)
		return keys
	end

	local function sortedValues(tbl)
		local values = {}
		for _, value in tbl do
			table.insert(values, value)
		end
		table.sort(values)
		return values
	end

	local function listText(list)
		return "{" .. table.concat(list, ", ") .. "}"
	end

	-- tbl 의 키 집합이 expected(문자열 배열)와 정확히 같아야 한다(빠진 키도, 남는 키도 오류)
	local function expectKeys(label, tbl, expected)
		if type(tbl) ~= "table" then
			error(label .. ": 테이블이 아니다(실제: " .. tostring(tbl) .. ")", 0)
		end
		local actualKeys = sortedKeys(tbl)
		local expectedKeys = sortedCopy(expected)
		if table.concat(actualKeys, ",") ~= table.concat(expectedKeys, ",") then
			error(
				string.format(
					"%s: 키가 다르다. 기대 %s, 실제 %s",
					label,
					listText(expectedKeys),
					listText(actualKeys)
				),
				0
			)
		end
	end

	local function isFinite(value)
		return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
	end

	-- value 가 유한한 숫자여야 한다(범위 제한 없음)
	local function expectFinite(value, label)
		if not isFinite(value) then
			error(string.format("%s: 유한한 숫자여야 한다(실제: %s)", label, tostring(value)), 0)
		end
	end

	-- value 가 유한한 숫자이고 min 이상이어야 한다
	local function expectAtLeast(value, min, label)
		if not isFinite(value) then
			error(string.format("%s: 유한한 숫자여야 한다(실제: %s)", label, tostring(value)), 0)
		end
		if value < min then
			error(string.format("%s: %s 이상이어야 한다(실제: %s)", label, tostring(min), tostring(value)), 0)
		end
	end

	-- value 가 유한한 숫자이고 min 보다 커야 한다
	local function expectAbove(value, min, label)
		if not isFinite(value) then
			error(string.format("%s: 유한한 숫자여야 한다(실제: %s)", label, tostring(value)), 0)
		end
		if value <= min then
			error(string.format("%s: %s 보다 커야 한다(실제: %s)", label, tostring(min), tostring(value)), 0)
		end
	end

	local function expectInteger(value, label)
		if not isFinite(value) or math.floor(value) ~= value then
			error(string.format("%s: 정수여야 한다(실제: %s)", label, tostring(value)), 0)
		end
	end

	local function expectNonEmptyString(value, label)
		if type(value) ~= "string" or value == "" then
			error(
				string.format("%s: 비어 있지 않은 문자열이어야 한다(실제: %s)", label, tostring(value)),
				0
			)
		end
	end

	local FACTION_IDS = sortedValues(Names.Faction) -- { "Civilian", "Military", "Monster" }

	----------------------------------------------------------------------
	-- 진영 식별자(Names ↔ Data)
	----------------------------------------------------------------------

	t.describe("진영 식별자 일치", function()
		t.test("Names.Faction 은 사양의 세 진영(괴수/군대/민간인)이다", function()
			t.expect(FACTION_IDS).toEqual({ "Civilian", "Military", "Monster" })
		end)

		t.test("Data.Factions.List 가 Names.Faction 과 일치", function()
			-- 같은 개수 + 같은 집합 = 중복 없이 같은 진영
			t.expect(#Factions.List).toBe(#FACTION_IDS)
			t.expect(sortedCopy(Factions.List)).toEqual(FACTION_IDS)
		end)

		t.test("Data.Factions.Info 가 모든 진영을 덮고 Group 과 SpawnPadAssetId 가 올바르다", function()
			expectKeys("Data.Factions.Info", Factions.Info, FACTION_IDS)
			for _, faction in Factions.List do
				local info = Factions.Info[faction]
				if info.Group ~= FactionRules.Group.Monster and info.Group ~= FactionRules.Group.Human then
					error(
						string.format(
							"Data.Factions.Info.%s.Group 이 올바르지 않다: %s",
							faction,
							tostring(info.Group)
						),
						0
					)
				end
				expectNonEmptyString(info.SpawnPadAssetId, "Data.Factions.Info." .. faction .. ".SpawnPadAssetId")
			end
		end)

		t.test("사양: 괴수 진영 1개와 인간 진영 2개(군대·민간인)다", function()
			t.expect(Factions.Info[Names.Faction.Monster].Group).toBe(FactionRules.Group.Monster)
			t.expect(Factions.Info[Names.Faction.Military].Group).toBe(FactionRules.Group.Human)
			t.expect(Factions.Info[Names.Faction.Civilian].Group).toBe(FactionRules.Group.Human)
		end)
	end)

	----------------------------------------------------------------------
	-- 피아 표(Config.Relation)
	----------------------------------------------------------------------

	t.describe("피아 표 정합", function()
		t.test("Config.Relation 이 Names.Faction × Names.Faction 전부를 덮는다", function()
			expectKeys("Config.Relation.Matrix", RelationConfig.Matrix, FACTION_IDS)
			for attacker, row in RelationConfig.Matrix do
				expectKeys("Config.Relation.Matrix." .. attacker, row, FACTION_IDS)
				for victim, cell in row do
					local label = string.format("Config.Relation.Matrix.%s.%s", attacker, victim)
					expectKeys(label, cell, { "CanDamage", "ClanProtected", "IsEnemy" })
				end
			end
		end)

		t.test(
			"Config.Relation 표가 Relation.validate 를 통과한다(Data.Factions 기준: 모든 쌍·세 필드 boolean)",
			function()
				local ok, reason = Relation.validate(Factions, RelationConfig.Matrix)
				if not ok then
					error("피아 표가 올바르지 않다: " .. tostring(reason), 0)
				end
			end
		)
	end)

	----------------------------------------------------------------------
	-- Config.Faction / Config.Game 과 인원 상한
	----------------------------------------------------------------------

	t.describe("진영 설정 정합", function()
		t.test("Config.Faction 에 RespawnCooldown 과 SwitchDelay 가 별개 키, 모두 0 이상 숫자", function()
			local required = {
				"MonsterCap",
				"RespawnCooldown",
				"SwitchDelay",
				"FirstSpawnDelay",
				"SpawnRetryDelay",
				"CountsBroadcastInterval",
			}
			for _, key in required do
				expectAtLeast(FactionConfig[key], 0, "Config.Faction." .. key)
			end
			-- 계약에 없는 키가 추가돼도(필요한 단계에서 늘릴 수 있다) 값은 항상 0 이상 숫자여야 한다
			for key, value in FactionConfig do
				expectAtLeast(value, 0, "Config.Faction." .. key)
			end
			-- 부활 쿨타임(사망 후)과 전환 대기(진영 변경 후)는 서로 다른 키다
			t.expect(type(FactionConfig.RespawnCooldown)).toBe("number")
			t.expect(type(FactionConfig.SwitchDelay)).toBe("number")
		end)

		t.test(
			"사양: 괴수와 인간 모두 부활 쿨타임 15초, 기본 전환 대기도 15초(임시값)",
			function()
				-- 사양 문장("부활 쿨타임 15초", "전환 대기 시간은 Config, 임시 15초")의 기본값. 플레이 테스트로 값을 조정하면 이 기대값도 함께 바꾼다.
				-- 진영별 부활 시간은 따로 없다: 쿨타임 키는 RespawnCooldown 하나뿐이라 괴수와 인간이 같은 값을 쓴다(spawnflow.spec 가 검사).
				t.expect(FactionConfig.RespawnCooldown).toBe(15)
				t.expect(FactionConfig.SwitchDelay).toBe(15)
			end
		)

		t.test(
			"Config.Game.MaxPlayers 는 양의 정수, Config.Faction.MonsterCap 은 0 이상 정수이고 MaxPlayers 이하",
			function()
				expectAbove(GameConfig.MaxPlayers, 0, "Config.Game.MaxPlayers")
				expectInteger(GameConfig.MaxPlayers, "Config.Game.MaxPlayers")
				expectInteger(FactionConfig.MonsterCap, "Config.Faction.MonsterCap")
				expectAtLeast(FactionConfig.MonsterCap, 0, "Config.Faction.MonsterCap")
				if FactionConfig.MonsterCap > GameConfig.MaxPlayers then
					error("Config.Faction.MonsterCap 이 Config.Game.MaxPlayers 보다 크다", 0)
				end
			end
		)

		t.test("기본 Config 로 상한이 10/45/45", function()
			-- 기본값(D-010): 서버 최대 100명, 괴수 상한 10 → 군대·민간인 각 (100 - 10) / 2 = 45.
			-- 임시값을 조정하면 이 기대값도 함께 바꾼다.
			local caps = FactionRules.caps({
				Registry = Factions,
				Config = FactionConfig,
				MaxPlayers = GameConfig.MaxPlayers,
			})
			t.expect(caps).toEqual({
				[Names.Faction.Monster] = 10,
				[Names.Faction.Military] = 45,
				[Names.Faction.Civilian] = 45,
			})
			t.expect(caps.Monster + caps.Military + caps.Civilian).toBe(GameConfig.MaxPlayers)
		end)
	end)

	----------------------------------------------------------------------
	-- Strings
	----------------------------------------------------------------------

	t.describe("문자열 정합", function()
		t.test("Strings.Faction/FactionDesc 가 모든 진영을 덮는다", function()
			expectKeys("Config.Strings.Faction", Strings.Faction, FACTION_IDS)
			expectKeys("Config.Strings.FactionDesc", Strings.FactionDesc, FACTION_IDS)
			local seenLabels = {}
			for _, faction in FACTION_IDS do
				expectNonEmptyString(Strings.Faction[faction], "Config.Strings.Faction." .. faction)
				expectNonEmptyString(Strings.FactionDesc[faction], "Config.Strings.FactionDesc." .. faction)
				-- 진영 버튼 이름이 겹치면 UI 에서 구분할 수 없다
				local label = Strings.Faction[faction]
				if seenLabels[label] then
					error(
						string.format(
							"진영 표시 이름 '%s' 가 %s 와 %s 에서 중복",
							label,
							seenLabels[label],
							faction
						),
						0
					)
				end
				seenLabels[label] = faction
			end
		end)

		t.test("Strings.SelectResult 가 FactionRules.Code 전부 + Throttled 를 덮는다", function()
			local expectedKeys = { "Throttled" }
			for _, code in FactionRules.Code do
				table.insert(expectedKeys, code)
			end
			expectKeys("Config.Strings.SelectResult", Strings.SelectResult, expectedKeys)
			-- 성공(Ok)만 빈 문자열이 허용된다. 나머지는 사용자에게 보여 줄 문장이어야 한다.
			t.expect(type(Strings.SelectResult[FactionRules.Code.Ok])).toBe("string")
			for code, text in Strings.SelectResult do
				if code ~= FactionRules.Code.Ok then
					expectNonEmptyString(text, "Config.Strings.SelectResult." .. code)
				end
			end
		end)

		t.test("Strings.FactionSelect / Countdown 에 진영 선택 UI 계약(§3.6)의 키가 있다", function()
			local selectKeys =
				{ "Title", "ChangeButton", "Close", "Loading", "CurrentMarker", "FullMarker", "SwitchWarning" }
			for _, key in selectKeys do
				expectNonEmptyString(Strings.FactionSelect[key], "Config.Strings.FactionSelect." .. key)
			end
			-- 카운트다운 문구는 string.format(문구, 남은 초) 로 쓰이므로 %d 가 정확히 하나여야 한다
			for _, key in { "Respawn", "Switching", "Joining" } do
				local label = "Config.Strings.Countdown." .. key
				local text = Strings.Countdown[key]
				expectNonEmptyString(text, label)
				local ok, formatted = pcall(string.format, text, 7777)
				if not ok or string.find(formatted, "7777", 1, true) == nil then
					error(
						label .. ": string.format(문구, 초) 로 남은 초를 넣을 수 있어야 한다: " .. text,
						0
					)
				end
			end
		end)
	end)

	----------------------------------------------------------------------
	-- Spawn / Assets
	----------------------------------------------------------------------

	-- 진영별 패드 에셋 크기 { x, y, z }
	local function padSize(faction)
		return SpawnAssets[Factions.Info[faction].SpawnPadAssetId].Size
	end

	t.describe("스폰 정합", function()
		t.test("Config.Spawn.Pads 가 모든 진영을 덮고 {x,y,z}", function()
			expectKeys("Config.Spawn.Pads", SpawnConfig.Pads, FACTION_IDS)
			for faction, pad in SpawnConfig.Pads do
				local label = "Config.Spawn.Pads." .. faction
				if type(pad) ~= "table" or #pad ~= 3 then
					error(label .. ": {x, y, z} 숫자 3개여야 한다", 0)
				end
				for index = 1, 3 do
					expectFinite(pad[index], string.format("%s[%d]", label, index))
				end
			end
		end)

		t.test("Data.Factions 의 SpawnPadAssetId 가 Assets/Spawn 에 있다", function()
			local used = {}
			for _, faction in Factions.List do
				local assetId = Factions.Info[faction].SpawnPadAssetId
				if SpawnAssets[assetId] == nil then
					error(string.format("%s 의 SpawnPadAssetId '%s' 가 Assets/Spawn 에 없다", faction, assetId), 0)
				end
				-- 진영마다 패드 에셋이 따로 있어야 한다(같은 에셋이면 Workspace/SpawnPads 안에서 이름이 겹친다)
				if used[assetId] then
					error(
						string.format(
							"SpawnPadAssetId '%s' 를 %s 와 %s 가 함께 쓴다",
							assetId,
							used[assetId],
							faction
						),
						0
					)
				end
				used[assetId] = faction
			end
		end)

		t.test("Config.Spawn 의 수치 범위", function()
			expectAbove(SpawnConfig.PollInterval, 0, "Config.Spawn.PollInterval")
			expectAtLeast(SpawnConfig.SpawnHeightOffset, 0, "Config.Spawn.SpawnHeightOffset")
			expectAtLeast(SpawnConfig.ScatterRadius, 0, "Config.Spawn.ScatterRadius")
			expectAtLeast(SpawnConfig.StreamTimeout, 0, "Config.Spawn.StreamTimeout")
		end)

		t.test(
			"임시 스폰 패드 윗면이 지면 윗면(Config.Map.GroundY) 이상이다(3b: 지형 뒤 실패 시 지형 속에 묻히지 않게)",
			function()
				local MapConfig = t.load("shared/Config/Map")
				for _, faction in FACTION_IDS do
					local top = SpawnConfig.Pads[faction][2] + padSize(faction)[2] / 2
					if top < MapConfig.GroundY then
						error(
							string.format(
								"%s 임시 패드 윗면 y=%s 가 GroundY(%s) 보다 낮다: 맵 생성이 Terrain 뒤에 실패하면 패드와 스폰 캐릭터가 지형에 묻힌다",
								faction,
								tostring(top),
								tostring(MapConfig.GroundY)
							),
							0
						)
					end
				end
			end
		)

		t.test("임시 스폰 패드끼리 겹치지 않는다", function()
			for first = 1, #FACTION_IDS do
				for second = first + 1, #FACTION_IDS do
					local a, b = FACTION_IDS[first], FACTION_IDS[second]
					local centerA, centerB = SpawnConfig.Pads[a], SpawnConfig.Pads[b]
					local sizeA, sizeB = padSize(a), padSize(b)
					-- 직육면체 두 개가 겹치려면 세 축 모두에서 겹쳐야 한다. 한 축이라도 떨어져 있으면 안 겹친다.
					local apart = false
					for axis = 1, 3 do
						if math.abs(centerA[axis] - centerB[axis]) >= (sizeA[axis] + sizeB[axis]) / 2 then
							apart = true
						end
					end
					if not apart then
						error(string.format("임시 스폰 패드 %s 와 %s 가 겹친다", a, b), 0)
					end
				end
			end
		end)

		t.test(
			"패드 위 흩어짐 반경(ScatterRadius)이 패드 크기 안에 들어온다(패드 밖으로 떨어지지 않는다)",
			function()
				for _, faction in FACTION_IDS do
					local size = padSize(faction)
					local halfWidth = math.min(size[1], size[3]) / 2
					if SpawnConfig.ScatterRadius > halfWidth then
						error(
							string.format(
								"%s 패드: ScatterRadius %s 가 패드 반폭 %s 보다 크다",
								faction,
								tostring(SpawnConfig.ScatterRadius),
								tostring(halfWidth)
							),
							0
						)
					end
				end
			end
		)
	end)

	----------------------------------------------------------------------
	-- Net / Names
	----------------------------------------------------------------------

	t.describe("리모트·이름 정합", function()
		t.test("Net.RateLimitOverrides 키가 모두 Names.Remote 값", function()
			local remoteNames = {}
			for _, name in Names.Remote do
				remoteNames[name] = true
			end
			for key, override in NetConfig.RateLimitOverrides do
				if not remoteNames[key] then
					error(
						string.format(
							"Config.Net.RateLimitOverrides['%s'] 는 Names.Remote 에 없는 이름이다",
							key
						),
						0
					)
				end
				local label = string.format("Config.Net.RateLimitOverrides['%s']", key)
				if override.PerSecond ~= nil then
					expectAbove(override.PerSecond, 0, label .. ".PerSecond")
				end
				if override.Burst ~= nil then
					expectAtLeast(override.Burst, 1, label .. ".Burst")
				end
			end
		end)

		t.test("진영 선택·상태 조회 리모트에는 호출 제한(PerSecond, Burst)이 있다(§4)", function()
			for _, remote in { Names.Remote.FactionSelect, Names.Remote.FactionGetState } do
				local override = NetConfig.RateLimitOverrides[remote]
				if override == nil then
					error(string.format("Config.Net.RateLimitOverrides['%s'] 가 없다", remote), 0)
				end
				expectAbove(override.PerSecond, 0, remote .. " PerSecond")
				expectAtLeast(override.Burst, 1, remote .. " Burst")
			end
		end)

		t.test("Names.Remote 의 Faction 리모트 이름 형식", function()
			-- 모든 리모트 이름은 "영역.동작" 형식이다(docs/ARCHITECTURE.md §5)
			for key, name in Names.Remote do
				if type(name) ~= "string" or string.match(name, "^%a%w*%.%a%w*$") == nil then
					error(
						string.format(
							"Names.Remote.%s = '%s' 는 '영역.동작' 형식이 아니다",
							key,
							tostring(name)
						),
						0
					)
				end
			end
			t.expect(Names.Remote.FactionSelect).toBe("Faction.Select")
			t.expect(Names.Remote.FactionGetState).toBe("Faction.GetState")
			t.expect(Names.Remote.FactionCountsChanged).toBe("Faction.CountsChanged")
		end)

		t.test("Names 의 1단계 항목(Attribute·태그·폴더)이 계약(§5)과 같다", function()
			t.expect(Names.Attr.Faction).toBe("Faction")
			t.expect(Names.Attr.SpawnPhase).toBe("SpawnPhase")
			t.expect(Names.Attr.SpawnAt).toBe("SpawnAt")
			t.expect(Names.Attr.OwnerUserId).toBe("OwnerUserId")
			t.expect(Names.Tag.Farmed).toBe("Farmed")
			t.expect(Names.Folder.SpawnPads).toBe("SpawnPads")
		end)
	end)

	----------------------------------------------------------------------
	-- UI 설정(진영 선택 UI 가 읽는 값)
	----------------------------------------------------------------------

	t.describe("UI 설정 정합", function()
		t.test(
			"Config.Ui.FactionSelect 에 UI 계약(§3.10)의 수치가 있고, 색은 {r,g,b} 0~255 정수",
			function()
				local ui = UiConfig.FactionSelect
				expectFinite(ui.DisplayOrder, "Config.Ui.FactionSelect.DisplayOrder")
				for _, key in { "PanelWidth", "ButtonHeight", "CountdownTextSize", "MessageClearSeconds" } do
					expectAbove(ui[key], 0, "Config.Ui.FactionSelect." .. key)
				end
				local colorCount = 0
				for key, value in ui do
					if string.sub(key, -5) == "Color" then
						colorCount += 1
						if type(value) ~= "table" or #value ~= 3 then
							error("Config.Ui.FactionSelect." .. key .. ": {r, g, b} 숫자 3개여야 한다", 0)
						end
						for index = 1, 3 do
							expectInteger(value[index], string.format("Config.Ui.FactionSelect.%s[%d]", key, index))
							expectAtLeast(value[index], 0, string.format("Config.Ui.FactionSelect.%s[%d]", key, index))
							if value[index] > 255 then
								error(
									string.format("Config.Ui.FactionSelect.%s[%d]: 255 이하여야 한다", key, index),
									0
								)
							end
						end
					end
				end
				t.expect(colorCount).toBeGreaterThan(0)
			end
		)

		t.test(
			"Config.Platform 의 UiScale 이 PC·모바일 모두 양수다(진영 선택 UI 의 UIScale 배율)",
			function()
				expectAbove(PlatformConfig.Pc.UiScale, 0, "Config.Platform.Pc.UiScale")
				expectAbove(PlatformConfig.Mobile.UiScale, 0, "Config.Platform.Mobile.UiScale")
			end
		)

		-- View/Controller 는 아래 키를 Config 에서만 읽는다(코드에 수치 기본값이 없다). 하나라도 빠지면 Init 이 assert 로 멈춘다.
		t.test(
			"View/Controller 가 읽는 모든 Config.Ui.FactionSelect 수치가 있고 범위가 올바르다",
			function()
				local ui = UiConfig.FactionSelect
				for _, key in
					{
						"PanelWidth",
						"ButtonHeight",
						"ButtonSpacing",
						"TitleHeight",
						"MessageHeight",
						"ChangeButtonMargin",
						"CountdownTextSize",
						"MessageClearSeconds",
						"CornerRadius",
						"TitleTextSize",
						"LabelTextSize",
						"DescTextSize",
						"ButtonTextSize",
						"ScrollBarThickness",
						"RowExtra",
						"WaitForChildTimeout",
						"StateRetrySeconds",
					}
				do
					expectAbove(ui[key], 0, "Config.Ui.FactionSelect." .. key)
				end
				local size = ui.ChangeButtonSize
				if type(size) ~= "table" or #size ~= 2 then
					error("Config.Ui.FactionSelect.ChangeButtonSize: { 너비, 높이 } 숫자 2개여야 한다", 0)
				end
				expectAbove(size[1], 0, "Config.Ui.FactionSelect.ChangeButtonSize[1]")
				expectAbove(size[2], 0, "Config.Ui.FactionSelect.ChangeButtonSize[2]")
				expectAtLeast(ui.BackdropTransparency, 0, "Config.Ui.FactionSelect.BackdropTransparency")
				if ui.BackdropTransparency > 1 then
					error("Config.Ui.FactionSelect.BackdropTransparency: 1 이하여야 한다(투명도)", 0)
				end
			end
		)

		t.test(
			"진영 버튼 안의 가로 배분: 이름 + 인원 = 1, 설명 + 힌트 < 1 이라서 칸이 겹치지 않는다",
			function()
				local ui = UiConfig.FactionSelect
				for _, key in { "ColumnNameWidth", "ColumnCountWidth", "ColumnDescWidth", "ColumnHintWidth" } do
					expectAbove(ui[key], 0, "Config.Ui.FactionSelect." .. key)
					if ui[key] >= 1 then
						error(
							"Config.Ui.FactionSelect."
								.. key
								.. ": 1 보다 작아야 한다(버튼 너비에 대한 비율)",
							0
						)
					end
				end
				t.expect(ui.ColumnNameWidth + ui.ColumnCountWidth).toBeNear(1, 1e-9)
				t.expect(ui.ColumnDescWidth + ui.ColumnHintWidth).toBeLessThan(1)
			end
		)

		t.test(
			"진영 집계 조회(Faction.GetState)의 재시도 간격은 서버 호출 제한 간격보다 길다",
			function()
				local limit = NetConfig.RateLimitOverrides[Names.Remote.FactionGetState]
				t.expect(limit).never.toBeNil()
				expectAbove(limit.PerSecond, 0, "Config.Net.RateLimitOverrides[Faction.GetState].PerSecond")
				-- 호출 제한(초당 PerSecond)에 걸려 응답이 없을 때 같은 속도로 다시 부르면 또 걸린다
				t.expect(UiConfig.FactionSelect.StateRetrySeconds).toBeGreaterThan(1 / limit.PerSecond)
			end
		)
	end)

	----------------------------------------------------------------------
	-- 순수 모듈 간 정합: 서로 require 할 수 없는 모듈이 같은 Config·같은 규칙을 따르는지 확인한다.
	-- (순수 모듈은 서로 불러올 수 없어서 같은 식을 각자 갖고 있거나, 같은 Config 키 이름을 약속으로만 공유한다.
	--  어긋나면 Studio 에서 실행해 보기 전까지 모르므로 여기서 미리 잡는다.)
	-- 다른 패키지의 모듈은 각 테스트 안에서 불러온다(그 모듈이 망가져도 이 스펙의 다른 테스트는 계속 돈다).
	----------------------------------------------------------------------

	t.describe("순수 모듈 간 정합", function()
		t.test(
			"SpawnFlow 가 실제 Config.Faction 의 키(RespawnCooldown·SwitchDelay·FirstSpawnDelay·SpawnRetryDelay)로 동작한다",
			function()
				local SpawnFlow = t.load("shared/Logic/SpawnFlow")
				local RespawnTimer = t.load("shared/Logic/RespawnTimer")
				local now = 1000
				local joining = SpawnFlow.onFactionChanged(FactionConfig, SpawnFlow.new(), Names.Faction.Military, now)
				t.expect(joining.Phase).toBe(SpawnFlow.Phase.Joining)
				t.expect(joining.SpawnAt).toBe(RespawnTimer.deadline(now, FactionConfig.FirstSpawnDelay))

				local spawnTime = joining.SpawnAt
				local spawning = SpawnFlow.beginSpawn(joining, spawnTime)
				t.expect(spawning).never.toBeNil()
				local alive = SpawnFlow.completeSpawn(spawning, spawning.Gen)
				t.expect(alive).never.toBeNil()
				t.expect(alive.Phase).toBe(SpawnFlow.Phase.Alive)

				-- 사망: 부활 쿨타임만큼 대기하고, 사망 페널티는 없다(진영 유지)
				local diedAt = spawnTime + 50
				local dead = SpawnFlow.onDeath(FactionConfig, alive, alive.Gen, diedAt)
				t.expect(dead).never.toBeNil()
				t.expect(dead.Phase).toBe(SpawnFlow.Phase.Dead)
				t.expect(dead.SpawnAt).toBe(RespawnTimer.deadline(diedAt, FactionConfig.RespawnCooldown))
				t.expect(dead.Faction).toBe(Names.Faction.Military)

				-- 전환: 전환 대기만큼 대기한다(부활 쿨타임과 별개 키)
				local switchedAt = spawnTime + 60
				local switching = SpawnFlow.onFactionChanged(FactionConfig, alive, Names.Faction.Civilian, switchedAt)
				t.expect(switching.Phase).toBe(SpawnFlow.Phase.Switching)
				t.expect(switching.SpawnAt).toBe(RespawnTimer.deadline(switchedAt, FactionConfig.SwitchDelay))

				-- 캐릭터 생성 실패: 재시도 간격만큼 대기한다
				local retrySpawning = SpawnFlow.beginSpawn(switching, switching.SpawnAt)
				t.expect(retrySpawning).never.toBeNil()
				local retrying = SpawnFlow.failSpawn(FactionConfig, retrySpawning, retrySpawning.Gen, switching.SpawnAt)
				t.expect(retrying).never.toBeNil()
				t.expect(retrying.SpawnAt).toBe(RespawnTimer.deadline(switching.SpawnAt, FactionConfig.SpawnRetryDelay))
			end
		)

		t.test(
			"진영 선택 UI 의 카운트다운 초는 RespawnTimer.secondsLeft 와 같다(같은 식을 따로 계산하므로 어긋남을 막는다)",
			function()
				local SpawnFlow = t.load("shared/Logic/SpawnFlow")
				local FactionUiState = t.load("shared/Logic/FactionUiState")
				local RespawnTimer = t.load("shared/Logic/RespawnTimer")
				local spawnAt = 1700000015.25
				-- spawnAt - now 가 되는 값들: 허용오차 근처, 소수, 정수 경계, 이미 지난 시각
				local remainings =
					{ 15, 14.9, 14.0000001, 14, 7, 1.5, 1, 0.999, 0.5, 0.2, 0.00001, 0.0000005, 0.0000001, 0, -1, -100 }
				local phases = {
					{ phase = SpawnFlow.Phase.Dead, text = Strings.Countdown.Respawn },
					{ phase = SpawnFlow.Phase.Switching, text = Strings.Countdown.Switching },
					{ phase = SpawnFlow.Phase.Joining, text = Strings.Countdown.Joining },
				}
				for _, entry in phases do
					for _, remaining in remainings do
						local now = spawnAt - remaining
						local seconds = RespawnTimer.secondsLeft(spawnAt, now)
						local viewModel = FactionUiState.compute({
							Registry = Factions,
							Strings = Strings,
							Snapshot = nil,
							MyFaction = Names.Faction.Military,
							Phase = entry.phase,
							SpawnAt = spawnAt,
							Now = now,
							MenuOpen = false,
						})
						local expectedText = if seconds > 0 then string.format(entry.text, seconds) else ""
						if viewModel.CountdownText ~= expectedText then
							error(
								string.format(
									"%s, 남은 %s초: 화면 '%s' ≠ RespawnTimer 기준 '%s'",
									entry.phase,
									tostring(remaining),
									viewModel.CountdownText,
									expectedText
								),
								0
							)
						end
						if viewModel.CountdownVisible ~= (seconds > 0) then
							error(
								string.format(
									"%s, 남은 %s초: CountdownVisible 이 틀렸다",
									entry.phase,
									tostring(remaining)
								),
								0
							)
						end
					end
				end
			end
		)

		t.test(
			"서버가 방송하는 집계(FactionRules 결과)를 진영 선택 UI 가 'n/상한' 과 활성 상태로 그대로 보여 준다(꽉 찬 진영은 비활성)",
			function()
				local SpawnFlow = t.load("shared/Logic/SpawnFlow")
				local FactionUiState = t.load("shared/Logic/FactionUiState")
				local caps = FactionRules.caps({
					Registry = Factions,
					Config = FactionConfig,
					MaxPlayers = GameConfig.MaxPlayers,
				})
				-- 괴수 3명, 군대는 가득, 민간인 0명
				local assignments = {}
				for _ = 1, 3 do
					table.insert(assignments, Names.Faction.Monster)
				end
				for _ = 1, caps[Names.Faction.Military] do
					table.insert(assignments, Names.Faction.Military)
				end
				local counts = FactionRules.tally(Factions, assignments)
				local snapshot = { Seq = 7, Counts = counts, Caps = caps }

				local viewModel = FactionUiState.compute({
					Registry = Factions,
					Strings = Strings,
					Snapshot = snapshot,
					MyFaction = nil,
					Phase = SpawnFlow.Phase.Unselected,
					SpawnAt = 0,
					Now = 100,
					MenuOpen = false,
				})

				t.expect(#viewModel.Buttons).toBe(#Factions.List)
				for index, faction in Factions.List do
					local button = viewModel.Buttons[index]
					local summary = FactionRules.summarize(Factions, caps, counts)[faction]
					t.expect(button.Faction).toBe(faction)
					t.expect(button.CountText).toBe(string.format("%d/%d", summary.Count, summary.Cap))
					t.expect(button.IsFull).toBe(summary.Full)
					t.expect(button.Enabled).toBe(not summary.Full)
				end
				-- 사양: "꽉 찬 진영은 비활성화한다" — 군대만 가득 찼다
				local byFaction = {}
				for _, button in viewModel.Buttons do
					byFaction[button.Faction] = button
				end
				t.expect(byFaction[Names.Faction.Military].Enabled).toBe(false)
				t.expect(byFaction[Names.Faction.Monster].Enabled).toBe(true)
				t.expect(byFaction[Names.Faction.Civilian].Enabled).toBe(true)
			end
		)

		t.test(
			"기본 스폰 위치는 항상 해당 진영의 임시 패드 위(수평으로 패드 안, 윗면 위)다",
			function()
				local SpawnPlacement = t.load("shared/Logic/SpawnPlacement")
				for _, faction in FACTION_IDS do
					local pad = SpawnConfig.Pads[faction]
					local size = padSize(faction)
					local center = { x = pad[1], y = pad[2], z = pad[3] }
					local top = center.y + size[2] / 2
					for _, u in { 0, 0.25, 0.5, 0.75, 0.999999 } do
						for _, v in { 0, 0.125, 0.25, 0.5, 0.75, 0.999999 } do
							local position = SpawnPlacement.padSpawnPosition(
								center,
								size[2],
								SpawnConfig.SpawnHeightOffset,
								SpawnConfig.ScatterRadius,
								u,
								v
							)
							local label = string.format("%s 패드, u=%s v=%s", faction, tostring(u), tostring(v))
							if
								math.abs(position.x - center.x) > size[1] / 2
								or math.abs(position.z - center.z) > size[3] / 2
							then
								error(label .. ": 스폰 위치가 패드 밖이다", 0)
							end
							if math.abs(position.y - (top + SpawnConfig.SpawnHeightOffset)) > 1e-9 then
								error(label .. ": 스폰 높이가 패드 윗면 + SpawnHeightOffset 이 아니다", 0)
							end
						end
					end
				end
			end
		)
	end)
end
