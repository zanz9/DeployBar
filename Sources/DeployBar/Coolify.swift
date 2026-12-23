import Foundation

struct Deployment: Decodable, Identifiable, Sendable {
    let id: String
    let deploymentUUID: String?
    let deploymentPath: String?
    let applicationID: String?
    let applicationUUID: String?
    let environmentID: String?
    let applicationName: String?
    let serverName: String?
    let projectName: String?
    let environmentName: String?
    let status: String
    let createdAt: String?
    let commitMessage: String?

    enum CodingKeys: String, CodingKey {
        case id, deploymentUUID = "deployment_uuid", applicationID = "application_id"
        case applicationUUID = "application_uuid", environmentID = "environment_id"
        case applicationName = "application_name", serverName = "server_name", status
        case projectName = "project_name", environmentName = "environment_name"
        case deploymentPath = "deployment_url"
        case createdAt = "created_at", commitMessage = "commit_message"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        deploymentUUID = c.flex(.deploymentUUID)
        deploymentPath = c.flex(.deploymentPath)
        id = try deploymentUUID ?? c.flex(.id) ?? {
            throw DecodingError.valueNotFound(String.self, .init(codingPath: decoder.codingPath, debugDescription: "Missing deployment identifier"))
        }()
        applicationID = c.flex(.applicationID)
        applicationUUID = c.flex(.applicationUUID)
        environmentID = c.flex(.environmentID)
        applicationName = c.flex(.applicationName)
        serverName = c.flex(.serverName)
        projectName = c.flex(.projectName)
        environmentName = c.flex(.environmentName)
        status = c.flex(.status) ?? "unknown"
        createdAt = c.flex(.createdAt)
        commitMessage = c.flex(.commitMessage)
    }

    func dashboardURL(origin: URL, applicationUUID: String? = nil,
                      environmentUUID: String? = nil, projectUUID: String? = nil) -> URL? {
        guard let deploymentUUID, Self.isRouteID(deploymentUUID),
              var base = URLComponents(url: origin, resolvingAgainstBaseURL: false),
              base.scheme == "https", let host = base.host, base.user == nil, base.password == nil,
              base.query == nil, base.fragment == nil else { return nil }
        let prefix = base.percentEncodedPath
        var route: [String]?
        if let deploymentPath, let supplied = URLComponents(string: deploymentPath),
           supplied.user == nil, supplied.password == nil, supplied.query == nil, supplied.fragment == nil {
            let absolute = supplied.scheme == "https" && supplied.host?.lowercased() == host.lowercased()
                && (supplied.port ?? 443) == (base.port ?? 443)
            let relative = supplied.scheme == nil && supplied.host == nil && deploymentPath.hasPrefix("/")
                && !deploymentPath.hasPrefix("//")
            if absolute || relative {
                let encodedPath = supplied.percentEncodedPath
                if encodedPath.hasPrefix("/") {
                    let appPath = !prefix.isEmpty && encodedPath.hasPrefix(prefix + "/")
                        ? String(encodedPath.dropFirst(prefix.count)) : encodedPath
                    let parts = appPath.dropFirst().split(separator: "/", omittingEmptySubsequences: false).map(String.init)
                    if parts.count == 8, parts[0] == "project", parts[2] == "environment",
                       parts[4] == "application", parts[6] == "deployment", parts[7] == deploymentUUID,
                       [parts[1], parts[3], parts[5]].allSatisfy(Self.isRouteID),
                       applicationUUID.map({ $0 == parts[5] }) ?? true {
                        route = parts
                    }
                }
            }
        }
        if route == nil, let projectUUID, let environmentUUID, let applicationUUID,
           [projectUUID, environmentUUID, applicationUUID].allSatisfy(Self.isRouteID) {
            route = ["project", projectUUID, "environment", environmentUUID,
                     "application", applicationUUID, "deployment", deploymentUUID]
        }
        guard let route else { return nil }
        base.percentEncodedPath = prefix + "/" + route.joined(separator: "/")
        return base.url
    }

    private static func isRouteID(_ value: String) -> Bool {
        !value.isEmpty && value.utf8.allSatisfy {
            (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 45 || $0 == 95
        }
    }

    var canonicalStatus: String {
        status.lowercased().split(whereSeparator: { $0 == "_" || $0 == "-" || $0.isWhitespace }).joined(separator: " ")
    }
    var active: Bool { ["queued", "pending", "in progress", "building", "running"].contains(canonicalStatus) }
    var date: Date? {
        guard let value = createdAt else { return nil }
        let iso = ISO8601DateFormatter()
        iso.formatOptions.insert(.withFractionalSeconds)
        if let date = iso.date(from: value) { return date }
        iso.formatOptions.remove(.withFractionalSeconds)
        if let date = iso.date(from: value) { return date }
        let sql = DateFormatter()
        sql.locale = Locale(identifier: "en_US_POSIX")
        sql.timeZone = TimeZone(secondsFromGMT: 0)
        sql.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return sql.date(from: value)
    }
    var statusLabel: String {
        switch canonicalStatus {
        case "queued", "pending": return "В очереди"
        case "in progress", "building", "running": return "В процессе"
        case "finished", "success", "succeeded": return "Успешно"
        case "failed", "error": return "Ошибка"
        case "cancelled by user", "cancelled", "canceled": return "Отменён"
        default: return status == "unknown" ? "Неизвестно" : status
        }
    }
}

private extension KeyedDecodingContainer {
    func flex(_ key: Key) -> String? {
        if let string = try? decode(String.self, forKey: key) { return string }
        if let int = try? decode(Int.self, forKey: key) { return String(int) }
        return nil
    }
}

struct CoolifyApplication: Decodable, Sendable {
    let uuid: String
    let id: String?
    let name: String?
    let environmentID: String?
    let environmentName: String?
    let projectName: String?

