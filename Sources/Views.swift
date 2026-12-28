import AppKit
import SwiftUI
import ImageIO
import IOKit.ps

struct RootView: View {
    @ObservedObject var model: WindowModel
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        let height = min(560, max(354, (354 * size.factor).rounded()))
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                MenuBarPreview(isOn: model.isOn)
                    .frame(height: 140)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(model.isOn ? "Preview of the menu bar without the badge" : "Preview of the app control badge in the menu bar")
                Toggle(isOn: Binding(get: { model.isOn }, set: model.change)) {
                    Text("Hide App Control Badge")
                        .font(.system(size: 16 * size.factor, weight: .semibold))
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .toggleStyle(.switch)
                .controlSize(.large)
                .tint(Look.violet)
                .keyboardShortcut(.return, modifiers: [])
                .disabled(model.isBusy)
                .padding(.top, 16)
                Text("You won’t see when apps control your Mac.\nTheir permissions stay the same.")
                    .font(.body.scaled(by: size.factor)).foregroundStyle(Look.soft).lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 5)
                Divider().padding(.vertical, 14)
                status
            }
            .frame(width: 336)
            .padding(.horizontal, 20).padding(.top, 8).padding(.bottom, 14)
        }
        .scrollBounceBehavior(.basedOnSize)
        .padding(.top, 36)
        .frame(width: 376, height: height)
    }

    private var status: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            if model.isBusy {
                ProgressView().controlSize(.small).accessibilityHidden(true)
            } else {
                Image(systemName: symbol)
                    .foregroundStyle(model.issue != nil ? Color.orange : Look.accent)
                    .accessibilityHidden(true)
            }
            let line = size.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
            line {
                Text(model.message)
                    .font(.callout.scaled(by: size.factor)).foregroundStyle(model.issue == nil ? Look.soft : .primary)
                    .fixedSize(horizontal: false, vertical: true)
                if let action = model.action {
                    Button(action) { model.recover() }.fixedSize()
                } else if let help = model.activityHelp {
                    LiveActivityHelp(title: help, apps: model.status.mutedApps)
                }
            }
        }
    }

    private var symbol: String {
        if model.issue != nil { return "exclamationmark.triangle.fill" }
        if model.status.note != nil || model.status.migration || model.activityHelp != nil { return "info.circle" }
        return model.isOn ? "checkmark.circle.fill" : model.status.hidden == nil ? "lock.open" : "arrow.clockwise"
    }
}

private struct LiveActivityHelp: View {
    let title: String
    let apps: [String]
    // Homebrew's build sandbox can't run the SwiftUI @State macro plugin.
    private var showingApps = State(initialValue: false)

    var body: some View {
        Button(title) { showingApps.wrappedValue = true }
            .fixedSize()
            .popover(isPresented: showingApps.projectedValue) {
                VStack(alignment: .leading, spacing: 10) {
                    if apps.isEmpty {
                        Text("Turn Live Activity back on").font(.headline)
                        Text("Check the apps an earlier version of BadgeFold muted.")
                    } else {
                        Text("Apps with Live Activity off").font(.headline)
                        ViewThatFits(in: .vertical) {
                            names.fixedSize(horizontal: false, vertical: true)
                            ScrollView { names }
                        }
                        .frame(maxHeight: 160)
                    }
                    Divider()
                    Text(verbatim: BadgeStatus.activitySettings).fontWeight(.medium)
                    Text("Click ⓘ beside each affected app and turn on **Live Activity**. Leave the app permissions unchanged.")
                }
                .frame(width: 280, alignment: .leading)
                .padding(16)
            }
    }

