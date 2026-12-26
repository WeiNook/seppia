# seppia 离线部署手册（Windows / 无互联网 / v0.8.5）

> 目标机器：Windows 10/11 或 Server 2019+ x86_64，NVIDIA GPU（`sm_86`/`sm_89`/`sm_120`），
> 已放好 `seppia-windows-x86_64-cu131-v0.8.5.zip` 与模型文件，全程不需要外网。
> 命令在 PowerShell 或 cmd 里都能执行；标注 `cmd` 的段落请在 cmd.exe 中运行。
> 本版对应 seppia **v0.8.5**（`seppia.exe --version` 应打印 `seppia v0.8.5`）；
> 相对 0.8.1 的参数变化见第 9 节。

## 0. 前置条件（3 分钟自检）

```powershell
nvidia-smi                                                    # 驱动与显卡
nvidia-smi --query-gpu=name,memory.total,driver_version --format=csv
Test-Path C:\Windows\System32\msvcp140.dll                    # VC++ 运行库
Test-Path C:\Windows\System32\vcruntime140.dll
Test-Path C:\Windows\System32\vcruntime140_1.dll
Get-PSDrive D | Select-Object Used,Free
```

| 检查项 | 要求 | 不满足时 |
|---|---|---|
| 驱动 | R580+ / CUDA 13.x | 装内网分发的 NVIDIA 驱动；低版本驱动加载 cu131 包会报 driver 版本错误 |
| GPU 架构 | `sm_86`(3090) / `sm_89`(4090) / `sm_120`(5090) | 其他架构（T4 `sm_75`、P100 `sm_60`）不在本 fatbin 内，跑不了 |
| VC++ 2015-2022 x64 | 三个 DLL 存在 | 内网分发 `vc_redist.x64.exe`；或把 `msvcp140.dll`/`vcruntime140.dll`/`vcruntime140_1.dll`/`concrt140.dll` 拷进 `bin\`（app-local） |
| 磁盘 | ≥ 40 GB 余量 | 换盘（模型 31 GB + 日志/KV） |
| 内存 | ≥ 32 GB，建议 64 GB | PLE n-gram 表 11 GB 走 host RAM mmap，pinned KV 也要内存 |

**不需要**安装 CUDA Toolkit：`cudart64_13.dll`、`cublasLt64_13.dll` 已随包。
本程序**不发起任何网络请求**，内网可用；不需要 .NET、不需要 PowerShell 执行策略。

## 1. 部署程序

```powershell
Expand-Archive -Path .\seppia-windows-x86_64-cu131-v0.8.5.zip -DestinationPath D:\seppia -Force
cd D:\seppia

# 应包含 bin\seppia.exe、bin\cudart64_13.dll、bin\cublasLt64_13.dll、LICENSE、THIRD_PARTY_NOTICES.txt
# 以及本手册 DEPLOY-OFFLINE-WINDOWS.md 和 start-seppia.cmd
Get-ChildItem -Recurse | Select-Object FullName,Length

# 冒烟三步
.\bin\seppia.exe --version        # 应输出 seppia v0.8.5
.\bin\seppia.exe --help
.\bin\seppia.exe doctor
```

`doctor` 里这两行是**预期值**，不是错误：

```text
build
  cuda_toolkit   13.1
  l2_hints       off (built with CUDA 13.1, needs 13.4+)
