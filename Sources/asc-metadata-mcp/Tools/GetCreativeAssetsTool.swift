import AppStoreConnect
import AppStoreAPI
import Foundation
import MCP

/// Read-only: reports whether an app's product page header and search results creative assets
/// (iOS 27 / iPadOS 27, App Asset Library) are placed, per App Store version localization.
///
/// API chain: apps/{id}/appStoreVersions → appStoreVersionLocalizations →
/// appStoreVersionLocalizations/{id}/placements filtered to PRODUCT_PAGE_HEADER_ASSET and
/// APP_STORE_SEARCH_RESULTS_ASSET. Checks the live (READY_FOR_SALE) version and the newest
/// version when it differs, because approved assets can change on a live app without a new
/// version while new placements usually travel with the next submission.
enum GetCreativeAssetsTool {
    typealias PlacementType = Resources.V1.AppStoreVersionLocalizations.WithID.Placements.FilterPlacementType

    static let tool = Tool(
        name: "get_creative_assets",
        description: """
            Read-only. Check whether an app has a product page header asset and a search results asset \
            (App Store creative assets, shown on iOS 27 / iPadOS 27 and later) placed on its App Store \
            versions, per locale, with each placement's media type and review state. Returns a summary \
            status: "set" (both placed and approved in every locale), "partial", or "none".
            """,
        inputSchema: .object([
            "type": "object",
            "properties": .object([
                "appId": .object(["type": "string", "description": "App Store app ID"]),
                "locale": .object([
                    "type": "string",
                    "description": "Optional locale (e.g. en-US). Omit to check every localization.",
                ]),
            ]),
            "required": .array([.string("appId")]),
        ])
    )

    static func handle(
        arguments: [String: Value]?,
        client: AppStoreConnectClient
    ) async throws -> CallTool.Result {
        guard let appId = arguments?["appId"]?.stringValue else {
            return error("appId is required")
        }
        let localeFilter = arguments?["locale"]?.stringValue

        let versions = try await client.send(Resources.v1.apps.id(appId).appStoreVersions.get()).data
        guard let newest = versions.first else {
            return error("No App Store version found for app \(appId)")
        }
        let live = versions.first { $0.attributes?.appStoreState == .readyForSale }
        var targets: [(label: String, version: AppStoreVersion)] = []
        if let live { targets.append(("live", live)) }
        if newest.id != live?.id { targets.append(("newest", newest)) }

        var reports: [[String: Any]] = []
        var allComplete = true
        var anyPlaced = false

        for (label, version) in targets {
            let locs = try await client.send(
                Resources.v1.appStoreVersions.id(version.id).appStoreVersionLocalizations.get(
                    filterLocale: localeFilter.map { [$0] }
                )
            ).data

            var perLocale: [[String: Any]] = []
            for loc in locs {
                let locale = loc.attributes?.locale ?? ""
                do {
                    let placements = try await client.send(
                        Resources.v1.appStoreVersionLocalizations.id(loc.id).placements.get(
                            filterPlacementType: [.productPageHeaderAsset, .appStoreSearchResultsAsset],
                            limit: 50
                        )
                    ).data
                    let header = placements.filter { $0.attributes?.placementType == .productPageHeaderAsset }
                    let search = placements.filter { $0.attributes?.placementType == .appStoreSearchResultsAsset }
                    if !header.isEmpty || !search.isEmpty { anyPlaced = true }
                    if !(isApproved(header) && isApproved(search)) { allComplete = false }
                    perLocale.append([
                        "locale": locale,
                        "header": describe(header),
                        "searchResults": describe(search),
                    ])
                } catch {
                    allComplete = false
                    let message = (error as? ResponseError).map(ResponseErrorFormatter.format) ?? "\(error)"
                    perLocale.append(["locale": locale, "error": message])
                }
            }

            reports.append([
                "which": label,
                "versionId": version.id,
                "versionString": version.attributes?.versionString ?? "",
                "appStoreState": version.attributes?.appStoreState?.rawValue ?? "",
                "localizations": perLocale,
            ])
        }

        let status = allComplete && anyPlaced ? "set" : (anyPlaced ? "partial" : "none")
        let result: [String: Any] = [
            "appId": appId,
            "status": status,
            "note": "Creative assets render on iOS 27 / iPadOS 27 and later. Guideline 2.3.14: no pricing or unverifiable claims.",
            "versions": reports,
        ]
        let json = try JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted, .sortedKeys])
        return .init(content: [.text(text: String(data: json, encoding: .utf8) ?? "{}", annotations: nil, _meta: nil)])
    }

    private static func isApproved(_ placements: [AppAssetLibraryPlacement]) -> Bool {
        placements.contains { $0.attributes?.state == .parentApproved }
    }

    private static func describe(_ placements: [AppAssetLibraryPlacement]) -> Any {
        if placements.isEmpty { return "missing" }
        return placements.map { p -> [String: String] in
            [
                "placementId": p.id,
                "mediaType": p.attributes?.mediaType?.rawValue ?? "",
                "placementGroup": p.attributes?.placementGroup ?? "",
                "state": p.attributes?.state?.rawValue ?? "",
            ]
        }
    }

    private static func error(_ message: String) -> CallTool.Result {
        .init(content: [.text(text: "Error: \(message)", annotations: nil, _meta: nil)], isError: true)
    }
}
