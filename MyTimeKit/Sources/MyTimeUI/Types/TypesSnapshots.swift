import Foundation
import MyTimeCore
import SwiftUI

extension SnapshotCatalog {
    static var types: [SnapshotScreen] {
        [
            // As the mockup draws it: the child selected.
            typesScreen("types") { context in
                context.navigation.selectedTypeID = context.model.types.first { $0.name == "Coding @ Work" }?.id
            },
            typesScreen("types-parent-selected") { context in
                context.navigation.selectedTypeID = context.model.types.first { $0.name == "Work" }?.id
            },
            typesScreen("types-archived") { context in
                guard let inHouse = context.model.types.first(where: { $0.name == "In House" }) else { return }
                try await context.store.archiveType(id: inHouse.id, at: context.model.now())
                context.navigation.selectedTypeID = inHouse.id
            },
            // A new type with no entries, which is the only kind that can be deleted.
            typesScreen("types-new") { context in
                let type = try await context.store.createType(name: "New type", parentID: nil, colorHex: nil)
                context.navigation.selectedTypeID = type.id
            },
            typesScreen("types-narrow", size: CGSize(width: 820, height: 900)) { context in
                context.navigation.selectedTypeID = context.model.types.first { $0.name == "Coding @ Work" }?.id
            },
            SnapshotScreen("types-merge-sheet") { context in
                let types = context.model.types
                guard let coding = types.first(where: { $0.name == "Coding @ Work" }) else { return AnyView(EmptyView()) }
                return context.wrap(TypeMergeSheet(source: coding, entryCount: 48,
                                                   targets: TypeRows.mergeTargets(for: coding, in: types)))
            },
        ]
    }

    private static func typesScreen(_ name: String, size: CGSize = CGSize(width: 1280, height: 700),
                                    prepare: @escaping @MainActor (SnapshotContext) async throws -> Void) -> SnapshotScreen {
        SnapshotScreen(name, size: size, prepare: { context in
            context.navigation.section = .types
            try await prepare(context)
        }) {
            $0.wrap(MainWindowView())
        }
    }
}
