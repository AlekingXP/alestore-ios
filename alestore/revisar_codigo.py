#!/usr/bin/env python3
"""Lo que el compilador no ve hasta que la app se abre, o no ve nunca: se mira en el código, sin Mac.

- Cada acción y cada outlet de los storyboards existe en su clase de Swift. Uno que apunta a nada cierra la app al abrir esa pantalla.
- No quedan mecanismos para saltarse el tope de apps de una cuenta gratuita, ni fuentes de jailbreak.
- Al registro no va entero un UDID, un correo, un código, una clave ni el enlace con que otra app abre AleStore.
- Las pantallas con secretos no los copian al portapapeles que comparten todos los aparatos de la persona.
- Siguen puestas las guardas de los secretos que ninguna prueba puede ver fallar sin un iPhone: dónde se guardan, cuándo se borran y a quién se pregunta.
- Lo que entra en el widget no nombra dónde hay una llave. Lo mismo lo mira revisar_ipa.py en el programa ya hecho, pero para eso hace falta un Mac.
- En los textos en español no hay claves repetidas.
- Lo que está escrito en el motor de firma y en los respaldos lo usa la app, y no solo sus pruebas.
- Cada código de diagnóstico que el contrato dice que da la app sale de algún sitio, y la app no usa ninguno que el contrato no explique.
- El que contesta las preguntas de la app las contesta todas. Las pruebas en Linux llevan el suyo, y si al de verdad le falta una no se enteran.
Uso: revisar_codigo.py [carpeta del repositorio]"""
import json, os, re, sys, xml.etree.ElementTree as ET

AJENAS = ("Dependencies", ".git", "build", "DerivedData", "motor/.build")
# las borra la pasada 8 de mantenimiento, y para eso tiene que nombrarlas
PROHIBIDO = {
    r"(?i)mac_?dirty_?cow|sparse_?restore": (),
    r"isAppLimitDisabled|isCowExploitSupported|patchedApps": ("SideStore/MaintenanceManager.swift",),
    r"(?i)theodyssey|taurine|cracked|wuxuslibrary": (),
    # con libimobiledevice, AleStore entrega el emparejamiento a quien lo pida por la red
    r"minimuxerGatewayBackend|(?:GatewayBackend|backend)\b[^\n]*\.libimobiledevice": (),
}
SECRETOS = r"udid|deviceUDID|cachedUDID|UDID|pin|finalPin|enteredPin|email|\w*Email|appleID|\w*AppleID|password|\w*Password|contraseña|clave|p12Data|privateKey|pairingString|pairingContent|idmsToken|xcodeToken|callbackURL"
# lo que se le saca a un secreto sigue siendo el secreto
SACADO = r"(?:[?!]?\.(?:absoluteString|uuidString|rawValue|pemRepresentation|derRepresentation|rawRepresentation|base64EncodedString\(\)))*"
COPIAR_SECRETO = r"UIPasteboard\.general\.(?:string|strings|url)\s*=[^=\n]*(?i:private|p12|password|clave|rawContent|pairing|headers|adi_?pb|token|pinCode)"
# archivo, lo que tiene que decir su código (todo, y en ese orden) y qué pasa si no lo dice
GUARDAS = (
    ("SideStore/Views/Components/SecretosALaVista.swift", (r"func copiar\(", r"setItems\(", r"\.localOnly: true", r"\.expirationDate:", r"func preguntar\("), "un secreto copiado pasa a los demás aparatos de la persona, o no caduca"),
    ("AltStore/Core/Components/Keychain.swift", (r"let deEsteAparato\b", r"\.accessibility\(\.afterFirstUnlockThisDeviceOnly\)", r"\.synchronizable\(false\)", r"let deICloud\b"), "la clave de Apple y la llave de firma se reparten por iCloud"),
    ("AltStore/Settings/SettingsViewController.swift", (r"func signOut\(", r"if !keepCert, let serial \{ CertificateManager\.shared\.deleteCertificate\(serialNumber: serial\) \}"), "salir sin guardar el certificado deja su llave en el llavero"),
    ("SideStore/Core/Firma/Emparejamientos.swift", (r"func carpetaSinCopias\(", r"isExcludedFromBackup = true", r"setResourceValues\(", r"carpetaSinCopias\(self\.carpeta\)", r"completeFileProtectionUntilFirstUserAuthentication"), "los emparejamientos entran en las copias de iCloud y de la computadora"),
    ("SideStore/DeepLinks/ExportCertificateDialog.swift", (r"DestinoDeEnlace\.rellenar\(callbackTemplate, con: \[:\]\)", r"Secreto\.preguntar\(", r"BASE64_CERT\)\": p12"), "el certificado y su llave se dan a otra app sin preguntar"),
    ("SideStore/Core/Operations/StandaloneOperations/EnableJITOperation.swift", (r"func enableJITSideJITServer\(", r"URLSession\.shared\.data\(from: fullURL\)", r"\} catch \{", r"throw OperationError\.unableToConnectSideJIT"), "el fallo de la red lleva el identificador del iPhone al registro de errores"),
)
# este no lo abre nadie: su clase se hace a sí misma con código
SIN_USO = ("InstalledAppsCollectionHeaderView.xib",)
# outlets de UIKit que no están en ninguna clase nuestra
MOTOR = ("SideStore/Core/Firma/", "Shared/Respaldo/", "SideStore/Core/Operations/AbrirPaquete.swift", "SideStore/Core/Operations/FirmaDeApps.swift", "SideStore/Core/Operations/Recorrido.swift")
CONTRATO = "alestore/motor/Tests/FirmaPruebas/Contrato/firma.json"
REPARTO = "SideStore/Core/Operations/PipelineExecutor.swift"
PREGUNTAS, CONTESTA = "SideStore/Core/Operations/PipelineExecutionHandler.swift", "PipelineHandler"
DE_UIKIT = {"view", "delegate", "dataSource", "tableView", "collectionView", "contentView", "backgroundView", "selectedBackgroundView", "accessoryView", "searchController", "navigationController", "prefetchDataSource"}


