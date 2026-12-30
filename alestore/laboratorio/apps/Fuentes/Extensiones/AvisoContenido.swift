import UIKit
import UserNotifications
import UserNotificationsUI

// El sistema la muestra al mantener pulsado un aviso de la categoría «alestore.prueba».
@objc(AvisoViewController)
final class AvisoViewController: UIViewController, UNNotificationContentExtension {
    private let etiqueta = UILabel()

    override func viewDidLoad() {
        super.viewDidLoad()
        etiqueta.numberOfLines = 0
        etiqueta.textAlignment = .center
        etiqueta.font = .preferredFont(forTextStyle: .body)
        etiqueta.adjustsFontForContentSizeCategory = true
        etiqueta.frame = view.bounds.insetBy(dx: 16, dy: 16)
        etiqueta.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(etiqueta)
    }

    func didReceive(_ notification: UNNotification) {
        etiqueta.text = "Extensión de avisos en marcha.\n" + notification.request.content.body
    }
}
