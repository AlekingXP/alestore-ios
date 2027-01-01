#!/usr/bin/env python3
"""Saca los textos de las pantallas de la app y falla si a alguno le falta español.

En esta app la clave de cada texto es la frase en inglés, y su español está en AltStore/Resources/es.lproj/Localizable.strings. Hay tres formas de que una
frase salga en inglés sin que nadie se entere, y se buscan las tres:
  - la frase no está en el archivo de español;
  - va como String y no como clave (`errorMessage = "…"`, `Text(x ? "…" : nombre)`, `NSLocalizedString("… \\(nombre)")`): no se traduce aunque esté;
  - está, pero con otro hueco (`%@` donde el código pone un número): el iPhone no la encuentra.
Y una cuarta, que no es una frase sino un enum: `Text(modo.rawValue)` enseña su valor en inglés. Tiene que ser `Text(LocalizedStringKey(modo.rawValue))`, con cada valor en el archivo de español.
Además mira el archivo de español: claves repetidas, huecos que no cuadran con los de su frase y rayas largas.

Uso: textos.py            las carpetas de LISTAS tienen que estar enteras. Dice también lo que queda pendiente (PENDIENTES) y cuánto falta donde casi todo es del registro (DE_REGISTRO)
     textos.py --todo     enseña además, frase por frase, lo que falta en DE_REGISTRO, sin fallar por ello
     textos.py --sueltos  enseña también lo que se dejó pasar, con su razón
"""
import collections
import os
import re
import sys

RAIZ = os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), "../.."))
ESPANOL = "AltStore/Resources/es.lproj/Localizable.strings"
# El widget es otro programa: lleva su propio archivo de español y no ve el de la app.
APARTE = {"AltWidget": "AltWidget/es.lproj/Localizable.strings"}

# Lo que ya tiene que estar entero en español.
LISTAS = ["AltStore", "SideStore", "Shared", "AltWidget"]
# Menos esto, donde casi todo son mensajes del registro y detalles técnicos que no son para una persona: solo se cuenta lo que falta (con --todo sale frase por frase).
DE_REGISTRO = ["SideStore/Core", "AltStore/Managing Apps"]
SI_ESTA = ["SideStore/Core/Operations/Errors/OperationError.swift"]
# Solo en español: lo que cuentan sale del contrato de los dos motores, que no está en otro idioma.
SOLO_ESPANOL = ["SideStore/Views/Firma", "Shared/Respaldo/Respaldo.swift"]

# Con quién se llama, y qué argumento suyo es una clave que se traduce. "" es el primero, sin nombre.
CLAVES = {
    "Text": {""}, "Label": {""}, "Button": {""}, "Toggle": {""}, "TextField": {"", "prompt"}, "SecureField": {""}, "Picker": {""}, "Section": {""}, "NavigationLink": {""}, "Menu": {""},
    "ProgressView": {""}, "Link": {""}, "ColorPicker": {""}, "DisclosureGroup": {""}, "Stepper": {""}, "DatePicker": {""}, "NSLocalizedString": {""}, "LocalizedStringKey": {""},
    "navigationTitle": {""}, "navigationBarTitle": {""}, "alert": {""}, "confirmationDialog": {""}, "searchable": {"prompt"}, "accessibilityLabel": {""}, "accessibilityValue": {""}, "accessibilityHint": {""},
    "String": {"localized"}, "AttributedString": {"localized"}, "IntentDescription": {""}, "Summary": {""}, "Parameter": {"title", "description"}, "AppShortcut": {"shortTitle"}, "DisplayRepresentation": {"title"}, "result": {"dialog"},
    "configurationDisplayName": {""}, "description": {""},
}
TIPOS_CLAVE = ("LocalizedStringKey", "LocalizedStringResource", "TypeDisplayRepresentation")
# Lo que nunca llega a una pantalla: registros, nombres de iconos y de archivos, claves de ajustes, comparaciones de texto.
NO_SE_VEN = set("""debugLog verboseLog print NSLog log fatalError precondition preconditionFailure assert assertionFailure Name Selector NSPredicate NSSortDescriptor Image UIImage UTType UTTypeReference
    appendingPathComponent appendingPathExtension hasPrefix hasSuffix contains range replacingOccurrences components split joined firstIndex index Regex NSRegularExpression string bool integer object data
    set removeObject value setValue register dequeueReusableCell instantiateViewController performSegue URL Bundle Color UIColor removingPercentEncoding trimmingCharacters CharacterSet folding
    addingTimeInterval Logger OSLog DispatchQueue signpost withIdentifier TemporaryFile namedColor invalidParameters logDetails logErrorToStderr ELOG disableGroup UIStoryboard UISceneConfiguration DataCache NSFetchRequest systemLocalizedString dropFirst getData""".split())
