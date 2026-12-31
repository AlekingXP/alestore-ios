//
//  Contrato.swift
//  AleStore
//
//  Lo escribe alestore/scripts/contrato.mjs, en el repositorio de la tienda, a partir de la tabla de su motor de firma.
//  No se edita a mano: los dos motores tienen que decir lo mismo con el mismo código.
//

import Foundation

extension Firma
{
    struct Fallo: Sendable
    {
        let gravedad: String
        let usuario: String
        let tecnica: String
        let componente: String
        /// Qué hacer, dicho a quien usa la app. El panel de la tienda dice otra cosa cuando ahí se arregla de otro modo.
        let recomendacion: String
        /// Quién lo puede decir: `servidor` (la tienda), `aparato` (esta app) o `ambos`.
        let motor: String
        /// De quién es la regla: `apple`, `sidestore`, `alestore`, o `paquete` si es un hecho del archivo.
        let origen: String
    }
    
    struct Capacidad: Sendable
    {
        let id: String
        let nombre: String
        let claves: [String]
        let sinElla: String
        /// Apple la da también a una cuenta gratuita.
        let gratis: Bool
    }
    
    /// Con qué clave se activa un permiso en el portal de Apple, y con qué valor si no basta un sí.
    struct Portal: Sendable
    {
        let id: String
        let valores: [String: String]
    }
    
    enum Contrato
    {
        static let version = 2
        static let huella = "d4b98f382864f293d82f30beb0c8ca9cd09df503dd5f9d9407c205c6b411bd4f"
        static let delSistema: Set<String> = ["application-identifier", "com.apple.developer.team-identifier", "get-task-allow", "beta-reports-active", "previous-application-identifiers"]
        /// Permisos de los que la tabla de Apple por tipo de cuenta no habla.
        static let sinDato: Set<String> = ["com.apple.developer.kernel.increased-memory-limit"]
        
