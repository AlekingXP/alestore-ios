import Foundation

// Lo que en un iPhone viene con el sistema (CoreData, UIKit), reducido a lo que tocan los pasos de firmar. En Linux no está.

final class NSManagedObjectID: NSObject, @unchecked Sendable
{
    fileprivate weak var suyo: NSManagedObject?
    fileprivate init(_ x: NSManagedObject) { self.suyo = x }
}

open class NSManagedObject: NSObject
{
    var managedObjectContext: NSManagedObjectContext? = .init()
    private(set) lazy var objectID = NSManagedObjectID(self)
}

public final class NSManagedObjectContext: NSObject, @unchecked Sendable
{
    var hasChanges: Bool { true }
    /// Lo que se cambió aquí y todavía no está guardado: con qué se deja cada app como estaba.
    var sinGuardar: [() -> Void] = []
    func save() throws
    {
        if Mundo.actual.noGuarda { throw CocoaError(.fileWriteOutOfSpace) }
        self.sinGuardar = []
    }
    func descartar()
    {
        self.sinGuardar.reversed().forEach { $0() }
        self.sinGuardar = []
    }
    func perform<T>(_ b: @escaping () throws -> T) async rethrows -> T { try b() }
    func performAndWait<T>(_ b: () throws -> T) rethrows -> T { try b() }
    func performAsync<T>(_ b: @escaping () throws -> T) async throws -> T { try b() }
    func performAsync<T>(_ b: @escaping () -> T) async -> T { b() }
    func object(with id: NSManagedObjectID) -> NSManagedObject { id.suyo! }
    
    func existingObject(with id: NSManagedObjectID) throws -> NSManagedObject
    {
        guard let x = id.suyo else { throw CocoaError(.fileNoSuchFile) }
        return x
    }
}

protocol ProgressReporting {}
class UIViewController: NSObject {}
final class UIImage: NSObject
{
    func pngData() -> Data? { nil }
    func resizing(to size: CGSize) -> UIImage? { nil }
}

typealias CFAbsoluteTime = Double
func CFAbsoluteTimeGetCurrent() -> CFAbsoluteTime { Date().timeIntervalSinceReferenceDate }
func autoreleasepool<T>(_ b: () throws -> T) rethrows -> T { try b() }
let kCFBundleIdentifierKey = "CFBundleIdentifier"
