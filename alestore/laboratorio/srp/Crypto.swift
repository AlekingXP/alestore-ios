import Foundation

// SHA-256 propio, solo para poder compilar SRPClient en Linux sin traer swift-crypto. La prueba lo compara con el de Python.
public enum SHA256 {
    private static let k: [UInt32] = {
        var primos: [UInt32] = [], n: UInt32 = 2
        while primos.count < 64 { if primos.allSatisfy({ n % $0 != 0 }) { primos.append(n) }; n += 1 }
        return primos.map { p in
            // parte decimal de la raíz cúbica, con enteros: piso(cbrt(p) * 2^32)
            var bajo: UInt64 = 0, alto: UInt64 = 8 << 32
            while bajo < alto {
                let m = (bajo + alto + 1) / 2
                let (h, l) = m.multipliedFullWidth(by: m)
                // m^3 <= p * 2^96
                let a = l.multipliedFullWidth(by: m), b = h.multipliedReportingOverflow(by: m)
                let (medio, acarreo) = a.high.addingReportingOverflow(b.partialValue)
                let grande = b.overflow || acarreo || medio >= (UInt64(p) << 32) && !(medio == (UInt64(p) << 32) && a.low == 0)
                if grande { alto = m - 1 } else { bajo = m }
            }
            return UInt32(truncatingIfNeeded: bajo)
        }
    }()
    public static func hash(data: Data) -> [UInt8] {
        var h: [UInt32] = [0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, 0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19]
        var m = [UInt8](data)
        let largo = UInt64(m.count) * 8
        m.append(0x80)
        while m.count % 64 != 56 { m.append(0) }
        for i in (0..<8).reversed() { m.append(UInt8(truncatingIfNeeded: largo >> (UInt64(i) * 8))) }
        func r(_ x: UInt32, _ n: UInt32) -> UInt32 { (x >> n) | (x << (32 - n)) }
        for t in stride(from: 0, to: m.count, by: 64) {
            var w = (0..<16).map { i in (0..<4).reduce(UInt32(0)) { ($0 << 8) | UInt32(m[t + i * 4 + $1]) } }
            for i in 16..<64 {
                let a = w[i - 15], b = w[i - 2]
                w.append(w[i - 16] &+ (r(a, 7) ^ r(a, 18) ^ (a >> 3)) &+ w[i - 7] &+ (r(b, 17) ^ r(b, 19) ^ (b >> 10)))
            }
            var v = h
            for i in 0..<64 {
                let t1 = v[7] &+ (r(v[4], 6) ^ r(v[4], 11) ^ r(v[4], 25)) &+ ((v[4] & v[5]) ^ (~v[4] & v[6])) &+ k[i] &+ w[i]
                let t2 = (r(v[0], 2) ^ r(v[0], 13) ^ r(v[0], 22)) &+ ((v[0] & v[1]) ^ (v[0] & v[2]) ^ (v[1] & v[2]))
                v = [t1 &+ t2, v[0], v[1], v[2], v[3] &+ t1, v[4], v[5], v[6]]
            }
            for i in 0..<8 { h[i] = h[i] &+ v[i] }
        }
        return h.flatMap { x in (0..<4).map { UInt8(truncatingIfNeeded: x >> (24 - UInt32($0) * 8)) } }
    }
}
