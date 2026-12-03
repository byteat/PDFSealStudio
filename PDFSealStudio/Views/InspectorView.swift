import SwiftUI
import AppKit

/// 右侧参数检查器。
/// 分组原则：先「盖什么章、盖哪里」，再「真实感微调」，最后「整页做旧」。
/// 每组内部一律「标签 + 数值读数 + 滑杆」的同一节奏，避免视觉噪音。
struct InspectorView: View {
    @ObservedObject var model: StudioModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DS.Space.m) {
                // 导出进行中禁用整块参数，避免后台进度刷新与用户输入互相打断
                Group {
                sealRow
                scopeCard
                placementCard
                variationCard
                agingCard
                }
                .disabled(model.busy)
                .opacity(model.busy ? 0.55 : 1)
            }
            .padding(DS.Space.m)
        }
        // 不设 idealWidth：输入框内容变长会抬高理想宽度，
        // 触发分栏重新分配，表现为「填随机种子时窗口变动」。
        // 宽度完全交给 NSSplitViewItem 决定。
        .frame(minWidth: 280, maxWidth: .infinity, alignment: .topLeading)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    // MARK: - 印章选取

    private var sealRow: some View {
        Button {
            model.openSeal()
        } label: {
            HStack(spacing: DS.Space.m) {
                sealThumbnail
                VStack(alignment: .leading, spacing: DS.Space.xxs) {
                    Text(model.hasSeal ? "印章已选择" : "选择印章 PNG")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.primary)
                    Text(model.sealURL?.lastPathComponent ?? "透明背景、正方形效果最好")
                        .font(DS.Typography.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer(minLength: 0)
                Image(systemName: "arrow.triangle.2.circlepath")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(DS.Space.s)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(
            RoundedRectangle(cornerRadius: DS.Radius.m, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor).opacity(0.55))
        )
        .overlay(
            RoundedRectangle(cornerRadius: DS.Radius.m, style: .continuous)
                .strokeBorder(DS.hairline.opacity(0.55), lineWidth: 0.5)
        )
        .help("重新选择印章图片")
        .accessibilityLabel(Text(model.hasSeal ? "重新选择印章图片" : "选择印章图片"))
        .accessibilityValue(Text(model.sealURL?.lastPathComponent ?? "未选择"))
    }

    private var sealThumbnail: some View {
        ZStack {
            RoundedRectangle(cornerRadius: DS.Radius.s, style: .continuous)
                .fill(.quaternary.opacity(0.4))
            if let seal = model.sealImage {
                Image(nsImage: seal)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .padding(3)
            } else {
                Image(systemName: "seal")
                    .font(.system(size: 15, weight: .light))
                    .foregroundStyle(.tertiary)
            }
        }
        .frame(width: 38, height: 38)
        .clipShape(RoundedRectangle(cornerRadius: DS.Radius.s, style: .continuous))
    }

    // MARK: - 盖章范围

    private var scopeCard: some View {
        PanelCard(title: "盖章范围", systemImage: "scope") {
            Picker("盖章范围", selection: $model.sealConfig.scope) {
                ForEach(PageScope.allCases) { scope in
                    Text(scope.label).tag(scope)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .controlSize(.small)

            if model.sealConfig.scope == .custom {
                VStack(alignment: .leading, spacing: DS.Space.xs) {
                    Text("页码（逗号分隔）")
                        .font(DS.Typography.caption)
                        .foregroundStyle(.secondary)
                    TextField("1,3,5", text: customPagesBinding)
                        .textFieldStyle(.roundedBorder)
                        .font(DS.Typography.numeric)
                        .controlSize(.small)
                    if !model.sealConfig.customPages.isEmpty {
                        Text(validPagesSummary)
                            .font(DS.Typography.caption)
                            .foregroundStyle(.tertiary)
                    }
                }
                .transition(model.animate(DS.Motion.standard) == nil
                            ? .opacity
                            : .opacity.combined(with: .move(edge: .top)))
            }

            if model.sealConfig.scope == .seam {
                VStack(alignment: .leading, spacing: DS.Space.s) {
                    HStack(spacing: DS.Space.s) {
                        Text("装订边")
                            .font(DS.Typography.caption)
                            .foregroundStyle(.secondary)
                        Spacer(minLength: 0)
                        Picker("装订边", selection: $model.sealConfig.bindingEdge) {
                            ForEach(BindingEdge.allCases) { edge in
                                Text(edge.label).tag(edge)
                            }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .frame(width: 116)
                        .controlSize(.small)
                    }
                    // 每组页数改为范围：每枚章在范围内各自随机取一个页数
                    VStack(alignment: .leading, spacing: DS.Space.xs) {
                        HStack(spacing: DS.Space.xs) {
                            Text("每组页数范围")
                                .font(DS.Typography.caption)
                                .foregroundStyle(.secondary)
                            Spacer(minLength: 0)
                            Text("\(rangeLower) – \(rangeUpper)")
                                .font(DS.Typography.numeric)
                        }
                        HStack(spacing: DS.Space.s) {
                            stepperBox(title: "最少",
                                       value: rangeLower,
                                       canDecrement: rangeLower > 2,
                                       onMinus: { rangeLower -= 1 },
                                       onPlus: { rangeLower += 1 })
                            stepperBox(title: "最多",
                                       value: rangeUpper,
                                       canDecrement: rangeUpper > 2,
                                       onMinus: { rangeUpper -= 1 },
                                       onPlus: { rangeUpper += 1 })
                        }
                        Text("每枚章在该范围内随机取一个页数，章与章覆盖的页数不同。")
                            .font(DS.Typography.caption)
                            .foregroundStyle(.tertiary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .disabled(model.busy)
                    .onChange(of: model.sealConfig.seamPagesRangeLower) { _ in
                        model.rebuildSeamPlan()
                    }
                    .onChange(of: model.sealConfig.seamPagesRangeUpper) { _ in
                        model.rebuildSeamPlan()
                    }

                    // 相邻两枚章重叠占比：决定交界处有几页同时出现两枚章的切片
                    VStack(alignment: .leading, spacing: DS.Space.xs) {
                        HStack(spacing: DS.Space.xs) {
                            Text("相邻章重叠")
                                .font(DS.Typography.caption)
                                .foregroundStyle(.secondary)
                            Spacer(minLength: 0)
                            Text(String(format: "%.0f%% – %.0f%%",
                                        model.sealConfig.seamOverlapRatio.lowerBound * 100,
                                        model.sealConfig.seamOverlapRatio.upperBound * 100))
                                .font(DS.Typography.numeric)
                        }
                        HStack(spacing: DS.Space.s) {
                            stepperBox(title: "下限",
                                       value: Int((model.sealConfig.seamOverlapRatioLower * 100).rounded()),
                                       canDecrement: model.sealConfig.seamOverlapRatioLower > 0,
                                       onMinus: { model.sealConfig.seamOverlapRatioLower = max(0, model.sealConfig.seamOverlapRatioLower - 0.05) },
                                       onPlus: { model.sealConfig.seamOverlapRatioLower = min(model.sealConfig.seamOverlapRatioUpper, model.sealConfig.seamOverlapRatioLower + 0.05) })
                            stepperBox(title: "上限",
                                       value: Int((model.sealConfig.seamOverlapRatioUpper * 100).rounded()),
                                       canDecrement: model.sealConfig.seamOverlapRatioUpper > model.sealConfig.seamOverlapRatioLower,
                                       onMinus: { model.sealConfig.seamOverlapRatioUpper = max(model.sealConfig.seamOverlapRatioLower, model.sealConfig.seamOverlapRatioUpper - 0.05) },
                                       onPlus: { model.sealConfig.seamOverlapRatioUpper = min(0.9, model.sealConfig.seamOverlapRatioUpper + 0.05) })
                        }
                        Text("按两章中较小页数取比例、向上取整；重叠区里的页会同时有两枚章的切片。")
                            .font(DS.Typography.caption)
                            .foregroundStyle(.tertiary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .disabled(model.busy)
                    .onChange(of: model.sealConfig.seamOverlapRatioLower) { _ in
                        model.rebuildSeamPlan()
                    }
                    .onChange(of: model.sealConfig.seamOverlapRatioUpper) { _ in
                        model.rebuildSeamPlan()
                    }

                    if model.pageCount > 0 {
                        HStack(spacing: DS.Space.xs) {
                            Text(seamSummary)
                                .font(DS.Typography.caption)
                                .foregroundStyle(.tertiary)
                            Spacer(minLength: 0)
                            Button {
                                model.rebuildSeamPlan()
                            } label: {
                                Label("重置切片", systemImage: "arrow.counterclockwise")
                                    .font(DS.Typography.caption)
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(.secondary)
                            .help("重新生成骑缝章切片宽度（会让整组章换成另一套切法）")
                        }
                    }
                }
                .transition(model.animate(DS.Motion.standard) == nil
                            ? .opacity
                            : .opacity.combined(with: .move(edge: .top)))
            }
        }
        .dsAnimation(DS.Motion.standard, value: model.sealConfig.scope)
    }

    // MARK: - 位置与尺寸

    private var placementCard: some View {
        PanelCard(title: "位置与尺寸", systemImage: "move.3d") {
            // 章按绝对物理尺寸设定，换版面时纸上大小不变
            LabeledSlider(
                title: "章直径",
                value: Binding(
                    get: { Double(model.sealConfig.sealDiameterMM) },
                    set: { model.sealConfig.sealDiameterMM = CGFloat($0) }
                ),
                range: 20...80,
                decimals: 0,
                unit: " mm"
            )

            HStack(spacing: DS.Space.xs) {
                Text("常用")
                    .font(DS.Typography.caption)
                    .foregroundStyle(.tertiary)
                ForEach([30, 40, 42, 50], id: \.self) { mm in
                    Button("\(mm)") {
                        withAnimation(model.animate(DS.Motion.quick)) {
                            model.sealConfig.sealDiameterMM = CGFloat(mm)
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }
                Spacer(minLength: 0)
            }
            Text("章在纸上的实际大小固定，A4 与 A3 上量出来一样。")
                .font(DS.Typography.caption)
                .foregroundStyle(.tertiary)
                .fixedSize(horizontal: false, vertical: true)

            VStack(alignment: .leading, spacing: DS.Space.xs) {
                HStack {
                    Text("基准位置")
                        .font(DS.Typography.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text(positionSummary)
                        .font(DS.Typography.numeric)
                        .foregroundStyle(.primary)
                }

                if model.sealConfig.scope == .seam {
                    // 骑缝章横坐标固定贴页边，X 无意义，只保留纵向
                    HStack(spacing: DS.Space.xs) {
                        Text("水平 X")
                            .font(DS.Typography.caption)
                            .foregroundStyle(.tertiary)
                        Spacer()
                        Text("贴页边（固定）")
                            .font(DS.Typography.caption)
                            .foregroundStyle(.tertiary)
                    }
                    .help("骑缝章必须盖在装订边上，横坐标不参与调节")
                } else {
                    LabeledSlider(
                        title: "水平 X",
                        value: Binding(
                            get: { Double(model.sealConfig.basePosition.x) * 100 },
                            set: { model.sealConfig.basePosition.x = CGFloat($0) / 100 }
                        ),
                        range: 0...100,
                        unit: "%"
                    )
                }

                LabeledSlider(
                    title: "垂直 Y",
                    value: Binding(
                        get: { Double(model.sealConfig.basePosition.y) * 100 },
                        set: { model.sealConfig.basePosition.y = CGFloat($0) / 100 }
                    ),
                    range: 0...100,
                    unit: "%"
                )
            }

            if model.sealConfig.scope == .seam {
                Text("骑缝章纵向以该 Y 为第一组中心，多组向下按章高依次排开。")
                    .font(DS.Typography.caption)
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                // 左下原点的坐标系：y 越大越靠上
                HStack(spacing: DS.Space.xs) {
                    presetButton("右下", CGPoint(x: 0.78, y: 0.18))
                    presetButton("左下", CGPoint(x: 0.22, y: 0.18))
                    presetButton("居中", CGPoint(x: 0.5, y: 0.5))
                    presetButton("右上", CGPoint(x: 0.78, y: 0.82))
                }

                Text("也可以直接在预览画布上拖动印章")
                    .font(DS.Typography.caption)
                    .foregroundStyle(.tertiary)
            }
        }
    }

    private func presetButton(_ title: String, _ point: CGPoint) -> some View {
        Button(title) {
            withAnimation(model.animate(DS.Motion.gentle)) {
                model.sealConfig.basePosition = point
            }
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .frame(maxWidth: .infinity)
    }

    // MARK: - 真实感

    private var variationCard: some View {
        PanelCard(title: "真实感微调", systemImage: "scribble.variable") {
            if model.sealConfig.scope == .seam {
                // 骑缝章：位置与角度抖会破坏跨页拼接，不提供这两项
                Text("骑缝章不提供位置与角度抖动：跨页切开的一枚章需要严格对齐才能拼回整圆。")
                    .font(DS.Typography.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("每次盖章在位置、角度、深浅、颜色、章纹上做轻微随机变化，仿真实纸张。")
                    .font(DS.Typography.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                LabeledSlider(
                    title: "位置抖动",
                    value: Binding(
                        get: { Double(model.sealConfig.jitterPosition) },
                        set: { model.sealConfig.jitterPosition = CGFloat($0) }
                    ),
                    range: 0...20,
                    decimals: 0,
                    unit: " pt"
                )
                LabeledSlider(
                    title: "角度抖动",
                    value: Binding(
                        get: { Double(model.sealConfig.jitterAngle) },
                        set: { model.sealConfig.jitterAngle = CGFloat($0) }
                    ),
                    range: 0...25,
                    decimals: 0,
                    unit: "°"
                )
            }
            LabeledSlider(
                title: "深浅抖动",
                value: Binding(
                    get: { Double(model.sealConfig.jitterAlpha) * 100 },
                    set: { model.sealConfig.jitterAlpha = CGFloat($0) / 100 }
                ),
                range: 0...30,
                unit: "%"
            )
            LabeledSlider(
                title: "颜色抖动",
                value: Binding(
                    get: { Double(model.sealConfig.jitterColor) * 100 },
                    set: { model.sealConfig.jitterColor = CGFloat($0) / 100 }
                ),
                range: 0...40,
                unit: "%"
            )
            LabeledSlider(
                title: "章纹磨损",
                value: Binding(
                    get: { Double(model.sealConfig.textureStrength) * 100 },
                    set: { model.sealConfig.textureStrength = CGFloat($0) / 100 }
                ),
                range: 0...100,
                unit: "%"
            )

            VStack(alignment: .leading, spacing: DS.Space.xs) {
                HStack(spacing: DS.Space.xs) {
                    Text("随机种子")
                        .font(DS.Typography.caption)
                        .foregroundStyle(.secondary)

                    // 感叹号信息说明：悬停或点击都能看到完整规则
                    SeedInfoButton()

                    Spacer()
                    Text(model.sealConfig.seed == 0 ? "每次随机" : "可复现")
                        .font(DS.Typography.caption)
                        .foregroundStyle(.tertiary)
                }
                TextField("0 = 每次随机", value: $model.sealConfig.seed, format: .number)
                    .textFieldStyle(.roundedBorder)
                    .font(DS.Typography.numeric)
                    .controlSize(.small)
                    .help("取值 0 到 18446744073709551615")
            }

            Button {
                withAnimation(model.animate(DS.Motion.quick)) { model.resetSealAppearance() }
            } label: {
                Label("恢复默认", systemImage: "arrow.counterclockwise")
                    .font(DS.Typography.caption)
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .controlSize(.small)
        }
    }

    // MARK: - 做旧

    private var agingCard: some View {
        PanelCard(title: "扫描做旧", systemImage: "photo.on.rectangle") {
            Toggle(isOn: $model.aging.enabled) {
                Text("启用做旧")
                    .font(.system(size: 12, weight: .medium))
            }
            .toggleStyle(.switch)
            .controlSize(.small)

            if model.aging.enabled {
                VStack(alignment: .leading, spacing: DS.Space.s) {
                    LabeledSlider(
                        title: "泛黄",
                        value: Binding(get: { Double(model.aging.sepia) },
                                       set: { model.aging.sepia = CGFloat($0) }),
                        range: 0...1, decimals: 2
                    )
                    LabeledSlider(
                        title: "噪点",
                        value: Binding(get: { Double(model.aging.noise) },
                                       set: { model.aging.noise = CGFloat($0) }),
                        range: 0...1, decimals: 2
                    )
                    LabeledSlider(
                        title: "失焦",
                        value: Binding(get: { Double(model.aging.blur) },
                                       set: { model.aging.blur = CGFloat($0) }),
                        range: 0...3, decimals: 1
                    )
                    LabeledSlider(
                        title: "暗角",
                        value: Binding(get: { Double(model.aging.vignette) },
                                       set: { model.aging.vignette = CGFloat($0) }),
                        range: 0...1, decimals: 2
                    )
                    LabeledSlider(
                        title: "去饱和",
                        value: Binding(get: { Double(model.aging.desaturate) },
                                       set: { model.aging.desaturate = CGFloat($0) }),
                        range: 0...1, decimals: 2
                    )

                    Button {
                        withAnimation(model.animate(DS.Motion.quick)) { model.resetAging() }
                    } label: {
                        Label("恢复默认", systemImage: "arrow.counterclockwise")
                            .font(DS.Typography.caption)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .controlSize(.small)
                }
                .transition(model.animate(DS.Motion.standard) == nil
                            ? .opacity
                            : .opacity.combined(with: .move(edge: .top)))
            } else {
                Text("做旧作用于盖章合成后的整页，章会一起呈现扫描质感。")
                    .font(DS.Typography.caption)
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .dsAnimation(DS.Motion.standard, value: model.aging.enabled)
    }

    // MARK: - 绑定与摘要

    private var customPagesBinding: Binding<String> {
        Binding(
            get: { model.sealConfig.customPages.map(String.init).joined(separator: ",") },
            set: { text in
                model.sealConfig.customPages = text
                    .split(separator: ",")
                    .compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
            }
        )
    }

    private var validPagesSummary: String {
        guard model.pageCount > 0 else { return "" }
        let valid = model.sealConfig.customPages.filter { $0 >= 1 && $0 <= model.pageCount }
        if valid.isEmpty { return "没有落在 1–\(model.pageCount) 范围内的页码" }
        return "将盖在 \(valid.count) 页：\(valid.map(String.init).joined(separator: "、"))"
    }

    private var rangeLower: Int {
        get { model.sealConfig.seamPagesRange.lowerBound }
        nonmutating set {
            let v = min(max(2, newValue), model.sealConfig.seamPagesRange.upperBound)
            model.sealConfig.seamPagesRangeLower = v
        }
    }

    private var rangeUpper: Int {
        get { model.sealConfig.seamPagesRange.upperBound }
        nonmutating set {
            let v = max(model.sealConfig.seamPagesRange.lowerBound, newValue)
            model.sealConfig.seamPagesRangeUpper = min(100, v)
        }
    }

    /// 单个数值的加减控件
    private func stepperBox(title: String,
                            value: Int,
                            canDecrement: Bool,
                            onMinus: @escaping () -> Void,
                            onPlus: @escaping () -> Void) -> some View {
        HStack(spacing: DS.Space.xxs) {
            Text(title)
                .font(DS.Typography.caption)
                .foregroundStyle(.tertiary)
            Text("\(value)")
                .font(DS.Typography.numeric)
                .frame(minWidth: 20, alignment: .trailing)
            Stepper("", onIncrement: onPlus, onDecrement: onMinus)
                .labelsHidden()
                .controlSize(.mini)
        }
        .padding(.horizontal, DS.Space.xs)
        .padding(.vertical, 2)
        .background(
            RoundedRectangle(cornerRadius: DS.Radius.s, style: .continuous)
                .fill(.quaternary.opacity(0.35))
        )
    }

    private var seamSummary: String {
        let n = model.pageCount
        guard n > 0 else { return "" }
        guard let plan = model.seamPlan else {
            let r = model.sealConfig.seamPagesRange
            return "\(n) 页，每组 \(r.lowerBound)–\(r.upperBound) 页"
        }
        let coexist = (0..<n).filter { plan.stampIndices(forPage: $0).count >= 2 }.count
        if coexist > 0 {
            return "\(n) 页分 \(plan.stampCount) 枚章，其中 \(coexist) 页同时有两枚章切片"
        }
        return "\(n) 页将分成 \(plan.stampCount) 枚章"
    }

    private var positionSummary: String {
        let y = Int(model.sealConfig.basePosition.y * 100)
        if model.sealConfig.scope == .seam {
            return "贴边 · Y \(y)%"
        }
        let x = Int(model.sealConfig.basePosition.x * 100)
        return "X \(x)% · Y \(y)%"
    }
}
