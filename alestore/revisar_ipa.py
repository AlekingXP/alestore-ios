#!/usr/bin/env python3
"""Mira el IPA terminado: que sea AleStore, que sus tres programas compartan carpeta y que no quede nada de lo que se quitó.
Las llaves y los emparejamientos los busca buscar_secretos.py.
Uso: revisar_ipa.py AleStore.ipa"""
import io, plistlib, re, struct, sys, zipfile

ID = "net.ale-king-xp.alestore"
SONIDOS = [f"son-{n}.wav" for n in ("toque", "clic", "roce", "enciende", "apaga", "bien", "mal", *(f"gota-{k}" for k in range(5)))]
# el ajuste para no contar el tope de apps de una cuenta gratuita. La 0.1.8 borra lo que dejó guardado, y por eso esos tres nombres sí están en el programa
QUITADO = (b"MacDirtyCow", b"parseRestore", b"toggleDisableAppLimit", b"disableAppLimitSwitch")


def cortos(programa):
    """Los textos de 8 letras o más que Swift mete en el código en vez de guardarlos como texto.

    Uno de hasta 15 letras viaja en dos registros: las primeras 8 letras se arman con MOVZ y tres MOVK. Buscar
    `b"alestore-"` en el archivo no lo encuentra nunca, esté o no.
    """
    regs, salen = {}, set()
    for (n,) in struct.iter_unpack("<I", programa[: len(programa) // 4 * 4]):
        tipo = n & 0xFF800000
        if tipo not in (0xD2800000, 0xF2800000):  # MOVZ y MOVK de 64 bits
            continue
        reg, trozo, valor = n & 31, n >> 21 & 3, n >> 5 & 0xFFFF
        if tipo == 0xD2800000:
            regs[reg] = {}
        regs.setdefault(reg, {})[trozo] = valor
        if len(regs[reg]) == 4:
            salen.add(struct.pack("<4H", *(regs[reg][k] for k in range(4))))
    return salen


def permisos(programa):
    """Los que lleva escritos en su firma un programa de 64 bits. Vacío si no está firmado."""
    if programa[:4] != b"\xcf\xfa\xed\xfe":
        return {}
    j = 32
    for _ in range(struct.unpack_from("<I", programa, 16)[0]):
        orden, largo = struct.unpack_from("<II", programa, j)
        if orden == 0x1D:  # LC_CODE_SIGNATURE
            firma = struct.unpack_from("<I", programa, j + 8)[0]
            for i in range(struct.unpack_from(">I", programa, firma + 8)[0]):
                sitio = firma + struct.unpack_from(">I", programa, firma + 16 + 8 * i)[0]
                clase, mide = struct.unpack_from(">II", programa, sitio)
                if clase == 0xFADE7171:
                    return plistlib.loads(programa[sitio + 8:sitio + mide])
        j += largo
    return {}


def textos(x):
    """Todos los textos de una lista de permisos, los nombres incluidos."""
    if isinstance(x, dict):
        return [t for k, v in x.items() for t in [k, *textos(v)]]
    return [t for v in x for t in textos(v)] if isinstance(x, list) else [x] if isinstance(x, str) else []


def revisar(ruta):
    """Lo que se miró, con si estaba bien."""
    visto = []
    pide = lambda bien, que: visto.append((bool(bien), que))
    z = zipfile.ZipFile(ruta)
    nombres = z.namelist()
    carpeta = lambda x, donde: next((n[: -len("Info.plist")] for n in x.namelist() if re.fullmatch(donde + r"/Info\.plist", n)), None)
    app = carpeta(z, r"Payload/[^/]+\.app")
    if not app:
        return [(False, "no hay ninguna app en Payload")]
    i = plistlib.loads(z.read(app + "Info.plist"))
    esquemas = [e for t in i.get("CFBundleURLTypes", []) for e in t.get("CFBundleURLSchemes", [])]
    pide(i["CFBundleIdentifier"] == ID, f"identificador {i['CFBundleIdentifier']}")
    pide(i.get("CFBundleDisplayName") == "AleStore", "se llama AleStore")
    pide(set(esquemas) == {"alestore", f"alestore-{ID}"}, f"abre sus propios enlaces: {esquemas}")
    programa = z.read(app + i["CFBundleExecutable"])
    pide(i.get("UIFileSharingEnabled") is True and i.get("LSSupportsOpeningDocumentsInPlace") is True
         and b"ALTPairingFile.mobiledevicepairing" in programa, "la computadora puede dejarle el emparejamiento en Documentos")
    pide(any("mobiledevicepairing" in str(t.get("UTTypeTagSpecification")) for t in i.get("UTImportedTypeDeclarations", [])),
         "abre archivos de emparejamiento")
    pide(app + "es.lproj/Localizable.strings" in nombres, "trae los textos en español")
    pide(b"X-Apple-Client-App-Name" in programa, "le dice a Apple qué app es")
    faltan = [n for n in SONIDOS if app + n not in nombres]
    pide(not faltan, f"trae los sonidos {faltan or ''}")
    pide(app + "SideStore.conf" in nombres and b"127.0.0.1:51820" in z.read(app + "SideStore.conf"), "trae el túnel para WireGuard")
    quedan = sorted({f"{x.decode()} en {n[len(app):]}" for n in nombres if n.startswith(app) for b in [z.read(n)] for x in QUITADO if x in b})
    pide(not quedan, f"no queda nada del ajuste para saltarse el tope de apps {quedan or ''}")

    partes = {"la app": permisos(programa)}
    widget = carpeta(z, re.escape(app) + r"PlugIns/[^/]+\.appex")
    pide(widget, "trae el widget")
    if widget:
        suyo = z.read(widget + plistlib.loads(z.read(widget + "Info.plist"))["CFBundleExecutable"])
        partes["el widget"] = permisos(suyo)
        pide(b"ALTCertificate" not in suyo, "el widget no sabe dónde puede haber una llave")
    ay = [n for n in nombres if n.endswith("SideBackup.ipa")]
    pide(len(ay) == 1, "trae el ayudante de respaldos")
    if ay:
        b = zipfile.ZipFile(io.BytesIO(z.read(ay[0])))
        e = carpeta(b, r"Payload/[^/]+\.app")
        d = plistlib.loads(b.read(e + "Info.plist"))
        pide(d["CFBundleIdentifier"].startswith(ID), f"el ayudante es de AleStore: {d['CFBundleIdentifier']}")
        suyo = b.read(e + d["CFBundleExecutable"])
        partes["el ayudante"] = permisos(suyo)
        dichos = cortos(suyo)
        pide(b"alestore" in dichos and b"sidestor" not in dichos, "el ayudante responde a AleStore y no a SideStore")
    # lo que Xcode no rellenó viaja escrito tal cual, y al volver a firmar no es ningún grupo
    huecos = {quien: [t for t in textos(x) if "$(" in t or "${" in t] for quien, x in partes.items()}
    pide(not any(huecos.values()), f"los permisos no traen huecos sin rellenar {({k: v for k, v in huecos.items() if v}) or ''}")
    grupos = {quien: sorted(x.get("com.apple.security.application-groups", [])) for quien, x in partes.items()}
    pide(len(grupos) == 3 and all(x and x == grupos["la app"] for x in grupos.values()), f"los tres programas comparten el mismo grupo: {grupos}")
    return visto


if __name__ == "__main__":
    visto = revisar(sys.argv[1])
    for bien, que in visto:
        print(("bien   " if bien else "FALLA  ") + que)
    sys.exit(0 if all(bien for bien, _ in visto) else 1)
