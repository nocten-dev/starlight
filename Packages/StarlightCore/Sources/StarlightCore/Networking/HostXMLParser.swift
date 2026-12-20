import Foundation

public struct PairingXMLResponse: Equatable, Sendable {
    public let statusCode: Int
    public let statusMessage: String?
    public let paired: Int?
    public let plainCertHex: String?
    public let challengeResponseHex: String?
    public let pairingSecretHex: String?
}

public enum HostXMLParser {
    public static func parseServerInfo(_ data: Data) throws -> ServerInfo {
        let doc = try parseRootElements(data)
        try validateStatus(doc)

        guard let appVersion = doc.fields["appversion"], !appVersion.isEmpty else {
            throw StreamError.invalidResponse("missing appversion")
        }

        let hostname = doc.fields["hostname"]?.trimmingCharacters(in: .whitespacesAndNewlines)
        let uniqueId = doc.fields["uniqueid"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let mac = doc.fields["mac"]?.trimmingCharacters(in: .whitespacesAndNewlines)
        let pairStatus = doc.fields["PairStatus"] == "1"
        let currentGameId = Int(doc.fields["currentgame"] ?? "") ?? 0
        let httpsPort = Int(doc.fields["HttpsPort"] ?? "") ?? 47984
        let externalPort = Int(doc.fields["ExternalPort"] ?? "")
        let externalIP = doc.fields["ExternalIP"]?.trimmingCharacters(in: .whitespacesAndNewlines)
        let externalAddress = (externalIP?.isEmpty == false) ? externalIP : nil
        let parsedCodecSupport = Int(doc.fields["ServerCodecModeSupport"] ?? "") ?? 0
        let codecSupport = parsedCodecSupport > 0 ? parsedCodecSupport : Int(SCM_H264)
        let maxLumaHEVC = Int(doc.fields["MaxLumaPixelsHEVC"] ?? "") ?? 0

        return ServerInfo(
            hostname: (hostname?.isEmpty == false ? hostname! : "Host"),
            appVersion: appVersion,
            gfeVersion: doc.fields["GfeVersion"],
            uniqueId: uniqueId,
            macAddress: (mac?.isEmpty == false ? mac : nil),
            pairStatus: pairStatus,
            currentGameId: currentGameId,
            httpsPort: httpsPort > 0 && httpsPort <= 65535 ? httpsPort : 47984,
            externalPort: externalPort,
            externalAddress: externalAddress,
            state: doc.fields["state"],
            serverCodecModeSupport: codecSupport,
            maxLumaPixelsHEVC: maxLumaHEVC
        )
    }

    public static func parseAppList(_ data: Data) throws -> [StreamApp] {
        let delegate = AppListParserDelegate()
        let parser = XMLParser(data: data)
        parser.delegate = delegate

        guard parser.parse(), delegate.parseError == nil, delegate.sawRoot else {
            throw StreamError.invalidResponse("malformed applist xml")
        }

        try validateStatus(statusCode: delegate.statusCode, statusMessage: delegate.statusMessage)
        return delegate.apps
    }

    public static func parsePairingResponse(_ data: Data) throws -> PairingXMLResponse {
        let doc = try parseRootElements(data)
        try validateStatus(doc)

        return PairingXMLResponse(
            statusCode: doc.statusCode,
            statusMessage: doc.statusMessage,
            paired: doc.fields["paired"].flatMap(Int.init),
            plainCertHex: doc.fields["plaincert"],
            challengeResponseHex: doc.fields["challengeresponse"],
            pairingSecretHex: doc.fields["pairingsecret"]
        )
    }

    public static func parseLaunchResult(_ data: Data) throws -> LaunchSessionResult {
        let doc = try parseRootElements(data)
        try validateStatus(doc)

        let sessionURL = doc.fields["sessionUrl0"]
        let gameSession = doc.fields["gamesession"] == "1" || doc.fields["resume"] == "1"
        return LaunchSessionResult(sessionURL: sessionURL, gameSessionActive: gameSession)
    }

    public static func parseCancelResult(_ data: Data) throws -> Bool {
        let doc = try parseRootElements(data)
        try validateStatus(doc)
        return doc.fields["cancel"] == "1"
    }

    private struct FlatXMLDocument {
        let statusCode: Int
        let statusMessage: String?
        let fields: [String: String]
    }

    private static func parseRootElements(_ data: Data) throws -> FlatXMLDocument {
        guard !data.isEmpty else {
            throw StreamError.invalidResponse("empty response body")
        }
        let delegate = FlatRootParserDelegate()
        let parser = XMLParser(data: data)
        parser.delegate = delegate

        guard parser.parse(), delegate.parseError == nil, delegate.sawRoot else {
            throw StreamError.invalidResponse("malformed xml")
        }

        return FlatXMLDocument(
            statusCode: delegate.statusCode,
            statusMessage: delegate.statusMessage,
            fields: delegate.fields
        )
    }

    private static func validateStatus(_ doc: FlatXMLDocument) throws {
        try validateStatus(statusCode: doc.statusCode, statusMessage: doc.statusMessage)
    }

    private static func validateStatus(statusCode: Int, statusMessage: String?) throws {
        guard statusCode == 200 else {
            let message = (statusMessage?.isEmpty == false)
                ? statusMessage!
                : "Host returned status code \(statusCode)."
            throw StreamError.serverError(code: statusCode, message: message)
        }
    }
}

private final class FlatRootParserDelegate: NSObject, XMLParserDelegate {
    var sawRoot = false
    var statusCode = 200
    var statusMessage: String?
    var fields: [String: String] = [:]
    var parseError: Error?

