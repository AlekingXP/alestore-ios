import Foundation

// Los permisos para tocar un archivo que iOS reparte entre apps. Aquí solo hay una a la vez.

struct NSFileAccessIntent: Sendable
{
    struct Opciones: OptionSet, Sendable
    {
        let rawValue: Int
        static let (forDeleting, forReplacing) = (Self(rawValue: 1), Self(rawValue: 2))
    }
    let url: URL
    static func writingIntent(with url: URL, options: Opciones) -> Self { Self(url: url) }
    static func readingIntent(with url: URL, options: Opciones) -> Self { Self(url: url) }
}

final class NSFileCoordinator: @unchecked Sendable
{
    init(filePresenter: Any? = nil) {}
    func coordinate(with intents: [NSFileAccessIntent], queue: OperationQueue, byAccessor hacer: @escaping @Sendable (Error?) -> Void) { queue.addOperation { hacer(nil) } }
}

let NSLocalizedFailureErrorKey = "NSLocalizedFailure"
