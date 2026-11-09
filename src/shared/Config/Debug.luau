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
}
