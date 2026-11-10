--!strict
-- [Assets 섹션: Destruction] 9a단계 건물 조각 플레이스홀더. 회색 박스만(디자인 추측 금지). 조각마다 크기는 manifest 의 경계 상자(Size)가 우선한다(PieceFactory 가 buildPart 옵션으로 적용).
-- 수가 많으므로 이름표 없음(ShowLabel = false). 실제 조각 모델은 ServerStorage/Models/Buildings/<건물명>/<조각명> 으로 교체한다(docs/MANIFEST_FORMAT.md, docs/ASSET_GUIDE.md).

return {
	MapPiece_Box = { Label = "MapPiece_Box (건물 조각)", Shape = "Box", Size = { 8, 12, 4 }, ShowLabel = false }, -- 임시값
}
