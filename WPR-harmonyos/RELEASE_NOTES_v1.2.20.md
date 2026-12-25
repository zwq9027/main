# v1.2.20

XAP 运行器 v1.2.20，包含自 v1.2.2 以来的一系列兼容性修复与新功能。

## 新功能
- 游戏内右上角悬浮「退出」按钮，可安全退出游戏返回主界面
- 游戏库支持删除游戏（确认后删除游戏文件与存档）
- 不支持/无法运行的 XAP 弹出中文「暂不支持」提示
- 游戏日志诊断信息增强（表面生命周期、OHAudio 参数、重试记录）

## 兼容性修复
- **音频爆音**：OHAudio 回调帧下限 20ms、FAudio 混音量子上调 20ms、欠载时返回 INVALID 不再喂静音块
- **同一进程多次启动游戏报 NativeWindow surface unavailable**：SDL nativewindow 每次创建窗口重新读取 surface 提示
- **触摸无反应（ilomilo）**：启动时即注册 SDL 触摸设备，并支持 WMA 歌曲静音占位（不再中断加载线程）
- **Twin Blades / 跨程序集私有访问**：补丁器放宽类型/字段/方法可见性；合并重名 AssemblyRef
- **IsolatedStorageException**：新增 IsolatedStorageCompat shim
- **FNA3D GLES3**：跳过桌面 GL 专属 GL_MULTISAMPLE 开关
- **WP7 生命周期**：冷启动依次触发 Launching 与 Activated（且 IsApplicationInstancePreserved=true）
- **Splinter Cell Conviction**：修复同进程二次启动时静态字符串表被终结器清空导致的 NullReferenceException
- FNA TitleContainer 增加大小写不敏感路径回退

## 验证
- iBlast Moki、Twin Blades、ilomilo、Splinter Cell Conviction 可进入游戏游玩
- 已知限制：WMA 背景音乐静音；Asphalt 5 / Assassin's Creed 仍有游戏自身 NullReferenceException 待解决

## 安装
本包为 unsigned HAP，请使用「轻启」自签后安装；升级请直接覆盖安装，不要卸载。
SHA256: 1fbf0098cca13fd60217d22c781bf4a12a8e160dffa980dcc020bbb6350e234a
