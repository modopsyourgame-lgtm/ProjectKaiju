--!strict
-- [Data 레지스트리: BuildKinds] 민간인 건설물 3종의 식별자와 구조적 사실(10b단계, docs/stages/stage-10b.md §3). 수치(크기·HP·상한)는 두지 않고 Config.Build 를 참조한다.
-- 종류 ID = Names.BuildKind 의 값 = Config.Build.Structures 의 키 = Strings.Build.Kinds 의 키. 모양은 Assets/Build(회색 박스 플레이스홀더, 디자인 추측 금지).
-- 순수 데이터(require 금지). 종류를 늘리려면 여기·Names.BuildKind·Config.Build(Structures·Limits.PerPlayerKind)·Assets/Build·Strings.Build.Kinds 를 함께 추가한다.
--
-- 필드
--   Class    "Wall"(막는 건설물) | "Alarm"(경보 장치 — Logic/AlarmTrigger 가 점검한다) | "Facility"(D-403 정제소 — 포인트로 짓고 철거할 수 없으며 설치자가 나가도 남는다. 서버 RefineryService 가 상태를 맡는다)
--   Alarm    경보 장치만: 발동 방식 "Plate"(발판 영역을 밟으면) | "Wire"(두 기둥 사이 선분을 지나가면)
--   AssetId  Assets/Build 의 에셋 ID = 외형 ID 칸(모델 교체는 models/<에셋ID>.rbxm 또는 ServerStorage/Models/<에셋ID>, docs/ASSET_GUIDE.md — 정제소는 Meshy 모델이 오면 같은 ID 로 교체)
--   Sort     메뉴 표시 순서

return {
	List = { "Wall", "PressurePlate", "Tripwire", "Refinery" }, -- 표시·검사 순서(= Sort 오름차순)
	Classes = { "Wall", "Alarm", "Facility" },
	AlarmModes = { "Plate", "Wire" },
	Info = {
		Wall = { Class = "Wall", AssetId = "Build_Wall", Sort = 10 },
		PressurePlate = { Class = "Alarm", Alarm = "Plate", AssetId = "Build_PressurePlate", Sort = 20 },
		Tripwire = { Class = "Alarm", Alarm = "Wire", AssetId = "Build_Tripwire", Sort = 30 },
		Refinery = { Class = "Facility", AssetId = "Build_Refinery", Sort = 40 },
	},
}
