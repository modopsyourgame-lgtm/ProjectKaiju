--!strict
-- [Assets 섹션: Monsters] 5a단계 괴수 6종의 몸 플레이스홀더. 회색 박스만(디자인 추측 금지) + 이름표(BillboardGui, 괴수 ID). 에셋 ID = 괴수 ID(= Names.Item = Data/Unlocks/Monsters 의 키).
-- 몸 크기는 서식지별로 정한다(육지 = 서 있는 체형, 바다 = 길쭉, 항공 = 넓적). 생물형/비생물형은 같은 크기에 이름표 글자만 다르다(모양을 추측하지 않는다).
-- Size = {x(폭), y(높이), z(길이, 앞이 -Z)}. 몸 Body 의 중심 = 모델 피벗. HumanoidRootPart 는 몸 중심에 있는 작은 박스(서버가 투명으로 만들고 Humanoid 를 붙인다).
-- 실제 3D 모델로 교체: ServerStorage/Models 에 같은 이름의 모델(+ HumanoidRootPart 파트)을 넣는다(docs/ASSET_GUIDE.md). 없으면 서버가 루트를 만들어 붙인다.

return {
	Bio_Land_T1 = {
		Label = "Bio_Land_T1 (생물형 육지)",
		Shape = "Box",
		Size = { 14, 26, 10 }, -- 임시값
		Parts = { { Name = "HumanoidRootPart", Kind = "Part", Offset = { 0, 0, 0 }, Size = { 4, 4, 4 } } }, -- 임시값
	},
	Bio_Sea_T1 = {
		Label = "Bio_Sea_T1 (생물형 바다)",
		Shape = "Box",
		Size = { 16, 16, 44 }, -- 임시값
		Parts = { { Name = "HumanoidRootPart", Kind = "Part", Offset = { 0, 0, 0 }, Size = { 4, 4, 4 } } }, -- 임시값
	},
	Bio_Air_T1 = {
		Label = "Bio_Air_T1 (생물형 항공)",
		Shape = "Box",
		Size = { 34, 10, 16 }, -- 임시값
		Parts = { { Name = "HumanoidRootPart", Kind = "Part", Offset = { 0, 0, 0 }, Size = { 4, 4, 4 } } }, -- 임시값
	},
	NonBio_Land_T1 = {
		Label = "NonBio_Land_T1 (비생물형 육지)",
		Shape = "Box",
		Size = { 14, 26, 10 }, -- 임시값
		Parts = { { Name = "HumanoidRootPart", Kind = "Part", Offset = { 0, 0, 0 }, Size = { 4, 4, 4 } } }, -- 임시값
	},
	NonBio_Sea_T1 = {
		Label = "NonBio_Sea_T1 (비생물형 바다)",
		Shape = "Box",
		Size = { 16, 16, 44 }, -- 임시값
		Parts = { { Name = "HumanoidRootPart", Kind = "Part", Offset = { 0, 0, 0 }, Size = { 4, 4, 4 } } }, -- 임시값
	},
	NonBio_Air_T1 = {
		Label = "NonBio_Air_T1 (비생물형 항공)",
		Shape = "Box",
		Size = { 34, 10, 16 }, -- 임시값
		Parts = { { Name = "HumanoidRootPart", Kind = "Part", Offset = { 0, 0, 0 }, Size = { 4, 4, 4 } } }, -- 임시값
	},
}
