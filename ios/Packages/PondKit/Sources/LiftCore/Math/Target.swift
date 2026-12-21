import Foundation

/// What the program asks of one set, worked out from a person's maxes.
public struct Target: Equatable, Sendable {
    /// The weight to lift, or nil when it cannot be worked out (no max, no bodyweight).
    public var weight: Double?
    /// The top of the range, when the plan gives a percent range and it rounds to a different weight.
    public var weightHigh: Double?
    /// The reps and percent in words: "5 reps · 70%", "as many as you can · 85%".
    public var text: String
    /// The weight with its unit: "210 lb", "330–345 lb". Empty when there is no weight.
    public var weightText: String

    /// The target of a row with no plan behind it: nothing.
    public static let none = Target(weight: nil, weightHigh: nil, text: "", weightText: "")
}

extension LiftSettings {
    /// Rounds a weight to the person's rounding step, halves upward. An unreadable or zero step counts as 5.
    func rounded(_ weight: Double) -> Double {
        let typed = JSNumber.parseFloat(round) ?? 0
        let step = typed == 0 ? 5 : typed
        return JSNumber.round(weight / step) * step
    }

    /// The max a percent exercise works from, with its factor applied. Nil while no usable max is set.
    func workingMax(for exercise: Exercise) -> Double? {
        guard let lift = exercise.max else { return nil }
        var value = JSNumber.parseFloat(max(lift)) ?? 0
        if value <= 0, let fallback = lift.fallback { value = JSNumber.parseFloat(max(fallback)) ?? 0 }
        return value > 0 ? value * exercise.maxFactor : nil
    }

    /// The target for one planned set of an exercise. `Target.none` for a row with no plan.
    ///
    /// A percent set is that percent of the exercise's max, rounded to the step. A bodyweight
    /// percent replaces it, and a weight fixed by the plan replaces both.
    public func target(for exercise: Exercise, set: PlannedSet?) -> Target {
        guard let set else { return .none }
        var words: [String] = []
        if let reps = Target.words(forReps: set.reps) { words.append(reps) }
        var weight: Double?
        var high: Double?
        if exercise.kind == .percent {
            let percent = set.percent ?? 0
            let range = set.percentHigh.map { "–" + JSNumber.text($0) } ?? ""
            words.append(JSNumber.text(percent) + range + "%")
            if let base = workingMax(for: exercise) {
                weight = rounded(base * percent / 100)
                high = set.percentHigh.map { rounded(base * $0 / 100) }
            }
        }
        if let share = exercise.bodyweightPercent, let bodyweight = JSNumber.parseFloat(bodyweight), bodyweight > 0 {
            weight = rounded(bodyweight * share / 100)
        }
        if let fixed = set.fixedWeight.flatMap(Double.init) { weight = fixed }
        if weight == nil || high == weight { high = nil }
        return Target(weight: weight, weightHigh: high, text: words.joined(separator: " · "), weightText: weightText(weight, high))
    }

    private func weightText(_ weight: Double?, _ high: Double?) -> String {
        guard let weight else { return "" }
        let range = high.map { "–" + JSNumber.text($0) } ?? ""
        return "\(JSNumber.text(weight))\(range) \(unit)"
    }
}

private extension Target {
    /// Planned reps in words. Nil when the plan gives none.
    static func words(forReps reps: String) -> String? {
        if reps == "AMAP" { return "as many as you can" }
        if reps == "max" { return "to failure" }
        if let eachLeg = reps.range(of: " each leg") { return reps.replacingCharacters(in: eachLeg, with: "") + " each leg" }
        if reps.contains("each leg") { return reps + " each leg" }
        if reps.isEmpty { return nil }
        return reps + (reps == "1" ? " rep" : " reps")
    }
}
