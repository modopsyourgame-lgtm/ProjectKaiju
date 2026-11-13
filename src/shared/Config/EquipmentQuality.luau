--!strict
return {
	GrayChannelDelta = 12, -- 임시값: RGB 0~255에서 같은 회색 계열로 보는 채널 차이
	BlockFraction = 0.6, -- 임시값: 기본 도형이 이 비율 이상이면 검토
	LowParts = 5, -- 임시값: 파트 수와 알려진 삼각형을 함께 본다
	LowTriangles = 1500, -- 임시값: 디테일 검토 기준
}
