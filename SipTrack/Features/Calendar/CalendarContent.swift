import SwiftUI

/// The Calendar, drawn from a `CalendarSnapshot`: the month and its buttons, the month's
/// totals, the grid with each night's day in the colour of its peak, the nights of the open
/// day and what the colours mean.
struct CalendarContent: View {
    let snapshot: CalendarSnapshot
    let onStepMonth: (Int) -> Void
    let onSelectDay: (Date) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            MonthStepper(title: snapshot.title, onStep: onStepMonth)
                .padding(.bottom, DSSpacing.s)
            if !snapshot.stats.isEmpty {
                DSStatGrid {
                    ForEach(snapshot.stats) { stat in
                        DSStatCell(value: stat.value, label: stat.label, tone: stat.isAlcohol ? .alcohol : .neutral)
                    }
                }
                .padding(.bottom, DSSpacing.m)
            }
            CalendarGrid(cells: snapshot.cells, selectedDay: snapshot.selectedDay, onSelect: onSelectDay)
            if let day = snapshot.selectedDay {
                DSSectionLabel(CalendarSnapshot.dayTitle(day, nights: snapshot.selectedNights.count))
                CalendarDayNights(nights: snapshot.selectedNights)
            }
            DSSectionLabel("BAC scale")
            CalendarLegend()
        }
    }
}

/// The month's days under the weekdays' letters.
struct CalendarGrid: View {
    let cells: [CalendarSnapshot.Day?]
    let selectedDay: Date?
    let onSelect: (Date) -> Void

