import DailyCore
import PondCore
import SwiftUI

// The days at a glance (docs/design/visual.md, 9.14): one day's cell, the week on the root,
// the month in History. Which kind each day is comes from DailyCore (`DailyMonth.Mark`).

/// One day: its number over a small split thumbnail, you on the left.
struct RippleDayCell: View {
    let model: DailyModel
    let cell: DailyMonth.Cell
    let isToday: Bool
    /// The day's round, read with its neighbours' (`DailyModel.rounds(on:)`).
    let round: DailyRoundView?
    @Environment(\.pondTint) private var tint

    var body: some View {
        VStack(spacing: 3) {
            number
            if !cell.mark.isNumberOnly {
                Color.clear
                    .aspectRatio(3.0 / 4.0, contentMode: .fit)
                    .overlay { thumbnail }
                    .clipShape(RoundedRectangle(cornerRadius: PondRadius.field, style: .continuous))
            }
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(model.words.spoken(cell))
    }

    private var number: some View {
        Text("\(cell.day.day)")
            .font(.caption.weight(isToday ? .semibold : .medium).monospacedDigit())
            .foregroundStyle(isToday ? tint.onFill : (cell.mark.isNumberOnly ? PondColor.textSecondary : PondColor.textPrimary))
            .padding(.horizontal, 6)
            .padding(.vertical, 1)
            .background {
                if isToday {
                    Capsule().fill(tint.fill)
                }
            }
    }

    @ViewBuilder private var thumbnail: some View {
        switch cell.mark {
        case .both:
            split(left: photo(mine: true), right: photo(mine: false))
        case .mineOnly:
            split(left: photo(mine: true), right: PondColor.fillOnCard)
        case .theirsOnly:
            split(left: PondColor.fillOnCard, right: locked)
        case .neither:
            outlined(showsDash: true)
        case .underway, .ahead, .notARound:
            outlined(showsDash: false)
        }
    }

    private func split(left: some View, right: some View) -> some View {
        HStack(spacing: 1.5) {
            left.frame(maxWidth: .infinity, maxHeight: .infinity)
            right.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var locked: some View {
        ZStack {
            tint.wash
            Image(systemName: "lock.fill")
                .font(.system(size: 13))
                .foregroundStyle(tint.accent)
        }
    }

    @ViewBuilder private func photo(mine: Bool) -> some View {
        let phase = round?.phase
        if let post = mine ? phase?.mine : phase?.theirs {
            RipplePhoto(model: model, id: post.back)
        } else {
            PondColor.fillOnCard
        }
    }

    private func outlined(showsDash: Bool) -> some View {
        ZStack {
            PondColor.card
            if showsDash {
                Image(systemName: "minus")
                    .font(.caption)
                    .foregroundStyle(PondColor.textSecondary)
            }
        }
        .overlay {
            RoundedRectangle(cornerRadius: PondRadius.field, style: .continuous)
                .strokeBorder(PondColor.separator, lineWidth: 1)
        }
    }
}

/// "This week": the run, seven days, and one line about today.
struct RippleWeekStrip: View {
    let model: DailyModel
    let board: DailyBoard
    /// The line under the days; nil for none.
    let line: String?
    let open: (DayStamp) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: PondSpacing.s) {
            HStack(alignment: .firstTextBaseline) {
                Text("This week")
                    .font(.headline)
                    .foregroundStyle(PondColor.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: PondSpacing.s)
                RippleRun(streak: board.streak)
            }
            let rounds = model.rounds(on: board.week.map(\.day))
            HStack(alignment: .top, spacing: 5) {
                ForEach(board.week) { cell in
                    Button {
                        open(cell.day)
                    } label: {
                        RippleDayCell(model: model, cell: cell, isToday: cell.day == board.today, round: rounds[cell.day])
                    }
                    .buttonStyle(PlainPressStyle())
                    .disabled(!RippleCalendar.opens(cell))
                }
            }
            if let line {
                Text(line)
                    .font(.footnote)
                    .foregroundStyle(PondColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, PondSpacing.l)
    }
}

/// The flame and "12 days in a row"; nothing for no run.
struct RippleRun: View {
    let streak: Int
    @Environment(\.pondTint) private var tint

    var body: some View {
        if let words = DailyWords.run(streak) {
            Label(words, systemImage: "flame.fill")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(tint.accent)
                .labelStyle(.titleAndIcon)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(words)
        }
    }
}

/// A month of days under the weekdays' initials.
struct RippleMonthGrid: View {
    let model: DailyModel
    let month: DailyMonth
    let today: DayStamp
    let open: (DayStamp) -> Void

    var body: some View {
        let rounds = model.rounds(on: month.weeks.flatMap { $0 }.compactMap { $0?.day })
        VStack(spacing: 6) {
            HStack(spacing: 5) {
                ForEach(Array(RippleCalendar.initials(startingOn: model.weekStartsOn).enumerated()), id: \.offset) { _, initial in
                    Text(initial)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(PondColor.textSecondary)
                        .frame(maxWidth: .infinity)
                        .accessibilityHidden(true)
                }
            }
            ForEach(Array(month.weeks.enumerated()), id: \.offset) { _, week in
                HStack(alignment: .top, spacing: 5) {
                    ForEach(Array(week.enumerated()), id: \.offset) { _, cell in
                        if let cell {
                            Button {
                                open(cell.day)
                            } label: {
                                RippleDayCell(model: model, cell: cell, isToday: cell.day == today, round: rounds[cell.day])
                            }
                            .buttonStyle(PlainPressStyle())
                            .disabled(!RippleCalendar.opens(cell))
                        } else {
                            Color.clear
                                .frame(maxWidth: .infinity, maxHeight: 1)
                                .accessibilityHidden(true)
                        }
                    }
                }
            }
        }
    }
}

enum RippleCalendar {
    /// Whether a cell opens its day: a round that has opened.
    static func opens(_ cell: DailyMonth.Cell) -> Bool {
        switch cell.mark {
        case .ahead, .notARound: false
        case .both, .mineOnly, .theirsOnly, .neither, .underway: true
        }
    }

    /// "S", "M", "T", ... from the phone's first weekday (1 is Sunday).
    static func initials(startingOn first: Int) -> [String] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "en_US")
        let symbols = calendar.veryShortStandaloneWeekdaySymbols
        let start = min(max(first, 1), 7) - 1
        return (0..<7).map { symbols[(start + $0) % 7] }
    }
}
