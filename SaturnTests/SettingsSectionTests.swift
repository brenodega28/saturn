import Foundation
import Testing
@testable import Saturn

@Suite struct SettingsSectionTests {
    @Test func decodesAccountsAndLegacyClaudeAccess() throws {
        let accounts = try JSONDecoder().decode(SettingsSection.self, from: Data(#""accounts""#.utf8))
        #expect(accounts == .accounts)

        let legacy = try JSONDecoder().decode(SettingsSection.self, from: Data(#""claudeAccess""#.utf8))
        #expect(legacy == .accounts)

        let encoded = try String(decoding: JSONEncoder().encode(SettingsSection.accounts), as: UTF8.self)
        #expect(encoded == #""accounts""#)
    }

    @Test func accountsSectionMetadataMatchesSpec() {
        #expect(SettingsSection.accounts.title == "Accounts")
        #expect(SettingsSection.accounts.symbol == "person.crop.circle")
    }
}