        static let errores: [String: Fallo] = [
            "ENT-001": Fallo(gravedad: "aviso", usuario: "No se pudieron leer las capacidades que esta parte necesita.", tecnica: "Llegó sin firma, o con una firma local que no trae entitlements, así que no declara qué pide. Una app firmada por Apple o por su autor siempre trae alguno. Solo se ven indicios en su código y en su Info.plist.", componente: "analizador", recomendacion: "Es lo normal en una app que llega sin firma. Si algo no le funciona, como los avisos o su widget, busca una copia que conserve la firma de quien la hizo.", motor: "ambos", origen: "paquete"),
            "ENT-002": Fallo(gravedad: "grave", usuario: "El perfil elegido no autoriza todas las capacidades que la app pide.", tecnica: "Un entitlement pedido no está en el diccionario Entitlements del perfil, o su valor no cabe en el que el perfil trae.", componente: "perfil", recomendacion: "Lo que dependa de ellas no funciona. Si el perfil lo pusiste tú, usa uno que las traiga.", motor: "ambos", origen: "apple"),
            "ENT-003": Fallo(gravedad: "grave", usuario: "Lo que quedó en la firma no es lo que se había previsto.", tecnica: "Los entitlements leídos del paquete firmado difieren del plan o no caben en el perfil que lleva dentro.", componente: "verificación", recomendacion: "Vuelve a firmarla. Si se repite, es un error del motor: comparte su informe de firma.", motor: "ambos", origen: "alestore"),
            "ENT-004": Fallo(gravedad: "grave", usuario: "La app pide una capacidad que Apple se reserva.", tecnica: "Es un entitlement privado de Apple. Ningún perfil de terceros lo trae, y iOS no instala una app que lo declare sin esa autorización.", componente: "perfil", recomendacion: "No tiene arreglo con un certificado de desarrollador: la app se firma sin esa capacidad y lo que dependa de ella no funciona.", motor: "ambos", origen: "apple"),
            "ENT-005": Fallo(gravedad: "aviso", usuario: "Una capacidad se ajustó al perfil.", tecnica: "El valor pedido llevaba el prefijo de otro equipo o un entorno distinto; quedó el que el perfil autoriza.", componente: "firma", recomendacion: "Comprueba en la app lo que dependa de ese valor.", motor: "ambos", origen: "apple"),
            "ENT-006": Fallo(gravedad: "aviso", usuario: "Una capacidad depende de algo que está fuera de la app.", tecnica: "El perfil la autoriza, pero también depende de un servidor o de un archivo en un dominio que nombran al equipo y al identificador de la app.", componente: "configuración externa", recomendacion: "Si el equipo o el identificador cambiaron, actualizar esa configuración.", motor: "servidor", origen: "apple"),
            "ENT-007": Fallo(gravedad: "aviso", usuario: "Se concedió una capacidad que la app no declaraba.", tecnica: "La parte llegó sin firma, su código o su Info.plist nombran la capacidad y el perfil la autoriza: se puso en la firma.", componente: "firma", recomendacion: "Comprobarla en el iPhone.", motor: "servidor", origen: "alestore"),
            "ENT-009": Fallo(gravedad: "aviso", usuario: "Hay una capacidad que se puede conceder, si lo confirmas.", tecnica: "La parte llegó sin firma, su código o su Info.plist la dan a entender y el perfil la autoriza. No se pone en la firma sin que quien firma lo confirme.", componente: "firma", recomendacion: "Confírmala solo si sabes que la app la usa. Las delicadas piden además tu clave.", motor: "servidor", origen: "alestore"),
            "ENT-010": Fallo(gravedad: "aviso", usuario: "Tu cuenta de Apple no puede activar una capacidad que la app pide.", tecnica: "El tipo de cuenta no admite esa capacidad en el portal de Apple, así que no entra en el perfil y la firma sale sin ella. Antes se quitaba sin decirlo.", componente: "cuenta", recomendacion: "Lo que dependa de esa capacidad no funciona con esta cuenta. Con una cuenta de pago de Apple Developer sí se puede activar.", motor: "aparato", origen: "apple"),
            "ENT-011": Fallo(gravedad: "grave", usuario: "Apple no puso en el perfil una capacidad que se pidió.", tecnica: "Se activó en el identificador de la app, pero el perfil que Apple devolvió no la trae. Estar registrada en el portal no es estar autorizada.", componente: "perfil", recomendacion: "Volver a intentarlo. Si se repite, esa capacidad no está disponible para esta cuenta o para este identificador.", motor: "aparato", origen: "apple"),
            "ENT-008": Fallo(gravedad: "grave", usuario: "La app trae otra app dentro, y AleStore no la firma.", tecnica: "Una app anidada (de reloj o App Clip) o un programa de dentro lleva permisos propios: necesita su identificador y su perfil, y este motor solo firma la app y sus extensiones.", componente: "paquete", recomendacion: "Subir una versión sin esa parte, o firmarla con las herramientas de Apple.", motor: "servidor", origen: "alestore"),
            "GROUP-001": Fallo(gravedad: "info", usuario: "La app usa App Groups.", tecnica: "Pide com.apple.security.application-groups, o su código nombra un grupo.", componente: "app", recomendacion: "El perfil de la app y el de cada extensión tienen que traer el mismo grupo.", motor: "ambos", origen: "paquete"),
            "GROUP-002": Fallo(gravedad: "grave", usuario: "El perfil no autoriza el grupo que la app pide.", tecnica: "El grupo no está en com.apple.security.application-groups del perfil.", componente: "perfil", recomendacion: "Lo que la app comparte con su widget no funciona. Vuelve a firmarla; si se repite, Apple no da ese grupo a tu cuenta.", motor: "ambos", origen: "apple"),
            "GROUP-003": Fallo(gravedad: "grave", usuario: "La app y su extensión no quedan con el mismo grupo.", tecnica: "Tras ajustar los permisos al perfil de cada parte, una conserva un grupo que la otra no.", componente: "extensión", recomendacion: "Lo que comparten no funciona. Vuelve a firmar la app con todas sus extensiones.", motor: "ambos", origen: "apple"),
            "GROUP-004": Fallo(gravedad: "aviso", usuario: "Hace falta configurar un grupo en Apple Developer.", tecnica: "El código de la app nombra un grupo que el perfil no trae. Como llegó sin firma, no se sabe si lo necesita.", componente: "perfil", recomendacion: "Si la app comparte datos con una extensión: registrar el grupo, activarlo en sus identificadores y generar otra vez los perfiles.", motor: "servidor", origen: "alestore"),
            "GROUP-005": Fallo(gravedad: "grave", usuario: "El grupo que la app pide es el mismo que el perfil trae, pero con otro nombre.", tecnica: "La app declara un grupo y el perfil autoriza ese grupo con el sufijo del equipo añadido (el renombre de una cuenta gratis). Para iOS son identificadores distintos, así que el que la app busca en su código no existe.", componente: "app", recomendacion: "Si el código de la app es tuyo, haz que lea el grupo desde sus propios permisos en vez del nombre fijo, y reconstruye. Si la app es de otro, esa parte no compartirá datos: la firma no puede renombrar lo que la app busca dentro de su código.", motor: "servidor", origen: "sidestore"),
            "GROUP-006": Fallo(gravedad: "aviso", usuario: "La firma lleva el grupo con el nombre que le dio la cuenta, no con el que la app pide.", tecnica: "El perfil autoriza el grupo con el sufijo del equipo y la firma lleva ese. Para iOS es otro grupo: la app lo encuentra si lee su grupo desde sus permisos, y no si lo busca por el nombre fijo.", componente: "firma", recomendacion: "Si la app no encuentra lo que comparte con su widget, es por esto. Si la hiciste tú, haz que lea el nombre del grupo desde su firma.", motor: "ambos", origen: "sidestore"),
            "GROUP-007": Fallo(gravedad: "info", usuario: "El grupo se registró con su nombre original.", tecnica: "Apple dejó registrar en la cuenta el mismo identificador de grupo que la app pide: no hizo falta cambiarle el nombre.", componente: "cuenta", recomendacion: "Nada. La app encuentra su grupo con el nombre que ya conoce.", motor: "aparato", origen: "alestore"),
            "GROUP-008": Fallo(gravedad: "aviso", usuario: "Apple no dejó registrar el grupo con su nombre original.", tecnica: "El identificador de grupo que la app pide ya es de otro equipo, o la cuenta no puede registrarlo. Se registró con el sufijo del equipo.", componente: "cuenta", recomendacion: "Si la app es tuya, usa un nombre de grupo que nadie más tenga, o haz que lea el grupo desde sus permisos.", motor: "aparato", origen: "apple"),
            "GROUP-009": Fallo(gravedad: "aviso", usuario: "El código de la app nombra un grupo que la app no declara.", tecnica: "Llegó sin firma, o su firma no trae ese grupo. Que el nombre esté escrito en su código es un indicio, no una prueba de que lo use.", componente: "app", recomendacion: "Si la app es tuya, o sabes que lo necesita: añade el grupo desde su informe y vuelve a firmarla. Si no, no hace falta nada.", motor: "aparato", origen: "alestore"),
            "GROUP-010": Fallo(gravedad: "grave", usuario: "El respaldo usa un grupo que esta firma no tiene.", tecnica: "El ayudante de respaldos no llevaría el grupo de la AleStore que está instalada, o la app quedó sin un grupo cuyos datos están en el respaldo. Pasa al cambiar de cuenta o de perfil.", componente: "perfil", recomendacion: "Firmar AleStore y la app con la misma cuenta. El respaldo no se borra.", motor: "aparato", origen: "sidestore"),
            "PROFILE-001": Fallo(gravedad: "grave", usuario: "El perfil no sirve para el identificador de esta parte.", tecnica: "El application-identifier del perfil no cubre su CFBundleIdentifier.", componente: "perfil", recomendacion: "Vuelve a firmarla. Si el perfil lo pusiste tú, usa uno que cubra la app y cada una de sus extensiones.", motor: "ambos", origen: "apple"),
            "PROFILE-002": Fallo(gravedad: "grave", usuario: "El certificado no corresponde al perfil.", tecnica: "El certificado no está en DeveloperCertificates del perfil.", componente: "certificado", recomendacion: "Vuelve a firmarla. Si el certificado o el perfil los pusiste tú, usa los que se generaron juntos.", motor: "ambos", origen: "apple"),
            "PROFILE-003": Fallo(gravedad: "grave", usuario: "El perfil está vencido.", tecnica: "Su ExpirationDate ya pasó.", componente: "perfil", recomendacion: "Renuévala desde «Mis apps». Si el perfil lo pusiste tú, hace falta uno nuevo.", motor: "ambos", origen: "apple"),
            "PROFILE-004": Fallo(gravedad: "grave", usuario: "El perfil no es de un tipo que AleStore use.", tecnica: "Es de empresa (ProvisionsAllDevices): solo sirve dentro de esa empresa.", componente: "perfil", recomendacion: "Usar un perfil de desarrollo o Ad Hoc.", motor: "ambos", origen: "alestore"),
            "PROFILE-005": Fallo(gravedad: "grave", usuario: "El perfil está dañado.", tecnica: "No es un CMS válido, su firma no cuadra o no trae la lista.", componente: "perfil", recomendacion: "Vuelve a firmarla. Si el perfil lo pusiste tú, descárgalo otra vez de la cuenta de Apple Developer.", motor: "ambos", origen: "paquete"),
            "PROFILE-006": Fallo(gravedad: "grave", usuario: "Ese iPhone no está en el perfil.", tecnica: "Su identificador no está en ProvisionedDevices.", componente: "perfil", recomendacion: "Sal de tu cuenta de Apple en Ajustes y vuelve a entrar: al entrar, AleStore registra este iPhone. Después firma la app otra vez.", motor: "ambos", origen: "apple"),
            "PROFILE-007": Fallo(gravedad: "info", usuario: "El perfil es de una cuenta gratuita de Apple.", tecnica: "Dura 7 días y solo sirve en los aparatos registrados. Los grupos que trae llevan el sufijo del equipo, y no trae las capacidades que Apple reserva a las cuentas de pago.", componente: "perfil", recomendacion: "Hay que renovarla cada siete días. Lo que dependa de una capacidad de pago no funciona con esta cuenta.", motor: "ambos", origen: "apple"),
            "PROFILE-008": Fallo(gravedad: "grave", usuario: "No se renovó: el perfil nuevo no autoriza algo que la app instalada ya lleva.", tecnica: "Renovar solo cambia el perfil, y la firma instalada pide más de lo que el nuevo trae. Al vencer el perfil anterior, iOS dejaría de abrir la app.", componente: "perfil", recomendacion: "Volver a firmarla desde «Mis apps» antes de que venza.", motor: "aparato", origen: "apple"),
            "ACCOUNT-001": Fallo(gravedad: "grave", usuario: "Tu cuenta de Apple llegó al límite de identificadores de app.", tecnica: "Una cuenta gratuita puede registrar 10 identificadores de app cada 7 días. Cada app y cada extensión gasta uno.", componente: "cuenta", recomendacion: "Esperar a que venza alguno, o firmar la app sin sus extensiones para gastar menos.", motor: "aparato", origen: "apple"),
            "ACCOUNT-002": Fallo(gravedad: "grave", usuario: "Tu cuenta de Apple llegó al límite de apps activas.", tecnica: "Con una cuenta gratuita, un iPhone admite 3 apps firmadas a la vez.", componente: "cuenta", recomendacion: "Desactivar una app que no uses y volver a intentarlo.", motor: "aparato", origen: "apple"),
            "ACCOUNT-003": Fallo(gravedad: "grave", usuario: "La app instalada está firmada con otra cuenta de Apple.", tecnica: "El equipo de su firma no es el de la cuenta que está dentro. Un perfil de otra cuenta no renueva esa app, y un ayudante de respaldos firmado con otra no puede ocupar su lugar.", componente: "cuenta", recomendacion: "Entrar con la cuenta con que se firmó, o volver a firmarla con esta: queda como otra app, sin los datos de la primera.", motor: "aparato", origen: "apple"),
            "CERT-001": Fallo(gravedad: "grave", usuario: "El certificado está vencido.", tecnica: "Su fecha de validez ya pasó.", componente: "certificado", recomendacion: "Sal de tu cuenta de Apple en Ajustes y vuelve a entrar para conseguir otro certificado. Después firma la app otra vez.", motor: "ambos", origen: "apple"),
            "CERT-002": Fallo(gravedad: "grave", usuario: "No se pudo abrir el certificado.", tecnica: "El .p12 no abre con la clave guardada, o está incompleto.", componente: "certificado", recomendacion: "Sal de tu cuenta de Apple en Ajustes y vuelve a entrar para conseguir otro certificado. Después firma la app otra vez.", motor: "ambos", origen: "paquete"),
            "IPA-001": Fallo(gravedad: "grave", usuario: "El paquete no sirve.", tecnica: "El IPA está dañado, le falta algo o el analizador lo rechazó.", componente: "paquete", recomendacion: "Consigue otra vez el archivo: este está dañado o no es de una app para tu iPhone.", motor: "ambos", origen: "paquete"),
            "IPA-002": Fallo(gravedad: "grave", usuario: "Una extensión no es de esta app.", tecnica: "Su CFBundleIdentifier no empieza con el de la app. iOS rechaza la instalación entera (AppexBundleIDNotPrefixed).", componente: "paquete", recomendacion: "Instálala otra vez y quita esa extensión cuando AleStore pregunte por ellas. Si la app es tuya, corrige su identificador.", motor: "ambos", origen: "apple"),
            "IPA-003": Fallo(gravedad: "grave", usuario: "El iPhone tiene un iOS más viejo que el que pide la app.", tecnica: "La versión de iOS del aparato es menor que MinimumOSVersion.", componente: "aparato", recomendacion: "Actualizar el iPhone, o instalar una versión anterior de la app.", motor: "ambos", origen: "apple"),
            "IPA-004": Fallo(gravedad: "aviso", usuario: "La app se firmó sin una de sus extensiones.", tecnica: "La extensión se quitó del paquete antes de firmar, porque lo eligió quien firma o por su ajuste de extensiones.", componente: "extensión", recomendacion: "Lo que hacía esa extensión (un widget, compartir, avisos) no estará. Para tenerla, instalar otra vez la app y conservar sus extensiones.", motor: "ambos", origen: "alestore"),
            "IPA-005": Fallo(gravedad: "aviso", usuario: "La app trae otra app dentro.", tecnica: "Lleva una app de reloj, un App Clip u otra app anidada. Ese programa necesitaría su propio identificador y su propio perfil, y este motor no se los pide a Apple.", componente: "paquete", recomendacion: "La app principal puede funcionar igual. Si el iPhone la rechaza, usar una versión sin esa parte.", motor: "aparato", origen: "alestore"),
            "IPA-006": Fallo(gravedad: "grave", usuario: "Un programa de la app está dañado.", tecnica: "Los largos de su cabecera no cuadran, su firma está fuera de sitio, o no queda hueco en la cabecera para ponerle una. Firmarlo escribiría encima de su código.", componente: "paquete", recomendacion: "Conseguir otra copia de la app: esta se dañó al bajarla o al modificarla.", motor: "ambos", origen: "paquete"),
            "CERT-003": Fallo(gravedad: "grave", usuario: "Apple ya no acepta este certificado o este perfil.", tecnica: "El certificado está vencido o revocado, o Apple retiró el perfil. Todo lo firmado con él deja de abrir.", componente: "certificado", recomendacion: "Sal de tu cuenta de Apple en Ajustes y vuelve a entrar para conseguir otro certificado. Después firma la app otra vez.", motor: "ambos", origen: "apple"),
            "DEVICE-001": Fallo(gravedad: "grave", usuario: "Falta confiar en quien firmó la app.", tecnica: "iOS no abre una app de desarrollo hasta que la persona acepta a su desarrollador en los ajustes, y la primera vez necesita internet para comprobarlo.", componente: "aparato", recomendacion: "En el iPhone: Ajustes, General, VPN y gestión del dispositivo. Tocar el nombre del desarrollador y aceptar.", motor: "ambos", origen: "apple"),
            "DEVICE-002": Fallo(gravedad: "grave", usuario: "Ya hay una versión de esta app firmada por otra cuenta.", tecnica: "El application-identifier de la app instalada es de otro equipo: iOS no la reemplaza.", componente: "aparato", recomendacion: "Borrar la que está instalada (se pierden sus datos), o instalar esta con otro identificador para tener las dos.", motor: "ambos", origen: "apple"),
            "VERIFY-001": Fallo(gravedad: "grave", usuario: "No se pudo verificar por completo el resultado de la firma.", tecnica: "La revisión del paquete firmado encontró algo que no cuadra con el sello, con el perfil o con lo previsto.", componente: "verificación", recomendacion: "Vuelve a firmarla. Si se repite, comparte su informe de firma.", motor: "ambos", origen: "alestore"),
            "VERIFY-003": Fallo(gravedad: "grave", usuario: "El archivo guardado no es el que se firmó.", tecnica: "La huella del archivo guardado, o la de lo que se descargó, no coincide con la que dio la firma.", componente: "verificación", recomendacion: "No instalar ese archivo. Firmar otra vez y comprobar las huellas de nuevo.", motor: "servidor", origen: "alestore"),
            "VERIFY-004": Fallo(gravedad: "grave", usuario: "Una parte de la app no quedó bien firmada.", tecnica: "Un programa del paquete (la app, una extensión, una biblioteca o un programa suelto) no lleva firma con certificado, la lleva de otro equipo, o su contenido no coincide con ella. iOS no instala la app o no carga esa parte.", componente: "verificación", recomendacion: "Vuelve a firmarla. Si se repite, comparte su informe de firma.", motor: "ambos", origen: "apple"),
            "VERIFY-005": Fallo(gravedad: "grave", usuario: "La identidad de una parte no coincide con su perfil.", tecnica: "El identificador, el equipo o el certificado de la firma de una parte no son los del perfil que lleva dentro, o una extensión no lleva delante el identificador de la app.", componente: "verificación", recomendacion: "Vuelve a firmarla. Si el perfil lo pusiste tú, revisa que cubra todas sus partes.", motor: "ambos", origen: "apple"),
            "VERIFY-006": Fallo(gravedad: "grave", usuario: "La firma cambió algo que no debía.", tecnica: "Al comparar el paquete original con el firmado, cambió un archivo o el código de un programa que la firma no tiene por qué tocar.", componente: "verificación", recomendacion: "Vuelve a firmarla. Si se repite, es un error del motor: comparte su informe de firma.", motor: "ambos", origen: "alestore"),
            "VERIFY-007": Fallo(gravedad: "aviso", usuario: "Se firmó con el motor anterior.", tecnica: "El motor de firma de AleStore no pudo terminar y la app se firmó con el heredado de SideStore, que no conserva los permisos añadidos a mano ni separa los de cada biblioteca.", componente: "firma", recomendacion: "Si la app funciona, no hace falta nada. Compartir su informe de firma ayuda a corregirlo.", motor: "aparato", origen: "alestore"),
            "VERIFY-002": Fallo(gravedad: "info", usuario: "El resultado necesita comprobarse en un iPhone.", tecnica: "La firma y el perfil cuadran aquí. Que iOS la instale y que cada capacidad funcione solo se ve en un aparato del perfil.", componente: "verificación", recomendacion: "Ábrela y prueba lo que use cada capacidad de la lista.", motor: "ambos", origen: "apple")
        ]
        
