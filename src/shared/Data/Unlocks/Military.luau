--!strict
-- [Data 섹션: Unlocks/Military] 군대 상품. 사양: "포인트 해금(영구): 전차, 전투기, 헬리콥터, 미사일 발사기, 구축함, 전함, 항공모함."
-- 소환·소환 위치·항모 규칙은 6~8단계가 한다(이 단계는 해금 여부만 저장·조회). 형식은 Unlocks/Monsters.luau 머리말 참고.
-- 6~8단계가 데이터(Size 분류 등)를 덧붙일 때는 이 파일의 항목에 필드를 추가한다(Catalog.build 는 알 수 없는 필드를 그대로 둔다).

return {
	Mil_Tank_T1 = {
		Kind = "Vehicle",
		Faction = "Military",
		DefaultUnlocked = false,
		PriceKey = "Mil_Tank_T1",
		StringKey = "Mil_Tank_T1",
		Sort = 110,
	},
	Mil_Fighter_T1 = {
		Kind = "Aircraft",
		Faction = "Military",
		DefaultUnlocked = false,
		PriceKey = "Mil_Fighter_T1",
		StringKey = "Mil_Fighter_T1",
		Sort = 120,
	},
	Mil_Heli_T1 = {
		Kind = "Aircraft",
		Faction = "Military",
		DefaultUnlocked = false,
		PriceKey = "Mil_Heli_T1",
		StringKey = "Mil_Heli_T1",
		Sort = 130,
	},
	Mil_MissileLauncher_T1 = {
		Kind = "Vehicle",
		Faction = "Military",
		DefaultUnlocked = false,
		PriceKey = "Mil_MissileLauncher_T1",
		StringKey = "Mil_MissileLauncher_T1",
		Sort = 140,
	},
	Mil_Destroyer_T1 = {
		Kind = "Ship",
		Faction = "Military",
		DefaultUnlocked = false,
		PriceKey = "Mil_Destroyer_T1",
		StringKey = "Mil_Destroyer_T1",
		Sort = 150,
	},
	Mil_Battleship_T1 = {
		Kind = "Ship",
		Faction = "Military",
		DefaultUnlocked = false,
		PriceKey = "Mil_Battleship_T1",
		StringKey = "Mil_Battleship_T1",
		Sort = 160,
	},
	Mil_Carrier_T1 = {
		Kind = "Ship",
		Faction = "Military",
		DefaultUnlocked = false,
		PriceKey = "Mil_Carrier_T1",
		StringKey = "Mil_Carrier_T1",
		Sort = 170,
	},
}
