import Foundation

extension LiftSession {
    /// The set to time next on a day: the first unticked set after the one last timed, wrapping
    /// to the day's first unticked set. Nil when every set is ticked.
    ///
    /// Only sets count; runs and the warm-up are not timed.
    public func nextSet(on day: DayKey) -> SetRef? {
        let all = book.exercises(on: day).filter { $0.exercise.kind.hasSets }.flatMap { item in
            book.sets(of: item, on: day).map { (ref: SetRef(day: day, exercise: item.key, set: $0.id), done: $0.done) }
        }
        let current = timer.currentSet.flatMap { last in all.firstIndex { $0.ref == last } }
        let after = current.map { all[($0 + 1)...] } ?? all[...]
        return (after.first { !$0.done } ?? all.first { !$0.done })?.ref
    }

    /// Starts timing a set. A running rest is ended and logged first; an empty session date becomes `today`.
    ///
    /// Starting the set that is already being timed changes nothing. Refused with
    /// `setAlreadySaved` for a ticked set and `anotherSetIsBeingTimed` while a different set is timed.
    ///
    /// The timer lives on the phone, so starting it is not by itself a change to the day: the day
    /// is reported as changed only when its date was filled in, a rest was logged, or the open row
    /// of a rep total was given its id. That id is what the timer points at, so it has to be saved
    /// for the set to be found again after the app restarts. (The web page stamped the day as
    /// changed on every start, which let a phone that had only started a timer overwrite newer
    /// work from another device.)
    @discardableResult
    public mutating func startSet(_ ref: SetRef, now: Date, today: String, newID: () -> String) throws -> LiftEffect {
        let item = try item(ref.exercise, on: ref.day)
        let rows = book.sets(of: item, on: ref.day)
        if rows.first(where: { $0.id == ref.set })?.done == true { throw LiftRefusal.setAlreadySaved }
        if case .set(let timed) = timer {
            if timed.set == ref { return .none }
            throw LiftRefusal.anotherSetIsBeingTimed(label: timed.label)
        }
        let index = try place(of: ref, newID: newID).index
        let start = LiftClock.milliseconds(now)
        var effect = LiftEffect(changedDays: endRunningRest(at: start))
        let stored = book.sets(of: item, on: ref.day)[index]
        timer = .set(TimedSet(start: start, set: SetRef(day: ref.day, exercise: item.key, set: stored.id), label: label(for: item, on: ref.day, index: index)))
        effect.dateSetToToday = dateIfEmpty(ref.day, today: today)
        if effect.dateSetToToday || stored.id != ref.set { effect.changedDays.insert(ref.day) }
        return effect
    }

    /// Starts timing the next set of a day (see `nextSet`). Refused with `nothingLeftToTime` when all are ticked.
    @discardableResult
    public mutating func startNextSet(on day: DayKey, now: Date, today: String, newID: () -> String) throws -> LiftEffect {
        guard let next = nextSet(on: day) else { throw LiftRefusal.nothingLeftToTime }
        return try startSet(next, now: now, today: today, newID: newID)
    }

    /// Finishes the set being timed: ticks it, as `tick` does, and starts the rest.
    ///
    /// When that set no longer exists the timer simply stops. Refused with `noSetIsBeingTimed`
    /// when no set is being timed.
    @discardableResult
    public mutating func finishTimedSet(now: Date, today: String, newID: () -> String) throws -> LiftEffect {
        guard case .set(let timed) = timer else { throw LiftRefusal.noSetIsBeingTimed }
        do {
            return try tick(timed.set, now: now, today: today, newID: newID)
        } catch is LiftRefusal {
            timer = .idle(lastSet: nil)
            return .none
        }
    }

    /// Ends a running rest: it is logged and the timer goes idle. Does nothing when no rest is running.
    @discardableResult
    public mutating func endRest(now: Date) -> LiftEffect {
        LiftEffect(changedDays: endRunningRest(at: LiftClock.milliseconds(now)))
    }

    /// Stops the timer without logging anything.
    public mutating func cancelTimer() {
        timer = .idle(lastSet: nil)
    }

    /// Drops a timer that was started more than three hours ago. Answers whether it did.
    @discardableResult
    public mutating func dropStaleTimer(now: Date) -> Bool {
        guard timer.isStale(now: now) else { return false }
        timer = .idle(lastSet: nil)
        return true
    }

    /// Sets how long a rest should last, in seconds: never negative, never over `LiftLimits.longestRest`.
    @discardableResult
    public mutating func setRestGoal(seconds: Int) -> LiftEffect {
        book.settings.restSeconds = LiftSettings.restSeconds(within: seconds)
        return LiftEffect(settingsChanged: true)
    }

    /// Deletes one entry of a day's timer log, by its position in the log.
    @discardableResult
    public mutating func removeTimerEntry(at index: Int, on day: DayKey) throws -> LiftEffect {
        guard book.days[day]?.timerLog.indices.contains(index) == true else { throw LiftRefusal.outOfRange(index) }
        change(day) { _ = $0.timerLog.remove(at: index) }
        return .day(day)
    }
}
