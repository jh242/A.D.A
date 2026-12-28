import SwiftUI

struct ContentView: View {
    var body: some View {
        TabView {
            NavigationStack {
                HomeView()
            }
            .tabItem {
                Label("Home", systemImage: "house")
            }

            NavigationStack {
                ConnectView()
            }
            .tabItem {
                Label("Protocol", systemImage: "eyeglasses")
            }

            NavigationStack {
                StereoLabView()
            }
            .tabItem {
                Label("Stereo 3D", systemImage: "view.3d")
            }

            NavigationStack {
                DisplayHarnessView()
            }
            .tabItem {
                Label("Surfaces", systemImage: "rectangle.on.rectangle")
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
