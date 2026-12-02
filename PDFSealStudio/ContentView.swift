import SwiftUI
import PDFKit
import AppKit
import UniformTypeIdentifiers

struct ContentView: View {
    @State private var document: PDFDocument?
    @State private var documentURL: URL?
    @State private var sealImage: NSImage?
    @State private var sealConfig = SealConfig()
    @State private var aging = AgingConfig()
    @State private var pageSize: PageSizePreset = .a4
    @State private var busy = false
    @State private var status = "选择 PDF 和印章图片开始"
    @State private var pageSizes: [(CGFloat, CGFloat)] = []

    var body: some View {
        VStack(spacing: 0) {
            // 顶部工具栏
            HStack {
                Text("PDF 盖章与做旧").font(.headline)
                Spacer()
                Button("打开 PDF") { openPDF() }
                Button("选择印章 PNG") { openSeal() }
            }
            .padding()

            Divider()

            HSplitView {
                // 左侧：设置
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        GroupBox("印章") {
                            if let seal = sealImage {
                                Image(nsImage: seal).resizable().frame(height: 70)
                            } else { Text("未选择").foregroundStyle(.secondary) }
                            LabeledContent("范围") {
                                Picker("", selection: $sealConfig.scope) {
                                    ForEach(PageScope.allCases) { Text($0.label).tag($0) }
                                }.frame(width: 140)
                            }
                            if sealConfig.scope == .custom {
                                TextField("页码，逗号分隔，如 1,3,5", text: $customPagesText)
                                    .textFieldStyle(.roundedBorder)
                            }
                            if sealConfig.scope == .seam {
                                LabeledContent("装订边") {
                                    Picker("", selection: $sealConfig.bindingEdge) {
                                        ForEach(BindingEdge.allCases) { Text($0.label).tag($0) }
                                    }.frame(width: 100)
                                }
                                Stepper("每组页数 \(sealConfig.seamPagesPerStamp)",
                                        value: $sealConfig.seamPagesPerStamp, in: 2...50)
                            }
                            Slider(value: $sealConfig.widthRatio, in: 0.05...0.5) { Text("章宽 \(Int(sealConfig.widthRatio*100))%") }
                            LabeledContent("基准位置") {
                                HStack {
                                    Slider(value: $sealConfig.basePosition.x, in: 0...1) { Text("X") }
                                    Slider(value: $sealConfig.basePosition.y, in: 0...1) { Text("Y") }
                                }
                            }
                        }

                        GroupBox("轻微变化（仿真实纸张）") {
                            Slider(value: $sealConfig.jitterPosition, in: 0...20) { Text("位置抖动 \(Int(sealConfig.jitterPosition))pt") }
                            Slider(value: $sealConfig.jitterAngle, in: 0...25) { Text("角度抖动 \(Int(sealConfig.jitterAngle))°") }
                            Slider(value: $sealConfig.jitterAlpha, in: 0...0.3) { Text("深浅抖动 \(Int(sealConfig.jitterAlpha*100))%") }
                            Slider(value: $sealConfig.jitterColor, in: 0...0.4) { Text("颜色抖动 \(Int(sealConfig.jitterColor*100))%") }
                            Slider(value: $sealConfig.textureStrength, in: 0...1) { Text("章纹磨损 \(Int(sealConfig.textureStrength*100))%") }
                            TextField("随机种子（0=每次随机）", value: $sealConfig.seed, format: .number)
                                .textFieldStyle(.roundedBorder)
                        }

                        GroupBox("页面") {
                            LabeledContent("尺寸") {
                                Picker("", selection: $pageSize) {
                                    ForEach(PageSizePreset.allCases) { Text($0.label).tag($0) }
                                }.frame(width: 140)
                            }
                        }

                        GroupBox("做旧 / 扫描效果") {
                            Toggle("启用做旧", isOn: $aging.enabled)
                            Slider(value: $aging.sepia, in: 0...1) { Text("泛黄 \(Int(aging.sepia*100))%") }
                            Slider(value: $aging.noise, in: 0...1) { Text("噪点 \(Int(aging.noise*100))%") }
                            Slider(value: $aging.blur, in: 0...3) { Text("失焦 \(String(format:"%.1f", aging.blur))") }
                            Slider(value: $aging.vignette, in: 0...1) { Text("暗角 \(Int(aging.vignette*100))%") }
                            Slider(value: $aging.desaturate, in: 0...1) { Text("去色 \(Int(aging.desaturate*100))%") }
                        }

                        Button(action: process) {
                            HStack { Image(systemName: "stamp"); Text("盖章并导出 PDF") }
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(document == nil || sealImage == nil || busy)

                        Text(status).font(.caption).foregroundStyle(.secondary)
                    }
                    .padding()
                    .frame(minWidth: 300)
                }

                // 右侧：预览
                VStack {
                    if let doc = document, let first = doc.page(at: 0) {
                        PDFKitView(document: doc)
                    } else {
                        Text("预览区").foregroundStyle(.secondary)
                    }
                }
                .frame(minWidth: 400)
            }
        }
        .frame(minWidth: 820, minHeight: 600)
    }

    private var customPagesText: Binding<String> {
        Binding(get: { sealConfig.customPages.map(String.init).joined(separator: ",") },
                set: { sealConfig.customPages = $0.split(separator: ",").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) } })
    }

    private func openPDF() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.pdf]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        document = PDFDocument(url: url)
        documentURL = url
        if let d = document {
            pageSizes = (0..<d.pageCount).compactMap { i in
                guard let p = d.page(at: i) else { return nil }
                let b = p.bounds(for: .mediaBox); return (b.width, b.height)
            }
        }
        status = "已载入 \(document?.pageCount ?? 0) 页"
    }

    private func openSeal() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.png]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        sealImage = NSImage(contentsOf: url)
        status = "已选择印章"
    }

    private func process() {
        guard let doc = document, let nsSeal = sealImage,
              let seal = nsSeal.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return }
        busy = true; status = "处理中…"
        DispatchQueue.global(qos: .userInitiated).async {
            let data = PDFProcessor.process(document: doc, seal: seal,
                                            sealConfig: sealConfig, aging: aging,
                                            pageSize: pageSize)
            DispatchQueue.main.async {
                busy = false
                guard let data else { status = "处理失败"; return }
                let panel = NSSavePanel()
                panel.allowedContentTypes = [.pdf]
                panel.nameFieldStringValue = "\(documentURL?.deletingPathExtension().lastPathComponent ?? "output")_盖章.pdf"
                if panel.runModal() == .OK, let url = panel.url {
                    try? data.write(to: url)
                    status = "已导出：\(url.lastPathComponent)"
                } else { status = "已生成，未保存" }
            }
        }
    }
}

struct PDFKitView: NSViewRepresentable {
    let document: PDFDocument
    func makeNSView(context: Context) -> PDFView {
        let v = PDFView()
        v.document = document
        v.autoScales = true
        return v
    }
    func updateNSView(_ v: PDFView, context: Context) { v.document = document }
}
