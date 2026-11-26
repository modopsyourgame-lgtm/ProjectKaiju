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
	-- D-398 휴대용 로켓 발사기: 기본 파트만 — 가로로 누운 원통(발사관) + 손잡이 + 조준기. 앞(발사 방향)이 -Z, Muzzle 은 발사관 앞 끝.
	-- 이 항목이 이 무기의 모델 ID 칸이다(Data/Weapons.Info.Wpn_Rocket_T1.AssetId = 이 ID). 나중에 Meshy 모델로 바꾸려면 모델 이름을 이 ID 로 하고 models/Wpn_Rocket_T1.rbxm 으로 넣는다(docs/ASSET_GUIDE.md) —
	-- 게임 코드는 그대로이고, 실제 모델도 아래 Muzzle Attachment 를 가지면 된다(없으면 클라이언트가 섬광 위치 찾기를 건너뛴다).
	Wpn_Rocket_T1 = {
		Label = "Wpn_Rocket_T1 (휴대용 로켓 발사기)",
		ShowLabel = false,
		Shape = "Cylinder",
		Axis = "Z",
		Size = { 0.7, 0.7, 4 }, -- 임시값: { 지름, 지름, 길이 }
		Parts = {
			{ Name = "Muzzle", Kind = "Attachment", Offset = { 0, 0, -2 } }, -- 임시값
			{ Name = "Grip", Kind = "Part", Offset = { 0, -0.7, 0.3 }, Size = { 0.25, 0.7, 0.3 } }, -- 임시값: 손잡이
			{ Name = "Sight", Kind = "Part", Offset = { 0, 0.5, -0.9 }, Size = { 0.2, 0.3, 0.6 } }, -- 임시값: 조준기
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
