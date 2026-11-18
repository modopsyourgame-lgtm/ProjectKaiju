--!strict
-- [Assets 섹션: Map] 맵 계획(3a단계)의 플레이스홀더 종류. 회색 박스/원기둥만(디자인 추측 금지).
-- Size 는 "기본/기준" 크기다. 건물·구조물·도로처럼 인스턴스마다 크기가 다른 것은 계획 레코드의 Size 가 우선한다(3b 가 적용).
-- ShowLabel = false 는 수가 많은 것(건물·도로·나무)의 이름표를 끈다(Logic/AssetSpec). 인스턴스 생성은 3b.
-- 실제 3D 모델로 교체하려면 ServerStorage/Models 에 같은 이름의 모델을 넣는다(docs/ASSET_GUIDE.md).

return {
	-- 도시 건물 3종과 마을 집(직육면체)
	MapBuilding_CityLow = {
		Label = "MapBuilding_CityLow (저층 건물)",
		Shape = "Box",
		Size = { 32, 36, 32 },
		ShowLabel = false,
	}, -- 임시값
	MapBuilding_CityMid = {
		Label = "MapBuilding_CityMid (중층 건물)",
		Shape = "Box",
		Size = { 40, 90, 40 },
		ShowLabel = false,
	}, -- 임시값
	MapBuilding_CityHigh = {
		Label = "MapBuilding_CityHigh (고층 건물)",
		Shape = "Box",
		Size = { 52, 250, 52 },
		ShowLabel = false,
	}, -- 임시값
	MapBuilding_House = { Label = "MapBuilding_House (집)", Shape = "Box", Size = { 13, 15, 13 }, ShowLabel = false }, -- 임시값

	-- 나무(회색 원기둥, Size = {지름, 높이, 지름}), 도로 조각, 다리
	MapTree = { Label = "MapTree (나무)", Shape = "Cylinder", Size = { 4, 20, 4 }, ShowLabel = false }, -- 임시값
	MapRoad_Segment = {
		Label = "MapRoad_Segment (도로 조각)",
		Shape = "Box",
		Size = { 20, 0.5, 20 },
		Color = { 70, 70, 70 },
		ShowLabel = false,
	}, -- 임시값
	MapRoad_Bridge = {
		Label = "MapRoad_Bridge (다리)",
		Shape = "Box",
		Size = { 20, 1, 100 },
		Color = { 100, 100, 100 },
		ShowLabel = false,
	}, -- 임시값
	MapRoad_Pier = {
		Label = "MapRoad_Pier (교각)",
		Shape = "Box",
		Size = { 14, 60, 8 }, -- 임시값: 실제 크기·높이는 계획(Plan.Roads.Piers)이 정한다
		Color = { 150, 150, 150 },
		ShowLabel = false,
	}, -- 임시값: 단순한 사각 콘크리트 기둥(다른 모양은 만들지 않는다)

	-- 기지 구조물(이름표 켬: 기지는 5곳뿐이라 수가 적다)
	MapBase_Hq = { Label = "MapBase_Hq (사령부)", Shape = "Box", Size = { 40, 16, 40 } }, -- 임시값
	MapBase_Barracks = { Label = "MapBase_Barracks (병영)", Shape = "Box", Size = { 50, 10, 24 } }, -- 임시값
	MapBase_Garage = { Label = "MapBase_Garage (차고)", Shape = "Box", Size = { 60, 12, 36 } }, -- 임시값
	MapBase_Depot = { Label = "MapBase_Depot (보급창고)", Shape = "Box", Size = { 44, 12, 36 } }, -- 임시값
	MapBase_Hangar = { Label = "MapBase_Hangar (격납고)", Shape = "Box", Size = { 120, 24, 60 } }, -- 임시값
	MapBase_Tower = { Label = "MapBase_Tower (관제탑)", Shape = "Box", Size = { 24, 40, 24 } }, -- 임시값
	MapBase_Runway = { Label = "MapBase_Runway (활주로)", Shape = "Box", Size = { 1200, 2, 60 } }, -- 임시값
	MapBase_Pier = { Label = "MapBase_Pier (부두)", Shape = "Box", Size = { 300, 2, 28 } }, -- 임시값

	-- 패드(스폰·소환·방공 자리). 이름표를 켠다(기지마다 여러 개라 수가 적다).
	MapPad_Soldier = { Label = "MapPad_Soldier (군인 스폰)", Shape = "Box", Size = { 20, 1, 20 } }, -- 임시값
	MapPad_Ground = { Label = "MapPad_Ground (차량 소환)", Shape = "Box", Size = { 20, 1, 20 } }, -- 임시값
	MapPad_Air = { Label = "MapPad_Air (항공기 소환)", Shape = "Box", Size = { 40, 1, 40 } }, -- 임시값
	MapPad_Ship = { Label = "MapPad_Ship (함선 소환 지점)", Shape = "Cylinder", Size = { 30, 1, 30 } }, -- 임시값
	MapPad_AntiAir = { Label = "MapPad_AntiAir (방공 포탑 자리)", Shape = "Cylinder", Size = { 8, 2, 8 } }, -- 임시값
}
