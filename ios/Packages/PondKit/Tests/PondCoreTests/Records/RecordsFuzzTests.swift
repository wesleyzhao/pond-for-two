import XCTest
@testable import PondCore

/// Random edits by two members (sometimes on three phones) with offline spells, lost requests
/// and replies, server errors, relaunches and timers, files of held records that cannot be
/// written, the app killed in the middle of writing to disk, and the server's data put back
/// from a backup; then everything heals and must agree, in memory and on disk.
///
/// Deterministic: a seed decides every choice, and a failure names its seed. `POND_FUZZ_SEEDS`
/// sets how many seeds run (120 unless set), `POND_FUZZ_FIRST` where they start.
@MainActor
final class RecordsFuzzTests: XCTestCase {
    func testPhonesAndServerAgreeAfterAnything() async throws {
        let environment = ProcessInfo.processInfo.environment
        let count = environment["POND_FUZZ_SEEDS"].flatMap { Int($0) } ?? 120
        let first = environment["POND_FUZZ_FIRST"].flatMap { UInt64($0) } ?? 0
        var problems: [String] = []
        var edits = 0, requests = 0, restores = 0, kills = 0
        var failures: [String: Int] = [:]
        for seed in first..<(first + UInt64(count)) {
            let run = try await Run(seed: seed).go()
            edits += run.edits
            requests += run.requests
            restores += run.restores
            kills += run.kills
            failures.merge(run.failures) { $0 + $1 }
            problems += run.problems.map { "seed \(seed): \($0)" }
            if problems.count >= 5 { break }
        }
        XCTAssertTrue(problems.isEmpty, "\n" + problems.joined(separator: "\n"))
        XCTAssertGreaterThan(edits, count * 10, "the runs did something")
        let codes = failures.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: ", ")
        if count >= 100 {
            XCTAssertGreaterThan(kills, 0, "no run killed the app in the middle of a sync")
            XCTAssertGreaterThan(restores, 0, "no run put the server's data back from a backup")
        }
        print("fuzz: \(count) seeds from \(first), \(edits) edits, \(requests) sync requests, \(kills) kills, \(restores) restores; edits that failed, by code: \(codes)")
    }

    @MainActor
    private final class Run {
        let seed: UInt64
        var rng: SeededRandom
        let world = PondWorld()
        var phones: [PondWorld.Phone] = []
        var disks: [FaultyDisk] = []
        var scripts: [ScriptedAPI] = []
        /// A copy of the server's data from earlier in the run, and its counter then.
        var backup: (data: InMemoryRecordsServer.Snapshot, seq: Int)?
        var restores = 0, kills = 0
        /// Every mutation id a phone ever had in its outbox, and every one it ever showed as failed
        /// (a failure goes away when the member edits the record again).
        var queued: [Set<String>] = []
        var failed: [Set<String>] = []
        /// The code each failed edit was shown with.
        var codes: [String: String] = [:]
        var made = 0
        var problems: [String] = []

        init(seed: UInt64) {
            self.seed = seed
            rng = SeededRandom(seed: seed)
        }

        func pick(_ bound: Int) -> Int { Int.random(in: 0..<bound, using: &rng) }

        /// With `POND_FUZZ_TRACE` set, every step of the run is printed: for following one seed.
        let traces = ProcessInfo.processInfo.environment["POND_FUZZ_TRACE"] != nil
        func trace(_ step: @autoclosure () -> String) {
            guard traces else { return }
            let phones = self.phones.map { phone in
                let state = phone.state
                return "\(state.cursor)/\(state.held.count)h/\(state.outbox.count)o\(phone.isOffline ? "/off" : "")"
            }
            print("  seed \(seed) server \(world.server.seq) phones \(phones.joined(separator: " ")): \(step())")
        }

        func go() async throws -> (edits: Int, requests: Int, problems: [String], failures: [String: Int], restores: Int, kills: Int) {
            world.options.pageSize = [nil, 1, 3, 500][pick(4)]
            world.options.mutationsPerRequest = [1, 3, 50][pick(3)]
            // Mostly the app's own patience with an edit the server fails on; sometimes much less,
            // so that giving up on one (which keeps it as a failure) happens in these runs too.
            world.options.attemptsBeforeParking = [8, 8, 2, 1][pick(4)]
            world.options.parkAfter = [3_600, 3_600, 20, 0][pick(4)]
            phones = [world.phone(0), world.phone(1)]
            if pick(3) == 0 { phones.append(world.secondPhone(for: 0)) }
            for phone in phones {
                disks.append(phone.breakableDisk())
                scripts.append(await phone.script())
            }
            queued = phones.map { _ in [] }
            failed = queued

            for _ in 0..<(40 + pick(60)) {
                world.clock.tick(Double(1 + pick(5_000)) / 1_000)
                let index = pick(phones.count)
                let phone = phones[index]
                let choice = pick(112)
                trace("phone \(index) does \(choice)")
                switch choice {
                case 0..<45:
                    edit(on: phone)
                case 45..<70:
                    await phone.sync()
                case 70..<78:
                    phone.isOffline.toggle()
                case 78..<86:
                    let faults: [InMemoryRecordsAPI.Fault] = [
                        .lostRequest, .lostReply, .status(500, code: "internal"), .status(503, code: ""),
                        .status(400, code: "invalid_request"), .status(413, code: ""), .status(429, code: "rate_limited"),
                        .status(400, code: ""), .status(404, code: "no_route"), .status(403, code: "forbidden"),
                        .status(500, code: "internal"), .status(502, code: ""),
                    ]
                    let planned = (0...pick(3)).map { _ in faults[pick(faults.count)] }
                    trace("  faults \(planned)")
                    phone.api.plan(planned)
                case 86..<92:
                    phone.relaunch()
                    scripts.append(await phone.script())
                case 92..<96:
                    await world.advance(by: Double(pick(400)))
                case 96..<100:
                    await world.settle()
                case 100..<104:
                    // Some files of held records cannot be written for a while (or can again).
                    // The sync document always can: an edit that is not on disk when the app
                    // is closed is lost, and no test should expect otherwise.
                    let failing = Set(Self.collections.filter { _ in pick(2) == 0 })
                    trace("  files that cannot be written: \(failing.sorted())")
                    disks[index].fail(failing)
                case 104..<108:
                    // The app is killed in the middle of a sync: a few more writes reach the
                    // disk, the rest never happen, and it is opened again.
                    kills += 1
                    let writes = pick(4)
                    trace("  killed after \(writes) writes")
                    disks[index].die(afterWrites: writes)
                    await phone.sync()
                    disks[index].die(afterWrites: nil)
                    phone.relaunch()
                    scripts.append(await phone.script())
                case 108..<110:
                    backup = (world.server.snapshot(), world.server.seq)
                default:
                    await restore()
                }
                note()
            }

            // Heal: everyone online, no more faults, past any rate limit, and sync to quiescence.
            for (phone, disk) in zip(phones, disks) {
                phone.isOffline = false
                phone.api.plan([])
                disk.fail([])
            }
            trace("heal")
            await world.advance(by: 3_700)
            await world.settle()
            await world.settle()
            note()
            trace("healed")
            try check()
            // And the disk says the same: opened again with no network, every phone is where it was.
            for (index, phone) in phones.enumerated() {
                let before = phone.state
                phone.relaunch()
                phone.isOffline = true
                if phone.state.held != before.held || phone.state.cursor != before.cursor || !phone.state.outbox.isEmpty {
                    problems.append("phone \(index) reads something else from its disk than it had in memory")
                }
            }
            return (made, world.server.syncCalls.count, problems, Dictionary(codes.values.map { ($0, 1) }, uniquingKeysWith: +), restores, kills)
        }

        static let collections = [Kinds.list.name, Kinds.own.name, Kinds.once.name, Kinds.sealed.name]

        /// Puts the server's data back from the backup, as restoring its database does, and
        /// lets every phone hear of it at once.
        ///
        /// Skipped when the contract could not tell a phone about it (section 1.11): a reset
        /// is only answered to a cursor that is ahead of the server's counter. A phone that
        /// holds something newer than the backup while the counter has caught up with its
        /// cursor would keep records from a history that no longer exists, and that is the
        /// contract's limit, not a fault of the client. So the backup is used only when every
        /// phone is either wholly inside it (it has heard of nothing newer, a deleted record
        /// included), or so far ahead that the edits still waiting on all phones cannot bring
        /// the counter up to its cursor before it has synced.
        func restore() async {
            guard let backup else { return }
            let waiting = phones.reduce(0) { $0 + $1.state.outbox.count }
            for phone in phones {
                let state = phone.state
                let inside = state.mark <= backup.seq
                let farAhead = state.cursor > backup.seq + 2 * waiting + 2
                guard inside || farAhead else { return }
            }
            restores += 1
            trace("  the server goes back to \(backup.seq)")
            world.server.restore(backup.data)
            for script in scripts { script.forgetResults() }
            for phone in phones {
                phone.isOffline = false
                phone.api.plan([])
                await phone.sync()
            }
        }

        func note() {
            for (index, phone) in phones.enumerated() {
                queued[index].formUnion(phone.state.outbox.map(\.id))
                failed[index].formUnion(phone.state.failures.map(\.id))
                for failure in phone.state.failures { codes[failure.id] = failure.code }
            }
        }

        func edit(on phone: PondWorld.Phone) {
            made += 1
            var value = Note(text: "s\(seed)-\(made)")
            var attachments: [Attachment] = []
            if pick(8) == 0 {
                let photo = Attachment(data: Data([UInt8(made % 256), 1, 2]), contentType: "image/jpeg")
                value = Note(text: photo.id, count: made)
                attachments = [photo]
            }
            let records = phone.records
            switch pick(10) {
            case 0..<4:
                let key = "k\(pick(4))"
                switch pick(5) {
                case 0..<3: records.put(value, in: Kinds.list, key: key, attachments: attachments)
                case 3: records.update(in: Kinds.list, key: key) { $0.count = self.made }
                default: records.delete(from: Kinds.list, key: key)
                }
            case 4..<6:
                let key = "k\(pick(3))"
                if pick(4) == 0 { records.delete(from: Kinds.own, key: key) } else { records.put(value, in: Kinds.own, key: key, attachments: attachments) }
            case 6..<8:
                let key = "k\(pick(3))"
                if pick(6) == 0 { records.delete(from: Kinds.once, key: key) } else { records.put(value, in: Kinds.once, key: key) }
            default:
                let key = "d\(pick(3))"
                if pick(8) == 0 {
                    records.delete(from: Kinds.sealed, key: key)
                } else {
                    records.put(value, in: Kinds.sealed, key: key, notify: Notify(title: "t", body: "b", link: "l"), attachments: attachments)
                }
            }
        }

        func check() throws {
            let server = world.server
            let answered = Set(server.syncCalls.filter { $0.status == 200 }.flatMap(\.mutationIDs))
            for (index, phone) in phones.enumerated() {
                let name = "phone \(index)"
                if !phone.state.outbox.isEmpty { problems.append("\(name) still has \(phone.state.outbox.count) edits waiting") }
                if phone.status != .idle { problems.append("\(name) is \(phone.status), not idle") }
                if phone.state.cursor != server.seq { problems.append("\(name) is at \(phone.state.cursor), the server at \(server.seq)") }

                // The phone holds exactly what a new phone of the same member would be sent.
                let truth = try server.everything(for: phone.me)
                if phone.state.held != truth {
                    let differing = Set(truth.keys).union(phone.state.held.keys).filter { truth[$0] != phone.state.held[$0] }
                    let details = differing.sorted().map { id in
                        func show(_ record: WireRecord?) -> String {
                            record.map { "seq \($0.seq) at \($0.at) by \($0.by.suffix(2))\($0.sealed ? " sealed" : "")" } ?? "nothing"
                        }
                        return "\(id): the phone has \(show(phone.state.held[id])), the server \(show(truth[id]))"
                    }
                    problems.append("\(name) and the server differ on \(details)")
                }

                // No edit vanished: each was answered by the server, or is shown as failed.
                let vanished = queued[index].subtracting(answered).subtracting(failed[index])
                if !vanished.isEmpty { problems.append("\(name) lost \(vanished.count) edits without an answer") }

                // What the mini app reads is what is held, with nothing left over from the outbox.
                for (id, record) in truth where phone.state.record(id)?.value != record.value || phone.state.record(id)?.isPending != false {
                    problems.append("\(name) shows \(id) differently from what it holds")
                }
                if phone.state.collections.reduce(0, { $0 + phone.state.records(in: $1).count }) != truth.count {
                    problems.append("\(name) shows records it does not hold")
                }
            }

            // Members agree on everything but what is sealed between them.
            let a = phones[0], b = phones[1]
            for collection in [Kinds.list, Kinds.once, Kinds.own] where a.texts(collection) != b.texts(collection) {
                problems.append("the members read \(collection.name) differently")
            }

            // Nothing a phone was told was applied is lost: the server still has that write or
            // a later one for the same record.
            let observer = InMemoryRecordsServer.Caller(member: a.me, device: "observer")
            var latest: [RecordID: Int] = [:]
            for member in world.members {
                for (id, record) in try server.everything(for: member) { latest[id] = max(latest[id] ?? 0, record.seq) }
            }
            var since = 1
            while server.seq >= 1 {
                let reply = try (server.sync(as: observer, body: ["since": .int(since)]).body ?? .null).decode(SyncReply.self)
                for record in reply.records where record.deleted { latest[record.id] = max(latest[record.id] ?? 0, record.seq) }
                since = reply.cursor
                if !reply.more { break }
            }
            for result in scripts.flatMap(\.results) where result.status == .applied {
                guard let record = result.record else {
                    problems.append("an applied result came without its record")
                    continue
                }
                if (latest[record.id] ?? 0) < record.seq { problems.append("\(record.id) was applied at seq \(record.seq) and is gone") }
            }
        }
    }
}
