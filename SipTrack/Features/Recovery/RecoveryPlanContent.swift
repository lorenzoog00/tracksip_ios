import SwiftUI

/// The morning plan, top to bottom: label, symptoms, headline, then Right now, Breakfast and
/// Today as checklists, the myth to skip and the safety lines.
struct RecoveryPlanContent: View {
    let model: RecoveryPlanModel
    /// Flips the tick under this key.
    var toggle: (String) -> Void = { _ in }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(model.label)
                .dsText(.caption)
                .foregroundStyle(model.isRecoveryMode ? DSColor.danger : DSColor.textSecondary)
            if !model.symptoms.isEmpty {
                symptoms
                    .padding(.top, DSSpacing.s)
            }
            Text(model.headline)
                .dsText(.title)
                .foregroundStyle(DSColor.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, DSSpacing.s)

            ForEach(model.sections) { section in
                DSSectionLabel(section.title)
                DSListGroup {
                    ForEach(section.items) { row($0) }
                }
                if let note = section.note {
                    Text(note)
                        .dsText(.footnote)
                        .foregroundStyle(DSColor.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, DSSpacing.xxs)
                        .padding(.top, DSSpacing.xs)
                }
            }

            if let skip = model.skip {
                DSSectionLabel(String(localized: "Skip"))
                DSListGroup {
                    DSListRow(skip.title, subtitle: Text(skip.why), subtitleLineLimit: nil, leading: {
                        DSIconTile(systemName: "xmark", tint: DSColor.danger)
                    })
                }
            }

            if !model.safetyLines.isEmpty {
                safety
                    .padding(.top, DSSpacing.l)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, DSSpacing.m)
        .padding(.top, DSSpacing.xs)
        .padding(.bottom, DSSpacing.xl)
    }

    private var symptoms: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: DSSpacing.xs) {
                ForEach(model.symptoms, id: \.self) { symptom in
                    Text(symptom)
                        .dsText(.footnote, weight: .semibold)
                        .foregroundStyle(DSColor.textPrimary)
                        .padding(.horizontal, DSSpacing.s)
                        .padding(.vertical, DSSpacing.xxs)
                        .background(DSColor.surfaceRaised, in: Capsule())
                }
            }
        }
    }

    private func row(_ item: RecoveryPlanModel.Item) -> some View {
        DSCheckRow(item.title, detail: item.detail, isOn: item.isTicked, action: { toggle(item.id) }) {
            switch item.picture {
            case .symbol(let name):
                DSIconTile(systemName: name)
            case .photo(let url, let placeholder):
                PlanThumbnail(url: url, placeholder: placeholder)
            }
        }
    }

    private var safety: some View {
        VStack(alignment: .leading, spacing: DSSpacing.s) {
            ForEach(model.safetyLines, id: \.self) { line in
                Label {
                    Text(line)
                        .fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill")
                }
                .dsText(.footnote, weight: .medium)
                .foregroundStyle(DSColor.danger)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .dsCard()
    }
}

/// A breakfast or activity photo, over its symbol on a neutral tile while it loads, when
/// there is none yet and when loading fails. Never a spinner: the tile is the placeholder.
private struct PlanThumbnail: View {
    let url: URL?
    let placeholder: String

    var body: some View {
        DSColor.surfaceRaised
            .overlay {
                Image(systemName: placeholder)
                    .dsText(.title)
                    .dynamicTypeSize(.large)
                    .foregroundStyle(DSColor.textSecondary)
            }
            .overlay {
                if let url {
                    AsyncImage(url: url, transaction: Transaction(animation: DSMotion.fade)) { phase in
                        if let image = phase.image {
                            image.resizable().scaledToFill()
                        } else {
                            Color.clear
                        }
                    }
                }
            }
            .frame(width: DSSize.thumbnail, height: DSSize.thumbnail)
            .clipShape(RoundedRectangle(cornerRadius: DSRadius.inner, style: .continuous))
            .accessibilityHidden(true)
    }
}
