export const meta = {
  name: 'kaiju-stage',
  description: 'ProjectKaiju 한 단계 수행: 설계 → 병렬 구현 → 통합 검증 → 다각 리뷰 → 반박 검증 → 수정 → 최종 게이트·문서·git 커밋',
  whenToUse: 'ProjectKaiju 의 N단계를 구현할 때. args: {stage, title, specSections[], focus, extraPackages[], commitMessage, reviewLenses? (기본 5개 대체), extraLenses? (기본 5개에 추가: [{key, prompt}]), finalNotes? (마무리 담당 추가 지침), maxVerify?, designOnly? (true 면 설계까지만 수행하고 멈춤 — 계약 검토 후 designOnly 를 빼고 resumeFromRunId 로 이어 실행), firstWaveIds?, effortByPackage?, resumeNote?}',
  phases: [
    { title: 'Design', detail: '설계 계약 문서, 스캐폴딩, 작업 패키지 분할' },
    { title: 'Implement', detail: '패키지별 병렬 구현(파일 소유권 분리)' },
    { title: 'Integrate', detail: '전체 게이트 통과까지 통합·수정' },
    { title: 'Review', detail: '사양/Roblox/보안/테스트/회귀 관점 병렬 리뷰' },
    { title: 'Verify', detail: '지적 사항을 반박해 보는 검증' },
    { title: 'Fix', detail: '확정된 지적 사항 수정' },
    { title: 'Final', detail: '최종 게이트, 문서 갱신, git 커밋' },
  ],
}

const S = args.stage
const TITLE = args.title
const SPEC_SECTIONS = (args.specSections || []).join(', ')
const FOCUS = args.focus || '(없음)'
const EXTRA_LIST = args.extraPackages || []
const EXTRA = EXTRA_LIST.length ? EXTRA_LIST.map((p, i) => '  (' + (i + 1) + ') ' + p).join('\n') : '(없음)'
const COMMIT_MSG = args.commitMessage || (S + '단계: ' + TITLE)
const MAX_VERIFY = args.maxVerify || 30

const COMMON = [
  '[프로젝트] C:/roblox/ProjectKaiju — Roblox 게임 "ProjectKaiju" (Luau + Rojo). 사용자는 코딩을 모르며 모든 구현은 당신들이 한다.',
  '[필독] 작업 전에 반드시 읽을 것: CLAUDE.md, docs/ARCHITECTURE.md, docs/SPEC.md(이번 단계 관련 섹션), docs/DECISIONS.md, PROGRESS.md, docs/stages/ 의 이전 단계 문서, 그리고 이미 있는 관련 코드.',
  '[명령] 항상 프로젝트 루트(C:/roblox/ProjectKaiju)에서 실행. 도구 PATH 가 없으면 — Bash: export PATH="$PATH:/c/Users/jongh/.rokit/bin" / PowerShell: $env:PATH = "$env:USERPROFILE\\.rokit\\bin;$env:PATH".',
  '  전체 검증: lune run scripts/check [fix|fast|only <단계>] / 테스트: lune run tests/run <필터> / 본인 파일 포맷·린트: stylua <파일>, selene <파일>.',
  '  (주의: 3a 이후 전체 게이트는 테스트 때문에 약 3분 걸린다. Bash 호출에 timeout 600000 을 지정하고, 관련 스펙만 돌릴 수 있으면 tests/run <필터> 를 쓴다. 맵 스펙은 느리니 맵 쪽을 건드리지 않았다면 필터로 제외해서 확인한다.)',
  '[불변 규칙] ①git 명령 금지(커밋은 오케스트레이터) ②소유하지 않은 파일 수정 금지(읽기만) ③3D 디자인 추측 금지: 회색 박스/원기둥 플레이스홀더(Assets 명세)+이름표만 ④기존 영화/게임 괴수 이름·디자인 금지 ⑤수치는 전부 Config 섹션에 "임시값" 주석과 함께(코드에 게임플레이 숫자 직접 기입 금지) ⑥데미지/포인트/해금/구매/건설/소환/개조는 서버에서만 확정, 클라이언트 요청은 모두 서버가 검증 ⑦순수 규칙은 src/shared/Logic 에 require 없이 의존성 주입으로 작성하고 Lune 테스트 필수 ⑧UI 는 PC 와 모바일(터치) 모두 쓸 수 있게(버튼 크기·위치, Config.Platform 배율).',
  '[Roblox 정확성] 존재하지 않는 API 를 추측해서 쓰지 말 것. 불확실하면 WebFetch 로 create.roblox.com/docs/reference/engine 문서를 확인하거나 roblox.yml(Selene 이 생성한 API 목록)에서 이름을 검색. wait/spawn/delay/tick 금지(task.*, workspace:GetServerTimeNow(), os.clock() 사용), Instance.new 두 번째 인자 금지.',
  '[언어] 코드 주석·문서는 한국어(식별자는 영어). 보고는 간결하게.',
].join('\n')

