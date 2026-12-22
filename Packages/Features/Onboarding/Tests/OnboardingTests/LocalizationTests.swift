import Foundation
@testable import Onboarding
import Testing

/// Checks Spanish strings in the compiled bundle or in the raw catalog
/// when the toolchain copies string catalogs without compiling them.
struct LocalizationTests {
    private static func loadCatalog() -> [String: Any] {
        guard let url = Bundle.module.url(forResource: "Localizable", withExtension: "xcstrings"),
              let data = try? Data(contentsOf: url),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let strings = json["strings"] as? [String: Any]
        else {
            Issue.record("could not load or parse Localizable.xcstrings")
            return [:]
        }
        return strings
    }

    private static func es(_ key: String) -> String? {
        if let resources = Bundle.module.resourceURL,
           let spanish = Bundle(url: resources.appendingPathComponent("es.lproj")) {
            let missing = "__missing_spanish_translation__"
            let value = spanish.localizedString(forKey: key, value: missing, table: nil)
            return value == missing ? nil : value
        }

        guard let entry = loadCatalog()[key] as? [String: Any],
              let localizations = entry["localizations"] as? [String: Any],
              let spanish = localizations["es"] as? [String: Any],
              let unit = spanish["stringUnit"] as? [String: Any],
              unit["state"] as? String == "translated"
        else { return nil }
        return unit["value"] as? String
    }

