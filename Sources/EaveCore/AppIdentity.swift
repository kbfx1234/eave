import Darwin
import Foundation

/// The names this app goes by: on screen, on disk and on the wire.
///
/// A rebrand changes the literals here. Files under
/// `Sources/Eave/Resources` repeat some of them (markers, environment
/// keys, socket path, protocol fields) and have to change with them;
/// `AppIdentityTests` fails when the two disagree.
public enum AppIdentity {
    // MARK: - Brand and bundle

    public static let displayName = "Eave"
    /// Lower-case name used in file names. It is part of ordinary words
    /// ("weave", "leave"), so nothing may be recognised by the bare slug: use
    /// `ownSignature`.
    public static let slug = "eave"
    public static let bundleIdentifier = "io.github.kbfx1234.eave"
    public static let logSubsystem = "io.github.kbfx1234.eave"
    public static let queuePrefix = "io.github.kbfx1234.eave"
    public static let demoSessionName = displayName + "-Demo"

    public static func queueLabel(_ suffix: String) -> String {
        queuePrefix + "." + suffix
    }

    // MARK: - Files

    /// The app's folder in the home directory, locally and on remote hosts.
    public static let homeDirName = "." + slug
    public static let bridgeBinaryName = slug + "-bridge"
    public static let hookScriptName = slug + "-hook.sh"
    public static let remoteHookScriptName = remoteHookResource + ".py"
    /// Between a file's name and the timestamp of its backup.
    public static let backupSuffix = "." + slug + ".bak."
    /// Starts the names of the sockets and socket folders in /tmp.
    public static let socketPrefix = slug + "-"
    public static let bridgeLogPath = "/tmp/" + slug + "-bridge.log"
    /// The name this app had before the rebrand, used to recognise and migrate
    /// what that app left behind. Builds before #32 put the bridge and hook
    /// script at `~/.claude/hooks/codeisland-*`. History: it never changes.
    public static let legacySlug = "codeisland"
    public static let legacyDisplayName = "CodeIsland"

    public static func homeDir(under home: String = NSHomeDirectory()) -> String {
        home + "/" + homeDirName
    }

    public static func bridgePath(under home: String = NSHomeDirectory()) -> String {
        homeDir(under: home) + "/" + bridgeBinaryName
    }

    public static func defaultSocketPath(uid: uid_t = getuid()) -> String {
        "/tmp/\(socketPrefix)\(uid).sock"
    }

    // MARK: - Environment

    public static let envPrefix = "EAVE_"

    /// `envKey("SOCKET_PATH")` is `EAVE_SOCKET_PATH`.
    public static func envKey(_ suffix: String) -> String {
        envPrefix + suffix
    }

    // MARK: - Repository

    public static let repositoryURL = "https://github.com/kbfx1234/eave"
    public static let issuesURL = repositoryURL + "/issues"

    // MARK: - Bundled resources

    /// SwiftPM's `<package>_<target>` resource bundle: follows Package.swift.
    public static let resourceBundleName = "Eave_Eave"
    public static let opencodePluginResource = slug + "-opencode"
    public static let remoteOpencodePluginResource = slug + "-opencode-remote"
    public static let remoteHookResource = slug + "-remote-hook"
    public static let piExtensionResource = slug + "-pi"
    public static let ompExtensionResource = slug + "-omp"
    public static let openclawPluginResource = slug + "-openclaw"

    // MARK: - Ownership markers

    // Written into installed files; the installers look for them before they
    // update or remove one.
    public static let hookScriptMarker = displayName + " hook v"
    public static let opencodePluginMarker = slug + "-opencode-plugin"
    /// OMP's extension carries the same banner as Pi's.
    public static let piExtensionMarker = displayName + " pi extension"
    public static let openclawPluginMarker = displayName + " OpenClaw plugin"
    public static let minimaxPluginMarker = displayName + " MiniMax Code plugin"

    // MARK: - Recognising installed files

    /// What a command, path or file of this app's looks like.
    public static let ownSignature = HookSignature(slug: slug)
    /// The same for the app under its old name.
    public static let legacySignature = HookSignature(slug: legacySlug)

    // MARK: - Private hook-protocol fields

    public static let nativeAskRacingField = "_" + slug + "_native_ask_racing"
    public static let answerDetailsField = "_" + slug + "AnswerDetails"
}

/// The complete names an app's installers put on disk, matched as whole names:
/// `eave-bridge` is found in `~/.eave/eave-bridge` and not in `weave-bridge`,
/// and nothing matches a bare slug.
public struct HookSignature: Sendable {
    public let tokens: [String]

    public init(slug: String) {
        tokens = [
            "-bridge", "-hook.sh", "-remote-hook.py",
            "-opencode", "-opencode-remote", "-opencode-plugin",
            "-pi", "-omp", "-openclaw", "-plugin",
        ].map { slug + $0 } + [
            "/.\(slug)/",
            "plugins/\(slug).js", "plugins/\(slug)/hooks/",
            "extensions/\(slug).ts",
            "hooks/\(slug).json", "hooks/\(slug)-approvals.json",
            "agents/\(slug).json",
        ]
    }

    public func matches(_ text: String) -> Bool {
        tokens.contains { Self.text(text, mentions: $0) }
    }

    /// Whether `token` appears in `text` without being part of a longer name
    /// on either side. Case is ignored, as the file system ignores it.
    public static func text(_ text: String, mentions token: String) -> Bool {
        guard let first = token.first, let last = token.last else { return false }
        func continuesName(_ c: Character) -> Bool { c.isLetter || c.isNumber || c == "_" || c == "-" }
        var from = text.startIndex
        while let found = text.range(of: token, options: .caseInsensitive, range: from..<text.endIndex) {
            let joinedBefore = (first.isLetter || first.isNumber)
                && found.lowerBound > text.startIndex
                && continuesName(text[text.index(before: found.lowerBound)])
            let joinedAfter = (last.isLetter || last.isNumber)
                && found.upperBound < text.endIndex
                && continuesName(text[found.upperBound])
            if !joinedBefore && !joinedAfter { return true }
            from = text.index(after: found.lowerBound)
        }
        return false
    }
}
