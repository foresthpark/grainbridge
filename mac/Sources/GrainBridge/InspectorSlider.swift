// A slider row for the narrow right column: the name and value on one line, the slider full width below, no tick
// marks. Used by Exposure, Strength and the film character controls.
import SwiftUI

struct InspectorSlider: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double
    let format: (Double) -> String
    /// Double-clicking the name resets the value.
    let reset: () -> Void
    let onEditingChanged: (Bool) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(title).onTapGesture(count: 2, perform: reset)
                Spacer()
                Text(format(value)).monospacedDigit().foregroundStyle(.secondary)
            }
            // No `step:` here: macOS would draw a tick for every step. The binding snaps instead.
            Slider(value: Binding(get: { value }, set: { value = Self.snapped($0, step: step, in: range) }), in: range,
                   onEditingChanged: onEditingChanged)
                .labelsHidden()
                .controlSize(.small)
        }
    }

    static func snapped(_ proposed: Double, step: Double, in range: ClosedRange<Double>) -> Double {
        let snapped = (proposed / step).rounded() * step
        return min(max(snapped, range.lowerBound), range.upperBound) + 0 // + 0 turns -0 into 0
    }
}
