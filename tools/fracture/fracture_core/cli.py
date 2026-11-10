"""blender_main.py 의 명령줄 해석(Blender 가 넘기는 인자 중 '--' 뒤쪽만)."""
from __future__ import annotations

from .errors import FractureError

_COMMANDS = ("run", "selftest")

# 값을 받는 옵션 → 결과 키
_VALUE_OPTIONS = {
    "--command": "Command",
    "--config": "Config",
    "--result": "Result",
    "--input-dir": "InputDir",
    "--out-dir": "OutDir",
    "--preview-dir": "PreviewDir",
    "--samples-dir": "SamplesDir",
    "--work-dir": "WorkDir",
    "--only": "Only",
}
_FLAG_OPTIONS = {"--update-samples": "UpdateSamples"}


def split_blender_argv(argv: list[str]) -> list[str]:
    """sys.argv 에서 첫 '--' 뒤쪽만 돌려준다('--' 가 없으면 빈 리스트)."""
    if "--" not in argv:
        return []
    return list(argv[argv.index("--") + 1 :])


def parse_args(args: list[str]) -> dict:
    """§3.2 의 인자(--command run|selftest --config P --result P [--input-dir P] [--out-dir P] [--preview-dir P] [--samples-dir P]
    [--work-dir P] [--only a,b] [--update-samples])를 dict 로: { Command, Config, Result, InputDir?, OutDir?, PreviewDir?, SamplesDir?, WorkDir?, Only: list[str]|None, UpdateSamples: bool }.
    알 수 없는 인자·필수 누락이면 FractureError("BadInput", ...).

    '?' 키는 주어졌을 때만 들어간다(`args.get("InputDir")` 로 읽는다). Only 는 항상 있고(없으면 None), 쉼표로 나눈 뒤 공백을 지우고 중복을 뺀 목록이다."""
    result: dict = {"Only": None, "UpdateSamples": False}
    seen: set = set()
    index = 0
    while index < len(args):
        token = args[index]
        if token in _FLAG_OPTIONS:
            if token in seen:
                raise FractureError("BadInput", f"인자가 두 번 주어졌다: {token}")
            seen.add(token)
            result[_FLAG_OPTIONS[token]] = True
            index += 1
        elif token in _VALUE_OPTIONS:
            if token in seen:
                raise FractureError("BadInput", f"인자가 두 번 주어졌다: {token}")
            seen.add(token)
            if index + 1 >= len(args) or args[index + 1] == "":
                raise FractureError("BadInput", f"{token} 에 값이 없다")
            result[_VALUE_OPTIONS[token]] = args[index + 1]
            index += 2
        else:
            raise FractureError("BadInput", f"알 수 없는 인자: {token}")
    for token, key in (("--command", "Command"), ("--config", "Config"), ("--result", "Result")):
        if key not in result:
            raise FractureError("BadInput", f"필수 인자가 없다: {token}")
    if result["Command"] not in _COMMANDS:
        raise FractureError("BadInput", f"--command 는 {'|'.join(_COMMANDS)} 중 하나여야 한다: {result['Command']}")
    if "--only" in seen:
        names: list = []
        for part in result["Only"].split(","):
            part = part.strip()
            if part and part not in names:
                names.append(part)
        if not names:
            raise FractureError("BadInput", "--only 에 건물 이름이 없다")
        result["Only"] = names
    return result
