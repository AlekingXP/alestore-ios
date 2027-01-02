#!/usr/bin/env python3
"""Busca llaves, claves, emparejamientos y perfiles en lo que se va a entregar: un IPA, un ZIP, una carpeta o lo que lleva un repositorio.

    buscar_secretos.py AleStore.ipa entrega.zip carpeta
    buscar_secretos.py --git .               lo que git tiene apuntado, sin los submódulos, que son repositorios públicos de otros
    buscar_secretos.py --firmada App.ipa     una app ya firmada: su perfil tiene que ir dentro

Mira el contenido y el nombre, y abre los paquetes que haya dentro de otros. Nunca escribe lo que encuentra: solo dónde está y qué es.
Lo aprobado va en `secretos_permitidos.txt`, al lado de este guion, por su SHA-256. Si cambia un byte hay que volver a aprobarlo.
Sale con 0 si está limpio, con 1 si encontró algo y con 2 si algo no se pudo mirar. Solo necesita Python 3.8 y, para --git, git.
"""
import argparse, base64, bz2, gzip, hashlib, io, lzma, os, plistlib, re, shutil, subprocess, sys, tarfile, tempfile, zipfile, zlib
from urllib.parse import unquote_to_bytes

HONDO = 8        # paquetes dentro de paquetes
GRANDE = 4 << 30  # bytes de un archivo ya abierto

NOMBRES = re.compile(r"""(?ix)
      \.(p12|pfx|p8|key|pem|ppk|jks|bks|keystore|kdbx|keychain|keychain-db|sideconf|mobileprovision|provisionprofile|mobiledevicepairing|mobiledevicepair)$
    | ^\.env(\.(?!(example|sample|template|ejemplo|plantilla)$)[^/]+)?$ | ^\.(netrc|pgpass|htpasswd)$ | ^id_(rsa|dsa|ecdsa|ed25519)$
    | ^llave-(cofre|firma|ficha)\b | ^ALTCertificate\. | ^PairingFile_.*\.plist$ | _rp\.plist$ | ^(credentials|service[-_]?account[^/]*)\.json$""")
PUBLICO = re.compile(rb"-----BEGIN (?:TRUSTED |X509 )?(?:CERTIFICATE|PUBLIC KEY|RSA PUBLIC KEY)-----")
SU_PERFIL = re.compile(r"\.(app|appex)/(Contents/)?embedded\.(mobileprovision|provisionprofile)$")
# comprimidos que Python abre solo, y otros que no: de esos hay que decir que no se miraron
COMPRIMIDOS = {b"\x1f\x8b": (gzip.open, r"\.t?gz$"), b"BZh": (bz2.open, r"\.t?bz2?$"), b"\xfd7zXZ\x00": (lzma.open, r"\.t?xz$")}
SIN_ABRIR = {b"7z\xbc\xaf\x27\x1c": "7z", b"Rar!\x1a\x07": "RAR", b"\x28\xb5\x2f\xfd": "zstd", b"\x04\x22\x4d\x18": "lz4", b"LZIP\x01": "lzip", b"xar!": "un instalador de Mac", b"MSCF\x00\x00\x00\x00": "CAB"}
ZSTD = b"\x28\xb5\x2f\xfd"
PROGRAMAS = (b"\xcf\xfa\xed\xfe", b"\xca\xfe\xba\xbe", b"\xca\xfe\xba\xbf", b"\x7fELF")

