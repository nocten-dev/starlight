#if DEBUG
import SwiftUI

struct StreamDemoVideoCard: View {
    var scalingMode: VideoScalingMode = .fit

    var body: some View {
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
        .aspectRatio(16.0 / 9.0, contentMode: scalingMode == .fill ? .fill : .fit)
        .accessibilityElement(children: .ignore)
        .accessibilityIdentifier("demo-video")
    }
}
#endif
