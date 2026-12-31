#!/usr/bin/env python3
"""Pasa las apps de prueba ya compiladas por el motor de la tienda y compara lo que dice con lo que tiene que decir (README, «Qué debería decir AleStore»).
El certificado y los perfiles son inventados. Uso: con-la-tienda.py CARPETA_CON_LOS_IPA RUTA_DE_alestore-nucleo"""
import datetime, json, os, plistlib, subprocess, sys, tempfile

IPAS, NUCLEO = (os.path.abspath(x) for x in sys.argv[1:3])
D = tempfile.mkdtemp(prefix="alestore-lab-")
GRUPOS, EQUIPO = "com.apple.security.application-groups", "ABCDE12345"
ssl = lambda *a: subprocess.run(["openssl", *a], cwd=D, check=True, capture_output=True)
ssl("req", "-x509", "-newkey", "rsa:2048", "-nodes", "-keyout", "k.pem", "-out", "c.pem", "-days", "30", "-subj", f"/CN=Apple Development: Prueba (XXXXX)/OU={EQUIPO}/O=Prueba",
    "-addext", "keyUsage=critical,digitalSignature", "-addext", "extendedKeyUsage=critical,codeSigning")
ssl("pkcs12", "-export", "-legacy", "-inkey", "k.pem", "-in", "c.pem", "-out", "c.p12", "-passout", "pass:clave")
ssl("x509", "-in", "c.pem", "-outform", "DER", "-out", "c.der")

def nucleo(orden, q): return json.loads(subprocess.run([NUCLEO, orden], input=json.dumps(q), capture_output=True, text=True).stdout)
def perfil(patron, **mas):
    n = f"{len(os.listdir(D))}.mobileprovision"
    ahora = datetime.datetime.now(datetime.timezone.utc).replace(tzinfo=None, microsecond=0)
    permisos = {"application-identifier": f"{EQUIPO}.{patron}", "com.apple.developer.team-identifier": EQUIPO, "get-task-allow": True, "keychain-access-groups": [f"{EQUIPO}.*"], **mas}
    plistlib.dump({"Name": patron, "TeamName": "Prueba", "TeamIdentifier": [EQUIPO], "CreationDate": ahora, "ExpirationDate": ahora + datetime.timedelta(days=20),
                   "DeveloperCertificates": [open(f"{D}/c.der", "rb").read()], "ProvisionedDevices": ["00008110-000A"], "Entitlements": permisos}, open(f"{D}/x.plist", "wb"))
    ssl("cms", "-sign", "-binary", "-nodetach", "-in", "x.plist", "-signer", "c.pem", "-inkey", "k.pem", "-outform", "DER", "-out", n)
    return f"{D}/{n}"

def de(letra, variante): return f"{IPAS}/{letra}-{variante}.ipa"
hay = {x.split("-")[0] for x in os.listdir(IPAS) if x.endswith("-firma-local.ipa")}
# el prefijo y el grupo salen de los propios paquetes
muestra = nucleo("compatibilidad", {"ipa": de("D", "firma-local"), "perfiles": [perfil("*")]})
P = muestra["app"]["identificador"].rsplit(".", 1)[0]
G = next(f["pedido"][0] for f in muestra["compatibilidad"]["capacidades"] if f["id"] == "grupos" and f.get("pedido"))
g, otro, comodin = {GRUPOS: [G]}, {GRUPOS: [f"{G}.{EQUIPO}"]}, lambda: perfil("*")
push, nube = {"aps-environment": "development"}, {"com.apple.developer.ubiquity-kvstore-identifier": f"{EQUIPO}.*"}
partesF = lambda *sin: [perfil(f"{P}.f{x}", **(g if x != ".aviso" else {})) for x in ("", ".widget", ".compartir", ".aviso") if x not in sin]

