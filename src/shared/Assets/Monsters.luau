--!strict
-- 저장 키는 그대로 유지하며 실제 모델은 Design.Asset의 이름을 사용한다.
local function box(id: string, label: string, x: number, y: number, z: number)
	return {
		Label = id .. " (" .. label .. ")",
		Shape = "Box",
		Size = { x, y, z },
		Parts = { { Name = "HumanoidRootPart", Kind = "Part", Offset = { 0, 0, 0 }, Size = { 4, 4, 4 } } },
	}
end
return {
	Bio_Land_T1 = box("Bio_Land_T1", "보르크", 14, 26, 10),
	Bio_Land_T2 = box("Bio_Land_T2", "보르크", 14, 26, 10),
	Bio_Sea_T1 = box("Bio_Sea_T1", "레비아", 16, 16, 44),
	Bio_Sea_T2 = box("Bio_Sea_T2", "레비아", 16, 16, 44),
	Bio_Air_T1 = box("Bio_Air_T1", "스카이만타", 34, 10, 16),
	Bio_Air_T2 = box("Bio_Air_T2", "스카이만타", 34, 10, 16),
	NonBio_Land_T1 = box("NonBio_Land_T1", "몰튼", 14, 26, 10),
	Mech_Land_T2 = box("Mech_Land_T2", "몰튼", 14, 26, 10),
	NonBio_Sea_T1 = box("NonBio_Sea_T1", "리프워든", 16, 16, 44),
	Mech_Sea_T2 = box("Mech_Sea_T2", "리프워든", 16, 16, 44),
	NonBio_Air_T1 = box("NonBio_Air_T1", "프리즘", 34, 10, 16),
	Mech_Air_T2 = box("Mech_Air_T2", "프리즘", 34, 10, 16),
	Mech_Veil_T1 = box("Mech_Veil_T1", "베일", 14, 26, 10),
	Bio_Mimic_T1 = box("Bio_Mimic_T1", "미믹", 14, 26, 10),
}
