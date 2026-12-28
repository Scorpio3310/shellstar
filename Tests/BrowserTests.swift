import Foundation

// The built-in browser's checks. Each part of the browser has its own file of checks beside this one;
// Tests/browser.sh runs only these.
extension Tests {
    static func browser(_ temp: URL) async throws {
        let root = temp.appendingPathComponent("browser")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try await browserScripts(root)
        try await browserEngine(root)
        try await browserAgentKeys(root)
        try await browserCursor(root)
        try await browserPolicy(root)
        try await browserHub(root)
        try await browserAsking(root)
        try await browserHandBack(root)
        try await browserSiteQuestion(root)
        try await browserDialogs(root)
        try await browserWall(root)
        try await browserPerson(root)
        try await browserReach(root)
        try await browserNames(root)
        try await browserAllowed(root)
        try await browserMissing(root)
        try await browserFiles(root)
        try await browserKeys(root)
        try await browserNetwork(root)
        try await browserControl(root)
        try await browserHelper(root)
        try await browserWiring(root)
        try await browserHermes(root)
        try await browserPane(root)
        try await browserPick(root)
        try await browserViewport(root)
        try await browserDevServers(root)
        try await browserTabs(root)
        try await browserData(root)
        try await browserTogether(root)
        try await browserAnswers(root)
        try await browserWaits(root)
        try await browserParts(root)
    }
}
