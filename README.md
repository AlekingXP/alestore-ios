# AleStore para iPhone

La app de la tienda [AleStore](https://tiendastoreios.ale-king-xp.net). Firma las apps con la cuenta de Apple de cada persona, las instala desde el propio iPhone y las renueva, ella incluida.

**Es una modificación de [SideStore](https://github.com/SideStore/SideStore)** (a su vez basada en [AltStore](https://github.com/rileytestut/AltStore)), hecha a partir de su versión [`a6cb0e7`](https://github.com/SideStore/SideStore/commit/a6cb0e7) del 26 de diciembre de 2026. No es una versión oficial de SideStore ni la respalda su equipo. Los errores de AleStore se reportan aquí, no allá.

## Qué necesita

- iOS 15 o más nuevo y una cuenta de Apple. Con la gratuita, las apps vencen a los 7 días y caben 3 por iPhone, contando esta.
- [WireGuard](https://apps.apple.com/app/id1441195209), gratis en la App Store. LocalDevVPN salió de la App Store en diciembre de 2026.
- Emparejar el iPhone una vez. Desde iOS 27 se hace en el mismo iPhone; antes hace falta una computadora.

## Qué cambia frente a SideStore

- Nombre, ícono, colores y textos en español.
- La tienda que trae puesta es la de AleStore.
- Se identifica como `net.ale-king-xp.alestore` y abre enlaces `alestore://`, para no chocar con SideStore si están las dos.
- La entrada a la cuenta de Apple usa de fábrica un servidor de la comunidad de SideStore (`new.ani.sidestore.io`), sin alternar entre varios.
- La app no se borra a sí misma de su lista aunque la tienda no la publique.

La lista exacta es `git diff a6cb0e7`.

## Qué sale del iPhone

- **La clave de Apple** va a Apple. No pasa por AleStore.
- **Los datos con que Apple reconoce el aparato** se piden al servidor `new.ani.sidestore.io`, de la comunidad de SideStore, o a `mac-ani.jkcoxson.com` si el primero no contesta. Se puede cambiar en Ajustes.
- **La lista de fuentes conocidas y bloqueadas** se lee de `sidestore.io`.
- **El catálogo y las apps** salen de `tiendastoreios.ale-king-xp.net`.

## Compilar

En una Mac con Xcode 27.2: `git clone --recurse-submodules`, luego `git -C Dependencies/SideSign apply "$PWD/alestore/parches/SideSign.patch"` y `make build fakesign ipa`. En GitHub: Actions › AleStore para iPhone › Run workflow.

Al traer cambios de SideStore: `git merge` de su rama `develop`, `python3 alestore/marca.py` y revisar el diff.

## Licencia

[AGPL-3.0](LICENSE), la misma de SideStore. Los avisos de autoría originales se conservan en cada archivo. El README original está en [`alestore/SIDESTORE.md`](alestore/SIDESTORE.md).
