--!nonstrict
-- 2b단계 정합 스펙: 설계자가 둔 Config(Clan·Ui.Clan·Net) / Names / Strings.Clan 스캐폴딩이 서로, 그리고 순수 로직(ClanName·ClanRules)과 맞물리는지 검사한다.
-- 계약: docs/stages/stage-2b.md §4(관계), §5(Names), §9.2(정합). 진영·코드·리모트를 하나 추가할 때 빠뜨린 곳을 여기서 잡는다.
-- Config 는 집계본(Roblox 전용)이 아니라 섹션 파일을 직접 불러서 검사한다(docs/ARCHITECTURE.md §2).
return function(t)
	local expect = t.expect
	local Names = t.load("shared/Names")
	local ClanConfig = t.load("shared/Config/Clan")
	local NetConfig = t.load("shared/Config/Net")
	local RelationConfig = t.load("shared/Config/Relation")
	local StringsConfig = t.load("shared/Config/Strings")
	local UiConfig = t.load("shared/Config/Ui")
	local HudConfig = t.load("shared/Config/Hud")
	local MapLoadingState = t.load("shared/Logic/MapLoadingState")
	local ClanName = t.load("shared/Logic/ClanName")
	local ClanRules = t.load("shared/Logic/ClanRules")

	local Clan = ClanConfig
	local Strings = StringsConfig.Clan
	local UiClan = UiConfig.Clan
	local REFERENCE_SCREEN_HEIGHT = 360 -- 열기 버튼이 화면 안에 들어가야 하는 참고 최소 높이(px, 모바일 가로 화면)

	----------------------------------------------------------------------
	-- 도우미(실패하면 어느 항목이 문제인지 이름이 보이도록 error 로 메시지를 만든다)
	----------------------------------------------------------------------

	local function sortedKeys(tbl)
		local keys = {}
		for key in tbl do
			table.insert(keys, key)
		end
		table.sort(keys)
		return keys
	end

	local function expectSameKeys(label, tbl, expectedKeys)
		local expectedSorted = table.clone(expectedKeys)
		table.sort(expectedSorted)
		expect({ label, table.concat(sortedKeys(tbl), ",") }).toEqual({ label, table.concat(expectedSorted, ",") })
	end

	local function isPositiveNumber(value)
		return type(value) == "number" and value == value and value > 0 and value < math.huge
	end

	local function isNonEmptyString(value)
		return type(value) == "string" and value ~= ""
	end

	local function expectAtLeast(value, floor, label)
		if type(value) ~= "number" or value < floor then
			error(string.format("%s = %s 는 %s 이상이어야 한다", label, tostring(value), tostring(floor)), 0)
		end
	end

	local function expectColor(value, label)
		if type(value) ~= "table" or #value ~= 3 then
			error(label .. " 는 { r, g, b } 여야 한다", 0)
		end
		for i = 1, 3 do
			if type(value[i]) ~= "number" or value[i] < 0 or value[i] > 255 or value[i] ~= math.floor(value[i]) then
				error(string.format("%s[%d] = %s 는 0~255 정수여야 한다", label, i, tostring(value[i])), 0)
			end
		end
	end

	local function factionValues()
		local values = {}
		for _, faction in Names.Faction do
			values[faction] = true
		end
		return values
	end

	----------------------------------------------------------------------
	-- Config.Clan 관계(§4)
	----------------------------------------------------------------------

	t.describe("Config.Clan: 진영 · 무전 채널(사양)", function()
		t.test("RadioFactions 의 키는 모두 Names.Faction 이고 값은 true, Monster 는 없다", function()
			local known = factionValues()
			for faction, allowed in Clan.RadioFactions do
				expect({ faction, known[faction] }).toEqual({ faction, true })
				expect({ faction, allowed }).toEqual({ faction, true })
			end
			expect(Clan.RadioFactions[Names.Faction.Monster]).toBeNil()
		end)

		t.test(
			"사양: 민간인·군대 클랜은 무전 하위 채널을 만들 수 있다(두 진영 모두 있음)",
			function()
				expect(Clan.RadioFactions[Names.Faction.Civilian]).toBe(true)
				expect(Clan.RadioFactions[Names.Faction.Military]).toBe(true)
			end
		)

		t.test("ChannelManageOwnerOnly 는 불리언(D-009: 기본 클랜장만)", function()
			expect(type(Clan.ChannelManageOwnerOnly)).toBe("boolean")
			expect(Clan.ChannelManageOwnerOnly).toBe(true)
		end)

		t.test(
			"피아 표: 괴수↔인간 칸은 ClanProtected = false(클랜과 무관하게 데미지), 인간끼리 칸은 true",
			function()
				local matrix = RelationConfig.Matrix
				local M, Mi, C = Names.Faction.Monster, Names.Faction.Military, Names.Faction.Civilian
				for _, human in { Mi, C } do
					expect(matrix[M][human].ClanProtected).toBe(false)
					expect(matrix[human][M].ClanProtected).toBe(false)
					for _, other in { Mi, C } do
						expect({ human, other, matrix[human][other].ClanProtected }).toEqual({ human, other, true })
					end
				end
			end
		)
	end)

	----------------------------------------------------------------------
	-- 코드 표 ↔ Strings ↔ Names ↔ Net
	----------------------------------------------------------------------

	t.describe("코드 표 ↔ 문구", function()
		t.test("ClanRules.Code 는 키 = 값이고 서로 다른 문자열", function()
			local seen = {}
			for key, value in ClanRules.Code do
				expect({ key, value }).toEqual({ key, key })
				expect(seen[value]).toBeNil()
				seen[value] = true
			end
		end)

		t.test("ClanName.Code 는 ClanRules.Code 의 부분집합(같은 키·값)", function()
			for key, value in ClanName.Code do
				expect({ key, ClanRules.Code[key] }).toEqual({ key, value })
			end
		end)

		t.test("ClanRules.Outcome 은 키 = 값", function()
			for key, value in ClanRules.Outcome do
				expect({ key, value }).toEqual({ key, key })
			end
		end)

		t.test(
			"Strings.Clan.Result 의 키 = ClanRules.Code 전부 + Throttled, 값은 모두 비어 있지 않은 문구",
			function()
				local expected = { "Throttled" }
				for key in ClanRules.Code do
					table.insert(expected, key)
				end
				expectSameKeys("Strings.Clan.Result", Strings.Result, expected)
				for key, text in Strings.Result do
					expect({ key, isNonEmptyString(text) }).toEqual({ key, true })
				end
			end
		)

		t.test(
			"ClanRules 가 돌려주는 코드는 모두 Code 표에 있다(규칙을 실제로 돌려 확인)",
			function()
				local known = {}
				for _, code in ClanRules.Code do
					known[code] = true
				end
				local record = ClanRules.create(Clan, nil, {
					ClanId = "Clan_x",
					Faction = "Civilian",
					Name = "ab",
					NameKey = "ab",
					OwnerUserId = 1,
					Now = 1,
				})
				local decisions = {
					select(2, ClanRules.join(Clan, nil, { UserId = 2, Faction = "Civilian", Now = 1 })),
					select(2, ClanRules.join(Clan, record, { UserId = 2, Faction = "Military", Now = 1 })),
					select(2, ClanRules.delete(Clan, record, { UserId = 2, Now = 1 })),
					select(2, ClanRules.addChannel(Clan, record, { UserId = 2, Name = "a", NameKey = "a", Now = 1 })),
					select(2, ClanRules.leave(Clan, record, { UserId = 1, Now = 1 })),
				}
				for _, decision in decisions do
					expect({ decision.Code, known[decision.Code] }).toEqual({ decision.Code, true })
					if decision.Outcome ~= nil then
						expect({ decision.Outcome, ClanRules.Outcome[decision.Outcome] ~= nil }).toEqual({
							decision.Outcome,
							true,
						})
					end
				end
			end
		)
	end)

	t.describe("Strings.Clan: 화면 문구", function()
		t.test(
			"클랜 화면(ClanView·ClanUiState)이 읽는 문구 키가 전부 있다(없으면 화면 생성 때 assert 로 터진다)",
			function()
				-- ClanView 가 stringOf 로 꺼내는 키 + ClanUiState 가 textAt 으로 꺼내는 키
				local readByClient = {
					"OpenButton",
					"Title",
					"Close",
					"Loading",
					"Verifying",
					"CurrentMarker",
					"NoClan",
					"MemberCount",
					"OwnerBadge",
					"MemberBadge",
					"Leave",
					"Delete",
					"DeleteConfirm",
					"CreateHeader",
					"CreateButton",
					"JoinHeader",
					"JoinButton",
					"NamePlaceholder",
					"NameHint",
					"ListHeader",
					"ListEmpty",
					"ListMembers",
					"ListFull",
					"ChannelsHeader",
					"ChannelsEmpty",
					"ChannelsCount",
					"ChannelAddPlaceholder",
					"ChannelAddButton",
					"ChannelDeleteButton",
					"ChannelNotSupported",
				}
				for _, key in readByClient do
					expect({ key, isNonEmptyString(Strings[key]) }).toEqual({ key, true })
				end
			end
		)

		t.test("모든 문구는 비어 있지 않은 문자열(Result 는 별도 표)", function()
			for key, text in Strings do
				if key ~= "Result" then
					expect({ key, isNonEmptyString(text) }).toEqual({ key, true })
				end
			end
		end)

		t.test(
			"형식 문자열은 자리 수에 맞는 인자로 만들어진다(MemberCount 2 · NameHint 2 · ListMembers 3 · ChannelsCount 2)",
			function()
				expect(function()
					return string.format(Strings.MemberCount, Clan.MaxMembers, Clan.MaxMembers)
				end).never.toThrow()
				expect(function()
					return string.format(Strings.NameHint, Clan.Name.MinLength, Clan.Name.MaxLength)
				end).never.toThrow()
				expect(function()
					return string.format(Strings.ListMembers, 1, Clan.MaxMembers, 1)
				end).never.toThrow()
				expect(function()
					return string.format(Strings.ChannelsCount, 1, Clan.MaxChannels)
				end).never.toThrow()
				-- 자리 수가 모자라면 오류가 나야 한다(문구에 %d 가 정말 들어 있다는 확인)
				expect(function()
					return string.format(Strings.ListMembers, 1, 2)
				end).toThrow()
			end
		)

		t.test("진영 탭 이름(Strings.Faction)이 Names.Faction 전부를 덮는다", function()
			expectSameKeys("Strings.Faction", StringsConfig.Faction, sortedKeys(Names.Faction))
			for faction, text in StringsConfig.Faction do
				expect({ faction, isNonEmptyString(text) }).toEqual({ faction, true })
			end
		end)
	end)

	t.describe("Names · Net: 클랜 리모트와 Attribute", function()
		local requests = {
			"ClanGetState",
			"ClanCreate",
			"ClanJoin",
			"ClanJoinByName",
			"ClanLeave",
			"ClanDelete",
			"ClanAddChannel",
			"ClanRemoveChannel",
			"ClanPing",
		}

		t.test("Names.Remote 의 Clan 리모트는 계약의 10개이고 이름은 'Clan.동작' 형식", function()
			local found = {}
			for key, name in Names.Remote do
				if string.sub(key, 1, 4) == "Clan" then
					table.insert(found, key)
					expect({ key, name }).toEqual({ key, "Clan." .. string.sub(key, 5) })
				end
			end
			local expected = { "ClanStateChanged", "ClanPosition" }
			for _, key in requests do
				table.insert(expected, key)
			end
			table.sort(found)
			table.sort(expected)
			expect(found).toEqual(expected)
		end)

		t.test(
			"요청 리모트 8개 모두 호출 제한(Net.RateLimitOverrides)이 있고, 서버→클라이언트 이벤트에는 없다",
			function()
				for _, key in requests do
					local name = Names.Remote[key]
					local override = NetConfig.RateLimitOverrides[name]
					if override == nil then
						error(string.format("Config.Net.RateLimitOverrides['%s'] 가 없다", name), 0)
					end
					expect({ name, isPositiveNumber(override.PerSecond) }).toEqual({ name, true })
					expectAtLeast(override.Burst, 1, name .. " Burst")
				end
				expect(NetConfig.RateLimitOverrides[Names.Remote.ClanStateChanged]).toBeNil()
			end
		)

		t.test("Net 호출 제한 키는 모두 Names.Remote 에 있는 이름이다", function()
			local remoteNames = {}
			for _, name in Names.Remote do
				remoteNames[name] = true
			end
			for key in NetConfig.RateLimitOverrides do
				expect({ key, remoteNames[key] }).toEqual({ key, true })
			end
		end)

		t.test(
			"Names.Attr.ClanId · ClanName 은 'ClanId' · 'ClanName' 이고 다른 Attribute 와 겹치지 않는다",
			function()
				expect(Names.Attr.ClanId).toBe("ClanId")
				expect(Names.Attr.ClanName).toBe("ClanName")
				local seen = {}
				for key, value in Names.Attr do
					expect({ key, seen[value] }).toEqual({ key, nil })
					seen[value] = true
				end
			end
		)
	end)

	----------------------------------------------------------------------
	-- Config.Ui.Clan
	----------------------------------------------------------------------

	t.describe("Config.Ui.Clan: 터치 크기·배치·색", function()
		t.test(
			"터치 크기 하한: 버튼 150×64 · 행 84 · 탭 64 · 입력 64 · 열기 버튼 높이 Hud.MinButtonPx",
			function()
				expectAtLeast(UiClan.ButtonSize[1], 150, "Ui.Clan.ButtonSize[1]")
				expectAtLeast(UiClan.ButtonSize[2], 64, "Ui.Clan.ButtonSize[2]")
				expectAtLeast(UiClan.RowHeight, 84, "Ui.Clan.RowHeight")
				expectAtLeast(UiClan.TabHeight, 64, "Ui.Clan.TabHeight")
				expectAtLeast(UiClan.InputHeight, 64, "Ui.Clan.InputHeight")
				expectAtLeast(UiClan.OpenButtonSize[2], HudConfig.MinButtonPx, "Ui.Clan.OpenButtonSize[2]")
				expect(UiClan.RowHeight).toBeGreaterThanOrEqual(UiClan.ButtonSize[2]) -- 행 안에 버튼이 들어간다
			end
		)

		t.test(
			"DisplayOrder: 패널은 상점(45)보다 위·진영 선택(50)보다 아래, 열기 버튼은 상점보다 아래",
			function()
				expect(UiClan.DisplayOrder).toBeGreaterThan(UiConfig.Shop.DisplayOrder)
				expect(UiClan.DisplayOrder).toBeLessThan(UiConfig.FactionSelect.DisplayOrder)
				-- 열기 버튼이 상점 모달 막 위로 뚫고 나오지 않는다(포인트 HUD 보다는 위)
				expect(UiClan.OpenButtonDisplayOrder).toBeLessThan(UiConfig.Shop.DisplayOrder)
				expect(UiClan.OpenButtonDisplayOrder).toBeGreaterThan(UiConfig.PointsHud.DisplayOrder)
			end
		)

		t.test(
			"클랜 열기 버튼은 상점 열기 버튼 바로 아래(겹치지 않고 화면 안에 든다)",
			function()
				-- 12단계: 왼쪽 아래 열(진영 변경 → 포인트 → 상점 → 클랜 → 설정). 클랜 버튼은 상점 버튼 바로 아래(간격 OpenButtonGap), 열 전체가 화면 안.
				local stack = MapLoadingState.coreStack(UiConfig)
				expect(UiClan.OpenButtonGap).toBeGreaterThan(0)
				expect(stack.Clan).toBe(stack.Shop + UiConfig.Shop.OpenButtonSize[2] + UiClan.OpenButtonGap)
				expect(stack.Clan).toBeGreaterThan(stack.Shop + UiConfig.Shop.OpenButtonSize[2] - 1)
				expect(stack.Height + stack.Margin).toBeLessThanOrEqual(REFERENCE_SCREEN_HEIGHT)
			end
		)

		t.test("패널 높이 비율은 0~1, 시간·크기·글자 수치는 양수", function()
			expect(UiClan.PanelMaxHeightScale > 0 and UiClan.PanelMaxHeightScale <= 1).toBe(true)
			expect(UiClan.BackdropTransparency >= 0 and UiClan.BackdropTransparency <= 1).toBe(true)
			for _, key in
				{
					"PanelWidth",
					"Padding",
					"TitleHeight",
					"HeaderHeight",
					"MessageHeight",
					"MessageClearSeconds",
					"ConfirmSeconds",
					"CornerRadius",
					"TitleTextSize",
					"HeaderTextSize",
					"NameTextSize",
					"DescTextSize",
					"ButtonTextSize",
					"ScrollBarThickness",
					"TabOutlineThickness",
					"WaitForChildTimeout",
					"StateRetrySeconds",
				}
			do
				expect({ key, isPositiveNumber(UiClan[key]) }).toEqual({ key, true })
			end
		end)

		t.test("버튼 글자가 버튼 높이 안에 들어간다", function()
			expect(UiClan.ButtonTextSize).toBeLessThan(UiClan.ButtonSize[2])
			expect(UiClan.NameTextSize).toBeLessThan(UiClan.RowHeight)
		end)

		t.test("색은 모두 { r, g, b } 0~255 정수", function()
			for key, value in UiClan do
				if string.sub(key, -5) == "Color" then
					expectColor(value, "Ui.Clan." .. key)
				end
			end
			expectColor(UiClan.TabCurrentOutlineColor, "Ui.Clan.TabCurrentOutlineColor")
		end)

		t.test(
			"상태 조회 재시도 간격은 서버 호출 제한(Clan.GetState 초당 PerSecond 회)의 최소 간격보다 길다",
			function()
				local limit = NetConfig.RateLimitOverrides[Names.Remote.ClanGetState]
				expect(UiClan.StateRetrySeconds).toBeGreaterThan(1 / limit.PerSecond)
			end
		)
	end)
end
