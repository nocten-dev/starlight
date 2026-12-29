import SwiftUI

#if DEBUG
struct DebugOrientationMarker: View {
    var body: some View {
        Color(red: 1, green: 0, blue: 1)
            .frame(width: 5, height: 5)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .ignoresSafeArea()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

struct StreamAuditProbe: View {
    let area: CGRect
    let state: String

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear
                .frame(width: max(area.width, 1), height: max(area.height, 1))
                .position(x: area.midX, y: area.midY)
                .accessibilityElement(children: .ignore)
                .accessibilityIdentifier("audit-area")
            Color.clear
                .frame(width: 1, height: 1)
                .accessibilityElement(children: .ignore)
                .accessibilityIdentifier("audit-state")
                .accessibilityValue(state)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .allowsHitTesting(false)
    }
}
#endif

struct StreamDemoVideoCard: View {
    var scalingMode: VideoScalingMode = .fit
    var aspect: CGFloat = 16.0 / 9.0
    var frame: CGImage?

    private var card: some View {
        ZStack {
            if let frame {
                Image(decorative: frame, scale: 1)
                    .resizable()
            } else {
                LinearGradient(colors: [.indigo, .teal], startPoint: .topLeading, endPoint: .bottomTrailing)
                VStack(spacing: 4) {
                    Image(systemName: "gamecontroller.fill")
                        .font(.largeTitle)
                    Text("game video")
                        .font(.headline)
                }
                .foregroundStyle(.white)
            }
        }
        .aspectRatio(aspect, contentMode: scalingMode == .fill ? .fill : .fit)
    }

    var body: some View {
        if scalingMode == .fill {
            Color.clear
                .accessibilityElement(children: .ignore)
                .accessibilityIdentifier("demo-video")
                .overlay { card.accessibilityHidden(true) }
                .clipped()
        } else {
            card
                .accessibilityElement(children: .ignore)
                .accessibilityIdentifier("demo-video")
        }
    }
}
