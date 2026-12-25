import XCTest
import EaveCore
@testable import Eave

/// The files under Resources are copied onto disk as they are, so they spell
/// out the identity `AppIdentity` holds. A rebrand has to change both.
@MainActor
final class AppIdentityTests: XCTestCase {
    private func resource(_ name: String, _ ext: String, in folder: String = "Resources") throws -> String {
        let url = Bundle.appModule.url(forResource: name, withExtension: ext, subdirectory: folder)
        return try String(contentsOf: XCTUnwrap(url, "missing resource \(name).\(ext)"), encoding: .utf8)
    }

    private func assert(_ text: String, contains expected: [String], _ file: String) {
        for value in expected {
            XCTAssertTrue(text.contains(value), "\(file) does not mention \(value)")
        }
    }

    func testLocalPluginsAgreeWithAppIdentity() throws {
        let socket = [AppIdentity.envKey("SOCKET_PATH"), "/tmp/\(AppIdentity.socketPrefix)"]
        assert(try resource(AppIdentity.opencodePluginResource, "js"),
               contains: socket + [AppIdentity.opencodePluginMarker, AppIdentity.answerDetailsField],
               "OpenCode plugin")
        assert(try resource(AppIdentity.piExtensionResource, "ts"),
               contains: socket + [AppIdentity.piExtensionMarker], "Pi extension")
        assert(try resource(AppIdentity.ompExtensionResource, "ts"),
               contains: socket + [AppIdentity.piExtensionMarker, AppIdentity.nativeAskRacingField,
                                   AppIdentity.answerDetailsField],
               "OMP extension")
        assert(try resource("index", "ts", in: "Resources/\(AppIdentity.openclawPluginResource)"),
               contains: socket + [AppIdentity.openclawPluginMarker], "OpenClaw plugin")
    }

    func testRemoteFilesAgreeWithAppIdentity() throws {
        let keys = ["SOCKET_PATH", "SOCKET_OWNER_UID", "REMOTE_HOST_ID", "REMOTE_HOST_NAME", "SOURCE"]
        assert(try resource(AppIdentity.remoteHookResource, "py"),
               contains: keys.map(AppIdentity.envKey) + ["/tmp/\(AppIdentity.socketPrefix)"],
               "remote hook")

        // Installing rewrites these lines by exact match, and a miss is silent.
        let installed = RemoteInstaller.remoteOpencodePluginForInstall(
            source: try resource(AppIdentity.remoteOpencodePluginResource, "js"),
            host: RemoteHost(id: "host-1", name: "devbox", host: "example.com"))
        for key in keys.dropLast() {
            XCTAssertFalse(installed.contains("process.env.\(AppIdentity.envKey(key))"), key)
        }
    }
}
