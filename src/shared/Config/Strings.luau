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
		Military = "기지에서 출격한다. 소총 지급, 클랜과 협동",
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
		Bio_Land_T1 = { Name = "보르크", Desc = "돌진" },
		Bio_Sea_T1 = { Name = "레비아", Desc = "잠수와 촉수 감기" },
		Bio_Air_T1 = { Name = "스카이만타", Desc = "급강하 충격파" },
		NonBio_Land_T1 = { Name = "몰튼", Desc = "지면 강타" },
		NonBio_Sea_T1 = { Name = "리프워든", Desc = "가시 일제사격" },
		NonBio_Air_T1 = { Name = "프리즘", Desc = "전자기 펄스" },
		Bio_Land_T2 = { Name = "보르크 변이체", Desc = "돌진" },
		Bio_Sea_T2 = { Name = "레비아 변이체", Desc = "잠수와 촉수 감기" },
		Bio_Air_T2 = { Name = "스카이만타 변이체", Desc = "급강하 충격파" },
		Mech_Land_T2 = { Name = "몰튼 변이체", Desc = "지면 강타" },
		Mech_Sea_T2 = { Name = "리프워든 변이체", Desc = "가시 일제사격" },
		Mech_Air_T2 = { Name = "프리즘 변이체", Desc = "전자기 펄스" },
		Mech_Veil_T1 = { Name = "베일", Desc = "위상 이동" },
		Bio_Mimic_T1 = { Name = "미믹", Desc = "민간인 변신" },
		Mil_Apc_T1 = { Name = "장갑차", Desc = "기관총을 장착한 중장갑 지상 차량" },
		Mil_Binoculars_T1 = {
			Name = "망원경",
			Desc = "조준점의 XYZ 좌표를 확인하고 클랜에 공유",
		},
		Mil_Artillery_T1 = { Name = "자주포", Desc = "곡사포를 장착한 중장갑 지상 차량" },
		Mil_RadarTruck_T1 = { Name = "레이더 차량", Desc = "괴수를 탐지하는 지상 차량" },
		Mil_PatrolPlane_T1 = { Name = "초계기", Desc = "괴수를 탐지하는 항공기" },
		Mil_Bomber_T1 = { Name = "폭격기", Desc = "폭탄을 투하하는 대형 항공기" },
		Mil_Tank_T1 = { Name = "전차", Desc = "기지에서 소환하는 지상 차량" },
		Mil_Fighter_T1 = { Name = "전투기", Desc = "기지에서 소환하는 항공기" },
		Mil_Heli_T1 = { Name = "헬리콥터", Desc = "기지에서 소환하는 항공기" },
		Mil_MissileLauncher_T1 = { Name = "미사일 수송차량", Desc = "기지에서 소환하는 지상 차량" },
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
		Wpn_Pistol_T1 = { Name = "권총", Desc = "가볍고 정확한 한 발씩 사격" },
		Wpn_Smg_T1 = { Name = "기관단총", Desc = "가까운 거리에서 빠른 연사" },
		Wpn_Shotgun_T1 = { Name = "산탄총", Desc = "근거리에서 강하다. 멀수록 약해진다" },
		Wpn_Rifle_T1 = { Name = "소총", Desc = "군대 기본 지급. 중거리 연사" },
		Wpn_Rocket_T1 = {
			Name = "로켓 발사기",
			Desc = "한 발씩 쏘는 직선 로켓. 전차·괴수에게 큰 피해",
		},
	},

	-- 괴수 업그레이드 표시 이름. 키는 Names.Upgrade 전부.
	Upgrade = {
		MaxHealth = { Name = "최대 체력", Desc = "괴수의 최대 체력을 늘린다" },
		DetectionRange = { Name = "감지 범위", Desc = "인간을 감지하는 거리를 늘린다" },
		Regen = { Name = "재생력", Desc = "체력 재생 속도를 높인다" },
	},

	----------------------------------------------------------------------
	-- 2b단계: 클랜 (docs/stages/stage-2b.md). 진영 탭 이름은 위의 Faction 을 쓴다.
	----------------------------------------------------------------------
	Clan = {
		OpenButton = "클랜",
		Title = "클랜",
		Close = "닫기",
		Loading = "불러오는 중...",
		Verifying = "클랜 정보를 확인하는 중...", -- 슬롯 포인터를 클랜 레코드와 대조하는 동안(D-042)
		CurrentMarker = "현재 진영", -- 탭 위 표시: 지금 이 진영의 클랜이 적용 중
		NoClan = "가입한 클랜이 없습니다",
		MemberCount = "멤버 %d/%d", -- 현재 / 최대(Config.Clan.MaxMembers)
		OwnerBadge = "클랜장",
		MemberBadge = "멤버",
		Leave = "탈퇴",
		Delete = "클랜 삭제",
		DeleteConfirm = "정말 삭제? 한 번 더 누르세요", -- 삭제 버튼 확인 단계 문구(Config.Ui.Clan.ConfirmSeconds 뒤 원래대로)
		CreateHeader = "클랜 만들기",
		CreateButton = "만들기",
		JoinHeader = "이름으로 가입",
		JoinButton = "가입",
		NamePlaceholder = "클랜 이름",
		NameHint = "%d~%d자, 한글·영문·숫자·공백·-·_", -- 최소 / 최대(Config.Clan.Name)
		ListHeader = "이 서버의 클랜",
		ListEmpty = "이 서버에 표시할 클랜이 없습니다",
		ListMembers = "멤버 %d/%d · 접속 %d명", -- 멤버 수 / 최대 / 이 서버 접속 인원
		ListFull = "가득 참",
		ChannelsHeader = "무전 하위 채널",
		ChannelsEmpty = "만든 채널이 없습니다",
		ChannelsCount = "%d/%d", -- 현재 / 최대(Config.Clan.MaxChannels)
		ChannelAddPlaceholder = "채널 이름",
		ChannelAddButton = "추가",
		ChannelDeleteButton = "삭제",
		ChannelNotSupported = "괴수 클랜은 무전 채널이 없습니다",
		-- 결과 메시지. 키는 Logic/ClanRules.Code 전부 + Throttled(서버 응답 없음, 클라이언트가 쓴다).
		Result = {
			Ok = "완료했습니다",
			Invalid = "잘못된 요청입니다",
			NotLoaded = "데이터를 불러오는 중입니다. 잠시 후 다시 시도하세요",
			Busy = "이전 요청을 처리하는 중입니다",
			Cooldown = "잠시 후에 클랜을 만들 수 있습니다",
			NotFound = "존재하지 않는 클랜입니다",
			Full = "클랜 인원이 가득 찼습니다",
			NotOwner = "클랜장만 할 수 있습니다",
			NotMember = "클랜 멤버가 아닙니다",
			WrongFaction = "다른 진영의 클랜입니다",
			AlreadyInClan = "이 진영에서는 이미 클랜에 가입했습니다. 먼저 탈퇴하세요",
			NotInClan = "이 진영에서 가입한 클랜이 없습니다",
			NameTaken = "이미 사용 중인 이름입니다",
			NameFiltered = "사용할 수 없는 문구가 포함되어 있습니다",
			NameEmpty = "이름을 입력하세요",
			NameTooShort = "이름이 너무 짧습니다",
			NameTooLong = "이름이 너무 깁니다",
			NameBadChar = "사용할 수 없는 문자가 있습니다",
			ChannelsFull = "채널을 더 만들 수 없습니다",
			ChannelNameTaken = "이미 있는 채널 이름입니다",
			ChannelNotFound = "존재하지 않는 채널입니다",
			Unsupported = "이 진영의 클랜은 할 수 없는 일입니다",
			Throttled = "잠시 후 다시 시도하세요",
		},
	},

	-- 3b단계 맵 생성 중 문구
	MapLoading = {
		Loading = "맵 생성 중… %d%%", -- 진행률(0~100 정수)
		Failed = "맵 생성에 실패했습니다. 임시 지형으로 시작합니다",
	},

	-- 4단계 전투 HUD(docs/stages/stage-4.md §4, Logic/CombatUiState). 무기 이름은 Items[무기ID].Name 을 쓴다.
	Combat = {
		Ammo = "%d / %d", -- 탄창 잔량 / 예비 탄
		AmmoInfinite = "%d / -", -- 예비 탄을 표시하지 않을 때(예약, 지금은 쓰지 않는다)
		NoWeapon = "무기 없음", -- 무기가 하나도 없을 때(민간인이 아직 아무것도 해금하지 않음)
		Reloading = "재장전 중...",
		EmptyHint = "탄약 없음", -- 탄창·예비 탄이 모두 0 일 때
		ReloadHint = "R 재장전", -- PC 에서 탄창이 비었을 때 힌트
		SlotLabel = "%d", -- 슬롯 번호 표시(PC 숫자 키와 같은 번호)
		SourceFarmed = "획득", -- 파밍 무기 표시(슬롯 바 아래 작은 글자, 10단계)
		TouchFire = "발사",
		TouchReload = "재장전",
		TouchSwitch = "교체",
	},

	-- 5a단계 괴수 선택 창·공격 HUD(docs/stages/stage-5a.md §4, Logic/{MonsterSelectState,MonsterHudState}). 괴수 이름·설명은 Items[괴수ID] 를 쓴다.
	Monster = {
		OpenButton = "괴수 선택", -- 괴수 진영일 때 위쪽 가운데에 보이는 작은 버튼(창을 다시 연다)
		Title = "괴수를 선택하세요",
		Close = "닫기",
		Confirm = "확인",
		ConfirmCurrent = "이 괴수로 출격", -- 선택 창이 스폰 전 대기 창일 때의 확인 버튼 문구
		NextSpawnHint = "다음 출격부터 적용됩니다", -- 이미 살아 있는 동안 바꿀 때의 안내
		Loading = "불러오는 중...",
		Countdown = "%d초 뒤 자동 출격", -- 선택 대기 창 카운트다운. %d = 남은 초(올림)
		CurrentMarker = "현재 선택", -- 서버가 확정한 선택 카드 표시
		PendingMarker = "선택 중", -- 아직 확인 전인 로컬 강조 표시
		LockedHint = "상점에서 구매 필요", -- 해금하지 않은 괴수 카드 문구
		TierFormat = "%d단계",
		FamilyNames = { Bio = "생물형", NonBio = "비생물형" },
		HabitatNames = { Land = "육지", Sea = "바다", Air = "항공" },
		AttackButton = "공격", -- 모바일 공격 버튼
		AttackHint = "클릭으로 공격", -- PC 힌트(선택)
		OffWaterWarning = "물 밖! 체력이 줄고 공격이 느려집니다", -- 바다형이 육지에 올라왔을 때 경고
		-- 선택 결과 메시지. 키는 Logic/MonsterSelectState.Code 전부 + Throttled(서버 응답 없음, 클라이언트가 쓴다).
		Result = {
			Ok = "선택했습니다",
			Same = "이미 선택한 괴수입니다",
			NotFound = "존재하지 않는 괴수입니다",
			NotUnlocked = "먼저 상점에서 구매해야 합니다",
			WrongFaction = "괴수 진영에서만 선택할 수 있습니다",
			Invalid = "잘못된 요청입니다",
			Throttled = "잠시 후 다시 시도하세요",
		},
	},

	-- 5b단계 항공형 비행 HUD(docs/stages/stage-5b.md §4, Logic/FlightHudState). 감지 Highlight 에는 문구가 없다.
	Flight = {
		ToggleTakeoff = "비행", -- 지상에서 보이는 전환 버튼(터치)
		ToggleLand = "착륙", -- 비행 중에 보이는 전환 버튼(터치)
		Ascend = "상승", -- 터치 상승 버튼(비행 중에만)
		Descend = "하강", -- 터치 하강 버튼(비행 중에만)
		Status = "비행 중 · 고도 %d", -- 비행 중 알약. %d = 지면 대비 고도(반올림 정수)
		StatusNoAltitude = "비행 중", -- 고도를 모를 때(기준 높이 Attribute 없음)
		HintPc = "[%s] 비행/착륙 · [%s] 상승 · [%s] 하강", -- PC 안내. %s = 키 이름 3개(KeyNames 로 표시 이름을 바꾼다)
		HintCursorPc = "[%s] 비행/착륙 · [%s] 상승 · [%s 유지] 커서",
		KeyNames = { Space = "Space", LeftShift = "Shift", LeftControl = "Ctrl" }, -- Config.Monster.Flight.Keys 의 KeyCode 이름 → 표시 이름(없으면 KeyCode 이름 그대로)
	},

	-- 6a단계 차량(docs/stages/stage-6a.md §4, Logic/VehicleUiState). 서버가 ProximityPrompt 글자에도 쓴다(Prompt).
	Vehicle = {
		OpenButton = "차량 소환", -- 군대 진영 위쪽 가운데 열기 버튼
		WindowTitle = "차량 소환",
		CloseButton = "닫기",
		SummonButton = "소환",
		Empty = "소환할 수 있는 차량이 없습니다", -- 목록이 비었을 때
		Current = "현재 소환한 차량: %s", -- %s = 차량 이름(Strings.Items 의 Name). 이전 차량은 새로 소환하면 사라진다는 안내는 Hint
		Hint = "새 차량을 소환하면 이전에 소환한 차량은 사라집니다. 항공모함은 예외입니다.",
		-- 줄 상태 문구(소환 버튼이 꺼지는 이유). %s = 패드 종류 이름(PadKinds), %d = 남은 초
		StatusReady = "소환 가능",
		StatusField = "현재 위치에서 소환 시도",
		StatusLocked = "상점에서 해금 필요",
		StatusDisabled = "아직 소환할 수 없음",
		StatusNoPad = "가까운 %s 가 없음",
		StatusBusy = "%s 가 사용 중",
		StatusCooldown = "대기 중 %d초",
		StatusUnknown = "확인 중…", -- 서버 상태를 아직 못 받았을 때
		-- 7b 항모 갑판(Logic/VehicleUiState.summonCompute 의 새 상태): 대형(Oversized) 기체는 갑판 패드만 가까울 때 소환 불가 / 항모가 움직이는 동안은 갑판 패드를 못 쓴다
		StatusOversized = "대형 기체는 갑판 소환 불가",
		StatusDeckMoving = "항모가 움직이는 중 (정지 후 소환)",
		PadKinds = { Ground = "지상 소환 패드", Air = "항공 소환 패드", Ship = "함선 소환 지점" },
		-- 소환 결과(서버 코드 → 문구). Logic/VehicleRules.Code 의 모든 코드(Ok 제외)가 있어야 한다.
		Results = {
			Ok = "차량을 소환했습니다",
			Invalid = "알 수 없는 차량입니다",
			Disabled = "아직 소환할 수 없는 차량입니다",
			WrongFaction = "이 진영은 소환할 수 없습니다",
			NotAlive = "지금은 소환할 수 없습니다",
			NotReady = "맵이 준비되는 중입니다",
			NotUnlocked = "해금하지 않은 차량입니다",
			NotEnoughPoints = "차량 소환에 필요한 포인트가 부족합니다",
			Cooldown = "잠시 뒤에 다시 소환하세요",
			NoPad = "가까운 소환 패드가 없습니다",
			PadBusy = "패드 위에 다른 차량이 있습니다",
			NoSpace = "앞에 차량을 놓을 빈 공간이 없습니다",
			NoGround = "가까운 지면을 찾을 수 없습니다",
			Water = "물 위에는 이 차량을 놓을 수 없습니다",
			Steep = "지면이 너무 가파르거나 고르지 않습니다",
			NoAirClearance = "헬기 위쪽 또는 주변에 장애물이 있습니다",
			ShortRunway = "이륙 거리 부족",
			NoNavigableWater = "가까운 곳에 함선이 들어갈 항행 가능 수역이 없습니다",
			Oversized = "대형 기체는 항모 갑판에서 소환할 수 없습니다", -- 7b: VehicleRules.Code.Oversized
			LimitReached = "서버에 차량이 너무 많습니다",
			CategoryLimit = "이 종류의 차량이 서버 소환 한도에 도달했습니다",
			Failed = "소환에 실패했습니다",
			Error = "요청에 실패했습니다", -- 서버 호출 오류(클라이언트 표시용)
		},
		-- 운전 HUD
		RoleDriver = "운전석",
		RolePassenger = "승객석",
		Speed = "속도 %d", -- %d = 수평 속도(반올림 정수, Config.Vehicle.Client.SpeedDisplayScale 적용)
		-- 7a 함선: 항행 불가 구간 앞에서 막혔을 때 속도 문구 뒤에 붙는다(Logic/VehicleUiState.hudCompute 의 NavBlocked). 형식 = format(SpeedWithWarning, 속도 문구, ShipNavBlocked)
		SpeedWithWarning = "%s · %s",
		ShipNavBlocked = "항행 불가 구간",
		Health = "내구도 %d / %d", -- 현재 / 최대(반올림 정수)
		ExitButton = "하차", -- 터치 하차 버튼
		HintPc = "[%s] 하차", -- PC 안내. %s = 키 표시 이름(KeyNames)
		ExitKey = "Space", -- PC 하차 키 KeyCode 이름(Roblox 기본: 점프). 표시 전용 — 실제 하차는 엔진 기본 동작
		KeyNames = { Space = "Space" },
		-- ProximityPrompt 글자(서버가 좌석 파트에 붙인다)
		Prompt = { Action = "탑승", Driver = "운전석", Passenger = "승객석" },
	},

	-- 6b단계 차량 무기 HUD(docs/stages/stage-6b.md §3.3·§4, Logic/VehicleWeaponHudState). Names = 차량 무기 ID → 표시 이름(Data/VehicleWeapons 의 모든 ID 가 있어야 한다).
	VehicleWeapon = {
		BombImpact = "예상 착탄점",
		BombBearing = "착탄점 방향",
		Names = {
			VWpn_MachineGun_T1 = "기관총",
			VWpn_Artillery_T1 = "자주포 곡사포",
			VWpn_Bomb_T1 = "폭탄",
			VWpn_TankCannon_T1 = "전차 포",
			VWpn_Missile_T1 = "미사일 발사기",
			VWpn_AutoCannon_T1 = "기관포",
			VWpn_AirMissile_T1 = "공대지 미사일",
			VWpn_AirToAir_T1 = "공대공 미사일",
			VWpn_SurfaceToAir_T1 = "지대공 미사일",
			VWpn_RocketPod_T1 = "로켓 포드",
			VWpn_ChainGun_T1 = "체인 건",
			VWpn_NavalGun_T1 = "함포",
			VWpn_HeavyNavalGun_T1 = "주포",
			VWpn_ShipMissile_T1 = "함대지 미사일",
			VWpn_MountPistol_T1 = "거치 권총",
			VWpn_MountSmg_T1 = "거치 기관단총",
			VWpn_MountShotgun_T1 = "거치 산탄총",
			VWpn_MountRifle_T1 = "거치 소총",
		},
		Ammo = "%d / %d", -- 현재 탄창 / 예비 탄(반올림 정수)
		Reloading = "재장전 중", -- 재장전 중일 때 이름 아래 문구
		Empty = "탄약 없음", -- 탄창·예비 탄이 모두 0
		AimLimit = "포탑 한계", -- 조준 방향이 포탑 가동 범위 밖이라 잘렸을 때 조준선 옆 문구
		FireButton = "발사", -- 터치 발사 버튼
		ReloadButton = "재장전", -- 터치 재장전 버튼
		HintPc = "[%s] 발사 · [%s] 재장전", -- PC 안내. %s = 키 표시 이름(KeyNames)
		FireKey = "MouseButton1", -- PC 발사 입력 이름(표시 전용. 실제 입력은 마우스 왼쪽 버튼)
		ReloadKey = "R", -- PC 재장전 KeyCode 이름(실제 키: Enum.KeyCode[이 값])
		KeyNames = { MouseButton1 = "좌클릭", R = "R" }, -- 키 이름 → 표시 이름(없으면 키 이름 그대로)
	},

	-- 전차·자주포 포신 방향 표시와 자유 시점(D-393, Logic/GunReticle · Ui/GunReticleView)
	GunReticle = {
		FreeLookButton = "자유 시점", -- 모바일 버튼(누르는 동안 카메라만 돈다)
		FreeLookLabel = "자유 시점", -- 자유 시점 중 큰 원 아래에 뜨는 문구(PC·모바일 공통)
	},

	-- 민간인 정제소(D-403, Services/RefineryService · Logic/RefineryUiState · Ui/RefineryView)
	Refinery = {
		-- ProximityPrompt 글자(서버가 정제소 본관에 붙인다)
		Prompt = { Action = "정제소 이용", Object = "정제소" },
		-- 정제소 위 이름표(서버가 갱신 — 모든 플레이어에게 보인다). %d = 해금된 차량 수, 첫 %s = 차량 이름, %d = 모금 진행률(%)
		Status = { Idle = "정제소 · 해금 %d대", Funding = "정제소 · 모금 중: %s %d%%" },
		-- 모든 민간인에게 가는 알림. 첫 %s = 사람 이름, 둘째 %s = 차량 이름, %s = 금액(천 단위 쉼표), %d = 진행률(%)
		Toast = {
			Added = "새 정제소가 지어졌습니다",
			Donated = "%s 님이 %s 모금에 %sP 기부 (%d%%)",
			Unlocked = "%s 해금 완료! 정제소에서 소환할 수 있습니다",
			Removed = "정제소가 파괴되었습니다",
			RemovedAffected = "정제소가 파괴되어 해금·모금·북마크가 사라졌습니다",
		},
		-- 정제소 창·소환 탭(민간인)
		Window = {
			Title = "정제소 %s", -- %s = 정제소 번호(Id)
			BookmarksTitle = "북마크한 정제소",
			CloseButton = "닫기",
			DonateButton = "기부 %sP", -- %s = 선택한 기부 금액
			SummonButton = "소환 %sP", -- %s = 소환비
			BookmarkAdd = "북마크",
			BookmarkRemove = "북마크 해제",
			StepsLabel = "기부 금액",
			Unlocked = "해금됨",
			Funding = "모금 %s / %sP (%d%%)", -- 모은 금액 / 목표 / 진행률
			FundingDonors = " · %d명 참여",
			Cost = "해금 %sP", -- 아직 모금이 시작되지 않은 차량의 목표 금액
			Hp = "체력 %d%%",
			Empty = "북마크한 정제소가 없습니다. 정제소 창에서 북마크하세요",
			EmptyUnlocked = "해금된 차량이 없습니다",
			SavedTag = "북마크",
			LastTag = "마지막 사용",
			Hint = "정제소는 부서지면 해금·모금·북마크가 모두 사라집니다. 해금된 차량은 모든 민간인이 군인보다 싸게 소환합니다.",
			Cooldown = "대기 %d초", -- 소환 쿨다운(올림)
			TabRefinery = "정제소",
			Group = {
				Tank = "전차",
				Apc = "장갑차",
				Artillery = "자주포",
				Launcher = "미사일 발사차량",
				Radar = "레이더 차량",
				Helicopter = "헬리콥터",
				Fighter = "전투기",
				Bomber = "폭격기",
			},
		},
		-- 결과(서버 코드 → 문구). 서버 코드 = Logic/Refinery.Code + VehicleRules/FarmSummon 소환 코드 + TooFar·WrongFaction·NotAlive. Error = 클라이언트 표시용(요청 실패)
		Results = {
			Ok = "완료했습니다",
			Invalid = "요청을 처리할 수 없습니다",
			WrongFaction = "민간인만 쓸 수 있습니다",
			NotAlive = "지금은 쓸 수 없습니다",
			NotReady = "준비 중입니다. 잠시 뒤에 다시 시도하세요",
			TooFar = "정제소에 더 가까이 가세요",
			NoRefinery = "그 정제소는 없어졌습니다",
			BadVehicle = "알 수 없는 차량입니다",
			NotEligible = "정제소에서 해금할 수 없는 차량입니다",
			AlreadyUnlocked = "이미 해금된 차량입니다",
			BadAmount = "기부 금액이 올바르지 않습니다",
			TooSmall = "기부 금액이 너무 적습니다",
			NotEnoughPoints = "포인트가 부족합니다",
			BookmarkLimit = "북마크는 더 둘 수 없습니다. 하나를 해제하세요",
			AlreadyBookmarked = "이미 북마크했습니다",
			NotBookmarked = "북마크한 정제소가 아닙니다",
			NotUnlocked = "이 정제소에서 해금되지 않은 차량입니다",
			NotAccessible = "정제소 앞이거나 북마크한 정제소여야 합니다",
			Disabled = "아직 소환할 수 없는 차량입니다",
			Cooldown = "잠시 뒤에 다시 소환하세요",
			LimitReached = "서버에 차량이 너무 많습니다",
			CategoryLimit = "이 종류의 서버 소환 한도에 도달했습니다",
			NoSpace = "여기에는 차량을 놓을 자리가 없습니다",
			NoGround = "여기에는 차량을 놓을 수 없습니다",
			Water = "물 위에는 차량을 놓을 수 없습니다",
			Steep = "경사가 너무 가파릅니다",
			ShortRunway = "이륙할 거리가 부족합니다. 넓고 평평한 곳에서 소환하세요",
			Failed = "처리하지 못했습니다",
			Error = "요청에 실패했습니다",
		},
	},

	-- 지상 발사차 무기 전환 버튼(D-401, Ui/GroundWeaponSwitchView)
	GroundWeaponSwitch = {
		Button = "무기 전환", -- 모바일 버튼(슬롯이 둘 이상인 지상 차량 운전석에서만 보인다)
	},

	-- 전투기·폭격기 플레어 알약·버튼 문구(D-394, Logic/Flare.label). PC 는 첫 %s 가 키 이름, 뒤는 남은 개수(%d)·대기 초(%.1f). 터치 문구에는 키 이름이 없다.
	Flare = {
		PcReady = "[%s] 플레어 %d", -- 쏠 수 있음
		PcCooling = "[%s] 플레어 %d · %.1f초", -- 재사용 대기 중
		PcEmpty = "[%s] 플레어 없음", -- 남은 개수 0
		TouchReady = "플레어\n%d",
		TouchCooling = "플레어\n%d · %.1f",
		TouchEmpty = "플레어\n없음",
	},

	-- 항공기 경고 문구(D-395, Logic/AircraftWarning). 키 = Config.AircraftWarning.Kinds[종류].TextId. 빨간 글자로 경고마다 한 줄씩 보인다(조종석 본인에게만).
	AircraftWarning = {
		MissileApproach = "미사일 접근!", -- 기체를 쫓는 유도 미사일이 가까이 있다
		LockOn = "락온 경고!", -- (D-400) 적 전투기가 이 기체를 공중 표적 유도탄으로 고정했다
		TerrainPullUp = "지형! 상승", -- 지금 방향·속도로 계속 날면 곧 지면에 닿는다(여러 경고가 한 줄에 붙으므로 문구를 짧게 한다)
		HullDamage = "기체 손상", -- 내구도가 낮다
		FlareEmpty = "플레어 소진", -- 플레어가 다 떨어졌다
	},

	-- 6c단계 항공 HUD(docs/stages/stage-6c.md §3.4, Logic/AircraftHudState). 6a 운전 HUD(역할·속도·내구도·하차)·6b 무기 HUD(탄약·조준선)와 별개로 고도·기종별 조종 힌트·상승/하강/무기 전환 버튼을 더한다.
	Aircraft = {
		Status = "고도 %d · 대기 속도 %d", -- %d = 지면 대비 고도(반올림 정수), %d = 3차원 속력(반올림 정수, Config.Vehicle.Client.SpeedDisplayScale 적용)
		StateGround = "지상", -- 지상 활주·주기(Grounded)
		StateAir = "비행 중", -- 공중
		CeilingWarning = "고도 한계", -- 고도가 MaxHeight - WarnMargin 이상일 때
		UpFixedWing = "기수 올림", -- 터치 버튼(전투기)
		DownFixedWing = "기수 내림",
		UpRotary = "상승", -- 터치 버튼(헬리콥터)
		DownRotary = "하강",
		SwitchButton = "무기 전환", -- 터치 무기 전환 버튼(무기 슬롯이 둘 이상일 때만 보인다)
		-- PC 안내. %s = 키 표시 이름(KeyNames): 기수(상승·하강) 키 2개, 하차 키, 무기 슬롯 키 2개.
		HintFixedWing = "[W/S] 추력 · [A/D] 선회 · [%s/%s] 기수 · [%s] 하차 · [%s/%s] 무기",
		HintFighterKeyboard = "[%s/%s] 기수 올림/내림 · [A/D 유지] 연속 롤 · [Q/E] 느린 수평 선회\n[Shift/Ctrl] 가속/제동 · [Z 유지] 수평 · [우클릭 유지] 확대 조준\n[G] 착륙장치 · [%s] 하차 · [%s/%s/휠] 무장",
		-- PC 폭격기(D-371): 키는 전투기와 같고 A/D 는 기울여 선회, 놓으면 날개·기수가 수평으로 돌아온다. %s 자리는 HintFighterKeyboard 와 같다.
		HintBomberKeyboard = "[%s/%s] 기수 올림/내림(놓으면 수평) · [A/D 유지] 기울여 선회(놓으면 수평) · [Q/E] 느린 수평 선회\n[Shift/Ctrl] 가속/제동 · [Z 유지] 수평 · [우클릭 유지] 확대 조준\n[G] 착륙장치 · [%s] 하차 · [%s/%s/휠] 무장",
		HintRotary = "[%s/%s] 높이 · [W/S] 전후 · [A/D] 이동+회전 · [Q/E] 회전\n[G] 착륙장치 · [Space] 발사 · [우클릭] 확대 · [%s] 하차 · [%s/%s/U/휠] 무장",
		GearDown = "/기어↓",
		GearUp = "/기어↑",
		KeyNames = {
			Space = "Space",
			LeftControl = "Ctrl",
			LeftShift = "Shift",
			X = "X",
			One = "1",
			Two = "2",
			Three = "3",
			Q = "Q",
		}, -- 키 이름 → 표시 이름(없으면 키 이름 그대로)
	},

	-- (D-400) 공중 표적 유도탄 고정 안내(전투기 슬롯 3을 고른 동안의 한 줄 글자, Ui/AirLockView). %d = 고정 진행률(0~99).
	AirLock = {
		Searching = "공중 표적 탐색", -- 고른 직후·원뿔 안에 표적이 없다(글자 줄 폭 130px 에 맞춰 짧게 — 가장 좁은 터치 화면에 들어가는 폭)
		Acquiring = "락온 중 %d%%", -- 원뿔 안 표적이 머무는 동안(Config.AirLock.LockSeconds)
		Locked = "락온 완료!", -- 고정됨: 쏘면 표적을 쫓는다
	},

	-- 7a단계 함선 HUD(docs/stages/stage-7a.md §3.4, Logic/ShipHudState). 6a 운전 HUD(역할·속도·내구도·하차·항행 불가 경고)·6b 무기 HUD(탄약·조준선)는 그대로 두고 함선은 무기 전환 버튼·PC 안내만 더한다.
	Ship = {
		SwitchButton = "무기 전환", -- 터치 무기 전환 버튼(무기 슬롯이 둘 이상일 때만 보인다)
		-- PC 안내. %s = 키 표시 이름(KeyNames): 무기 슬롯 키 2개, 무기 순환 키. (하차는 6a 운전 HUD 안내 '[Space] 하차'가 이미 있다)
		HintPc = "[W/S] 전진·후진 · [A/D] 선회 · [%s/%s] 무기 · [%s] 무기 전환",
		KeyNames = { One = "1", Two = "2", Q = "Q" }, -- 키 이름 → 표시 이름(없으면 키 이름 그대로)
	},

	-- 7b단계 스폰 위치 선택(docs/stages/stage-7b.md §3.5, Logic/SpawnChoiceUiState). 군인이 부활 위치로 '기지(자동)' 또는 아군 항공모함 갑판을 고른다.
	SpawnChoice = {
		OpenButton = "스폰 위치: %s", -- %s = 지금 선택(ButtonBase | ButtonCarrier)
		ButtonBase = "기지",
		ButtonCarrier = "항공모함",
		WindowTitle = "스폰 위치 선택",
		CloseButton = "닫기",
		SelectButton = "선택",
		SelectedLabel = "선택됨",
		BaseRowName = "군사기지 (자동)",
		BaseRowDesc = "가장 가까운 기지에서 부활합니다",
		CarrierRowName = "항공모함 — %s", -- %s = 소유자 이름
		CarrierRowNameNoOwner = "항공모함", -- 소유자 없음(시험·서버 소유)
		CarrierRowMine = "내 항공모함", -- 줄 설명 앞 표시(IsMine)
		DeckReady = "갑판에서 항공기 소환 가능", -- 항모가 정지해 갑판 패드를 쓸 수 있을 때(DeckUsable)
		DeckMoving = "항해 중 — 갑판 소환은 정지 후", -- 항모가 움직여 갑판 패드를 못 쓸 때
		NoCarriers = "떠 있는 항공모함이 없습니다", -- 항모 줄이 하나도 없을 때(기지 줄은 항상 있다)
		Hint = "고른 곳에서 다음 부활부터 시작합니다. 항공모함이 없어지면 기지에서 부활합니다.",
		-- 선택 결과(서버 코드 → 문구). Logic/SpawnChoice.Code 의 모든 코드(Ok 포함)와 클라이언트 전용 Error 가 있어야 한다.
		Results = {
			Ok = "스폰 위치를 바꿨습니다",
			Invalid = "알 수 없는 선택입니다",
			WrongFaction = "군대만 고를 수 있습니다",
			NotFound = "그 항공모함은 지금 쓸 수 없습니다",
			Error = "요청에 실패했습니다", -- 서버 호출 오류·호출 제한(클라이언트 표시용)
		},
		-- 서버 알림(Spawn.ChoiceChanged 의 Reason → 문구)
		Notices = {
			CarrierGone = "선택한 항공모함을 쓸 수 없어 기지에서 부활합니다",
		},
	},

	-- 8단계 기지 반파·재건 알림(docs/stages/stage-8.md §3.5, Logic/BaseUiState). 군인에게 보이는 짧은 토스트.
	Base = {
		HalfDestroyed = "%s 반파 — %d분 뒤 재건", -- %s = 기지 이름(Names), %d = 남은 분(올림, 최소 1)
		Rebuilt = "%s 재건 완료", -- %s = 기지 이름
		UnknownName = "기지", -- Names 에 없는 기지 식별자일 때(시험·새 기지 추가 전)
		-- 기지 표시 이름. 키 = Config.Map.Bases 의 Id 전부(스펙이 검사). 임시 문구(디자인이 정해지면 교체).
		Names = {
			BaseNorth = "북부 기지",
			BaseNorthwest = "서부 산록 기지",
			BaseSouthwest = "남쪽 만 해군기지",
			BaseAir = "공군기지",
			BaseNaval = "동쪽 만 해군기지",
		},
	},

	-- 10a단계 민간인 파밍·차고(docs/stages/stage-10a.md §4, Logic/FarmUiState). 서버가 ProximityPrompt 글자에도 쓴다(Prompt).
	Farm = {
		-- ProximityPrompt 글자(서버가 집 프록시 파트에 붙인다)
		Prompt = { Action = "뒤져 보기", Object = "집" },
		-- 파밍 토스트. %s = 상품 이름(Strings.Items 의 Name, 없으면 상품 ID)
		Toast = {
			Weapon = "무기 획득: %s",
			Vehicle = "차량 획득: %s",
			Mod = "개조 부품 획득: %s",
			Empty = "이미 뒤진 집입니다",
			-- 거절 문구. 키 = Logic/FarmSite.Code 의 Ok 를 뺀 전부 + Unknown(모르는 코드일 때)
			Rejected = {
				Invalid = "뒤질 수 없습니다",
				WrongFaction = "민간인만 뒤질 수 있습니다",
				NotAlive = "지금은 뒤질 수 없습니다",
				NotReady = "맵이 준비되는 중입니다",
				TooFar = "집에 더 가까이 가세요",
				Cooldown = "잠시 뒤에 다시 뒤지세요",
				Damaged = "부서진 집은 뒤질 수 없습니다",
				Empty = "이미 뒤진 집입니다",
				NoLoot = "가져갈 수 있는 것이 없습니다",
				Failed = "가져오지 못했습니다",
				Unknown = "뒤질 수 없습니다",
			},
		},
		-- 차고 창(민간인 위쪽 가운데 열기 버튼·G 키)
		Garage = {
			OpenButton = "차고",
			WindowTitle = "내 차고",
			CloseButton = "닫기",
			SummonButton = "꺼내기",
			VehiclesHeader = "차량",
			ModsHeader = "파밍한 개조 부품",
			EmptyVehicles = "꺼낼 수 있는 차량이 없습니다",
			EmptyMods = "파밍한 부품이 없습니다",
			Hint = "파밍한 것은 사망·진영 전환·차량 파괴 때 사라집니다. 포인트로 해금한 차량은 언제든 꺼낼 수 있습니다.",
			Current = "현재 꺼낸 차량: %s", -- %s = 차량 이름
			ModCount = "%s x%d", -- %s = 부품 이름, %d = 개수
			SourceUnlocked = "해금", -- 포인트로 해금한 차량 줄 표시
			SourceFarmed = "파밍 x%d", -- %d = 파밍한 권리 개수
			SourceNone = "없음",
			StatusReady = "꺼낼 수 있음",
			StatusNotOwned = "해금 또는 파밍 필요",
			StatusDisabled = "아직 꺼낼 수 없음",
			StatusCooldown = "대기 중 %d초", -- %d = 남은 초(올림)
			StatusUnknown = "확인 중…", -- 서버 스냅샷을 아직 못 받았을 때
			-- 소환 결과(서버 코드 → 문구). Logic/FarmSummon.Code 의 Ok 를 뺀 전부 + Error(클라이언트 표시용)
			Results = {
				Invalid = "알 수 없는 차량입니다",
				Disabled = "아직 꺼낼 수 없는 차량입니다",
				WrongFaction = "민간인만 꺼낼 수 있습니다",
				NotAlive = "지금은 꺼낼 수 없습니다",
				NotReady = "맵이 준비되는 중입니다",
				NotUnlocked = "해금하거나 파밍한 차량이 아닙니다",
				NotEnoughPoints = "차량 소환에 필요한 포인트가 부족합니다",
				Cooldown = "잠시 뒤에 다시 꺼내세요",
				LimitReached = "서버에 차량이 너무 많습니다",
				CategoryLimit = "지상 차량이 서버 소환 한도에 도달했습니다",
				NoSpace = "앞에 차량을 놓을 자리가 없습니다",
				Failed = "꺼내지 못했습니다",
				Error = "요청에 실패했습니다",
			},
			OkMessage = "차량을 꺼냈습니다", -- 소환 성공 메시지(Ok 는 오류가 아니다)
		},
	},

	-- 10b단계 민간인 건설 메뉴·경보 토스트(docs/stages/stage-10b.md §3·§6, Logic/BuildUiState). Results 키는 Logic/BuildPlacement.Code·RemoveCode 가 Ok 를 뺀 전부 + Error 를 덮어야 한다(build_config.spec).
	Build = {
		OpenButton = "건설", -- 위쪽 가운데 열기 버튼(민간인 전용, 터치)
		MenuTitle = "건설",
		CloseButton = "닫기",
		PlaceButton = "설치", -- 터치 설치 버튼
		RotateButton = "회전", -- 터치 회전 버튼
		CancelButton = "취소", -- 건설 모드 끝내기
		DemolishButton = "철거", -- 철거 모드 토글
		DemolishHint = "철거할 내 건설물을 조준하고 설치 버튼을 누르세요", -- 철거 모드 안내
		HintPc = "[%s] 설치 · [%s] 회전 · [%s] 철거 모드 · [%s] 닫기", -- PC 안내. %s = 키 표시 이름(KeyNames)
		HintTouch = "설치 위치를 정하고 설치 버튼을 누르세요", -- 터치 안내
		KeyNames = { F = "F", C = "C", T = "T", Y = "Y" }, -- 키 이름 → 표시 이름(없으면 키 이름 그대로)
		Count = "%d/%d", -- 지금 개수 / 플레이어당 상한
		Cost = "건설비 %sP", -- 종류 줄의 건설비 한 줄(포인트가 드는 종류. D-403, D-409 에서 설명 끝 → 별도 줄: 긴 설명이 잘려 건설비가 안 보였다)
		CostFree = "건설비 없음", -- 포인트가 안 드는 종류의 건설비 줄
		Kinds = {
			Wall = { Name = "벽", Desc = "길을 막는 벽. 괴수와 중화기에 부서진다" },
			PressurePlate = { Name = "감압판", Desc = "밟으면 경보가 울린다" },
			Tripwire = {
				Name = "레이저 트립와이어",
				Desc = "두 기둥 사이를 지나가면 경보가 울린다",
			},
			Refinery = {
				Name = "정제소",
				Desc = "포인트를 모아 군 차량을 해금·싸게 소환하는 시설. 건설비가 매우 비싸고 철거할 수 없으며 부서지면 해금이 모두 사라진다",
			},
		},
		-- 설치·철거 결과(서버 코드 → 문구). Error = 클라이언트 표시용(요청 실패)
		Results = {
			Invalid = "설치할 수 없습니다",
			WrongFaction = "민간인만 건설할 수 있습니다",
			NotAlive = "지금은 건설할 수 없습니다",
			NotReady = "맵이 준비되는 중입니다",
			Cooldown = "잠시 뒤에 다시 설치하세요",
			KindLimit = "이 종류는 더 둘 수 없습니다",
			AlarmLimit = "서버에 경보 장치가 너무 많습니다",
			TotalLimit = "서버에 건설물이 너무 많습니다",
			TooFar = "더 가까운 곳에 설치하세요",
			NoGround = "여기에는 설치할 수 없습니다",
			Water = "물 위에는 설치할 수 없습니다",
			Steep = "경사가 너무 가파릅니다",
			KeepOut = "기지·스폰 지점 근처에는 설치할 수 없습니다",
			Blocked = "다른 물체와 겹칩니다",
			Failed = "설치하지 못했습니다",
			NotFound = "철거할 건설물을 찾을 수 없습니다",
			NotOwner = "내가 설치한 건설물만 철거할 수 있습니다",
			Protected = "정제소는 철거할 수 없습니다 (부서져야만 사라집니다)",
			RefineryLimit = "서버에 정제소가 너무 많습니다",
			NotEnoughPoints = "건설비로 낼 포인트가 모자랍니다",
			TooCloseBase = "군사기지에서 더 멀리 떨어진 곳에 지어야 합니다",
			TooCloseRefinery = "다른 정제소에서 더 멀리 떨어진 곳에 지어야 합니다",
			NotFlat = "땅이 평탄하지 않습니다. 더 평평한 곳에 지으세요",
			Error = "요청에 실패했습니다",
		},
		OkPlaced = "설치했습니다",
		OkRemoved = "철거했습니다",
		-- 경보 토스트. 첫 %s = 방향(Directions), %d = 거리(stud 를 반올림한 정수)
		Alarm = {
			PressurePlate = "경보! 감압판이 눌렸습니다 (%s %d)",
			Tripwire = "경보! 트립와이어가 건드려졌습니다 (%s %d)",
			Unknown = "경보! 장치가 울렸습니다 (%s %d)",
		},
		Directions = {
			N = "북",
			NE = "북동",
			E = "동",
			SE = "남동",
			S = "남",
			SW = "남서",
			W = "서",
			NW = "북서",
		},
	},

	-- 10b단계 차량 개조(차고 창 '개조' 탭, docs/stages/stage-10b.md §3·§6, Logic/ModUiState). Results 키는 Logic/ModRules.Code 가 Ok 를 뺀 전부 + Error 를 덮어야 한다(build_config.spec).
	Mod = {
		TabGarage = "차고",
		TabMods = "개조",
		Header = "개조",
		Target = "대상 차량: %s", -- %s = 차량 이름
		NoTarget = "가까이에 개조할 수 있는 차량이 없습니다", -- 스냅샷에 대상이 없을 때
		Hint = "차량 가까이에서 설치하세요. 개조는 그 차량에 붙고, 차량이 사라지면 함께 사라집니다. 파밍한 부품은 설치하면 소모됩니다.",
		InstallButton = "설치",
		InstalledMark = "설치됨",
		SourceUnlocked = "해금(영구)",
		SourceFarmed = "파밍 x%d (소모)", -- %d = 파밍한 부품 개수
		SourceNone = "없음",
		StatusReady = "설치할 수 있음",
		StatusInstalled = "이미 설치됨",
		StatusNoTarget = "대상 차량 없음",
		StatusNoPart = "해금 또는 파밍 필요",
		StatusUnknown = "확인 중…",
		StatusCooldown = "대기 중 %d초", -- %d = 남은 초(올림)
		OptionHeader = "거치할 무기",
		OptionNotOwned = "보유 필요", -- 해금하지도 소지품에 있지도 않은 무기
		Results = {
			Invalid = "알 수 없는 개조입니다",
			WrongFaction = "민간인만 개조할 수 있습니다",
			NotAlive = "지금은 개조할 수 없습니다",
			NotReady = "맵이 준비되는 중입니다",
			NoTarget = "개조할 차량이 없습니다",
			WrongVehicle = "민간 차량만 개조할 수 있습니다",
			NotYours = "내 차량 또는 맵 기본 차량만 개조할 수 있습니다",
			Seated = "차량에 탄 사람이 없어야 합니다",
			TooFar = "차량에 더 가까이 가세요",
			Cooldown = "잠시 뒤에 다시 설치하세요",
			Already = "이미 설치된 개조입니다",
			NoPart = "해금하거나 파밍한 부품이 없습니다",
			BadOption = "거치할 수 없는 무기입니다",
			Failed = "설치하지 못했습니다",
			Error = "요청에 실패했습니다",
		},
		OkMessage = "개조를 설치했습니다",
	},

	-- 11단계 무전(Logic/RadioUiState·Ui/Radio*View). 코드 → 문구 표 Results 는 RadioRules.Code 의 모든 키 + Throttled·Error 를 덮는다(radio_config.spec 가 검사). %d / %s 는 string.format 자리표시자.
	Radar = {
		Map = "지도",
		Close = "닫기",
		Caught = "레이더에 포착됨",
		Contacts = "레이더 포착 %d",
		Lock = "%s 락온",
		Locked = "%s (락온)",
	},
	Targeting = {
		Direct = "직접 조준",
		Radar = "레이더 락온",
		Coordinate = "좌표 사격",
		NoLock = "선택할 락온 없음",
		Target = "%s ▸",
		CycleTarget = "[Tab] %s",
		Binoculars = "망원경",
		HoldBinoculars = "망원경 보기 (꾹)",
		BinocularsSendHint = "K · 좌표 공유",
		BinocularZoom = "%.1f×",
		Send = "클랜 좌표 공유",
		CoordinateText = "X %03d Z %03d",
		NoCoordinate = "좌표 없음",
		FireCoordinate = "좌표 발사",
		CoordinateMarker = "◆ 목표",
		RadioUnavailable = "클랜 가입과 공유 거리를 확인하세요",
	},
	Radio = {
		ButtonText = "무전", -- 무전 버튼(PC 는 주파수가 붙는다: ButtonTextPc)
		ButtonTextPc = "무전 %d", -- 주파수가 있을 때 PC 버튼 글자(%d = 주파수 번호)
		ButtonTalking = "송신 중", -- 송신 중인 버튼 글자
		ButtonNoVoice = "무전(텍스트)", -- 음성 자격이 없을 때 버튼 글자(텍스트 무전만)
		PanelTitle = "무전",
		NoticeTitle = "무전", -- 패널이 닫혀 있을 때 알림(SetCore SendNotification)의 제목
		CloseButton = "닫기",
		FrequencyNone = "맞춘 주파수가 없습니다",
		FrequencyFormat = "%d", -- 주파수 표시(번호)
		FrequencyFixed = "군 공용 주파수 %d (고정)", -- 군인: 바꿀 수 없다
		FrequencyTuned = "주파수 %d", -- 민간인: 맞춰 둔 번호
		TuneDown = "-",
		TuneUp = "+",
		TuneInputPlaceholder = "번호",
		TuneSet = "맞추기",
		TuneLeave = "끊기",
		MemberCount = "접속자 %d명", -- 같은 채널에 있는 인간 수(나 포함)
		ClanHeader = "클랜 채널",
		ClanNoClan = "클랜에 가입하면 클랜 전용 채널을 쓸 수 있습니다",
		ClanNoChannels = "클랜장이 만든 하위 채널이 없습니다",
		ClanUnsupported = "이 진영은 클랜 채널이 없습니다",
		ClanJoin = "참가",
		ClanLeave = "나가기",
		ClanJoined = "참가 중",
		TargetHeader = "송신 대상",
		TargetNone = "대상 없음",
		Targets = { Frequency = "주파수", Clan = "클랜 채널" }, -- 키 = Names.RadioTarget
		ChatHeader = "채팅 입력창 대상",
		ChatGeneral = "일반 채팅",
		ChatRadio = "무전 채팅",
		Voice = { -- 키 = Names.RadioVoice
			Yes = "음성 무전 사용 가능",
			No = "음성 자격이 없어 텍스트 무전만 쓸 수 있습니다",
			Unknown = "음성 자격을 확인하는 중입니다",
		},
		HintPc = "[%s] 패널 · [%s] 누르고 있는 동안 송신", -- %s = 키 표시 이름(KeyNames)
		HintTouch = "무전 버튼을 길게 누르는 동안 송신, 짧게 누르면 패널이 열립니다",
		KeyNames = { H = "H", Z = "Z" }, -- 키 이름 → 표시 이름(없으면 키 이름 그대로)
		-- 서버가 송신을 끊었을 때(Snapshot.Notice.Code → 문구)
		Notices = {
			MaxSeconds = "송신 시간이 너무 길어 끊었습니다",
			Death = "사망해서 송신이 끊겼습니다",
			Faction = "진영이 바뀌어 무전이 정리되었습니다",
			ChannelGone = "채널이 사라져 송신이 끊겼습니다",
			Voice = "음성 연결이 끊겨 송신이 끊겼습니다",
		},
		-- 요청 결과(서버 코드 → 문구). Throttled = 서버 호출 제한, Error = 클라이언트 표시용(요청 실패)
		Results = {
			Invalid = "올바르지 않은 요청입니다",
			WrongFaction = "이 진영은 무전을 쓸 수 없습니다",
			Fixed = "군인은 군 공용 주파수에서 바꿀 수 없습니다",
			Reserved = "군 공용 주파수에는 맞출 수 없습니다",
			NoClan = "활성 클랜이 없습니다",
			NoChannel = "그런 채널이 없습니다",
			NoTarget = "송신할 대상이 없습니다",
			NotAlive = "지금은 송신할 수 없습니다",
			NoVoice = "음성 자격이 없어 텍스트 무전만 쓸 수 있습니다",
			NoMic = "마이크 연결을 찾지 못했습니다",
			Congested = "무전이 혼잡합니다. 잠시 뒤에 다시 누르세요",
			Failed = "처리하지 못했습니다",
			Throttled = "잠시 뒤에 다시 시도하세요",
			Error = "요청에 실패했습니다",
		},
		OkTuned = "주파수를 맞췄습니다",
		OkLeft = "무전을 끊었습니다",
		OkClanJoined = "클랜 채널에 참가했습니다",
		OkClanLeft = "클랜 채널에서 나갔습니다",
		OkTarget = "송신 대상을 바꿨습니다",
	},

	-- 상점·소환·해금·괴수 선택 화면의 상세 정보(D-396, Logic/ItemDetail · Ui/ItemDetailView). 수치·무장 이름·기능 개수는 전부 데이터와 Config 에서 읽고 여기에는 라벨·단위·문장 틀만 둔다.
	-- %s 자리에는 Logic/ItemDetail 이 이미 쉼표·소수 자리를 맞춘 글자가 들어간다.
	ItemDetail = {
		Back = "← 목록", -- 상세 페이지 맨 위 왼쪽 버튼(목록으로 돌아간다)
		RowHint = "상세 ▸", -- 목록 줄 안내(줄을 누르면 상세 페이지가 열린다)
		Unavailable = "이 항목의 상세 정보가 없습니다",
		Sections = {
			Basic = "기본",
			Speed = "이동 속도",
			Weapons = "무장",
			Effects = "효과",
			Features = "기능",
		},
		Units = { Kmh = "km/h", Meter = "m" },
		Values = {
			WithUnit = "%s %s", -- 숫자, 단위
			Ammo = "%s발 (탄창 %s + 예비 %s)", -- 합계, 탄창, 예비
			Pellets = "%s (%s발 × %s)", -- 한 번에 나가는 총 피해, 펠릿 수, 펠릿 하나의 피해
			PercentUp = "+%s%%",
			PercentDown = "-%s%%",
			ListSeparator = ", ",
		},
		Labels = {
			Health = "체력",
			HealthWater = "체력 (물)",
			HealthLand = "체력 (육지)",
			MaxSpeed = "최대 이동 속도",
			MinFlightSpeed = "최소 비행 속도",
			SpeedGround = "지상 속도",
			SpeedWater = "물 속도",
			SpeedAir = "공중 속도",
			-- D-383: 실제 최고 속도 칸(SpeedKmh)이 비어 있는 기종과 괴수는 게임 속도를 종류 비율로 되돌린 "환산" 값이다(괴수는 전차 기준). 실제 값과 구별하려고 라벨에 표시한다.
			MaxSpeedEst = "최대 이동 속도(환산)",
			MinFlightSpeedEst = "최소 비행 속도(환산)",
			SpeedGroundEst = "지상 속도(전차 환산)",
			SpeedWaterEst = "물 속도(전차 환산)",
			SpeedAirEst = "공중 속도(전차 환산)",
			WeaponRange = "최대 사거리",
			WeaponDamage = "1발 피해",
			WeaponAmmo = "탑재량",
			WeaponSeat = "좌석",
			MeleeName = "근접 공격",
			MeleeDamage = "1회 피해",
			EffectHealth = "최대 체력",
			EffectSpeed = "최고 속도",
			EffectDetection = "괴수 감지 거리",
		},
		FireModes = { Auto = "자동 연사", Semi = "단발" },
		-- 기능 문구. 키 = Logic/ItemDetail.Features 의 기능 ID. Label = 줄 이름, Value = 값 틀(%s 자리는 기능 표가 정한다)
		Features = {
			Passengers = { Label = "승객석", Value = "%s석" },
			Flare = { Label = "플레어", Value = "%s발" },
			Radar = { Label = "레이더", Value = "탐지 반경 %s m" },
			DeckSummon = { Label = "항모 갑판 소환", Value = "항공기 소환 패드 %s곳" },
			DeckSpawn = { Label = "갑판 스폰 지점", Value = "%s곳" },
			CarrierRepair = {
				Label = "아군 함선 수리",
				Value = "반경 %s m · %s초마다 최대 체력의 %s%%",
			},
			GunReticle = { Label = "포신 방향 표시", Value = "있음 (자유 시점 포함)" },
			CoordinateFire = { Label = "좌표 사격", Value = "%s · 최대 %s m" },
			GuidedLock = { Label = "유도 미사일 락온", Value = "%s" },
			Flight = { Label = "비행", Value = "비행·착륙 전환" },
			WaterBound = { Label = "수생", Value = "육지에서 %s초마다 최대 체력의 %s%% 감소" },
			Ability = { Label = "특수 능력", Value = "%s · 재사용 %s초" },
			FireMode = { Label = "발사 방식", Value = "%s" },
			Zoom = { Label = "확대 조준", Value = "최대 %s배" },
			CoordinateShare = { Label = "좌표 공유", Value = "XYZ 좌표 확인 · 클랜 공유" },
			Camo = { Label = "위장막", Value = "있음" },
			WeaponMount = { Label = "무기 거치", Value = "%s" },
		},
	},

	-- 12단계 품질 설정(Logic/QualityUiState·Ui/QualitySettingsView). 버튼·패널 문구.
	Quality = {
		ButtonText = "설정", -- 설정 버튼 글자(터치·PC 공통)
		Title = "그래픽 품질",
		Close = "닫기",
		Levels = { -- 프리셋 이름(Config.Platform.Quality.Order 의 키)
			Low = "낮음",
			Medium = "보통",
			High = "높음",
		},
		LevelHints = { -- 줄 아래 설명
			Low = "그림자를 끄고 이펙트를 줄입니다(모바일 기본)",
			Medium = "그림자를 켜고 이펙트를 조금 줄입니다",
			High = "그림자를 켜고 기본 이펙트를 사용합니다(PC 기본)",
		},
		Current = "현재: %s", -- %s = 프리셋 이름
		Note = "이 기기에서만 적용되며 게임을 나가면 기본값으로 돌아갑니다",
	},

	-- 13단계 성능 보고(Logic/PerfReport). 경고 문구와 예산 항목 이름. 키 = Config.Perf.Budgets 의 키.
	Perf = {
		WarnLine = "[주의] %s %s / 예산 %s (%d%%)", -- 항목 이름, 측정값, 예산, 비율(%)
		OverLine = "[초과] %s %s / 예산 %s (%d%%)",
		NoBudget = "예산 없음", -- 예산이 정해지지 않은 항목
		Labels = {
			ServerHeartbeatAvgMs = "서버 Heartbeat 평균(ms)",
			ServerHeartbeatMaxMs = "서버 Heartbeat 최대(ms)",
			ClientFrameAvgMs = "클라이언트 프레임 평균(ms)",
			ClientFrameMobileAvgMs = "클라이언트 프레임 평균(모바일, ms)",
			ClientFrameMaxMs = "클라이언트 프레임 최대(ms)",
			MemoryMb = "서버 메모리(MB)",
			ClientMemoryMb = "클라이언트 메모리(MB)",
			RemoteCallsPerSecond = "리모트 호출(회/초)",
			PartsMap = "파트: 맵(도로·나무·기지)",
			PartsBuildings = "파트: 건물",
			PartsPieces = "파트: 건물 조각",
			PartsVehicles = "파트: 차량",
			PartsBuilds = "파트: 건설물",
			PartsOther = "파트: 기타",
			PartsTotal = "파트: 전체",
			ClientDebrisParts = "클라이언트 잔해·이펙트 파트",
		},
	},
}
