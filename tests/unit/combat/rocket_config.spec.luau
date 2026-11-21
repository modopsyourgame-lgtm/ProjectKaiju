--!nonstrict
-- D-399 군인 로켓 발사기(Wpn_Rocket_T1) 정합·균형·외형·상점 시험.
--   데이터가 한 벌로 맞고(Data/Weapons·Config.Weapons·Assets·상품·가격·문자열·탄 모양·자세), 직선 규칙이 적용되고, 균형이 BALANCE_TTK.md 의 기존 무기 사이에 있고
--   (전차·괴수에게 큰 피해, 단발 장전), 외형이 기본 파트(누운 원통 발사관 + 손잡이 + 조준기)뿐이고, 상점 상세·해금 목록에 자동으로 나타나며 '장착' 버튼이 없다.
local ItemDetailData = require("../../support/ItemDetailData")

return function(t)
	local expect = t.expect
	local ROCKET, RIFLE = "Wpn_Rocket_T1", "Wpn_Rifle_T1"
	local Names = t.load("shared/Names")
	local Registry = t.load("shared/Data/Weapons")
	local Weapons = t.load("shared/Config/Weapons")
	local Military = t.load("shared/Data/Unlocks/Military")
	local Shop = t.load("shared/Config/Shop")
	local Strings = t.load("shared/Config/Strings")
	local AssetsCombat = t.load("shared/Assets/Combat")
	local AssetSpec = t.load("shared/Logic/AssetSpec")
	local Ballistics = t.load("shared/Config/Ballistics")
	local BallisticRules = t.load("shared/Logic/BallisticRules")
	local ProjectileConfig = t.load("shared/Config/Projectile")
	local VehicleWeapons = t.load("shared/Config/VehicleWeapons")
	local Vehicle = t.load("shared/Config/Vehicle")
	local Combat = t.load("shared/Config/Combat")
	local Equipment = t.load("shared/Config/Equipment")
	local WeaponPose = t.load("shared/Config/WeaponPose")

	local cfg = Weapons[ROCKET]

	t.describe("데이터가 한 벌로 맞는다", function()
		t.test(
			"Data/Weapons: 군 상품, 종류 Launcher, 군 InfantryRocket(직선), 외형 ID 칸(AssetId) = 자기 ID",
			function()
				local info = Registry.Info[ROCKET]
				expect(info.Class).toBe("Launcher")
				expect(info.Family).toBe("InfantryRocket")
				expect(info.Faction).toBe("Military")
				expect(info.ItemId).toBe(ROCKET)
				expect(info.StringKey).toBe(ROCKET)
				expect(info.AssetId).toBe(ROCKET) -- 외형 ID 칸: 나중에 models/Wpn_Rocket_T1.rbxm 으로 바꾼다
				expect(table.find(Registry.List, ROCKET) ~= nil).toBe(true)
				expect(Ballistics.Families.InfantryRocket.Rule).toBe("Straight")
			end
		)

		t.test(
			"상품: 군 상품(Kind Weapon)·기본 해금 아님·가격·문자열·Names.Item 이 있다",
			function()
				local def = Military[ROCKET]
				expect(def.Kind).toBe("Weapon")
				expect(def.Faction).toBe("Military")
				expect(def.DefaultUnlocked).toBe(false)
				expect(def.PriceKey).toBe(ROCKET)
				expect(Shop.Prices[ROCKET]).toBeGreaterThan(0)
				expect(Names.Item[ROCKET]).toBe(ROCKET)
				expect(type(Strings.Items[ROCKET].Name)).toBe("string")
				expect(type(Strings.Items[ROCKET].Desc)).toBe("string")
			end
		)

		t.test("가격은 군 소총 단계 가격 범위 안이다(싼 소총과 최고 소총 사이)", function()
			local prices = Equipment.Price.Rifle
			expect(Shop.Prices[ROCKET]).toBeGreaterThan(prices[1])
			expect(Shop.Prices[ROCKET]).toBeLessThan(prices[#prices] + 1)
		end)

		t.test(
			"Config.Weapons: 총기 필드 + Projectile(폭발·속도·수명·사거리)이 있고 폭발 피해 = Damage, 사거리가 같다",
			function()
				local p = cfg.Projectile
				expect(type(p)).toBe("table")
				for _, key in
					{
						"Speed",
						"Lifetime",
						"MaxRange",
						"ExplosionRadius",
						"ExplosionFullRadius",
						"ExplosionDamage",
					}
				do
					expect({ key, type(p[key]) == "number" and p[key] > 0 }).toEqual({ key, true })
				end
				expect(p.ExplosionEdgeRatio >= 0 and p.ExplosionEdgeRatio <= 1).toBe(true)
				expect(p.ExplosionFullRadius <= p.ExplosionRadius).toBe(true)
				expect(p.ExplosionDamage).toBe(cfg.Damage)
				expect(p.MaxRange).toBe(cfg.Range)
				expect(p.Kind).toBe("Explosion")
				expect(Names.DamageKind[p.Kind]).toBe(p.Kind)
				-- 서버 상한(ProjectileService.spawn 이 거르는 값) 안이다
				local limits = ProjectileConfig.Limits
				expect(p.Speed <= limits.MaxSpeed).toBe(true)
				expect(p.Gravity <= limits.MaxGravity).toBe(true)
				expect(p.Lifetime <= limits.MaxLifetime).toBe(true)
				expect(p.MaxRange <= limits.MaxRange).toBe(true)
				expect(p.ExplosionRadius <= limits.MaxExplosionRadius).toBe(true)
				expect(p.ExplosionDamage <= limits.MaxExplosionDamage).toBe(true)
				expect(cfg.MuzzleOffset[3] <= Combat.MaxMuzzleForward).toBe(true)
				-- 수명 안에 사거리를 날 수 있다
				expect(p.Speed * p.Lifetime >= p.MaxRange).toBe(true)
			end
		)

		t.test(
			"직선 규칙: 군 InfantryRocket = Straight 이고 설정 중력이 0 이다(규칙이 없앤 낙하가 설정에도 없다)",
			function()
				expect(cfg.Projectile.Gravity).toBe(0)
				local rule = BallisticRules.ruleOf(Ballistics, Registry.Info[ROCKET])
				expect(rule).toBe("Straight")
				expect((BallisticRules.checkGravity(Ballistics, rule, cfg.Projectile.Gravity))).toBe(true)
				expect(BallisticRules.gravityFor(Ballistics, Registry.Info[ROCKET], 25)).toBe(0)
			end
		)

		t.test("탄 모양: 무유도 로켓 모양과 연기 꼬리(Look.Ammo.Rocket)를 쓴다", function()
			local other = ProjectileConfig.Look.Others[ROCKET]
			expect(other.Ammo).toBe("Rocket")
			expect(ProjectileConfig.Look.Ammo.Rocket ~= nil).toBe(true)
			expect(other.Caliber).toBeGreaterThan(0)
		end)

		t.test("손에 든 자세: Launcher 자세가 있다", function()
			expect(WeaponPose.ByClass.Launcher ~= nil).toBe(true)
			expect(#WeaponPose.ByClass.Launcher.Grip).toBe(3)
		end)
	end)

	t.describe("균형: 전차·괴수에게 큰 피해, 단발 장전(BALANCE_TTK.md 기존 무기 사이)", function()
		t.test("한 발 피해는 지상 미사일(600)보다 크고 전차 포(2400)보다 작다", function()
			expect(cfg.Damage).toBeGreaterThan(VehicleWeapons.VWpn_Missile_T1.Projectile.ExplosionDamage)
			expect(cfg.Damage).toBeLessThan(VehicleWeapons.VWpn_TankCannon_T1.Projectile.ExplosionDamage)
		end)

		t.test(
			"발수: 전차 3발·장갑차 2발·헬기 2발·전투기 1발에 잡는다(폭발 중심 직격)",
			function()
				local function shots(id)
					return math.ceil(Vehicle.Stats[id].MaxHealth / cfg.Damage)
				end
				expect(shots("Mil_Tank_T1")).toBe(3)
				expect(shots("Mil_Apc_T1")).toBe(2)
				expect(shots("Mil_Heli_T1")).toBe(2)
				expect(shots("Mil_Fighter_T1")).toBe(1)
			end
		)

		t.test("소총 한 발(26)의 40배가 넘는 피해다(괴수·전차에게 큰 피해)", function()
			expect(cfg.Damage).toBeGreaterThan(Weapons[RIFLE].Damage * 40)
		end)

		t.test(
			"단발 장전: 탄창 1발·예비탄 4발·장전 시간이 발사 간격 이상(쏠 때마다 장전)",
			function()
				expect(cfg.MagazineSize).toBe(1)
				expect(cfg.ReserveAmmo).toBeGreaterThan(0)
				expect(cfg.FireMode).toBe("Semi")
				expect(cfg.ReloadTime).toBeGreaterThan(60 / cfg.RoundsPerMinute - 1e-9)
				expect(cfg.Pellets).toBe(1)
			end
		)

		t.test(
			"소총 쪽(군 기본 지급)보다 가볍지 않다: 소총 장착 슬롯 하나 + 로켓 하나가 슬롯 상한 안에 든다",
			function()
				expect(Combat.MaxSlots >= 2).toBe(true)
			end
		)
	end)

	t.describe("외형: 기본 파트(누운 원통 발사관 + 손잡이 + 조준기)뿐", function()
		local spec = AssetsCombat[ROCKET]

		t.test("에셋 명세가 유효하다(AssetSpec.validate): 이름표 없음·원통·Z 축", function()
			local ok, reason = AssetSpec.validate(ROCKET, spec)
			expect(ok).toBe(true)
			expect(reason).toBeNil()
			expect(spec.ShowLabel).toBe(false)
			expect(spec.Shape).toBe("Cylinder")
			expect(spec.Axis).toBe("Z")
			-- 누운 원통: 지름이 같고 길이가 길다
			expect(spec.Size[1]).toBe(spec.Size[2])
			expect(spec.Size[3]).toBeGreaterThan(spec.Size[1] * 3)
		end)

		t.test("하위 파트는 손잡이·조준기·총구 부착점뿐이다(지어낸 모양 없음)", function()
			local names = {}
			for _, part in spec.Parts do
				names[part.Name] = part.Kind
			end
			expect(names).toEqual({ Grip = "Part", Sight = "Part", Muzzle = "Attachment" })
			-- 총구는 발사관 앞끝(-Z)
			for _, part in spec.Parts do
				if part.Name == "Muzzle" then
					expect(part.Offset[3]).toBeLessThan(0)
				end
			end
		end)

		t.test("Axis 규칙: Cylinder 에서만, Y 또는 Z 여야 한다(상자·잘못된 값은 거절)", function()
			local base = { Label = "x", Shape = "Cylinder", Size = { 1, 1, 3 }, ShowLabel = false }
			expect((AssetSpec.validate("A", base))).toBe(true)
			expect((AssetSpec.validate("A", { Label = "x", Shape = "Cylinder", Axis = "Z", Size = { 1, 1, 3 } }))).toBe(
				true
			)
			expect((AssetSpec.validate("A", { Label = "x", Shape = "Cylinder", Axis = "Y", Size = { 1, 1, 3 } }))).toBe(
				true
			)
			expect((AssetSpec.validate("A", { Label = "x", Shape = "Cylinder", Axis = "X", Size = { 1, 1, 3 } }))).toBe(
				false
			)
			expect((AssetSpec.validate("A", { Label = "x", Shape = "Box", Axis = "Z", Size = { 1, 1, 3 } }))).toBe(
				false
			)
		end)

		t.test(
			"모델 참조는 Assets 표 한 곳: 장비 외형 ID 칸 = Data/Weapons AssetId = Assets/Combat 키",
			function()
				expect(AssetsCombat[Registry.Info[ROCKET].AssetId] == spec).toBe(true)
			end
		)
	end)

	t.describe("상점 상세 정보·해금 목록에 자동으로 나타난다", function()
		local base = ItemDetailData.new(t)

		t.test(
			"상품 목록에 군 상품으로 들어 있다(소총 탭): 카탈로그·상세 전수 대상",
			function()
				local found = false
				for _, entry in base.Ids() do
					if entry.Id == ROCKET then
						found = true
						expect(entry.Kind).toBe("Weapon")
					end
				end
				expect(found).toBe(true)
			end
		)

		t.test(
			"상세: 사거리·1발 피해·탑재량이 설정 값에서 읽히고 체력·속도·좌석은 없다",
			function()
				local detail = base.Detail("Weapon", ROCKET)
				local function line(key)
					for _, row in detail.Lines do
						if row.Key == key then
							return row
						end
					end
					return nil
				end
				expect(detail.Kind).toBe("Weapon")
				expect(line("Weapon.Damage").Raw).toBe(cfg.Damage) -- 1발 피해 = 설정 값(폭발 중심)
				expect(line("Weapon.Range") ~= nil).toBe(true)
				expect(line("Weapon.Ammo") ~= nil).toBe(true)
				expect(line("Health")).toBeNil()
				expect(line("Weapon.Seat")).toBeNil()
			end
		)
	end)

	t.describe(
		"상점 행: 보유 중이어도 '장착' 버튼이 없다(소총만 장착, 로켓은 슬롯 키)",
		function()
			local ShopUiState = t.load("shared/Logic/ShopUiState")
			local Catalog = t.load("shared/Logic/Catalog")
			local Factions = t.load("shared/Data/Factions")
			local TableUtil = t.load("shared/Util/TableUtil")
			local catalog = Catalog.build({
				Monsters = TableUtil.deepCopy(t.load("shared/Data/Unlocks/Monsters")),
				Military = TableUtil.deepCopy(Military),
				Civilian = TableUtil.deepCopy(t.load("shared/Data/Unlocks/Civilian")),
			}, Factions, TableUtil.deepCopy(Shop.Prices))

			local function model(unlocked, withWeapons)
				return ShopUiState.compute({
					Catalog = catalog,
					Shop = TableUtil.deepCopy(Shop),
					Strings = Strings,
					Profile = { Seq = 1, Points = 1e6, Unlocked = unlocked, MonsterUpgrades = {} },
					MyFaction = "Military",
					Equipment = Equipment,
					Weapons = if withWeapons then Registry else nil,
				})
			end

			local function row(m, id)
				for _, item in m.Items do
					if item.ItemId == id then
						return item
					end
				end
				return nil
			end

			t.test(
				"로켓 발사기 행은 소총 탭(EquipmentGroup Rifle)이고 보유 중이면 Equippable = false",
				function()
					local m = model({ [ROCKET] = true }, true)
					local item = row(m, ROCKET)
					expect(item.EquipmentGroup).toBe("Rifle")
					expect(item.Kind).toBe("Weapon")
					expect(item.State).toBe("Owned")
					expect(item.Equippable).toBe(false)
				end
			)

			t.test("무기 레지스트리를 안 주면 예전 규칙 그대로(Equippable nil)", function()
				local item = row(model({ [ROCKET] = true }, false), ROCKET)
				expect(item.Equippable).toBeNil()
			end)

			t.test(
				"ShopView 는 Equippable == false 인 보유 무기에 장착 버튼을 만들지 않는다(소스 규칙)",
				function()
					local source = t.readFile("src/client/Ui/ShopView.luau")
					expect(string.find(source, "item.Equippable ~= false", 1, true) ~= nil).toBe(true)
				end
			)
		end
	)
end
