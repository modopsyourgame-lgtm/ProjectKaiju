# 단계 워크플로 (Claude 가 사용하는 자동화 스크립트)

`stage.workflow.js` 는 ProjectKaiju 의 한 단계를 **설계 → 병렬 구현 → 통합 검증 → 다각 리뷰 → 반박 검증 → 수정 → 최종 게이트·문서·git 커밋** 순서로 수행하는 Claude 워크플로 스크립트다.

- 실행: Claude 의 Workflow 도구에 `scriptPath` 로 이 파일을 주고 `args` 를 넘긴다.
- `args` 형식: `{ stage, title, specSections[], focus, extraPackages[], commitMessage, reviewLenses?, maxVerify? }`
  - `focus`: 그 단계의 범위·함정·결정 사항(사양을 풀어 쓴 지침)
  - `extraPackages`: 설계자가 반드시 작업 패키지로 포함해야 하는 추가 작업
- 이 도구를 쓸 수 없는 환경에서도 같은 절차를 손으로 따를 수 있다: `PROGRESS.md` 의 "단계 진행 절차" 참고.
- 사용자(게임 제작자)는 이 폴더를 신경 쓰지 않아도 된다.
