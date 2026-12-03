# PDFSeal 1.0 — Feature Overview
# PDF盖章 1.0 — 功能总览

macOS 27 · Apple 芯片

---

## Sealing / 电子盖章

| Feature / 功能 | 说明 |
| --- | --- |
| All pages / 所有页面 | 一次为整份文档盖章 |
| First page / 首页 | 只盖第一页 |
| Custom pages / 自选页 | 逗号分隔输入页码，越界页自动忽略 |
| Cross-page seal / 骑缝章 | 一枚章横向切分跨页分布，沿装订边贯通全篇 |

## Per-Page Layout / 逐页版面

| Feature / 功能 | 说明 |
| --- | --- |
| Four presets / 四种预设 | A4 / A3 / Letter / 保持原尺寸 |
| Per-page assignment / 逐页指定 | 每一页可独立设版面 |
| Batch apply / 批量应用 | 全选后统一修改，或取消全选 |
| Step-wise undo / 逐步撤销 | 逐次回退版面修改，保留 50 步历史 |

## Physical Seal Size / 印章物理尺寸

| Feature / 功能 | 说明 |
| --- | --- |
| Millimetre-based / 按毫米设定 | 章在纸上的直径以毫米计，默认 40 mm |
| Size invariant / 尺寸恒定 | 换算固定为 72 pt = 25.4 mm，换 A4 / A3 纸上大小不变 |
| Quick presets / 快捷值 | 30 / 40 / 42 / 50 mm 一键切换 |

## Cross-Page Seal Rules / 骑缝章规则

| Rule / 规则 | 说明 |
| --- | --- |
| Edge-flush / 贴边 | 完全贴装订边，内边距为 0 |
| Uneven slices / 切片不均 | 切片宽度不均匀，合计等于整章宽，可拼回整圆 |
| Frozen plan / 切片冻结 | 导入印章时生成一次并固定 |
| Rebuild triggers / 重建时机 | 载入 PDF、改页数范围、改重叠占比、点「重置切片」 |
| Independent seed / 独立种子 | 每一枚完整章固定一个随机种子 |
| Random span / 页数随机 | 每枚章页数在范围内随机取，默认 8–12 页 |
| Overlap at seams / 交界重叠 | 相邻两章在交界页同时出现，重叠页数取较小页数的 20%–50% 向上取整 |
| No jitter / 不做抖动 | 骑缝章不提供位置与角度抖动 |

## Realism Jitter / 真实感微调

| Parameter / 参数 | 说明 |
| --- | --- |
| 位置抖动 | 单位 pt |
| 角度抖动 | 单位度 |
| 深浅抖动 | 0–1 |
| 颜色抖动 | 0–1 |
| 章纹磨损 | 0–1 |
| 随机种子 | 0 = 每次随机，固定值可复现 |

## Aging / 做旧（扫描质感）

| Parameter / 参数 | 说明 |
| --- | --- |
| 泛黄 | 0–1 |
| 噪点 | 0–1 |
| 失焦 | pt |
| 暗角 | 0–1 |
| 去饱和 | 0–1 |

做旧作用于盖章合成后的整页位图，已盖的章一并呈现扫描质感。

## Preview / 预览

| Feature / 功能 | 说明 |
| --- | --- |
| Thumbnail sidebar / 缩略图栏 | 左侧页面缩略图，可滚动 |
| Current page / 当前页 | 右侧大幅预览 |
| Live aging / 做旧实时预览 | 泛黄、失焦、暗角、去饱和随参数变化 |
| Drag to position / 拖动定位 | 普通章自由拖动；骑缝章仅纵向拖动，横向固定贴边 |

## Settings / 设置

| Feature / 功能 | 说明 |
| --- | --- |
| Dedicated window / 独立窗口 | App 菜单 ⌘, 打开 |
| Three panes / 三页 | 通用 / 印章 / 做旧 |
| Auto-save / 自动保存 | 参数变更后自动落盘 |
| Persistence / 沿用 | 下次启动恢复上次设置 |
| Reset / 重置 | 一键恢复出厂默认 |

## System Requirements / 系统要求

| Item / 项 | 值 |
| --- | --- |
| 最低系统 | macOS 27.0 |
| 架构 | arm64（Apple 芯片） |
| 签名 | 无，产出未签名 DMG，首次打开需右键→打开 |
| 依赖 | 无第三方库 |