COMIENZOS = {
    b"\xfe\xed\xfe\xed": "un almacén de llaves de Java",
    b"kych": "un llavero de macOS",
    b"\x03\xd9\xa2\x9a": "un archivo de KeePass",
    b"PuTTY-User-Key-File-": "una llave de PuTTY",
    b"ALESTORE\x02": "el respaldo de una cuenta de AleStore",
}
E = rb"(?: |\+|%20)"
PEM = re.compile(rb"-----BEGIN" + E + rb"(?:[A-Z0-9]+" + E + rb")*PRIVATE" + E + rb"KEY(?:" + E + rb"BLOCK)?-----")
CORTES = re.compile(rb"\\+[nr]|%0[AaDd]|\s|(?:Proc-Type|DEK-Info|Version|Comment):[^\r\n\\]*")
B64 = re.compile(rb"(?:[A-Za-z0-9+/]{16,}(?:\\+[nr]|\s){0,64}){4,}")
# 32 bytes y nada más en todo el archivo: así guarda AleStore la llave del cofre, la de la firma y las que hace `crear-clave`
SUELTA = re.compile(rb"\s*(?=[^\s]*[a-z])(?=[^\s]*[A-Z])[A-Za-z0-9+/_-]{43}=?\s*\Z")
HEXADECIMAL = re.compile(rb"(?:[0-9A-Fa-f]{2}[\s:]?){64,}")
LARGO = rb"(?:[\x00-\x80]|\x81.|\x82..|\x83...|\x84....)"
P12 = re.compile(rb"\x02\x01\x03\x30" + LARGO + rb"\x06\x09\x2a\x86\x48\x86\xf7\x0d\x01\x07[\x01\x02]", re.S)
BOLSA = re.compile(rb"\x06\x0b\x2a\x86\x48\x86\xf7\x0d\x01\x0c\x0a\x01[\x01\x02]\xa0" + LARGO + rb"\x30", re.S)
ED25519 = re.compile(rb"\x02\x01[\x00\x01]\x30\x05\x06\x03\x2b\x65[\x6e-\x71]\x04[\x22\x3b]\x04[\x20\x39]")
DE_EMPAREJAR = ("HostPrivateKey", "RootPrivateKey", "EscrowBag", "private_key")
ABRE, CIERRA = rb"(?:<|&lt;|\\u003c)/?", rb"(?:>|&gt;|\\u003e)(?:\\+[nrt]|\s)*"
EMPAREJAR = re.compile(ABRE + rb"key" + CIERRA + b"(?:" + "|".join(DE_EMPAREJAR).encode() + b")" + ABRE + rb"key" + CIERRA + ABRE + rb"data" + CIERRA + rb"[A-Za-z0-9+/]{16}")
PERFIL = re.compile(rb"<key>(?:ProvisionedDevices</key>\s*<array>\s*<string>[0-9A-Fa-f-]{20}|DeveloperCertificates</key>\s*<array>\s*<data>\s*[A-Za-z0-9+/]{16})")
CLAVES = [(que, re.compile(patron)) for que, patron in {
    "la llave privada de un túnel de WireGuard": rb"(?m)^\s*PrivateKey\s*=\s*[A-Za-z0-9+/]{42}[A-Za-z0-9+/=]=",
    "los datos de anisette de una cuenta": rb"""(?i)\\?["'](?:adi_?pb|(?:anisette_?)?adi_?blob)\\?["']\s*:\s*\\?["'][A-Za-z0-9+/=\\]{40,}""",
    "el token de una cuenta de Apple": rb"""(?i)\\?["'](?:xcode_?token|(?:gs_?)?idms_?token|x-apple-gs-token)\\?["']\s*[:=]\s*\\?["'][^"'\s\\$%{]{20,}""",
    "un token de GitHub": rb"\bgh[pousr]_[A-Za-z0-9]{36,}\b|\bgithub_pat_[A-Za-z0-9_]{60,}\b",
    "una clave de AWS": rb"\b(?:AKIA|ASIA)[0-9A-Z]{16}\b",
    "un token de Slack": rb"\bxox[abprs]-[0-9]{6,}-[0-9A-Za-z-]{16,}",
    "una clave de Google": rb"\bAIza[0-9A-Za-z_-]{35}\b",
    "una clave de una IA": rb"\bsk-(?=[A-Za-z_-]*[0-9])(?=[a-z0-9_-]*[A-Z])[A-Za-z0-9_-]{32,}",
    "una clave de Stripe": rb"\b[sr]k_(?:live|test)_[0-9A-Za-z]{20,}\b",
    "un token de npm": rb"\bnpm_[A-Za-z0-9]{36}\b",
    "un token de un bot de Telegram": rb"\b[0-9]{8,10}:AA[A-Za-z0-9_-]{33}\b",
    "una clave puesta en una variable": rb"""(?m)^\s*(?:export\s+|set\s+|-?\s*)?[A-Z][A-Z0-9_]*(?:API_?KEY|SECRET|TOKEN|PASSWORD|CLAVE|LLAVE)[A-Z0-9_]*\s*[=:]\s*["']?(?=[^\s"']*[0-9])(?=[^\s"']*[A-Za-z])[A-Za-z0-9+/=_.-]{24,}["']?\s*$""",
    "el UDID de un aparato de antes": rb"""(?i)udid\\?["']?(?:\s*[:=]\s*|</key>\s*<string>)\\?["']?[0-9a-f]{40}\b""",
    "una sesión (JWT)": rb"\beyJ[A-Za-z0-9_-]{16,}\.eyJ[A-Za-z0-9_-]{16,}\.[A-Za-z0-9_-]{20,}",
}.items()]
UDID = re.compile(rb"\b0000[0-9A-Fa-f]{4}-([0-9A-Fa-f]{16})\b")
# los que usan las pruebas y el simulador
UDID_INVENTADOS = {b"000A1B2C3D4E5F60", b"001234567890ABCD", b"FFFFFFFFFFFFFFFF", b"0000000000000000"}


