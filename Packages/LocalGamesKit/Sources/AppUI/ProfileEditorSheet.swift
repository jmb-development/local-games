#if os(iOS)
import SwiftUI
import GameCore

/// Edit name, character and favorite color. The character is built from parts (`AvatarBuilder`): big live
/// thumbnails and a Shuffle button so kids can do it alone.
///
/// With `isWelcome`, it is the first-launch "Welcome!" step: the name field starts empty and focused (the random
/// name is the placeholder and is kept if nothing is typed), with Done and "Skip for now". Either one marks the
/// profile as confirmed so the welcome never shows again.
struct ProfileEditorSheet: View {
    let model: AppModel
    var isWelcome = false
    @State private var name: String
    @State private var avatar: String
    @State private var look: AvatarLook
    @State private var colorIndex: Int
    @State private var picks = 0
    @FocusState private var nameFocused: Bool
    @Environment(\.dismiss) private var dismiss

    init(model: AppModel, isWelcome: Bool = false) {
        self.model = model
        self.isWelcome = isWelcome
        _name = State(initialValue: isWelcome ? "" : model.profile.name)
        _avatar = State(initialValue: model.profile.avatar)
        _look = State(initialValue: model.profile.look ?? AvatarLook.seeded(model.profile.id.rawValue))
        _colorIndex = State(initialValue: model.profile.favoriteColorIndex)
    }

    private var preview: PlayerInfo {
        PlayerInfo(id: model.profile.id, name: nameToSave, avatar: avatar, colorIndex: colorIndex, look: look)
    }

    /// The name to save: what was typed, or (welcome only) the random name shown as the placeholder.
    private var nameToSave: String {
        isWelcome && PlayerProfile.sanitizedName(name) == nil ? model.profile.name : name
    }

