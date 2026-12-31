#!/usr/bin/env python3
"""Qué hace el firmador heredado (SideSign @752d1ef, tal cual) en siete casos, revisado por el motor de la tienda.
Las apps, el certificado y los perfiles son inventados. Uso: heredado.py CARPETA_DE_MUESTRAS NUCLEO COMPARAR CARPETA_CON_EL_CERTIFICADO"""
import datetime, json, os, plistlib, shutil, subprocess, sys, tempfile, uuid
muestras, nucleo, comparar, aqui = map(os.path.abspath, sys.argv[1:5])
def perfil(sale, patron, permisos={}):
    ahora = datetime.datetime.now(datetime.timezone.utc).replace(tzinfo=None, microsecond=0)
    x = {"Name": f"P {patron}", "UUID": str(uuid.uuid4()), "CreationDate": ahora, "ExpirationDate": ahora + datetime.timedelta(days=6), "LocalProvision": True,
         "TeamName": "Prueba", "TeamIdentifier": ["ABCDE12345"], "DeveloperCertificates": [open(f"{aqui}/c.der", "rb").read()], "ProvisionedDevices": ["00008110-000A"],
         "Entitlements": {"application-identifier": f"ABCDE12345.{patron}", "com.apple.developer.team-identifier": "ABCDE12345", "get-task-allow": True,
                          "keychain-access-groups": ["ABCDE12345.*"], **permisos}}
    plistlib.dump(x, open(f"{aqui}/x.plist", "wb"))
    subprocess.run(["openssl", "cms", "-sign", "-binary", "-nodetach", "-in", "x.plist", "-signer", "c.pem", "-inkey", "k.pem", "-outform", "DER", "-out", sale], cwd=aqui, check=True)
G = {"com.apple.security.application-groups": ["group.com.prueba.app.ABCDE12345"]}
perfil("app.mobileprovision", "com.prueba.app", G); perfil("w.mobileprovision", "com.prueba.app.widget", G)
perfil("ind.mobileprovision", "com.prueba.indicios", {"com.apple.security.application-groups": ["group.com.prueba.indicios"]})
perfil("comodin.mobileprovision", "*", {"com.apple.developer.associated-domains": "*"})
programa = open(f"{muestras}/indicios/App", "rb").read()
def biblioteca(app, ruta, nombre):
    os.makedirs(f"{app}/{ruta}"); open(f"{app}/{ruta}/{nombre}", "wb").write(programa)
    plistlib.dump({"CFBundleExecutable": nombre, "CFBundleIdentifier": f"org.lib.{nombre}"}, open(f"{app}/{ruta}/Info.plist", "wb"))
def caso(que, muestra, perfiles, cambia=lambda a: None):
    with tempfile.TemporaryDirectory() as d:
        app = f"{d}/Payload/A.app"; shutil.copytree(f"{muestras}/{muestra}", app); cambia(app)
        shutil.copytree(f"{d}/Payload", f"{d}/antes/Payload")
        r = subprocess.run([comparar, app, "c.p12", *perfiles], cwd=aqui, capture_output=True, text=True)
        print(f"\n## {que}")
        if r.returncode: print("  no firmó:", r.stdout.strip()[:300]); return
        subprocess.run(["zip", "-qr", "f.ipa", "Payload"], cwd=d, check=True); subprocess.run(["zip", "-qr", "../o.ipa", "Payload"], cwd=f"{d}/antes", check=True)
        v = json.loads(subprocess.run([nucleo, "verificar"], input=json.dumps({"paquete": f"{d}/f.ipa", "original": f"{d}/o.ipa", "aparato": True}), capture_output=True, text=True).stdout)
        print("  la revisión pasa:", "sí" if v["bien"] else "NO")
        for p in v["partes"]:
            mal = [f"{x['que']}: {x['detalle']}" for x in p["revisiones"] if not x["bien"] and x["grave"]]
            print(f"  {p['ruta']} [{p['tipo']}] permisos={json.dumps({k: x for k, x in (p['permisos'] or {}).items() if k not in ('com.apple.developer.team-identifier', 'get-task-allow', 'keychain-access-groups')}, ensure_ascii=False)}")
            for m in mal: print("     FALLA", m)
W = "PlugIns/W.appex"
caso("0. App y widget sencillos", "capacidades", ["app.mobileprovision", "w.mobileprovision"])
caso("1. Una biblioteca dentro de la extensión", "capacidades", ["app.mobileprovision", "w.mobileprovision"], lambda a: biblioteca(a, W + "/Frameworks/Dentro.framework", "Dentro"))
caso("2. Una biblioteca de la app que se llama como la extensión", "capacidades", ["app.mobileprovision", "w.mobileprovision"], lambda a: biblioteca(a, "Frameworks/W.framework", "W"))
caso("3. Un permiso que la app no declara, añadido a mano y ya en el perfil", "indicios", ["ind.mobileprovision"])
def mover(a): os.makedirs(f"{a}/Extensions"); shutil.move(f"{a}/{W}", f"{a}/Extensions/W.appex")
caso("4. La extensión en Extensions/, donde van las de iOS 16", "capacidades", ["app.mobileprovision", "w.mobileprovision"], mover)
def java(a): os.makedirs(f"{a}/java"); open(f"{a}/java/Hola.class", "wb").write(bytes([0xca, 0xfe, 0xba, 0xbe, 0, 0, 0, 0x34, 0, 9]) + b"\7" * 300)
caso("5. Un archivo .class de Java entre los recursos", "capacidades", ["app.mobileprovision", "w.mobileprovision"], java)
caso("6. Un perfil comodín", "capacidades", ["comodin.mobileprovision"])
caso("7. La extensión se queda sin perfil propio", "capacidades", ["app.mobileprovision"])