const PLAN_SCHEMA = {
  type: 'object',
  properties: {
    summary: { type: 'string' },
    contractDoc: { type: 'string' },
    packages: {
      type: 'array',
      items: {
        type: 'object',
        properties: {
          id: { type: 'string' },
          title: { type: 'string' },
          files: { type: 'array', items: { type: 'string' } },
          description: { type: 'string' },
        },
        required: ['id', 'title', 'files', 'description'],
      },
    },
    reviewFocus: { type: 'array', items: { type: 'string' } },
    risks: { type: 'array', items: { type: 'string' } },
  },
  required: ['summary', 'contractDoc', 'packages'],
}

const IMPL_SCHEMA = {
  type: 'object',
  properties: {
    done: { type: 'boolean' },
    filesTouched: { type: 'array', items: { type: 'string' } },
    testsAdded: { type: 'integer' },
    notes: { type: 'string' },
    requestsToOthers: { type: 'array', items: { type: 'string' } },
  },
  required: ['done', 'filesTouched'],
}

const INTEGRATE_SCHEMA = {
  type: 'object',
  properties: {
    passed: { type: 'boolean' },
    testCount: { type: 'integer' },
    fixesApplied: { type: 'array', items: { type: 'string' } },
    remainingProblems: { type: 'array', items: { type: 'string' } },
    gateTail: { type: 'string' },
  },
  required: ['passed'],
}

const FINDINGS_SCHEMA = {
  type: 'object',
  properties: {
    findings: {
      type: 'array',
      items: {
        type: 'object',
        properties: {
          severity: { type: 'string', enum: ['high', 'medium', 'low'] },
          file: { type: 'string' },
          line: { type: 'integer' },
          title: { type: 'string' },
          detail: { type: 'string' },
          suggestion: { type: 'string' },
        },
        required: ['severity', 'file', 'title', 'detail'],
      },
    },
    notes: { type: 'string' },
  },
  required: ['findings'],
}

const VERDICT_SCHEMA = {
  type: 'object',
  properties: { real: { type: 'boolean' }, reason: { type: 'string' } },
  required: ['real', 'reason'],
}

const FIX_SCHEMA = {
  type: 'object',
  properties: {
    fixed: { type: 'array', items: { type: 'string' } },
    skipped: {
      type: 'array',
      items: {
        type: 'object',
        properties: { title: { type: 'string' }, reason: { type: 'string' } },
        required: ['title'],
      },
    },
  },
  required: ['fixed'],
}

const FINAL_SCHEMA = {
  type: 'object',
  properties: {
    passed: { type: 'boolean' },
    commit: { type: 'string' },
    testCount: { type: 'integer' },
    summary: { type: 'string' },
    userChecks: { type: 'array', items: { type: 'string' } },
    decisions: { type: 'array', items: { type: 'string' } },
    knownIssues: { type: 'array', items: { type: 'string' } },
  },
  required: ['passed', 'summary'],
}

// ───────────────────────── 1) 설계 ─────────────────────────
phase('Design')
log(S + '단계 설계 시작: ' + TITLE)