NO_SE_VEN_ETIQUETAS = set("""systemName systemImage image icon named forKey forKeys identifier withIdentifier key domain separator with withReuseIdentifier keyPath ofType forResource withExtension comment category subsystem
    of options label qos specifier table tableName rawValue extension fileExtension mimeType dateFormat id file function headerKey verbatim debugDescription entityName forEntityName""".split())
# Un identificador, una ruta, un dominio o una sola palabra en minúsculas: no es una frase para una persona.
# En una clave, una palabra en mayúsculas es un título de sección: ahí sí cuenta.
NO_ES_FRASE = re.compile(r"^(?:[a-z]{2}_[A-Z]{2}|[a-z0-9_.\-/:%?&=+*#@\\]+|(?P<titulo>[A-Z0-9_\-.]+)|[a-z]+(?:[A-Z][a-z0-9]*)+|[A-Z][a-z0-9]+(?:[A-Z][A-Za-z0-9]*)+|[A-Z]{2,}[a-z]\w*|\W+|https?://\S+|-----BEGIN .*|\s*-----END .*|[\w\0]+(?:\.[\w\0]+)+|(?:yyyy|HH)[-_yMdHhmsSZ:.'T ]*|\S+\.(?:plist|xml|p12|cer|mobileprovision|ipa|json|txt|zip|conf|appex|app|framework|dylib))$", re.S)
# Nombres de verdad: se escriben igual en español.
NOMBRES = {"Wi-Fi", "Ethernet", "IPv4 & IPv6", "iOS 16", "iOS 17"}
HUECO = re.compile(r"%(?:\d+\$)?[-+ 0#]*\d*(?:\.\d+)?(?:ll|l|h|q|z)?[@dDuUxXoOfFeEgGcCsSpaA]")
INGLES = re.compile(r"\b(?:the|and|with|your|you|this|that|from|not|for|are|was|were|will|can|cannot|failed|signing|signed|app's|apps? (?:is|was|are)|report|tap|install(?:ed)?|kept|group name|unknown|error)\b", re.I)

