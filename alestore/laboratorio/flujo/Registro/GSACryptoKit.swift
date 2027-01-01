import Foundation

// Lo que SideSign toma de GSACryptoKit para entrar en la cuenta. Aquí no cifra nada: así Apple puede ser de mentira y contestar lo que la prueba quiera.

public final class SRPClient
{
    public init?() {}
    public func startAuthentication() -> Data? { Data("clave-publica".utf8) }
    public func processChallenge(username: String, password: Data, salt: Data, serverPublicKey: Data) -> Data? { Data("prueba-mía".utf8) }
    public func verifyServerProof(_ x: Data) -> Bool { true }
    public func sessionKey() -> Data? { Data("secreto-compartido".utf8) }
}

public enum CryptoUtilities
{
    public static func sha256(_ x: Data) -> Data? { x }
    public static func pbkdf2SHA256(password: Data, salt: Data, rounds: Int, outputLength: Int) -> Data? { password }
    public static func hmacSHA256(key: Data, strings: [String]) -> Data? { key }
    public static func aesCBCDecrypt(key: Data, iv: Data, ciphertext: Data) -> Data? { ciphertext }
    public static func aesGCMDecrypt(key: Data, nonce: Data, aad: Data, ciphertext: Data, tag: Data) -> Data? { ciphertext }
}