const architectPrompt = [
  COMMON,
  '',
  '당신은 ProjectKaiju ' + S + '단계(' + TITLE + ')의 **설계자**다. 대량의 본문 구현이 아니라 "계약 문서 + 스캐폴딩 + 작업 분할"이 임무다.',
  '',
  '[정독할 사양] docs/SPEC.md 의 다음 섹션: ' + SPEC_SECTIONS + ' 그리고 "## 단계" 목록의 ' + S + '번 항목.',
  '[이번 단계 지침(오케스트레이터)]',
  FOCUS,
  '[반드시 포함할 추가 작업 패키지]',
  EXTRA,
  '',
  '[할 일]',
  '1. 현재 저장소 파악: src/ 구조, 기존 Config/Names/Data/Services/Controllers, tests/, docs/stages/*.md(이전 단계 계약). 이전 단계 API 는 재사용하고 중복 구현하지 않는다.',
  '2. docs/stages/stage-' + S + '.md 를 한국어로 작성: ①범위(사양 문장 인용, 이번 단계에서 하지 않는 것 명시) ②모듈 표(경로, 순수/Roblox, 책임) ③공개 API(함수 시그니처·타입·반환·오류 규칙) ④Config 섹션과 키 ⑤Names(Attr/Tag/Remote/Folder) ⑥리모트 프로토콜(이름, 방향, 인자 형식, 서버 검증 규칙) ⑦수명주기/Priority ⑧다음 단계가 의존하는 계약(훅·시그널·Attribute) ⑨테스트 계획(사양 문장 → 스펙/테스트 이름) ⑩결정·위험·미결. 구현자들이 이 문서만 보고 서로 호환되는 코드를 쓸 수 있을 만큼 구체적으로.',
  '3. 스캐폴딩을 직접 작성: Config 섹션 파일(값까지 채우고 모든 수치에 "임시값"), Data 레지스트리, Assets 섹션(필요 시), src/shared/Names.luau 항목 추가, 순수 Logic 모듈의 타입·함수 시그니처 스텁(본문은 구현자가 채움. 스텁은 error("미구현") 로 두고 안 쓰는 인자는 _ 접두어). UI 상태 계산(버튼 활성화, 표시 문자열 등)도 가능하면 순수 모듈로 설계해 테스트 가능하게 한다.',
  '4. 작업 패키지를 3~7개로 분할: 서로 **겹치지 않는 파일 집합**(소유권)으로. 자연스러운 분할 예) (a)순수 Logic+스펙 (b)서버 서비스 (c)클라이언트 컨트롤러/UI (d)도구. 모든 소유 파일 경로(스펙 파일 포함)를 files 에 적는다. Names.luau 는 공용(구현자가 Edit 로 자기 항목만 추가 가능). 같은 파일을 두 패키지가 소유하면 안 된다.',
  '5. 만든 스캐폴딩이 lune run scripts/check fast 의 stylua/selene 단계를 통과하도록 stylua/selene 로 정리한다(테스트 단계는 스텁 때문에 아직 실패해도 된다).',
  '',
  '반환: JSON(summary, contractDoc 경로, packages[{id,title,files,description}], reviewFocus[], risks[]).',
].join('\n')

const plan = await agent(architectPrompt, { schema: PLAN_SCHEMA, label: 'architect', phase: 'Design', effort: 'high' })
if (!plan || !plan.packages || plan.packages.length === 0) {
  throw new Error('설계 단계가 실패했다(계획 없음)')
}
log('설계 완료: 패키지 ' + plan.packages.length + '개 — ' + plan.packages.map((p) => p.id).join(', '))

// designOnly: 설계(계약 문서·스캐폴딩·패키지 분할)까지만 하고 멈춘다. 오케스트레이터가 계약을 검토·보정한 뒤
// 같은 args 에서 designOnly 만 빼고 resumeFromRunId 로 이어 실행하면 설계자 결과는 캐시에서 재사용된다.
if (args.designOnly) {
  log('designOnly: 설계만 수행하고 종료한다(계약 문서: ' + plan.contractDoc + ')')
  return {
    stage: S,
    title: TITLE,
    designOnly: true,
    contractDoc: plan.contractDoc,
    summary: plan.summary,
    packages: plan.packages,
    reviewFocus: plan.reviewFocus,
    risks: plan.risks,
  }
}

// ───────────────────────── 2) 구현 ─────────────────────────
phase('Implement')

// 재개·순서 제어용 선택 인자: resumeNote(중단 후 재개 안내), firstWaveIds(먼저 끝내야 하는 패키지 id), effortByPackage({id: effort})
const RESUME_NOTE = args.resumeNote || ''
const FIRST_IDS = args.firstWaveIds || []
const EFFORT_BY_PKG = args.effortByPackage || {}
const FIRST_PKGS = plan.packages.filter((p) => FIRST_IDS.indexOf(p.id) >= 0)
const REST_PKGS = plan.packages.filter((p) => FIRST_IDS.indexOf(p.id) < 0)

