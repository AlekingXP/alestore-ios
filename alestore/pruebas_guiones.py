#!/usr/bin/env python3
"""Pruebas de los guiones que revisan el código, lo que se entrega y lo que dejó el recorrido: buscar_secretos.py, revisar_ipa.py, revisar_codigo.py y mira.py.
Todas las llaves son inventadas y se hacen aquí. Uso: pruebas_guiones.py [-v]"""
import base64, bz2, gzip, hashlib, io, json, lzma, os, plistlib, random, re, shutil, struct, subprocess, sys, tarfile, tempfile, unittest, zipfile
from contextlib import redirect_stdout
from urllib.parse import quote

AQUI = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, AQUI)
sys.path.insert(0, os.path.join(AQUI, "laboratorio/recorrido"))
import buscar_secretos, mira, revisar_codigo, revisar_ipa

azar = random.Random(2026)
bytes_al_azar = lambda n: bytes(azar.randrange(256) for _ in range(n))


def der(etiqueta, *lleva):
    b = b"".join(lleva)
    n = b"" if len(b) < 128 else len(b).to_bytes((len(b).bit_length() + 7) // 8, "big")
    return bytes([etiqueta, 0x80 | len(n) if n else len(b)]) + n + b


entero = lambda n: der(2, b"\x00" + bytes_al_azar(n) if n > 1 else bytes([azar.randrange(2, 100)]))
DATOS, RSA, CIFRADA = b"\x2a\x86\x48\x86\xf7\x0d\x01\x07\x01", b"\x2a\x86\x48\x86\xf7\x0d\x01\x01\x01", b"\x2a\x86\x48\x86\xf7\x0d\x01\x0c\x0a\x01\x02"
# con la forma de verdad y los números al azar: no abren nada
PKCS1 = der(0x30, der(2, b"\0"), entero(256), der(2, b"\1\0\1"), entero(256), *(entero(128) for _ in range(5)))
PKCS8 = der(0x30, der(2, b"\0"), der(0x30, der(6, RSA), der(5)), der(4, PKCS1))
ELIPTICA = der(0x30, der(2, b"\1"), der(4, bytes_al_azar(32)), der(0xA0, der(6, b"\x2a\x86\x48\xce\x3d\x03\x01\x07")), der(0xA1, der(3, b"\0\4" + bytes_al_azar(64))))
ED25519 = der(0x30, der(2, b"\0"), der(0x30, der(6, b"\x2b\x65\x70")), der(4, der(4, bytes_al_azar(32))))
P12 = der(0x30, der(2, b"\3"), der(0x30, der(6, DATOS), der(0xA0, der(4, der(0x30, der(0x30, der(6, DATOS), der(0xA0, der(4, der(0x30, der(0x30, der(6, CIFRADA), der(0xA0, der(0x30, bytes_al_azar(900)))))))))))))
renglones = lambda b, n=64: b"\n".join(base64.b64encode(b)[i:i + n] for i in range(0, len(base64.b64encode(b)), n))
pem = lambda b, que="RSA PRIVATE KEY", antes=b"": b"-----BEGIN " + que.encode() + b"-----\n" + antes + renglones(b) + b"\n-----END " + que.encode() + b"-----\n"
EMPAREJAMIENTO = {"HostID": "UNA-INVENTADA", "SystemBUID": "OTRA", "HostPrivateKey": pem(PKCS1), "EscrowBag": bytes_al_azar(32)}
SIN_CABLE = {"identifier": "inventado", "public_key": bytes_al_azar(32), "private_key": bytes_al_azar(32)}
PERFIL = der(0x30, der(6, b"\x2a\x86\x48\x86\xf7\x0d\x01\x07\x02"), der(0xA0, der(4, plistlib.dumps({"DeveloperCertificates": [bytes_al_azar(300)], "TeamIdentifier": ["ABCDE12345"]}))))
letras = lambda n: "".join(azar.choice("abcdefghijkmnpqrstuvwxyzABCDEFGHJKLMNPQRSTUVWXYZ23456789") for _ in range(n))
PROGRAMA = b"\xcf\xfa\xed\xfe" + bytes(60)


def zip_de(archivos, comentario=b"", metodo=zipfile.ZIP_DEFLATED):
    f = io.BytesIO()
    with zipfile.ZipFile(f, "w", metodo) as z:
        for nombre, b in archivos.items():
            z.writestr(nombre, b)
        z.comment = comentario
    return f.getvalue()


def con_hueco(llave):
    """Un ZIP con algo entre sus archivos que su lista no nombra."""
    f = io.BytesIO()
    with zipfile.ZipFile(f, "w") as z:
        z.writestr("a", b"a")
        z.fp.seek(z.start_dir)
        z.fp.write(llave)
        z.start_dir = z.fp.tell()
        z.writestr("b", b"b")
    return f.getvalue()


# una app como las de verdad: habla de llaves y de emparejamientos por todas partes, y no lleva ninguno
LIMPIA = {
    "Payload/A.app/A": PROGRAMA + b'-----BEGIN RSA PRIVATE KEY-----\n%@\n-----END RSA PRIVATE KEY-----\0HostPrivateKey\0ALTCertificate.p12\0' + RSA + DATOS + CIFRADA + bytes_al_azar(5000) + ED25519[:16],
    "Payload/A.app/Info.plist": plistlib.dumps({"CFBundleIdentifier": "com.ejemplo.a", "UTTypeTagSpecification": {"public.filename-extension": ["mobiledevicepairing", "p12"]}}, fmt=plistlib.FMT_BINARY),
    "Payload/A.app/Localizable.strings": 'FF "PrivateKey" = "Llave privada";\n"password" = "contraseña";\n'.encode("utf-16"),
    "Payload/A.app/raices.pem": pem(der(0x30, bytes_al_azar(800)), "CERTIFICATE"),
    "Payload/A.app/Assets.car": base64.b64encode(bytes_al_azar(6000)),
    "Payload/A.app/es.lproj/": b"",
    "Payload/A.app/muestra.env.example": b"TOKEN=pon-aqui-el-tuyo\n",
    "Payload/A.app/perfil.js": b"`<key>ProvisionedDevices</key><array><string>${udid}</string></array><key>DeveloperCertificates</key><array><data>${der}</data></array>`",
}


class Carpeta(unittest.TestCase):
    def setUp(self):
        self.sitio = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, self.sitio)

    def pon(self, nombre, b):
        ruta = os.path.join(self.sitio, nombre)
        os.makedirs(os.path.dirname(ruta), exist_ok=True)
        with open(ruta, "wb") as f:
            f.write(b if isinstance(b, bytes) else b.encode())
        return ruta

    def corre(self, guion, *argumentos):
        dice = io.StringIO()
        with redirect_stdout(dice):
            sale = guion(list(argumentos))
        return sale, dice.getvalue()


