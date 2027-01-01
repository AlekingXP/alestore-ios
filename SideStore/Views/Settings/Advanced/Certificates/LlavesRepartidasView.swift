//
//  LlavesRepartidasView.swift
//  AleStore
//

import SwiftUI
import SideSign

/// Las copias de la llave de firma que las versiones de antes dejaron fuera de este llavero: dentro de las apps, en los IPA exportados y en iCloud. AleStore las
/// enseña y ofrece quitarlas. No toca el certificado: revocarlo deja sin abrir todo lo firmado, y eso solo lo decide la persona.
@MainActor
final class LlavesRepartidas: ObservableObject {
    struct Suya: Identifiable {
        let id: String
        let nombre: String
        let app: InstalledApp
        var esAleStore: Bool { self.id == Bundle.Info.activeBundleIdentifier }
    }

    @Published private(set) var apps: [Suya] = []
    @Published private(set) var archivos: [URL] = []
    @Published private(set) var enICloud = false
    @Published private(set) var firmando: String?
    @Published private(set) var fallos: [String] = []
    /// Se acaban de volver a firmar todas.
    @Published private(set) var limpias = false

    func mirar() {
        let activas = InstalledApp.fetchActiveApps(in: DatabaseManager.shared.viewContext)
        let conLlave = Set(Firma.conLlaveDeAntes(activas.map(\.resignedBundleIdentifier)))
        let suyas = activas.filter { conLlave.contains($0.resignedBundleIdentifier) }.map { Suya(id: $0.resignedBundleIdentifier, nombre: $0.name, app: $0) }.sorted { $0.nombre < $1.nombre }
        // AleStore, la última: iOS la cierra al cambiarla, y las demás se quedarían sin firmar
        self.apps = suyas.filter { !$0.esAleStore } + suyas.filter(\.esAleStore)
        self.enICloud = Keychain.shared.hayEnICloud
        Task {
            let suyos = await Task.detached(priority: .utility) { Self.exportadosConLlave() }.value
            self.archivos = suyos
        }
    }

    /// Una detrás de otra: el iPhone instala de una en una. Una que falla no detiene a las demás.
    func volverAFirmar(desde pantalla: UIViewController?) async {
        (self.fallos, self.limpias) = ([], false)
        for suya in self.apps {
            self.firmando = suya.nombre
            do {
                try await withCheckedThrowingContinuation { (continuacion: CheckedContinuation<Void, Error>) in
                    // contestar dos veces cierra la app
                    var falta: CheckedContinuation<Void, Error>? = continuacion
                    AppManager.shared.resign(suya.app, presentingViewController: pantalla) { resultado in
                        falta?.resume(with: resultado.map { _ in () })
                        falta = nil
                    }
                }
            } catch is CancellationError {
                break
            } catch {
                self.fallos.append("\(suya.nombre): \(error.localizedDescription)")
            }
        }
        self.firmando = nil
        self.mirar()
        self.limpias = self.apps.isEmpty
    }

    func borrar(_ archivo: URL) {
        try? FileManager.default.removeItem(at: archivo)
        self.archivos.removeAll { $0 == archivo }
    }

    func borrarDeICloud() {
        do {
            try Keychain.shared.borrarDeICloud()
            self.fallos = []
        } catch {
            self.fallos = [error.localizedDescription]
        }
        self.enICloud = Keychain.shared.hayEnICloud
    }

    /// Los IPA que «Exportar IPA firmadas» dejó en Archivos. Los que hizo la 0.1.7 llevan la llave en claro.
    private nonisolated static func exportadosConLlave() -> [URL] {
        let carpeta = FileManager.default.documentsDirectory.appendingPathComponent("ResignedApps")
        let todos = (try? FileManager.default.contentsOfDirectory(at: carpeta, includingPropertiesForKeys: nil)) ?? []
        return todos.filter { $0.pathExtension.lowercased() == "ipa" && Self.traeLlave($0) }.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    private nonisolated static func traeLlave(_ ipa: URL) -> Bool {
        guard let lector = try? Archive.Reader.open(at: ipa), (try? lector.goToFirstFile()) != nil else { return false }
        repeat {
            guard let nombre = try? lector.currentFilename(), Firma.archivosDeLlave.contains((nombre as NSString).lastPathComponent.lowercased()) else { continue }
            // la que lleva AleStore para otra cuenta va cifrada: quien reciba el archivo no la puede usar
            guard let datos = try? lector.readCurrentFile(), Firma.P12.resiste(datos) else { return true }
        } while lector.goToNextFile()
        return false
    }
}

struct LlavesRepartidasView: View {
    @ObservedObject var llaves: LlavesRepartidas
    weak var presentingViewController: UIViewController?

