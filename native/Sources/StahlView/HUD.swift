// The nearly-absent interface: title, clock, loading line, the controls panel and the
// credits card. (The scrubber is its own AppKit view, see ScrubberView.swift.)
import SwiftUI
import StahlCore

let ink = Color(red: 236 / 255, green: 228 / 255, blue: 214 / 255)

final class HUDModel: ObservableObject {
    var uiEnabled = true
    @Published var progress = 0.0
    @Published var loaded = false
    @Published var message: String?
    @Published var since = 0.0            // s since the scene appeared
    @Published var idle = false
    @Published var clockText = "4:44 PM"
    @Published var t = 0.0
    @Published var panelOpen = false
    @Published var creditsOpen = false
    // the app's state, reflected in the panel
    @Published var drift = false
    @Published var playing = true
    @Published var house = true
    @Published var buildings = true
    @Published var reflections = true
    @Published var speedIndex = 3
    @Published var steady = true
    @Published var fpsText = "–"

    var onAction: (Action) -> Void = { _ in }
    var onFullscreen: () -> Void = {}
    var onSaveStill: () -> Void = {}

    /// Publishes only real changes (this is called every frame).
    func set<T: Equatable>(_ key: ReferenceWritableKeyPath<HUDModel, T>, _ value: T) {
        if self[keyPath: key] != value { self[keyPath: key] = value }
    }
}

/// Title, clock, loading hairline, message: never takes a click.
struct PassiveOverlay: View {
    @ObservedObject var hud: HUDModel

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            ZStack {
                // loading hairline
                ZStack(alignment: .leading) {
                    Rectangle().fill(ink.opacity(0.12)).frame(width: 180, height: 1)
                    Rectangle().fill(ink.opacity(0.7)).frame(width: 180 * hud.progress, height: 1)
                        .animation(.linear(duration: 0.2), value: hud.progress)
                }
                .position(x: w / 2, y: h / 2)
                .opacity(hud.loaded ? 0 : 1)
                .animation(.easeInOut(duration: 1.2), value: hud.loaded)

                if hud.uiEnabled {
                    // title: in at 1.5 s, out at 9 s
                    VStack(spacing: 0) {
                        Text("CASE STUDY HOUSE Nº 22")
                            .font(.custom("Helvetica Neue", size: min(34, max(18, w * 0.026))).weight(.ultraLight))
                            .tracking(min(34, max(18, w * 0.026)) * 0.32)
                            .foregroundStyle(ink.opacity(0.86))
                        Text("1635 WOODS DRIVE, LOS ANGELES")
                            .font(.custom("Helvetica Neue", size: min(13, max(10, w * 0.0095))).weight(.light))
                            .tracking(min(13, max(10, w * 0.0095)) * 0.42)
                            .foregroundStyle(ink.opacity(0.45))
                            .padding(.top, min(34, max(18, w * 0.026)) * 1.1)
                    }
                    .position(x: w / 2, y: h * 0.41 + 30)
                    .opacity(hud.loaded && hud.since > 1.5 && hud.since < 9 ? 1 : 0)
                    .animation(.easeInOut(duration: 2.4), value: hud.since > 1.5 && hud.since < 9)

                    Text(hud.clockText)
                        .font(.custom("Helvetica Neue", size: 13).weight(.ultraLight))
                        .monospacedDigit()
                        .tracking(13 * 0.28)
                        .foregroundStyle(ink.opacity(0.45))
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                        .padding(.trailing, max(28, w * 0.03))
                        .padding(.bottom, max(26, h * 0.032))
                        .opacity(hud.loaded && hud.since > 3 ? (hud.idle ? 0.55 : 1) : 0)
                        .animation(.easeInOut(duration: 2.4), value: hud.idle)
                        .animation(.easeInOut(duration: 2.4), value: hud.since > 3)
                }

                if let message = hud.message {
                    Text(message.uppercased())
                        .font(.custom("Helvetica Neue", size: 13).weight(.light))
                        .tracking(13 * 0.2)
                        .foregroundStyle(ink.opacity(0.45))
                        .position(x: w / 2, y: h * 0.46)
                }
            }
        }
        .allowsHitTesting(false)
    }
}

