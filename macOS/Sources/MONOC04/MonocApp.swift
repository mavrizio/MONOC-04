import SwiftUI

@main
struct MonocApp: App {
    var body: some Scene {
        WindowGroup("MONOC-04") { ControlPanel() }
            .defaultSize(width: 940, height: 610)
            .windowResizability(.contentMinSize)
    }
}

struct ControlPanel: View {
    @StateObject private var controller = Controller()
    @State private var section = "Calibrazione"
    @State private var selected = 0
    @State private var draft = Axis(id: 0)
    @State private var position = 0.0
    @State private var confirmUpdate = false
    @State private var confirmArm = false
    @State private var armAll = false

    private let accent = Color(red: 1, green: 0.32, blue: 0.27)
    private var ready: Bool { controller.version != nil && controller.pcaReady && !controller.busy }

    var body: some View {
        VStack(spacing: 0) {
            header.padding(20)
            Divider()
            HStack(spacing: 0) {
                sidebar.frame(width: 224)
                Divider()
                pane.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .padding(28)
            }
            Divider()
            HStack {
                Text(controller.status).foregroundStyle(.secondary)
                Spacer()
                if let progress = controller.progress {
                    ProgressView(value: progress).frame(width: 145)
                    Text(progress.formatted(.percent.precision(.fractionLength(0)))).monospacedDigit()
                }
                Text("APP \(controller.appVersion)").monospaced().foregroundStyle(.secondary)
            }
            .font(.caption).padding(14)
        }
        .background(Color(red: 0.08, green: 0.09, blue: 0.11))
        .preferredColorScheme(.dark)
        .tint(accent)
        .frame(minWidth: 850, minHeight: 575)
        .onAppear { controller.refresh() }
        .onChange(of: selected) { _, value in
            draft = controller.axes[value]
            position = 0
        }
        .onChange(of: controller.axes.map { "\($0.low)/\($0.center)/\($0.high)/\($0.speed)/\($0.reversed)/\($0.saved)" }) {
            draft = controller.axes[selected]
        }
        .confirmationDialog("Abilitare il movimento?", isPresented: $confirmArm) {
            Button("Abilita") {
                position = 0
                let axis = selected
                Task { await controller.send(armAll ? "ARM ALL" : "ARM \(axis)", armState: armAll ? -2 : axis) }
            }
        } message: {
            Text("All’abilitazione i servo attivi ricevono subito il comando di centro.")
        }
        .confirmationDialog("Aggiornare il firmware di MONOC?", isPresented: $confirmUpdate) {
            Button("Aggiorna firmware") { Task { await controller.updateFirmware() } }
        } message: {
            Text("I servo verranno disabilitati. Lascia collegato il cavo USB fino al riavvio.")
        }
    }

    private var header: some View {
        HStack(spacing: 14) {
            ZStack {
                Circle().strokeBorder(accent.opacity(0.35), lineWidth: 2).frame(width: 43, height: 43)
                Circle().strokeBorder(accent, lineWidth: 1).frame(width: 28, height: 28)
                Circle().fill(accent).frame(width: 12, height: 12)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text("MONOC–04").font(.system(size: 24, weight: .bold, design: .monospaced))
                Text(controller.version.map { "ESP32-C3  /  FW \($0)" } ?? "ESP32-C3  /  OFFLINE")
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if controller.version == nil {
                Picker("Porta USB", selection: $controller.selectedPort) {
                    if controller.ports.isEmpty { Text("Nessuna porta USB").tag("") }
                    ForEach(controller.ports, id: \.self) { Text($0.replacingOccurrences(of: "/dev/cu.", with: "")).tag($0) }
                }.frame(width: 235)
                Button { controller.refresh() } label: { Image(systemName: "arrow.clockwise") }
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
            .buttonStyle(.borderedProminent)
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
            Label(name, systemImage: icon)
                .font(.headline)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(9)
                .background(section == name ? .white.opacity(0.08) : .clear, in: RoundedRectangle(cornerRadius: 8))
        }.buttonStyle(.plain)
    }

    @ViewBuilder private var pane: some View {
        switch section {
        case "Calibrazione": calibration
        case "Animazioni": animations
        default: updates
        }
    }

    private var calibration: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text(draft.name).font(.largeTitle.bold())
            Text("PCA9685  /  CANALE \(selected)").font(.system(.caption, design: .monospaced)).foregroundStyle(accent)
            HStack(spacing: 14) {
                number("Minimo · µs", $draft.low)
                number("Centro · µs", $draft.center)
                number("Massimo · µs", $draft.high)
                number("Velocità · µs/s", $draft.speed)
            }
            Toggle("Inverti verso", isOn: $draft.reversed)
            Button("Salva nel C3") {
                let value = draft
                Task { await controller.save(value) }
            }.disabled(!ready || controller.armed != nil || !draft.valid)
            Divider()
            HStack {
                Text("Posizione di prova").font(.headline)
                Spacer()
                Text("\(Int(position))%").monospacedDigit()
            }
            Slider(value: $position, in: -100...100, step: 1) { editing in
                if !editing { move(Int(position)) }
            }
            .disabled(!ready || controller.armed != selected)
            HStack {
                Button("Abilita questo asse") {
                    armAll = false
                    confirmArm = true
                }.disabled(!ready || controller.armed != nil)
                Button("Prova posizione") { move(Int(position)) }
                    .disabled(!ready || controller.armed != selected)
                Button("Centra") {
                    position = 0
                    move(0)
                }.disabled(!ready || controller.armed != selected)
            }
        }
    }

    private func move(_ value: Int) {
        let axis = selected
        Task { await controller.send("MOVE \(axis) \(value)") }
    }

    private func number(_ label: String, _ value: Binding<Int>) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            TextField(label, value: value, format: .number.grouping(.never))
                .font(.system(.title3, design: .monospaced))
                .textFieldStyle(.roundedBorder)
        }
    }

    private var animations: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text("Animazioni").font(.largeTitle.bold())
            Text("Salva la calibrazione dei cinque assi prima di abilitare l’intera testa.")
                .foregroundStyle(.secondary)
            Button("Abilita tutti gli assi") {
                armAll = true
                confirmArm = true
            }.disabled(!ready || controller.armed != nil || !controller.axes.allSatisfy(\.saved))
            Divider()
            HStack {
                action("Sbatti la palpebra", "PLAY BLINK")
                action("Scansione", "PLAY SCAN")
                action("Posa neutra", "NEUTRAL")
            }.disabled(!ready || controller.armed != -2)
            HStack {
                action("Accendi pupilla", "LED 1")
                action("Spegni pupilla", "LED 0")
            }.disabled(!ready || controller.armed == nil)
        }
    }

    private func action(_ label: String, _ command: String) -> some View {
        Button(label) { Task { await controller.send(command) } }
    }

    private var updates: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text("Aggiornamenti").font(.largeTitle.bold())
            Text("GitHub Releases  /  mavrizio/MONOC-04").foregroundStyle(.secondary)
            Button("Controlla aggiornamenti") { Task { await controller.checkRelease() } }
                .disabled(controller.busy)
            if let release = controller.release {
                Text("Release disponibile \(release.tagName)").font(.headline)
                Button("Scarica e apri il DMG") { Task { await controller.downloadApp() } }
                    .disabled(controller.busy || !release.isNewer(than: controller.appVersion) || release.asset("MONOC-04-macOS.dmg") == nil)
                Button("Aggiorna ESP32-C3") { confirmUpdate = true }
                    .disabled(controller.busy || !release.isNewer(than: controller.version ?? "") || release.asset("MONOC-04-esp32c3.bin") == nil)
            }
        }
    }
}