def pieza(b, i):
    """La pieza de DER que empieza en `i`: su etiqueta, dónde empieza lo suyo y dónde acaba."""
    if i < 0 or i + 2 > len(b):
        return None
    largo, j = b[i + 1], i + 2
    if largo & 0x80:
        n = largo & 0x7F
        if not 1 <= n <= 4:
            return None
        largo, j = int.from_bytes(b[j:j + n], "big"), j + n
    return (b[i], j, j + largo) if j + largo <= len(b) else None


def dentro(b, i):
    """La etiqueta y el largo de lo que lleva dentro la pieza que empieza en `i`, si llena justo su sitio."""
    p, salen = pieza(b, i), []
    if not p or p[0] != 0x30:
        return []
    j = p[1]
    while j < p[2]:
        s = pieza(b, j)
        if not s or s[2] > p[2] or len(salen) > 12:
            return []
        salen.append((s[0], s[2] - s[1]))
        j = s[2]
    return salen


def es_rsa(d):
    return len(d) >= 9 and all(t == 2 for t, _ in d[:9]) and d[1][1] >= 64 and d[2][1] <= 8 and d[3][1] >= 64


def es_eliptica(d):
    return 3 <= len(d) <= 4 and d[1] in ((4, 28), (4, 32), (4, 48), (4, 66)) and all(t in (0xA0, 0xA1) for t, _ in d[2:])


def llave_en_der(b):
    """Una llave privada RSA o de curva elíptica, en cualquier sitio. Se mira la forma entera: sus números sueltos salen en cualquier programa."""
    for marca, buena in ((b"\x02\x01\x00\x02", es_rsa), (b"\x02\x01\x01\x04", es_eliptica)):
        i = b.find(marca)
        while i >= 0:
            if any(buena(dentro(b, i - n)) for n in (2, 3, 4, 5)):
                return True
            i = b.find(marca, i + 1)
    return b[:4] not in PROGRAMAS and bool(ED25519.search(b))


def llave_en_pem(b):
    """La cabecera con su cuerpo detrás. Sola no es una llave: está en el código de quien las lee."""
    return any(re.match(rb"[A-Za-z0-9+/]{40}", CORTES.sub(b"", b[m.end():m.end() + 600])) for m in PEM.finditer(b))


def lleva_emparejamiento(x, hondo=0):
    if hondo > 20:
        return False
    if isinstance(x, dict):
        return any((k in DE_EMPAREJAR and isinstance(v, bytes) and len(v) >= 16) or lleva_emparejamiento(v, hondo + 1) for k, v in x.items())
    return isinstance(x, list) and any(lleva_emparejamiento(v, hondo + 1) for v in x)