/// The ≡ at the bottom left.
struct MenuButton: View {
    @ObservedObject var hud: HUDModel
    @State private var hover = false
    var body: some View {
        Button { hud.panelOpen.toggle() } label: {
            Text("≡").font(.custom("Helvetica Neue", size: 20))
                .foregroundStyle(ink.opacity(hover || hud.panelOpen ? 0.86 : 0.66))
                .frame(width: 36, height: 36)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .onHover { hover = $0 }
        .help("Controls (C)")
    }
}

private struct PanelButton: View {
    let title: String
    var on = false
    let action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            Text(title.uppercased())
                .font(.custom("Helvetica Neue", size: 12))
                .tracking(12 * 0.18)
                .foregroundStyle(on ? Color(red: 244 / 255, green: 236 / 255, blue: 220 / 255) : ink.opacity(hover ? 0.86 : 0.66))
                .padding(.horizontal, 6).padding(.vertical, 4)
                .overlay(alignment: .bottom) { Rectangle().fill(ink.opacity(on ? 0.7 : 0)).frame(height: 1) }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .onHover { hover = $0 }
        .padding(.trailing, 4)
    }
}

struct ControlsPanel: View {
    @ObservedObject var hud: HUDModel

    private func row<Content: View>(_ label: String, keys: String = "", @ViewBuilder _ content: () -> Content) -> some View {
        HStack(spacing: 4) {
            Text(label.uppercased())
                .font(.custom("Helvetica Neue", size: 12)).tracking(12 * 0.18)
                .foregroundStyle(ink.opacity(0.45))
                .frame(width: 86, alignment: .leading)
            content()
            Spacer(minLength: 22)
            Text(keys.uppercased())
                .font(.custom("Helvetica Neue", size: 12)).tracking(12 * 0.18)
                .foregroundStyle(ink.opacity(0.34))
                .padding(.trailing, 10)
        }
        .frame(height: 30)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            row("Drift", keys: "D") { PanelButton(title: hud.drift ? "on" : "off", on: hud.drift) { hud.onAction(.drift) } }
            row("Sunset", keys: "space · R") {
                PanelButton(title: hud.playing ? "pause" : "play", on: hud.playing) { hud.onAction(.play) }
                PanelButton(title: "replay") { hud.onAction(.replay) }
            }
            row("Speed", keys: "− · +") {
                ForEach(Array(Timeline.speedLabels.enumerated()), id: \.offset) { i, label in
                    PanelButton(title: label, on: hud.speedIndex == i) { hud.onAction(.speed(i)) }
                }
            }
            row("Show", keys: "H · B · L") {
                PanelButton(title: "house", on: hud.house) { hud.onAction(.house) }
                PanelButton(title: "buildings", on: hud.buildings) { hud.onAction(.buildings) }
                PanelButton(title: "reflections", on: hud.reflections) { hud.onAction(.reflections) }
                    .help("The lamps' light on the pavement and the walls")
            }
            row("Frames") {
                PanelButton(title: "steady", on: hud.steady) { hud.onAction(.steady) }
                    .help("Draw at an even rate the renderer can hold, instead of on every display refresh")
                Text(hud.fpsText.uppercased())
                    .font(.custom("Helvetica Neue", size: 12)).tracking(12 * 0.18).monospacedDigit()
                    .foregroundStyle(ink.opacity(0.66)).padding(.horizontal, 6)
            }
            row("Screen", keys: "F · C") {
                PanelButton(title: "fullscreen") { hud.onFullscreen() }
                PanelButton(title: "close") { hud.panelOpen = false }
            }
            row("Still", keys: "S") { PanelButton(title: "save picture") { hud.onSaveStill() } }
            row("About", keys: "I") { PanelButton(title: "credits") { hud.creditsOpen = true } }
        }
        .padding(.init(top: 12, leading: 18, bottom: 12, trailing: 8))
        .background(Color(red: 6 / 255, green: 7 / 255, blue: 10 / 255).opacity(0.82))
        .overlay(RoundedRectangle(cornerRadius: 3).stroke(ink.opacity(0.1), lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 3))
        .fixedSize()
    }
}