    var body: some View {
        VStack(spacing: DSSpacing.xs) {
            HStack(spacing: 0) {
                ForEach(Array(CalendarSnapshot.weekdayLetters.enumerated()), id: \.offset) { _, letter in
                    Text(letter)
                        .dsText(.footnote, weight: .semibold)
                        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                        .foregroundStyle(DSColor.textTertiary)
                        .frame(maxWidth: .infinity)
                }
            }
            .accessibilityHidden(true)
            ForEach(Array(stride(from: 0, to: cells.count, by: 7)), id: \.self) { start in
                HStack(spacing: 0) {
                    ForEach(start..<min(start + 7, cells.count), id: \.self) { index in
                        Group {
                            if let day = cells[index] {
                                CalendarDayCell(day: day, isSelected: isSelected(day)) { onSelect(day.date) }
                            } else {
                                Color.clear.frame(height: DSSize.calendarDay)
                            }
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
            }
        }
        .padding(.vertical, DSSpacing.s)
        .padding(.horizontal, DSSpacing.xs)
        .background(DSColor.surface, in: RoundedRectangle(cornerRadius: DSRadius.card, style: .continuous))
    }

    private func isSelected(_ day: CalendarSnapshot.Day) -> Bool {
        selectedDay.map { Calendar.current.isDate($0, inSameDayAs: day.date) } ?? false
    }
}

/// One day: white when open, in its peak's colour when it had a night, ringed when it is
/// today.
struct CalendarDayCell: View {
    let day: CalendarSnapshot.Day
    let isSelected: Bool
    let action: () -> Void

    /// How strongly a night's day is filled with its stage's colour.
    private static let nightFill = 0.22

    var body: some View {
        Button(action: action) {
            Text(day.number)
                .dsText(.body, weight: isSelected || day.isToday || day.hasNights ? .semibold : .regular)
                .monospacedDigit()
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .foregroundStyle(numberColor)
                .frame(width: DSSize.calendarDay, height: DSSize.calendarDay)
                .background(fill, in: Circle())
                .overlay {
                    if day.isToday && !isSelected {
                        Circle().strokeBorder(DSColor.textPrimary, lineWidth: DSSize.hairline)
                    }
                }
                .dsTouchTarget(width: DSSize.calendarDay, height: DSSize.calendarDay)
        }
        .buttonStyle(DSPlainButtonStyle())
        .accessibilityLabel(day.date.formatted(date: .complete, time: .omitted))
        .accessibilityValue(accessibilityValue)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var stageColor: Color? {
        guard let bac = day.peakBAC, bac > 0 else { return nil }
        return IntoxicationStage.stage(for: bac).color
    }

    private var fill: Color {
        if isSelected { return DSColor.primaryFill }
        guard day.hasNights else { return .clear }
        return stageColor?.opacity(Self.nightFill) ?? DSColor.surfaceRaised
    }

    private var numberColor: Color {
        if isSelected { return DSColor.onPrimary }
        if day.hasNights { return stageColor ?? DSColor.textPrimary }
        return day.isToday ? DSColor.textPrimary : DSColor.textSecondary
    }

    private var accessibilityValue: String {
        guard let bac = day.peakBAC else { return "" }
        return bac > 0 ? "Night, peak \(StatsFormat.bac(bac))" : "Night"
    }
}

/// The open day's nights, each opening its Summary, with its photo timeline beside it; or
/// that the day had none.
struct CalendarDayNights: View {
    let nights: [CalendarSnapshot.Night]

    var body: some View {
        DSListGroup {
            if nights.isEmpty {
                Text("No nights recorded")
                    .dsText(.body)
                    .foregroundStyle(DSColor.textSecondary)
                    .frame(maxWidth: .infinity, minHeight: DSSize.row)
                    .padding(.horizontal, DSSpacing.m)
            } else {
                ForEach(nights) { night in
                    row(night)
                }
            }
        }
    }

    private func row(_ night: CalendarSnapshot.Night) -> some View {
        let stage = IntoxicationStage.stage(for: night.peakBAC)
        return HStack(spacing: 0) {
            NavigationLink(value: Route.summary(night.id)) {
                DSListRow(night.title, subtitle: Text(night.detail), titleLineLimit: nil, accessory: .chevron,
                          trailing: {
                    VStack(alignment: .trailing, spacing: 0) {
                        Text(StatsFormat.bac(night.peakBAC))
                            .dsText(.body, weight: .semibold)
                            .monospacedDigit()
                            .foregroundStyle(stage.color)
                        Text(stage.name)
                            .dsText(.footnote)
                            .foregroundStyle(DSColor.textSecondary)
                    }
                })
            }
            .buttonStyle(.dsListRow)
            if night.hasStory {
                NavigationLink(value: Route.stories(night.id)) {
                    Image(systemName: "photo.on.rectangle.angled")
                        .dsText(.body, weight: .medium)
                        .dynamicTypeSize(.large)
                        .foregroundStyle(DSColor.textSecondary)
                        .frame(width: DSSize.touchTarget, height: DSSize.touchTarget)
                        .contentShape(Rectangle())
                }
                .buttonStyle(DSPlainButtonStyle())
                .padding(.trailing, DSSpacing.xs)
                .accessibilityLabel("Photo timeline for \(night.title)")
            }
        }
    }
}

/// What each colour of the grid means: the first six stages, in order.
struct CalendarLegend: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private static let stages = Array(IntoxicationStage.all.prefix(6))

    var body: some View {
        let columns = dynamicTypeSize.isAccessibilitySize ? 1 : 3
        VStack(alignment: .leading, spacing: DSSpacing.xs) {
            ForEach(DSStatGridLayout.rows(count: Self.stages.count, columns: columns), id: \.self) { row in
                HStack(spacing: DSSpacing.s) {
                    ForEach(row, id: \.self) { index in
                        HStack(spacing: DSSpacing.xs) {
                            Circle()
                                .fill(Self.stages[index].color)
                                .frame(width: DSSpacing.xs, height: DSSpacing.xs)
                            Text(Self.stages[index].name)
                                .dsText(.footnote)
                                .foregroundStyle(DSColor.textSecondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        }
        .padding(DSSpacing.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(DSColor.surface, in: RoundedRectangle(cornerRadius: DSRadius.card, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}
