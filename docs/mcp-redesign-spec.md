# OShell MCP 架构与交互重构规范（Codex 执行蓝图）

本文档为 OShell MCP 功能的完整重构设计与工程实施规范，供开发 Agent（Codex）直接按序实现与验收。

---

## 1. 核心目标与工程红线

### 1.1 设计目标
1. **命令级输入租约（Command-Level Lease）**：仅在 Shell 钩子握手期间或 Agent 命令实际运行期间锁定终端人工输入；待命间隙允许用户在终端自由敲命令、粘贴或使用文件联动，彻底消除空闲吞键与“存档未结束无法重新授权”死锁。
2. **作用域级批量与动态授权（对齐 `QuickSendScope`）**：支持与快捷发送栏一致的 7 种授权范围（当前会话、当前标签内的分屏、当前分组、选择分组…、全部会话（本窗口）、可见会话、手动选择会话…），结合**延迟按需 Shell 注入（Lazy Integration）**，实现窗口/分组内新建或重连终端的自动纳管与零打扰准备。
3. **终端现场内联交互（Inline HUD Bar）**：在每个受控 `TerminalPane` 顶部提供紧凑状态栏与可展开的内联审批栏（支持完整命令滚动预览、`⌘⏎` 批准、`⌘⎋` 拒绝、会话级命令放行），无需打开右侧面板即可完成日常交互。
4. **语义分词与真实可用的三级权限**：使用轻量 Shell 词法分析替代粗暴字符切分，消除路径/参数子词误杀；让 `请求批准 (ask)`、`帮我批准 (assist)`、`完全访问 (full)` 名副其实。
5. **纯净最新版 4 工具协议（不兼容旧版 MCP 工具集）**：废弃旧版 8 工具状态机与 `legacy` Base64 双轨格式，对外仅提供面向大模型优化的 `sessions_list`、`session_exec`、`session_read`、`session_stop` 四个工具，内置默认 `text` 净化视图与透明审批等待。

### 1.2 绝对红线约束（必须严格遵守）
- **严禁触碰跨端共享配置协议**：不得修改 `SharedConfigurationContract.swift`、`shared_configuration_schema.json`、`Configuration`、`SessionProfile` 或 `SessionPreferences`。注意：`WorkspaceQuickSend.swift` 将 `quickSendScope` 存入了 `configuration.preferences`，**MCP 的授权范围、服务开关、配对信息及覆盖规则严禁写入 `configuration.preferences` 或 `OShell.shared-vault`**，仅保存在窗口运行时内存、本机 `UserDefaults`（`OShell.mcp.*`）及本机私有目录 `agent/`。
- **不做旧版 MCP 协议向后兼容**：直接移除 `task_start`、`command_submit`、`task_end`、`task_stop`、`operation_read`、`session_state` 旧工具暴露与 `format=legacy` 分支；本机旧 `intent-*.bin` 磁盘持久化收据机制一并移除（改为协调器内存态在途请求去重）；现有 Agent 相关自动化测试须同步更新为验证新协议与新交互。
- **保留核心安全与加密审计基石**：保留 Unix Socket 同 UID 校验（`getpeereid`）、配对凭据 SHA-256 摘要存储、无远端落盘的内存分帧 Shell 钩子注入、`OSHELL-AUDIT-1` 认证加密审计与回放、敏感输入跨字节块脱敏。
- **遵循项目 UI 与工程纪律**：遵循 [docs/ui-design.md](ui-design.md) 与 [AGENT.md](../AGENT.md)。全部使用原生 AppKit 控件、SF Symbols 和语义色；不添加常驻轮询动画或呼吸灯定时器；颜色状态必须同时具备文字或图标说明；任务结束前必须更新验证摘要并运行 `python3 scripts/clean-local-builds.py` 检查及 `--apply` 清理构建产物。

---

## 2. 模块详细规格设计

### 2.1 模块一：作用域级授权模型与延迟按需注入（Scope Grant & Lazy Integration）

#### 2.1.1 授权范围定义（复用 `QuickSendScope`）
直接复用 `OShellCore` 中的 `QuickSendScope` 枚举作为窗口级 MCP 授权范围选择器选项，保持与 `QuickSendBar` 完全一致的心智模型与菜单顺序：

| 枚举项 (`QuickSendScope`) | 菜单显示标题 | 按钮折叠态标题示例 | 动态纳管语义 |
| :--- | :--- | :--- | :--- |
| `.current` | `当前会话` | `当前会话 · 1` | 绑定授权时刻选中的单个 `TerminalPane.id`（静态目标，切换标签不自动漂移授权，防误触其他终端） |
| `.tab` | `当前标签内的分屏` | `当前标签内的分屏 · 2` | 绑定授权时刻选中 `TerminalTab.id`，动态包含该标签下的所有分屏 `layout.panes` |
| `.currentGroup` | `当前分组` | `当前分组 · 后端组 · 3` | 绑定授权时刻的 `currentQuickSendGroupID`，动态包含该分组内现有及后续拖入/新建的所有终端 |
| `.selectedGroups` | `选择分组…` | `选择分组 · 5` | 弹窗多选一组 `TabGroupNode.id`（不与 `quickSendSelectedGroups` 共用变量），动态包含所选分组内所有终端 |
| `.all` | `全部会话（本窗口）` | `全部会话 · 6` | 绑定当前 `WorkspaceController`，动态包含本窗口现有及后续新建/重连的所有终端 |
| `.visible` | `可见会话` | `可见会话 · 2` | 动态解析本窗口当前可见（`window != nil && !isHiddenOrHasHiddenAncestor && !visibleRect.isEmpty`）的所有分屏 |
| `.selected` | `手动选择会话…` | `已选会话 · 3` | 弹窗勾选指定的 `TerminalPane.id` 集合（不与 `quickSendSelected` 共用变量） |

