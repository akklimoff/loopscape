import SwiftUI
import UniformTypeIdentifiers

extension Color {
    init(_ color: SIMD3<Float>) {
        self.init(.sRGB, red: Double(color.x), green: Double(color.y), blue: Double(color.z))
    }

    static let dim = Color.white.opacity(0.62)
    static let lift = Color.white.opacity(0.09)
    static let liftMore = Color.white.opacity(0.17)
}

struct PanelView: View {
    static let size = CGSize(width: 344, height: 444)
    static let libraryHeight: CGFloat = 580
    static let pictureSize = CGSize(width: 344, height: 244)

    @ObservedObject var model: PanelModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isDropTarget = false

    private var state: PanelState { model.state }
    private var isCompact: Bool { model.page == .library }
    private var accent: Color { Color(model.tint.accent) }
    private var showsDisplays: Bool { state.displays.count > 1 && state.shown == .pack }

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color(model.tint.ground)
            if model.page == .settings {
                PanelSettings(model: model, accent: accent).padding(.bottom, 60).transition(.opacity)
            } else if state.isEmpty {
                emptyLibrary
            } else {
                picture
                if isCompact {
                    PanelLibrary(model: model, accent: accent)
                        .padding(.top, showsDisplays ? 116 : 80)
                        .padding(.bottom, 60)
                        .transition(.opacity)
                }
                header
                if showsDisplays { displays }
                if !isCompact { controls.transition(.opacity) }
            }
            footer.frame(maxHeight: .infinity, alignment: .bottom)
            if isDropTarget { dropHint }
        }
        .foregroundColor(.white)
        .font(.system(size: 13))
        .animation(reduceMotion ? nil : .easeOut(duration: 0.25), value: model.page)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.45), value: model.tint)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.3), value: state.title)
        .onDrop(of: [.fileURL], isTargeted: $isDropTarget, perform: drop)
        .ignoresSafeArea()
    }

    private var picture: some View {
        let size = isCompact ? CGSize(width: 92, height: 52) : Self.pictureSize
        return ZStack {
            if let art = model.art {
                Color.clear.overlay(Image(decorative: art.image, scale: 2).resizable().scaledToFill())
            }
            LivePreview(source: model.source, curtain: model.curtain)
            if state.isPaused { Color.black.opacity(0.4) }
            LinearGradient(colors: [Color(model.tint.ground).opacity(0), Color(model.tint.ground)],
                           startPoint: UnitPoint(x: 0.5, y: 0.45), endPoint: UnitPoint(x: 0.5, y: 0.985))
                .opacity(isCompact ? 0 : 1)
        }
        .frame(width: size.width, height: size.height)
        .clipShape(RoundedRectangle(cornerRadius: isCompact ? 9 : 0, style: .continuous))
        .offset(x: isCompact ? 16 : 0, y: isCompact ? 16 : 0)
        .accessibilityHidden(true)
    }

    private var header: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(state.title).font(.system(size: isCompact ? 15 : 19, weight: .bold)).lineLimit(1).help(state.title)
                    .contentTransition(.opacity)
                HStack(spacing: 7) {
                    Text(model.notice ?? state.status.text).foregroundColor(.dim).lineLimit(1)
                        .help(model.notice ?? state.status.text)
                    if model.notice == nil { statusAction }
                }
            }
            Spacer(minLength: 0)
            more
        }
        .frame(width: Self.size.width - (isCompact ? 120 : 18) - 14)
        .offset(x: isCompact ? 120 : 18, y: isCompact ? 22 : 234)
    }

    @ViewBuilder private var statusAction: some View {
        if let action = state.status.action {
            Button(action.title) { model.perform(.status(action)) }
                .buttonStyle(.plain).font(.system(size: 13, weight: .semibold)).foregroundColor(accent)
                .fixedSize()
        }
    }

    private var searchAgain: some View {
        Button(Lang.t("Look for a clip again", "Поискать клип ещё раз")) { model.perform(.searchAgain) }
            .disabled(state.mustWaitToSearch)
    }

    private var more: some View {
        Menu {
            if state.shown == .pack {
                if state.canSearchAgain { searchAgain }
                Button(Lang.t("Show file in Finder", "Показать файл в Finder")) { model.perform(.revealPack) }
                if state.hasOwnPack {
                    Button(Lang.t("Same as the other displays", "Как на остальных мониторах")) { model.perform(.followOthers) }
                }
            } else {
                if state.video != nil {
                    Button(Lang.t("Open on YouTube", "Открыть на YouTube")) { model.perform(.openVideo) }
                }
                if state.canSearchAgain { searchAgain }
                Divider()
                Button(Lang.t("Switch clips off", "Выключить клипы")) { model.perform(.toggleClips) }
            }
        } label: {
            Image(systemName: "ellipsis").font(.system(size: 15, weight: .bold)).frame(width: 32, height: 32)
                .contentShape(Circle())
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
        .hoverFill(Circle())
        .accessibilityLabel(Lang.t("More", "Ещё"))
    }

    private var displays: some View {
        HStack(spacing: 0) {
            display(Lang.t("All", "Все"), nil)
            ForEach(state.displays) { display($0.name, $0.id) }
        }
        .padding(2)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(isCompact ? Color.lift : .black.opacity(0.6)))
        .frame(maxWidth: Self.size.width - 28, alignment: .leading)
        .offset(x: isCompact ? 16 : 12, y: isCompact ? 80 : 12)
    }

    private func display(_ name: String, _ id: String?) -> some View {
        let isChosen = state.target == id
        return Button { model.perform(.target(display: id)) } label: {
            Text(name).font(.system(size: 12, weight: .medium)).lineLimit(1).truncationMode(.middle).padding(.horizontal, 10).frame(height: 24)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(.white.opacity(isChosen ? 0.24 : 0)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundColor(.white.opacity(isChosen ? 1 : 0.8))
        .help(name)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }

    private var controls: some View {
        VStack(spacing: 0) {
            if state.shown == .pack {
                HStack(spacing: 34) {
                    if state.packs.count > 1 {
                        transport("backward.fill", 21, Lang.t("Previous wallpaper", "Предыдущий фон"), .previous)
                    }
                    transport(state.isPaused ? "play.fill" : "pause.fill", 30,
                              state.isPaused ? Lang.t("Resume", "Продолжить") : Lang.t("Pause", "Пауза"), .togglePause)
                    if state.packs.count > 1 {
                        transport("forward.fill", 21, Lang.t("Next wallpaper", "Следующий фон"), .next)
                    }
                }
                .frame(height: 44)
            } else if !state.packs.isEmpty {
                Button { model.perform(.returnToPack) } label: {
                    Text(Lang.t("Back to the pack", "Вернуть пак")).font(.system(size: 14, weight: .semibold))
                        .frame(maxWidth: .infinity).frame(height: 40)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.lift))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .hoverFill(RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            Spacer(minLength: 0)
            HStack(spacing: 8) {
                if state.shown == .pack, state.target == nil, state.packs.count > 1 { rotation }
                Button { model.perform(.toggleClips) } label: {
                    chip("music.note", state.hasClips ? Lang.t("Clips on", "Клипы включены") : Lang.t("Clips off", "Клипы выключены"),
                         isOn: state.hasClips)
                }
                .buttonStyle(.plain).hoverFill(Capsule())
                .accessibilityAddTraits(state.hasClips ? .isSelected : [])
            }
        }
        .frame(width: Self.size.width - 36, height: 88)
        .offset(x: 18, y: 294)
    }

    private func transport(_ symbol: String, _ size: CGFloat, _ label: String, _ action: PanelAction) -> some View {
        Button { model.perform(action) } label: {
            Image(systemName: symbol).font(.system(size: size)).frame(width: 48, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .hoverFill(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .help(label).accessibilityLabel(label)
    }

    private var rotation: some View {
        Menu {
            Picker(Lang.t("Interval", "Интервал"), selection: Binding(get: { state.minutes },
                                                                     set: { model.perform(.rotate(minutes: $0)) })) {
                Text(Lang.t("Don't change", "Не менять")).tag(0)
                ForEach([5, 15, 30, 60], id: \.self) { Text(Lang.t("Every \($0) min", "Каждые \($0) мин")).tag($0) }
            }
            .pickerStyle(.inline).labelsHidden()
        } label: {
            chip("arrow.clockwise", state.minutes > 0 ? Lang.t("\(state.minutes) min", "\(state.minutes) мин")
                                                      : Lang.t("No rotation", "Без смены"), isOn: state.minutes > 0)
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().hoverFill(Capsule())
    }

    private func chip(_ symbol: String, _ text: String, isOn: Bool) -> some View {
        HStack(spacing: 6) {
            Image(systemName: symbol).font(.system(size: 12, weight: .semibold)).foregroundColor(isOn ? accent : .dim)
                .accessibilityHidden(true)
            Text(text).fontWeight(.medium).foregroundColor(isOn ? .white : .dim)
        }
        .padding(.horizontal, 12).frame(height: 30)
        .background(Capsule().fill(Color.lift))
        .contentShape(Capsule())
    }

    private var footer: some View {
        HStack(spacing: 8) {
            footerButton("folder", Lang.t("Open wallpapers folder", "Открыть папку с обоями"), isOn: false) {
                model.perform(.openFolder)
            }
            Spacer()
            if !state.isEmpty {
                footerButton("square.grid.2x2", Lang.t("All wallpapers", "Все обои"), isOn: isCompact) {
                    model.show(isCompact ? .now : .library)
                }
            }
            footerButton("gearshape", Lang.t("Settings", "Настройки"), isOn: model.page == .settings) {
                model.show(model.page == .settings ? .now : .settings)
            }
            .overlay(alignment: .topTrailing) {
                if state.update != .none, model.page != .settings {
                    Circle().fill(accent).frame(width: 9, height: 9).allowsHitTesting(false).accessibilityHidden(true)
                }
            }
        }
        .padding(.horizontal, 14).padding(.bottom, 12)
    }

    private func footerButton(_ symbol: String, _ label: String, isOn: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 15, weight: .medium)).frame(width: 36, height: 36)
                .foregroundColor(isOn ? Color(model.tint.ground) : .white)
                .background(Circle().fill(isOn ? .white : Color.lift))
                .contentShape(Circle())
        }
        .buttonStyle(.plain).hoverFill(Circle())
        .help(label).accessibilityLabel(label).accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private var emptyLibrary: some View {
        VStack(spacing: 8) {
            Text(Lang.t("No wallpapers yet", "Обоев пока нет")).font(.system(size: 17, weight: .bold))
            Text(model.notice ?? Lang.t("Drop a video here and it goes straight to the desktop",
                                        "Перетащи сюда видео, и оно сразу появится на рабочем столе"))
                .foregroundColor(.dim).multilineTextAlignment(.center).frame(maxWidth: 230)
            Button { model.perform(.pickVideos) } label: {
                Text(Lang.t("Choose files…", "Выбрать файлы…")).font(.system(size: 14, weight: .semibold))
                    .padding(.horizontal, 18).frame(height: 40)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.liftMore))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain).padding(.top, 8)
            if state.awaitsTools {
                HStack(spacing: 7) {
                    Text(state.status.text).foregroundColor(.dim)
                    statusAction
                }
                .padding(.top, 10)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
            .strokeBorder(.white.opacity(0.28), style: StrokeStyle(lineWidth: 1.5, dash: [5, 4])))
        .padding(EdgeInsets(top: 14, leading: 14, bottom: 62, trailing: 14))
    }

    private var dropHint: some View {
        RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color(model.tint.ground).opacity(0.9))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(accent, lineWidth: 2))
            .overlay(Text(Lang.t("Drop to add", "Отпусти, чтобы добавить")).font(.system(size: 17, weight: .bold)))
            .padding(10)
            .allowsHitTesting(false)
    }

    private func drop(_ items: [NSItemProvider]) -> Bool {
        let group = DispatchGroup()
        var files = [URL?](repeating: nil, count: items.count)
        for (index, item) in items.enumerated() {
            group.enter()
            _ = item.loadObject(ofClass: URL.self) { url, _ in
                DispatchQueue.main.async {
                    files[index] = url
                    group.leave()
                }
            }
        }
        group.notify(queue: .main) { model.perform(.add(files.compactMap { $0 })) }
        return true
    }
}

private struct HoverFill<S: Shape>: ViewModifier {
    let shape: S
    @State private var isHovered = false

    func body(content: Content) -> some View {
        content.background(shape.fill(.white.opacity(isHovered ? 0.1 : 0))).onHover { isHovered = $0 }
    }
}

extension View {
    func hoverFill<S: Shape>(_ shape: S) -> some View { modifier(HoverFill(shape: shape)) }
}
