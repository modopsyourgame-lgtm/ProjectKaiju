--!strict
-- [Config 섹션: Quality] 12단계 품질 설정 UI·컨트롤러(Logic/QualityUiState·Ui/QualitySettingsView·Controllers/QualityController) 수치. 프리셋 값 자체는 Config.Platform.Quality.
-- 화면 수치는 UIScale 적용 전 px. 설정 버튼은 항상 보이는 작은 버튼(크기·자리는 Config.Ui.Settings + MapLoadingState.otherHudRects)이고, 누르면 가운데 모달에서 프리셋(Low/Medium/High)을 고른다.

return {
	DisplayOrder = 52, -- 임시값: 설정 패널·막 ScreenGui.DisplayOrder (무전 패널 51 위, 진영 선택 50 위)
	ButtonDisplayOrder = 43, -- 임시값: 설정 버튼 ScreenGui.DisplayOrder (다른 열기 버튼과 같은 층)
	PanelWidth = 420, -- 임시값 (px): 패널 너비(화면보다 크면 화면 너비에 맞춘다)
	Padding = 10, -- 임시값 (px)
	TitleHeight = 56, -- 임시값 (px)
	RowHeight = 72, -- 임시값 (px): 프리셋 한 줄(터치 친화적)
	RowMinHeight = 44, -- 임시값 (px): 낮은 화면에서 이 높이까지 줄이면 행 간격을 먼저 줄인다
	RowGap = 10, -- 임시값 (px)
	CloseButtonSize = { 140, 56 }, -- 임시값 (px)
	HintHeight = 40, -- 임시값 (px): 패널 아래 안내 문구 줄
	RowHintMinHeight = 60, -- 임시값 (px): 줄 높이가 이 값 이상일 때만 줄 안에 설명(Hint)을 보인다(낮은 가로 화면에서는 줄이 줄어든다)
	BackdropTransparency = 0.35, -- 임시값 (0~1)
	ButtonTransparency = 0.25, -- 임시값 (0~1)
	CornerRadius = 10, -- 임시값 (px)
	TitleTextSize = 30, -- 임시값
	RowTextSize = 24, -- 임시값
	HintTextSize = 18, -- 임시값
	ButtonTextSize = 22, -- 임시값
	PanelColor = { 24, 26, 32 }, -- 임시값
	RowColor = { 52, 58, 72 }, -- 임시값
	RowSelectedColor = { 46, 96, 150 }, -- 임시값
	ButtonColor = { 46, 96, 150 }, -- 임시값
	TextColor = { 240, 240, 240 }, -- 임시값
	TextDimColor = { 150, 150, 155 }, -- 임시값
	-- 컨트롤러
	ApplyRetrySeconds = 1, -- 임시값 (초): Lighting·Terrain 값 적용이 실패(pcall 오류)했을 때 다시 시도하는 간격
	ApplyRetryAttempts = 5, -- 임시값 (회): 재시도 횟수 상한(넘으면 경고 로그 한 번 남기고 포기)
	WaitForChildTimeout = 10, -- 임시값 (초): PlayerGui 등 WaitForChild 대기 한도
}
