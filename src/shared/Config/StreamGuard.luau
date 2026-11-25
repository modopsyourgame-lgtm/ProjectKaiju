--!strict
-- [Config 섹션: StreamGuard] 스트리밍 지형 보호(D-411): 건물·나무·도로·기지 파트가 아래 지형보다 먼저 도착하면 지형이 올 때까지 숨긴다.
-- 지형(Terrain)은 파트보다 늦게 스트리밍되어(Studio 로컬에서도 스폰 직후 0.6초, 게시 서버에서는 더 오래) 먼 건물·나무가 공중에 떠 보였다.
-- 클라이언트 컨트롤러(TerrainGuardController)가 새로 들어온 파트 아래로 레이를 쏴서(지형만 대상) 지형이 있으면 보이고, 없으면 `LocalTransparencyModifier = 1` 로 숨긴 채 다시 확인한다.
-- 충돌·서버 판정에는 영향이 없다(보이는 것만 바꾼다). 모든 수치는 임시값이다.

return {
	Enabled = true, -- 임시값: false 면 보호를 끈다(컨트롤러가 아무것도 하지 않는다)

	-- Workspace.Map 아래에서 보호할 폴더 이름(Names.Folder.MapBuildings·MapTrees·MapRoads·MapBases 와 같아야 한다 — 시험이 비교한다)
	Folders = { "Buildings", "Trees", "Roads", "Bases" },

	-- 한 프레임에 쏘는 레이 수 상한. 새 파트가 한꺼번에 몰려와도 한 프레임이 길어지지 않게 나눠서 확인한다(넘친 파트는 숨긴 채 대기열로 간다).
	RaysPerFrame = 100, -- 임시값 (개): Studio 실측 레이 1개 약 4.5us → 프레임당 최대 약 0.5ms

	-- 레이 시작 높이(파트 중심 위 studs)와 길이. 시작점이 지형 표면 안쪽이어도 맞도록 조금 위에서 쏘고, 높은 산 위의 파트도 닿도록 길게 쏜다.
	RayStartUp = 512, -- 임시값 (studs): 주변 경사면 위에서 아래로 검사한다
	RayLength = 2500, -- 임시값 (studs)
	TreeProbeRadius = 32, -- 임시값 (studs): 나무 주변 네 방향의 지형 도착 확인
	TreeGroundTolerance = 4, -- 임시값 (studs): 나무 밑면과 지면 사이에 허용하는 높이 차이
	RoadEndFraction = 0.48, -- 임시값: 중심에서 양 끝 쪽 검사점까지의 거리 / 도로 조각 길이
	RoadSampleSpacing = 96, -- 임시값 (studs): 긴 도로의 검사점 사이 최대 거리

	-- 오래 숨겨 둔 파트는 확인 횟수를 줄이고 지형이 도착하면 표시한다.
	RetrySeconds = 0.4, -- 임시값 (초)
	SlowAfterSeconds = 15, -- 임시값 (초): 빠른 확인을 유지하는 시간
	SlowRetrySeconds = 2, -- 임시값 (초): 이후에 다시 확인하는 간격

	HiddenModifier = 1, -- 임시값 (0~1): 숨길 때의 LocalTransparencyModifier(1 = 완전히 투명)
}