# Lo que el guion no puede ver que está bien, por el nombre del archivo y la frase, con su porqué.
PERDONADOS = {
    ("ErrorProcessing.swift", "\0 \0 (ACCOUNT-001)"): "los dos huecos son textos del contrato",
    ("DevicesListView.swift", "Apple TV"): "el nombre que se le pone al aparato: es su marca",
    ("CodeResourcesViewer.swift", "2 (SHA-256)"): "un número y el nombre de la huella",
    ("CodeResourcesViewer.swift", "1 (SHA-1)"): "un número y el nombre de la huella",
    ("PipelineHandler.swift", "RemoveAppExtensionsOperation: unable to present dialog, view context not available."): "el detalle técnico de invalidParameters: el aviso que lo envuelve sí está en español",
    ("PipelineHandler.swift", "\nDid you move to different screen or background after starting the operation?"): "sigue al anterior",
    ("EntitlementsCustomizationCoreView.swift", "Text(entitlement.rawValue"): "la clave del permiso (com.apple…), debajo de su nombre",
    ("AppIDDetailView.swift", "Text(feature.rawValue"): "la clave de la capacidad en el portal, debajo de su nombre",
    ("HealthCheckView.swift", "Text(iface.type.rawValue"): "el nombre de la red, como Wi-Fi o VPN: lo pone minimuxer",
    ("HealthCheckViewModel.swift", "Remote Pairing"): "HealthCheckView lo enseña con LocalizedStringKey, y aquí se compara",
    ("HealthCheckViewModel.swift", "Lockdown"): "como el de arriba",
    ("HealthCheckViewModel.swift", "Unknown"): "como el de arriba",
    ("DeveloperOptionsView.swift", "WidgetLogs/\0"): "una ruta",
    ("Bundle+AltStore.swift", "(\\.[A-Z0-9]{10})?(\\.AltWidget)?\\z"): "un patrón",
    ("GruposDeRespaldo.swift", "App"): "el nombre de una carpeta del respaldo",
    ("AppSnapshot.swift", "Delta"): "una app de muestra para las vistas previas",
    ("AppSnapshot.swift", "Clip"): "como la de arriba",
    ("ActiveAppsWidget.swift", "ActiveApps - \0"): "el identificador del widget",
    ("MergePolicy.swift", "Unknown"): "va en un assert",
    ("StoreApp.swift", "Side Team"): "el nombre de quien la hizo",
    ("StoreApp.swift", "AppIcon76x76@2x~ipad"): "un archivo",
    ("StoreApp.swift", "AppIcon60x60@2x"): "un archivo",
    ("InstalledApp.swift", "io.sidestore.Installed."): "el principio de un identificador",
    ("BaseEntity.swift", "$date"): "una clave del JSON",
    ("CellContentDataSource.swift", "Cell"): "el identificador de la celda",
    ("StoreApp11To17MigrationPolicy.swift", "\0To\0"): "el nombre de un paso de la migración",
    ("ALTAppPermissions.swift", "Calendars"): "la clave del permiso: su nombre sale de localizedName",
    ("ALTAppPermissions.swift", "Camera"): "como el de arriba",
    ("ALTAppPermissions.swift", "Microphone"): "como el de arriba",
    ("AppConstants.swift", "http://\0.\0.local:8080"): "una dirección",
    ("ExportPairingFileHandler.swift", "://pairingFile?data=$(BASE64_PAIRING)"): "el enlace con que se contesta",
    ("NSAttributedString+Markdown.swift", "^[A-Z0-9a-z._%+-]+@[A-Za-z0-9.-]+\\.[A-Za-z]{2,64}$"): "un patrón",
    ("NSAttributedString+Markdown.swift", "^[A-Za-z0-9.-]+\\.[A-Za-z]{2,64}$"): "un patrón",
    ("CoreDataHelper.swift", "\0.AltStoreCore"): "un identificador",
    ("OperationsLoggingControl.swift", "Step_\0"): "el nombre del ajuste",
    ("Keychain.swift", "importedCert_"): "una clave del llavero",
    ("Keychain.swift", "certMetadata_"): "una clave del llavero",
    ("Keychain.swift", "sellosDeRespaldo_"): "una clave del llavero",
    ("AltAppIconsViewController.swift", "Original"): "se compara con el de AltIcons.plist: se enseña con NSLocalizedString",
    ("AnisetteServerList.swift", "Server list fetch timed out after 5 seconds."): "no se enseña: se mira que es .timedOut y sale otra frase",
    ("SettingsViewController.swift", "iOS \0 (\0)"): "el nombre del sistema y su número",
    ("FileOutputStream.swift", "Within 10-second cooldown window"): "error del propio registro: nadie lo enseña",
    ("FileOutputStream.swift", "Failed to recreate file handle via provider"): "como el de arriba",
    ("AppPermissionProtocol.swift", "Allows Delta to use images from your Photo Library as game artwork."): "solo lo usan las vistas previas de Xcode",
    ("CertificateExporter.swift", "PRIVATE KEY"): "va en la cabecera del archivo PEM",
    ("CertificatesViewModel.swift", "Certificates"): "es la señal del grupo único: CertGroupHeaderView pone su propio título",
    ("CertificatesView.swift", "AleStore - \0"): "el nombre que se propone: el de la app y el del aparato",
    ("BonjourDiscoveryView.swift", "ssh \0 -p \0"): "la orden que se copia",
    ("SideJITServerConfigView.swift", "Invalid URL"): "el motivo de .disconnected no se enseña: sale «No contesta»",
    ("SideJITServerConfigView.swift", "<binary data>"): "ocupa el sitio de la respuesta cruda del servidor",
}
# Funciones y propiedades enteras cuyo texto no llega a una persona o es para quien desarrolla, por el archivo y su nombre.
TECNICAS = {
    ("MachOResourceViewer.swift", "generateDumpText"): "el informe del ejecutable, como el de otool: se copia o se manda a quien lo sabe leer",
    ("PipelineHandler.swift", "requestBackgroundSuspension"): "no la llama nadie: en InstallAppOperation está comentada",
    ("WirelessPairViewModel.swift", "typeBadge"): "no la enseña nadie",
    ("StorageExplorerViewModel.swift", "id"): "distingue un aviso de otro, no se enseña",
    ("AppDelegate.swift", "setupCrashHandler"): "va al registro cuando la app se cae",
    ("WidgetLogManager.swift", "rotateLog"): "la cabecera del archivo de registro",
    ("AltWidgetLogging.swift", "logToFile"): "la cabecera del archivo de registro",
    ("ConsoleLog.swift", "createLogFileHandle"): "la cabecera del archivo de registro",
    ("PairingFileManagementViewModel.swift", "id"): "distingue un aviso de otro, no se enseña",
    ("BonjourDiscoveryViewModel.swift", "copyAllResolvedInfo"): "no la llama nadie: lo que se copia sale de copyAsJSON",
    ("BonjourDiscoveryViewModel.swift", "logDetails"): "va al registro",
    ("BonjourDiscoveryViewModel.swift", "decodeDeviceModel"): "modelos de Apple: son nombres propios",
    ("BonjourDiscoveryViewModel.swift", "dnsSDRawRecords"): "los registros DNS tal como los escribe el protocolo",
}
# Listas de frases que la pantalla enseña después con LocalizedStringKey: cada una tiene que estar en el archivo de español.
LISTAS_DE_CLAVES = {("OperationsLoggingControlView.swift", "pipelineStepToggles"), ("OperationsLoggingControlView.swift", "standaloneStepToggles")}
# Falta su español y aquí no se puede poner: no hace fallar, pero se dice siempre, con su razón. Cuando se pueda, se arregla y se quita.
PENDIENTES = {}
# Las frases de Siri van en su propio archivo, con el nombre de la app como ${applicationName}.
SIRI = ("AltStore/Intents/App Intents/AppShortcuts.swift", "AltStore/Resources/es.lproj/AppShortcuts.strings")

