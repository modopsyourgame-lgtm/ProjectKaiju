--!strict
-- [Data 섹션: Unlocks/Civilian] 민간인 상품: 민간 차량(임시 2종)과 개조 부품 5종.
-- 사양: "포인트로 해금한 것은 언제든 다시 꺼내 쓸 수 있다(영구)." 파밍으로 얻은 것(잃으면 사라짐)은 이 목록과 무관하다(10단계, Farmed 태그).
-- 민간인용 무기 4종(권총·기관단총·산탄총·소총, 4단계)은 Kind = "Weapon" 으로 아래에 있다(무기 ID = 상품 ID, 수치·외형은 Data/Weapons·Config.Weapons).
-- 형식은 Unlocks/Monsters.luau 머리말 참고.

return {
	Wpn_Pistol_T1 = {
		Kind = "Weapon",
		Faction = "Civilian",
		DefaultUnlocked = false,
		PriceKey = "Wpn_Pistol_T1",
		StringKey = "Wpn_Pistol_T1",
		Sort = 110,
	},
	Wpn_Smg_T1 = {
		Kind = "Weapon",
		Faction = "Civilian",
		DefaultUnlocked = false,
		PriceKey = "Wpn_Smg_T1",
		StringKey = "Wpn_Smg_T1",
		Sort = 120,
	},
	Wpn_Shotgun_T1 = {
		Kind = "Weapon",
		Faction = "Civilian",
		DefaultUnlocked = false,
		PriceKey = "Wpn_Shotgun_T1",
		StringKey = "Wpn_Shotgun_T1",
		Sort = 130,
	},
	Wpn_Rifle_T1 = {
		Kind = "Weapon",
		Faction = "Civilian",
		DefaultUnlocked = false,
		PriceKey = "Wpn_Rifle_T1",
		StringKey = "Wpn_Rifle_T1",
		Sort = 140,
	},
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
