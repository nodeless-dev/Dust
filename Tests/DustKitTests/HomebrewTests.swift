import Testing
import Foundation
@testable import DustKit

private let example = Data("""
    {"formulae":[{"name":"python@3.14","installed_versions":["3.14.1"],"current_version":"3.14.2","pinned":false}],
     "casks":[{"name":"example","installed_versions":["2"],"current_version":"3","pinned":false}]}
    """.utf8)

@Test func twoKindsAndNoImplicitUpgrade() throws {
    let packages = try Homebrew.parse(example)
    #expect(packages.count == 2)
    #expect(try Homebrew.commands(.check).isEmpty)
    #expect(try Homebrew.commands(.update) == [["update"]])
    #expect(try Homebrew.commands(.upgrade(packages)) == [["upgrade", "--formula", "python@3.14"], ["upgrade", "--cask", "example"]])
    #expect(try Homebrew.commands(.upgrade([packages[1]])) == [["upgrade", "--cask", "example"]])
    #expect(throws: Homebrew.Failure.self) { try Homebrew.commands(.upgrade([])) }
}

@Test func invalidPackagesAndPinnedVersionsAreRejected() throws {
    #expect(throws: Homebrew.Failure.self) { try Homebrew.parse(Data()) }
    for name in ["--force", "un paquet", "../folder", "", "a/b/.."] {
        let item = BrewPackage(name: name, installed: "1", available: "2", pinned: false, kind: .formula)
        #expect(throws: Homebrew.Failure.self) { try Homebrew.commands(.upgrade([item])) }
    }
    let fixed = BrewPackage(name: "app", installed: "1", available: "2", pinned: true, kind: .cask)
    #expect(throws: Homebrew.Failure.self) { try Homebrew.commands(.upgrade([fixed])) }
}
