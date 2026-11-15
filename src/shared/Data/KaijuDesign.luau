--!strict
-- 진행 데이터의 NonBio 키는 기존 해금과 업그레이드에 쓰인다. 실제 모델 이름은 Mech로 통일한다.
return {
	Bio_Land_T1 = { Asset = "Bio_Land_T1", Size = "Land", Ability = "Charge" },
	Bio_Land_T2 = { Asset = "Bio_Land_T1", Size = "Land", Ability = "Charge", Texture = "Bio_Land_T2" },
	Bio_Sea_T1 = { Asset = "Bio_Sea_T1", Size = "Sea", Ability = "Wrap" },
	Bio_Sea_T2 = { Asset = "Bio_Sea_T1", Size = "Sea", Ability = "Wrap", Texture = "Bio_Sea_T2" },
	Bio_Air_T1 = { Asset = "Bio_Air_T1", Size = "Air", Ability = "Dive" },
	Bio_Air_T2 = { Asset = "Bio_Air_T1", Size = "Air", Ability = "Dive", Texture = "Bio_Air_T2" },
	NonBio_Land_T1 = { Asset = "Mech_Land_T1", Size = "Land", Ability = "Slam" },
	Mech_Land_T2 = { Asset = "Mech_Land_T1", Size = "Land", Ability = "Slam", Texture = "Mech_Land_T2" },
	NonBio_Sea_T1 = { Asset = "Mech_Sea_T1", Size = "Sea", Ability = "Spikes" },
	Mech_Sea_T2 = { Asset = "Mech_Sea_T1", Size = "Sea", Ability = "Spikes", Texture = "Mech_Sea_T2" },
	NonBio_Air_T1 = { Asset = "Mech_Air_T1", Size = "Air", Ability = "Emp" },
	Mech_Air_T2 = { Asset = "Mech_Air_T1", Size = "Air", Ability = "Emp", Texture = "Mech_Air_T2" },
	Mech_Veil_T1 = { Asset = "Mech_Veil_T1", Size = "Veil", Ability = "Phase" },
	Bio_Mimic_T1 = { Asset = "Bio_Mimic_T1", Size = "Land", Ability = "Mimic" },
}
