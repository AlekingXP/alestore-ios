import CodeSignKit
import Foundation

// SideSign entero arrastra la entrada a la cuenta de Apple y AnisetteKit, que aquí no hacen falta. Esto es lo que se echa de menos al dejarlos
// fuera, igual que en su Compatibility.swift.

func debugLog(_ s: @autoclosure () -> String) {}
func verboseLog(_ s: @autoclosure () -> String) {}

public typealias ALTAccount             = Account
public typealias ALTTeam                = Team
public typealias ALTTeamType            = TeamType
public typealias ALTCertificate         = KeyStore
public typealias ALTX509Certificate     = X509Certificate
public typealias ALTDeviceType          = DeviceType
public typealias ALTAppID               = AppID
public typealias ALTFeature             = Feature
public typealias ALTEntitlement         = Entitlement
public typealias ALTAppGroup            = AppGroup
public typealias ALTApplication         = AppBundle
public typealias ALTProvisioningProfile = ProvisioningProfile
public typealias ALTSigner              = AppBundleSigner
public typealias ALTError               = SignerError

public extension AppBundleSigner
{
    init(team: Team, certificate: KeyStore) { self.init(team: team, keyStore: certificate) }
}

public extension KeyStore
{
    init(p12Data: Data) throws { try self.init(p12Data: p12Data, password: "") }
    var serialNumber: String { certificate.serialNumber }
    var p12Data: Data { (try? exportP12(password: nil)) ?? Data() }
}

public extension AppGroup { var groupIdentifier: String { identifier } }

public extension Dictionary where Key == String
{
    subscript(entitlement: Entitlement) -> Value?
    {
        get { self[entitlement.rawValue] }
        set { self[entitlement.rawValue] = newValue }
    }
}
