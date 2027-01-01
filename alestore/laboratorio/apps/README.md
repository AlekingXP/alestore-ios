# Pruebas de firma para AleStore

Ocho apps de iPhone hechas con XcodeGen y una app Flutter. Son propias y sus datos son inventados. Sirven para comprobar el análisis de compatibilidad de firma de AleStore: qué pide cada app, qué autoriza el perfil y qué queda después de firmar. La D, además, se prueba a sí misma en el iPhone: si sus datos sobreviven a cerrarla, reiniciar, renovar, respaldar, restaurar, desactivar y activar.

Los pasos son para una Mac. Qué se ha compilado y probado, y qué no, está en [Límites](#límites).

## Escenarios

`PREFIJO` y `GRUPO` son los valores de tu `Ajustes.xcconfig`.

| | Objetivos | Identificadores | Permisos que pide | Qué ejercita |
|---|---|---|---|---|
| A | PruebaA | `PREFIJO.a` | ninguno | El caso base: una app sin capacidades adicionales. |
| B | PruebaB, PruebaBWidget | `PREFIJO.b`, `PREFIJO.b.widget` | ninguno | Una extensión de WidgetKit que no comparte datos. AleStore tiene que encontrarla y firmarla aparte. |
| C | PruebaC | `PREFIJO.c` | App Groups | `com.apple.security.application-groups` en la app. |
| D | PruebaD, PruebaDWidget | `PREFIJO.d`, `PREFIJO.d.widget` | App Groups en los dos | App y widget leen el mismo contador y los mismos archivos. Siembra datos de prueba y dice cuáles siguen enteros después de cada cosa que se le haga. |
| E | PruebaE | `PREFIJO.e` | `aps-environment` | Avisos push, una capacidad que el perfil de prueba no tiene. Su `Info.plist` declara además el modo en segundo plano `remote-notification`. |
| F | PruebaF, PruebaFWidget, PruebaFCompartir, PruebaFAviso | `PREFIJO.f`, `.f.widget`, `.f.compartir`, `.f.aviso` | App Groups en la app, el widget y compartir. Nada en la de avisos | Varias extensiones con permisos distintos entre sí. |
| G | Runner, generado por Flutter | `PREFIJO.pruebag` | ninguno | Un paquete de Flutter, con marcos (frameworks) dentro. |
| H | PruebaH | `PREFIJO.h` | `com.apple.developer.ubiquity-kvstore-identifier` | iCloud clave-valor. Solo existe en identificadores explícitos y su valor lleva el equipo y el identificador exacto. |
| I | PruebaI | `PREFIJO.i` | ninguno | Una app que cabe en un perfil comodín. |

Cada app muestra al abrir su letra, su identificador, las comprobaciones de su escenario y el perfil con el que quedó firmada: nombre, si es explícito o comodín y qué permisos autoriza. Esa última parte la lee de `embedded.mobileprovision`, el perfil que va dentro del propio paquete.

Las ocho apps de XcodeGen salen de un solo `project.yml`. El código común está en `Fuentes/Comun`, la pantalla de cada tipo de app en `Fuentes/Apps`, las extensiones en `Fuentes/Extensiones` y la lógica con que D se prueba a sí misma en `Fuentes/Laboratorio`, sin nada de pantallas. Los permisos de cada objetivo están en `Permisos/`, en un archivo que se llama igual que el objetivo. Los objetivos sin archivo no piden nada.

Dos cosas no están en el repositorio y aparecen en `generado/` al compilar. Los `Info.plist` los escribe XcodeGen a partir de `project.yml`. `Ajustes.swift` lo escribe `construir.sh` con el nombre de tu grupo, para que quede dentro del programa de C, D y F como en cualquier app que usa App Groups, sin dejarlo fijo en el código.

## Requisitos

- macOS con Xcode 15 o posterior. Los widgets usan `containerBackground`, que llegó con el SDK de iOS 17.
- La plataforma iOS instalada en Xcode. Se instala desde los ajustes de Xcode o con `xcodebuild -downloadPlatform iOS`. Sin ella, `xcodebuild` no deja compilar para «Any iOS Device».
- XcodeGen: `brew install xcodegen`.
- Para el escenario G, Flutter con soporte de iOS. `flutter doctor` dice si falta algo.
- Para firmar e instalar: una cuenta de Apple Developer, un certificado y un iPhone registrado en la cuenta.

## Compilar

```sh
cd alestore/pruebas-ios
cp Ajustes.xcconfig.ejemplo Ajustes.xcconfig
```

Abre `Ajustes.xcconfig` y pon tu identificador de equipo, tu prefijo y tu App Group. Ese archivo no se sube al repositorio. Si no lo creas, `construir.sh` copia el de ejemplo y avisa: los paquetes salen con identificadores inventados que ningún perfil explícito tuyo va a cubrir.

```sh
./construir.sh             # los ocho escenarios de XcodeGen
./construir.sh D F         # solo algunos
./construir.sh proyecto    # solo genera el proyecto, sin compilar
G/crear.sh                 # el escenario G
```

Sin un Mac propio también se puede: estas mismas apps están copiadas en el repositorio público `alestore-ios`, en `alestore/laboratorio/apps`, y su flujo «Laboratorio de firma» las compila y las prueba en los Mac gratuitos de GitHub. Se copian con `pnpm contrato ruta-de-alestore-ios`; el original es esta carpeta.

`construir.sh` genera el proyecto con `xcodegen`, compila cada escenario dos veces con `xcodebuild` y deja en `salida/`:

- `X-sin-firma.ipa` y `X-firma-local.ipa`, donde X es la letra del escenario.
- `X-sin-firma.permisos.txt` y `X-firma-local.permisos.txt`: lo que `codesign` lee en la app y en cada extensión del paquete.

Los registros completos de `xcodebuild` quedan en `compilado/registros/`. Si falta `xcodegen` o `xcodebuild`, el guion se detiene y dice cuál.

`G/crear.sh` crea la app con `flutter create` en `G/app`, sustituye `lib/main.dart` por `G/main.dart`, la compila con `flutter build ios --release --no-codesign` y la empaqueta en `Payload/`. Deja `G-sin-firma.ipa` y `G-firma-local.ipa`. Cada vez borra `G/app` y lo genera de nuevo.

Para abrir los escenarios en Xcode, ejecuta `./construir.sh proyecto` y abre `PruebasAleStore.xcodeproj`. `xcodegen generate` a secas falla mientras no exista `generado/Ajustes.swift`. Con tu equipo en `Ajustes.xcconfig`, Xcode puede firmar e instalar cada esquema por su cuenta. Sirve de control: si un escenario funciona instalado desde Xcode y deja de funcionar al pasar por AleStore, la diferencia está en la firma de AleStore.

## Cómo se prueba D a sí misma

Al abrirla por primera vez deja datos inventados en `Documents`, en `Library` y en la carpeta del grupo. Salen todos de un número al azar, la semilla:

- archivos ocultos, vacíos, con tildes y espacios, y uno de 5 MB
- una carpeta oculta con más cosas dentro, una vacía y un enlace
- una base SQLite con parte de sus filas todavía en el archivo `-wal`
- un valor en `UserDefaults` y otro en el llavero

Al lado queda un manifiesto con el SHA-256 de cada archivo. La app lo recalcula todo al abrir y al pulsar «Comprobar los datos», y dice por su nombre qué falta, qué cambió y qué sobra.

También lleva un historial, y de él saca qué pasó desde la última vez:

| Lo que pasó | Cómo lo sabe |
|---|---|
| Se reinició el iPhone | La hora de arranque es otra, por más de dos minutos |
| Se instaló encima | iOS la puso en otra carpeta, con los mismos datos |
| Se renovó la firma | El perfil de dentro vence otro día, y no fue por restaurar ni activar, que también firman otra vez. Si AleStore solo cambia el perfil, sin instalar, el de dentro no cambia: se nota cuando pasa su fecha y la app sigue abriendo |
| Se restauró un respaldo | Los archivos son copias, porque el disco les dio otro número. El historial del llavero, que no entra en los respaldos, dice si los datos volvieron atrás |
| Se desactivó y se activó | Son copias y además la carpeta de la app es nueva. Si lo que vuelve es más viejo que lo último que se hizo, lo da por malo |
| Volvió sin sus datos | El llavero la recuerda y no hay nada suyo |

«Respaldar y restaurar» solo sale bien si entre las dos cosas se cambiaron los datos con «Cambiar los datos». Sin eso, que estén enteros no demuestra que hayan vuelto.

La lógica está en `Fuentes/Laboratorio` y no usa UIKit. Se prueba en Linux o en un Mac:

```sh
./probar-logica.sh         # con un iPhone de mentira que se reinicia, se respalda bien y mal, y se restaura
./con-el-respaldo.sh       # con el motor de respaldos de la app de AleStore. Fuera de su repositorio, dale su carpeta
```

## En un simulador

```sh
./simulador.sh             # qué nombre del grupo abre con cada firma
./simulador.sh pantalla    # toca la pantalla: que el widget lea lo que escribió la app, lo que D dice de sus datos, y que se pueda leer y tocar
./simulador.sh datos       # cierra la app, reinicia el simulador, y respalda, restaura, quita y pone la app copiando sus carpetas
```

`datos` prueba también un respaldo que se salta lo oculto y una app que vuelve sin sus datos: las dos veces D tiene que decir que está mal.

La última parte de `pantalla` es la revisión de accesibilidad de Apple. A veces se queja de piezas que son de iOS: antes de cambiar nada, mira en el resultado qué pieza señala.

### El mismo grupo con distintas firmas

Corre PruebaD cinco veces. El código no cambia: siempre lleva escrito `GRUPO`. Cambia lo que declara la firma y lo que se le dice a la app.

| Firma | Qué tiene que pasar |
|---|---|
| El grupo con su nombre | Abre el del código |
| El grupo con el equipo detrás, y nadie avisa a la app | No abre ninguno: es lo que ve una app que solo conoce su nombre |
| Lo mismo, pero el perfil dice el nombre nuevo | Abre el del perfil |
| Lo mismo, pero lo dice `ALTAppGroups` en el Info.plist | Abre el del Info.plist |
| Sin grupo | No abre ninguno |

En un simulador no hay certificados ni perfiles de verdad: el perfil de la tercera fila es un archivo de texto con el nombre del grupo. Esto prueba qué contesta iOS según lo que declara el programa. No prueba una firma.

## Las dos variantes de cada paquete

`X-sin-firma.ipa` se compila con `CODE_SIGNING_ALLOWED=NO`. Como no hay firma, los permisos de `Permisos/` no viajan dentro del paquete. Así llegan muchos IPA que salen de integración continua.

`X-firma-local.ipa` se compila con firma local ad hoc: `CODE_SIGN_IDENTITY=-`, `CODE_SIGNING_REQUIRED=NO` y `CODE_SIGNING_ALLOWED=YES`. El guion añade `AD_HOC_CODE_SIGNING_ALLOWED=YES` y `CODE_SIGN_STYLE=Manual`, y deja vacíos el equipo y el perfil para que Xcode no los pida. No hay certificado ni perfil, pero la firma de cada programa lleva dentro los permisos de su objetivo. Esta es la variante que deja a AleStore leer lo que la app pide, porque el motor saca los permisos de la firma de cada programa (`nucleo/src/ipa.rs`). No se puede instalar tal cual: hay que firmarla con AleStore.

Después de compilar la variante con firma local, `construir.sh` comprueba con `codesign` que la firma de cada pieza trae las claves de su archivo de `Permisos/`. Si Xcode rechaza la firma ad hoc o la deja sin permisos, el guion firma una copia del paquete sin firma con `codesign --sign -` y los mismos permisos, y dice por cuál de los dos caminos salió. Si tampoco así quedan los permisos, se detiene y no entrega ese paquete.

Los archivos `.permisos.txt` son la referencia para comparar: lo que AleStore diga que la app pide tiene que coincidir con lo que hay en `X-firma-local.permisos.txt`.

## Qué crear en la cuenta de Apple Developer

Todo se hace en developer.apple.com, en «Certificates, Identifiers & Profiles», o dejando que Xcode lo gestione con la firma automática. No hace falta nada fuera de esos dos caminos.

| Qué | Escenarios | Detalle |
|---|---|---|
| Un App Group con el nombre de `GRUPO` | C, D, F | Se crea en Identifiers, tipo App Groups. |
| App ID explícito `PREFIJO.c` | C | Con App Groups activado y el grupo asignado. |
| App ID explícitos `PREFIJO.d` y `PREFIJO.d.widget` | D | Los dos con App Groups y el mismo grupo. |
| App ID explícito `PREFIJO.e` | E | Sin Push Notifications. Así el perfil no trae `aps-environment` y AleStore tiene que notarlo. |
| App ID explícitos `PREFIJO.f`, `PREFIJO.f.widget`, `PREFIJO.f.compartir` y `PREFIJO.f.aviso` | F | Los tres primeros con App Groups y el grupo. El último sin capacidades. |
| App ID explícito `PREFIJO.h` | H | Con iCloud activado. El escenario solo usa clave-valor, que no pasa por contenedores. |
| App ID comodín `PREFIJO.*` | A, B, G, I | También sirve para las pruebas negativas de C, E y H. |
| Un perfil por cada App ID | todos | De desarrollo o ad hoc, con tu certificado y tu iPhone. |

Para el control positivo de E, activa Push Notifications en `PREFIJO.e` y genera otro perfil. Guarda los dos: con uno la app es incompatible y con el otro no.

Un App ID comodín no admite App Groups, avisos push ni iCloud. Por eso C, D, E, F y H necesitan identificadores explícitos, y por eso un perfil comodín sirve de prueba negativa para ellos.

Con una cuenta gratuita, Apple no da avisos push ni iCloud. Es lo que recoge la tabla `NO_GRATIS` de `nucleo/src/ipa.rs`. El control positivo de E y el escenario H necesitan una cuenta de pago.

## Qué debería decir AleStore

Por cada capacidad hay tres datos: si la app la pide (la firma del programa la trae), si el perfil la autoriza y el resultado.

Con cualquier `X-sin-firma.ipa`, AleStore no puede saber qué pide la app. Nunca puede decir «compatible»: dice «no verificado», o «requiere configuración» si ve un indicio. `A-sin-firma.ipa` y `C-sin-firma.ipa` no declaran nada ninguna de las dos, y solo la segunda necesita el grupo.

Lo único que trae un paquete sin firma son indicios. En C, D y F, el nombre del grupo va escrito dentro de cada programa que lo usa. En E, el `Info.plist` declara `remote-notification`. H no deja ninguno, porque iCloud clave-valor no nombra un contenedor. AleStore puede enseñar esos indicios y apoyarse en ellos, pero un indicio no es una declaración: hasta probarlo en el iPhone no se sabe.

Con los paquetes `X-firma-local.ipa`:

| Paquete | Perfil | Capacidad | La pide | El perfil la autoriza | Resultado esperado |
|---|---|---|---|---|---|
| A | comodín | ninguna | no | no aplica | Sin verificar (`ENT-001`): va firmada sin ningún permiso. |
| B | comodín, para la app y para el widget | ninguna | no | no aplica | Sin verificar, por lo mismo. El informe nombra el widget como una pieza aparte. |
| C | explícito de `PREFIJO.c` con el grupo | App Groups | sí | sí | Compatible. |
| C | comodín | App Groups | sí | no | Incompatible: la app perdería App Groups. |
| D | explícitos de la app y del widget, con el grupo | App Groups | sí, los dos | sí, los dos | Compatible. |
| D | explícito con el grupo para la app, comodín para el widget | App Groups | sí, los dos | la app sí, el widget no | Incompatible en el widget. La app sola conservaría el grupo. |
| E | explícito de `PREFIJO.e` sin push, o comodín | avisos push | sí | no | Incompatible. Es el caso que tiene que detectar antes de firmar. |
| E | explícito de `PREFIJO.e` con push | avisos push | sí | sí, si el valor coincide | Compatible con un perfil de desarrollo, que dice `development` igual que la app. Un perfil ad hoc dice `production` y el valor ya no coincide. |
| F | uno por pieza, con el grupo en la app, el widget y compartir | App Groups | sí en tres piezas, no en la de avisos | sí | Compatible en las tres que piden el grupo. Sin verificar en general, por la de avisos. |
| F | falta el perfil de una extensión | cualquiera | sí | no hay perfil | No se puede firmar: ningún perfil cubre esa extensión. |
| G | comodín | ninguna | no | no aplica | Compatible. |
| H | explícito de `PREFIJO.h` con iCloud | iCloud clave-valor | sí | sí | Compatible si `EQUIPO` es el equipo del perfil. Si la app se compiló con otro equipo, el valor no coincide. |
| H | comodín | iCloud clave-valor | sí | no | Incompatible. |
| H | explícito de otra app | cualquiera | sí | no cubre el identificador | No se puede firmar con ese perfil. |
| I | comodín | ninguna | no | no aplica | Sin verificar, como A. |
| I | explícito de `PREFIJO.i` | ninguna | no | no aplica | Sin verificar, como A. |

`con-la-tienda.py` lo comprueba: pasa cada paquete por el motor con perfiles inventados, lo firma y lo revisa. Se corrió el 31 de diciembre de 2026 con las ocho apps compiladas por Xcode 27 y todas salieron como dice la tabla. **La tabla cambió ese día:** antes decía «Compatible» para A, B e I. Al medirlo salió «Sin verificar», y es lo correcto. Xcode deja en ellas una firma local sin ningún permiso, y eso no se distingue de una app a la que se los quitaron por el camino.

Las filas de E con perfil ad hoc y de H con otro equipo son casos de valor: la clave está en el perfil, pero el valor que trae la app no es el que el perfil admite. AleStore puede ajustar el valor al del perfil y avisar, o marcarlo incompatible. Lo que no vale es firmar con el valor de la app sin decir nada.

«Compatible» en esta tabla quiere decir compatible con el perfil. Que el paquete se instale y que la función ande son dos comprobaciones más, y solo se pueden hacer en el iPhone.

## Comprobar en el iPhone

### La app D, paso a paso

Arriba, la pantalla separa lo que no está bien, lo que falta por probar y lo que está bien. Cada cosa por probar dice qué hacer.

1. Firma `D-firma-local.ipa` con AleStore, con los perfiles de `PREFIJO.d` y `PREFIJO.d.widget` y el grupo en los dos, e instálala. Con una cuenta gratuita, desde la app de AleStore.
2. Ábrela. Tienen que salir bien «Firma e instalación», «Carpeta compartida» y «Datos de prueba enteros».
3. Pulsa «Sumar uno» tres veces, pon el widget «Prueba D» en la pantalla de inicio y vuelve. Sale bien «El widget lee lo mismo».
4. Ciérrala desde el selector de apps y ábrela: «Cerrar y volver a abrir».
5. Apaga el iPhone, enciéndelo y ábrela: «Reiniciar el iPhone».
6. Haz un respaldo de Prueba D en AleStore. Ábrela y pulsa «Cambiar los datos»: la generación pasa a la 2. Restaura el respaldo en AleStore y ábrela: vuelve a la 1 y sale bien «Respaldar y restaurar».
7. Desactívala en AleStore, actívala y ábrela: «Desactivar y activar».
8. Renuévala en AleStore y ábrela: «Renovar la firma». Con una cuenta gratuita puede no salir hasta que pasen los siete días del primer perfil.
9. Pulsa «Compartir el resultado» y guarda el archivo. Es la evidencia de la prueba. Lleva el modelo, la versión de iOS, cada comprobación y el historial, sin la cuenta, el equipo ni el identificador del iPhone.

Ese archivo lo suma `alestore/scripts/metricas.py`: `--fisico=app:PruebaD-resultado.json` si la firmó la app, y `--fisico=tienda:…` si la firmó la tienda.

### El contador compartido (C, D y F)

1. Abre la app. En «App Group» sale una de estas tres:
   - «App Group disponible»: abre el nombre que lleva el código.
   - «App Group con otro nombre»: ese no abre y el de la firma sí. Es lo normal con una cuenta gratuita.
   - «App Group no disponible»: no abre ninguno.

   Debajo está cada nombre que la app conoce, de dónde lo sacó (código, Info.plist o perfil) y si abre.
2. Pulsa «Sumar uno» tres veces. El contador queda en 3.
3. En D y en F, añade su widget a la pantalla de inicio. Debe mostrar 3. El de D dice además si vio enteros los archivos compartidos.
4. Vuelve a la app. Una fila nueva dice que el widget leyó 3, y cuándo. Lo escribió el propio widget en la carpeta del grupo: es la prueba de que los dos entran a la misma.
5. Suma otra vez. El widget pasa a 4. Puede tardar unos segundos.

Si el grupo no quedó en la firma:

- En la app sale «App Group no disponible», cada nombre dice «no abre» y no hay botón para sumar. La app no se cierra.
- El widget muestra «App Group no disponible» en lugar del número.
- Si solo lo perdió el widget, la app cuenta con normalidad, el widget muestra «App Group no disponible» y en la app nunca aparece lo que leyó.

Al final de la pantalla, «Perfil de la firma» dice qué perfil trae el paquete y qué permisos autoriza. Si `com.apple.security.application-groups` está en esa lista y aun así sale «App Group no disponible», el perfil lo permitía y la firma no lo conservó.

### Los demás escenarios

| | Si la capacidad quedó | Si no quedó |
|---|---|---|
| A, B, G, I | La app abre. En B, el widget «Prueba B» muestra la hora en que se cargó. | No aplica: no piden nada. |
| C | «App Group disponible» y el contador suma. | «App Group no disponible». |
| E | «Avisos push disponibles». Necesita conexión a internet. | «Avisos push no disponibles», con el motivo que da el sistema. |
| F | El contador suma en la app, sale en el widget y también en la hoja de compartir: comparte una página desde Safari o un texto seleccionado y elige «Prueba F». El aviso local abre la extensión de avisos al mantenerlo pulsado. | La pieza que perdió el grupo muestra «App Group no disponible». Las demás siguen igual. |
| H | «Identificador explícito» en la sección del perfil e «iCloud clave-valor disponible». El iPhone necesita una sesión de iCloud. | «iCloud clave-valor no disponible». |

En I, la sección del perfil debe decir «Identificador comodín».

## Límites

- Los ocho escenarios de XcodeGen se compilaron en un Mac de GitHub con Xcode 27 el 31 de diciembre de 2026, en sus dos variantes. **Era la D de antes, la 1.0, que solo tenía el contador.** La 1.1, que es la que describe este documento, se escribió sin un Mac: su lógica pasa sus pruebas en Linux, y sus pantallas, su widget y `simulador.sh datos` están por compilar y correr. El G, de Flutter, sigue sin compilarse para iOS: solo se revisó con `dart analyze`.
- Xcode acepta la firma ad hoc para iOS con estos ajustes, también con permisos que normalmente piden un perfil. El segundo camino de `construir.sh`, con `codesign`, no hizo falta.
- Para completar las pruebas faltan un iPhone y una cuenta de Apple. Para avisos push e iCloud, de pago.
- La comprobación de iCloud del escenario H usa `synchronize()`. La documentación de Apple dice que devuelve `false` cuando falta el permiso, pero eso no se probó en un iPhone.
- Un simulador no comprueba firmas ni perfiles, no renueva y da la hora de arranque del Mac. Que D distinga un reinicio, una renovación o un respaldo de AleStore de verdad solo se ve en un iPhone.
- En el simulador solo se comprobó PruebaD, la 1.0, con su widget puesto en la pantalla de inicio. Las demás comprobaciones en pantalla están pensadas para un iPhone de verdad.
- Si tu `GRUPO` mide 15 caracteres o menos, Swift lo guarda de otra forma y puede no verse escrito en el programa. El de ejemplo es más largo.
- Las apps no llevan icono. Salen con el icono en blanco del sistema.
