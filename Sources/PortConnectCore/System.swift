import Foundation

/// Rosetta 2 runs the x86-64 Wine on Apple Silicon.
public enum Rosetta {
    public static var isNeeded: Bool {
        #if arch(arm64)
        return true
        #else
        return false
        #endif
    }

    public static var isInstalled: Bool {
        FileManager.default.fileExists(atPath: "/Library/Apple/usr/libexec/oah/libRosettaRuntime")
    }

    /// Installs Rosetta, asking for an administrator password via the standard macOS dialog.
    public static func install() async throws {
        let script = #"do shell script "/usr/sbin/softwareupdate --install-rosetta --agree-to-license" with administrator privileges"#
        try await Shell.check(Shell.tool("/usr/bin/osascript"), ["-e", script])
    }
}

/// Launchpad/Finder shortcuts: small .app bundles that start a program via portconnect-cli.
public enum Shortcuts {
    public static func create(for program: Program, in bottle: Bottle, cli: URL) throws -> URL {
        try Paths.ensure(Paths.shortcuts)
        let safeName = program.name.replacingOccurrences(of: "/", with: "-")
        let app = Paths.shortcuts.appendingPathComponent("\(safeName).app", isDirectory: true)
        let fm = FileManager.default
        if fm.fileExists(atPath: app.path) { try fm.removeItem(at: app) }
        let macOS = app.appendingPathComponent("Contents/MacOS", isDirectory: true)
        try Paths.ensure(macOS)

        let script = """
            #!/bin/bash
            # Created by PortConnect: starts "\(program.name)" in the bottle "\(bottle.name)".
            exec \(shellQuote(cli.path)) run-program \(shellQuote(bottle.id)) \(shellQuote(program.id.uuidString))
            """
        let executable = macOS.appendingPathComponent("launch")
        try script.write(to: executable, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executable.path)

        let plist: [String: Any] = [
            "CFBundleName": program.name,
            "CFBundleDisplayName": program.name,
            "CFBundleIdentifier": "app.portconnect.shortcut.\(bottle.id).\(program.id.uuidString.prefix(8))",
            "CFBundleExecutable": "launch",
            "CFBundlePackageType": "APPL",
            "CFBundleShortVersionString": "1.0",
            "LSUIElement": true,
            "LSApplicationCategoryType": "public.app-category.games",
        ]
        let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try data.write(to: app.appendingPathComponent("Contents/Info.plist"))
        return app
    }

    static func shellQuote(_ s: String) -> String {
        "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
