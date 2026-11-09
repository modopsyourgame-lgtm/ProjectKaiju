--!strict
-- [Data 레지스트리: Factions] 진영의 식별자와 구조적 사실. 수치는 두지 않고 Config.Faction 을 참조한다.
-- 새 진영/그룹을 늘릴 때는 여기에 항목을 추가한다(Names.Faction, Config.Relation.Matrix, Config.Strings.Faction, Config.Spawn.Pads 도 같이).

return {
	-- 집계·UI 표시 순서. 진영 식별자는 Names.Faction 과 같은 문자열.
	List = { "Monster", "Military", "Civilian" },

	Info = {
		-- Group = "Monster": 상한이 Config.Faction.MonsterCap
		-- Group = "Human":   상한이 floor((MaxPlayers - 괴수 상한) / 인간 진영 수)
		-- SpawnPadAssetId: 기본(임시) 스폰 패드의 에셋 ID(Assets/Spawn.luau)
		Monster = { Group = "Monster", SpawnPadAssetId = "SpawnPad_Monster" },
		Military = { Group = "Human", SpawnPadAssetId = "SpawnPad_Military" },
		Civilian = { Group = "Human", SpawnPadAssetId = "SpawnPad_Civilian" },
	},
}
