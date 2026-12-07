import Foundation
import MyTimeCore

/// What the inline editor is changing: an existing entry or a new one, and the values so far.
struct EntryDraft: Equatable {
    enum Target: Equatable {
        case new
        case existing(Entry)
    }

    var target: Target
    var typeID: UUID
    var start: Date
    /// Ignored while the entry is running.
    var end: Date
    var comment: String

    var original: Entry? {
        if case .existing(let entry) = target { return entry }
        return nil
    }

    var isNew: Bool { original == nil }
    var isRunning: Bool { original?.isRunning ?? false }

    static func editing(_ entry: Entry, now: Date) -> EntryDraft {
        EntryDraft(target: .existing(entry), typeID: entry.typeID, start: entry.start,
                   end: entry.end ?? max(entry.start, now), comment: entry.comment)
    }

    /// A new hour-long entry ending now (to the minute), on today when it is in `week`, otherwise on
    /// the week's last day at the same clock time.
    static func new(typeID: UUID, week: DateInterval, calendar: Calendar, now: Date) -> EntryDraft {
        let endNow = minute(now)
        var end = endNow
        if !(week.start <= now && now < week.end) {
            let lastDay = calendar.startOfDay(for: week.end.addingTimeInterval(-1))
            let clock = calendar.dateComponents([.hour, .minute], from: endNow)
            end = calendar.date(bySettingHour: clock.hour ?? 12, minute: clock.minute ?? 0, second: 0, of: lastDay) ?? lastDay
        }
        let hourEarlier = calendar.date(byAdding: .hour, value: -1, to: end) ?? end.addingTimeInterval(-3600)
        // Kept inside the week, so saving the default never sends the screen to the week before.
        let start = max(hourEarlier, week.start)
        return EntryDraft(target: .new, typeID: typeID, start: start, end: end, comment: "")
    }

    /// The same edit on top of a fresher copy of the entry (it changed elsewhere while the editor
    /// was open). Fields the user changed keep their new value; the rest follow the fresh copy. In
    /// particular a timer stopped meanwhile stays stopped rather than being written back as running.
    func rebased(onto fresh: Entry) -> EntryDraft {
        guard let old = original, old.id == fresh.id else { return self }
        var draft = self
        draft.target = .existing(fresh)
        if typeID == old.typeID { draft.typeID = fresh.typeID }
        if start == old.start { draft.start = fresh.start }
        if let freshEnd = fresh.end, old.isRunning || end == old.end { draft.end = freshEnd }
        if comment == old.comment { draft.comment = fresh.comment }
        return draft
    }

    /// Whether `other` edits the same thing: the same entry, or both a new one.
    func hasSameTarget(as other: EntryDraft) -> Bool {
        original?.id == other.original?.id
    }

    // MARK: Editing

    /// The pickers edit to the minute. A value in the same minute as the current one is not a change,
    /// so an untouched field keeps its exact seconds and an approximate entry stays approximate.
    mutating func setStart(_ date: Date) {
        if Self.minute(date) != Self.minute(start) { start = Self.minute(date) }
    }

    mutating func setEnd(_ date: Date) {
        if Self.minute(date) != Self.minute(end) { end = Self.minute(date) }
    }

    // MARK: Validation

    func durationSeconds(now: Date) -> Int {
        let stop = isRunning ? now : end
        return Int(stop.timeIntervalSince(start).rounded(.down))
    }

    enum Problem: Equatable {
        case endNotAfterStart
        case startInFuture
        case endInFuture

        /// What to change, shown beside the duration while Save is disabled.
        var message: String {
            switch self {
            case .endNotAfterStart: "End must be after start"
            case .startInFuture: "Start is in the future"
            case .endInFuture: "End is in the future"
            }
        }
    }

    /// Why Save is disabled, if it is. A running entry cannot start after now. Any other entry
    /// must end after it starts (an entry of no length records nothing) and cannot end after now:
    /// one slip in the date field would otherwise record weeks that have not happened.
    func problem(now: Date) -> Problem? {
        if isRunning { return start > now ? .startInFuture : nil }
        guard end > start else { return .endNotAfterStart }
        return end > now ? .endInFuture : nil
    }

    func canSave(now: Date) -> Bool { problem(now: now) == nil }

    /// The entry to hand to `Store.updateEntry`. Moving either end of an approximate entry means the
    /// user has now stated the time, so it is no longer approximate.
    func updatedEntry() -> Entry? {
        guard var entry = original else { return nil }
        let wasEnd = entry.end
        let newEnd: Date? = entry.isRunning ? nil : end
        let timesChanged = start != entry.start || newEnd != wasEnd
        entry.typeID = typeID
        entry.start = start
        entry.end = newEnd
        entry.comment = trimmedComment
        if timesChanged { entry.approximate = false }
        return entry
    }

    var trimmedComment: String { comment.trimmingCharacters(in: .whitespacesAndNewlines) }

    static func minute(_ date: Date) -> Date {
        Date(timeIntervalSince1970: (date.timeIntervalSince1970 / 60).rounded(.down) * 60)
    }
}