> **关键区分**：`.current` 与 `.tab` 在点击“开启授权”时锁定对应的 `paneID` / `tabID`（而非跟随用户后续焦点切换动态改变），避免用户切去查看生产服务器标签时 Agent 突然在错误的“当前会话”上执行命令；而 `.all`（本窗口）、`.currentGroup` / `.selectedGroups`（分组）、`.tab`（分屏容器内新增分屏）天然作为容器动态生效。同时保留终端标签右键菜单 **“交给 Agent…”**，作为单独把某一个终端加入手动/独立授权的快捷入口。

#### 2.1.2 窗口授权状态与单终端覆盖（`WorkspaceAgentAuthorization`）
每个 `WorkspaceController` 维护独立的 MCP 授权状态（不与 `QuickSendBar` 状态耦合）：
```swift
struct WorkspaceAgentAuthorization {
    var active: Bool = false
    var scope: QuickSendScope = .current
    var clientID: UUID? = nil              // nil 表示“所有已配对本机客户端”，非 nil 限定单一客户端
    var defaultPermission: AgentPermission = .assist
    var anchoredPaneID: UUID?              // scope == .current 时锁定的 pane.id
    var anchoredTabID: UUID?               // scope == .tab 时锁定的 tab.id
    var selectedGroupIDs: Set<UUID> = []   // scope == .selectedGroups / .currentGroup 时记录的分组 ID
    var selectedPaneIDs: Set<UUID> = []    // scope == .selected 时记录的 pane.id
    var extraGrantedPaneIDs: Set<UUID> = [] // 通过右键“交给 Agent”单独追加的 pane.id
    var excludedPaneIDs: Set<UUID> = []    // 在窗口/分组授权下，被用户手动点“移出授权”排除的 pane.id
    var permissionOverrides: [UUID: AgentPermission] = [:] // 单终端独立调整的权限覆盖
}
```
- **有效受控终端判定**：`pane.agentEligible == true` 且属于当前有效 `WorkspaceAgentAuthorization` 解析出的集合（减去 `excludedPaneIDs`，加上 `extraGrantedPaneIDs`）。
- **SSH 重连与新建标签**：在 `.all` 或分组授权下，新建标签自动纳入；同一 `TerminalPane` 发生 SSH 断线重连（`agentGeneration` 更新）时，旧运行时 `PaneRuntimeState` 自动归档封口清理，重连成功后因其 `pane.id` 仍在窗口/分组范围内，无需用户重新点击授权即可恢复对 Agent 可见。

#### 2.1.3 延迟按需 Shell 注入（Lazy Integration）与归档复用
- **开启授权零写入**：用户在界面开启窗口/分组/会话授权时，**不立即向终端发送 Shell 引导脚本，也不立即创建空的 `.oshell-audit` 文件**。这样即便分组内有终端正在运行 `vim`、`top` 或等待输入，授权操作也能 100% 立即成功，不会报错阻断。
- **按需激活运行时与审计（`ensureRuntime`）**：
  - 当 Agent 首次对该终端调用 `session_exec`（或调用 `session_read(include_screen=true)` 读取屏幕内容）时，协调器为当前 `(pane.id, pane.agentGeneration)` 按需创建或复用 `PaneAgentRuntime`：
    - 若 `pane.agentAudit` 已存在且属于同一 `agentGeneration` 且无错误：**直接复用该 `AgentAudit`**（追加 `grant` 事件），彻底消除 `"此终端仍在存档，请先明确结束当前存档再重新授权"` 错误！
    - 若 `pane.agentAudit` 属于旧代次或已失效：先自动调用 `finish(reason: "切换新连接代次")` 封口清理，再新建 `AgentAudit`。
  - 对于 `session_exec`：若当前 `runtime.integrated == false`，检查 `pane.agentCanInitialize`：
    - 若满足空闲条件，自动触发内存分帧握手（`integration(pane)`），等待 `OSHELL;<token>;ready` 回调（超时 5 秒）后立即无缝下发命令；
    - 若当前不满足空闲条件（例如用户正在编辑命令行或处于全屏 TUI），在 `min(wait_ms, 3000)` 内等待其恢复空闲，超时则返回结构化状态/错误原因，不向繁忙终端强行注入脚本。

#### 2.1.4 服务开关持久化
- 本机 `UserDefaults` 存储布尔键 `OShell.mcp.serviceEnabled`。
- 应用启动完成且安全解锁后（如 `WorkspaceController` 就绪时），若 `OShell.mcp.serviceEnabled == true`，自动调用 `AgentCoordinator.shared.enable()`。
- 用户首次点击“添加客户端…”创建配对时，若服务尚未开启，自动开启服务并保存 `serviceEnabled = true`。

---

### 2.2 模块二：命令级输入租约（Command-Level Lease）与状态机

每个已激活的终端运行时（`PaneAgentRuntime`）包含如下运行状态：
- `idle`：已授权待命（尚未注入钩子，或钩子已就绪且无在途命令）。
- `preparingShell`：正在发送引导帧并等待 `ready`（最长 5 秒）。
- `pendingApproval`：Agent 已提交命令，正在等待用户在内联栏批准或拒绝。
- `executing`：命令已写入 PTY，等待 Shell `start` / `end` 标记返回。
- `paused(reason: String)`：因用户按 `Ctrl+C`、双击 `Esc`、命令进入全屏 Alternate Buffer、出现密码提示或命令超时（30 秒未收到 `start` 或 30 分钟未收到 `end`）而暂停自动执行。

