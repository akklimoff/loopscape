import Foundation

if let path = CommandLine.arguments.dropFirst().first {
    fixturesDirectory = URL(fileURLWithPath: path)
}
matchingTests()
storeTests()
ytDlpTests()
resolverTests()
launchOptionsTests()
trackTests()
activePlayerTests()
onDemandYtDlpTests()
clipModeTests()
curtainTests()
clipSyncTests()
audioAlignTests()
offsetMapTests()
soundtrackCacheTests()
clipToolsTests()
runAll()
