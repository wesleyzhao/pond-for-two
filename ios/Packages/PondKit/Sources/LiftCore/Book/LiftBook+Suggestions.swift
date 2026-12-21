/// A weight to offer for a set that has none typed yet.
public struct WeightSuggestion: Equatable, Sendable {
    /// Where a suggestion comes from, in the order they are preferred.
    public enum Source: Equatable, Sendable {
        /// A set ticked earlier in the same session.
        case earlierSet
        /// The target worked out from the person's maxes.
        case target
        /// The last session of the same lift.
        case lastTime
    }

    /// The weight as it would be typed: "135", "132.5", or last time's entry exactly as it was typed.
    public let text: String
    /// Where the weight comes from.
    public let source: Source
}

extension LiftBook {
    /// The weight to offer for the row at `index` of an exercise's rows, or nil when there is nothing to go on.
    ///
    /// An earlier ticked set of the session wins, then the target, then last time.
    public func weightSuggestion(for exercise: Exercise, sets: [SetLog], index: Int, lastTime: LastTime?) -> WeightSuggestion? {
        if let weight = weightFromEarlierSet(for: exercise, sets: sets, index: index) {
            return WeightSuggestion(text: JSNumber.text(weight), source: .earlierSet)
        }
        let planned = sets.indices.contains(index) ? exercise.plannedSet(at: sets[index].planIndex) : nil
        if let weight = settings.target(for: exercise, set: planned).weight {
            return WeightSuggestion(text: JSNumber.text(weight), source: .target)
        }
        if let text = weightFromLastTime(for: exercise, sets: sets, index: index, lastTime: lastTime), !text.isEmpty {
            return WeightSuggestion(text: text, source: .lastTime)
        }
        return nil
    }

    /// The reps to show in an empty reps field: the plan's number, "max" for as-many-as-possible and
    /// to-failure sets, else last time's reps at that position. Nil when there is nothing to show.
    public func repsPlaceholder(for exercise: Exercise, sets: [SetLog], index: Int, lastTime: LastTime?) -> String? {
        guard sets.indices.contains(index) else { return nil }
        if let planned = exercise.plannedSet(at: sets[index].planIndex) {
            if let reps = planned.repsToLog, !reps.isEmpty { return reps }
            if planned.reps == "AMAP" || planned.reps == "max" { return "max" }
        }
        let previous = lastTime?.previousSet(at: index)?.reps ?? ""
        return previous.isEmpty ? nil : previous
    }

    /// The reps counted so far toward a rep total: the whole-number reps of ticked rows.
    ///
    /// Reps too large to be a number count as none, and the count stays within a quadrillion
    /// either way, so whatever was typed there is an answer.
    public func repsDone(in sets: [SetLog]) -> Int {
        // Every row's reps are finite, so the sum may pass the largest number but is never "not a number".
        let sum = sets.filter(\.done).reduce(0.0) { $0 + (JSNumber.parseInt($1.reps) ?? 0) }
        return Int(min(max(sum, -1e15), 1e15))
    }

    /// A weight carried over from the nearest earlier row that is ticked and has a weight.
    ///
    /// On a percent exercise the weight is scaled to this row's percent. When the earlier row was
    /// lifted exactly on its own target there is nothing to learn from it, and the answer is nil
    /// so the target is offered. Nil too for a row whose plan fixes the weight.
    func weightFromEarlierSet(for exercise: Exercise, sets: [SetLog], index: Int) -> Double? {
        guard sets.indices.contains(index) else { return nil }
        let current = exercise.plannedSet(at: sets[index].planIndex)
        if current?.fixedWeight != nil { return nil }
        for earlier in sets[..<index].reversed() {
            guard earlier.done, let weight = JSNumber.parseFloat(earlier.weight), weight > 0 else { continue }
            let plan = exercise.plannedSet(at: earlier.planIndex)
            if exercise.kind == .percent, let plan, plan.fixedWeight == nil, let from = plan.percent, from > 0,
               let to = current?.percent, to > 0 {
                if settings.target(for: exercise, set: plan).weight == weight { return nil }
                if from != to { return settings.rounded(weight / from * to) }
            }
            return weight
        }
        return nil
    }

    /// A weight taken from the last session of the lift.
    ///
    /// When both sessions are percent-based: the same position at the same percent gives that
    /// entry as typed; otherwise the lower median of what was lifted at this percent; otherwise
    /// the lower median at the nearest percent (the higher on a tie), scaled to this one.
    /// When they are not: the entry at the same position, or the last weight when today has more rows.
    func weightFromLastTime(for exercise: Exercise, sets: [SetLog], index: Int, lastTime: LastTime?) -> String? {
        guard let lastTime else { return nil }
        let then = lastTime.item.exercise
        let rows = lastTime.log.sets.enumerated().compactMap { position, set -> PastRow? in
            guard let weight = JSNumber.parseFloat(set.weight), weight > 0 else { return nil }
            let plan = then.plannedSet(at: set.planIndex)
            let percent = plan?.fixedWeight == nil ? Swift.max(plan?.percent ?? 0, 0) : 0
            return PastRow(position: position, typed: set.weight, weight: weight, percent: percent)
        }
        guard let lastRow = rows.last else { return nil }
        let samePosition = rows.first { $0.position == index }
        let percent = percentToMatch(exercise: exercise, then: then, sets: sets, index: index)
        if percent > 0, rows.contains(where: { $0.percent > 0 }) {
            if let samePosition, samePosition.percent == percent { return samePosition.typed }
            let atPercent = rows.filter { $0.percent == percent }
            if let median = lowerMedian(of: atPercent) { return JSNumber.text(median) }
            let percents = Set(rows.map(\.percent).filter { $0 > 0 })
            guard let nearest = percents.min(by: { (abs($0 - percent), -$0) < (abs($1 - percent), -$1) }),
                  let median = lowerMedian(of: rows.filter { $0.percent == nearest }) else { return nil }
            return JSNumber.text(settings.rounded(median / nearest * percent))
        }
        if let samePosition { return samePosition.typed }
        return index >= lastTime.log.sets.count ? lastRow.typed : nil
    }

    /// The percent of today's row, when both today's exercise and last time's are percent-based. 0 otherwise.
    private func percentToMatch(exercise: Exercise, then: Exercise, sets: [SetLog], index: Int) -> Double {
        guard exercise.kind == .percent, then.kind == .percent, sets.indices.contains(index),
              let planned = exercise.plannedSet(at: sets[index].planIndex), planned.fixedWeight == nil else { return 0 }
        return Swift.max(planned.percent ?? 0, 0)
    }

    private func lowerMedian(of rows: [PastRow]) -> Double? {
        let weights = rows.map(\.weight).sorted()
        return weights.isEmpty ? nil : weights[(weights.count - 1) / 2]
    }
}

/// One row of last time's session that has a weight above zero.
private struct PastRow {
    let position: Int
    /// The weight as typed.
    let typed: String
    let weight: Double
    /// The percent its plan asked for, or 0 when it had none.
    let percent: Double
}

extension PlannedSet {
    /// The reps a tick writes when the reps field is empty: the plan's number, or the number in
    /// "5 each leg". Nil when the plan gives no number ("AMAP", "max", none).
    var repsToLog: String? {
        if !reps.isEmpty, reps.allSatisfy(\.isASCIIDigit) { return reps }
        if reps.contains("each leg") { return String(reps.split(separator: " ", omittingEmptySubsequences: false).first ?? "") }
        return nil
    }
}
