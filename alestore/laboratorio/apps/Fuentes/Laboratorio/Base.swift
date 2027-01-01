#if canImport(CryptoKit)
import CryptoKit
#endif
import Foundation
#if canImport(SQLite3)
import SQLite3
#else
import CSQLite
#endif

/// Una base SQLite con sus últimas filas todavía en el archivo `-wal`, como la de cualquier app que iOS cierra de golpe. Un respaldo que se lleve la base y
/// se deje el `-wal` pierde justo esas filas, y nada más lo delata.
enum Base {
    struct Falla: LocalizedError {
        let porque: String
        var errorDescription: String? { "La base de datos de prueba no contesta: \(porque)" }
    }

    struct Lectura: Equatable {
        var filas: Int
        var sha256: String
    }

    static let archivo = "semilla.sqlite"
    static let filas = 60
    private static let enElArchivo = 40
    static func esSuya(_ nombre: String) -> Bool { nombre.hasPrefix(archivo) }

    private static func fila(_ i: Int, _ s: Semilla) -> (texto: String, bytes: Data) {
        (s.valor("fila \(i)"), s.bytes("fila \(i)", 120))
    }

    static func esperada(_ s: Semilla) -> Lectura {
        var h = SHA256()
        for i in 1...filas { suma(i, fila(i, s).texto, fila(i, s).bytes, &h) }
        return Lectura(filas: filas, sha256: h.finalize().enHexadecimal)
    }

    private static func suma(_ i: Int, _ texto: String, _ bytes: Data, _ h: inout SHA256) {
        h.update(data: Data("\(i)|\(texto)|".utf8) + bytes)
    }

    static func sembrar(_ s: Semilla, en carpeta: URL) throws {
        let escribe = try abrir(carpeta, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE)
        var lee: OpaquePointer?
        // Al cerrar la última conexión, SQLite pasa el `-wal` a la base, y la prueba se quedaría sin lo que mide. Si la última solo puede leer, no lo toca.
        defer {
            sqlite3_close_v2(escribe)
            sqlite3_close_v2(lee)
        }
        try manda(escribe, "PRAGMA journal_mode=WAL; PRAGMA wal_autocheckpoint=0;")
        try manda(escribe, "DROP TABLE IF EXISTS semilla; CREATE TABLE semilla(id INTEGER PRIMARY KEY, texto TEXT NOT NULL, bytes BLOB NOT NULL);")
        try inserta(escribe, s, 1...enElArchivo)
        try manda(escribe, "PRAGMA wal_checkpoint(TRUNCATE);")
        try inserta(escribe, s, (enElArchivo + 1)...filas)
        lee = try abrir(carpeta, SQLITE_OPEN_READONLY)
        try manda(lee, "SELECT count(*) FROM semilla;")
    }

    /// Nada si la base no está o no se deja leer. Se abre solo para leer: así el `-wal` se queda como estaba.
    static func leer(en carpeta: URL) -> Lectura? {
        guard FileManager.default.fileExists(atPath: carpeta.appendingPathComponent(archivo).path), let db = try? abrir(carpeta, SQLITE_OPEN_READONLY) else { return nil }
        defer { sqlite3_close_v2(db) }
        var consulta: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT id, texto, bytes FROM semilla ORDER BY id", -1, &consulta, nil) == SQLITE_OK else { return nil }
        defer { sqlite3_finalize(consulta) }
        var (h, n) = (SHA256(), 0)
        while true {
            switch sqlite3_step(consulta) {
            case SQLITE_ROW:
                let texto = sqlite3_column_text(consulta, 1).map { String(cString: $0) } ?? ""
                let bytes = sqlite3_column_blob(consulta, 2).map { Data(bytes: $0, count: Int(sqlite3_column_bytes(consulta, 2))) } ?? Data()
                suma(Int(sqlite3_column_int64(consulta, 0)), texto, bytes, &h)
                n += 1
            case SQLITE_DONE: return Lectura(filas: n, sha256: h.finalize().enHexadecimal)
            default: return nil
            }
        }
    }

    private static func abrir(_ carpeta: URL, _ modo: Int32) throws -> OpaquePointer {
        var db: OpaquePointer?
        let sale = sqlite3_open_v2(carpeta.appendingPathComponent(archivo).path, &db, modo | SQLITE_OPEN_FULLMUTEX, nil)
        guard sale == SQLITE_OK, let db = db else {
            let porque = db.map { String(cString: sqlite3_errmsg($0)) } ?? "código \(sale)"
            sqlite3_close_v2(db)
            throw Falla(porque: porque)
        }
        sqlite3_busy_timeout(db, 3000)
        return db
    }

    private static func manda(_ db: OpaquePointer?, _ orden: String) throws {
        guard sqlite3_exec(db, orden, nil, nil, nil) == SQLITE_OK else { throw Falla(porque: String(cString: sqlite3_errmsg(db))) }
    }

    private static func inserta(_ db: OpaquePointer, _ s: Semilla, _ cuales: ClosedRange<Int>) throws {
        try manda(db, "BEGIN IMMEDIATE;")
        for i in cuales {
            let x = fila(i, s)
            var consulta: OpaquePointer?
            guard sqlite3_prepare_v2(db, "INSERT INTO semilla VALUES (?, ?, ?)", -1, &consulta, nil) == SQLITE_OK else { throw Falla(porque: String(cString: sqlite3_errmsg(db))) }
            defer { sqlite3_finalize(consulta) }
            // «transient»: que SQLite haga su copia, porque estos bytes se sueltan al salir
            let copia = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
            sqlite3_bind_int64(consulta, 1, Int64(i))
            sqlite3_bind_text(consulta, 2, x.texto, -1, copia)
            x.bytes.withUnsafeBytes { _ = sqlite3_bind_blob(consulta, 3, $0.baseAddress, Int32($0.count), copia) }
            guard sqlite3_step(consulta) == SQLITE_DONE else { throw Falla(porque: String(cString: sqlite3_errmsg(db))) }
        }
        try manda(db, "COMMIT;")
    }
}
