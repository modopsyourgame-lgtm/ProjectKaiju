--!strict
-- [Data 레지스트리: Weapons] 무기의 식별자·종류·에셋·상점 연결(구조적 사실). 수치는 두지 않고 Config.Weapons[무기ID] / Config.Combat 를 참조한다.
-- 무기 ID = Names.Item 의 Wpn_* = Config.Weapons 의 키 = Assets/Combat 의 에셋 ID(실제 모델 교체는 models/<무기ID>.rbxm, docs/ASSET_GUIDE.md).
-- 기존 영화·게임 무기를 연상시키는 이름·디자인 금지(일반적인 이름만). 무기를 늘리려면 여기·Config.Weapons·Assets/Combat·Names.Item·
-- Data/Unlocks/Civilian 또는 Data/Unlocks/Military(상품이면)·Config.Shop.Prices·Config.Strings.Items 를 함께 추가한다(tests/unit/combat/combat_config.spec 가 일치를 검사).
--
-- 필드:
--   Class     "Pistol" | "Smg" | "Shotgun" | "Rifle" | "Launcher" (표시·구분용 종류). 군대의 "Rifle" 은 기본 지급 슬롯을 바꿔 끼우는 소총이고, 그 밖의 종류("Launcher" 등)는 해금하면 별도 슬롯에 더해진다(D-398)
--   Family    탄도 군(D-397, Config.Ballistics.Families 의 키). 권총~소총은 "Bullet"(총탄 = 직선, 즉시 명중 hitscan), 휴대용 로켓 발사기는 "InfantryRocket"(직선, 투사체: Config.Weapons[무기].Projectile 이 있으면 투사체로 쏜다 — D-398). 새 무기는 군만 고르면 탄도 표(docs/BALLISTICS.md)에 한 줄이 늘고 시험이 규칙을 검사한다
--   AssetId   Assets 의 에셋 ID(회색 박스 플레이스홀더, 이름표 없음)
--   ItemId    상점 상품 ID(Data/Unlocks 의 키, Kind = "Weapon"). 상점에서 팔지 않는 무기면 nil
--   Faction   상점 상품의 진영(= Data/Unlocks 항목의 Faction, combat_config.spec 가 일치를 검사). 이 진영만 해금한 무기를 로드아웃으로 받는다. ItemId 가 nil 이면 nil
--   StringKey Config.Strings.Items 의 키(무기 이름 표시)
--   Sort      슬롯 정렬 순서(작을수록 앞. 같은 진영의 슬롯은 이 순서로 채운다)

return {
	List = { "Wpn_Pistol_T1", "Wpn_Smg_T1", "Wpn_Shotgun_T1", "Wpn_Rifle_T1", "Wpn_Rocket_T1" }, -- 표시·검사 순서

	Info = {
		Wpn_Pistol_T1 = {
			Class = "Pistol",
			Family = "Bullet",
			AssetId = "Wpn_Pistol_T1",
			ItemId = "Wpn_Pistol_T1",
			Faction = "Civilian",
			StringKey = "Wpn_Pistol_T1",
			Sort = 10,
		},
		Wpn_Smg_T1 = {
			Class = "Smg",
			Family = "Bullet",
			AssetId = "Wpn_Smg_T1",
			ItemId = "Wpn_Smg_T1",
			Faction = "Civilian",
			StringKey = "Wpn_Smg_T1",
			Sort = 20,
		},
		Wpn_Shotgun_T1 = {
			Class = "Shotgun",
			Family = "Bullet",
			AssetId = "Wpn_Shotgun_T1",
			ItemId = "Wpn_Shotgun_T1",
			Faction = "Civilian",
			StringKey = "Wpn_Shotgun_T1",
			Sort = 30,
		},
		Wpn_Rifle_T1 = {
			Class = "Rifle",
			Family = "Bullet",
			AssetId = "Wpn_Rifle_T1",
			ItemId = "Wpn_Rifle_T1",
			Faction = "Civilian",
			StringKey = "Wpn_Rifle_T1",
			Sort = 40,
		},
		-- D-398: 군대 상품. 한 발 장전(탄창 1) 뒤 직선으로 날아가 폭발하는 휴대용 로켓 발사기. 해금하면 소총 다음 슬롯(Sort 50)에 더해진다.
		Wpn_Rocket_T1 = {
			Class = "Launcher",
			Family = "InfantryRocket",
			AssetId = "Wpn_Rocket_T1",
			ItemId = "Wpn_Rocket_T1",
			Faction = "Military",
			StringKey = "Wpn_Rocket_T1",
			Sort = 50,
		},
	},
}
