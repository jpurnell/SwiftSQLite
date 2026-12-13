import Foundation
import Testing

/// The shipped bar (train policy 7.1, check T4) and the manifest promises of 1.0.0: a tagged manifest resolves every
/// dependency by a released version, and the products, platform floors and tools version are the ones the Stability
/// article freezes. The rules are a function so that each can be shown to catch what it names, and the real
/// `Package.swift` is then held to them.
enum ManifestPolicy {

    /// One entry per rule broken, naming the rule and the offending line.
    static func violations(in manifest: String) -> [String] {
        var found: [String] = []
        for rawLine in manifest.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard !line.hasPrefix("//") else { continue }
            let rules: [(name: String, hit: Bool)] = [
                ("branch dependency", line.contains("branch:")),
                ("revision dependency", line.contains("revision:")),
                ("local path dependency", line.contains(".package(path:")),
                ("exact version", line.contains("exact:")),
                ("upToNextMinor range", line.contains(".upToNextMinor")),
                ("0.x floor", line.contains(".package(url:") && line.range(of: #"from: "0\."#, options: .regularExpression) != nil),
                ("pre-release version", line.contains(".package(url:") && line.range(of: #""\d+\.\d+\.\d+-"#, options: .regularExpression) != nil),
                ("unsafe flags", line.contains("unsafeFlags")),
            ]
            for rule in rules where rule.hit { found.append("\(rule.name): \(line)") }
        }
        return found
    }

    /// The code lines of the manifest (comments dropped).
    static func codeLines(in manifest: String) -> [String] {
        manifest.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.hasPrefix("//") }
    }

    /// The names inside `.library(name: "X", ...)`, in order.
    static func productNames(in manifest: String) -> [String] {
        codeLines(in: manifest).compactMap { line in
            guard line.hasPrefix(".library(name:") else { return nil }
            return line.split(separator: "\"", omittingEmptySubsequences: false).dropFirst().first.map(String.init)
        }
    }

    static func packageManifest() throws -> String {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent("Package.swift"), encoding: .utf8)
    }
}

@Suite("Manifest policy: no branch, revision, path, exact, 0.x or pre-release dependency; the frozen manifest promises")
struct ManifestPolicyTests {

    @Test("each rule catches what it names", arguments: [
        (#".package(url: "https://example.com/a.git", branch: "main")"#, "branch dependency"),
        (#".package(url: "https://example.com/a.git", revision: "abc")"#, "revision dependency"),
        (#".package(path: "../A")"#, "local path dependency"),
        (#".package(url: "https://example.com/a.git", exact: "1.0.0")"#, "exact version"),
        (#".package(url: "https://example.com/a.git", .upToNextMinor(from: "0.3.0"))"#, "upToNextMinor range"),
        (#".package(url: "https://example.com/a.git", from: "0.11.0"),"#, "0.x floor"),
        (#".package(url: "https://example.com/a.git", from: "1.0.0-beta.4"),"#, "pre-release version"),
        (#"swiftSettings: [.unsafeFlags(["-Ounchecked"])]"#, "unsafe flags"),
    ])
    func ruleCatches(line: String, rule: String) {
        let found = ManifestPolicy.violations(in: line)
        #expect(found.contains { $0.hasPrefix(rule) }, "expected \(rule), got \(found)")
    }

    @Test("a comment that mentions a rule is not a violation")
    func commentsAreIgnored() {
        #expect(ManifestPolicy.violations(in: "// not branch: main, nor exact: 1.0.0") == [])
    }

    @Test("a copy of the manifest with a local path dependency fails the check")
    func aLocalPathCopyFails() throws {
        let tampered = try ManifestPolicy.packageManifest()
            .replacingOccurrences(of: ".package(url: \"https://github.com/apple/swift-docc-plugin\", from: \"1.3.0\")",
                                  with: ".package(path: \"../swift-docc-plugin\")")
        #expect(ManifestPolicy.violations(in: tampered).contains { $0.hasPrefix("local path dependency") })
    }

    @Test("this package's Package.swift breaks no rule")
    func thisManifestIsClean() throws {
        #expect(ManifestPolicy.violations(in: try ManifestPolicy.packageManifest()) == [])
    }

    @Test("the only dependency is swift-docc-plugin, required from a 1.x release, and it is for documentation only")
    func onlyTheDocCPlugin() throws {
        let dependencies = ManifestPolicy.codeLines(in: try ManifestPolicy.packageManifest()).filter { $0.contains(".package(") }
        #expect(dependencies.count == 1)
        for line in dependencies {
            #expect(line.contains(try Regex(#"from: "[1-9]\d*\.\d+\.\d+""#)), "\(line)")
            #expect(line.contains("swift-docc-plugin"))
        }
    }

    @Test("the products are exactly SwiftSQLite and SwiftSQLiteTesting; CSwiftSQLite is not one")
    func productsAreFrozen() throws {
        let manifest = try ManifestPolicy.packageManifest()
        #expect(ManifestPolicy.productNames(in: manifest) == ["SwiftSQLite", "SwiftSQLiteTesting"])
        #expect(!ManifestPolicy.productNames(in: manifest).contains("CSwiftSQLite"))
    }

    @Test("the tools version is 6.2 and the platform floors are macOS 14, iOS 17, watchOS 10, tvOS 17 and visionOS 1")
    func toolsVersionAndPlatformFloorsAreFrozen() throws {
        let manifest = try ManifestPolicy.packageManifest()
        #expect(manifest.hasPrefix("// swift-tools-version: 6.2\n"))
        #expect(ManifestPolicy.codeLines(in: manifest).contains(
            "platforms: [.macOS(.v14), .iOS(.v17), .watchOS(.v10), .tvOS(.v17), .visionOS(.v1)],"))
    }

    @Test("CSwiftSQLite is linked only on Linux and Android, in the library and in the tests, and nowhere unconditionally")
    func systemLibraryIsLinuxOnly() throws {
        let lines = ManifestPolicy.codeLines(in: try ManifestPolicy.packageManifest())
        let linked = lines.filter { $0.contains(".target(name: \"CSwiftSQLite\"") }
        #expect(linked.count == 2)
        for line in linked { #expect(line.contains(".when(platforms: [.linux, .android])"), "\(line)") }
        // The system-library declaration itself is the only other place the name appears.
        let others = lines.filter { $0.contains("\"CSwiftSQLite\"") && !$0.contains(".target(name: \"CSwiftSQLite\"") }
        #expect(others.allSatisfy { $0.contains(".systemLibrary(") || $0.contains("name: \"CSwiftSQLite\"") }, "\(others)")
    }
}
