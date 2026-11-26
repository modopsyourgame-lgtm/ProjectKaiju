# ProjectKaiju — Claude 작업 지침

Roblox 게임 "ProjectKaiju" (Luau + Rojo + Rokit 툴체인). 사용자는 **코딩을 모른다** → 구현·검증·설치는 전부 Claude 가 하고, 사용자에게는 **한국어로 쉽게** 설명한다(코드/명령어/경로/오류 메시지는 원문 그대로).

## 인수인계

- 작업을 시작하면 [docs/HANDOFF.md](docs/HANDOFF.md)와 `git status --short`를 먼저 읽는다. 8절에 이어받을 작업이 있으면 그 계획부터 진행하고, 사용자 결정 대기로 표시된 작업은 결정에 따른다.
- 새 작업은 코드를 고치기 전에 8절에 목표·단계 계획(`[x]` / `[ ]`)·마지막 커밋·미커밋 상태·다음 행동을 적고 문서 커밋으로 남긴다. 단계를 마칠 때마다 확인 표시와 다음 행동을 단계 커밋에 함께 넣는다.
- 완료하거나 중단할 때 3·4·5·6·9절을 갱신한다. 완료 시 8절에서 해당 작업을 닫고, 진행 중인 작업이 없으면 “없음”으로 적는다. 9절은 최근 10개를 유지하고 오래된 기록은 `PROGRESS.md`로 옮긴다.
- 자신의 변경은 작업 트리에 남기지 않는다. 검증된 단계는 `lune run scripts/check` 전체 통과 후 커밋한다. 중단 시 미완성 변경은 자신의 파일만 `WIP:` 커밋으로 보존하고, 전체 검사 미통과(실패·중단·미실행 구분)와 재개 지점을 8절에 적는다. WIP는 완료로 간주하지 않는다.
- 상대 도구의 미커밋 변경은 지우거나 되돌리지 않는다. HANDOFF 계획에 따라 이어서 작업하며, 별도 작업과 사용자 미추적 파일은 이번 커밋에 섞지 않는다.
- 버그 수정 실패마다 5절의 시도 횟수를 올리고 근거를 남긴다. 두 번째 실패 때 사용자에게 알리고 상위 모델 재시도를 맡긴다.
- 최종 보고는 한국어로 한 일, 커밋, 사람 확인 체크리스트, 사용자 작업을 적는다. 사용자 작업 앞에는 `[Studio]`, `[Meshy]`, `[PowerShell]`처럼 대상을 붙인다. 보고 끝에 **다음 작업**을 번호 순으로 적고, 항목별 담당과 사용자 입력 필요 여부를 밝힌다. 남은 작업이 없으면 “다음 작업 없음”이라고 적는다. 다음 작업을 제안하면 그대로 붙여넣을 프롬프트를 적는다. 코드블록 위의 수준 표시는 [사용자와 일하는 규칙](docs/HANDOFF.md#2-사용자와-일하는-규칙)을 따른다.

## 프로젝트 자료

`README.md`(실행·게시), `docs/SPEC.md`(확정 사양 — 원문은 git `a30d36b`), `docs/ARCHITECTURE.md`(구조·규약), `docs/DECISIONS.md`(사양 빈틈 결정), `PROGRESS.md`(장기 이력과 확인 목록), 관련 `docs/stages/stage-N.md`를 참고한다. 사용자가 요청할 때만 확정 사양을 수정한다.

## 불변 규칙 (사양 요약 — 자세한 건 docs/SPEC.md)
- 3D 디자인을 직접 만들지 않는다: 사용자가 준비한 실제 모델(Meshy·Toolbox 등, `models/`·`assets/`)을 쓰고, 모델이 없는 자리만 회색 박스/원기둥 플레이스홀더 + 이름표(BillboardGui). 명세에 없는 모양/디자인을 추측해서 만들지 않는다. 모델 참조는 `src/shared/Assets` 표 한 곳.
- 기존 영화·게임 괴수(고질라 등)를 닮은 이름·디자인 금지. 괴수는 `Bio_Land_T1` 같은 임시 ID만.
- 모든 수치는 `src/shared/Config/` 한 곳에, "임시값" 주석과 함께.
- 서버 권한: 데미지/포인트/해금/구매/건설/소환/개조는 서버에서만 확정. 클라이언트 요청은 전부 서버가 검증.
- 순수 로직은 Roblox 없이 Lune 으로 테스트 가능한 모듈로 분리(`src/shared/Logic/`, 의존성은 인자로 주입, `require` 금지).
- StreamingEnabled ON. PC·모바일 모두 지원.
- git: user.name = SUL. 커밋 메시지 끝에 시스템이 지정한 Co-Authored-By 줄을 붙인다.

## 검증 (프로젝트 루트 D:\roblox\ProjectKaiju 에서)
```
lune run scripts/check          # 7단계: StyLua → Selene → Lune 테스트 → requires → apinames → DevTools 제거 빌드·시험 → rojo build (모두 통과해야 단계 완료, 9~17분 걸림)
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
