import DailyCore
import PondCore
import SwiftUI

// One round as the root and a pushed day show it: the header, the pair, the captions, and
// under them the line, or the notes once both photos can be seen. The words are DailyCore's.

/// The header, the pair and the captions of a round.
struct RippleRoundSection: View {
    let model: DailyModel
    let view: DailyRoundView
    /// The root shows yesterday's round while today's moment is still ahead (20).
    var isRootYesterday = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            RipplePhotoPair(model: model, view: view, halves: model.words.halves(for: view, at: model.now), chip: chip)
            RippleCaptions(model: model, view: view)
            if let line = closedLine {
                quiet(line)
            }
            if view.secondNotSent {
                quiet(DailyWords.secondPhotoLine)
                    .accessibilityIdentifier("ripple.secondNotSent")
            }
        }
    }

    private func quiet(_ line: String) -> some View {
        Text(line)
            .font(.footnote)
            .foregroundStyle(PondColor.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, PondSpacing.l)
    }

    /// While the round is due on time its second line counts down each second, so it reads
    /// the clock itself.
    @ViewBuilder private var header: some View {
        if view.phase.isDue {
            TimelineView(.periodic(from: .now, by: 1)) { _ in
                RippleHeading(heading: model.words.heading(for: view, at: model.readClock(), isRootYesterday: isRootYesterday))
            }
        } else {
            RippleHeading(heading: model.words.heading(for: view, at: model.now, isRootYesterday: isRootYesterday))
        }
    }

    private var chip: (text: String, systemImage: String?)? {
        guard case let .sending(_, delivery, _) = view.phase else { return nil }
        switch delivery {
        case .sending: return ("Sending…", nil)
        case .waitingForNetwork: return ("Waiting to send", nil)
        case .notSent: return ("Not sent", "exclamationmark.circle")
        case .spaceFull: return ("Not sent", "exclamationmark.circle")
        }
    }

    /// The line under a closed round's captions ("A day counts when you both post.").
    private var closedLine: String? {
        switch view.phase {
        case .onlyMine, .missed:
            return model.words.lineUnderPair(for: view.phase, streak: model.stats.streak, isToday: false)
        default:
            return nil
        }
    }
}

/// A round's header: the state (`StateHeader`), or a day's name over its line.
struct RippleHeading: View {
    let heading: DailyHeading

    var body: some View {
        switch heading.style {
        case .state:
            StateHeader(title: heading.title, subtitle: heading.subtitle)
        case .day:
            VStack(alignment: .leading, spacing: PondSpacing.xs) {
                Text(heading.title)
                    .font(.title2.bold())
                    .foregroundStyle(PondColor.textPrimary)
                Text(heading.subtitle)
                    .font(.subheadline)
                    .foregroundStyle(PondColor.textSecondary)
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, PondSpacing.l)
            .padding(.top, 10)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
        }
    }
}

/// The notes under a pair you both posted (9.13).
struct RippleNotes: View {
    let model: DailyModel
    let day: DayStamp

    var body: some View {
        let thread = model.thread(on: day)
        VStack(alignment: .leading, spacing: 0) {
            NotesHeader(title: "Notes")
                .padding(.bottom, PondSpacing.xs)
            ForEach(thread.lines) { line in
                let isMine = line.author == model.myself.id
                let name = isMine ? model.myself.name : model.words.partner
                NoteRow(
                    name: name,
                    time: StampStyle.text(for: line.at, now: model.now, in: model.zone),
                    text: line.text
                ) {
                    MemberAvatar(member: isMine ? model.myself : model.partner, name: name, size: 32)
                }
            }
        }
        .padding(.horizontal, PondSpacing.l)
    }
}

/// Where a note is written, under a pair you both posted.
struct RippleNoteBar: View {
    let model: DailyModel
    let day: DayStamp
    @State private var text = ""

    var body: some View {
        NoteInputBar(text: $text, placeholder: "Add a note for \(model.words.partner)…", send: send) {
            MemberAvatar(member: model.myself, name: model.myself.name, size: 32)
        }
    }

    private func send() {
        if model.addNote(text, on: day) {
            Haptics.tap()
            text = ""
        }
    }
}

/// Whether both photos of a phase can be seen.
extension DailyPhase {
    var isTogether: Bool {
        if case .together = self { return true }
        return false
    }
}

/// A day pushed from the calendar, the week or a link: its round, closed or still open.
struct RippleDayView: View {
    let model: DailyModel
    let day: DayStamp

    var body: some View {
        Group {
            if let view = model.round(on: day) {
                ScrollView {
                    VStack(alignment: .leading, spacing: PondSpacing.l) {
                        RippleRoundSection(model: model, view: view)
                        if view.phase.isTogether {
                            RippleNotes(model: model, day: day)
                        }
                    }
                    .padding(.bottom, PondSpacing.xl)
                }
                .scrollDismissesKeyboard(.interactively)
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    if view.phase.isTogether {
                        RippleNoteBar(model: model, day: day)
                    }
                }
            } else {
                PondColor.background
            }
        }
        .background(PondColor.background)
        .navigationTitle(model.words.shortDay(day))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
    }
}
