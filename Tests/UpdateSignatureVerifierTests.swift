import Foundation
import Security

/// Builds tiny synthetic app bundles, signs them ad hoc with `codesign`, and
/// checks that the updater only accepts bundles matching a requirement.
enum UpdateSignatureVerifierTests {
    private static let bundleID = "com.example.flowstate-signature-test"

    static func run() {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("flowstate-signature-tests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }

        testSignedBundleMatchingRequirementIsAccepted(root: root)
        testDifferentIdentifierIsRejected(root: root)
        testDifferentCertificateIsRejected(root: root)
        testUnsignedBundleIsRejected(root: root)
        testTamperedBundleIsRejected(root: root)
    }

    private static func testSignedBundleMatchingRequirementIsAccepted(root: URL) {
        let app = makeBundle(in: root, name: "Accepted")
        sign(app)
        expectAccepted(app, requirement: "identifier \"\(bundleID)\"")
    }

    private static func testDifferentIdentifierIsRejected(root: URL) {
        let app = makeBundle(in: root, name: "OtherIdentifier")
        sign(app)
        expectRejected(app, requirement: "identifier \"com.example.someone-else\"")
    }

    private static func testDifferentCertificateIsRejected(root: URL) {
        let app = makeBundle(in: root, name: "OtherCertificate")
        sign(app)
        let otherLeaf = String(repeating: "0", count: 40)
        expectRejected(app, requirement: "identifier \"\(bundleID)\" and certificate leaf = H\"\(otherLeaf)\"")
    }

    private static func testUnsignedBundleIsRejected(root: URL) {
        let app = makeBundle(in: root, name: "Unsigned")
        expectRejected(app, requirement: "identifier \"\(bundleID)\"")
    }

    private static func testTamperedBundleIsRejected(root: URL) {
        let app = makeBundle(in: root, name: "Tampered")
        sign(app)
        let resource = app.appendingPathComponent("Contents/Resources/notes.txt")
        try! Data("changed after signing".utf8).write(to: resource)
        expectRejected(app, requirement: "identifier \"\(bundleID)\"")
    }

    // MARK: - Helpers

    private static func expectAccepted(_ app: URL, requirement text: String, line: UInt = #line) {
        do {
            try UpdateSignatureVerifier.verify(appAt: app, satisfies: requirement(text))
        } catch {
            TestSupport.expect(false, "Expected \(app.lastPathComponent) to be accepted, got \(error)", line: line)
        }
    }

    private static func expectRejected(_ app: URL, requirement text: String, line: UInt = #line) {
        do {
            try UpdateSignatureVerifier.verify(appAt: app, satisfies: requirement(text))
            TestSupport.expect(false, "Expected \(app.lastPathComponent) to be rejected", line: line)
        } catch let error as UpdateSignatureError {
            if case .signatureRejected = error { return }
            TestSupport.expect(false, "Unexpected error \(error)", line: line)
        } catch {
            TestSupport.expect(false, "Unexpected error \(error)", line: line)
        }
    }

    private static func requirement(_ text: String) -> SecRequirement {
        var requirement: SecRequirement?
        let status = SecRequirementCreateWithString(text as CFString, [], &requirement)
        TestSupport.expect(status == errSecSuccess && requirement != nil, "Could not parse requirement \(text)")
        return requirement!
    }

    private static func makeBundle(in root: URL, name: String) -> URL {
        let fm = FileManager.default
        let app = root.appendingPathComponent("\(name).app")
        let macOS = app.appendingPathComponent("Contents/MacOS")
        let resources = app.appendingPathComponent("Contents/Resources")
        try! fm.createDirectory(at: macOS, withIntermediateDirectories: true)
        try! fm.createDirectory(at: resources, withIntermediateDirectories: true)
        try! fm.copyItem(at: URL(fileURLWithPath: "/usr/bin/true"), to: macOS.appendingPathComponent(name))
        try! Data("synthetic resource".utf8).write(to: resources.appendingPathComponent("notes.txt"))
        let info: [String: Any] = [
            "CFBundleIdentifier": bundleID,
            "CFBundleExecutable": name,
            "CFBundlePackageType": "APPL",
            "CFBundleShortVersionString": "1.0.0",
        ]
        let plist = try! PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
        try! plist.write(to: app.appendingPathComponent("Contents/Info.plist"))
        return app
    }

    private static func sign(_ app: URL) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
        process.arguments = ["--force", "--sign", "-", app.path]
        process.standardOutput = Pipe()
        process.standardError = Pipe()
        try! process.run()
        process.waitUntilExit()
        TestSupport.expect(process.terminationStatus == 0, "codesign failed for \(app.lastPathComponent)")
    }
}
