// Solo para probar la lógica en Linux, donde no hay CryptoKit. En las apps no entra: project.yml no nombra esta carpeta.
#if !canImport(CryptoKit)
import Foundation

struct SHA256 {
    private static let k: [UInt32] = [
        0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5, 0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
        0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da, 0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
        0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85, 0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
        0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3, 0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
    ]
    private var h: [UInt32] = [0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, 0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19]
    private var resto: [UInt8] = []
    private var total: UInt64 = 0

    static func hash(data: Data) -> [UInt8] {
        var x = SHA256()
        x.update(data: data)
        return x.finalize()
    }

    mutating func update(data: Data) {
        total += UInt64(data.count)
        resto += data
        let enteros = resto.count / 64 * 64
        resto.withUnsafeBufferPointer { b in for i in stride(from: 0, to: enteros, by: 64) { SHA256.bloque(b, i, &h) } }
        resto.removeFirst(enteros)
    }

    func finalize() -> [UInt8] {
        var x = self
        let bits = total * 8
        x.resto.append(0x80)
        while x.resto.count % 64 != 56 { x.resto.append(0) }
        for i in (0..<8).reversed() { x.resto.append(UInt8(truncatingIfNeeded: bits >> (UInt64(i) * 8))) }
        let ultimos = x.resto
        ultimos.withUnsafeBufferPointer { b in for i in stride(from: 0, to: ultimos.count, by: 64) { SHA256.bloque(b, i, &x.h) } }
        return x.h.flatMap { v in (0..<4).reversed().map { UInt8(truncatingIfNeeded: v >> (UInt32($0) * 8)) } }
    }

    private static func bloque(_ b: UnsafeBufferPointer<UInt8>, _ desde: Int, _ h: inout [UInt32]) {
        var w = [UInt32](repeating: 0, count: 64)
        for i in 0..<16 { w[i] = UInt32(b[desde + i * 4]) << 24 | UInt32(b[desde + i * 4 + 1]) << 16 | UInt32(b[desde + i * 4 + 2]) << 8 | UInt32(b[desde + i * 4 + 3]) }
        func gira(_ x: UInt32, _ n: UInt32) -> UInt32 { x >> n | x << (32 - n) }
        for i in 16..<64 {
            let (a, c) = (w[i - 15], w[i - 2])
            w[i] = w[i - 16] &+ (gira(a, 7) ^ gira(a, 18) ^ a >> 3) &+ w[i - 7] &+ (gira(c, 17) ^ gira(c, 19) ^ c >> 10)
        }
        var (a, c, d, e, f, g, i, j) = (h[0], h[1], h[2], h[3], h[4], h[5], h[6], h[7])
        for n in 0..<64 {
            let uno = j &+ (gira(f, 6) ^ gira(f, 11) ^ gira(f, 25)) &+ ((f & g) ^ (~f & i)) &+ k[n] &+ w[n]
            let dos = (gira(a, 2) ^ gira(a, 13) ^ gira(a, 22)) &+ ((a & c) ^ (a & d) ^ (c & d))
            (j, i, g, f, e, d, c, a) = (i, g, f, e &+ uno, d, c, a, uno &+ dos)
        }
        for (n, x) in [a, c, d, e, f, g, i, j].enumerated() { h[n] = h[n] &+ x }
    }
}
#endif
