--!strict
-- [Config 섹션: Net] 리모트(클라이언트↔서버 통신) 관련 수치.

return {
	-- ReplicatedStorage 아래에 리모트를 모아 두는 폴더 이름
	RemotesFolderName = "Remotes",

	-- 클라이언트당·리모트별 호출 제한(토큰 버킷). 초과분은 서버가 조용히 버린다.
	RateLimit = {
		DefaultPerSecond = 20, -- 임시값: 초당 허용 호출 수
		DefaultBurst = 40, -- 임시값: 한 번에 몰아서 허용되는 최대 호출 수
	},

	-- 리모트별 예외. 키는 Names.Remote 의 값(tests/unit/faction/stage1_consistency.spec 가 존재를 검사).
	RateLimitOverrides = {
		["Faction.Select"] = { PerSecond = 1, Burst = 3 }, -- 임시값: 진영 선택/전환 요청(전환마다 캐릭터가 제거되므로 낮게)
		["Faction.GetState"] = { PerSecond = 1, Burst = 3 }, -- 임시값: 접속 시 초기 상태 조회
		["Shop.Purchase"] = { PerSecond = 2, Burst = 4 }, -- 임시값: 상품 구매(클릭 연타·잘못된 반복 요청 방지)
		["Shop.Upgrade"] = { PerSecond = 2, Burst = 4 }, -- 임시값: 괴수 업그레이드
		["Data.GetProfile"] = { PerSecond = 1, Burst = 3 }, -- 임시값: 접속 시 프로필 보기 조회
		["Clan.GetState"] = { PerSecond = 1, Burst = 3 }, -- 임시값: 클랜 상태 조회
		["Clan.Create"] = { PerSecond = 1, Burst = 2 }, -- 임시값: 클랜 만들기(실제 간격은 Config.Clan.CreateCooldown 이 더 강하게 막는다)
		["Clan.Join"] = { PerSecond = 1, Burst = 3 }, -- 임시값: 목록에서 가입
		["Clan.JoinByName"] = { PerSecond = 1, Burst = 3 }, -- 임시값: 이름으로 가입
		["Clan.Leave"] = { PerSecond = 1, Burst = 3 }, -- 임시값: 탈퇴
		["Clan.Delete"] = { PerSecond = 1, Burst = 2 }, -- 임시값: 클랜 삭제
		["Clan.AddChannel"] = { PerSecond = 1, Burst = 3 }, -- 임시값: 무전 하위 채널 추가
		["Clan.RemoveChannel"] = { PerSecond = 1, Burst = 3 }, -- 임시값: 무전 하위 채널 삭제
		-- 4단계 전투. 발사는 가장 빠른 무기의 분당 발사수/60 × 여유(Config.Combat 의 허용 오차·지터 흡수)보다 커야 한다(tests/unit/combat/combat_config.spec 가 검사).
		["Combat.Fire"] = { PerSecond = 24, Burst = 36 }, -- 임시값: 최대 800발/분(13.3/초) × 약 1.8 여유
		["Combat.Reload"] = { PerSecond = 2, Burst = 4 }, -- 임시값: 재장전 요청
		["Combat.Equip"] = { PerSecond = 6, Burst = 10 }, -- 임시값: 무기 장착(휠을 빨리 돌려도 서버가 마지막 것만 의미 있게 처리)
		["Combat.GetState"] = { PerSecond = 1, Burst = 3 }, -- 임시값: 접속·스폰 직후 무기 상태 조회
		-- 5a 괴수. 공격은 가장 짧은 쿨다운(Family 최소 쿨다운 ÷ 최대 AttackRate)의 초당 횟수 × 여유보다 커야 한다(tests/unit/monster/monster_config.spec 가 검사).
		["Monster.Select"] = { PerSecond = 2, Burst = 4 }, -- 임시값: 괴수 선택·확인
		["Monster.GetState"] = { PerSecond = 1, Burst = 3 }, -- 임시값: 접속·진영 변경 직후 선택 상태 조회
		["Monster.Attack"] = { PerSecond = 4, Burst = 6 }, -- 임시값: 근접 공격(쿨다운 약 0.86초 = 초당 1.2회 × 여유)
		-- 5b 비행. 전환은 Config.Monster.Flight.ToggleCooldown 마다 한 번이 최대이므로 초당 1/쿨다운 × 여유보다 커야 한다(tests/unit/detectflight/detectflight_config.spec 가 검사). Detection.State 는 서버→클라이언트라 제한이 없다.
		["Monster.ToggleFlight"] = { PerSecond = 3, Burst = 4 }, -- 임시값: 비행/착륙 전환(쿨다운 0.75초 = 초당 약 1.3회 × 여유)
		["Monster.Ability"] = { PerSecond = 3, Burst = 4 }, -- 임시값
		-- 6a 차량. 소환은 Config.Vehicle.Summon.Cooldown(10초)이 실제 제한이라 호출 제한은 연타 방지용이다. 조회는 클라이언트가 Config.Vehicle.Client.SnapshotPollSeconds(2초)마다 부른다.
		["Equipment.SelectRifle"] = { PerSecond = 2, Burst = 3 }, -- 임시값
		["Equipment.Preview"] = { PerSecond = 3, Burst = 4 }, -- 임시값
		["Vehicle.Summon"] = { PerSecond = 1, Burst = 3 }, -- 임시값: 차량 소환 요청
		["Vehicle.Gear"] = { PerSecond = 2, Burst = 3 }, -- 임시값
		["Vehicle.Board"] = { PerSecond = 3, Burst = 4 }, -- 임시값: 좌석 전환 연타 제한
		["Vehicle.Exit"] = { PerSecond = 3, Burst = 5 }, -- 임시값: 터치 하차 버튼(연타해도 서버는 좌석이 있을 때만 처리)
		["Vehicle.GetState"] = { PerSecond = 1, Burst = 3 }, -- 임시값: 소환 창 상태 조회
		-- 6b 차량 무기. 발사는 가장 빠른 차량 무기의 분당 발사수/60 × 여유보다 커야 한다(tests/unit/projectile/projectile_config.spec 가 검사). 조준은 Config.Projectile.Client.AimSendInterval 마다.
		["Vehicle.Fire"] = { PerSecond = 12, Burst = 18 }, -- 임시값: 6c 전투기 기관포 최대 420발/분(7/초) × 약 1.7 여유(6b 는 6/10 이었다)
		["Vehicle.Reload"] = { PerSecond = 2, Burst = 4 }, -- 임시값: 차량 무기 재장전 요청
		["Vehicle.Aim"] = { PerSecond = 20, Burst = 30 }, -- 임시값: 포탑 조준 방향(0.1초 간격 = 10/초 × 2 여유)
		["Vehicle.WeaponGetState"] = { PerSecond = 1, Burst = 3 }, -- 임시값: 탑승·재접속 직후 차량 무기 상태 조회
		-- 7a 함선. 항행 마스크는 클라이언트가 접속 뒤 한 번(실패 시 Config.Ship.Client.NavFetchRetrySeconds 간격 재시도)만 부른다. 응답이 약 40KB 라 연타를 막는다.
		["Ship.GetNavMask"] = { PerSecond = 1, Burst = 2 }, -- 임시값: 함선 항행 마스크 조회
		-- 7b 항모 스폰 선택. 조회는 클라이언트가 Config.Carrier.Client.PollSeconds(2초)마다, 선택은 사용자가 누를 때만 부른다.
		["Spawn.GetChoices"] = { PerSecond = 1, Burst = 3 }, -- 임시값: 스폰 선택 창 상태 조회
		["Spawn.SetChoice"] = { PerSecond = 2, Burst = 4 }, -- 임시값: 스폰 위치 선택(연타 방지)
		-- 10a 파밍. 파밍 지점 상호작용은 ProximityPrompt(서버 이벤트)라 제한은 Config.Farm.Player.Cooldown 이 한다. 조회는 차고 창이 Config.Farm.Client.SnapshotPollSeconds(2초)마다 부른다. 민간 차량 소환은 기존 Vehicle.Summon 제한(1/3)을 쓴다.
		["Farm.GetState"] = { PerSecond = 1, Burst = 3 }, -- 임시값: 차고 창 상태 조회
		-- 10b 건설·개조. 설치·개조는 Config.Build.Place.Cooldown·Config.Mod.Install.Cooldown 이 실제 제한이라 호출 제한은 연타 방지용이다. 조회는 창이 열려 있는 동안 Config.Build.Client·Config.Mod.Client.SnapshotPollSeconds(2초)마다 부른다.
		["Build.GetState"] = { PerSecond = 1, Burst = 3 }, -- 임시값: 건설 메뉴 상태 조회
		["Build.Place"] = { PerSecond = 2, Burst = 4 }, -- 임시값: 건설물 설치 요청
		["Build.Remove"] = { PerSecond = 2, Burst = 4 }, -- 임시값: 건설물 철거 요청
		-- D-403 정제소. 조회는 창이 열려 있는 동안 Config.Refinery.Client.SnapshotPollSeconds(3초)마다 부른다. 기부·소환은 연타 방지용(실제 제한은 소환 쿨다운·잔액).
		["Refinery.GetState"] = { PerSecond = 1, Burst = 3 }, -- 임시값: 정제소 창 상태 조회
		["Refinery.Donate"] = { PerSecond = 2, Burst = 4 }, -- 임시값: 기부 요청
		["Refinery.Bookmark"] = { PerSecond = 2, Burst = 4 }, -- 임시값: 북마크 설정·해제
		["Refinery.Summon"] = { PerSecond = 1, Burst = 3 }, -- 임시값: 정제소 소환 요청
		["Mod.GetState"] = { PerSecond = 1, Burst = 3 }, -- 임시값: 개조 탭 상태 조회
		["Mod.Install"] = { PerSecond = 1, Burst = 3 }, -- 임시값: 개조 설치 요청
		-- 11단계 무전. 송신 키 눌림(true)만 호출 제한을 받는다(연타 방지용). 뗌(false)은 RadioService 가 Net.onServerEvent 의 limitExempt 로 제한에서 빼서, 연타 중에도 마지막 뗌이 버려져 송신이 남는 일이 없다. 조회는 클라이언트가 접속 직후와 서버 미준비일 때만(Config.Radio.Client.SnapshotRetrySeconds) 부른다.
		["Radio.GetState"] = { PerSecond = 1, Burst = 3 }, -- 임시값: 무전 패널 상태 조회
		["Radar.Lock"] = { PerSecond = 2, Burst = 3 }, -- 임시값: 레이더 목표 지정
		["Radio.SendGrid"] = { PerSecond = 0.5, Burst = 1 }, -- 임시값: 망원경 좌표 전송
		["Clan.Ping"] = { PerSecond = 0.5, Burst = 1 }, -- 임시값: 클랜 위치 공유
		["Vehicle.Prepare"] = { PerSecond = 4, Burst = 6 }, -- 임시값
		["AirLock.Select"] = { PerSecond = 3, Burst = 5 }, -- 임시값(D-400): 공중 표적 유도탄 선택 알림(클라이언트가 Config.AirLock.Ui.SendInterval 마다 다시 보낸다)
		["Flare.Launch"] = { PerSecond = 3, Burst = 4 }, -- 임시값: 플레어 발사 요청(실제 간격은 Config.Flare.Cooldown 이 서버에서 막는다. 호출 제한은 연타 방지용이며 1/Cooldown 보다 커야 한다)
		["Radio.Tune"] = { PerSecond = 2, Burst = 6 }, -- 임시값: 주파수 맞추기(+/- 버튼을 빠르게 눌러도 서버는 마지막 값만 의미 있게 처리)
		["Radio.JoinClanChannel"] = { PerSecond = 2, Burst = 4 }, -- 임시값: 클랜 하위 채널 참가·나가기
		["Radio.SetTarget"] = { PerSecond = 2, Burst = 4 }, -- 임시값: 송신 대상 바꾸기
		["Radio.Transmit"] = { PerSecond = 6, Burst = 10 }, -- 임시값: 송신 키 눌림 의도(초당 3번 누르는 연타 × 여유). 뗌(false)은 제한 제외
	} :: { [string]: { PerSecond: number?, Burst: number? } },
}
