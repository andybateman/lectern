//
//  TeleprompterFillInStrip.swift
//  Lectern
//
//  The boxes under the script for the placeholders of the page.
//

import SwiftUI

struct TeleprompterFillInStrip: View {
    @ObservedObject private var interfaceLanguage = InterfaceLanguageSettings.shared
    @ObservedObject private var store = TeleprompterFillInStore.shared
    /// The placeholders of the page, in order.
    let labels: [String]

    private let rowHeight: CGFloat = 26
    private let rowSpacing: CGFloat = 6

    private func t(_ english: String) -> String {
        interfaceLanguage.text(english)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(t("Fill in"))
                    .font(.subheadline.weight(.semibold))
                Text(t("Shown in the prompter and captions. Blank keeps the placeholder."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer(minLength: 8)
                Button(t("Clear")) {
                    store.clear(labels)
                }
                .controlSize(.small)
                .disabled(labels.allSatisfy { store.values[$0] == nil })
            }

            // Up to three in view; more scroll.
            ScrollView {
                VStack(spacing: rowSpacing) {
                    ForEach(labels, id: \.self) { label in
                        row(label)
                    }
                }
                // Room for the focus ring, which the scroll view would clip.
                .padding(3)
            }
            .frame(height: CGFloat(min(labels.count, 3)) * (rowHeight + rowSpacing))
            .padding(.horizontal, -3)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
    }

    private func row(_ label: String) -> some View {
        HStack(spacing: 8) {
            Text("[\(label)]")
                .font(.caption.weight(.semibold))
                .foregroundStyle(Color(nsColor: .systemPink))
                .lineLimit(1)
                .truncationMode(.middle)
                .help("[\(label)]")
                .frame(width: 180, alignment: .leading)
            TextField("[\(label)]", text: Binding(
                get: { store.values[label] ?? "" },
                set: { store.set($0, for: label) }
            ), prompt: Text(t("Type the words")))
            .labelsHidden()
            .textFieldStyle(.roundedBorder)
        }
        .frame(height: rowHeight)
    }
}
