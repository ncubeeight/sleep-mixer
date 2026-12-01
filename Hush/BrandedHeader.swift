import SwiftUI

/// Show the wordmark and waves from the approved banner, without its moon-eye.
struct BrandedHeader: View {
    private let imageWidth: CGFloat = 2172
    private let imageHeight: CGFloat = 724
    private let cropStart: CGFloat = 900

    var body: some View {
        GeometryReader { geometry in
            let scale = geometry.size.width / (imageWidth - cropStart)
            Image("SleepMixerHeader")
                .resizable()
                .frame(width: imageWidth * scale, height: imageHeight * scale)
                .offset(x: -cropStart * scale)
        }
        .aspectRatio((imageWidth - cropStart) / imageHeight, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 22))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Sleep Mixer. Personal Sound Optimizer.")
        .accessibilityAddTraits(.isHeader)
    }
}
