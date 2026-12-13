# 番茄日志 v0.0.22

- Windows 桌面窗口按光标所在显示器的工作区居中，统一使用 PerMonitorV2 物理像素，并记录居中误差。
- 桌面主窗口与置顶计时小窗采用窗口级统一缩放，字体、数字、图标、留白、圆角和触控区域一起缩放。
- 修复黄色双下划线：根因是 MaterialApp 兜底文本样式 `_errorTextStyle`（黄色双下划线），会落到任何未被 Material 包裹的 Text 上；现于根级用 DefaultTextStyle 统一禁用文本装饰消除，并全项目扫描确认无同类占位/素材丢失痕迹。
- Windows 发布新增可独立安装的 MSIX 与 Inno Setup EXE；保留 Android、iOS、macOS 发布通道。

Windows MSIX 为 CI 自签测试证书，Release 附同次构建的 `.cer`。首次安装前可运行
`Import-Certificate -FilePath .\tomatolog-msix.cer -CertStoreLocation Cert:\CurrentUser\TrustedPeople`；
也可直接运行 Inno Setup `.exe`（按用户安装）。
