--!strict
-- [Assets 섹션: Combat] 4단계 무기 외형과 Studio 확인용 더미 표적. 회색 박스만(디자인 추측 금지). 무기 이름표는 없다(ShowLabel = false).
-- 무기 박스는 손에 붙는 크기다 — 앞(총구 쪽)이 -Z. "Muzzle" Attachment 는 총구 위치 계약(클라이언트가 자기 총구 섬광 위치로 찾는다, 없으면 건너뜀).
-- 실제 3D 모델로 교체하려면 ServerStorage/Models 에 같은 이름의 모델을 넣는다(docs/ASSET_GUIDE.md). Size = {x(폭), y(높이), z(길이)}.

return {
	Wpn_Pistol_T1 = {
		Label = "Wpn_Pistol_T1 (권총)",
		ShowLabel = false,
		Shape = "Box",
		Size = { 0.3, 0.7, 1.2 }, -- 임시값
		Parts = { { Name = "Muzzle", Kind = "Attachment", Offset = { 0, 0.2, -0.6 } } }, -- 임시값
	},
	Wpn_Smg_T1 = {
		Label = "Wpn_Smg_T1 (기관단총)",
		ShowLabel = false,
		Shape = "Box",
		Size = { 0.35, 0.8, 2.0 }, -- 임시값
		Parts = { { Name = "Muzzle", Kind = "Attachment", Offset = { 0, 0.25, -1.0 } } }, -- 임시값
	},
	Wpn_Shotgun_T1 = {
		Label = "Wpn_Shotgun_T1 (산탄총)",
		ShowLabel = false,
		Shape = "Box",
		Size = { 0.4, 0.6, 3.0 }, -- 임시값
		Parts = { { Name = "Muzzle", Kind = "Attachment", Offset = { 0, 0.15, -1.5 } } }, -- 임시값
	},
	Wpn_Rifle_T1 = {
		Label = "Wpn_Rifle_T1 (소총)",
		ShowLabel = false,
		Shape = "Box",
		Size = { 0.4, 0.8, 3.2 }, -- 임시값
		Parts = { { Name = "Muzzle", Kind = "Attachment", Offset = { 0, 0.2, -1.6 } } }, -- 임시값
	},

	-- D-399 로켓 발사기(군인 상점 상품): 임시 외형 = 앞뒤로 누운 원통 발사관 + 손잡이 + 조준기뿐(기본 파트, 디자인 추측 없음). 외형 ID 칸 = Data/Weapons.Info.Wpn_Rocket_T1.AssetId — 실제 모델은 models/Wpn_Rocket_T1.rbxm 으로 바꾼다.
	Wpn_Rocket_T1 = {
		Label = "Wpn_Rocket_T1 (로켓 발사기)",
		ShowLabel = false,
		Shape = "Cylinder",
		Axis = "Z",
		Size = { 0.5, 0.5, 3.4 }, -- 임시값 (지름, 지름, 길이): 원통 발사관
		Parts = {
			{ Name = "Grip", Kind = "Part", Offset = { 0, -0.55, 0.3 }, Size = { 0.25, 0.7, 0.35 } }, -- 임시값: 손잡이
			{ Name = "Sight", Kind = "Part", Offset = { 0, 0.38, -0.5 }, Size = { 0.15, 0.25, 0.5 } }, -- 임시값: 조준기
			{ Name = "Muzzle", Kind = "Attachment", Offset = { 0, 0, -1.7 } }, -- 임시값
		},
	},

	-- Studio 확인용 더미 표적(Config.Debug.CombatDummies). 몸통 Body 와 머리 Head(머리 배율 확인용). Humanoid 는 CombatDummyService 가 붙인다.
	Combat_Dummy = {
		Label = "Combat_Dummy (표적 더미)",
		Shape = "Box",
		Size = { 2, 4, 1 }, -- 임시값
		Parts = { { Name = "Head", Kind = "Part", Offset = { 0, 2.9, 0 }, Size = { 1.6, 1.6, 1.6 } } }, -- 임시값
	},
}
