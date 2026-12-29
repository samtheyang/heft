import UIKit

extension UIViewController {
    /// While the user picks things the toolbar takes the tab bar's place, and there is no way back but Cancel.
    /// The tab bar goes first and returns last, so the toolbar is never placed above it.
    func showSelectionToolbar(_ isPicking: Bool) {
        navigationItem.hidesBackButton = isPicking
        if isPicking { setTabBarHidden(true) }
        navigationController?.setToolbarHidden(!isPicking, animated: true)
        if !isPicking { setTabBarHidden(false) }
    }

    private func setTabBarHidden(_ isHidden: Bool) {
        guard let tabs = tabBarController else { return }
        if #available(iOS 18.0, *) {
            tabs.setTabBarHidden(isHidden, animated: true)
        } else {
            tabs.tabBar.isHidden = isHidden
            // Until the next layout the safe area still has room for the tab bar, and the toolbar would sit on that.
            tabs.view.setNeedsLayout()
            tabs.view.layoutIfNeeded()
        }
    }
}

extension UILabel {
    /// The text in the middle of a selection toolbar.
    static func selectionTotal() -> UILabel {
        let label = UILabel()
        label.font = .preferredFont(forTextStyle: .subheadline)
        label.adjustsFontForContentSizeCategory = true
        label.maximumContentSizeCategory = .extraExtraLarge
        return label
    }
}
