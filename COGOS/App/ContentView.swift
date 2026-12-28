import SwiftUI

struct ContentView: View {
    var body: some View {
        TabView {
            NavigationStack {
                CardsView()
            }
            .tabItem {
                Label("Cards", systemImage: "rectangle.stack")
            }

            NavigationStack {
                GlassesView()
            }
            .tabItem {
                Label("Glasses", systemImage: "eyeglasses")
            }
        }
    }
}
