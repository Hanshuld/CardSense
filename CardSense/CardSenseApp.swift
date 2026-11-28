import SwiftData
import SwiftUI
import UserNotifications

@main
struct CardSenseApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    private let container: ModelContainer
    @State private var app: AppModel
    @Environment(\.scenePhase) private var scenePhase

    init() {
        let container: ModelContainer
        do {
            container = try ModelContainer(for: UserCard.self, CreditUsage.self, TransactionRecord.self,
                                           LearnedMerchant.self, BenefitChange.self, SetupCompletion.self)
        } catch {
            fatalError("Couldn't open the CardSense database: \(error)")
        }
        self.container = container
        _app = State(initialValue: AppModel(container: container))
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(app)
                .onOpenURL { app.handle(url: $0) }
                .task {
                    _ = await NotificationService.requestAuthorization()
                    await app.refreshBenefits() // silent; also reschedules the background refresh
                }
                .onChange(of: scenePhase) { _, phase in
                    // Catches every edit made while the app was open, and new periods since it was last opened.
                    if phase != .inactive { Task { await app.rescheduleCreditReminders() } }
                }
        }
        .modelContainer(container)
        .backgroundTask(.appRefresh(BenefitsStore.refreshTaskID)) {
            await Task { @MainActor in await AppModel.shared?.refreshBenefits() }.value
        }
    }
}

final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        NotificationService.registerCategories()
        return true
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let info = response.notification.request.content.userInfo
        let merchantID = info["merchantID"] as? String
        let kind = info["kind"] as? String
        if let cardID = (info["cardID"] as? String).flatMap(UUID.init(uuidString:)) { // credit reminder
            let creditID = info["creditID"] as? String
            await MainActor.run { AppModel.shared?.openCard(id: cardID, creditID: creditID) }
        } else if response.actionIdentifier == NotificationService.openWalletAction {
            await AppModel.shared?.openWalletFromNotification(merchantID: merchantID)
        } else {
            await MainActor.run { AppModel.shared?.openFromNotification(merchantID: merchantID, kind: kind) }
        }
    }
}
