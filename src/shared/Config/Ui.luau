--!strict
-- [Config 섹션: Ui] UI 크기·색 등 화면 수치(픽셀 단위, UiScale 적용 전). 단계별 UI 가 섹션을 추가해 쓴다.
-- 모바일은 Config.Platform.Mobile.UiScale 배율을 UIScale 로 곱한다. 터치 대상은 충분히 크게(높이 100px 이상) 둔다.

return {
	Boarding = {
		TouchButtonSize = { 104, 44 }, -- 임시값 (px)
		PcButtonSize = { 152, 52 }, -- 임시값 (px)
		ButtonMargin = 4, -- 임시값 (px)
		ScanStep = 4, -- 임시값 (px)
		PreferredAnchorTouch = { 0.5, 0.7 }, -- 임시값
		PreferredAnchorPc = { 0.5, 0.7 }, -- 임시값
		DisplayOrder = 25, -- 임시값
		TextSize = 13, -- 임시값
		Background = { 35, 42, 52 }, -- 임시값
		Foreground = { 255, 255, 255 }, -- 임시값
	},
	RadarCompass = {
		Width = 276, -- 임시값
		MinWidth = 42, -- 임시값: 중앙의 남은 폭이 작을 때 다음 줄로 이동
		Margin = 8, -- 임시값
		Height = 27, -- 임시값
		BearingHeight = 11, -- 임시값
		WarningHeight = 16, -- 임시값
		CoordinateHeight = 16, -- 임시값
		CoordinateTextSize = 12, -- 임시값
		TickTextSize = 12, -- 임시값
		Gap = 1, -- 임시값
		IconWidth = 24, -- 임시값
	}, -- 임시값 (px)
	FactionSelect = {
		DisplayOrder = 50, -- 임시값: ScreenGui.DisplayOrder
		PanelWidth = 560, -- 임시값 (px): 진영 선택 패널 너비
		ButtonHeight = 110, -- 임시값 (px): 진영 버튼 높이(터치 친화적으로 크게)
		ButtonSpacing = 8, -- 임시값 (px): 버튼 사이·패널 안쪽 여백, 카운트다운과 위쪽 가운데 열기 버튼 줄 사이 간격(12단계: 14 → 8)
		ChangeButtonGap = 4, -- 임시값 (px): 왼쪽 아래 열에서 '진영 변경' 버튼과 그 아래 포인트 알약 사이 간격(12단계)
		TitleHeight = 56, -- 임시값 (px)
		MessageHeight = 36, -- 임시값 (px): 선택 결과 메시지 줄 높이
		Compact = {
			MaxScreenHeight = 450, -- 임시값 (px): 안전 영역의 배율 적용 전 높이가 이하면 축소 배치
			ButtonHeight = 48, -- 임시값 (px): 터치 영역을 유지하면서 진영 셋을 한 화면에 표시
			ButtonSpacing = 4, -- 임시값 (px): 항목 간격과 패널 안쪽 여백
			TitleHeight = 28, -- 임시값 (px)
			MessageHeight = 22, -- 임시값 (px): 선택 결과가 있을 때만 표시
			TitleTextSize = 20, -- 임시값
			LabelTextSize = 18, -- 임시값
			DescTextSize = 14, -- 임시값
			RowExtra = 2, -- 임시값 (px): 글자 줄 여유
		},
		ChangeButtonSize = { 112, 44 }, -- 임시값 (px): 위쪽 가운데 '진영 변경' 버튼(우상단은 Roblox 기본 플레이어 목록이 가린다). 12단계: 작은 화면(휴대폰)에 다 들어가게 줄임(터치 최소 크기 Config.Hud.MinButtonPx 는 배율 곱해 충족)
		ChangeButtonMargin = 8, -- 임시값 (px): 화면 가장자리와의 간격(안전 영역 안쪽 기준). 카운트다운 알약의 폭은 화면 너비 - 2 × 이 값 을 넘지 못한다
		CountdownTextSize = 26, -- 임시값: 부활/전환 카운트다운 글자 크기
		CountdownMaxWidth = 192, -- 임시값 (px): 카운트다운 알약의 최대 폭(넘치는 문구는 줄바꿈). 좁게 둔 이유: 가로 휴대폰에서 왼쪽 아래 버튼 열과 가로 범위가 겹치지 않게
		CountdownLines = 2, -- 임시값 (줄): 카운트다운 알약의 높이를 잡는 줄 수(CountdownMaxWidth 때문에 긴 문구는 두 줄이 된다). 위쪽 가운데 열기 버튼 줄 아래에 놓인다(MapLoadingState.otherHudRects)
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
		Size = { 112, 32 }, -- 임시값 (px): 포인트 알약 크기(글자가 길면 오른쪽으로 자란다 — 자란 부분은 겹침 검사 밖)
		Margin = 8, -- 임시값 (px): 화면 왼쪽 가장자리 여백
		AnchorY = 1, -- 임시값 (0~1): 왼쪽 열(포인트·상점·클랜·설정)의 세로 위치 = AnchorY × (화면 높이 - 열 높이 - 아래 여백). 12단계: 1 = 아래 가장자리에 붙인다(좁은 세로 휴대폰에서 위쪽 가운데 열기 버튼 열과 세로로 갈라야 하고, 낮은 가로 휴대폰에서는 화면 안에 다 들어가야 해서). MapLoadingState.coreStack
		TextSize = 16, -- 임시값
		BackgroundTransparency = 0.35, -- 임시값 (0~1)
		CornerRadius = 10, -- 임시값 (px)
		BackgroundColor = { 24, 26, 32 }, -- 임시값
		TextColor = { 255, 226, 120 }, -- 임시값
	},

	Shop = {
		DisplayOrder = 45, -- 임시값: ScreenGui.DisplayOrder (포인트 HUD 40 보다 위, 진영 선택 화면 50 보다 아래: 모달 뒤로 가서 진영 패널·막 위로 열기 버튼이 뚫고 나오지 않는다)
		ModalDisplayOrder = 52, -- 임시값: 열린 장비 창은 진영 변경과 다른 HUD 위에 그린다
		OpenButtonSize = { 112, 44 }, -- 임시값 (px): '상점' 열기 버튼(포인트 알약 바로 아래, 12단계: 작은 화면에 들어가게 줄임)
		OpenButtonGap = 4, -- 임시값 (px): 포인트 알약과 열기 버튼 사이 간격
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
	-- 배치: '클랜' 열기 버튼은 2a 상점 버튼 바로 아래에 쌓는다(12단계: 왼쪽 아래 열 — 진영 변경 → 포인트 → 상점 → 클랜 → 설정). 세로 위치(px, UiScale 적용 전) =
	--   PointsHud.AnchorY × (화면 높이 - 열 높이 - 아래 여백) + (열 맨 위에서 클랜 칸까지의 거리). MapLoadingState.coreStack
	-- 가로는 PointsHud.Margin. 패널은 화면 가운데(막 포함, 바깥을 누르면 닫힘), 화면보다 크면 스크롤. 최종 점검은 12단계.
	Clan = {
		DisplayOrder = 46, -- 임시값: 패널·막 ScreenGui.DisplayOrder (상점 45 보다 위, 진영 선택 화면 50 보다 아래: 클랜 패널이 열리면 막이 상점 열기 버튼을 덮는다)
		OpenButtonDisplayOrder = 44, -- 임시값: '클랜' 열기 버튼 전용 ScreenGui.DisplayOrder (포인트 HUD 40 보다 위, 상점 45 보다 아래: 상점 모달이 열리면 그 막 뒤로 가서 열기 버튼이 뚫고 나오지 않는다)
		OpenButtonSize = { 112, 44 }, -- 임시값 (px): '클랜' 열기 버튼(12단계: 작은 화면에 들어가게 줄임)
		OpenButtonGap = 4, -- 임시값 (px): 상점 버튼과 이 버튼 사이 간격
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

	-- 12단계: '설정'(그래픽 품질) 열기 버튼. Core 묶음(왼쪽 아래 열: 진영 변경·포인트·상점·클랜 버튼)의 마지막 칸 — 자리는 MapLoadingState.otherHudRects 의 SettingsButton 이 정한다.
	-- 규칙(D-306 의 hud-layout 구현 기록): 왼쪽 아래 열은 클랜 버튼 아래 OpenButtonGap 간격에 설정 버튼을 쌓는다(열 전체가 아래 가장자리에 붙는다 — MapLoadingState.coreStack). 터치 무전 버튼은 그 오른쪽 같은 줄(RadioSlot).
	-- 패널·버튼 ScreenGui 수치는 Config.Quality.
	Settings = {
		OpenButtonSize = { 64, 44 }, -- 임시값 (px): 설정 열기 버튼(터치·PC 공통, 높이 44 이상)
		OpenButtonGap = 4, -- 임시값 (px): 클랜 버튼과 이 버튼 사이 간격
	},

	-- 3b단계: 맵 생성 중 문구('맵 생성 중… n%'). docs/stages/stage-3b.md §3.9. 배치(겹침 방지): 아래 가운데, 핫바 위. 모바일 좌하단 이동 스틱·우하단 점프 영역(TouchSideFraction)은 비운다.
	-- 위쪽 가운데는 1단계 '진영 변경'+카운트다운, 왼쪽 가운데는 포인트·상점·클랜 버튼, 우상단·좌상단은 Roblox 기본 UI 가 쓴다.
	-- DisplayOrder 가 진영 선택 패널(50)보다 커서 패널이 열려 있어도 보인다(패널은 가운데, 이 문구는 아래라 거의 겹치지 않는다).
	MapLoading = {
		DisplayOrder = 51, -- 임시값: ScreenGui.DisplayOrder (진영 선택 50 위)
		PillSize = { 300, 40 }, -- 임시값 (px): 문구 알약 기본 크기(좁은 화면에서는 폭이 줄고 글자는 TextScaled). 낮게 둔 이유: 휴대폰 가로(667x375)에서 상점·클랜 버튼 아래에 들어가야 한다
		AnchorY = 0.89, -- 임시값 (화면 높이 비율): 알약 세로 중심(화면 아래쪽. 0.84 에서는 휴대폰 가로에서 상점·클랜 버튼과 겹쳐 올렸다. 데스크톱 핫바와의 간격은 사용자가 확인)
		TouchSideFraction = 0.26, -- 임시값 (화면 너비 비율): 양쪽 가장자리에서 비우는 폭(모바일 이동 스틱·점프 버튼 영역. 12단계: 0.2 → 0.26 — 왼쪽 아래 열의 설정 버튼과 세로 폰에서 안 겹치게). 알약 최대 폭 = 화면 너비 × (1 - 2 × 이 값)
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

	-- 4단계: 전투 HUD(조준선·히트 마커·탄약/무기 이름·슬롯 바·재장전 진행·모바일 발사/재장전/교체 버튼). docs/stages/stage-4.md §3.5·§4.
	-- 배치 원칙(겹침 방지, 최종 점검은 12단계): 위쪽 가운데 = 1단계 '진영 변경'+카운트다운, 왼쪽 가운데 = 2단계 포인트·상점·클랜 버튼, 좌상단 채팅·우상단 플레이어 목록·
	-- 좌하단 이동 스틱·우하단 점프 버튼 = Roblox 기본 UI(아래 *Reserve 는 그 영역의 **추정치**다 — 실제 크기는 공식 문서에 없어서 보수적으로 잡고 겹침 시험이 쓴다).
	-- 3b '맵 생성 중' 알약과 1단계 진영 선택 패널이 보이는 동안에는 캐릭터가 없어서(스폰 게이트·선택 전) 전투 HUD 가 숨겨지므로 둘과의 겹침은 시험하지 않는다.
	-- 값은 combat-client 가 겹침 시험(여러 화면 크기)을 통과하도록 자기 구역 값만 조정할 수 있다(키 추가·삭제는 요청). 모든 ScreenGui 는 ResetOnSpawn=false, UIScale(Config.Platform) 적용.
	Combat = {
		DisplayOrder = 42, -- 임시값: ScreenGui.DisplayOrder (포인트 HUD 40 위, 상점 45·클랜 패널 46·진영 선택 50 아래: 모달이 열리면 전투 HUD 가 그 뒤로 간다)
		-- 조준선(화면 가운데). 벌어짐은 현재 퍼짐(도) × CrosshairPixelsPerDegree px.
		CrosshairArm = 12, -- 임시값 (px): 조준선 한 팔의 길이
		CrosshairThickness = 2, -- 임시값 (px)
		CrosshairGap = 5, -- 임시값 (px): 퍼짐 0 일 때 가운데 빈 틈 반지름
		CrosshairPixelsPerDegree = 6, -- 임시값 (px/도)
		CrosshairMaxGap = 60, -- 임시값 (px): 벌어짐 상한
		CrosshairColor = { 255, 255, 255 }, -- 임시값
		-- 히트 마커(조준선 위 X 모양)
		HitMarkerSize = 30, -- 임시값 (px)
		HitMarkerThickness = 3, -- 임시값 (px)
		HitMarkerColor = { 255, 255, 255 }, -- 임시값
		HeadMarkerColor = { 255, 200, 60 }, -- 임시값
		KillMarkerColor = { 255, 70, 60 }, -- 임시값
		-- 탄약·무기 이름 패널
		AmmoPanelSize = { 130, 44 }, -- 임시값 (px). 12단계: 작은 화면에 들어가게 줄임
		AmmoPanelMargin = 20, -- 임시값 (px): PC 에서 오른쪽·아래쪽 가장자리 여백
		SlotButtonSize = { 44, 44 }, -- 임시값 (px): 슬롯 바 한 칸(탭하면 그 슬롯 장착). 12단계: 줄임(터치 최소 44px 를 배율 곱해 충족)
		SlotGap = 4, -- 임시값 (px)
		SlotBarBottomMargin = 24, -- 임시값 (px): PC 에서 슬롯 바(아래 가운데)의 아래쪽 여백
		ReloadBarSize = { 160, 8 }, -- 임시값 (px): 조준선 아래 재장전 진행 막대
		ReloadBarOffsetY = 24, -- 임시값 (px): 화면 가운데에서 막대 중심까지 아래쪽 거리(12단계: 48 → 24, 조준선 바로 아래)
		LowAmmoFraction = 0.25, -- 임시값 (비율): 탄창이 이 비율 이하이면 탄약 글자를 경고 색으로
		-- 모바일 터치 버튼(발사는 누르고 있으면 연사). 높이 100px 이상(터치 친화적).
		TouchFireSize = { 72, 72 }, -- 임시값 (px). 12단계: 작은 화면에 들어가게 줄임(터치 전용 — 화면에서 짧은 변 × 배율 ≥ Config.Hud.MinButtonPx)
		TouchReloadSize = { 48, 48 }, -- 임시값 (px)
		TouchSwitchSize = { 48, 48 }, -- 임시값 (px)
		TouchMargin = 12, -- 임시값 (px): 화면 가장자리 여백
		TouchGap = 8, -- 임시값 (px): 버튼 사이 간격
		-- Roblox 기본 UI 가 쓰는 영역의 추정치(겹침 시험용, 실제 화면 크기는 사용자가 확인)
		JumpReserve = { 120, 120 }, -- 임시값 (px): 우하단 점프 버튼 영역(12단계: 130 → 120)
		ThumbstickReserve = { 140, 140 }, -- 임시값 (px): 좌하단 이동 스틱 영역(12단계: 230 → 140. DynamicThumbstick 은 터치한 곳에 나타나므로 배치 엔진의 회피용 추정치일 뿐 겹침 검사 대상이 아니다)
		PlayerListReserve = { 200, 140 }, -- 임시값 (px): 우상단 플레이어 목록 영역
		ChatReserve = { 330, 190 }, -- 임시값 (px): 좌상단 메뉴·채팅 영역
		-- 시각
		PanelColor = { 24, 26, 32 }, -- 임시값
		PanelTransparency = 0.35, -- 임시값 (0~1)
		SlotColor = { 52, 58, 72 }, -- 임시값
		SlotSelectedColor = { 46, 96, 150 }, -- 임시값
		SlotEmptyColor = { 36, 38, 44 }, -- 임시값
		TouchButtonColor = { 52, 58, 72 }, -- 임시값
		TouchFireColor = { 150, 60, 52 }, -- 임시값
		TouchButtonTransparency = 0.25, -- 임시값 (0~1)
		TouchButtonDisabledTransparency = 0.6, -- 임시값 (0~1)
		TextColor = { 240, 240, 240 }, -- 임시값
		LowAmmoColor = { 255, 120, 90 }, -- 임시값
		ReloadBarColor = { 255, 226, 120 }, -- 임시값
		CornerRadius = 10, -- 임시값 (px)
		AmmoTextSize = 30, -- 임시값
		NameTextSize = 20, -- 임시값
		SlotTextSize = 22, -- 임시값
		TouchTextSize = 22, -- 임시값
	},

	-- 5a단계: 괴수 선택 창 + '괴수 선택' 열기 버튼 + 공격 HUD. docs/stages/stage-5a.md §4·§3.9.
	-- 배치 원칙(최종은 12단계): 선택 창은 화면 가운데 모달(진영 선택 50 과 같은 높이 대, 상점·클랜 모달과 같은 방식), '괴수 선택' 열기 버튼은 위쪽 가운데(1단계 '진영 변경'+카운트다운 바로 아래),
	-- 공격 버튼(모바일)은 오른쪽 아래 점프 버튼 근처(괴수에게는 4단계 전투 HUD 가 숨겨져 같은 자리를 쓴다). 모든 ScreenGui 는 ResetOnSpawn=false, UIScale(Config.Platform) 적용.
	MonsterSelect = {
		DisplayOrder = 47, -- 임시값: 선택 창·막 ScreenGui.DisplayOrder (클랜 46 위, 진영 선택 50 아래)
		OpenButtonDisplayOrder = 43, -- 임시값: 열기 버튼 전용 ScreenGui.DisplayOrder (전투 HUD 42 위, 상점 열기 45 아래: 상점 모달 뒤로 간다)
		OpenButtonSize = { 170, 44 }, -- 임시값 (px): 위쪽 가운데 '괴수 선택' 버튼(12단계: 줄임)
		OpenButtonGap = 8, -- 임시값 (px): (12단계: 위치 계산에 쓰이지 않는다 — 열기 버튼은 위쪽 가운데 맨 윗줄에 놓인다. 키는 호환용)
		PanelWidth = 640, -- 임시값 (px): 창 너비(화면보다 크면 화면 너비에 맞춘다)
		PanelMaxHeightScale = 0.88, -- 임시값 (화면 높이 비율): 창 최대 높이. 넘으면 안쪽이 스크롤한다
		Padding = 14, -- 임시값 (px)
		TitleHeight = 56, -- 임시값 (px)
		CountdownHeight = 36, -- 임시값 (px): 카운트다운·안내 줄
		CardHeight = 104, -- 임시값 (px): 괴수 카드(터치 친화적)
		CardGap = 10, -- 임시값 (px)
		ConfirmButtonSize = { 220, 64 }, -- 임시값 (px): 확인 버튼
		CloseButtonSize = { 140, 64 }, -- 임시값 (px): 닫기 버튼
		MessageHeight = 36, -- 임시값 (px): 결과 메시지 줄
		MessageClearSeconds = 3, -- 임시값 (초)
		CornerRadius = 10, -- 임시값 (px)
		TitleTextSize = 30, -- 임시값
		NameTextSize = 26, -- 임시값
		DescTextSize = 20, -- 임시값
		ButtonTextSize = 24, -- 임시값
		BackdropTransparency = 0.35, -- 임시값 (0~1)
		ScrollBarThickness = 8, -- 임시값 (px)
		PanelColor = { 24, 26, 32 }, -- 임시값
		CardColor = { 40, 44, 54 }, -- 임시값
		CardPendingColor = { 46, 96, 150 }, -- 임시값: 선택 중(확인 전) 카드
		CardCurrentOutlineColor = { 255, 226, 120 }, -- 임시값: 서버가 확정한 현재 선택 외곽선
		CardOutlineThickness = 3, -- 임시값 (px)
		CardLockedColor = { 36, 38, 44 }, -- 임시값
		ButtonColor = { 46, 96, 150 }, -- 임시값
		ButtonDisabledColor = { 52, 54, 60 }, -- 임시값
		TextColor = { 240, 240, 240 }, -- 임시값
		TextDisabledColor = { 130, 130, 135 }, -- 임시값
		WaitForChildTimeout = 10, -- 임시값 (초): PlayerGui 등 WaitForChild 대기 한도
		StateRetrySeconds = 2, -- 임시값 (초): 상태 조회 실패 뒤 재시도 간격(서버 호출 제한 1/초보다 길게)
	},

	MonsterHud = {
		AbilityButtonSize = { 78, 48 }, -- 임시값 (px)
		DisplayOrder = 41, -- 임시값: ScreenGui.DisplayOrder (포인트 HUD 40 위, 전투 HUD 42 아래)
		AttackButtonSize = { 72, 72 }, -- 임시값 (px): 모바일 공격 버튼(12단계: 140 → 96)
		TouchMargin = 12, -- 임시값 (px): 화면 가장자리 여백
		TouchGap = 8, -- 임시값 (px): 점프 영역과 버튼 사이 간격
		CooldownBarSize = { 160, 8 }, -- 임시값 (px): 조준선 없이 화면 가운데 아래에 놓는 쿨다운 막대
		CooldownBarOffsetY = 24, -- 임시값 (px): 화면 가운데에서 막대 중심까지 아래쪽 거리(12단계: 80 → 24)
		WarningSize = { 240, 36 }, -- 임시값 (px): 물 밖 경고 알약(12단계: 360x44 → 240x36)
		WarningAnchorY = 0.2, -- 임시값 (화면 높이 비율): 경고 알약 세로 위치의 최소 기준(알약 중심). 위쪽 가운데 '진영 변경'·카운트다운·'괴수 선택' 버튼과 겹치면 그 아래로 밀린다
		WarningGap = 8, -- 임시값 (px): 경고 알약을 위쪽 가운데 버튼 아래로 밀 때 두는 간격
		WarningTextSize = 22, -- 임시값
		WarningColor = { 255, 180, 120 }, -- 임시값
		AttackFxLifetime = 0.25, -- 임시값 (초): 공격 이펙트(회색 반투명 부채꼴 평면) 수명
		AttackFxColor = { 255, 220, 120 }, -- 임시값
		AttackFxTransparency = 0.5, -- 임시값 (0~1)
		AttackFxThickness = 0.5, -- 임시값 (studs): 부채꼴 평면 두께
		AttackFxMaxLive = 8, -- 임시값 (개): 동시에 살려 두는 이펙트 수 상한
		AttackFxMaxDistance = 600, -- 임시값 (studs): 이 거리 밖의 타인 공격은 이펙트를 만들지 않는다
		PanelColor = { 24, 26, 32 }, -- 임시값
		PanelTransparency = 0.35, -- 임시값 (0~1)
		TouchButtonColor = { 150, 60, 52 }, -- 임시값
		TouchButtonTransparency = 0.25, -- 임시값 (0~1)
		TouchButtonDisabledTransparency = 0.6, -- 임시값 (0~1)
		CooldownBarColor = { 255, 226, 120 }, -- 임시값
		TextColor = { 240, 240, 240 }, -- 임시값
		TouchTextSize = 24, -- 임시값
		CornerRadius = 10, -- 임시값 (px)
		WaitForChildTimeout = 10, -- 임시값 (초)
	},

	-- 5b단계: 항공형 비행 HUD(비행/착륙 버튼·상승/하강 버튼(터치)·'비행 중 · 고도' 알약·PC 키 안내). docs/stages/stage-5b.md §3.5·§4.
	-- 배치 원칙(최종은 12단계): 터치 버튼 3개(비행/착륙·상승·하강)는 오른쪽 아래 점프 영역(JumpReserve) 위쪽에 놓되 공격 버튼(5a MonsterHud)·이동 스틱 영역·왼쪽 가운데 포인트/상점/클랜·위쪽 가운데 진영 변경/카운트다운/'괴수 선택'과 겹치지 않게
	-- 격자 탐색으로 자리를 찾는다(Logic/FlightHudState.layout). 상태 알약은 화면 가운데 아래(5a 쿨다운 막대 바로 아래)다. 모든 ScreenGui 는 ResetOnSpawn=false, UIScale(Config.Platform) 적용.
	FlightHud = {
		DisplayOrder = 41, -- 임시값: ScreenGui.DisplayOrder (5a 괴수 HUD 와 같은 층: 포인트 HUD 40 위, 전투 HUD 42 아래. 두 HUD 의 버튼 자리는 겹치지 않게 배치한다)
		ToggleButtonSize = { 56, 56 }, -- 임시값 (px): 비행/착륙 전환 버튼(터치 전용. 12단계: 120 → 56)
		UpDownButtonSize = { 48, 48 }, -- 임시값 (px): 상승·하강 버튼(터치, 누르는 동안. 12단계: 110 → 72)
		TouchMargin = 12, -- 임시값 (px): 화면 가장자리 여백
		TouchGap = 8, -- 임시값 (px): 버튼 사이·점프 영역과의 간격
		StatusSize = { 220, 36 }, -- 임시값 (px): '비행 중 · 고도' 알약·PC 키 안내 알약(좁은 화면에서는 너비를 화면에 맞춘다. 12단계: 300x44 → 220x36)
		StatusOffsetY = -60, -- 임시값 (px): 화면 가운데에서 알약 중심까지 세로 거리(음수 = 위쪽. 12단계: +112 → -60 — 아래쪽 왼쪽 열을 피해 가운데 위쪽에 둔다)
		StatusTextSize = 22, -- 임시값
		HintTextSize = 18, -- 임시값
		PanelColor = { 24, 26, 32 }, -- 임시값
		PanelTransparency = 0.35, -- 임시값 (0~1)
		TouchButtonColor = { 52, 58, 72 }, -- 임시값
		TouchToggleColor = { 46, 96, 150 }, -- 임시값: 비행/착륙 버튼
		TouchButtonTransparency = 0.25, -- 임시값 (0~1)
		TouchButtonDisabledTransparency = 0.6, -- 임시값 (0~1): 전환 쿨다운 중
		TextColor = { 240, 240, 240 }, -- 임시값
		TouchTextSize = 24, -- 임시값
		CornerRadius = 10, -- 임시값 (px)
		WaitForChildTimeout = 10, -- 임시값 (초)
	},

	-- 6a단계 차량: 소환 창 + '차량 소환' 열기 버튼 + 운전 HUD (docs/stages/stage-6a.md §4·§3.5). Logic/VehicleUiState 가 배치를 계산한다.
	-- 배치 원칙(최종은 12단계): '차량 소환' 열기 버튼은 군대 진영에서만 보이고 괴수 선택 버튼과 같은 자리(위쪽 가운데, '진영 변경'+카운트다운 바로 아래 — 괴수 선택 버튼은 괴수에게만 보여 겹치지 않는다),
	-- 소환 창은 화면 가운데 모달(MonsterSelect 와 같은 층, 군대·괴수 진영이 동시에 열 일이 없다), 운전 HUD 는 탑승 중에만: 상태 알약(역할·속도·내구도)은 화면 아래 가운데(PC 핫바 위·5b 비행 알약과 같은 높이대는 괴수 전용이라 겹치지 않음),
	-- 하차 버튼(터치)은 오른쪽 아래 점프 영역 위. 탑승 중에는 4단계 전투 HUD 가 숨는다. 모든 ScreenGui 는 ResetOnSpawn=false, UIScale(Config.Platform) 적용.
	VehicleSummon = {
		DisplayOrder = 47, -- 임시값: 소환 창·막 ScreenGui.DisplayOrder (클랜 46 위, 진영 선택 50 아래)
		OpenButtonDisplayOrder = 43, -- 임시값: 열기 버튼 전용 ScreenGui.DisplayOrder (전투 HUD 42 위, 상점 열기 45 아래)
		OpenButtonSize = { 170, 44 }, -- 임시값 (px): 위쪽 가운데 '차량 소환' 버튼(12단계: 줄임)
		CompactOpenHeight = 285, -- 임시값 (px): 낮은 가로 안전 영역에서 보조 버튼을 첫 줄에 놓는다
		OpenButtonGap = 8, -- 임시값 (px): (12단계: 위치 계산에 쓰이지 않는다 — 열기 버튼은 위쪽 가운데 맨 윗줄에 놓인다. 키는 호환용)
		PanelWidth = 560, -- 임시값 (px): 창 너비(화면보다 크면 화면 너비에 맞춘다)
		PanelMaxHeightScale = 0.88, -- 임시값 (화면 높이 비율): 창 최대 높이. 넘으면 안쪽이 스크롤한다
		Padding = 14, -- 임시값 (px)
		TitleHeight = 56, -- 임시값 (px)
		MessageHeight = 36, -- 임시값 (px): 소환 결과 메시지 줄
		RowHeight = 96, -- 임시값 (px): 차량 한 줄(터치 친화적)
		RowGap = 10, -- 임시값 (px)
		SummonButtonSize = { 150, 64 }, -- 임시값 (px): 줄 오른쪽 '소환' 버튼
		CloseButtonSize = { 140, 64 }, -- 임시값 (px): 닫기 버튼
		ScrollBarThickness = 8, -- 임시값 (px)
		PanelColor = { 24, 26, 32 }, -- 임시값
		RowColor = { 52, 58, 72 }, -- 임시값
		RowDisabledColor = { 36, 38, 44 }, -- 임시값
		ButtonColor = { 46, 96, 150 }, -- 임시값
		ButtonDisabledColor = { 60, 62, 70 }, -- 임시값
		TextColor = { 240, 240, 240 }, -- 임시값
		TextDisabledColor = { 130, 130, 135 }, -- 임시값
		ErrorTextColor = { 235, 110, 100 }, -- 임시값: 소환 실패 메시지 글자색
		BackdropTransparency = 0.35, -- 임시값 (0~1)
		TitleTextSize = 30, -- 임시값
		NameTextSize = 26, -- 임시값
		DescTextSize = 20, -- 임시값
		ButtonTextSize = 24, -- 임시값
		CornerRadius = 10, -- 임시값 (px)
		WaitForChildTimeout = 10, -- 임시값 (초)
	},
	VehicleHud = {
		DisplayOrder = 41, -- 임시값: ScreenGui.DisplayOrder (포인트 HUD 40 위, 전투 HUD 42 아래. 탑승 중에는 전투 HUD 가 숨는다)
		StatusSize = { 150, 40 }, -- 임시값 (px): 상태 알약(역할·속도·내구도 막대). 좁은 화면에서는 너비를 화면에 맞춘다(12단계: 320x76 → 150x40)
		StatusBottomMargin = 24, -- 임시값 (px): 화면 아래 가장자리에서 알약 아랫면까지(PC 핫바·모바일 아래쪽 컨트롤 위. 12단계: 150 → 24)
		HealthBarSize = { 280, 8 }, -- 임시값 (px): 알약 안 내구도 막대(너비는 알약에 맞춘다)
		ExitButtonSize = { 52, 52 }, -- 임시값 (px): 터치 하차 버튼(터치 전용. 12단계: 110 → 48)
		TouchMargin = 12, -- 임시값 (px): 화면 가장자리 여백
		TouchGap = 8, -- 임시값 (px): 하차 버튼과 점프 영역 사이 간격
		HintTextSize = 18, -- 임시값: PC 하차 안내('[Space] 하차')
		StatusTextSize = 22, -- 임시값
		RoleTextSize = 18, -- 임시값
		TouchTextSize = 24, -- 임시값
		PanelColor = { 24, 26, 32 }, -- 임시값
		PanelTransparency = 0.35, -- 임시값 (0~1)
		TouchButtonColor = { 150, 60, 52 }, -- 임시값
		TouchButtonTransparency = 0.25, -- 임시값 (0~1)
		HealthColor = { 90, 200, 110 }, -- 임시값
		HealthLowColor = { 220, 80, 70 }, -- 임시값
		HealthLowFraction = 0.25, -- 임시값 (0~1): 이 비율 이하면 내구도 막대가 HealthLowColor
		TextColor = { 240, 240, 240 }, -- 임시값
		CornerRadius = 10, -- 임시값 (px)
		WaitForChildTimeout = 10, -- 임시값 (초)
	},

	-- 6b단계 차량 무기 HUD(운전석 탑승 중 + 무기 있는 차량일 때만): 조준선·무기 이름·탄약·재장전 막대·PC 안내·터치 발사/재장전 버튼. docs/stages/stage-6b.md §3.3·§4. Logic/VehicleWeaponHudState 가 배치를 계산한다.
	-- 4단계 전투 HUD(42)는 탑승 중 숨겨지고(6a) 이 HUD 가 같은 층(42)을 쓴다 — 둘이 동시에 보이지 않으므로 서로 가리지 않는다. 6a 운전 HUD(41)·열기 버튼(43)과는 자리가 겹치지 않게 배치한다(avoid).
	-- 배치 원칙(최종은 12단계): 조준선·재장전 막대는 화면 가운데, PC 탄약 패널은 오른쪽 아래(6a 상태 알약은 아래 가운데라 y 로 분리), 터치 발사 버튼은 점프 영역 왼쪽, 터치 재장전 버튼은 발사 버튼 위.
	-- 모든 ScreenGui 는 ResetOnSpawn=false, UIScale(Config.Platform) 적용. 점프·이동 스틱·플레이어 목록·채팅 추정 영역은 Config.Ui.Combat 의 *Reserve 를 그대로 읽는다(중복 정의하지 않는다).
	VehicleWeaponHud = {
		BombMarkerColor = { 255, 192, 80 }, -- 임시값
		BombMarkerEdge = 54, -- 임시값 (px): 화면 밖 착탄점의 가장자리 안내 여백
		BombMarkerSize = 28, -- 임시값 (px)
		BombMarkerStroke = 2, -- 임시값 (px)
		BombMarkerTextSize = 14, -- 임시값 (px)
		DisplayOrder = 42, -- 임시값: ScreenGui.DisplayOrder (6a 운전 HUD 41 위, 열기 버튼 43 아래. 탑승 중에는 4단계 전투 HUD 가 숨는다)
		CrosshairArm = 14, -- 임시값 (px): 조준선 한 팔의 길이
		CrosshairThickness = 2, -- 임시값 (px)
		CrosshairGap = 6, -- 임시값 (px): 퍼짐 0 일 때 가운데 빈 틈 반지름
		CrosshairPixelsPerDegree = 8, -- 임시값 (px/도): 현재 퍼짐(도) × 이 값 만큼 벌어짐
		CrosshairMaxGap = 60, -- 임시값 (px): 벌어짐 상한
		CrosshairColor = { 255, 255, 255 }, -- 임시값
		CrosshairLimitColor = { 255, 120, 90 }, -- 임시값: 조준 방향이 포탑 한계에 걸려 잘렸을 때 색
		AmmoPanelSize = { 100, 40 }, -- 임시값 (px): 무기 이름 + 탄약 + 재장전 문구 패널(12단계: 220x84 → 120x40)
		AmmoPanelMargin = 20, -- 임시값 (px): PC 에서 오른쪽·아래쪽 가장자리 여백
		ReloadBarSize = { 160, 8 }, -- 임시값 (px): 조준선 아래 재장전 진행 막대
		ReloadBarOffsetY = 24, -- 임시값 (px): 화면 가운데에서 막대 중심까지 아래쪽 거리(12단계: 48 → 24, 조준선 바로 아래)
		LimitLabelOffset = { 24, -11 }, -- 임시값 (px): 조준선 중심에서 '포탑 한계' 문구까지 { 오른쪽, 아래쪽 } 거리
		LimitLabelSize = { 100, 22 }, -- 임시값 (px)
		LowAmmoFraction = 0.25, -- 임시값 (비율): 탄창이 이 비율 이하이면 탄약 글자를 경고 색으로
		HintSize = { 300, 28 }, -- 임시값 (px): PC 안내 알약 크기(탄약 패널 바로 위)
		HintGap = 6, -- 임시값 (px): 탄약 패널과 안내 알약 사이 간격
		TouchFireSize = { 56, 56 }, -- 임시값 (px): 터치 발사 버튼(터치 전용. 12단계: 130 → 64)
		TouchReloadSize = { 52, 52 }, -- 임시값 (px): 터치 재장전 버튼(터치 전용. 12단계: 100 → 48)
		TouchMargin = 16, -- 임시값 (px): 화면 가장자리 여백
		TouchGap = 12, -- 임시값 (px): 버튼 사이·점프 영역과의 간격
		PanelColor = { 24, 26, 32 }, -- 임시값
		PanelTransparency = 0.35, -- 임시값 (0~1)
		TouchButtonColor = { 52, 58, 72 }, -- 임시값
		TouchFireColor = { 150, 60, 52 }, -- 임시값
		TouchButtonTransparency = 0.25, -- 임시값 (0~1)
		TouchButtonDisabledTransparency = 0.6, -- 임시값 (0~1): 재장전 중·탄약 없음일 때
		TextColor = { 240, 240, 240 }, -- 임시값
		LowAmmoColor = { 255, 120, 90 }, -- 임시값
		ReloadBarColor = { 255, 226, 120 }, -- 임시값
		NameTextSize = 20, -- 임시값
		AmmoTextSize = 30, -- 임시값
		SubTextSize = 18, -- 임시값: 재장전 중·탄약 없음·한계 문구
		HintTextSize = 16, -- 임시값
		TouchTextSize = 22, -- 임시값
		CornerRadius = 10, -- 임시값 (px)
		WaitForChildTimeout = 10, -- 임시값 (초)
	},

	-- 6c단계 항공 HUD(항공기 운전석 탑승 중에만): 고도·대기 속도 알약, 상태·고도 경고, PC 조종 안내, 터치 상승/하강·무기 전환 버튼. docs/stages/stage-6c.md §3.4, Logic/AircraftHudState.
	-- 6a 운전 HUD(41)·6b 무기 HUD(42)와 같이 보이므로 배치는 그 두 HUD 의 결과 영역과 점프·이동 스틱 영역을 피한다(AircraftHudState.layout 의 avoid). 좁은 폰 화면의 겹침 허용치는 12단계에서 0.
	-- 모든 ScreenGui 는 ResetOnSpawn=false, UIScale(Config.Platform) 적용. 터치 버튼은 100px 이상(Active = true).
	HelicopterStick = {
		Diameters = { 100, 88, 72, 60, 52 }, -- 임시값 (px): 좁은 화면에서 순서대로 축소
		ScanStep = 4, -- 임시값 (px)
		ButtonMargin = 4, -- 임시값 (px)
		PreferredAnchorTouch = { 0.3, 0.75 }, -- 임시값
	},
	AircraftHud = {
		HelicopterStickDiameter = 100, -- 임시값 (px)
		HelicopterStickMargin = 6, -- 임시값 (px)
		DisplayOrder = 42, -- 임시값: ScreenGui.DisplayOrder (6a 운전 HUD 41 이상, 열기 버튼 43 미만 — 6b 무기 HUD 와 같은 층, 탑승 중에는 4단계 전투 HUD 가 숨는다)
		StatusSize = { 130, 28 }, -- 임시값 (px): 고도·속도 알약(좁은 화면에서는 너비를 화면에 맞춘다. 12단계: 300x44 → 150x28)
		StatusOffsetY = -150, -- 임시값 (px): 화면 가운데에서 알약 중심까지 세로 거리(음수 = 위쪽. 6b 조준선·재장전 막대 위)
		StateSize = { 130, 22 }, -- 임시값 (px): '지상/비행 중'·'고도 한계' 상태 알약(상태 알약 아래)
		HintSize = { 580, 60 }, -- 임시값 (px): PC 조종 안내 세 줄
		HintOffsetY = 24, -- 임시값 (px): 화면 위쪽 가장자리에서 PC 안내 알약 윗면까지
		UpDownButtonSize = { 44, 44 }, -- 임시값 (px): 터치 상승·하강(기수 올림·내림) 버튼(누르는 동안, 터치 전용. 12단계: 110 → 44)
		SwitchButtonSize = { 44, 44 }, -- 임시값 (px): 터치 무기 전환 버튼(터치 전용. 12단계: 110 → 44)
		TouchMargin = 12, -- 임시값 (px): 화면 가장자리 여백
		TouchGap = 6, -- 임시값 (px): 버튼 사이·점프 영역과의 간격
		MenuReserve = { 150, 56 }, -- 임시값 (px, 너비·높이): 화면 왼쪽 위 모서리 Roblox 메뉴·채팅 아이콘 자리(CoreGui 가 위에 그려 눌리지 않는다 — 터치 버튼은 이 영역을 반드시 피한다)
		MenuReserveRight = { 150, 36 }, -- 임시값 (px, 너비·높이): 화면 오른쪽 위 모서리 Roblox 플레이어 목록 아이콘 줄(12단계. Config.Hud.TopCornerWidthPx 와 같은 폭, 안전 영역 inset 이상의 높이)
		StatusTextSize = 22, -- 임시값
		StateTextSize = 18, -- 임시값
		HintTextSize = 16, -- 임시값
		TouchTextSize = 22, -- 임시값
		PanelColor = { 24, 26, 32 }, -- 임시값
		PanelTransparency = 0.35, -- 임시값 (0~1)
		TouchButtonColor = { 52, 58, 72 }, -- 임시값
		TouchSwitchColor = { 46, 96, 150 }, -- 임시값: 무기 전환 버튼
		TouchButtonTransparency = 0.25, -- 임시값 (0~1)
		TextColor = { 240, 240, 240 }, -- 임시값
		WarnColor = { 255, 120, 90 }, -- 임시값: 고도 한계 경고 글자
		CornerRadius = 10, -- 임시값 (px)
		WaitForChildTimeout = 10, -- 임시값 (초)
	},

	-- 7a단계 함선 HUD(Logic/ShipHudState·Ui/ShipHudView). 무기 전환 터치 버튼 하나와 PC 조종 안내 알약 하나뿐이다(속도·내구도·하차·항행 불가 경고는 6a 운전 HUD).
	ShipHud = {
		DisplayOrder = 42, -- 임시값: ScreenGui.DisplayOrder (6a 운전 HUD 41 이상, 열기 버튼 43 미만 — 6b 무기 HUD·6c 항공 HUD 와 같은 층. 항공 HUD 와 함선 HUD 는 동시에 보이지 않는다)
		SwitchButtonSize = { 44, 44 }, -- 임시값 (px): 터치 무기 전환 버튼(터치 전용. 12단계: 110 → 44)
		HintSize = { 520, 28 }, -- 임시값 (px): PC 조종 안내 알약(좁은 화면에서는 너비를 화면에 맞춘다)
		HintOffsetY = 24, -- 임시값 (px): 화면 위쪽 가장자리에서 PC 안내 알약 윗면까지
		TouchMargin = 12, -- 임시값 (px): 화면 가장자리 여백
		TouchGap = 8, -- 임시값 (px): 버튼과 점프 영역 사이 간격
		MenuReserve = { 150, 56 }, -- 임시값 (px, 너비·높이): 화면 왼쪽 위 모서리 Roblox 메뉴·채팅 아이콘 자리(터치 버튼은 이 영역을 반드시 피한다)
		HintTextSize = 16, -- 임시값
		TouchTextSize = 22, -- 임시값
		PanelColor = { 24, 26, 32 }, -- 임시값
		PanelTransparency = 0.35, -- 임시값 (0~1)
		TouchSwitchColor = { 46, 96, 150 }, -- 임시값: 무기 전환 버튼
		TouchButtonTransparency = 0.25, -- 임시값 (0~1)
		TextColor = { 240, 240, 240 }, -- 임시값
		CornerRadius = 10, -- 임시값 (px)
		WaitForChildTimeout = 10, -- 임시값 (초)
	},

	-- 7b단계 스폰 위치 선택(Logic/SpawnChoiceUiState·Ui/SpawnChoiceView). 군인에게만 보이는 위쪽 가운데 작은 열기 버튼('스폰 위치: 기지')과 눌렀을 때 뜨는 가운데 목록(기지 + 항모 줄들). 6a 차량 소환 창(VehicleSummon)과 같은 모양·같은 배치 계산 방식.
	-- 열기 버튼은 '차량 소환' 열기 버튼(VehicleUiState.openButtonRect) 바로 아래다(차량 버튼이 안 보이는 사망 중에도 자리는 그대로 — 버튼이 옮겨 다니지 않게). 터치 버튼·줄은 모두 높이 44px 이상.
	SpawnChoice = {
		DisplayOrder = 48, -- 임시값: 선택 창·막 ScreenGui.DisplayOrder (차량 소환 창 47 위, 진영 선택 50 아래)
		OpenButtonDisplayOrder = 43, -- 임시값: 열기 버튼 전용 ScreenGui.DisplayOrder (차량 소환 열기 버튼과 같은 층. 위치가 달라 겹치지 않는다)
		OpenButtonSize = { 190, 44 }, -- 임시값 (px): 위쪽 가운데 '스폰 위치: …' 버튼(높이 44 이상. 12단계: 줄임)
		OpenButtonGap = 8, -- 임시값 (px): 차량 소환 열기 버튼 아랫면과 이 버튼 사이 간격
		PanelWidth = 520, -- 임시값 (px): 창 너비(화면보다 크면 화면 너비에 맞춘다)
		PanelMaxHeightScale = 0.88, -- 임시값 (화면 높이 비율): 창 최대 높이. 넘으면 안쪽이 스크롤한다
		Padding = 14, -- 임시값 (px)
		TitleHeight = 56, -- 임시값 (px)
		MessageHeight = 36, -- 임시값 (px): 선택 결과·서버 알림 메시지 줄
		RowHeight = 88, -- 임시값 (px): 줄 하나(터치 친화적)
		RowGap = 10, -- 임시값 (px)
		SelectButtonSize = { 140, 56 }, -- 임시값 (px): 줄 오른쪽 '선택' 버튼(높이 44 이상)
		CloseButtonSize = { 140, 56 }, -- 임시값 (px): 닫기 버튼
		ScrollBarThickness = 8, -- 임시값 (px)
		PanelColor = { 24, 26, 32 }, -- 임시값
		RowColor = { 52, 58, 72 }, -- 임시값
		RowSelectedColor = { 46, 96, 150 }, -- 임시값: 지금 선택한 줄
		ButtonColor = { 46, 96, 150 }, -- 임시값
		ButtonDisabledColor = { 60, 62, 70 }, -- 임시값
		TextColor = { 240, 240, 240 }, -- 임시값
		TextDisabledColor = { 130, 130, 135 }, -- 임시값
		ErrorTextColor = { 235, 110, 100 }, -- 임시값: 선택 실패 메시지 글자색
		BackdropTransparency = 0.35, -- 임시값 (0~1)
		TitleTextSize = 30, -- 임시값
		NameTextSize = 24, -- 임시값
		DescTextSize = 18, -- 임시값
		ButtonTextSize = 22, -- 임시값
		CornerRadius = 10, -- 임시값 (px)
		WaitForChildTimeout = 10, -- 임시값 (초)
	},

	-- 8단계 기지 반파·재건 알림(Logic/BaseUiState·Ui/BaseToastView). 위쪽 가운데, 7b 스폰 위치 열기 버튼 바로 아래부터 아래로 쌓이는 토스트(눌러서 쓰는 버튼이 아니라 읽기 전용).
	-- 위치는 SpawnChoiceUiState.buttonRect 결과 영역 아래(AnchorGap)가 기본이고, 거기에 줄이 모자라거나 다른 HUD 와 겹치면(모바일 가로·좁은 화면) 빈자리로 옮긴다(BaseUiState.toastRects 의 Avoid·MinWidth). 화면이 좁으면 너비를 화면에 맞춘다.
	BaseToast = {
		DisplayOrder = 49, -- 임시값: ScreenGui.DisplayOrder (스폰 선택 창 48 위, 진영 선택 50 아래: 토스트는 모달 막 위에 보이되 진영 선택 화면은 가리지 않는다)
		Size = { 420, 44 }, -- 임시값 (px): 토스트 한 줄(12단계: 52 → 44)(너비는 화면 너비 - 2 × ScreenMargin 으로 줄어든다)
		AnchorGap = 10, -- 임시값 (px): 스폰 위치 열기 버튼 아랫면과 첫 토스트 사이 간격
		Gap = 6, -- 임시값 (px): 토스트 줄 사이 간격
		ScreenMargin = 8, -- 임시값 (px): 화면 가장자리 여백(좁은 화면에서 너비를 줄이는 기준)
		MinWidth = 100, -- 임시값 (px): 기본 자리(스폰 위치 버튼 아래)에 줄이 모자랄 때 다른 HUD 를 피해 빈자리로 옮기며 너비를 줄이는 하한(글자는 두 줄로 접힌다)
		TextSize = 20, -- 임시값
		HalfDestroyedColor = { 150, 60, 50 }, -- 임시값: 반파 알림 배경
		RebuiltColor = { 46, 110, 70 }, -- 임시값: 재건 알림 배경
		BackgroundTransparency = 0.2, -- 임시값 (0~1)
		TextColor = { 245, 245, 245 }, -- 임시값
		CornerRadius = 10, -- 임시값 (px)
		FadeSeconds = 0.4, -- 임시값 (초): 사라질 때 투명해지는 시간(ToastSeconds 의 끝부분)
		WaitForChildTimeout = 10, -- 임시값 (초)
	},

	-- 10a단계 민간인 차고 창(Logic/FarmUiState·Ui/FarmGarageView). 열기 버튼은 군인의 '차량 소환' 열기 버튼과 같은 자리(Ui.VehicleSummon.OpenButtonSize·OpenButtonGap, VehicleUiState.openButtonRect)를 쓴다 — 군인 전용 버튼과 민간인 전용 버튼이라 동시에 보이지 않으므로 겹침 허용 목록이 늘지 않는다.
	FarmGarage = {
		DisplayOrder = 47, -- 임시값: 창·막 ScreenGui.DisplayOrder (차량 소환 창 47 과 같은 층 — 진영이 달라 동시에 열리지 않는다. 진영 선택 50 아래)
		OpenButtonDisplayOrder = 43, -- 임시값: 열기 버튼 전용 ScreenGui.DisplayOrder (차량 소환 열기 버튼과 같은 층)
		PanelWidth = 560, -- 임시값 (px): 창 너비(화면보다 크면 화면 너비에 맞춘다)
		PanelMaxHeightScale = 0.88, -- 임시값 (화면 높이 비율): 창 최대 높이. 넘으면 안쪽이 스크롤한다
		Padding = 14, -- 임시값 (px)
		TitleHeight = 56, -- 임시값 (px)
		MessageHeight = 36, -- 임시값 (px): 결과 메시지 줄
		HeaderHeight = 36, -- 임시값 (px): '차량'·'파밍한 개조 부품' 구역 제목 줄
		RowHeight = 96, -- 임시값 (px): 차량 한 줄(터치 친화적)
		ModRowHeight = 40, -- 임시값 (px): 부품 한 줄(읽기 전용)
		RowGap = 10, -- 임시값 (px)
		SummonButtonSize = { 150, 64 }, -- 임시값 (px): 줄 오른쪽 '꺼내기' 버튼(높이 44 이상)
		CloseButtonSize = { 140, 64 }, -- 임시값 (px): 닫기 버튼
		ScrollBarThickness = 8, -- 임시값 (px)
		PanelColor = { 24, 26, 32 }, -- 임시값
		RowColor = { 52, 58, 72 }, -- 임시값
		RowDisabledColor = { 36, 38, 44 }, -- 임시값
		ButtonColor = { 46, 96, 150 }, -- 임시값
		ButtonDisabledColor = { 60, 62, 70 }, -- 임시값
		TextColor = { 240, 240, 240 }, -- 임시값
		TextDisabledColor = { 130, 130, 135 }, -- 임시값
		ErrorTextColor = { 235, 110, 100 }, -- 임시값: 실패 메시지 글자색
		BackdropTransparency = 0.35, -- 임시값 (0~1)
		TitleTextSize = 30, -- 임시값
		HeaderTextSize = 22, -- 임시값
		NameTextSize = 26, -- 임시값
		DescTextSize = 20, -- 임시값
		ButtonTextSize = 24, -- 임시값
		CornerRadius = 10, -- 임시값 (px)
		WaitForChildTimeout = 10, -- 임시값 (초)
	},
	-- D-403 민간인 정제소 창(Logic/RefineryUiState·Ui/RefineryView). 정제소를 누르면(ProximityPrompt) 열리는 창(해금 목록·모금·기부·소환·북마크)과 차고 창의 '정제소' 탭(북마크한 정제소별 소환)을 같은 창이 맡는다.
	-- 위치는 화면 가운데 모달(차고 창과 같은 층 — 한 번에 하나만 열린다: 새로 여는 쪽이 이긴다).
	Refinery = {
		DisplayOrder = 47, -- 임시값: 창·막 ScreenGui.DisplayOrder (차고 창 47 과 같은 층)
		PanelWidth = 560, -- 임시값 (px)
		PanelMaxHeightScale = 0.88, -- 임시값 (화면 높이 비율): 창 최대 높이. 넘으면 안쪽이 스크롤한다
		Padding = 14, -- 임시값 (px)
		TitleHeight = 56, -- 임시값 (px)
		TabHeight = 48, -- 임시값 (px): 제목 아래 탭 줄(차고 | 개조 | 정제소) — Config.Ui.ModTab.TabHeight 와 같다
		MessageHeight = 36, -- 임시값 (px): 결과 메시지 줄
		StepsHeight = 52, -- 임시값 (px): 기부 금액 선택 줄(정제소 창)
		HintHeight = 48, -- 임시값 (px): 안내 글자 줄
		HeaderHeight = 36, -- 임시값 (px): 묶음·정제소 구역 제목 줄
		RowHeight = 84, -- 임시값 (px): 차량 한 줄(터치 친화적)
		RowGap = 8, -- 임시값 (px)
		ButtonSize = { 170, 52 }, -- 임시값 (px): 줄 오른쪽 기부·소환 버튼(높이 44 이상)
		StepButtonSize = { 110, 44 }, -- 임시값 (px): 기부 금액 선택 버튼(높이 44 이상)
		BookmarkButtonSize = { 150, 44 }, -- 임시값 (px): 북마크 버튼
		CloseButtonSize = { 140, 64 }, -- 임시값 (px): 닫기 버튼
		ProgressHeight = 8, -- 임시값 (px): 모금 진행 막대 두께
		ScrollBarThickness = 8, -- 임시값 (px)
		PanelColor = { 24, 26, 32 }, -- 임시값
		RowColor = { 52, 58, 72 }, -- 임시값
		RowDisabledColor = { 36, 38, 44 }, -- 임시값
		UnlockedRowColor = { 38, 72, 52 }, -- 임시값: 해금된 줄
		ButtonColor = { 46, 96, 150 }, -- 임시값
		ButtonDisabledColor = { 60, 62, 70 }, -- 임시값
		StepColor = { 52, 58, 72 }, -- 임시값
		StepSelectedColor = { 46, 96, 150 }, -- 임시값
		ProgressColor = { 90, 190, 120 }, -- 임시값
		ProgressBackColor = { 30, 32, 38 }, -- 임시값
		TextColor = { 240, 240, 240 }, -- 임시값
		TextDisabledColor = { 130, 130, 135 }, -- 임시값
		ErrorTextColor = { 235, 110, 100 }, -- 임시값
		BackdropTransparency = 0.35, -- 임시값 (0~1)
		TitleTextSize = 30, -- 임시값
		HeaderTextSize = 22, -- 임시값
		NameTextSize = 24, -- 임시값
		DescTextSize = 18, -- 임시값
		ButtonTextSize = 22, -- 임시값
		CornerRadius = 10, -- 임시값 (px)
		WaitForChildTimeout = 10, -- 임시값 (초)
	},
	-- 10a단계 파밍 토스트(Logic/FarmUiState·Ui/FarmToastView). 위치 규칙은 BaseUiState.toastRects 를 그대로 쓴다(키 Size·AnchorGap·Gap·ScreenMargin·MinWidth 가 BaseToast 와 같아야 한다): 앵커 = 차고 열기 버튼 영역(= VehicleUiState.openButtonRect), 그 아래부터 쌓인다.
	FarmToast = {
		DisplayOrder = 49, -- 임시값: ScreenGui.DisplayOrder (BaseToast 와 같은 층 — 군인용·민간인용이라 동시에 보이지 않는다)
		Size = { 420, 44 }, -- 임시값 (px): 토스트 한 줄(12단계: 52 → 44)(너비는 화면 너비 - 2 x ScreenMargin 으로 줄어든다)
		AnchorGap = 10, -- 임시값 (px): 차고 열기 버튼 아랫면과 첫 토스트 사이 간격
		Gap = 6, -- 임시값 (px): 토스트 줄 사이 간격
		ScreenMargin = 8, -- 임시값 (px)
		MinWidth = 100, -- 임시값 (px): 빈자리 폴백에서 너비를 줄이는 하한
		TextSize = 20, -- 임시값
		GotColor = { 46, 110, 70 }, -- 임시값: 획득(무기·차량·부품) 배경
		EmptyColor = { 80, 80, 88 }, -- 임시값: 이미 비어 있음 배경
		RejectedColor = { 150, 60, 50 }, -- 임시값: 거절 배경
		BackgroundTransparency = 0.2, -- 임시값 (0~1)
		TextColor = { 245, 245, 245 }, -- 임시값
		CornerRadius = 10, -- 임시값 (px)
		FadeSeconds = 0.4, -- 임시값 (초): 사라질 때 투명해지는 시간(ToastSeconds 의 끝부분)
		WaitForChildTimeout = 10, -- 임시값 (초)
	},

	-- 10b단계 건설 메뉴·건설 모드 막대(Logic/BuildUiState, Ui/BuildMenuView). 열기 버튼은 차고 열기 버튼(VehicleUiState.openButtonRect) 바로 아래 — 군인의 '스폰 위치' 버튼(SpawnChoice)과 같은 자리라 민간인에게는 비어 있다(겹침 허용 목록을 늘리지 않는다).
	BuildMenu = {
		DisplayOrder = 47, -- 임시값: 메뉴 창·막 ScreenGui.DisplayOrder (차고 창 47 과 같은 층 — 한 번에 하나만 연다)
		OpenButtonDisplayOrder = 43, -- 임시값: 열기 버튼·건설 모드 막대 전용 ScreenGui.DisplayOrder
		OpenButtonSize = { 170, 44 }, -- 임시값 (px): 열기 버튼(높이 44 이상. 12단계: 줄임)
		OpenButtonGap = 8, -- 임시값 (px): 차고 열기 버튼 아랫면과 이 버튼 사이 간격(SpawnChoice.OpenButtonGap 과 같다)
		PanelWidth = 520, -- 임시값 (px): 창 너비(화면보다 크면 화면 너비에 맞춘다)
		PanelMaxHeightScale = 0.88, -- 임시값 (화면 높이 비율): 창 최대 높이
		Padding = 14, -- 임시값 (px)
		TitleHeight = 56, -- 임시값 (px)
		MessageHeight = 36, -- 임시값 (px): 결과 메시지 줄
		RowHeight = 100, -- 임시값 (px): 종류 한 줄(터치 친화적). D-409: 이름·설명·건설비 세 줄이라 88 → 100
		RowGap = 10, -- 임시값 (px)
		SelectButtonSize = { 150, 56 }, -- 임시값 (px): 줄 오른쪽 '선택' 버튼
		CloseButtonSize = { 140, 56 }, -- 임시값 (px): 닫기 버튼
		ScrollBarThickness = 8, -- 임시값 (px)
		-- 건설 모드 막대(설치·회전·철거·취소 버튼. PC 도 같은 버튼을 보인다): 화면 아래 가운데 한 줄
		ModeBarButtonSize = { 60, 44 }, -- 임시값 (px): 막대 버튼 하나(높이 44 이상. 12단계: 88x56 → 60x44)
		ModeBarGap = 6, -- 임시값 (px): 막대 버튼 사이 간격
		ModeBarBottomMargin = 30, -- 임시값 (px): 막대 아랫면과 화면 아래 사이(낮은 화면용 — 위쪽 띠에 안 들어갈 때. 12단계: 150 → 30. 휴대폰 가로에서 조준선·재장전 막대 아래, 왼쪽 아래 버튼 열과 점프 영역 사이)
		ModeBarBandTop = 164, -- 임시값 (px): 위쪽 띠 규칙(12단계): 막대 위 한 줄의 윗면 y. 위쪽 가운데 열기 버튼 두 줄 아래(PC 162·휴대폰 134)이고 조준선 위. 높은 화면(세로 휴대폰·PC)에서 쓴다
		ModeTextMinWidth = 180, -- 임시값 (px): 막대 위 한 줄의 최소 너비(막대가 세로 한 줄로 놓여 좁을 때 왼쪽으로 넓힌다)
		ModeBarCenterHalf = 20, -- 임시값 (px): 화면 가운데에서 위쪽으로 비워 둘 거리(조준선 팔 끝 17 + 여유). 막대 아랫면이 가운데 - 이 값 위에 들어가야 위쪽 띠를 쓴다
		PanelColor = { 24, 26, 32 }, -- 임시값
		RowColor = { 52, 58, 72 }, -- 임시값
		RowSelectedColor = { 46, 96, 150 }, -- 임시값
		ButtonColor = { 46, 96, 150 }, -- 임시값
		ButtonDisabledColor = { 60, 62, 70 }, -- 임시값
		DemolishColor = { 150, 60, 50 }, -- 임시값: 철거 모드 버튼·고스트 색
		TextColor = { 240, 240, 240 }, -- 임시값
		TextDisabledColor = { 130, 130, 135 }, -- 임시값
		ErrorTextColor = { 235, 110, 100 }, -- 임시값
		PriceColor = { 255, 226, 120 }, -- 임시값: 건설비 줄 글자 색(상점 가격 색 Config.Ui.Shop.PriceColor 와 같다)
		BackdropTransparency = 0.35, -- 임시값 (0~1)
		TitleTextSize = 30, -- 임시값
		NameTextSize = 26, -- 임시값
		DescTextSize = 20, -- 임시값
		ButtonTextSize = 24, -- 임시값
		HintTextSize = 18, -- 임시값
		CornerRadius = 10, -- 임시값 (px)
		GhostValidColor = { 90, 200, 120 }, -- 임시값: 고스트(로컬 반투명 박스) 설치 가능 색
		GhostInvalidColor = { 220, 80, 70 }, -- 임시값: 고스트 설치 불가 색
		GhostTransparency = 0.5, -- 임시값 (0~1)
		WaitForChildTimeout = 10, -- 임시값 (초)
	},
	-- 10b단계 경보 토스트(Logic/BuildUiState). 위치 규칙은 BaseUiState.toastRects 를 그대로 쓴다(키 Size·AnchorGap·Gap·ScreenMargin·MinWidth 가 BaseToast 와 같아야 한다): 앵커 = 건설 열기 버튼 영역, Avoid = 파밍 토스트 줄.
	BuildToast = {
		DisplayOrder = 49, -- 임시값: ScreenGui.DisplayOrder (BaseToast·FarmToast 와 같은 층 — 군인용과는 진영이 달라 동시에 보이지 않고, 파밍 토스트와는 Avoid 로 겹치지 않는다)
		Size = { 420, 44 }, -- 임시값 (px): 토스트 한 줄(12단계: 52 → 44)
		AnchorGap = 10, -- 임시값 (px): 앵커 아랫면과 첫 토스트 사이 간격
		Gap = 6, -- 임시값 (px): 토스트 줄 사이 간격
		ScreenMargin = 8, -- 임시값 (px)
		MinWidth = 100, -- 임시값 (px): 빈자리 폴백에서 너비를 줄이는 하한
		TextSize = 20, -- 임시값
		AlarmColor = { 170, 60, 40 }, -- 임시값: 경보 배경
		BackgroundTransparency = 0.2, -- 임시값 (0~1)
		TextColor = { 245, 245, 245 }, -- 임시값
		CornerRadius = 10, -- 임시값 (px)
		FadeSeconds = 0.4, -- 임시값 (초)
		WaitForChildTimeout = 10, -- 임시값 (초)
	},
	-- 10b단계 차고 창 '개조' 탭(Logic/ModUiState, Ui/FarmGarageView 확장). 창 틀(PanelWidth·Padding·색 등)은 Ui.FarmGarage 를 그대로 쓰고 여기는 탭과 개조 줄·무기 선택 줄의 크기만 둔다.
	ModTab = {
		TabHeight = 48, -- 임시값 (px): 창 제목 아래 탭 줄(차고 | 개조)
		TabButtonSize = { 140, 44 }, -- 임시값 (px): 탭 버튼(터치 친화적, 높이 44 이상)
		TargetHeight = 36, -- 임시값 (px): '대상 차량' 줄
		RowHeight = 96, -- 임시값 (px): 개조 한 줄(이름·설명·출처·상태·설치 버튼)
		OptionRowHeight = 44, -- 임시값 (px): 무기 거치의 무기 선택 줄(높이 44 이상)
		RowGap = 10, -- 임시값 (px)
		InstallButtonSize = { 150, 64 }, -- 임시값 (px): 줄 오른쪽 '설치' 버튼
		InstalledColor = { 46, 110, 70 }, -- 임시값: 설치됨 표시 색
		TabActiveColor = { 46, 96, 150 }, -- 임시값
		TabInactiveColor = { 52, 58, 72 }, -- 임시값
	},

	-- 11단계 무전(Logic/RadioUiState·Ui/RadioButtonView·RadioPanelView). 무전 버튼은 '한 개'다: 짧게 누르면 패널, 길게(Client.TouchHoldSeconds) 누르는 동안 송신(터치·PC 마우스 공통).
	-- 이유: 터치 화면은 이미 빽빽해(360x640·667x375·844x390 에서 56x56 한 개가 들어갈 빈자리만 있다) 버튼을 둘로 나눌 수 없다. 자리는 순수 규칙 RadioUiState.buttonRect 가
	-- 다른 HUD(MapLoadingState.otherHudRects·전투 터치 버튼·차고/스폰 열기 버튼·건설 열기 버튼·점프·이동 스틱 예약 영역)를 피해 격자 탐색으로 고른다(Roblox 기본 채팅·플레이어 목록 예약 영역은 피하지 않는다).
	Radio = {
		DisplayOrder = 51, -- 임시값: 패널·막 ScreenGui.DisplayOrder (진영 선택 50 위 — 무전은 캐릭터가 있을 때만 쓰이므로 진영 선택 패널과 같이 뜨지 않는다. 다른 모달(상점 45·클랜 46·차고/건설 47) 위에 열린다)
		ButtonDisplayOrder = 43, -- 임시값: 무전 버튼 ScreenGui.DisplayOrder (다른 열기 버튼과 같은 층)
		TouchButtonSize = { 44, 44 }, -- 임시값 (px): 터치 화면 무전 버튼(12단계: 왼쪽 아래 열의 설정 버튼 오른쪽 고정 자리 — MapLoadingState.otherHudRects.RadioSlot. 짧은 변 × 배율 ≥ Config.Hud.MinButtonPx)
		PcButtonSize = { 150, 48 }, -- 임시값 (px): PC 무전 버튼(주파수 글자가 들어간다)
		ButtonMargin = 8, -- 임시값 (px): 화면 가장자리·다른 HUD 와의 최소 간격(격자 탐색의 부풀림)
		ScanStep = 8, -- 임시값 (px): 빈자리 탐색 격자 간격
		PreferredAnchorTouch = { 1, 0 }, -- 임시값 (화면 비율 x, y): 터치에서 버튼이 가까이 놓이고 싶은 점(오른쪽 위 — 점프·발사 버튼에서 멀다)
		PreferredAnchorPc = { 1, 0.5 }, -- 임시값 (화면 비율 x, y): PC 에서 가까이 놓이고 싶은 점(오른쪽 가운데)
		PanelWidth = 520, -- 임시값 (px): 패널 너비(화면보다 크면 화면 너비에 맞춘다)
		PanelMaxHeightScale = 0.96, -- 임시값 (안전 영역 높이 비율): 패널 최대 높이(넘으면 안쪽이 스크롤)
		Padding = 8, -- 임시값 (px)
		TitleHeight = 44, -- 임시값 (px): 제목과 닫기 버튼을 같은 줄에 표시
		HeaderHeight = 24, -- 임시값 (px): 구역 제목 줄
		MessageHeight = 26, -- 임시값 (px): 결과 메시지가 있을 때만 표시
		RowHeight = 48, -- 임시값 (px): 클랜 채널·대상·채팅 대상 줄(터치 친화적)
		RowGap = 6, -- 임시값 (px)
		TuneButtonSize = { 48, 44 }, -- 임시값 (px): + / - 버튼
		TuneDisplayHeight = 32, -- 임시값 (px): 주파수 숫자 칸 높이
		InputHeight = 56, -- 임시값 (px): 번호 입력 칸
		ActionButtonSize = { 104, 44 }, -- 임시값 (px): 맞추기·끊기·참가·나가기 버튼(높이 44 이상)
		CloseButtonSize = { 88, 44 }, -- 임시값 (px): 닫기 버튼
		ScrollBarThickness = 8, -- 임시값 (px)
		BackdropTransparency = 0.35, -- 임시값 (0~1)
		CornerRadius = 10, -- 임시값 (px)
		TitleTextSize = 24, -- 임시값
		HeaderTextSize = 18, -- 임시값
		FrequencyTextSize = 24, -- 임시값
		NameTextSize = 20, -- 임시값
		ButtonTextSize = 18, -- 임시값
		HintTextSize = 18, -- 임시값
		ButtonTextSizeTouch = 18, -- 임시값: 56x56 버튼 글자 크기
		PanelColor = { 24, 26, 32 }, -- 임시값
		RowColor = { 52, 58, 72 }, -- 임시값
		RowSelectedColor = { 46, 96, 150 }, -- 임시값
		InputColor = { 30, 33, 41 }, -- 임시값
		ButtonColor = { 46, 96, 150 }, -- 임시값
		ButtonDisabledColor = { 60, 62, 70 }, -- 임시값
		RadioIdleColor = { 52, 58, 72 }, -- 임시값: 무전 버튼 기본 색
		RadioTalkingColor = { 150, 60, 52 }, -- 임시값: 송신 중 색
		RadioNoChannelColor = { 60, 62, 70 }, -- 임시값: 채널이 없을 때(송신 불가) 색
		NoticeRetryAttempts = 5, -- 임시값 (회): 코어 스크립트가 준비되기 전이라 SetCore("SendNotification") 가 실패할 때 총 시도 횟수(RadioController, 11단계 radio-client 가 더한 키)
		NoticeRetrySeconds = 1, -- 임시값 (초): 그 재시도 간격
		ButtonTransparency = 0.25, -- 임시값 (0~1)
		TextColor = { 240, 240, 240 }, -- 임시값
		TextDisabledColor = { 130, 130, 135 }, -- 임시값
		ErrorTextColor = { 235, 110, 100 }, -- 임시값
		WaitForChildTimeout = 10, -- 임시값 (초)
	},
}