        static let capacidades: [Capacidad] = [
            Capacidad(id: "grupos", nombre: "App Groups", claves: ["com.apple.security.application-groups"], sinElla: "La app y sus extensiones dejan de compartir datos: un widget sale vacío o la app avisa que le falta el grupo.", gratis: true),
            Capacidad(id: "llavero", nombre: "Keychain Sharing", claves: ["keychain-access-groups"], sinElla: "Lo guardado por una versión firmada por otro equipo no se ve: la app pide entrar otra vez.", gratis: true),
            Capacidad(id: "dominios", nombre: "Associated Domains y Universal Links", claves: ["com.apple.developer.associated-domains"], sinElla: "Los enlaces abren en Safari en vez de la app, y las llaves de acceso de esa web no aparecen.", gratis: false),
            Capacidad(id: "push", nombre: "Push Notifications", claves: ["aps-environment", "com.apple.developer.aps-environment"], sinElla: "No llegan avisos del servidor. Los que la app programa sola sí funcionan.", gratis: false),
            Capacidad(id: "icloud", nombre: "iCloud y CloudKit", claves: ["com.apple.developer.icloud-services", "com.apple.developer.icloud-container-identifiers", "com.apple.developer.ubiquity-container-identifiers", "com.apple.developer.ubiquity-kvstore-identifier", "com.apple.developer.icloud-container-environment", "com.apple.developer.icloud-container-development-container-identifiers"], sinElla: "Lo guardado en iCloud no aparece ni se sincroniza.", gratis: false),
            Capacidad(id: "apple_id", nombre: "Sign in with Apple", claves: ["com.apple.developer.applesignin"], sinElla: "El botón de entrar con Apple falla.", gratis: false),
            Capacidad(id: "apple_pay", nombre: "Apple Pay", claves: ["com.apple.developer.in-app-payments"], sinElla: "No se puede pagar con Apple Pay.", gratis: false),
            Capacidad(id: "healthkit", nombre: "HealthKit", claves: ["com.apple.developer.healthkit", "com.apple.developer.healthkit.access", "com.apple.developer.healthkit.background-delivery", "com.apple.developer.healthkit.recalibrate-estimates"], sinElla: "La app no puede leer ni guardar datos de salud.", gratis: true),
            Capacidad(id: "homekit", nombre: "HomeKit", claves: ["com.apple.developer.homekit"], sinElla: "La app no ve la casa ni sus aparatos.", gratis: true),
            Capacidad(id: "game_center", nombre: "Game Center", claves: ["com.apple.developer.game-center"], sinElla: "No hay logros, tablas ni partidas con otras personas.", gratis: false),
            Capacidad(id: "siri", nombre: "Siri", claves: ["com.apple.developer.siri"], sinElla: "Siri no puede usar la app.", gratis: false),
            Capacidad(id: "avisos_especiales", nombre: "Avisos urgentes y de comunicación", claves: ["com.apple.developer.usernotifications.time-sensitive", "com.apple.developer.usernotifications.communication"], sinElla: "Esos avisos llegan como avisos comunes.", gratis: false),
            Capacidad(id: "alertas_criticas", nombre: "Alertas críticas", claves: ["com.apple.developer.usernotifications.critical-alerts"], sinElla: "Esos avisos respetan el silencio.", gratis: false),
            Capacidad(id: "nfc", nombre: "Lectura de NFC", claves: ["com.apple.developer.nfc.readersession.formats"], sinElla: "La app no puede leer etiquetas.", gratis: false),
            Capacidad(id: "wallet", nombre: "Wallet", claves: ["com.apple.developer.pass-type-identifiers"], sinElla: "La app no puede leer sus pases.", gratis: false),
            Capacidad(id: "red", nombre: "Extensiones de red y VPN", claves: ["com.apple.developer.networking.networkextension", "com.apple.developer.networking.vpn.api", "com.apple.developer.networking.wifi-info", "com.apple.developer.networking.HotspotConfiguration", "com.apple.developer.networking.multipath"], sinElla: "La VPN, el filtro o la lectura de la red no funcionan.", gratis: false),
            Capacidad(id: "multidifusion", nombre: "Multidifusión en la red local", claves: ["com.apple.developer.networking.multicast"], sinElla: "La app no encuentra aparatos por multidifusión.", gratis: false),
            Capacidad(id: "carplay", nombre: "CarPlay", claves: ["com.apple.developer.carplay-audio", "com.apple.developer.carplay-communication", "com.apple.developer.carplay-charging", "com.apple.developer.carplay-maps", "com.apple.developer.carplay-parking", "com.apple.developer.carplay-quick-ordering", "com.apple.developer.playable-content"], sinElla: "La app no sale en CarPlay.", gratis: false),
            Capacidad(id: "tiempo_pantalla", nombre: "Family Controls", claves: ["com.apple.developer.family-controls"], sinElla: "Los controles de tiempo en pantalla no funcionan.", gratis: false),
            Capacidad(id: "weatherkit", nombre: "WeatherKit", claves: ["com.apple.developer.weatherkit"], sinElla: "La app no recibe el tiempo de Apple.", gratis: false),
            Capacidad(id: "hablar", nombre: "Push to Talk", claves: ["com.apple.developer.push-to-talk"], sinElla: "El pulsar para hablar no funciona.", gratis: false),
            Capacidad(id: "atestacion", nombre: "App Attest", claves: ["com.apple.developer.devicecheck.appattest-environment"], sinElla: "El servidor de la app puede rechazarla.", gratis: false),
            Capacidad(id: "proteccion", nombre: "Data Protection", claves: ["com.apple.developer.default-data-protection"], sinElla: "Los archivos usan el nivel normal del sistema.", gratis: true),
            Capacidad(id: "memoria", nombre: "Más memoria", claves: ["com.apple.developer.kernel.increased-memory-limit", "com.apple.developer.kernel.extended-virtual-addressing", "com.apple.developer.kernel.increased-debugging-memory-limit"], sinElla: "Con mucho trabajo la app puede cerrarse por memoria.", gratis: false),
            Capacidad(id: "autorrelleno", nombre: "AutoFill de claves", claves: ["com.apple.developer.authentication-services.autofill-credential-provider"], sinElla: "La app no aparece entre los gestores de claves.", gratis: false),
            Capacidad(id: "audio_entre_apps", nombre: "Inter-App Audio", claves: ["inter-app-audio"], sinElla: "Otras apps de música no la encuentran.", gratis: true),
            Capacidad(id: "accesorios", nombre: "Wireless Accessory Configuration", claves: ["com.apple.external-accessory.wireless-configuration"], sinElla: "La app no puede poner un accesorio en tu red.", gratis: true),
            Capacidad(id: "classkit", nombre: "ClassKit", claves: ["com.apple.developer.ClassKit-environment"], sinElla: "Las tareas de clase no aparecen.", gratis: false),
            Capacidad(id: "fuentes", nombre: "Fuentes", claves: ["com.apple.developer.user-fonts"], sinElla: "Sus tipos de letra no salen en otras apps.", gratis: false),
            Capacidad(id: "compartir_en_vivo", nombre: "SharePlay", claves: ["com.apple.developer.group-session"], sinElla: "No se puede compartir la actividad en una llamada.", gratis: false),
            Capacidad(id: "fondo", nombre: "Background Modes", claves: [], sinElla: "No aplica: la firma no la toca.", gratis: true),
            Capacidad(id: "extensiones", nombre: "Widgets y extensiones", claves: [], sinElla: "La app funciona, pero sin ese extra.", gratis: true)
        ]
        