```

`l2_hints` 被编译期关闭是因为 CUDA 13.1 的 ptxas 有 `cache_hint` 操作数未初始化的缺陷，
对 4K 上下文解码约 2–3% 影响、长上下文趋近 0，功能不受影响。想要 L2 hints 得用 `cu134` 包（需要 13.4 工具链）。

## 2. 放置模型文件

### 2.1 Qwen4-35B-A3B（GGUF，推荐）

```
D:\models\Qwen4-35B-A3B\
├─ UD-IQ4_XS\
│  ├─ Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf     <- 传给 seppia 的是这一片
│  └─ Qwen4-35B-A3B-UD-IQ4_XS-00002-of-00002.gguf     <- PLE n-gram 表，11 GB
└─ DFlash2\                                           <- 可选：投机解码草稿模型
```

规则（`src/core/checkpoint.cpp` 的实际逻辑）：

- 第二片**必须同目录**，且保持 `-0000N-of-0000M.gguf` 命名，程序才会自动发现；
- 命名被改过 → 用 `--ple-path <第二片路径>`；
- 官方 GGUF 里 n-gram 表通常**已经内联在分片里**（`per_layer_token_embd.weight`）。unsloth 另外附带的
  `engram-Q8_0.gguf` 是同一张表的独立副本：**只要传了 `--ple-path` 就会报
  `duplicate tensor per_layer_token_embd.weight`**，因为一个 checkpoint 里不允许同名张量出现两次。
  看到这个报错就去掉 `--ple-path`，用内联的那份；
- 报错文本里的路径是 bundle 的主路径（第 1 片），**不代表第 1 片损坏**；
- drafter 默认在 `<模型目录>/dflash2` 或 `<模型路径>-DFlash2` 查找，也可 `--drafter-path`；
- 视觉要 `mmproj-*.gguf`，**v0.8.5 起用 `--vision-path <path>`**（别名 `--mmproj`）。
  `--vision` 现在是模式开关（`auto|on|off|resident|dynamic`），`--vision <xxx.gguf>` 仍兼容，但建议统一写 `--vision-path`。

### 2.2 其他形态

| 形态 | 必须具备 | 启动传什么 |
|---|---|---|
| Safetensors 目录 | `config.json`、`tokenizer.json`、`chat_template.jinja`、`model-*.safetensors`（`mtp.safetensors` 可选） | 传**目录** |
| 单个 GGUF | 一个 `.gguf` | 传文件 |
| 分片 GGUF | 见 2.1 | 传第 1 片 |

### 2.3 落地校验

```powershell
Get-ChildItem D:\models\Qwen4-35B-A3B -Recurse | Select-Object Name,Length
Get-FileHash D:\models\Qwen4-35B-A3B\UD-IQ4_XS\*.gguf -Algorithm SHA256

# 让 seppia 自己检查模型 sidecar
D:\seppia\bin\seppia.exe doctor "D:\models\Qwen4-35B-A3B\UD-IQ4_XS\Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf"
```

## 3. 前台试跑（第一次务必这样做）

```powershell
D:\seppia\bin\seppia.exe serve `
  "D:\models\Qwen4-35B-A3B\UD-IQ4_XS\Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf" `
  --host 0.0.0.0 --port 8003 --ctx 32768 --drafter dflash2 `
  --vision-path "D:\models\Qwen4-35B-A3B\UD-IQ4_XS\mmproj-BF16.gguf"
```

常见变体：

| 场景 | 追加参数 |
|---|---|
| 12 GB 显存 | `--vram-budget 12gb`（专家溢出到 pinned host RAM） |
| 16 GB / 长上下文省显存 | `--quant kv=seal2`（或 `seal3`/`seal42`，见下） |
| 有 dflash2 目录但不想用投机 | `--drafter none`（不传时自动发现 dflash2） |
| 没有 dflash2、主分片带 native MTP | `--drafter mtp` |
| 视觉塔不常驻显存（省显存） | `--vision dynamic`（默认按档位 resident） |
| 指定显卡 | `--device 1` |
| 固定模型名 | `--model-id qwen4-35b` |
| 加鉴权 | `--api-key-file D:\seppia\api.key`（内容就是 key，客户端带 `Authorization: Bearer <key>`） |

启动成功会打印 `listening on http://0.0.0.0:8003`（首次加载含 mmap、预热、CUDA Graph 捕获，几十秒到几分钟）。

### 默认 KV 格式（v0.8.5 有变化）

v0.8.5 起不再因为 16 GB 显存“紧”而自动把 KV 换成 `seal2`。Qwen4 的默认值按模型与显卡重新计算：

| 机器 | 默认 kv 格式 |
|---|---|
| A4000 / 3090 等 `sm_86`（无 FP8 硬件） | **`int8`** |
| 支持 FP8 的卡（`sm_89+`） | `fp8` |
| 显式传 `--quant kv=...` | 以传入为准（`seal2` / `seal3` / `seal42` / `seal4` / `int8` / `fp8` / `bf16`） |

0.8.1 的“预算 < 20 GiB 自动强制 `seal2`”逻辑在 0.8.5 已随内存规划器重写而移除，所以 A4000 默认回到 `int8`；
不显式指定时不会自动帮你省这份显存，16 GB 卡要自己加 `--quant kv=seal2`（或 `seal3`/`seal42`/`seal4`）。

Qwen4 在 0.8.5 可用 KV 格式：`bf16`、`fp8`、`int8`、`seal4`(4.41 bit)、`seal42`(3.41 bit)、
`seal3`(3.41 bit)、`seal2`(2.41 bit)。`k8v4`/`int4` 等只适用于 Inkling-2-Mini。

