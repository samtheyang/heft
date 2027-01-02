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
        let library = Library(.device)
        let thumbnails = Thumbnails()
        let tabs = UITabBarController()
        tabs.viewControllers = [
            tab("Library", "photo.on.rectangle",
                GridViewController(library: library, thumbnails: thumbnails, scope: .library, title: "Heft")),
            tab("Albums", "rectangle.stack", AlbumsViewController(library: library, thumbnails: thumbnails)),
            tab("Shared", "rectangle.stack.person.crop", AlbumsViewController(library: Library(.shared), thumbnails: thumbnails)),
        ]
        window.rootViewController = tabs
        window.makeKeyAndVisible()
        self.window = window
        library.start()
    }

    private func tab(_ title: String, _ symbol: String, _ root: UIViewController) -> UIViewController {
        let navigation = UINavigationController(rootViewController: root)
        navigation.tabBarItem = UITabBarItem(title: title, image: UIImage(systemName: symbol), selectedImage: nil)
        return navigation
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
