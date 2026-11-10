--!strict
-- [Data 레지스트리: BuildingModels] 건물 종류 → 조각 manifest 의 출처(9a, D-218·D-220). 식별자·구조적 사실만 두고 수치는 Config.Destruction 을 쓴다.
-- 키 = Data/MapKinds 의 BuildingKinds(일반 건물)·StructureKinds(기지 구조물). 종류 하나가 manifest 하나의 출처를 가진다(건물 크기가 인스턴스마다 다른 플레이스홀더는 크기별로 생성·캐시).
--   Source = "Generated": 플레이스홀더. 계획의 건물 크기·층수로 BuildingManifest.generateBox 가 박스 조각 격자 manifest 를 만든다(같은 검증 통과 필수).
--   Source = "Model": 실제 모델 조각. ModelName 모델(ServerStorage/Models/Buildings/<ModelName>)의 'Manifest' StringValue(JSON, docs/MANIFEST_FORMAT.md)를 읽어 검증하고,
--     조각 파트는 같은 모델 안의 <조각 이름> 파트를 복제한다. 읽기·검증에 실패하면 경고 후 Generated 로 폴백한다. 이 경우 건물 크기는 계획이 아니라 manifest.Size 가 정한다(크기 맞춤 없음).
-- 실제 모델로 교체하려면 해당 종류를 { Source = "Model", ModelName = "..." } 로 바꾸고 모델 폴더를 넣는다(코드 수정 없음).

return {
	Sources = { Generated = "Generated", Model = "Model" },

	-- ServerStorage/Models 아래에서 실제 건물 조각 모델을 찾는 폴더 이름, 모델 안의 manifest 문자열 값 이름
	ModelsFolder = "Buildings",
	ManifestInstanceName = "Manifest",

	-- 조각 플레이스홀더 에셋 ID(Assets/Destruction)
	PieceAsset = "MapPiece_Box",

	-- 일반 건물(plan.Buildings[].Kind)
	Buildings = {
		CityLow = { Source = "Generated" },
		CityMid = { Source = "Generated" },
		CityHigh = { Source = "Generated" },
		House = { Source = "Generated" },
	},

	-- 기지 구조물(plan.Bases[].Structures[].Kind)
	Structures = {
		Hq = { Source = "Generated" },
		Barracks = { Source = "Generated" },
		Garage = { Source = "Generated" },
		Depot = { Source = "Generated" },
		Hangar = { Source = "Generated" },
		Tower = { Source = "Generated" },
		Runway = { Source = "Generated" },
		Pier = { Source = "Generated" },
	},
}
