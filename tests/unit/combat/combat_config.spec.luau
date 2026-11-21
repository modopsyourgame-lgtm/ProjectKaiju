--!nonstrict
-- 4단계 스캐폴딩 정합 시험(설계자 작성, 통과 중·읽기 전용): 무기 ID·Data·Config·Assets·상점·문자열·리모트 제한이 서로 맞는지 본다.
-- 구현자는 이 스펙을 깨지 않는다(값은 자기 구역만 조정, 키 추가·삭제는 요청). 계약: docs/stages/stage-4.md §4.
return function(t)
	local Names = t.load("shared/Names")
	local Combat = t.load("shared/Config/Combat")
	local Weapons = t.load("shared/Config/Weapons")
	local Registry = t.load("shared/Data/Weapons")
	local Civilian = t.load("shared/Data/Unlocks/Civilian")
	local Military = t.load("shared/Data/Unlocks/Military")
	local AssetsCombat = t.load("shared/Assets/Combat")
	local Shop = t.load("shared/Config/Shop")
	local Strings = t.load("shared/Config/Strings")
	local Net = t.load("shared/Config/Net")
	local Ui = t.load("shared/Config/Ui")
	local Hud = t.load("shared/Config/Hud")
	local Debug = t.load("shared/Config/Debug")
	local Loadout = t.load("shared/Logic/Loadout")

	local function sortedKeys(map)
		local keys = {}
		for key in map do
			table.insert(keys, key)
		end
		table.sort(keys)
		return keys
	end

	local function sortedValues(map)
		local values = {}
		for _, value in map do
			table.insert(values, value)
		end
		table.sort(values)
		return values
	end

	local function weaponItemIds()
		local ids = {}
		for id in Names.Item do
			if string.sub(id, 1, 4) == "Wpn_" then
				table.insert(ids, id)
			end
		end
		table.sort(ids)
		return ids
	end

	-- 무기 상품 표: 민간(권총~소총 4종) + 군(D-399 로켓 발사기). 무기 ID = 상품 ID
	local function weaponProducts()
		local products = {}
		for _, section in { Civilian, Military } do
			for id, def in section do
				if def.Kind == "Weapon" then
					products[id] = def
				end
			end
		end
		return products
	end

	local function isPositive(value)
		return type(value) == "number" and value == value and value > 0 and value < math.huge
	end

	local function isNonNegative(value)
		return type(value) == "number" and value == value and value >= 0 and value < math.huge
	end

	t.describe("무기 식별자가 한 벌로 맞는다", function()
		t.test(
			"Names.Item 의 Wpn_* == Data/Weapons == Config.Weapons == Assets/Combat 무기 == 상품 Kind=Weapon (총 5종: 민간 4 + 군 로켓 발사기)",
			function()
				local expected = weaponItemIds()
				t.expect(#expected).toBe(5)
				t.expect(sortedKeys(Registry.Info)).toEqual(expected)
				local listed = table.clone(Registry.List)
				table.sort(listed)
				t.expect(listed).toEqual(expected)
				t.expect(sortedKeys(Weapons)).toEqual(expected)
				local assetIds = {}
				for id in AssetsCombat do
					if string.sub(id, 1, 4) == "Wpn_" then
						table.insert(assetIds, id)
					end
				end
				table.sort(assetIds)
				t.expect(assetIds).toEqual(expected)
				local products = {}
				for id in weaponProducts() do
					table.insert(products, id)
				end
				table.sort(products)
				t.expect(products).toEqual(expected)
				-- 민간 무기는 민간 상품, 로켓 발사기는 군 상품이다
				for id, def in Civilian do
					t.expect({ id, def.Kind == "Weapon" and id ~= "Wpn_Rocket_T1" or def.Kind ~= "Weapon" })
						.toEqual({ id, true })
				end
				t.expect(Military.Wpn_Rocket_T1.Kind).toBe("Weapon")
			end
		)

		t.test("무기 상품은 기본 해금이 아니고 가격·문자열이 있다(D-034 규약)", function()
			local products = weaponProducts()
			for _, id in weaponItemIds() do
				local def = products[id]
				local faction = if id == "Wpn_Rocket_T1" then "Military" else "Civilian" -- D-399: 로켓 발사기는 군 상품
				t.expect({ id, def.Faction, def.DefaultUnlocked }).toEqual({ id, faction, false })
				t.expect({ id, def.PriceKey }).toEqual({ id, id })
				t.expect({ id, isPositive(Shop.Prices[id]) }).toEqual({ id, true })
				t.expect({ id, type(Strings.Items[id]) }).toEqual({ id, "table" })
				t.expect({ id, def.StringKey }).toEqual({ id, id })
			end
		end)

		t.test("Data/Weapons 항목: 종류·에셋·상품 연결·진영이 맞고 Sort 가 유일하다", function()
			local classes = { Pistol = true, Smg = true, Shotgun = true, Rifle = true, Launcher = true }
			local products = weaponProducts()
			local sorts = {}
			for id, info in Registry.Info do
				t.expect({ id, classes[info.Class] }).toEqual({ id, true })
				t.expect({ id, info.AssetId }).toEqual({ id, id })
				t.expect({ id, AssetsCombat[info.AssetId] ~= nil }).toEqual({ id, true })
				t.expect({ id, info.ItemId }).toEqual({ id, id })
				t.expect({ id, info.Faction }).toEqual({ id, products[info.ItemId].Faction })
				t.expect({ id, info.StringKey }).toEqual({ id, products[info.ItemId].StringKey })
				t.expect({ id, sorts[info.Sort] }).toEqual({ id, nil })
				sorts[info.Sort] = id
			end
		end)

		t.test("무기 외형 플레이스홀더는 이름표가 없고 Muzzle Attachment 를 가진다", function()
			for _, id in weaponItemIds() do
				local spec = AssetsCombat[id]
				t.expect({ id, spec.ShowLabel }).toEqual({ id, false })
				local hasMuzzle = false
				for _, part in spec.Parts or {} do
					if part.Name == "Muzzle" and part.Kind == "Attachment" then
						hasMuzzle = true
					end
				end
				t.expect({ id, hasMuzzle }).toEqual({ id, true })
			end
		end)

		t.test("Loadout.Sources == Names.WeaponSource 의 값", function()
			local sources = table.clone(Loadout.Sources)
			table.sort(sources)
			t.expect(sources).toEqual(sortedValues(Names.WeaponSource))
		end)
	end)

	t.describe("Config.Weapons 값이 불변식을 지킨다", function()
		t.test("모든 무기의 필드가 있고 범위가 맞다", function()
			for id, cfg in Weapons do
				t.expect({ id, cfg.FireMode == "Auto" or cfg.FireMode == "Semi" }).toEqual({ id, true })
				for _, key in { "Damage", "RoundsPerMinute", "MagazineSize", "ReloadTime", "Range", "MaxSpread" } do
					t.expect({ id, key, isPositive(cfg[key]) }).toEqual({ id, key, true })
				end
				for _, key in
					{
						"ReserveAmmo",
						"EquipTime",
						"Spread",
						"MovingSpreadAdd",
						"SpreadPerShot",
						"SpreadRecoverPerSecond",
						"RecoilPitch",
						"RecoilRecoverPerSecond",
					}
				do
					t.expect({ id, key, isNonNegative(cfg[key]) }).toEqual({ id, key, true })
				end
				t.expect({ id, cfg.Pellets >= 1 and math.floor(cfg.Pellets) == cfg.Pellets }).toEqual({ id, true })
				t.expect({ id, math.floor(cfg.MagazineSize) == cfg.MagazineSize }).toEqual({ id, true })
				t.expect({ id, math.floor(cfg.ReserveAmmo) == cfg.ReserveAmmo }).toEqual({ id, true })
				t.expect({ id, cfg.FalloffStart >= 0 and cfg.FalloffEnd > cfg.FalloffStart }).toEqual({ id, true })
				t.expect({ id, cfg.MinDamageRatio > 0 and cfg.MinDamageRatio <= 1 }).toEqual({ id, true })
				t.expect({ id, cfg.Spread + cfg.MovingSpreadAdd <= cfg.MaxSpread + 1e-9 }).toEqual({ id, true })
				t.expect({ id, #cfg.MuzzleOffset }).toEqual({ id, 3 })
				t.expect({ id, cfg.MuzzleOffset[3] <= Combat.MaxMuzzleForward }).toEqual({ id, true })
				t.expect({ id, cfg.Pellets <= Combat.Fx.MaxEnds }).toEqual({ id, true })
			end
		end)

		t.test("산탄총은 펠릿이 여럿이고 나머지는 한 발이다(권총~소총 4종)", function()
			t.expect(Weapons.Wpn_Shotgun_T1.Pellets > 1).toBe(true)
			for _, id in { "Wpn_Pistol_T1", "Wpn_Smg_T1", "Wpn_Rifle_T1" } do
				t.expect({ id, Weapons[id].Pellets }).toEqual({ id, 1 })
			end
		end)
	end)

	t.describe("Config.Combat 값이 불변식을 지킨다", function()
		t.test("부위 그룹 표가 배율 표와 R15·R6 이름을 덮는다", function()
			t.expect(Combat.PartMultiplier[Combat.DefaultPartGroup] ~= nil).toBe(true)
			for part, group in Combat.PartGroups do
				t.expect({ part, Combat.PartMultiplier[group] ~= nil }).toEqual({ part, true })
			end
			local names = {
				"Head",
				"UpperTorso",
				"LowerTorso",
				"HumanoidRootPart",
				"LeftUpperArm",
				"LeftLowerArm",
				"LeftHand",
				"RightUpperArm",
				"RightLowerArm",
				"RightHand",
				"LeftUpperLeg",
				"LeftLowerLeg",
				"LeftFoot",
				"RightUpperLeg",
				"RightLowerLeg",
				"RightFoot",
				"Torso",
				"Left Arm",
				"Right Arm",
				"Left Leg",
				"Right Leg",
			}
			for _, name in names do
				t.expect({ name, Combat.PartGroups[name] ~= nil }).toEqual({ name, true })
			end
			t.expect(Combat.PartGroups.Head).toBe("Head")
			t.expect(Combat.PartMultiplier.Head > Combat.PartMultiplier.Torso).toBe(true)
			t.expect(Combat.PartMultiplier.Torso >= Combat.PartMultiplier.Limb).toBe(true)
		end)

		t.test("진영 상대 배율 표가 모든 진영 쌍을 덮고(0 이상), 괴수 대상 기본 1.0", function()
			for attacker in Names.Faction do
				for victim in Names.Faction do
					local value = Combat.VersusMultiplier[attacker][victim]
					t.expect({ attacker, victim, isNonNegative(value) }).toEqual({ attacker, victim, true })
				end
			end
			t.expect(Combat.VersusMultiplier.Military.Monster).toBe(1.0)
			t.expect(Combat.VersusMultiplier.Civilian.Monster).toBe(1.0)
		end)

		t.test("데미지 종류 표(SelfDamageKinds·AllowNoAttacker)의 키 == Names.DamageKind", function()
			local kinds = sortedValues(Names.DamageKind)
			t.expect(sortedKeys(Combat.SelfDamageKinds)).toEqual(kinds)
			t.expect(sortedKeys(Combat.AllowNoAttacker)).toEqual(kinds)
			t.expect(Combat.SelfDamageKinds.Bullet).toBe(false)
			t.expect(Combat.AllowNoAttacker.Bullet).toBe(false)
		end)

		t.test(
			"로드아웃: 진영 키가 Names.Faction, 군대 기본 지급 = 소총, 슬롯 상한 >= 민간 무기 수",
			function()
				local factions = sortedValues(Names.Faction)
				t.expect(sortedKeys(Combat.Loadout.Defaults)).toEqual(factions)
				t.expect(sortedKeys(Combat.RegenFactions)).toEqual(factions)
				t.expect(Combat.Loadout.Defaults.Military).toEqual({ "Wpn_Rifle_T1" })
				t.expect(#Combat.Loadout.Defaults.Monster).toBe(0)
				t.expect(#Combat.Loadout.Defaults.Civilian).toBe(0)
				for faction, list in Combat.Loadout.Defaults do
					t.expect({ faction, #list <= Combat.MaxSlots }).toEqual({ faction, true })
					for _, id in list do
						t.expect({ faction, id, Weapons[id] ~= nil }).toEqual({ faction, id, true })
					end
				end
				-- 슬롯 상한은 민간 무기 수(4)와 군인의 소총 + 로켓 발사기(2)를 모두 담는다
				local civilianWeapons = 0
				for _, def in Civilian do
					if def.Kind == "Weapon" then
						civilianWeapons += 1
					end
				end
				t.expect(Combat.MaxSlots >= civilianWeapons).toBe(true)
				t.expect(Combat.MaxSlots >= #Combat.Loadout.Defaults.Military + 1).toBe(true)
				t.expect(Combat.RegenFactions.Monster).toBe(false)
			end
		)

		t.test("체력·회복·킬 크레딧·검증 수치가 양수 범위다", function()
			for _, key in
				{
					"MaxRange",
					"MaxDamagePerRequest",
					"KillCreditWindow",
					"HumanMaxHealth",
					"RegenDelay",
					"RegenPerSecond",
					"RegenTickInterval",
					"WeaponTickInterval",
					"StateSendInterval",
					"MaxClientTimeSkew",
					"MaxPassThrough",
					"MaxSlots",
					"MeaningfulDamageMin",
				}
			do
				t.expect({ key, isPositive(Combat[key]) }).toEqual({ key, true })
			end
			t.expect(Combat.FireIntervalTolerance >= 0 and Combat.FireIntervalTolerance < 1).toBe(true)
			t.expect(Combat.DirectionLengthTolerance > 0 and Combat.DirectionLengthTolerance < 0.5).toBe(true)
			t.expect(isPositive(Combat.Fx.Radius) and Combat.Fx.MaxEnds >= 1).toBe(true)
			for id, cfg in Weapons do
				t.expect({ id, cfg.Range <= Combat.MaxRange }).toEqual({ id, true })
			end
		end)
	end)

	t.describe("리모트·UI·문자열·디버그 키가 있다", function()
		t.test("전투 리모트 이름이 Names.Remote 에 7개 있고 서로 다르다", function()
			local keys = {
				"CombatFire",
				"CombatReload",
				"CombatEquip",
				"CombatGetState",
				"CombatState",
				"CombatFx",
				"CombatHit",
			}
			local seen = {}
			for _, key in keys do
				local name = Names.Remote[key]
				t.expect({ key, type(name) }).toEqual({ key, "string" })
				t.expect({ key, string.sub(name, 1, 7) }).toEqual({ key, "Combat." })
				t.expect({ key, seen[name] }).toEqual({ key, nil })
				seen[name] = true
			end
		end)

		t.test(
			"클라이언트→서버 전투 리모트에 호출 제한이 있고 발사 제한이 최대 발사율 × 여유 이상",
			function()
				for _, key in { "CombatFire", "CombatReload", "CombatEquip", "CombatGetState" } do
					local limit = Net.RateLimitOverrides[Names.Remote[key]]
					t.expect({ key, limit ~= nil }).toEqual({ key, true })
					t.expect({ key, limit.Burst >= limit.PerSecond }).toEqual({ key, true })
				end
				local maxPerSecond = 0
				for _, cfg in Weapons do
					maxPerSecond = math.max(maxPerSecond, cfg.RoundsPerMinute / 60)
				end
				local fire = Net.RateLimitOverrides[Names.Remote.CombatFire]
				t.expect(fire.PerSecond >= maxPerSecond * 1.2).toBe(true)
			end
		)

		t.test("Config.Ui.Combat: 터치 버튼은 높이 Hud.MinButtonPx 이상, 필수 키가 있다", function()
			local ui = Ui.Combat
			for _, key in { "TouchFireSize", "TouchReloadSize", "TouchSwitchSize" } do
				t.expect({ key, ui[key][2] >= Hud.MinButtonPx }).toEqual({ key, true })
			end
			for _, key in
				{
					"DisplayOrder",
					"CrosshairArm",
					"CrosshairGap",
					"CrosshairMaxGap",
					"CrosshairPixelsPerDegree",
					"HitMarkerSize",
					"AmmoPanelSize",
					"SlotButtonSize",
					"ReloadBarSize",
					"LowAmmoFraction",
					"TouchMargin",
					"TouchGap",
					"JumpReserve",
					"ThumbstickReserve",
					"PlayerListReserve",
					"ChatReserve",
					"CornerRadius",
				}
			do
				t.expect({ key, ui[key] ~= nil }).toEqual({ key, true })
			end
			t.expect(ui.DisplayOrder < Ui.Shop.DisplayOrder).toBe(true)
			t.expect(ui.DisplayOrder > Ui.PointsHud.DisplayOrder).toBe(true)
		end)

		t.test("Config.Strings.Combat 와 Config.Debug.CombatDummies 키", function()
			for _, key in
				{
					"Ammo",
					"NoWeapon",
					"Reloading",
					"EmptyHint",
					"ReloadHint",
					"SlotLabel",
					"SourceFarmed",
					"TouchFire",
					"TouchReload",
					"TouchSwitch",
				}
			do
				t.expect({ key, type(Strings.Combat[key]) }).toEqual({ key, "string" })
			end
			local dummies = Debug.CombatDummies
			t.expect(dummies.Enabled).toBe(true)
			t.expect(dummies.StudioOnly).toBe(true)
			for _, key in
				{
					"Health",
					"RespawnSeconds",
					"PerMilitaryBase",
					"PerCivilianSpawns",
					"DistanceFromSpawn",
					"MapWaitTimeout",
				}
			do
				t.expect({ key, isPositive(dummies[key]) }).toEqual({ key, true })
			end
			t.expect(type(Names.Tag.CombatDummy)).toBe("string")
			t.expect(type(Names.Folder.CombatDummies)).toBe("string")
			t.expect(AssetsCombat.Combat_Dummy ~= nil).toBe(true)
		end)
	end)
end
