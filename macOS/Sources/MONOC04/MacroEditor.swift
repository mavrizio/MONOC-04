import SwiftUI

struct MacroPose: Codable, Equatable, Identifiable {
    var id = UUID()
    var time = 0
    var axes = [0, 0, 100, 0, 0]
    var pupil: Bool?

    var wirePupil: Int { pupil.map { $0 ? 1 : 0 } ?? -1 }
    var pupilLabel: String { pupil.map { $0 ? "Accesa" : "Spenta" } ?? "Mantieni" }

    var valid: Bool {
        (0...600_000).contains(time) && axes.count == Axis.names.count &&
        axes.enumerated().allSatisfy { index, value in ((index == 2 ? 0 : -100)...100).contains(value) }
    }

    var wireAxes: String { axes.map(String.init).joined(separator: " ") }
}

struct MotionMacro: Codable, Equatable, Identifiable {
    var code: String
    var name: String
    var poses = [MacroPose(), MacroPose(time: 1_000)]

    var id: String { code }

    static let presets = [
        MotionMacro(code: "blink", name: "Battito della palpebra", poses: [
            MacroPose(),
            MacroPose(time: 400, axes: [0, 0, 0, 0, 0]),
            MacroPose(time: 800)
        ]),
        MotionMacro(code: "scan", name: "Scansione", poses: [
            MacroPose(),
            MacroPose(time: 900, axes: [-55, 0, 100, 0, -27]),
            MacroPose(time: 2_300, axes: [55, 0, 100, 0, 27]),
            MacroPose(time: 3_300)
        ])
    ]


    var valid: Bool {
        let bytes = Array(code.utf8)
        return (1...15).contains(bytes.count) &&
            (97...122).contains(bytes[0]) &&
            bytes.allSatisfy { (97...122).contains($0) || (48...57).contains($0) || $0 == 95 } &&
            !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && validTimeline
    }

    var validTimeline: Bool {
        (2...64).contains(poses.count) && poses.first?.time == 0 &&
            poses.allSatisfy(\.valid) &&
            zip(poses, poses.dropFirst()).allSatisfy { $0.time < $1.time }
    }

    mutating func record(_ sample: MacroPose, at time: Int, replacing id: UUID? = nil) -> UUID? {
        guard (0...600_000).contains(time),
              !poses.contains(where: { $0.time == time && $0.id != id }) else { return nil }
        if let id {
            guard let pose = poses.first(where: { $0.id == id }), pose.time != 0 || time == 0 else { return nil }
        } else if poses.count >= 64 {
            return nil
        }
        var pose = sample
        pose.id = id ?? UUID()
        pose.time = time
        guard pose.valid else { return nil }
        poses.removeAll { $0.id == id }
        poses.append(pose)
        poses.sort { $0.time < $1.time }
        return pose.id
    }

    func sample(at time: Int) -> MacroPose {
        guard let first = poses.first else { return MacroPose() }
        var previous = first
        var cue = first.pupil
        for next in poses.dropFirst() {
            if time < next.time {
                let elapsed = max(0, time - previous.time)
                let duration = next.time - previous.time
                let axes = zip(previous.axes, next.axes).map { start, end in
                    start + (end - start) * elapsed / duration
                }
                return MacroPose(time: time, axes: axes, pupil: cue)
            }
            previous = next
            cue = next.pupil ?? cue
        }
        return MacroPose(time: time, axes: previous.axes, pupil: cue)
    }

}

struct MacroEditor: View {
    @ObservedObject var controller: Controller
    let font: Font

    @AppStorage("motionMacrosV1") private var stored = Data()
    @State private var library = MotionMacro.presets
    @Binding var draft: MotionMacro?
    @Binding var savedCode: String?
    @Binding var selectedPose: Int
    @State private var message: String?
    @State private var confirmDelete = false
    @State private var available = true
    @State private var workingPose = MacroPose()
    @State private var captureTime = 0
    @State private var playhead = 0
    @State private var repeatPlayback = false
    @State private var confirmArm = false