    private var names: some View {
        Text(verbatim: apps.joined(separator: "\n"))
            .lineSpacing(4)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private enum Look {
    static let violet = Color(0x6F4AD9, 0x9276ED)
    static let accent = Color(0x5F38C8, 0xBDA6FF, strong: (0x4A24AE, 0xDCD0FF))
    static let soft = Color(0x605D66, 0xB9B4C2, strong: (0x38343F, 0xE5E0EF))
}

private extension Color {
    // For light and dark windows, and stronger ones for Increase Contrast.
    init(_ light: UInt32, _ dark: UInt32, strong: (light: UInt32, dark: UInt32)? = nil) {
        self.init(nsColor: NSColor(name: nil) { look in
            let name = look.bestMatch(from: [.aqua, .darkAqua, .accessibilityHighContrastAqua, .accessibilityHighContrastDarkAqua])
            let (isDark, isStrong) = switch name {
            case .darkAqua?: (true, false)
            case .accessibilityHighContrastAqua?: (false, true)
            case .accessibilityHighContrastDarkAqua?: (true, true)
            default: (false, false)
            }
            let pair = isStrong ? strong ?? (light, dark) : (light, dark)
            let hex = isDark ? pair.1 : pair.0
            return NSColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1)
        })
    }
}

private extension DynamicTypeSize {
    var factor: CGFloat {
        let points: [CGFloat] = [14, 15, 16, 17, 19, 21, 23, 28, 33, 40, 47, 53]
        return points[Self.allCases.firstIndex(of: self) ?? 3] / 17
    }
}

// This is a preview of the top right of a Mac display. It never reads the user's
// desktop image, windows or menu bar. Only the clock and Mac battery are live.
private struct MenuBarPreview: View {
    let isOn: Bool
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.accessibilityReduceTransparency) private var opaqueBar
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        ZStack(alignment: .top) {
            Wallpaper().offset(y: 14)
            ZStack {
                if opaqueBar {
                    Color(white: 0.15)
                } else {
                    Wallpaper().blur(radius: 12, opaque: true)
                    LinearGradient(colors: [.black.opacity(0.46), .black.opacity(0.22)], startPoint: .top, endPoint: .bottom)
                }
                HStack(spacing: 14) {
                    ZStack {
                        if !isOn {
                            Badge().fixedSize()
                                .transition(still ? .opacity : AnyTransition(Fold()))
                        }
                    }
                    .frame(width: 49)
                    Group {
                        Image(systemName: "wifi").font(.system(size: 14, weight: .medium))
                        PowerIndicator()
                        Image(systemName: "switch.2").font(.system(size: 15))
                        MenuClock()
                    }
                    .symbolRenderingMode(.monochrome)
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.42), radius: 1.5, y: 0.5)
                }
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.horizontal, 13)
                .animation(.easeInOut(duration: still ? 0.15 : 0.32), value: isOn)
            }
            .frame(height: 34).clipped()
            .overlay(alignment: .bottom) { Rectangle().fill(.black.opacity(0.13)).frame(height: 0.5) }
        }
        .background(.black)
        .clipShape(.rect(cornerRadius: 13, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .strokeBorder(scheme == .dark ? .white.opacity(0.28) : .black.opacity(0.22), lineWidth: 0.5)
        }
    }
}

// Use the wallpaper shipped on this Mac, downsampled once. No full-resolution
// photograph is loaded into the view hierarchy or distributed with the app.
private struct Wallpaper: View {
    @Environment(\.colorScheme) private var scheme
    private static let photo: CGImage? = {
        let url = URL(fileURLWithPath: "/System/Library/CoreServices/DefaultDesktop.heic")
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                        kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceThumbnailMaxPixelSize: 1008]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }()

    var body: some View {
        GeometryReader { box in
            if let photo = Self.photo {
                Image(decorative: photo, scale: 3)
                    .resizable().interpolation(.high).scaledToFill()
                    .frame(width: box.size.width, height: box.size.height, alignment: .top)
                    .brightness(scheme == .dark ? -0.11 : 0)
                    .clipped()
            } else {
                // Some macOS installations don't have a local default still.
                LinearGradient(colors: [Color(0x2A4577, 0x142649), Color(0x8279D4, 0x574589), Color(0xF4AE92, 0xC27D78)],
                               startPoint: .topTrailing, endPoint: .bottomLeading)
            }
        }
    }
}

private struct MenuClock: View {
    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { clock in
            let date = clock.date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()).replacingOccurrences(of: ",", with: "")
            let time = clock.date.formatted(.dateTime.hour().minute().second())
            ViewThatFits(in: .horizontal) {
                Text(verbatim: date + "  " + time).fixedSize()
                Text(verbatim: date + "  " + clock.date.formatted(.dateTime.hour().minute())).fixedSize()
                Text(verbatim: time).fixedSize()
            }
            .lineLimit(1)
            .font(.system(size: 13, weight: .medium))
            .monospacedDigit()
        }
    }
}

