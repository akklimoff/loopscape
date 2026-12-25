import SwiftUI

struct PanelLibrary: View {
    @ObservedObject var model: PanelModel
    let accent: Color

    private var current: String? { model.state.shown == .pack ? model.state.current : nil }

    var body: some View {
        ScrollViewReader { scroll in
            ScrollView {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible())], spacing: 12) {
                    ForEach(model.state.packs) { pack in
                        PackTile(pack: pack, isCurrent: pack.id == current, accent: accent, pictures: model.pictures) {
                            model.perform(.choose(slug: pack.id))
                        }
                    }
                    add
                }
                .padding(EdgeInsets(top: 6, leading: 16, bottom: 12, trailing: 16))
            }
            .onAppear { if let current { scroll.scrollTo(current, anchor: .center) } }
        }
    }

    private var add: some View {
        Button { model.perform(.pickVideos) } label: {
            VStack(alignment: .leading, spacing: 5) {
                RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.lift).aspectRatio(16 / 9, contentMode: .fit)
                    .overlay(Image(systemName: "plus").font(.system(size: 20, weight: .medium)).foregroundColor(.dim))
                Text(Lang.t("Add a video…", "Добавить видео…")).font(.system(size: 12)).foregroundColor(.dim).lineLimit(1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

private struct PackTile: View {
    /// Crossing the grid on the way to a tile should not start a decoder for each one passed.
    private static let hoverDelay: UInt64 = 180_000_000

    let pack: PanelState.Pack
    let isCurrent: Bool
    let accent: Color
    let pictures: PanelPictures
    let choose: () -> Void
    @State private var art: PanelArt?
    @State private var preview: PackPlayer?
    @State private var isHovered = false

    var body: some View {
        Button(action: choose) {
            VStack(alignment: .leading, spacing: 5) {
                Color.black.opacity(0.35).aspectRatio(16 / 9, contentMode: .fit)
                    .overlay { if let art { Image(decorative: art.image, scale: 2).resizable().scaledToFill() } }
                    .overlay { if let preview { LivePreview(source: .player(preview.player)) } }
                    .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .overlay {
                        if isCurrent {
                            RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(accent, lineWidth: 2).padding(-4)
                        }
                    }
                Text(pack.title).font(.system(size: 12, weight: isCurrent ? .semibold : .regular))
                    .foregroundColor(isCurrent || isHovered ? .white : .dim).lineLimit(1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(pack.title)
        .accessibilityLabel(pack.title)
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
        .onAppear { pictures.load(pack.video, width: 320) { art = $0 } }
        .onHover { isHovered = $0 }
        .task(id: isHovered) {
            guard isHovered else { return preview = nil }
            try? await Task.sleep(nanoseconds: Self.hoverDelay)
            guard !Task.isCancelled else { return }
            let player = PackPlayer(url: pack.video)
            player.player.play()
            preview = player
        }
        .onDisappear { preview = nil }
    }
}

struct PanelSettings: View {
    @ObservedObject var model: PanelModel
    let accent: Color

    private var state: PanelState { model.state }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 13) {
                update
                group(Lang.t("Wallpaper", "Обои")) { transition }
                group(Lang.t("Music", "Музыка")) {
                    row(Lang.t("Music clips", "Клипы к музыке"), note: "Spotify, Apple Music", isOn: state.hasClips, .toggleClips)
                    divider
                    row(Lang.t("Similar video when there is no clip", "Похожее видео, если клипа нет"),
                        isOn: state.findsSimilar, .toggleSimilar).disabled(!state.hasClips)
                    if state.canDrawScenes {
                        divider
                        row(Lang.t("Music scene when there is no video", "Сцена под музыку, если нет видео"),
                            isOn: state.hasScenes, .toggleScenes).disabled(!state.hasClips)
                    }
                }
                group(Lang.t("System", "Система")) {
                    if state.system != .unsupported {
                        systemWallpaper
                        divider
                    }
                    row(Lang.t("Launch at login", "Запускать при входе"),
                        note: state.login == .needsApproval ? Lang.t("Allow it in System Settings", "Разреши в Системных настройках") : nil,
                        isOn: state.login == .on, .toggleLogin)
                    divider
                    row(Lang.t("Update automatically", "Обновлять автоматически"),
                        note: Lang.t("When no music is playing", "Когда музыка не играет"),
                        isOn: state.updatesItself, .toggleUpdates)
                }
                HStack {
                    Text("Loopscape \(state.version)")
                    Spacer()
                    Button(Lang.t("Quit", "Выйти")) { model.perform(.quit) }.buttonStyle(.plain)
                }
                .foregroundColor(.dim)
            }
            .padding(EdgeInsets(top: 16, leading: 18, bottom: 6, trailing: 18))
        }
    }

    private var divider: some View { Rectangle().fill(.white.opacity(0.12)).frame(height: 0.5) }

    private func group<Rows: View>(_ title: String, @ViewBuilder _ rows: () -> Rows) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).font(.system(size: 12, weight: .semibold)).foregroundColor(.dim).padding(.bottom, 4)
                .accessibilityAddTraits(.isHeader)
            rows()
        }
    }

    private func row(_ title: String, note: String? = nil, isOn: Bool, _ action: PanelAction) -> some View {
        Toggle(isOn: Binding(get: { isOn }, set: { _ in model.perform(action) })) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title).fixedSize(horizontal: false, vertical: true)
                if let note { Text(note).font(.system(size: 11)).foregroundColor(.dim) }
            }
        }
        .toggleStyle(PanelSwitch(accent: accent))
        .frame(minHeight: 36)
    }

    @ViewBuilder private var update: some View {
        switch state.update {
        case .none:
            EmptyView()
        case .available(let version):
            updateLine(Lang.t("Version \(version) is out", "Вышла версия \(version)")) {
                link(Lang.t("Update", "Обновить"), .installUpdate)
            }
        case .installing(let percent):
            updateLine(percent < 100 ? Lang.t("Downloading the update… \(percent)%", "Загружаю обновление… \(percent)%")
                                     : Lang.t("Installing the update…", "Устанавливаю обновление…")) {}
        case .failed(let version):
            updateLine(Lang.t("Couldn't update to \(version)", "Не обновилось")) {
                link(Lang.t("Retry", "Повторить"), .installUpdate)
                link(Lang.t("Download", "Скачать"), .openReleasePage)
            }
        }
    }

    private func updateLine<Links: View>(_ text: String, @ViewBuilder _ links: () -> Links) -> some View {
        HStack(spacing: 12) {
            Text(text).lineLimit(1)
            Spacer(minLength: 0)
            links()
        }
        .padding(.horizontal, 12).frame(height: 38)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.lift))
    }

    private func link(_ title: String, _ action: PanelAction) -> some View {
        Button(title) { model.perform(action) }
            .buttonStyle(.plain).font(.system(size: 13, weight: .semibold)).foregroundColor(accent).fixedSize()
    }

    private var transition: some View {
        HStack {
            Text(Lang.t("Transition", "Переход"))
            Spacer()
            Menu {
                Picker("", selection: Binding(get: { state.curtain }, set: { model.perform(.transition($0)) })) {
                    ForEach(CurtainStyle.allCases, id: \.self) { style in
                        if style == .none || CurtainView.isAvailable { Text(style.menuTitle).tag(style) }
                    }
                }
                .pickerStyle(.inline).labelsHidden()
            } label: {
                HStack(spacing: 5) {
                    Text(state.curtain.menuTitle)
                    Image(systemName: "chevron.up.chevron.down").font(.system(size: 9, weight: .semibold)).accessibilityHidden(true)
                }
                .foregroundColor(.dim).contentShape(Rectangle())
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
        }
        .frame(minHeight: 32)
    }

    private var systemNote: String? {
        switch state.system {
        case .on: return Lang.t("On the lock screen too", "Видно и на экране блокировки")
        case .needsPack: return Lang.t("Starts with the first video you add", "Включатся с первым твоим видео")
        case .unsupported, .foreign, .failed: return nil
        }
    }

    @ViewBuilder private var systemWallpaper: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 1) {
                Text(Lang.t("System wallpaper", "Системные обои"))
                if let note = systemNote { Text(note).font(.system(size: 11)).foregroundColor(.dim) }
            }
            Spacer(minLength: 0)
            if state.system == .on { link(Lang.t("Put mine back", "Вернуть мои"), .restorePreviousWallpaper) }
        }
        .frame(minHeight: 36)
        if state.system == .foreign || state.system == .failed {
            Button { model.perform(.showSystemWallpaper) } label: {
                Text(state.system == .foreign
                     ? Lang.t("Another wallpaper is chosen in System Settings. Show Loopscape", "В Настройках выбраны другие обои. Показать Loopscape")
                     : Lang.t("macOS did not load it, a window is shown. Try again", "macOS их не загрузила, показано окно. Повторить"))
                    .font(.system(size: 11, weight: .semibold)).foregroundColor(accent)
                    .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
            }
            .buttonStyle(.plain).padding(.bottom, 6)
        }
    }
}

/// The system switch puts a white knob on the tint, which disappears on an accent this light.
private struct PanelSwitch: ToggleStyle {
    let accent: Color
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            HStack(spacing: 12) {
                configuration.label.frame(maxWidth: .infinity, alignment: .leading)
                Capsule().fill(configuration.isOn ? accent : .white.opacity(0.2)).frame(width: 34, height: 20)
                    .overlay(alignment: configuration.isOn ? .trailing : .leading) {
                        Circle().fill(configuration.isOn ? Color.black.opacity(0.85) : .white).padding(2)
                    }
                    .animation(.easeOut(duration: 0.15), value: configuration.isOn)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(isEnabled ? 1 : 0.4)
        .accessibilityValue(configuration.isOn ? Lang.t("on", "включено") : Lang.t("off", "выключено"))
    }
}