Texto = collections.namedtuple("Texto", "archivo linea clave huecos clase donde")


# --- Leer Swift: lo justo para saber qué frase va en qué argumento ---

def cadena(s, i):
    """La cadena que empieza en s[i]. Devuelve su valor (cada `\\(…)` es \\0), lo que hay en cada hueco y dónde acaba."""
    aros = 0
    while s[i] == "#":
        aros, i = aros + 1, i + 1
    cierra = ('"""' if s.startswith('"""', i) else '"')
    i += len(cierra)
    fin, escape = cierra + "#" * aros, "\\" + "#" * aros
    sale, huecos = [], []
    while i < len(s) and not s.startswith(fin, i):
        if s.startswith(escape, i):
            j = i + len(escape)
            c = s[j]
            if c == "(":
                k = salta(s, j)
                huecos.append(s[j + 1:k - 1].strip())
                sale.append("\0")
                i = k
                continue
            if c == "u":
                k = s.index("}", j)
                sale.append(chr(int(s[j + 2:k], 16)))
                i = k + 1
                continue
            # en una de tres comillas, la barra al final del renglón lo une con el siguiente
            sale.append("" if c == "\n" else {"n": "\1", "t": "\t", "r": "\r", "0": "", '"': '"', "'": "'", "\\": "\\"}.get(c, c))
            i = j + 1
            continue
        sale.append(s[i])
        i += 1
    texto = "".join(sale)
    if cierra == '"""':
        # sobran el primer salto, el último y el margen que marca el renglón del cierre
        cuerpo, _, margen = texto[1:].rpartition("\n")
        texto = "\n".join(r.removeprefix(margen) for r in cuerpo.split("\n"))
    return texto.replace("\1", "\n"), huecos, i + len(fin)


def salta(s, i):
    """Desde un paréntesis que abre hasta después del que lo cierra, sin contar los que van dentro de cadenas o comentarios."""
    hondo = 0
    while i < len(s):
        if s[i] == '"' or re.match(r'#+"', s[i:i + 8]):
            i = cadena(s, i)[2]
            continue
        hondo += {"(": 1, "[": 1, "{": 1, ")": -1, "]": -1, "}": -1}.get(s[i], 0)
        i += 1
        if hondo == 0:
            return i
    return i


Trozo = collections.namedtuple("Trozo", "tipo valor huecos linea")
PIEZA = re.compile(r"[A-Za-z_À-ɏ$][\w$À-ɏ]*|\d[\w.]*|\?\?|==|!=|~=|->|\.\.<|\.\.\.|&&|\|\||[^\s\w]")


def trozos(s):
    i, linea, sale = 0, 1, []
    while i < len(s):
        c = s[i]
        if c == "\n":
            linea, i = linea + 1, i + 1
        elif c.isspace():
            i += 1
        elif s.startswith("//", i):
            j = s.find("\n", i)
            i = len(s) if j < 0 else j
        elif s.startswith("/*", i):
            hondo, j = 1, i + 2
            while j < len(s) and hondo:
                if s.startswith("/*", j): hondo, j = hondo + 1, j + 2
                elif s.startswith("*/", j): hondo, j = hondo - 1, j + 2
                else: j += 1
            linea, i = linea + s.count("\n", i, j), j
        elif c == '"' or (c == "#" and re.match(r'#+"', s[i:i + 8])):
            valor, huecos, j = cadena(s, i)
            sale.append(Trozo("cadena", valor, huecos, linea))
            linea, i = linea + s.count("\n", i, j), j
        else:
            m = PIEZA.match(s, i)
            # el ? de `x?.y` y el de `a ? b : c` son cosas distintas
            suelto = c == "?" and m.group() == "?" and s[i - 1].isspace()
            sale.append(Trozo("cond" if suelto else "pieza", m.group(), [], linea))
            i = m.end()
    return sale


def propias(fuentes):
    """Las vistas y funciones de la app que reciben una clave: `let titulo: LocalizedStringKey` en una vista, o `_ titulo: LocalizedStringKey` en una función."""
    salen = {}
    for s in fuentes:
        for m in re.finditer(r"\bstruct (\w+)[^{]*\{", s):
            cuerpo = s[m.end():salta(s, m.end() - 1)]
            for x in re.findall(r"(?m)^\s*(?:let|var) (\w+): LocalizedStringKey", cuerpo): salen.setdefault(m.group(1), set()).add(x)
        for m in re.finditer(r"\bfunc (\w+)(?:<[^>]*>)?\(", s):
            for fuera, _ in re.findall(r"(\w+)( \w+)?: LocalizedStringKey", s[m.end():salta(s, m.end() - 1)]): salen.setdefault(m.group(1), set()).add("" if fuera == "_" else fuera)
    return salen


