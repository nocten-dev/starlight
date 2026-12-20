#if DEBUG
import SwiftUI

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

struct StreamDemoVideoCard: View {
    var scalingMode: VideoScalingMode = .fit
    var aspect: CGFloat = 16.0 / 9.0

    private var card: some View {
        ZStack {
            LinearGradient(colors: [.indigo, .teal], startPoint: .topLeading, endPoint: .bottomTrailing)
            VStack(spacing: 4) {
                Image(systemName: "gamecontroller.fill")
                    .font(.largeTitle)
                Text("game video")
                    .font(.headline)
            }
            .foregroundStyle(.white)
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
#endif