def archivos(raiz, *fines):
    for de, carpetas, suyos in os.walk(raiz):
        corta = os.path.relpath(de, raiz).replace(os.sep, "/")
        carpetas[:] = sorted(x for x in carpetas if not any((f"{corta}/{x}").removeprefix("./").startswith(a) or x == a for a in AJENAS))
        for x in sorted(suyos):
            if x.endswith(fines):
                yield os.path.relpath(os.path.join(de, x), raiz).replace(os.sep, "/")


def leer(raiz, x):
    with open(os.path.join(raiz, x), encoding="utf-8") as f:
        return f.read()


def sin_comentarios(s, y_textos=False):
    """El código sin sus comentarios, con los mismos renglones. Con `y_textos`, tampoco lo que va entre comillas."""
    def cambia(m):
        t = m.group()
        if t.startswith(("//", "/*")) or (y_textos and t.startswith('"')):
            return "\n" * t.count("\n")
        return t
    return re.sub(r'"""(?:\\.|[^\\])*?"""|"(?:\\.|[^"\\\n])*"|//[^\n]*|/\*.*?\*/', cambia, s, flags=re.S)


def clases(raiz):
    """De cada clase de Swift, su madre, sus outlets y los selectores que ve un storyboard."""
    salen = {}
    for x in archivos(raiz, ".swift"):
        s = sin_comentarios(leer(raiz, x), True)
        for m in re.finditer(r"\b(class|extension)\s+([A-Z]\w*)\s*(?:<[^>{]*>)?\s*(?::\s*([\w.]+))?[^{;\n]*(?:\n[^{;]*)?\{", s):
            i, hondo = m.end(), 1
            while i < len(s) and hondo:
                hondo += {"{": 1, "}": -1}.get(s[i], 0)
                i += 1
            cuerpo = s[m.end():i]
            c = salen.setdefault(m.group(2), {"madre": None, "outlets": set(), "selectores": set()})
            if m.group(1) == "class" and m.group(3):
                c["madre"] = m.group(3)
            c["outlets"] |= set(re.findall(r"@IBOutlet\b[^\n=]*?\bvar\s+(\w+)", cuerpo))
            # los que UIKit pone por su nombre y no llevan @IBOutlet
            c["outlets"] |= set(re.findall(r"@objc\b[^\n=]*?\bvar\s+(\w+)", cuerpo))
            for f in re.finditer(r"@(?:IBAction|objc)(?:\(([\w:]+)\))?(?:\s+(?:@\w+|\w+))*?\s+func\s+(\w+)\s*\(([^)]*)\)", cuerpo):
                c["selectores"].add(f.group(1) or selector(f.group(2), f.group(3)))
    return salen


