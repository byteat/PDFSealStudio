# PDF盖章（PDFSeal）

macOS 原生应用（Apple 芯片），用于 **PDF 电子盖章**和**PDF 做旧（扫描效果）**。
纯 Swift 实现，SwiftUI + PDFKit + Core Graphics + Core Image，不依赖第三方库。

- 最低系统：macOS 27（项目以 Xcode 27.2 构建；CI 使用 GitHub `xcode-27` arm64 runner，预装 Xcode 27 工具链）
- 架构：arm64（Apple 芯片）
- 签名：无（CI 产出未签名 DMG，首次打开需「右键 → 打开」绕过 Gatekeeper）

## 功能

- 选择一枚电子章 PNG，对 PDF 盖章：单页 / 所有页 / 首页 / 自选页 / 骑缝章
- 单页盖章由用户点击选择位置；多页以基准位置铺开
- 每次盖章在**位置、角度、深浅、颜色、章纹磨损**上做轻微随机变化，仿真实纸张
  - 随机由种子驱动，填 0 则每次随机，填固定值可复现
- 骑缝章：自动把章图按页数横向切条、沿装订边跨页分布，**首尾页都有章迹**；超过 `每组页数`（默认 10）自动分多组、纵向错开
- PDF 做旧：泛黄、噪点、轻微失焦、边缘暗角、去饱和、JPEG 压缩感；**做旧作用在盖章合成后的整页**，已盖的章会一起呈现扫描质感，不会丢
- 可选页面尺寸 A4 / A3 / Letter / 保持原尺寸，按所选尺寸等比缩放版面与章

## 关键实现说明

1. **盖章方式**：逐页把「原页内容 → 章 → 做旧」按序绘制进位图，再把位图组装成新 PDF。章因此是页面内容的一部分，任何阅读器都能显示，不依赖 annotation。
2. **骑缝章切条**：`planSeam` 按每组页数把一枚章切成 N 条，绘制时把章整体平移，使本页正好露出对应竖条；首尾各补一枚小章迹。
3. **轻微变化**：`SealRenderer` 用 SplitMix64 伪随机源，角度/透明度/色相饱和度/磨损遮罩各自独立抖动。
4. **做旧不毁章**：做旧滤镜链（CIColorControls → CISepiaTone → CIGaussianBlur → CINoiseReduction → 暗角）作用于合成后的整页位图。

## 新增 / 修改文件及原因

| 文件 | 状态 | 原因 |
|---|---|---|
| `PDFSealStudio.xcodeproj/project.pbxproj` | 新增 | Xcode 工程定义；配置 arm64、macOS 部署目标、无签名、Swift 5、27.2 创建 |
| `PDFSealStudio/PDFSealStudioApp.swift` | 新增 | App 入口（@main Scene） |
| `PDFSealStudio/ContentView.swift` | 新增 | 主界面：文件/章选择、全部参数控件、PDF 预览、导出按钮 |
| `PDFSealStudio/Models/SealConfig.swift` | 新增 | 盖章/做旧/页面尺寸的数据模型与枚举，集中所有可调参数 |
| `PDFSealStudio/Engines/SealRenderer.swift` | 新增 | 章图随机化：伪随机源、磨损遮罩、角度/颜色/透明度变化与绘制 |
| `PDFSealStudio/Engines/PDFProcessor.swift` | 新增 | 盖章位置规划（单页/多页/自选/骑缝）与逐页合成、做旧滤镜链、导出 |
| `PDFSealStudio/Assets.xcassets/…` | 新增 | 应用图标与强调色资源目录 |
| `PDFSealStudioTests/PDFSealStudioTests.swift` | 新增 | 单元测试源码：页范围规划、骑缝章分块与首尾覆盖、种子可复现。注：当前工程的 CI 只构建主 App，测试 target 尚未接入 pbxproj；如需在 Xcode 内跑测试，把该文件加入一个 XCTest target 即可 |
| `.github/workflows/build.yml` | 新增 | GitHub Actions：在 `xcode-27` arm64 runner 编译、打包未签名 DMG、上传产物 |
| `.gitignore` | 新增 | 排除构建产物与用户态文件 |
| `README.md` | 新增 | 本说明，含逐文件清单与原因 |

## 构建

### 云端（GitHub Actions）

推送到 `main` 即自动触发。完成后在 Actions 运行页的 Artifacts 下载 `PDFSealStudio-unsigned`。
首次打开：`右键 DMG 中的 App → 打开 → 打开`（macOS Gatekeeper 对未签名应用的提示）。

### 本地（需要 Mac + Xcode 27.2）

```bash
xcodebuild -project PDFSealStudio.xcodeproj -scheme PDFSealStudio \
  -configuration Release -derivedDataPath build \
  CODE_SIGN_IDENTITY="-" CODE_SIGNING_ALLOWED=NO clean build
```

## 已知约束

- **无 Apple Developer 账号**：CI 不签名、不公证。如需分发给他人，需补 Developer ID 证书 + 应用专用密码，把 workflow 改成签名+公证流程。
- **Xcode 27.2**：本地构建需 macOS Tahoe 26.6+。CI 的 `xcode-27` runner 预装 Xcode 27 系列，但实际小版本会随镜像浮动（已观察到 27.0 / 27.1，目录名形如 `Xcode_27.0.0.app`）。workflow 会自动选取已安装的最高 27.x 版本并在日志打印实际版本。本项目只用到 SwiftUI / PDFKit / CoreImage 的稳定 API，27.x 各小版本构建结果无差异；已在 runner 上实测 **BUILD SUCCEEDED** 并产出未签名 DMG。27.2 有个已知问题：macOS SDK 会误报 27.1 为有效 deployment target，本工程显式写 `MACOSX_DEPLOYMENT_TARGET = 27.0` 规避。
- **骑缝章**：规范依据是行业惯例（跨页连续、首尾有章迹、距边 0.5–1cm、超长文档分多组），不是强制国标；`每组页数` 可调，默认 10。

## 参考

- [Adding Custom Graphics to a PDF — Apple](https://developer.apple.com/documentation/pdfkit/adding-custom-graphics-to-a-pdf)
- [Custom Graphics — Apple](https://developer.apple.com/documentation/pdfkit/custom-graphics)
- [Processing an Image Using Built-in Filters — Apple](https://developer.apple.com/documentation/coreimage/processing-an-image-using-built-in-filters)
- [Xcode 27.2 Release Notes — Apple](https://developer.apple.com/documentation/xcode-release-notes/xcode-27_2-release-notes)
- [Xcode 27 runner image — GitHub Changelog](https://blog.github.com/changelog/2026-09-10-xcode-27-runner-image-now-runs-on-macos-27/)
- [骑缝章 — 百度百科](https://baike.baidu.com/item/%E9%AA%91%E7%BC%9D%E7%AB%A0/5496039)
