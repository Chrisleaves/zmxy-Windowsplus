# windowsplus

针对 4399 造梦西游 online Adobe AIR 微端的**非侵入式前端窗口适配工具**与**项目树迁移初始化套件**。

> **开源自用 / 持续完善中。** 本仓库只包含自行编写的窗口补丁源码、构建部署脚本、微端迁移工具与文档，不包含也不分发游戏本体或修改后的运行文件。所有开发与协作均严格遵守 [AGENT.md](AGENT.md) 中的核心红线。

## 核心约束

- **绝不修改游戏内容与用户数据**：原版 `zmxyol\app` 始终作为只读输入；不修改游戏 SWF、逻辑、资源、网络数据，不读取或干预账号、密码、Cookie、存档、偏好设置与支付流程；仅在隔离副本中进行前端窗口与画面显示层适配。
- **拒绝一切硬编码**：所有脚本与补丁均采用相对路径、动态探测与实时客户端视口尺寸计算，无任何盘符、本机路径、固定分辨率或 DPI 边框硬编码，任意电脑下载即可使用。
- **可逆且隔离**：构建产物（`dist/`）、隔离运行副本（`runtime/`）、缓存与日志均被 `.gitignore` 忽略；停用或删除 `windowsplus` 后，原版游戏与官方桌面快捷方式完全保持原样。

## 标准项目树结构

推荐并由迁移脚本自动生成的跨机器通用目录树如下：

```text
<任意根目录>/
└── zmxyol/
    ├── app/                         # 从系统默认安装目录迁移过来的原版游戏（只读基线）
    └── plugin/
        └── windowsplus/             # 本仓库（窗口放大补丁与构建脚本）
            ├── AGENT.md             # Agent / 开发者红线与协作记忆文档
            ├── README.md
            ├── appmove/             # 项目树初始化 + 微端迁移 + 默认残留清理工具
            ├── docs/                # 范围约束与基线说明
            ├── src/WindowsPlus/     # 启动器与窗口样式增强源码 (C#)
            └── tools/               # 构建、外壳视口补丁、隔离部署与基线校验脚本
```

## 快速上手（任意电脑下载即用）

前置条件：Windows、Python 3（加入 `PATH` 或通过 `-PythonPath` 指定）、系统自带的 .NET Framework 4.x（自带 `csc.exe`），以及已通过官方安装包安装好的 4399 造梦西游 online 微端。

### 1. 一键生成项目树并迁移原版微端（推荐）

右键**以管理员身份运行** `appmove\请用管理员方式运行这个迁移脚本.bat`（也可直接将目标根文件夹拖到该 `.bat` 文件上）：

