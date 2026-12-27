import SwiftUI

struct ContentView: View {
    var body: some View {
        TabView {
            NavigationStack {
                ConnectView()
            }
            .tabItem {
                Label("Connect", systemImage: "eyeglasses")
            }

            NavigationStack {
                DisplayHarnessView()
            }
            .tabItem {
                Label("Display", systemImage: "rectangle.on.rectangle")
            }

            NavigationStack {
                PacketLogsView()
            }
            .tabItem {
                Label("Logs", systemImage: "waveform.path.ecg.text.clipboard")
            }
        }
    }
}