const implPrompt = (pkg, firstDone) =>
  [
    COMMON,
    '',
    '당신은 ProjectKaiju ' + S + '단계 **구현자**다. 담당 패키지: [' + pkg.id + '] ' + pkg.title,
    '[설계 계약] ' + plan.contractDoc + ' 를 먼저 정독하고, 그 안의 시그니처·이름·리모트 프로토콜·Config 키를 **정확히** 따른다(다른 패키지가 같은 계약을 보고 동시에 작업 중이다).',
    '[읽기 범위] 구현자는 CLAUDE.md, 위 계약 문서(길다: 목차를 보고 자기 패키지와 관련된 절 — 공개 API·Config·리모트·테스트 계획 — 을 정독하고 나머지는 필요할 때 검색), 소유 파일, 계약이 가리키는 기존 코드만 읽는다. docs/SPEC.md·docs/DECISIONS.md·PROGRESS.md 는 전체 정독을 생략하고 필요한 항목만 검색해서 읽는다(앞의 [필독] 보다 이 줄이 우선한다).',
    RESUME_NOTE ? '[재개 안내] ' + RESUME_NOTE : '',
    firstDone
      ? '[선행 패키지 완료] ' + FIRST_PKGS.map((p) => p.id).join(', ') + ' 는 이미 끝났다. 그 파일(' + FIRST_PKGS.flatMap((p) => p.files).join(', ') + ')은 읽고 그대로 사용하며 수정하지 않는다(필요한 변경은 requestsToOthers 에 적는다).'
      : '',
    '[소유 파일] (이 파일들만 만들고 수정한다)\n' + pkg.files.map((f) => '  - ' + f).join('\n'),
    '[작업 내용]',
    pkg.description,
    '',
    '[요건]',
    '- 순수 로직은 src/shared/Logic/ 에 require 없이(의존성 주입) 작성하고, 사양 문장을 그대로 테스트 이름으로 옮긴 Lune 스펙(tests/unit/...)을 함께 작성한다. 경계값·오류 경로 포함.',
    '- Roblox 연결부(서비스/컨트롤러/UI)는 얇게: 이벤트 ↔ 순수 규칙 호출 + 결과 적용. 모든 리모트는 Net 으로, 인자는 Util/Validate 로 검증, 권한은 서버 상태로 판단.',
    '- Config 값은 계약의 키를 사용(코드에 게임플레이 숫자 직접 기입 금지). 누락된 키가 있으면 본인 소유 Config 섹션에만 추가하고 보고에 적는다.',
    '- 작업 후 본인 파일에 stylua <파일> 과 selene <파일> 을 실행해 통과시키고, 본인 스펙을 lune run tests/run <필터> 로 통과시킨다. 다른 패키지 미완성 때문에 실행이 안 되면 통합 단계에서 확인되므로 보고에 적는다.',
    '- 계약과 다르게 만들 수밖에 없으면 임의로 바꾸지 말고 notes/requestsToOthers 에 구체적으로 적는다.',
    '- [테스트 분량] 스펙은 사양 문장·경계값·오류 경로와 변이 시험으로 확인한 핵심 규칙에 집중한다. 중복 케이스를 늘리지 말고(표 기반 반복으로 묶기) 스펙 파일 하나가 800줄을 넘기지 않게 한다. 목표는 "많은 테스트"가 아니라 "규칙을 깨면 실패하는 테스트"다.',
    '',
    '반환: JSON(done, filesTouched[], testsAdded, notes, requestsToOthers[]).',
  ].join('\n')

const runImpl = (pkgs, firstDone) =>
  parallel(
    pkgs.map((pkg) => () =>
      agent(implPrompt(pkg, firstDone), {
        schema: IMPL_SCHEMA,
        label: 'impl:' + pkg.id,
        phase: 'Implement',
        effort: EFFORT_BY_PKG[pkg.id] || args.implEffort || 'high',
      })
    )
  )

// 선행 패키지(예: 테스트 지원 도구)를 먼저 끝낸 뒤 나머지를 병렬로 실행한다.
const firstResults = FIRST_PKGS.length ? await runImpl(FIRST_PKGS, false) : []
if (FIRST_PKGS.length) {
  if (firstResults.every((r) => !r)) {
    throw new Error('선행 패키지가 전부 실패했다(API 사용량 한도/오류 가능성). 해제 후 resumeFromRunId 로 재개한다')
  }
  log('선행 패키지 완료: ' + FIRST_PKGS.map((p) => p.id).join(', '))
}
const restResults = await runImpl(REST_PKGS, FIRST_PKGS.length > 0)
const ORDERED_PKGS = FIRST_PKGS.concat(REST_PKGS)
const implResults = firstResults.concat(restResults)
const impls = implResults.map((r, i) => ({ pkg: ORDERED_PKGS[i], result: r }))
if (impls.every((x) => !x.result)) {
  throw new Error('구현 패키지가 전부 실패했다(API 사용량 한도/오류 가능성). 해제 후 resumeFromRunId 로 재개한다')
}
const failedImpl = impls.filter((x) => !x.result || !x.result.done)
if (failedImpl.length) {
  log('주의: 미완료 패키지 ' + failedImpl.map((x) => x.pkg.id).join(', ') + ' (통합 단계에서 마무리)')
}
const requests = impls
  .filter((x) => x.result)
  .flatMap((x) => (x.result.requestsToOthers || []).map((q) => x.pkg.id + ': ' + q))