def que_hay(b, capas=2):
    """Lo que se ve en unos bytes, sin mirar su nombre. `capas`: cuántas veces se deshace un base64 o un enlace."""
    hay = [que for comienzo, que in COMIENZOS.items() if b.startswith(comienzo)]
    if llave_en_pem(b):
        hay.append("una llave privada (PEM)")
    if P12.search(b) or BOLSA.search(b):
        hay.append("un certificado con su llave (PKCS#12)")
    elif llave_en_der(b):
        hay.append("una llave privada (DER)")
    if EMPAREJAR.search(b):
        hay.append("un emparejamiento")
    elif b.startswith(b"bplist00"):
        try:
            hay += ["un emparejamiento"] if lleva_emparejamiento(plistlib.loads(b)) else []
        except Exception:  # plistlib falla de muchas maneras con una lista rota, y entonces no es un emparejamiento que se pueda usar
            pass
    if PERFIL.search(b):
        hay.append("un perfil de aprovisionamiento")
    hay += [que for que, patron in CLAVES if patron.search(b)]
    if len(b) < 200 and SUELTA.match(b):
        hay.append("una clave de 32 bytes")
    if any(m.group(1).upper() not in UDID_INVENTADOS for m in UDID.finditer(b)):
        hay.append("el UDID de un aparato")
    if capas:
        for m in B64.finditer(b):
            texto = re.sub(rb"\\+[nr]|\s", b"", m.group())
            hay += que_hay(base64.b64decode(texto[:len(texto) // 4 * 4]), capas - 1)
        for m in HEXADECIMAL.finditer(b):
            hay += que_hay(bytes.fromhex(re.sub(rb"[\s:]", b"", m.group()).decode()), capas - 1)
        if re.search(rb"%(?:2[BbFf]|3[CcDdEe])", b):
            hay += que_hay(unquote_to_bytes(b), capas - 1)
    return sorted(set(hay))


def huecos(b, z):
    """Lo que hay en un ZIP fuera de sus archivos y de su lista: quien lo abre no lo ve, y quien lo busca sí."""
    desde, salen = 0, []
    for x in sorted(z.infolist(), key=lambda x: x.header_offset):
        i = x.header_offset
        salen.append(b[desde:i])
        desde = i + 30 + int.from_bytes(b[i + 26:i + 28], "little") + int.from_bytes(b[i + 28:i + 30], "little") + x.compress_size
    return salen + [b[desde:z.start_dir]]


class ConZstd:
    """Un zstd, abierto con el programa `zstd`: así vienen los resultados de Xcode, con sus fotos y sus registros."""
    def __init__(self, f):
        self.de = tempfile.TemporaryFile()
        self.de.write(f.read())
        self.de.seek(0)
        self.p = subprocess.Popen(["zstd", "-dcq"], stdin=self.de, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)

    def read(self, n):
        b = self.p.stdout.read(n)
        if len(b) < n and self.p.wait():
            raise OSError("el zstd no está entero")
        return b

    def __enter__(self):
        return self

    def __exit__(self, *_):
        self.p.kill()
        self.p.wait()
        self.p.stdout.close()
        self.de.close()


class Revision:
    def __init__(self, permitidos=(), firmada=False):
        self.permitidos, self.firmada = set(permitidos), firmada
        self.hallazgos, self.sin_mirar, self.cuantos = [], [], 0

    def mirar(self, ruta, b, hondo=0):
        self.cuantos += 1
        if hashlib.sha256(b).hexdigest() in self.permitidos:
            return
        nombre = re.split(r"[/!]", ruta)[-1]
        es_paquete = self.abrir(ruta, b, hondo)
        texto = b
        if b[:2] in (b"\xff\xfe", b"\xfe\xff"):
            texto = b.decode("utf-16", "replace").encode()
        hay = [] if es_paquete else que_hay(texto)
        if self.firmada and SU_PERFIL.search(ruta):
            hay = [x for x in hay if x != "un perfil de aprovisionamiento"]
        elif not hay and not es_paquete and b.strip() and NOMBRES.search(nombre) and not (PUBLICO.search(b) and b"PRIVATE" not in b):
            hay = ["un archivo con nombre de llave, de clave, de perfil o de emparejamiento"]
        self.hallazgos += [(ruta, x) for x in hay]

    def abrir(self, ruta, b, hondo):
        """Si es un paquete, mira lo que lleva. Devuelve si lo era. Un programa con un ZIP pegado detrás se mira de las dos maneras."""
        es_zip, es_tar = b[:4] in (b"PK\x03\x04", b"PK\x05\x06"), b[257:262] == b"ustar"
        comprimido = next((x for marca, x in COMPRIMIDOS.items() if b.startswith(marca)), None)
        if b.startswith(ZSTD) and shutil.which("zstd"):
            comprimido = (ConZstd, r"\.t?zst$")
        ajeno = None if comprimido else next((x for marca, x in SIN_ABRIR.items() if b.startswith(marca)), "una imagen de disco" if b[-512:-508] == b"koly" else None)
        if ajeno:
            self.sin_mirar.append((ruta, f"es {ajeno} y no se sabe abrir"))
            return True
        if not (es_zip or comprimido or es_tar or (b"PK\x05\x06" in b[-65600:] and zipfile.is_zipfile(io.BytesIO(b)))):
            return False
        if hondo >= HONDO:
            self.sin_mirar.append((ruta, "hay demasiados paquetes unos dentro de otros"))
            return True
        try:
            if comprimido:
                with comprimido[0](io.BytesIO(b)) as f:
                    self.leer(ruta + "!" + re.sub(comprimido[1], "", re.split(r"[/!]", ruta)[-1]), f, hondo)
            elif es_tar:
                with tarfile.open(fileobj=io.BytesIO(b)) as t:
                    for x in t:
                        if x.isfile():
                            self.leer(f"{ruta}!{x.name}", t.extractfile(x), hondo)
            else:
                with zipfile.ZipFile(io.BytesIO(b)) as z:
                    self.hallazgos += [(ruta + " (comentario)", x) for x in que_hay(z.comment)]
                    if es_zip:
                        self.hallazgos += [(ruta + " (entre sus archivos)", x) for x in sorted({y for h in huecos(b, z) if len(h) > 24 for y in que_hay(h)})]
                    for x in z.infolist():
                        if x.flag_bits & 1:
                            self.sin_mirar.append((f"{ruta}!{x.filename}", "va cifrado"))
                        elif not x.is_dir():
                            with z.open(x) as f:
                                self.leer(f"{ruta}!{x.filename}", f, hondo)
        except (zipfile.BadZipFile, tarfile.TarError, zlib.error, lzma.LZMAError, EOFError, OSError, NotImplementedError, RuntimeError, ValueError) as error:
            self.sin_mirar.append((ruta, f"no se pudo abrir entero: {error}"))
        return bool(es_zip or comprimido or es_tar)

    def leer(self, ruta, f, hondo):
        b = f.read(GRANDE + 1)
        if len(b) > GRANDE:
            self.sin_mirar.append((ruta, "es demasiado grande"))
        else:
            self.mirar(ruta, b, hondo + 1)

    def archivo(self, sitio, ruta):
        try:
            if os.path.islink(sitio):
                self.mirar(ruta, os.readlink(sitio).encode())
            else:
                with open(sitio, "rb") as f:
                    self.leer(ruta, f, -1)
        except OSError as error:
            self.sin_mirar.append((ruta, str(error)))

    def carpeta(self, sitio):
        for de, carpetas, archivos in os.walk(sitio):
            carpetas[:] = sorted(x for x in carpetas if x != ".git" and not os.path.islink(os.path.join(de, x)))
            for x in sorted(archivos):
                self.archivo(os.path.join(de, x), os.path.relpath(os.path.join(de, x), sitio))

    def git(self, sitio):
        lista = subprocess.run(["git", "-C", sitio, "ls-files", "-z"], check=True, stdout=subprocess.PIPE).stdout.decode("utf-8", "surrogateescape")
        for x in sorted(filter(None, lista.split("\0"))):
            y = os.path.join(sitio, x)
            if os.path.lexists(y) and (os.path.islink(y) or not os.path.isdir(y)):
                self.archivo(y, x)


def leer_permitidos(archivo):
    """Un SHA-256 por renglón y, detrás, qué es y por qué se deja."""
    with open(archivo, encoding="utf-8") as f:
        renglones = [x.split(None, 1) for x in f if x.strip() and not x.startswith("#")]
    for x in renglones:
        if len(x) < 2 or not re.fullmatch(r"[0-9a-f]{64}", x[0]):
            raise SystemExit(f"{archivo}: cada renglón es un SHA-256 y la razón. Este no: {' '.join(x)[:80]}")
    return [x[0] for x in renglones]


def main(argumentos=None):
    a = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    a.add_argument("rutas", nargs="+", metavar="RUTA")
    a.add_argument("--git", action="store_true", help="de cada carpeta, solo lo que git tiene apuntado")
    a.add_argument("--firmada", action="store_true", help="acepta el perfil que toda app firmada lleva dentro")
    a.add_argument("--permitidos", metavar="ARCHIVO", help="en vez de secretos_permitidos.txt")
    o = a.parse_args(argumentos)
    lista = o.permitidos or os.path.join(os.path.dirname(os.path.abspath(__file__)), "secretos_permitidos.txt")
    r = Revision(leer_permitidos(lista) if o.permitidos or os.path.exists(lista) else (), o.firmada)
    for x in o.rutas:
        if o.git:
            r.git(x)
        elif os.path.isdir(x):
            r.carpeta(x)
        else:
            r.archivo(x, x)
    for ruta, que in r.hallazgos:
        print(f"FALLA  {ruta}: {que}")
    for ruta, por_que in r.sin_mirar:
        print(f"FALLA  {ruta}: no se pudo mirar, {por_que}")
    limpio = r.cuantos > 0 and not r.hallazgos and not r.sin_mirar
    cosas = "1 cosa que no debe salir" if len(r.hallazgos) == 1 else f"{len(r.hallazgos)} cosas que no deben salir"
    print(("bien   " if limpio else "FALLA  ") + f"{r.cuantos} archivos mirados, {cosas}, {len(r.sin_mirar)} sin poder mirar")
    return 1 if r.hallazgos else 0 if limpio else 2


if __name__ == "__main__":
    sys.exit(main())