- 想省显存给 MoE slots 或拉长上下文：`--quant kv=seal2`（最省）或 `seal3`/`seal42`（折中）；
- 想要 8-bit 基线：`--quant kv=int8`；
- `--ctx auto` 会按最终 KV 格式重新估算上下文上限。

确认运行值：日志 `[seppia:perf] ... kv_format=...`，或 `GET /v1/stats` 的 `.kv.format`。

### 采样默认值：看启动日志，通常补两项

v0.8.5 的解析顺序：内置默认 → 模型自带（Safetensors 的 `generation_config.json`，或 GGUF 里的
`general.sampling.*` 元数据）→ CLI 参数 → 请求字段。启动时日志会打印一行
`sampling defaults [...]`，以那一行为准。

内置默认仍是 `temperature=1.0`、`top_p=1.0`、`top_k=off(0)`；Qwen 官方思考模式要求：

| 参数 | 内置默认 | Qwen 官方思考模式 | 是否需要设 |
|---|---|---|---|
| temperature | 1.0 | 1.0 | 否 |
| top_p | **1.0** | 0.95 | **是** |
| top_k | **off** | 20 | **是** |
| min_p | 0.0 | 0.0 | 否 |
| presence_penalty | 0.0 | 0.0 | 否 |
| repetition_penalty | 1.0 | 1.0 | 否 |

如果启动日志的 `sampling defaults` 里 `top_p` 仍是 1.0、`top_k` 仍是 0（unsloth GGUF 通常没带
`general.sampling.*`），服务端一次设好、全客户端生效（单请求里再传会覆盖它）：

```powershell
... serve "<模型>" --vision-path "<mmproj.gguf>" --top-p 0.95 --top-k 20
```

思考模式本身**默认就是开的**（`ChatOptions::enable_thinking = true`）；要关掉按客户端分别在
`chat_template_kwargs.enable_thinking:false`（OpenAI 路由）、`thinking`（Anthropic 路由）或
`reasoning_effort:"none"`（`/v1/responses`）里传。

> 注意：`temperature` 越高，DFlash2 的草稿接受率越低。按官方 1.0 跑时 `accept` 只有 1~2 是正常的；
> 想要吞吐就把温度降到 0.6~0.8 再看 `accept` 是否回升。

验证：

```powershell
Invoke-RestMethod http://127.0.0.1:8003/health
Invoke-RestMethod http://127.0.0.1:8003/v1/models
Invoke-RestMethod http://<本机IP>:8003/health      # 从内网其他机器
# 浏览器打开 http://<本机IP>:8003 是内置聊天 UI
```

> 绑 `0.0.0.0` 又没设 `--api-key` 时，日志会警告“任何能访问该端口的人都能消耗这张 GPU”。
> 内网也建议开鉴权。

放行端口（管理员 PowerShell，一次性）：

```powershell
New-NetFirewallRule -DisplayName "seppia 8003" -Direction Inbound -Protocol TCP -LocalPort 8003 -Action Allow
```

## 4. 常驻运行（开机自启）

随包的 `start-seppia.cmd` 负责拼参数并把输出写进 `logs\seppia.log`（系统级重定向，日志干净）。
它接受 1 个参数：模型路径；其余用环境变量控制。

```powershell
# 试跑
D:\seppia\start-seppia.cmd "D:\models\Qwen4-35B-A3B\UD-IQ4_XS\Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf"
```

可覆盖的环境变量（PowerShell 用 `$env:`，cmd 用 `set`）：

| 变量 | 默认 | 说明 |
|---|---|---|
| `SEPPIA_HOST` | `0.0.0.0` | 绑定地址，只本机用就设 `127.0.0.1` |
| `SEPPIA_PORT` | `8003` | 端口 |
| `SEPPIA_CTX` | `32768` | 上下文，可写 `auto` |
| `SEPPIA_EXTRA` | 空 | 追加任意参数，如 `--drafter mtp --quant kv=seal2 --vram-budget 12gb --api-key-file D:\seppia\api.key` |

```powershell
# 例：带 drafter + KV 压缩 + 鉴权
cmd /c 'set SEPPIA_EXTRA=--drafter mtp --quant kv=seal2 --api-key-file D:\seppia\api.key && D:\seppia\start-seppia.cmd "D:\models\...\00001-of-00002.gguf"'

# 或写成机器级环境变量（SYSTEM 账户的计划任务也能读到）
[Environment]::SetEnvironmentVariable('SEPPIA_EXTRA','--drafter mtp --quant kv=seal2','Machine')
```

