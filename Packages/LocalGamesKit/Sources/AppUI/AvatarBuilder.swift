#if os(iOS)
import SwiftUI
import GameCore

/// The character builder in the profile sheet: a tab per part group, then big live thumbnails of *your*
/// character with each option applied (or color swatches), so picking is just tapping the one you like.
struct AvatarBuilder: View {
    @Binding var look: AvatarLook
    /// The player's palette color, behind every thumbnail.
    let colorIndex: Int
    /// Called on every pick (the sheet plays a selection haptic).
    var onPick: () -> Void = {}

    enum Tab: String, CaseIterable, Identifiable {
        case face = "Face", hair = "Hair", eyes = "Eyes", mouth = "Mouth", extras = "Extras", body = "Body"
        var id: Self { self }
    }

    @State private var tab: Tab = .face

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Your character").textRole(.eyebrow)
            Picker("Part", selection: $tab) {
                ForEach(Tab.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)

            switch tab {
            case .face:
                options(.head, names: AvatarLook.headNames)
                swatches(.skin, colors: AvatarPalettes.skins, label: "Skin tone")
            case .hair:
                options(.hair, names: AvatarLook.hairNames)
                let cuts = AvatarLook.cutNames(hair: look.hair)
                if cuts.count > 1 {
                    Text("Cut").font(.ktg(.subheadline, weight: .semibold)).foregroundStyle(AppTheme.Ink.secondary)
                    options(.cut, names: cuts, selectedValue: look.cutIndex)
                }
                swatches(.hairColor, colors: AvatarPalettes.hairColors, label: "Hair color")
            case .eyes:
                options(.eyes, names: AvatarLook.eyesNames)
                Text("Brows").font(.ktg(.subheadline, weight: .semibold)).foregroundStyle(AppTheme.Ink.secondary)
                options(.brows, names: AvatarLook.browsNames)
            case .mouth:
                options(.mouth, names: AvatarLook.mouthNames)
                Text("Facial hair").font(.ktg(.subheadline, weight: .semibold)).foregroundStyle(AppTheme.Ink.secondary)
                options(.facialHair, names: AvatarLook.facialHairNames)
            case .extras:
                options(.extra, names: AvatarLook.extraNames)
            case .body:
                chips(.build, names: AvatarLook.buildNames, label: "Build")
                chips(.shape, names: AvatarLook.shapeNames, label: "Shape")
                chips(.height, names: AvatarLook.heightNames, label: "Height")
                swatches(.shirt, colors: AvatarPalettes.shirts, label: "Shirt color", big: true)
                chips(.undershirt, names: AvatarLook.undershirtNames, label: "Undershirt sleeves", columns: 3)
                chips(.socks, names: AvatarLook.socksNames, label: "Socks", columns: 3)
                chips(.shoes, names: AvatarLook.shoesNames, label: "Shoes", columns: 3)
                // How the player bats and throws (Spoon Ball stands them in that batter's box and puts the glove
                // on the other hand).
                chips(.bats, names: AvatarLook.handNames, label: "Bats")
                chips(.throwing, names: AvatarLook.handNames, label: "Throws")
            }
        }
        .animation(AppTheme.Motion.state, value: tab)
    }

    /// A grid of thumbnails: my character with each option of `part` (the first `names.count` of them; the
    /// selected one is `selectedValue` when the part's value wraps, as a cut does).
    private func options(_ part: AvatarLook.Part, names: [String], selectedValue: Int? = nil) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 76), spacing: 12)], spacing: 12) {
            ForEach(0..<min(part.count, names.count), id: \.self) { value in
                let selected = (selectedValue ?? look[part]) == value
                Button {
                    look[part] = value
                    onPick()
                } label: {
                    VStack(spacing: 4) {
                        AvatarPortrait(look: with(part, value), colorIndex: colorIndex)
                            .frame(width: 68, height: 68)
                            .overlay {
                                Circle().strokeBorder(selected ? AppTheme.Accent.boxRed : .clear, lineWidth: 3)
                                    .padding(-4)
                            }
                        Text(names[value])
                            .font(.caption.weight(selected ? .bold : .regular))
                            .foregroundStyle(selected ? AppTheme.Ink.primary : AppTheme.Ink.secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                    .frame(maxWidth: .infinity, minHeight: 96)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(names[value]))
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
    }

    /// Word chips for a part the portrait doesn't show (build, shape, height, the kit): the 3D figure above shows
    /// it. One row, or a grid of `columns` for a longer list.
    private func chips(_ part: AvatarLook.Part, names: [String], label: String, columns: Int? = nil) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(label).font(.ktg(.subheadline, weight: .semibold)).foregroundStyle(AppTheme.Ink.secondary)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: columns ?? names.count),
                      spacing: 8) {
                ForEach(0..<part.count, id: \.self) { value in
                    let selected = look[part] == value
                    Button {
                        look[part] = value
                        onPick()
                    } label: {
                        Text(names[value])
                            .font(.subheadline.weight(selected ? .bold : .regular))
                            .foregroundStyle(AppTheme.Ink.primary)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(selected ? AppTheme.Surface.oat : AppTheme.Surface.card, in: .capsule)
                            .overlay {
                                Capsule().strokeBorder(selected ? AppTheme.Accent.boxRed : AppTheme.Line.hairline,
                                                       lineWidth: selected ? 3 : 1)
                            }
                            .contentShape(.capsule)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text("\(label) \(names[value])"))
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
        }
    }

    /// A row of color dots for `part`.
    private func swatches(_ part: AvatarLook.Part, colors: [Color], label: String, big: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(label).font(.ktg(.subheadline, weight: .semibold)).foregroundStyle(AppTheme.Ink.secondary)
            // Even rows: 8 skin or hair colors on one line, 10 shirt colors as two rows of 5.
            let perRow = colors.count > 8 ? (colors.count + 1) / 2 : colors.count
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: perRow), spacing: 8) {
                ForEach(colors.indices, id: \.self) { value in
                    let selected = look[part] == value
                    Button {
                        look[part] = value
                        onPick()
                    } label: {
                        Circle()
                            .fill(colors[value])
                            .frame(width: big ? 44 : 32, height: big ? 44 : 32)
                            .glazeFinish(Circle())
                            .overlay { Circle().strokeBorder(AppTheme.Line.hairline, lineWidth: 1) }
                            .overlay {
                                Circle().strokeBorder(selected ? AppTheme.Accent.boxRed : .clear, lineWidth: 3).padding(-4)
                            }
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text("\(label) \(value + 1)"))
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
        }
    }

    private func with(_ part: AvatarLook.Part, _ value: Int) -> AvatarLook {
        var copy = look
        copy[part] = value
        return copy
    }
}
#endif
