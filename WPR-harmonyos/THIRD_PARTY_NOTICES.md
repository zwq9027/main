# 第三方组件、许可证与开源清单

适用范围：本仓库中的 `WPR-harmonyos` 应用及其发布的 HAP/运行库。
本文件用于整理第三方组件、版权与许可证信息，**不是法律意见**；对外分发前请按各自许可证核对并保留所有必要的版权和许可声明。

更新日期：2026-12-24

## 重要提示

1. **WPR 兼容层没有显式许可证。** 上游仓库 <https://github.com/8212369/WPR> 未提供 `LICENSE` 文件（GitHub 的 license 字段为空）。WPR 代码和由它衍生的程序集仍受版权保护；公开可见不等于授权再分发。详见 [third_party/licenses/WPR-NOTICE.md](third_party/licenses/WPR-NOTICE.md)。在取得上游作者的书面许可之前，不应对外分发包含这些组件的构建。
2. 本应用**不包含游戏本体、游戏 XAP、游戏图标、音乐或截图**。库中显示的游戏名称、图标和内容来自用户自行导入的 XAP；相关商标和版权归其权利人所有。
3. 本应用与 Microsoft、Xbox、Windows Phone 或任何游戏开发商/发行商没有关联、合作或官方授权关系。
4. 完整许可证文本放在 [third_party/licenses/](third_party/licenses/) 下；运行库文件清单见 [third_party/runtime-bundle-assemblies.txt](third_party/runtime-bundle-assemblies.txt)。

## 主要第三方组件

| 组件 | 打包文件/位置 | 许可证 | 来源与版权信息 | 本项目中的修改/备注 |
|---|---|---|---|---|
| **WPR 兼容层** | `WPR.dll`、`WPR.*.dll`、`Microsoft.Xna.Framework.GamerServices.dll`、相关源码 | **无显式 LICENSE**（需取得授权） | <https://github.com/8212369/WPR>；见 `WPR-NOTICE.md` | 用于 WP7/WP8 XAP 的兼容运行。未记录已取得上游授权。 |
| **FNA** | `FNA.dll` | Microsoft Public License (MS-PL) | <https://github.com/FNA-XNA/FNA>；FNA - Copyright 2009-2022 Ethan Lee and the MonoGame Team | 为 AOT/解释器兼容，去除了不兼容的事件订阅并改为轮询组件；FNA 自带的 LzxDecoder、MonoXNA 等子组件见 `FNA-*LICENSE.txt`。 |
| **FNA3D** | `libFNA3D.so` | zlib | <https://github.com/FNA-XNA/FNA3D>；Copyright (c) 2020-2022 Ethan Lee | 初始化 OpenGL `depthFunc` 缓存为 `LESS`，修复天空层深度测试。 |
| **FAudio** | `libFAudio.so` | zlib | <https://github.com/FNA-XNA/FAudio>；Copyright (c) 2011-2022 Ethan Lee, Luigi Auriemma, and the MonoGame Team | 未修改。 |
| **SDL2（OpenHarmony 移植）** | `libSDL2.so` | OpenHarmony 修改部分：Apache-2.0；SDL2 主体：zlib | SDL2 <https://github.com/libsdl-org/SDL>；OpenHarmony 移植版权 (c) 2023 Huawei Device Co., Ltd. | 使用 2.32.10 的 OpenHarmony 移植源码；许可证文本见 `SDL2-OHOS-LICENSE.txt`、`SDL2-COPYING.txt` 和 `Apache-2.0.txt`。 |
| **Theorafile** | `libtheorafile.so` | zlib；其内置的 libogg/libvorbis/libtheora 使用各自许可证 | <https://github.com/FNA-XNA/Theorafile> | 未修改。相关许可证见 `Theorafile-*.txt`。 |
| **Mono / BCL** | `libmonointerp.so`、`libSystem.Native.so`、`mscorlib.dll.so`、运行库 zip 中的 Mono 类库 | MIT；分发版中另有 BSD/LGPL 等第三方组件，见 Mono 许可证与第三方声明 | <https://github.com/mono/mono>；Mono 6.12.0.199 | 使用 6.12 精简嵌入式运行时/AOT+解释器配置；BCL 与工具链包含在运行库中。见 `Mono-LICENSE.txt`、`Mono-COPYING.LIB.txt`、`Mono-THIRD-PARTY-NOTICES.txt`、`Mono-PATENTS.txt`。 |
| **LLVM libc++** | `libc++_shared.so` | Apache-2.0 with LLVM Exception | LLVM Project <https://llvm.org/>；见 `LLVM-LICENSE.txt` | OpenHarmony NDK 自带的 C++ 运行库。 |
| **FNA 子组件：LzxDecoder / MonoXNA** | 随 FNA 分发 | MS-PL / LGPL（LzxDecoder 为 MS-PL/LGPL 双重许可） | FNA 的 `licenses/` 目录 | 见 `FNA-lzxdecoder-LICENSE.txt`、`FNA-monoxna-LICENSE.txt`。 |

### 项目自身代码

`libwprinterp.so`、`FnaProbe.dll`、`entry/src/main/ets` 下的界面代码、构建脚本和应用图标等属于本项目作者的原创/集成代码。除仓库中另有明确许可外，这些部分不自动授予第三方使用许可。

## 运行库中的其他第三方程序集（需继续核验）

`fna_runtime.zip` 是完整的 Mono 6.12 运行时/类库分发，除 Mono BCL 外还包含一些第三方 NuGet 程序集。已识别出的第三方包包括但不限于：

- `HtmlAgilityPack`、`HtmlAgilityPack.CssSelectors`
- `ExCSS`
- `FFMpegCore`
- `Newtonsoft.Json`
- `Mono.Cecil`（及其 Pdb/Mdb/Rocks 组件）
- `SQLitePCLRaw.*`、`Microsoft.Data.Sqlite`
- `Microsoft.EntityFrameworkCore.*`
- `System.Reactive.*`
- `RabbitMQ.Client`
- `Xamarin.Essentials`
- `Microsoft.Phone`
- `ICSharpCode.SharpZipLib`、`Novell.Directory.Ldap`、`Microsoft.Web.Infrastructure` 等 Mono 分发自带组件

这些程序集各有独立的许可证，**目前尚未逐项完成许可证文本收集和核验**。完整文件列表见 [third_party/runtime-bundle-assemblies.txt](third_party/runtime-bundle-assemblies.txt)。在对仓库进行公开分发或商业分发之前，应补齐每一项的版权、许可证和源码义务，并删除运行库中未使用的程序集以缩小分发范围。Mono 自身的第三方声明确见 `Mono-THIRD-PARTY-NOTICES.txt`，但不一定覆盖 WPR 额外引入的 NuGet 包。

## 使用和分发时的建议

- 保留 `third_party/licenses/` 下的所有许可证/声明文本；HAP 发布包和仓库中提供清单入口。
- 对于 FNA/FNA3D/FAudio/Theorafile 等有修改的组件，保留版权声明，并按各自许可证要求标注修改内容。
- 在取得 WPR 上游明确许可前，不要把包含 WPR 代码的构建作为公开/商业版本分发。
- 不要打包任何游戏 XAP、游戏素材、破解工具、解密工具或绕过技术措施的内容。
- 用户只能导入其合法拥有并有权使用的 XAP；应用内和发布页应保留这一免责声明。