注册开机任务（SYSTEM 账户，不依赖谁登录）：

```powershell
$model = 'D:\models\Qwen4-35B-A3B\UD-IQ4_XS\Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf'
$action  = New-ScheduledTaskAction -Execute 'cmd.exe' `
  -Argument ('/c "D:\seppia\start-seppia.cmd" "' + $model + '"') `
  -WorkingDirectory 'D:\seppia'
$trigger = New-ScheduledTaskTrigger -AtStartup
$principal = New-ScheduledTaskPrincipal -UserId 'SYSTEM' -LogonType ServiceAccount -RunLevel Highest
Register-ScheduledTask -TaskName 'seppia' -Action $action -Trigger $trigger -Principal $principal `
  -Description 'seppia OpenAI-compatible server' -Force

Start-ScheduledTask -TaskName 'seppia'
Get-Content D:\seppia\logs\seppia.log -Tail 40 -Wait
```

停止 / 重启：

```powershell
Stop-ScheduledTask -TaskName 'seppia'
taskkill /IM seppia.exe /F
# 重启
Start-ScheduledTask -TaskName 'seppia'
```

日志：

- 文件：`D:\seppia\logs\seppia.log`（单文件，启动时把上一次运行轮转为 `seppia.prev.log`）
- 接口：`GET /v1/logs` 返回最近 200 条（含时间、级别），`GET /v1/stats` 返回实时吞吐/显存
- 每次请求结束会有一行 `[seppia:perf] decode_graph=... l2_hints=OFF(...) ... tok/s`

## 5. 客户端接入

| 客户端 | 配置 |
|---|---|
| OpenAI SDK / 兼容工具 | `base_url = http://<IP>:8003/v1`，`api_key` 填设置的 key（未开鉴权则任意非空） |
| Anthropic SDK / Claude Code | `base_url = http://<IP>:8003`，走 `/v1/messages` |
| 浏览器 | `http://<IP>:8003` 内置聊天 UI |
| 监控 | `GET /health`、`GET /v1/stats`、`GET /v1/logs` |

内网客户端要装 SDK 时同样需要离线安装包，与本程序无关。

## 6. 故障排查

| 现象 | 原因 | 处理 |
|---|---|---|
| `0xc000007b` 或提示缺 `msvcp140.dll` | 缺 VC++ 2015-2022 x64 | 装 `vc_redist.x64.exe`，或把 CRT DLL 拷进 `bin\` |
| `duplicate tensor per_layer_token_embd.weight` | n-gram 表已内联在分片里，又用 `--ple-path` 指了 `engram-*.gguf` | 去掉 `--ple-path`；报错里的路径是主路径，不代表第 1 片坏了 |
| 提示找不到 `cublas64_13.dll` | `cublasLt` 的间接依赖未随包 | 从任意 CUDA 13.1 安装目录拷贝 `cublas64_13.dll` 到 `D:\seppia\bin\` |
| `cudaErrorInsufficientDriver` / driver 版本不足 | 驱动 < R580 | 升级到 CUDA 13.x 驱动 |
| `no kernel image is available` | 显卡架构不在 fatbin | 换 3090/4090/5090 级显卡 |
| 加载到一半 `out of memory` | 显存不足 | 降 `--ctx`；12 GB 卡加 `--vram-budget 12gb`；加 `--quant kv=seal2`（或 `seal3`）；视觉改 `--vision dynamic` |
| 端口占用 | 已有实例 | `netstat -ano \| findstr :8003` → `taskkill /PID <pid> /F` |
| 模型加载报缺文件 | 分片命名/路径不对 | 保持 `-0000N-of-0000M.gguf` 命名，或用 `--ple-path` |
| 内网访问不了 | 绑定/防火墙 | `--host 0.0.0.0`、放行 TCP 8003、确认同网段 |
| 日志里 `l2_hints=OFF(...)` | CUDA 13.1 的预期行为 | 无需处理（要开启只能换 cu134 包） |
| 视觉权重报错/找不到 mmproj | 0.8.5 起 `--vision` 是模式开关 | 路径改用 `--vision-path <mmproj.gguf>`（别名 `--mmproj`） |

## 7. 依赖自检（怀疑 DLL 缺失时）

```powershell
# 清掉 PATH 里的 CUDA 目录，模拟“干净机器”后运行
$env:PATH = (($env:PATH -split ';') | Where-Object { $_ -notmatch 'NVIDIA GPU Computing Toolkit' }) -join ';'
D:\seppia\bin\seppia.exe --help
```

有 VS 的机器还可以用 `dumpbin /dependents D:\seppia\bin\seppia.exe` 列出直接依赖。

## 8. 多会话 KV 缓存（切换会话不重算 prefill）

默认开启（`HostMode::auto_size`）。当前会话状态只驻留 VRAM；另一个会话的 prompt 到来时，
程序先把当前会话的 checkpoint 落进 host RAM 池（pinned slab，LRU 淘汰），再按前缀匹配恢复目标会话，
日志表现为 `reuse=parked reused=N`（同会话继续聊是 `reuse=extend`）。

容量 = `host 池预算 ÷ 单会话快照`。自动预算（`src/tier/budget.h` → `vram::auto_host_kv_budget_bytes`）：

```
min( max(2 × 满窗口快照, min(RAM/4, 32GiB) − 已 pinned),
     RAM/2 − 已 pinned,
     可用 RAM − 2GiB )