#### 人工输入与联动路由规则
1. **放行态（`idle`、`pendingApproval`、`paused`）**：
   - `AgentCoordinator.consumeHuman` 返回 `false`（**不拦截任何人工按键**）。
   - `TerminalPane.agentWillSend` 允许 `human` 输入正常写入 PTY（若 `agentAudit` 已激活，按原有规则记录 `input_enqueued`）。
   - 注意：在 `TerminalPane.agentWillSend` 中，人工在 Bash/Zsh 下普通输入命令**不应将 `runtime.integrated` 重置为 `false`**！因为注入在父 Shell 内存中的 `PS0`/`DEBUG`/`preexec`/`precmd` 函数钩子在人工敲普通命令后依然存在，且其令牌与 `currentOperation == nil` 保证了人工命令的 `start/end` 标记会被安全忽略。只有当 `hostEpoch`（`agentHostContext`）改变时才将 `integrated` 置为 `false` 以便下次重新握手。
   - `FileManagementSettings.swift` 中的 `terminalFileCommandBlockReason` 改为仅在 `preparingShell` 或 `executing` 时阻断文件管理联动命令，待命态完全放行。
2. **锁死态（`preparingShell`、`executing`）**：
   - 人工按下 `Ctrl+C`（字节 `3`）：不吞掉字节（让 `Ctrl+C` 正常发往 PTY 中断前台命令），同时将该终端状态置为 `paused("已按 Ctrl+C 中断并暂停自动执行")`（**注意：仅暂停该终端，不销毁整个窗口/分组的授权！**）。
   - 人工双击 `Esc`（0.6 秒内两次 `[27]`）：吞掉按键并将该终端状态置为 `paused("已暂停 Agent 自动执行")`。
   - 其他人工按键：拦截按键，并在该终端的 `agentControlBar` 状态文本处提示 `"命令执行中，键盘已锁定 · 按 Ctrl+C 中断接管，或双击 Esc 暂停"`。
   - 暂停态恢复：用户点击内联栏的 **`[继续]`** 按钮（或当 Agent 下次请求且用户已在界面点过继续），验证 `agentCanInitialize` 后即恢复 `idle`。

---

### 2.3 模块三：终端顶部内联交互栏（Inline HUD Bar）与提醒

改造 `TerminalPane` 中的 `agentControlBar`（遵循 `docs/ui-design.md`，使用原生按钮、下拉菜单与系统语义色，无轮询动画）：

#### 2.3.1 显示逻辑与两种高度形态
当 `pane` 属于当前有效 MCP 授权范围（或存在 `paused` / `pendingApproval` 状态）时显示 `agentControlBar`；不在授权范围时完全隐藏（高度 `0`）。

1. **常态紧凑模式（高度 `28 pt`）**
   - 左侧：状态指示图标（SF Symbol：`circle.fill` / `gearshape.2` / `pause.circle.fill`）+ 状态文案：
     - 待命：`MCP 待命`（若窗口限定了单一客户端则显示客户端名）
     - 握手中：`正在准备 Shell…`
     - 执行中：`正在执行：<命令首行截断预览>`
     - 暂停态：`已暂停：<原因简述>`（文字使用 `.systemOrange`）
   - 中部：紧凑无边框权限下拉 `NSPopUpButton`（`请求批准` / `帮我批准` / `完全访问`，修改仅覆盖或更新本终端权限）+ 会话临时规则计数提示（若有，提供清除菜单项）。
   - 右侧动作按钮（`controlSize = .small`）：
     - `敏感输入…`（仅当终端连接活跃时可用，保持现有脱敏发送逻辑，发送后若提示符恢复则可继续）
     - 执行中显示 `中断`（发送 `Ctrl+C` 并转暂停）；常态显示 `暂停`；暂停态显示主按钮 `继续`
     - 关闭按钮 `xmark`（ToolTip：`移出 MCP 授权`；对单会话授权则关闭授权，对窗口/分组授权则将该 `pane.id` 加入 `excludedPaneIDs`）

2. **待审批展开模式（高度 `64 pt`）**
   当该终端存在 `pendingApproval` 操作时自动切换为双行布局：
   - **第一行（操作头）**：
     - 左侧：`exclamationmark.shield.fill`（`.systemOrange`） + `"待批准命令（<客户端名>）"`
     - 右侧按钮组：
       - **`批准 ⌘⏎`**（主按钮，`keyEquivalent = "\r"` 配合 `.command` 修饰键，当该终端所在窗口激活且焦点不在模态弹窗时响应）
       - **`本会话允许 <cmd> *`**（可选次按钮：当词法分析提取出明确的单一首命令字如 `pytest`、`cargo`、`npm` 且非高危/提权命令时展示，点击后将该命令字加入本终端运行时白名单并立即批准本次执行）
       - **`拒绝 ⌘⎋`**（取消语义，支持 `⌘.` 或 `⌘⎋` 快捷键）
   - **第二行（完整命令预览）**：
     - 使用单层紧凑只读等宽 `NSScrollView + NSTextView`（高度约 `30 pt`，可垂直滚动查看全部多行内容，**绝不截断隐藏后续行**，防止多行命令夹带私货绕过肉眼审查）。

