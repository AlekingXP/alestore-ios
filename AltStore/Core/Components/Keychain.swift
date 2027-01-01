//
//  Keychain.swift
//  AltStore
//
//  Created by Riley Testut on 6/4/19.
//  Copyright © 2019 Riley Testut. All rights reserved.
//

import Foundation
import Security
private import KeychainAccess
import SideSign

/// Un llavero de KeychainAccess visto desde la mudanza (SideStore/Core/Firma/CajaDeSecretos.swift).
private struct Llavero: CajaDeSecretos
{
    let suyo: KeychainAccess.Keychain
    
    func nombres() throws -> [String]
    {
        // `allKeys` de KeychainAccess contesta una lista vacía cuando el llavero falla, y aquí sería dar por mudado lo que no se pudo leer
        let pide: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: self.suyo.service,
                                   kSecAttrSynchronizable as String: kSecAttrSynchronizableAny, kSecMatchLimit as String: kSecMatchLimitAll, kSecReturnAttributes as String: true]
        var sale: CFTypeRef?
        let estado = SecItemCopyMatching(pide as CFDictionary, &sale)
        if estado == errSecItemNotFound { return [] }
        guard estado == errSecSuccess, let todos = sale as? [[String: Any]] else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(estado)) }
        return todos.compactMap { $0[kSecAttrAccount as String] as? String }
    }
    
    func leer(_ nombre: String) throws -> Data? { try self.suyo.getData(nombre) }
    func poner(_ datos: Data, _ nombre: String) throws { try self.suyo.set(datos, key: nombre) }
}

@propertyWrapper
public struct KeychainItem<Value>
{
    public let key: String
    
    public var wrappedValue: Value? {
        get {
            switch Value.self
            {
            case is Data.Type: return try? Keychain.shared.keychain.getData(self.key) as? Value
            case is String.Type: return try? Keychain.shared.keychain.getString(self.key) as? Value
            default: return nil
            }
        }
        set {
            switch Value.self
            {
            case is Data.Type: Keychain.shared.keychain[data: self.key] = newValue as? Data
            case is String.Type: Keychain.shared.keychain[self.key] = newValue as? String
            default: break
            }
        }
    }
    
    public init(key: String)
    {
        self.key = key
    }
}

public class Keychain
{
    public static let shared = Keychain()
    
    /// La clave de Apple, los tokens, la llave de firma y la identidad del aparato se quedan en él: ni iCloud ni las copias de seguridad se las llevan.
    private let deEsteAparato = KeychainAccess.Keychain(service: Bundle.Info.appbundleIdentifier + ".aparato")
                                              .accessibility(.afterFirstUnlockThisDeviceOnly)
                                              .synchronizable(false)
    
    /// Donde los guardaba la 0.1.7: el llavero que iCloud reparte entre todos los aparatos de la persona.
    private let deICloud = KeychainAccess.Keychain(service: Bundle.Info.appbundleIdentifier)
                                         .accessibility(.afterFirstUnlock)
                                         .synchronizable(true)
    
    private let candado = NSLock()
    private var mudado = false
    
    /// Lo primero, la mudanza. Si no se pudo (el iPhone recién encendido y sin desbloquear), se vuelve a intentar la próxima vez que haga falta algo.
    fileprivate var keychain: KeychainAccess.Keychain
    {
        self.candado.withLock {
            guard !self.mudado else { return }
            self.mudado = MudanzaDeSecretos.hacer(de: Llavero(suyo: self.deICloud), a: Llavero(suyo: self.deEsteAparato))
            debugLog("[Keychain] Mudanza al llavero de este aparato: \(self.mudado ? "hecha" : "pendiente").")
        }
        return self.deEsteAparato
    }
    
    @KeychainItem(key: "appleIDEmailAddress")
    public var appleIDEmailAddress: String?
    
    @KeychainItem(key: "appleIDPassword")
    public var appleIDPassword: String?
    
    @KeychainItem(key: "appleIDAdsid")
    public var appleIDAdsid: String?
    
    @KeychainItem(key: "appleIDXcodeToken")
    public var appleIDXcodeToken: String?
    
    @KeychainItem(key: "signingCertificate")
    public var signingCertificate: Data?
    
    @KeychainItem(key: "signingCertificatePassword")
    public var signingCertificatePassword: String?
    
    // TODO: mahee96: remove legacy keys in later versions after 0.6.4 coz by now our migrations should be effectively moved all
    // Legacy
    @KeychainItem(key: "signingCertificatePrivateKey")
    public var signingCertificatePrivateKey: Data?
    
    // TODO: mahee96: remove legacy keys in later versions after 0.6.4 coz by now our migrations should be effectively moved all
    // Legacy
    @KeychainItem(key: "signingCertificateSerialNumber")
    public var signingCertificateSerialNumber: String?
    
    @KeychainItem(key: "identifier")
    public var identifier: String?

    /// El número de serie con que se registró la identidad de `identifier` y `adiPb`.
    @KeychainItem(key: "adiSerial")
    public var adiSerial: String?
    
    @KeychainItem(key: "adiPb")
    public var adiPb: String?

    @KeychainItem(key: "deviceUDID")
    public var deviceUDID: String?

    // MARK: - Dynamic Imported Certificates Storage