const changedFiles = Array.from(
  new Set(
    plan.packages
      .flatMap((p) => p.files)
      .concat(impls.filter((x) => x.result).flatMap((x) => x.result.filesTouched || []))
  )
)

// ───────────────────────── 3) 통합 ─────────────────────────
phase('Integrate')

const integratePrompt = (attempt, previous) =>
  [
    COMMON,
    '',
    '당신은 ProjectKaiju ' + S + '단계 **통합 담당**이다(시도 ' + (attempt + 1) + '/4). 여러 구현자가 병렬로 만든 결과를 하나로 맞추고 전체 게이트를 통과시킨다. 모든 파일을 수정할 수 있다.',
    '[설계 계약] ' + plan.contractDoc,
    '[이번 단계 파일] ' + changedFiles.join(', '),
    requests.length ? '[구현자 요청/불일치 보고]\n' + requests.map((q) => '  - ' + q).join('\n') : '',
    previous ? '[이전 통합 시도의 남은 문제]\n' + (previous.remainingProblems || []).map((q) => '  - ' + q).join('\n') : '',
    '',
    '[할 일]',
    '1. lune run scripts/check fix 를 실행해 stylua/selene/tests/(requires/apinames 가 있으면 그것도)/build 를 모두 통과시킨다. 실패하면 원인을 고치고 반복한다.',
    '2. 코드 읽기 점검(게이트가 못 잡는 것): 패키지 간 함수 시그니처·리모트 이름·인자 형식·Attribute 이름 일치, require 경로(script.Parent... / Shared:WaitForChild), 순환 의존, Init/Start 순서, 스텁(error("미구현")) 잔존 여부, 계약 문서와 실제 코드의 불일치(문서를 코드에 맞춰 갱신하거나 코드를 계약에 맞춤).',
    '3. 사양 문장을 테스트 이름으로 옮긴 스펙이 실제로 있는지 확인하고 빠진 핵심 규칙 테스트는 추가한다.',
    '',
    '반환: JSON(passed=전체 게이트 통과 여부, testCount, fixesApplied[], remainingProblems[], gateTail=마지막 출력 요약).',
  ]
    .filter((x) => x !== '')
    .join('\n')

let integ = null
for (let attempt = 0; attempt < 4; attempt++) {
  integ = await agent(integratePrompt(attempt, integ), { schema: INTEGRATE_SCHEMA, label: 'integrate#' + (attempt + 1), phase: 'Integrate', effort: args.integrateEffort || 'high' })
  if (integ && integ.passed) break
  log('통합 시도 ' + (attempt + 1) + ' 미통과: ' + (integ ? (integ.remainingProblems || []).slice(0, 3).join(' / ') : '에이전트 실패'))
}
if (!integ) {
  throw new Error('통합 에이전트가 실패했다(API 사용량 한도/오류 가능성). 해제 후 resumeFromRunId 로 재개한다')
}
if (!integ.passed) {
  log('경고: 통합 게이트가 4회 시도 후에도 통과하지 못했다. 이후 단계에서 계속 시도한다.')
}

// ───────────────────────── 4) 리뷰 ─────────────────────────
phase('Review')

// 기본 관점은 3개로 합쳤다(2a 실측: 관점 7개 리뷰가 구현 단계보다 많은 사용량을 썼고 확정된 지적은 전부 중간·낮음이었다).
// 더 깊게 볼 단계는 extraLenses 로 단계 전용 관점을 더한다.
const DEFAULT_LENSES = [
  {
    key: 'spec-tests',
    prompt:
      '사양 준수 + 테스트 품질 리뷰. (1) docs/SPEC.md 의 [' + SPEC_SECTIONS + '] 와 "단계 ' + S + '" 의 **모든 문장·항목**을 하나씩 뽑아 구현(코드 위치)과 테스트가 있는지 대조한다. 누락, 불일치, 사양에 없는 과잉 구현, 수치 하드코딩(Config 위반), 디자인 추측(플레이스홀더 규칙 위반)을 지적한다. (2) 연결부(Services/Controllers)에 남은 "규칙"이 Logic 으로 빠져야 하는지, 순수 모듈이 require/Roblox 전역을 쓰지 않는지, 경계값·오류 경로 테스트가 있는지, 항상 통과하는 의미 없는 단언이 없는지 점검한다. 필요하면 lune run tests/run 으로 실행해 확인한다.',
  },
  {
    key: 'roblox-security',
    prompt:
      'Roblox API 정확성 + 서버 권한·악용 리뷰. (1) 존재하지 않는 API·잘못된 시그니처/인자 순서·읽기 전용 속성 쓰기·yield 불가 위치에서의 대기·RemoteEvent 사용 오류·복제/스트리밍(StreamingEnabled)·Humanoid/물리/네트워크 소유권 함정·UI 레이아웃(ScreenGui, ZIndex, 터치 입력)·Heartbeat/PlayerAdded 레이스(이미 접속한 플레이어 처리)를 점검한다. 의심되는 API 는 roblox.yml 또는 공식 문서(WebFetch)로 확인한 뒤 지적한다. (2) 모든 리모트 핸들러에서 인자 검증(타입·유한수·범위·길이)과 권한·쿨타임·소유권·거리 검증이 있는지, 클라이언트가 결과/수치를 정하게 두는 곳이 없는지, 중복·스팸 요청, 경쟁 상태, 플레이어 이탈 시 정리, 연결/메모리 누수(Janitor/Disconnect), 오류 시 상태 불일치를 점검한다.',
  },
  {
    key: 'integration',
    prompt:
      '통합/회귀 리뷰. 이전 단계 API 와의 호환, 서비스 Init/Start 순서와 시작 레이스, 클라이언트↔서버 리모트 이름·인자 형식 일치, require 경로와 순환 의존, 다음 단계가 의존할 계약(docs/stages/stage-' + S + '.md)과 실제 코드의 일치, 이미 접속 중인 플레이어/재스폰/캐릭터 교체 시 상태 유지, 모바일(터치)에서 UI 가 가려지거나 누를 수 없는 문제를 점검한다.',
  },
]

