import SwiftUI

/// A Swift package in the app, with its license in full. `package` is its identity in
/// Package.resolved, which a test compares with this list.
struct Acknowledgement: Decodable, Identifiable {
    let package: String
    let name: String
    let license: String
    let text: String

    var id: String { package }

    static func load() -> [Acknowledgement] {
        guard let url = Bundle.main.url(forResource: "Acknowledgements", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([Acknowledgement].self, from: data)) ?? []
    }
}

struct AcknowledgementsView: View {
    private let packages = Acknowledgement.load()

    var body: some View {
        List(packages) { package in
            NavigationLink {
                ScrollView {
                    Text(verbatim: package.text)
                        .font(.footnote)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding()
                }
                .navigationTitle(package.name)
                .navigationBarTitleDisplayMode(.inline)
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: package.name)
                    Text(verbatim: package.license)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle("Open Source Licenses")
        .navigationBarTitleDisplayMode(.inline)
    }
}
