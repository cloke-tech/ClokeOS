// Prüfprogramm für ios/swift/UIKit.swift: JSON (Swift-Foundation), UIAction, UIMenu, Knöpfe (docs/ios-apps.md, "Swift apps")
import UIKit

struct Eintrag: Codable { let name: String; let zahl: Int }

final class Ansicht: UIViewController {
    let label = UILabel()
    var n = 0
    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .white
        title = "Swift"
        navigationItem.rightBarButtonItem = UIBarButtonItem(title: "Menü", menu: UIMenu(children: [
            UIAction(title: "Eins", attributes: .destructive) { [weak self] _ in self?.label.text = "Menü: Eins" }, UIAction(title: "Zwei", state: .on) { _ in }]))
        label.text = "Hallo aus Swift"
        label.textAlignment = .center
        label.frame = CGRect(x: 20, y: 120, width: 280, height: 40)
        let b = UIButton(type: .system)
        b.setTitle("Zählen", for: .normal)
        b.frame = CGRect(x: 100, y: 200, width: 120, height: 44)
        b.addTarget(self, action: #selector(tippen), for: .touchUpInside)
        let c = UIButton(type: .system, primaryAction: UIAction(title: "Aktion", handler: { [weak self] _ in
            self?.label.text = UIEdgeInsets(top: 1, left: 2, bottom: 3, right: 4) == UIEdgeInsets.zero ? "gleich" : "Aktion lief"
        }))
        c.frame = CGRect(x: 100, y: 260, width: 120, height: 44); view.addSubview(c)
        view.addSubview(label); view.addSubview(b)
    }
    @objc func tippen() {
        n += 1
        let d = try? JSONEncoder().encode(Eintrag(name: "Tipp", zahl: n))
        label.text = d.flatMap { String(data: $0, encoding: .utf8) } ?? "Fehler"
    }
}

@main final class AppDelegate: UIResponder, UIApplicationDelegate {
    var window: UIWindow?
    func application(_ a: UIApplication, didFinishLaunchingWithOptions o: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        window = UIWindow(frame: UIScreen.main.bounds)
        window?.rootViewController = UINavigationController(rootViewController: Ansicht())
        window?.makeKeyAndVisible()
        return true
    }
}
