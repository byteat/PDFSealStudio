import Foundation
import CoreGraphics

/// 设置的持久化。
///
/// 用 UserDefaults 保存，键名集中在这里，避免散落各处。
/// 保存哪些：印章参数、做旧参数、版面预设、骑缝章页数范围。
/// 不保存：文档路径、印章路径、当前预览页（这些属于一次会话，重启后重新来过更自然）。
enum SettingsStore {

    private static let prefix = "PDFSeal."

    private enum Key {
        static let sealConfig = prefix + "sealConfig"
        static let aging = prefix + "aging"
        static let pagePreset = prefix + "pagePreset"
    }

    // MARK: - 读

    /// 读取上次保存的参数；没有保存过则返回 nil（调用方用默认值）
    static func loadSealConfig() -> SealConfig? {
        guard let dict = UserDefaults.standard.dictionary(forKey: Key.sealConfig) else { return nil }
        return sealConfig(from: dict)
    }

    static func loadAging() -> AgingConfig? {
        guard let dict = UserDefaults.standard.dictionary(forKey: Key.aging) else { return nil }
        return agingConfig(from: dict)
    }

    static func loadPagePreset() -> PageSizePreset? {
        guard let raw = UserDefaults.standard.string(forKey: Key.pagePreset) else { return nil }
        return PageSizePreset(rawValue: raw)
    }

    // MARK: - 写

    static func saveSealConfig(_ config: SealConfig) {
        UserDefaults.standard.set(dictionary(from: config), forKey: Key.sealConfig)
    }

    static func saveAging(_ aging: AgingConfig) {
        UserDefaults.standard.set(dictionary(from: aging), forKey: Key.aging)
    }

    static func savePagePreset(_ preset: PageSizePreset) {
        UserDefaults.standard.set(preset.rawValue, forKey: Key.pagePreset)
    }

    /// 清空所有保存的设置，回到默认值
    static func resetAll() {
        let defaults = UserDefaults.standard
        defaults.removeObject(forKey: Key.sealConfig)
        defaults.removeObject(forKey: Key.aging)
        defaults.removeObject(forKey: Key.pagePreset)
    }

    // MARK: - 序列化
    //
    // 手写字典而不是 Codable：这些结构里的 CGFloat / CGPoint / UInt64
    // 直接交给 plist 会更稳，也便于排查（回读时逐项做缺省兜底）。

    private static func dictionary(from c: SealConfig) -> [String: Any] {
        [
            "scope": c.scope.rawValue,
            "baseX": Double(c.basePosition.x),
            "baseY": Double(c.basePosition.y),
            "sealDiameterMM": Double(c.sealDiameterMM),
            "customPages": c.customPages,
            "bindingEdge": c.bindingEdge.rawValue,
            "seamPagesRangeLower": c.seamPagesRangeLower,
            "seamPagesRangeUpper": c.seamPagesRangeUpper,
            "seamRowCount": c.seamRowCount,
            "seamOverlapRatioLower": c.seamOverlapRatioLower,
            "seamOverlapRatioUpper": c.seamOverlapRatioUpper,
            "jitterPosition": Double(c.jitterPosition),
            "jitterAngle": Double(c.jitterAngle),
            "jitterAlpha": Double(c.jitterAlpha),
            "jitterColor": Double(c.jitterColor),
            "textureStrength": Double(c.textureStrength),
            // UInt64 超出 Int 范围，存成字符串最保险
            "seed": String(c.seed),
        ]
    }

    private static func sealConfig(from d: [String: Any]) -> SealConfig {
        var c = SealConfig()
        if let raw = d["scope"] as? String, let v = PageScope(rawValue: raw) { c.scope = v }
        if let v = d["baseX"] as? Double { c.basePosition.x = CGFloat(v) }
        if let v = d["baseY"] as? Double { c.basePosition.y = CGFloat(v) }
        if let v = d["sealDiameterMM"] as? Double { c.sealDiameterMM = CGFloat(v) }
        if let v = d["customPages"] as? [Int] { c.customPages = v }
        if let raw = d["bindingEdge"] as? String, let v = BindingEdge(rawValue: raw) { c.bindingEdge = v }
        if let v = d["seamPagesRangeLower"] as? Int { c.seamPagesRangeLower = v }
        if let v = d["seamPagesRangeUpper"] as? Int { c.seamPagesRangeUpper = v }
        if let v = d["seamRowCount"] as? Int { c.seamRowCount = v }
        if let v = d["seamOverlapRatioLower"] as? Double { c.seamOverlapRatioLower = v }
        if let v = d["seamOverlapRatioUpper"] as? Double { c.seamOverlapRatioUpper = v }
        if let v = d["jitterPosition"] as? Double { c.jitterPosition = CGFloat(v) }
        if let v = d["jitterAngle"] as? Double { c.jitterAngle = CGFloat(v) }
        if let v = d["jitterAlpha"] as? Double { c.jitterAlpha = CGFloat(v) }
        if let v = d["jitterColor"] as? Double { c.jitterColor = CGFloat(v) }
        if let v = d["textureStrength"] as? Double { c.textureStrength = CGFloat(v) }
        if let s = d["seed"] as? String, let v = UInt64(s) { c.seed = v }
        return c
    }

    private static func dictionary(from a: AgingConfig) -> [String: Any] {
        [
            "enabled": a.enabled,
            "sepia": Double(a.sepia),
            "noise": Double(a.noise),
            "blur": Double(a.blur),
            "vignette": Double(a.vignette),
            "desaturate": Double(a.desaturate),
            "scale": Double(a.scale),
            "jpegQuality": Double(a.jpegQuality),
            "texture": Double(a.texture),
        ]
    }

    private static func agingConfig(from d: [String: Any]) -> AgingConfig {
        var a = AgingConfig()
        if let v = d["enabled"] as? Bool { a.enabled = v }
        if let v = d["sepia"] as? Double { a.sepia = CGFloat(v) }
        if let v = d["noise"] as? Double { a.noise = CGFloat(v) }
        if let v = d["blur"] as? Double { a.blur = CGFloat(v) }
        if let v = d["vignette"] as? Double { a.vignette = CGFloat(v) }
        if let v = d["desaturate"] as? Double { a.desaturate = CGFloat(v) }
        if let v = d["scale"] as? Double { a.scale = CGFloat(v) }
        if let v = d["jpegQuality"] as? Double { a.jpegQuality = CGFloat(v) }
        // 旧配置没有 texture 字段，缺省时保留默认值
        if let v = d["texture"] as? Double { a.texture = CGFloat(v) }
        return a
    }
}
