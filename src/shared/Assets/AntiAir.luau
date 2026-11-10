--!strict
-- [Assets 섹션: AntiAir] 8단계 기지 방공 포탑. 회색 원기둥 받침 + 회색 박스 포신 + 이름표만(디자인 추측 금지). 계약: docs/stages/stage-8.md, 결정 D-210.
-- 몸체(Body) = 받침 원기둥 {지름, 높이, 지름}. 서버 AntiAirService 가 기지 방공 자리 패드(Assets/Map 의 MapPad_AntiAir) 위에 놓는다(받침 아랫면 = 패드 윗면).
-- "Barrel" 은 포신 박스다: 앞(포구 쪽)이 -Z, Offset 은 받침 몸체 중심 기준이다. 포신 회전 중심 = 받침 몸체 중심 + Config.AntiAir.Turret.PivotOffset = (0, 2.5, 0).
--   포신 길이(Size.z) 8, 중심이 회전 중심 앞 3(Offset = PivotOffset + (0, 0, -3)) → 뒤쪽 끝 +1, 포구 끝 -7 = Config.AntiAir.Weapon.MuzzleLength(스펙이 맞는지 검사).
-- 서버가 Barrel 의 WeldConstraint 를 지우고 Anchored 로 둔 뒤 CFrame 을 직접 갱신한다(포신만 회전). 실제 3D 모델로 교체하려면 ServerStorage/Models 에 같은 이름의 모델을 넣고 Barrel 파트 이름을 유지한다(docs/ASSET_GUIDE.md).
-- 포탑은 HP 가 없고 구조물 HP 합계에 들어가지 않으며 Tag.BaseStructure 가 아니다(괴수 근접 표적이 아니다).

return {
	AntiAir_Turret_T1 = {
		Label = "AntiAir_Turret_T1 (방공 포탑)",
		Shape = "Cylinder",
		Size = { 6, 3, 6 }, -- 임시값: 받침 원기둥 {지름, 높이, 지름}
		Parts = {
			{ Name = "Barrel", Kind = "Part", Offset = { 0, 2.5, -3 }, Size = { 1.2, 1.2, 8 } }, -- 임시값: 포신 회색 박스(회전 중심에서 앞 3 에 중심)
		},
	},
}