    private var modified: Bool {
        guard let draft else { return false }
        return library.first(where: { $0.code == savedCode }) != draft
    }

    private var deviceReady: Bool { controller.supportsMacros && !controller.busy }
    private var canPreview: Bool { deviceReady && controller.armed == -2 && controller.pcaReady }
    private var canMoveLive: Bool { canPreview && !controller.draftPlaying }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Libreria animazioni").font(.headline)
            ViewThatFits(in: .horizontal) {
                HStack { libraryControls }
                VStack(alignment: .leading) { libraryControls }
            }
            if let binding = Binding($draft) {
                editor(binding)
            } else if available {
                Text("Crea un’animazione o scegline una dalla libreria.")
                    .foregroundStyle(.secondary)
            }
            if let message { Text(message).foregroundStyle(.secondary) }
        }
        .onAppear {
            load()
            if let draft, draft.poses.indices.contains(selectedPose) {
                loadWorking(draft.poses[selectedPose], move: false)
            }
        }
        .onDisappear { controller.cancelMacroPreview() }
        .onChange(of: controller.draftPlayhead) { _, value in
            if let value { playhead = value }
        }
        .confirmationDialog("Attivare il movimento per l’anteprima?", isPresented: $confirmArm) {
            Button("Attiva anteprima") {
                Task { await controller.send("ARM ALL", armState: -2) }
            }
        } message: {
            Text("Gli assi calibrati raggiungono la posizione neutra prima dell’anteprima.")
        }
        .confirmationDialog("Eliminare l’animazione dal Mac?", isPresented: $confirmDelete) {
            Button("Elimina dal Mac", role: .destructive) {
                guard let savedCode else { return }
                if persist(library.filter { $0.code != savedCode }) { select(nil) }
            }
        } message: {
            Text("Per rimuovere anche la copia sul robot, usa prima «Elimina dal C3».")
        }
    }

    @ViewBuilder private var libraryControls: some View {
        Picker("Animazione", selection: Binding(get: { savedCode ?? "" }, set: { select($0) })) {
            Text("Nessuna selezione").tag("")
            ForEach(library) { macro in
                Text("\(macro.name) · \(macro.code)").tag(macro.code)
            }
        }
        .disabled(!available || modified || controller.draftPlaying)
        button("Nuova animazione", action: create).disabled(!available || modified || controller.draftPlaying)
        if modified && !controller.draftPlaying {
            button("Annulla modifiche") { select(savedCode) }
        }
    }

    private func editor(_ macro: Binding<MotionMacro>) -> some View {
        let value = macro.wrappedValue
        let duplicated = library.contains { $0.code == value.code && $0.code != savedCode }
        let canSave = available && value.valid && !duplicated
        return VStack(alignment: .leading, spacing: 16) {
            HStack {
                TextField("Nome", text: macro.name)
                TextField("Codice", text: macro.code)
                    .monospaced()
                    .disabled(savedCode != nil)
            }.textFieldStyle(.roundedBorder)
            transport(value)
            timeline(value)
            liveControls(value)
            if duplicated || !value.valid {
                Text(duplicated ? "Il codice è già in uso."
                    : "Per salvare servono un nome, un codice valido e almeno due pose con tempi crescenti a partire da 0 ms.")
                    .foregroundStyle(.secondary)
            }
            ViewThatFits(in: .horizontal) {
                HStack { storageControls(value, canSave: canSave) }
                VStack(alignment: .leading) { storageControls(value, canSave: canSave) }
            }
            Text("Codice: 1–15 caratteri. Inizia con una lettera minuscola. Puoi usare anche numeri e trattini bassi.")
                .foregroundStyle(.secondary)
        }
    }

    private func transport(_ macro: MotionMacro) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ViewThatFits(in: .horizontal) {
                HStack { transportButtons(macro) }
                VStack(alignment: .leading) { transportButtons(macro) }
            }
            Text(connectionHint)
                .foregroundStyle(controller.armed == -2 ? .secondary : .primary)
            if let selected = pendingPose(in: macro) {
                Text("La riproduzione include la regolazione provvisoria della posa \(selected + 1). Per conservarla, premi «Sostituisci posa».")
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder private func transportButtons(_ macro: MotionMacro) -> some View {
        if controller.armed != -2 {
            button("Attiva anteprima") { confirmArm = true }
                .disabled(!deviceReady || !controller.pcaReady || controller.armed != nil || !controller.uncalibratedAxes.isEmpty)
        }
        button("Riproduci bozza") {
            var preview = macro
            if let index = pendingPose(in: macro) {
                _ = preview.record(workingPose, at: macro.poses[index].time, replacing: macro.poses[index].id)
            }
            Task { await controller.playDraft(preview, repeatPlayback: repeatPlayback) }
        }.disabled(!canMoveLive || !controller.supportsTimeline || !macro.validTimeline)
        button("Ferma riproduzione") { Task { await controller.stopDraft() } }
            .disabled(!canPreview || !controller.draftPlaying)
        Toggle("In ciclo", isOn: $repeatPlayback)
            .disabled(controller.draftPlaying)
    }

    private func pendingPose(in macro: MotionMacro) -> Int? {
        guard macro.poses.indices.contains(selectedPose) else { return nil }
        let current = macro.poses[selectedPose]
        guard workingPose.time == current.time,
              workingPose.axes != current.axes || workingPose.pupil != current.pupil else { return nil }
        return selectedPose
    }

    private var connectionHint: String {
        if controller.version == nil { return "Connetti MONOC per usare il robot durante l’editing." }
        if !controller.pcaReady { return "Il C3 è connesso, ma il PCA9685 non risponde." }
        if !controller.supportsMacros { return "Aggiorna il C3 al firmware 0.4.0 per usare l’editor sul robot." }
        if !controller.uncalibratedAxes.isEmpty {
            return "Da calibrare prima dell’anteprima: " + controller.uncalibratedAxes.joined(separator: ", ") + "."
        }
        if controller.armed != nil && controller.armed != -2 { return "Premi STOP e poi «Attiva anteprima» per passare dalla prova di un asse all’editor." }
        if !controller.supportsTimeline { return "Per riprodurre la bozza e usare la pupilla serve il firmware 0.4.0." }
        if controller.draftPlaying { return "Bozza in riproduzione sul C3. Nessun salvataggio." }
        if controller.livePoseConfirmed { return "Posa confermata dal C3. Puoi registrarla quando vuoi." }
        if controller.armed == -2 { return "Anteprima attiva. Muovi i cursori per regolare il robot." }
        return "Premi «Attiva anteprima» per muovere il robot dal vivo."
    }

    private func timeline(_ macro: MotionMacro) -> some View {
        let duration = max(0, macro.poses.last?.time ?? 0)
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Timeline").font(font.weight(.semibold))
                Spacer()
                Text("\(playhead) / \(duration) ms").monospacedDigit()
            }
            if duration > 0 {
                Slider(value: Binding(
                    get: { Double(min(playhead, duration)) },
                    set: { seek(macro, time: Int($0)) }
                ), in: 0...Double(duration), step: 1)
                .disabled(controller.draftPlaying || !macro.validTimeline)
                .accessibilityLabel("Posizione nella timeline")
            }
            ScrollView(.horizontal) {
                HStack {
                    ForEach(Array(macro.poses.enumerated()), id: \.element.id) { index, pose in
                        Button {
                            selectedPose = index
                            loadWorking(pose, move: canMoveLive)
                        } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                Text("\(index + 1) · \(pose.time) ms").monospacedDigit()
                                Text(pose.pupilLabel).foregroundStyle(.secondary)
                            }
                            .font(font)
                            .padding(8)
                            .background(selectedPose == index ? Color.accentColor.opacity(0.20) : .white.opacity(0.06),
                                        in: RoundedRectangle(cornerRadius: 6))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }.disabled(controller.draftPlaying)
        }
    }

    private func liveControls(_ macro: MotionMacro) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Posa di lavoro").font(font.weight(.semibold))
            ForEach(Axis.names.indices, id: \.self) { index in
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text(Axis.names[index])
                        Spacer()
                        Text("\(workingPose.axes[index])%").monospacedDigit()
                    }
                    Slider(value: Binding(
                        get: { Double(workingPose.axes[index]) },
                        set: {
                            workingPose.axes[index] = Int($0)
                            sendWorkingPose()
                        }
                    ), in: (index == 2 ? 0.0 : -100.0)...100, step: 1)
                    .accessibilityLabel(Axis.names[index])
                }
            }
            Picker("Pupilla", selection: Binding(
                get: { workingPose.wirePupil },
                set: {
                    workingPose.pupil = $0 == -1 ? nil : $0 == 1
                    sendWorkingPose()
                }
            )) {
                Text("Mantieni").tag(-1)
                Text("Accesa").tag(1)
                Text("Spenta").tag(0)
            }.pickerStyle(.segmented)
            HStack {
                Text("Registra a (ms)")
                TextField("Tempo in ms", value: $captureTime, format: .number.grouping(.never))
                    .textFieldStyle(.roundedBorder).frame(width: 115)
                button("+600 ms") { captureTime = min(600_000, max(0, captureTime) + 600) }
                    .disabled(captureTime < 0 || captureTime >= 600_000)
            }
            ViewThatFits(in: .horizontal) {
                HStack { captureButtons(macro) }
                VStack(alignment: .leading) { captureButtons(macro) }
            }
        }
        .disabled(controller.draftPlaying)
    }

    @ViewBuilder private func captureButtons(_ macro: MotionMacro) -> some View {
        let validTime = (0...600_000).contains(captureTime)
        let selected = macro.poses.indices.contains(selectedPose) ? macro.poses[selectedPose] : nil
        let occupied = macro.poses.contains { $0.time == captureTime }
        button("Prova posa") { sendWorkingPose() }.disabled(!canMoveLive)
        button("Registra nuova posa") { capture(at: captureTime, replace: nil) }
            .disabled(!validTime || occupied || macro.poses.count >= 64)
        button("Sostituisci posa") {
            guard let selected else { return }
            capture(at: selected.time, replace: selected.id)
        }.disabled(selected == nil)
        if let selected, selected.time > 0, selected.time != captureTime {
            button("Sposta posa al tempo scelto") {
                capture(at: captureTime, replace: selected.id, sample: selected)
            }.disabled(!validTime || occupied)
        }
        button("Elimina posa") {
            guard let selected else { return }
            draft?.poses.removeAll { $0.id == selected.id }
            let index = max(0, selectedPose - 1)
            if let poses = draft?.poses, poses.indices.contains(index) {
                selectedPose = index
                loadWorking(poses[index], move: false)
            }
        }.disabled(selected == nil || selected?.time == 0)
        if occupied && selected?.time != captureTime {
            Text("Questo tempo è già occupato. Seleziona quella posa per sostituirla.")
                .foregroundStyle(.secondary)
        }
    }

    private func loadWorking(_ pose: MacroPose, move: Bool) {
        controller.cancelMacroPreview()
        workingPose = pose
        playhead = pose.time
        captureTime = pose.time
        if move { sendWorkingPose() }
    }

    private func sendWorkingPose() {
        guard canMoveLive else { return }
        var pose = workingPose
        // Editing in offline or legacy mode can still keep the pupil cue in the draft.
        if !controller.supportsTimeline { pose.pupil = nil }
        controller.previewMacroPose(pose)
    }

    private func seek(_ macro: MotionMacro, time: Int) {
        loadWorking(macro.sample(at: time), move: canMoveLive)
        selectedPose = macro.poses.firstIndex { $0.time == time } ?? -1
    }

    private func capture(at time: Int, replace id: UUID?, sample: MacroPose? = nil) {
        guard var macro = draft,
              let recorded = macro.record(sample ?? workingPose, at: time, replacing: id),
              let index = macro.poses.firstIndex(where: { $0.id == recorded }) else { return }
        draft = macro
        selectedPose = index
        loadWorking(macro.poses[index], move: false)
        message = "Posa registrata nella bozza."
    }

    @ViewBuilder private func storageControls(_ macro: MotionMacro, canSave: Bool) -> some View {
        button("Salva sul Mac") { save(macro) }.disabled(!canSave || !modified || controller.draftPlaying)
        button("Carica sul C3") {
            Task { await controller.uploadMacro(macro) }
        }.disabled(!canSave || modified || !deviceReady || controller.armed != nil)
        button("Esegui dal C3") { Task { await controller.send("PLAY \(macro.code)") } }
            .disabled(!canSave || modified || !canMoveLive)
        if let savedCode {
            Menu("Elimina…") {
                Button("Elimina dal C3", role: .destructive) {
                    Task { await controller.deleteMacro(code: savedCode) }
                }.disabled(!deviceReady || controller.armed != nil)
                if let original = MotionMacro.presets.first(where: { $0.code == savedCode }) {
                    Button("Ripristina l’originale sul Mac") {
                        draft = original
                        selectedPose = 0
                        if let first = original.poses.first { loadWorking(first, move: false) }
                        save(original)
                    }.disabled(modified)
                } else {
                    Button("Elimina dal Mac", role: .destructive) { confirmDelete = true }
                }
            }
        }
    }

    private func button(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Text(title).font(font) }
            .buttonStyle(.borderless)
            .padding(.trailing, 6)
    }

    private func load() {
        guard !stored.isEmpty else { return }
        do {
            let saved = try JSONDecoder().decode([MotionMacro].self, from: stored)
            guard saved.allSatisfy(\.valid), Set(saved.map(\.code)).count == saved.count else {
                throw MonocError.message("Libreria animazioni non valida.")
            }
            library = MotionMacro.presets.map { preset in saved.first { $0.code == preset.code } ?? preset }
            let defaultCodes = Set(library.map(\.code))
            library.append(contentsOf: saved.filter { !defaultCodes.contains($0.code) })
        } catch {
            available = false
            library = []
            message = "Impossibile leggere la libreria delle animazioni."
        }
    }

    private func select(_ code: String?) {
        controller.cancelMacroPreview()
        draft = library.first { $0.code == code }
        savedCode = draft?.code
        selectedPose = 0
        if let first = draft?.poses.first { loadWorking(first, move: false) }
        message = nil
    }

    private func create() {
        var index = 1
        while library.contains(where: { $0.code == "anim_\(index)" }) { index += 1 }
        savedCode = nil
        let first = MacroPose()
        draft = MotionMacro(code: "anim_\(index)", name: "Animazione \(index)", poses: [first])
        selectedPose = 0
        loadWorking(first, move: false)
        message = nil
    }

    private func save(_ macro: MotionMacro) {
        var next = library
        if let index = next.firstIndex(where: { $0.code == savedCode }) {
            next[index] = macro
        } else {
            next.append(macro)
        }
        if persist(next) {
            savedCode = macro.code
            message = "Salvata sul Mac. Premi «Carica sul C3» per aggiornare la copia sul robot."
        }
    }

    private func persist(_ macros: [MotionMacro]) -> Bool {
        do {
            stored = try JSONEncoder().encode(macros)
            library = macros
            return true
        } catch {
            message = "Impossibile salvare la libreria."
            return false
        }
    }
}