- **`[1]` 初始化项目树 + 迁移原版游戏 + 清理默认残留**（需管理员权限）
  - 自动以 `.bat` 所在真实目录（`%~dp0`）为基准智能推导项目根路径，自动防嵌套套娃：
    - 若已位于 `...\zmxyol\plugin\windowsplus\appmove` 内，自动复用当前 `zmxyol\` 项目树；
    - 若在刚克隆/解压的仓库目录（如 `<某目录>\zmxy-Windowsplus\appmove`）运行，自动在同级生成 `<某目录>\zmxyol\app` 与 `<某目录>\zmxyol\plugin\windowsplus`，并默认将插件源码同步到 `plugin\windowsplus` 实现开箱即用；
    - 若放在任意普通目录运行，就地生成 `<当前目录>\zmxyol\`。
  - 将原版微端逐文件复制到 `zmxyol\app` 并逐一校验文件大小与 SHA-256 哈希，更新桌面快捷方式直连 `zmxy_online.exe`，随后清理默认安装目录、开始菜单与注册表残留（保留 Adobe Flash/AIR 公共运行时数据）。
- **`[2]` 仅清理默认安装残留**（需管理员权限）。
- **`[3]` 只读体检当前项目树与系统状态**（无需管理员权限）。
- **`[4]` 演练预览模式（DryRun）**：只读预览将生成的项目树与迁移/清理计划，不做任何改动。

### 2. 编译构建与部署隔离运行时

进入 `<你的目录>\zmxyol\plugin\windowsplus`，在 PowerShell 中运行：

```powershell
.\tools\build.ps1
.\tools\deploy-runtime.ps1 -Force
.\tools\verify-original.ps1
```

- 脚本会自动沿相对路径 `..\..\app`、同级 `zmxyol\app` 或默认安装位置动态定位只读原版 `app`；如需显式指定，可传 `-AppDir "<原版app目录>"` 或设置环境变量 `WINDOWSPLUS_SOURCE_APP_DIR`。
- `verify-original.ps1` 会在被 Git 忽略的 `runtime\original-app.baseline.sha256` 中为当前机器建立本机只读基线，用来前后逐字节验证原版 `app` 从未被修改。
- `deploy-runtime.ps1` 只写入本仓库的 `runtime\ZmxyolPlus\` 隔离副本：
  - `zmair-original.swf`：原版外壳逐字节备份；
  - `zmair.swf`：由 `tools\patch-wrapper.py` 从原版派生出的纯显示层适配副本；
  - 仅在隔离副本的 `META-INF\AIR\application.xml` 中启用原生 `<maximizable>true</maximizable>` 与 `<resizable>true</resizable>`。

### 3. 启动使用

双击或在终端运行 `dist\windowsplus.exe`：

1. 启动隔离副本 `runtime\ZmxyolPlus\zmxy_online.exe`，不向原版 `app` 写入任何文件。
2. 启用原生可拖动缩放、最大化/还原按钮，并自动最大化（可用 `--no-maximize` 保持普通窗口启动，更多选项见 `windowsplus.exe --help`）。
3. 将 AIR `Stage` 严格锚定左上角（`scaleMode = "noScale"`, `align = "TL"`）并使 `HTMLLoader` 精确贴合 `stage.stageWidth × stage.stageHeight`（零 DPI/边框像素硬编码）。
4. 专题首页（`.content`）与进入具体 Flash 游戏页（`#left_box` / `#flashgame1` / `<object>`）均按当前客户区实时等比缩放并水平垂直居中显示。

如果已有一个官方原版窗口正在运行，请先关闭它，再通过 `windowsplus.exe` 重新启动。

## 已实现并验证

- **全链路去硬编码与跨机可用**：`appmove/` 与 `tools/` 全部采用动态路径探测、系统环境目录与本机 SHA-256 基线，无任何盘符或本机路径写死。
- **专题首页无裁切等比放大**：登录前后的 4399 专题首页均可按窗口客户区完整等比放大居中，无白边、无裁切、无滚动条；不缩放 `body`/`html`，保障登录弹窗正常显示与定位。
- **缩放 / 还原 / 缩小 / 最小化恢复对称自适应**：点击标题栏还原、拖动缩放至大于或小于原始 `940×590` 的任意尺寸、最小化后恢复再最大化，画面均可实时平滑重算且不再出现负宽高或原点偏移问题。
- **缩放后坐标映射有效**：已在实测环境中验证缩放后的首页按钮点击与 Flash 游戏菜单点击坐标映射准确。
- **原版零修改**：构建、部署与实测运行全过程前后校验原版 `app` 全部文件 SHA-256 均与本机基线 100% 一致。

## 注意事项与已知局限

- `windowsplus` 启动的是隔离副本，不经过官方外层更新器。需要官方更新时请先通过官方渠道更新原版 `app`，更新完成后重新运行 `.\tools\build.ps1` 与 `.\tools\deploy-runtime.ps1 -Force -ResetBaseline`。
- 多显示器跨 DPI 拖动、完整战斗场景下的键盘/输入法、第三方支付弹窗等边缘场景仍建议在实际游玩中持续反馈与打磨。
- 登录、页面导航、存档与支付逻辑均完全由原版 4399 外壳自身处理，本项目不触碰任何游戏逻辑或玩家数据。