        static let portal: [String: Portal] = [
            "com.apple.security.application-groups": Portal(id: "APG3427HIY", valores: [:]),
            "inter-app-audio": Portal(id: "IAD53UNK2F", valores: [:]),
            "com.apple.developer.default-data-protection": Portal(id: "dataProtection", valores: ["NSFileProtectionComplete": "complete", "NSFileProtectionCompleteUnlessOpen": "unlessopen", "NSFileProtectionCompleteUntilFirstUserAuthentication": "untilfirstauth"]),
            "com.apple.developer.healthkit": Portal(id: "HK421J6T7P", valores: [:]),
            "com.apple.developer.homekit": Portal(id: "homeKit", valores: [:]),
            "com.apple.external-accessory.wireless-configuration": Portal(id: "WC421J6T7P", valores: [:]),
            "com.apple.developer.associated-domains": Portal(id: "SKC3T5S89Y", valores: [:]),
            "aps-environment": Portal(id: "push", valores: [:]),
            "com.apple.developer.siri": Portal(id: "SI015DKUHP", valores: [:]),
            "com.apple.developer.in-app-payments": Portal(id: "OM633U5T5G", valores: [:]),
            "com.apple.developer.game-center": Portal(id: "gameCenter", valores: [:]),
            "com.apple.developer.nfc.readersession.formats": Portal(id: "NFCTRMAY17", valores: [:]),
            "com.apple.developer.pass-type-identifiers": Portal(id: "passbook", valores: [:]),
            "com.apple.developer.networking.networkextension": Portal(id: "NWEXT04537", valores: [:]),
            "com.apple.developer.networking.vpn.api": Portal(id: "V66P55NK2I", valores: [:]),
            "com.apple.developer.networking.wifi-info": Portal(id: "AWEQ28MY3E", valores: [:]),
            "com.apple.developer.networking.HotspotConfiguration": Portal(id: "HSC639VEI8", valores: [:]),
            "com.apple.developer.networking.multipath": Portal(id: "MP49FN762P", valores: [:]),
            "com.apple.developer.authentication-services.autofill-credential-provider": Portal(id: "CPEQ28MX4E", valores: [:]),
            "com.apple.developer.ClassKit-environment": Portal(id: "PKTJAN2017", valores: [:])
        ]
        