def textos(archivo, s, claves):
    """Cada cadena del archivo, con lo que es: `clave` (se traduce), `suelto` (es una frase y no se traduce) o `nada`."""
    T = trozos(s)
    pila, sale = [], []
    for i, t in enumerate(T):
        antes = T[i - 1] if i else None
        if t.tipo == "pieza" and t.valor in "([{":
            quien = ""
            if t.valor == "(" and antes and antes.tipo == "pieza" and re.match(r"\w", antes.valor): quien = antes.valor
            pila.append([t.valor, quien, "", 0, i + 1])
        elif t.tipo == "pieza" and t.valor in ")]}" and pila:
            pila.pop()
        elif t.tipo == "pieza" and t.valor == "," and pila:
            pila[-1][2:] = ["", pila[-1][3] + 1, i + 1]
        elif t.tipo == "pieza" and t.valor == ":" and pila and pila[-1][0] == "(" and i - 1 == pila[-1][4] and antes.tipo == "pieza":
            pila[-1][2] = antes.valor
        if t.tipo != "cadena": continue
        clase, donde = clasifica(T, i, pila, claves)
        sale.append(Texto(archivo, t.linea, t.valor, t.huecos, clase, donde))
    return sale


def frase(x, clave=False):
    y = HUECO.sub(" ", x.replace("\0", " ")).strip()
    if not re.search(r"[A-Za-zÀ-ɏ]{2}", y): return False
    m = NO_ES_FRASE.match(y)
    if y in NOMBRES: return False
    # «3 items»: una palabra detrás de un hueco también es para una persona
    if not m or re.search(r"\0 [a-z]{4,}$", x): return True
    return clave and bool(m.group("titulo")) and len(y) > 3


def rangos(archivo, s):
    """Los renglones de las funciones de TECNICAS que están en este archivo, y los de las vistas previas de Xcode, que no van en la app."""
    for m in re.finditer(r"\bstruct \w+\s*:\s*PreviewProvider\b[^{]*\{|#Preview\b[^{]*\{", s): yield s.count("\n", 0, m.start()) + 1, s.count("\n", 0, salta(s, m.end() - 1)) + 1, "vista previa de Xcode"
    for (a, quien), porque in TECNICAS.items():
        if a != os.path.basename(archivo): continue
        for m in re.finditer(rf"\b(?:func {quien}\b[^{{]*|var {quien}\b[^{{=]*)\{{", s): yield s.count("\n", 0, m.start()) + 1, s.count("\n", 0, salta(s, m.end() - 1)) + 1, porque


def en_listas(archivo, s, textos):
    """Las frases de LISTAS_DE_CLAVES son claves, aunque en el código vayan como String."""
    for a, nombre in LISTAS_DE_CLAVES:
        m = a == os.path.basename(archivo) and re.search(rf"\blet {nombre}\b[^=]*=\s*\[", s)
        if not m: continue
        desde, hasta = s.count("\n", 0, m.start()) + 1, s.count("\n", 0, salta(s, m.end() - 1)) + 1
        textos = [t._replace(clase="clave") if desde <= t.linea <= hasta and t.clase == "suelto" else t for t in textos]
    return textos


def de_enums(archivo, s):
    """Los valores de un enum que llegan a la pantalla: los que se enseñan sin traducir, y las claves de los que sí."""
    salen = [Texto(archivo, s.count("\n", 0, m.start()) + 1, m.group(0), [], "suelto", "enseña el valor de un enum tal como está") for m in re.finditer(r"\b(?:Text|Label)\([\w.]+\.rawValue\b", s)]
    if re.search(r"LocalizedStringKey\([\w.]+\.rawValue\)", s):
        for m in re.finditer(r"\benum \w+\s*:\s*String\b[^{]*\{", s):
            cuerpo, desde = s[m.end():salta(s, m.end() - 1)], s.count("\n", 0, m.end()) + 1
            for x in re.finditer(r'\bcase \w+\s*=\s*"([^"]*)"', cuerpo): salen.append(Texto(archivo, desde + cuerpo.count("\n", 0, x.start()), x.group(1), [], "clave", "valor de un enum"))
    return salen


