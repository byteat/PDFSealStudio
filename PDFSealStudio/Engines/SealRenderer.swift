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

    /// 生成磨损遮罩：稀疏的半透明斑点，模拟印泥不均 / 章纹深浅
    private static func makeWearMask(size: CGSize, strength: CGFloat, rng: inout RNG) -> CGImage? {
        let w = max(1, Int(size.width))
        let h = max(1, Int(size.height))
        let cs = CGColorSpaceCreateDeviceGray()
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8,
                                  bytesPerRow: 0, space: cs, bitmapInfo: 0) else { return nil }
        ctx.setFillColor(gray: 1, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        // 随机擦除一些小点（越擦越透）
        let count = Int(CGFloat(w * h) * 0.0006 * strength * 10)
        ctx.setFillColor(gray: 0, alpha: 0.35 * strength)
        for _ in 0..<max(1, count) {
            let x = CGFloat(rng.next(0...Double(w)))
            let y = CGFloat(rng.next(0...Double(h)))
            let r = CGFloat(rng.next(0.5...3.0))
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
