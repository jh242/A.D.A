import SwiftUI

/// High-contrast 576×136 monochrome dashboard card rendered via `0x15` 1-bpp BMP.
struct CustomHUDCard: View {
    let timeText: String
    let dateText: String
    let leftBattery: Int?
    let rightBattery: Int?
    let caseBattery: Int?
    let statusTitle: String
    let statusDetail: String

    var body: some View {
        HStack(spacing: 18) {
            VStack(alignment: .leading, spacing: 2) {
                Text(timeText)
                    .font(.system(size: 58, weight: .bold, design: .monospaced))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)

                Text(dateText.uppercased())
                    .font(.system(size: 16, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.white)
                    .tracking(1.5)
            }

            Rectangle()
                .fill(.white)
                .frame(width: 2)
                .padding(.vertical, 8)

            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Text("A.D.A")
                        .font(.system(size: 14, weight: .black, design: .monospaced))
                        .foregroundStyle(.black)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2)
                        .background(.white)

                    Text(statusTitle.uppercased())
                        .font(.system(size: 16, weight: .bold, design: .monospaced))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                }

                Text(statusDetail)
                    .font(.system(size: 18, weight: .regular, design: .monospaced))
                    .foregroundStyle(.white)
                    .lineLimit(2)

                HStack(spacing: 16) {
                    Text("L:\(formatPercent(leftBattery))")
                    Text("R:\(formatPercent(rightBattery))")
                    Text("C:\(formatPercent(caseBattery))")
                }
                .font(.system(size: 14, weight: .bold, design: .monospaced))
                .foregroundStyle(.white)
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .frame(width: CGFloat(G1CanvasRenderer.width), height: CGFloat(G1CanvasRenderer.height))
        .background(.black)
    }

    private func formatPercent(_ value: Int?) -> String {
        guard let value else { return "--" }
        return "\(value)%"
    }
}

/// Calibration frame for verifying 576×136 viewport bounds and BMP pixel polarity.
struct PixelAlignmentCard: View {
    var body: some View {
        ZStack {
            Color.black

            // 1 px outer border
            Rectangle()
                .stroke(.white, lineWidth: 2)
                .padding(1)

            // Corner reticles
            VStack {
                HStack {
                    reticle
                    Spacer()
                    reticle
                }
                Spacer()
                HStack {
                    reticle
                    Spacer()
                    reticle
                }
            }
            .padding(6)

            // Center label + polarity check blocks
            HStack(spacing: 24) {
                VStack(spacing: 4) {
                    Rectangle().fill(.white).frame(width: 28, height: 28)
                    Text("LIT").font(.system(size: 12, weight: .bold, design: .monospaced)).foregroundStyle(.white)
                }

                VStack(spacing: 4) {
                    Text("576 x 136")
                        .font(.system(size: 30, weight: .bold, design: .monospaced))
                        .foregroundStyle(.white)
                    Text("STOCK G1 v1.66 BMP CALIBRATION")
                        .font(.system(size: 12, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.white)
                        .tracking(1.2)
                }

                VStack(spacing: 4) {
                    Rectangle().stroke(.white, lineWidth: 2).frame(width: 28, height: 28)
                    Text("OFF").font(.system(size: 12, weight: .bold, design: .monospaced)).foregroundStyle(.white)
                }
            }
        }
        .frame(width: CGFloat(G1CanvasRenderer.width), height: CGFloat(G1CanvasRenderer.height))
        .background(.black)
    }

    private var reticle: some View {
        ZStack {
            Rectangle().fill(.white).frame(width: 14, height: 2)
            Rectangle().fill(.white).frame(width: 2, height: 14)
        }
    }
}