private struct PowerIndicator: View {
    struct Battery {
        let percentage: Int
        let pluggedIn: Bool
        static func current() -> Battery? {
            guard let data = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
                  let sources = IOPSCopyPowerSourcesList(data)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
            for source in sources {
                guard let item = IOPSGetPowerSourceDescription(data, source)?.takeUnretainedValue() as? [String: Any],
                      item[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
                      let value = item[kIOPSCurrentCapacityKey] as? Int else { continue }
                return Battery(percentage: max(0, min(100, value)), pluggedIn: item[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue)
            }
            return nil
        }
    }

    var body: some View {
        TimelineView(.everyMinute) { _ in
            if let battery = Battery.current() {
                let level = CGFloat(battery.percentage) / 100
                HStack(spacing: 1) {
                    ZStack {
                        GeometryReader { box in
                            Color.white.opacity(0.4)
                            Color.white.frame(width: box.size.width * level)
                        }
                        HStack(spacing: 0) {
                            Text(verbatim: String(battery.percentage))
                                .font(.system(size: 10, weight: .bold, design: .rounded))
                            if battery.pluggedIn {
                                Image(systemName: "bolt.fill").font(.system(size: 9, weight: .bold))
                            }
                        }
                        .fixedSize().blendMode(.destinationOut)
                    }
                    .frame(width: battery.percentage == 100 ? 30 : 26, height: 13.5)
                    .clipShape(.rect(cornerRadius: 3.75, style: .continuous))
                    .compositingGroup()
                    Capsule().fill(.white.opacity(0.55)).frame(width: 1.5, height: 5)
                }
            } else {
                Image(systemName: "speaker.wave.2.fill").font(.system(size: 13))
            }
        }
    }
}

// Flip up and out of sight, like a piece of paper.
private struct Fold: Transition {
    func body(content: Content, phase: TransitionPhase) -> some View {
        content.rotation3DEffect(.degrees(phase == .didDisappear ? 88 : 0), axis: (1, 0, 0), anchor: .top, perspective: 0.5)
            .opacity(phase.isIdentity ? 1 : 0)
    }
}

private struct Badge: View {
    var body: some View {
        HStack(spacing: 7) {
            Image(nsImage: Self.symbol).resizable().scaledToFit().frame(width: 15.5, height: 15.5)
                .foregroundStyle(Color(0x008CFF, 0x008CFF))
            Text("3").font(.system(size: 13, weight: .semibold, design: .rounded)).foregroundStyle(.white)
        }
        .padding(.horizontal, 8.5).frame(height: 24)
        .background(Color(0x010204, 0x010204), in: .capsule)
        .overlay { Capsule().strokeBorder(Color(0x063A60, 0x063A60), lineWidth: 0.8) }
    }

    // What macOS draws for apps that may control the Mac: a stack with a pointer.
    private static let symbol: NSImage = {
        let svg = """
        <svg xmlns="http://www.w3.org/2000/svg" width="21" height="21" viewBox="0 0 21 21">
        <path d="M1.4 4.35 8.35 1.2Q10 .5 11.65 1.2l6.95 3.15c1.35.62 1.35 1.64 0 2.28L15.1 8.2 8.3 6.14Q6.9 5.76 7.36 7.2l.77 2.44L1.4 6.6C.06 6 .06 4.94 1.4 4.35ZM.55 8.1l8.24 3.75.95 3L1.6 11.1Q.55 10.6.55 9.5ZM.55 12.52l9.86 4.5.64 2.1q-1.25.38-2.53-.24l-6.92-3.2Q.55 15.2.55 14.2Z"/>
        <path d="M19.45 7.94v1.44l-2.18-.59Zm0 4v1.34l-1.46-.68Z"/>
        <path d="m8.95 7.85 9.64 2.94q.57.19.02.45l-3.15 1.47 3.8 3.8q.4.4 0 .8l-.96.96q-.4.4-.8 0l-3.8-3.8-1.46 3.15q-.26.55-.45-.02Z"/>
        </svg>
        """
        let image = NSImage(data: Data(svg.utf8)) ?? NSImage()
        image.isTemplate = true
        return image
    }()
}