def clasifica(T, i, pila, claves):
    t, antes, despues = T[i], T[i - 1] if i else None, T[i + 1] if i + 1 < len(T) else None
    v = lambda x: x.valor if x and x.tipo != "cadena" else ""
    # una comparación, el valor de un caso, la clave de un diccionario
    if v(antes) in ("==", "!=", "~=", "case", "#selector", "@available") or v(despues) in ("==", "!="): return "nada", "se compara"
    if v(antes) == "=" and i > 2 and v(T[i - 3]) == "case": return "nada", "valor de un caso"
    if pila and pila[-1][0] == "[" and v(despues) == ":": return "nada", "clave de un diccionario"
    if v(despues) == "." and i + 2 < len(T) and v(T[i + 2]) == "contains": return "nada", "los caracteres que se dejan escribir"
    # el argumento donde está, aunque vaya dentro de una lista o de un paréntesis suelto
    for abre, quien, etiqueta, cual, desde in reversed(pila):
        if abre == "{": break
        if etiqueta in NO_SE_VEN_ETIQUETAS: return "nada", etiqueta
        if abre == "[" or not quien: continue
        nombre = etiqueta if etiqueta else ("" if cual == 0 else None)
        if quien in claves and nombre in claves[quien]:
            # aquí el hueco se rellena antes de buscar la clave: el iPhone busca la frase ya con el valor y no está
            if quien == "NSLocalizedString" and t.huecos: return "suelto", "NSLocalizedString con un valor dentro: va String(format:)"
            return ("clave", quien) if literal(T, desde, i) else ("suelto" if frase(t.valor) else "nada", f"{quien}: mezclada con un valor, deja de ser una clave")
        if quien in NO_SE_VEN: return "nada", quien
        return ("suelto" if frase(t.valor) else "nada"), f"{quien}({etiqueta + ':' if etiqueta else ''}…)"
    # `let titulo: LocalizedStringKey = …`, o lo que devuelve algo de ese tipo
    if tipo_de(T, i) in TIPOS_CLAVE: return "clave", "LocalizedStringKey"
    return ("suelto" if frase(t.valor) else "nada"), "suelta"


def literal(T, desde, i):
    """¿El argumento es solo esta frase, o frases elegidas con `? :`? Con un valor en medio, Swift la trata como un String cualquiera."""
    hondo, ramas, j = 0, [[]], desde
    while j < len(T):
        x = T[j]
        if x.tipo == "pieza":
            if x.valor in "([{": hondo += 1
            elif x.valor in ")]}":
                if hondo == 0: break
                hondo -= 1
            elif hondo == 0 and x.valor == ",": break
        if hondo == 0 and x.tipo == "pieza" and x.valor in ("+", "??"): return False
        if hondo == 0 and x.tipo == "cond": ramas = [r for r in ramas[:-1]] + [[]]  # lo de antes del ? es la condición
        elif hondo == 0 and x.tipo == "pieza" and x.valor == ":" and len(ramas[-1]) > 0 and j - 1 != desde: ramas.append([])
        else: ramas[-1].append(x)
        j += 1
    # `a ? "…" : (b ? "…" : "…")`: lo del paréntesis se mira igual
    dentro = [r for r in ramas if len(ramas) > 1 and len(r) > 2 and r[0].valor == "(" and r[-1].valor == ")"]
    if not all(literal(r[1:-1], 0, i) for r in dentro): return False
    ramas = [r for r in ramas if r not in dentro]
    # `x ? "…" : nil`: cuando no hay frase no hay nada que traducir
    return all(len(r) == 1 and (r[0].tipo == "cadena" or r[0].valor == "nil") for r in ramas if r and not (len(ramas) == 1 and etiqueta_sola(r)))


def etiqueta_sola(r):
    # `prompt: "…"`: la etiqueta y los dos puntos van delante de la frase
    return len(r) == 3 and r[1].valor == ":" and r[2].tipo == "cadena" or (len(r) == 1 and r[0].tipo == "cadena")


def tipo_de(T, i):
    """El tipo escrito de lo que se está asignando o devolviendo, si está cerca."""
    hondo = 0
    for j in range(i - 1, max(-1, i - 400), -1):
        x = T[j]
        if x.tipo != "pieza": continue
        if x.valor in ")]}": hondo += 1
        elif x.valor in "([":
            hondo -= 1
        elif x.valor == "{":
            hondo -= 1
            if hondo < 0:
                # `var x: Tipo {` o `func x() -> Tipo {`
                if T[j - 1].valor in TIPOS_CLAVE and T[j - 2].valor in (":", "->"): return T[j - 1].valor
                if T[j - 1].valor not in ("else",) and any(T[k].valor in ("func", "var", "let") for k in range(max(0, j - 14), j)) and T[j - 2].valor in (":", "->"): return T[j - 1].valor
                hondo = 0
        elif hondo == 0 and x.valor == "=" and T[j - 2].valor == ":" and T[j - 1].tipo == "pieza": return T[j - 1].valor
    return ""


# --- El archivo de español ---