def selector(nombre, parametros):
    """Cómo se llama en Objective-C una función de Swift."""
    partes = [p.strip().split(":")[0].split() for p in parametros.split(",") if ":" in p]
    if not partes:
        return nombre
    primera = partes[0][0]
    unido = nombre if primera == "_" else nombre + ("With" if not re.search(r"(With|For|From|At|In|By|On|To|Of)$", nombre) else "") + primera[0].upper() + primera[1:]
    return unido + ":" + "".join(("" if p[0] == "_" else p[0]) + ":" for p in partes[1:])


def tiene(todas, clase, que, donde):
    """Si una clase, o las de las que viene, tiene ese outlet o ese selector. Nada si se sale de nuestro código sin encontrarlo."""
    while clase in todas:
        if que in todas[clase][donde]:
            return True
        clase = todas[clase]["madre"]
    return False


def storyboards(raiz):
    todas, males = clases(raiz), []
    for x in archivos(raiz, ".storyboard", ".xib"):
        if x.endswith(SIN_USO):
            continue
        arbol = ET.parse(os.path.join(raiz, x))
        por_id = {e.get("id"): e for e in arbol.iter() if e.get("id")}
        for e in arbol.iter():
            suya = e.get("customClass")
            if suya and suya not in todas and e.get("customModuleProvider") == "target":
                males.append(f"{x}: la clase {suya} no existe")
            conexiones = e.find("connections")
            for c in conexiones if conexiones is not None else ():
                destino = c.get("destination")
                if destino and destino not in por_id:
                    males.append(f"{x}: {c.tag} {c.get('property') or c.get('selector') or c.get('id')} va a {destino}, que no está")
                    continue
                if c.tag in ("outlet", "outletCollection") and suya in todas:
                    if c.get("property") not in DE_UIKIT and not tiene(todas, suya, c.get("property"), "outlets"):
                        males.append(f"{x}: el outlet {c.get('property')} no está en {suya}")
                elif c.tag == "action":
                    d = por_id[destino].get("customClass") if destino else None
                    if d in todas and not tiene(todas, d, c.get("selector"), "selectores"):
                        males.append(f"{x}: la acción {c.get('selector')} no está en {d}")
                elif c.tag == "segue" and c.get("unwindAction") and not any(c.get("unwindAction") in t["selectores"] for t in todas.values()):
                    males.append(f"{x}: nadie tiene {c.get('unwindAction')}")
    return males


def prohibido(raiz):
    males = []
    for x in archivos(raiz, ".swift", ".m", ".h", ".storyboard", ".xib", ".strings", ".json", ".plist", ".pbxproj", ".xcconfig", ".md"):
        s = leer(raiz, x)
        for patron, donde_si in PROHIBIDO.items():
            if x not in donde_si and re.search(patron, s):
                males.append(f"{x}:{s[:re.search(patron, s).start()].count(chr(10)) + 1}: {re.search(patron, s).group()}")
    return males


def registros(raiz):
    males = []
    for x in archivos(raiz, ".swift"):
        enlaces = x.startswith(("SideStore/DeepLinks/", "AltStore/SceneDelegate.swift"))
        for n, r in enumerate(sin_comentarios(leer(raiz, x)).split("\n"), 1):
            m = re.search(r"\b(?:debugLog|verboseLog|print|NSLog)\(", r)
            if not m:
                continue
            sueltos = re.findall(r"\\\((?:\w+[?!]?\.)*((?:" + SECRETOS + r")" + SACADO + r")(?: \?\? \"\w*\")?\)", r[m.start():])
            sueltos += re.findall(r"\\\(([\w.?!]*(?:absoluteString|\burl|URL))\)", r[m.start():]) if enlaces else []
            males += [f"{x}:{n}: {t} va entero al registro (Tapar)" for t in sorted(set(sueltos))]
    return males


