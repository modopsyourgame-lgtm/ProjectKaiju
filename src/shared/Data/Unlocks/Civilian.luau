--!strict
-- [Data 섹션: Unlocks/Civilian] 민간인 상품: 민간 차량(임시 2종)과 개조 부품 5종.
-- 사양: "포인트로 해금한 것은 언제든 다시 꺼내 쓸 수 있다(영구)." 파밍으로 얻은 것(잃으면 사라짐)은 이 목록과 무관하다(10단계, Farmed 태그).
-- 민간인용 무기는 4단계가 같은 형식(Kind = "Weapon")으로 이 파일에 데이터만 추가한다(이번 단계에서는 넣지 않는다).
-- 형식은 Unlocks/Monsters.luau 머리말 참고.

return {
	Civ_Vehicle_1 = {
		Kind = "Vehicle",
		Faction = "Civilian",
		DefaultUnlocked = false,
		PriceKey = "Civ_Vehicle_1",
		StringKey = "Civ_Vehicle_1",
		Sort = 210,
	},
	Civ_Vehicle_2 = {
		Kind = "Vehicle",
		Faction = "Civilian",
		DefaultUnlocked = false,
		PriceKey = "Civ_Vehicle_2",
		StringKey = "Civ_Vehicle_2",
		Sort = 220,
	},
	Mod_Health = {
		Kind = "Mod",
		Faction = "Civilian",
		DefaultUnlocked = false,
		PriceKey = "Mod_Health",
		StringKey = "Mod_Health",
		Sort = 310,
	},
	Mod_Speed = {
		Kind = "Mod",
		Faction = "Civilian",
		DefaultUnlocked = false,
		PriceKey = "Mod_Speed",
		StringKey = "Mod_Speed",
		Sort = 320,
	},
	Mod_WeaponMount = {
		Kind = "Mod",
		Faction = "Civilian",
		DefaultUnlocked = false,
		PriceKey = "Mod_WeaponMount",
		StringKey = "Mod_WeaponMount",
		Sort = 330,
	},
	Mod_Reflector = {
		Kind = "Mod",
		Faction = "Civilian",
		DefaultUnlocked = false,
		PriceKey = "Mod_Reflector",
		StringKey = "Mod_Reflector",
		Sort = 340,
	},
	Mod_Camo = {
		Kind = "Mod",
		Faction = "Civilian",
		DefaultUnlocked = false,
		PriceKey = "Mod_Camo",
		StringKey = "Mod_Camo",
		Sort = 350,
	},
}
