import AppKit
import SwiftUI

struct Options {
    var view: String?
    var fixture: String?
    var size: CGSize?
    var scale: CGFloat = 2
    var out: URL?
    var list = false

    static let usage = "usage: render-view --view <TypeName> [--fixture <name>] [--size WxH] [--scale N] --out <dir> | --list"

    init(_ arguments: [String]) throws {
        var rest = arguments[...]
        while let flag = rest.popFirst() {
            if flag == "--list" { list = true; continue }
            guard let value = rest.popFirst() else { throw OptionError(message: "\(flag) needs a value") }
            switch flag {
            case "--view": view = value
            case "--fixture": fixture = value
            case "--size": size = try Self.size(value)
            case "--scale": scale = CGFloat(Double(value) ?? 2)
            case "--out": out = URL(fileURLWithPath: value, isDirectory: true)
            default: throw OptionError(message: "unknown option \(flag)")
            }
        }
    }

    static func size(_ text: String) throws -> CGSize {
        let parts = text.lowercased().split(separator: "x").compactMap { Double($0) }
        guard parts.count == 2, parts.allSatisfy({ $0 > 0 }) else { throw OptionError(message: "--size must look like 480x320") }
        return CGSize(width: parts[0], height: parts[1])
    }
}

struct OptionError: Error {
    let message: String
}

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("render-view: \(message)\n".utf8))
    exit(1)
}

@MainActor
func listFixtures() {
    for fixture in FixtureCatalog.all {
        print("\(fixture.view)\t--fixture \(fixture.name)\t\(Int(fixture.size.width))x\(Int(fixture.size.height))")
    }
}

@MainActor
func render(_ options: Options) throws {
    guard let view = options.view, let out = options.out else { fail(Options.usage) }
    guard let fixture = FixtureCatalog.find(view: view, name: options.fixture) else {
        fail("no fixture for \(view)\(options.fixture.map { " named \($0)" } ?? ""); run --list or add one in tools/render-view/Sources/Tool/Fixtures.swift")
    }
    try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    let renderer = SnapshotRenderer(size: options.size ?? fixture.size, scale: options.scale)
    let base = fixture.name == "default" ? fixture.view : "\(fixture.view)-\(fixture.name)"
    for (scheme, suffix) in [(ColorScheme.light, "light"), (.dark, "dark")] {
        let file = out.appending(path: "\(base)-\(suffix).png")
        try renderer.png(of: fixture.make(), scheme: scheme).write(to: file)
        print(file.path)
    }
}

_ = NSApplication.shared
NSApp.setActivationPolicy(.prohibited)
do {
    let options = try Options(Array(CommandLine.arguments.dropFirst()))
    if options.list { listFixtures() } else { try render(options) }
} catch let error as OptionError {
    fail("\(error.message)\n\(Options.usage)")
} catch {
    fail("\(error)")
}
