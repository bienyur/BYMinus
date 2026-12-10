// Standalone: compile with AppLanguage.swift and RemoteConfigStore.swift.
import Foundation

@main
enum RemoteConfigSchemaTests {
    static func main() throws {
        let decoder = JSONDecoder()
        let empty = try decode([:], using: decoder)
        precondition(empty == .fallback)

        let update: [String: Any] = [
            "latest_version": "9999.0.0", "force_update": true,
            "release_notes": "A published app update"
        ]
        let baseline = try decode(["update": update], using: decoder)
        precondition(baseline.update.latestVersion == "9999.0.0" && baseline.update.forceUpdate)
        precondition(baseline.update.releaseNotes == "A published app update")

        // Old server payloads must not change any part of the accepted configuration,
        // including when the removed fields have malformed values.
        let routingValues: [Any] = [
            ["reviewVersion": "2.2.0"], ["reviewVersion": "2.2.1"],
            ["reviewVersion": ""], ["reviewVersion": true], NSNull(), "invalid", []
        ]
        for paywall in [false, true] {
            for restore in [false, true] {
                for routing in routingValues {
                    let payload: [String: Any] = [
                        "update": update,
                        "purchase": ["paywall_enabled": paywall, "restore_enabled": restore],
                        "versionRouting": routing
                    ]
                    let config = try decode(payload, using: decoder)
                    precondition(config == baseline, "Functional switches must have no effect")
                }
            }
        }
        for purchase in [NSNull(), "invalid", true, ["paywall_enabled": "invalid"]] as [Any] {
            let config = try decode(["update": update, "purchase": purchase], using: decoder)
            precondition(config == baseline)
        }
        let oldOnly = try decode([
            "purchase": ["paywall_enabled": false, "restore_enabled": false],
            "versionRouting": ["reviewVersion": "2.2.0"]
        ], using: decoder)
        precondition(oldOnly == .fallback)

        // The schema contains only update metadata, with existing localization support.
        let localized = try decode([
            "update": [
                "latest_version": "2.3.0", "release_notes_i18n": ["en": "Update notes"]
            ]
        ], using: decoder)
        precondition(localized.update.latestVersion == "2.3.0" && !localized.update.forceUpdate)
        precondition(localized.update.releaseNotes == "Update notes")
        precondition(Set(Mirror(reflecting: baseline).children.compactMap(\.label)) == ["update"])
        print("PASS: update-only schema, ignored legacy review/payment switches, malformed legacy values, update notes and localization")
    }

    private static func decode(_ value: [String: Any], using decoder: JSONDecoder) throws -> AppRemoteConfig {
        try decoder.decode(AppRemoteConfig.self, from: JSONSerialization.data(withJSONObject: value))
    }
}
