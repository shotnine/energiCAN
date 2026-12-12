import SwiftUI

/// One fault code in plain words, as shown after reading the bike and in the lookup.
struct FaultCodeRow: View {
    let code: String
    var detail: String? = nil

    var body: some View {
        let known = FaultCode.find(code)
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(code).font(.body.monospaced().bold())
                Spacer()
                if known?.lamp == true {
                    Label("Warning lamp", systemImage: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(.orange)
                }
            }
            Text(known?.meaning ?? "Not in Energica's list.").font(.subheadline)
            if let line = [known?.area, detail].compactMap({ $0 }).joined(separator: " · ").nonEmpty {
                Text(line).font(.caption).foregroundStyle(.secondary)
            }
        }
        .textSelection(.enabled)
        .accessibilityElement(children: .combine)
    }
}

private extension String {
    var nonEmpty: String? { isEmpty ? nil : self }
}

/// Diagnostics → Look up a fault code. Works without the bike.
struct FaultCodesView: View {
    @State private var text = ""

    var body: some View {
        let found = FaultCode.search(text)
        List {
            ForEach(FaultCode.areas, id: \.self) { area in
                let codes = found.filter { $0.area == area }
                if !codes.isEmpty {
                    Section(area) { ForEach(codes) { FaultCodeRow(code: $0.code) } }
                }
            }
            if !found.isEmpty {
                Section {} footer: {
                    Text("From Energica's 2022 documentation, reworded. It was checked mostly on an Eva Ribelle, so newer models such as the Experia may have codes that aren't here. A code says what the bike noticed, not which part to replace.")
                }
            }
        }
        .overlay { if found.isEmpty { ContentUnavailableView.search(text: text) } }
        .searchable(text: $text, placement: .navigationBarDrawer(displayMode: .always), prompt: "Code or word, e.g. P1046 or charger")
        .autocorrectionDisabled()
        .navigationTitle("Fault codes")
        .navigationBarTitleDisplayMode(.inline)
    }
}