// 단계마다 위험이 다르므로 기본 관점 5개에 단계 전용 관점(extraLenses)을 더할 수 있다.
const LENSES = (args.reviewLenses || DEFAULT_LENSES).concat(args.extraLenses || [])

const reviewPrompt = (lens) =>
  [
    COMMON,
    '',
    '당신은 ProjectKaiju ' + S + '단계 **리뷰어**다. 관점: [' + lens.key + ']',
    lens.prompt,
    '',
    '[대상] 설계 계약 ' + plan.contractDoc + ' 와 이번 단계 파일: ' + changedFiles.join(', '),
    plan.reviewFocus && plan.reviewFocus.length ? '[설계자가 특히 봐 달라고 한 것] ' + plan.reviewFocus.join(' / ') : '',
    '',
    '[효율] 도구 호출은 60회 안팎으로 끝낸다. 통합 단계가 전체 게이트(포맷·린트·테스트·빌드)를 이미 통과시켰으니 다시 돌리지 말고, 큰 파일은 필요한 부분만 읽고(검색으로 위치를 찾은 뒤), 의심되는 줄만 lune 으로 확인한다.',
    '[규칙] 코드를 수정하지 않는다(읽기·실행만). 실제로 존재하는 결함만 지적하고, 각 지적에는 파일·줄·구체적인 실패 시나리오(어떤 입력/상태에서 무엇이 잘못되는지)를 적는다. 취향·사소한 스타일은 제외. 추측이 아니라 코드를 읽고 확인한 것만. 문제가 없으면 findings 를 빈 배열로.',
    '반환: JSON(findings[{severity(high/medium/low), file, line, title, detail, suggestion}], notes).',
  ]
    .filter((x) => x !== '')
    .join('\n')

const reviewResults = await parallel(
  LENSES.map((lens) => () => agent(reviewPrompt(lens), { schema: FINDINGS_SCHEMA, label: 'review:' + lens.key, phase: 'Review', effort: lens.effort || 'high' }))
)
if (reviewResults.every((r) => !r)) {
  throw new Error('리뷰어가 전부 실패했다(API 사용량 한도/오류 가능성). 해제 후 resumeFromRunId 로 재개한다')
}

const rawFindings = []
reviewResults.forEach((r, i) => {
  if (!r) return
  r.findings.forEach((f) => rawFindings.push(Object.assign({}, f, { lens: LENSES[i].key })))
})

// 중복 제거(같은 파일 + 정규화한 제목)
const seenKeys = new Set()
const deduped = []
for (const f of rawFindings) {
  const key = f.file + '|' + f.title.toLowerCase().replace(/\s+/g, ' ').slice(0, 60)
  if (!seenKeys.has(key)) {
    seenKeys.add(key)
    deduped.push(f)
  }
}
const rank = { high: 0, medium: 1, low: 2 }
deduped.sort((a, b) => rank[a.severity] - rank[b.severity])
const toVerify = deduped.slice(0, MAX_VERIFY)
log('리뷰 지적 ' + rawFindings.length + '건 → 중복 제거 ' + deduped.length + '건 → 검증 대상 ' + toVerify.length + '건' + (deduped.length > MAX_VERIFY ? ' (상한 초과로 ' + (deduped.length - MAX_VERIFY) + '건은 검증 생략, 낮은 심각도 순)' : ''))