def portapapeles(raiz):
    return [f"{x}:{n}: copia un secreto al portapapeles de todos los aparatos (Secreto.copiar)" for x in archivos(raiz, ".swift")
            for n, r in enumerate(sin_comentarios(leer(raiz, x)).split("\n"), 1) if re.search(COPIAR_SECRETO, r)]


def guardas(raiz):
    males = []
    for x, dice, si_no in GUARDAS:
        if not os.path.exists(os.path.join(raiz, x)):
            continue
        s, desde = sin_comentarios(leer(raiz, x)), 0
        for patron in dice:
            m = re.search(patron, s[desde:])
            if not m:
                males.append(f"{x}: no está {patron.replace(chr(92), '')}, y {si_no}")
                break
            desde += m.end()
    return males


def widget(raiz):
    """Las carpetas que se compilan también dentro del widget."""
    return [f"{x}:{n}: {m.group()} acaba dentro del widget" for x in archivos(raiz, ".swift") if x.startswith(("Shared/", "AltWidget/"))
            for n, r in enumerate(sin_comentarios(leer(raiz, x)).split("\n"), 1) if (m := re.search(r"ALTCertificate\w*|\.p12|[Pp]airing[Ff]ile\w*", r))]


def textos_repetidos(raiz):
    males = []
    for x in archivos(raiz, ".strings"):
        vistas = set()
        for m in re.finditer(r'^\s*("(?:\\.|[^"\\])*")\s*=', leer(raiz, x), re.M):
            if m.group(1) in vistas:
                males.append(f"{x}: {m.group(1)[:90]} está dos veces")
            vistas.add(m.group(1))
    return males


def sin_llamar(raiz):
    textos = {x: sin_comentarios(leer(raiz, x)) for x in archivos(raiz, ".swift") if not x.startswith("alestore/")}
    nombres = re.findall(r"(?<![\w\"])(\w+)(?=\s*[(),}\]])", "\n".join(textos.values()))
    hay, hechas = {}, {}
    for n in nombres:
        hay[n] = hay.get(n, 0) + 1
    for n in re.findall(r"\bfunc\s+(\w+)\s*\(", "\n".join(textos.values())):
        hechas[n] = hechas.get(n, 0) + 1
    return [f"{x}:{s[:m.start()].count(chr(10)) + 1}: la app no llama nunca a {m.group(1)}" for x, s in textos.items() if x.startswith(MOTOR)
            for m in re.finditer(r"\bfunc\s+(\w+)\s*[(<]", s) if hay.get(m.group(1), 0) <= hechas.get(m.group(1), 0)]


def codigos(raiz):
    if not os.path.exists(os.path.join(raiz, CONTRATO)):
        return []
    contrato = json.loads(leer(raiz, CONTRATO))
    donde = {e["codigo"]: e["motor"] for e in contrato["errores"]}
    sale = {}
    for x in archivos(raiz, ".swift"):
        if x.startswith("alestore/") or x.endswith("/Contrato.swift"):
            continue
        s = sin_comentarios(leer(raiz, x))
        for m in re.finditer(r'"([A-Z]{3,8}-\d{3})"', s):
            sale.setdefault(m.group(1), x)
        # un enum cuyo número es el final del código
        for m in re.finditer(r'"([A-Z]{3,8}-0+)\\\((?:self\.)?motivo\.rawValue\)"', s):
            casos = re.search(r"enum Motivo\b[^{]*\{\s*case ([^}\n]+)", s).group(1).split(",")
            sale.update({f"{m.group(1)}{n}": x for n in range(1, len(casos) + 1)})
    # lo que contesta el iPhone trae su código en el propio contrato
    del_iphone = {x["codigo"] for x in contrato["mensajes_de_ios"]}
    return [f"{x}: {c} no está en el contrato, y nadie sabría qué decir" for c, x in sorted(sale.items()) if c not in donde] \
        + [f"{c} no sale de ningún sitio de la app" for c, m in sorted(donde.items()) if m in ("ambos", "aparato") and c not in sale and c not in del_iphone]


