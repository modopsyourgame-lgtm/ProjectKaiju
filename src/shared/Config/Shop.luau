--!strict
-- [Config 섹션: Shop] 상점 가격표와 괴수 업그레이드 곡선. 상품 목록 자체(식별자·진영·기본 해금)는 Data/Unlocks 섹션이 갖고,
-- 가격은 PriceKey(= 이 표의 키)로 참조한다. 서버가 가격·상품 진영·레벨 상한을 전부 여기서 읽는다(클라이언트가 보낸 값은 상품 ID 문자열뿐).

return {
	-- true 면 다른 진영의 상품도 살 수 있다(기본: 현재 진영의 상품만). 서버가 판정한다.
	AllowCrossFactionPurchase = false, -- 임시값(불리언)
	-- true 면 상점 화면에 다른 진영 상품을 '잠김' 행으로도 보여 준다(AllowCrossFactionPurchase 가 false 여도)
	ShowOtherFactionRows = false, -- 임시값(불리언)

	-- 가격(포인트, 양의 정수). 기본 해금 상품은 가격이 없다. 키는 Names.Item.
	Prices = {
		Mil_Binoculars_T1 = 2500, -- 임시값
		Wpn_Rocket_T1 = 3200, -- 임시값: D-398 휴대용 로켓 발사기. 장갑차(3000)보다 비싸고 전차(4200)보다 싸다 — 한 번의 생에 전차 한 대를 겨우 잡는 5발짜리라 전차값보다 낮게 둔다(docs/BALANCE_TTK.md)
		Mil_Apc_T1 = 3000, -- 임시값
		Mil_Artillery_T1 = 4200, -- 임시값
		Mil_RadarTruck_T1 = 7000, -- 임시값
		Mil_PatrolPlane_T1 = 7600, -- 임시값
		Mil_Bomber_T1 = 9000, -- 임시값
		Bio_Land_T2 = 6500, -- 임시값
		Bio_Sea_T2 = 6500, -- 임시값
		Bio_Air_T2 = 7000, -- 임시값
		Mech_Land_T2 = 7500, -- 임시값
		Mech_Sea_T2 = 7500, -- 임시값
		Mech_Air_T2 = 8000, -- 임시값
		Mech_Veil_T1 = 4500, -- 임시값
		Bio_Mimic_T1 = 5000, -- 임시값
		NonBio_Land_T1 = 3000, -- 임시값
		NonBio_Sea_T1 = 3000, -- 임시값
		NonBio_Air_T1 = 3500, -- 임시값
		Mil_Tank_T1 = 4200, -- 임시값
		Mil_Fighter_T1 = 11500, -- 임시값
		Mil_Heli_T1 = 5500, -- 임시값
		Mil_MissileLauncher_T1 = 7000, -- 임시값
		Mil_Destroyer_T1 = 7000, -- 임시값
		Mil_Battleship_T1 = 8500, -- 임시값
		Mil_Carrier_T1 = 9500, -- 임시값
		Civ_Vehicle_1 = 800, -- 임시값
		Civ_Vehicle_2 = 1200, -- 임시값
		Mod_Health = 600, -- 임시값
		Mod_Speed = 600, -- 임시값
		Mod_WeaponMount = 1000, -- 임시값
		Mod_Reflector = 800, -- 임시값
		Mod_Camo = 900, -- 임시값
		Wpn_Pistol_T1 = 300, -- 임시값: 4단계 민간인 무기(권총~소총). 새 민간인은 무기가 없어서 가장 싸게 둔다(기본 해금 여부는 사용자가 바꿀 수 있음, D-085)
		Wpn_Smg_T1 = 1200, -- 임시값
		Wpn_Shotgun_T1 = 1500, -- 임시값
		Wpn_Rifle_T1 = 2500, -- 임시값
	},

	-- 괴수 업그레이드 3종. 괴수마다 따로 사고 따로 저장한다(다른 괴수로 승계되지 않는다).
	-- 레벨은 0(기본)에서 시작한다. 다음 레벨 비용 = max(1, floor(BaseCost × CostGrowth ^ 현재레벨 + 0.5)) — Logic/Shop.upgradeCost.
	-- 레벨당 능력치 효과는 5단계가 Config.Monster 에 정의한다(여기에는 종류·최대 레벨·비용만).
	UpgradeOrder = { "MaxHealth", "DetectionRange", "Regen" }, -- 화면 표시 순서(Names.Upgrade 값)
	Upgrades = {
		MaxHealth = {
			MaxLevel = 10, -- 임시값
			BaseCost = 500, -- 임시값 (포인트): 0 → 1 레벨 비용
			CostGrowth = 1.35, -- 임시값: 레벨이 오를 때마다 비용에 곱하는 배율(1 이상)
		},
		DetectionRange = {
			MaxLevel = 5, -- 임시값
			BaseCost = 400, -- 임시값 (포인트)
			CostGrowth = 1.5, -- 임시값
		},
		Regen = {
			MaxLevel = 10, -- 임시값
			BaseCost = 500, -- 임시값 (포인트)
			CostGrowth = 1.35, -- 임시값
		},
	},
}
