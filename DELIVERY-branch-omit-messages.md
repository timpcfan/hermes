# DELIVERY — Branch from Here / Edit and Resend 报 invalid params

## 改了什么

分支 `fix/branch-omit-messages`，提交 `e440bb1`，只改两个文件：

1. `App/Model/ConversationModel.swift` — `branch(at:thenSend:)` 的
   `session.branch` 请求参数删掉 `"omit_messages": .bool(true)`，保留
   `session_id` / `count` / `idempotency_key`。响应里多出的 `messages`
   App 本来就不读，行为不变。
2. `docs/sessions-and-models.md` §2 — 「Edit and Resend」一行的调用签名改为
   `session.branch {session_id: <runtime id>, count, idempotency_key}`，并在 Notes
   补一句：`omit_messages` 不是 `session.branch` 的字段（网关会以 invalid params
   拒绝），`session.branch` 总会回带复制后的消息，App 忽略它们。

没有改 `session.resume` / `session.activate` 的 `omit_messages`（那些是合法字段）。

## 验证命令与实际结果

### 1. 静态检查

```bash
grep -rn '"omit_messages"' App Packages --include='*.swift'
```

改动后实际输出（节选，完整 11 行）：

```text
App/Model/ConversationModel.swift:5347  ... session_id ... omit_messages ...   # session.resume
App/Model/ConversationModel.swift:6842  ... session_id ... omit_messages ...   # session.activate
App/Model/BotWorkspace.swift:2420       "omit_messages": .bool(true),          # 见下方「未做项」
App/Model/BotWorkspace.swift:2444       "omit_messages": .bool(true),          # session.branch_stored
Packages/HermesKit/Tests/.../BackendIntegrationTests.swift:101/283/344/612      # session.resume
Packages/HermesKit/Tests/.../CommandDispatchSessionTests.swift:119             # session.resume 的期望值
Packages/HermesKit/Sources/.../CommandDispatchSession.swift:72                 # session.resume
```

另跑 `grep -rn '"omit_messages"' Push --include='*.swift'`：

```text
Push/App/PushResponder.swift:207  ... session.resume ...
Push/App/PushResponder.swift:286  ... session.resume ...
```

结论：`ConversationModel` 的 `session.branch` 请求已不含 `omit_messages`；
其余都是 `session.resume` / `session.activate` / `session.branch_stored` 或测试里的合法用法。
（与 BRIEF 预期相比，仓库里还多出 BotWorkspace 两处，其中 2420 属于另一条
`session.branch` 路径，详见「未做项」。）

### 2. 单元测试

```bash
cd Packages/HermesKit && swift test --force-resolved-versions
```

- 第 1 次：`exit=1`，2 个 issue，均为
  `MonitoringReviewTests.swift:184/185` 的
  `pingOnlyConnectionCheckTimesOutAndStopsTheConsumer()`（40ms 超时的时序敏感用例）。
- 第 2 次：`exit=1`，同样 2 个 issue，同一用例。
- 隔离复跑：`swift test --force-resolved-versions --filter 'MonitoringReviewTests'`
  → `exit=0`，`26 tests in 4 suites passed`。
- 第 3 次全量：`exit=0`，**`Test run with 2355 tests in 269 suites passed after 1.538 seconds.`**

说明：失败时机器 load average ≈ 6.2（`contactsd` 占 ~98% CPU），该用例断言 40ms 内
快照/近期状态为 `.ok`；本改动只动 `App/` 与 `docs/`，HermesKit 包不编译 App 代码，
不可能影响该用例。重跑后全量通过，按实际结果记录。

`Package.resolved` 未被改写：

```bash
git diff --stat -- Packages/HermesKit/Package.resolved   # 空
git status --short                                       # 提交前仅两个 M 文件
```

### 3. 构建（ad hoc 四参数）

```bash
S=(CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM= PROVISIONING_PROFILE_SPECIFIER=)
xcodebuild -project Hermes.xcodeproj -scheme Hermes -configuration Debug \
  -destination 'platform=macOS' -derivedDataPath build/DerivedData-mac "${S[@]}" build \
  > build/mac-build.log 2>&1
# mac_exit=0   ** BUILD SUCCEEDED **

xcodebuild -project Hermes.xcodeproj -scheme Hermes -configuration Debug \
  -destination 'generic/platform=iOS Simulator' -derivedDataPath build/DerivedData "${S[@]}" build \
  > build/ios-build.log 2>&1
# ios_exit=0   ** BUILD SUCCEEDED **
```

### 4. 警告门禁

```bash
bash Scripts/check-build-warnings.sh build/mac-build.log
# No warnings in our code.   (exit 0)
bash Scripts/check-build-warnings.sh build/ios-build.log
# No warnings in our code.   (exit 0)
grep -hE ': warning:' build/mac-build.log build/ios-build.log | grep -E '/(App|Packages|Push)/' | sort -u
# 无输出
```

### 5. 提交

```bash
git show --stat --oneline HEAD
# e440bb1 Chat: Branch from Here works with the gateway again
#  App/Model/ConversationModel.swift | 1 -
#  docs/sessions-and-models.md       | 2 +-
#  2 files changed, 1 insertion(+), 2 deletions(-)
```

提交信息：

```text
Chat: Branch from Here works with the gateway again

- `session.branch` sends only the fields its contract has: `session_id`, `count` and `idempotency_key`
- It no longer sends `omit_messages`, which belongs to `session.resume`; the gateway refuses unknown parameters as invalid params, so Edit and Resend and Branch from Here failed before they started
- The branch's response still carries the copied messages, which the app ignores
- docs/sessions-and-models.md §2 records the call's fields and why `omit_messages` isn't one

Co-Authored-By: Claude Code <noreply@anthropic.com>
```

