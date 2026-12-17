import SwiftUI

struct MarkedPanel: View {
    @Bindable var reader: Reader
    private var watch: MarkedWatch { reader.marked }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            switch watch.phase {
            case .idle, .failed:
                Text("Marked replies · Experimental").fontWeight(.semibold)
                if case .failed(let note) = watch.phase {
                    Text(note).foregroundStyle(.orange)
                } else {
                    Text("No automatic bubble detection. Check visible Skydive windows on this display for a coded test reply. Requires existing screen access.").foregroundStyle(.secondary)
                }
                HStack {
                    Button("Close") { watch.stop(); reader.showMarked = false }
                    Spacer()
                    Button("Start check") { reader.checkMarked() }
                        .disabled(!reader.hasVoice)
                }
            case .checking, .confirm:
                Text(watch.phase == .checking ? "Checking Skydive · 60 s limit" : "Check paused · Test line found")
                    .fontWeight(.semibold)
                Text(watch.phase == .checking
                     ? "Ask Skydive to show just this line in a reply. No speech from the screen during this check."
                     : "Only confirm if you saw this in a reply bubble. Future replies must replace ready and stay on one line.")
                Text("Read \(watch.code) ready End \(watch.code)").monospaced().fontWeight(.medium)
                HStack {
                    Button("Stop") { watch.stop() }
                    Spacer()
                    if watch.phase == .confirm {
                        Button("Confirm & watch") { watch.confirm() }
                    }
                }
            case .watching:
                HStack {
                    Image(systemName: "eye.fill").foregroundStyle(.green)
                    Text("Watching marked replies").fontWeight(.semibold)
                    Spacer()
                    Button("Stop") { watch.stop() }
                }
                Text("Read \(watch.code) … End \(watch.code)").monospaced()
            }
        }
        .font(.system(size: 12))
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
