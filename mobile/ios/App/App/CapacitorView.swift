import SwiftUI
import Capacitor

public struct CapacitorView: UIViewControllerRepresentable {
    public func makeUIViewController(context: Context) -> CAPBridgeViewController {
        AppViewController()
    }

    public func updateUIViewController(_ vc: CAPBridgeViewController, context: Context) {}
}

final class AppViewController: CAPBridgeViewController {
    override func capacitorDidLoad() {
        super.capacitorDidLoad()
        #if DEBUG
        // The test that compares the two looks starts the app with "-edges YES".
        if UserDefaults.standard.bool(forKey: "edges") { return }
        #endif
        // From iOS 26 a scroll view blurs what is under the screen's edges. The page draws its own solid bars there.
        if #available(iOS 26.0, *), let scroll = webView?.scrollView {
            for edge in [scroll.topEdgeEffect, scroll.bottomEdgeEffect, scroll.leftEdgeEffect, scroll.rightEdgeEffect] { edge.isHidden = true }
        }
    }
}