struct CreditsCard: View {
    @ObservedObject var hud: HUDModel

    private func heading(_ s: String) -> some View {
        Text(s.uppercased()).font(.custom("Helvetica Neue", size: 13)).tracking(13 * 0.22)
            .foregroundStyle(ink.opacity(0.45)).padding(.top, 20).padding(.bottom, 2)
    }
    private func para(_ s: LocalizedStringKey) -> some View {
        Text(s).font(.custom("Helvetica Neue", size: 15).weight(.light)).tracking(0.4).lineSpacing(5)
            .foregroundStyle(ink.opacity(0.8)).tint(ink.opacity(0.95))
            .fixedSize(horizontal: false, vertical: true).padding(.top, 8)
    }

    var body: some View {
        ZStack {
            Color(red: 3 / 255, green: 4 / 255, blue: 6 / 255).opacity(0.6)
                .contentShape(Rectangle())
                .onTapGesture { hud.creditsOpen = false }
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text("CASE STUDY HOUSE Nº 22").font(.custom("Helvetica Neue", size: 21).weight(.ultraLight)).tracking(21 * 0.3)
                        .foregroundStyle(ink.opacity(0.86)).padding(.bottom, 4)
                    para("Dusk over Los Angeles from the living room of the Stahl House, drawn from the real map in light.")
                    Text("© 2026 Vincent Bruijn").font(.custom("Helvetica Neue", size: 15).weight(.light))
                        .foregroundStyle(ink.opacity(0.86)).padding(.top, 16)
                    para("The code is released under the MIT License.")
                    heading("Map data")
                    para("Streets, buildings, land use and places: © [Overture Maps Foundation](https://overturemaps.org) and © [OpenStreetMap contributors](https://www.openstreetmap.org/copyright), under the Open Database License (ODbL) and CDLA Permissive 2.0. The data shipped with this app is derived from them and stays under those licenses.")
                    para("Elevation: [Terrain Tiles on AWS](https://registry.opendata.aws/terrain-tiles/) (Mapzen), from USGS 3DEP, SRTM, GMTED2010 and ETOPO1.")
                    heading("Software")
                    para("Drawn with Metal. A native rebuild of the [three.js](https://threejs.org) piece of the same name.")
                    heading("The house")
                    para("The Stahl House, Case Study House Nº 22, was designed by Pierre Koenig (1959–60). The model here is a simplified, approximate homage built on its real footprint. This is an independent work, not affiliated with or endorsed by the Stahl House.")
                    para("With a debt to Julius Shulman's 1960 photograph of the living room at night, Alex Israel's aerial night paintings and David Hockney's Los Angeles.")
                    Button { hud.creditsOpen = false } label: {
                        Text("CLOSE").font(.custom("Helvetica Neue", size: 13)).tracking(13 * 0.22)
                            .foregroundStyle(ink.opacity(0.66)).padding(.vertical, 4)
                            .overlay(alignment: .bottom) { Rectangle().fill(ink.opacity(0.5)).frame(height: 1) }
                    }
                    .buttonStyle(.plain).focusable(false).padding(.top, 26)
                }
                .padding(.init(top: 36, leading: 40, bottom: 30, trailing: 40))
            }
            .frame(maxWidth: 680)
            .fixedSize(horizontal: false, vertical: true)
            .background(Color(red: 6 / 255, green: 7 / 255, blue: 10 / 255).opacity(0.9))
            .overlay(RoundedRectangle(cornerRadius: 3).stroke(ink.opacity(0.1), lineWidth: 1))
            .clipShape(RoundedRectangle(cornerRadius: 3))
            .padding(20)
        }
    }
}
