import SwiftUI

// A test screen for Appium: every element has an accessibility identifier.
//   nameField   -> text field
//   greetButton -> button, writes the greeting
//   greeting    -> text, "Bonjour, <name> !" after a tap
//   counter     -> text, number of taps
//   nextButton  -> pushes a second screen (title "Détail", text "detailText")

@main
struct VPhoneTestApp: App {
    var body: some Scene {
        WindowGroup { ContentView() }
    }
}

struct ContentView: View {
    @State private var name = ""
    @State private var greeting = "En attente"
    @State private var taps = 0

    var body: some View {
        NavigationStack {
            VStack(spacing: 24) {
                TextField("Votre nom", text: $name)
                    .textFieldStyle(.roundedBorder)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .accessibilityIdentifier("nameField")

                Button("Saluer") {
                    taps += 1
                    greeting = name.isEmpty ? "Bonjour !" : "Bonjour, \(name) !"
                }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("greetButton")

                Text(greeting)
                    .font(.title2)
                    .accessibilityIdentifier("greeting")

                Text("Taps : \(taps)")
                    .accessibilityIdentifier("counter")

                NavigationLink("Écran suivant") { DetailView() }
                    .accessibilityIdentifier("nextButton")

                Spacer()
            }
            .padding()
            .navigationTitle("VPhone Test")
        }
    }
}

struct DetailView: View {
    var body: some View {
        Text("Deuxième écran")
            .font(.title)
            .accessibilityIdentifier("detailText")
            .navigationTitle("Détail")
    }
}
