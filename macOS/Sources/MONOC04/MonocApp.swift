import SwiftUI

@MainActor
final class MonocAppDelegate: NSObject, NSApplicationDelegate {
    let controller = Controller()
    private var quitting = false

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard !quitting else { return .terminateLater }
        quitting = true
        Task {
            await controller.prepareToQuit()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}

@main
struct MonocApp: App {
    @NSApplicationDelegateAdaptor(MonocAppDelegate.self) private var appDelegate
    @AppStorage("interfaceZoom") private var interfaceZoom = 100

    var body: some Scene {
        Window("MONOC-04", id: "control") {
            ControlPanel(controller: appDelegate.controller, textZoom: interfaceZoom)
                .frame(minWidth: 850, minHeight: 575)
        }
        .defaultSize(width: 940, height: 610)
        .windowResizability(.contentMinSize)
        .commands {
            CommandMenu("Vista") {
                Button("Ingrandisci") { changeZoom(by: 10) }
                    .keyboardShortcut("+", modifiers: .command)
                Button("Ingrandisci (tasto =)") { changeZoom(by: 10) }
                    .keyboardShortcut("=", modifiers: .command)
                Button("Riduci") { changeZoom(by: -10) }
                    .keyboardShortcut("-", modifiers: .command)
                Button("Dimensione normale") { interfaceZoom = 100 }
                    .keyboardShortcut("0", modifiers: .command)
            }
        }
    }

    private func changeZoom(by amount: Int) {
        interfaceZoom = min(160, max(80, interfaceZoom + amount))
    }
}

private struct TextSizedButtonStyle: ButtonStyle {
    let font: Font
    var prominent = false
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 6)
        configuration.label
            .font(font)
            .foregroundStyle(prominent ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background {
                if prominent {
                    shape.fill(.tint)
                } else {
                    shape.fill(.white.opacity(configuration.isPressed ? 0.18 : 0.08))
                }
            }
            .overlay { shape.strokeBorder(.white.opacity(0.13)) }
            .opacity(isEnabled ? (configuration.isPressed && prominent ? 0.8 : 1) : 0.5)
            .contentShape(shape)
    }
}

struct ControlPanel: View {
    @ObservedObject var controller: Controller
    let textZoom: Int
    @State private var section = "Calibrazione"
    @State private var selected = 0
    @State private var draft = Axis(id: 0)
    @State private var lidDraft = LidLimits()
    @State private var showLidSearchLimits = false
    @State private var position = 0.0
    @State private var confirmUpdate = false
    @State private var confirmArm = false
    @State private var armAll = false
    @State private var macroDraft: MotionMacro?
    @State private var macroCode: String?
    @State private var macroPose = 0

    private let accent = Color(red: 1, green: 0.32, blue: 0.27)
    private var currentPulse: Int? {
        guard let command = controller.servoCommand, command.axis == selected else { return nil }
        return command.pulse
    }

    private func textFont(_ size: CGFloat, weight: Font.Weight = .regular, design: Font.Design = .default) -> Font {
        let factor = CGFloat(min(160, max(80, textZoom))) / 100
        return .system(size: size * factor, weight: weight, design: design)
    }

