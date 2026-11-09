--!strict
-- [Config 섹션: Debug] 개발용 설정. 출시 전에 검토한다.

return {
	LogLevel = "Info", -- 임시값: "Debug" | "Info" | "Warn" | "Error"

	-- 플레이스홀더 모델 이름표(BillboardGui)
	ShowPlaceholderLabels = true, -- 임시값: 실제 모델로 교체한 뒤에는 끄거나 무시된다
	PlaceholderLabelMaxDistance = 400, -- 임시값 (studs)

	-- true 면 서비스 Init/Start 에서 오류가 나면 서버 부팅을 중단한다(개발 중 오류를 놓치지 않기 위한 옵션)
	FailFastOnServiceError = false, -- 임시값

	-- Studio(RunService:IsStudio())에서만: 프로필을 불러올 때 포인트가 이 값보다 적으면 이 값까지 채운다(상점 시험용).
	-- 라이브 서버에서는 절대 지급하지 않는다. 0 이면 끈다. 출시 전에 0 으로 두거나 그대로 둬도 라이브에는 영향이 없다.
	StudioStartPoints = 100000, -- 임시값 (포인트)

	-- 2b단계 클랜(전부 임시값, 라이브에서도 안전한 진단용)
	ClanVerboseLog = false, -- 임시값(불리언): true 면 클랜 동기화(메시지 수신·재조회·포인터 검증·발행)를 Debug 로그로 자세히 남긴다
	ClanDisableMessaging = false, -- 임시값(불리언): true 면 MessagingService 구독·발행을 하지 않고 TTL 재조회만 쓴다(Studio 에서 MessagingService 가 안 될 때)

	-- 3b단계 맵 생성 진단(전부 임시값 불리언, 시험·Studio 빠른 확인용. 라이브에서는 모두 false)
	MapSkipTerrain = false, -- 임시값(불리언): true 면 Terrain 단계를 건너뛴다(계획·인스턴스·스폰만 확인할 때)
	MapSkipInstances = false, -- 임시값(불리언): true 면 인스턴스 생성 단계를 건너뛴다
	MapLogVerbose = false, -- 임시값(불리언): true 면 타일·배치 단위로 자세히 Debug 로그를 남긴다
}
