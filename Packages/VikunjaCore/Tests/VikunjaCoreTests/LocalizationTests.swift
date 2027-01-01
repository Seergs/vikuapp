import Foundation
import Testing
@testable import VikunjaCore

/// Checks Spanish feedback in the compiled bundle or in the raw catalog
/// when the toolchain copies string catalogs without compiling them.
struct LocalizationTests {
    /// Resolves `VikunjaCore`'s own resource bundle rather than this
    /// target's `Bundle.module` — this file compiles into `VikunjaCoreTests`,
    /// so once that target declares any resources of its own (see
    /// `Fixtures/`), SPM generates a `Bundle.module` accessor for
    /// *this* module, which shadows the one `@testable import VikunjaCore`
    /// would otherwise fall back to. The two targets' bundles sit side by
    /// side wherever SPM places `Bundle.module`'s own bundle, so that's used
    /// as the anchor to find VikunjaCore's sibling bundle by its SPM-assigned
    /// name (`<package>_<target>.bundle`).
    private static let vikunjaCoreBundle: Bundle = {
        let bundleName = "VikunjaCore_VikunjaCore.bundle"
        let candidates = [
            Bundle.main.bundleURL,
            Bundle.module.bundleURL.deletingLastPathComponent(),
        ]
        for candidate in candidates {
            if let bundle = Bundle(url: candidate.appendingPathComponent(bundleName)) {
                return bundle
            }
        }
        fatalError("could not locate \(bundleName)")
    }()

    private static func loadCatalog() -> [String: Any] {
        guard let url = vikunjaCoreBundle.url(forResource: "Localizable", withExtension: "xcstrings"),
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
        if let resources = vikunjaCoreBundle.resourceURL,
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
        (
            "A Kanban column has reached its task limit. Free up space in the board and try again.",
            "Una columna Kanban alcanzó su límite de tareas. Libera espacio en el tablero y vuelve a intentarlo.",
        ),
        (
            "Column “%@” in the “%@” Kanban board has reached its task limit.",
            "La columna «%1$@» del tablero de «%2$@» alcanzó su límite de tareas.",
        ),
        (
            "No tasks were changed. Column “%@” in the “%@” Kanban board cannot fit the selection.",
            "No se modificó ninguna tarea. La columna «%1$@» del tablero de «%2$@» no tiene espacio para todas las tareas seleccionadas.",
        ),
        (
            "Couldn’t complete. Column “%@” in the “%@” Kanban board is full.",
            "No se pudo completar la tarea. La columna «%1$@» del tablero de «%2$@» alcanzó su límite de tareas.",
        ),
        (
            "Couldn’t mark as pending. Column “%@” in the “%@” Kanban board is full.",
            "No se pudo marcar como pendiente. La columna «%1$@» del tablero de «%2$@» alcanzó su límite de tareas.",
        ),
        (
            "No tasks were changed. A destination column in the Kanban board cannot fit the selection.",
            "No se modificó ninguna tarea. Una columna de destino del tablero Kanban no tiene espacio para todas las tareas seleccionadas.",
        ),
        (
            "Couldn’t complete. A destination column in this task’s Kanban board is full.",
            "No se pudo completar la tarea. Una columna de destino de su tablero Kanban alcanzó su límite de tareas.",
        ),
        (
            "Couldn’t mark as pending. A destination column in this task’s Kanban board is full.",
            "No se pudo marcar como pendiente. Una columna de destino de su tablero Kanban alcanzó su límite de tareas.",
        ),
    ])
    func `capacity feedback has the expected Spanish translation`(key: String, expected: String) {
        #expect(Self.es(key) == expected)
    }

    @Test(arguments: [
        ("That doesn't look like a valid instance address.", "Eso no parece una dirección de instancia válida."),
        ("That address uses an insecure http connection.", "Esa dirección usa una conexión http insegura."),
        (
            "Couldn't reach that server. Check the address and your connection.",
            "No se pudo conectar con ese servidor. Revisa la dirección y tu conexión.",
        ),
        ("That address didn't respond like a Vikunja instance.", "Esa dirección no respondió como una instancia de Vikunja."),
        (
            "Couldn't finish connecting after sign-in. %@",
            "No pudimos terminar de conectar después de iniciar sesión. %@",
        ),
        (
            "You're offline. Reconnect to the internet and try again.",
            "No tienes conexión. Vuelve a conectarte a internet e inténtalo de nuevo.",
        ),
        (
            "The server rejected the sign-in request. Try signing in again.",
            "El servidor rechazó la solicitud de inicio de sesión. Intenta iniciar sesión de nuevo.",
        ),
        (
            "The server denied access. Ask your Vikunja administrator to check your permissions, then try again.",
            "El servidor denegó el acceso. Pide a quien administra Vikunja que revise tus permisos y vuelve a intentarlo.",
        ),
        (
            "Vikunja returned an error (HTTP %lld). Try again. If it keeps happening, contact your server administrator.",
            "Vikunja devolvió un error (HTTP %lld). Inténtalo de nuevo. Si el problema continúa, contacta con quien administra el servidor.",
        ),
        (
            "Vikunja sent an unexpected response. Try again. If it keeps happening, contact your server administrator.",
            "Vikunja envió una respuesta inesperada. Inténtalo de nuevo. Si el problema continúa, contacta con quien administra el servidor.",
        ),
        (
            "Couldn't connect to Vikunja. Try again.",
            "No pudimos conectar con Vikunja. Inténtalo de nuevo.",
        ),
        (
            "Couldn't open the sign-in page. Try again.",
            "No pudimos abrir la página de inicio de sesión. Inténtalo de nuevo.",
        ),
        (
            "Sign-in didn't finish. Ask your administrator to check the sign-in provider settings, then try again.",
            "No se completó el inicio de sesión. Pide a quien administra el servidor que revise la configuración del proveedor de identidad y vuelve a intentarlo.",
        ),
        (
            "This token is invalid or has expired. Create a new one in Vikunja.",
            "Este token no es válido o ha expirado. Crea uno nuevo en Vikunja.",
        ),
        (
            "The sign-in code is invalid or has expired. Sign in again.",
            "El código de inicio de sesión no es válido o ha expirado. Inicia sesión de nuevo.",
        ),
        (
            "Incorrect username or password. If you forgot your password, reset it on your Vikunja website.",
            "El usuario o la contraseña son incorrectos. Si olvidaste tu contraseña, restablécela en tu sitio web de Vikunja.",
        ),
        (
            "Couldn't finish connecting.",
            "No pudimos terminar de conectar.",
        ),
        (
            "The server returned HTTP %lld. Try again.",
            "El servidor devolvió HTTP %lld. Inténtalo de nuevo.",
        ),
        (
            "Access denied. Ask your Vikunja administrator to check your permissions.",
            "Acceso denegado. Pide a quien administra Vikunja que revise tus permisos.",
        ),
        ("That server rejected the request.", "Ese servidor rechazó la solicitud."),
        ("The server responded with an error (%lld).", "El servidor respondió con un error (%lld)."),
        ("This app needs Vikunja %@ or newer.", "Esta app necesita Vikunja %@ o una versión más reciente."),
        ("This account needs a two-factor code.", "Esta cuenta necesita un código de dos factores."),
        (
            "Vikunja is temporarily unavailable (HTTP %lld).",
            "Vikunja no está disponible temporalmente (HTTP %lld).",
        ),
        ("Your session expired. Sign in again to continue.", "Tu sesión expiró. Inicia sesión de nuevo para continuar."),
    ])
    func `key resolves to its Spanish translation`(key: String, expected: String) {
        #expect(Self.es(key) == expected)
    }
}
