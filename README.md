<p align="center">
  <img src="docs/images/app-icon.png" width="112" alt="乐拍 HappyCamera Icon" />
</p>

<h1 align="center">乐拍 HappyCamera</h1>

<p align="center">
  <b>开源双端 AI 姿势参考相机（iOS + Android）</b><br/>
  1,000 组高清离线姿势库 · 端侧 AI 实时识景与姿态引导 · 双机身胶片/徕卡色彩 · 真实 EXIF 摄影边框
</p>

<p align="center">
  <a href="https://github.com/neryzhu1028/HappyCamera/releases"><img src="https://img.shields.io/github/v/release/neryzhu1028/HappyCamera?style=flat-square&color=E8A328" alt="Release" /></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-blue?style=flat-square" alt="MIT License" /></a>
  <img src="https://img.shields.io/badge/iOS-17%2B%20SwiftUI-000000?style=flat-square&logo=apple" alt="iOS 17+" />
  <img src="https://img.shields.io/badge/Android-8.0%2B%20Compose%20%2B%20CameraX-3DDC84?style=flat-square&logo=android&logoColor=white" alt="Android 8.0+" />
  <img src="https://img.shields.io/badge/AI-100%25%20On--Device%20Offline-7C3AED?style=flat-square" alt="100% Offline AI" />
</p>

---

## 界面预览

| 奶油白实时取景 & AI 识景 | 暗金复古 CCD 机身（徕卡经典） | 1,000 组高清 13 场景姿势库 | 真实 EXIF 摄影边框 |
| :---: | :---: | :---: | :---: |
| <img src="docs/images/preview-viewfinder.jpg" width="200" /> | <img src="docs/images/preview-retro-ccd.jpg" width="200" /> | <img src="docs/images/preview-gallery.jpg" width="200" /> | <img src="docs/images/preview-exif-frame.jpg" width="200" /> |

---

## 核心特性

- **1,000 组全高清离线姿势库（13 大 AI 场景）**：覆盖公园自然、旅行打卡、多人合照、夜景氛围、咖啡探店、萌宠萌拍、海边度假、街头街拍、情侣约会、室内居家、冰雪冬日、自拍特写、中式国风；支持关键词搜索（含孕妇照/银杏/圣诞等细分标签）、人数筛选、收藏、镜像翻转、透明度调节、双指手势微调、小窗示范（PiP）与相册自定义导入。
- **100% 端侧离线 AI（零联网、零隐私上传）**：
  - **AI 实时识景 & 一键配方**：自动识别当前拍摄场景与人数，在底部拇指热区悬浮推荐 3 组最契合姿势，并支持一键套用该场景专属「滤镜 + 焦段」配方；
  - **实时姿态引导 & 自动快门**：基于 Apple Vision（iOS）/ Google ML Kit（Android）实时匹配人物骨骼，给出中文方向引导、轮廓三态变色、中文语音播报及精准/宽松/抓拍三档自动快门；
  - **闭眼防废片 & 微笑自动抓拍**：自动快门拍前防眨眼闸门、拍后瞬时眨眼温和提醒、全员睁眼微笑自动触发快门。
- **双机身视觉 & 胶片 / 徕卡色彩**：日用模式呈奶油白轻复古机身，切入胶片/CCD/徕卡滤镜自动联动暗金金属质感机身，支持实时预览与滤镜强度调节。
- **陀螺仪水平仪 & 大长腿仰拍引导**：中心极细水平标尺齐平微震并自动淡隐；全身立姿时实时结合俯仰角提示「略微仰拍更显腿长 / 仰拍黄金角」。
- **真实 EXIF 摄影边框 & 美丽时刻拼图工坊**：自动读取真实拍摄参数（机型、等效焦距、光圈、快门、ISO），提供极简白边、胶片黑边、拍立得、透明浮印 4 款摄影边框 + 3 款日期水印，内置 4 版式 1800px 高清杂志拼图工坊。
- **全底部单手化可折叠面板**：顶部 100% 纯净取景，底部面板支持一键最小化（`⌄` 或下滑收起/上滑展开）与 `15%–100%` 面板透明度调节。

---

