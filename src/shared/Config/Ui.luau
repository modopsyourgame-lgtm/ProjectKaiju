--!strict
-- [Config 섹션: Ui] UI 크기·색 등 화면 수치(픽셀 단위, UiScale 적용 전). 단계별 UI 가 섹션을 추가해 쓴다.
-- 모바일은 Config.Platform.Mobile.UiScale 배율을 UIScale 로 곱한다. 터치 대상은 충분히 크게(높이 100px 이상) 둔다.

return {
	FactionSelect = {
		DisplayOrder = 50, -- 임시값: ScreenGui.DisplayOrder
		PanelWidth = 560, -- 임시값 (px): 진영 선택 패널 너비
		ButtonHeight = 110, -- 임시값 (px): 진영 버튼 높이(터치 친화적으로 크게)
		ButtonSpacing = 14, -- 임시값 (px): 버튼 사이·패널 안쪽 여백, '진영 변경' 버튼과 그 아래 카운트다운 사이 간격
		TitleHeight = 56, -- 임시값 (px)
		MessageHeight = 36, -- 임시값 (px): 선택 결과 메시지 줄 높이
		ChangeButtonSize = { 170, 56 }, -- 임시값 (px): 위쪽 가운데 '진영 변경' 버튼(우상단은 Roblox 기본 플레이어 목록이 가린다)
		ChangeButtonMargin = 14, -- 임시값 (px): 화면 가장자리와의 간격. 카운트다운 알약의 최대 폭 = 화면 너비 - 2 × 이 값
		CountdownTextSize = 34, -- 임시값: 부활/전환 카운트다운 글자 크기
		MessageClearSeconds = 3, -- 임시값 (초): 선택 결과 메시지를 지우는 시간
		PanelColor = { 24, 26, 32 }, -- 임시값
		ButtonColor = { 52, 58, 72 }, -- 임시값
		ButtonDisabledColor = { 36, 38, 44 }, -- 임시값
		ButtonCurrentColor = { 46, 96, 150 }, -- 임시값
		TextColor = { 240, 240, 240 }, -- 임시값
		TextDisabledColor = { 130, 130, 135 }, -- 임시값

		-- 시각 보조 수치(게임플레이와 무관). 코드(Ui/FactionSelectView)에는 같은 숫자를 두지 않는다.
		CornerRadius = 10, -- 임시값 (px): 패널·버튼 모서리 둥글기
		TitleTextSize = 30, -- 임시값: 패널 제목 글자 크기
		LabelTextSize = 28, -- 임시값: 진영 이름 · 인원 'n/상한' 글자 크기
		DescTextSize = 20, -- 임시값: 진영 설명 · 힌트 · 경고 · 결과 메시지 글자 크기
		ButtonTextSize = 24, -- 임시값: '진영 변경' · '닫기' 버튼 글자 크기
		BackdropTransparency = 0.35, -- 임시값: 패널 뒤 어두운 막 · 카운트다운 배경의 투명도(0~1)
		ScrollBarThickness = 8, -- 임시값 (px): 패널이 화면보다 길 때 나타나는 스크롤바 굵기
		RowExtra = 6, -- 임시값 (px): 글자 높이에 더하는 줄 여유(글자가 줄 상자 위아래에 붙지 않게)

		-- 진영 버튼 안의 가로 배분(버튼 너비에 대한 비율). 왼쪽(이름·설명)과 오른쪽(인원·힌트)이 겹치지 않도록
		-- ColumnNameWidth + ColumnCountWidth = 1, ColumnDescWidth + ColumnHintWidth < 1 을 지킨다(stage1_consistency.spec 가 검사).
		ColumnNameWidth = 0.6, -- 임시값: 진영 이름 칸
		ColumnCountWidth = 0.4, -- 임시값: 인원 'n/상한' 칸
		ColumnDescWidth = 0.62, -- 임시값: 한 줄 설명 칸
		ColumnHintWidth = 0.36, -- 임시값: 현재 진영 / 가득 참 힌트 칸

		-- 클라이언트 기술 수치
		WaitForChildTimeout = 10, -- 임시값 (초): PlayerGui 등 WaitForChild 대기 한도
		StateRetrySeconds = 2, -- 임시값 (초): 인원 집계 조회 실패 뒤 재시도 간격(서버 호출 제한 1/초보다 길게)
	},
}
