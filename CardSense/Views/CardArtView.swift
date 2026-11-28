import SwiftUI

/// A realistic-looking card face drawn from the card's brand color: chip, contactless mark,
/// network logo, light sheen and a subtle pattern. No issuer artwork is used.
struct CardArtView: View {
    let product: CardProduct
    var nickname: String?
    var last4: String?
    var badge: String?

    var body: some View {
        let light = Color.isLight(hex: product.colorHex)
        let fg: Color = light ? .black.opacity(0.85) : .white
        let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)

        GeometryReader { geo in
            let w = geo.size.width
            ZStack(alignment: .topLeading) {
                // Base: brand color, lit from the top left.
                shape.fill(LinearGradient(colors: [CardColor.shade(product.colorHex, 0.18),
                                                   Color(hex: product.colorHex),
                                                   CardColor.shade(product.colorHex, -0.22)],
                                          startPoint: .topLeading, endPoint: .bottomTrailing))

                // Pattern: two large soft rings in the lower right.
                ZStack {
                    Circle().stroke(fg.opacity(0.07), lineWidth: w * 0.09)
                        .frame(width: w * 0.9).offset(x: w * 0.42, y: w * 0.22)
                    Circle().stroke(fg.opacity(0.05), lineWidth: w * 0.05)
                        .frame(width: w * 0.6).offset(x: w * 0.55, y: w * 0.05)
                }
                .frame(width: w, height: geo.size.height)
                .clipShape(shape)

                // Sheen: a diagonal band of light, like a metal or glossy card.
                shape.fill(LinearGradient(stops: [.init(color: .white.opacity(0), location: 0.25),
                                                  .init(color: .white.opacity(light ? 0.35 : 0.16), location: 0.45),
                                                  .init(color: .white.opacity(0), location: 0.65)],
                                          startPoint: .topLeading, endPoint: .bottomTrailing))
                    .blendMode(.plusLighter)

                shape.strokeBorder(.white.opacity(light ? 0.6 : 0.18), lineWidth: 1)

                VStack(alignment: .leading, spacing: 0) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(product.issuer.uppercased())
                            .font(.system(size: w * 0.042, weight: .bold)).tracking(1.2)
                        Spacer()
                        if let badge {
                            Text(badge).font(.system(size: w * 0.03, weight: .heavy))
                                .padding(.horizontal, 8).padding(.vertical, 4)
                                .background(.ultraThinMaterial, in: Capsule())
                        }
                    }

                    HStack(spacing: w * 0.03) {
                        ChipView().frame(width: w * 0.13, height: w * 0.1)
                        Image(systemName: "wave.3.right")
                            .font(.system(size: w * 0.05, weight: .semibold)).opacity(0.8)
                    }
                    .padding(.top, w * 0.07)

                    Spacer(minLength: 0)

                    Text(nickname?.isEmpty == false ? nickname! : product.name)
                        .font(.system(size: w * 0.058, weight: .bold))
                        .lineLimit(1).minimumScaleFactor(0.7)
                    HStack(alignment: .bottom) {
                        Text(last4.map { "••••  \($0)" } ?? "••••  ••••")
                            .font(.system(size: w * 0.042, weight: .medium, design: .monospaced))
                            .opacity(0.85)
                        Spacer()
                        NetworkLogo(network: product.network, foreground: fg, height: w * 0.075)
                    }
                    .padding(.top, 4)
                }
                .padding(w * 0.06)
                .foregroundStyle(fg)
            }
        }
        .aspectRatio(1.586, contentMode: .fit)
        .shadow(color: Color(hex: product.colorHex).opacity(0.35), radius: 14, y: 8)
        .shadow(color: .black.opacity(0.12), radius: 2, y: 1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(product.displayName)\(last4.map { ", ending in \($0)" } ?? "")")
    }
}

/// A gold EMV chip.
private struct ChipView: View {
    var body: some View {
        GeometryReader { g in
            let r = RoundedRectangle(cornerRadius: g.size.height * 0.18, style: .continuous)
            ZStack {
                r.fill(LinearGradient(colors: [Color(hex: "#F3DA9A"), Color(hex: "#C9A54C"), Color(hex: "#E8C979")],
                                      startPoint: .topLeading, endPoint: .bottomTrailing))
                Path { p in
                    let w = g.size.width, h = g.size.height
                    p.move(to: .init(x: 0, y: h * 0.33)); p.addLine(to: .init(x: w, y: h * 0.33))
                    p.move(to: .init(x: 0, y: h * 0.67)); p.addLine(to: .init(x: w, y: h * 0.67))
                    p.move(to: .init(x: w * 0.38, y: 0)); p.addLine(to: .init(x: w * 0.38, y: h))
                    p.move(to: .init(x: w * 0.62, y: h * 0.33)); p.addLine(to: .init(x: w * 0.62, y: h * 0.67))
                }
                .stroke(Color(hex: "#9C7A2B").opacity(0.6), lineWidth: 0.8)
                r.strokeBorder(Color(hex: "#9C7A2B").opacity(0.5), lineWidth: 0.6)
            }
        }
    }
}

/// Simple drawn network marks (not the networks' official artwork).
struct NetworkLogo: View {
    let network: String
    let foreground: Color
    let height: CGFloat

    var body: some View {
        switch network.lowercased() {
        case "mastercard":
            HStack(spacing: -height * 0.4) {
                Circle().fill(Color(hex: "#EB001B"))
                Circle().fill(Color(hex: "#F79E1B")).opacity(0.9)
            }
            .frame(height: height)
        case "visa":
            Text("VISA").font(.system(size: height * 0.85, weight: .heavy)).italic().tracking(-0.5)
        case "amex", "american express":
            Text("AMEX").font(.system(size: height * 0.42, weight: .black)).tracking(0.5)
                .foregroundStyle(.white)
                .padding(.horizontal, height * 0.2).frame(height: height)
                .background(Color(hex: "#2E77BC"), in: RoundedRectangle(cornerRadius: 3))
        case "discover":
            HStack(spacing: 1) {
                Text("DISC").font(.system(size: height * 0.5, weight: .heavy))
                Circle().fill(Color(hex: "#F58220")).frame(width: height * 0.45)
                Text("VER").font(.system(size: height * 0.5, weight: .heavy))
            }
        default:
            Text(network.uppercased()).font(.system(size: height * 0.45, weight: .heavy))
        }
    }
}

struct MiniCardView: View {
    let hex: String
    var body: some View {
        RoundedRectangle(cornerRadius: 5, style: .continuous)
            .fill(LinearGradient(colors: [CardColor.shade(hex, 0.18), Color(hex: hex), CardColor.shade(hex, -0.2)],
                                 startPoint: .topLeading, endPoint: .bottomTrailing))
            .overlay(alignment: .leading) {
                RoundedRectangle(cornerRadius: 1.5).fill(Color(hex: "#E2C371"))
                    .frame(width: 7, height: 5.5).padding(.leading, 5)
            }
            .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(.black.opacity(0.1)))
            .frame(width: 38, height: 24)
            .shadow(color: .black.opacity(0.12), radius: 1.5, y: 1)
    }
}

enum CardColor {
    /// Lightens (amount > 0) or darkens (amount < 0) a hex color.
    static func shade(_ hex: String, _ amount: Double) -> Color {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var v: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&v)
        func adj(_ c: Double) -> Double {
            amount >= 0 ? c + (1 - c) * amount : c * (1 + amount)
        }
        return Color(red: adj(Double((v >> 16) & 0xFF) / 255),
                     green: adj(Double((v >> 8) & 0xFF) / 255),
                     blue: adj(Double(v & 0xFF) / 255))
    }
}
