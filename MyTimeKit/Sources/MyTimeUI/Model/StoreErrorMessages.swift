import Foundation
import MyTimeCore

extension AppAlert {
    /// A sentence a person can act on, in place of the enum case the generic description prints.
    static func message(for error: StoreError) -> String {
        switch error {
        case .emptyTypeName:
            "A type needs a name."
        case .duplicateTypeName(let name):
            "There is already a type called “\(name)”."
        case .typeNotFound:
            "That type no longer exists."
        case .wouldNestMoreThanOneLevel:
            "Types nest only one level deep."
        case .typeHasEntries:
            "This type has entries, so it can’t be deleted. Merge it into another type instead."
        case .typeHasChildren:
            "This type has types nested under it. Move them to another parent first."
        case .typeIsArchived:
            "That type is archived. Unarchive it first."
        case .mergeIntoSelf:
            "A type can’t be merged into itself."
        case .typeAlreadyRunning:
            "That timer is already running."
        case .invalidColor(let color):
            "“\(color)” is not a color."
        case .entryNotFound:
            "That entry no longer exists."
        case .endBeforeStart:
            "The end is before the start."
        case .fileAlreadyImported(let batch):
            "“\(batch.fileName)” was already imported."
        case .importBatchNotFound:
            "That import no longer exists."
        case .importHasNoEntries:
            "There is nothing to import."
        case .missingDuration:
            "A row for a running entry needs a duration."
        case .cannotMoveRunningEntry:
            "This entry’s timer is still running under another type. Stop the timer, then import again."
        case .csvRow(let line, let inner):
            "Line \(line): \(message(for: inner))"
        case .databaseTooNew:
            "The data was saved by a newer version of MyTime. Update MyTime to open it."
        case .notAMyTimeDatabase:
            "This is not a MyTime database."
        case .database(let underlying):
            "The database refused the change (\(underlying))."
        }
    }
}
