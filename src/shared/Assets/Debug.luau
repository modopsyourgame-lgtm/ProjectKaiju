--!strict
-- [Assets 섹션: Debug] 파이프라인 확인용 샘플 에셋(게임 로직에서는 쓰지 않는다).
-- Studio 명령창에서 확인:  require(game.ReplicatedStorage.Shared.ModelFactory).create("Debug_Box").Parent = workspace

return {
	Debug_Box = {
		Label = "Debug_Box (상자)",
		Shape = "Box",
		Size = { 6, 4, 6 }, -- 임시값
		Parts = {
			{ Name = "Marker", Kind = "Attachment", Offset = { 0, 3, 0 } },
		},
	},
	Debug_Cylinder = {
		Label = "Debug_Cylinder (원기둥)",
		Shape = "Cylinder",
		Size = { 4, 8, 4 }, -- 임시값: {지름, 높이, 지름}
	},
}
