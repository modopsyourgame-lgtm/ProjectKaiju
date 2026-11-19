--!strict
-- Template: 몸 구조 템플릿(Config.KaijuTemplates.Templates 의 키: Quadruped 사족 · Biped 이족 · Serpent 뱀형 · Flyer 비행형 · Other 기타). 새 괴수도 한 줄만 정하면 같은 절단·관절·모션 체계를 쓴다(D-384).
-- Tint: 외형 색조 { r, g, b }(스킬 이펙트 색에 쓴다, Logic/KaijuSkillFx.tint 가 채도·밝기를 올린다). 텍스처 색은 클라이언트가 읽을 수 없어 외형 렌더를 보고 정한 임시값이다(D-385).
-- Tint: 외형 색조 { r, g, b }(스킬 이펙트 색에 쓴다, Logic/KaijuSkillFx.tint 가 채도·밝기를 올린다). 텍스처 색은 클라이언트가 읽을 수 없어 외형 렌더를 보고 정한 임시값이다(D-385).
-- Tint: 외형 색조 { r, g, b }(스킬 이펙트 색에 쓴다, Logic/KaijuSkillFx.tint 가 채도·밝기를 올린다). 텍스처 색은 클라이언트가 읽을 수 없어 외형 렌더를 보고 정한 임시값이다(D-385).
-- 진행 데이터의 NonBio 키는 기존 해금과 업그레이드에 쓰인다. 실제 모델 이름은 Mech로 통일한다.
return {
	Bio_Land_T1 = {
		Asset = "Bio_Land_T1",
		Size = "Land",
		Template = "Quadruped",
		Tint = { 122, 90, 64 },
		Ability = "Charge",
	},
	Bio_Land_T2 = {
		Asset = "Bio_Land_T1",
		Size = "Land",
		Template = "Quadruped",
		Tint = { 122, 90, 64 },
		Ability = "Charge",
		Texture = "Bio_Land_T2",
	},
	Bio_Sea_T1 = { Asset = "Bio_Sea_T1", Size = "Sea", Template = "Serpent", Tint = { 40, 90, 130 }, Ability = "Wrap" },
	Bio_Sea_T2 = {
		Asset = "Bio_Sea_T1",
		Size = "Sea",
		Template = "Serpent",
		Tint = { 40, 90, 130 },
		Ability = "Wrap",
		Texture = "Bio_Sea_T2",
	},
	Bio_Air_T1 = { Asset = "Bio_Air_T1", Size = "Air", Template = "Flyer", Tint = { 130, 50, 70 }, Ability = "Dive" },
	Bio_Air_T2 = {
		Asset = "Bio_Air_T1",
		Size = "Air",
		Template = "Flyer",
		Tint = { 130, 50, 70 },
		Ability = "Dive",
		Texture = "Bio_Air_T2",
	},
	NonBio_Land_T1 = {
		Asset = "Mech_Land_T1",
		Size = "Land",
		Template = "Quadruped",
		Tint = { 150, 64, 44 },
		Ability = "Slam",
	},
	Mech_Land_T2 = {
		Asset = "Mech_Land_T1",
		Size = "Land",
		Template = "Quadruped",
		Tint = { 150, 64, 44 },
		Ability = "Slam",
		Texture = "Mech_Land_T2",
	},
	NonBio_Sea_T1 = {
		Asset = "Mech_Sea_T1",
		Size = "Sea",
		Template = "Other",
		Tint = { 150, 44, 56 },
		Ability = "Spikes",
	},
	Mech_Sea_T2 = {
		Asset = "Mech_Sea_T1",
		Size = "Sea",
		Template = "Other",
		Tint = { 150, 44, 56 },
		Ability = "Spikes",
		Texture = "Mech_Sea_T2",
	},
	NonBio_Air_T1 = {
		Asset = "Mech_Air_T1",
		Size = "Air",
		Template = "Other",
		Tint = { 50, 100, 170 },
		Ability = "Emp",
	},
	Mech_Air_T2 = {
		Asset = "Mech_Air_T1",
		Size = "Air",
		Template = "Other",
		Tint = { 50, 100, 170 },
		Ability = "Emp",
		Texture = "Mech_Air_T2",
	},
	Mech_Veil_T1 = {
		Asset = "Mech_Veil_T1",
		Size = "Veil",
		Template = "Other",
		Tint = { 190, 190, 205 },
		Ability = "Phase",
	},
	Bio_Mimic_T1 = {
		Asset = "Bio_Mimic_T1",
		Size = "Land",
		Template = "Quadruped",
		Tint = { 70, 85, 120 },
		Ability = "Mimic",
	},
}
