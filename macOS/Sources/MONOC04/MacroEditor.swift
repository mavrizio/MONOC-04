import SwiftUI

struct MacroPose: Codable, Equatable, Identifiable {
    var id = UUID()
    var time = 0
    var axes = [0, 0, 100, 0, 0]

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
            !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            (2...64).contains(poses.count) && poses.first?.time == 0 &&
            poses.allSatisfy(\.valid) &&
            zip(poses, poses.dropFirst()).allSatisfy { $0.time < $1.time }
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

    private var modified: Bool {
        guard let draft else { return false }
        return library.first(where: { $0.code == savedCode }) != draft
    }

    private var deviceReady: Bool { controller.supportsMacros && !controller.busy }
    private var canPreview: Bool { deviceReady && controller.armed == -2 && controller.pcaReady }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Libreria animazioni").font(.headline)
            ViewThatFits(in: .horizontal) {
                HStack { libraryControls }
                VStack(alignment: .leading) { libraryControls }
            }
            if draft != nil {
                if let binding = Binding($draft) { editor(binding) }
            } else if available {
                Text("Crea un’animazione o scegline una dalla libreria.")
                    .foregroundStyle(.secondary)
            }
            if let message { Text(message).foregroundStyle(.secondary) }
        }
        .onAppear(perform: load)
        .onDisappear { controller.cancelMacroPreview() }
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
        .disabled(!available || modified)
        button("Nuova animazione", action: create).disabled(!available || modified)
        if modified {
            button("Annulla modifiche") { select(savedCode) }
        }
    }

    private func editor(_ macro: Binding<MotionMacro>) -> some View {
        let value = macro.wrappedValue
        let duplicated = library.contains { $0.code == value.code && $0.code != savedCode }
        let canSave = available && value.valid && !duplicated
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                TextField("Nome", text: macro.name)
                TextField("Codice", text: macro.code)
                    .monospaced()
                    .disabled(savedCode != nil)
            }.textFieldStyle(.roundedBorder)
            Text("Codice stabile, da 1 a 15 caratteri. Inizia con una lettera minuscola. Usa lettere minuscole, numeri e _.")
                .foregroundStyle(.secondary)
            Picker("Posa", selection: $selectedPose) {
                ForEach(value.poses.indices, id: \.self) { index in
                    Text("\(index + 1) · \(value.poses[index].time) ms").tag(index)
                }
            }
            if value.poses.indices.contains(selectedPose) {
                poseEditor(macro.poses[selectedPose], value: value)
            }
            if duplicated || !value.valid {
                Text(duplicated ? "Il codice è già in uso."
                    : "Indica nome e codice validi e assegna alle pose tempi crescenti, da 0 a 600 000 ms.")
                    .foregroundStyle(.orange)
            }
            ViewThatFits(in: .horizontal) {
                HStack { storageControls(value, canSave: canSave) }
                VStack(alignment: .leading) { storageControls(value, canSave: canSave) }
            }
            if !controller.supportsMacros && controller.version != nil {
                Text("Per caricare ed eseguire le macro serve il firmware 0.3.0 o successivo.")
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func poseEditor(_ pose: Binding<MacroPose>, value: MotionMacro) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Tempo (ms)")
                TextField("Tempo (ms)", value: pose.time, format: .number.grouping(.never))
                    .textFieldStyle(.roundedBorder).frame(width: 120)
                    .disabled(selectedPose == 0)
            }
            if canPreview {
                Text("Anteprima dal vivo attiva")
                    .foregroundStyle(.secondary)
            } else {
                Text("Abilita tutti gli assi per muoverli mentre regoli i cursori.")
                    .foregroundStyle(.secondary)
            }
            ForEach(Axis.names.indices, id: \.self) { index in
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text(Axis.names[index])
                        Spacer()
                        Text("\(pose.wrappedValue.axes[index])%").monospacedDigit()
                    }
                    Slider(value: Binding(
                        get: { Double(pose.wrappedValue.axes[index]) },
                        set: {
                            var updated = pose.wrappedValue
                            updated.axes[index] = Int($0)
                            pose.wrappedValue = updated
                            if canPreview { controller.previewMacroPose(updated) }
                        }
                    ), in: (index == 2 ? 0.0 : -100.0)...100, step: 1)
                    .accessibilityLabel(Axis.names[index])
                }
            }
            ViewThatFits(in: .horizontal) {
                HStack { poseControls(pose.wrappedValue, value: value) }
                VStack(alignment: .leading) { poseControls(pose.wrappedValue, value: value) }
            }
        }
    }

    @ViewBuilder private func poseControls(_ pose: MacroPose, value: MotionMacro) -> some View {
        button("Prova posa") { controller.previewMacroPose(pose) }
            .disabled(!canPreview || !pose.valid)
        button("Aggiungi posa") {
            guard let last = value.poses.last, last.time >= 0, last.time < 600_000 else { return }
            draft?.poses.append(MacroPose(time: min(last.time + 600, 600_000), axes: pose.axes))
            selectedPose = value.poses.count
        }.disabled(value.poses.count >= 64 || (value.poses.last?.time ?? 0) >= 600_000)
        button("Elimina posa") {
            draft?.poses.remove(at: selectedPose)
            selectedPose -= 1
        }.disabled(selectedPose == 0 || value.poses.count <= 2)
    }

    @ViewBuilder private func storageControls(_ macro: MotionMacro, canSave: Bool) -> some View {
        button("Salva sul Mac") { save(macro) }.disabled(!canSave || !modified)
        button("Carica sul C3") {
            Task { await controller.uploadMacro(macro) }
        }.disabled(!canSave || modified || !deviceReady || controller.armed != nil)
        button("Esegui dal C3") { Task { await controller.send("PLAY \(macro.code)") } }
            .disabled(!canSave || modified || !canPreview)
        if let savedCode {
            Menu("Elimina…") {
                Button("Elimina dal C3", role: .destructive) {
                    Task { await controller.deleteMacro(code: savedCode) }
                }.disabled(!deviceReady || controller.armed != nil)
                if let original = MotionMacro.presets.first(where: { $0.code == savedCode }) {
                    Button("Ripristina l’originale sul Mac") {
                        draft = original
                        selectedPose = 0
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
        message = nil
    }

    private func create() {
        var index = 1
        while library.contains(where: { $0.code == "anim_\(index)" }) { index += 1 }
        savedCode = nil
        draft = MotionMacro(code: "anim_\(index)", name: "Animazione \(index)")
        selectedPose = 0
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