def lee_espanol(ruta, nombre):
    s = open(ruta, encoding="utf-8").read()
    limpio = re.sub(r"/\*.*?\*/", lambda m: "\n" * m.group().count("\n"), s, flags=re.S)
    pares, fallas, i = [], [], 0
    linea = re.compile(r'\s*"((?:[^"\\]|\\.)*)"\s*=\s*"((?:[^"\\]|\\.)*)"\s*;')
    while limpio[i:].strip():
        m = linea.match(limpio, i)
        n = limpio.count("\n", 0, i) + 1
        if not m:
            fallas.append(f"{nombre}:{n}: no se entiende")
            i = (limpio.find("\n", i + 1) + 1) or len(limpio)
            continue
        quita = lambda x: re.sub(r"\\(U[0-9a-fA-F]{4}|.)", lambda e: chr(int(e.group(1)[1:], 16)) if len(e.group(1)) == 5 else {"n": "\n", "t": "\t", "r": "\r"}.get(e.group(1), e.group(1)), x, flags=re.S)
        pares.append((quita(m.group(1)), quita(m.group(2)), limpio.count("\n", 0, m.start(1)) + 1))
        i = m.end()
    return pares, fallas


def huecos(x):
    """Los huecos de una frase, en orden y sin su número: `%1$@` es el mismo hueco que `%@`."""
    con = [(int(m.group(1) or 0), re.sub(r"\d+\$", "", m.group())) for m in re.finditer(r"%(?:(\d+)\$)?[-+ 0#]*\d*(?:\.\d+)?(?:ll|l|h|q|z)?[@dDuUxXoOfFeEgGcCsSpaA]", x.replace("%%", ""))]
    return [y for _, y in sorted(con, key=lambda p: p[0])]


def busca(t, porforma, claves_es):
    """¿Tiene español esta clave? Con huecos, además, que el del archivo sea del tipo que pone el código."""
    if not t.huecos: return t.clave in claves_es, ""
    forma = t.clave
    candidatas = porforma.get(HUECO.sub("\0", forma), [])
    if not candidatas: return False, ""
    esperan = [cuenta(h) for h in t.huecos]
    for c in candidatas:
        tiene = [("n" if h[-1] in "dDuUxX" else "f" if h[-1] in "fFeEgG" else "t") for h in re.findall(HUECO, c)]
        if len(tiene) == len(esperan) and all(e is None or e == h for e, h in zip(esperan, tiene)): return True, ""
    return False, f"está con otros huecos: {candidatas[0]!r}"


def cuenta(h):
    """Un número si lo que va en el hueco es una cuenta; texto si se ve que lo es; nada si no se sabe."""
    if re.search(r"(?:\.count|Count)\)?$", h) or re.fullmatch(r"\d+", h): return "n"
    if re.search(r'^String\(|^"|\.(?:name|description|localizedDescription|identifier|bundleIdentifier|title|displayName)$|joined\(|formatted\(', h): return "t"
    return None


# --- Lo que se corre ---

def archivos(rutas):
    for r in rutas:
        r = os.path.join(RAIZ, r)
        if os.path.isfile(r): yield r
        for d, _, fs in sorted(os.walk(r)):
            for f in sorted(fs):
                if f.endswith(".swift"): yield os.path.join(d, f)


def revisa_espanol(ruta):
    """Las claves de un archivo de español, con el renglón de cada una, y lo que tenga mal."""
    pares, fallas = lee_espanol(os.path.join(RAIZ, ruta), ruta)
    vistos = {}
    for clave, valor, n in pares:
        if clave in vistos: fallas.append(f"{ruta}:{n}: «{clave[:60]}» ya estaba en la línea {vistos[clave]}")
        vistos[clave] = n
        if sorted(huecos(clave)) != sorted(huecos(valor)): fallas.append(f"{ruta}:{n}: los huecos no son los de su frase: {clave[:60]!r}")
        elif huecos(clave) != huecos(valor) and "$" not in valor: fallas.append(f"{ruta}:{n}: los huecos cambian de orden y no van numerados: {clave[:60]!r}")
        if "—" in valor: fallas.append(f"{ruta}:{n}: lleva una raya larga")
        if not valor.strip() and clave.strip(): fallas.append(f"{ruta}:{n}: está vacía")
    porforma = collections.defaultdict(list)
    for clave in vistos: porforma[HUECO.sub("\0", clave)].append(clave)
    return vistos, porforma, fallas


