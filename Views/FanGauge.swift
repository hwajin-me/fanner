import SwiftUI

/// Actual speed relative to the hardware maximum, independent of the manual range.
struct FanGauge: View, Equatable {
    let percent: Int

    var body: some View {
        ZStack {
            Circle().stroke(Color.secondary.opacity(0.14), lineWidth: 3)
            Circle().trim(from: 0, to: CGFloat(percent) / 100)
                .stroke(Color(nsColor: FanPalette.blue), style: StrokeStyle(lineWidth: 3, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Image(systemName: "fanblades.fill")
                .font(.system(size: 19, weight: .regular))
                .foregroundStyle(Color(nsColor: FanPalette.blue))
        }
        .frame(width: 40, height: 40)
        .transaction { $0.animation = nil }
        .accessibilityHidden(true)
    }
}

#if DEBUG
#Preview("Idle · normal · maximum") {
    HStack { ForEach([0, 48, 100], id: \.self) { FanGauge(percent: $0) } }.padding()
}

#endif