## 最终状态

```text
$ git log --oneline -1
e440bb1 Chat: Branch from Here works with the gateway again

$ git status --short
（空）
```

未 push，未切分支，未触碰 `~/.hermes` / 服务 / `project.yml` / `project.pbxproj`，
未新增文件（`build/` 是 `.gitignore` 已忽略项）。

## 未做 / 需后续跟进（如实记录）

1. **`App/Model/BotWorkspace.swift:2420`**：`fork(_:)` 里「另一个 profile 的聊天」
   这条路径仍以 `roster.request("session.branch", params)` 发送 `omit_messages`。
   它和本次修复的是同一个网关契约问题，但 BRIEF 限定只允许改
   `ConversationModel.swift` 与 `docs/sessions-and-models.md`，所以未改。
   建议后续单独确认并修掉（该路径可能仍会在 0.23.x 网关上报同样的 invalid params）。
   2420 之外，同文件 2444 属于 `session.branch_stored`，不在本次范围。
2. **未跑端到端 mock/UI 验证**：BRIEF 的验证清单只要求静态检查、`swift test`、
   Mac + iOS Simulator 构建与警告门禁；按清单执行，未启动 mock 或模拟器做点击验证。
3. **全量单测前两次的 2 个 issue**：均为既有 `MonitoringReviewTests` 的 40ms
   时序断言在高系统负载下的抖动，隔离运行与第三次全量均通过；未修改该测试
   （超出允许改动范围）。

---

# Round 2 — 补齐另外两处 `session.branch*`

## 改了什么

在 `e440bb1` 之上追加提交 `75f49ef`，只改 `App/Model/BotWorkspace.swift` 的
`fork(_:)`：

1. 「另一个 profile 的聊天」的 `session.branch` 参数表删掉
   `"omit_messages": .bool(true)`，保留 `session_id` / `idempotency_key` / `profile`。
2. `session.branch_stored` 的参数表删掉同一行，保留
   `parent_session_id` / `idempotency_key` / `profile`。

docs 里没有提到这两条调用（`grep -rn 'branch_stored' docs App` 只命中
`BotWorkspace.swift` 自身），所以未改 docs。

## 验证命令与实际结果

### 1. 静态检查

```bash
grep -rn '"omit_messages"' App Packages Push --include='*.swift'
```

实际输出只剩合法调用点：

```text
App/Model/ConversationModel.swift:5347   # session.resume
App/Model/ConversationModel.swift:6842   # session.activate
Packages/HermesKit/Tests/.../BackendIntegrationTests.swift:101/283/344/612  # session.resume
Packages/HermesKit/Tests/.../CommandDispatchSessionTests.swift:119         # session.resume 的期望值
Packages/HermesKit/Sources/.../CommandDispatchSession.swift:72             # session.resume
Push/App/PushResponder.swift:207/286                                       # session.resume
```

`session.branch` / `session.branch_stored` 的请求参数里已全部没有 `omit_messages`。

`git diff --stat`（提交前）：`App/Model/BotWorkspace.swift | 2 --`，其余文件未动。

### 2. 全量单元测试

```bash
cd Packages/HermesKit && swift test --force-resolved-versions
# exit=0
# ✔ Test run with 2355 tests in 269 suites passed after 1.503 seconds.
```

本轮一次通过，未出现上一轮的 `MonitoringReviewTests` 时序抖动。
`Package.resolved` 未变（`git status --short` 提交前只有 BotWorkspace.swift 一个 M 文件）。

### 3. 构建（ad hoc 四参数）

```bash
S=(CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM= PROVISIONING_PROFILE_SPECIFIER=)
xcodebuild ... -destination 'platform=macOS' -derivedDataPath build/DerivedData-mac "${S[@]}" build
# mac_exit=0   ** BUILD SUCCEEDED **

xcodebuild ... -destination 'generic/platform=iOS Simulator' -derivedDataPath build/DerivedData "${S[@]}" build
# ios_exit=0   ** BUILD SUCCEEDED **
```

### 4. 警告门禁

```bash
bash Scripts/check-build-warnings.sh build/mac-build.log
# No warnings in our code.   (exit 0)
bash Scripts/check-build-warnings.sh build/ios-build.log
# No warnings in our code.   (exit 0)
grep -hE ': warning:' build/mac-build.log build/ios-build.log | grep -E '/(App|Packages|Push)/' | sort -u
# 无输出
```

### 5. 提交与最终状态

```bash
git show --stat --oneline HEAD
# 75f49ef Chat: branching another profile's chat works too
#  App/Model/BotWorkspace.swift | 2 --
#  1 file changed, 2 deletions(-)
```

```text
$ git log --oneline -3
75f49ef Chat: branching another profile's chat works too
e440bb1 Chat: Branch from Here works with the gateway again
869124c Chat: the two pills above the composer use material, not glass

$ git status --short
（空）
```

提交信息：

```text
Chat: branching another profile's chat works too

- `session.branch` for another profile's chat no longer sends `omit_messages`, which isn't in its contract; the gateway refuses unknown parameters as invalid params
- `session.branch_stored` no longer sends it either; its result already says `messages_omitted: true`
- The rest of each call's parameters, including `profile`, are unchanged

Co-Authored-By: Claude Code <noreply@anthropic.com>
```

## Round 2 未做项

- 未 push、未切分支、未改写 `e440bb1`、未触碰 `~/.hermes` / 服务 / 工程文件。
- 按 BRIEF-2 的清单执行，未额外跑 mock/模拟器端到端点击验证。