    var body: some View {
        if !llaves.apps.isEmpty || llaves.firmando != nil {
            Section {
                ForEach(llaves.apps) { suya in
                    Label(suya.nombre, systemImage: "key.fill")
                }
                if let nombre = llaves.firmando {
                    HStack(spacing: 12) {
                        ProgressView()
                        Text(String(format: NSLocalizedString("Signing %@…", comment: ""), nombre)).foregroundColor(.secondary)
                    }
                } else {
                    SwiftUI.Button("Sign Them Again") {
                        Task { await llaves.volverAFirmar(desde: presentingViewController) }
                    }
                }
            } header: {
                Text("Apps with your key inside")
            } footer: {
                VStack(alignment: .leading, spacing: 8) {
                    Text("AleStore 0.1.7 and earlier put your private signing key inside every app they signed, and refreshing does not take it out. Signing again does, and the apps keep their data.")
                    if llaves.apps.contains(where: \.esAleStore) {
                        Text("AleStore has it too. It goes last, and iOS closes it when it replaces it: open it again and you will find it as you left it.")
                    }
                }
            }
        } else if llaves.limpias {
            Section {
                Label("No installed app has your key inside.", systemImage: "checkmark.circle.fill")
            } footer: {
                Text("If you gave any of those apps to someone, they may still have a copy of the key. To make it useless, revoke the certificate in the list below. Everything signed with it stops opening until you sign it again, AleStore included.")
            }
        }

        if !llaves.archivos.isEmpty {
            Section {
                ForEach(llaves.archivos, id: \.self) { archivo in
                    HStack {
                        Text(archivo.lastPathComponent)
                        Spacer()
                        SwiftUI.Button("Delete", role: .destructive) { preguntarBorrar(archivo) }
                            .buttonStyle(.borderless)
                            .frame(minWidth: 44, minHeight: 44)
                    }
                }
            } header: {
                Text("Exported files with a key inside")
            } footer: {
                Text("They are in Files, in the ResignedApps folder of AleStore. Whoever gets one can take the key out of it. Do not share them.")
            }
        }

        if llaves.enICloud {
            Section {
                SwiftUI.Button("Delete the iCloud Copy", role: .destructive) { preguntarICloud() }
            } header: {
                Text("Old copy in iCloud Keychain")
            } footer: {
                Text("AleStore 0.1.7 kept your Apple account password, its tokens and your signing key in iCloud Keychain, where all your devices get them. This version keeps them only on this device.")
            }
        }

        if !llaves.fallos.isEmpty {
            Section {
                ForEach(llaves.fallos, id: \.self) { fallo in
                    Label(fallo, systemImage: "exclamationmark.triangle.fill").foregroundColor(.red)
                }
            } footer: {
                Text("Those are as they were. You can try again.")
            }
        }
    }

    private func preguntarBorrar(_ archivo: URL) {
        Secreto.preguntar(NSLocalizedString("Delete this file?", comment: ""), archivo.lastPathComponent, si: NSLocalizedString("Delete", comment: "")) {
            llaves.borrar(archivo)
        }
    }

    private func preguntarICloud() {
        Secreto.preguntar(NSLocalizedString("Delete it from all your devices?", comment: ""),
                          NSLocalizedString("This device keeps its own copy. On any other one that still has AleStore 0.1.7, you will have to sign in again and may need a new certificate.", comment: ""),
                          si: NSLocalizedString("Delete", comment: "")) {
            llaves.borrarDeICloud()
        }
    }
}
