import SwiftUI
import UIKit

enum Theme {
    static let board = Color(hex: 0xF1ECE4)
    static let cream = Color(hex: 0xFAF6F0)
    static let card = Color.white
    static let ink = Color(hex: 0x211A16)
    static let ink2 = Color(hex: 0x73665D)
    static let ink3 = Color(hex: 0xAFA399)
    static let line = Color(hex: 0x211A16, alpha: 0.1)
    static let accent = Color(hex: 0xD4472C)
    static let kept = Color(hex: 0x3E8E4F)
    static let keptSoft = Color(hex: 0xE4F1E2)
    static let player = Color(hex: 0x14100E)

    /// One color per beat on the pacing timeline.
    static let beatColors: [Color] = [0xD4472C, 0xE3A20B, 0x8B68EE, 0x3F86C9, 0x3E8E4F, 0x8A6E5C, 0xC2568F].map { Color(hex: $0) }
}

extension Color {
    init(hex: UInt32, alpha: Double = 1) {
        self.init(.sRGB, red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255, opacity: alpha)
    }
}

extension CutKind {
    var color: Color {
        switch self {
        case .pause: return Color(hex: 0x8B68EE)
        case .filler: return Color(hex: 0xE3A20B)
        case .retake: return Color(hex: 0xE0526B)
        case .aside: return Color(hex: 0x3F86C9)
        }
    }

    /// Text color that stays readable on the soft background.
    var textColor: Color {
        switch self {
        case .pause: return Color(hex: 0x6A4CD6)
        case .filler: return Color(hex: 0x9A6C00)
        case .retake: return Color(hex: 0xC2374F)
        case .aside: return Color(hex: 0x2B6CA8)
        }
    }

    var soft: Color {
        switch self {
        case .pause: return Color(hex: 0x8B68EE, alpha: 0.16)
        case .filler: return Color(hex: 0xE3A20B, alpha: 0.2)
        case .retake: return Color(hex: 0xE0526B, alpha: 0.15)
        case .aside: return Color(hex: 0x3F86C9, alpha: 0.15)
        }
    }
}

extension Font {
    enum DisplayWeight: String { case medium = "FunnelDisplay-Medium", semibold = "FunnelDisplay-SemiBold", bold = "FunnelDisplay-Bold" }

    /// Funnel Display, the heading face.
    static func display(_ size: CGFloat, _ weight: DisplayWeight = .semibold) -> Font {
        .custom(weight.rawValue, fixedSize: size)
    }
}

// MARK: Shared pieces

struct PrimaryButtonStyle: ButtonStyle {
    var enabled = true
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 17, weight: .semibold))
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .frame(height: 56)
            .background(Theme.accent.opacity(enabled ? (configuration.isPressed ? 0.85 : 1) : 0.45), in: Capsule())
            .shadow(color: Theme.accent.opacity(enabled ? 0.45 : 0), radius: 12, y: 8)
            .scaleEffect(configuration.isPressed ? 0.985 : 1)
    }
}

struct CardBackground: ViewModifier {
    var radius: CGFloat = 20
    func body(content: Content) -> some View {
        content
            .background(Theme.card, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(Theme.line, lineWidth: 1))
    }
}

extension View {
    func card(radius: CGFloat = 20) -> some View { modifier(CardBackground(radius: radius)) }
}

/// Screen header: back link, title, one trailing action.
struct TopBar<Trailing: View>: View {
    var back: String?
    var title: String
    var onBack: (() -> Void)?
    /// Space kept clear on each side of the title.
    var inset: CGFloat = 84
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        ZStack {
            Text(title)
                .font(.display(17, .semibold))
                .foregroundStyle(Theme.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .padding(.horizontal, inset)
            HStack(spacing: 0) {
                if let back, let onBack {
                    Button(action: onBack) {
                        HStack(spacing: 3) {
                            Image(systemName: "chevron.left").font(.system(size: 17, weight: .semibold))
                            Text(back).font(.system(size: 17))
                        }
                        .foregroundStyle(Theme.accent)
                        .frame(height: 44)
                        .contentShape(Rectangle())
                    }
                    .accessibilityLabel("Back to \(back)")
                }
                Spacer()
                trailing()
            }
            .padding(.horizontal, 12)
        }
        .frame(height: 44)
    }
}

extension TopBar where Trailing == EmptyView {
    init(back: String?, title: String, onBack: (() -> Void)?) {
        self.init(back: back, title: title, onBack: onBack, trailing: { EmptyView() })
    }
}

/// A frame from the source video.
struct Thumb: View {
    var url: URL?
    var time: Double
    /// Fill the frame and crop, or show the whole frame on black.
    var fill = true
    /// Rotation to show the frame through; see `Thumbnails.image`.
    var turn: CGAffineTransform = .identity
    @State private var image: UIImage?

    var body: some View {
        (fill && image == nil ? Color(hex: 0x211A16, alpha: 0.1) : Theme.player)
            .overlay {
                if let image {
                    // A filled image is larger than the frame. Clipping hides the overflow but touches still land on it,
                    // so it would swallow taps meant for whatever sits around the thumbnail.
                    Image(uiImage: image).resizable().aspectRatio(contentMode: fill ? .fill : .fit).allowsHitTesting(false)
                } else if fill {
                    Image(systemName: "film").font(.system(size: 16)).foregroundStyle(Theme.ink3)
                }
            }
            .clipped()
        .task(id: "\(url?.path ?? "")@\(Int(time * 10))/\(turn.a),\(turn.b)") {
            guard let url else { return }
            image = await Thumbnails.shared.image(for: url, at: time, turn: turn)
        }
    }
}

struct ToastView: View {
    var toast: Toast
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "sparkles").font(.system(size: 18, weight: .semibold)).foregroundStyle(Color(hex: 0x9BE0A8))
            VStack(alignment: .leading, spacing: 2) {
                Text(toast.title).font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
                if !toast.message.isEmpty {
                    Text(toast.message).font(.system(size: 13)).foregroundStyle(.white.opacity(0.82)).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(Color(hex: 0x211A16, alpha: 0.94), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .shadow(color: .black.opacity(0.25), radius: 16, y: 8)
        .padding(.horizontal, 12)
        .accessibilityElement(children: .combine)
    }
}

/// Wrapping row layout for transcript words.
struct FlowLayout: Layout {
    var lineSpacing: CGFloat = 4

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 320
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x + size.width > width + 0.5, x > 0 {
                x = 0
                y += rowHeight + lineSpacing
                rowHeight = 0
            }
            x += size.width
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: width, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowHeight: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x + size.width > bounds.maxX + 0.5, x > bounds.minX {
                x = bounds.minX
                y += rowHeight + lineSpacing
                rowHeight = 0
            }
            view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width
            rowHeight = max(rowHeight, size.height)
        }
    }
}

/// Keeps the edge-swipe back gesture working with the system navigation bar hidden.
extension UINavigationController: @retroactive UIGestureRecognizerDelegate {
    override open func viewDidLoad() {
        super.viewDidLoad()
        interactivePopGestureRecognizer?.delegate = self
    }

    public func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        viewControllers.count > 1
    }
}
