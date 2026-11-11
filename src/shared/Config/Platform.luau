--!strict
-- [Config 섹션: Platform] PC/모바일 분기 설정. 모바일 판정은 클라이언트가 한다(터치 가능 + 키보드·마우스를 다 갖춘 PC 형태가 아님).
-- 12단계: Quality 표(품질 프리셋)를 추가했다. 계약 docs/stages/stage-12-13.md §3~§4.
-- 구 키(Mobile/Pc 의 GraphicsQualityLevel·ViewDistanceScale·NameplateMaxDistance)는 적용되지 않는다 — 엔진이 스크립트에서 못 바꾸거나(RenderSettings.QualityLevel 은 Studio 전용,
-- 스트리밍 반경은 PluginOrOpenCloud) 대상이 없어서다(D-308). 값은 호환을 위해 둔다. 실제로 적용되는 것은 UiScale(각 View 가 읽음)과 Quality 프리셋이다.
-- DebrisScale 구 키는 QualityController 가 없을 때(시험·초기화 전)의 대체값으로만 쓰인다.

return {
	Mobile = {
		GraphicsQualityLevel = 4, -- 임시값: (미적용) 그래픽 품질 레벨(1~10)
		ViewDistanceScale = 0.6, -- 임시값: (미적용) 표시 거리 배율
		NameplateMaxDistance = 150, -- 임시값 (studs): (미적용)
		UiScale = 1.2, -- 임시값: 터치 버튼 등 UI 확대 배율
		DebrisScale = 0.5, -- 임시값: 9a 건물 파괴 잔해 연출 개수 배율(PC = 1). QualityController 가 없을 때의 대체값
	},
	Pc = {
		GraphicsQualityLevel = 0, -- 임시값: (미적용)
		ViewDistanceScale = 1.0, -- 임시값: (미적용)
		NameplateMaxDistance = 400, -- 임시값 (studs): (미적용)
		UiScale = 1.0, -- 임시값
		DebrisScale = 1.0, -- 임시값: 9a 건물 파괴 잔해 연출 개수 배율. QualityController 가 없을 때의 대체값
	},

	-- 12-다 품질 프리셋(클라이언트 로컬 렌더 설정, 세션 한정·영속 저장 없음). 서버 권한 상태는 건드리지 않는다.
	-- 프리셋 키 = 클라이언트가 실제로 바꿀 수 있는 것만:
	--   ShadowsEnabled   → Lighting.GlobalShadows            (불리언)
	--   TerrainDecoration → Terrain.Decoration                (불리언, 풀 장식)
	--   FogEnd           → Lighting.FogEnd (studs, 0 = 원래 값 유지) — 표시 거리 대신 안개로 먼 곳을 가린다
	--   DebrisScale      → 9a 잔해 연출 개수 배율(DebrisController 가 곱한다)
	--   EffectCapScale   → 이펙트 동시 상한 배율(CombatFx.MaxLiveParts · Projectile.Client.MaxLiveProjectiles/MaxLiveExplosions 에 곱한다. 최소 1)
	Quality = {
		Order = { "Low", "Medium", "High" }, -- 고정값: 설정 UI 줄 순서(낮은 것부터)
		Default = { Mobile = "Low", Pc = "High" }, -- 사양: 모바일 자동 감지 시 기본 Low, PC 는 High
		Presets = {
			Low = {
				ShadowsEnabled = false, -- 임시값(불리언)
				TerrainDecoration = false, -- 임시값(불리언)
				FogEnd = 1500, -- 임시값 (studs)
				DebrisScale = 0.5, -- 임시값
				EffectCapScale = 0.5, -- 임시값
			},
			Medium = {
				ShadowsEnabled = true, -- 임시값(불리언)
				TerrainDecoration = false, -- 임시값(불리언)
				FogEnd = 3000, -- 임시값 (studs)
				DebrisScale = 0.75, -- 임시값
				EffectCapScale = 0.75, -- 임시값
			},
			High = {
				ShadowsEnabled = true, -- 임시값(불리언)
				TerrainDecoration = true, -- 임시값(불리언)
				FogEnd = 0, -- 임시값 (studs): 0 = 원래 값 유지
				DebrisScale = 1.0, -- 임시값
				EffectCapScale = 1.0, -- 임시값
			},
		},
		MinEffectCap = 1, -- 임시값 (개): 배율을 곱한 이펙트 상한의 하한(0 이 되어 이펙트가 통째로 사라지지 않게)
	},
}
