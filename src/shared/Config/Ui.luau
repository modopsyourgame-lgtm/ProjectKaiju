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

	-- 2a단계: 포인트 HUD + 상점 열기 버튼 + 상점 패널 (docs/stages/stage-2a.md §3.12).
	-- 배치 원칙(겹침 방지): 위쪽 가운데는 1단계 '진영 변경'+카운트다운이 쓰고, 우상단은 Roblox 기본 플레이어 목록, 좌상단은 메뉴·채팅,
	-- 모바일 좌하단은 이동 스틱·우하단은 점프, 아래 가운데는 핫바다 → 포인트 HUD 와 상점 버튼은 **왼쪽 가운데**(세로 위치 비율 HudAnchorY)에
	-- 위아래로 쌓고, 상점 패널은 화면 가운데에 연다. 모든 ScreenGui 는 ResetOnSpawn=false, ScreenInsets=CoreUISafeInsets, UIScale(Config.Platform) 적용.
	PointsHud = {
		DisplayOrder = 40, -- 임시값: ScreenGui.DisplayOrder
		Size = { 190, 48 }, -- 임시값 (px): 포인트 알약 크기
		Margin = 12, -- 임시값 (px): 화면 왼쪽 가장자리 여백
		AnchorY = 0.42, -- 임시값 (화면 높이 비율): 포인트 알약의 세로 위치(좌상단 채팅보다 아래, 좌하단 이동 스틱보다 위)
		TextSize = 24, -- 임시값
		BackgroundTransparency = 0.35, -- 임시값 (0~1)
		CornerRadius = 10, -- 임시값 (px)
		BackgroundColor = { 24, 26, 32 }, -- 임시값
		TextColor = { 255, 226, 120 }, -- 임시값
	},

	Shop = {
		DisplayOrder = 45, -- 임시값: ScreenGui.DisplayOrder (포인트 HUD 40 보다 위, 진영 선택 화면 50 보다 아래: 모달 뒤로 가서 진영 패널·막 위로 열기 버튼이 뚫고 나오지 않는다)
		OpenButtonSize = { 190, 64 }, -- 임시값 (px): '상점' 열기 버튼(포인트 알약 바로 아래, 터치로 누르기 충분한 크기)
		OpenButtonGap = 10, -- 임시값 (px): 포인트 알약과 열기 버튼 사이 간격
		PanelWidth = 620, -- 임시값 (px): 상점 패널 너비(화면보다 크면 화면 너비에 맞춘다)
		PanelMaxHeightScale = 0.85, -- 임시값 (화면 높이 비율): 패널 최대 높이. 넘으면 안쪽이 스크롤한다
		Padding = 14, -- 임시값 (px): 패널 안쪽·행 사이 여백
		TitleHeight = 56, -- 임시값 (px)
		HeaderHeight = 40, -- 임시값 (px): '상품' / '괴수 업그레이드' 구역 제목 줄
		RowHeight = 100, -- 임시값 (px): 상품 행(터치 친화적)
		UpgradeRowHeight = 72, -- 임시값 (px): 업그레이드 행
		BuyButtonSize = { 150, 64 }, -- 임시값 (px): 행 오른쪽 구매/강화 버튼
		MessageHeight = 36, -- 임시값 (px): 결과 메시지 줄
		MessageClearSeconds = 3, -- 임시값 (초): 결과 메시지를 지우는 시간
		CornerRadius = 10, -- 임시값 (px)
		TitleTextSize = 30, -- 임시값
		HeaderTextSize = 24, -- 임시값
		NameTextSize = 26, -- 임시값: 상품 이름
		DescTextSize = 20, -- 임시값: 설명·가격·레벨·메시지
		ButtonTextSize = 24, -- 임시값
		BackdropTransparency = 0.35, -- 임시값 (0~1)
		ScrollBarThickness = 8, -- 임시값 (px)
		PanelColor = { 24, 26, 32 }, -- 임시값
		RowColor = { 40, 44, 54 }, -- 임시값
		ButtonColor = { 46, 96, 150 }, -- 임시값: 누를 수 있는 구매 버튼
		ButtonDisabledColor = { 52, 54, 60 }, -- 임시값: 보유 중·포인트 부족·잠김
		TextColor = { 240, 240, 240 }, -- 임시값
		TextDisabledColor = { 130, 130, 135 }, -- 임시값
		PriceColor = { 255, 226, 120 }, -- 임시값
		WaitForChildTimeout = 10, -- 임시값 (초): PlayerGui 등 WaitForChild 대기 한도
		ProfileRetrySeconds = 2, -- 임시값 (초): 프로필 보기 조회 실패(서버 미로드) 뒤 재시도 간격(서버 호출 제한 1/초보다 길게)
	},

	-- 2b단계: 클랜 열기 버튼 + 클랜 패널 (docs/stages/stage-2b.md §3.8).
	-- 배치: '클랜' 열기 버튼은 2a 상점 버튼 바로 아래에 쌓는다(왼쪽 가운데). 세로 위치(px, UiScale 적용 전) =
	--   화면높이 × PointsHud.AnchorY + PointsHud.Size[2] + Shop.OpenButtonGap + Shop.OpenButtonSize[2] + Clan.OpenButtonGap
	-- 가로는 PointsHud.Margin. 패널은 화면 가운데(막 포함, 바깥을 누르면 닫힘), 화면보다 크면 스크롤. 최종 점검은 12단계.
	Clan = {
		DisplayOrder = 46, -- 임시값: 패널·막 ScreenGui.DisplayOrder (상점 45 보다 위, 진영 선택 화면 50 보다 아래: 클랜 패널이 열리면 막이 상점 열기 버튼을 덮는다)
		OpenButtonDisplayOrder = 44, -- 임시값: '클랜' 열기 버튼 전용 ScreenGui.DisplayOrder (포인트 HUD 40 보다 위, 상점 45 보다 아래: 상점 모달이 열리면 그 막 뒤로 가서 열기 버튼이 뚫고 나오지 않는다)
		OpenButtonSize = { 190, 64 }, -- 임시값 (px): '클랜' 열기 버튼(터치 친화적)
		OpenButtonGap = 10, -- 임시값 (px): 상점 버튼과 이 버튼 사이 간격
		PanelWidth = 640, -- 임시값 (px): 패널 너비(화면보다 크면 화면 너비에 맞춘다)
		PanelMaxHeightScale = 0.88, -- 임시값 (화면 높이 비율): 패널 최대 높이. 넘으면 안쪽이 스크롤한다
		Padding = 14, -- 임시값 (px): 패널 안쪽·행 사이 여백
		TitleHeight = 56, -- 임시값 (px)
		TabHeight = 64, -- 임시값 (px): 진영 탭(터치 친화적)
		HeaderHeight = 40, -- 임시값 (px): 구역 제목 줄
		RowHeight = 84, -- 임시값 (px): 클랜 목록·채널 행
		ButtonSize = { 150, 64 }, -- 임시값 (px): 가입·탈퇴·삭제·만들기·추가 버튼(터치로 누르기 충분한 크기)
		InputHeight = 64, -- 임시값 (px): 이름 입력 칸 높이
		MessageHeight = 36, -- 임시값 (px): 결과 메시지 줄
		MessageClearSeconds = 3, -- 임시값 (초): 결과 메시지를 지우는 시간
		ConfirmSeconds = 4, -- 임시값 (초): 클랜 삭제 확인 단계를 유지하는 시간(지나면 원래 버튼으로 돌아간다)
		CornerRadius = 10, -- 임시값 (px)
		TitleTextSize = 30, -- 임시값
		HeaderTextSize = 24, -- 임시값
		NameTextSize = 26, -- 임시값
		DescTextSize = 20, -- 임시값
		ButtonTextSize = 24, -- 임시값
		BackdropTransparency = 0.35, -- 임시값 (0~1)
		ScrollBarThickness = 8, -- 임시값 (px)
		PanelColor = { 24, 26, 32 }, -- 임시값
		RowColor = { 40, 44, 54 }, -- 임시값
		TabColor = { 52, 58, 72 }, -- 임시값
		TabSelectedColor = { 46, 96, 150 }, -- 임시값
		TabCurrentOutlineColor = { 255, 226, 120 }, -- 임시값: 현재 진영 탭 강조
		TabOutlineThickness = 3, -- 임시값 (px): 현재 진영 탭 외곽선 굵기
		ButtonColor = { 46, 96, 150 }, -- 임시값
		ButtonDangerColor = { 150, 60, 52 }, -- 임시값: 탈퇴·삭제
		ButtonDisabledColor = { 52, 54, 60 }, -- 임시값
		InputColor = { 30, 33, 41 }, -- 임시값
		TextColor = { 240, 240, 240 }, -- 임시값
		TextDisabledColor = { 130, 130, 135 }, -- 임시값
		OwnerColor = { 255, 226, 120 }, -- 임시값: 클랜장 표시
		WaitForChildTimeout = 10, -- 임시값 (초): PlayerGui 등 WaitForChild 대기 한도
		StateRetrySeconds = 2, -- 임시값 (초): 클랜 상태 조회 실패(서버 미로드) 뒤 재시도 간격(서버 호출 제한 1/초보다 길게)
	},

	-- 3b단계: 맵 생성 중 문구('맵 생성 중… n%'). docs/stages/stage-3b.md §3.9. 배치(겹침 방지): 아래 가운데, 핫바 위. 모바일 좌하단 이동 스틱·우하단 점프 영역(TouchSideFraction)은 비운다.
	-- 위쪽 가운데는 1단계 '진영 변경'+카운트다운, 왼쪽 가운데는 포인트·상점·클랜 버튼, 우상단·좌상단은 Roblox 기본 UI 가 쓴다.
	-- DisplayOrder 가 진영 선택 패널(50)보다 커서 패널이 열려 있어도 보인다(패널은 가운데, 이 문구는 아래라 거의 겹치지 않는다).
	MapLoading = {
		DisplayOrder = 51, -- 임시값: ScreenGui.DisplayOrder (진영 선택 50 위)
		PillSize = { 300, 40 }, -- 임시값 (px): 문구 알약 기본 크기(좁은 화면에서는 폭이 줄고 글자는 TextScaled). 낮게 둔 이유: 휴대폰 가로(667x375)에서 상점·클랜 버튼 아래에 들어가야 한다
		AnchorY = 0.89, -- 임시값 (화면 높이 비율): 알약 세로 중심(화면 아래쪽. 0.84 에서는 휴대폰 가로에서 상점·클랜 버튼과 겹쳐 올렸다. 데스크톱 핫바와의 간격은 사용자가 확인)
		TouchSideFraction = 0.2, -- 임시값 (화면 너비 비율): 양쪽 가장자리에서 비우는 폭(모바일 이동 스틱·점프 버튼 영역). 알약 최대 폭 = 화면 너비 × (1 - 2 × 이 값)
		TextSize = 26, -- 임시값
		BackgroundTransparency = 0.35, -- 임시값 (0~1)
		CornerRadius = 10, -- 임시값 (px)
		BackgroundColor = { 24, 26, 32 }, -- 임시값
		TextColor = { 240, 240, 240 }, -- 임시값
		FailedTextColor = { 255, 180, 120 }, -- 임시값: 실패 안내 문구 색
		FailedShowSeconds = 6, -- 임시값 (초): 실패 안내를 보여 주는 시간(지나면 사라진다)
		ReadyHideDelay = 0, -- 임시값 (초): 준비 완료 뒤 문구를 숨기기까지의 지연
		WaitForChildTimeout = 10, -- 임시값 (초): PlayerGui 등 WaitForChild 대기 한도
	},
}