    public subscript(certificateSerial serial: String) -> Data? {
        get { try? self.keychain.getData("importedCert_" + serial) }
        set {
            if let data = newValue {
                try? self.keychain.set(data, key: "importedCert_" + serial)
            } else {
                try? self.keychain.remove("importedCert_" + serial)
            }
        }
    }
    
    /// El correo, el nombre del aparato y el dato con que Apple apunta quién pidió un certificado.
    public subscript(certificateMetadata serial: String) -> [String: String]? {
        get { (try? self.keychain.getData("certMetadata_" + serial)).flatMap { try? JSONDecoder().decode([String: String].self, from: $0) } }
        set {
            if let data = newValue.flatMap({ try? JSONEncoder().encode($0) }) {
                try? self.keychain.set(data, key: "certMetadata_" + serial)
            } else {
                try? self.keychain.remove("certMetadata_" + serial)
            }
        }
    }
    
    /// Los sellos de los respaldos de una app que AleStore confirmó, el último al final. Fuera del respaldo: quien lo cambie no llega hasta aquí.
    public subscript(sellosDeRespaldo app: String) -> [String]? {
        get { (try? self.keychain.getData("sellosDeRespaldo_" + app)).flatMap { try? JSONDecoder().decode([String].self, from: $0) } }
        set {
            if let data = newValue.flatMap({ try? JSONEncoder().encode($0) }) {
                try? self.keychain.set(data, key: "sellosDeRespaldo_" + app)
            } else {
                try? self.keychain.remove("sellosDeRespaldo_" + app)
            }
        }
    }
    
    // MARK: - Lo que quedó en iCloud
    
    /// ¿Sigue en iCloud lo que guardaban las versiones de antes? AleStore ya no lo usa, pero está en todos los aparatos de la persona.
    public var hayEnICloud: Bool { (try? Llavero(suyo: self.deICloud).nombres())?.isEmpty == false }
    
    /// Lo borra en todos los aparatos: solo si la persona lo pide sabiéndolo. Nada antes de que lo de este esté a salvo.
    public func borrarDeICloud() throws
    {
        _ = self.keychain
        guard self.candado.withLock({ self.mudado }) else { throw OperationError.invalidParameters("The keychain is locked.") }
        try self.deICloud.removeAll()
    }
    
    private init()
    {
        self.migrateLegacyKeychainItems()
    }
    
    private func migrateLegacyKeychainItems()
    {
        let signingCertificateKey   = "signingCertificate"
        let privateKeyKey           = "signingCertificatePrivateKey"
        let serialNumberKey         = "signingCertificateSerialNumber"
        
        // 1. Check if signingCertificate contains data and is NOT a PKCS#12 archive
        guard let certData = try? self.keychain.getData(signingCertificateKey), !certData.isPKCS12 else { return }
        
        // 2. Check if we have the private key
        guard let privateKey = try? self.keychain.getData(privateKeyKey) else { return }
        
        // 3. Load the raw certificate and pair with private key
        guard let x509 = ALTX509Certificate(data: certData) else { return }
        let cert = ALTCertificate(x509: x509, privateKey: privateKey)
        
        // 4. Create PKCS12 data structure
        do {
            let p12Data = try cert.unencryptedP12Data()
            // 5. Store the new PKCS12 format in signingCertificate slot
            try self.keychain.set(p12Data, key: signingCertificateKey)
            try self.keychain.set("", key: "signingCertificatePassword")
            
            // 6. Clear legacy keys
            try self.keychain.remove(privateKeyKey)
            try self.keychain.remove(serialNumberKey)
            
            debugLog("[Keychain] Successfully migrated legacy certificate and private key to PKCS12 format and cleared legacy keys.")
        } catch {
            debugLog("[Keychain] Failed to migrate legacy certificate to PKCS12 format: \(error)")
        }
    }
    
    public func clearCertificates()
    {
        // Legacy
        self.signingCertificatePrivateKey = nil
        self.signingCertificateSerialNumber = nil

        self.signingCertificate = nil
        self.signingCertificatePassword = nil
        
        debugLog("[Keychain] Cleared signing certificate & private key from Keychain.")
    }
    
    public func clearSignInInfo(keepAnisetteData: Bool = true)
    {
        debugLog("[Keychain] Clearing sign-in info from Keychain (keepAnisetteData: \(keepAnisetteData))...")
        
        self.appleIDEmailAddress = nil
        self.appleIDPassword = nil
        self.appleIDAdsid = nil
        self.appleIDXcodeToken = nil
        debugLog("[Keychain] Cleared Apple ID credentials & tokens (email, password, adsid, xcodeToken).")

        if !keepAnisetteData {
            self.adiPb = nil
            debugLog("[Keychain] Cleared Anisette ADI data (adiPb).")
        } else {
            debugLog("[Keychain] Preserved Anisette ADI data (adiPb).")
        }
        
        debugLog("[Keychain] Cleared sign-in info from Keychain.")
    }

    public func clearAll()
    {
        debugLog("[Keychain] Clearing all Keychain items related to this instance...")
        self.candado.withLock {
            try? self.deEsteAparato.removeAll()
            // lo de iCloud es de todos sus aparatos y no se toca. Con esta marca, tampoco vuelve
            try? self.deEsteAparato.set("1", key: MudanzaDeSecretos.marca)
            self.mudado = true
        }
        debugLog("[Keychain] All Keychain items cleared.")
    }
}
