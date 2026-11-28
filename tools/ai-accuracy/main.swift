// Runs CardSense's 40 test questions through Apple's on-device model (several setups) and the keyword rules.
// Uses the app's own parsing code, compiled for the Mac. Nothing goes online.
// Run: tools/ai-accuracy/run.sh            (all setups, summary + full report for the app's setup)
import Foundation
import FoundationModels

let feedURL = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first { !$0.hasPrefix("--") } ?? "CardSense/Resources/benefits.json")
let feed = try JSONDecoder().decode(BenefitsFeed.self, from: Data(contentsOf: feedURL))
var merchants = Set<String>()
for p in feed.cards {
    (p.credits ?? []).forEach { merchants.formUnion($0.merchants ?? []) }
    (p.merchantRates ?? []).forEach { merchants.formUnion($0.merchants) }
    (p.rotating ?? []).forEach { merchants.formUnion($0.merchants ?? []) }
}

// The app's own setup by default; pass --compare to also try the alternatives measured on Nov 27.
var setups: [(String, SystemLanguageModel)] = [("App setup (looser safety)", OnDeviceIntentParser.model)]
if CommandLine.arguments.contains("--compare") {
    setups += [("General model, default safety", .default), ("Content-tagging model", SystemLanguageModel(useCase: .contentTagging))]
}
let os = ProcessInfo.processInfo.operatingSystemVersionString
for (name, model) in setups {
    OnDeviceIntentParser.model = model
    if CommandLine.arguments.contains("--prewarm") {
        // Like the app: the Ask tab starts loading while the user types (about 5 seconds).
        OnDeviceIntentParser.prewarm()
        try? await Task.sleep(nanoseconds: 5_000_000_000)
    }
    print(">>> starting: \(name)"); fflush(stdout)
    let runner = AccuracyCheckRunner()
    await runner.run(knownMerchants: Array(merchants))
    print("=================== \(name)")
    print(runner.reportText(device: "Mac, macOS \(os)"))
    print(""); fflush(stdout)
}