    @Test(arguments: [
        ("Try again", "Reintentar"),
        ("You’re not connected to the internet", "No tienes conexión a internet"),
        ("Check your Wi-Fi or cellular data.", "Revisa tu Wi-Fi o tus datos móviles."),
        ("The server took too long to respond", "El servidor tardó demasiado en responder"),
        ("It may be busy, or your iPhone can’t reach it (same network or VPN).", "Puede estar ocupado, o tu iPhone no logra llegar a él (misma red o VPN)."),
        ("That address isn’t a Vikunja server", "Esa dirección no es de un servidor de Vikunja"),
        ("Something responded, but it isn’t Vikunja. Check the address.", "Algo respondió, pero no es Vikunja. Revisa la dirección."),
        ("The server isn’t working right now", "El servidor no está funcionando en este momento"),
        ("It responded with error %@. Try again in a few minutes.", "Respondió con el error %@. Inténtalo de nuevo en unos minutos."),
        ("Continue in Vikunja", "Continuar en Vikunja"),
        ("You do it on your Vikunja page, not in Viku.", "Lo haces en la página de tu Vikunja, no en Viku."),
        ("Your server’s page opens", "Se abre la página de tu servidor"),
        ("You sign in as usual: password, Authentik, or two-step code", "Entras como siempre: contraseña, Authentik o código de dos pasos"),
        ("You authorize Viku and come back here", "Autorizas a Viku y regresas aquí"),
        ("Viku never sees your password.", "Viku nunca ve tu contraseña."),
        ("Finishing up…", "Terminando de conectar…"),
        ("We couldn’t finish connecting.", "No pudimos terminar de conectar."),
        ("You signed in fine, but %@ didn’t respond at the end. Try again.", "Iniciaste sesión bien, pero %@ no respondió al final. Inténtalo de nuevo."),
        ("Connection protocol", "Protocolo de conexión"),
        ("Username or email", "Usuario o correo"),
        ("Log in", "Iniciar sesión"),
        ("Hello, %@!", "¡Hola, %@!"),
        ("Connected to %@", "Conectado a %@"),
        ("%@, %@", "%@, %@"),
        ("Fetching your tasks…", "Trayendo tus tareas…"),
        ("Encrypted connection. Recommended.", "Conexión cifrada. Recomendada."),
        ("Unencrypted. Only for your local network.", "Sin cifrar. Solo para tu red local."),
        ("Sync pending", "Sincronización pendiente"),
        ("You can get started and retry the sync from the app.", "Puedes empezar y reintentar la sincronización desde la app."),
        ("Setup progress", "Progreso de la configuración"),
        ("Get started", "Empezar"),
        ("Work", "Trabajo"),
        ("Home", "Casa"),
        ("Personal", "Personal"),
        ("Today", "Hoy"),
        ("Tomorrow", "Mañana"),
        ("Yesterday", "Ayer"),
        ("Looking for your server…", "Buscando tu servidor…"),
        ("tasks.example.com", "tasks.example.com"),
        ("Looking for Vikunja at %@", "Buscando Vikunja en %@"),
        ("Vikunja found", "Vikunja encontrado"),
        ("Version %@", "Versión %@"),
        ("We couldn’t find Vikunja at that address", "No encontramos Vikunja en esa dirección"),
        (
            "Check the address and make sure your iPhone can reach the server (same network or VPN).",
            "Revisa que esté bien escrita y que tu iPhone pueda llegar al servidor (misma red o VPN).",
        ),
        ("Where is your Vikunja?", "¿Dónde está tu Vikunja?"),
        (
            "Enter your server address. We’ll look it up as you type.",
            "Escribe la dirección de tu servidor. La buscamos mientras escribes.",
        ),
        ("Welcome to Viku", "Bienvenido a Viku"),
        ("Review the budget", "Revisar presupuesto"),
        ("Buy paint", "Comprar pintura"),
        ("Call the dentist", "Llamar al dentista"),
        ("Completed", "Completada"),
        (
            "onboarding.welcome.introduction",
            "Para empezar solo necesitas la dirección de tu servidor y tu cuenta.",
        ),
        ("Today and upcoming", "Hoy y próximas"),
        (
            "Your tasks sorted by date, with a calendar view",
            "Tus tareas ordenadas por fecha, con vista de calendario",
        ),
        ("Works offline", "Funciona sin internet"),
        (
            "Create and edit tasks offline. They sync when you’re back online.",
            "Crea y edita tareas sin conexión. Se sincronizan cuando vuelve la señal.",
        ),
        ("List and Kanban", "Lista y Kanban"),
        (
            "The same projects and boards you already use on the web",
            "Los mismos proyectos y tableros que ya usas en la web",
        ),
        ("Connect my server", "Conectar mi servidor"),
        ("Use the same account you use on the Vikunja website.", "Con la misma cuenta que usas en la web de Vikunja."),
        ("Use an API token", "Usar un token de API"),
        ("Signing in…", "Entrando…"),
        ("or", "o"),
        ("Sign in", "Inicia sesión"),
        ("You're all set", "Todo listo"),
        ("Continue", "Continuar"),
        ("Close", "Cerrar"),
        ("Connection name", "Nombre de la conexión"),
        ("Instance URL", "URL de la instancia"),
        (
            "Traffic to this instance won't be encrypted. Only use http on a trusted local network.",
            "El tráfico hacia esta instancia no estará cifrado. Usa http solo en una red local de confianza.",
        ),
        ("Continue with %@", "Continuar con %@"),
        ("API token", "Token de API"),
        ("vkj_...", "vkj_..."),
        ("your-username", "tu-usuario"),
        ("Password", "Contraseña"),
        ("••••••••", "••••••••"),
        ("Connect your instance", "Conecta tu instancia"),
        (
            "This app connects to your own Vikunja server. Enter your instance's details to get started.",
            "Esta app se conecta a tu propio servidor de Vikunja. Ingresa los datos de tu instancia para comenzar.",
        ),
        ("e.g. Office server", "p. ej. Servidor de la oficina"),
        ("https://tasks.example.com", "https://tasks.example.com"),
        ("Allow insecure connection", "Permitir conexión insegura"),
        ("You'll be redirected to your provider's sign-in page to finish.", "Serás redirigido a la página de inicio de sesión de tu proveedor para finalizar."),
        ("Generate one on your Vikunja instance: Settings → API Tokens.", "Genera uno en tu instancia de Vikunja: Configuración → Tokens de API."),
        ("Username", "Usuario"),
        ("Two-factor code", "Código de dos factores"),
        ("123456", "123456"),
        ("Enter the current code from your authenticator app.", "Ingresa el código actual de tu app de autenticación."),
        ("Testing connection…", "Probando conexión…"),
        ("Test Connection", "Probar conexión"),
        ("Save & Continue", "Guardar y continuar"),
        ("Connection successful.", "Conexión exitosa."),
    ])
    func `key resolves to its Spanish translation`(key: String, expected: String) {
        #expect(Self.es(key) == expected)
    }
}
