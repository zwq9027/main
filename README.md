# XAP 运行器（WPR HarmonyOS 移植）

在 HarmonyOS（arm64）设备上运行本地 **WP7 / WP8 XNA 游戏包（.xap）** 的兼容运行环境。
底层使用 [WPR](https://github.com/8212369/WPR) 兼容层 + FNA / FNA3D + Mono 6.12（无 JIT，AOT + 解释器）+ SDL2（OHOS NativeWindow / OHAudio 后端）。

> 本应用仅提供本地兼容运行环境，不包含任何游戏本体、游戏素材或账号服务；请仅导入你合法拥有并有权使用的 XAP 文件。

## 当前版本与下载

- 最新版本：**v1.2.20**
- GitHub Releases：<https://github.com/zwq9027/main/releases>
- 发布产物为 **未签名 HAP**（`XAPRunner-<版本>-unsigned.hap`）及同名 `.sha256` 校验文件。

## 安装

1. 在手机上的「轻启」中选择下载的 `*-unsigned.hap`，使用你自己的华为开发者账号自签并安装。
2. 升级时请**直接覆盖安装，不要卸载**（游戏列表与存档数据会保留）。
3. 首次启动或版本更新后的首次启动会重新解压运行库，请等待几秒。

## 功能

- **游戏库**：导入 XAP、运行、删除（带确认，删除游戏文件与该游戏存档）、查看运行日志、关于/免责声明页。
- **导入前检查**：识别非 XNA（Silverlight）、缺少 XNA 游戏入口、清单/程序集不受支持等情况，并弹出中文「暂不支持」提示。
- **程序集自动兼容补丁**（`ApplicationPatcher`）：
  - XNA 4.0 引用与程序集名标准化到本运行库的 FNA / 兼容库
  - WP7 BCL（v2.0.5.0）引用映射到运行库 BCL
  - 放宽所有类型/字段/方法可见性（WP7 全信任应用会跨程序集访问私有成员）
  - 合并重名 AssemblyRef（多个 `Microsoft.Xna.*` 引用折叠为单个 `FNA`）
  - `IsolatedStorageFile.GetUserStoreFor*` / `GetMachineStoreFor*` 重定向到内置 shim
  - `GamerServicesComponent` 绑定到随包 `Microsoft.Xna.Framework.GamerServices`
  - 游戏更新后自动重新补丁（`PatchRev` 标记）
- **图形**：FNA3D OpenGL→GLES3（跳过桌面专属 `GL_MULTISAMPLE` 开关）；XComponent 表面稳定等待与瞬时表面错误自动重试。
- **音频**：OHAudio 20ms 回调缓冲、欠载返回 INVALID 避免爆音；WMA 背景音乐以静音占位处理（不崩溃，音乐暂不播放）。
- **输入**：ArkTS 触摸转发到 SDL（多点触控），启动时即注册 SDL 触摸设备，满足 `TouchPanel.GetCapabilities().IsConnected` 检查。
- **生命周期**：按 WP7 顺序触发 `Launching` 与 `Activated`；游戏内悬浮「退出」按钮可安全结束游戏并返回主界面（`Game.RequestExit`）。
- **文件路径**：`TitleContainer` 大小写不敏感回退，兼容 WP 大小写不敏感文件系统中的资源路径。

## 已验证游戏

| 游戏 | 状态 |
| --- | --- |
| iBlast Moki | 可进入关卡并游玩，触屏/音效正常 |
| Twin Blades | 可进入游戏并游玩，触屏/音效正常，可退出返回主界面 |
| ilomilo | 可进入并游玩（WMA 背景音乐静音） |
| Splinter Cell Conviction | v1.2.20 可进入关卡（WMA 背景音乐静音） |

其他 XAP 能否运行取决于其使用的 XNA / WP7 API 与第三方组件；不支持的游戏会给出中文提示。

## 已知限制

- 仅支持 `WMAppManifest.xml` 中 `RuntimeType=XNA` 的 WP7/WP8 XAP；Silverlight 应用不支持。
- 不支持含 x86 原生 DLL 或混合模式程序集（HarmonyOS 禁用 JIT，运行环境为 arm64 解释执行）。
- WMA 解码不可用：WMA 背景音乐静音（音效正常，OGG 音乐可播放）。
- 部分游戏仍存在兼容问题（如 Asphalt 5 / Assassin's Creed 在游戏自身逻辑中抛 `NullReferenceException`，尚未解决）。
- 需要 arm64 设备与 HarmonyOS/OpenHarmony 的 OHOS NDK 运行环境（通过预编译原生库提供）。
- 第三方程序集（尤其是运行库中额外 NuGet 组件）的逐项许可核验仍在进行，详见 `WPR-harmonyos/THIRD_PARTY_NOTICES.md`。

## 目录结构

```
.
├── README.md
└── WPR-harmonyos/                 # 鸿蒙 HAP 工程与移植层
    ├── hap/                       # ArkTS UI + N-API 原生桥（libwprinterp.so）
    ├── src/                       # FnaProbe 等受管测试/探针工程
    ├── native/                    # 原生桥辅助源码
    ├── patches/
    │   ├── wpr-net472/            # WPR.Core net472 移植补丁与 OHOS 覆盖文件
    │   ├── fna-native-ohos/       # FNA3D/FAudio/Theorafile 构建与补丁
    │   ├── sdl2-ohos/             # SDL2 OHOS NativeWindow/OHAudio 移植补丁
    │   └── mono-6.12-*.patch      # Mono 6.12 无 JIT 解释器改造补丁
    ├── tools/                     # 构建脚本（build_hap.sh/.ps1、build_fna_runtime_zip.sh 等）
    └── dist/                      # 历史发布产物（新版本通过 GitHub Releases 发布）
```

`WPR/` 为上游 WPR 及其 FNA 子模块的本地工作副本（未纳入本仓库；由 `tools/prepare_wpr_net472.sh` 应用 `patches/` 生成）。

## 构建

构建需要一台 **x86_64 Linux 或 Windows** 主机，并安装 DevEco Studio / HarmonyOS SDK（含 OHOS NDK、hvigor、ArkCompiler）与 JDK 17。树莓派等 aarch64 设备无法直接打包 HAP。

### 1. 准备 WPR 与 FNA

```bash
# WPR 源码（含 ThirdParty/fna 子模块）放在与本仓库同级目录：../WPR
cd WPR-harmonyos
WPR_DIR=../WPR ./tools/prepare_wpr_net472.sh   # 应用补丁并构建 WPR.dll（net472）
```

### 2. 重新生成运行库 zip

```bash
DOTNET_BIN=/path/to/dotnet ./tools/build_fna_runtime_zip.sh
# 输出：hap/entry/src/main/resources/rawfile/fna_runtime.zip
```

### 3. 重新编译原生库（如修改了 FNA3D / SDL2 / FAudio）

参考 `patches/fna-native-ohos/README.md` 与 `patches/sdl2-ohos/README.md`，使用 OHOS NDK 构建后将 `libFNA3D.so`、`libFAudio.so`、`libtheorafile.so`、`libSDL2.so` 放入 `hap/entry/libs/arm64-v8a/`。

### 4. 打包未签名 HAP

```bash
# Linux（需设置 DEVECO_SDK_HOME、JAVA_HOME）
./tools/build_hap.sh
# Windows PowerShell
.\tools\build_hap.ps1
```

产物输出到 `dist/WPRInterp-unsigned.hap`，重命名为发布名后上传到 GitHub Releases。

## 免责声明

- 本应用是本地 XAP 兼容运行环境，不包含任何游戏本体、游戏资源或账号服务。
- 游戏名称、图标和内容由用户导入的 XAP 提供，相关商标和版权归其各自权利人所有。
- 本应用与任何平台、游戏开发商或发行商没有关联，也未获得其官方认可或授权。
- 请仅导入你合法拥有并有权使用的 XAP 文件；本应用不提供游戏下载、XAP 解密或绕过技术措施的功能。

## 第三方组件许可

本应用包含 FNA（MS-PL）、FNA3D、FAudio、Theorafile（zlib 及子组件许可）、Mono（MIT 等）、SDL2（zlib；OpenHarmony 修改部分 Apache-2.0）、LLVM libc++（Apache-2.0 with LLVM Exception）等第三方组件。完整清单与许可证文本见 `WPR-harmonyos/THIRD_PARTY_NOTICES.md` 以及 `WPR-harmonyos/third_party/`。WPR 兼容层上游仓库未提供显式 LICENSE，相关再分发授权需以权利人许可为准。

## 更新日志

### v1.2.20（当前）
- 修复 WP7 生命周期：冷启动会先触发 `Launching` 再触发 `Activated`，且 `ActivatedEventArgs.IsApplicationInstancePreserved=true`，修复 WP7Lib.Tombstone 首次启动 `KeyNotFoundException: Tombstone_internalList`
- Splinter Cell Conviction：`b6.a()` 幂等补丁，修复同进程二次启动时静态字符串表被终结器清空导致的 `NullReferenceException`（`PatchRev=5`，自动重补丁）
- 修正「暂不支持」弹窗按钮无法点击的问题（移除遮罩层 `HitTestMode.Block`）

### v1.2.16 – v1.2.19
- 音频爆音修复：FAudio 混音量子上调至 20ms，SDL OHAudio 回调帧下限 20ms，欠载返回 `AUDIO_DATA_CALLBACK_RESULT_INVALID`，并输出 OHAudio 诊断日志
- 游戏内右上角悬浮「退出」按钮（`requestWprExit` → `Game.RequestExit`），安全回到主界面
- 游戏库支持「删除」游戏（确认对话框；删除 `AppData/<productId>` 游戏文件与存档）
- WMA 歌曲改为静音占位 `Song`（修复 ilomilo 启动加载线程崩溃导致触摸失效）；启动时注册 SDL 触摸设备（`TouchPanel.GetCapabilities().IsConnected`）
- SDL `nativewindow` 每次创建窗口重新读取 surface 提示，修复同一进程多次启动游戏报 `NativeWindow surface ... unavailable`
- 新增不支持 XAP 的中文提示对话框；放宽可见性 + AssemblyRef 去重；IsolatedStorage 兼容 shim；FNA `TitleContainer` 大小写回退

### v1.2.3 – v1.2.15
- 修复 `GamerServicesComponent` 类型作用域为空（`in <assembly ''>`）
- FNA3D GLES3 适配（跳过 `GL_MULTISAMPLE` 等桌面 GL 开关）
- 表面稳定检测与瞬时图形错误自动重试

### v1.2.1 – v1.2.2
- 首个正式版：WPR 游戏库界面、导入运行 Windows Phone XAP；已验证 iBlast Moki
- v1.2.2：界面中性化「XAP 运行器」、关于页与免责声明、第三方许可清单
