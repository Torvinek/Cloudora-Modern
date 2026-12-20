import Foundation

struct ServerCheck: Identifiable {
    enum Service: String {
        case installation, ocs, webDAV, smb, sftp

        var title: String {
            switch self {
            case .installation: return tr("diagnosticInstallation")
            case .ocs: return "Nextcloud OCS"
            case .webDAV: return "WebDAV"
            case .smb: return "SMB3"
            case .sftp: return "SFTP"
            }
        }
    }

    enum Result: Equatable {
        case success(version: String? = nil)
        case warning(String)
        case failure(String)
    }

    let service: Service
    let result: Result
    var id: Service { service }

    static func run(for account: Account) async -> [Self] {
        if account.kind == .smb {
            return [await check(.smb) {
                _ = try await SMBStorage(account: account).children(at: "")
                return .success()
            }]
        }
        if account.kind == .sftp {
            return [await check(.sftp) {
                _ = try await SFTPStorage(account: account).children(at: "")
                return .success()
            }]
        }
        guard account.kind == .nextcloud else {
            return [await check(.webDAV) {
                try await WebDAV(account: account).validateRoot()
                return .success()
            }]
        }

        let nextcloud = Nextcloud(account: account)
        async let installation = check(.installation) { try await nextcloud.installationStatus().result }
        async let ocs = check(.ocs) {
            _ = try await nextcloud.profile()
            return .success()
        }
        async let webDAV = check(.webDAV) {
            try await nextcloud.files.validateRoot()
            return .success()
        }
        return await [installation, ocs, webDAV]
    }

    private static func check(_ service: Service, operation: () async throws -> Result) async -> Self {
        do { return Self(service: service, result: try await operation()) }
        catch { return Self(service: service, result: .failure(failureDescription(error))) }
    }

    static func failureDescription(_ error: Error) -> String {
        switch error {
        case CloudError.http(301), CloudError.http(302), CloudError.http(303),
             CloudError.http(307), CloudError.http(308):
            return tr("diagnosticRedirect")
        case CloudError.http(503):
            return tr("diagnosticUnavailable")
        case is DecodingError:
            return tr("badResponse")
        case let error as URLError:
            switch error.code {
            case .dnsLookupFailed, .cannotFindHost: return tr("diagnosticDNS")
            case .notConnectedToInternet: return tr("diagnosticOffline")
            case .timedOut: return tr("diagnosticTimeout")
            default: return message(error)
            }
        default: return message(error)
        }
    }
}

struct NextcloudStatus: Decodable {
    let installed: Bool
    let maintenance: Bool
    let needsDbUpgrade: Bool
    let versionstring: String?

    var result: ServerCheck.Result {
        if !installed { return .warning(tr("diagnosticNotInstalled")) }
        if maintenance { return .warning(tr("diagnosticMaintenance")) }
        if needsDbUpgrade { return .warning(tr("diagnosticUpgrade")) }
        return .success(version: versionstring)
    }
}
