import Foundation

// Lo que el aviso de error usa de la app y aquí no compila: los añadidos de NSError, el error que lleva otro dentro (Foundation de Linux no deja heredar así)
// y los errores del paquete que habla con el iPhone.

final class ALTWrappedError: NSError, @unchecked Sendable
{
    let wrappedError: NSError
    
    init(error: NSError, userInfo: [String: Any]?)
    {
        self.wrappedError = (error as? ALTWrappedError)?.wrappedError ?? error
        super.init(domain: error.domain, code: error.code, userInfo: userInfo)
    }
    required init?(coder: NSCoder) { return nil }
    
    override var localizedDescription: String { self.wrappedError.localizedDescription }
    override var localizedRecoverySuggestion: String? { self.wrappedError.localizedRecoverySuggestion }
}

extension NSError
{
    var localizedTitle: String? { self.userInfo[ALTLocalizedTitleErrorKey] as? String }
    /// En un iPhone la trae el sistema: el de dentro y, si hay varios, todos.
    var underlyingErrors: [Error] { (self.userInfo[NSUnderlyingErrorKey] as? Error).map { [$0] } ?? [] + (self.userInfo["NSMultipleUnderlyingErrorsKey"] as? [Error] ?? []) }
    
    func withLocalizedTitle(_ title: String) -> NSError
    {
        ALTWrappedError(error: self, userInfo: self.userInfo.merging([ALTLocalizedTitleErrorKey: title]) { $1 })
    }
}

extension Error
{
    var underlyingError: Error? { (self as NSError).userInfo[NSUnderlyingErrorKey] as? Error }
}

let NSOSStatusErrorDomain = "NSOSStatusErrorDomain"

enum MinimuxerError: LocalizedError, CustomStringConvertible
{
    case noDevice(String), noVPN(String), installApp(String), rwAfc(String)
    
    var description: String
    {
        switch self
        {
        case .noDevice(let x): return "NoDevice: \(x)"
        case .noVPN(let x): return "NoVPN: \(x)"
        case .installApp(let x): return "InstallApp: \(x)"
        case .rwAfc(let x): return "RwAfc: \(x)"
        }
    }
    var errorDescription: String? { self.description }
    
    /// Como en MinimuxerWrapper: los de conexión con su nombre, y lo demás como venga.
    var asOperationError: OperationError
    {
        switch self
        {
        case .noDevice(let x): return .noDevice(reason: x)
        case .noVPN(let x): return .noVPN(reason: x)
        default: return .invalidParameters(self.description)
        }
    }
}
