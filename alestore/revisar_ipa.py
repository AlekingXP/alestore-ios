#!/usr/bin/env python3
"""Mira el IPA terminado: que sea AleStore, que el ayudante de respaldos le responda y que no lleve llaves."""
import io, plistlib, re, struct, sys, zipfile

ID = "net.ale-king-xp.alestore"
males = []
def pide(bien, que):
    print(("bien   " if bien else "FALLA  ") + que)
    if not bien:
        males.append(que)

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
    """Los permisos que lleva un programa en su firma. Nada, si no lleva."""
    i = programa.rfind(b"\xfa\xde\x71\x71")  # el bloque de permisos, detrás de todo el código
    if i < 0:
        return {}
    return plistlib.loads(programa[i + 8 : i + struct.unpack(">I", programa[i + 4 : i + 8])[0]])

def grupos_resueltos(programa, que):
    """Un «$(…)» que Xcode no rellenó no es un App Group: con él, el ayudante no encuentra la carpeta de los respaldos."""
    suyos = permisos(programa).get("com.apple.security.application-groups", [])
    pide(any(ID in g for g in suyos) and "$(" not in str(permisos(programa)), f"{que} trae su grupo ya resuelto: {suyos}")

z = zipfile.ZipFile(sys.argv[1])
nombres = z.namelist()
app = next(n for n in nombres if re.fullmatch(r"Payload/[^/]+\.app/Info\.plist", n))[: -len("Info.plist")]
i = plistlib.loads(z.read(app + "Info.plist"))
esquemas = [e for t in i.get("CFBundleURLTypes", []) for e in t.get("CFBundleURLSchemes", [])]
pide(i["CFBundleIdentifier"] == ID, f"identificador {i['CFBundleIdentifier']}")
pide(i.get("CFBundleDisplayName") == "AleStore", "se llama AleStore")
pide(set(esquemas) == {"alestore", f"alestore-{ID}"}, f"abre sus propios enlaces: {esquemas}")
programa = z.read(app + i["CFBundleExecutable"])
grupos_resueltos(programa, "la app")
pide(i.get("UIFileSharingEnabled") is True and i.get("LSSupportsOpeningDocumentsInPlace") is True
     and b"ALTPairingFile.mobiledevicepairing" in programa, "la computadora puede dejarle el emparejamiento en Documentos")
pide(any("mobiledevicepairing" in str(t.get("UTTypeTagSpecification")) for t in i.get("UTImportedTypeDeclarations", [])),
     "abre archivos de emparejamiento")
pide("es.lproj/Localizable.strings" in [n[len(app):] for n in nombres], "trae los textos en español")
pide(b"X-Apple-Client-App-Name" in programa, "le dice a Apple qué app es")
sonidos = [f"son-{n}.wav" for n in ("toque", "clic", "roce", "enciende", "apaga", "bien", "mal", *(f"gota-{k}" for k in range(5)))]
faltan = [n for n in sonidos if app + n not in nombres]
pide(not faltan, f"trae los sonidos {faltan or ''}")
pide(app + "SideStore.conf" in nombres and b"127.0.0.1:51820" in z.read(app + "SideStore.conf"), "trae el túnel para WireGuard")
ay = [n for n in nombres if n.endswith("SideBackup.ipa")]
pide(len(ay) == 1, "trae el ayudante de respaldos")
if ay:
    b = zipfile.ZipFile(io.BytesIO(z.read(ay[0])))
    e = next(n for n in b.namelist() if re.fullmatch(r"Payload/[^/]+\.app/Info\.plist", n))
    d = plistlib.loads(b.read(e))
    pide(d["CFBundleIdentifier"].startswith(ID), f"el ayudante es de AleStore: {d['CFBundleIdentifier']}")
    suyo = b.read(e[: -len("Info.plist")] + d["CFBundleExecutable"])
    grupos_resueltos(suyo, "el ayudante")
    textos = cortos(suyo)
    pide(b"alestore" in textos and b"sidestor" not in textos, "el ayudante responde a AleStore y no a SideStore")
llaves = [n for n in nombres if re.search(r"\.(p12|pem|key|mobiledevicepairing|sideconf)$", n, re.I)]
pide(not llaves, f"no lleva llaves ni emparejamientos {llaves or ''}")
sys.exit(1 if males else 0)
