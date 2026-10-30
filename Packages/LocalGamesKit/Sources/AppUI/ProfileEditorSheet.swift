#if os(iOS)
import SwiftUI
import GameCore

/// Edit name, avatar and favourite colour. Big avatar symbol grid and colour swatches so kids can do it alone.
struct ProfileEditorSheet: View {
    let model: AppModel
    @State private var name: String
    @State private var avatar: String
    @State private var colorIndex: Int
    @State private var picks = 0
    @FocusState private var nameFocused: Bool
    @Environment(\.dismiss) private var dismiss

    init(model: AppModel) {
        self.model = model
        _name = State(initialValue: model.profile.name)
        _avatar = State(initialValue: model.profile.avatar)
        _colorIndex = State(initialValue: model.profile.favoriteColorIndex)
    }

    private var preview: PlayerInfo {
        PlayerInfo(id: model.profile.id, name: name, avatar: avatar, colorIndex: colorIndex)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 24) {
                    PlayerAvatarView(player: preview, size: 112)
                        .padding(.top, 12)
                        .animation(.spring(response: 0.3, dampingFraction: 0.6), value: avatar)
                    nameField
                    colorRow
                    avatarGrid
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 24)
            }
            .scrollDismissesKeyboard(.interactively)
            .background { AppBackground() }
            .navigationTitle("Your player")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", systemImage: "checkmark") {
                        model.updateProfile(name: name, avatar: avatar, favoriteColorIndex: colorIndex)
                        dismiss()
                    }
                    .disabled(PlayerProfile.sanitizedName(name) == nil)
                }
            }
            .sensoryFeedback(.selection, trigger: picks)
        }
    }

    private var nameField: some View {
        HStack(spacing: 8) {
            TextField("Your name", text: $name)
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
            Text("Favourite colour").font(.headline).fontDesign(.rounded)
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
