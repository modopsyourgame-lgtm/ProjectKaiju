# ProjectKaiju — Claude 작업 지침

Roblox 게임 "ProjectKaiju" (Luau + Rojo + Rokit 툴체인). 사용자는 **코딩을 모른다** → 구현·검증·설치는 전부 Claude 가 하고, 사용자에게는 **한국어로 쉽게** 설명한다(코드/명령어/경로/오류 메시지는 원문 그대로).

## 이어서 진행할 때 (사용자가 "이어서 진행"이라고 하면)
1. `PROGRESS.md` 를 읽고 "현재 상태 / 다음 할 일"부터 이어간다.
2. `docs/SPEC.md`(확정 사양 — 2026-11-18 사용자 요청으로 최신화, 원문은 git `a30d36b`), `docs/ARCHITECTURE.md`(구조·규약), `docs/DECISIONS.md`(사양 빈틈 결정), 직전 단계의 `docs/stages/stage-N.md` 를 읽는다.
3. 단계는 번호 순서대로. 각 단계는 **자체 검증 통과 → PROGRESS.md 갱신 → git 커밋** 후 다음으로.

## 불변 규칙 (사양 요약 — 자세한 건 docs/SPEC.md)
- 3D 디자인을 만들지 않는다: 전부 회색 박스/원기둥 플레이스홀더 + 이름표(BillboardGui). 명세에 없는 모양/디자인을 추측해서 만들지 않는다. 모델 참조는 `src/shared/Assets` 표 한 곳.
- 기존 영화·게임 괴수(고질라 등)를 닮은 이름·디자인 금지. 괴수는 `Bio_Land_T1` 같은 임시 ID만.
- 모든 수치는 `src/shared/Config/` 한 곳에, "임시값" 주석과 함께.
- 서버 권한: 데미지/포인트/해금/구매/건설/소환/개조는 서버에서만 확정. 클라이언트 요청은 전부 서버가 검증.
- 순수 로직은 Roblox 없이 Lune 으로 테스트 가능한 모듈로 분리(`src/shared/Logic/`, 의존성은 인자로 주입, `require` 금지).
- StreamingEnabled ON. PC·모바일 모두 지원.
- git: user.name = SUL. 커밋 메시지 끝에 시스템이 지정한 Co-Authored-By 줄을 붙인다.

## 검증 (프로젝트 루트 C:\roblox\ProjectKaiju 에서)
```
lune run scripts/check          # StyLua → Selene → Lune 테스트 → rojo build  (모두 통과해야 단계 완료)
lune run scripts/check fix      # StyLua 자동 포맷 후 검사
lune run scripts/check fast     # rojo build 생략
lune run tests/run <필터>        # 일부 스펙만
```
도구 PATH(이미 열려 있던 셸에는 없을 수 있음):
- Bash: `export PATH="$PATH:/c/Users/jongh/.rokit/bin"`
- PowerShell: `$env:PATH = "$env:USERPROFILE\.rokit\bin;$env:PATH"`
Rokit 도구는 `rokit.toml` 이 있는 프로젝트 폴더 안에서만 동작한다(항상 프로젝트 루트에서 실행).

## 하위 에이전트(워크플로) 작업 규칙
- 맡은 파일(소유 파일)만 수정한다. 다른 에이전트의 파일은 읽기만(필요하면 보고서에 요청 사항으로 적는다).
- **git 명령 금지**(커밋은 오케스트레이터). `stylua`/`selene` 는 본인 파일에만 실행하고, 전체 검사(`scripts/check`)는 통합 단계에서.
- Roblox API 이름이 불확실하면 추측하지 말고 문서(create.roblox.com/docs)나 `roblox.yml`(Selene 이 만든 API 목록)에서 확인한다.
- 결과 보고는 간결하게: 만든 파일, 테스트, 열린 문제.

## 구조 한눈에
`src/shared`(공용: Config, Assets, Logic, Data, Util, Net, Names, ModelFactory) · `src/server/Services`(서비스 자동 로드) · `src/client/Controllers`(컨트롤러 자동 로드) · `tests/unit`(Lune 스펙) · `scripts/check.luau`(검증 게이트) · `tools/`(점검·생성 도구, fracture) · `models/`(실제 모델 .rbxm) · `docs/`.
