import UIKit

@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        ShareExporter.removeLeftovers()
        return true
    }
}

final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession,
               options connectionOptions: UIScene.ConnectionOptions) {
        guard let scene = scene as? UIWindowScene else { return }
        let window = UIWindow(windowScene: scene)
        window.tintColor = .heftTint
        window.rootViewController = UINavigationController(rootViewController: GridViewController(library: Library()))
        window.makeKeyAndVisible()
        self.window = window
    }
}

extension UIColor {
    static let heftTint = UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0xAC / 255.0, green: 0xCB / 255.0, blue: 0xFA / 255.0, alpha: 1)
            : UIColor(red: 0x42 / 255.0, green: 0x50 / 255.0, blue: 0xAF / 255.0, alpha: 1)
    }
}

extension UIViewController {
    func showFailure(_ title: String, _ message: String) {
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default, handler: nil))
        present(alert, animated: true, completion: nil)
    }
}