    enum CodingKeys: String, CodingKey {
        case uuid, id, name, environmentID = "environment_id", environmentName = "environment_name"
        case projectName = "project_name"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        uuid = try c.decode(String.self, forKey: .uuid)
        id = c.flex(.id)
        name = c.flex(.name)
        environmentID = c.flex(.environmentID)
        environmentName = c.flex(.environmentName)
        projectName = c.flex(.projectName)
    }
}

struct CoolifyProject: Decodable, Sendable {
    let uuid: String
    let name: String?
    let environments: [EnvironmentEntry]?
    struct EnvironmentEntry: Decodable, Sendable {
        let id: String?
        let uuid: String?
        let name: String?
        enum CodingKeys: String, CodingKey { case id, uuid, name }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            id = c.flex(.id)
            uuid = c.flex(.uuid)
            name = c.flex(.name)
        }
    }
}

enum CoolifyError: LocalizedError {
    case badURL, response, http(Int), schema, noToken, keychain(Int32)
    var errorDescription: String? {
        switch self {
        case .badURL: return "Укажи HTTPS-адрес панели Coolify."
        case .response: return "Сервер вернул неизвестный ответ."
        case .http(401): return "Coolify не принял токен. Проверь его в настройках."
        case .http(403): return "Нет доступа. Проверь право read, команду и IP-настройки API."
        case .http(404): return "API не найден. Проверь адрес панели и версию Coolify."
        case .http(429): return "Coolify ограничил частоту запросов. Попробуем позже."
        case .http(let code): return "Coolify вернул HTTP \(code)."
        case .schema: return "Ответ не похож на API Coolify. Проверь адрес и версию панели."
        case .noToken: return "Введи токен с правом read."
        case .keychain(let status): return "Не удалось сохранить или прочитать токен в Keychain (\(status))."
        }
    }
}

final class RejectRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

protocol CoolifyServing: Sendable {
    func current() async throws -> [Deployment]
    func applications() async throws -> [CoolifyApplication]
    func projects() async throws -> [CoolifyProject]
    func environments(in project: CoolifyProject) async throws -> [CoolifyProject.EnvironmentEntry]
    func history(of app: CoolifyApplication) async throws -> [Deployment]
    func projectDetails(_ project: CoolifyProject) async throws -> CoolifyProject
}

extension CoolifyServing {
    func projectDetails(_ project: CoolifyProject) async throws -> CoolifyProject { project }
}

struct CoolifyClient: CoolifyServing {
    let origin: URL
    let token: String
    private static let session = URLSession(configuration: .ephemeral, delegate: RejectRedirects(), delegateQueue: nil)

    static func validatedOrigin(_ address: String) throws -> URL {
        let text = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard var url = URLComponents(string: text), url.scheme?.lowercased() == "https",
              let host = url.host, !host.isEmpty, url.user == nil, url.password == nil,
              url.query == nil, url.fragment == nil else { throw CoolifyError.badURL }
        url.scheme = "https"
        while url.path.hasSuffix("/") { url.path.removeLast() }
        if url.path.hasSuffix("/api/v1") { url.path.removeLast(7) }
        guard let origin = url.url else { throw CoolifyError.badURL }
        return origin
    }

    init(origin: URL, token: String) { self.origin = origin; self.token = token }

    private func get<T: Decodable>(_ type: T.Type, segments: [String], query: [URLQueryItem] = []) async throws -> T {
        var url = origin.appendingPathComponent("api").appendingPathComponent("v1")
        for segment in segments { url.appendPathComponent(segment) }
        guard var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { throw CoolifyError.badURL }
        if !query.isEmpty { parts.queryItems = query }
        guard let endpoint = parts.url else { throw CoolifyError.badURL }
        var request = URLRequest(url: endpoint, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 12)
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await Self.session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw CoolifyError.response }
        guard (200..<300).contains(http.statusCode) else { throw CoolifyError.http(http.statusCode) }
        do { return try JSONDecoder().decode(T.self, from: data) }
        catch { throw CoolifyError.schema }
    }

    func current() async throws -> [Deployment] {
        try await get([Deployment].self, segments: ["deployments"])
    }
    func applications() async throws -> [CoolifyApplication] {
        try await get([CoolifyApplication].self, segments: ["applications"])
    }
    func projects() async throws -> [CoolifyProject] {
        try await get([CoolifyProject].self, segments: ["projects"])
    }
    func projectDetails(_ project: CoolifyProject) async throws -> CoolifyProject {
        try await get(CoolifyProject.self, segments: ["projects", project.uuid])
    }
    func environments(in project: CoolifyProject) async throws -> [CoolifyProject.EnvironmentEntry] {
        try await get([CoolifyProject.EnvironmentEntry].self, segments: ["projects", project.uuid, "environments"])
    }
    func history(of app: CoolifyApplication) async throws -> [Deployment] {
        try await get(HistoryEnvelope.self, segments: ["deployments", "applications", app.uuid],
                      query: [URLQueryItem(name: "take", value: "10")]).deployments
    }

    struct HistoryEnvelope: Decodable { let deployments: [Deployment] }
}
