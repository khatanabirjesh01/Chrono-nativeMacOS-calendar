import Foundation

/// Official Google Tasks REST API v1 provider supporting multiple independent Google accounts.
/// Verified API behavior: Google Tasks REST API v1 `due` field is RFC 3339 date-only; time-of-day is discarded by Google.
/// Chrono explicitly surfaces this limitation and never fabricates or claims due-time sync for Google Tasks.
public actor GoogleTasksProvider {
    public static let dueTimeLimitationText = "Date only — Google Tasks API v1 does not support due times"
    private static let baseURL = URL(string: "https://tasks.googleapis.com/tasks/v1")!

    private let tokenStore: TokenStoring
    private let oauthClient: GoogleOAuthClient
    private let urlSession: URLSession
    private var clientId: String
    private var clientSecret: String?
    private var accounts: [GoogleAccountProfile]

    public init(
        tokenStore: TokenStoring = KeychainTokenStore(),
        oauthClient: GoogleOAuthClient = GoogleOAuthClient(),
        urlSession: URLSession = .shared,
        clientId: String = "",
        clientSecret: String? = nil,
        accounts: [GoogleAccountProfile] = []
    ) {
        self.tokenStore = tokenStore
        self.oauthClient = oauthClient
        self.urlSession = urlSession
        self.clientId = clientId
        self.clientSecret = clientSecret
        self.accounts = accounts
    }

    public func configure(clientId: String, clientSecret: String? = nil) {
        self.clientId = clientId.trimmingCharacters(in: .whitespacesAndNewlines)
        self.clientSecret = clientSecret?.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public func configuredAccounts() -> [GoogleAccountProfile] {
        accounts
    }

    public func setAccounts(_ newAccounts: [GoogleAccountProfile]) {
        self.accounts = newAccounts
    }

    public func addAccount() async throws -> GoogleAccountProfile {
        let (profile, token) = try await oauthClient.authorizeNewAccount(clientId: clientId, clientSecret: clientSecret)
        try tokenStore.saveToken(token, forAccount: profile.id)
        if let idx = accounts.firstIndex(where: { $0.id == profile.id || $0.email.lowercased() == profile.email.lowercased() }) {
            accounts[idx] = profile
        } else {
            accounts.append(profile)
        }
        return profile
    }

    public func reauthorizeAccount(_ account: GoogleAccountProfile) async throws -> GoogleAccountProfile {
        try await addAccount()
    }

    public func removeAccount(_ accountId: String) throws {
        try tokenStore.deleteToken(forAccount: accountId)
        accounts.removeAll { $0.id == accountId }
    }

    // MARK: - Task Lists (Paginated)

    public func fetchAllTaskLists() async throws -> [ChronoTaskList] {
        var allLists: [ChronoTaskList] = []
        for account in accounts {
            let lists = try await fetchTaskLists(for: account)
            allLists.append(contentsOf: lists)
        }
        return allLists
    }

    public func fetchTaskLists(for account: GoogleAccountProfile) async throws -> [ChronoTaskList] {
        var pageToken: String? = nil
        var result: [ChronoTaskList] = []

        repeat {
            var comps = URLComponents(url: Self.baseURL.appendingPathComponent("users/@me/lists"), resolvingAgainstBaseURL: false)!
            var items = [URLQueryItem(name: "maxResults", value: "100")]
            if let pageToken {
                items.append(URLQueryItem(name: "pageToken", value: pageToken))
            }
            comps.queryItems = items

            let data = try await authorizedRequest(url: comps.url!, method: "GET", body: nil, account: account)
            let decoded = try JSONDecoder().decode(GoogleTaskListPage.self, from: data)
            for list in decoded.items ?? [] {
                result.append(ChronoTaskList(
                    id: Self.compositeListId(accountId: account.id, listId: list.id),
                    provider: .googleTasks,
                    accountId: account.id,
                    accountName: "Google Tasks — \(account.email)",
                    title: list.title,
                    color: .defaultGreen,
                    isReadOnly: false
                ))
            }
            pageToken = decoded.nextPageToken
        } while pageToken != nil

        return result
    }

    // MARK: - Tasks CRUD (Paginated, Preserving Original IDs)

    public func fetchTasks(for list: ChronoTaskList, includeCompleted: Bool) async throws -> [ChronoReminder] {
        guard let account = accounts.first(where: { $0.id == list.accountId }) else {
            throw ChronoError.authenticationRequired(accountEmail: list.accountName)
        }
        let rawListId = Self.rawListId(fromComposite: list.id)
        var pageToken: String? = nil
        var result: [ChronoReminder] = []

        repeat {
            var comps = URLComponents(
                url: Self.baseURL.appendingPathComponent("lists/\(rawListId)/tasks"),
                resolvingAgainstBaseURL: false
            )!
            var queryItems = [
                URLQueryItem(name: "maxResults", value: "100"),
                URLQueryItem(name: "showCompleted", value: includeCompleted ? "true" : "false"),
                URLQueryItem(name: "showHidden", value: "false"),
                URLQueryItem(name: "showDeleted", value: "false")
            ]
            if let pageToken {
                queryItems.append(URLQueryItem(name: "pageToken", value: pageToken))
            }
            comps.queryItems = queryItems

            let data = try await authorizedRequest(url: comps.url!, method: "GET", body: nil, account: account)
            let decoded = try JSONDecoder().decode(GoogleTaskPage.self, from: data)
            for task in decoded.items ?? [] {
                if task.deleted == true { continue }
                if !includeCompleted && task.status == "completed" { continue }
                result.append(Self.mapTask(task, list: list))
            }
            pageToken = decoded.nextPageToken
        } while pageToken != nil

        return result
    }

    public func createTask(
        title: String,
        in list: ChronoTaskList,
        dueDate: Date?,
        notes: String?
    ) async throws -> ChronoReminder {
        guard let account = accounts.first(where: { $0.id == list.accountId }) else {
            throw ChronoError.authenticationRequired(accountEmail: list.accountName)
        }
        let rawListId = Self.rawListId(fromComposite: list.id)
        let url = Self.baseURL.appendingPathComponent("lists/\(rawListId)/tasks")

        let payload = GoogleTaskWritePayload(
            title: title,
            notes: notes?.isEmpty == true ? nil : notes,
            due: dueDate.map(Self.formatGoogleTasksDueDate),
            status: "needsAction",
            completed: nil
        )
        let body = try JSONEncoder().encode(payload)
        let data = try await authorizedRequest(url: url, method: "POST", body: body, account: account)
        let created = try JSONDecoder().decode(GoogleTaskDTO.self, from: data)
        return Self.mapTask(created, list: list)
    }

    public func updateTask(_ task: ChronoReminder, in list: ChronoTaskList) async throws -> ChronoReminder {
        guard let account = accounts.first(where: { $0.id == list.accountId }) else {
            throw ChronoError.authenticationRequired(accountEmail: list.accountName)
        }
        let rawListId = Self.rawListId(fromComposite: list.id)
        let url = Self.baseURL.appendingPathComponent("lists/\(rawListId)/tasks/\(task.id)")

        let payload = GoogleTaskWritePayload(
            title: task.title,
            notes: task.notes,
            due: task.dueDate.map(Self.formatGoogleTasksDueDate),
            status: task.isCompleted ? "completed" : "needsAction",
            completed: task.isCompleted ? Self.formatRFC3339Timestamp(task.completionDate ?? Date()) : nil
        )
        let body = try JSONEncoder().encode(payload)
        let data = try await authorizedRequest(url: url, method: "PATCH", body: body, account: account)
        let updated = try JSONDecoder().decode(GoogleTaskDTO.self, from: data)
        return Self.mapTask(updated, list: list)
    }

    public func setCompleted(_ task: ChronoReminder, isCompleted: Bool, in list: ChronoTaskList) async throws -> ChronoReminder {
        var copy = task
        copy.isCompleted = isCompleted
        copy.completionDate = isCompleted ? Date() : nil
        return try await updateTask(copy, in: list)
    }

    public func deleteTask(_ task: ChronoReminder, in list: ChronoTaskList) async throws {
        guard let account = accounts.first(where: { $0.id == list.accountId }) else {
            throw ChronoError.authenticationRequired(accountEmail: list.accountName)
        }
        let rawListId = Self.rawListId(fromComposite: list.id)
        let url = Self.baseURL.appendingPathComponent("lists/\(rawListId)/tasks/\(task.id)")
        _ = try await authorizedRequest(url: url, method: "DELETE", body: nil, account: account)
    }

    // MARK: - Authorized HTTP with Refresh & Backoff

    private func authorizedRequest(
        url: URL,
        method: String,
        body: Data?,
        account: GoogleAccountProfile,
        attempt: Int = 0
    ) async throws -> Data {
        var token = try await validAccessToken(for: account)
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("Bearer \(token.accessToken)", forHTTPHeaderField: "Authorization")
        if let body {
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }

        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await urlSession.data(for: request)
        } catch let urlError as URLError where urlError.code == .notConnectedToInternet || urlError.code == .networkConnectionLost {
            throw ChronoError.offline(action: "Google Tasks sync")
        } catch {
            throw ChronoError.networkFailure(message: error.localizedDescription)
        }

        guard let http = response as? HTTPURLResponse else {
            throw ChronoError.networkFailure(message: "Malformed response from Google Tasks API.")
        }

        if http.statusCode == 401 && attempt == 0 {
            // Try refreshing token once on 401
            if let refresh = token.refreshToken, !clientId.isEmpty {
                do {
                    token = try await oauthClient.refreshToken(refreshToken: refresh, clientId: clientId, clientSecret: clientSecret)
                    try tokenStore.saveToken(token, forAccount: account.id)
                    return try await authorizedRequest(url: url, method: method, body: body, account: account, attempt: 1)
                } catch {
                    markAccountNeedsReauth(account.id)
                    throw ChronoError.authenticationRequired(accountEmail: account.email)
                }
            } else {
                markAccountNeedsReauth(account.id)
                throw ChronoError.authenticationRequired(accountEmail: account.email)
            }
        }

        if http.statusCode == 429 || (500...599).contains(http.statusCode) {
            let retryAfter = http.value(forHTTPHeaderField: "Retry-After").flatMap(Int.init)
            if attempt < 2 {
                let delaySeconds = retryAfter ?? Int(pow(2.0, Double(attempt + 1)))
                try await Task.sleep(for: .seconds(min(delaySeconds, 10)))
                return try await authorizedRequest(url: url, method: method, body: body, account: account, attempt: attempt + 1)
            }
            if http.statusCode == 429 {
                throw ChronoError.rateLimited(retryAfterSeconds: retryAfter)
            }
            throw ChronoError.networkFailure(message: "Google Tasks API server error (HTTP \(http.statusCode)).")
        }

        guard (200...299).contains(http.statusCode) else {
            let detail = String(data: data, encoding: .utf8) ?? "HTTP \(http.statusCode)"
            throw ChronoError.saveFailed(reason: "Google Tasks API error (\(http.statusCode)): \(detail)")
        }

        return data
    }

    private func validAccessToken(for account: GoogleAccountProfile) async throws -> GoogleOAuthToken {
        guard let stored = try tokenStore.loadToken(forAccount: account.id) else {
            markAccountNeedsReauth(account.id)
            throw ChronoError.authenticationRequired(accountEmail: account.email)
        }
        if stored.isExpired {
            guard let refresh = stored.refreshToken, !clientId.isEmpty else {
                markAccountNeedsReauth(account.id)
                throw ChronoError.authenticationRequired(accountEmail: account.email)
            }
            do {
                let refreshed = try await oauthClient.refreshToken(refreshToken: refresh, clientId: clientId, clientSecret: clientSecret)
                try tokenStore.saveToken(refreshed, forAccount: account.id)
                return refreshed
            } catch {
                markAccountNeedsReauth(account.id)
                throw ChronoError.authenticationRequired(accountEmail: account.email)
            }
        }
        return stored
    }

    private func markAccountNeedsReauth(_ accountId: String) {
        if let idx = accounts.firstIndex(where: { $0.id == accountId }) {
            accounts[idx].needsReauthorization = true
        }
    }

    // MARK: - Formatting & Mapping

    public static func compositeListId(accountId: String, listId: String) -> String {
        "gtasks::\(accountId)::\(listId)"
    }

    public static func rawListId(fromComposite composite: String) -> String {
        let parts = composite.components(separatedBy: "::")
        return parts.count >= 3 ? parts[2] : composite
    }

    /// Formats a local calendar day as Google Tasks API v1 date-only RFC 3339 (`YYYY-MM-DDT00:00:00.000Z`).
    public static func formatGoogleTasksDueDate(_ date: Date) -> String {
        let comps = Calendar.current.dateComponents([.year, .month, .day], from: date)
        let y = comps.year ?? 2026
        let m = comps.month ?? 1
        let d = comps.day ?? 1
        return String(format: "%04d-%02d-%02dT00:00:00.000Z", y, m, d)
    }

    public static func parseGoogleTasksDueDate(_ rfc3339: String?) -> Date? {
        guard let rfc3339, rfc3339.count >= 10 else { return nil }
        let datePrefix = String(rfc3339.prefix(10))
        let parts = datePrefix.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        var comps = DateComponents()
        comps.year = parts[0]
        comps.month = parts[1]
        comps.day = parts[2]
        return Calendar.current.date(from: comps)
    }

    private static func formatRFC3339Timestamp(_ date: Date) -> String {
        let fmt = ISO8601DateFormatter()
        fmt.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fmt.string(from: date)
    }

    private static func mapTask(_ dto: GoogleTaskDTO, list: ChronoTaskList) -> ChronoReminder {
        let parsedDue = parseGoogleTasksDueDate(dto.due)
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let updatedDate = dto.updated.flatMap { iso.date(from: $0) }
        let completedDate = dto.completed.flatMap { iso.date(from: $0) }

        return ChronoReminder(
            id: dto.id, // Preserves original Google Task identifier
            provider: .googleTasks,
            listId: list.id,
            listTitle: list.title,
            accountId: list.accountId,
            accountName: list.accountName,
            title: dto.title ?? "(Untitled Task)",
            notes: dto.notes,
            dueDate: parsedDue,
            hasDueTime: false, // Google Tasks API v1 never returns due times
            dueTimeLimitationNote: Self.dueTimeLimitationText,
            priority: 0,
            isCompleted: dto.status == "completed",
            completionDate: completedDate,
            color: list.color,
            lastModifiedDate: updatedDate,
            etag: dto.etag
        )
    }
}

// MARK: - Google Tasks API v1 Wire DTOs

private struct GoogleTaskListPage: Decodable {
    let items: [GoogleTaskListDTO]?
    let nextPageToken: String?
}

private struct GoogleTaskListDTO: Decodable {
    let id: String
    let title: String
}

private struct GoogleTaskPage: Decodable {
    let items: [GoogleTaskDTO]?
    let nextPageToken: String?
}

private struct GoogleTaskDTO: Decodable {
    let id: String
    let etag: String?
    let title: String?
    let notes: String?
    let status: String?
    let due: String?
    let completed: String?
    let updated: String?
    let deleted: Bool?
}

private struct GoogleTaskWritePayload: Encodable {
    let title: String
    let notes: String?
    let due: String?
    let status: String
    let completed: String?
}
