--!strict
-- [Config 섹션: Detection] 5b단계 감지 공유(빨간 Highlight)의 수치. 계약: docs/stages/stage-5b.md §4, 결정 D-120~D-123.
-- 순수 규칙: Logic/{Detection,DetectionUiState}. 서버 창구: DetectionService, 클라이언트: DetectionController.
-- 사양: "어떤 괴수든 감지 범위 안에 인간이 들어오면 그 인간(차량에 타고 있으면 차량 전체)에 빨간 테두리(Highlight)가 생기고, 접속 중인 모든 괴수 화면에 보인다. 인간 화면에는 보이지 않는다.
--       어떤 괴수의 감지 범위에도 없게 되면 유지 시간(Config, 임시 3초) 뒤 사라진다. 벽 너머로도 보인다(Config 토글). 반사판 개조 차량은 감지 거리 배율이 적용된다.
--       Roblox의 동시 Highlight 표시 한도(약 31개)를 넘으면 각 괴수 기준 가까운 순으로 우선 표시한다."
-- 전부 임시값이다(플레이 테스트하며 조정).

return {
	-- 서버 감지 계산(Heartbeat 한 곳의 누적기) 간격
	TickInterval = 0.25, -- 임시값 (초): 괴수 최대 10 × 인간 최대 약 90 = 쌍 900 개를 이 간격마다 거리 비교한다(부하는 13단계에서 getCounters 로 측정)
	-- 전송: 감지 집합이 바뀌었을 때 이 간격 이상 띄워서 보낸다(바뀐 것이 모이면 한 번에)
	SendInterval = 0.25, -- 임시값 (초)
	-- 바뀐 것이 없어도 감지 대상이 있으면 이 간격으로 전체를 다시 보낸다. 이유: Instance 참조는 그 클라이언트에 스트리밍되지 않은 대상이면 nil 로 도착하는데,
	-- 대상이 나중에 스트리밍되어 들어와도 클라이언트가 알 방법이 없다 → 주기적 재전송으로 늦게 들어온 대상에도 Highlight 가 붙게 한다.
	ResendInterval = 2, -- 임시값 (초)

	-- 사양: 어떤 괴수의 범위에도 없게 된 뒤 유지 시간. 마지막으로 범위 안에 있던 시각부터 Linger 가 지나는 순간(>=) 사라진다
	Linger = 3, -- 임시값 (초): 사양 "임시 3초"
	-- 사양: 벽 너머로도 보인다(Config 토글). true = Highlight.DepthMode AlwaysOnTop, false = Occluded
	SeeThroughWalls = true, -- 임시값(불리언)

	-- 대상(차량 또는 캐릭터)의 감지 거리 배율 Attr.DetectionScale 을 이 범위로 자른다(숫자가 아니거나 NaN 이면 1). 반사판 개조(10단계)가 1 미만 값을 설정한다.
	-- 1 보다 큰 배율은 받지 않는다(어떤 개조도 감지를 더 쉽게 만들지 않는다). 0 에 가까우면 사실상 안 보이는 차량이 되므로 하한을 둔다.
	ScaleMin = 0.1, -- 임시값
	ScaleMax = 1, -- 임시값

	-- 클라이언트 Highlight(DetectionController)
	HardLimit = 31, -- 고정값(Roblox 문서): 동시에 화면에 그려지는 Highlight 한도. MaxHighlights 가 이 값을 넘으면 설정 오류(detectflight_config.spec 가 검사)
	MaxHighlights = 31, -- 임시값 (개): 한도를 넘으면 각 괴수 기준 가까운 순으로만 만든다. 한도보다 작게 줄일 수는 있다
	ClientRefreshInterval = 0.5, -- 임시값 (초): 가까운 순 재계산·Highlight 생성/삭제 간격(매 프레임 아님). 새 감지 메시지가 오면 즉시 한 번 더 계산한다
	Nameplate = { Width = 120, Height = 16, TextSize = 12, Offset = 1.4 }, -- 임시값 (px, studs)
	Highlight = {
		FillColor = { 255, 40, 40 }, -- 임시값 (RGB 0~255): 빨강
		OutlineColor = { 255, 0, 0 }, -- 임시값 (RGB 0~255): 빨강
		FillTransparency = 0.75, -- 임시값 (0~1): 몸 안쪽은 옅게
		OutlineTransparency = 0, -- 임시값 (0~1): 테두리는 선명하게
	},
}