    private func buttonRow<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(content: content)
            VStack(alignment: .leading, content: content)
        }
        .buttonStyle(TextSizedButtonStyle(font: textFont(13)))
    }

    private func iconLabel(_ title: String, icon: String) -> some View {
        HStack(spacing: 7) {
            Image(systemName: icon).font(.system(size: 13))
            Text(title)
        }
    }

    private var ready: Bool { controller.version != nil && controller.pcaReady && !controller.busy }

    var body: some View {
        VStack(spacing: 0) {
            header.padding(20)
            if let update = controller.firmwareUpdate {
                firmwareUpdatePanel(update)
                    .padding(.horizontal, 20)
                    .padding(.bottom, 16)
            }
            Divider()
            HStack(spacing: 0) {
                sidebar.frame(width: 224)
                Divider()
                ScrollView {
                    pane.frame(maxWidth: .infinity, alignment: .topLeading)
                        .padding(28)
                }
            }
            Divider()
            HStack {
                Text(controller.status).foregroundStyle(.secondary)
                Spacer()
                Text("APP \(controller.appVersion)").monospaced().foregroundStyle(.secondary)
            }
            .font(textFont(11)).padding(14)
        }
        .font(textFont(13))
        .background(Color(red: 0.08, green: 0.09, blue: 0.11))
        .preferredColorScheme(.dark)
        .tint(accent)
        .onAppear { controller.refresh() }
        .onChange(of: selected) { _, value in
            draft = controller.axes[value]
            showLidSearchLimits = false
            if let command = controller.servoCommand, command.axis == value {
                position = Double(command.percentage)
            } else {
                position = value == 2 && controller.lid?.valid == true ? 100 : 0
            }
        }
        .onChange(of: controller.lid) { _, value in
            lidDraft = value ?? LidLimits()
            if selected == 2 { position = value?.valid == true ? 100 : 0 }
        }
        .onChange(of: controller.axes.map { "\($0.low)/\($0.center)/\($0.high)/\($0.speed)/\($0.reversed)/\($0.saved)" }) {
            draft = controller.axes[selected]
        }
        .confirmationDialog("Abilitare il movimento?", isPresented: $confirmArm) {
            Button("Abilita") {
                position = selected == 2 && controller.lid?.valid == true ? 100 : 0
                let axis = selected
                Task { await controller.send(armAll ? "ARM ALL" : "ARM \(axis)", armState: armAll ? -2 : axis) }
            }
        } message: {
            Text(controller.lid?.valid == true && (armAll || selected == 2)
                ? "All’abilitazione la palpebra va in posizione aperta."
                : "All’abilitazione i servo attivi ricevono subito il comando di centro.")
        }
        .confirmationDialog("Aggiornare il firmware di MONOC?", isPresented: $confirmUpdate) {
            Button("Aggiorna firmware") { Task { await controller.updateFirmware() } }
        } message: {
            Text("I servo verranno disabilitati. Lascia collegato il cavo USB fino al riavvio.")
        }
    }

    private func firmwareUpdatePanel(_ update: FirmwareUpdateStatus) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                iconLabel("Firmware ESP32-C3 · v\(update.version)", icon: "cpu")
                    .font(textFont(13, weight: .semibold))
                Spacer()
                if update.phase.finished {
                    Button("Chiudi") { controller.firmwareUpdate = nil }
                }
            }
            switch update.phase {
            case .transferring(let sent, let total):
                let fraction = Double(sent) / Double(total)
                ProgressView(value: fraction) {
                    Text(update.phase.title)
                } currentValueLabel: {
                    Text(fraction.formatted(.percent.precision(.fractionLength(0))))
                        .monospacedDigit()
                }
            case .completed:
                iconLabel(update.phase.title, icon: "checkmark.circle.fill")
                    .foregroundStyle(.green)
            case .failed(let reason):
                iconLabel(update.phase.title, icon: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                Text(reason).foregroundStyle(.secondary)
            default:
                ProgressView { Text(update.phase.title) }
                    .progressViewStyle(.linear)
            }
            if !update.phase.finished {
                Text("Lascia collegato il cavo USB fino alla verifica della versione.")
                    .font(textFont(11))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
        .overlay {
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(.white.opacity(0.12))
        }
        .accessibilityElement(children: .contain)
    }

    private var header: some View {
        HStack(spacing: 14) {
            ZStack {
                Circle().strokeBorder(accent.opacity(0.35), lineWidth: 2).frame(width: 43, height: 43)
                Circle().strokeBorder(accent, lineWidth: 1).frame(width: 28, height: 28)
                Circle().fill(accent).frame(width: 12, height: 12)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text("MONOC–04").font(textFont(24, weight: .bold, design: .monospaced))
                Text(controller.version.map { "ESP32-C3  /  FW \($0)" } ?? "ESP32-C3  /  OFFLINE")
                    .font(textFont(11, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if controller.version == nil {
                Picker("Porta USB", selection: $controller.selectedPort) {
                    if controller.ports.isEmpty { Text("Nessuna porta USB").tag("") }
                    ForEach(controller.ports, id: \.self) { Text($0.replacingOccurrences(of: "/dev/cu.", with: "")).tag($0) }
                }.frame(width: 235)
                Button { controller.refresh() } label: { Image(systemName: "arrow.clockwise").font(.system(size: 13)) }
                    .help("Aggiorna elenco porte USB")
                Button("Connetti") { Task { await controller.connect() } }
                    .disabled(controller.selectedPort.isEmpty || controller.busy)
            } else {
                Button("Disconnetti") { Task { await controller.disconnect() } }
                    .disabled(controller.busy)
            }
            Button("STOP", role: .destructive) {
                Task { await controller.send("STOP", stops: true) }
            }
            .buttonStyle(TextSizedButtonStyle(font: textFont(13, weight: .semibold), prominent: true))
            .tint(accent)
            .keyboardShortcut(.escape, modifiers: [])
            .disabled(controller.version == nil || controller.busy)
        }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 12) {
            navigation("Calibrazione", icon: "slider.horizontal.3")
            if section == "Calibrazione" {
                ForEach(controller.axes) { axis in
                    Button {
                        selected = axis.id
                    } label: {
                        HStack(spacing: 9) {
                            Circle().fill(axis.saved ? accent : .gray.opacity(0.5)).frame(width: 6, height: 6)
                            Text(axis.name)
                            Spacer()
                        }
                        .padding(.horizontal, 12).padding(.vertical, 7)
                        .background(selected == axis.id ? accent.opacity(0.15) : .clear, in: RoundedRectangle(cornerRadius: 7))
                    }
                    .buttonStyle(.plain)
                    .padding(.leading, 7)
                }
            }
            navigation("Animazioni", icon: "waveform.path")
            navigation("Aggiornamenti", icon: "arrow.down.circle")
            Spacer()
        }
        .padding(15)
    }

    private func navigation(_ name: String, icon: String) -> some View {
        Button {
            section = name
        } label: {
            iconLabel(name, icon: icon)
                .font(textFont(13, weight: .semibold))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(9)
                .background(section == name ? .white.opacity(0.08) : .clear, in: RoundedRectangle(cornerRadius: 8))
        }.buttonStyle(.plain)
    }

    @ViewBuilder private var pane: some View {
        switch section {
        case "Calibrazione":
            if selected == 2 && controller.lid != nil && !showLidSearchLimits { eyelid }
            else { calibration }
        case "Animazioni": animations
        default: updates
        }
    }

    private var calibration: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text(draft.name).font(textFont(26, weight: .bold))
            Text("PCA9685  /  CANALE \(selected)").font(textFont(11, design: .monospaced)).foregroundStyle(accent)
            HStack(spacing: 14) {
                number("Minimo · µs", $draft.low)
                number("Centro · µs", $draft.center)
                number("Massimo · µs", $draft.high)
                number("Velocità · µs/s", $draft.speed)
            }
            Toggle("Inverti verso", isOn: $draft.reversed)
            if showLidSearchLimits {
                Button("Torna ai finecorsa della palpebra") { showLidSearchLimits = false }
            }
            Button("Salva nel C3") {
                let value = draft
                Task { await controller.save(value) }
            }.disabled(!ready || controller.armed != nil || !draft.valid)
            if draft.low >= draft.center || draft.high <= draft.center {
                Text("Il minimo deve essere sotto il centro e il massimo sopra.")
                    .foregroundStyle(accent)
                    .font(textFont(11))
            }
            Divider()
            HStack {
                Text("Posizione di prova").font(textFont(13, weight: .semibold))
                Spacer()
                Text("\(Int(position))%").monospacedDigit()
            }
            pulseReadout
            Slider(value: $position, in: -100...100, step: 1) { editing in
                if !editing { move(Int(position)) }
            }
            .disabled(!ready || controller.armed != selected)
            buttonRow {
                Button("Abilita questo asse") {
                    armAll = false
                    confirmArm = true
                }.disabled(!ready || controller.armed != nil)
                Button("Prova posizione") { move(Int(position)) }
                    .disabled(!ready || controller.armed != selected)
                Button("Imposta minimo") {
                    if let currentPulse { draft.low = currentPulse }
                }.disabled(!ready || controller.armed != selected || currentPulse == nil)
                Button("Imposta massimo") {
                    if let currentPulse { draft.high = currentPulse }
                }.disabled(!ready || controller.armed != selected || currentPulse == nil)
                Button("Centra") {
                    position = 0
                    move(0)
                }.disabled(!ready || controller.armed != selected)
            }
        }
    }

    private var eyelid: some View {
        let normalized = controller.lid?.valid == true
        let canMove = ready && (controller.armed == 2 || (normalized && controller.armed == -2))
        return VStack(alignment: .leading, spacing: 16) {
            Text("Palpebra").font(textFont(26, weight: .bold))
            Text("PCA9685  /  CANALE 2").font(textFont(11, design: .monospaced)).foregroundStyle(accent)
            HStack(spacing: 14) {
                number("Chiusa · µs", $lidDraft.closed)
                number("Aperta · µs", $lidDraft.open)
            }
            Button("Salva nel C3") {
                let limits = lidDraft
                Task { await controller.saveLid(limits) }
            }
            .disabled(!ready || controller.armed != nil || !lidDraft.valid)
            Divider()
            HStack {
                Text(normalized ? "Apertura" : "Ricerca finecorsa").font(textFont(13, weight: .semibold))
                Spacer()
                Text("\(Int(position))%")
                    .monospacedDigit()
            }
            pulseReadout
            Slider(value: $position, in: (normalized ? 0.0 : -100.0)...100, step: 1) { editing in
                if !editing { move(Int(position)) }
            }
            .disabled(!canMove)
            buttonRow {
                Button("Abilita palpebra") {
                    armAll = false
                    confirmArm = true
                }.disabled(!ready || controller.armed != nil)
                if normalized {
                    ForEach([0, 50, 100], id: \.self) { value in
                        Button("\(value)%") {
                            position = Double(value)
                            move(value)
                        }.disabled(!canMove)
                    }
                } else {
                    Button("Limiti di ricerca") { showLidSearchLimits = true }
                        .disabled(controller.armed != nil)
                }
                Button("Usa come chiusa") {
                    if let currentPulse { lidDraft.closed = currentPulse }
                }.disabled(!ready || controller.armed != 2 || currentPulse == nil)
                Button("Usa come aperta") {
                    if let currentPulse { lidDraft.open = currentPulse }
                }.disabled(!ready || controller.armed != 2 || currentPulse == nil)
            }
            Text(normalized ? "0% chiusa · 50% socchiusa · 100% aperta"
                : "Prova i due finecorsa, memorizzali, poi premi STOP e salva.")
                .foregroundStyle(.secondary)
        }
    }

    private var pulseReadout: some View {
        HStack {
            Text("Impulso comandato")
            Spacer()
            Text(currentPulse.map { "\($0) µs" } ?? "—")
                .monospacedDigit()
                .accessibilityLabel(currentPulse.map { "\($0) microsecondi" } ?? "Uscita non attiva")
        }
        .font(textFont(12))
        .foregroundStyle(currentPulse == nil ? Color.secondary : accent)
    }

    private func move(_ value: Int) {
        let axis = selected
        Task { await controller.move(axis: axis, percentage: value) }
    }

    private func number(_ label: String, _ value: Binding<Int>) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(label).font(textFont(11)).foregroundStyle(.secondary)
            TextField(label, value: value, format: .number.grouping(.never))
                .font(textFont(15, design: .monospaced))
                .textFieldStyle(.roundedBorder)
        }
    }

    private var animations: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text("Animazioni").font(textFont(26, weight: .bold))
            Text("Salva la calibrazione dei cinque assi prima di abilitare l’intera testa.")
                .foregroundStyle(.secondary)
            Button("Abilita tutti gli assi") {
                armAll = true
                confirmArm = true
            }.buttonStyle(TextSizedButtonStyle(font: textFont(13)))
            .disabled(!ready || controller.armed != nil || !controller.axes.allSatisfy { axis in
                if axis.id == 2, let lid = controller.lid { return lid.valid }
                return axis.saved
            })
            Divider()
            buttonRow {
                action("Sbatti la palpebra", "PLAY BLINK")
                if controller.lid?.valid == true {
                    Button("Palpebra al 50%") { Task { await controller.move(axis: 2, percentage: 50) } }
                }
                action("Scansione", "PLAY SCAN")
                action("Posa neutra", "NEUTRAL")
            }.disabled(!ready || controller.armed != -2)
            buttonRow {
                action("Accendi pupilla", "LED 0")
                action("Spegni pupilla", "LED 1")
            }.disabled(!ready || (controller.armed == nil && !controller.supportsIndependentPupil))
            Divider()
            AutoplayEditor(controller: controller, font: textFont(13))
            Divider()
            MacroEditor(controller: controller, font: textFont(13),
                        draft: $macroDraft, savedCode: $macroCode, selectedPose: $macroPose)
        }
    }

    private func action(_ label: String, _ command: String) -> some View {
        Button(label) { Task { await controller.send(command) } }
    }

    private var updates: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text("Aggiornamenti").font(textFont(26, weight: .bold))
            Text("GitHub Releases  /  mavrizio/MONOC-04").foregroundStyle(.secondary)
            Button("Controlla aggiornamenti") { Task { await controller.checkRelease() } }
                .disabled(controller.busy)
            if let release = controller.release {
                Text("Release disponibile \(release.tagName)").font(textFont(13, weight: .semibold))
                Button("Scarica e apri il DMG") { Task { await controller.downloadApp() } }
                    .disabled(controller.busy || !release.isNewer(than: controller.appVersion) || release.asset("MONOC-04-macOS.dmg") == nil)
                Button("Aggiorna ESP32-C3") { confirmUpdate = true }
                    .disabled(controller.busy || !release.isNewer(than: controller.version ?? "") || release.asset("MONOC-04-esp32c3.bin") == nil)
            }
        }
    }
}
