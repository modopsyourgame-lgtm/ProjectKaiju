--!strict
-- [Data 섹션: Unlocks/Monsters] 괴수 상품(해금 대상). 사양: "기본 해금: 생물형 육지·바다·항공 Tier1 3종. 비생물형 3종은 포인트로 구매."
-- 순수 데이터(require 금지). 집계는 UnlockCatalog(Roblox) / Logic/Catalog.build(순수 검증). 수치(가격)는 Config.Shop.Prices 를 PriceKey 로 참조한다.
-- 괴수 ID 는 임시 ID 만(기존 작품 이름 금지). 상위 괴수(Tier 2~)는 데이터만 추가해 늘린다(Family/Habitat/Tier 필드).
--
-- 필드(Logic/Catalog.ItemDef): Kind, Faction, DefaultUnlocked, PriceKey(기본 해금이면 생략), StringKey(= Config.Strings.Items 의 키),
--   Sort(표시 순서, 작을수록 위), 괴수 전용: Family("Bio"|"NonBio"), Habitat("Land"|"Sea"|"Air"), Tier(양의 정수).

return {
	Bio_Land_T1 = {
		Kind = "Monster",
		Faction = "Monster",
		DefaultUnlocked = true,
		StringKey = "Bio_Land_T1",
		Sort = 10,
		Family = "Bio",
		Habitat = "Land",
		Tier = 1,
	},
	Bio_Sea_T1 = {
		Kind = "Monster",
		Faction = "Monster",
		DefaultUnlocked = true,
		StringKey = "Bio_Sea_T1",
		Sort = 20,
		Family = "Bio",
		Habitat = "Sea",
		Tier = 1,
	},
	Bio_Air_T1 = {
		Kind = "Monster",
		Faction = "Monster",
		DefaultUnlocked = true,
		StringKey = "Bio_Air_T1",
		Sort = 30,
		Family = "Bio",
		Habitat = "Air",
		Tier = 1,
	},
	NonBio_Land_T1 = {
		Kind = "Monster",
		Faction = "Monster",
		DefaultUnlocked = false,
		PriceKey = "NonBio_Land_T1",
		StringKey = "NonBio_Land_T1",
		Sort = 40,
		Family = "NonBio",
		Habitat = "Land",
		Tier = 1,
	},
	NonBio_Sea_T1 = {
		Kind = "Monster",
		Faction = "Monster",
		DefaultUnlocked = false,
		PriceKey = "NonBio_Sea_T1",
		StringKey = "NonBio_Sea_T1",
		Sort = 50,
		Family = "NonBio",
		Habitat = "Sea",
		Tier = 1,
	},
	NonBio_Air_T1 = {
		Kind = "Monster",
		Faction = "Monster",
		DefaultUnlocked = false,
		PriceKey = "NonBio_Air_T1",
		StringKey = "NonBio_Air_T1",
		Sort = 60,
		Family = "NonBio",
		Habitat = "Air",
		Tier = 1,
	},
}