## 直接下载体验（Android）

不想配置开发环境？直接前往 **[Releases 页面](https://github.com/neryzhu1028/HappyCamera/releases)** 下载最新正式版 APK（如 `乐拍-v0.7.0-Xiaomi14Ultra.apk`），在安卓手机上点击即可离线安装使用（支持 Android 8.0+，已针对小米 14 Ultra 深度适配一英寸主摄可变光圈、OIS / 4K 录像、`1/6 EV` 步进与 4 黄金焦段）。

---

## 开发者构建指南

本仓库同时包含 **iOS**（根目录 `Qushi/`）与 **Android**（`安卓/`）两套完全独立的原生工程，并共享同一份位于 `Qushi/Resources/` 的 1,000 组高清姿势素材库（仓库不重复存储两份素材，保持体积精简）。

### 1. iOS 端（SwiftUI + AVFoundation + Apple Vision）

**环境要求**：macOS + Xcode 16+，真机需 iOS 17.0+。

```bash
# 1. 克隆仓库
git clone https://github.com/neryzhu1028/HappyCamera.git
cd HappyCamera

# 2. 用 Xcode 打开工程
open Qushi.xcodeproj
```

1. 在 Xcode 中选中 `Qushi` Target → **Signing & Capabilities**；
2. 将 **Team** 切换为你自己的 Apple ID / 开发者团队（若默认 Bundle Identifier `studio.aceskills.qushi` 被占用，可按需修改为你自己的唯一标识）；
3. 连接并解锁 iPhone（开启开发者模式），点击 **Run** 即可编译安装。

> 离线自检：`python3 Scripts/CheckCatalog.py --expected 1000`

### 2. Android 端（Kotlin + Jetpack Compose + CameraX + ML Kit）

**环境要求**：JDK 17、Android SDK 35、Python 3（含 Pillow：`pip install pillow`）。

```bash
# 1. 同步 1,000 组高清姿势与桌面图标到安卓工程（只需执行一次，约 2 秒）
python3 安卓/scripts/sync_poses.py

# 2. 进入安卓目录运行单元测试与打包
cd 安卓
./gradlew testDebugUnitTest
./gradlew assembleDebug    # 或 ./gradlew assembleRelease
```

也可以直接用 **Android Studio** 打开 `安卓/` 目录进行调试与真机安装。

---

## 目录结构

```text
HappyCamera/
├── Qushi/                      # iOS 原生源码 (SwiftUI / AVFoundation / Vision / CoreMotion)
│   ├── Resources/              # 共享 1,000 组高清姿势图、透明轮廓 PNG 与 Poses.json
│   └── Assets.xcassets/        # 应用图标 HappyCamera.png
├── Qushi.xcodeproj/            # Xcode 工程文件
├── UITests/                    # iOS UI 自动化测试用例
├── Scripts/                    # 姿势目录校验与离线测试脚本
├── 安卓/                       # Android 独立原生工程 (Kotlin / Compose / CameraX / ML Kit)
│   ├── app/src/main/java/      # 相机控制、小米硬件适配、端侧 AI、水平仪与 UI
│   ├── app/src/test/           # JVM 核心逻辑单元测试
│   └── scripts/sync_poses.py   # 一键从 Qushi/Resources/ 同步姿势素材与图标
├── docs/images/                # README 展示截图
├── CONTRIBUTING.md             # 贡献指南
└── LICENSE                     # MIT 开源协议
```

---

## 欢迎参与贡献！

非常欢迎大家 Fork、提 Issue 或提交 PR 一起完善 **乐拍 HappyCamera**，比如：
- 适配更多安卓旗舰机型（vivo X 系列 / OPPO Find X / 华为 / Pixel / 三星）的多摄与硬件扩展；
- 新增更具质感的胶片 LUT / 水印边框样式 / 拼图模板；
- 扩充高质量原创姿势库与多语言支持；
- 优化性能、暗光体验与无障碍交互。

详细协作流程请阅读 [CONTRIBUTING.md](CONTRIBUTING.md)。

---

## 开源协议

本项目基于 [MIT License](LICENSE) 开源，欢迎自由使用、修改与分发。
