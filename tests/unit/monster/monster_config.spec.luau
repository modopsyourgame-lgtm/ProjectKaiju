--!nonstrict
-- 5a단계 스캐폴딩 정합 시험(설계자 작성, 통과 중·읽기 전용): 괴수 Config·Data·Assets·Strings·Ui·Net·Names 가 서로 맞고, 사양 문장(계열·서식지 방향)이 표에 지켜지는지 본다.
-- 구현자는 이 스펙을 깨지 않는다(값은 자기 구역만 조정, 키 추가·삭제는 요청). 계약: docs/stages/stage-5a.md §4. 밸런스 계산(소총 인간 N 명 → 처치 시간)은 monsterstats_balance.spec(monster-logic).
return function(t)
	local Names = t.load("shared/Names")
	local Monster = t.load("shared/Config/Monster")
	local Shop = t.load("shared/Config/Shop")
	local Weapons = t.load("shared/Config/Weapons")
	local Strings = t.load("shared/Config/Strings")
	local Net = t.load("shared/Config/Net")
	local Ui = t.load("shared/Config/Ui")
	local Hud = t.load("shared/Config/Hud")
	local Debug = t.load("shared/Config/Debug")
	local Habitats = t.load("shared/Data/Habitats")
	local Monsters = t.load("shared/Data/Unlocks/Monsters")
	local AssetsMonsters = t.load("shared/Assets/Monsters")
	local AssetSpec = t.load("shared/Logic/AssetSpec")
	local SelectState = t.load("shared/Logic/MonsterSelectState")
	local MonsterMelee = t.load("shared/Logic/MonsterMelee")

	local STATS = {
		"MaxHealth",
		"WalkSpeed",
		"RegenPerSecond",
		"DetectionRange",
		"AttackDamage",
		"AttackRate",
		"AttackRange",
	}

	local function isPositive(value)
		return type(value) == "number" and value == value and value > 0 and value < math.huge
	end

	local function sortedKeys(map)
		local keys = {}
		for key in map do
			table.insert(keys, key)
		end
		table.sort(keys, function(a, b)
			return tostring(a) < tostring(b)
		end)
		return keys
	end

	local function monsterIds()
		return sortedKeys(Monsters)
	end

	t.describe("5a 식별자가 한 벌로 맞는다", function()
		t.test("괴수 14종 = Names.Item = Data/Unlocks/Monsters = Assets/Monsters = Strings.Items", function()
			local expected = {}
			for id, def in Monsters do
				if def.Kind == "Monster" then
					table.insert(expected, id)
				end
			end
			table.sort(expected)
			t.expect(#expected).toBe(14)
			t.expect(sortedKeys(AssetsMonsters)).toEqual(expected)
			for _, id in expected do
				t.expect(Names.Item[id]).toBe(id)
				t.expect(Strings.Items[id] ~= nil).toBe(true)
				t.expect(Monsters[id].Faction).toBe("Monster")
			end
		end)

		t.test(
			"괴수 ID 는 임시 ID 형식(계열_서식지_T단계)이고 Family·Habitat·Tier 가 Config 표에 있다",
			function()
				for _, id in monsterIds() do
					local def = Monsters[id]
					local family, habitat, tier = string.match(id, "^(%a+)_(%a+)_T(%d+)$")
					t.expect(if family == "Mech" then "NonBio" else family).toBe(def.Family)
					if habitat ~= "Veil" and habitat ~= "Mimic" then
						t.expect(habitat).toBe(def.Habitat)
					end
					t.expect(tonumber(tier)).toBe(def.Tier)
					t.expect(Monster.Family[def.Family] ~= nil).toBe(true)
					t.expect(Monster.Habitat[def.Habitat] ~= nil).toBe(true)
					t.expect(Monster.Tier[def.Tier] ~= nil).toBe(true)
				end
			end
		)

		t.test("Data/Habitats 의 서식지·계열 = Config.Monster 표의 키", function()
			local list = table.clone(Habitats.List)
			table.sort(list)
			t.expect(sortedKeys(Monster.Habitat)).toEqual(list)
			t.expect(sortedKeys(Habitats.Info)).toEqual(list)
			local families = table.clone(Habitats.Families)
			table.sort(families)
			t.expect(sortedKeys(Monster.Family)).toEqual(families)
			for _, info in Habitats.Info do
				t.expect(info.SpawnSurface == "Land" or info.SpawnSurface == "Sea").toBe(true)
			end
			t.expect(Habitats.Info.Sea.WaterDependent).toBe(true)
			t.expect(Habitats.Info.Land.WaterDependent).toBe(false)
			t.expect(Habitats.Info.Air.CanFly).toBe(true)
		end)

		t.test("에셋 명세가 유효하고 몸은 회색 박스 + HumanoidRootPart 파트 하나", function()
			for id, spec in AssetsMonsters do
				local ok, reason = AssetSpec.validate(id, spec)
				if not ok then
					error(tostring(reason), 0)
				end
				t.expect(spec.Shape).toBe("Box")
				t.expect(spec.Color).toBeNil() -- 회색(기본)
				t.expect(spec.ShowLabel ~= false).toBe(true) -- 이름표(BillboardGui)
				local roots = 0
				for _, part in spec.Parts or {} do
					if part.Name == "HumanoidRootPart" then
						roots += 1
						t.expect(part.Kind).toBe("Part")
						t.expect(part.Size ~= nil).toBe(true)
					end
				end
				t.expect(roots).toBe(1)
				t.expect(string.find(spec.Label, id, 1, true) ~= nil).toBe(true)
			end
		end)
	end)

	t.describe("Config.Monster 표가 완전하고 값이 유효하다", function()
		t.test("계열·Tier·서식지 표가 능력치 키를 빠짐없이 갖고 전부 유한한 양수", function()
			for name, row in Monster.Family do
				for _, key in
					{ "MaxHealth", "WalkSpeed", "RegenPerSecond", "DetectionRange", "AttackDamage", "AttackCooldown" }
				do
					t.expect(isPositive(row[key])).toBe(true)
				end
				t.expect(name == "Bio" or name == "NonBio").toBe(true)
			end
			for _, section in { Monster.Tier, Monster.Habitat } do
				for _, row in section do
					for _, key in STATS do
						t.expect(isPositive(row[key])).toBe(true)
					end
				end
			end
		end)

		t.test(
			"업그레이드 효과 키 = Names.Upgrade, 대상 Stat 이 유효, 레벨당 증가가 양수, 최대 레벨은 Config.Shop 과 같은 곳(여기에 중복 없음)",
			function()
				local ids = {}
				for _, id in Names.Upgrade do
					table.insert(ids, id)
				end
				table.sort(ids)
				t.expect(sortedKeys(Monster.UpgradeEffect)).toEqual(ids)
				t.expect(sortedKeys(Shop.Upgrades)).toEqual(ids)
				for id, effect in Monster.UpgradeEffect do
					t.expect(table.find(STATS, effect.Stat) ~= nil).toBe(true)
					t.expect(isPositive(effect.PerLevel)).toBe(true)
					t.expect(effect.MaxLevel).toBeNil()
					t.expect(isPositive(Shop.Upgrades[id].MaxLevel)).toBe(true)
				end
			end
		)

		t.test(
			"환경 표는 물 의존 서식지에만 있고, 배율 키는 능력치 키, 드레인 값이 유효하다",
			function()
				for habitat, envs in Monster.Environment do
					t.expect(Habitats.Info[habitat].WaterDependent).toBe(true)
					for _, state in { "Water", "Land" } do
						for key, value in envs[state] or {} do
							t.expect(table.find(STATS, key) ~= nil).toBe(true)
							t.expect(isPositive(value)).toBe(true)
						end
					end
					t.expect(isPositive(envs.DrainInterval)).toBe(true)
					t.expect(isPositive(envs.DrainFraction) and envs.DrainFraction < 1).toBe(true)
				end
				t.expect(Monster.Environment.Sea ~= nil).toBe(true)
				t.expect(isPositive(Monster.EnvTickInterval)).toBe(true)
			end
		)

		t.test(
			"재생·근접·몸·카메라·선택 수치가 유효하고 근접 키가 MonsterMelee.Melee 형식과 같다",
			function()
				t.expect(Monster.Regen.Delay >= 0).toBe(true)
				t.expect(isPositive(Monster.Regen.TickInterval)).toBe(true)
				t.expect(isPositive(Monster.Regen.MaxStep)).toBe(true)
				for _, key in
					{
						"Range",
						"AngleDegrees",
						"CleaveCap",
						"VerticalReach",
						"TargetRadius",
						"CooldownTolerance",
						"DirectionLengthTolerance",
						"MinHorizontal",
					}
				do
					t.expect(isPositive(Monster.Melee[key])).toBe(true)
				end
				t.expect(Monster.Melee.AngleDegrees <= 360).toBe(true)
				t.expect(Monster.Melee.CooldownTolerance < 1).toBe(true)
				t.expect(Monster.Melee.CleaveCap).toBe(math.floor(Monster.Melee.CleaveCap))
				for _, key in { "HipClearance", "SpawnClearance", "JumpPower" } do
					t.expect(isPositive(Monster.Body[key])).toBe(true)
				end
				t.expect(Monster.Body.RequiresNeck).toBe(false) -- 머리·목이 없는 몸: true 이면 즉사 위험
				t.expect(#Monster.Body.DefaultRootSize).toBe(3)
				for _, key in { "MaxZoomPerBodyHeight", "MinZoomPerBodyHeight", "OffsetPerBodyHeight", "MaxZoomCap" } do
					t.expect(isPositive(Monster.Camera[key])).toBe(true)
				end
				t.expect(Monster.Camera.MinZoomPerBodyHeight < Monster.Camera.MaxZoomPerBodyHeight).toBe(true)
				t.expect(isPositive(Monster.Select.PickSeconds)).toBe(true)
				t.expect(type(Monster.Flight.Enabled)).toBe("boolean") -- 5a 에서는 false 였고 5b 가 켠다(값은 detectflight_config.spec 가 검사)
			end
		)

		t.test(
			"몸 크기(Assets)가 근접 사거리·수직 도달보다 터무니없이 크지 않다(몸 길이 절반 < 사거리 × 2)",
			function()
				for id, spec in AssetsMonsters do
					local longest = math.max(spec.Size[1], spec.Size[3])
					t.expect(longest / 2 < Monster.Melee.Range * 2).toBe(true)
					t.expect(spec.Size[2] / 2 <= Monster.Melee.VerticalReach).toBe(true)
					local _ = id
				end
			end
		)
	end)

	t.describe("사양 문장이 표에 지켜진다(계열·서식지 방향)", function()
		local bio, nonbio = Monster.Family.Bio, Monster.Family.NonBio

		t.test(
			"생물형: 체력 높음·속도 빠름·감지 범위 좁음 / 비생물형: 체력 낮음·재생 높음·속도 느림·감지 범위 매우 넓음",
			function()
				t.expect(bio.MaxHealth > nonbio.MaxHealth).toBe(true)
				t.expect(bio.WalkSpeed > nonbio.WalkSpeed).toBe(true)
				t.expect(bio.DetectionRange < nonbio.DetectionRange).toBe(true)
				t.expect(nonbio.RegenPerSecond > bio.RegenPerSecond).toBe(true)
				t.expect(nonbio.DetectionRange >= bio.DetectionRange * 2).toBe(true) -- "매우 넓음"
				t.expect(nonbio.MaxHealth / bio.MaxHealth >= 0.5 and nonbio.MaxHealth / bio.MaxHealth <= 0.7).toBe(true) -- "약 0.6"
			end
		)

		t.test("육지형: 모든 배율 1.0 근처", function()
			for _, key in STATS do
				t.expect(math.abs(Monster.Habitat.Land[key] - 1) <= 0.1).toBe(true)
			end
		end)

		t.test("항공형: 속도 위주 — 속도 배율이 다른 서식지보다 높다", function()
			t.expect(Monster.Habitat.Air.WalkSpeed > Monster.Habitat.Land.WalkSpeed).toBe(true)
			t.expect(Monster.Habitat.Air.WalkSpeed > Monster.Habitat.Sea.WalkSpeed).toBe(true)
		end)

		t.test(
			"바다형: 물에서는 속도·체력·공격속도가 우월하고 육지에서는 공격속도가 크게 느려지며 체력이 주기적으로 감소한다",
			function()
				local sea = Monster.Environment.Sea
				t.expect(sea.Water.MaxHealth > 1).toBe(true)
				t.expect(sea.Water.WalkSpeed > 1).toBe(true)
				t.expect(sea.Water.AttackRate > 1).toBe(true)
				t.expect(sea.Land.AttackRate <= 0.6).toBe(true) -- "크게 느려진다"
				t.expect(isPositive(sea.DrainInterval) and isPositive(sea.DrainFraction)).toBe(true)
			end
		)
	end)

	t.describe("밸런스 목표 키·리모트·UI·문자열·Names", function()
		t.test("BalanceTarget 이 Config.Weapons 의 무기를 가리키고 범위가 말이 된다", function()
			local target = Monster.BalanceTarget
			t.expect(Weapons[target.Weapon] ~= nil).toBe(true)
			t.expect(target.Humans > target.FewHumans).toBe(true)
			t.expect(target.MinSeconds < target.MaxSeconds).toBe(true)
			t.expect(isPositive(target.Distance) and isPositive(target.HitRatio) and target.HitRatio <= 1).toBe(true)
			t.expect(Names.Faction[target.Faction] ~= nil).toBe(true)
			t.expect(target.Humans >= 20).toBe(true) -- "인간 수십 명"
		end)

		t.test(
			"Names: 리모트 4개·Attribute 8개·태그 2개가 계약 이름이고, Net 호출 제한이 있다",
			function()
				t.expect(Names.Remote.MonsterSelect).toBe("Monster.Select")
				t.expect(Names.Remote.MonsterGetState).toBe("Monster.GetState")
				t.expect(Names.Remote.MonsterState).toBe("Monster.State")
				t.expect(Names.Remote.MonsterAttack).toBe("Monster.Attack")
				for _, key in
					{
						"MonsterId",
						"MonsterFamily",
						"MonsterHabitat",
						"MonsterTier",
						"DetectionRange",
						"MonsterAttackCooldown",
						"MonsterOffWater",
						"MonsterAttackSeq",
					}
				do
					t.expect(Names.Attr[key]).toBe(key)
				end
				t.expect(Names.Tag.Monster).toBe("Monster")
				t.expect(Names.Tag.MonsterBody).toBe("MonsterBody")
				for _, key in { "MonsterSelect", "MonsterGetState", "MonsterAttack" } do
					t.expect(Net.RateLimitOverrides[Names.Remote[key]] ~= nil).toBe(true)
				end
				t.expect(Net.RateLimitOverrides[Names.Remote.MonsterState]).toBeNil() -- 서버→클라이언트 이벤트에는 제한이 없다
			end
		)

		t.test(
			"Monster.Attack 호출 제한 ≥ 가장 빠른 공격(Family 최소 쿨다운 ÷ 최대 공격속도 배율) × 1.2",
			function()
				local minCooldown = math.huge
				for _, family in Monster.Family do
					minCooldown = math.min(minCooldown, family.AttackCooldown)
				end
				local maxRate = 0
				for _, row in Monster.Tier do
					for _, habitat in Monster.Habitat do
						local rate = row.AttackRate * habitat.AttackRate
						for _, envs in Monster.Environment do
							for _, state in { envs.Water, envs.Land } do
								maxRate = math.max(maxRate, rate * (state.AttackRate or 1))
							end
						end
						maxRate = math.max(maxRate, rate)
					end
				end
				local perSecond = maxRate / minCooldown
				local limit = Net.RateLimitOverrides["Monster.Attack"]
				t.expect(limit.PerSecond >= perSecond * 1.2).toBe(true)
				t.expect(limit.Burst >= limit.PerSecond).toBe(true)
			end
		)

		t.test(
			"Strings.Monster: 선택 결과 문구가 MonsterSelectState.Code 전부 + Throttled, 계열·서식지 이름이 전부 있다",
			function()
				local S = Strings.Monster
				for code in SelectState.Code do
					t.expect(type(S.Result[code])).toBe("string")
				end
				t.expect(type(S.Result.Throttled)).toBe("string")
				for _, family in Habitats.Families do
					t.expect(type(S.FamilyNames[family])).toBe("string")
				end
				for _, habitat in Habitats.List do
					t.expect(type(S.HabitatNames[habitat])).toBe("string")
				end
				for _, key in
					{
						"OpenButton",
						"Title",
						"Close",
						"Confirm",
						"ConfirmCurrent",
						"NextSpawnHint",
						"Loading",
						"Countdown",
						"CurrentMarker",
						"PendingMarker",
						"LockedHint",
						"TierFormat",
						"AttackButton",
						"OffWaterWarning",
					}
				do
					t.expect(type(S[key])).toBe("string")
				end
				t.expect(string.find(S.Countdown, "%%d") ~= nil).toBe(true)
				t.expect(string.find(S.TierFormat, "%%d") ~= nil).toBe(true)
			end
		)

		t.test(
			"Ui.MonsterSelect·MonsterHud: 필요한 키가 있고 터치 버튼 높이 ≥ Hud.MinButtonPx, 표시 순서가 모달 규약을 지킨다",
			function()
				local S, H = Ui.MonsterSelect, Ui.MonsterHud
				for _, key in
					{
						"DisplayOrder",
						"OpenButtonDisplayOrder",
						"PanelWidth",
						"PanelMaxHeightScale",
						"Padding",
						"TitleHeight",
						"CountdownHeight",
						"CardHeight",
						"CardGap",
						"MessageHeight",
						"MessageClearSeconds",
						"OpenButtonGap",
						"WaitForChildTimeout",
						"StateRetrySeconds",
					}
				do
					t.expect(isPositive(S[key])).toBe(true)
				end
				t.expect(
					S.ConfirmButtonSize[2] >= 60
						and S.CloseButtonSize[2] >= 60
						and S.OpenButtonSize[2] >= Hud.MinButtonPx
				)
					.toBe(true)
				t.expect(S.CardHeight >= 100).toBe(true)
				t.expect(H.AttackButtonSize[1] >= Hud.MinButtonPx and H.AttackButtonSize[2] >= Hud.MinButtonPx)
					.toBe(true)
				t.expect(S.DisplayOrder > Ui.Clan.DisplayOrder and S.DisplayOrder < Ui.FactionSelect.DisplayOrder)
					.toBe(true)
				t.expect(
					S.OpenButtonDisplayOrder > Ui.Combat.DisplayOrder
						and S.OpenButtonDisplayOrder < Ui.Shop.DisplayOrder
				)
					.toBe(true)
				t.expect(H.DisplayOrder > Ui.PointsHud.DisplayOrder and H.DisplayOrder < Ui.Combat.DisplayOrder)
					.toBe(true)
				for _, key in
					{ "AttackFxLifetime", "AttackFxMaxLive", "AttackFxMaxDistance", "TouchMargin", "TouchGap" }
				do
					t.expect(isPositive(H[key])).toBe(true)
				end
			end
		)

		t.test("Debug.Monster 스위치 형식(문자열·불리언)", function()
			t.expect(type(Debug.Monster.ForceMonsterId)).toBe("string")
			t.expect(Debug.Monster.ForceMonsterId).toBe("") -- 출하 값은 비어 있다
			t.expect(Debug.Monster.SkipPickWindow).toBe(false)
			t.expect(type(Debug.Monster.VerboseLog)).toBe("boolean")
		end)

		t.test("MonsterMelee.Code · MonsterSelectState.Code 는 문자열 키 = 값", function()
			for _, codes in { MonsterMelee.Code, SelectState.Code } do
				for key, value in codes do
					t.expect(value).toBe(key)
				end
			end
		end)
	end)
end
