import CameraCore
import SwiftUI

extension Prop {
    /// As written next to its control.
    var title: String {
        [
            .filmSimulation: "Film simulation", .whiteBalance: "White balance", .flash: "Flash", .selfTimer: "Self-timer",
            .iso: "ISO", .shutter: "Shutter", .aperture: "Aperture", .exposureBias: "Exposure",
        ][self] ?? "Setting"
    }
}

/// Saved settings, one click each. They live on this Mac only, and their names are never logged.
struct PresetList: View {
    @ObservedObject var model: Model
    @State private var editing: PresetSheet.Job?
    @State private var deleting: Preset?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Presets").font(.system(size: 13)).foregroundStyle(Color.quiet)
                Spacer()
                Button {
                    editing = .new
                } label: {
                    Image(systemName: "plus").font(.system(size: 12, weight: .bold)).frame(width: 26, height: 22)
                        .background(Color.raised, in: RoundedRectangle(cornerRadius: 6)).contentShape(Rectangle())
                }.buttonStyle(Pressable()).help("Save the current settings as a preset")
                    .accessibilityLabel("Save the current settings as a preset")
            }
            if model.presets.isEmpty {
                Text("Save your current settings, then come back to them with one click.")
                    .font(.system(size: 13)).foregroundStyle(Color.quiet).fixedSize(horizontal: false, vertical: true)
            } else {
                ScrollView {
                    VStack(spacing: 4) { ForEach(model.presets) { row($0) } }
                }.scrollBounceBehavior(.basedOnSize)
            }
            Spacer(minLength: 0)
        }
        .frame(maxHeight: .infinity)
        .sheet(item: $editing) { PresetSheet(model: model, job: $0) }
        .confirmationDialog(
            "Delete “\(deleting?.name ?? "")”?",
            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })
        ) {
            Button("Delete", role: .destructive) { if let p = deleting { model.delete(p) } }
        } message: {
            Text("The camera's settings don't change.")
        }
    }

    private func row(_ p: Preset) -> some View {
        let on = p.matches(model.values), working = model.applying == p.id
        return HStack(spacing: 0) {
            Button {
                model.use(p)
            } label: {
                HStack(spacing: 6) {
                    Text(p.name).font(.system(size: 14, weight: .medium)).lineLimit(1).truncationMode(.tail)
                    Spacer(minLength: 0)
                    if working {
                        ProgressView().controlSize(.small)
                    } else if on {
                        Image(systemName: "checkmark").font(.system(size: 11, weight: .bold))
                    }
                }.padding(.leading, 10).frame(maxWidth: .infinity).frame(height: 32).contentShape(Rectangle())
            }
            .buttonStyle(Pressable()).disabled(model.busy).help(p.summary).accessibilityAddTraits(on ? .isSelected : [])
            Menu {
                Button("Update to current settings") { model.update(p) }
                Button("Rename…") { editing = .rename(p) }
                Divider()
                Button("Delete…", role: .destructive) { deleting = p }
            } label: {
                Image(systemName: "ellipsis").font(.system(size: 12, weight: .bold)).frame(width: 30, height: 32)
                    .contentShape(Rectangle())
            }
            .menuStyle(.button).buttonStyle(Pressable()).menuIndicator(.hidden).disabled(model.busy)
            .accessibilityLabel("More for \(p.name)")
        }
        .foregroundStyle(on ? Color.black : .white)
        .background(on ? Color.white : .raised, in: RoundedRectangle(cornerRadius: 7))
    }
}

struct PresetSheet: View {
    enum Job: Identifiable {
        case new, rename(Preset)
        var id: String { if case .rename(let p) = self { return p.id.uuidString }; return "new" }
    }
    @ObservedObject var model: Model
    let job: Job
    @State private var name = ""
    @FocusState private var typing: Bool
    @Environment(\.dismiss) private var dismiss

    private var renamed: Preset? { if case .rename(let p) = job { return p }; return nil }
    private var plain: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var existing: Preset? { model.preset(named: plain).flatMap { $0.id == renamed?.id ? nil : $0 } }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(renamed == nil ? "Save preset" : "Rename preset").font(.system(size: 22, weight: .semibold))
            TextField("Name", text: $name).textFieldStyle(.plain).font(.system(size: 15)).focused($typing)
                .padding(.horizontal, 12).frame(height: 38).background(Color.raised, in: RoundedRectangle(cornerRadius: 8))
                .onSubmit(save)
            if renamed == nil {
                VStack(alignment: .leading, spacing: 6) {
                    text(Preset(name: "", from: model.values).summary).foregroundStyle(.white)
                    text("Saved on this Mac only. Anything the camera sets by itself is left out.")
                        .foregroundStyle(Color.quiet)
                }
            }
            if existing != nil {
                text(renamed == nil ? "This replaces your preset with the same name." : "Another preset already has this name.")
                    .foregroundStyle(Color.warning)
            }
            HStack(spacing: 10) {
                Spacer()
                BigButton("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                BigButton(renamed != nil ? "Rename" : existing != nil ? "Replace" : "Save", prominent: true, action: save)
                    .disabled(!canSave)
            }
        }
        .padding(26).frame(width: 420).background(Color.panel).foregroundStyle(.white).environment(\.colorScheme, .dark)
        .onAppear {
            name = renamed?.name ?? ""; typing = true
        }
    }

    private var canSave: Bool { !plain.isEmpty && (renamed == nil || existing == nil) }
    private func save() {
        guard canSave else { return }
        if let renamed { model.rename(renamed, to: plain) } else { model.savePreset(named: plain) }
        dismiss()
    }
    private func text(_ s: String) -> some View {
        Text(s).font(.system(size: 13)).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
    }
}