#### 2.3.2 跨标签与工具栏可见性
- **工具栏按钮（`WorkspaceController.aiButton`）**：
  - 无授权时标题为 `"MCP"`；
  - 有活跃授权但无待批时标题为 `"MCP · 已开启"`（或保持选中高亮态）；
  - 本窗口存在 `N > 0` 个待审批命令时，标题显示 `"MCP · 待批 N"`，配橙色提示图标；此时若侧栏已打开但当前终端不是待批终端，点击工具栏或面板内的待批卡片可直接切换到对应的标签页与分屏（`workspace.select(tab, focus: true)`）。
- **标签栏（`TabStripView`）**：包含 `pendingApproval` 分屏的后台标签页，在标题前缀或状态位显示醒目标记（如 `● ` 或警告小图标），方便用户在多标签下立即定位。

---

### 2.4 模块四：Shell 词法扫描与三级权限引擎重构

新建 `Sources/OShellCore/AgentShellLexer.swift`，替换原有的 `AgentQueryPolicy.swift` 与 `AgentProtocol.swift` 中的字符集粗暴切分逻辑。

#### 2.4.1 `AgentShellLexer` 词法分析能力
对输入命令字符串进行单遍确定性扫描（不执行任何外部进程）：
- 拒绝空命令、超长命令（`> 32_768` UTF-8 字节）及非法控制字符（除 `\n`, `\t` 外的 `< 32` 或 `127` 字节）。
- 识别并输出结构化 `ShellPipelineSegment` 列表，记录：
  - 每个子命令剥离前导 `KEY=VALUE` 环境变量赋值后的 `argv: [String]`（`argv[0]` 为可执行名）；
  - 连接操作符：`|`、`&&`、`||`、`;`、`\n`、后台 `&`；
  - 语法特征标记：
    - `hasWriteRedirection: Bool`（包含 `>`、`>>`、`&>`、`>|`、`<>`，但**特例豁免**纯丢弃输出 `2>/dev/null`、`>/dev/null`、`2>&1`）；
    - `hasExpansionOrSubshell: Bool`（包含未单引号包裹的 `$`、`` ` ``、`<(`、`>(`、子 Shell `(...)`、花括号展开 `{a,b}`、通配符 `*`/`?`/`[`——注意：`assist` 只读模式下若存在通配符或变量展开可按需决定，安全的引号字面量 `""` 无 `$` / `` ` `` 视为纯字面量）；
    - `hasUnclosedQuote: Bool`（未闭合引号一律要求人工审批或拒绝自动放行）。

#### 2.4.2 四类策略决策（`AgentCommandDecision`）
仅针对每个子命令的 **`executable = URL(fileURLWithPath: argv[0]).lastPathComponent`** 判断命令类别（参数或路径中的 `/etc/ssh`、`--grep=read`、`scripts/build.sh` 不再触发误判）：

1. **`.deny(reason)`（硬拦截，任何权限档位均拒绝执行）**：
   - 系统破坏与关机：`mkfs`、`mkfs.*`、`fdisk`、`parted`、`shutdown`、`reboot`、`halt`、`poweroff`。
   - 磁盘原始写入/抹除：`dd`（参数含 `of=/dev/`）、`diskutil`（子命令含 `erase` / `partitionDisk` / `apfs delete`）。
   - 灾难性删除：`rm` 带递归标志（`-r`/`-R`/`--recursive`）且目标参数含 `/`、`/*`、`~`、`$HOME`、`..`。
2. **`.rejectInteractive(suggestion)`（全屏 TUI / 阻塞交互程序引导，直接返回错误引导 LLM 改用非交互方式）**：
   - 当 `executable` 属于全屏/分页器：`vim`, `vi`, `nvim`, `nano`, `emacs`, `less`, `more`, `most`, `top`（未带 `-l` 或 `-b -n` 单次批处理标志）, `htop`, `btop`, `tmux`, `screen`, `watch`, `ftp`, `sftp`。
   - 返回给 LLM 的错误文案明确给出替代方案，例如：`"终端不支持全屏交互程序 '\(executable)'；读取文件请用 cat/head/tail，Git 输出请加 --no-pager，进程查看请用 ps 或 top -l 1。"`
   - 注意：`bash`, `sh`, `zsh`, `python`, `python3`, `node` **带脚本文件或 `-c` 参数时不再拦截**！仅当裸调无参数交互式 Shell（如单独输入 `zsh`、`bash`、`python3`、`su`、`login`、`exit`、`logout`、`exec`）时才归入 `.rejectInteractive`（防止嵌套子 Shell 破坏外层钩子令牌）。
3. **`.automatic`（自动放行）与 `.approve`（进入内联审批）分级规则**：

| 维度 | `ask`（请求批准） | `assist`（帮我批准，默认） | `full`（完全访问） |
| :--- | :--- | :--- | :--- |
| **提权与远端跳板** (`sudo`, `su`, `doas`, `ssh`, `scp`, `rsync` 远端, `passwd`) | `.approve` | `.approve` | **`.approve`**（提权与跨机连接始终需人工确认） |
| **高危权限/广域删除** (`chmod -R`, `chown -R`, `rm -rf` 绝对路径/通配符, `kill -9 -1`) | `.approve` | `.approve` | **`.approve`** |
| **只读查询命令与只读管道**（无写重定向、无命令替换 `$()`/反引号、每个管道段均在只读白名单内） | `.approve` | **`.automatic`** | **`.automatic`** |
| **本会话用户已点“允许 `<cmd> *`”的命令**（SSH 仅自动放行符合策略的只读命令，无命令替换、无复合夹带其他未授权命令） | `.approve` | **`.automatic`** | **`.automatic`** |
| **本地终端的常规开发、构建、脚本与普通文件操作**（含 `&&`, `\|`, 重定向写普通文件, `git`, `npm`, `pnpm`, `yarn`, `cargo`, `go`, `swift`, `python3 -c/script`, `pytest`, `make`, `cmake`, `mkdir`, `cp`, `mv`, `touch`, `rm` 普通单文件, `docker`, `kubectl`, `curl` 等） | `.approve` | `.approve` | **`.automatic`** |
| **SSH 终端的脚本与可写命令**（每次均须人工批准，已允许的命令前缀也不能自动放行） | `.approve` | `.approve` | **`.approve`** |

#### 2.4.3 `assist` 模式的只读白名单细则
在 `assist` 下，满足无写重定向（允许 `2>/dev/null`、`2>&1`）、无命令替换/子 Shell、连接符仅限管道 `|`（或全部子命令均为只读的 `&&`）时，以下子命令自动放行：
- **基础文件与目录查看**：`pwd`, `ls`, `stat`, `file`, `realpath`, `readlink`, `basename`, `dirname`, `tree`, `du`, `df`。
- **文本读取与过滤**：`cat`, `head`, `tail`（不含 `-f`/`-F`/`--follow`）, `wc`, `grep`, `egrep`, `fgrep`, `rg`, `ag`, `cut`, `tr`, `sort`（不含 `-o`）, `uniq`, `nl`, `column`, `jq`, `yq`（不含 `-i`）, `awk`（不含 `system(` 和重定向 `>`），`sed`（仅不带 `-i`/`--in-place` 且不含 `w`/`e` 写/执行标志时）。
- **安全查找**：`find`（参数严禁包含 `-exec`, `-execdir`, `-ok`, `-okdir`, `-delete`, `-fprint`, `-fls`）、`fd`（不含 `-x`/`--exec`/`-X`）、`which`, `whereis`, `type`（或 `command -v`）。
- **系统、进程与网络状态**：`whoami`, `id`, `groups`, `uname`, `sw_vers`, `hostname`（无参）, `uptime`, `date`（无 `-s`/设置参数）, `env`, `printenv`, `locale`, `ps`, `pgrep`, `free`（无持续刷新参数）, `vm_stat`, `iostat`（无持续循环）, `lsof`, `netstat`, `ss`, `ifconfig`, `ip`（仅 `addr`/`route`/`link` 的 `show`/`list`）, `ping`（必须带 `-c 1..10` 有界次数）, `dig`, `nslookup`, `host`。
- **版本控制与容器只读**：
  - `git`：支持前置 `-C <path>`、`--no-pager`，子命令限 `status`, `diff`, `log`, `show`, `branch`（仅 `-a`/`-r`/`-v`/`--list`/`--show-current`）, `tag`（仅 `-l`/`--list`）, `rev-parse`, `remote`（仅 `-v`）, `ls-files`, `blame`, `shortlog`, `describe`。
  - `docker` / `podman`：子命令限 `ps`, `images`, `inspect`, `logs`（不含 `-f`/`--follow`）, `version`, `info`, `stats --no-stream`, `compose ps`, `compose config`, `compose logs`（不含 `-f`）。
  - `kubectl`：子命令限 `get`, `describe`, `logs`（不含 `-f`）, `version`, `cluster-info`, `api-resources`, `config current-context`, `config get-contexts`。

---

### 2.5 模块五：纯净最新版 4 工具 MCP 协议

更新 `Sources/OShellMCP/OShellMCP.swift` 与 `AgentCoordinator.swift` 的请求路由，仅暴露以下 **4 个工具**（服务版本号升级为 `2.0.0`）：

#### 1. `sessions_list`
- **用途**：列出当前客户端可访问的所有已授权终端会话及其拓扑与就绪状态。
- **输入参数**：无（`{}`）。
- **返回结构**：
  ```json
  {
    "sessions": [
      {
        "session_id": "UUID",
        "title": "api-prod-1",
        "profile_name": "生产 API 节点",
        "kind": "ssh",
        "host_label": "ubuntu@10.0.1.12:22",
        "window_title": "OShell — 后端集群",
        "group_title": "API 分组",
        "is_active": true,
        "permission": "assist",
        "state": "idle",
        "can_exec": true,
        "busy_reason": null,
        "current_operation": null
      }
    ],
    "hint": null
  }
  ```
  - 当 `sessions` 为空时，`hint` 返回明确中文/英文指引：`"No terminal sessions are currently authorized in OShell. Ask the user to grant access via the OShell MCP toolbar or tab context menu."`（注意：`host_label` 仅拼装公开的 `username@host:port` 或 `"local"`，绝不包含密码、密钥或代理凭据）。

#### 2. `session_exec`
- **用途**：在目标终端执行一条或多条 Shell 命令，自动按需初始化 Shell 钩子，默认返回去除回显与 ANSI 控制序列的干净 UTF-8 文本；若触发人工审批，自动挂起等待用户在终端内联栏点击批准并直接返回执行结果。
- **输入参数**：
  - `session_id`（`string`, **可选**）：目标会话 UUID。当已授权可用会话恰好只有 **1 个** 时可省略自动选中；若已授权会话 `> 1` 个且省略，返回明确错误列出候选 `session_id` 与 `title` 要求显式指定（防止多服务器场景误发命令）。
  - `command`（`string`, **必填**）：要执行的精确 Shell 命令。
  - `wait_ms`（`integer`, 可选，`0..30000`，默认 `10000`）：命令启动后的最长等待完成时间（毫秒）。
  - `approval_wait_ms`（`integer`, 可选，`0..120000`，默认 `60000`）：若命令进入 `pending_approval`，在返回前等待用户在 OShell 内联栏点击批准的最长时间（毫秒）。设为 `0` 则立即返回 `pending_approval` 状态。
  - `limit`（`integer`, 可选，`1..65536`，默认 `16384`）：单次返回输出字节上限。
  - `view`（`"text"` | `"raw"`, 可选，默认 `"text"`）：`"text"` 返回起止标记之间的净化命令正文；`"raw"` 返回原始 PTY 字节（UTF-8 有效时置入 `output_text`，否则置入 `output_base64`）。
  - `tail_lines`（`integer`, 可选，`1..1000`）：仅 `view="text"` 有效，返回尾部 N 行。
  - `contains`（`string`, 可选，`1..256` 字节）：仅 `view="text"` 有效，区分大小写字面过滤匹配行。
- **通信可靠性设计**：
  - `OShell-MCP` 的 `Bridge` 在每次收到客户端 `session_exec` 调用时，在进程内生成唯一 `request_id = UUID().uuidString` 随 `AgentRequest` 发送；执行类请求发生未知 Socket 断连时**不自动重发**，直接告知调用方先通过 `sessions_list` / `session_read` 检查 `current_operation`。
  - 当协调器返回 `state == "pending_approval"` 且 `approval_wait_ms > 0` 时，`Bridge` 自动在独立的 `WaitingRead` Socket 通道上发起 `wait_for = "approval"` 等待；一旦用户在内联栏点击批准，立即继续等待最多 `wait_ms` 直至命令完成或超时，将最终输出一次性返回给 LLM！如果用户点击拒绝，直接返回 `state: "denied"`。
- **返回结构**：
  ```json
  {
    "session_id": "UUID",
    "operation_id": "UUID",
    "state": "completed",
    "completed": true,
    "exit_code": 0,
    "view": "text",
    "encoding": "utf8",
    "output_text": "...",
    "next_cursor": 412,
    "has_more": false,
    "next_action": "none",
    "approval": null
  }
  ```
  - `next_action` 枚举：`"none"` | `"read_more"` | `"approve_in_oshell"` | `"inspect_in_oshell"`。

#### 3. `session_read`
- **用途**：读取长耗时/待审批操作的增量输出，或查看终端当前状态与屏幕快照。
- **输入参数**：
  - `operation_id`（`string`, 可选）与 `session_id`（`string`, 可选）：两者至少提供一个。
    - 提供 `operation_id` 时：读取该操作的输出与最新状态，支持 `cursor`（默认 `0`，原始 PTY 字节偏移）、`limit`（`1..65536`，默认 `16384`）、`wait_ms`（`0..30000`，默认 `5000`）、`wait_for`（`"output"` | `"completion"` | `"approval"`，默认 `"completion"`）、`view`（`"text"` 默认 | `"raw"`）、`tail_lines`、`contains`。
    - 仅提供 `session_id` 时：返回该会话实时状态、在途 `current_operation` 摘要，以及当 `include_screen: boolean`（默认 `true`）且未处于敏感输入脱敏锁定时返回最多 16 KiB 的当前终端屏幕文本 `screen`。

#### 4. `session_stop`
- **用途**：中断正在执行的 Agent 命令，或取消尚未批准的待批命令。
- **输入参数**：
  - `session_id`（`string`, 可选）或 `operation_id`（`string`, 可选）：至少提供一个（若全局仅 1 个正在运行/待批操作也可自动匹配）。
  - `interrupt`（`boolean`, 可选，默认 `true`）：若命令已在执行中，`true` 会向终端发送 `Ctrl+C`（`0x03`）；若命令尚处于 `pending_approval`，则直接将其取消（`cancelled_before_send`）而不发送 `Ctrl+C`。

---

### 2.6 模块六：客户端一键接入与控制中心面板改版

#### 2.6.1 主流客户端全覆盖（`AgentClientConfiguration.swift` & `AgentPanelComponents.swift`）
配对创建或点击已有客户端的 **“重新生成配置…”** 时，弹窗提供 4 个分段标签页，均带一键复制按钮与目标路径说明：
1. **Claude Code**：生成一键终端注册命令：
   `claude mcp add oshell -s user -e OSHELL_AGENT_SOCKET="<socket>" -e OSHELL_AGENT_TOKEN="<token>" -- "<helper>"`
2. **Codex**：同时展示一键命令 `codex mcp add oshell --env OSHELL_AGENT_SOCKET="<socket>" --env OSHELL_AGENT_TOKEN="<token>" -- "<helper>"` 与 `~/.codex/config.toml` 配置块。
3. **Cursor / Antigravity / Claude Desktop**：标准 JSON 格式：
   ```json
   {
     "mcpServers": {
       "oshell": {
         "command": "/Applications/OShell.app/Contents/Helpers/OShell-MCP",
         "env": {
           "OSHELL_AGENT_SOCKET": "...",
           "OSHELL_AGENT_TOKEN": "..."
         }
       }
     }
   }
   ```
4. **OpenCode**：现有 `opencode.json` 格式。

#### 2.6.2 控制中心侧栏改版（`AgentControlView.swift` & `WorkspaceAI.swift`）
1. **优化侧栏宽度与自适应停靠**：
   - `AIWorkspaceHost` 默认 `panelWidth` 设为 `360`（允许拖拽范围 `320...560`），自动拆离为独立窗口的窄窗阈值从 `bounds.width < 1040` 下调为 `bounds.width < 820`，避免常规笔记本窗口下突兀弹出新窗口。
2. **扁平化单页布局（取消原“接入与授权 / 会话与审批”双 Tab 来回跳转）**：
   - **卡片 1：服务与客户端**
     - 标题行：`本机 MCP 服务` + 右侧持久化开关 `NSSwitch` + 状态圆点文案。
     - 客户端行：下拉查看已配对客户端 + `[添加客户端…]`、`[重置凭据…]`、`[移除]` 及紧凑的 `[连接恢复指引]` 链接按钮。
   - **卡片 2：本窗口会话授权（核心交互区，对齐 `QuickSendBar`）**
     - **授权范围行**：原生下拉按钮（与截图一致，显示 `当前会话 · 1` / `当前分组 · 名称 · N` / `全部会话 · N` 等，展开为 `QuickSendScope` 的 7 个选项；选择 `选择分组…` 或 `手动选择会话…` 时弹出多选框，仅使用 MCP 独立选择集）。
     - **默认权限行**：`请求批准` / `帮我批准`（默认）/ `完全访问` + 一句话动态说明。
     - **允许客户端行**：默认选中 `所有已配对客户端`，也可下拉限定单个已配对客户端。
     - **主操作按钮**：未开启本窗口授权时显示主按钮 **`开启授权`**；开启后显示醒目状态 `● 已对所选范围开启授权` 及右侧 **`关闭本窗口授权`** 按钮（有被单独移出的终端时显示 `[恢复全部排除项]`）。
   - **列表区：当前受控与待批会话实时卡片流**
     - 待审批会话自动置顶高亮，直接提供代码块预览与 `[批准]` / `[拒绝]`；
     - 其余受控终端紧凑展示标题、所属分组、当前状态（待命 / 执行中 / 已暂停）、独立权限下拉与 `[定位]` / `[暂停/继续]` / `[移出]`。
   - **底栏**：保留 `[审计与回放]`、`[审计保留设置…]` 与 `[独立窗口]`。

---

## 3. 文件级改动映射与推荐执行顺序

请严格按照以下 6 个顺序步骤实施，确保每一步均可编译与渐进验证：

### Step 1：`OShellCore` 词法器与三级权限策略
- **新增** `Sources/OShellCore/AgentShellLexer.swift`：实现引号、转义、管道、逻辑连接符、重定向及子命令 `argv` 提取。
- **修改** `Sources/OShellCore/AgentProtocol.swift`：更新 `AgentCommandDecision`（包含 `.deny(String)`、`.rejectInteractive(String)`、`.approve`、`.automatic`）与 `AgentCommandPolicy.decide(_:permission:sessionAllowlist:)`，实现第 2.4 节定义的完整分级规则与建议前缀提取辅助函数（如提取安全的单命令名供“本会话允许 `<cmd> *`”使用）。
- **移除或精简** `Sources/OShellCore/AgentQueryPolicy.swift`：将其中的 `free` / `docker ps` 等规则统一并入新策略引擎，避免两套分词器并存。
- **核心单测**：在 `Tests/OShellCoreTests/` 中补充并更新词法与策略检查（覆盖引号内含 `sh`/`read`、路径 `/etc/ssh`、只读管道 `git log -n 5 | head`、`find` 带 `-delete` 拦截、`rm -rf /` 拦截、全屏 `vim`/`less` 引导拒绝、`full` 模式常规复合命令放行、会话白名单匹配）。

### Step 2：`AgentCoordinator` 作用域授权、延迟注入与命令级租约
- **修改** `Sources/OShell/AgentCoordinator.swift`：
  - 新增 `OShell.mcp.serviceEnabled` 持久化读写与启动自动恢复入口（在主界面安全解锁初始化后触发）。
  - 引入窗口级 `WorkspaceAgentAuthorization` 与 `PaneAgentRuntime`，支持 `QuickSendScope` 7 种范围的实时终端解析、单终端排除/权限覆盖，以及右键单终端快捷加入。
  - 实现 `ensureRuntime` 延迟按需创建/复用同代次 `AgentAudit` 与按需自动 Shell 握手（消除 `pane.agentAudit != nil` 拒绝授权逻辑；移除旧 `intent-*.bin` 磁盘文件读写）。
  - 重构状态机与 `consumeHuman`：待命/待批/暂停态完全放行人工输入；执行/握手态处理 `Ctrl+C` 与双击 `Esc` 转为 `paused` 而非销毁整个授权。
  - 更新服务端 IPC 处理，直接对接 `sessions_list`、`session_exec`、`session_read`、`session_stop` 四个工具及会话级 `allowPrefix` 审批动作。
- **修改** `Sources/OShell/TerminalAgent.swift` 与 `Sources/OShell/FileManagementSettings.swift`：
  - 修复 `TerminalPane.agentWillSend`：仅在 `preparingShell` / `executing` 时拦截非 Agent 输入；人工普通输入不再无条件清空 `integrated`（仅在 `hostEpoch` 变化时重置）。
  - `terminalFileCommandBlockReason` 改为仅在命令执行/握手中才提示阻断。

### Step 3：`OShellMCP` 纯净 4 工具与透明审批等待
- **修改** `Sources/OShellMCP/OShellMCP.swift`：
  - 将 `ListTools` 更新为 `sessions_list`、`session_exec`、`session_read`、`session_stop` 四个工具的精确 JSON Schema 与 Annotations（`sessions_list` 标记 `readOnlyHint: true`）。
  - 在 `Bridge.call` 中为 `session_exec` 实现自动 `request_id` 注入、默认 `view="text"`、`wait_ms=10000`，以及当返回 `pending_approval` 且 `approval_wait_ms > 0` 时自动通过 `WaitingRead` 挂起等待审批结果，批准后无缝继续等待执行完成并返回最终输出。

### Step 4：终端顶部内联交互栏（Inline HUD Bar）与全局提醒
- **修改** `Sources/OShell/TerminalPane.swift` 与 `Sources/OShell/TerminalAgent.swift`：
  - 升级 `agentControlBar` 为支持 `28 pt`（常态）与 `64 pt`（待审批双行可滚动命令预览）的原生控件栏，接入权限下拉、`[批准 ⌘⏎]`、`[本会话允许 <cmd> *]`、`[拒绝 ⌘⎋]`、`[暂停/继续]`、`[敏感输入…]`、`[移出授权]`。
  - 绑定待批快捷键处理（确保不抢占普通终端无待批时的正常按键）。
- **修改** `Sources/OShell/WorkspaceController.swift`、`Sources/OShell/WorkspaceAI.swift`、`Sources/OShell/TabStripView.swift`（或标签标题状态渲染处）：
  - 工具栏 `aiButton` 实时显示受控状态与待批计数 `"MCP · 待批 N"`，后台待批标签页显示显著标记。

### Step 5：控制中心侧栏与全客户端配置模板
- **修改** `Sources/OShell/AgentClientConfiguration.swift` 与 `Sources/OShell/AgentPanelComponents.swift`：
  - 新增 Claude Code、Codex（含 CLI 命令）、Cursor / Antigravity / Claude Desktop（`mcpServers` JSON）、OpenCode 四种格式渲染，并支持已有客户端重置凭据。
- **修改** `Sources/OShell/AgentControlView.swift`、`Sources/OShell/WorkspaceAI.swift`、`Sources/OShell/InputTools.swift`：
  - 下调侧栏拆离阈值至 `820`；将面板改造为“服务与客户端 + 7 种范围授权选择器 + 活跃受控终端实时列表”单页布局；为 MCP 的 `选择分组…` 与 `手动选择会话…` 提供清晰的弹窗选择（可复用或参数化 `InputDialogs`）。
  - 更新标签右键菜单 `交给 Agent…`（`quickAuthorize`）：若服务未开但已有客户端可一键开启并加入授权；已接入时可直接定位或切换权限，不再弹繁琐长警告框。

### Step 6：同步更新自动化测试、文档与清理构建产物
- **更新测试套件**（因移除旧 8 工具与 `legacy` 格式，以下测试须同步更新断言与调用方式，不得保留失效旧调用）：
  - `Tests/OShellCoreTests/` 中的 Agent 策略、输出游标与维护检查；
  - `Sources/OShell/TestSupport/AgentControlTest.swift` 与 `AgentPanelTest.swift`（覆盖：7 种范围授权解析、延迟 Shell 注入、待命态人工自由输入不吞键、执行态拦截与 `Ctrl+C` 暂停恢复、重授权无存档死锁、内联栏批准/拒绝与会话级命令放行、4 工具调用链路）；
  - `scripts/test-agent-protocol.py`、`scripts/test-agent-reading.py`、`scripts/test-agent-reconnect.py`、`scripts/test-agent-clients.py`（全部切换至最新 4 工具协议与默认 `text` 输出验证）。
- **更新项目文档**：
  - 将 [docs/agent-control.md](agent-control.md) 更新为反映最新 4 工具、7 种范围授权、命令级租约与内联审批的正式说明文档，并在 `CHANGELOG.md` 记录变更。

---

## 4. 验收清单（Codex 完成标准）

在宣称任务完成前，必须依次执行并通过以下检查：

1. **核心与引导检查**：
   ```sh
   binary_dir="$(swift build --scratch-path work/build/swift -c release --show-bin-path)"
   "$binary_dir/OShellCoreChecks"
   python3 scripts/test-agent-bootstrap.py --helper "$binary_dir/OShellCoreChecks"
   ```
2. **测试包构建与 Agent 定向回归**：
   ```sh
   bash scripts/build.sh --tests
   python3 scripts/test-agent-reconnect.py --helper work/test-app/OShell.app/Contents/Helpers/OShell-MCP
   python3 scripts/test-agent-resources.py
   python3 scripts/run-ui-tests.py agent-control agent-replay agent-maintenance terminal-interrupt terminal-focus quicksend-focus
   ```
   - SSH 会话选择 `full`，分别执行 `touch x`、`python3 script.py`、`echo a > f`，验证每次均出现内联审批，重复执行也须批准。
   - 本地会话选择 `full`，验证上述三条常规命令均自动执行。
3. **跨端配置零污染核验**：
   - `git status` / `git diff` 确认未修改 `SharedConfigurationContract.swift` 及任何共享配置序列化字段；公开源码安全扫描 `python3 scripts/check-public-source.py --working-tree` 通过。
4. **构建产物强制清理（AGENTS.md 要求）**：
   - 将最新验证结果汇总保存至 `validation/` 后，执行：
     ```sh
     python3 scripts/clean-local-builds.py
     python3 scripts/clean-local-builds.py --apply
     ```
   - 确认无残留测试应用副本遗留在磁盘或 Launch Services 中（正在运行的主应用或活跃 `OShell-MCP` 进程按脚本规则安全保留并在结果中说明）。
