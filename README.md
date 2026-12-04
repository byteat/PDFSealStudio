# PDF盖章（PDFSeal）

macOS 原生应用（Apple 芯片），用于 **PDF 电子盖章**与 **PDF 做旧（扫描质感）**。
AppKit 外壳 + SwiftUI 内容，PDFKit + Core Graphics + Core Image，不依赖第三方库。

## 系统要求

| 项 | 值 |
| --- | --- |
| 运行系统 | macOS 27.0+ |
| 架构 | arm64（Apple 芯片） |
| 构建环境 | Xcode 27.2+ |
| 签名 | 无，CI 产出未签名 DMG |
| 第三方依赖 | 无 |

## 功能

| 功能 | 说明 |
| --- | --- |
| 盖章范围 | 所有页面 / 首页 / 自选页（逗号分隔，越界页自动忽略）/ 骑缝章 |
| 印章定位 | 预览画布直接拖动；或用水平 X、垂直 Y 滑杆与方位预设 |
| 章的实际尺寸 | 按毫米设定（默认 40 mm），换 A4 / A3 时纸上大小不变 |
| 逐页版面 | 每页可设 A4 / A3 / Letter / 保持原尺寸；全选可批量改；可逐步撤销 |
| 真实感微调 | 普通章在位置、角度、深浅、颜色、章纹磨损上做轻微随机变化；种子固定可复现 |
| 扫描做旧 | 泛黄、噪点、失焦、暗角、去饱和；作用于盖章后的整页，章一并呈现扫描质感 |
| 预览 | 左侧页面缩略图栏 + 右侧当前页；做旧与真实感实时可见 |
| 设置 | 独立设置窗口（⌘,），分通用 / 印章 / 做旧三页；改动自动保存，下次沿用 |

## 骑缝章规则

| 规则 | 说明 |
| --- | --- |
| 贴边 | 完全贴装订边，不留内边距；横向位置不可调 |
| 切片 | 每页宽窄不一，但合计等于整章宽，跨页可拼回完整圆 |
| 切片冻结 | 导入印章时生成一次并固定；点击页面或印章不会重算 |
| 每章独立种子 | 每一枚完整章固定一个随机种子，章与章不同 |
| 页数范围 | 每枚章覆盖的页数在设定范围内随机取（默认 8–12 页），由种子决定，可复现 |
| 相邻章重叠 | 交界处若干页同时出现前一章与后一章的切片；重叠页数取两章中较小页数的 20%–50%，向上取整 |
| 多章排布 | 横向贴同一边，故相邻章水平重叠；纵向按章高依次排开，互不重叠 |
| 不做抖动 | 骑缝章不提供位置抖动与角度抖动，否则无法拼回整圆 |

切片方案在以下情况重建：载入 PDF（页数变化）、修改页数范围、修改重叠占比、点「重置切片」。

## 构建

### 云端（GitHub Actions）

推送 `main` 或发起 PR 均会触发。完成后在 Actions 运行页的 Artifacts 下载 `PDFSealStudio-unsigned`。
首次打开：`右键 DMG 中的 App → 打开 → 打开`（Gatekeeper 对未签名应用的提示）。

### 本地

```bash
xcodebuild -project PDFSealStudio.xcodeproj -scheme PDFSealStudio \
  -configuration Release -derivedDataPath build \
  CODE_SIGN_IDENTITY="-" CODE_SIGNING_ALLOWED=NO clean build
```

## 发布

推送 `main` 后由 CI 自动发布，无需手工操作：

| 环节 | 行为 |
| --- | --- |
| 构建 | `xcodebuild` 编译 arm64 未签名产物 |
| 打包 | 动态查找 `.app`，`ditto` 拷贝，生成 `PDFSeal-<版本>.dmg` 并 `hdiutil verify` |
| 上传 | 产物上传为 Actions Artifacts |
| 发布 | 读取 `MARKETING_VERSION` 作为标签，从 `RELEASE_NOTES.md` 提取当前版本一节作为正文，自动创建 release 并附 DMG |

版本号每次 +0.1：改 `project.pbxproj` 中两处 `MARKETING_VERSION`，并递增两处 `CURRENT_PROJECT_VERSION`。

需要手工发布时：

```bash
./scripts/release.sh <dmg路径> <release说明.md>
```

版本说明统一维护在 `RELEASE_NOTES.md`，按版本倒序，1.0 为功能总览，之后各版本记录新增与修复。

release 正文只放当前版本的一节，由 `scripts/release-notes.sh` 从单文件提取：

```bash
./scripts/release-notes.sh 1.4 RELEASE_NOTES.md > release-body.md
```

| 规则 | 说明 |
| --- | --- |
| 单一来源 | 全部版本写在 `RELEASE_NOTES.md`，不拆分文件 |
| release 正文 | 只含当前版本小节，不含历史版本 |
| 内容范围 | 只写应用本身的功能、修复与实测数据；构建、CI、发布流程不写入 |

## 已知约束

| 项 | 说明 |
| --- | --- |
| 未签名 | 无 Apple Developer 账号，CI 不签名不公证 |
| Xcode 小版本 | CI 的 `xcode-27` runner 预装 27.x，实际小版本随镜像浮动；workflow 会自动选最高版本并打印实际值 |
| CI 打包偶发失败 | runner 的 `hdiutil` 偶发 `create failed`，重跑同一份代码即可通过，与代码无关 |
| 测试 target | `PDFSealStudioTests/` 尚未接入 `project.pbxproj`，CI 只构建主 App |
| macOS 部署目标 | 本工程显式写 `MACOSX_DEPLOYMENT_TARGET = 27.0`，规避 SDK 把 27.1 误报为有效目标的问题 |

## 参考

- [Adding Custom Graphics to a PDF — Apple](https://developer.apple.com/documentation/pdfkit/adding-custom-graphics-to-a-pdf)
- [Custom Graphics — Apple](https://developer.apple.com/documentation/pdfkit/custom-graphics)
- [Processing an Image Using Built-in Filters — Apple](https://developer.apple.com/documentation/coreimage/processing-an-image-using-built-in-filters)
- [Xcode 27.2 Release Notes — Apple](https://developer.apple.com/documentation/xcode-release-notes/xcode-27_2-release-notes)
- [Xcode 27 runner image — GitHub Changelog](https://blog.github.com/changelog/2026-09-10-xcode-27-runner-image-now-runs-on-macos-27/)
- [Apple Human Interface Guidelines](https://developer.apple.com/design/human-interface-guidelines/)