def main():
    todo, sueltos = "--todo" in sys.argv, "--sueltos" in sys.argv
    leer = lambda p: open(p, encoding="utf-8").read()
    de = lambda p: os.path.relpath(p, RAIZ)
    vistos, porforma, fallas = revisa_espanol(ESPANOL)
    aparte = {c: revisa_espanol(r) for c, r in APARTE.items()}
    for _, _, f in aparte.values(): fallas += f

    frases = {x.replace("\\(.applicationName)", "${applicationName}") for x in re.findall(r'"([^"\n]*\\\(\.applicationName\)[^"\n]*)"', leer(os.path.join(RAIZ, SIRI[0])))}
    siri, _, f = revisa_espanol(SIRI[1])
    fallas += f + [f"{SIRI[1]}: falta «{x}»" for x in sorted(frases - set(siri))] + [f"{SIRI[1]}:{siri[x]}: «{x}» ya no está en el código" for x in sorted(set(siri) - frases)]
    pares = lee_espanol(os.path.join(RAIZ, SIRI[1]), SIRI[1])[0]
    fallas += [f"{SIRI[1]}:{n}: sin ${{applicationName}} Apple no acepta la frase" for _, v, n in pares if v.count("${applicationName}") != 1]

    faltan = [r for r in LISTAS + DE_REGISTRO + SI_ESTA + SOLO_ESPANOL if not os.path.exists(os.path.join(RAIZ, r))]
    fallas += [f"no está {r}: corrige la lista de textos.py" for r in faltan]

    toda = [p for p in archivos(LISTAS) if "/Tests/" not in p]
    fuentes = {p: leer(p) for p in toda}
    claves = {k: set(v) for k, v in CLAVES.items()}
    for k, v in propias(fuentes.values()).items(): claves.setdefault(k, set()).update(v)

    solas = set(archivos(SOLO_ESPANOL))
    mias = set(archivos(LISTAS)) - set(archivos(DE_REGISTRO)) - solas | set(archivos(SI_ESTA))
    cuentas, resto, dejados, ajenos = collections.Counter(), collections.defaultdict(collections.Counter), [], []
    for p in toda:
        tecnicos = list(rangos(p, fuentes[p]))
        for t in en_listas(de(p), fuentes[p], textos(de(p), fuentes[p], claves)) + de_enums(de(p), fuentes[p]):
            sitio = f"{t.archivo}:{t.linea}"
            if p in solas:
                if t.clase != "nada" and frase(t.clave):
                    cuentas["solo en español"] += 1
                    if t.clave in vistos or INGLES.search(t.clave.replace("\0", " ")): fallas.append(f"{sitio}: esta pantalla va solo en español: {t.clave!r}")
                continue
            if t.clase == "nada" or not frase(t.clave, t.clase == "clave"): continue
            if de(p) == SIRI[0] and t.clave.replace("\0", "${applicationName}") in siri:
                cuentas["en español"] += 1
                continue
            porque = next((x for a, b, x in tecnicos if a <= t.linea <= b), None)
            if porque:
                dejados.append(f"{sitio}: {t.clave!r}: {porque}")
                continue
            if (os.path.basename(p), t.clave) in PERDONADOS:
                dejados.append(f"{sitio}: {t.clave!r}: {PERDONADOS[(os.path.basename(p), t.clave)]}")
                continue
            esta, porque = busca(t, *aparte.get(t.archivo.split("/")[0], (vistos, porforma))[1::-1]) if t.clase == "clave" else (False, "")
            que = "en español" if esta else "sin español" if t.clase == "clave" else "que no se traducen"
            if p not in mias:
                carpeta = next(x for x in DE_REGISTRO if de(p).startswith(x))
                resto[carpeta][que] += 1
                if que == "sin español": fallas.append(f"{sitio}: falta su español: {t.clave.replace(chr(0), '…')!r}")
                if todo and not esta: ajenos.append(f"{sitio}: {que}: {t.clave.strip()!r}".replace("\\x00", "…"))
                continue
            cuentas[que] += 1
            if not esta and any(x in t.clave for x in PENDIENTES.get(os.path.basename(p), ("", []))[1]):
                ajenos.append(f"{sitio}: {t.clave.strip()!r}: {PENDIENTES[os.path.basename(p)][0]}".replace("\\x00", "…"))
                continue
            if esta: continue
            fallas.append(f"{sitio}: {'falta su español' if t.clase == 'clave' else 'no se traduce (' + t.donde + ')'}: {t.clave.replace(chr(0), '…')!r}" + (f" ({porque})" if porque else ""))

    if sueltos: print("\n".join(dejados))
    print("\n".join(fallas))
    if ajenos: print("Pendiente:\n  " + "\n  ".join(ajenos))
    junta = lambda c: ", ".join(f"{v} {k}" for k, v in sorted(c.items())) or "ningún texto"
    for carpeta in DE_REGISTRO: print(f"{carpeta}, donde casi todo es del registro: {junta(resto[carpeta])}".replace("que no se traducen", "sin pasar por el traductor"))
    print(junta(cuentas))
    print(f"{len(fallas)} por arreglar" if fallas else "Todo en español, menos lo que se dice arriba" if ajenos or resto else "Todo en español")
    return 1 if fallas else 0


if __name__ == "__main__": sys.exit(main())
