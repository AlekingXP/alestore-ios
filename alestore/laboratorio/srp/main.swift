import Crypto
import Foundation

func hex(_ s: Substring) -> Data { var d = Data(); var i = s.startIndex; while i < s.endIndex { let j = s.index(i, offsetBy: 2); d.append(UInt8(s[i..<j], radix: 16)!); i = j }; return d }
func texto(_ d: Data) -> String { d.map { String(format: "%02x", $0) }.joined() }

// Una orden por línea: la operación y sus números en hexadecimal.
var cliente: SRPClient?
while let linea = readLine() {
    let p = linea.split(separator: " ", omittingEmptySubsequences: false)
    func n(_ i: Int) -> BigUInt { BigUInt(data: hex(p[i])) }
    switch p[0] {
    case "sha": print(texto(Data(SHA256.hash(data: hex(p[1])))))
    case "+": print(texto((n(1) + n(2)).serialize()))
    case "-": print(texto((n(1) - n(2)).serialize()))
    case "*": print(texto((n(1) * n(2)).serialize()))
    case "/": let (q, r) = n(1).quotientAndRemainder(dividingBy: n(2)); print(texto(q.serialize()), texto(r.serialize()))
    case "<<": print(texto((n(1) << Int(p[2])!).serialize()))
    case ">>": print(texto((n(1) >> Int(p[2])!).serialize()))
    case "^": print(texto(n(1).power(n(2), modulus: n(3)).serialize()))
    case "A": cliente = SRPClient(); print(texto(cliente!.startAuthentication()!))
    case "M": let m = cliente!.processChallenge(username: String(decoding: hex(p[1]), as: UTF8.self), password: hex(p[2]), salt: hex(p[3]), serverPublicKey: hex(p[4])); print(m.map(texto) ?? "nada", cliente!.sessionKey().map(texto) ?? "nada")
    case "V": print(cliente!.verifyServerProof(hex(p[1])))
    default: fatalError(linea)
    }
    fflush(stdout)
}
