"""도구 전용 예외. code 는 리포트·결과 JSON 의 Errors 에 'code: message' 로 들어간다."""

CODES = (
    "BadInput",  # .json 형식 오류·이름 규칙 위반·GLB 가 깨졌거나 너무 큼
    "GridTooLarge",  # 격자 칸 수 상한 초과(Grid.MaxCellsPerFloor / MaxCells)
    "TooManyPieces",  # 조각 수 > Manifest.MaxPieces
    "NoGeometry",  # 임포트 결과 메시가 없음·삼각형 0
    "Timeout",  # 건물 하나가 Timeouts.BuildingSeconds 를 넘김
    "BlenderApi",  # Blender API 호출 실패(버전 차이 등)
)


class FractureError(Exception):
    def __init__(self, code: str, message: str) -> None:
        super().__init__(f"{code}: {message}")
        self.code = code
        self.message = message
