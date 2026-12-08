import Foundation

/// Row-major labels in the same top-left coordinate system as the displayed photo.
public struct SubjectSelectionMap: Sendable {
    public let width: Int
    public let height: Int
    public let labels: [UInt8]

    public init(width: Int, height: Int, labels: [UInt8]) {
        self.width = width
        self.height = height
        self.labels = labels
    }

    public func instanceID(normalizedX x: Double, normalizedY y: Double) -> Int? {
        guard width > 0, height > 0,
              width <= Int.max / height, labels.count == width * height,
              x.isFinite, y.isFinite, (0...1).contains(x), (0...1).contains(y) else { return nil }
        let column = min(Int(x * Double(width)), width - 1)
        let row = min(Int(y * Double(height)), height - 1)
        let label = Int(labels[row * width + column])
        return label == 0 ? nil : label
    }
}
