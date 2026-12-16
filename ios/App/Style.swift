import SwiftUI

extension Color {
    static let base = Color(red: 0.043, green: 0.051, blue: 0.071), panel = Color(red: 0.09, green: 0.106, blue: 0.141), line = Color(red: 0.173, green: 0.2, blue: 0.259)
    static let ink = Color(red: 0.953, green: 0.941, blue: 0.902), dim = Color(red: 0.64, green: 0.67, blue: 0.733)
    static let gold = Color(red: 1, green: 0.812, blue: 0.2), hot = Color(red: 1, green: 0.251, blue: 0.345), mint = Color(red: 0.239, green: 0.941, blue: 0.69)
}
extension Font {
    static func pixel(_ s: CGFloat) -> Font { .custom("PressStart2P-Regular", size: s, relativeTo: .headline) }
    static let text = Font.custom("ChakraPetch-Medium", size: 17, relativeTo: .body), strong = Font.custom("ChakraPetch-Bold", size: 17, relativeTo: .body)
}
/// Bouton épais, comme sur une borne d'arcade.
struct ArcadeButton: ButtonStyle {
    enum Kind { case main, ok, plain }
    var kind = Kind.plain
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration c: Configuration) -> some View {
        let (bg, edge, fg): (Color, Color, Color) = kind == .main ? (.hot, Color(red: 0.55, green: 0.08, blue: 0.19), .black) : kind == .ok ? (.mint, Color(red: 0.07, green: 0.5, blue: 0.35), .black) : (.line, .panel, .ink)
        c.label.font(kind == .main ? .pixel(16) : .strong).multilineTextAlignment(.center).foregroundStyle(fg)
            .frame(maxWidth: .infinity, minHeight: kind == .main ? 62 : 50).padding(.horizontal, 12)
            .background(RoundedRectangle(cornerRadius: 10).fill(bg)).offset(y: c.isPressed ? 4 : 0)
            .background(RoundedRectangle(cornerRadius: 10).fill(edge).offset(y: 5)).padding(.bottom, 5).opacity(enabled ? 1 : 0.45)
    }
}
struct Tip: View {
    let title: String?
    let text: String
    var body: some View {
        (Text(title.map { $0 + " " } ?? "").font(.strong) + Text(text).font(.text)).foregroundStyle(Color.ink)
            .frame(maxWidth: .infinity, alignment: .leading).padding(14).background(RoundedRectangle(cornerRadius: 12).fill(Color.base.opacity(0.9)))
    }
}
