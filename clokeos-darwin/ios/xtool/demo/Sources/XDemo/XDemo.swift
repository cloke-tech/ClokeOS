import UIKit

struct Stand: Codable { var taps: Int }

final class DemoController: UIViewController {
    private let label = UILabel()
    private var stand = Stand(taps: 0)

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .white
        title = "xtool"
        label.text = "Built with xtool"
        label.textAlignment = .center
        label.frame = CGRect(x: 20, y: 140, width: 335, height: 40)
        let button = UIButton(type: .system, primaryAction: UIAction(title: "Tap", handler: { [weak self] _ in self?.tapped() }))
        button.frame = CGRect(x: 127, y: 200, width: 120, height: 44)
        view.addSubview(label)
        view.addSubview(button)
    }

    private func tapped() {
        stand.taps += 1
        label.text = (try? JSONEncoder().encode(stand)).flatMap { String(data: $0, encoding: .utf8) } ?? "error"
    }
}

@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    var window: UIWindow?

    func application(_ application: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        window = UIWindow(frame: UIScreen.main.bounds)
        window?.rootViewController = UINavigationController(rootViewController: DemoController())
        window?.makeKeyAndVisible()
        return true
    }
}
