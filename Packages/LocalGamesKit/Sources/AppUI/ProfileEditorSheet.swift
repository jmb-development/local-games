#if os(iOS)
import SwiftUI
import GameCore

/// Edit name, avatar and favorite color. Big avatar symbol grid and color swatches so kids can do it alone.
///
/// With `isWelcome`, it is the first-launch "Welcome!" step: the name field starts empty and focused (the random
/// name is the placeholder and is kept if nothing is typed), with Done and "Skip for now". Either one marks the
/// profile as confirmed so the welcome never shows again.
struct ProfileEditorSheet: View {
    let model: AppModel
    var isWelcome = false
    @State private var name: String
    @State private var avatar: String
    @State private var colorIndex: Int
    @State private var picks = 0
    @FocusState private var nameFocused: Bool
    @Environment(\.dismiss) private var dismiss

    init(model: AppModel, isWelcome: Bool = false) {
        self.model = model
        self.isWelcome = isWelcome
        _name = State(initialValue: isWelcome ? "" : model.profile.name)
        _avatar = State(initialValue: model.profile.avatar)
        _colorIndex = State(initialValue: model.profile.favoriteColorIndex)
    }

    private var preview: PlayerInfo {
        PlayerInfo(id: model.profile.id, name: nameToSave, avatar: avatar, colorIndex: colorIndex)
    }

    /// The name to save: what was typed, or (welcome only) the random name shown as the placeholder.
    private var nameToSave: String {
        isWelcome && PlayerProfile.sanitizedName(name) == nil ? model.profile.name : name
    }

    private func save() {
        model.updateProfile(name: nameToSave, avatar: avatar, favoriteColorIndex: colorIndex)
        ProfileConfirmation.markConfirmed()
        dismiss()
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 24) {
                    PlayerAvatarView(player: preview, size: 112)
                        .padding(.top, 12)
                        .animation(.spring(response: 0.3, dampingFraction: 0.6), value: avatar)
                    VStack(spacing: 8) {
                        if isWelcome {
                            Text("What should friends call you?")
                                .font(.title3.weight(.bold))
                                .fontDesign(.rounded)
                                .multilineTextAlignment(.center)
                        }
                        nameField
                        if !isWelcome {
                            Text("Friends see this name when you play together.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                        }
                    }
                    colorRow
                    avatarGrid
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 24)
            }
            .scrollDismissesKeyboard(.interactively)
            .background { AppBackground() }
            .navigationTitle(isWelcome ? "Welcome!" : "Your player")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if isWelcome {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Skip for now") {
                            ProfileConfirmation.markConfirmed()
                            dismiss()
                        }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done", action: save)
                            .buttonStyle(.glassProminent)
                    }
                } else {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel", systemImage: "xmark") { dismiss() }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Save", action: save)
                            .buttonStyle(.glassProminent)
                            .disabled(PlayerProfile.sanitizedName(name) == nil)
                    }
                }
            }
            .sensoryFeedback(.selection, trigger: picks)
        }
        // The welcome is closed with Done or Skip for now, so a stray swipe doesn't lose the choice.
        .interactiveDismissDisabled(isWelcome)
        .onAppear { if isWelcome { nameFocused = true } }
    }

    private var nameField: some View {
        HStack(spacing: 8) {
            TextField(isWelcome ? model.profile.name : "Your name", text: $name)
                .font(.title2.weight(.bold))
                .fontDesign(.rounded)
                .multilineTextAlignment(.center)
                .textInputAutocapitalization(.words)
                .autocorrectionDisabled()
                .submitLabel(.done)
                .focused($nameFocused)
                .onChange(of: name) { _, new in
                    if new.count > PlayerProfile.maxNameLength { name = String(new.prefix(PlayerProfile.maxNameLength)) }
                }
            Button {
                name = AvatarCatalog.defaultNames.randomElement() ?? name
                picks += 1
            } label: {
                Image(systemName: "dice.fill")
                    .font(.title2)
                    .symbolEffect(.bounce, value: picks)
            }
            .buttonStyle(.glass)
            .accessibilityLabel(Text("Random name"))
        }
        .padding(.leading, 16)
        .padding(.trailing, 6)
        .padding(.vertical, 6)
        .glassEffect(.regular, in: .capsule)
    }

    private var colorRow: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Favorite color").font(.headline).fontDesign(.rounded)
            HStack(spacing: 0) {
                ForEach(0..<PlayerPalette.count, id: \.self) { i in
                    Button {
                        colorIndex = i
                        picks += 1
                    } label: {
                        Circle()
                            .fill(Color(paletteIndex: i).gradient)
                            .frame(width: 34, height: 34)
                            .overlay {
                                if colorIndex == i {
                                    Image(systemName: "checkmark")
                                        .font(.headline.weight(.heavy))
                                        .foregroundStyle(Color.readableText(onPaletteIndex: i))
                                }
                            }
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text(PlayerTint.name(forIndex: i)))
                    .accessibilityAddTraits(colorIndex == i ? .isSelected : [])
                }
            }
            Text("If someone else already has it, the host picks another for you.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var avatarGrid: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Pick your avatar").font(.headline).fontDesign(.rounded)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 56), spacing: 10)], spacing: 10) {
                ForEach(AvatarCatalog.symbols, id: \.self) { symbol in
                    Button {
                        avatar = symbol
                        picks += 1
                    } label: {
                        Image(systemName: symbol)
                            .font(.system(size: 24, weight: .semibold))
                            .foregroundStyle(symbol == avatar ? Color.readableText(onPaletteIndex: colorIndex) : Color.primary)
                            .frame(width: 56, height: 56)
                            .background {
                                Circle().fill(symbol == avatar ? Color(paletteIndex: colorIndex) : Color.secondary.opacity(0.12))
                            }
                            .overlay {
                                Circle().strokeBorder(symbol == avatar ? Color(paletteIndex: colorIndex) : Color.clear, lineWidth: 3)
                            }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text(PlayerAvatar.spokenName(symbol)))
                    .accessibilityAddTraits(symbol == avatar ? .isSelected : [])
                }
            }
        }
    }
}
#endif
