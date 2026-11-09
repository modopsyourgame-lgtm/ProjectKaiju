--!strict
-- [Config 섹션: Debug] 개발용 설정. 출시 전에 검토한다.

return {
	LogLevel = "Info", -- 임시값: "Debug" | "Info" | "Warn" | "Error"

	-- 플레이스홀더 모델 이름표(BillboardGui)
	ShowPlaceholderLabels = true, -- 임시값: 실제 모델로 교체한 뒤에는 끄거나 무시된다
	PlaceholderLabelMaxDistance = 400, -- 임시값 (studs)

	-- true 면 서비스 Init/Start 에서 오류가 나면 서버 부팅을 중단한다(개발 중 오류를 놓치지 않기 위한 옵션)
	FailFastOnServiceError = false, -- 임시값
}
