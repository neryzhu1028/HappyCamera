# 参与贡献 HappyCamera（乐拍）

感谢你对 **乐拍 HappyCamera** 的关注！无论你是修复 Bug、适配新机型、新增胶片色彩、完善界面动效，还是改进文档，都非常欢迎提交 Issue 或 Pull Request。

---

## 快速开发流程

1. **Fork 本仓库** 并克隆到本地：
   ```bash
   git clone https://github.com/<你的用户名>/HappyCamera.git
   cd HappyCamera
   ```
2. **创建特性或修复分支**：
   ```bash
   git checkout -b feat/your-feature-name
   # 或 fix/issue-description
   ```
3. **本地开发与验证**：
   - **iOS 端**：用 Xcode 打开 `Qushi.xcodeproj`，选择你自己的 Development Team 后在模拟器或真机运行，并确保运行 `python3 Scripts/CheckCatalog.py --expected 1000` 通过。
   - **Android 端**：先执行 `python3 安卓/scripts/sync_poses.py` 同步姿势资源，修改代码后务必运行单元测试：
     ```bash
     cd 安卓
     ./gradlew testDebugUnitTest
     ```
4. **提交代码与发起 PR**：
   - 保持提交信息清晰（推荐使用 `feat:` / `fix:` / `docs:` / `refactor:` 前缀）；
   - 不要提交 `安卓/local.properties`、APK 二进制、个人 Apple Team ID、设备 UDID 或任何 API Key；
   - 发起 PR 时请附上改动说明（若涉及 UI 改动，建议附带真机/模拟器截图）。

---

## 重点欢迎的贡献方向

- **更多机型硬件适配**：在 `安卓/app/src/main/java/studio/aceskills/qushi/camera/XiaomiCameraHardware.kt` 基础上抽象通用的旗舰多摄/焦段/EXIF 机型映射，覆盖更多主流机型。
- **胶片色彩与摄影边框**：新增胶片配方、可定制边框模板或拼图版式。
- **双端功能对齐与体验打磨**：如 iOS/Android 交互细节同步、多语言（English / 日本語等）本地化。
- **性能优化与测试覆盖**：补充更多单元测试与自动化 UI 测试。

---

## 代码规范与隐私红线

- **100% 端侧离线原则**：核心拍摄、姿势识别、场景识别与闭眼/微笑检测坚持完全端侧离线运行，不引入强制联网或隐式数据上报。
- **资源单一真相源**：姿势素材统一维护在 `Qushi/Resources/`，Android 端通过 `安卓/scripts/sync_poses.py` 自动同步，切勿将重复素材提交到 `安卓/app/src/main/assets/poses/`。
