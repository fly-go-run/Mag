import AppKit

@main
enum MagpieMain {
    @MainActor
    static func main() {
        #if DEBUG
        // Dev-only isolation: HOME overrides don't redirect FileManager's
        // Application Support lookup, so running the bare debug binary would
        // otherwise open the real user database.
        if let rootPath = ProcessInfo.processInfo.environment["MAGPIE_ROOT_DIR"], !rootPath.isEmpty {
            AppPaths.rootDirectoryOverride = URL(fileURLWithPath: rootPath, isDirectory: true)
        }
        #endif

        LegacyMigration.runIfNeeded()

        let appDelegate = AppDelegate()
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.delegate = appDelegate
        // Accessory apps show no menu bar, but ⌘C/⌘V/⌘A only dispatch through
        // main-menu key equivalents — without this, copy inside the preview
        // bubble and paste into the search field are dead keys.
        app.mainMenu = makeMainMenu()
        app.run()
    }

    @MainActor
    private static func makeMainMenu() -> NSMenu {
        let mainMenu = NSMenu()

        let editMenuItem = NSMenuItem()
        let editMenu = NSMenu(title: "Edit")
        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)

        editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        editMenu.addItem(NSMenuItem.separator())
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")

        return mainMenu
    }
}