class Secretos(Carpeta):
    def busca(self, *argumentos):
        return self.corre(buscar_secretos.main, *argumentos)

    def test_una_app_limpia_pasa(self):
        sale, dice = self.busca(self.pon("A.ipa", zip_de({**LIMPIA, "Payload/A.app/Ayudante.ipa": zip_de(LIMPIA)})))
        self.assertEqual(sale, 0, dice)
        self.assertIn("16 archivos mirados", dice)

    def test_cada_escondite(self):
        x = "Payload/A.app/"
        url = "alestore://certificate?cert=" + quote(base64.b64encode(P12).decode(), safe="") + "&password=x"
        casos = {
            "una llave con otro nombre": ({x + "datos.bin": pem(PKCS1)}, "PEM", x + "datos.bin"),
            "una llave cifrada": ({x + "d": pem(bytes_al_azar(600), "RSA PRIVATE KEY", b"Proc-Type: 4,ENCRYPTED\nDEK-Info: AES-256-CBC,00\n\n")}, "PEM", x + "d"),
            "una llave en un JSON": ({x + "c.json": b'{"k": "' + pem(PKCS8, "PRIVATE KEY").replace(b"\n", b"\\n") + b'"}'}, "PEM", x + "c.json"),
            "una llave en UTF-16": ({x + "l.txt": pem(PKCS8, "PRIVATE KEY").decode().encode("utf-16")}, "PEM", x + "l.txt"),
            "una llave metida en un programa": ({x + "B": PROGRAMA + bytes_al_azar(300) + PKCS1 + bytes_al_azar(300)}, "DER", x + "B"),
            "una llave PKCS#8": ({x + "k.dat": PKCS8}, "DER", x + "k.dat"),
            "una de curva elíptica": ({x + "e.dat": ELIPTICA}, "DER", x + "e.dat"),
            "una Ed25519": ({x + "ed.dat": ED25519}, "DER", x + "ed.dat"),
            "un .p12 con otro nombre": ({x + "foto.jpg": P12}, "PKCS#12", x + "foto.jpg"),
            "un .p12 en un programa": ({x + "B": PROGRAMA + bytes_al_azar(99) + P12}, "PKCS#12", x + "B"),
            "un .p12 en un JSON": ({x + "a.json": b'{"cert": "' + base64.b64encode(P12) + b'"}'}, "PKCS#12", x + "a.json"),
            "un .p12 en un registro": ({x + "console.log": "abrió " + url}, "PKCS#12", x + "console.log"),
            "un .p12 en una lista": ({x + "x.plist": plistlib.dumps({"certificado": P12})}, "PKCS#12", x + "x.plist"),
            "un .p12 en el ayudante": ({x + "SideBackup.ipa": zip_de({"Payload/B.app/ALTCertificate.p12": P12})}, "PKCS#12", x + "SideBackup.ipa!Payload/B.app/ALTCertificate.p12"),
            "un emparejamiento": ({x + "p.txt": plistlib.dumps(EMPAREJAMIENTO)}, "emparejamiento", x + "p.txt"),
            "un emparejamiento binario": ({x + "p": plistlib.dumps({"dentro": [EMPAREJAMIENTO]}, fmt=plistlib.FMT_BINARY)}, "emparejamiento", x + "p"),
            "uno sin cable": ({x + "s": plistlib.dumps(SIN_CABLE)}, "emparejamiento", x + "s"),
            "uno en un registro": ({x + "c.log": "sidestore://x?pairingFile=" + quote(plistlib.dumps(SIN_CABLE).decode())}, "emparejamiento", x + "c.log"),
            "un perfil con otro nombre": ({x + "p.bin": PERFIL}, "perfil", x + "p.bin"),
            "un perfil sin su certificado": ({x + "p.plist": plistlib.dumps({"ProvisionedDevices": ["00008110-000A1B2C3D4E5F60"]})}, "perfil", x + "p.plist"),
            "un UDID": ({x + "i.txt": "aparato 00008120-" + "".join(azar.choice("0123456789ABCDEF") for _ in range(16))}, "UDID", x + "i.txt"),
            "un respaldo de cuenta": ({x + "r": b"ALESTORE\x02" + bytes_al_azar(300)}, "respaldo", x + "r"),
            "anisette": ({x + "a": '{"adiPb":"%s"}' % base64.b64encode(bytes_al_azar(300)).decode()}, "anisette", x + "a"),
            "un túnel": ({x + "t.conf": "[Interface]\nPrivateKey = " + base64.b64encode(bytes_al_azar(32)).decode()}, "WireGuard", x + "t.conf"),
            "un .tar.gz": ({"b.tar.gz": self.tar({"dentro/k": PKCS1})}, "DER", "b.tar.gz!b.tar!dentro/k"),
            "un .tar.bz2": ({"b.tar.bz2": bz2.compress(self.tar({"dentro/k": PKCS1}, gz=False))}, "DER", "b.tar.bz2!b.tar!dentro/k"),
            "un .tar.xz": ({"b.txz": lzma.compress(self.tar({"dentro/k": PKCS1}, gz=False))}, "DER", "b.txz!b!dentro/k"),
            "la llave del cofre": ({x + "foto.txt": base64.b64encode(bytes_al_azar(32)) + b"\n"}, "32 bytes", x + "foto.txt"),
            "una llave en hexadecimal": ({x + "h.txt": "llave: " + PKCS1.hex(":")}, "DER", x + "h.txt"),
            "el UDID de un iPhone viejo": ({x + "v.json": '{"udid": "' + "".join(azar.choice("0123456789abcdef") for _ in range(40)) + '"}'}, "UDID", x + "v.json"),
            "una variable con su clave": ({x + "v.sh": "#!/bin/sh\nexport KXP_API_KEY=" + letras(30) + "7\n"}, "variable", x + "v.sh"),
            "el hueco de un ZIP": ({"b.zip": con_hueco(PKCS1)}, "DER", "b.zip (entre sus archivos)"),
            "el comentario de un ZIP": ({"b.zip": zip_de({"a": b"a"}, b"ghp_" + letras(36).encode())}, "GitHub", "b.zip (comentario)"),
            "un ZIP detrás de un programa": ({x + "B": PROGRAMA + bytes(200) + zip_de({"k": P12})}, "PKCS#12", x + "B!k"),
        }
        for nombre in ("k.pfx", "k.p12", "k.p8", "k.key", "k.jks", "c.sideconf", "p.mobiledevicepairing", "p.mobileprovision", ".env", ".env.produccion", "id_ed25519", "iPhone_rp.plist", "PairingFile_RemoteRP.plist", "ALTCertificate.der"):
            casos["por el nombre: " + nombre] = ({x + nombre: bytes_al_azar(40)}, "nombre de llave", x + nombre)
        for que, texto in {"GitHub": "ghp_" + letras(36), "AWS": "AKIA" + "Q" * 16, "Google": "AIza" + letras(35), "una IA": "sk-ant-" + letras(40) + "a9Z", "Stripe": "sk_live_" + letras(24), "npm": "npm_" + letras(36),
                           "Telegram": "123456789:AA" + letras(33), "Slack": "xoxb-1234567890-" + letras(24), "JWT": "eyJ" + letras(20) + ".eyJ" + letras(20) + "." + letras(30), "cuenta de Apple": '"idmsToken": "' + letras(40) + '"'}.items():
            casos["un token de " + que] = ({x + "x.txt": f"clave {texto} fin"}, que, x + "x.txt")
        for caso, (mas, que, donde) in casos.items():
            with self.subTest(caso):
                sale, dice = self.busca(self.pon("A.ipa", zip_de({**LIMPIA, **mas})))
                suyos = [r for r in dice.splitlines() if r.startswith("FALLA") and f"!{donde}: " in r]
                self.assertEqual(sale, 1, dice)
                self.assertTrue(any(que in r for r in suyos), dice)
                # el resto de la app sigue limpio: no se llena de avisos falsos. Un programa con algo pegado detrás sale dos veces
                self.assertEqual(len(suyos) + 1 + (caso == "un ZIP detrás de un programa"), dice.count("FALLA"), dice)

    def test_lo_que_se_parece_y_no_es(self):
        for que, b in {"una huella": hashlib.sha256(b"x").hexdigest().encode(), "una huella en base64 con su nombre": b"sha256-" + base64.b64encode(hashlib.sha256(b"x").digest()), "un commit": b"commit " + b"a1" * 20,
                       "un hueco de una plantilla": b"API_KEY=${API_KEY}\nTOKEN=pon-aqui-el-tuyo\nexport SECRET=\n", "una frase": b"KXP_API_KEY: la clave de los cobros, que va en el servidor"}.items():
            with self.subTest(que):
                sale, dice = self.busca(self.pon("x.zip", zip_de({"notas.txt": b})))
                self.assertEqual(sale, 0, dice)

    def tar(self, archivos, gz=True):
        f = io.BytesIO()
        with tarfile.open(fileobj=f, mode="w") as t:
            for nombre, b in archivos.items():
                i = tarfile.TarInfo(nombre)
                i.size = len(b)
                t.addfile(i, io.BytesIO(b))
        return gzip.compress(f.getvalue()) if gz else f.getvalue()

    def test_nunca_escribe_lo_que_encuentra(self):
        token = "ghp_" + letras(36)
        _, dice = self.busca(self.pon("a.txt", token.encode() + b"\n" + pem(PKCS1)))
        self.assertNotIn(token, dice)
        self.assertNotIn(base64.b64encode(PKCS1)[:20].decode(), dice)

    def test_lo_que_no_se_puede_mirar_no_esta_limpio(self):
        entero = zip_de(LIMPIA, metodo=zipfile.ZIP_STORED)
        cifrado = bytearray(entero)
        cifrado[entero.rindex(b"PK\x01\x02") + 8] |= 1
        hondo = zip_de({"a": b"a"})
        for _ in range(12):
            hondo = zip_de({"a.zip": hondo})
        for caso, b in {"cortado": entero[:len(entero) // 2], "cifrado": bytes(cifrado), "sin fondo": hondo, "gzip roto": gzip.compress(bytes_al_azar(3000))[:900], "un 7z": b"7z\xbc\xaf\x27\x1c" + bytes(90), "un zstd": b"\x28\xb5\x2f\xfd" + bytes(90), "un RAR": b"Rar!\x1a\x07\x01" + bytes(90), "un DMG": bytes(900) + b"koly" + bytes(508)}.items():
            with self.subTest(caso):
                sale, dice = self.busca(self.pon("A.zip", b))
                self.assertEqual(sale, 2, dice)
                self.assertIn("no se pudo mirar", dice)
        self.assertEqual(self.busca(self.sitio + "/no-existe")[0], 2)
        os.makedirs(self.sitio + "/vacia")
        self.assertEqual(self.busca(self.sitio + "/vacia")[0], 2)

    @unittest.skipUnless(shutil.which("zstd"), "hace falta el programa zstd")
    def test_los_resultados_de_xcode_se_miran(self):
        zstd = lambda b: subprocess.run(["zstd", "-qc"], input=b, stdout=subprocess.PIPE, check=True).stdout
        self.pon("r/Data/data.0~a", zstd(b"una foto y sus registros " * 500))
        self.assertEqual(self.busca(self.sitio + "/r")[0], 0)
        self.pon("r/Data/data.0~b", zstd(b"registro " + PKCS1))
        sale, dice = self.busca(self.sitio + "/r")
        self.assertEqual(sale, 1, dice)
        self.assertIn("data.0~b!data.0~b: ", dice)

    def test_lo_permitido_es_por_su_huella(self):
        with open(os.path.join(AQUI, "..", "SideStore.conf"), "rb") as f:
            conf = f.read()
        self.assertEqual(self.busca(self.pon("A.ipa", zip_de({**LIMPIA, "Payload/A.app/SideStore.conf": conf})))[0], 0)
        sale, dice = self.busca(self.pon("A.ipa", zip_de({**LIMPIA, "Payload/A.app/SideStore.conf": conf + b"\n"})))
        self.assertEqual(sale, 1)
        self.assertIn("SideStore.conf: la llave privada de un túnel de WireGuard", dice)
        # otra lista: la de quien use el guion en otro sitio
        k = self.pon("k", PKCS1)
        self.assertEqual(self.busca("--permitidos", self.pon("lista.txt", hashlib.sha256(PKCS1).hexdigest() + "  una de prueba\n"), k)[0], 0)
        with self.assertRaises(SystemExit):
            self.busca("--permitidos", self.pon("mala.txt", "no-es-una-huella  x\n"), k)

    def test_una_app_firmada_lleva_su_perfil_y_nada_mas(self):
        app = {**LIMPIA, "Payload/A.app/embedded.mobileprovision": PERFIL, "Payload/A.app/PlugIns/W.appex/embedded.mobileprovision": PERFIL}
        ipa = self.pon("A.ipa", zip_de(app))
        self.assertEqual(self.busca(ipa)[0], 1)
        self.assertEqual(self.busca("--firmada", ipa)[0], 0)
        for mas in ({"Payload/A.app/otro.mobileprovision": PERFIL}, {"Payload/A.app/ALTCertificate.p12": P12}, {"embedded.mobileprovision": PERFIL}):
            self.assertEqual(self.busca("--firmada", self.pon("A.ipa", zip_de({**app, **mas})))[0], 1, list(mas))

    def test_de_un_repositorio_solo_lo_que_git_lleva(self):
        git = lambda *x: subprocess.run(["git", "-C", self.sitio, *x], check=True, stdout=subprocess.DEVNULL)
        self.pon("a.txt", b"nada")
        self.pon("local/k.txt", pem(PKCS1))
        git("init", "-q")
        git("add", "a.txt")
        self.assertEqual(self.busca("--git", self.sitio)[0], 0)
        self.assertEqual(self.busca(self.sitio)[0], 1)
        git("add", "local/k.txt")
        sale, dice = self.busca("--git", self.sitio)
        self.assertEqual(sale, 1)
        self.assertIn("local/k.txt: una llave privada (PEM)", dice)

    @unittest.skipUnless(shutil.which("openssl"), "sin openssl")
    def test_las_que_hace_openssl_tambien(self):
        openssl = lambda *x: subprocess.run(["openssl", *x], check=True, cwd=self.sitio, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL).stdout
        for clase in (["-algorithm", "RSA", "-pkeyopt", "rsa_keygen_bits:2048"], ["-algorithm", "EC", "-pkeyopt", "ec_paramgen_curve:P-256"]):
            openssl("genpkey", *clase, "-out", "k")
            openssl("pkey", "-in", "k", "-outform", "DER", "-out", "k.bin")
            openssl("req", "-x509", "-new", "-key", "k", "-subj", "/CN=Prueba", "-out", "c")
            openssl("pkcs12", "-export", "-inkey", "k", "-in", "c", "-passout", "pass:x", "-out", "p")
            for archivo, sale in (("k", 1), ("k.bin", 1), ("p", 1), ("c", 0)):
                self.assertEqual(self.busca(os.path.join(self.sitio, archivo))[0], sale, f"{clase[1]} {archivo}")


def programa(permisos, textos=b"", cortos=()):
    """Lo justo de un programa firmado: su firma lleva los permisos, y los textos cortos van en registros, como los deja Swift."""
    def en_registros(t):
        trozos = struct.unpack("<4H", t)
        return b"".join(struct.pack("<I", (0xD2800000 if k == 0 else 0xF2800000) | k << 21 | v << 5 | 9) for k, v in enumerate(trozos))
    cuerpo = b"".join(map(en_registros, cortos)) + textos
    cuerpo += bytes(-len(cuerpo) % 16)
    x = plistlib.dumps(permisos)
    firma = struct.pack(">III", 0xFADE0CC0, 20 + 8 + len(x), 1) + struct.pack(">II", 5, 20) + struct.pack(">II", 0xFADE7171, 8 + len(x)) + x
    sitio = 32 + 16 + len(cuerpo)
    return struct.pack("<IIIIIIII", 0xFEEDFACF, 0x0100000C, 0, 2, 1, 16, 0, 0) + struct.pack("<IIII", 0x1D, 16, sitio, len(firma)) + cuerpo + firma


ID, DE_PRUEBAS = "net.ale-king-xp.alestore", "net.ale-king-xp.beta.alestore"
GRUPO = {"com.apple.security.application-groups": ["group." + ID]}


def alestore(app=None, widget=None, ayudante=None, mas=None, sin=(), textos=b"", en_widget=b"", responde=b"alestore", id=ID, esquema="alestore", nombre="AleStore", beta="", base=None, base_del_widget=None):
    """Una AleStore entera. Los permisos que no se digan son los suyos."""
    yo, base = "Payload/AleStore.app/", base or id
    app, widget, ayudante = ({"com.apple.security.application-groups": ["group." + id]} if x is None else x for x in (app, widget, ayudante))
    info = {"CFBundleIdentifier": id, "CFBundleDisplayName": nombre, "CFBundleExecutable": "AleStore", "UIFileSharingEnabled": True, "LSSupportsOpeningDocumentsInPlace": True,
            "ALTBaseBundleIdentifier": base, "ALTURLScheme": esquema, "ALTBeta": beta,
            "CFBundleURLTypes": [{"CFBundleURLSchemes": [esquema, "alestore-" + id]}], "UTImportedTypeDeclarations": [{"UTTypeTagSpecification": {"public.filename-extension": ["mobiledevicepairing"]}}]}
    dentro = {
        yo + "Info.plist": plistlib.dumps(info), yo + "AleStore": programa(app, b"ALTPairingFile.mobiledevicepairing\0X-Apple-Client-App-Name\0isAppLimitDisabled\0" + textos),
        yo + "es.lproj/Localizable.strings": b"", yo + "SideStore.conf": b"Endpoint = 127.0.0.1:51820", **{yo + s: b"RIFF" for s in revisar_ipa.SONIDOS},
        yo + "PlugIns/W.appex/Info.plist": plistlib.dumps({"CFBundleIdentifier": id + ".AltWidget", "CFBundleExecutable": "W", "ALTBaseBundleIdentifier": base_del_widget or base}),
        yo + "PlugIns/W.appex/W": programa(widget, en_widget),
        yo + "SideBackup.ipa": zip_de({"Payload/B.app/Info.plist": plistlib.dumps({"CFBundleIdentifier": id + ".SideBackup", "CFBundleExecutable": "B", "ALTBaseBundleIdentifier": base}),
                                       "Payload/B.app/B": programa(ayudante, cortos=[responde])}),
        **{yo + k: v for k, v in (mas or {}).items()}}
    return zip_de({k: v for k, v in dentro.items() if k[len(yo):] not in sin})


class ElIPA(Carpeta):
    def fallos(self, como_beta="", **como):
        return [que for bien, que in revisar_ipa.revisar(self.pon("A.ipa", alestore(**como)), como_beta) if not bien]

    def test_la_de_pruebas_no_se_parece_a_la_de_siempre(self):
        suya = dict(id=DE_PRUEBAS, esquema="alestorebeta", nombre="AleStore Beta", beta="1")
        self.assertEqual(self.fallos("1", **suya), [])
        # ni la una pasa por la otra, ni vale otro número
        self.assertTrue(self.fallos(**suya))
        self.assertTrue(self.fallos("1"))
        self.assertTrue(any("sabe qué AleStore es" in x for x in self.fallos("2", **suya)))
        # lo que haría que tocara los datos de la de siempre
        for cambio, dice in (({"esquema": "alestore"}, "sus propios enlaces"), ({"base": ID}, "sabe qué AleStore es"), ({"base_del_widget": ID}, "el widget es el suyo"),
                             ({"app": GRUPO}, "el grupo de esta AleStore"), ({"ayudante": GRUPO}, "el grupo de esta AleStore"), ({"nombre": "AleStore"}, "se llama")):
            self.assertTrue(any(dice in x for x in self.fallos("1", **{**suya, **cambio})), cambio)
        self.assertTrue(any("sabe qué AleStore es" in x for x in self.fallos(base="$(BASE_BUNDLE_ID)")))

    def test_uno_bien_hecho_pasa(self):
        self.assertEqual(self.fallos(), [])

    def test_los_permisos_sin_rellenar_y_los_grupos_distintos(self):
        for hueco in ("group.$(APP_GROUP_IDENTIFIER)", "group.${APP_GROUP_IDENTIFIER}"):
            for quien, parte in (("app", "la app"), ("widget", "el widget"), ("ayudante", "el ayudante")):
                salen = self.fallos(**{quien: {"com.apple.security.application-groups": [hueco]}})
                self.assertTrue(any("huecos sin rellenar" in x and parte in x and hueco in x for x in salen), salen)
        # aunque no sea un grupo
        self.assertTrue(any("huecos" in x for x in self.fallos(app={**GRUPO, "application-identifier": "$(AppIdentifierPrefix)x"})))
        for quien in ("app", "widget", "ayudante"):
            for otro in ({"com.apple.security.application-groups": ["group.com.ejemplo.otro"]}, {}):
                self.assertTrue(any("el grupo de esta AleStore" in x for x in self.fallos(**{quien: otro})), (quien, otro))

    def test_lo_que_se_quito_no_vuelve(self):
        self.assertTrue(any("tope de apps" in x for x in self.fallos(textos=b"MacDirtyCow")))
        self.assertTrue(any("Settings.storyboardc/x.nib" in x for x in self.fallos(mas={"Settings.storyboardc/x.nib": b"..toggleDisableAppLimit:.."})))
        self.assertTrue(any("el widget no sabe" in x for x in self.fallos(en_widget=b"ALTCertificate.p12")))

    def test_lo_de_siempre_se_sigue_pidiendo(self):
        self.assertTrue(any("sonidos" in x for x in self.fallos(sin=[revisar_ipa.SONIDOS[0]])))
        self.assertTrue(any("responde a AleStore" in x for x in self.fallos(responde=b"sidestor")))
        self.assertTrue(any("ayudante de respaldos" in x for x in self.fallos(sin=["SideBackup.ipa"])))
        self.assertTrue(any("WireGuard" in x for x in self.fallos(sin=["SideStore.conf"])))


SWIFT = """
class Base: UIViewController {
    @IBOutlet private var deLaBase: UILabel!
    @objc func deObjC(_ sender: Any) {}
}
final class Pantalla: Base
{
    @IBOutlet private(set) var etiqueta: UILabel! // @IBOutlet var fantasma: UILabel!
    let texto = "@IBOutlet var deMentira: UILabel!  }"
}
private extension Pantalla {
    @IBAction
    func cambiar(_ sender: UISwitch) { if true { } }
    @IBAction func conNombre(sender: UISwitch) {}
    @IBAction func volver(_ segue: UIStoryboardSegue) {}
}
"""
PANTALLA = """<?xml version="1.0"?><document><scenes><scene><objects>
<tableViewController id="yo" customClass="Pantalla" customModuleProvider="target"><connections>{outlets}</connections></tableViewController>
<switch id="s1"><connections><action selector="{accion}" destination="{destino}" eventType="valueChanged" id="a1"/><segue destination="yo" kind="unwind" unwindAction="{vuelta}" id="v"/></connections></switch>
<label id="l1"/></objects></scene></scenes></document>"""


class ElCodigo(Carpeta):
    def pantalla(self, outlets='<outlet property="etiqueta" destination="l1" id="o1"/>', accion="cambiar:", destino="yo", vuelta="volver:"):
        self.pon("App/P.swift", SWIFT)
        self.pon("App/P.storyboard", PANTALLA.format(outlets=outlets, accion=accion, destino=destino, vuelta=vuelta))
        return revisar_codigo.storyboards(self.sitio)

    def test_las_pantallas(self):
        self.assertEqual(self.pantalla(), [])
        self.assertEqual(self.pantalla(outlets='<outlet property="deLaBase" destination="l1"/><outlet property="view" destination="l1"/>'), [])
        for accion in ("conNombreWithSender:", "deObjC:"):
            self.assertEqual(self.pantalla(accion=accion), [])
        for como, dice in (({"accion": "quitada:"}, "la acción quitada: no está en Pantalla"), ({"accion": "cambiar"}, "la acción cambiar no está"), ({"destino": "nadie"}, "va a nadie, que no está"), ({"vuelta": "nada:"}, "nadie tiene nada:"),
                           ({"outlets": '<outlet property="fantasma" destination="l1"/>'}, "el outlet fantasma"), ({"outlets": '<outlet property="deMentira" destination="l1"/>'}, "el outlet deMentira"),
                           ({"outlets": '<outlet property="etiqueta" destination="zz"/>'}, "va a zz")):
            salen = self.pantalla(**como)
            self.assertTrue(len(salen) == 1 and dice in salen[0], (como, salen))

    def test_los_registros(self):
        for renglon, mal in ((r'debugLog("UDID: \(udid)")', 1), (r'self.debugLog("UDID: \(device.udid)")', 1), (r'''verboseLog("a='\(cert.requesterEmail ?? "nil")'")''', 1), (r'print("pin=\(pin) y \(x.enteredPin)")', 2),
                             (r'debugLog("\(Keychain.shared.appleIDPassword ?? "")")', 1), (r'debugLog("\(cert.privateKey.base64EncodedString())")', 1), (r'print("\(llave.privateKey?.rawRepresentation.base64EncodedString())")', 1), (r'debugLog("\(cert.privateKey.count) bytes")', 0),
                             (r'debugLog("UDID: \(Tapar.udid(udid))")', 0), (r'debugLog("\(Tapar.correo(appleID))")', 0), (r'// debugLog("\(udid)")', 0), (r'debugLog("Fetching UDID \(count)")', 0)):
            self.pon("a.swift", renglon)
            self.assertEqual(len(revisar_codigo.registros(self.sitio)), mal, renglon)
        self.pon("a.swift", "")
        self.pon("SideStore/DeepLinks/H.swift", r'debugLog("abrir \(url.absoluteString)")')
        self.assertEqual(len(revisar_codigo.registros(self.sitio)), 1)

    def test_lo_prohibido_el_portapapeles_y_los_textos(self):
        self.pon("a.swift", "let x = UserDefaults.standard.isAppLimitDisabled")
        self.pon("SideStore/MaintenanceManager.swift", '["isAppLimitDisabled"]')
        self.assertEqual(revisar_codigo.prohibido(self.sitio), ["a.swift:1: isAppLimitDisabled"])
        # volver a la conexión que entrega el emparejamiento por la red se nota; decir por qué se quitó, no
        for malo in ("let cual: GatewayBackend = .libimobiledevice", "Minimuxer(backend: .libimobiledevice)", "UserDefaults.standard.minimuxerGatewayBackend"):
            self.pon("a.swift", "let y = 1\n" + malo)
            self.assertEqual(len(revisar_codigo.prohibido(self.sitio)), 1, malo)
        self.pon("a.swift", "// libimobiledevice abre un puerto\npublic let cual: GatewayBackend = .idevice")
        self.assertEqual(revisar_codigo.prohibido(self.sitio), [])
        self.pon("a.swift", "UIPasteboard.general.string = rawContent\nUIPasteboard.general.string = cert.serialNumber")
        self.assertEqual(len(revisar_codigo.portapapeles(self.sitio)), 1)
        self.pon("es.lproj/L.strings", '"a" = "1";\n/* otro */\n"b" = "2";\n"a" = "3";')
        self.assertEqual(revisar_codigo.textos_repetidos(self.sitio), ['es.lproj/L.strings: "a" está dos veces'])

    def test_las_guardas_de_los_secretos(self):
        raiz = os.path.dirname(AQUI)
        for x, dice, _ in revisar_codigo.GUARDAS:
            with open(os.path.join(raiz, x), encoding="utf-8") as f:
                bueno = f.read()
            self.pon(x, bueno)
            self.assertEqual(revisar_codigo.guardas(self.sitio), [], x)
            for patron in dice:
                # quitada del todo, o solo escrita en un comentario
                for otro in ("", "// " + "quitada\n"):
                    self.pon(x, re.sub(patron, otro, bueno))
                    salen = revisar_codigo.guardas(self.sitio)
                    self.assertTrue(len(salen) == 1 and salen[0].startswith(x), (x, patron, salen))
            # y en otro orden tampoco: preguntar después de dar no es preguntar
            self.pon(x, "\n".join(reversed(bueno.split("\n"))))
            self.assertEqual(len(revisar_codigo.guardas(self.sitio)), 1, x)
            self.pon(x, bueno)

    def test_lo_que_acaba_en_el_widget(self):
        self.pon("SideStore/Core/Certificates/C.swift", 'let clave = "ALTCertificateID", archivo = "ALTCertificate.p12"')
        self.pon("Shared/Extensions/B.swift", 'let otra = "ALTBeta" // ALTCertificateID va en la app')
        self.assertEqual(revisar_codigo.widget(self.sitio), [])
        for malo in ('let clave = "ALTCertificateID"', 'let a = "x.p12"', "PairingFileManager.shared"):
            self.pon("Shared/Extensions/B.swift", "let otra = 1\n" + malo)
            self.assertEqual(len(revisar_codigo.widget(self.sitio)), 1, malo)

    def test_lo_que_la_app_no_usa(self):
        self.pon("SideStore/Core/Firma/A.swift", 'func usada() {}\nfunc suelta() {}\nfunc deReferencia(_ x: Int) -> Int { x }\nfunc enUnTexto() -> String { "" }')
        self.pon("SideStore/Views/B.swift", 'let a = usada()\nlet b = [1].map(deReferencia)\nlet c = "\\(enUnTexto())" // suelta()')
        self.pon("alestore/motor/Tests/P.swift", "suelta()")
        self.assertEqual(revisar_codigo.sin_llamar(self.sitio), ["SideStore/Core/Firma/A.swift:2: la app no llama nunca a suelta"])

    def test_los_codigos_del_contrato(self):
        self.assertEqual(revisar_codigo.codigos(self.sitio), [])
        errores = [("IPA-001", "ambos"), ("IPA-002", "servidor"), ("CERT-003", "ambos"), ("BACKUP-001", "aparato"), ("BACKUP-002", "aparato")]
        self.pon(revisar_codigo.CONTRATO, json.dumps({"errores": [{"codigo": c, "motor": m} for c, m in errores], "mensajes_de_ios": [{"codigo": "CERT-003"}]}))
        self.pon("SideStore/Core/Firma/Contrato.swift", '"IPA-001": Fallo()')
        self.assertEqual([x.split()[0] for x in revisar_codigo.codigos(self.sitio)], ["BACKUP-001", "BACKUP-002", "IPA-001"])
        self.pon("Shared/Respaldo/R.swift", 'enum Motivo: Int { case incompleto = 1, danado }\nvar codigo: String { "BACKUP-00\\(self.motivo.rawValue)" }')
        self.pon("SideStore/A.swift", 'let a = "IPA-001" // "IPA-003"')
        self.assertEqual(revisar_codigo.codigos(self.sitio), [])
        self.pon("SideStore/A.swift", 'let a = "IPA-001", b = "IPA-003"')
        self.assertEqual([x.split()[:2] for x in revisar_codigo.codigos(self.sitio)], [["SideStore/A.swift:", "IPA-003"]])

    def test_las_preguntas_que_nadie_contesta(self):
        self.assertEqual(revisar_codigo.preguntas(self.sitio), [])
        pide = "protocol P {\n  var suyo: P { get }\n  /// Nada si no hay nadie.\n  func una(_ a: [String: Int], de b: String) async -> Bool?\n  func dos(\n    x: (Int, Int),\n    y: @escaping (Int) -> Void\n  ) async throws\n}"
        bien = ["var suyo: P { self }", "func una(_ otro: [String : Int], de b: String) async -> Bool? { nil }", "func dos(x: (Int, Int), y: @escaping (Int) -> Void) {}"]
        self.pon("SideStore/Core/Operations/PipelineExecutionHandler.swift", pide)
        def con(*lleva):
            self.pon("SideStore/Handlers/PipelineHandler.swift", "final class PipelineHandler: P {\n" + "\n".join(lleva) + "\n}")
            return len(revisar_codigo.preguntas(self.sitio))
        self.assertEqual(con(*bien), 0)
        for i in range(3):
            self.assertEqual(con(*(x for n, x in enumerate(bien) if n != i)), 1, bien[i])
        # contestar sí o no no es contestar sí, no o nada
        self.assertEqual(con(bien[0], bien[1].replace("Bool?", "Bool"), bien[2]), 1)

    def test_el_paso_que_dice_que_si_y_no_hace_nada(self):
        self.assertEqual(revisar_codigo.reparto(self.sitio), [])
        with open(os.path.join(os.path.dirname(AQUI), revisar_codigo.REPARTO), encoding="utf-8") as f:
            bueno = f.read()
        pasos = re.findall(r"^ *case (\.[\w., ]+):\n *loggerType", bueno, re.M)
        self.assertGreater(len(pasos), 30)
        for paso in pasos:
            desde = bueno.index(f"case {paso}:\n")
            for quita, pone in ((" step.execute(parentProgress: progress)", " nada()"), ("let step = try ", "// let step = try ")):
                i = bueno.index(quita, desde)
                self.pon(revisar_codigo.REPARTO, bueno[:i] + pone + bueno[i + len(quita):])
                salen = revisar_codigo.reparto(self.sitio)
                self.assertTrue(len(salen) == 1 and f"el paso {paso} " in salen[0], (paso, quita, salen))
        self.pon(revisar_codigo.REPARTO, bueno)
        self.assertEqual(revisar_codigo.reparto(self.sitio), [])

    def test_este_repositorio_esta_bien(self):
        sale, dice = self.corre(lambda x: revisar_codigo.main(x[0]), os.path.dirname(AQUI))
        self.assertEqual(sale, 0, dice)


class ElRecorrido(Carpeta):
    """Lo que dejó el recorrido por las pantallas, leído por mira.py."""

    def lee(self, *pantallas, prueba="testCadaPantalla"):
        salida = os.path.join(self.sitio, "salida")
        os.makedirs(salida, exist_ok=True)
        self.pon("adjuntos/uno", json.dumps([{"textos": [], "avisos": [], **p} for p in pantallas]))
        self.pon("adjuntos/manifest.json", json.dumps([{"testIdentifier": f"Recorrido/{prueba}()", "attachments": [{"exportedFileName": "uno", "suggestedHumanReadableName": "pantallas_0_" + "A" * 36 + ".json"}]}]))
        return self.corre(lambda x: mira.main(*x), os.path.join(self.sitio, "adjuntos"), salida)

    def test_lo_que_falla_y_lo_que_solo_se_cuenta(self):
        bien = {"pantalla": "Conexión", "textos": ["Usar la VPN local", "/var/mobile/the/files", "group.the.settings"], "fondo": 0.9}
        poco = [{"que": "Letra que cuesta leer", "quien": "Copiar", "medido": "1.0"}, {"que": "Letra que cuesta leer", "quien": "Borrar", "medido": "8.0"}]
        sale, dice = self.lee(bien, {"pantalla": "Conexión", "trozo": 2, "avisos": poco})
        self.assertEqual(sale, 0, dice)
        self.assertIn("1 pantallas abiertas, y 1 trozos más", dice)
        self.assertIn("Copiar (1.0 a 1)", dice)
        self.assertNotIn("Borrar", dice)
        for que, mal in (("una frase en inglés más abajo", [bien, {"pantalla": "Conexión", "trozo": 2, "textos": ["Tap the button"]}]), ("se cerró sola", [bien, {"pantalla": "Perfiles", "cerrada": True}]), ("nada", [])):
            self.assertEqual(self.lee(*mal)[0], 1, que)
        # en las pestañas las noticias y las apps las escribe cada fuente
        self.assertEqual(self.lee({"pantalla": "Novedades", "textos": ["Tap the button"]})[0], 0)
        # y el nombre de un servidor se lo puso su dueño. Lo demás de esa pantalla es de la app
        suyos = ["#14, iDH Server, https://ani.ejemplo.com", "iDH Server"]
        self.assertEqual(self.lee({"pantalla": "Servidores Anisette", "textos": suyos})[0], 0)
        self.assertEqual(self.lee({"pantalla": "Servidores Anisette", "textos": [*suyos, "Tap the button"]})[0], 1)
        self.lee(bien)
        self.assertEqual(self.lee(bien, prueba="testEnOscuro")[0], 1)
        self.assertEqual(self.lee({**bien, "fondo": 0}, prueba="testEnOscuro")[0], 0)


if __name__ == "__main__":
    unittest.main()
