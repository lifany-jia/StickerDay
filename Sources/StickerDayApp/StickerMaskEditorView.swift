#if os(iOS)
import SwiftUI
import UIKit

struct StickerEditSession: Identifiable {
    let id = UUID()
    let base: CGImage
    let draft: StickerEditMask
}

struct StickerMaskEditorView: View {
    let session: StickerEditSession
    let apply: (CGImage?) async throws -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var restore = false
    @State private var diameter = 28.0
    @State private var resetCount = 0
    @State private var processing = false
    @State private var message: String?

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                StickerBrushCanvas(session: session, restore: restore, diameter: diameter, revision: resetCount)
                    .accessibilityLabel("贴纸修整画布")
                    .background(Color.secondary.opacity(0.08))
                    .clipShape(RoundedRectangle(cornerRadius: 16))
                if let message { Text(message).font(.callout).foregroundStyle(.secondary) }
                Picker("笔刷", selection: $restore) {
                    Text("擦除").tag(false)
                    Text("恢复").tag(true)
                }
                .pickerStyle(.segmented)
                HStack {
                    Text("笔刷大小")
                    Slider(value: $diameter, in: 4...72)
                        .accessibilityLabel("笔刷大小")
                }
                Button("重置为自动结果") {
                    session.draft.reset()
                    resetCount += 1
                    message = nil
                }
            }
            .padding()
            .disabled(processing)
            .navigationTitle("手动调整")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }.disabled(processing)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(processing ? "处理中…" : "完成", action: finish).disabled(processing)
                }
            }
        }
        .presentationDetents([.large])
        .interactiveDismissDisabled()
    }

    private func finish() {
        guard !processing else { return }
        processing = true
        Task {
            defer { processing = false }
            do {
                try await apply(session.draft.isAutomatic ? nil : session.draft.snapshot())
                dismiss()
            } catch {
                message = error.localizedDescription
            }
        }
    }
}

private struct StickerBrushCanvas: UIViewRepresentable {
    let session: StickerEditSession
    let restore: Bool
    let diameter: CGFloat
    let revision: Int

    func makeUIView(context: Context) -> BrushSurface {
        BrushSurface(session: session)
    }

    func updateUIView(_ surface: BrushSurface, context: Context) {
        surface.restore = restore
        surface.diameter = diameter
        if surface.revision != revision {
            surface.revision = revision
            surface.setNeedsDisplay()
        }
    }
}

private final class BrushSurface: UIView {
    let session: StickerEditSession
    var restore = false
    var diameter: CGFloat = 28
    var revision = 0
    private var previous: CGPoint?
    private let cursor = CAShapeLayer()

    init(session: StickerEditSession) {
        self.session = session
        super.init(frame: .zero)
        isOpaque = false
        backgroundColor = .clear
        contentMode = .redraw
        cursor.fillColor = UIColor.clear.cgColor
        cursor.strokeColor = UIColor.label.cgColor
        cursor.lineWidth = 1.5
        layer.addSublayer(cursor)
    }

    required init?(coder: NSCoder) { nil }

    private var imageRect: CGRect {
        let width = CGFloat(session.base.width), height = CGFloat(session.base.height)
        let scale = min(bounds.width / width, bounds.height / height)
        let size = CGSize(width: width * scale, height: height * scale)
        return CGRect(origin: CGPoint(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2), size: size)
    }

    override func draw(_ rect: CGRect) {
        let frame = imageRect
        UIImage(cgImage: session.base).draw(in: frame, blendMode: .normal, alpha: 0.18)
        if let mask = try? session.draft.snapshot(), let edited = session.base.masking(mask) {
            UIImage(cgImage: edited).draw(in: frame)
        }
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        if let point = touches.first?.location(in: self) { paint(at: point) }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = touches.first else { return }
        for sample in event?.coalescedTouches(for: touch) ?? [touch] {
            paint(at: sample.location(in: self))
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        if let point = touches.first?.location(in: self), previous != nil { paint(at: point) }
        endStroke()
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) { endStroke() }

    private func endStroke() {
        previous = nil
        cursor.path = nil
    }

    private func paint(at point: CGPoint) {
        let frame = imageRect
        guard frame.contains(point), frame.width > 0 else { endStroke(); return }
        let scale = CGFloat(session.base.width) / frame.width
        func pixel(_ location: CGPoint) -> CGPoint {
            CGPoint(x: (location.x - frame.minX) * scale, y: (location.y - frame.minY) * scale)
        }
        let start = previous ?? point
        session.draft.paint(from: pixel(start), to: pixel(point), diameter: diameter * scale, restore: restore)
        let radius = diameter / 2
        let brush = CGRect(x: point.x - radius, y: point.y - radius, width: diameter, height: diameter)
        cursor.path = UIBezierPath(ovalIn: brush).cgPath
        let dirty = brush.union(brush.offsetBy(dx: start.x - point.x, dy: start.y - point.y))
        setNeedsDisplay(dirty.insetBy(dx: -1, dy: -1))
        previous = point
    }
}
#endif
