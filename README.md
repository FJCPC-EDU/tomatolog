<p align="center">
  <img src="assets/branding/readme-hero.png" width="100%" alt="Tomatolog — 专注计时、时间日志与云端同步">
</p>

<h1 align="center">Tomatolog · 番茄日志</h1>

<p align="center">
  一款本地优先、支持 WebDAV 同步的分类番茄钟与时间日志 App。<br>
  让每一次专注都有记录，让时间真正可见。
</p>

<p align="center">
  <img alt="Flutter" src="https://img.shields.io/badge/Flutter-3.44-02569B?logo=flutter&logoColor=white">
  <img alt="Dart" src="https://img.shields.io/badge/Dart-3.12-0175C2?logo=dart&logoColor=white">
  <img alt="Android" src="https://img.shields.io/badge/Android-ARM64-3DDC84?logo=android&logoColor=white">
  <img alt="WebDAV" src="https://img.shields.io/badge/Sync-WebDAV-5B5FC7?logo=icloud&logoColor=white">
</p>

<p align="center">
  <a href="https://github.com/FJCPC-EDU/tomatolog/releases/latest"><strong>下载 Android / iOS / Windows / macOS 安装包</strong></a>
  ·
  <a href="https://github.com/FJCPC-EDU/tomatolog/releases">查看更新日志</a>
</p>

---

## 为什么选择 Tomatolog？

Tomatolog 不只是一个倒计时器。它把专注计时、分类管理、计划安排、时间日志和趋势统计串成一条完整的时间管理链路，同时坚持本地优先：你的数据默认留在设备上，需要跨设备时再由你选择自己的 WebDAV 服务。

| 专注与计划 | 日志与洞察 |
| --- | --- |
| 🍅 **灵活计时**：可配置番茄倒计时或不限时正计时，支持结束保存或丢弃 | 📝 **自动记录**：计时结束自动生成日志，也支持手动补记 |
| 🗂️ **分类体系**：自定义名称、颜色与图标，支持归档和恢复 | 📊 **多维统计**：日、周、月趋势与分类占比一目了然 |
| 📅 **每日计划**：在指定日期范围内安排每天的目标时段 | 🎨 **沉浸体验**：浅色、纯黑暗色主题与自定义背景图 |
| 🔔 **原生通知**：Android 正计时、倒计时通知与 Android 16 实况通知 | ☁️ **自主同步**：WebDAV 合并同步、自动备份、恢复与本地导出 |

圆圈内的「正计时」开关随配置和预设持久保存，启动后隐藏；开启后从 00:00 累加，循环和休息设置仅在倒计时模式生效。计时按钮点击暂停或继续，长按后选择结束保存或丢弃；暂停期间不累计专注时长，暂停状态重启后保留。通知内暂停或继续直接在后台完成，不拉起 App，回到 App 后同步真实操作时间；Android 悬浮窗点击直接进入计时页。三个计时预设均有长按改名提示，组件间距适当增大。主题选项单行均分，强调色支持常用内置色、色盘自选或系统主题色，选择随配置持久保存。

中文统计月历在每天的日期外圈显示分类用时占比：从 12 点位置顺时针按用时从大到小排列，颜色与下方分类统计一致；切换日、周、月统计时，每日外圈仍只显示当天的记录。

时间日志支持按本地日期范围筛选（含首尾两天），也可叠加分类或备注关键词。筛选后显示匹配条数、有记录的天数和累计时长。CSV 只导出当前结果。点「清空筛选」可恢复全部日志。

补记支持选择结束日期和时间（默认当前时间），按填写的分钟数预览实际起止时段，可补录昨天或更早的专注；结束时间不能晚于当前时刻。跨午夜记录在计划和统计中按当天份额计算，日志仍按开始日期归组，列表及 CSV 会注明跨日的结束日期。操作与边界说明见 [历史补记使用指南](docs/v0.0.28-guide.md)。

今日计划和统计页的计划卡片显示「已专注 / 目标」与进度条，按所选日期累计同分类的已保存专注记录，跨午夜按当天份额计算，休息不计入。今日未完成计划可点播放按钮进入对应分类的单次目标倒计时，再点开始；运行中或暂停中的计时不会被覆盖。已完成、已归档分类及非今日计划的计时入口停用。多个同分类计划共享该分类当天的累计专注时长。

## 数据由你掌控

- **本地优先**：核心数据保存在设备本地，无需注册账号。
- **自选云端**：可连接支持 WebDAV 的服务，同步数据或保存独立备份。
- **安全凭据**：WebDAV 密码通过系统安全存储保存，不写入普通配置。
- **冲突保护**：同步过程使用远端校验信息，避免静默覆盖刚发生的修改。

## 获取安装包

每次代码推送到 `main` 后，GitHub Actions 会自动：

1. 按 [pubspec.yaml](<pubspec.yaml>) 的版本生成对应 Git 标签；
2. 在云端构建 Android ARM64 APK、未签名 iOS IPA、Windows x64 MSIX + EXE 安装包和 macOS 未公证应用 ZIP；
3. 读取对应版本的中文更新日志；
4. 将安装包发布到 [GitHub Releases](https://github.com/FJCPC-EDU/tomatolog/releases)。

> 当前自动发布的 APK 面向 64 位 ARM Android 设备。

## 桌面体验与平台差异

Windows 与 macOS 共用手机端的数据模型、计时、日志、分类、计划、统计和 WebDAV 同步。宽度达到 900 时显示侧栏，1200 时增加计时/计划辅助栏；空格开始或暂停，Ctrl/⌘+N 新建计划。工具栏的置顶小窗替代跨应用「岛」，可恢复原窗口位置和大小。

- 桌面最小化继续计时，退出后重新打开按时间恢复；休眠时通知可能延后。Windows 有通知区入口，macOS 保留 Dock 入口。关闭窗口退出，不自动常驻或开机启动。
- 桌面背景图保存到应用支持目录，导出备份/CSV 使用系统保存对话框；WebDAV 密码仍由系统安全存储保管。
- iOS 使用现有系统通知与应用内计时页，不支持系统级悬浮窗；当前版本未接入 Live Activity 或画中画，设置页会说明。
- macOS 下载包未签名、未公证，iOS IPA 未签名；按系统要求处理签名后安装。本次未加入 Web/PWA。
- Windows MSIX 使用每次发布生成的测试签名证书，安装前先将同次 Release 的 `.cer` 导入当前用户 `TrustedPeople`；也可直接运行不要求管理员权限的 Inno Setup EXE。

## 本地开发

需要 Flutter stable、Android Studio 和 Android SDK。

```powershell
flutter pub get
flutter run
```

提交前可运行以下命令。PR 会自动执行相同的检查，发布构建也会在检查通过后开始。

```powershell
flutter analyze
flutter test
```

## 技术栈

- Flutter / Dart
- Android Kotlin 原生通知桥接
- SharedPreferences 本地持久化
- Flutter Secure Storage 凭据存储
- HTTP / WebDAV 同步与备份
- GitHub Actions 自动签名与发布

<details>
<summary><strong>项目结构</strong></summary>

```text
lib/
  controllers/  业务状态、计时与持久化协调
  models/       分类、计划和时间日志数据模型
  screens/      首页、计时、日志、统计、分类与设置
  services/     本地存储、WebDAV 与原生平台桥接
  ui/           通用显示工具
  widgets/      可复用界面组件
```

</details>

---

<p align="center">
  <img src="assets/branding/logo.png" width="88" alt="Tomatolog Logo"><br>
  <sub>专注当下，记录时间。</sub>
</p>
