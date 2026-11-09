--!strict
-- [Config 섹션: Strings] 화면에 표시하는 한국어 문자열 모음. 일반 TextLabel 텍스트로 표시해서 Roblox 자동 번역 대상이 되게 한다.
-- %d / %s 는 string.format 자리표시자다. 새 UI 문자열은 코드에 직접 쓰지 말고 여기에 추가한다.

return {
	-- 진영 표시 이름. 키는 Names.Faction.
	Faction = {
		Monster = "괴수",
		Military = "군대",
		Civilian = "민간인",
	},

	-- 진영 한 줄 설명(사양 요약)
	FactionDesc = {
		Monster = "건물을 부수고 인간을 처치한다",
		Military = "기지에서 출격한다. 소총과 무전기 지급",
		Civilian = "맵에서 파밍하고 건설한다",
	},

	FactionSelect = {
		Title = "진영을 선택하세요",
		ChangeButton = "진영 변경",
		Close = "닫기",
		Loading = "불러오는 중...",
		CurrentMarker = "현재 진영",
		FullMarker = "가득 참",
		SwitchWarning = "진영을 바꾸면 파밍 아이템이 사라지고 대기 후 새 진영으로 다시 시작합니다",
	},

	-- 카운트다운. %d = 남은 초(올림)
	Countdown = {
		Respawn = "부활까지 %d초",
		Switching = "진영 전환 중... %d초",
		Joining = "투입 준비 중... %d초",
	},

	-- 진영 선택 결과 메시지. 키는 FactionRules.Code 와 같고, Throttled 는 서버 응답이 없을 때(호출 제한) 클라이언트가 쓴다.
	SelectResult = {
		Ok = "",
		Same = "이미 선택한 진영입니다",
		Full = "인원이 가득 찼습니다",
		Invalid = "선택할 수 없는 진영입니다",
		Throttled = "잠시 후 다시 시도하세요",
	},

	----------------------------------------------------------------------
	-- 2a단계: 데이터 저장 · 포인트 · 상점 (docs/stages/stage-2a.md)
	----------------------------------------------------------------------

	-- 저장 실패 시 Player:Kick 안내문. 키는 DataSession 의 불러오기/저장 실패 코드(Locked, StoreError, ApiDisabled, Fatal, LockLost).
	-- 공식 한도: Kick 메시지는 500바이트(글자 수 아님, 한글은 글자당 3바이트)까지 — 넘으면 기본 문구로 바뀐다(스펙이 검사).
	Data = {
		KickLocked = "다른 서버에서 아직 저장 중입니다. 잠시 후 다시 접속해 주세요.",
		KickStoreError = "데이터를 불러오지 못했습니다. 저장된 정보는 안전합니다. 잠시 후 다시 접속해 주세요.",
		KickApiDisabled = "데이터 저장소에 접근할 수 없습니다. 잠시 후 다시 접속해 주세요.",
		KickFatal = "데이터에 문제가 있어 접속할 수 없습니다. 저장된 정보는 지우지 않았습니다. 운영자에게 문의해 주세요.",
		KickLockLost = "다른 곳에서 같은 계정으로 접속해 연결을 종료합니다.",
	},

	-- 포인트 표시. %s = 천 단위 쉼표가 들어간 숫자 문자열(Logic/ShopUiState.formatThousands)
	Points = {
		Hud = "포인트 %s",
		HudLoading = "포인트 -",
		Price = "%s P",
	},

	Shop = {
		Title = "상점",
		OpenButton = "상점",
		Close = "닫기",
		Loading = "불러오는 중...",
		ItemsHeader = "상품",
		UpgradesHeader = "괴수 업그레이드",
		Buy = "구매",
		Owned = "보유 중",
		MaxLevel = "최대",
		LevelFormat = "Lv %d/%d", -- 현재 레벨 / 최대 레벨
		UpgradeButton = "강화",
		LockedHint = "잠김",
		NotEnoughHint = "포인트 부족",
		-- 구매·업그레이드 결과 메시지. 키는 Logic/Shop.Code 전부 + Throttled(서버 응답 없음, 클라이언트가 쓴다).
		Result = {
			Ok = "완료했습니다",
			NotFound = "존재하지 않는 상품입니다",
			AlreadyOwned = "이미 보유한 상품입니다",
			NotEnough = "포인트가 부족합니다",
			WrongFaction = "현재 진영에서는 살 수 없습니다",
			MaxLevel = "이미 최대 레벨입니다",
			NotLoaded = "데이터를 불러오는 중입니다. 잠시 후 다시 시도하세요",
			NotUnlocked = "먼저 해당 괴수를 구매해야 합니다",
			Invalid = "잘못된 요청입니다",
			Busy = "잠시 후 다시 시도하세요",
			Throttled = "잠시 후 다시 시도하세요",
		},
	},

	-- 상품 표시 이름·설명. 키는 Names.Item 전부. 임시 문구(디자인이 정해지면 교체).
	Items = {
		Bio_Land_T1 = { Name = "생물형 육지 괴수 1단계", Desc = "기본 지급. 균형형" },
		Bio_Sea_T1 = { Name = "생물형 바다 괴수 1단계", Desc = "기본 지급. 물에서 강하다" },
		Bio_Air_T1 = { Name = "생물형 항공 괴수 1단계", Desc = "기본 지급. 속도 위주, 비행 가능" },
		NonBio_Land_T1 = {
			Name = "비생물형 육지 괴수 1단계",
			Desc = "재생이 높고 감지 범위가 매우 넓다",
		},
		NonBio_Sea_T1 = {
			Name = "비생물형 바다 괴수 1단계",
			Desc = "재생이 높고 감지 범위가 매우 넓다",
		},
		NonBio_Air_T1 = {
			Name = "비생물형 항공 괴수 1단계",
			Desc = "재생이 높고 감지 범위가 매우 넓다",
		},
		Mil_Tank_T1 = { Name = "전차", Desc = "기지에서 소환하는 지상 차량" },
		Mil_Fighter_T1 = { Name = "전투기", Desc = "기지에서 소환하는 항공기" },
		Mil_Heli_T1 = { Name = "헬리콥터", Desc = "기지에서 소환하는 항공기" },
		Mil_MissileLauncher_T1 = { Name = "미사일 발사기", Desc = "기지에서 소환하는 지상 장비" },
		Mil_Destroyer_T1 = { Name = "구축함", Desc = "해군기지 앞바다에서 소환하는 함선" },
		Mil_Battleship_T1 = { Name = "전함", Desc = "해군기지 앞바다에서 소환하는 함선" },
		Mil_Carrier_T1 = { Name = "항공모함", Desc = "항공 유닛의 스폰 지점이 되는 함선" },
		Civ_Vehicle_1 = { Name = "민간 차량 1", Desc = "언제든 꺼내 쓸 수 있는 차량" },
		Civ_Vehicle_2 = { Name = "민간 차량 2", Desc = "언제든 꺼내 쓸 수 있는 차량" },
		Mod_Health = { Name = "개조: 체력 증가", Desc = "차량 체력을 늘린다" },
		Mod_Speed = { Name = "개조: 속도 증가", Desc = "차량 속도를 높인다" },
		Mod_WeaponMount = { Name = "개조: 무기 거치", Desc = "차량 위에 무기를 올린다" },
		Mod_Reflector = { Name = "개조: 반사판", Desc = "괴수에게 감지되는 거리를 줄인다" },
		Mod_Camo = { Name = "개조: 위장막", Desc = "주변과 비슷하게 보이게 한다" },
	},

	-- 괴수 업그레이드 표시 이름. 키는 Names.Upgrade 전부.
	Upgrade = {
		MaxHealth = { Name = "최대 체력", Desc = "괴수의 최대 체력을 늘린다" },
		DetectionRange = { Name = "감지 범위", Desc = "인간을 감지하는 거리를 늘린다" },
		Regen = { Name = "재생력", Desc = "체력 재생 속도를 높인다" },
	},
}
