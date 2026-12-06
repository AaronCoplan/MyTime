import AppKit
import MyTimeCore
import MyTimeUI

// Development tool: draws the app's screens into PNG files, in light and dark appearance, from
// sample data in a throwaway in-memory database. Nothing here touches real data.
//
//   swift run MyTimeSnapshots <output folder> [name filter]

let arguments = Array(CommandLine.arguments.dropFirst())
guard let folder = arguments.first else {
    print("usage: MyTimeSnapshots <output folder> [name filter]")
    exit(2)
}
let filter = arguments.dropFirst().first
let output = URL(fileURLWithPath: folder, isDirectory: true)
try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)

let application = NSApplication.shared
application.setActivationPolicy(.accessory)

let calendar = Calendar.current
let now = SampleData.referenceNow(calendar: calendar)

for screen in SnapshotCatalog.screens where filter.map({ screen.name.contains($0) }) ?? true {
    for dark in [false, true] {
        // A fresh database per picture, so one screen's state never leaks into the next.
        let context = try await SnapshotContext(calendar: calendar, now: now)
        try await screen.prepare(context)
        await context.model.reload()
        let file = output.appendingPathComponent("\(screen.name)-\(dark ? "dark" : "light").png")
        try await SnapshotRenderer.render(screen.view(context), size: screen.size, dark: dark, to: file)
        print(file.path)
    }
}
exit(0)