    private var depth = 0
    private var activeElement: String?
    private var buffer = ""

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        depth += 1
        if depth == 1 && elementName == "root" {
            sawRoot = true
            if let codeStr = attributeDict["status_code"], let code = Int(codeStr) {
                statusCode = code
            }
            statusMessage = attributeDict["status_message"]
        } else if depth == 2 && sawRoot {
            activeElement = elementName
            buffer = ""
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if depth == 2, activeElement != nil {
            buffer.append(string)
        }
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        if depth == 2, let active = activeElement, active == elementName {
            fields[active] = buffer.trimmingCharacters(in: .whitespacesAndNewlines)
            activeElement = nil
            buffer = ""
        }
        depth -= 1
    }

    func parser(_ parser: XMLParser, parseErrorOccurred parseError: Error) {
        self.parseError = parseError
    }
}

private final class AppListParserDelegate: NSObject, XMLParserDelegate {
    var sawRoot = false
    var statusCode = 200
    var statusMessage: String?
    var apps: [StreamApp] = []
    var parseError: Error?

    private var depth = 0
    private var inApp = false
    private var activeField: String?
    private var buffer = ""

    private var currentTitle: String?
    private var currentId: Int?
    private var currentIsHDR = false

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        depth += 1
        if depth == 1 && elementName == "root" {
            sawRoot = true
            if let codeStr = attributeDict["status_code"], let code = Int(codeStr) {
                statusCode = code
            }
            statusMessage = attributeDict["status_message"]
        } else if depth == 2 && sawRoot && elementName == "App" {
            inApp = true
            currentTitle = nil
            currentId = nil
            currentIsHDR = false
        } else if depth == 3 && inApp {
            activeField = elementName
            buffer = ""
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if depth == 3 && inApp && activeField != nil {
            buffer.append(string)
        }
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        if depth == 3 && inApp, let field = activeField, field == elementName {
            let trimmed = buffer.trimmingCharacters(in: .whitespacesAndNewlines)
            switch field {
            case "AppTitle":
                currentTitle = trimmed
            case "ID":
                currentId = Int(trimmed)
            case "IsHdrSupported":
                currentIsHDR = (trimmed == "1")
            default:
                break
            }
            activeField = nil
            buffer = ""
        } else if depth == 2 && inApp && elementName == "App" {
            if let id = currentId, let title = currentTitle, !title.isEmpty {
                apps.append(StreamApp(id: id, title: title, isHDRSupported: currentIsHDR))
            }
            inApp = false
        }
        depth -= 1
    }

    func parser(_ parser: XMLParser, parseErrorOccurred parseError: Error) {
        self.parseError = parseError
    }
}
