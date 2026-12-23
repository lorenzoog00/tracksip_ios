import SwiftUI

/// What the health report of a night is written from.
struct NightReportData {
    let event: NightEvent
    let report: String
    let drinkCount: Int
    let peakBAC: Double
    /// nil while calories are turned off.
    let calories: Double?
    let waterCount: Int
    let standardDrinks: Double
    let userProfile: UserProfile
}

/// The report as a one-page PDF in the temporary folder, drawn as vectors: its words stay
/// text that can be selected, searched and printed sharp. nil when it cannot be written.
@MainActor
func exportNightReportPDF(_ data: NightReportData) -> URL? {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("tracksip-health-report.pdf")
    let renderer = ImageRenderer(content: NightReportPDFPage(data: data))
    renderer.proposedSize = ProposedViewSize(width: DSSize.reportPage, height: nil)
    var written = false
    renderer.render { size, draw in
        var page = CGRect(origin: .zero, size: size)
        guard let pdf = CGContext(url as CFURL, mediaBox: &page, nil) else { return }
        pdf.beginPDFPage(nil)
        draw(pdf)
        pdf.endPDFPage()
        pdf.closePDF()
        written = true
    }
    return written ? url : nil
}

/// The report's one page: who and which night, the report in its sections, and the night's
/// numbers. Ink on paper (`DSColor.Paper`) in the app's type styles, at the default text size.
struct NightReportPDFPage: View {
    let data: NightReportData

    private static let sectionTitles = [String(localized: "Overview"), String(localized: "Physiology"), String(localized: "Health insight")]

    private var sections: [(title: String, text: String)] {
        data.report
            .components(separatedBy: "\n\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .enumerated()
            .map { (title: Self.sectionTitles.indices.contains($0.offset) ? Self.sectionTitles[$0.offset] : String(localized: "Notes"),
                    text: $0.element) }
    }

    private var duration: String { FriendNightFormat.duration(data.event.duration) }

    private var age: String {
        guard let birthYear = data.userProfile.birthYear else { return "—" }
        return "\(Calendar.current.component(.year, from: Date()) - birthYear)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            facts
            ForEach(Array(sections.enumerated()), id: \.offset) { _, section in
                VStack(alignment: .leading, spacing: DSSpacing.xs) {
                    Text(section.title)
                        .dsText(.caption, color: DSColor.Paper.inkSecondary)
                    Text(section.text)
                        .dsText(.body, color: DSColor.Paper.ink)
                        .lineSpacing(DSSpacing.xxs)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, DSSize.reportMargin)
                .padding(.top, DSSpacing.l)
            }
            vitals
            footer
        }
        .frame(width: DSSize.reportPage)
        .background(DSColor.Paper.page)
        .environment(\.colorScheme, .light)
        .dynamicTypeSize(.large)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: DSSpacing.l) {
            HStack {
                VStack(alignment: .leading, spacing: DSSpacing.xxs) {
                    Text("TrackSip")
                        .dsText(.headline, color: DSColor.Paper.ink)
                    Text("Night health report")
                        .dsText(.footnote, color: DSColor.Paper.inkSecondary)
                }
                Spacer(minLength: DSSpacing.m)
                Text("Personal · Confidential")
                    .dsText(.caption, color: DSColor.Paper.inkSecondary)
            }
            Text(data.event.displayName)
                .dsText(.largeTitle, color: DSColor.Paper.ink)
        }
        .padding(.horizontal, DSSize.reportMargin)
        .padding(.vertical, DSSpacing.xl)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(DSColor.Paper.band)
    }

    /// The night's date and length, and what the estimate was made for.
    private var facts: some View {
        HStack(alignment: .top, spacing: DSSpacing.l) {
            fact(String(localized: "Date"), Text(AppDates.formatter("MMM d, yyyy").string(from: data.event.startTime)))
            fact(String(localized: "Duration"), Text(duration))
            fact(String(localized: "Sex"), Text(LocalizedStringKey(data.userProfile.sex.rawValue)))
            fact(String(localized: "Weight"), Text("\(Int(data.userProfile.weightKg)) kg"))
            fact(String(localized: "Age"), Text(age))
        }
        .padding(.horizontal, DSSize.reportMargin)
        .padding(.vertical, DSSpacing.m)
        .overlay(alignment: .bottom) { rule }
    }

    private func fact(_ label: String, _ value: Text) -> some View {
        VStack(alignment: .leading, spacing: DSSpacing.xxs) {
            Text(label)
                .dsText(.caption, color: DSColor.Paper.inkSecondary)
            value
                .dsText(.headline, color: DSColor.Paper.ink)
                .monospacedDigit()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var vitals: some View {
        VStack(alignment: .leading, spacing: DSSpacing.xs) {
            Text("Night vitals")
                .dsText(.caption, color: DSColor.Paper.inkSecondary)
            HStack(spacing: DSSize.hairline) {
                vital(BACFormat.percent(data.peakBAC), String(localized: "Peak BAC"),
                      color: data.peakBAC > data.userProfile.bacLimit ? DSColor.Paper.alcohol : DSColor.Paper.ink)
                vital("\(data.drinkCount)", String(localized: "Drinks"))
                vital(NightFormat.decimal(data.standardDrinks), String(localized: "Std drinks"))
                if let calories = data.calories {
                    vital("\(Int(calories))", String(localized: "Calories"))
                }
                vital("\(data.waterCount)", String(localized: "Water"))
                vital(duration, String(localized: "Duration"))
            }
            // The gaps between the cells are the lines between them.
            .background(DSColor.Paper.rule)
            .clipShape(RoundedRectangle(cornerRadius: DSRadius.control, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: DSRadius.control, style: .continuous)
                    .strokeBorder(DSColor.Paper.rule, lineWidth: DSSize.hairline)
            }
        }
        .padding(.horizontal, DSSize.reportMargin)
        .padding(.vertical, DSSpacing.xl)
    }

    private func vital(_ value: String, _ label: String, color: Color = DSColor.Paper.ink) -> some View {
        VStack(alignment: .leading, spacing: DSSpacing.xxs) {
            Text(value)
                .dsText(.title, color: color)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Text(label)
                .dsText(.footnote, color: DSColor.Paper.inkSecondary)
                .lineLimit(1)
        }
        .padding(DSSpacing.m)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(DSColor.Paper.page)
    }

    private var footer: some View {
        HStack {
            Text("TrackSip")
                .dsText(.footnote, weight: .semibold, color: DSColor.Paper.inkSecondary)
            Spacer(minLength: DSSpacing.m)
            Text("Generated \(AppDates.formatter("MMM d, yyyy").string(from: Date())) · An estimate, not medical advice")
                .dsText(.footnote, color: DSColor.Paper.inkSecondary)
        }
        .padding(.horizontal, DSSize.reportMargin)
        .padding(.vertical, DSSpacing.m)
        .background(DSColor.Paper.band)
    }

    private var rule: some View {
        Rectangle()
            .fill(DSColor.Paper.rule)
            .frame(height: DSSize.hairline)
            .padding(.horizontal, DSSize.reportMargin)
    }
}
