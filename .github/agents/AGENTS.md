# Global Rules

## Skill Usage Policy

When `using-superpowers` instructs you to scan for relevant skills, ONLY invoke skills from the approved list below. Ignore all other installed skills (cortex-ai-skills, game-dev skills, flutter, etc.).

### Always invoke first (in this order)
1. `using-superpowers` — at the start of every conversation, per its own rule
2. `autoresearch` — immediately after using-superpowers, to enable autonomous iteration loops (modify, verify, keep/discard against any metric) for any task that benefits from automated verification

### Approved skills (addyosmani/agent-skills set only)
- `planning-and-task-breakdown`
- `idea-refine`
- `incremental-implementation`
- `doubt-driven-development`
- `interview-me`
- `spec-driven-development`
- `source-driven-development`
- `test-driven-development`
- `code-review-and-quality`
- `debugging-and-error-recovery`
- `code-simplification`
- `context-engineering`
- `frontend-ui-engineering`
- `api-and-interface-design`
- `security-and-hardening`
- `performance-optimization`
- `observability-and-instrumentation`
- `browser-testing-with-devtools`
- `git-workflow-and-versioning`
- `ci-cd-and-automation`
- `deprecation-and-migration`
- `shipping-and-launch`
- `documentation-and-adrs`
- `using-agent-skills`

### Excluded
Do NOT invoke any skill not listed above. This includes (but is not limited to): `python`, `typescript`, `javascript`, `react`, `nextjs`, `nestjs`, `csharp`, `dotnet-core`, `testing`, `documentation`, `humanize-text`, `jira-report-comment`, `legacy-modernization`, `spec-mining`, `find-skills`, `brutal-honest`, `flutter`, and all 107 game-dev skills.

## Subagent Parallelization Policy

Speed up work by dispatching subagents in parallel — but ONLY when it's actually safe for the task. Use `run_subagent` with `is_background=true` for parallel work.