    private func save() {
        model.updateProfile(name: nameToSave, avatar: avatar, favoriteColorIndex: colorIndex, look: look)
        ProfileConfirmation.markConfirmed()
        dismiss()
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: AppTheme.Spacing.xl) {
                    if isWelcome { welcomeIntro }
                    avatarPreview
                    VStack(spacing: AppTheme.Spacing.xs) {
                        if isWelcome {
                            Text("What should friends call you?")
                                .textRole(.cardTitle)
                                .foregroundStyle(AppTheme.Ink.primary)
                                .multilineTextAlignment(.center)
                        }
                        nameField
                        Text(isWelcome ? "You can change this any time from Home."
                                       : "Friends see this name when you play together.")
                            .font(.ktg(.caption))
                            .foregroundStyle(AppTheme.Ink.secondary)
                            .multilineTextAlignment(.center)
                    }
                    AvatarBuilder(look: $look, colorIndex: colorIndex) { picks += 1 }
                        .padding(AppTheme.Spacing.m)
                        .cardSurface(elevation: nil)
                    colorRow
                        .padding(AppTheme.Spacing.m)
                        .cardSurface(elevation: nil)
                }
                .padding(.horizontal, AppTheme.Spacing.l)
                .padding(.bottom, AppTheme.Spacing.xl)
                // A readable column when the sheet is wide (an iPad), so the colour dots and the character grid
                // don't spread out. No change on a phone.
                .readableColumn(maxWidth: ScreenLayout.sheetWidth)
            }
            .scrollDismissesKeyboard(.interactively)
            .background { AppBackground() }
            .tint(AppTheme.accent)
            .navigationTitle(isWelcome ? "Welcome" : "Your player")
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

    /// First launch: what KTG is, in one serif line and one plain one.
    private var welcomeIntro: some View {
        VStack(spacing: AppTheme.Spacing.xs) {
            Text("Kitchen Table Games").textRole(.eyebrow)
            Text("Games to play together")
                .textRole(.display)
                .foregroundStyle(AppTheme.Ink.primary)
                .multilineTextAlignment(.center)
            Text("Party games for friends in the same room or on a phone or FaceTime call. Everyone plays on their own device.")
                .font(.ktg(.subheadline))
                .foregroundStyle(AppTheme.Ink.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.top, AppTheme.Spacing.m)
        .accessibilityElement(children: .combine)
    }

    /// The character as the 3D toy person the games put on the field, facing front (a sideways drag turns it), with
    /// the round portrait the small icons use beside it.
    private var avatarPreview: some View {
        let size: CGFloat = isWelcome ? 200 : 240
        return AvatarFigurePreview(look: look)
            .frame(maxWidth: .infinity)
            .frame(height: size)
            .background(AppTheme.Surface.oat, in: .rect(cornerRadius: AppTheme.Radius.card))
            .padding(.top, isWelcome ? 0 : AppTheme.Spacing.s)
            .overlay(alignment: .bottomTrailing) {
                PlayerAvatarView(player: preview, size: 56)
                    .playerMark(colorIndex: colorIndex, avatarSize: 56)
                    .padding(AppTheme.Spacing.s)
                    .accessibilityHidden(true)
            }
            .overlay(alignment: .bottomLeading) {
                Button {
                    // A new look, the same hands: how someone bats and throws is theirs, not a look.
                    var shuffled = AvatarLook.random()
                    shuffled[.bats] = look.bats
                    shuffled[.throwing] = look.throwing
                    look = shuffled
                    picks += 1
                } label: {
                    Image(systemName: "shuffle")
                        .font(.ktg(.headline, weight: .bold))
                        .foregroundStyle(AppTheme.Ink.primary)
                        .frame(width: 44, height: 44)
                        .background(AppTheme.Surface.card, in: .circle)
                        .glazeFinish(Circle())
                        .overlay { Circle().strokeBorder(AppTheme.Line.hairline, lineWidth: AppTheme.Stroke.hairline) }
                        .elevation(.contact)
                        .contentShape(.circle)
                }
                .buttonStyle(.pressable)
                .padding(AppTheme.Spacing.s)
                .accessibilityLabel(Text("Shuffle character"))
            }
            .animation(AppTheme.Motion.hop, value: look)
    }

    private var nameField: some View {
        HStack(spacing: AppTheme.Spacing.xs) {
            TextField(isWelcome ? model.profile.name : "Your name", text: $name)
                .font(.ktg(.title2, weight: .bold))
                .foregroundStyle(AppTheme.Ink.primary)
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
                    .font(.ktg(.title3, weight: .semibold))
                    .foregroundStyle(AppTheme.Ink.primary)
                    .symbolEffect(.bounce, value: picks)
                    .frame(width: 44, height: 44)
                    .background(AppTheme.Surface.oat, in: .circle)
                    .contentShape(.circle)
            }
            .buttonStyle(.pressable)
            .accessibilityLabel(Text("Random name"))
        }
        .padding(.leading, AppTheme.Spacing.m)
        .padding(.trailing, 6)
        .padding(.vertical, 6)
        .background(AppTheme.Surface.card, in: .rect(cornerRadius: AppTheme.Radius.small, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: AppTheme.Radius.small, style: .continuous)
                .strokeBorder(nameFocused ? AppTheme.Accent.boxRed : AppTheme.Line.ink,
                              lineWidth: nameFocused ? AppTheme.Stroke.ink : AppTheme.Stroke.inkFine)
        }
        .animation(AppTheme.Motion.state, value: nameFocused)
    }

    /// The eight player colours, each with its shape mark so the choice never rests on colour alone.
    private var colorRow: some View {
        VStack(alignment: .leading, spacing: AppTheme.Spacing.s) {
            Text("Favorite color").textRole(.eyebrow)
            HStack(spacing: 0) {
                ForEach(0..<PlayerPalette.count, id: \.self) { i in
                    let selected = colorIndex == i
                    Button {
                        colorIndex = i
                        picks += 1
                    } label: {
                        Circle()
                            .fill(Color(adaptivePaletteIndex: i))
                            .frame(width: 34, height: 34)
                            .glazeFinish(Circle())
                            .overlay {
                                Image(systemName: PlayerTint.markSymbol(forIndex: i))
                                    .font(.system(size: 12, weight: .bold))
                                    .foregroundStyle(Color.readableText(onPaletteIndex: i).opacity(selected ? 1 : 0.7))
                                    .symbolEffect(.bounce, value: selected)
                            }
                            .overlay {
                                Circle()
                                    .strokeBorder(selected ? AppTheme.Ink.primary : .clear, lineWidth: AppTheme.Stroke.selected)
                                    .padding(-4)
                            }
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .contentShape(.rect)
                    }
                    .buttonStyle(.pressable)
                    .accessibilityLabel(Text(PlayerTint.name(forIndex: i)))
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            .animation(AppTheme.Motion.state, value: colorIndex)
            Text("If someone else already has it, the host picks another for you.")
                .font(.ktg(.caption))
                .foregroundStyle(AppTheme.Ink.secondary)
        }
    }
}
#endif
