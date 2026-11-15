--!strict
return {
	Layout = { Width = 94, TouchWidth = 44, Height = 44, Margin = 2, ScanStep = 4, Anchor = { 0.96, 0.3 } }, -- 임시값 (px)
	ChannelPrefix = "KaijuClan_",
	SyncInterval = 1, -- 임시값 (초)
	RetryInterval = 10, -- 임시값 (초): 채팅 초기화 재시도
	PingLifetime = 30, -- 임시값 (초)
	MaxDistance = 3500, -- 임시값 (studs): 본인에게서 공유 가능한 거리
	MinY = -1000, -- 임시값
	MaxY = 5000, -- 임시값 (studs): Y는 월드 높이, X/Z는 000~999
	Color = { 255, 45, 45 }, -- 임시값
	Radius = 4, -- 임시값 (studs)
	NearFadeStart = 12, -- 임시값 (studs): 카메라 주변의 큰 월드 표시는 감춘다.
	NearFadeEnd = 24, -- 임시값 (studs): 이 거리부터 원래 투명도
	Transparency = 0.45, -- 임시값
	MarkerWidth = 200, -- 임시값
	MarkerHeight = 48, -- 임시값 (px)
	TextSize = 16, -- 임시값 (px)
	Margin = 12, -- 임시값
	Top = 100, -- 임시값
	Bottom = 180, -- 임시값 (px): 화면 밖 목표 방향 표시 안전 영역
	ButtonWidth = 112, -- 임시값
	ButtonHeight = 44, -- 임시값
	Gap = 6, -- 임시값 (px)
	ButtonTop = 116, -- 임시값
	DisplayOrder = 44, -- 임시값
	Text = {
		TouchChat = "채팅",
		TouchShare = "위치",
		Chat = "클랜 채팅",
		Share = "내 위치 공유",
		None = "클랜 가입 필요",
		Sent = "위치 공유됨",
		Unavailable = "채팅 준비 중",
		Invalid = "공유할 수 없는 좌표",
		Coordinate = "X %03d Y %d Z %03d",
		Ping = "[클랜] %s → X %03d Y %d Z %03d",
	},
}
