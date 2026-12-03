import AppKit
import CoreGraphics
import CoreImage

/// 把用户提供的章 PNG 渲染成"每次略有不同"的图像。
/// 随机来源：位置、角度、颜色、透明度、章纹路磨损。
/// 全部由种子驱动，固定 seed 可复现。
enum SealRenderer {

    struct Variation {
        var angle: CGFloat       // 度
        var alpha: CGFloat
        var hueShift: CGFloat
        var saturation: CGFloat
        var wearMask: CGImage?
    }

    /// 可复现的伪随机数发生器（SplitMix64）
    struct RNG {
        private var state: UInt64
        init(seed: UInt64) { state = seed == 0 ? UInt64.random(in: 1...UInt64.max) : seed }
        mutating func next() -> UInt64 {
            state = state &+ 0x9E3779B97F4A7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
            z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
            return z ^ (z >> 31)
        }
        mutating func next(_ range: ClosedRange<Double>) -> CGFloat {
            let u = Double(next() >> 11) / Double(1 << 53)   // [0,1)
            return CGFloat(range.lowerBound + u * (range.upperBound - range.lowerBound))
        }
    }

    /// 依据配置生成一次盖章的变化参数
    static func makeVariation(config: SealConfig, rng: inout RNG, targetSize: CGSize) -> Variation {
        let angle = rng.next(-Double(config.jitterAngle)...Double(config.jitterAngle))
        let alpha = max(0.15, min(1, 0.92 + rng.next(-Double(config.jitterAlpha)...Double(config.jitterAlpha))))
        let hue = rng.next(-Double(config.jitterColor)...Double(config.jitterColor)) / 6.0
        let sat = 1 + rng.next(-Double(config.jitterColor)...Double(config.jitterColor))
        let wear = config.textureStrength > 0
            ? makeWearMask(size: targetSize, strength: config.textureStrength, rng: &rng)
            : nil
        return Variation(angle: angle, alpha: alpha, hueShift: hue, saturation: sat, wearMask: wear)
    }

    /// 生成磨损遮罩：透明底 + 稀疏的不透明斑点。
    ///
    /// 这张图会被 `destinationOut` 使用，而 destinationOut 按**遮罩的 alpha** 擦除：
    /// 遮罩 alpha 为 1 的地方擦掉目标，为 0 的地方保留。
    /// 因此底必须是全透明（alpha 0），只有想擦掉的斑点才画上不透明像素。
    /// 早期版本把底填成不透明白，结果整枚章被擦成空白。
    private static func makeWearMask(size: CGSize, strength: CGFloat, rng: inout RNG) -> CGImage? {
        let w = max(1, Int(size.width))
        let h = max(1, Int(size.height))
        let cs = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8,
                                  bytesPerRow: 0, space: cs,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }

        // 全透明底：不擦任何东西
        ctx.clear(CGRect(x: 0, y: 0, width: w, height: h))

        // 只画需要擦掉的斑点，面积占比随 strength 增长，但有上限
        let area = CGFloat(w * h)
        let coverage = min(0.35, 0.10 * strength)   // 最多擦掉 35% 的章面
        let spotArea = CGFloat.pi * pow(CGFloat(1.6), 2)
        let count = max(1, Int(area * coverage / spotArea))

        ctx.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 0.85))
        for _ in 0..<count {
            let x = CGFloat(rng.next(0...Double(w)))
            let y = CGFloat(rng.next(0...Double(h)))
            let r = CGFloat(rng.next(0.6...2.4))
            ctx.fillEllipse(in: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2))
        }
        return ctx.makeImage()
    }

    /// 将章图按变化参数绘制到指定 CGContext 的矩形中。
    /// - parameter image: 用户选择的章 PNG
    /// - parameter rect: 目标位置（已含位置抖动）
    /// - parameter variation: 本次变化参数
    static func draw(seal image: CGImage, in context: CGContext, rect: CGRect, variation: Variation) {
        context.saveGState()
        defer { context.restoreGState() }

        // 以矩形中心为轴旋转
        let center = CGPoint(x: rect.midX, y: rect.midY)
        context.translateBy(x: center.x, y: center.y)
        context.rotate(by: variation.angle * .pi / 180)
        context.translateBy(x: -center.x, y: -center.y)

        context.setAlpha(variation.alpha)
        context.interpolationQuality = .high

        // 先在离屏位图上把「变色 + 磨损」合成好，再一次性画到页面。
        // 不能直接在页面 context 上用 destinationOut——那样会把章下面的
        // 原 PDF 内容一起擦掉。
        let prepared = prepare(image, variation: variation)
        context.draw(prepared, in: rect)
    }

    /// 生成带颜色变化与磨损的最终章图（离屏）
    private static func prepare(_ image: CGImage, variation: Variation) -> CGImage {
        let tinted = tint(image, hue: variation.hueShift, saturation: variation.saturation) ?? image
        guard let mask = variation.wearMask else { return tinted }
        let w = tinted.width, h = tinted.height
        let cs = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8,
                                  bytesPerRow: 0, space: cs,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return tinted }
        ctx.draw(tinted, in: CGRect(x: 0, y: 0, width: w, height: h))
        ctx.saveGState()
        ctx.setBlendMode(.destinationOut)
        ctx.draw(mask, in: CGRect(x: 0, y: 0, width: w, height: h))
        ctx.restoreGState()
        return ctx.makeImage() ?? tinted
    }

    private static func tint(_ image: CGImage, hue: CGFloat, saturation: CGFloat) -> CGImage? {
        guard hue != 0 || saturation != 1 else { return nil }
        let ci = CIImage(cgImage: image)
        var out: CIImage? = ci
        if abs(saturation - 1) > 0.0001 {
            let filter = CIFilter(name: "CIColorControls")
            filter?.setValue(ci, forKey: kCIInputImageKey)
            filter?.setValue(saturation, forKey: kCIInputSaturationKey)
            out = filter?.outputImage
        }
        if abs(hue) > 0.0001 {
            let hueFilter = CIFilter(name: "CIHueAdjust")
            hueFilter?.setValue(out, forKey: kCIInputImageKey)
            hueFilter?.setValue(hue, forKey: kCIInputAngleKey)
            out = hueFilter?.outputImage
        }
        guard let result = out else { return nil }
        let context = CIContext()
        return context.createCGImage(result, from: result.extent)
    }
}
