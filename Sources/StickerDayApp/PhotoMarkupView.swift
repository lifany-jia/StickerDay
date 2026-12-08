#if os(iOS)
import SwiftUI
import UIKit

struct PhotoMarkupView: View {
    let photo: UIImage
    let cancel: () -> Void
    let proceed: (Data?) -> Void

    private enum Tool { case pen, text, crop, mosaic }
    private enum Mark {
        case ink(UIColor), erase, mosaic(Int), text(String)
    }
    private struct Stroke {
        var points: [CGPoint]
        let width: CGFloat
        let mark: Mark

        var shape: CGPath {
            let path = CGMutablePath()
            guard let first = points.first else { return path }
            path.addEllipse(in: CGRect(x: first.x - width / 2, y: first.y - width / 2, width: width, height: width))
            if points.count > 1 {
                let line = CGMutablePath()
                line.addLines(between: points)
                path.addPath(line.copy(strokingWithWidth: width, lineCap: .round, lineJoin: .round, miterLimit: 1))
            }
            return path
        }
    }

    // Marks stay in original photo coordinates. The crop is in rotated canvas coordinates.
    private struct Draft {
        var strokes: [Stroke] = []
        var quarterTurns = 0
        var tilt = 0.0
        var crop: CGRect?
    }

    @State private var tool: Tool?
    @State private var erasing = false
    @State private var rotating = false
    @State private var mosaic = 1
    @State private var penWidth = 5.0
    @State private var eraserWidth = 24.0
    @State private var mosaicWidth = 30.0
    @State private var color = Color.red
    @State private var draft = Draft()
    @State private var undo: [Draft] = []
    @State private var redo: [Draft] = []
    @State private var current: Stroke?
    @State private var liveCrop: CGRect?
    @State private var tiltStart: Draft?
    @State private var textPoint = CGPoint.zero
    @State private var textSize: CGFloat = 24
    @State private var caption = ""
    @State private var enteringText = false
    @State private var failed = false
    @State private var textures: [UIImage] = []

