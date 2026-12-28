#!/usr/bin/env python3
"""Dibuja los sonidos de AleStore para iPhone con la misma receta que la tienda web (web/src/partes/sonidos.ts).

Uso: python3 alestore/sonidos/dibujar.py  (deja los son-*.wav en AltStore/Resources)

En la web cada sonido se arma al momento con osciladores. En el iPhone salen como sonidos del sistema,
que piden un archivo, así que aquí se dibujan una vez con las mismas notas.
"""
import pathlib
import wave

import numpy as np

RITMO = 44100
# Una nota: tono al empezar y al terminar (Hz), cuándo entra, cuánto dura (s), volumen y forma de onda.
NOTAS = {
    "gota": [(430, 760, 0, 0.09, 0.2), (860, 1480, 0.008, 0.05, 0.05)],
    "toque": [(330, 190, 0, 0.1, 0.34, "triangle"), (1320, 1280, 0, 0.07, 0.06), (2090, 2070, 0.004, 0.04, 0.025)],
    "clic": [(1240, 880, 0, 0.035, 0.13, "triangle"), (3100, 2500, 0, 0.012, 0.03)],
    "roce": [(1750, 1500, 0, 0.018, 0.06)],
    "enciende": [(587, 590, 0, 0.09, 0.13), (880, 884, 0.06, 0.16, 0.13)],
    "apaga": [(880, 876, 0, 0.09, 0.11), (587, 580, 0.06, 0.16, 0.11)],
    "bien": [(659, 660, 0, 0.3, 0.15), (988, 989, 0.09, 0.36, 0.14), (1319, 1320, 0.18, 0.7, 0.15), (2637, 2640, 0.18, 0.4, 0.03)],
    "mal": [(311, 300, 0, 0.16, 0.2, "triangle"), (233, 222, 0.13, 0.26, 0.2, "triangle")],
}
# La gota sube de tono con cada pestaña. La web tiene cuatro; la app, cinco.
ESCALA = [1, 9 / 8, 5 / 4, 3 / 2, 5 / 3]
SILENCIO = 0.0001  # desde donde sube y hasta donde baja el volumen, como en la web
ATAQUE = 0.003


def nota(de, a, en, dura, fuerza, onda="sine", k=1.0):
    t = np.arange(int(round(dura * RITMO))) / RITMO
    # el tono resbala de `de` a `a` en el primer 70 % y ahí se queda
    resbala = 0.7 * dura
    tono = de * k * (a / de) ** np.minimum(t / resbala, 1)
    fase = 2 * np.pi * np.cumsum(tono) / RITMO
    forma = np.sin(fase) if onda == "sine" else (2 / np.pi) * np.arcsin(np.sin(fase))
    sube = SILENCIO * (fuerza / SILENCIO) ** np.minimum(t / ATAQUE, 1)
    baja = fuerza * (SILENCIO / fuerza) ** np.clip((t - ATAQUE) / (dura - ATAQUE), 0, 1)
    volumen = np.where(t < ATAQUE, sube, baja)
    return int(round(en * RITMO)), forma * volumen


def sonido(nombre, k=1.0):
    partes = [nota(*n, k=k) for n in NOTAS[nombre]]
    largo = max(i + len(x) for i, x in partes) + int(0.005 * RITMO)
    s = np.zeros(largo)
    for i, x in partes:
        s[i:i + len(x)] += x
    return s


def main():
    crudos = {f"gota-{i}": sonido("gota", k) for i, k in enumerate(ESCALA)}
    crudos.update({n: sonido(n) for n in NOTAS if n != "gota"})
    tope = max(np.abs(s).max() for s in crudos.values())
    destino = pathlib.Path(__file__).resolve().parents[2] / "AltStore" / "Resources"
    for nombre, s in sorted(crudos.items()):
        pico = np.abs(s).max()
        # La web pasa todo por un compresor que acerca los suaves a los fuertes. Aquí se hace con una curva fija:
        # el más fuerte queda a -1 dB y los demás conservan su orden, algo más cerca.
        s = s / pico * 0.89 * (pico / tope) ** 0.75
        with wave.open(str(destino / f"son-{nombre}.wav"), "wb") as w:
            w.setnchannels(1)
            w.setsampwidth(2)
            w.setframerate(RITMO)
            w.writeframes((s * 32767).astype("<i2").tobytes())
        print(f"son-{nombre}.wav  {len(s) / RITMO * 1000:4.0f} ms  pico {20 * np.log10(np.abs(s).max()):6.1f} dB")


if __name__ == "__main__":
    main()
