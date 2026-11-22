--!strict
-- [Assets 섹션: Build] 10b단계 민간인 건설물 3종과 차량 무기 거치대의 플레이스홀더. 회색 박스만(디자인 추측 금지) + 이름표(BillboardGui). 계약: docs/stages/stage-10b.md §3·§4.
-- 에셋 ID 는 Data/BuildKinds.Info[종류].AssetId 와 같다. Size = 몸체(Body) 크기 {x, y, z}, 몸체 중심 = 모델 피벗 = 지면 위 Config.Build.Structures[종류].PivotHeight 높이.
-- 건설물 3종은 서버 BuildService 가 ModelFactory.create(에셋 ID) 로 만들고 지면에 놓는다(앵커). 실제 3D 모델로 교체하려면 ServerStorage/Models 에 같은 이름의 모델을 넣는다(docs/ASSET_GUIDE.md).
-- 벽 Body 는 Config.Build.Structures.Wall.Footprint(w, h, d)와, 감압판은 PressurePlate.Footprint 와 같은 크기여야 한다(tests/unit/build/build_config.spec 이 검사).
-- 트립와이어 Body = 레이저 선(가느다란 박스, 길이 = 양 끝 기둥 중심 사이 = Footprint.w - 2 × PostInset), PostA·PostB = 양 끝 기둥(Kind Part, 중심 x = ±(Footprint.w / 2 - PostInset), 높이 = Footprint.h).
-- 거치대(Mod_MountVisual)는 Mod_WeaponMount 설치 때 서버가 차량 PrimaryPart 에 용접하는 작은 회색 박스(충돌·질량 없음, Config.Mod.WeaponMount.VisualOffset 위치).

return {
	Build_Wall = {
		Label = "Build_Wall (벽)",
		Shape = "Box",
		Size = { 8, 6, 1.5 }, -- 임시값: Config.Build.Structures.Wall.Footprint(w, h, d)
	},
	Build_PressurePlate = {
		Label = "Build_PressurePlate (감압판)",
		Shape = "Box",
		Size = { 4, 0.4, 4 }, -- 임시값: Config.Build.Structures.PressurePlate.Footprint(w, h, d)
	},
	Build_Tripwire = {
		Label = "Build_Tripwire (트립와이어)",
		Shape = "Box",
		Size = { 9, 0.3, 0.3 }, -- 임시값: 레이저 선(양 끝 기둥 중심 사이 = Footprint.w 10 - 2 × PostInset 0.5 = 9)
		Parts = {
			{ Name = "PostA", Kind = "Part", Offset = { -4.5, 0, 0 }, Size = { 0.6, 3, 0.6 } }, -- 임시값: 기둥(로컬 -X 끝). 중심 높이 = 선과 같다(Body 중심 = 지면 위 1.5, 기둥 높이 3 = 지면 ~ 3)
			{ Name = "PostB", Kind = "Part", Offset = { 4.5, 0, 0 }, Size = { 0.6, 3, 0.6 } }, -- 임시값: 기둥(로컬 +X 끝)
		},
	},
	-- 정제소(D-403): 본관 상자 + 원통 저장 탱크 2개 + 굴뚝 1개(기본 파트만. 나중에 Meshy 모델로 교체 — 같은 에셋 ID 의 모델을 ServerStorage/Models 에 넣으면 된다). Body = 본관, 부품 Offset 은 Body 중심 기준.
	-- 크기는 Config.Build.Structures.Refinery.Footprint(w 32 = 탱크 바깥 끝 ±16, d 12 = 본관 깊이, h 24 = 굴뚝 꼭대기)와 맞다(build_config.spec 이 검사).
	Build_Refinery = {
		Label = "Build_Refinery (정제소)",
		Shape = "Box",
		Size = { 16, 10, 12 }, -- 임시값: 본관
		Parts = {
			{ Name = "TankA", Kind = "Part", Shape = "Cylinder", Offset = { -12.5, -1, 0 }, Size = { 7, 8, 7 } }, -- 임시값: 저장 탱크(지름, 높이, 지름). 바닥이 지면
			{ Name = "TankB", Kind = "Part", Shape = "Cylinder", Offset = { 12.5, -1, 0 }, Size = { 7, 8, 7 } }, -- 임시값
			{ Name = "Chimney", Kind = "Part", Shape = "Cylinder", Offset = { 5, 12, -3 }, Size = { 2.4, 14, 2.4 } }, -- 임시값: 굴뚝(본관 지붕 위)
		},
	},
	Mod_MountVisual = {
		Label = "Mod_MountVisual (거치대)",
		Shape = "Box",
		Size = { 2, 1, 2 }, -- 임시값: 차량 지붕 위 회색 거치대 박스
	},
}