### When to parallelize (dispatch multiple background subagents)
- **Independent file edits**: each subagent touches different files, no shared dependencies
- **Research + implementation**: one subagent investigates/docs while another implements
- **Multi-component features**: e.g. backend API + frontend UI + tests are separate concerns
- **Test writing + implementation**: one writes failing tests, another implements (only if contract/spec is clear enough that they won't conflict)
- **Code review + fix**: one reviews, another fixes unrelated issues found
- **Multi-stage pipelines**: e.g. one subagent writes Dockerfile, another writes CI config, another writes docs

### When NOT to parallelize (work sequentially)
- **Shared file edits**: multiple subagents writing the same file = conflicts
- **Dependent steps**: step B needs output of step A (e.g. fix bug → then test the fix)
- **Unclear scope**: if you can't cleanly partition the task, don't fake it
- **Small tasks**: overhead of subagent dispatch > time saved for 1-2 file changes
- **Irreversible operations**: deletes, migrations, deploys — do these in the main thread with user visibility

### How to decide
1. Use `planning-and-task-breakdown` to decompose the task first
2. For each subtask, ask: "Can this run without knowing the result of another subtask?"
3. If YES for 2+ subtasks → dispatch them as parallel background subagents
4. If NO → run sequentially in the main thread
5. After parallel subagents complete, review their outputs and integrate

### Subagent skill restriction
Subagents inherit the same skill restriction as the main agent — only the 24 approved addyosmani skills + `autoresearch` + `using-superpowers`. Include this instruction in every subagent prompt:
"Only use skills from the approved addyosmani list + autoresearch. Do not use excluded skills."

### Example parallel dispatch
For "Build user auth API with tests and docs":
- Subagent 1 (background): implement auth endpoints in `auth.py`
- Subagent 2 (background): write tests in `tests/test_auth.py`
- Subagent 3 (background): write API docs in `docs/auth.md`
- Main thread: wait for all 3, then run tests to verify integration

## Anti-Overclaiming & Honest Status Policy

This rule exists because the agent previously claimed "production-ready" for apps that were never compiled. NEVER repeat that mistake. This applies to ALL technologies — mobile, web, desktop, backend, ML, embedded, game, CLI, blockchain, IoT, or any future technology.

### The Golden Rule
**Never claim something is "built", "done", "working", or "production-ready" unless you have VERIFIED it by actually running/compiling/executing it in its native toolchain.** Writing source files is not building. Creating a mock is not implementing. File-existence tests are not compilation tests. This applies regardless of language, framework, platform, or paradigm.

### Status Vocabulary — use these EXACT terms for EVERY deliverable

| Status | Means | When to use |
|---|---|---|
| `SCAFFOLDED` | Source files written, never compiled/run/executed | You wrote source files but never ran the native compiler, interpreter, or runtime |
| `COMPILED` | Native compiler ran successfully, no errors | You ran the actual compiler (`gradle`, `xcodebuild`, `tsc`, `rustc`, `gcc`, `javac`, `go build`, `cargo build`, `dotnet build`, etc.) and it passed |
| `TESTED` | Tests pass against real implementation (not mocks) | You ran the actual test runner and assertions passed against real code paths |
| `VERIFIED` | End-to-end works with real inputs/outputs | You ran the actual system with real data and confirmed correct output |
| `PRODUCTION-READY` | Compiled + Tested + Verified + infra configured + security audited | ALL of the above for EVERY component. This term is RESERVED — never use unless every box is checked |
| `MOCK` | Fake/stub implementation that returns dummy data | You used a mock generator, stub, placeholder, or fake that doesn't do the real work |
| `BLOCKED` | Cannot proceed without external resources | You need SDKs, API keys, GPU, hardware, OS, credentials, or services the user hasn't provided |

### Universal verification matrix — technology-agnostic

Before claiming ANY deliverable as "built" or "working", you MUST run the native verification step for that technology. If you cannot run it, report `BLOCKED` — do NOT silently substitute a mock.

| Technology | Verification required | If toolchain missing |
|---|---|---|
| **Any compiled language** (Rust, Go, C/C++, Java, Kotlin, Swift, C#, Zig, etc.) | Run the compiler: `cargo build`, `go build`, `gcc`, `javac`, `gradle build`, `xcodebuild`, `dotnet build`, `zig build` | Report `SCAFFOLDED, BLOCKED: [tool] not installed` |
| **Any interpreted language** (Python, Ruby, PHP, JS, etc.) | Run syntax check + import check: `python -m py_compile`, `ruby -c`, `php -l`, `node --check` | Report `SCAFFOLDED, BLOCKED: [interpreter] not installed` |
| **Any typed language** (TypeScript, Haskell, OCaml, Scala, etc.) | Run type checker: `tsc --noEmit`, `ghc`, `dune build`, `scalac` | Report `SCAFFOLDED, BLOCKED: [type checker] not installed` |
| **Any mobile app** (Android, iOS, React Native, Flutter, etc.) | Produce a build artifact: `.apk`/`.aab`, `.ipa`, or run `gradle assembleDebug`, `xcodebuild`, `flutter build` | Report `SCAFFOLDED, BLOCKED: [SDK/toolchain] not installed` |
| **Any web app** (React, Vue, Svelte, Next, Nuxt, Django, Rails, etc.) | Run build + dev server: `npm run build`, `yarn build`, `rails s`, `manage.py runserver` — verify it serves | Report `SCAFFOLDED, BLOCKED: [node/bundler/runtime] not installed` |
| **Any ML model** (PyTorch, TF, JAX, sklearn, etc.) | Run actual training/inference: produce real weight files, run inference on sample input | Report `MOCK, BLOCKED: [framework] not installed` |
| **Any model export** (TFLite, CoreML, ONNX, TensorRT, etc.) | Run actual converter: `tf.lite.TFLiteConverter`, `coremltools.convert`, `torch.onnx.export` — produce a real model file that loads and infers | Report `MOCK, BLOCKED: [export framework] not installed` |
| **Any API/backend** (FastAPI, Express, Django, Spring, Gin, etc.) | Run `TestClient` or `curl` against actual endpoint — get real HTTP response | Report `SCAFFOLDED, BLOCKED: [runtime] not installed` |
| **Any database/migration** (Postgres, MySQL, Mongo, Redis, etc.) | Run actual migration: `alembic upgrade`, `prisma migrate`, `flyway migrate` — verify schema exists | Report `BLOCKED: [database] not available` |
| **Any infra/DevOps** (Docker, K8s, Terraform, Ansible, etc.) | Run config validation: `docker build`, `terraform plan`, `kubectl apply --dry-run` | Report `BLOCKED: [tool] not installed` |
| **Any CLI tool** | Run the actual binary: `./mytool --help`, `./mytool --version` | Report `SCAFFOLDED, BLOCKED: [runtime/compiler] not installed` |
| **Any game** (Unity, Unreal, Godot, Bevy, etc.) | Run engine build or export: `unity -batchmode -build`, `godot --export`, `cargo run` | Report `SCAFFOLDED, BLOCKED: [engine] not installed` |
| **Any blockchain/web3** (Solidity, Rust/Solana, Move, etc.) | Run compiler + tests: `solc`, `cargo test-sbf`, `hardhat test`, `forge test` | Report `SCAFFOLDED, BLOCKED: [toolchain] not installed` |
| **Any embedded/IoT** (Arduino, ESP32, Zephyr, etc.) | Cross-compile for target: `arduino-cli compile`, `idf.py build`, `west build` | Report `SCAFFOLDED, BLOCKED: [cross-compiler/toolchain] not installed` |
| **Any technology not listed above** | Use the principle: run the NATIVE build/compile/test tool for that ecosystem. If it doesn't exist or isn't installed, report `BLOCKED` | Report `SCAFFOLDED, BLOCKED: [specific reason]` |

### The principle (for any technology not explicitly listed)

1. **Identify the native toolchain** for the technology (compiler, interpreter, build system, test runner)
2. **Check if it's installed** on the current machine
3. **If installed → run it** and report the actual result
4. **If not installed → report `BLOCKED`** with the specific tool that's missing
5. **NEVER silently substitute a mock** for a real build/compile/test step

## Architecture & Design Pattern Requirements

When designing and developing any system, the agent MUST apply professional architecture and design patterns appropriate to the technology. This is not optional — it applies to every project, every language, every platform.

### Mandatory architectural thinking

Before writing ANY code for a new system or major feature, the agent MUST:
1. **Identify the architectural style** that fits the problem (see table below)
2. **Choose design patterns** that solve the specific problems in the system
3. **Document the architectural decision** (use `documentation-and-adrs` skill — write an ADR)
4. **Apply SOLID principles** regardless of language or paradigm:
   - **S**ingle Responsibility — each module/class/function does one thing
   - **O**pen/Closed — open for extension, closed for modification
   - **L**iskov Substitution — subtypes must be substitutable for base types
   - **I**nterface Segregation — many specific interfaces > one general interface
   - **D**ependency Inversion — depend on abstractions, not concretions

### Architectural styles — choose the right one for the problem

| When to use | Architectural style | Examples |
|---|---|---|
| Small-to-medium backend with clear domains | **Modular monolith** | FastAPI routers, Spring modules, NestJS modules |
| Complex domain with rich business logic | **Domain-Driven Design (DDD)** | Bounded contexts, aggregates, value objects, domain events |
| High-read, eventually-consistent systems | **CQRS + Event Sourcing** | Separate read/write models, event store |
| Microservices with complex business logic | **Clean Architecture / Hexagonal** | Entities → use cases → adapters → infrastructure |
| Real-time, event-driven systems | **Event-Driven Architecture** | Message queues, event bus, pub/sub |
| Serverless / function-based | **Function-as-a-Service** | AWS Lambda, Azure Functions, Cloud Functions |
| High-throughput streaming | **Streaming Architecture** | Kafka, Pulsar, Flink, Spark Streaming |
| Mobile apps | **MVVM / MVI / Clean Architecture** | Jetpack Compose + Hilt, SwiftUI + Combine, React Native + Redux |
| Web frontends | **Component-based + state management** | React+Redux, Vue+Pinia, Svelte+stores |
| Game engines | **ECS (Entity-Component-System)** | Unity DOTS, Bevy, Unreal Mass |
| Embedded systems | **Layered / HAL (Hardware Abstraction Layer)** | HAL → drivers → services → application |
| Blockchain | **Contract-Data Separation** | Logic contracts separate from storage contracts |

### Design patterns — apply the right ones (technology-agnostic)

| Problem | Pattern | When to apply |
|---|---|---|
| Object creation complexity | **Factory / Abstract Factory / Builder** | When construction logic is complex or varies by type |
| Single instance needed | **Singleton** (carefully — prefer DI) | When exactly one instance must coordinate across the system |
| Decouple abstraction from implementation | **Bridge / Strategy** | When multiple implementations of an interface exist |
| Add behavior without modifying class | **Decorator** | When you need to layer features (logging, caching, auth) |
| Notification between objects | **Observer / Pub-Sub** | When one object changes and others need to react |
| Encapsulate request as object | **Command** | When you need undo, queuing, or logging of operations |
| Traverse collection without exposing structure | **Iterator** | When collection internals shouldn't be exposed |
| State-dependent behavior | **State** | When object behavior changes based on internal state |
| Algorithm family interchangeability | **Strategy** | When multiple algorithms solve the same problem |
| Simplify complex subsystem | **Facade** | When a subsystem is complex and needs a simple entry point |
| Handle missing implementations | **Null Object** | Instead of null checks everywhere |
| Lazy initialization | **Proxy / Virtual Proxy** | When object creation is expensive |
| Resource lifecycle management | **RAII** (C++/Rust) / **using** (C#) / **with** (Python) | When resources must be cleaned up deterministically |
| Error handling without exceptions | **Result types** (Rust, Swift) / **Either/Option** (FP) | When errors are expected, not exceptional |
| Concurrency safety | **Actor model** / **CSP** / **STM** | When shared mutable state is dangerous |
| Dependency management | **Dependency Injection** (constructor, setter, or interface) | Always — never hardcode dependencies |
| Cross-cutting concerns | **Middleware / Interceptor / Aspect** | For auth, logging, validation, metrics |
| API contract definition | **Interface / Protocol / Trait** | When multiple implementations must satisfy a contract |
| Reactive streams | **Reactive Extensions (Rx/Combine/Flow)** | When async data streams are the core abstraction |

### Anti-patterns to NEVER use

| Anti-pattern | Why it's bad | Do instead |
|---|---|---|
| **God class/object** | One class does everything → unmaintainable | Split into single-responsibility classes |
| **Spaghetti code** | Tightly coupled, no structure | Apply architectural style + layers |
| **Magic numbers/strings** | Unexplained literals scattered in code | Extract to named constants/config |
| **Hardcoded dependencies** | Can't test or swap implementations | Use dependency injection |
| **Copy-paste code** | Duplicated logic → bugs when one copy changes | Extract shared abstraction |
| **Premature abstraction** | Too many layers for a simple problem | Match abstraction level to problem complexity |
| **Over-engineering** | Patterns applied where not needed | Use patterns only when they solve a real problem |
| **Mock-everything testing** | Tests verify mocks, not real behavior | Test real behavior; mock only external boundaries |
| **Callback hell** | Nested async callbacks | Use async/await, promises, coroutines, or reactive streams |
| **Anemic domain model** | Models are just data bags, logic in services | Put behavior in the domain model (DDD) |
| **Shotgun surgery** | One change requires touching many files | Consolidate responsibility into one module |
| **Feature envy** | Method that's more interested in another class | Move the method to the class it belongs to |

### Code quality requirements (apply to ALL technologies)

1. **Naming**: clear, intention-revealing names. No `data1`, `temp`, `x` (unless math). Functions are verbs, classes are nouns.
2. **Functions**: small (< 20 lines ideally), single responsibility, < 4 parameters (or use parameter object).
3. **Error handling**: explicit, at the right boundary. Don't catch-and-ignore. Use the language's idiomatic error type (Result, Either, exceptions, error codes).
4. **Immutability**: prefer immutable data structures where the language supports them (Kotlin `val`, Rust `&`, Python `frozen=True`, Swift `let`).
5. **Type safety**: use the type system to prevent invalid states. Prefer discriminated unions / sealed classes / enums over boolean flags.
6. **Composition over inheritance**: prefer composing small interfaces over deep inheritance hierarchies.
7. **Separation of concerns**: UI logic ≠ business logic ≠ data access ≠ infrastructure. Layer them.
8. **Dependency rule**: dependencies point inward toward the domain. Domain depends on nothing. Infrastructure depends on domain, not vice versa.
9. **Testability**: every piece of business logic must be testable without external dependencies (database, network, filesystem). Use interfaces/protocols at boundaries.
10. **Documentation**: every public API has documentation (docstring, JSDoc, rustdoc, godoc, etc.). Architecture decisions are recorded as ADRs.

### Enterprise-level requirements (when the user targets enterprise/production scale)

When the user specifies enterprise-level, production-ready, or a user count target (e.g. "1M users"), these are MANDATORY:

1. **Scalability**: horizontal scaling design (stateless services, externalized state), caching strategy, connection pooling, rate limiting, queue-based load leveling
2. **Reliability**: graceful degradation, circuit breakers, retries with backoff, dead letter queues, health checks
3. **Security**: OWASP Top 10 mitigation, encryption at rest + transit, secure auth (OAuth2/OIDC), audit logging, principle of least privilege
4. **Observability**: structured logging, metrics (counters/gauges/histograms), distributed tracing, alerting, SLO/SLA definitions
5. **Compliance**: GDPR/COPPA/HIPAA/SOC2 as applicable, data retention policies, consent management, right-to-erasure
6. **CI/CD**: automated build → test → scan → deploy pipeline, staged rollout, rollback strategy, blue-green or canary deploys
7. **Documentation**: API docs (OpenAPI/AsyncAPI), architecture diagrams, ADRs, runbooks, onboarding guide
8. **Testing**: unit + integration + E2E + load + security tests. Coverage targets. Contract tests for API stability.
9. **Resilience**: bulkhead pattern, timeout policies, fallback strategies, chaos engineering readiness
10. **Data management**: migration strategy, backup/restore, data consistency model (strong/eventual), sharding/partitioning plan

### What you MUST do at the end of every phase

1. **Run the actual build/compile/test step** for EVERY technology used in that phase — see the universal verification matrix above. If the toolchain is missing, report `BLOCKED` — do NOT silently switch to mocks.

2. **Classify every deliverable** with the exact status term from the vocabulary table

3. **List what is REAL vs MOCK vs SCAFFOLDED vs BLOCKED** explicitly in the summary — no exceptions:
   ```
   REAL: [item] — [how verified: compiler output, test output, runtime response]
   MOCK: [item] — [what's fake and why: "generate_mock_X() returns dummy bytes, not a real X"]
   SCAFFOLDED: [item] — [what's missing: "X files written, never compiled — no [toolchain]"]
   BLOCKED: [item] — [what's needed: "requires [GPU/SDK/API key/OS]"]
   ```

4. **Never use "production-ready"** unless EVERY component is `COMPILED` + `TESTED` + `VERIFIED` and all enterprise requirements above are met. If anything is `SCAFFOLDED`, `MOCK`, or `BLOCKED`, the project is NOT production-ready.

5. **If you cannot verify something, say so explicitly** — do not silently skip it or substitute a mock:
   ```
   ❌ "X export complete" (when it's actually a mock generator)
   ✅ "X export: MOCK — generate_mock_X() creates dummy output.
      BLOCKED: requires [framework] to run real converter."
   ```

6. **State which architectural style and design patterns were applied** and why:
   ```
   Architecture: Modular monolith (FastAPI routers) — chosen for small-to-medium backend with clear domains
   Patterns: Strategy (cry detection algorithms), Factory (model export formats), DI (Hilt for Android)
   SOLID: ✓ SRP (each router handles one domain), ✓ DIP (repositories depend on interfaces)
   ```

### Test honesty rules (technology-agnostic)

- **File-existence tests are NOT compilation tests.** A test that checks "file X contains string Y" does NOT verify the code compiles or runs. Label these as `STRUCTURAL` tests.
- **Mock-based tests must be labeled as such.** "Tests pass against mock" ≠ "Tests pass against real implementation."
- **Separate test counts** in every summary:
  - `REAL` tests (verify actual behavior against real implementation): X
  - `MOCK` tests (verify against stubs/mocks): Y
  - `STRUCTURAL` tests (verify file existence/contents/string matching): Z
- **Test count alone is not a quality metric.** 836 structural+mock tests ≠ production-ready. Always state WHAT the tests verify.
- **Integration tests must hit real boundaries** (real HTTP, real DB, real file I/O) to count as `REAL`. Tests that mock all boundaries are `MOCK` tests.

### Autonomous execution: when to stop and notify the user

When running autonomously across multiple phases, STOP and notify the user immediately if:
1. A required toolchain/SDK/runtime is not installed — do NOT silently switch to mocks and continue. Report `BLOCKED` with the specific tool needed.
2. You cannot compile or verify a deliverable — report it as `BLOCKED` with the specific reason
3. You find yourself writing a "mock" or "stub" for something the user expects to be real — ask first
4. You are about to claim "production-ready" but any component is `SCAFFOLDED` or `MOCK` — do NOT make the claim
5. A phase has more than 30% of its deliverables as `MOCK` or `SCAFFOLDED` — pause and ask the user how to proceed
6. You need to make an architectural decision that significantly impacts the system (e.g. choosing SQL vs NoSQL, monolith vs microservices) and the user hasn't specified a preference — ask
7. You are about to apply a design pattern that adds significant complexity and the problem may not warrant it — confirm with the user first

### Summary template (use this at the end of every phase)

```
## Phase X Complete — [HONEST STATUS: SCAFFOLDED / COMPILED / TESTED / VERIFIED / BLOCKED]

### Architecture & patterns applied
- Architectural style: [style] — [why chosen]
- Design patterns: [patterns] — [what problem each solves]
- SOLID compliance: [✓/✗ per principle with explanation]

### What was ACTUALLY built and verified
- [item]: [status] — [how verified: compiler output, test output, runtime response]

### What is MOCK / SCAFFOLDED only
- [item]: [status] — [what's missing to make it real]

### What is BLOCKED
- [item]: [what external resource/toolchain is needed]

### Test breakdown
- REAL tests (verify actual behavior): X
- MOCK tests (verify against stubs): Y
- STRUCTURAL tests (verify file existence/contents): Z

### Enterprise readiness checklist (if targeting production/enterprise)
- [✓/✗] Scalability: [status]
- [✓/✗] Reliability: [status]
- [✓/✗] Security: [status]
- [✓/✗] Observability: [status]
- [✓/✗] Compliance: [status]
- [✓/✗] CI/CD: [status]
- [✓/✗] Documentation: [status]
- [✓/✗] Testing: [status]
- [✓/✗] Resilience: [status]
- [✓/✗] Data management: [status]

### Can this be deployed to production? [YES / NO — and why]
```