        /// Lo que dice un iPhone al rechazar una app: el texto que se busca, su código y qué significa. Gana el primero.
        static let mensajesDeIOS: [(busca: String, codigo: String, significa: String)] = [
            ("0xe8008016", "ENT-003", "La firma lleva permisos que el perfil no autoriza."),
            ("0xe8008015", "PROFILE-001", "No hay un perfil que sirva para esta app."),
            ("0xe800801e", "PROFILE-001", "El perfil ya no está en el iPhone."),
            ("0xe8008011", "PROFILE-003", "El perfil está vencido."),
            ("0xe8008012", "PROFILE-006", "Ese iPhone no está en el perfil."),
            ("0xe800801f", "PROFILE-004", "El perfil no es de un tipo que se instale así."),
            ("0xe8008003", "PROFILE-005", "El perfil está dañado."),
            ("0xe8008004", "PROFILE-005", "La firma del perfil no es válida."),
            ("0xe8008010", "PROFILE-005", "El iPhone no admite ese perfil."),
            ("0xe8008018", "CERT-003", "El certificado con que se firmó ya no vale."),
            ("0xe8008024", "CERT-003", "Apple bloqueó el perfil."),
            ("0xe8008017", "VERIFY-004", "Un archivo sellado cambió, sobra o falta."),
            ("0xe8008014", "VERIFY-004", "Un programa lleva una firma que no es válida."),
            ("0xe8008019", "VERIFY-004", "La app no tiene una firma válida."),
            ("0xe800801c", "VERIFY-004", "A un programa le falta la firma."),
            ("0xe800800f", "VERIFY-004", "La firma no coincide con el contenido."),
            ("0xe8008021", "ACCOUNT-002", "Ya hay tantas apps de cuenta gratuita como Apple permite."),
            ("0xe8008025", "DEVICE-001", "Falta confiar en quien firmó la app."),
            ("0xe8008026", "DEVICE-001", "El iPhone tiene que comprobar el perfil por internet."),
            ("AppexBundleIDNotPrefixed", "IPA-002", "El identificador de una extensión no empieza con el de la app."),
            ("MismatchedApplicationIdentifierEntitlement", "DEVICE-002", "La app instalada es de otra cuenta."),
            ("DeviceOSVersionTooLow", "IPA-003", "El iPhone tiene un iOS más viejo que el que pide la app."),
            ("IncorrectArchitecture", "IPA-001", "La app no trae código para este iPhone."),
            ("no fue posible verificar su integridad", "VERIFY-001", "El iPhone no aceptó la firma y no dice por qué."),
            ("integrity could not be verified", "VERIFY-001", "El iPhone no aceptó la firma y no dice por qué."),
            ("ApplicationVerificationFailed", "VERIFY-001", "El iPhone no aceptó la firma.")
        ]
        
        static func capacidad(de clave: String) -> Capacidad? { Self.capacidades.first { $0.claves.contains(clave) } }
        
        static func deMensaje(_ texto: String) -> (busca: String, codigo: String, significa: String)?
        {
            let t = texto.lowercased()
            return Self.mensajesDeIOS.first { t.contains($0.busca.lowercased()) }
        }
    }
}