// ───────────────────────── 5) 반박 검증 ─────────────────────────
phase('Verify')

const verifyPrompt = (f, angle) =>
  [
    COMMON,
    '',
    '당신은 ProjectKaiju ' + S + '단계의 **회의적 검증자**다(관점: ' + angle + '). 아래 리뷰 지적이 **실제 결함인지 반박해 보라**. 코드를 직접 읽고(필요하면 lune 으로 실행) 지적이 틀렸거나 과장되었거나 이미 처리되어 있으면 real=false. 재현 가능한 실패 시나리오가 코드에서 확인될 때만 real=true. 확신이 없으면 real=false.',
    '[지적] (' + f.severity + ', 관점 ' + f.lens + ') ' + f.title,
    '파일: ' + f.file + (f.line ? ':' + f.line : ''),
    '상세: ' + f.detail,
    f.suggestion ? '제안: ' + f.suggestion : '',
    '규칙: 코드를 수정하지 않는다. 반환: JSON(real, reason).',
  ]
    .filter((x) => x !== '')
    .join('\n')

const verdicts = await parallel(
  toVerify.map((f) => async () => {
    const angles = f.severity === 'high' ? ['코드 읽기로 재현 시나리오 확인', 'Roblox 공식 문서/동작 기준 확인'] : ['코드 읽기로 재현 시나리오 확인']
    const votes = await parallel(angles.map((angle) => () => agent(verifyPrompt(f, angle), { schema: VERDICT_SCHEMA, label: 'verify:' + f.file.split('/').pop() + ':' + f.title.slice(0, 24), phase: 'Verify', effort: 'high' })))
    const valid = votes.filter(Boolean)
    // 검증 에이전트가 전부 실패하면(API 오류 등) 지적을 조용히 버리지 않고 보수적으로 확정 처리한다.
    if (valid.length === 0) {
      return Object.assign({}, f, { confirmed: true, verifyNotes: '(검증 에이전트 실패 — 보수적으로 확정 처리)' })
    }
    const anyReal = valid.some((v) => v.real)
    return Object.assign({}, f, { confirmed: anyReal, verifyNotes: valid.map((v) => v.reason).join(' | ') })
  })
)
const confirmed = verdicts.filter(Boolean).filter((f) => f.confirmed)
log('검증 결과: 확정 ' + confirmed.length + '건 / 기각 ' + (toVerify.length - confirmed.length) + '건')

// ───────────────────────── 6) 수정 ─────────────────────────
phase('Fix')

let fixReports = []
if (confirmed.length > 0) {
  // 파일별로 묶고, 최대 4개 수정 그룹으로 라운드로빈 배분(같은 파일은 같은 그룹)
  const byFile = new Map()
  for (const f of confirmed) {
    if (!byFile.has(f.file)) byFile.set(f.file, [])
    byFile.get(f.file).push(f)
  }
  const fileEntries = Array.from(byFile.entries()).sort((a, b) => b[1].length - a[1].length)
  const GROUPS = Math.min(4, fileEntries.length)
  const groups = Array.from({ length: GROUPS }, () => ({ files: [], findings: [] }))
  fileEntries.forEach(([file, list], i) => {
    const g = groups[i % GROUPS]
    g.files.push(file)
    g.findings.push(...list)
  })

  const fixPrompt = (g, idx) =>
    [
      COMMON,
      '',
      '당신은 ProjectKaiju ' + S + '단계 **수정 담당 #' + (idx + 1) + '** 이다. 아래 확정된 리뷰 지적을 수정한다.',
      '[주 소유 파일] ' + g.files.join(', ') + ' (이 파일들은 당신만 수정. 수정을 위해 다른 파일의 작은 변경이 꼭 필요하면 최소한으로 하고 보고에 적는다. 다른 수정 담당이 같은 파일을 만질 수 있으니 Edit 전에 항상 최신 내용을 읽는다.)',
      '[지적 목록]',
      g.findings.map((f, i) => '  ' + (i + 1) + ') (' + f.severity + '/' + f.lens + ') ' + f.title + ' — ' + f.file + (f.line ? ':' + f.line : '') + '\n     ' + f.detail + (f.suggestion ? '\n     제안: ' + f.suggestion : '') + '\n     검증 메모: ' + (f.verifyNotes || '')).join('\n'),
      '',
      '[요건] 지적이 사실이면 근본 원인을 고치고, 관련 순수 로직이면 테스트를 추가/수정한다. 지적이 코드와 맞지 않으면 skipped 로 이유를 적는다. 수정 후 본인이 만진 파일에 stylua/selene 실행 + 관련 스펙 실행. 설계 계약 문서(' + plan.contractDoc + ')와 달라지면 문서도 갱신.',
      '반환: JSON(fixed[고친 지적 제목], skipped[{title, reason}]).',
    ].join('\n')

  fixReports = await parallel(groups.map((g, idx) => () => agent(fixPrompt(g, idx), { schema: FIX_SCHEMA, label: 'fix#' + (idx + 1), phase: 'Fix', effort: 'high' })))
  log('수정 완료: ' + fixReports.filter(Boolean).reduce((n, r) => n + r.fixed.length, 0) + '건 수정, ' + fixReports.filter(Boolean).reduce((n, r) => n + (r.skipped ? r.skipped.length : 0), 0) + '건 보류')
} else {
  log('확정된 지적이 없어 수정 단계를 건너뜀')
}

