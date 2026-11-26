--!strict
return {
	Enabled = true,
	SmoothTime = 0.12, -- 임시값 (초)
	Priority = 2, -- 임시값: 보행 팔 흔들림 위에 파지 적용
	SupportRatio = 0.32, -- 임시값: 총 길이에 비례한 왼손 전방 위치
	SupportMax = 0.9, -- 임시값
	SupportMin = 0.35, -- 임시값 (studs)
	ByClass = {
		Rifle = { Grip = { 0.65, 0.35, -0.65 }, Support = { -0.22, 0, 0 } }, -- 임시값: 어깨에 개머리판, 양손 파지
		Shotgun = { Grip = { 0.65, 0.3, -0.65 }, Support = { -0.22, 0, 0 } }, -- 임시값
		Smg = { Grip = { 0.5, 0.3, -0.85 }, Support = { -0.18, 0, 0 } }, -- 임시값
		Pistol = { Grip = { 0.25, 0.35, -1.25 }, Support = { -0.12, -0.05, 0.08 } }, -- 임시값: 양손 겹쳐 쥐기
		Launcher = { Grip = { 0.75, 0.55, -1.1 }, Support = { -0.3, 0, 0 } }, -- 임시값: D-398 휴대용 로켓 발사기. 긴 발사관을 어깨 위에 얹고(중심이 앞으로 1.1) 양손 파지
	},
}
