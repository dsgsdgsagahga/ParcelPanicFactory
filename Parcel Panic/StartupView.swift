import SwiftUI

struct StartupView: View {
    @StateObject private var startup = StartupViewModel.live()

    var body: some View {
        Group {
            switch startup.route {
            case .loading:
                ZStack {
                    Palette.navy.ignoresSafeArea()
                    VStack(spacing: 18) {
                        Image(systemName: "shippingbox.fill")
                            .font(.system(size: 56))
                            .foregroundStyle(Palette.orange)
                        Text("Parcel Panic")
                            .font(.system(.largeTitle, design: .rounded, weight: .black))
                            .foregroundStyle(Palette.text)
                        ProgressView().tint(Palette.teal)
                    }
                }
            case .game:
                FactoryRootView()
            case .content(let url):
                BrowserScreen(url: url, manual: false, exit: startup.openGame)
            }
        }
        .preferredColorScheme(.dark)
        .task { await startup.start() }
    }
}