    private var original: CGRect { CGRect(origin: .zero, size: photo.size) }
    private var rotation: CGAffineTransform {
        CGAffineTransform(rotationAngle: (Double(draft.quarterTurns * 90) + draft.tilt) * .pi / 180)
    }
    private var rotated: CGRect {
        let box = original.applying(rotation)
        return CGRect(origin: .zero, size: box.size)
    }
    private var transform: CGAffineTransform {
        let box = original.applying(rotation)
        return rotation.concatenating(CGAffineTransform(translationX: -box.minX, y: -box.minY))
    }
    private var visible: CGRect { tool == .crop ? rotated : (draft.crop ?? rotated) }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button("取消", action: cancel).frame(minHeight: 44)
                Spacer()
                control("arrow.uturn.backward", "撤销") {
                    if let last = undo.popLast() { redo.append(draft); draft = last }
                }.disabled(undo.isEmpty)
                control("arrow.uturn.forward", "重做") {
                    if let last = redo.popLast() { undo.append(draft); draft = last }
                }.disabled(redo.isEmpty)
            }
            .padding(.horizontal, 16)
            canvas
            sliders
            HStack(spacing: 4) {
                toolbar
                Spacer(minLength: 0)
                control("arrow.right", "下一步", action: finish)
                    .background(Color(red: 0, green: 0.58, blue: 0.36), in: Circle())
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
        }
        .background(Color.black.ignoresSafeArea())
        .foregroundStyle(.white)
        .preferredColorScheme(.dark)
        .buttonStyle(.plain)
        .alert("添加文字", isPresented: $enteringText) {
            TextField("文字", text: $caption)
            Button("取消", role: .cancel) {}
            Button("添加") {
                guard !caption.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
                checkpoint()
                draft.strokes.append(Stroke(points: [textPoint], width: textSize, mark: .text(caption)))
            }
        }
        .alert("无法生成编辑后的照片", isPresented: $failed) { Button("好") {} }
    }

    @ViewBuilder private var toolbar: some View {
        if tool == nil || tool == .pen {
            control("pencil.tip", "画笔", selected: tool == .pen && !erasing) {
                if tool == .pen && erasing { erasing = false }
                else { toggle(.pen); erasing = false }
            }
        }
        if tool == .pen {
            control("eraser", "橡皮", selected: erasing) { erasing.toggle() }
            ColorPicker("画笔颜色", selection: $color, supportsOpacity: false).labelsHidden()
                .onChange(of: color) { erasing = false }
        }
        if tool == nil || tool == .text {
            control("textformat", "文字", selected: tool == .text) { toggle(.text) }
            if tool == .text { Text("轻点照片添加文字").font(.caption) }
        }
        if tool == nil || tool == .crop {
            control("crop", "裁剪", selected: tool == .crop) { toggle(.crop) }
            if tool == .crop {
                control("rotate.right", "顺时针旋转90度", selected: rotating) {
                    checkpoint()
                    if let crop = draft.crop {
                        draft.crop = CGRect(x: rotated.height - crop.maxY, y: crop.minX,
                                            width: crop.height, height: crop.width)
                    }
                    draft.quarterTurns = (draft.quarterTurns + 1) % 4
                    rotating = true
                }
            }
        }
        if tool == nil || tool == .mosaic {
            control("checkerboard.rectangle", "马赛克", selected: tool == .mosaic) {
                if textures.isEmpty { textures = [8, 18, 36].map(texture) }
                toggle(.mosaic)
            }
            if tool == .mosaic {
                ForEach(0..<3) { index in
                    control(["square.grid.4x3.fill", "square.grid.3x3.fill", "square.grid.2x2.fill"][index],
                            ["细格马赛克", "中格马赛克", "粗格马赛克"][index],
                            selected: mosaic == index) { mosaic = index }
                }
            }
        }
    }

    @ViewBuilder private var sliders: some View {
        if tool == .pen || tool == .mosaic {
            let width = tool == .mosaic ? $mosaicWidth : (erasing ? $eraserWidth : $penWidth)
            HStack {
                Image(systemName: "circle.fill").font(.system(size: 5))
                Slider(value: width, in: 2...64).accessibilityLabel("笔刷粗细")
                Image(systemName: "circle.fill").font(.system(size: 16))
            }.padding(.horizontal)
        } else if tool == .crop && rotating {
            HStack {
                Slider(value: Binding(get: { draft.tilt }, set: { angle in
                    if tiltStart == nil { tiltStart = draft }
                    let start = tiltStart
                    let oldSize = rotated.size
                    let oldCrop = draft.crop
                    draft.tilt = angle
                    if let oldCrop {
                        draft.crop = oldCrop.applying(CGAffineTransform(scaleX: rotated.width / oldSize.width,
                                                                       y: rotated.height / oldSize.height))
                    }
                    if draft.tilt == start?.tilt { draft.crop = start?.crop }
                }), in: -45...45, step: 1, onEditingChanged: { editing in
                    if !editing, let start = tiltStart {
                        if start.tilt != draft.tilt { undo.append(start); redo.removeAll() }
                        tiltStart = nil
                    }
                }).accessibilityLabel("旋转角度")
                Text("\(Int(draft.tilt))°").monospacedDigit().frame(width: 42)
            }.padding(.horizontal)
        }
    }

    private func toggle(_ next: Tool) {
        tool = tool == next ? nil : next
        rotating = false
    }

    private func control(_ symbol: String, _ label: String, selected: Bool = false,
                         action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.title2).frame(width: 44, height: 44)
                .foregroundStyle(selected ? Color.green : .white)
        }
        .accessibilityLabel(label)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var canvas: some View {
        GeometryReader { proxy in
            let region = visible
            let scale = min(proxy.size.width / region.width, proxy.size.height / region.height)
            Canvas { graphics, _ in
                graphics.withCGContext { ctx in
                    ctx.scaleBy(x: scale, y: scale)
                    ctx.translateBy(x: -region.minX, y: -region.minY)
                    paint(ctx)
                    if tool == .crop { drawFrame(ctx, scale: scale) }
                }
            }
            .frame(width: region.width * scale, height: region.height * scale)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                let start = convert(drag.startLocation, region, scale)
                let point = convert(drag.location, region, scale)
                if tool == .crop {
                    liveCrop = resize(from: start, to: point, scale: scale)
                } else if tool == .pen || tool == .mosaic {
                    let pixel = point.applying(transform.inverted())
                    if current == nil {
                        guard original.contains(pixel) else { return }
                        let width = tool == .mosaic ? mosaicWidth : (erasing ? eraserWidth : penWidth)
                        let mark: Mark = tool == .mosaic ? .mosaic(mosaic) : (erasing ? .erase : .ink(UIColor(color)))
                        current = Stroke(points: [], width: width / scale, mark: mark)
                    }
                    current?.points.append(pixel)
                }
            }.onEnded { drag in
                if let current {
                    checkpoint()
                    draft.strokes.append(current)
                } else if let liveCrop, liveCrop != (draft.crop ?? rotated) {
                    checkpoint()
                    draft.crop = liveCrop
                } else if tool == .text {
                    textPoint = convert(drag.location, region, scale).applying(transform.inverted())
                    if original.contains(textPoint) {
                        textSize = 24 / scale
                        caption = ""
                        enteringText = true
                    }
                }
                current = nil
                liveCrop = nil
            })
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func convert(_ point: CGPoint, _ region: CGRect, _ scale: CGFloat) -> CGPoint {
        CGPoint(x: region.minX + point.x / scale, y: region.minY + point.y / scale)
    }

    private func resize(from start: CGPoint, to end: CGPoint, scale: CGFloat) -> CGRect? {
        let rect = draft.crop ?? rotated
        let hit = 22 / scale
        guard rect.insetBy(dx: -hit, dy: -hit).contains(start) else { return nil }
        var left = rect.minX, right = rect.maxX, top = rect.minY, bottom = rect.maxY
        let dx = end.x - start.x, dy = end.y - start.y
        let minW = min(44 / scale, rect.width), minH = min(44 / scale, rect.height)
        if abs(start.x - left) <= hit && start.x < rect.midX {
            left = min(right - minW, max(0, left + dx))
        } else if abs(start.x - right) <= hit {
            right = max(left + minW, min(rotated.width, right + dx))
        }
        if abs(start.y - top) <= hit && start.y < rect.midY {
            top = min(bottom - minH, max(0, top + dy))
        } else if abs(start.y - bottom) <= hit {
            bottom = max(top + minH, min(rotated.height, bottom + dy))
        }
        return CGRect(x: left, y: top, width: right - left, height: bottom - top)
    }

    private func drawFrame(_ ctx: CGContext, scale: CGFloat) {
        let rect = liveCrop ?? draft.crop ?? rotated
        ctx.addRect(rotated)
        ctx.addRect(rect)
        ctx.setFillColor(UIColor.black.withAlphaComponent(0.55).cgColor)
        ctx.fillPath(using: .evenOdd)
        ctx.setStrokeColor(UIColor.white.cgColor)
        ctx.stroke(rect.insetBy(dx: 0.5 / scale, dy: 0.5 / scale), width: 1 / scale)
        let length = min(14 / scale, min(rect.width, rect.height) / 3)
        for x in [rect.minX, rect.maxX] {
            for y in [rect.minY, rect.maxY] {
                ctx.move(to: CGPoint(x: x + (x == rect.minX ? length : -length), y: y))
                ctx.addLine(to: CGPoint(x: x, y: y))
                ctx.addLine(to: CGPoint(x: x, y: y + (y == rect.minY ? length : -length)))
            }
        }
        ctx.setLineWidth(5 / scale)
        ctx.strokePath()
    }

    private func texture(block: Int) -> UIImage {
        let size = CGSize(width: max(1, round(photo.size.width / CGFloat(block))),
                          height: max(1, round(photo.size.height / CGFloat(block))))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            photo.draw(in: CGRect(origin: .zero, size: size))
        }
    }

    // Erase only inside the ink layer. Mosaic and text stay on separate layers.
    private func paint(_ ctx: CGContext) {
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.concatenate(transform)
        ctx.clip(to: original)
        UIGraphicsPushContext(ctx)
        defer { UIGraphicsPopContext() }
        photo.draw(in: original)
        let strokes = draft.strokes + (current.map { [$0] } ?? [])
        for stroke in strokes {
            guard case let .mosaic(index) = stroke.mark, textures.indices.contains(index) else { continue }
            ctx.saveGState()
            ctx.addPath(stroke.shape)
            ctx.clip()
            ctx.interpolationQuality = .none
            textures[index].draw(in: original)
            ctx.restoreGState()
        }
        ctx.beginTransparencyLayer(auxiliaryInfo: nil)
        for stroke in strokes {
            switch stroke.mark {
            case .ink(let color):
                ctx.setBlendMode(.normal)
                ctx.setFillColor(color.cgColor)
            case .erase:
                ctx.setBlendMode(.clear)
            default: continue
            }
            ctx.addPath(stroke.shape)
            ctx.fillPath()
        }
        ctx.endTransparencyLayer()
        for stroke in strokes {
            guard case let .text(text) = stroke.mark, let point = stroke.points.first else { continue }
            let font = UIFont.boldSystemFont(ofSize: stroke.width)
            (text as NSString).draw(at: point, withAttributes: [.font: font, .foregroundColor: UIColor.white,
                                                                 .strokeColor: UIColor.black, .strokeWidth: -2])
        }
    }

    private func checkpoint() {
        undo.append(draft)
        redo.removeAll()
    }

    private func finish() {
        guard draft.crop != nil || draft.tilt != 0 || draft.quarterTurns != 0 || !draft.strokes.isEmpty else {
            proceed(nil)
            return
        }
        let rect = draft.crop ?? rotated
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: rect.size, format: format).image { renderer in
            renderer.cgContext.translateBy(x: -rect.minX, y: -rect.minY)
            paint(renderer.cgContext)
        }
        guard let data = image.pngData() else { failed = true; return }
        proceed(data)
    }
}
#endif
