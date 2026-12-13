import SwiftUI

/// Changes only local gesture state until release. A cancelled drag leaves the book untouched.
struct ReaderSeekBar: View {
    let progress: Double
    let index: EPUBSeekIndex
    @Binding var isSeeking: Bool
    let seek: (Double) -> Void

    @GestureState private var target: Double?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.layoutDirection) private var direction

    private var currentLabel: String {
        guard let current = index.preview(at: progress) else { return percent(progress) }
        return "\(current.position) of \(current.positionCount)"
    }

    private var accessibilityDescription: String {
        guard let current = index.preview(at: progress) else { return percent(progress) }
        let unit = current.isFixedLayout ? "Page" : "Location"
        return [current.chapterTitle, "\(unit) \(currentLabel)", percent(progress)]
            .compactMap { $0 }.joined(separator: ", ")
    }

    private func percent(_ value: Double) -> String {
        value.formatted(.percent.precision(.fractionLength(0)))
    }

    var body: some View {
        GeometryReader { geometry in
            let width = max(1, geometry.size.width)
            VStack(spacing: 0) {
                track(width: width)
                    .frame(height: 24)
                Text(currentLabel)
                    .font(.caption.monospacedDigit().weight(.medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .frame(width: width, height: geometry.size.height)
            .overlay(alignment: .bottom) {
                if let target {
                    callout(at: target, width: width)
                        .offset(y: -geometry.size.height)
                        .allowsHitTesting(false)
                }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .local)
                .updating($target) { gesture, value, _ in
                    value = fraction(gesture.location.x, width)
                }
                .onEnded { gesture in seek(fraction(gesture.location.x, width)) }
            )
        }
        .frame(height: 48)
        .onChange(of: target != nil) { isSeeking = $0 }
        .onDisappear { isSeeking = false }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Reading progress")
        .accessibilityValue(accessibilityDescription)
        .accessibilityAdjustableAction { direction in
            let delta: Int
            switch direction {
            case .increment: delta = 1
            case .decrement: delta = -1
            @unknown default: return
            }
            if let current = index.preview(at: progress) {
                let next = current.position + delta
                guard (1...current.positionCount).contains(next) else { return }
                seek(Double(next - 1) / Double(current.positionCount))
            } else {
                seek(min(1, max(0, progress + Double(delta) * 0.01)))
            }
        }
    }

    private func fraction(_ x: CGFloat, _ width: CGFloat) -> Double {
        let value = min(1, max(0, x / width))
        return direction == .rightToLeft ? 1 - value : value
    }

    private func track(width: CGFloat) -> some View {
        let value = target ?? progress
        return ZStack(alignment: .leading) {
            Rectangle().fill(.primary.opacity(0.14))
            Rectangle().fill(.primary.opacity(target == nil ? 0.68 : 0.46))
                .frame(width: width * value)
            if target != nil {
                Rectangle().fill(.primary.opacity(0.8))
                    .frame(width: 2)
                    .offset(x: min(width - 2, max(0, width * progress - 1)))
            }
        }
        .frame(height: target == nil ? 6 : 15)
        .clipShape(Capsule())
        .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: target != nil)
    }

    private func callout(at value: Double, width: CGFloat) -> some View {
        let preview = index.preview(at: value)
        let bubbleWidth = min(width, 284)
        let x = width * (direction == .rightToLeft ? 1 - value : value)
        let center = max(bubbleWidth / 2, min(x, width - bubbleWidth / 2))
        let tip = x - center + bubbleWidth / 2
        return VStack(spacing: 3) {
            if let title = preview?.chapterTitle {
                Text(title).font(.subheadline.weight(.semibold)).lineLimit(1)
            }
            HStack(spacing: 7) {
                if let preview {
                    Text(preview.isFixedLayout ? "Page \(preview.position)" : "Location \(preview.position)")
                    Text("·")
                }
                Text(percent(value))
            }
            .font(.caption.monospacedDigit().weight(.medium))
            .foregroundStyle(.secondary)
            .lineLimit(1)
        }
        .padding(.horizontal, 14)
        .padding(.top, 10)
        .padding(.bottom, 19)
        .frame(width: bubbleWidth)
        .fixedSize(horizontal: false, vertical: true)
        .readerSurface(SeekCalloutShape(tip: tip))
        .offset(x: center - width / 2)
    }
}

private struct SeekCalloutShape: Shape {
    let tip: CGFloat

    func path(in rect: CGRect) -> Path {
        let body = rect.insetBy(dx: 0, dy: 4.5).offsetBy(dx: 0, dy: -4.5)
        let base = max(26, min(tip, rect.width - 26))
        var path = Path(roundedRect: body, cornerRadius: 18, style: .continuous)
        path.move(to: CGPoint(x: base + 9, y: body.maxY - 1))
        path.addLine(to: CGPoint(x: tip, y: rect.maxY))
        path.addLine(to: CGPoint(x: base - 9, y: body.maxY - 1))
        path.closeSubpath()
        return path
    }
}
