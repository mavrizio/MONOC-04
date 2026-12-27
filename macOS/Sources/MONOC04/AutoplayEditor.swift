import SwiftUI

struct AutoplaySettings: Equatable {
    var enabled = false
    var seconds = 30
    var codes = ["blink"]

    init() {}

    init?(reply: String) {
        let fields = reply.split(separator: " ")
        guard fields.count == 5, fields[0] == "AUTOPLAY",
              let interval = Int(fields[2]), fields[1] == "0" || fields[1] == "1",
              let mode = Int(fields[3]), (0...2).contains(mode) else { return nil }
        enabled = fields[1] == "1"
        seconds = interval
        codes = fields[4] == "-" ? [] : fields[4].split(separator: ",", omittingEmptySubsequences: false).map(String.init)
        guard valid else { return nil }
    }

    var valid: Bool {
        (1...3_600).contains(seconds) && codes.count <= 8 && (!enabled || !codes.isEmpty) &&
            codes.allSatisfy(Self.validCode)
    }

    static func validCode(_ code: String) -> Bool {
        let bytes = code.utf8
        guard let first = bytes.first, (97...122).contains(first), bytes.count <= 15 else { return false }
        return bytes.allSatisfy { (97...122).contains($0) || (48...57).contains($0) || $0 == 95 }
    }
}

struct StartupAnimation: Equatable {
    var enabled = false
    var code = "blink"

    init() {}

    init?(reply: String) {
        let fields = reply.split(separator: " ")
        guard fields.count == 3, fields[0] == "STARTUP",
              fields[1] == "0" || fields[1] == "1",
              AutoplaySettings.validCode(String(fields[2])) else { return nil }
        enabled = fields[1] == "1"
        code = String(fields[2])
    }
}

struct AutoplayEditor: View {
    @ObservedObject var controller: Controller
    let font: Font

    @AppStorage("motionMacrosV1") private var storedMacros = Data()
    @State private var draft = AutoplaySettings()
    @State private var startup = StartupAnimation()
    @State private var confirmStart = false

    private var library: [MotionMacro] {
        let saved = (try? JSONDecoder().decode([MotionMacro].self, from: storedMacros)) ?? []
        let defaults = MotionMacro.presets.map { preset in saved.first { $0.code == preset.code } ?? preset }
        let codes = Set(defaults.map(\.code))
        return defaults + saved.filter { !codes.contains($0.code) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let saved = controller.startupAnimation {
                startupEditor(saved: saved)
                Divider()
            }
            Text("Playlist autonoma").font(font.weight(.semibold))
            if let settings = controller.autoplaySettings {
                editor(saved: settings)
            } else {
                Text(controller.version == nil ? "Connetti il C3 per configurare la playlist."
                     : "Autoplay richiede il firmware 0.5.0 o successivo.")
                    .foregroundStyle(.secondary)
            }
        }
        .onAppear {
            if let settings = controller.autoplaySettings { draft = settings }
            if let settings = controller.startupAnimation { startup = settings }
        }
        .onChange(of: controller.startupAnimation) { _, value in
            if let value { startup = value }
        }
        .onChange(of: controller.autoplaySettings) { _, value in
            if let value { draft = value }
        }
        .confirmationDialog("Lasciare il robot in modalità autonoma?", isPresented: $confirmStart) {
            Button("Avvia e disconnetti") { Task { await controller.startAutoplay() } }
        } message: {
            Text("Il C3 avvierà la prima animazione tra \(draft.seconds) secondi. Riconnetti l’app per fermare l’autoplay e riprendere il controllo.")
        }
    }

    private func startupEditor(saved: StartupAnimation) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("Animazione di accensione").font(font.weight(.semibold))
            Toggle("Esegui una volta all’accensione", isOn: $startup.enabled)
            Picker("Animazione", selection: $startup.code) {
                if !library.contains(where: { $0.code == startup.code }) {
                    Text(startup.code).tag(startup.code)
                }
                ForEach(library) { macro in
                    Text("\(macro.name) · \(macro.code)").tag(macro.code)
                }
            }
            Button("Salva animazione di accensione") {
                let settings = startup
                Task { await controller.saveStartupAnimation(settings) }
            }
            .disabled(startup == saved || controller.armed != nil || controller.busy)
            Text(controller.armed != nil ? "Ferma gli assi prima di salvare."
                 : "Parte al prossimo riavvio del C3, prima dell’eventuale playlist.")
                .foregroundStyle(.secondary)
        }
    }

    private func editor(saved: AutoplaySettings) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Toggle("Abilita Autoplay", isOn: $draft.enabled)
            HStack {
                Text("Pausa tra le animazioni (s)")
                TextField("Secondi", value: $draft.seconds, format: .number.grouping(.never))
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 80)
            }
            ForEach(Array(draft.codes.enumerated()), id: \.offset) { index, code in
                HStack {
                    Text(library.first { $0.code == code }?.name ?? code)
                    Text(code).monospaced().foregroundStyle(.secondary)
                    Spacer()
                    if draft.codes.count > 1 {
                        Button("Su") { draft.codes.swapAt(index, index - 1) }.disabled(index == 0)
                        Button("Giù") { draft.codes.swapAt(index, index + 1) }.disabled(index + 1 == draft.codes.count)
                    }
                    Button("Rimuovi", role: .destructive) { draft.codes.remove(at: index) }
                }
            }
            Menu("Aggiungi alla playlist") {
                ForEach(library) { macro in
                    Button("\(macro.name) · \(macro.code)") { draft.codes.append(macro.code) }
                }
            }.disabled(draft.codes.count >= 8)
            HStack {
                Button("Salva playlist sul C3") {
                    let settings = draft
                    Task { await controller.saveAutoplay(settings) }
                }.disabled(!draft.valid || draft == saved || controller.armed != nil || controller.busy)
                Button("Avvia e disconnetti") { confirmStart = true }
                    .disabled(draft != saved || !saved.enabled || controller.busy ||
                              !controller.pcaReady || !controller.uncalibratedAxes.isEmpty)
            }
            Text(hint(saved: saved)).foregroundStyle(.secondary)
        }
    }

    private func hint(saved: AutoplaySettings) -> String {
        if controller.armed != nil { return "Premi STOP prima di salvare la playlist." }
        if !draft.valid { return "Inserisci una pausa da 1 a 3600 secondi e almeno un’animazione per attivare Autoplay." }
        if !controller.uncalibratedAxes.isEmpty { return "Calibra tutti gli assi prima di avviare Autoplay." }
        if draft != saved { return "Salva le modifiche sul C3. Le macro personalizzate devono essere già caricate." }
        if saved.enabled {
            return "Autoplay è abilitato sul C3. Con l’app connessa, il robot resta in controllo manuale."
        }
        return "La playlist parte dall’inizio e ripete le animazioni nell’ordine indicato."
    }
}
