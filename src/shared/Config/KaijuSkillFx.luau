--!strict
-- [Config 섹션: KaijuSkillFx] 괴수 스킬 이펙트(D-385, 클라이언트 표시 전용). 계획은 Logic/KaijuSkillFx, 실제 파트·입자는 Controllers/KaijuSkillFxController.
-- 게임 효과와 수치(피해·범위·지속·쿨다운)는 Config.KaijuAbilities 가 정하고 여기서는 바꾸지 않는다: 화면 크기·시간은 그 값을 읽어 맞춘다.
-- 스킬 → 효과 연결은 Skills[스킬 이름]. 스킬 이름은 Data/KaijuDesign 의 Ability 와 같고, "Submerge" 는 잠수·부상 전환 효과다.
-- 효과 한 줄의 필드 설명은 Logic/KaijuSkillFx 머리말. 색은 괴수 외형 색조(Tint)를 따르고 Colors 가 방식별로 고정 색을 섞는다. 전부 임시값이다.

return {
	Enabled = true, -- 임시값(불리언): 끄면 스킬 이펙트를 만들지 않는다
	MaxActive = 8, -- 임시값 (개): 동시에 살아 있는 스킬 이펙트 묶음 수 상한(품질 프리셋 EffectCapScale 을 곱한다)
	FxDistance = 900, -- 임시값 (studs): 카메라에서 이보다 먼 괴수의 스킬 이펙트는 만들지 않는다(거리별 생략)
	MaxRepeats = 12, -- 임시값 (회): 반복 효과(맥박)의 최대 횟수
	MaxParts = 80, -- 임시값 (개): 이펙트 파트(고리·구·가시·입자 발생기) 동시 상한. 넘으면 새 효과를 건너뛴다
	ParticleMinScale = 0.75, -- 임시값 (비율): 품질 프리셋 EffectCapScale 이 이 값 미만이면 입자 개수를 ParticleLowFraction 으로 줄인다(모바일 저사양)
	ParticleLowFraction = 0.4, -- 임시값 (비율)
	Tint = {
		MinSaturation = 0.45, -- 임시값: 어두운 괴수도 색이 보이도록 채도를 이 값 이상으로
		MinValue = 0.7, -- 임시값: 밝기를 이 값 이상으로
		Fallback = { 160, 160, 170 }, -- 임시값: 외형 색을 읽지 못했을 때
	},
	Colors = { -- 고정 색에 외형 색조를 Mix(0~1) 비율만큼 섞는다. Tint 방식은 색조 그대로.
		Ember = { Color = { 255, 150, 60 }, Mix = 0.35 }, -- 임시값
		Water = { Color = { 120, 190, 255 }, Mix = 0.3 }, -- 임시값
		Electric = { Color = { 120, 220, 255 }, Mix = 0.2 }, -- 임시값
		Wisp = { Color = { 210, 200, 255 }, Mix = 0.5 }, -- 임시값
	},
	Presets = { -- 입자 종류(ParticleEmitter 값): Size studs, Lifetime 초, Speed studs/초, Spread 도, Light 0~1
		Dust = { Size = 4, Lifetime = 1.2, Speed = 14, Spread = 80, Light = 0, Transparency = 0.5 }, -- 임시값
		Ember = { Size = 1.2, Lifetime = 1.4, Speed = 18, Spread = 60, Light = 0.8, Transparency = 0.1 }, -- 임시값
		Spark = { Size = 0.8, Lifetime = 0.5, Speed = 40, Spread = 180, Light = 1, Transparency = 0 }, -- 임시값
		Water = { Size = 2.5, Lifetime = 1, Speed = 22, Spread = 70, Light = 0.1, Transparency = 0.3 }, -- 임시값
		Wisp = { Size = 3, Lifetime = 1.6, Speed = 6, Spread = 180, Light = 0.4, Transparency = 0.4 }, -- 임시값
		Sparkle = { Size = 1.4, Lifetime = 1.1, Speed = 16, Spread = 180, Light = 0.9, Transparency = 0.1 }, -- 임시값
		Streak = { Size = 2, Lifetime = 0.5, Speed = 70, Spread = 12, Light = 0.2, Transparency = 0.4 }, -- 임시값
	},
	Ring = { Thickness = 1, StartTransparency = 0.35 }, -- 임시값: 고리 두께(studs), 시작 투명도(끝은 1)
	Pulse = { StartTransparency = 0.6 }, -- 임시값
	Shard = { Length = 7, Width = 0.7, Speed = 260 }, -- 임시값: 가시 길이·굵기(studs), 날아가는 속도(studs/초)
	Skills = {
		-- 돌진: 발밑 먼지(달리는 동안 계속) + 끝에 충격 고리
		Charge = {
			Effects = {
				{ Kind = "Burst", Preset = "Dust", At = "Ground", Count = 22, Seconds = 0.3 }, -- 임시값
				{ Kind = "Stream", Preset = "Dust", At = "Ground", Rate = 60, SecondsKey = "Duration" }, -- 임시값
				{
					Kind = "Ring",
					Mode = "Tint",
					At = "Ground",
					DelayKey = "Duration",
					Size = { Key = "Radius" },
					Seconds = 0.6, -- 임시값
				}, -- 임시값
			},
		},
		-- 촉수 감기: 물결 고리가 맥박처럼 퍼지고 물방울이 소용돌이친다
		Wrap = {
			Effects = {
				{
					Kind = "Ring",
					Mode = "Water",
					At = "Ground",
					Size = { Key = "Range", Scale = 0.5 }, -- 임시값
					Seconds = 0.9, -- 임시값
					Repeat = { EveryKey = "Interval", StopKey = "Duration" },
				}, -- 임시값
				{ Kind = "Stream", Preset = "Water", Mode = "Water", At = "Body", Rate = 24, SecondsKey = "Duration" }, -- 임시값
			},
		},
		-- 급강하: 바람 줄무늬 + 착지 먼지와 충격 고리
		Dive = {
			Effects = {
				{ Kind = "Stream", Preset = "Streak", At = "Body", Rate = 80, SecondsKey = "Duration" }, -- 임시값
				{ Kind = "Burst", Preset = "Dust", At = "Ground", DelayKey = "Duration", Count = 40, Seconds = 0.3 }, -- 임시값
				{
					Kind = "Ring",
					Mode = "Tint",
					At = "Ground",
					DelayKey = "Duration",
					Size = { Key = "Radius" },
					Seconds = 0.7, -- 임시값
				}, -- 임시값
			},
		},
		-- 지면 강타: 불꽃 색 충격 고리 + 먼지 + 불씨(화상 지속 동안), 맥박 고리
		Slam = {
			Effects = {
				{ Kind = "Burst", Preset = "Dust", At = "Ground", Count = 30, Seconds = 0.3 }, -- 임시값
				{ Kind = "Ring", Mode = "Ember", At = "Ground", Size = { Key = "Radius" }, Seconds = 0.7 }, -- 임시값
				{
					Kind = "Stream",
					Preset = "Ember",
					Mode = "Ember",
					At = "Ground",
					Rate = 20, -- 임시값
					SecondsKey = "Duration",
				}, -- 임시값
				{
					Kind = "Ring",
					Mode = "Ember",
					At = "Ground",
					Size = { Key = "Radius", Scale = 0.4 }, -- 임시값
					Seconds = 0.6, -- 임시값
					Repeat = { EveryKey = "Interval", StopKey = "Duration" },
				}, -- 임시값
			},
		},
		-- 가시 사격: 앞 원뿔 안으로 가시 여러 개 + 머리 쪽 불꽃
		Spikes = {
			Effects = {
				{
					Kind = "Shards",
					Mode = "Tint",
					At = "Head",
					CountKey = "Shots",
					ConeKey = "ConeDegrees",
					RangeKey = "Range",
					Seconds = 0.6, -- 임시값
				}, -- 임시값
				{ Kind = "Burst", Preset = "Spark", Mode = "Tint", At = "Head", Count = 12, Seconds = 0.3 }, -- 임시값
			},
		},
		-- 전자기 펄스: 몸에서 퍼지는 전기 구 껍질이 반복 + 전기 불꽃
		Emp = {
			Effects = {
				{
					Kind = "Pulse",
					Mode = "Electric",
					At = "Body",
					Size = { Key = "Radius" },
					Seconds = 1.2, -- 임시값
					Repeat = { Every = 1.5, StopKey = "Duration" }, -- 임시값
				}, -- 임시값
				{
					Kind = "Stream",
					Preset = "Spark",
					Mode = "Electric",
					At = "Body",
					Rate = 30, -- 임시값
					SecondsKey = "Duration",
				}, -- 임시값
			},
		},
		-- 위상 이동: 연한 안개 조각이 계속 일렁인다
		Phase = {
			Effects = {
				{ Kind = "Burst", Preset = "Wisp", Mode = "Wisp", At = "Body", Count = 20, Seconds = 0.4 }, -- 임시값
				{ Kind = "Stream", Preset = "Wisp", Mode = "Wisp", At = "Body", Rate = 40, SecondsKey = "Duration" }, -- 임시값
			},
		},
		-- 변신: 반짝임 폭발 + 변신 시간 동안 반짝임 + 바닥 고리
		Mimic = {
			Effects = {
				{ Kind = "Burst", Preset = "Sparkle", Mode = "Wisp", At = "Body", Count = 60, Seconds = 0.4 }, -- 임시값
				{
					Kind = "Stream",
					Preset = "Sparkle",
					Mode = "Wisp",
					At = "Body",
					Rate = 40, -- 임시값
					SecondsKey = "Transition",
				}, -- 임시값
				{ Kind = "Ring", Mode = "Wisp", At = "Ground", Size = { Value = 20 }, Seconds = 0.8 }, -- 임시값
			},
		},
		-- 잠수·부상(Wrap 괴수): 물보라 + 물결 고리
		Submerge = {
			Effects = {
				{ Kind = "Burst", Preset = "Water", Mode = "Water", At = "Ground", Count = 30, Seconds = 0.4 }, -- 임시값
				{ Kind = "Ring", Mode = "Water", At = "Ground", Size = { Value = 24 }, Seconds = 0.8 }, -- 임시값
			},
		},
	},
}
