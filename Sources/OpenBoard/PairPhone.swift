import CoreImage.CIFilterBuiltins
import SwiftUI

struct PairPhone: View {
    let profile: SyncProfile
    @ViewState private var showingCode = false
    @Environment(\.scenePhase) private var phase

    private var code: CGImage? {
        guard let data = try? JSONEncoder().encode(profile) else { return nil }
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(("OB2:" + data.base64EncodedString()).utf8)
        filter.correctionLevel = "M"
        guard let image = filter.outputImage else { return nil }
        return CIContext().createCGImage(image, from: image.extent)
    }

    var body: some View {
        Button("Pair iPhone", systemImage: "qrcode") { showingCode = true }
            .sheet(isPresented: $showingCode) {
                VStack(spacing: 16) {
                    Text("Pair iPhone").font(.title2.bold())
                    Text("Open OpenBoard on your iPhone and tap Scan QR code.")
                    if let code {
                        Image(decorative: code, scale: 1)
                            .interpolation(.none).resizable()
                            .frame(width: CGFloat(code.width * 4), height: CGFloat(code.height * 4))
                            .padding(20).background(.white, in: RoundedRectangle(cornerRadius: 12))
                            .privacySensitive()
                    } else {
                        Text("Unable to generate pairing code.")
                    }
                    Text("Keep this code private. Anyone with a copy can read and change your boards. Closing this window does not revoke a copy.")
                        .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Button("Done") { showingCode = false }.keyboardShortcut(.cancelAction).glassButton()
                }
                .multilineTextAlignment(.center)
                .frame(width: 440).padding(24)
                .task {
                    try? await Task.sleep(for: .seconds(90))
                    if !Task.isCancelled { showingCode = false }
                }
            }
            .onChange(of: phase) { _, value in if value == .background { showingCode = false } }
    }
}
