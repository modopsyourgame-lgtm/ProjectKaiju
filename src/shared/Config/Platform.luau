--!strict
-- [Config 섹션: Platform] PC/모바일 분기 설정. 적용 로직은 12단계(모바일 점검)에서 완성한다.
-- 모바일 판정은 클라이언트가 한다(터치 가능 + 키보드 없음).

return {
	Mobile = {
		GraphicsQualityLevel = 4, -- 임시값: 그래픽 품질 레벨(1~10)
		ViewDistanceScale = 0.6, -- 임시값: 표시 거리 배율(PC = 1). 안개·이름표·감지 표시 등에 곱한다
		NameplateMaxDistance = 150, -- 임시값 (studs)
		UiScale = 1.2, -- 임시값: 터치 버튼 등 UI 확대 배율
		DebrisScale = 0.5, -- 임시값: 9a 건물 파괴 잔해 연출 개수 배율(PC = 1). 이벤트당 조각 수와 동시 잔해 상한에 곱한다
	},
	Pc = {
		GraphicsQualityLevel = 0, -- 임시값: 0 = 사용자 설정을 그대로 둔다
		ViewDistanceScale = 1.0, -- 임시값
		NameplateMaxDistance = 400, -- 임시값 (studs)
		UiScale = 1.0, -- 임시값
		DebrisScale = 1.0, -- 임시값: 9a 건물 파괴 잔해 연출 개수 배율
	},
}
