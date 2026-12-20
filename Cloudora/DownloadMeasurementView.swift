import SwiftUI

struct DownloadMeasurementView: View {
    @Environment(\.dismiss) private var dismiss
    let provider: any StorageProvider
    let file: Entry
    @State private var measurement: DownloadMeasurement?
    @State private var problem: String?

    var body: some View {
        NavigationView {
            Form {
                Section(header: Text(file.name)) {
                    if let measurement = measurement {
                        Text(String(format: tr("networkSpeed"), measurement.megabitsPerSecond))
                        if let responseSeconds = measurement.responseSeconds {
                            Text(String(format: tr("networkResponse"), responseSeconds * 1000))
                        }
                        Text(ByteCountFormatter.string(fromByteCount: measurement.bytes, countStyle: .file))
                            .foregroundColor(.secondary)
                    } else if let problem = problem {
                        Text(problem).foregroundColor(.red)
                    } else {
                        ProgressView("networkRunning")
                    }
                }
            }
            .navigationTitle("networkMeasure")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(measurement == nil && problem == nil ? tr("cancel") : tr("textClose")) { dismiss() }
                }
            }
        }
        .navigationViewStyle(.stack)
        .task {
            do {
                let request = try provider.mediaRequest(for: file.path)
                measurement = try await DownloadMeasurement.run(request, revision: StrongETag(file.etag), size: file.size)
            } catch {
                if !Task.isCancelled { problem = ServerCheck.failureDescription(error) }
            }
        }
    }
}
