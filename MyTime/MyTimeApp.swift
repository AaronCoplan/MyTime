import MyTimeUI

// The app target is only a shell: everything lives in the MyTimeKit package so it can be built
// and tested with `swift build` and `swift test`.
@main
enum Main {
    @MainActor static func main() {
        MyTimeApplication.run()
    }
}