```

“已 pinned”在模型加载完成之后统计，**默认包含 MoE 专家副本（约 19 GiB）**，会把预算压到 ~1 GiB，
只够放 1~2 个 32K 会话——这就是多会话切换会反复 prefill 的原因。

```powershell
# 释放 19 GiB pinned 后 auto 自动放大，或直接写死
--moe-host-budget off --kv-host-budget 16gb
# （旧写法 --moe-host-mb off 仍兼容；两者等价）
# 可选：RAM 池满后 LRU 溢出到 NVMe，切回旧会话从盘恢复而不是重算
--kv-disk D:\seppia-kv --kv-disk-budget 100gb
```

单个 32K 会话（`int8` KV，约 16 KiB/token）≈ 512 MiB；16 GiB 预算 ≈ 32 个 32K 会话或 128 个 8K 会话。

```powershell
Invoke-RestMethod http://127.0.0.1:8003/v1/stats | Select-Object -ExpandProperty parking
# host: { slots_used, used_bytes, budget_bytes }   disk: 同结构或 null
```

注意：

- 命中要求 parked 的 token 序列是新 prompt 的**完整前缀**；system prompt、工具列表、注入的时间戳一变，前缀分叉就退回 prefill。
- 同一会话再次 park 更长的前缀时，旧的短快照会被标记 superseded 自动剔除，不会重复占池。
- 每次切换都先 park 当前会话再 restore 目标会话，是几百 MB 级显存↔内存拷贝，远比重算 prefill 便宜。
- 固定预算在启动时一次性 `cuda::try_pin(budget)`；auto 分配失败会降级并在 `[seppia:perf:warn]` 里 note `tier_host_disabled`。

## 9. v0.8.5 相对 0.8.1 的变化（影响本机部署的部分）

| 变化 | 影响 | 处理 |
|---|---|---|
| 默认 KV 不再因 16 GB 预算强制 `seal2` | A4000 默认回到 `int8`，多占约 0.7 GiB（100K 时） | 需要省显存就显式 `--quant kv=seal2` |
| `--vision` 拆成模式开关 + `--vision-path` | 旧 `--vision <路径>` 仍兼容但不推荐 | 统一写 `--vision-path <mmproj.gguf>`；要省显存可 `--vision dynamic` |
| 采样默认会读 GGUF `general.sampling.*` | 启动日志多一行 `sampling defaults [...]` | 以该行为准，缺 `top_p/top_k` 就补 `--top-p 0.95 --top-k 20` |
| 新增 KV 格式 `seal42` / `seal3`（均约 3.4 bit） | `seal4` 与 `seal2` 之间的折中 | 显存卡在 `seal4` 放不下、`seal2` 又嫌质量低时试 `seal3` |
| `--moe-host-mb` 更名 `--moe-host-budget` | 旧名仍可用 | 新脚本建议用 `--moe-host-budget` |
| `doctor --json` 无 GPU 时退出码为 1 | 脚本里 `&&` 串联会中断 | 正常有卡机器退出码仍是 0 |
| 新增 `--kv-idle-reclaim-ms`、`--profile` 等调优项 | 默认行为已自动管理 | 一般不用动 |

完整的 0.8.5 参数表见仓库 `docs/CLI.md`；卡住时先看启动日志的 `[seppia:perf]` 行和 `/v1/stats`。