def funciones(s):
    """Cada función de un trozo de Swift: su nombre con las etiquetas y los tipos de lo que recibe, y lo que devuelve."""
    for m in re.finditer(r"\bfunc\s+(\w+)\s*\(", s):
        i, hondo, trozos, desde = m.end(), 1, [], m.end()
        while i < len(s) and hondo:
            hondo += {"(": 1, "[": 1, "<": 1, ")": -1, "]": -1}.get(s[i], -1 if s[i] == ">" and s[i - 1] != "-" else 0)
            if (hondo == 1 and s[i] == ",") or hondo == 0:
                trozos.append(s[desde:i])
                desde = i + 1
            i += 1
        recibe = [(t.split(":", 1)[0].split()[0], re.sub(r"\s+", "", t.split(":", 1)[1].split("=")[0])) for t in trozos if ":" in t]
        resto = re.match(r"[^{\n]*", s[i:]).group()
        yield f"{m.group(1)}({', '.join(': '.join(x) for x in recibe)})" + (" -> " + re.sub(r"\s+", "", resto.split("->", 1)[1]) if "->" in resto else "")


def preguntas(raiz):
    if not os.path.exists(os.path.join(raiz, PREGUNTAS)):
        return []
    pide = sin_comentarios(leer(raiz, PREGUNTAS))
    suyo = "\n".join(s for s in (sin_comentarios(leer(raiz, x)) for x in archivos(raiz, ".swift") if not x.startswith("alestore/")) if re.search(r"\b(?:class|extension)\s+" + CONTESTA + r"\b", s))
    tiene_ya = set(funciones(suyo))
    faltan = [f for f in funciones(pide) if f not in tiene_ya]
    faltan += [v for v in re.findall(r"\bvar\s+(\w+)\s*:[^{\n]*\{\s*get", pide) if not re.search(r"\b(?:var|let)\s+" + v + r"\b", suyo)]
    return [f"{CONTESTA} no tiene {x}, y la app no compila" for x in faltan]


def reparto(raiz):
    """Preguntar por los certificados, personalizar y cambiar el icono no corren en Linux: que se hagan solo se ve aquí."""
    if not os.path.exists(os.path.join(raiz, REPARTO)):
        return []
    trozos = re.split(r"^ *case ((?:\.\w+(?:, )?)+):\n", sin_comentarios(leer(raiz, REPARTO)), flags=re.M)
    males = []
    for paso, hace in zip(trozos[1::2], trozos[2::2]):
        suya = re.search(r"loggerType = (\w+)\.self", hace)
        if not suya or not re.search(r"let step = try " + suya.group(1) + r"\(.*?\btry await step\.execute\(parentProgress: progress\)", hace, re.S):
            males.append(f"{REPARTO}: el paso {paso} no hace su operación, y la app diría que sí")
    return males


REVISIONES = {
    "las acciones y los outlets de las pantallas existen": storyboards,
    "no queda nada para saltarse el tope de apps, ni fuentes de jailbreak, ni el modo que entrega el emparejamiento": prohibido,
    "al registro no va ningún secreto entero": registros,
    "los secretos no van al portapapeles compartido": portapapeles,
    "siguen puestas las guardas de los secretos": guardas,
    "el widget no sabe dónde puede haber una llave": widget,
    "no hay textos repetidos": textos_repetidos,
    "lo que tiene el motor lo usa la app": sin_llamar,
    "los códigos de diagnóstico son los del contrato, y salen todos": codigos,
    "la app contesta todas sus preguntas": preguntas,
    "cada paso de una operación se hace": reparto,
}


def main(raiz):
    mal = False
    for que, revision in REVISIONES.items():
        males = revision(raiz)
        print(("FALLA  " if males else "bien   ") + que)
        for x in males:
            print("       " + x)
        mal = mal or bool(males)
    return 1 if mal else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1] if len(sys.argv) > 1 else os.path.dirname(os.path.dirname(os.path.abspath(__file__)))))
