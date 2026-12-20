import XCTest
@testable import PortConnectCore

final class CoreTests: XCTestCase {
    func testArgumentSplitter() {
        XCTAssertEqual(ArgumentSplitter.split(#"-a "two words" 'x y' z\ w"#), ["-a", "two words", "x y", "z w"])
        XCTAssertEqual(ArgumentSplitter.split("   "), [])
        XCTAssertEqual(ArgumentSplitter.split(#"--name="" -x"#), ["--name=", "-x"])
    }

    func testSlug() {
        XCTAssertEqual("Игры 2026".slug, "igry-2026")
        XCTAssertEqual("Steam / Epic".slug, "steam-epic")
        XCTAssertEqual("???".slug, "bottle")
    }

    func testTargetArguments() {
        XCTAssertEqual(WineContext.arguments(forTarget: "/a/setup.msi"), ["msiexec", "/i", "/a/setup.msi"])
        XCTAssertEqual(WineContext.arguments(forTarget: "/a/Game.lnk"), ["start", "/wait", "/unix", "/a/Game.lnk"])
        XCTAssertEqual(WineContext.arguments(forTarget: "/a/game.exe", arguments: ["-w"]), ["/a/game.exe", "-w"])
    }

    func testDllOverridesPerBackend() {
        let runtime = WineRuntime(id: "r", name: "r", version: "1", rootPath: "/tmp/r", managed: true)
        var bottle = Bottle(id: "b", name: "b", runtimeID: "r")
        bottle.settings.backend = .dxvk
        bottle.settings.dllOverrides = "dinput8=n,b"
        XCTAssertEqual(WineContext(bottle: bottle, runtime: runtime).dllOverrides, "d3d9,d3d10core,d3d11,dxgi=n,b;dinput8=n,b")
        bottle.settings.backend = .d3dmetal
        bottle.settings.dllOverrides = ""
        XCTAssertEqual(WineContext(bottle: bottle, runtime: runtime).dllOverrides, "d3d9,d3d10core,d3d11,dxgi=b")
    }

    func testEnvironment() {
        let runtime = WineRuntime(id: "r", name: "r", version: "1", rootPath: "/tmp/r", managed: true)
        var bottle = Bottle(id: "b", name: "b", runtimeID: "r")
        bottle.settings.metalHUD = true
        bottle.settings.environment = ["FOO": "1"]
        let env = WineContext(bottle: bottle, runtime: runtime).environment(extra: ["BAR": "2"])
        XCTAssertEqual(env["WINEPREFIX"], bottle.prefix.path)
        XCTAssertEqual(env["WINEMSYNC"], "1")
        XCTAssertEqual(env["MTL_HUD_ENABLED"], "1")
        XCTAssertEqual(env["FOO"], "1")
        XCTAssertEqual(env["BAR"], "2")
        XCTAssertTrue(env["PATH"]!.hasPrefix("/tmp/r/bin:"))
    }

    func testSettingsDecodeWithMissingKeys() throws {
        let decoded = try JSONDecoder().decode(BottleSettings.self, from: Data(#"{"backend":"dxvk"}"#.utf8))
        XCTAssertEqual(decoded.backend, .dxvk)
        XCTAssertEqual(decoded.windowsVersion, .win10)
        XCTAssertTrue(decoded.msync)
    }

    func testChannelAssetMatching() {
        let stable = RuntimeChannel.named("wine-stable")!
        XCTAssertTrue(stable.matches("wine-stable-10.0-osx64.tar.xz"))
        XCTAssertFalse(stable.matches("wine-devel-10.5-osx64.tar.xz"))
        XCTAssertFalse(stable.matches("wine-stable-10.0-osx64.pkg"))
        XCTAssertTrue(RuntimeChannel.named("wine-crossover")!.matches("wine-crossover-24.0.5-osx64.tar.xz"))
    }

    func testShortcutQuoting() {
        XCTAssertEqual(Shortcuts.shellQuote("it's"), #"'it'\''s'"#)
    }
}
