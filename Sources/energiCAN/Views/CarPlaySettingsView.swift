import SwiftUI

/// Settings → CarPlay screen: which tabs, gauges and rows the CarPlay screen shows.
struct CarPlaySettingsView: View {
    @AppStorage(CarPlayItems.connectButtonKey) private var connectButton = true
    @AppStorage(CarPlayItems.cardsKey) private var cards = true
    @AppStorage(CarPlayItems.cardsBlockedKey) private var cardsBlocked = false

    var body: some View {
        Form {
            Section {
                ForEach(CarPlayItems.Tab.allCases) { tab in
                    FlagToggle(name: "\(tab.name) tab", key: CarPlayItems.tabKey(tab), fallback: true)
                }
                Toggle("Connect / Disconnect button", isOn: $connectButton)
            } header: {
                Text("Tabs")
            } footer: {
                Text("With every tab off, the Ride tab still shows. The button sits at the top right of each tab.\n\nNumbers refresh every 10 seconds, the fastest Apple allows for this kind of app. Turn signals, ride mode and charging changes show right away. Live speed, power and throttle are on the phone's dash.")
            }

            Section {
                Toggle("Drawn gauges", isOn: $cards)
                if cardsBlocked {
                    Button("Turn gauges back on") { cardsBlocked = false }
                }
            } footer: {
                if cardsBlocked {
                    Text("CarPlay stopped while the gauges were being set up, so they were turned off and the screen shows text rows only. Turn them back on to try again.")
                } else if #available(iOS 26.0, *) {
                    Text("Gauges are drawn as cards above the text rows. If CarPlay ever stops while they're being set up, the app turns them off by itself.")
                } else {
                    Text("Drawn gauges need iOS 26. Until then the CarPlay screen shows the text rows only.")
                }
            }

            ForEach(CarPlayItems.Tab.allCases) { tab in
                Section(tab.name) {
                    ForEach(CarPlayItems.items(tab)) { item in
                        FlagToggle(name: item.name, key: CarPlayItems.key(tab, item.id), fallback: item.on)
                            .disabled(item.card && (!cards || cardsBlocked))
                    }
                }
            }
        }
        .navigationTitle("CarPlay screen")
    }
}

/// A switch for one stored flag whose key is only known at run time.
private struct FlagToggle: View {
    let name: String
    @AppStorage private var on: Bool

    init(name: String, key: String, fallback: Bool) {
        self.name = name
        _on = AppStorage(wrappedValue: fallback, key)
    }

    var body: some View { Toggle(name, isOn: $on) }
}
