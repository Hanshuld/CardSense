import CoreLocation
import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var app
    @AppStorage(PlaidClient.baseURLKey) private var plaidURL = PlaidClient.defaultBaseURL
    @AppStorage(LocationService.radiusKey) private var radius = 100.0
    @AppStorage(CreditReminderScheduler.enabledKey) private var remindersOn = true
    @AppStorage(CreditReminderScheduler.daysKey) private var reminderDays = 3
    @State private var syncing = false
    @State private var testMessage: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle("Remind me before credits expire", isOn: $remindersOn)
                    if remindersOn {
                        Picker("Remind me", selection: $reminderDays) {
                            Text("1 day before").tag(1)
                            Text("3 days before").tag(3)
                            Text("7 days before").tag(7)
                        }
                        Button("Send a test reminder") {
                            Task { testMessage = await app.sendTestCreditReminder() }
                        }
                        if let testMessage { Text(testMessage).font(.footnote).foregroundStyle(.secondary) }
                    }
                } header: {
                    Text("Credit reminders")
                } footer: {
                    Text("You'll also get a last-day reminder. Credits you've already used are skipped.")
                }
                .onChange(of: remindersOn) { Task { await app.rescheduleCreditReminders() } }
                .onChange(of: reminderDays) { Task { await app.rescheduleCreditReminders() } }

                Section("Location alerts") {
                    LabeledContent("Permission", value: statusText)
                    if app.location.authorization == .notDetermined {
                        Button("Allow while using the app") { app.location.requestWhenInUse() }
                    }
                    if app.location.authorization == .authorizedWhenInUse {
                        Button("Allow alerts when the app is closed") { app.location.requestAlways() }
                    }
                    if app.location.authorization == .denied || app.location.authorization == .restricted {
                        Button("Open iPhone Settings") {
                            if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                        }
                    }
                    VStack(alignment: .leading) {
                        Text("Alert distance: \(Int(radius)) m")
                        Slider(value: $radius, in: 50...300, step: 25)
                    }
                }

                Section {
                    TextField("Plaid server URL", text: $plaidURL)
                        .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                    Button {
                        Task { syncing = true; await app.syncPlaidTransactions(); syncing = false }
                    } label: {
                        HStack { Text("Sync transactions from Plaid"); if syncing { Spacer(); ProgressView() } }
                    }
                    Button("Load demo transactions") { app.loadDemoTransactions() }
                    if let msg = app.syncMessage { Text(msg).font(.footnote).foregroundStyle(.secondary) }
                } header: {
                    Text("Automatic credit tracking")
                } footer: {
                    Text("Transactions mark credits as used automatically and teach CardSense how each store is really categorized. Demo transactions are sample data.")
                }

                Section("How CardSense works around iOS limits") {
                    limit("Paying in stores", "iOS doesn't let apps pay in stores or pick a Wallet card, so CardSense shows the best card and hands off to Apple Wallet.")
                    limit("Benefits data", "Card companies don't publish benefits as data, so CardSense keeps its own database, updated by an AI pipeline with human review.")
                    limit("Card numbers", "CardSense never stores card numbers. Cards are identified by bank connection (Plaid), by scanning the card's name, or from the list.")
                }
            }
            .navigationTitle("Settings")
        }
    }

    private var statusText: String {
        switch app.location.authorization {
        case .authorizedAlways: "Always"
        case .authorizedWhenInUse: "While using the app"
        case .denied: "Denied"
        case .restricted: "Restricted"
        default: "Not asked yet"
        }
    }

    private func limit(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.subheadline.bold())
            Text(text).font(.footnote).foregroundStyle(.secondary)
        }
    }
}
