--!strict
-- [Assets 섹션: Spawn] 임시 스폰 패드(플레이스홀더). 지도·기지가 생기는 3단계 전까지 진영별로 쓴다.
-- 회색 박스 + 이름표만 있다(디자인 추측 금지). 위치는 Config.Spawn.Pads.

return {
	SpawnPad_Monster = {
		Label = "SpawnPad_Monster (괴수 임시 스폰 패드)",
		Shape = "Box",
		Size = { 60, 2, 60 }, -- 임시값
	},
	SpawnPad_Military = {
		Label = "SpawnPad_Military (군대 임시 스폰 패드)",
		Shape = "Box",
		Size = { 60, 2, 60 }, -- 임시값
	},
	SpawnPad_Civilian = {
		Label = "SpawnPad_Civilian (민간인 임시 스폰 패드)",
		Shape = "Box",
		Size = { 60, 2, 60 }, -- 임시값
	},
}