# paquete, qué perfiles, resultado general, código que tiene que salir. A, B, I y la extensión de avisos de F no piden nada: Xcode las firma aquí sin
# ningún permiso, y eso no se distingue de una app a la que se los quitaron. Por eso no se da por compatible, y se dice.
CASOS = [
    ("A", "comodín", [comodin], {}, "no_verificado", "ENT-001"), ("B", "comodín", [comodin], {}, "no_verificado", "ENT-001"),
    ("C", "explícito con el grupo", [lambda: perfil(f"{P}.c", **g)], {}, "compatible", None), ("C", "comodín", [comodin], {}, "incompatible", "GROUP-002"),
    ("D", "los dos con el grupo", [lambda: perfil(f"{P}.d", **g), lambda: perfil(f"{P}.d.widget", **g)], {}, "compatible", None),
    ("D", "los dos con el grupo renombrado", [lambda: perfil(f"{P}.d", **otro), lambda: perfil(f"{P}.d.widget", **otro)], {}, "incompatible", "GROUP-005"),
    ("D", "el renombrado, confirmado", [lambda: perfil(f"{P}.d", **otro), lambda: perfil(f"{P}.d.widget", **otro)], {"grupos_del_perfil": True}, "advertencias", "GROUP-006"),
    ("D", "con el grupo la app, comodín el widget", [lambda: perfil(f"{P}.d", **g), comodin], {}, "incompatible", "GROUP-003"),
    ("E", "explícito sin avisos", [lambda: perfil(f"{P}.e")], {}, "incompatible", "ENT-002"), ("E", "explícito con avisos", [lambda: perfil(f"{P}.e", **push)], {}, "compatible", None),
    ("F", "uno por pieza", [lambda: partesF()], {}, "no_verificado", "ENT-001"), ("F", "falta el de una extensión", [lambda: partesF(".compartir")], {}, "incompatible", "PROFILE-001"),
    ("H", "explícito con iCloud", [lambda: perfil(f"{P}.h", **nube)], {}, ("compatible", "advertencias", "requiere_configuracion"), None), ("H", "comodín", [comodin], {}, "incompatible", "ENT-002"),
    ("I", "comodín", [comodin], {}, "no_verificado", "ENT-001"), ("I", "explícito", [lambda: perfil(f"{P}.i")], {}, "no_verificado", "ENT-001"),
]
mal = 0
def dice(bien, *x):
    global mal; mal += not bien; print("bien  " if bien else "FALLA ", *x)
for letra, que, hacen, opciones, espera, codigo in CASOS:
    if letra not in hay: continue
    ps = [y for x in hacen for y in (lambda r: r if isinstance(r, list) else [r])(x())]
    r = nucleo("compatibilidad", {"ipa": de(letra, "firma-local"), "perfiles": ps, **opciones})
    if not r.get("ok"): dice(False, letra, que, r.get("codigo"), r.get("error")); continue
    c = r["compatibilidad"]; codigos = [h["codigo"] for h in c["hallazgos"]]
    bien = c["general"] in ((espera,) if isinstance(espera, str) else espera) and (codigo is None or codigo in codigos)
    dice(bien, f"{letra}, {que}: {c['general']}", codigos)
    if c["general"] == "incompatible": continue
    sale = f"{D}/firmado.ipa"
    f = nucleo("firmar", {"ipa": de(letra, "firma-local"), "salida": sale, "p12": f"{D}/c.p12", "clave": "clave", "perfiles": ps, **opciones})
    if not f.get("ok"): dice(False, "   al firmar:", f.get("codigo"), f.get("error")); continue
    v = nucleo("verificar", {"paquete": sale, "original": de(letra, "firma-local")})
    dice(v["bien"], f"   firmada y revisada: {len(v['partes'])} partes, {v['archivos']['iguales']} archivos iguales, {len(v['archivos']['inesperados'])} cambios sin motivo")
for letra in sorted(hay):
    r = nucleo("compatibilidad", {"ipa": de(letra, "sin-firma"), "perfiles": [comodin()]})
    c = r.get("compatibilidad", {})
    # con un indicio (el nombre de un grupo, un modo de avisos) dice qué habría que configurar. Lo que nunca puede decir es «compatible»
    dice(c.get("general") in ("no_verificado", "requiere_configuracion"), f"{letra} sin firma, comodín: {c.get('general', r)}", [h["codigo"] for h in c.get("hallazgos", [])])
subprocess.run(["rm", "-rf", D])
print("todo como se esperaba" if not mal else f"{mal} no salieron como se esperaba")
sys.exit(bool(mal))