// ───────────────────────── 7) 최종 ─────────────────────────
phase('Final')

const finalPrompt = [
  COMMON,
  '',
  '당신은 ProjectKaiju ' + S + '단계(' + TITLE + ')의 **마무리 담당**이다. 전체 게이트 통과를 확인하고, 문서를 갱신하고, git 커밋까지 한다.',
  '[설계 계약] ' + plan.contractDoc + ' / [이번 단계 파일] ' + changedFiles.join(', '),
  '',
  '[할 일 — 순서대로]',
  '1. lune run scripts/check fix 실행. 실패하면 원인을 고치고 다시 실행(최대 3회). 마지막에 **전부 통과**해야 커밋한다. 통과하지 못하면 커밋하지 말고 passed=false 로 이유를 보고.',
  '2. 문서 갱신: (a) ' + plan.contractDoc + ' 끝에 "## 결과" 섹션 추가(실제 구현된 공개 API 요약, 테스트 수, 알려진 한계, 다음 단계에 주는 인수인계) (b) docs/DECISIONS.md 에 이번 단계에서 내린 결정을 번호 이어서 추가(D-0xx) (c) PROGRESS.md: 단계 진행표에서 ' + S + '단계를 "✅ 완료"로, 다음 단계를 "🔄 진행 중"으로, [현재 상태]의 현재 단계/마지막 완료 단계/마지막 검증(테스트 개수)을 갱신, [알려진 문제]에 남은 문제 추가, [사용자 직접 확인 목록]에 **사람만 확인할 수 있는 것**(육안·조작감·게시 후 설정 등)만 추가(로그/테스트로 확인 가능한 것은 넣지 않는다), [다음 할 일]을 다음 단계로 갱신, [작업 기록]에 이번 단계 요약 2~3줄 추가.',
  '3. 이 단계의 리뷰에서 보류된 항목/알려진 한계가 있으면 PROGRESS.md [알려진 문제] 에 적는다. 보류 목록: ' + JSON.stringify(fixReports.filter(Boolean).flatMap((r) => r.skipped || []).slice(0, 12)),
  args.finalNotes ? '[이번 단계 추가 지침] ' + args.finalNotes : '',
  '4. git 커밋(이 단계에서 유일하게 git 을 쓴다): git add -A 후 아래 메시지로 커밋. 메시지 첫 줄은 정확히 "' + COMMIT_MSG + '" 이고, 본문에 주요 변경 3~6줄을 적고, 마지막 줄에 "Co-Authored-By: Claude Sonnet 5.5 <noreply@anthropic.com>" 를 붙인다. Bash 에서는 git commit -F - <<\'EOF\' ... EOF 형식 사용. 커밋 후 git log --oneline -1 로 해시를 확인.',
  '',
  '반환: JSON(passed, commit=해시, testCount, summary=사용자에게 보여줄 한국어 요약 5~8줄(무엇이 만들어졌고 어떻게 검증했는지), userChecks[]=사람만 확인할 것, decisions[]=이번 단계 결정 요약, knownIssues[]).',
].join('\n')

const final = await agent(finalPrompt, { schema: FINAL_SCHEMA, label: 'final', phase: 'Final', effort: 'high' })
if (!final) {
  throw new Error('최종 단계 에이전트가 실패했다')
}

return {
  stage: S,
  title: TITLE,
  passed: final.passed,
  commit: final.commit,
  testCount: final.testCount,
  summary: final.summary,
  userChecks: final.userChecks,
  decisions: final.decisions,
  knownIssues: final.knownIssues,
  stats: {
    packages: plan.packages.length,
    reviewFindingsRaw: rawFindings.length,
    reviewFindingsVerified: toVerify.length,
    reviewFindingsConfirmed: confirmed.length,
    integratePassed: !!(integ && integ.passed),
  },
}
